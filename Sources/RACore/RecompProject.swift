import Foundation

struct RecompAbout: Codable, Equatable {
    struct Event: Codable, Equatable { var kind: String; var version: String?; var at: Int; var day: String }          // kind: "installed" or "updated"
    struct Update: Codable, Equatable { var version, title, text: String; var at: Int; var day, url: String }          // newest first, at most 5
    struct Picture: Codable, Equatable { var url, caption: String }                                                    // at most 8
    var name: String?            // "Super Odyssey PC Recomp"
    var version: String?         // installed version
    var history: [Event]
    var minutes: Int?            // from played_secs, rounded down; nil when absent
    var lastPlayed: Int?         // unix seconds; nil when 0 or absent
    var repoURL, releasesURL, issuesURL, guideURL: String?
    var updates: [Update]
    var pictures: [Picture]
    var stale: Bool              // GitHub hasn't been asked in a day
}

extension BridgeHandler {
    struct RecompAboutParams: Decodable { var shortcut: ShortcutInfo; var fetch: Bool }

    func recompAbout(_ p: RecompAboutParams) async -> RecompAbout? {
        guard let match = recompMatch(p.shortcut) else { return nil }
        let about = await RecompProject.about(dataDirectory: match.dataDirectory, gameID: match.id,
                                              cache: cache, transport: rpcs3, fetch: p.fetch)
        recompLinks.add(about)
        return about
    }
}

enum RecompProject {
    static let freshAge: TimeInterval = 86_400
    static let retryPause: TimeInterval = 600
    static let responseLimit = 2 << 20
    static let updateLimit = 5
    static let pictureLimit = 8
    static let maxTextLength = 280
    static let maxTitleLength = 80
    static let maxCaptionLength = 120
    static let maxEntries = 50
    static let maxContentLength = 131_072
    static let maxFieldLength = 4_096

