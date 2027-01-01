import Foundation

struct RecompPictures: Sendable {
    struct Entry: Sendable, Equatable { var id: Int; var title: String; var description: String; var native: Int? = nil }
    struct Request: Sendable {
        var gameID: String
        var titles: [String]
        var console: String
        var entries: [Entry]
        var folders: [URL]
    }

    private static let nothingMaxAge: TimeInterval = 7 * 86_400
    static let maxDownloadBytes = 512 * 1024
    static let maxLocalImageBytes = 2 << 20
    /// Of one game's pictures together, from its files: they all go to the page at once.
    static let maxTotalBytes = 16 << 20
    static let maxDownloadConcurrency = 6
    static let maxWalkDepth = 5
    static let maxWalkVisited = 20_000

    private struct CachedPictures: Codable, Sendable {
        var fingerprint: String
        var images: [String: Data]
    }

    /// id -> PNG or JPEG bytes. Only entries it found; empty when it found nothing.
    static func find(_ request: Request,
                     cache: DiskCache?,
                     transport: any HTTPTransport,
                     ra: (any RAProviding)?,
                     rpcs3Trophies: URL?) async -> [Int: Data] {
        await find(request, cache: cache, transport: transport, ra: ra, rpcs3Trophies: rpcs3Trophies,
                   networkTimeout: 12, now: { Date() })
    }

    static func find(_ request: Request,
                     cache: DiskCache?,
                     transport: any HTTPTransport,
                     ra: (any RAProviding)?,
                     rpcs3Trophies: URL?,
                     networkTimeout: TimeInterval,
                     now: @escaping @Sendable () -> Date) async -> [Int: Data] {
        guard !request.entries.isEmpty else { return [:] }
        let key = cacheKey(request.gameID)
        let fp = fingerprint(request.entries)
        let startedAt = now()

        // Nothing was found lately: only the user's own files are looked at again, where the game can have been added since.
        var onlyLocal = false
        if let disk = cache?.get(key, as: CachedPictures.self), disk.value.fingerprint == fp {
            if !disk.value.images.isEmpty {
                let valid = decodeCached(disk.value.images, entries: request.entries)
                if !valid.isEmpty { return valid }
            } else if startedAt.timeIntervalSince(disk.savedAt) < nothingMaxAge {
                onlyLocal = true
            }
        }

        let titleKeys = Set(request.titles.flatMap { Titles.keys($0) }.filter { !$0.isEmpty })

        // Source 1: User's own game files (ReXGlue TOML, Xbox 360 XEX/ISO, PS3 TROPHY.TRP, also in a disc image)
        if let local = findInFolders(request, titleKeys: titleKeys), !local.isEmpty {
            cache?.put(key, CachedPictures(fingerprint: fp, images: encodeCached(local)), savedAt: now())
            return local
        }

        // Network sources share one overall deadline.
        let deadline = ContinuousClock.now + .milliseconds(max(1, Int(networkTimeout * 1000)))
        var networkFailed = false

        // An Xbox 360 game's own pictures, from Microsoft. For another console's game they come after that console's own.
        func findAtMicrosoft() async -> [Int: Data] {
            let targets = XboxPictures.shared.urls(request.entries, titles: request.titles).sorted { $0.key < $1.key }
            let result = await downloadImages(targets.map { ($0.key, $0.value) }, transport: transport, deadline: deadline)
            if result.failed { networkFailed = true }
            if !result.images.isEmpty, !result.failed {
                cache?.put(key, CachedPictures(fingerprint: fp, images: encodeCached(result.images)), savedAt: now())
            }
            return result.images
        }
        let isXbox = request.console.lowercased() == "x360"
        if isXbox, !onlyLocal {
            let images = await findAtMicrosoft()
            if !images.isEmpty { return images }
        }

        // Source 2: RPCS3 installed trophy sets
        if let dir = rpcs3Trophies, let rpcs3 = findInRPCS3(request, trophiesDir: dir), !rpcs3.isEmpty {
            cache?.put(key, CachedPictures(fingerprint: fp, images: encodeCached(rpcs3)), savedAt: now())
            return rpcs3
        }
        if onlyLocal { return [:] }

        if !isXbox {
            let images = await findAtMicrosoft()
            if !images.isEmpty { return images }
        }

        // Source 3: RetroAchievements (only for consoles RA supports)
        if let ra, let consoleID = raConsoleID(request.console) {
            let result = await findInRA(request, titleKeys: titleKeys, consoleID: consoleID,
                                        ra: ra, transport: transport, deadline: deadline)
            if !result.images.isEmpty {
                if !result.failed {
                    cache?.put(key, CachedPictures(fingerprint: fp, images: encodeCached(result.images)), savedAt: now())
                }
                return result.images
            }
            if result.failed { networkFailed = true }
        }

        // Source 4: Steam
        let steam = await findInSteam(request, titleKeys: titleKeys, transport: transport, deadline: deadline)
        if !steam.images.isEmpty {
            if !steam.failed {
                cache?.put(key, CachedPictures(fingerprint: fp, images: encodeCached(steam.images)), savedAt: now())
            }
            return steam.images
        }
        if steam.failed { networkFailed = true }

        if !networkFailed {
            cache?.put(key, CachedPictures(fingerprint: fp, images: [:]), savedAt: now())
        }
        return [:]
    }

