import Foundation

extension BridgeHandler {
    struct PS3Options: Encodable {
        var path: String?
        var custom: Bool
        var profile: String?
        var active: String?
        var profiles: [RPCS3Library.Profile]
        var consoleIcons, firmware: Bool
    }
    struct PS3Selection: Decodable { var directory, profile: String?; var consoleIcons: Bool? }

    private var ps3File: URL? { folderFile?.deletingLastPathComponent().appendingPathComponent("rpcs3.json") }

    func configurePS3(_ selection: PS3Selection) async throws -> SignInResult {
        guard let file = ps3File else { return .init(error: "No settings directory.") }
        let error: String? = try settingsLock.withLock {
            var config = RPCS3Settings.load(file)
            if let path = selection.directory {
                if !path.isEmpty {
                    var dir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else {
                        return "Choose the folder containing dev_hdd0 or config."
                    }
                }
                config.directory = path.isEmpty ? nil : path
                config.profile = nil
            }
            if let id = selection.profile {
                guard id.isEmpty || RPCS3Library.validProfile(id) else { return "Invalid RPCS3 profile." }
                config.profile = id.isEmpty ? nil : id
            }
            if let on = selection.consoleIcons { config.consoleIcons = on }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(config).write(to: file, options: .atomic)
            return nil
        }
        if let error { return .init(error: error) }
        if selection.directory != nil || selection.profile != nil { await monitor.reset() }
        return .init()
    }

    var ps3Trophies: URL? { ps3Root(RPCS3Settings.load(ps3File), detectedRPCS3()).map { RPCS3Library(directory: $0).trophies } }

    func ps3Options(_ exe: String?) -> PS3Options {
        let config = RPCS3Settings.load(ps3File)
        let root = ps3Root(config, exe)
        let library = root.map { RPCS3Library(directory: $0) }
        return .init(path: root?.path, custom: config.directory != nil, profile: config.profile,
                     active: library?.profile, profiles: library?.profiles ?? [],
                     consoleIcons: config.consoleIcons ?? false, firmware: library.map { PS3File.exists(Self.trophyIcons($0)) } ?? false)
    }

    private func ps3Root(_ config: RPCS3Settings, _ exe: String?) -> URL? {
        config.directory.map { URL(fileURLWithPath: $0) } ?? exe.flatMap(RPCS3Library.defaultDirectory)
    }

    /// The firmware's file with the trophies at 100 pixels, among others. The app doesn't come with Sony's pictures: it reads the user's own.
    private static func trophyIcons(_ library: RPCS3Library) -> URL { library.flash.appendingPathComponent("vsh/resource/explore_plugin_ft.rco") }

    /// That file, for inject.js to take the icons out of, or nil when the app's own are to be used.
    func ps3TrophyIcons(_ exe: String?) -> String? {
        let config = RPCS3Settings.load(ps3File)
        guard config.consoleIcons == true, let root = ps3Root(config, exe) else { return nil }
        return PS3File.read(Self.trophyIcons(RPCS3Library(directory: root)))?.base64EncodedString()
    }

    static func isPS3(_ shortcut: ShortcutInfo) -> Bool {
        EmulatorLaunch.parse(exe: shortcut.exe, launchOptions: shortcut.launchOptions)?.emulator == .rpcs3
    }

