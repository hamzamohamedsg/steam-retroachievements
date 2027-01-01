import Foundation

struct RPCS3Settings: Codable, Sendable {
    var directory: String?
    var profile: String?
    /// The PS3's own trophy icons, from the firmware installed in RPCS3, instead of the app's.
    var consoleIcons: Bool?

    init(directory: String? = nil, profile: String? = nil) {
        self.directory = directory
        self.profile = profile
    }

    static func load(_ file: URL?) -> Self {
        guard let file, let bytes = PS3File.read(file) else { return .init() }
        return (try? JSONDecoder().decode(Self.self, from: bytes)) ?? .init()
    }
}

struct RPCS3Game: Sendable {
    let serial, title: String
    let root: URL
    let icon: URL
    let sets: [String: URL]
    /// What RPCS3 starts.
    let boot: URL
    /// The title in English, where the game's files have one.
    var english: String? = nil
    var key: String { "rpcs3:" + serial }
    var background: URL { root.appendingPathComponent("PIC1.PNG") }

    var region: String? {
        guard serial.hasPrefix("B") || serial.hasPrefix("NP") else { return nil }
        return ["U": "North America", "E": "Europe", "J": "Japan", "A": "Asia", "K": "Korea", "H": "Asia"][String(serial.dropFirst(2).prefix(1))]
    }
}

struct RPCS3Library {
    struct Profile: Encodable { let id, name: String }

    let directory, hdd, flash, games: URL
    let profile, language: String
    let registered: [String: String]
    /// Where RPCS3 keeps which user is active, and when it was saved.
    private let userFile: URL, userSaved: Date?
    var isUserCurrent: Bool { LocalFile.modified(userFile.path) == userSaved }
    var home: URL { hdd.appendingPathComponent("home") }
    var trophies: URL { home.appendingPathComponent(profile + "/trophy") }

    /// nil for a shell that only starts a launcher script: its own folder says nothing about RPCS3's.
    static func defaultDirectory(exe: String) -> URL? {
        #if os(Windows)
        let name = exe.split { $0 == "/" || $0 == "\\" }.last?.lowercased() ?? ""
        if ["cmd", "cmd.exe", "powershell.exe", "pwsh.exe"].contains(name) || name.hasSuffix(".ps1") { return nil }
        let base = URL(fileURLWithPath: exe).deletingLastPathComponent()
        return portable(beside: exe) ?? ProcessInfo.processInfo.environment["RPCS3_CONFIG_DIR"].flatMap(configDirectory) ?? base
        #elseif os(macOS)
        return portable(beside: exe) ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/rpcs3")
        #else
        let home = FileManager.default.homeDirectoryForCurrentUser
        let sandboxed = home.appendingPathComponent(".var/app/net.rpcs3.RPCS3/config/rpcs3")
        // `flatpak run`, or the command Flatpak makes for the app.
        if ["flatpak", "net.rpcs3.RPCS3"].contains(exe.split(separator: "/").last) { return sandboxed }
        if let portable = portable(beside: exe) { return portable }
        let config = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? home.appendingPathComponent(".config").path
        let native = URL(fileURLWithPath: config).appendingPathComponent("rpcs3")
        // A launcher script (EmuDeck's) can start either one: the one that has been used.
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        return exe.hasSuffix(".sh") && !exists(native) && exists(sandboxed) ? sandboxed : native
        #endif
    }

