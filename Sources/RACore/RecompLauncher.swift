import Foundation

/// Read-only support for RecompLauncher's local achievements and library files, and the games' real names in its catalog. Never reads `mine`, `games.json`, `profile.json`, `board-all-points.json`, or `account.json`.
enum RecompLauncher {
    enum LaunchTarget: Equatable, Sendable {
        case program(String)
        case flatpak(String)
    }

    struct Match: Equatable, Sendable {
        let id: String
        let dataDirectory: URL
        let target: LaunchTarget?

        init(id: String, dataDirectory: URL, target: LaunchTarget? = nil) {
            self.id = id; self.dataDirectory = dataDirectory; self.target = target
        }
    }

    struct DetectedLauncher: Equatable, Sendable {
        let dataDirectory: URL
        let target: LaunchTarget
    }

    struct ReleaseGame: Equatable, Sendable {
        let id: String
        let name: String
        let editionOf: String?
    }

    struct LibraryGame: Equatable, Sendable {
        let id: String
        let name: String
        let path: String
        var game: String? = nil
        var releaseGames: [ReleaseGame]? = nil
        var repo: String? = nil
    }

    static let appFolder = "com.recomplauncher.app"
    static let flatpakID = "com.recomplauncher.RecompLauncher"
    static let timeFormats: Set<String> = ["frames", "time", "millisecs", "seconds", "minutes"]

    private static let consoleNames: [String: String] = [
        "n64": "Nintendo 64", "x360": "Xbox 360", "xbox": "Xbox", "xseries": "Xbox Series X|S", "xone": "Xbox One",
        "ps1": "PlayStation", "ps2": "PlayStation 2", "ps3": "PlayStation 3", "ps4": "PlayStation 4", "ps5": "PlayStation 5",
        "psp": "PSP", "vita": "PS Vita", "gc": "GameCube", "wii": "Wii", "wiiu": "Wii U",
        "switch": "Nintendo Switch", "switch2": "Nintendo Switch 2", "3ds": "Nintendo 3DS", "ds": "Nintendo DS",
        "vb": "Virtual Boy", "gba": "Game Boy Advance", "gbc": "Game Boy Color", "gb": "Game Boy",
        "snes": "Super Nintendo", "nes": "NES", "genesis": "Genesis", "s32x": "32X", "gg": "Game Gear",
        "sms": "Master System", "saturn": "Saturn", "dc": "Dreamcast", "pce": "TurboGrafx-16",
        "atari2600": "Atari 2600", "amiga": "Amiga", "cdi": "CD-i", "arcade": "Arcade", "mobile": "Mobile", "pc": "PC",
    ]

    static func consoleName(_ code: String?) -> String {
        guard let code else { return "" }
        return consoleNames[code.lowercased()] ?? ""
    }

    static func validID(_ s: String) -> Bool {
        let b = Array(s.utf8)
        guard (1...128).contains(b.count), let first = b.first else { return false }
        let alnum = { (c: UInt8) in (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) }
        return alnum(first) && b.allSatisfy { alnum($0) || $0 == 46 || $0 == 95 || $0 == 45 }
    }

    static func validIcon(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let name = parts[0].utf8
        guard (2...24).contains(name.count), name.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { return nil }
        if parts.count == 2 {
            let color = parts[1].utf8
            guard (3...8).contains(color.count), color.allSatisfy({ (97...122).contains($0) }) else { return nil }
        }
        return s
    }

    static func points(points: Int?, gamerscore: Int?) -> Int {
        if let points { return points }
        guard let g = gamerscore else { return 0 }
        switch g {
        case ...0: return 0
        case 1...10: return 5
        case 11...25: return 10
        case 26...50: return 25
        default: return 50
        }
    }

    static func trophyGrade(points: Int?, gamerscore: Int?) -> String {
        if let p = points {
            return p >= 25 ? "Gold" : p >= 10 ? "Silver" : "Bronze"
        }
        if let g = gamerscore {
            return g > 30 ? "Gold" : g > 10 ? "Silver" : "Bronze"
        }
        return "Bronze"
    }