    /// What an earlier `find` saved, without any disk walk or network: used while a game runs.
    static func saved(_ request: Request, cache: DiskCache?) -> [Int: Data] {
        guard !request.entries.isEmpty,
              let disk = cache?.get(cacheKey(request.gameID), as: CachedPictures.self),
              disk.value.fingerprint == fingerprint(request.entries),
              !disk.value.images.isEmpty else { return [:] }
        return decodeCached(disk.value.images, entries: request.entries)
    }

    static func dataURL(_ image: Data) -> String {
        "data:image/\(image.first == 0xFF ? "jpeg" : "png");base64,\(image.base64EncodedString())"
    }

    // MARK: - Cache helpers

    private static func cacheKey(_ gameID: String) -> String { "recomp-pictures-\(gameID)" }

    private static func fingerprint(_ entries: [Entry]) -> String {
        entries.sorted { ($0.id, $0.title) < ($1.id, $1.title) }
            .map { "\($0.id):\($0.title)" }
            .joined(separator: "\n")
    }

    private static func encodeCached(_ images: [Int: Data]) -> [String: Data] {
        Dictionary(uniqueKeysWithValues: images.map { (String($0.key), $0.value) })
    }

    private static func decodeCached(_ raw: [String: Data], entries: [Entry]) -> [Int: Data] {
        let validIDs = Set(entries.map(\.id))
        var out: [Int: Data] = [:]
        for (k, data) in raw {
            if let id = Int(k), validIDs.contains(id), data.count <= maxLocalImageBytes, XboxGame.isImage(data) {
                out[id] = data
            }
        }
        return out
    }

    // MARK: - Matching

    struct Candidate<Payload> {
        var nativeID: Int?
        var title: String
        var descriptions: [String]
        var payload: Payload
    }