    /// `known`: what this shortcut is already running, so a poll only looks up whose trophies to read.
    /// `detected`: the RPCS3 on this computer, for a shortcut that starts a launcher script (EmuDeck) rather than RPCS3 itself.
    func ps3Provider(_ shortcut: ShortcutInfo, known: RPCS3Trophies? = nil, detected: () -> String?) -> RPCS3Trophies? {
        EmulatorLaunch.withLocated(locatedEmulators) {
            if let known, known.library.isUserCurrent { return known }
            guard let launch = EmulatorLaunch.parse(exe: shortcut.exe, launchOptions: shortcut.launchOptions),
                  launch.emulator == .rpcs3, let target = launch.romPath else { return nil }
            let config = RPCS3Settings.load(ps3File)
            func automatic() -> URL? {
                let own = EmulatorLaunch.extractLauncher(exe: shortcut.exe, launchOptions: shortcut.launchOptions)
                let exe = own.flatMap { $0.isWrapperScript ? nil : $0.launcher.exe } ?? detected() ?? EmulatorLaunch.tokenize(shortcut.exe).first ?? shortcut.exe
                return RPCS3Library.defaultDirectory(exe: exe)
            }
            guard let root = known?.library.directory ?? config.directory.map({ URL(fileURLWithPath: $0) }) ?? automatic() else { return nil }
            let library = RPCS3Library(directory: root, profile: config.profile ?? launch.userID)
            guard let game = known?.game ?? library.resolve(target) else { return nil }
            return RPCS3Trophies(library: library, game: game)
        }
    }

    func ps3Rows(_ installed: Installed, folders: [FolderRow], shortcuts: [ShortcutLine]) -> [ScanRow] {
        EmulatorLaunch.withLocated(locatedEmulators) {
            let settings = RPCS3Settings.load(ps3File)
            let exe = installed.emulators[.rpcs3]?.exe
            // Without RPCS3 the games in the user's folders are still listed, and say that it's missing.
            let root = settings.directory.map { URL(fileURLWithPath: $0) } ?? exe.flatMap(RPCS3Library.defaultDirectory) ?? URL(fileURLWithPath: "/rpcs3-not-found")
            let library = RPCS3Library(directory: root, profile: settings.profile)
            var existing = [String: ShortcutLine]()
            for line in shortcuts {
                guard let launch = EmulatorLaunch.parse(exe: line.exe, launchOptions: line.launchOptions),
                      launch.emulator == .rpcs3, let path = launch.romPath else { continue }
                if let game = library.resolve(path) { existing[game.serial] = line }
            }
            let games = library.discover(folders: folders.filter { !$0.missing }.map { URL(fileURLWithPath: $0.path) })
            let titles = games.isEmpty ? nil : ps3Titles.load(library.directory)
            return games.map { game in
                let line = existing[game.serial]
                let provider = RPCS3Trophies(library: library, game: game)
                let panel = provider.panel(provider.snapshot(), artwork: false)
                let status: ScanRow.Status = line != nil ? .alreadyInSteam : exe == nil ? .noEmulator : .ready
                let item = ScanItem(romPath: game.boot.path, title: game.title, consoleId: Consoles.ps3.id, emulator: .rpcs3, coreFile: nil, status: .ready)
                let info = [game.serial, game.region, panel.summary?.text ?? (panel.state == .error ? "Trophies unavailable" : "No trophies")].compactMap { $0 }.joined(separator: " · ")
                return ScanRow(id: game.key, title: line?.name ?? game.title, folder: (PS3Disc(game.root)?.image ?? game.root).path, status: status,
                               statusText: status == .noEmulator ? "Install RPCS3, or locate it in Settings." : info, consoleId: Consoles.ps3.id, consoleName: Consoles.ps3.name, emulator: "rpcs3",
                               emulatorChoices: [.init(id: "rpcs3", name: "RPCS3")],
                               shortcut: status == .ready ? Scanner.shortcut(for: item, installed: installed) : nil,
                               appid: line?.appid, iconPath: PS3File.exists(game.icon) ? game.icon.path : nil,
                               backgroundPath: PS3File.exists(game.background) ? game.background.path : nil, artTitle: titles?.name(game.serial) ?? game.english)
            }
        }
    }

    /// A game's own icon or background, as the scan named it. Rows ask when they come into view: a whole library's icons don't fit in one reply.
    func ps3Icon(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        guard url.lastPathComponent.range(of: #"^(ICON0(_[0-9]{2})?|PIC1)\.PNG$"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        return PS3File.png(PS3File.read(url, limit: 8 << 20))
    }
}
