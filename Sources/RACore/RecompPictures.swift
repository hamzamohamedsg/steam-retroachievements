import Foundation
#if os(Windows)
import WinSDK
#endif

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
    private static let maxDownloadBytes = 512 * 1024
    private static let maxLocalImageBytes = 2 << 20
    /// Of one game's pictures together, from its files: they all go to the page at once.
    private static let maxTotalBytes = 16 << 20
    private static let maxDownloadConcurrency = 6
    private static let maxWalkDepth = 5
    private static let maxWalkVisited = 20_000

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

    private struct Candidate<Payload> {
        var nativeID: Int?
        var title: String
        var descriptions: [String]
        var payload: Payload
    }

    /// Pairs entries 1-to-1 with candidates. Accepts only when >= half (and >= 3, or all if < 3) pair up.
    private static func match<Payload>(_ entries: [Entry],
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

    // MARK: - Source 1: Local folders

    private struct FolderFiles {
        var tomls: [URL] = []
        var xexs: [URL] = []
        var isos: [URL] = []
        var trps: [URL] = []
    }

    private static func findInFolders(_ request: Request, titleKeys: Set<String>) -> [Int: Data]? {
        var seenFolders = Set<String>()
        var visited = 0

        for folder in request.folders {
            let folderKey = folder.standardizedFileURL.path
            guard seenFolders.insert(folderKey).inserted else { continue }
            var found = FolderFiles()
            walkFolder(folder, titleKeys: titleKeys, visited: &visited, found: &found)

            // 1a. ReXGlue achievements.toml
            for url in found.tomls {
                if let images = loadReXGlueToml(url, entries: request.entries), !images.isEmpty {
                    return images
                }
            }

            // 1b. Xbox 360 .xex (default.xex first) and title-matched .iso
            let sortedXex = found.xexs.sorted { a, b in
                let aDef = a.lastPathComponent.lowercased() == "default.xex"
                let bDef = b.lastPathComponent.lowercased() == "default.xex"
                if aDef != bDef { return aDef }
                return a.path < b.path
            }
            for url in sortedXex {
                if let list = XboxGame.achievements(inXEX: url),
                   let images = matchXbox(list, entries: request.entries), !images.isEmpty {
                    return images
                }
            }
            for url in found.isos {
                if let list = XboxGame.achievements(inISO: url),
                   let images = matchXbox(list, entries: request.entries), !images.isEmpty {
                    return images
                }
            }

            // 1c. PS3 TROPHY.TRP
            let inDiscs = found.isos.flatMap { iso in
                let sets = iso.appendingPathComponent("PS3_GAME/TROPDIR")
                return (PS3Disc(sets)?.children ?? []).map { sets.appendingPathComponent($0 + "/TROPHY.TRP") }
            }
            for url in found.trps + inDiscs {
                if let images = loadTRP(url, entries: request.entries), !images.isEmpty {
                    return images
                }
            }
        }
        return nil
    }

    #if os(Windows)
    // Even a type-only URL.resourceValues query in Swift 6.4.2 converts the size to
    // a signed 32-bit value and traps on files between 2 and 4 GiB (#29).
    private static let fileKeys: [URLResourceKey] = []

    private static func fileType(_ url: URL) -> FileAttributeType? {
        let path = url.path.replacingOccurrences(of: "/", with: #"\"#)
        let name = path.dropFirst().hasPrefix(":") ? #"\\?\"# + path : path
        let flags = name.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
        guard flags != DWORD.max, flags & DWORD(FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DEVICE) == 0 else { return nil }
        return flags & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0 ? .typeDirectory : .typeRegular
    }
    #else
    private static let fileKeys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]

    private static func fileType(_ url: URL) -> FileAttributeType? {
        guard let values = try? url.resourceValues(forKeys: Set(fileKeys)), values.isSymbolicLink != true else { return nil }
        if values.isDirectory == true { return .typeDirectory }
        return values.isRegularFile == true ? .typeRegular : nil
    }
    #endif

    private static func walkFolder(_ root: URL, titleKeys: Set<String>, visited: inout Int, found: inout FolderFiles) {
        let fm = FileManager.default
        var queue: [(url: URL, depth: Int)] = [(root, 0)]
        var head = 0

        while head < queue.count && visited < maxWalkVisited {
            let (dir, depth) = queue[head]
            head += 1
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: fileKeys, options: []) else {
                continue
            }
            let sorted = items.sorted { $0.lastPathComponent < $1.lastPathComponent }
            for item in sorted {
                visited += 1
                if visited > maxWalkVisited { break }
                let name = item.lastPathComponent
                if name.hasPrefix(".") { continue }
                guard let type = fileType(item) else { continue }

                if type == .typeDirectory {
                    if depth < maxWalkDepth {
                        queue.append((item, depth + 1))
                    }
                } else if type == .typeRegular {
                    let lower = name.lowercased()
                    if lower == "achievements.toml" {
                        found.tomls.append(item)
                    } else if lower.hasSuffix(".xex") {
                        found.xexs.append(item)
                    } else if lower.hasSuffix(".iso") {
                        if isoMatchesTitles(item, titleKeys: titleKeys) {
                            found.isos.append(item)
                        }
                    } else if lower == "trophy.trp" {
                        found.trps.append(item)
                    }
                }
            }
        }
    }

    private static func isoMatchesTitles(_ url: URL, titleKeys: Set<String>) -> Bool {
        guard !titleKeys.isEmpty else { return false }
        let fileKey = Titles.key(Titles.clean(url.lastPathComponent))
        if !fileKey.isEmpty, titleKeys.contains(fileKey) { return true }
        let parentKey = Titles.key(Titles.clean(url.deletingLastPathComponent().lastPathComponent))
        return !parentKey.isEmpty && titleKeys.contains(parentKey)
    }

    // MARK: - 1a. ReXGlue achievements.toml

    private struct TomlEntry {
        var id: Int?
        var title = ""
        var descriptions: [String] = []
        var imageID: String?
        var iconPath: String?
    }

    private static func loadReXGlueToml(_ url: URL, entries: [Entry]) -> [Int: Data]? {
        guard let raw = readLimited(url, limit: 4 << 20),
              let text = String(data: raw, encoding: .utf8) else { return nil }
        let parsed = parseReXGlueToml(text)
        guard !parsed.isEmpty else { return nil }

        let baseDir = url.deletingLastPathComponent()
        let candidates = parsed.map { item in
            Candidate(nativeID: item.id, title: item.title, descriptions: item.descriptions, payload: item)
        }
        guard let pairs = match(entries, candidates: candidates, confirmNativeID: true) else { return nil }

        var images: [Int: Data] = [:]
        var total = 0
        for (entryID, item) in pairs {
            if let iconURL = resolveTomlIcon(item, in: baseDir),
               let data = readLimited(iconURL, limit: min(maxLocalImageBytes, maxTotalBytes - total)),
               XboxGame.isImage(data) {
                images[entryID] = data
                total += data.count
            }
        }
        return images.isEmpty ? nil : images
    }

    private static func parseReXGlueToml(_ text: String) -> [TomlEntry] {
        var results: [TomlEntry] = []
        var current: TomlEntry?
        var inAchievements = false

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = stripTomlComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("[") {
                if let item = current { results.append(item); current = nil }
                if line == "[[achievements]]" {
                    inAchievements = true
                    current = TomlEntry()
                } else {
                    inAchievements = false
                }
                continue
            }
            guard inAchievements, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "id":
                current?.id = parseTomlInt(val)
            case "name", "label", "title":
                if let s = parseTomlString(val), !s.isEmpty, current?.title.isEmpty == true {
                    current?.title = s
                }
            case "description", "desc", "unachieved", "locked_description":
                if let s = parseTomlString(val), !s.isEmpty {
                    current?.descriptions.append(s)
                }
            case "image_id":
                if let n = parseTomlInt(val) {
                    current?.imageID = String(n)
                } else if let s = parseTomlString(val), !s.isEmpty {
                    current?.imageID = s
                }
            case "icon_path":
                if let s = parseTomlString(val), !s.isEmpty {
                    current?.iconPath = s
                }
            default:
                break
            }
        }
        if let item = current { results.append(item) }
        return results
    }

    private static func stripTomlComment(_ line: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        for (idx, ch) in line.enumerated() {
            if inDouble {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else {
                if ch == "\"" { inDouble = true }
                else if ch == "'" { inSingle = true }
                else if ch == "#" {
                    return String(line.prefix(idx))
                }
            }
        }
        return line
    }

    private static func parseTomlInt(_ raw: String) -> Int? {
        let s = raw.replacingOccurrences(of: "_", with: "")
        if s.hasPrefix("0x") || s.hasPrefix("0X") { return Int(s.dropFirst(2), radix: 16) }
        return Int(s)
    }

    private static func parseTomlString(_ raw: String) -> String? {
        guard raw.count >= 2 else { return nil }
        if raw.hasPrefix("'"), raw.hasSuffix("'") {
            return String(raw.dropFirst().dropLast())
        }
        guard raw.hasPrefix("\""), raw.hasSuffix("\"") else { return nil }
        var out = ""
        var escaped = false
        for ch in raw.dropFirst().dropLast() {
            if escaped {
                switch ch {
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "\\": out.append("\\")
                case "\"": out.append("\"")
                default: out.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func resolveTomlIcon(_ item: TomlEntry, in baseDir: URL) -> URL? {
        let relPath: String
        if let iconPath = item.iconPath {
            relPath = iconPath.replacingOccurrences(of: "\\", with: "/")
        } else if let imageID = item.imageID, isSafeFilename(imageID) {
            relPath = "icons/\(imageID).png"
        } else {
            return nil
        }
        guard !relPath.isEmpty, !relPath.hasPrefix("/"), !relPath.contains(":") else { return nil }
        let parts = relPath.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(".."), !parts.contains(".") else { return nil }

        let baseStd = baseDir.standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = baseDir.appendingPathComponent(relPath).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath().path
        let prefix = baseStd.hasSuffix("/") ? baseStd : baseStd + "/"
        guard resolved.hasPrefix(prefix) else { return nil }
        return candidate
    }

    // MARK: - 1b. Xbox 360 matching

    private static func matchXbox(_ list: [XboxGame.Achievement], entries: [Entry]) -> [Int: Data]? {
        let candidates = list.map { ach in
            Candidate(nativeID: ach.id, title: ach.title, descriptions: [ach.description, ach.unachieved], payload: ach.image)
        }
        guard let pairs = match(entries, candidates: candidates, confirmNativeID: true) else { return nil }
        var images: [Int: Data] = [:]
        for (entryID, data) in pairs {
            if let data, data.count <= maxLocalImageBytes, XboxGame.isImage(data) {
                images[entryID] = data
            }
        }
        return images.isEmpty ? nil : images
    }

    // MARK: - 1c. PS3 TROPHY.TRP & Source 2: RPCS3 installed trophy sets

    private static let ps3MetadataNames = ["TROP_01.SFM", "TROP_18.SFM", "TROP.SFM", "TROPCONF.SFM"]  // TROPCONF has no names inside a TROPHY.TRP

    private static func loadTRP(_ url: URL, entries: [Entry]) -> [Int: Data]? {
        guard let data = PS3File.read(url, limit: 64 << 20),
              let archive = PS3File.Archive(data),
              let meta = ps3MetadataNames.lazy.compactMap({ archive[$0].flatMap(TrophyMetadata.parse) }).first else {
            return nil
        }
        let candidates = meta.entries.map { t in
            Candidate(nativeID: t.id, title: t.name, descriptions: [t.detail], payload: t.id)
        }
        guard let pairs = match(entries, candidates: candidates, confirmNativeID: true) else { return nil }
        var images: [Int: Data] = [:]
        for (entryID, trophyID) in pairs {
            let iconName = "TROP\(pad3(trophyID)).PNG"
            if let png = archive[iconName], png.count <= maxLocalImageBytes, XboxGame.isImage(png) {
                images[entryID] = png
            }
        }
        return images.isEmpty ? nil : images
    }

    private static func findInRPCS3(_ request: Request, trophiesDir: URL) -> [Int: Data]? {
        let fm = FileManager.default
        guard let sets = try? fm.contentsOfDirectory(at: trophiesDir, includingPropertiesForKeys: fileKeys, options: []) else {
            return nil
        }
        for setDir in sets.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(2000) {
            let name = setDir.lastPathComponent
            if name.hasPrefix(".") { continue }
            guard fileType(setDir) == .typeDirectory else { continue }
            guard let meta = ps3MetadataNames.lazy.compactMap({
                readLimited(setDir.appendingPathComponent($0), limit: 2 << 20).flatMap(TrophyMetadata.parse)
            }).first else { continue }

            let candidates = meta.entries.map { t in
                Candidate(nativeID: t.id, title: t.name, descriptions: [t.detail], payload: t.id)
            }
            guard let pairs = match(request.entries, candidates: candidates, confirmNativeID: true) else { continue }
            var images: [Int: Data] = [:]
            var total = 0
            for (entryID, trophyID) in pairs {
                let iconURL = setDir.appendingPathComponent("TROP\(pad3(trophyID)).PNG")
                if let png = readLimited(iconURL, limit: min(maxLocalImageBytes, maxTotalBytes - total)), XboxGame.isImage(png) {
                    images[entryID] = png
                    total += png.count
                }
            }
            if !images.isEmpty { return images }
        }
        return nil
    }

    private static func pad3(_ n: Int) -> String {
        let s = String(n)
        return s.count >= 3 ? s : String(repeating: "0", count: 3 - s.count) + s
    }

    // MARK: - Source 3: RetroAchievements

    private static func raConsoleID(_ code: String) -> Int? {
        let lower = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if let c = Consoles.forFolder(lower) { return c.id }
        switch lower {
        case "ds": return 18
        case "s32x": return 10
        default: return nil
        }
    }

    private struct NetworkResult {
        var images: [Int: Data] = [:]
        var failed = false
    }

    private static func findInRA(_ request: Request,
                                 titleKeys: Set<String>,
                                 consoleID: Int,
                                 ra: any RAProviding,
                                 transport: any HTTPTransport,
                                 deadline: ContinuousClock.Instant) async -> NetworkResult {
        guard !titleKeys.isEmpty else { return NetworkResult() }
        let listOutcome = await runTimed(deadline: deadline) { try await ra.gameList(consoleId: consoleID) }
        guard case .value(let games) = listOutcome else {
            return NetworkResult(images: [:], failed: true)
        }

        // Order matching games by title priority, preferring base games over subsets.
        let orderedKeys = request.titles.map { Titles.keys($0) }.filter { !$0.isEmpty }
        let matchingGames = games.compactMap { game -> (rank: Int, isSubset: Bool, game: RAGameListEntry)? in
            guard game.numAchievements > 0 else { return nil }
            let gKeys = Titles.keys(game.title)
            guard let rank = orderedKeys.firstIndex(where: { !$0.isDisjoint(with: gKeys) }) else { return nil }
            return (rank, Titles.subsetName(game.title) != nil, game)
        }.sorted { a, b in
            if a.isSubset != b.isSubset { return !a.isSubset }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.game.id < b.game.id
        }

        var failed = false
        for item in matchingGames.prefix(3) {
            if ContinuousClock.now >= deadline { failed = true; break }
            let progOutcome = await runTimed(deadline: deadline) { try await ra.gameProgress(gameId: item.game.id) }
            guard case .value(let progress) = progOutcome else {
                failed = true
                continue
            }
            let candidates = progress.achievements.map { ach in
                Candidate(nativeID: nil, title: ach.title, descriptions: [ach.description], payload: ach.badgeName)
            }
            guard let pairs = match(request.entries, candidates: candidates, confirmNativeID: false) else { continue }
            let targets: [(Int, URL)] = pairs.compactMap { entryID, badge in
                guard isSafeFilename(badge),
                      let url = URL(string: "https://media.retroachievements.org/Badge/\(badge).png") else { return nil }
                return (entryID, url)
            }
            let dl = await downloadImages(targets, transport: transport, deadline: deadline)
            if !dl.images.isEmpty {
                return NetworkResult(images: dl.images, failed: failed || dl.failed)
            }
            if dl.failed { failed = true }
        }
        return NetworkResult(images: [:], failed: failed)
    }

    // MARK: - Source 4: Steam

    private struct SteamSearchResponse: Decodable {
        struct Item: Decodable {
            var type: String?
            var id: Int
            var name: String
        }
        var items: [Item]?
    }

    private struct SteamAchievementsResponse: Decodable {
        struct Inner: Decodable {
            var achievements: [Achievement]?
        }
        struct Achievement: Decodable {
            var localized_name: String?
            var localized_desc: String?
            var icon: String?
        }
        var response: Inner?
    }

    private static let steamEditionSuffixes = [
        "the definitive edition", "definitive edition",
        "hd remastered", "hd remaster",
        "remastered edition", "remastered", "remaster",
        "hd edition", "hd",
        "the complete edition", "complete edition",
        "enhanced edition", "special edition", "ultimate edition",
        "game of the year edition", "goty edition",
        "director's cut", "directors cut",
    ]

    private static func stripEditionSuffixes(_ title: String) -> String {
        var s = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let seps = CharacterSet(charactersIn: " :-–—,™®©")
        for _ in 0..<2 {
            let lower = s.lowercased().trimmingCharacters(in: seps)
            var matched = false
            for suffix in steamEditionSuffixes {
                if lower.hasSuffix(suffix), lower.count > suffix.count {
                    let cutIdx = lower.index(lower.endIndex, offsetBy: -suffix.count)
                    let before = lower[..<cutIdx]
                    if let last = before.unicodeScalars.last, seps.contains(last) {
                        s = String(before).trimmingCharacters(in: seps)
                        matched = true
                        break
                    }
                }
            }
            if !matched { break }
        }
        return s
    }

    private static func steamCandidateRank(_ candidateName: String, titleKeys: Set<String>) -> Int? {
        let exact = Titles.key(candidateName)
        if !exact.isEmpty, titleKeys.contains(exact) { return 0 }
        let stripped = Titles.key(stripEditionSuffixes(candidateName))
        if !stripped.isEmpty, titleKeys.contains(stripped) { return 1 }
        return nil
    }

    private static func findInSteam(_ request: Request,
                                    titleKeys: Set<String>,
                                    transport: any HTTPTransport,
                                    deadline: ContinuousClock.Instant) async -> NetworkResult {
        var seenTerms = Set<String>()
        var seenApps = Set<Int>()
        var failed = false

        for rawTitle in request.titles {
            let term = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seenTerms.insert(term.lowercased()).inserted else { continue }
            if ContinuousClock.now >= deadline { failed = true; break }
            guard let searchURL = steamSearchURL(term: term) else { continue }

            let searchRes = await fetchHTTP(searchURL, transport: transport, deadline: deadline)
            guard case .ok(let searchData) = searchRes else {
                if case .failed = searchRes { failed = true }
                if ContinuousClock.now >= deadline { break }
                continue
            }
            guard let parsedSearch = try? JSONDecoder().decode(SteamSearchResponse.self, from: searchData) else {
                failed = true
                continue
            }

            let candidates = (parsedSearch.items ?? []).compactMap { item -> (rank: Int, id: Int)? in
                guard item.type == nil || item.type == "app",
                      let rank = steamCandidateRank(item.name, titleKeys: titleKeys) else { return nil }
                return (rank, item.id)
            }.sorted { $0.rank < $1.rank }

            for app in candidates.prefix(4) {
                guard seenApps.insert(app.id).inserted else { continue }
                if ContinuousClock.now >= deadline { failed = true; break }
                guard let achURL = URL(string: "https://api.steampowered.com/IPlayerService/GetGameAchievements/v1/?appid=\(app.id)&language=english") else {
                    continue
                }
                let achRes = await fetchHTTP(achURL, transport: transport, deadline: deadline)
                guard case .ok(let achData) = achRes else {
                    if case .failed = achRes { failed = true }
                    if ContinuousClock.now >= deadline { break }
                    continue
                }
                guard let parsedAch = try? JSONDecoder().decode(SteamAchievementsResponse.self, from: achData) else {
                    failed = true
                    continue
                }
                let list = parsedAch.response?.achievements ?? []
                guard !list.isEmpty else { continue }

                let achCandidates = list.map { a in
                    Candidate(nativeID: nil,
                              title: a.localized_name ?? "",
                              descriptions: [a.localized_desc ?? ""],
                              payload: a.icon ?? "")
                }
                guard let pairs = match(request.entries, candidates: achCandidates, confirmNativeID: false) else { continue }
                let targets: [(Int, URL)] = pairs.compactMap { entryID, icon in
                    guard isSafeFilename(icon),
                          let url = URL(string: "https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/\(app.id)/\(icon)") else {
                        return nil
                    }
                    return (entryID, url)
                }
                let dl = await downloadImages(targets, transport: transport, deadline: deadline)
                if !dl.images.isEmpty {
                    return NetworkResult(images: dl.images, failed: failed || dl.failed)
                }
                if dl.failed { failed = true }
            }
        }
        return NetworkResult(images: [:], failed: failed)
    }

    private static func steamSearchURL(term: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let encoded = term.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://store.steampowered.com/api/storesearch/?cc=us&l=en&term=\(encoded)")
    }

    // MARK: - Bounded concurrent downloader & deadline helpers

    private enum TimedOutcome<T: Sendable>: Sendable {
        case value(T)
        case failed
    }

    private enum HTTPOutcome: Sendable {
        case ok(Data)
        case notFound
        case failed
    }

    private static func remainingNanos(until deadline: ContinuousClock.Instant) -> UInt64? {
        let now = ContinuousClock.now
        guard now < deadline else { return nil }
        let d = now.duration(to: deadline)
        let secs = max(0, d.components.seconds)
        let attos = max(0, d.components.attoseconds)
        return UInt64(secs) * 1_000_000_000 + UInt64(attos / 1_000_000_000)
    }

    private final class SingleWaitState<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<TimedOutcome<T>, Never>?
        private var task: Task<Void, Never>?
        private var done = false

        init(_ cont: CheckedContinuation<TimedOutcome<T>, Never>) { self.cont = cont }

        func attach(_ task: Task<Void, Never>) {
            let cancel = lock.withLock {
                if done { return true }
                self.task = task
                return false
            }
            if cancel { task.cancel() }
        }

        func finish(_ outcome: TimedOutcome<T>) {
            let pending: (CheckedContinuation<TimedOutcome<T>, Never>, Task<Void, Never>?)? = lock.withLock {
                guard !done, let c = cont else { return nil }
                done = true
                cont = nil
                let t = task
                task = nil
                return (c, t)
            }
            if let (c, t) = pending {
                t?.cancel()
                c.resume(returning: outcome)
            }
        }
    }

    private static func runTimed<T: Sendable>(deadline: ContinuousClock.Instant,
                                              _ work: @escaping @Sendable () async throws -> T) async -> TimedOutcome<T> {
        guard let nanos = remainingNanos(until: deadline) else { return .failed }
        return await withCheckedContinuation { cont in
            let state = SingleWaitState<T>(cont)
            let timer = Task {
                try? await Task.sleep(nanoseconds: max(1, nanos))
                guard !Task.isCancelled else { return }
                state.finish(.failed)
            }
            let job = Task {
                do {
                    let v = try await work()
                    timer.cancel()
                    state.finish(.value(v))
                } catch {
                    timer.cancel()
                    state.finish(.failed)
                }
            }
            state.attach(job)
        }
    }

    private static func fetchHTTP(_ url: URL,
                                  transport: any HTTPTransport,
                                  deadline: ContinuousClock.Instant) async -> HTTPOutcome {
        let res = await runTimed(deadline: deadline) { try await transport.get(url) }
        guard case .value(let (data, status)) = res else { return .failed }
        if status == 200 { return .ok(data) }
        if status == 404 { return .notFound }
        return .failed
    }

    private final class DownloadPoolState: @unchecked Sendable {
        private let lock = NSLock()
        private let targets: [(Int, URL)]
        private let transport: any HTTPTransport
        private var nextIndex = 0
        private var active = 0
        private var tasks: [Task<Void, Never>] = []
        private var images: [Int: Data] = [:]
        private var failed = false
        private var finished = false
        private var cont: CheckedContinuation<NetworkResult, Never>?
        private var timer: Task<Void, Never>?

        init(targets: [(Int, URL)], transport: any HTTPTransport, cont: CheckedContinuation<NetworkResult, Never>) {
            self.targets = targets
            self.transport = transport
            self.cont = cont
        }

        func start(nanos: UInt64) {
            let timerTask = Task { [self] in
                try? await Task.sleep(nanoseconds: max(1, nanos))
                guard !Task.isCancelled else { return }
                timeout()
            }
            lock.withLock { timer = timerTask }
            let initial = min(RecompPictures.maxDownloadConcurrency, targets.count)
            for _ in 0..<initial { launchNext() }
        }

        private func launchNext() {
            let item: (Int, URL)? = lock.withLock {
                guard !finished, nextIndex < targets.count else { return nil }
                let pair = targets[nextIndex]
                nextIndex += 1
                active += 1
                return pair
            }
            guard let (entryID, url) = item else { return }
            let task = Task { [self] in
                var gotImage: Data?
                var transientFailure = false
                do {
                    let (data, status) = try await transport.get(url)
                    if status == 200 {
                        if data.count <= RecompPictures.maxDownloadBytes && XboxGame.isImage(data) {
                            gotImage = data
                        }
                    } else if status != 404 {
                        transientFailure = true
                    }
                } catch {
                    transientFailure = true
                }
                completeOne(entryID: entryID, image: gotImage, transientFailure: transientFailure)
            }
            let cancel = lock.withLock {
                if finished { return true }
                tasks.append(task)
                return false
            }
            if cancel { task.cancel() }
        }

        private func completeOne(entryID: Int, image: Data?, transientFailure: Bool) {
            enum Action { case next, done(NetworkResult, CheckedContinuation<NetworkResult, Never>, Task<Void, Never>?) }
            let action: Action? = lock.withLock {
                guard !finished else { return nil }
                if let image { images[entryID] = image }
                if transientFailure { failed = true }
                active -= 1
                if nextIndex < targets.count {
                    return .next
                }
                if active == 0, let c = cont {
                    finished = true
                    cont = nil
                    let t = timer
                    timer = nil
                    tasks.removeAll()
                    return .done(NetworkResult(images: images, failed: failed), c, t)
                }
                return nil
            }
            switch action {
            case .next:
                launchNext()
            case .done(let result, let c, let t):
                t?.cancel()
                c.resume(returning: result)
            case nil:
                break
            }
        }

        private func timeout() {
            let pending: ([Task<Void, Never>], NetworkResult, CheckedContinuation<NetworkResult, Never>)? = lock.withLock {
                guard !finished, let c = cont else { return nil }
                finished = true
                failed = true
                cont = nil
                timer = nil
                let running = tasks
                tasks.removeAll()
                return (running, NetworkResult(images: images, failed: true), c)
            }
            if let (running, result, c) = pending {
                for task in running { task.cancel() }
                c.resume(returning: result)
            }
        }
    }

    private static func downloadImages(_ targets: [(Int, URL)],
                                       transport: any HTTPTransport,
                                       deadline: ContinuousClock.Instant) async -> NetworkResult {
        guard !targets.isEmpty else { return NetworkResult() }
        guard let nanos = remainingNanos(until: deadline) else { return NetworkResult(images: [:], failed: true) }
        return await withCheckedContinuation { cont in
            let pool = DownloadPoolState(targets: targets, transport: transport, cont: cont)
            pool.start(nanos: nanos)
        }
    }

    // MARK: - Utilities

    private static func readLimited(_ url: URL, limit: Int) -> Data? {
        // Opening a named pipe would wait forever.
        guard fileType(url) == .typeRegular,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0, size <= UInt64(limit),
              (try? handle.seek(toOffset: 0)) != nil,
              let data = try? handle.read(upToCount: Int(size)), data.count == Int(size) else { return nil }
        return data
    }

    private static func isSafeFilename(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 128, !s.contains(".."), s != "." else { return false }
        return s.utf8.allSatisfy { c in
            (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 46 || c == 95 || c == 45
        }
    }
}