    static let skippedHeadings: Set<String> = [
        "new", "what's new", "whats new", "what's changed", "whats changed",
        "changelog", "full changelog", "fixes", "bug fixes", "bugfixes",
        "downloads", "download", "changes", "features", "improvements",
        "highlights", "notes", "release notes", "other", "misc",
        "known issues", "assets", "checksums", "sha256", "installation", "install",
        "how to update", "updating", "how to install",
    ]
    static let skippedSections: Set<String> = [
        "how to update", "updating", "how to install", "installation", "install",
        "downloads", "download", "assets", "checksums", "sha256",
    ]
    static let bannedPictureTerms = [
        "badge", "shield", "logo", "icon", "banner", "button",
        "star-history", "installer", "sponsor", "donate", "flag",
        "buymeacoffee", "buy me a coffee",
    ]
    static let bannedPicturePrefixes = ["nav_", "nav-", "support_", "support-"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
    static let genericCaptions: Set<String> = [
        "image", "img", "screenshot", "screen shot", "picture", "photo",
        "preview", "media", "attachment", "alt", "figure", "fig", "untitled", "readme",
    ]
    static let abbrevSuffixes = ["e.g.", "i.e.", "vs.", "etc.", "dr.", "mr.", "mrs.", "ms.", "st.", "jr.", "sr."]

    struct SavedUpdate: Codable, Sendable {
        var version, title, text: String
        var at: Int
        var url: String
    }

    private struct CachedAbout: Codable, Sendable {
        var updates: [SavedUpdate]?
        var pictures: [RecompAbout.Picture]?
        var freshAt: Date?
        var retryAfter: Date?
    }

    static func about(dataDirectory: URL,
                      gameID: String,
                      cache: DiskCache?,
                      transport: any HTTPTransport,
                      fetch: Bool,
                      now: @escaping @Sendable () -> Date = { Date() }) async -> RecompAbout {
        let libURL = dataDirectory.appendingPathComponent("library.json")
        await RecompLauncher.waitUntilSettled { [libURL.path: LocalFile.modified(libURL.path)] }
        let entry = loadEntry(url: libURL, gameID: gameID)
        let formatDay = PanelBuilder.dayText(.current, .current)

        let version = nonEmpty(entry?.version) ?? nonEmpty(entry?.tag).map(stripLeadingV)
        let installedAt = entry?.installedAt.flatMap { $0 > 0 ? $0 : nil }
        let updatedAt = entry?.updatedAt.flatMap { $0 > 0 ? $0 : nil }
        let wasUpdated = updatedAt.map { u in installedAt.map { u > $0 + 600 } ?? true } ?? false

        var history = [RecompAbout.Event]()
        if let u = updatedAt, wasUpdated {
            history.append(.init(kind: "updated", version: version, at: u, day: formatDay(Date(timeIntervalSince1970: TimeInterval(u)))))
        }
        if let i = installedAt {
            history.append(.init(kind: "installed", version: wasUpdated ? nil : version, at: i, day: formatDay(Date(timeIntervalSince1970: TimeInterval(i)))))
        }
        let minutes = entry?.playedSecs.map { $0 / 60 }
        let lastPlayed = entry?.lastPlayed.flatMap { $0 > 0 ? $0 : nil }

        guard let rawRepo = entry?.repo, let repo = RecompNames.validRepo(rawRepo) else {
            return RecompAbout(name: nonEmpty(entry?.name), version: version, history: history, minutes: minutes, lastPlayed: lastPlayed,
                               repoURL: nil, releasesURL: nil, issuesURL: nil, guideURL: nil, updates: [], pictures: [], stale: false)
        }

        let repoBase = "https://github.com/\(repo.owner)/\(repo.name)"
        let key = "recomp-about-\(repo.owner.lowercased())~\(repo.name.lowercased())"
        var saved = cache?.get(key, as: CachedAbout.self)?.value
        let currentTime = now()
        let paused = saved?.retryAfter.map { currentTime < $0 } ?? false

        if fetch && !paused {
            async let atomResult = fetchReleases(owner: repo.owner, name: repo.name, transport: transport)
            async let readmeResult = fetchPictures(owner: repo.owner, name: repo.name, transport: transport)
            let (updates, pictures) = await (atomResult, readmeResult)
            var next = saved ?? CachedAbout()
            if let updates { next.updates = updates }
            if let pictures { next.pictures = pictures }
            if updates != nil && pictures != nil {
                next.freshAt = now()
                next.retryAfter = nil
            } else {
                next.freshAt = nil
                next.retryAfter = now().addingTimeInterval(retryPause)
            }
            cache?.put(key, next, savedAt: now())
            saved = next
        }

        let fresh = saved?.freshAt.map { now().timeIntervalSince($0) < freshAge } ?? false
        let updates = (saved?.updates ?? []).map { u in
            RecompAbout.Update(version: u.version, title: u.title, text: u.text, at: u.at,
                               day: formatDay(Date(timeIntervalSince1970: TimeInterval(u.at))), url: u.url)
        }
        return RecompAbout(name: nonEmpty(entry?.name), version: version, history: history, minutes: minutes, lastPlayed: lastPlayed,
                           repoURL: repoBase, releasesURL: repoBase + "/releases", issuesURL: repoBase + "/issues",
                           guideURL: repoBase + "#readme", updates: updates, pictures: saved?.pictures ?? [], stale: !fresh)
    }

    /// The launcher's own count, for Steam's play bar.
    static func played(dataDirectory: URL, gameID: String) async -> (minutes: Int?, last: Int?) {
        let url = dataDirectory.appendingPathComponent("library.json")
        await RecompLauncher.waitUntilSettled { [url.path: LocalFile.modified(url.path)] }
        let entry = loadEntry(url: url, gameID: gameID)
        return (entry?.playedSecs.map { $0 / 60 }, entry?.lastPlayed.flatMap { $0 > 0 ? $0 : nil })
    }

    // MARK: - Local library.json decoding

    private struct Soft<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: any Decoder) throws { value = try? decoder.singleValueContainer().decode(T.self) }
    }

    private struct FlexInt: Decodable {
        let value: Int
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            let number = (try? c.decode(Int.self))
                ?? (try? c.decode(Double.self)).flatMap { d -> Int? in
                    guard d.isFinite, d >= 0, d <= Double(UInt32.max) else { return nil }
                    return Int(exactly: d.rounded(.down))
                }
                ?? (try? c.decode(String.self)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let number, (0...Int(UInt32.max)).contains(number) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid number")
            }
            value = number
        }
    }

    private struct RawEntry: Decodable {
        var id, name, repo, tag, version: String?
        var installedAt, updatedAt, playedSecs, lastPlayed: Int?

        enum CodingKeys: String, CodingKey {
            case id, name, repo, tag, version
            case installedAt = "installed_at", updatedAt = "updated_at"
            case playedSecs = "played_secs", lastPlayed = "last_played"
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func str(_ k: CodingKeys) -> String? { (try? c.decodeIfPresent(Soft<String>.self, forKey: k))??.value }
            func int(_ k: CodingKeys) -> Int? { (try? c.decodeIfPresent(Soft<FlexInt>.self, forKey: k))??.value?.value }
            id = str(.id); name = str(.name); repo = str(.repo); tag = str(.tag); version = str(.version)
            installedAt = int(.installedAt); updatedAt = int(.updatedAt)
            playedSecs = int(.playedSecs); lastPlayed = int(.lastPlayed)
        }
    }

    private struct RawLibrary: Decodable {
        var installed: [String: RawEntry]
        enum CodingKeys: String, CodingKey { case installed }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let map = (try? c.decodeIfPresent(Soft<[String: Soft<RawEntry>]>.self, forKey: .installed))??.value ?? [:]
            installed = map.compactMapValues(\.value)
        }
    }

    private static func loadEntry(url: URL, gameID: String) -> RawEntry? {
        guard let data = PS3File.read(url, limit: 16 << 20),
              let library = try? JSONDecoder().decode(RawLibrary.self, from: data),
              let entry = library.installed[gameID],
              entry.id == nil || entry.id == gameID else { return nil }
        return entry
    }

    // MARK: - Network fetch

    private static func fetchReleases(owner: String, name: String, transport: any HTTPTransport) async -> [SavedUpdate]? {
        guard let url = URL(string: "https://github.com/\(owner)/\(name)/releases.atom"),
              let (data, status) = try? await transport.get(url),
              data.count <= responseLimit else { return nil }
        if status == 404 { return [] }
        guard status == 200 else { return nil }
        return parseReleasesAtom(data, owner: owner, name: name)
    }

    private static func fetchPictures(owner: String, name: String, transport: any HTTPTransport) async -> [RecompAbout.Picture]? {
        guard let url = URL(string: "https://raw.githubusercontent.com/\(owner)/\(name)/HEAD/README.md"),
              let (data, status) = try? await transport.get(url),
              data.count <= responseLimit else { return nil }
        if status == 404 { return [] }
        guard status == 200 else { return nil }
        return parseReadmePictures(data, owner: owner, name: name)
    }
}
