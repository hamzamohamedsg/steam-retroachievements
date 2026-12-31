import Foundation

/// Read-only support for RecompLauncher's local achievements files. Never reads `mine`, `games.json`, `pc-catalog.json`, or `account.json`.
enum RecompLauncher {
    struct Match: Equatable, Sendable {
        let id: String
        let dataDirectory: URL
    }

    static let appFolder = "com.recomplauncher.app"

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

    static func gameURL(_ id: String) -> String {
        let base = id.components(separatedBy: "--").first ?? id
        guard !id.hasPrefix("local-"), !id.hasPrefix("own-"), !base.hasPrefix("local-"), !base.hasPrefix("own-"),
              !base.contains(".."), validID(base) else { return "" }
        let url = "https://recomplauncher.com/game/\(base)"
        return BridgeRouter.isAllowedExternalURL(url) ? url : ""
    }

    static func parse(exe: String, launchOptions: String,
                      home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                      env: [String: String] = ProcessInfo.processInfo.environment,
                      backslashEscapes: Bool = EmulatorLaunch.backslashEscapes) -> Match? {
        let bareWindowsExe = exe.dropFirst().hasPrefix(":") && !exe.contains("\"") && exe.lowercased().hasSuffix("recomplauncher.exe")
        let target = bareWindowsExe ? [exe] : EmulatorLaunch.tokenize(exe, backslashEscapes: backslashEscapes)
        let options = EmulatorLaunch.tokenize(launchOptions, backslashEscapes: backslashEscapes)
        if let scriptPath = target.first, isScriptPath(scriptPath) {
            let expanded = expandHome(scriptPath, home: home)
            guard let id = scriptGame(at: expanded) else { return nil }
            let data = URL(fileURLWithPath: expanded).deletingLastPathComponent().deletingLastPathComponent()
            return Match(id: id, dataDirectory: data)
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
            !tok.hasPrefix("-") && !(tok.contains("=") && !tok.contains("/") && !tok.contains("\\"))
                && lastComponent(tok).lowercased().contains("recomplauncher")
        }) {
            launcher = (idx, tokens[idx], nil)
        } else {
            return nil
        }
        guard let l = launcher,
              let play = tokens[(l.index + 1)...].firstIndex(of: "--play"),
              play + 1 < tokens.count else { return nil }
        let id = tokens[play + 1]
        guard validID(id) else { return nil }
        let data: URL
        if let flatpakID = l.flatpakID {
            data = URL(fileURLWithPath: home).appendingPathComponent(".var/app/\(flatpakID)/data/\(appFolder)")
        } else if let portable = portableDirectory(beside: expandHome(l.token, home: home)) {
            data = portable
        } else if let fallback = defaultDataDirectory(home: home, env: env) {
            data = fallback
        } else {
            return nil
        }
        return Match(id: id, dataDirectory: data)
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

    private static func scriptGame(at path: String) -> String? {
        guard let bytes = PS3File.read(URL(fileURLWithPath: path), limit: 65_536) else { return nil }
        let body = String(decoding: bytes, as: UTF8.self)
        guard let line = body.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("exec ") }) else { return nil }
        let args = EmulatorLaunch.tokenize(String(line.dropFirst(5)), backslashEscapes: true)
        guard let play = args.firstIndex(of: "--play"), play > 0, play + 1 < args.count else { return nil }
        let id = args[play + 1]
        return validID(id) ? id : nil
    }
}

struct RecompAchievements: LocalSource {
    let dataDirectory: URL
    let gameID: String
    let title: String

    struct Entry: Equatable, Sendable, Decodable {
        var id: Int
        var title: String
        var description: String
        var points: Int?
        var gamerscore: Int?
        var type: String?
        var bonus: Bool
        var icon: String?
        var native: Int?

        init(id: Int, title: String, description: String, points: Int? = nil, gamerscore: Int? = nil,
             type: String? = nil, bonus: Bool = false, icon: String? = nil, native: Int? = nil) {
            self.id = id; self.title = title; self.description = description; self.points = points
            self.gamerscore = gamerscore; self.type = type; self.bonus = bonus; self.icon = icon; self.native = native
        }

