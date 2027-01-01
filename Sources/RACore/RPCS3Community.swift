import Foundation

/// How well RPCS3 runs a game, and where people talk about it: an entry of RPCS3's compatibility list.
struct PS3Listing: Codable, Equatable {
    var status, date: String?
    var thread, wiki: Int?

    /// The entry for exactly this serial, or an empty one: for a serial it doesn't know, rpcs3.net answers with a similar game.
    /// nil when this isn't the list (an error, or the page a bot check shows).
    init?(_ data: Data, serial: String) {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = list["return_code"] as? Int, code >= 0 else { return nil }
        let entry = (list["results"] as? [String: Any])?[serial] as? [String: Any]
        self.init(status: entry?["status"] as? String, date: entry?["date"] as? String, thread: entry?["thread"] as? Int, wiki: entry?["wiki-id"] as? Int)
    }

    init(status: String? = nil, date: String? = nil, thread: Int? = nil, wiki: Int? = nil) {
        self.status = status; self.date = date; self.thread = thread; self.wiki = wiki
    }
}

/// The names in the compatibility list RPCS3 keeps on this computer: plain English ones, which SteamGridDB knows, where the games' own
/// can be Japanese or spelled in their own way ("NINJA GAIDEN Σ2"). Kept in memory: reading megabytes of it takes about a second.
final class PS3Titles: @unchecked Sendable {
    private let lock = NSLock()
    private var saved: Date?, path = "", names = [String: String]()

    func load(_ directory: URL) -> Self {
        let file = directory.appendingPathComponent("GuiConfigs/compat_database.dat")
        let date = LocalFile.modified(file.path)
        lock.withLock {
            guard path != file.path || saved != date else { return }
            (path, saved, names) = (file.path, date, [:])
            guard date != nil, let data = PS3File.read(file, limit: 64 << 20), let list = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let games = list["results"] as? [String: [String: Any]] else { return }
            var western = [Int: String]()  // a game's wiki page → its American or European name
            for (serial, game) in games.sorted(by: { $0.key < $1.key }) {
                guard let title = game["title"] as? String, !title.isEmpty else { continue }
                names[serial] = title
                if let wiki = game["wiki-id"] as? Int, wiki > 0, Self.isWestern(serial), western[wiki] == nil { western[wiki] = title }
            }
            for (serial, game) in games where !Self.isWestern(serial) {
                if let wiki = game["wiki-id"] as? Int, let title = western[wiki] { names[serial] = title }
            }
        }
        return self
    }

    func name(_ serial: String) -> String? { lock.withLock { names[serial] } }

    private static func isWestern(_ serial: String) -> Bool { ["U", "E"].contains(serial.dropFirst(2).prefix(1)) }
}

/// `at`/`day`: when the status was last set. `stale`: rpcs3.net hasn't been asked in a week.
struct PS3About: Codable, Equatable {
    var status: String?
    var at: Int?
    var day, url, forumURL, wikiURL: String?
    var stale: Bool
}

extension BridgeHandler {
    struct PS3AboutParams: Decodable { var shortcut: ShortcutInfo; var fetch: Bool }
    struct PS3PictureParams: Decodable { var shortcut: ShortcutInfo; var index: Int }

    /// From the last answer of rpcs3.net, which only `fetch` asks again. Without one from this week, the status comes from the list RPCS3
    /// keeps on this computer: megabytes of it, so not on every visit.
    func ps3About(_ p: PS3AboutParams) async -> PS3About {
        guard let provider = ps3Provider(p.shortcut, detected: detectedRPCS3) else { return PS3About(stale: false) }
        let serial = provider.game.serial, key = "rpcs3-" + serial
        var saved = cache?.get(key, as: PS3Listing.self)
        if p.fetch, let url = URL(string: "https://rpcs3.net/compatibility?api=v1&g=\(serial)"),
           let (data, code) = try? await rpcs3.get(url), code == 200, let listing = PS3Listing(data, serial: serial) {
            cache?.put(key, listing)
            saved = (listing, Date())
        }
        let stale = saved.map { Date().timeIntervalSince($0.savedAt) > 7 * 86_400 } ?? true
        var shown = saved?.value
        if stale, let list = PS3File.read(provider.library.directory.appendingPathComponent("GuiConfigs/compat_database.dat"), limit: 64 << 20),
           let local = PS3Listing(list, serial: serial), local.status != nil { shown = local }
        let day = shown?.date.flatMap(Self.ps3Day)
        func link(_ id: Int?, _ prefix: String, _ suffix: String = "") -> String? { id.flatMap { $0 > 0 ? prefix + String($0) + suffix : nil } }
        return PS3About(status: shown?.status, at: day.map { Int($0.timeIntervalSince1970) }, day: day.map(PanelBuilder.dayText(.current, .current)),
                        url: shown?.status.map { _ in "https://rpcs3.net/compatibility?g=\(serial)" },
                        forumURL: link(saved?.value.thread, "https://forums.rpcs3.net/thread-", ".html"),
                        wikiURL: link(saved?.value.wiki, "https://wiki.rpcs3.net/index.php?curid="),
                        stale: stale)
    }

    private static func ps3Day(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.date(from: text)
    }

    /// 0: the game's own background picture. 1 to 4: the user's newest screenshots of it, which RPCS3 files by serial.
    func ps3Picture(_ p: PS3PictureParams) -> String? {
        guard (0...4).contains(p.index), let provider = ps3Provider(p.shortcut, detected: detectedRPCS3) else { return nil }
        func picture(_ url: URL) -> String? { PS3File.png(PS3File.read(url, limit: 8 << 20)) }
        if p.index == 0 { return picture(provider.game.root.appendingPathComponent("PIC1.PNG")) }
        let folder = provider.library.directory.appendingPathComponent("screenshots/" + provider.game.serial)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let newest = names.filter { ($0 as NSString).pathExtension.lowercased() == "png" }
            .map { name -> (URL, Date) in
                let url = folder.appendingPathComponent(name)
                return (url, LocalFile.modified(url.path) ?? .distantPast)
            }
            .sorted { $0.1 > $1.1 }
        return newest.lazy.compactMap { picture($0.0) }.dropFirst(p.index - 1).first
    }
}