    static func gameURL(_ id: String) -> String {
        let base = id.components(separatedBy: "--").first ?? id
        guard !id.hasPrefix("local-"), !id.hasPrefix("own-"), !base.hasPrefix("local-"), !base.hasPrefix("own-"),
              !base.contains(".."), validID(base) else { return "" }
        let url = "https://recomplauncher.com/game/\(base)"
        return BridgeRouter.isAllowedExternalURL(url) ? url : ""
    }

    static func formatScore(_ value: Int64, format: String, locale: Locale = .current) -> String {
        let sign = value < 0 ? "-" : ""
        let mag = value.magnitude
        func pad2(_ n: UInt64) -> String { n < 10 ? "0\(n)" : "\(n)" }
        func pad3(_ n: UInt64) -> String { n < 10 ? "00\(n)" : n < 100 ? "0\(n)" : "\(n)" }
        func clock(_ totalSeconds: UInt64) -> String {
            let hours = totalSeconds / 3600
            let minutes = (totalSeconds % 3600) / 60
            let seconds = totalSeconds % 60
            return hours > 0 ? "\(hours):\(pad2(minutes)):\(pad2(seconds))" : "\(minutes):\(pad2(seconds))"
        }
        switch format.lowercased() {
        case "frames", "time":
            let hundredths = ((mag % 60) * 100) / 60
            return "\(sign)\(clock(mag / 60)).\(pad2(hundredths))"
        case "millisecs":
            return "\(sign)\(clock(mag / 1000)).\(pad3(mag % 1000))"
        case "seconds":
            return "\(sign)\(clock(mag))"
        case "minutes":
            return "\(sign)\(mag / 60):\(pad2(mag % 60))"
        default:
            let f = NumberFormatter()
            f.numberStyle = .decimal
            f.maximumFractionDigits = 0
            f.locale = locale
            return f.string(from: NSNumber(value: value)) ?? "\(value)"
        }
    }

    static func parse(exe: String, launchOptions: String,
                      home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                      env: [String: String] = ProcessInfo.processInfo.environment,
                      backslashEscapes: Bool = EmulatorLaunch.backslashEscapes) -> Match? {
        let lowerExe = exe.lowercased()
        let bareWindowsExe = exe.dropFirst().hasPrefix(":") && !exe.contains("\"") && lowerExe.hasSuffix(".exe")
            && (lowerExe.contains("recomplauncher") || lowerExe.contains("recomp launcher"))
        let target = bareWindowsExe ? [exe] : EmulatorLaunch.tokenize(exe, backslashEscapes: backslashEscapes)
        let options = EmulatorLaunch.tokenize(launchOptions, backslashEscapes: backslashEscapes)
        if let scriptPath = target.first, isScriptPath(scriptPath) {
            let expanded = expandHome(scriptPath, home: home)
            guard let parsed = scriptGame(at: expanded, home: home) else { return nil }
            let data = URL(fileURLWithPath: expanded).deletingLastPathComponent().deletingLastPathComponent()
            return Match(id: parsed.id, dataDirectory: data, target: parsed.target)
        }
        let tokens: [String]
        if let placeholder = options.firstIndex(of: "%command%") {
            tokens = Array(options[..<placeholder]) + target + Array(options[(placeholder + 1)...])
        } else {
            tokens = target + options
        }
        let launcher: (index: Int, token: String, flatpakID: String?)?
        if let fi = tokens.firstIndex(where: { lastComponent($0).lowercased() == "flatpak" }),
           let run = tokens[(fi + 1)...].firstIndex(of: "run"),
           let app = tokens[(run + 1)...].firstIndex(where: { !$0.hasPrefix("-") }) {
            let token = tokens[app]
            guard lastComponent(token).lowercased().contains("recomplauncher"),
                  !token.contains("/"), !token.contains("\\"), !token.contains("..") else { return nil }
            launcher = (app, token, token)
        } else if let idx = tokens.firstIndex(where: { tok in
            let leaf = lastComponent(tok).lowercased()
            return !tok.hasPrefix("-") && !(tok.contains("=") && !tok.contains("/") && !tok.contains("\\"))
                && (leaf.contains("recomplauncher") || leaf.contains("recomp launcher"))
        }) {
            launcher = (idx, tokens[idx], nil)
        } else {
            return nil
        }
        guard let l = launcher, let id = playArgument(in: tokens, after: l.index), validID(id) else { return nil }
        let data: URL
        let launchTarget: LaunchTarget?
        if let flatpakID = l.flatpakID {
            data = flatpakDataDirectory(appID: flatpakID, home: home)
            launchTarget = .flatpak(flatpakID)
        } else {
            let expanded = expandHome(l.token, home: home)
            launchTarget = EmulatorFinder.isAbsolutePath(expanded) ? .program(expanded) : nil
            if let portable = portableDirectory(beside: expanded) {
                data = portable
            } else if let fallback = defaultDataDirectory(home: home, env: env) {
                data = fallback
            } else {
                return nil
            }
        }
        return Match(id: id, dataDirectory: data, target: launchTarget)
    }