        enum CodingKeys: String, CodingKey { case id, title, description, points, gamerscore, type, bonus, icon, native }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let id = c.soft(FlexInt.self, forKey: .id)?.value else {
                throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "missing id")
            }
            self.init(id: id, title: c.soft(String.self, forKey: .title) ?? "",
                      description: c.soft(String.self, forKey: .description) ?? "",
                      points: c.soft(FlexInt.self, forKey: .points)?.value,
                      gamerscore: c.soft(FlexInt.self, forKey: .gamerscore)?.value,
                      type: c.soft(String.self, forKey: .type),
                      bonus: c.soft(Bool.self, forKey: .bonus) ?? false,
                      icon: c.soft(String.self, forKey: .icon),
                      native: c.soft(FlexInt.self, forKey: .native)?.value)
        }
    }

    struct List: Equatable, Sendable, Decodable {
        var source: String?
        var console: String?
        var draft: Bool
        var achievements: [Entry]

        init(source: String?, console: String?, draft: Bool, achievements: [Entry]) {
            self.source = source; self.console = console; self.draft = draft; self.achievements = achievements
        }

        enum CodingKeys: String, CodingKey { case source, console, draft, achievements }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let source = c.soft(String.self, forKey: .source)
            let raw = c.soft([Soft<Entry>].self, forKey: .achievements)
            guard raw != nil || source == "native" else {
                throw DecodingError.dataCorruptedError(forKey: .achievements, in: c, debugDescription: "unusable list")
            }
            var seen = Set<Int>()
            self.init(source: source, console: c.soft(String.self, forKey: .console),
                      draft: c.soft(Bool.self, forKey: .draft) ?? false,
                      achievements: (raw ?? []).compactMap(\.value).filter { seen.insert($0.id).inserted })
        }
    }

    struct UnlockInfo: Equatable, Sendable {
        var ranked: Bool
        /// Unix seconds for display (`nil` only when `at == 0`).
        var at: Int?
    }

    struct Snapshot: LocalSnapshot {
        var profile: String
        /// The game's id once aliases and packs are looked up. It can change while the game runs.
        var resolved: String
        var states: [String: PS3File.State]
        var ranked: Set<String>
        var unlocks: [Int: UnlockInfo]
        var list: List?
        var statusPresent: Bool
        var folderMissing = false
    }

    private struct Store: Decodable {
        struct Unlock: Decodable {
            var game: String
            var id: Int
            var at: Int
            var casual: Bool
            var reason: String
            var earlier: Bool
            var ranked: Bool?
            var test: Bool
            enum CodingKeys: String, CodingKey { case game, id, at, casual, reason, earlier, ranked, test }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                guard let game = c.soft(String.self, forKey: .game),
                      let id = c.soft(FlexInt.self, forKey: .id)?.value else {
                    throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "missing unlock fields")
                }
                self.game = game; self.id = id; at = c.soft(FlexInt.self, forKey: .at)?.value ?? 0
                casual = c.soft(Bool.self, forKey: .casual) ?? false; reason = c.soft(String.self, forKey: .reason) ?? ""
                earlier = c.soft(Bool.self, forKey: .earlier) ?? false; ranked = c.soft(Bool.self, forKey: .ranked)
                test = c.soft(Bool.self, forKey: .test) ?? false
            }
        }
        struct Session: Decodable {
            var game: String
            var started: Int
            enum CodingKeys: String, CodingKey { case game, started }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                guard let game = c.soft(String.self, forKey: .game) else {
                    throw DecodingError.dataCorruptedError(forKey: .game, in: c, debugDescription: "missing game")
                }
                self.game = game; started = c.soft(FlexInt.self, forKey: .started)?.value ?? 0
            }
        }
        var unlocks: [Unlock] = []
        var native: [String: [Entry]] = [:]
        var alias: [String: String] = [:]
        var sessions: [String: Session] = [:]
        init() {}
        /// `mine` is intentionally absent from CodingKeys.
        enum CodingKeys: String, CodingKey { case unlocks, native, alias, sessions }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // Not a list: unreadable, rather than a game with nothing unlocked.
            unlocks = (try c.decodeIfPresent([Soft<Unlock>].self, forKey: .unlocks) ?? []).compactMap(\.value)
            native = (c.soft([String: Soft<[Soft<Entry>]>].self, forKey: .native) ?? [:]).compactMapValues { $0.value?.compactMap(\.value) }
            alias = (c.soft([String: Soft<String>].self, forKey: .alias) ?? [:]).compactMapValues(\.value)
            sessions = (c.soft([String: Soft<Session>].self, forKey: .sessions) ?? [:]).compactMapValues(\.value)
        }
    }

    private var achievementsDir: URL { dataDirectory.appendingPathComponent("achievements") }
    private var storeURL: URL { achievementsDir.appendingPathComponent("store.json") }
    private var statusURL: URL { achievementsDir.appendingPathComponent("status.json") }
    private var listsDir: URL { achievementsDir.appendingPathComponent("lists") }
    private var devListsDir: URL { achievementsDir.appendingPathComponent("dev-lists") }
    private func key(_ resolved: String, _ id: Int) -> String { "recomp:\(resolved):\(id)" }

    /// Asked of the folder on Windows so nothing opens `store.json` while RecompLauncher is saving.
    func saved() -> [String: Date?] {
        var out: [String: Date?] = [
            storeURL.path: LocalFile.modified(storeURL.path),
            statusURL.path: LocalFile.modified(statusURL.path),
        ]
        for folder in [listsDir, devListsDir] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".json") {
                let path = folder.appendingPathComponent(name).path
                out[path] = LocalFile.modified(path)
            }
        }
        return out
    }

    /// Waits for a save to be over, before anything is opened: on Windows the next one fails while a file is open.
    func settled() async {
        let end = Date().addingTimeInterval(3)
        while LocalFile.areFresh(saved()), Date() < end { try? await Task.sleep(for: .milliseconds(100)) }
    }

    func snapshot() -> Snapshot? {
        let profile = dataDirectory.path + "\0" + gameID
        guard RecompLauncher.isFolder(dataDirectory) else {
            return Snapshot(profile: profile, resolved: gameID, states: [:], ranked: [], unlocks: [:],
                            list: nil, statusPresent: false, folderMissing: true)
        }
        guard let store = Self.loadStore(storeURL) else { return nil }
        let resolved = resolveID(store)
        let list = effectiveList(id: resolved, store: store)
        let statusPresent = FileManager.default.fileExists(atPath: statusURL.path)
        guard let list, !list.achievements.isEmpty else {
            return Snapshot(profile: profile, resolved: resolved, states: [:], ranked: [], unlocks: [:], list: nil, statusPresent: statusPresent)
        }
        let validIDs = Set(list.achievements.map(\.id))
        var states = [String: PS3File.State](), ranked = Set<String>(), unlocks = [Int: UnlockInfo]()
        for u in store.unlocks where u.game == resolved && u.test == list.draft && validIDs.contains(u.id) {
            let k = key(resolved, u.id)
            let isRanked = u.ranked ?? !u.casual
            let announceDate = (u.earlier || u.reason == "save_loaded" || u.at <= 0) ? nil : Date(timeIntervalSince1970: TimeInterval(u.at))
            let displayAt = u.at > 0 ? u.at : nil
            if let existing = states[k] {
                states[k] = .init(earned: true, date: existing.date ?? announceDate)
            } else {
                states[k] = .init(earned: true, date: announceDate)
            }
            if isRanked { ranked.insert(k) }
            if let prev = unlocks[u.id] {
                unlocks[u.id] = .init(ranked: prev.ranked || isRanked, at: isRanked && !prev.ranked ? (displayAt ?? prev.at) : (prev.at ?? displayAt))
            } else {
                unlocks[u.id] = .init(ranked: isRanked, at: displayAt)
            }
        }
        return Snapshot(profile: profile, resolved: resolved, states: states, ranked: ranked, unlocks: unlocks, list: list, statusPresent: statusPresent)
    }

    func panel(_ snapshot: Snapshot?, artwork: Bool = true) -> PanelPayload {
        let resolved = snapshot?.resolved ?? gameID
        let console = RecompLauncher.consoleName(snapshot?.list?.console)
        var p = PanelPayload(state: "noSet", message: "Play this game once from RecompLauncher to load its achievements. Not every game has them.")
        p.provider = "recomp"
        let details: [PanelPayload.Detail] = console.isEmpty ? [] : [.init(label: "Console", value: console)]
        p.game = .init(localID: "recomp:\(resolved)", title: title, consoleName: console, iconURL: "", raURL: RecompLauncher.gameURL(resolved), details: details)
        guard let snapshot else {
            p.state = "error"
            p.message = "RecompLauncher's achievements can't be read right now."
            return p
        }
        if snapshot.folderMissing {
            p.message = "Couldn't find RecompLauncher's data folder."
            return p
        }
        guard let list = snapshot.list, !list.achievements.isEmpty else {
            p.message = snapshot.statusPresent
                ? "Play this game once from RecompLauncher to load its achievements. Not every game has them."
                : "Sign in to RecompLauncher to earn achievements in this game."
            return p
        }
        let day = PanelBuilder.dayText(.current, .current)
        var unlockedRows = [PanelPayload.Row](), lockedRows = [PanelPayload.Row]()
        var unlockedIDs = Set<Int>()
        for entry in list.achievements {
            let k = key(resolved, entry.id)
            let info = snapshot.unlocks[entry.id]
            let unlocked = info != nil
            if unlocked { unlockedIDs.insert(entry.id) }
            let date = info?.at.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            let row = PanelPayload.Row(localID: k, title: entry.title, description: entry.description,
                                       points: RecompLauncher.points(points: entry.points, gamerscore: entry.gamerscore),
                                       badgeURL: "", unlocked: unlocked, hardcore: info?.ranked == true,
                                       unlockedDay: date.map(day), unlockedAt: info?.at,
                                       missable: !unlocked && entry.type == "missable",
                                       icon: RecompLauncher.validIcon(entry.icon))
            if unlocked { unlockedRows.append(row) } else { lockedRows.append(row) }
        }
        unlockedRows.sort { ($0.unlockedAt ?? 0) > ($1.unlockedAt ?? 0) }
        let rows = unlockedRows + lockedRows
        let total = rows.count, earned = unlockedRows.count, pct = earned * 100 / total
        let rankedCount = unlockedRows.filter(\.hardcore).count
        let award: String?
        if list.draft {
            award = nil
        } else {
            let nonBonus = list.achievements.filter { !$0.bonus }
            let wins = list.achievements.filter { $0.type == "win" }
            let progressions = list.achievements.filter { $0.type == "progression" }
            if !nonBonus.isEmpty, nonBonus.allSatisfy({ unlockedIDs.contains($0.id) }) {
                award = "Mastered"
            } else if !wins.isEmpty, wins.contains(where: { unlockedIDs.contains($0.id) }), progressions.allSatisfy({ unlockedIDs.contains($0.id) }) {
                award = "Beaten"
            } else {
                award = nil
            }
        }
        p.achievements = rows
        p.summary = .init(text: "You've unlocked \(pct == 100 ? "all achievements! " : "")\(earned)/\(total) (\(pct)%)",
                          pointsText: "\(unlockedRows.reduce(0) { $0 + ($1.points ?? 0) }) / \(rows.reduce(0) { $0 + ($1.points ?? 0) }) points",
                          hardcoreText: rankedCount > 0 ? "\(rankedCount) Ranked" : nil,
                          awardText: award, percent: pct)
        p.state = "matched"
        p.message = nil
        return p
    }

    private func resolveID(_ store: Store) -> String {
        let id = store.alias[gameID].flatMap { RecompLauncher.validID($0) ? $0 : nil } ?? gameID
        let hasOwn = readList(id) != nil
            || !(store.native[id]?.isEmpty ?? true)
            || store.unlocks.contains { $0.game == id }
        guard !hasOwn else { return id }
        let prefix = id + "--"
        let latest = store.sessions.values
            .filter { $0.game.hasPrefix(prefix) && RecompLauncher.validID($0.game) }
            .max { $0.started != $1.started ? $0.started < $1.started : $0.game < $1.game }
        return latest?.game ?? id
    }

    private func readList(_ id: String) -> List? {
        guard RecompLauncher.validID(id) else { return nil }
        return Self.loadList(devListsDir.appendingPathComponent("\(id).json"))
            ?? Self.loadList(listsDir.appendingPathComponent("\(id).json"))
    }

    private func effectiveList(id: String, store: Store) -> List? {
        let base = readList(id)
        let names = store.native[id] ?? []
        guard !names.isEmpty else { return base }
        var list = base ?? List(source: "native", console: "x360", draft: false, achievements: [])
        if list.achievements.isEmpty {
            list.achievements = names.map { n in
                var e = n
                if e.points == nil { e.points = RecompLauncher.points(points: nil, gamerscore: n.gamerscore) }
                return e
            }
        } else {
            let byID = Dictionary(names.map { ($0.id, $0) }) { a, _ in a }
            list.achievements = list.achievements.map { entry in
                var e = entry
                if let n = byID[e.native ?? e.id] {
                    if e.title.isEmpty { e.title = n.title }
                    if e.description.isEmpty { e.description = n.description }
                    if e.gamerscore == nil { e.gamerscore = n.gamerscore }
                    if e.points == nil, n.points != nil || n.gamerscore != nil {
                        e.points = RecompLauncher.points(points: n.points, gamerscore: n.gamerscore)
                    }
                }
                return e
            }
        }
        return list
    }

    // MARK: - JSON parsing (never reads `mine`)

    /// A number, or one written as text. Every number in these files fits 32 bits (dates included), so points can be added up safely.
    private struct FlexInt: Decodable {
        let value: Int
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            let number = (try? c.decode(Int.self)) ?? (try? c.decode(Double.self)).flatMap { Int(exactly: $0.rounded(.down)) }
                ?? (try? c.decode(String.self)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let number, (0...Int(UInt32.max)).contains(number) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid number")
            }
            value = number
        }
    }

    fileprivate struct Soft<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: any Decoder) throws {
            value = try? decoder.singleValueContainer().decode(T.self)
        }
    }

    private static func loadList(_ url: URL) -> List? {
        guard let data = PS3File.read(url, limit: 8 << 20) else { return nil }
        return try? JSONDecoder().decode(List.self, from: data)
    }

    /// Empty store when absent; nil when present but unreadable or unparseable.
    private static func loadStore(_ url: URL) -> Store? {
        guard FileManager.default.fileExists(atPath: url.path) else { return Store() }
        guard let data = PS3File.read(url, limit: 16 << 20) else { return nil }
        return try? JSONDecoder().decode(Store.self, from: data)
    }
}

private extension KeyedDecodingContainer {
    func soft<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        (try? decodeIfPresent(RecompAchievements.Soft<T>.self, forKey: key))??.value
    }
}