    /// Pairs entries 1-to-1 with candidates. Accepts only when >= half (and >= 3, or all if < 3) pair up.
    static func match<Payload>(_ entries: [Entry],
                                       candidates: [Candidate<Payload>],
                                       confirmNativeID: Bool) -> [(entryID: Int, payload: Payload)]? {
        guard !entries.isEmpty, !candidates.isEmpty else { return nil }
        let entryNames = entries.map { normalize($0.title) }
        let entryDescs = entries.map { normalize($0.description) }
        let candNames = candidates.map { normalize($0.title) }
        let candDescs = candidates.map { c in
            Set(c.descriptions.map(normalize).filter { !$0.isEmpty })
        }

        var entryNameFreq: [String: Int] = [:]
        for n in entryNames where !n.isEmpty { entryNameFreq[n, default: 0] += 1 }
        var candNameFreq: [String: Int] = [:]
        for n in candNames where !n.isEmpty { candNameFreq[n, default: 0] += 1 }

        var paired: [Int: Int] = [:] // entry index -> candidate index
        var usedCands = Set<Int>()

        // Pass 1: Same native ID + equal non-empty name confirms (never pair by ID alone).
        if confirmNativeID {
            for i in entries.indices {
                let name = entryNames[i]
                guard !name.isEmpty else { continue }
                let hits = candidates.indices.filter { j in
                    !usedCands.contains(j) && candidates[j].nativeID == entries[i].native ?? entries[i].id && candNames[j] == name
                }
                if hits.count == 1 {
                    paired[i] = hits[0]
                    usedCands.insert(hits[0])
                }
            }
        }

        // Pass 2: Unique normalized name match.
        for i in entries.indices where paired[i] == nil {
            let name = entryNames[i]
            guard !name.isEmpty, entryNameFreq[name] == 1, candNameFreq[name] == 1 else { continue }
            if let j = candidates.indices.first(where: { !usedCands.contains($0) && candNames[$0] == name }) {
                paired[i] = j
                usedCands.insert(j)
            }
        }

        // Pass 3: Missing or repeated names disambiguated by unique normalized description.
        // Precompute unmatched entry description frequencies within their name group so ambiguous duplicates stay out.
        var unmatchedByNameAndDesc: [String: Int] = [:]
        var unmatchedMissingNameByDesc: [String: Int] = [:]
        for i in entries.indices where paired[i] == nil {
            let desc = entryDescs[i]
            guard !desc.isEmpty else { continue }
            let name = entryNames[i]
            if name.isEmpty {
                unmatchedMissingNameByDesc[desc, default: 0] += 1
            } else {
                unmatchedByNameAndDesc["\(name)\0\(desc)", default: 0] += 1
            }
        }

        for i in entries.indices where paired[i] == nil {
            let name = entryNames[i]
            let desc = entryDescs[i]
            guard !desc.isEmpty else { continue }

            if name.isEmpty {
                guard unmatchedMissingNameByDesc[desc] == 1 else { continue }
                let hits = candidates.indices.filter { !usedCands.contains($0) && candDescs[$0].contains(desc) }
                if hits.count == 1 {
                    paired[i] = hits[0]
                    usedCands.insert(hits[0])
                }
            } else {
                let isRepeated = (entryNameFreq[name] ?? 0) > 1 || (candNameFreq[name] ?? 0) > 1
                guard unmatchedByNameAndDesc["\(name)\0\(desc)"] == 1 else { continue }
                let hits: [Int]
                if isRepeated {
                    hits = candidates.indices.filter { j in
                        !usedCands.contains(j)
                            && (candNames[j] == name || candNames[j].isEmpty)
                            && candDescs[j].contains(desc)
                    }
                } else {
                    // Only fall back to description for a non-repeated name when the candidate's own name is missing.
                    hits = candidates.indices.filter { j in
                        !usedCands.contains(j) && candNames[j].isEmpty && candDescs[j].contains(desc)
                    }
                }
                if hits.count == 1 {
                    paired[i] = hits[0]
                    usedCands.insert(hits[0])
                }
            }
        }

        let total = entries.count
        let required = total < 3 ? total : max(3, (total + 1) / 2)
        guard paired.count >= required else { return nil }

        return entries.indices.compactMap { i in
            paired[i].map { (entries[i].id, candidates[$0].payload) }
        }
    }

    static func normalize(_ text: String) -> String {
        let folded = text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        var out = ""
        out.reserveCapacity(folded.count)
        var pendingSpace = false
        for scalar in folded.unicodeScalars {
            // Strip trademark/copyright marks and apostrophes without splitting words ("Don't" -> "dont").
            if scalar == "\u{2122}" || scalar == "\u{00AE}" || scalar == "\u{00A9}"
                || scalar == "'" || scalar == "\u{2019}" || scalar == "\u{2018}" {
                continue
            }
            if scalar == "&" {
                if !out.isEmpty { out.append(" ") }
                out.append("and")
                pendingSpace = true
                continue
            }
            if CharacterSet.alphanumerics.contains(scalar) {
                if pendingSpace && !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.unicodeScalars.append(scalar)
            } else {
                pendingSpace = true
            }
        }
        return out
    }

    // MARK: - Utilities

    static func readLimited(_ url: URL, limit: Int) -> Data? {
        // Opening a named pipe would wait forever.
        guard fileType(url) == .typeRegular,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0, size <= UInt64(limit),
              (try? handle.seek(toOffset: 0)) != nil,
              let data = try? handle.read(upToCount: Int(size)), data.count == Int(size) else { return nil }
        return data
    }

    static func isSafeFilename(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 128, !s.contains(".."), s != "." else { return false }
        return s.utf8.allSatisfy { c in
            (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 46 || c == 95 || c == 45
        }
    }
}
