import Foundation

extension BridgeHandler {
    struct RecompOptions: Encodable { var path: String?; var custom: Bool? }
    struct RecompSelection: Decodable { var directory: String? }
    struct LocalPoll: Decodable { var shortcut: ShortcutInfo; var start: Bool; var since: Double? }
    struct LocalProgress: Encodable { var appid: UInt32; var unlocked, total: Int; var provider: PanelProvider; var minutes, lastPlayed: Int?; var trophies: Bool? = nil; var recent: [PanelPayload.Row]? = nil }
    struct RecompNameRow: Encodable, Equatable { var appid: UInt32; var gameName, recompName, cleanName: String }

    private struct RecompSettings: Codable { var directory: String? }
    private var recompFile: URL? { folderFile?.deletingLastPathComponent().appendingPathComponent("recomp.json") }

    private func loadRecompSettings() -> RecompSettings {
        guard let data = recompFile.flatMap({ try? Data(contentsOf: $0) }),
              let config = try? JSONDecoder().decode(RecompSettings.self, from: data) else { return RecompSettings() }
        return config
    }

    func configureRecomp(_ selection: RecompSelection) async throws -> SignInResult {
        guard let file = recompFile else { return .init(error: "No settings directory.") }
        let error: String? = try settingsLock.withLock {
            var config = loadRecompSettings()
            if let path = selection.directory {
                if !path.isEmpty {
                    var dir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else {
                        return "Choose RecompLauncher’s data folder."
                    }
                }
                config.directory = path.isEmpty ? nil : path
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(config).write(to: file, options: .atomic)
            return nil
        }
        if let error { return .init(error: error) }
        await recompMonitor.reset()
        return .init()
    }

    private func customRecompDirectory() -> URL? {
        loadRecompSettings().directory.map { URL(fileURLWithPath: $0) }
    }

    func recompMatch(exe: String, launchOptions: String) -> RecompLauncher.Match? {
        let custom = customRecompDirectory()
        if let match = RecompLauncher.parse(exe: exe, launchOptions: launchOptions, home: home, env: environment) {
            if let custom, RecompLauncher.isFolder(custom) {
                return RecompLauncher.Match(id: match.id, dataDirectory: custom, target: match.target)
            }
            return match
        }
        var dirs = [URL]()
        if let custom { dirs.append(custom) }
        if let def = RecompLauncher.defaultDataDirectory(home: home, env: environment) { dirs.append(def) }
        return RecompLauncher.matchDirectExecutable(exe: exe, in: dirs)
    }

    func recompMatch(_ shortcut: ShortcutInfo) -> RecompLauncher.Match? {
        recompMatch(exe: shortcut.exe, launchOptions: shortcut.launchOptions)
    }

    func isRecomp(_ shortcut: ShortcutInfo) -> Bool {
        recompMatch(shortcut) != nil
    }

    func recompProvider(_ shortcut: ShortcutInfo, known: RecompAchievements? = nil) -> RecompAchievements? {
        if let known { return known }
        guard let match = recompMatch(shortcut) else { return nil }
        return RecompAchievements(dataDirectory: match.dataDirectory, gameID: match.id, title: shortcut.name)
    }

    /// With the pictures found earlier. When there are none yet, they're looked for in the background
    /// and pushed to the page once found.
    func withPictures(_ provider: RecompAchievements, _ snapshot: RecompAchievements.Snapshot?, _ shortcut: ShortcutInfo,
                      cooldown: TimeInterval = 0) async -> RecompAchievements {
        guard let cache, let snapshot, let list = snapshot.list, !list.achievements.isEmpty else { return provider }
        var request = RecompPictures.Request(gameID: snapshot.resolved, titles: [shortcut.name], console: list.console ?? "",
                                             entries: list.achievements.map { .init(id: $0.id, title: $0.title, description: $0.description, native: $0.native) }, folders: [])
        var provider = provider
        provider.pictures = RecompPictures.saved(request, cache: cache)
        guard provider.pictures.isEmpty, await recompPictures.begin(request.gameID, cooldown: cooldown) else { return provider }
        let found = provider
        Task.detached(priority: .utility) { [self] in
            var provider = found
            if let game = RecompLauncher.loadLibrary(in: provider.dataDirectory).first(where: { $0.id == provider.gameID }) {
                request.titles += await RecompNames.resolve(games: [game], cache: cache, transport: rpcs3).values + [game.name]
                request.folders.append(URL(fileURLWithPath: game.path))
            }
            request.folders += RecompLauncher.romFolders(in: provider.dataDirectory)
            let updated = await RecompPictures.find(request, cache: cache, transport: rpcs3, ra: services()?.ra, rpcs3Trophies: ps3Trophies)
            let grew = updated.count > provider.pictures.count
            provider.pictures = updated.isEmpty ? provider.pictures : updated
            await recompPictures.end(request.gameID)
            guard !provider.pictures.isEmpty, grew else { return }
            actions.log("info", "\(provider.pictures.count) of \(request.entries.count) achievement pictures found for \(request.gameID)")
            // The shortcut can start another game by now.
            if await recompMonitor.provider(shortcut.appid)?.gameID == provider.gameID { await recompMonitor.replace(provider, shortcut.appid) }
            guard let json = try? Self.encoder.encode(provider.panel(provider.snapshot())) else { return }
            await push("window.__sra.update({\"appid\":\(shortcut.appid),\"payload\":\(String(decoding: json, as: UTF8.self))})")
        }
        return provider
    }

    func recompOptions(shortcuts: [ShortcutLine]) -> RecompOptions? {
        if let custom = customRecompDirectory() {
            return RecompOptions(path: custom.path, custom: true)
        }
        if let dir = RecompLauncher.defaultDataDirectory(home: home, env: environment), RecompLauncher.isFolder(dir) {
            return RecompOptions(path: dir.path, custom: nil)
        }
        for line in shortcuts {
            if let match = RecompLauncher.parse(exe: line.exe, launchOptions: line.launchOptions, home: home, env: environment),
               RecompLauncher.isFolder(match.dataDirectory) {
                return RecompOptions(path: match.dataDirectory.path, custom: nil)
            }
        }
        // A Flatpak or a portable copy, before any of its games are in Steam.
        return RecompLauncher.detect(home: home, env: environment).first { RecompLauncher.isFolder($0.dataDirectory) }
            .map { RecompOptions(path: $0.dataDirectory.path, custom: nil) }
    }

    func recompRows(shortcuts: [ShortcutLine],
                    applicationsDirectories: [URL]? = nil,
                    systemDirectories: [String]? = nil,
                    optDirectory: URL = URL(fileURLWithPath: "/opt"),
                    flatpakRoots: [URL]? = nil,
                    isExecutable: ((String) -> Bool)? = nil) async -> [ScanRow] {
        var sources = [(dataDirectory: URL, target: RecompLauncher.LaunchTarget?)]()
        var indexByFolder = [String: Int]()
        func record(_ dataDirectory: URL, _ target: RecompLauncher.LaunchTarget?) {
            let key = RecompLauncher.folderKey(dataDirectory)
            if let idx = indexByFolder[key] {
                if sources[idx].target == nil, let target { sources[idx].target = target }
            } else if RecompLauncher.isFolder(dataDirectory) {
                indexByFolder[key] = sources.count
                sources.append((dataDirectory, target))
            }
        }
        var existing = [String: ShortcutLine]()
        var folderInSteam = [String: String]()  // by game id
        for line in shortcuts {
            guard let match = recompMatch(exe: line.exe, launchOptions: line.launchOptions) else { continue }
            let live = match.target.flatMap { RecompLauncher.targetExists($0, home: home, flatpakRoots: flatpakRoots) ? $0 : nil }
            record(match.dataDirectory, live)
            let folder = RecompLauncher.folderKey(match.dataDirectory), gameKey = folder + "\0" + match.id
            if RecompLauncher.isFolder(match.dataDirectory), folderInSteam[match.id] == nil { folderInSteam[match.id] = folder }
            if existing[gameKey] == nil { existing[gameKey] = line }
        }
        for found in RecompLauncher.detect(home: home, env: environment, applicationsDirectories: applicationsDirectories,
                                           systemDirectories: systemDirectories, optDirectory: optDirectory,
                                           flatpakRoots: flatpakRoots, isExecutable: isExecutable) {
            record(found.dataDirectory, found.target)
        }
        if let custom = customRecompDirectory() {
            record(custom, nil)
        }
        if let fallback = RecompLauncher.defaultDataDirectory(home: home, env: environment) {
            record(fallback, nil)
        }

        var loaded = [(source: (dataDirectory: URL, target: RecompLauncher.LaunchTarget?), folderKey: String, games: [RecompLauncher.LibraryGame])]()
        var seen = Set<String>()
        for source in sources {
            let libURL = source.dataDirectory.appendingPathComponent("library.json")
            await RecompLauncher.waitUntilSettled { [libURL.path: LocalFile.modified(libURL.path)] }
            loaded.append((source, RecompLauncher.folderKey(source.dataDirectory), RecompLauncher.loadLibrary(in: source.dataDirectory)))
        }
        // The same game in a second launcher's folder: listed once, the copy that's in Steam first.
        for pass in [true, false] {
            for i in loaded.indices {
                let folder = loaded[i].folderKey
                loaded[i].games.removeAll { (folderInSteam[$0.id] == folder) == pass && !seen.insert($0.id).inserted }
            }
        }
        let allGames = loaded.flatMap(\.games)
        let realNames = await RecompNames.resolve(games: allGames, cache: cache, transport: rpcs3)

        var rows = [ScanRow]()
        for entry in loaded {
            let source = entry.source
            let folderKey = entry.folderKey
            var settledAchievements = false
            for game in entry.games {
                let line = existing[folderKey + "\0" + game.id]
                let provider = RecompAchievements(dataDirectory: source.dataDirectory, gameID: game.id, title: game.name)
                if !settledAchievements {
                    await provider.settled()
                    settledAchievements = true
                }
                let panel = provider.panel(provider.snapshot(), artwork: false)
                let console = panel.game.flatMap { $0.consoleName.isEmpty ? nil : $0.consoleName } ?? "PC"
                let status: ScanRow.Status = line != nil ? .alreadyInSteam : source.target == nil ? .noEmulator : .ready
                let statusText: String
                if status == .noEmulator {
                    statusText = "Couldn\u{2019}t find RecompLauncher. Add this game to Steam from RecompLauncher itself."
                } else if panel.state == .matched {
                    let unlocked = panel.achievements.filter(\.unlocked).count
                    statusText = "RecompLauncher · \(unlocked) of \(panel.achievements.count) achievements"
                } else {
                    statusText = "RecompLauncher"
                }
                let resolvedName = realNames[game.id] ?? game.name
                let title = line?.name.flatMap { $0.isEmpty ? nil : $0 } ?? resolvedName
                rows.append(ScanRow(id: "recomp:\(game.id)", title: title, folder: game.path, status: status,
                                    statusText: statusText, consoleId: nil, consoleName: console, emulator: "recomp",
                                    emulatorChoices: [.init(id: "recomp", name: "RecompLauncher")],
                                    shortcut: status == .ready ? source.target.map { RecompLauncher.shortcut(for: game.id, name: resolvedName, target: $0) } : nil,
                                    appid: line?.appid, artTitle: resolvedName, gameName: resolvedName, recompName: game.name))
            }
        }
        return rows.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    func recompNames(_ shortcuts: [ShortcutInfo]) async -> [RecompNameRow] {
        var libraryByFolder = [String: [String: RecompLauncher.LibraryGame]]()
        var matched = [(appid: UInt32, folderKey: String, game: RecompLauncher.LibraryGame)]()
        for shortcut in shortcuts {
            guard let match = recompMatch(shortcut),
                  RecompLauncher.isFolder(match.dataDirectory) else { continue }
            let key = RecompLauncher.folderKey(match.dataDirectory)
            if libraryByFolder[key] == nil {
                let libURL = match.dataDirectory.appendingPathComponent("library.json")
                await RecompLauncher.waitUntilSettled { [libURL.path: LocalFile.modified(libURL.path)] }
                let games = RecompLauncher.loadLibrary(in: match.dataDirectory)
                libraryByFolder[key] = Dictionary(games.map { ($0.id, $0) }) { first, _ in first }
            }
            if let game = libraryByFolder[key]?[match.id] {
                matched.append((shortcut.appid, key, game))
            }
        }
        guard !matched.isEmpty else { return [] }
        // Key by folder + id so two launchers sharing a game id stay distinct.
        let keyed = matched.map { item in
            RecompLauncher.LibraryGame(id: item.folderKey + "\0" + item.game.id, name: item.game.name, path: item.game.path,
                                       game: item.game.game, releaseGames: item.game.releaseGames, repo: item.game.repo)
        }
        var seen = Set<String>()
        let unique = keyed.filter { seen.insert($0.id).inserted }
        let resolved = await RecompNames.resolve(games: unique, cache: cache, transport: rpcs3)
        return zip(matched, keyed).map { item, k in
            RecompNameRow(appid: item.appid, gameName: resolved[k.id] ?? item.game.name, recompName: item.game.name,
                          cleanName: RecompNames.fallback(item.game.name))
        }
    }

    func recompOtherRows(shortcuts: [ShortcutLine], excluding shown: Set<UInt32>) async -> [ScanRow] {
        var settledFolders = Set<String>()
        var out = [ScanRow]()
        for line in shortcuts {
            guard let appid = line.appid, !shown.contains(appid),
                  let match = recompMatch(exe: line.exe, launchOptions: line.launchOptions) else { continue }
            let provider = RecompAchievements(dataDirectory: match.dataDirectory, gameID: match.id, title: line.name ?? match.id)
            if settledFolders.insert(RecompLauncher.folderKey(match.dataDirectory)).inserted {
                await provider.settled()
            }
            let panel = provider.panel(provider.snapshot(), artwork: false)
            let console = panel.game.flatMap { $0.consoleName.isEmpty ? nil : $0.consoleName } ?? "PC"
            out.append(ScanRow(id: "steam-\(appid)", title: line.name.flatMap { $0.isEmpty ? nil : $0 } ?? match.id, folder: "",
                               status: .alreadyInSteam, statusText: "Already in Steam", consoleId: nil, consoleName: console,
                               emulator: "recomp", emulatorChoices: [.init(id: "recomp", name: "RecompLauncher")], appid: appid))
        }
        return out
    }

    func localProgress(_ shortcuts: [ShortcutInfo]) async -> [LocalProgress] {
        lazy var program = detectedRPCS3()
        var counts = [LocalProgress]()
        for shortcut in shortcuts {
            if Self.isPS3(shortcut) {
                // Its game is gone, or the data folder changed: no count, rather than the last one.
                guard let provider = ps3Provider(shortcut, detected: { program }) else {
                    counts.append(LocalProgress(appid: shortcut.appid, unlocked: 0, total: 0, provider: .rpcs3))
                    continue
                }
                let panel = provider.panel(provider.snapshot(), artwork: false)
                guard panel.state != .error else { continue }
                counts.append(LocalProgress(appid: shortcut.appid, unlocked: panel.achievements.filter(\.unlocked).count, total: panel.achievements.count, provider: .rpcs3, recent: panel.recentUnlocks))
            } else if let provider = recompProvider(shortcut) {
                await provider.settled()
                let panel = provider.panel(provider.snapshot(), artwork: false)
                guard panel.state != .error else { continue }
                let played = await RecompProject.played(dataDirectory: provider.dataDirectory, gameID: provider.gameID)
                counts.append(LocalProgress(appid: shortcut.appid, unlocked: panel.achievements.filter(\.unlocked).count, total: panel.achievements.count, provider: .recomp,
                                            minutes: played.minutes, lastPlayed: played.last,
                                            trophies: panel.achievements.contains { $0.grade != nil } ? true : nil, recent: panel.recentUnlocks))
            }
        }
        return counts
    }
}

/// The addresses of the projects' pages that were given to the page. Those are the ones it may open.
final class RecompLinks: @unchecked Sendable {
    private let lock = NSLock()
    private var urls = Set<String>()
    func add(_ about: RecompAbout) {
        lock.withLock { urls.formUnion([about.repoURL, about.releasesURL, about.issuesURL, about.guideURL].compactMap { $0 } + about.updates.map(\.url)) }
    }
    func contains(_ url: String) -> Bool { lock.withLock { urls.contains(url) } }
}

/// Deduplicates concurrent picture searches and throttles repeated mid-game retries for games without pictures.
actor RecompPictureSearches {
    private var running = Set<String>()
    private var lastAttempt = [String: Date]()

    func begin(_ gameID: String, cooldown: TimeInterval = 0, now: Date = Date()) -> Bool {
        guard !running.contains(gameID) else { return false }
        if cooldown > 0, let prev = lastAttempt[gameID], now.timeIntervalSince(prev) < cooldown { return false }
        running.insert(gameID)
        return true
    }

    func end(_ gameID: String, now: Date = Date()) {
        running.remove(gameID)
        lastAttempt[gameID] = now
    }
}