    /// The `portable` folder next to the program (the .app on macOS), which RPCS3 uses before any other.
    static func portable(beside exe: String) -> URL? {
        var program = URL(fileURLWithPath: exe).resolvingSymlinksInPath()
        if let app = program.path.range(of: ".app/Contents/MacOS/") { program = URL(fileURLWithPath: program.path[..<app.lowerBound] + ".app") }
        let folder = program.deletingLastPathComponent().appendingPathComponent("portable")
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &dir) && dir.boolValue ? folder : nil
    }

    /// RPCS3 drops what follows the last slash of RPCS3_CONFIG_DIR: `D:\PS3\Config` is `D:\PS3`, `D:\PS3\Config\` is itself.
    static func configDirectory(_ value: String) -> URL? {
        let path = value.replacingOccurrences(of: "\\", with: "/")
        return path.lastIndex(of: "/").map { URL(fileURLWithPath: String(path[...$0])).standardizedFileURL }
    }

    /// RPCS3 keeps its settings in `config` on Windows and next to `dev_hdd0` elsewhere.
    private static func config(_ name: String, in root: URL) -> [String: String] {
        let modern = root.appendingPathComponent("config/" + name)
        return fields(FileManager.default.fileExists(atPath: modern.path) ? modern : root.appendingPathComponent(name))
    }

    /// How far the console's clock, which dates the trophies, is ahead of this computer's: the game's own settings, else the global ones.
    /// shortcut: ignores a `--config` file in the shortcut and a Clocks Scale other than 100%, handle them if pop-ups go missing there.
    func clockOffset(_ serial: String) -> TimeInterval {
        let key = "Console time offset (s)"
        let value = Self.config("custom_configs/config_\(serial).yml", in: directory)[key] ?? Self.config("config.yml", in: directory)[key]
        guard let offset = value.flatMap(TimeInterval.init), offset.isFinite else { return 0 }
        return offset
    }

    init(directory root: URL, profile selected: String? = nil) {
        directory = root
        func config(_ name: String) -> [String: String] { Self.config(name, in: root) }
        let vfs = config("vfs.yml")
        let base = vfs["$(EmulatorDir)"] ?? root.path
        func resolve(_ key: String, _ fallback: String) -> URL {
            let path = (vfs[key] ?? "$(EmulatorDir)" + fallback)
                .replacingOccurrences(of: "$(EmulatorDir)", with: base + "/")
            return URL(fileURLWithPath: path, relativeTo: root.appendingPathComponent("", isDirectory: true)).standardizedFileURL
        }
        hdd = resolve("/dev_hdd0/", "dev_hdd0")
        flash = resolve("/dev_flash/", "dev_flash")
        games = resolve("/games/", "games")
        registered = config("games.yml")
        userFile = root.appendingPathComponent("GuiConfigs/persistent_settings.dat")
        userSaved = LocalFile.modified(userFile.path)
        let active = Self.fields(userFile, separator: "=")["active_user"]
        profile = [selected, active].compactMap { $0 }.first(where: Self.validProfile) ?? "00000001"
        let languages = ["Japanese", "English (US)", "French", "Spanish", "German", "Italian", "Dutch", "Portuguese (Portugal)",
                         "Russian", "Korean", "Chinese (Traditional)", "Chinese (Simplified)", "Finnish", "Swedish", "Danish",
                         "Norwegian", "Polish", "Portuguese (Brazil)", "English (UK)", "Turkish"]
        language = String(format: "%02d", languages.firstIndex(of: config("config.yml")["Language"] ?? "") ?? 1)
    }

    // RPCS3 emits scalar paths in games.yml and vfs.yml. Split once, preserving drive letters.
    static func fields(_ file: URL, separator: Character = ":") -> [String: String] {
        guard let bytes = PS3File.read(file), let text = String(data: bytes, encoding: .utf8) else { return [:] }
        func scalar(_ s: Substring) -> String {
            let v = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") {
                return (try? JSONDecoder().decode(String.self, from: Data(v.utf8))) ?? String(v.dropFirst().dropLast())
            }
            if v.count >= 2, v.hasPrefix("'"), v.hasSuffix("'") { return v.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'") }
            // Preserve paths like `D:\PS3\Game #1\`; only strip a trailing inline YAML comment when nothing path-like follows.
            if let comment = v.range(of: " #", options: .backwards), !v[comment.upperBound...].contains(where: { $0 == "/" || $0 == "\\" }) {
                let tail = v[comment.upperBound...].trimmingCharacters(in: .whitespaces)
                if !tail.isEmpty, !(tail.first?.isNumber == true) { return String(v[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces) }
            }
            return v
        }
        var map = [String: String]()
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.drop(while: \.isWhitespace)
            guard !trimmed.hasPrefix("#") else { continue }
            let pair = trimmed.split(separator: separator, maxSplits: 1)
            guard pair.count == 2 else { continue }
            let val = scalar(pair[1])
            if !val.isEmpty { map[scalar(pair[0])] = val }
        }
        return map
    }

    static func validProfile(_ s: String) -> Bool {
        s.utf8.count == 8 && s != "00000000" && s.utf8.allSatisfy { (48...57).contains($0) }
    }

    var profiles: [Profile] {
        PS3File.children(home).filter(Self.validProfile).map { id in
            let bytes = PS3File.read(home.appendingPathComponent(id + "/localusername"), limit: 1024)
            let name = bytes.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return Profile(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// What RPCS3 starts in a game's USRDIR, first one first: a PS3 program, or a PS1 or PSP game from the PlayStation Store.
    private static let bootFiles = ["EBOOT.BIN", "ISO.BIN.EDAT"]
    /// Disc and store games, PS1, PS2, minis and PSP remasters. The others are updates, add-ons, saves and themes.
    private static let categories: Set<String> = ["DG", "HG", "1P", "2P", "MN", "PE", "HM"]

    /// The folder that has PARAM.SFO, for any path inside a game that a shortcut can name.
    private static func root(of path: URL) -> URL {
        var root = path
        if bootFiles.contains(root.lastPathComponent.uppercased()) { root.deleteLastPathComponent() }
        if root.lastPathComponent.uppercased() == "USRDIR" { root.deleteLastPathComponent() }
        let ps3Game = PS3File.child(root, named: "PS3_GAME")
        return PS3File.exists(PS3File.child(ps3Game, named: "PARAM.SFO")) ? ps3Game : root
    }

    /// A game's folder, the folder of its disc, its EBOOT.BIN or its disc image.
    func game(at path: URL) -> RPCS3Game? {
        let root = Self.root(of: path), info = PS3File.child(root, named: "PARAM.SFO")
        let image = PS3Disc(root)?.image
        // Any other console's disc image: one look is enough.
        if image != nil, root.lastPathComponent.uppercased() != "PS3_GAME" { return nil }
        let sfo = PS3File.read(info).flatMap(PS3File.sfo)
        // An encrypted image whose details can't be read: RPCS3, which has the key, lists it by serial.
        let same = { (url: URL) in MatchStore.key(url.resolvingSymlinksInPath().path) }
        let listed = sfo == nil ? image.flatMap { image in registered.first { same(URL(fileURLWithPath: $0.value)) == same(image) }?.key } : nil
        guard let serial = sfo?["TITLE_ID"] ?? listed, Self.validSerial(serial),
              listed != nil || Self.categories.contains(sfo?["CATEGORY"] ?? "") && sfo?["BOOTABLE"] != "0" else { return nil }
        let folder = PS3File.child(root, named: "USRDIR"), files = PS3File.children(folder)
        // Exactly these names first: on Linux, RPCS3 finds a lowercase eboot.bin only when it's named in full.
        guard let program = Self.bootFiles.lazy.compactMap({ name in files.first { $0 == name } ?? files.first { $0.uppercased() == name } }).first else { return nil }
        let named = sfo?["TITLE_" + language] ?? sfo?["TITLE"] ?? image.map { Titles.display(Titles.clean($0.lastPathComponent)) } ?? serial
        let title = named.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let localized = PS3File.child(root, named: "ICON0_\(language).PNG")
        let icon = PS3File.exists(localized) ? localized : PS3File.child(root, named: "ICON0.PNG")
        // Updates can add trophies to a disc which shipped without any.
        let patch = hdd.appendingPathComponent("game/" + serial)
        var roots = [root]
        if patch != root, let bytes = PS3File.read(PS3File.child(patch, named: "PARAM.SFO")),
           let update = PS3File.sfo(bytes), update["CATEGORY"] == "GD", update["TITLE_ID"] == serial { roots.append(patch) }
        var sets = [String: URL]()
        for base in roots {
            let folder = PS3File.child(base, named: "TROPDIR")
            for id in PS3File.children(folder) where id.range(of: #"^[A-Za-z0-9]{9}_[0-9]{2}$"#, options: .regularExpression) != nil {
                let archive = PS3File.child(folder.appendingPathComponent(id), named: "TROPHY.TRP")
                // Like RPCS3, the disc's own when the update has only an empty folder for it.
                if sets[id] == nil || PS3File.exists(archive) { sets[id] = archive }
            }
        }
        return RPCS3Game(serial: serial, title: title.isEmpty ? serial : title, root: root, icon: icon, sets: sets,
                         boot: image ?? folder.appendingPathComponent(program), english: sfo?["TITLE_01"])
    }

    /// The other games of a disc that has several (`PS3_GM01`, `PS3_GM02`…).
    private static func isExtraGame(_ name: String) -> Bool { name.range(of: "^PS3_GM[0-9]{2}$", options: .regularExpression) != nil }

    static func validSerial(_ id: String) -> Bool {
        id.range(of: #"^[A-Z0-9]{9}$"#, options: .regularExpression) != nil
    }

    func resolve(_ target: String) -> RPCS3Game? {
        let path = target.replacingOccurrences(of: "\\", with: "/")
        let token = path.replacingOccurrences(of: "%RPCS3_GAMEID%:", with: "").split(separator: "/", maxSplits: 1).map(String.init)
        let id = token.first ?? ""
        if path.hasPrefix("%RPCS3_GAMEID%:") || path == id && Self.validSerial(id) {
            guard Self.validSerial(id) else { return nil }
            let known = registered[id].map { URL(fileURLWithPath: $0) }, installed = hdd.appendingPathComponent("game")
            // What follows the serial is a folder: another game on the same disc, or one installed under another name.
            if token.count > 1, let game = [known, installed].lazy.compactMap({ $0.flatMap { game(at: $0.appendingPathComponent(token[1])) } }).first { return game }
            if let game = [known, installed.appendingPathComponent(id)].lazy.compactMap({ $0.flatMap(game(at:)) }).first(where: { $0.serial == id }) { return game }
            return discover().first { $0.serial == id }
        }
        // EmuDeck starts the desktop entries RPCS3 makes, by the command in them.
        if path.lowercased().hasSuffix(".desktop") {
            guard let bytes = PS3File.read(URL(fileURLWithPath: path), limit: 65_536),
                  let command = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("Exec=") }),
                  let game = EmulatorLaunch.parse(exe: command.dropFirst(5).replacingOccurrences(of: "%%", with: "%"), launchOptions: "")?.romPath,
                  !game.lowercased().hasSuffix(".desktop") else { return nil }
            return resolve(game)
        }
        let vfs = path.replacingOccurrences(of: "%RPCS3_VFS%:", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let url = vfs.hasPrefix("dev_hdd0/game/") ? hdd.appendingPathComponent(String(vfs.dropFirst(9))) : URL(fileURLWithPath: path)
        if let game = game(at: url) { return game }
        // The program of a game's update: RPCS3 starts the game it belongs to.
        guard let update = PS3File.read(PS3File.child(Self.root(of: url), named: "PARAM.SFO")).flatMap(PS3File.sfo),
              update["CATEGORY"] == "GD", let id = update["TITLE_ID"], Self.validSerial(id) else { return nil }
        return resolve(id)
    }

    private static let otherConsoles = Set(Consoles.all.flatMap(\.folders))

    func discover(folders: [URL] = []) -> [RPCS3Game] {
        var result = [String: RPCS3Game](), visited = Set<String>()
        func visit(_ root: URL, depth: Int) {
            let key = MatchStore.key(root.resolvingSymlinksInPath().standardizedFileURL.path)
            guard visited.insert(key).inserted else { return }
            if let game = game(at: root) {
                if result[game.serial] == nil { result[game.serial] = game }
                guard PS3Disc(root) == nil else { return }  // RPCS3 starts only an image's first game
                for name in PS3File.children(root) where Self.isExtraGame(name) { visit(root.appendingPathComponent(name), depth: 0) }
                return
            }
            guard depth > 0 else { return }
            let names = PS3File.children(root)
            if names.contains(where: { $0.caseInsensitiveCompare("PARAM.SFO") == .orderedSame }) { return }
            for name in names where !name.hasPrefix(".") && name != "dev_hdd0" {
                let child = root.appendingPathComponent(name)
                var dir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: child.path, isDirectory: &dir) else { continue }
                // Opening a big .iso or .chd takes a moment: not the ones in another console's folder.
                let lower = name.lowercased()
                let isImage = (lower.hasSuffix(".iso") || lower.hasSuffix(".chd")) && !Self.otherConsoles.contains(root.lastPathComponent.lowercased())
                if dir.boolValue || isImage {
                    visit(child, depth: dir.boolValue ? depth - 1 : 0)
                }
            }
        }
        for path in registered.values.sorted() { visit(URL(fileURLWithPath: path), depth: 1) }
        visit(hdd.appendingPathComponent("game"), depth: 1)
        visit(games, depth: 5)
        for folder in folders { visit(folder, depth: 5) }
        return result.values.sorted { ($0.title, $0.serial) < ($1.title, $1.serial) }
    }
}