    /// Extracts `<id>` from `--play <id>` or `--play=<id>` after index `after`.
    private static func playArgument(in tokens: [String], after: Int) -> String? {
        for i in (after + 1)..<tokens.count {
            let tok = tokens[i]
            if tok == "--play", i + 1 < tokens.count { return tokens[i + 1] }
            if tok.hasPrefix("--play=") { return String(tok.dropFirst("--play=".count)) }
        }
        return nil
    }

    private final class InstallPathsCache: @unchecked Sendable {
        struct GamePath { let id: String; let rawPath: String; let rootKey: String }
        struct Entry { let modified: Date?; let size: UInt64?; let games: [GamePath] }
        private let lock = NSLock()
        private var byPath = [String: Entry]()

        func get(_ key: String, modified: Date?, size: UInt64?) -> [GamePath]? {
            lock.withLock {
                guard let e = byPath[key], e.modified == modified, e.size == size else { return nil }
                return e.games
            }
        }

        func set(_ key: String, modified: Date?, size: UInt64?, games: [GamePath]) {
            lock.withLock { byPath[key] = Entry(modified: modified, size: size, games: games) }
        }
    }
    private static let installPathsCache = InstallPathsCache()

    /// Lightweight `library.json` install-path lookup cached by mtime+size (never decodes the 22 MB catalog).
    private static func installPaths(in dataDirectory: URL) -> [InstallPathsCache.GamePath] {
        let url = dataDirectory.appendingPathComponent("library.json")
        guard let meta = LocalFile.metadata(url.path) else { return [] }
        let key = folderKey(url)
        if let cached = installPathsCache.get(key, modified: meta.modified, size: meta.size) { return cached }
        struct MinimalGame: Decodable {
            var id: String?
            var path: String
            enum CodingKeys: String, CodingKey { case id, path }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                guard let path = c.soft(String.self, forKey: .path), !path.isEmpty else {
                    throw DecodingError.dataCorruptedError(forKey: .path, in: c, debugDescription: "missing path")
                }
                id = c.soft(String.self, forKey: .id)
                self.path = path
            }
        }
        struct MinimalLibrary: Decodable {
            var installed: [String: MinimalGame]
            enum CodingKeys: String, CodingKey { case installed }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                installed = (c.soft([String: RecompAchievements.Soft<MinimalGame>].self, forKey: .installed) ?? [:]).compactMapValues(\.value)
            }
        }
        guard let data = PS3File.read(url, limit: 16 << 20),
              let lib = try? JSONDecoder().decode(MinimalLibrary.self, from: data) else { return [] }
        var games = [InstallPathsCache.GamePath]()
        for (gameID, entry) in lib.installed where validID(gameID) && (entry.id == nil || entry.id == gameID) {
            let rootKey = MatchStore.key(URL(fileURLWithPath: entry.path).resolvingSymlinksInPath().standardizedFileURL.path)
            guard !rootKey.isEmpty else { continue }
            games.append(.init(id: gameID, rawPath: entry.path, rootKey: rootKey))
        }
        installPathsCache.set(key, modified: meta.modified, size: meta.size, games: games)
        return games
    }

    /// Matches a shortcut pointing directly at a recompiled game's installed executable inside a known RecompLauncher library.
    static func matchDirectExecutable(exe: String, in dataDirectories: [URL],
                                      backslashEscapes: Bool = EmulatorLaunch.backslashEscapes) -> Match? {
        let lowerExe = exe.lowercased()
        let bare = exe.dropFirst().hasPrefix(":") && !exe.contains("\"")
            && !lowerExe.contains(".exe ") && !lowerExe.contains(".bat ")
            && (lowerExe.hasSuffix(".exe") || lowerExe.hasSuffix(".bat"))
        guard let rawPath = bare ? exe : EmulatorLaunch.tokenize(exe, backslashEscapes: backslashEscapes).first,
              !rawPath.isEmpty else { return nil }
        let resolvedExe = MatchStore.key(URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL.path)
        for dataDir in dataDirectories where isFolder(dataDir) {
            for game in installPaths(in: dataDir) {
                let sep = game.rootKey.hasSuffix("/") ? "" : "/"
                if (resolvedExe == game.rootKey || resolvedExe.hasPrefix(game.rootKey + sep)),
                   isFolder(URL(fileURLWithPath: game.rawPath)) {
                    return Match(id: game.id, dataDirectory: dataDir, target: nil)
                }
            }
        }
        return nil
    }

    static func flatpakDataDirectory(appID: String, home: String) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent(".var/app/\(appID)/data/\(appFolder)")
    }

    static func defaultDataDirectory(home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                                     env: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        #if os(Windows)
        let base = env["APPDATA"].flatMap { $0.isEmpty ? nil : $0 } ?? (home + #"\AppData\Roaming"#)
        return URL(fileURLWithPath: base).appendingPathComponent(appFolder)
        #elseif os(macOS)
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/\(appFolder)")
        #else
        let base = env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? URL(fileURLWithPath: home).appendingPathComponent(".local/share").path
        return URL(fileURLWithPath: base).appendingPathComponent(appFolder)
        #endif
    }

    static func portableDirectory(beside exe: String) -> URL? {
        let fm = FileManager.default
        let program = URL(fileURLWithPath: exe).resolvingSymlinksInPath()
        var folders = [program.deletingLastPathComponent()]
        if let app = program.path.range(of: ".app/Contents/MacOS/") {
            folders.append(URL(fileURLWithPath: String(program.path[..<app.lowerBound]) + ".app").deletingLastPathComponent())
        }
        for folder in folders {
            for marker in ["portable", "portable.txt"] {
                var dir: ObjCBool = false
                if fm.fileExists(atPath: folder.appendingPathComponent(marker).path, isDirectory: &dir), !dir.boolValue {
                    return folder.appendingPathComponent("data")
                }
            }
        }
        return nil
    }

    static func isFolder(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    static func folderKey(_ url: URL) -> String {
        MatchStore.key(url.resolvingSymlinksInPath().standardizedFileURL.path)
    }

    static func waitUntilSettled(_ paths: () -> [String: Date?]) async {
        let end = Date().addingTimeInterval(3)
        while LocalFile.areFresh(paths()), Date() < end { try? await Task.sleep(for: .milliseconds(100)) }
    }

    static func isFile(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && !dir.boolValue
    }

    static func defaultFlatpakRoots(home: String) -> [URL] {
        [URL(fileURLWithPath: "/var/lib/flatpak/app"), URL(fileURLWithPath: home).appendingPathComponent(".local/share/flatpak/app")]
    }

    static func targetExists(_ target: LaunchTarget, home: String, flatpakRoots: [URL]? = nil) -> Bool {
        switch target {
        case .program(let path):
            return isFile(path)
        case .flatpak(let appID):
            return (flatpakRoots ?? defaultFlatpakRoots(home: home)).contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent(appID).path) }
        }
    }

    static func detect(home: String, env: [String: String], applicationsDirectories: [URL]? = nil,
                       systemDirectories: [String]? = nil, optDirectory: URL = URL(fileURLWithPath: "/opt"),
                       flatpakRoots: [URL]? = nil, isExecutable: ((String) -> Bool)? = nil) -> [DetectedLauncher] {
        #if os(macOS)
        return detectMacOS(home: home, env: env, applicationsDirectories: applicationsDirectories)
        #elseif os(Windows)
        return detectWindows(home: home, env: env)
        #else
        return detectLinux(home: home, env: env, systemDirectories: systemDirectories ?? ["/usr/local/bin", "/usr/bin", "/run/current-system/sw/bin"],
                           optDirectory: optDirectory, flatpakRoots: flatpakRoots, isExecutable: isExecutable)
        #endif
    }

    static func detectMacOS(home: String, env: [String: String], applicationsDirectories: [URL]? = nil) -> [DetectedLauncher] {
        let dirs = applicationsDirectories ?? [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: home).appendingPathComponent("Applications")]
        var out = [DetectedLauncher]()
        for dir in dirs {
            let exe = dir.appendingPathComponent("RecompLauncher.app/Contents/MacOS/recomplauncher").path
            guard isFile(exe), let data = portableDirectory(beside: exe) ?? defaultDataDirectory(home: home, env: env) else { continue }
            out.append(DetectedLauncher(dataDirectory: data, target: .program(exe)))
        }
        return out
    }

    static func detectWindows(home: String, env: [String: String]) -> [DetectedLauncher] {
        let local = env["LOCALAPPDATA"].flatMap { $0.isEmpty ? nil : $0 } ?? (home + #"\AppData\Local"#)
        var dirs = [
            URL(fileURLWithPath: local).appendingPathComponent("RecompLauncher"),
            URL(fileURLWithPath: local).appendingPathComponent("Programs/RecompLauncher"),
        ]
        for key in ["ProgramFiles", "ProgramFiles(x86)"] {
            if let base = env[key], !base.isEmpty {
                dirs.append(URL(fileURLWithPath: base).appendingPathComponent("RecompLauncher"))
            }
        }
        if let path = env["Path"] ?? env["PATH"] ?? env.first(where: { $0.key.caseInsensitiveCompare("PATH") == .orderedSame })?.value {
            for entry in path.split(separator: ";").map(String.init) where !entry.isEmpty {
                dirs.append(URL(fileURLWithPath: entry))
            }
        }
        var out = [DetectedLauncher](), seen = Set<String>()
        let fm = FileManager.default
        for dir in dirs {
            let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            guard let match = names.first(where: {
                let lower = $0.lowercased()
                return lower.hasSuffix(".exe") && (lower.contains("recomplauncher") || lower.contains("recomp launcher"))
            }) else { continue }
            let exe = dir.appendingPathComponent(match).path
            guard isFile(exe), let data = portableDirectory(beside: exe) ?? defaultDataDirectory(home: home, env: env),
                  seen.insert(folderKey(data)).inserted else { continue }
            out.append(DetectedLauncher(dataDirectory: data, target: .program(exe)))
        }
        return out
    }

    static func detectLinux(home: String, env: [String: String], systemDirectories: [String] = [],
                            optDirectory: URL = URL(fileURLWithPath: "/opt"), flatpakRoots: [URL]? = nil,
                            isExecutable: ((String) -> Bool)? = nil) -> [DetectedLauncher] {
        let fm = FileManager.default
        let homeURL = URL(fileURLWithPath: home)
        let flatpaks = flatpakRoots ?? defaultFlatpakRoots(home: home)
        let checkExec = isExecutable ?? { fm.isExecutableFile(atPath: $0) }
        func isDir(_ path: String) -> Bool {
            var d: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &d) && d.boolValue
        }
        func isRunnable(_ path: String) -> Bool { !isDir(path) && checkExec(path) }
        func bestInDir(_ dir: String) -> String? {
            let entries = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            let native = entries.filter { $0.lowercased() == "recomplauncher" }.map { dir + "/" + $0 }.filter(isRunnable)
            if let first = native.first { return first }
            let appImages = entries.filter {
                let lower = $0.lowercased()
                return lower.contains("recomplauncher") && lower.hasSuffix(".appimage")
            }.sorted {
                let cmp = $0.localizedStandardCompare($1)
                return cmp != .orderedSame ? cmp == .orderedDescending : $0 < $1
            }.map { dir + "/" + $0 }.filter(isRunnable)
            return appImages.first
        }
        let pathDirs = (env["PATH"] ?? "/usr/bin").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        var seenDirect = Set<String>()
        let directDirs = (pathDirs + systemDirectories + [
            homeURL.appendingPathComponent(".nix-profile/bin").path,
            homeURL.appendingPathComponent(".local/bin").path,
            homeURL.appendingPathComponent("bin").path,
            homeURL.appendingPathComponent("Applications").path,
            homeURL.appendingPathComponent("AppImages").path,
            optDirectory.path,
            homeURL.appendingPathComponent("Emulation/tools").path,
        ]).filter { seenDirect.insert($0).inserted && isDir($0) }
        let looseDirs = ["Downloads", "Desktop"].map { homeURL.appendingPathComponent($0).path }.filter(isDir)

        var out = [DetectedLauncher]()
        func appendProgram(_ exe: String) {
            if let data = portableDirectory(beside: exe) ?? defaultDataDirectory(home: home, env: env) {
                out.append(DetectedLauncher(dataDirectory: data, target: .program(exe)))
            }
        }
        for dir in directDirs {
            if let exe = bestInDir(dir) { appendProgram(exe) }
        }
        if flatpaks.contains(where: { fm.fileExists(atPath: $0.appendingPathComponent(flatpakID).path) }) {
            out.append(DetectedLauncher(dataDirectory: flatpakDataDirectory(appID: flatpakID, home: home), target: .flatpak(flatpakID)))
        }
        for dir in looseDirs {
            if let exe = bestInDir(dir) { appendProgram(exe) }
        }
        return out
    }

    static func shortcut(for id: String, name: String, target: LaunchTarget) -> ShortcutSpec {
        switch target {
        case .flatpak(let appID):
            return ShortcutSpec(name: name, exe: "\"/usr/bin/flatpak\"", launchOptions: "run \(appID) --play \(id)",
                                startDir: "\"/usr/bin/\"", bundle: "/usr/bin/flatpak")
        case .program(let rawExe):
            #if os(Windows)
            let exe = Scanner.windowsCommandLinePath(rawExe)
            #else
            let exe = rawExe
            #endif
            let sep = exe.lastIndex { $0 == "/" || $0 == "\\" }
            let dir = sep.map { String(exe[...$0]) } ?? ""
            #if os(macOS)
            let bundle = exe.range(of: ".app/").map { String(exe[..<$0.lowerBound]) + ".app" } ?? exe
            #else
            let bundle = exe
            #endif
            return ShortcutSpec(name: name, exe: "\"\(exe)\"", launchOptions: "--play \(id)", startDir: "\"\(dir)\"", bundle: bundle)
        }
    }

    static func loadLibrary(in dataDirectory: URL) -> [LibraryGame] {
        struct RawReleaseGame: Decodable {
            var id: String?
            var name: String?
            var editionOf: String?
            enum CodingKeys: String, CodingKey { case id, name, editionOf = "edition_of" }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = c.soft(String.self, forKey: .id)
                name = c.soft(String.self, forKey: .name)
                editionOf = c.soft(String.self, forKey: .editionOf)
            }
        }
        struct RawReleaseFile: Decodable {
            var games: [RawReleaseGame]?
            enum CodingKeys: String, CodingKey { case games }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                if let raw = c.soft([RecompAchievements.Soft<RawReleaseGame>].self, forKey: .games) {
                    let parsed = raw.compactMap(\.value)
                    // Avoid mistaking a malformed multi-game pack for a single-game entry.
                    games = parsed.count == raw.count ? parsed : nil
                }
            }
        }
        struct LibraryFile: Decodable {
            struct RawGame: Decodable {
                var id: String?
                var name: String
                var path: String
                var game: String?
                var releaseFile: RawReleaseFile?
                var repo: String?
                enum CodingKeys: String, CodingKey { case id, name, path, game, releaseFile = "release_file", repo }
                init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    guard let name = c.soft(String.self, forKey: .name)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                          let path = c.soft(String.self, forKey: .path), !path.isEmpty else {
                        throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "missing library game fields")
                    }
                    id = c.soft(String.self, forKey: .id)
                    self.name = name
                    self.path = path
                    game = c.soft(String.self, forKey: .game)
                    releaseFile = c.soft(RawReleaseFile.self, forKey: .releaseFile)
                    repo = c.soft(String.self, forKey: .repo)
                }
            }
            var installed: [String: RawGame]
            enum CodingKeys: String, CodingKey { case installed }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                installed = (c.soft([String: RecompAchievements.Soft<RawGame>].self, forKey: .installed) ?? [:]).compactMapValues(\.value)
            }
        }
        let url = dataDirectory.appendingPathComponent("library.json")
        guard let data = PS3File.read(url, limit: 16 << 20),
              let file = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return [] }
        var games = file.installed.compactMap { key, game -> LibraryGame? in
            guard validID(key), game.id == nil || game.id == key, isFolder(URL(fileURLWithPath: game.path)) else { return nil }
            let releaseGames = game.releaseFile?.games?.map {
                ReleaseGame(id: $0.id ?? "", name: $0.name ?? "", editionOf: $0.editionOf)
            }
            return LibraryGame(id: key, name: game.name, path: game.path, game: game.game, releaseGames: releaseGames, repo: game.repo)
        }
        let unnamed = games.indices.filter { (games[$0].game ?? "").allSatisfy(\.isWhitespace) && (games[$0].releaseGames ?? []).isEmpty }
        if !unnamed.isEmpty {
            let names = catalogNames(in: dataDirectory, ids: Set(unnamed.map { games[$0].id }))
            for i in unnamed { games[i].game = names[games[i].id].map { $0 ?? games[i].name } }
        }
        return games
    }

    /// The real names of games in RecompLauncher's catalog. `.some(nil)` is a collection of several games, which has no single one.
    private static func catalogNames(in dataDirectory: URL, ids: Set<String>) -> [String: String?] {
        struct Release: Decodable {
            var editionOf: String?
            enum CodingKeys: String, CodingKey { case editionOf = "edition_of" }
        }
        struct App: Decodable {
            var id, game: String?
            var games: [Release]?
        }
        struct Catalog: Decodable { var apps: [RecompAchievements.Soft<App>] }
        // About 22 MB, read in a tenth of a second.
        guard let data = PS3File.read(dataDirectory.appendingPathComponent("cache/pc-catalog.json"), limit: 128 << 20),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return [:] }
        var names = [String: String?]()
        for app in catalog.apps.compactMap(\.value) {
            guard let id = app.id, ids.contains(id) else { continue }
            let game = (app.game ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if (app.games ?? []).filter({ $0.editionOf == nil }).count > 1 || game.contains(" / ") || game.contains("; ") {
                names[id] = .some(nil)
            } else if !game.isEmpty {
                names[id] = game
            }
        }
        return names
    }

    private final class OriginCache: @unchecked Sendable {
        struct Entry { var modified: Date?; var size: UInt64?; var origins: [String: String] }
        private let lock = NSLock()
        private var byPath = [String: Entry]()
        func get(_ key: String, modified: Date?, size: UInt64?) -> [String: String]? {
            lock.withLock {
                guard let e = byPath[key], e.modified == modified, e.size == size else { return nil }
                return e.origins
            }
        }
        func set(_ key: String, modified: Date?, size: UInt64?, origins: [String: String]) {
            lock.withLock { byPath[key] = Entry(modified: modified, size: size, origins: origins) }
        }
    }
    private static let originCache = OriginCache()

    /// A game's original console from RecompLauncher's catalog, cached per file so polls never re-decode the ~22 MB file.
    static func catalogOrigin(in dataDirectory: URL, id: String) -> String? {
        let url = dataDirectory.appendingPathComponent("cache/pc-catalog.json")
        guard let meta = LocalFile.metadata(url.path) else { return nil }
        let mod = meta.modified
        let size = meta.size
        let key = folderKey(url)
        let origins: [String: String]
        if let cached = originCache.get(key, modified: mod, size: size) {
            origins = cached
        } else {
            struct App: Decodable { var id, origin: String? }
            struct Catalog: Decodable { var apps: [RecompAchievements.Soft<App>] }
            var map = [String: String]()
            if let data = PS3File.read(url, limit: 128 << 20),
               let catalog = try? JSONDecoder().decode(Catalog.self, from: data) {
                for app in catalog.apps.compactMap(\.value) {
                    guard let appID = app.id,
                          let origin = app.origin?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                          !origin.isEmpty else { continue }
                    map[appID] = origin
                }
            }
            originCache.set(key, modified: mod, size: size, origins: map)
            origins = map
        }
        if let direct = origins[id] { return direct }
        if let base = id.components(separatedBy: "--").first, base != id { return origins[base] }
        return nil
    }

    /// Where the user keeps their own copies of games, as set in RecompLauncher.
    static func romFolders(in dataDirectory: URL) -> [URL] {
        struct Settings: Decodable {
            struct Folders: Decodable { var rom_dirs: [String]? }
            var settings: Folders?
        }
        guard let data = PS3File.read(dataDirectory.appendingPathComponent("library.json"), limit: 16 << 20),
              let dirs = (try? JSONDecoder().decode(Settings.self, from: data))?.settings?.rom_dirs else { return [] }
        return dirs.filter(EmulatorFinder.isAbsolutePath).map { URL(fileURLWithPath: $0) }
    }

    private static func lastComponent(_ token: String) -> String {
        token.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? token
    }

    private static func expandHome(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") || path.hasPrefix(#"~\"#) {
            let trimmed = home.hasSuffix("/") || home.hasSuffix(#"\"#) ? String(home.dropLast()) : home
            return trimmed + String(path.dropFirst())
        }
        return path
    }

    private static func isScriptPath(_ path: String) -> Bool {
        let parts = path.split { $0 == "/" || $0 == "\\" }
        return parts.count >= 3 && parts[parts.count - 2] == "steam-launch" && parts[parts.count - 1].lowercased().hasSuffix(".sh")
    }

    private static func scriptGame(at path: String, home: String) -> (id: String, target: LaunchTarget?)? {
        guard let bytes = PS3File.read(URL(fileURLWithPath: path), limit: 65_536) else { return nil }
        let body = String(decoding: bytes, as: UTF8.self)
        guard let line = body.split(whereSeparator: \.isNewline).map({ $0.drop(while: \.isWhitespace) }).first(where: { $0.hasPrefix("exec ") }) else { return nil }
        let args = EmulatorLaunch.tokenize(String(line.dropFirst(5)), backslashEscapes: true)
        guard let playIdx = args.firstIndex(where: { $0 == "--play" || $0.hasPrefix("--play=") }), playIdx > 0 else { return nil }
        let id: String
        if args[playIdx] == "--play" {
            guard playIdx + 1 < args.count else { return nil }
            id = args[playIdx + 1]
        } else {
            id = String(args[playIdx].dropFirst("--play=".count))
        }
        guard validID(id) else { return nil }
        let prefix = Array(args[..<playIdx])
        let target: LaunchTarget?
        if let fi = prefix.firstIndex(where: { lastComponent($0).lowercased() == "flatpak" }),
           let run = prefix[(fi + 1)...].firstIndex(of: "run"),
           let app = prefix[(run + 1)...].firstIndex(where: { !$0.hasPrefix("-") }),
           !prefix[app].contains("/"), !prefix[app].contains("\\"), !prefix[app].contains("..") {
            // Only one a shortcut can be recognised by: `parse` looks for the name.
            target = prefix[app].lowercased().contains("recomplauncher") ? .flatpak(prefix[app]) : nil
        } else if let tok = prefix.first(where: {
            !$0.hasPrefix("-") && !($0.contains("=") && !$0.contains("/") && !$0.contains("\\"))
                && lastComponent($0).lowercased().contains("recomplauncher")
        }) {
            let expanded = expandHome(tok, home: home)
            target = EmulatorFinder.isAbsolutePath(expanded) ? .program(expanded) : nil
        } else {
            target = nil
        }
        return (id, target)
    }
}

