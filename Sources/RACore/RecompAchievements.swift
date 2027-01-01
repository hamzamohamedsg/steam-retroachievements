import Foundation

struct RecompAchievements: LocalSource {
    let dataDirectory: URL
    let gameID: String
    let title: String
    /// Its achievements' real pictures by number, as far as they were found.
    var pictures = [Int: Data]()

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

    struct Board: Equatable, Sendable, Decodable {
        var id: String
        var title: String
        var description: String
        var format: String
        var kind: String
        var lowerIsBetter: Bool

        enum CodingKeys: String, CodingKey { case id, title, description, format, lower_is_better }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let id = c.soft(FlexID.self, forKey: .id)?.value,
                  let title = c.soft(String.self, forKey: .title)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "missing board id or title")
            }
            let format = c.soft(String.self, forKey: .format) ?? "score"
            let kind = RecompLauncher.timeFormats.contains(format.lowercased()) ? "time" : "score"
            self.id = id
            self.title = title
            self.description = c.soft(String.self, forKey: .description) ?? ""
            self.format = format
            self.kind = kind
            self.lowerIsBetter = c.soft(Bool.self, forKey: .lower_is_better) ?? (kind == "time")
        }
    }

    struct List: Equatable, Sendable, Decodable {
        var source: String?
        var console: String?
        var draft: Bool
        var achievements: [Entry]
        var leaderboards: [Board]

        init(source: String?, console: String?, draft: Bool, achievements: [Entry], leaderboards: [Board] = []) {
            self.source = source; self.console = console; self.draft = draft; self.achievements = achievements; self.leaderboards = leaderboards
        }

        enum CodingKeys: String, CodingKey { case source, console, draft, achievements, leaderboards }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let source = c.soft(String.self, forKey: .source)
            let raw = c.soft([Soft<Entry>].self, forKey: .achievements)
            guard raw != nil || source == "native" else {
                throw DecodingError.dataCorruptedError(forKey: .achievements, in: c, debugDescription: "unusable list")
            }
            var seen = Set<Int>(), seenBoards = Set<String>()
            self.init(source: source, console: c.soft(String.self, forKey: .console),
                      draft: c.soft(Bool.self, forKey: .draft) ?? false,
                      achievements: (raw ?? []).compactMap(\.value).filter { seen.insert($0.id).inserted },
                      leaderboards: (c.soft([Soft<Board>].self, forKey: .leaderboards) ?? []).compactMap(\.value).filter { seenBoards.insert($0.id).inserted })
        }
    }

    struct UnlockInfo: Equatable, Sendable {
        var ranked: Bool
        /// Unix seconds for display (`nil` only when `at == 0`).
        var at: Int?
    }

    struct BestResult: Equatable, Sendable {
        var value: Int64
        /// `true` = known non-Casual, `false` = Casual, `nil` = unknown session.
        var ranked: Bool?
        var at: Int?
    }

    struct BoardEntry: Equatable, Sendable {
        var board: Board
        var best: BestResult?
    }

    struct Snapshot: LocalSnapshot {
        var profile: String
        /// The game's id once aliases and packs are looked up. It can change while the game runs.
        var resolved: String
        var states: [String: PS3File.State]
        var ranked: Set<String>
        var unlocks: [Int: UnlockInfo]
        var progress: [Int: PanelPayload.Row.Progress] = [:]
        var boards: [BoardEntry] = []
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
            /// `true` when absent/null, `false` when a string reason is present, `nil` when malformed.
            var ranked: Bool?
            enum CodingKeys: String, CodingKey { case game, started, casual }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                guard let game = c.soft(String.self, forKey: .game) else {
                    throw DecodingError.dataCorruptedError(forKey: .game, in: c, debugDescription: "missing game")
                }
                self.game = game; started = c.soft(FlexInt.self, forKey: .started)?.value ?? 0
                if !c.contains(.casual) || (try? c.decodeNil(forKey: .casual)) == true {
                    ranked = true
                } else if (try? c.decode(String.self, forKey: .casual)) != nil {
                    ranked = false
                } else {
                    ranked = nil
                }
            }
        }
        struct ProgressPair: Decodable {
            var value: UInt64
            var target: UInt64
            init(from decoder: any Decoder) throws {
                let arr = try decoder.singleValueContainer().decode([Soft<FlexUInt64>].self)
                guard arr.count == 2, let value = arr[0].value?.value, let target = arr[1].value?.value else {
                    throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "invalid progress pair"))
                }
                self.value = value; self.target = target
            }
        }
        struct LeaderboardResult: Decodable {
            var game: String
            var session: String?
            var board: String
            var value: Int64
            var at: Int
            enum CodingKeys: String, CodingKey { case game, session, board, value, at }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                guard let game = c.soft(String.self, forKey: .game),
                      let board = c.soft(FlexID.self, forKey: .board)?.value,
                      let value = c.soft(FlexInt64.self, forKey: .value)?.value else {
                    throw DecodingError.dataCorruptedError(forKey: .board, in: c, debugDescription: "missing leaderboard result fields")
                }
                self.game = game; session = c.soft(String.self, forKey: .session)
                self.board = board; self.value = value; at = c.soft(FlexInt.self, forKey: .at)?.value ?? 0
            }
        }
        var unlocks: [Unlock] = []
        var native: [String: [Entry]] = [:]
        var alias: [String: String] = [:]
        var sessions: [String: Session] = [:]
        var progress: [String: [Int: ProgressPair]] = [:]
        var lboards: [LeaderboardResult] = []
        init() {}
        /// `mine` is intentionally absent from CodingKeys.
        enum CodingKeys: String, CodingKey { case unlocks, native, alias, sessions, progress, lboards }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // Not a list: unreadable, rather than a game with nothing unlocked.
            unlocks = (try c.decodeIfPresent([Soft<Unlock>].self, forKey: .unlocks) ?? []).compactMap(\.value)
            native = (c.soft([String: Soft<[Soft<Entry>]>].self, forKey: .native) ?? [:]).compactMapValues { $0.value?.compactMap(\.value) }
            alias = (c.soft([String: Soft<String>].self, forKey: .alias) ?? [:]).compactMapValues(\.value)
            sessions = (c.soft([String: Soft<Session>].self, forKey: .sessions) ?? [:]).compactMapValues(\.value)
            progress = (c.soft([String: Soft<[String: Soft<ProgressPair>]>].self, forKey: .progress) ?? [:]).compactMapValues { game in
                guard let map = game.value else { return nil }
                var out = [Int: ProgressPair]()
                for (k, v) in map {
                    if let id = Int(k), (0...Int(UInt32.max)).contains(id), let pair = v.value { out[id] = pair }
                }
                return out
            }
            lboards = (c.soft([Soft<LeaderboardResult>].self, forKey: .lboards) ?? []).compactMap(\.value)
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
        await RecompLauncher.waitUntilSettled(saved)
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
        for u in store.unlocks where followAlias(u.game, in: store) == resolved && u.test == list.draft && validIDs.contains(u.id) {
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
        var progress = [Int: PanelPayload.Row.Progress]()
        if let rawProgress = store.progress[resolved] {
            for (id, pair) in rawProgress where validIDs.contains(id) && unlocks[id] == nil && pair.target > 1 && pair.target <= UInt64(Int.max) {
                progress[id] = .init(value: Int(min(pair.value, pair.target)), target: Int(pair.target))
            }
        }
        var bestByBoard = [String: BestResult]()
        if !list.draft && !list.leaderboards.isEmpty {
            let lowerByID = Dictionary(list.leaderboards.map { ($0.id, $0.lowerIsBetter) }) { a, _ in a }
            for entry in store.lboards where followAlias(entry.game, in: store) == resolved {
                guard let lowerIsBetter = lowerByID[entry.board] else { continue }
                let isRanked = entry.session.flatMap { store.sessions[$0]?.ranked }
                let candidate = BestResult(value: entry.value, ranked: isRanked, at: entry.at > 0 ? entry.at : nil)
                if let prev = bestByBoard[entry.board], !Self.beats(candidate, prev, lowerIsBetter: lowerIsBetter) { continue }
                bestByBoard[entry.board] = candidate
            }
        }
        let boards = list.leaderboards.map { BoardEntry(board: $0, best: bestByBoard[$0.id]) }
        return Snapshot(profile: profile, resolved: resolved, states: states, ranked: ranked, unlocks: unlocks,
                        progress: progress, boards: boards, list: list, statusPresent: statusPresent)
    }

    private static func beats(_ a: BestResult, _ b: BestResult, lowerIsBetter: Bool) -> Bool {
        let tierA = a.ranked == true ? 1 : 0, tierB = b.ranked == true ? 1 : 0
        if tierA != tierB { return tierA > tierB }
        if a.value != b.value { return lowerIsBetter ? a.value < b.value : a.value > b.value }
        return (a.at ?? Int.max) < (b.at ?? Int.max)
    }

    func panel(_ snapshot: Snapshot?, artwork: Bool = true) -> PanelPayload {
        let resolved = snapshot?.resolved ?? gameID
        let console = RecompLauncher.consoleName(snapshot?.list?.console)
        var p = PanelPayload(state: .noSet, message: "Open this game's Achievements tab in RecompLauncher once to load its achievements. Not every game has them.")
        p.provider = .recomp
        let details: [PanelPayload.Detail] = console.isEmpty ? [] : [.init(label: "Console", value: console)]
        p.game = .init(localID: "recomp:\(resolved)", title: title, consoleName: console, iconURL: "", raURL: RecompLauncher.gameURL(resolved), details: details)
        guard let snapshot else {
            p.state = .error
            p.message = "RecompLauncher's achievements can't be read right now."
            return p
        }
        if snapshot.folderMissing {
            p.message = "Couldn't find RecompLauncher's data folder."
            return p
        }
        guard let list = snapshot.list, !list.achievements.isEmpty else {
            p.message = snapshot.statusPresent
                ? "Open this game's Achievements tab in RecompLauncher once to load its achievements. Not every game has them."
                : "Sign in to RecompLauncher to earn achievements in this game."
            return p
        }
        let isPS3 = list.console?.lowercased() == "ps3"
        let day = PanelBuilder.dayText(.current, .current)
        // RecompLauncher lists and counts bonus achievements apart: they're a subset here, like RetroAchievements' own.
        let bonus = list.achievements.contains { !$0.bonus } ? list.achievements.filter(\.bonus) : []
        let main = bonus.isEmpty ? list.achievements : list.achievements.filter { !$0.bonus }
        func fill(_ p: inout PanelPayload, _ entries: [Entry], award: String?) {
            var unlockedRows = [PanelPayload.Row](), lockedRows = [PanelPayload.Row]()
            for entry in entries {
                let info = snapshot.unlocks[entry.id]
                let unlocked = info != nil
                let date = info?.at.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                let row = PanelPayload.Row(localID: key(resolved, entry.id), title: entry.title, description: entry.description,
                                           grade: isPS3 ? RecompLauncher.trophyGrade(points: entry.points, gamerscore: entry.gamerscore) : nil,
                                           points: RecompLauncher.points(points: entry.points, gamerscore: entry.gamerscore),
                                           badgeURL: pictures[entry.id].map(RecompPictures.dataURL) ?? "", unlocked: unlocked, hardcore: info?.ranked == true,
                                           unlockedDay: date.map(day), unlockedAt: info?.at,
                                           missable: !unlocked && entry.type == "missable",
                                           icon: RecompLauncher.validIcon(entry.icon),
                                           progress: unlocked ? nil : snapshot.progress[entry.id])
                if unlocked { unlockedRows.append(row) } else { lockedRows.append(row) }
            }
            unlockedRows.sort { ($0.unlockedAt ?? 0) > ($1.unlockedAt ?? 0) }
            let rows = unlockedRows + lockedRows
            let total = rows.count, earned = unlockedRows.count, pct = earned * 100 / total
            let rankedCount = unlockedRows.filter(\.hardcore).count
            p.achievements = rows
            p.summary = .init(text: "You've unlocked \(pct == 100 ? "all achievements! " : "")\(earned)/\(total) (\(pct)%)",
                              pointsText: "\(unlockedRows.reduce(0) { $0 + ($1.points ?? 0) }) / \(rows.reduce(0) { $0 + ($1.points ?? 0) }) points",
                              hardcoreText: rankedCount > 0 ? "\(rankedCount) Ranked" : nil,
                              awardText: award, percent: pct)
            p.state = .matched
            p.message = nil
        }
        let award: String?
        if list.draft {
            award = nil
        } else {
            let isUnlocked = { (e: Entry) in snapshot.unlocks[e.id] != nil }
            let nonBonus = list.achievements.filter { !$0.bonus }
            let wins = list.achievements.filter { $0.type == "win" }
            let progressions = list.achievements.filter { $0.type == "progression" }
            if !nonBonus.isEmpty, nonBonus.allSatisfy(isUnlocked) {
                award = "Mastered"
            } else if wins.contains(where: isUnlocked), progressions.allSatisfy(isUnlocked) {
                award = "Beaten"
            } else {
                award = nil
            }
        }
        fill(&p, main, award: award)
        if !bonus.isEmpty {
            var subset = PanelPayload(state: .matched)
            subset.provider = .recomp
            subset.game = p.game
            subset.game?.localID = "recomp:\(resolved):bonus"
            subset.game?.title = "\(title) [Subset - Bonus]"
            fill(&subset, bonus, award: nil)
            p.subsets = [subset]
        }
        if !snapshot.boards.isEmpty {
            p.boards = snapshot.boards.map { item in
                let date = item.best?.at.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                return .init(id: item.board.id, title: item.board.title, description: item.board.description,
                             kind: item.board.kind, lowerIsBetter: item.board.lowerIsBetter,
                             score: item.best.map { RecompLauncher.formatScore($0.value, format: item.board.format) },
                             ranked: item.best?.ranked, at: item.best?.at, day: date.map(day))
            }
        }
        return p
    }

    private func followAlias(_ start: String, in store: Store) -> String {
        var current = start
        var visited = Set<String>([current])
        for _ in 0..<16 {
            guard let next = store.alias[current], RecompLauncher.validID(next), visited.insert(next).inserted else { break }
            current = next
        }
        return current
    }

    private func resolveID(_ store: Store) -> String {
        let id = followAlias(gameID, in: store)
        let hasOwn = readList(id).map { !$0.achievements.isEmpty } == true
            || !(store.native[id]?.isEmpty ?? true)
            || store.unlocks.contains { followAlias($0.game, in: store) == id }
        guard !hasOwn else { return id }
        let prefix = id + "--"
        if let latest = store.sessions.values
            .filter({ $0.game.hasPrefix(prefix) && RecompLauncher.validID($0.game) })
            .max(by: { $0.started != $1.started ? $0.started < $1.started : $0.game < $1.game }) {
            return followAlias(latest.game, in: store)
        }
        if let unlocked = store.unlocks
            .filter({ $0.game.hasPrefix(prefix) && RecompLauncher.validID($0.game) })
            .max(by: { $0.at != $1.at ? $0.at < $1.at : $0.game < $1.game }) {
            return followAlias(unlocked.game, in: store)
        }
        return id
    }

    private func readList(_ id: String) -> List? {
        guard RecompLauncher.validID(id) else { return nil }
        return Self.loadList(devListsDir.appendingPathComponent("\(id).json"))
            ?? Self.loadList(listsDir.appendingPathComponent("\(id).json"))
    }

    private func effectiveList(id: String, store: Store) -> List? {
        let base = readList(id)
        let names = store.native[id] ?? []
        var list: List
        if names.isEmpty {
            guard let base else { return nil }
            list = base
        } else {
            list = base ?? List(source: "native", console: "x360", draft: false, achievements: [])
            if list.achievements.isEmpty {
                list.achievements = names
            } else {
                let byID = Dictionary(names.map { ($0.id, $0) }) { a, _ in a }
                list.achievements = list.achievements.map { entry in
                    var e = entry
                    if let n = byID[e.native ?? e.id] {
                        if e.title.isEmpty { e.title = n.title }
                        if e.description.isEmpty { e.description = n.description }
                        if e.gamerscore == nil { e.gamerscore = n.gamerscore }
                        if e.points == nil { e.points = n.points }
                    }
                    return e
                }
            }
        }
        if (list.console == nil || list.console?.isEmpty == true || list.console?.lowercased() == "x360"),
           let origin = RecompLauncher.catalogOrigin(in: dataDirectory, id: id),
           !RecompLauncher.consoleName(origin).isEmpty {
            list.console = origin
        }
        return list
    }

    // MARK: - JSON parsing (never reads `mine`)

    /// A number, or one written as text (decimal or 0x hex). Every number in these files fits 32 bits (dates included), so points can be added up safely.
    private struct FlexInt: Decodable {
        let value: Int
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            let number: Int? = (try? c.decode(Int.self))
                ?? (try? c.decode(Double.self)).flatMap { Int(exactly: $0.rounded(.down)) }
                ?? (try? c.decode(String.self)).flatMap { raw -> Int? in
                    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if s.hasPrefix("0x") || s.hasPrefix("0X") { return Int(s.dropFirst(2), radix: 16) }
                    return Int(s)
                }
            guard let number, (0...Int(UInt32.max)).contains(number) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid number")
            }
            value = number
        }
    }

    private struct FlexUInt64: Decodable {
        let value: UInt64
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            let number = (try? c.decode(UInt64.self))
                ?? (try? c.decode(Double.self)).flatMap { d -> UInt64? in
                    let f = d.rounded(.down)
                    guard f.isFinite, f >= 0, f < 18_446_744_073_709_551_616.0 else { return nil }
                    return UInt64(exactly: f)
                }
                ?? (try? c.decode(String.self)).flatMap { UInt64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let number else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid uint64")
            }
            value = number
        }
    }

    private struct FlexInt64: Decodable {
        let value: Int64
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            let number = (try? c.decode(Int64.self))
                ?? (try? c.decode(Double.self)).flatMap { d -> Int64? in
                    let f = d.rounded(.down)
                    guard f.isFinite, f >= -9_223_372_036_854_775_808.0, f < 9_223_372_036_854_775_808.0 else { return nil }
                    return Int64(exactly: f)
                }
                ?? (try? c.decode(String.self)).flatMap { Int64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let number else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid int64")
            }
            value = number
        }
    }

    private struct FlexID: Decodable {
        let value: String
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            let raw: String?
            if let s = try? c.decode(String.self) {
                raw = s.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let n = try? c.decode(Int64.self) {
                raw = String(n)
            } else if let n = try? c.decode(UInt64.self) {
                raw = String(n)
            } else if let d = try? c.decode(Double.self), d.isFinite {
                raw = Int64(exactly: d).map(String.init) ?? UInt64(exactly: d).map(String.init)
            } else {
                raw = nil
            }
            guard let raw, !raw.isEmpty else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid id")
            }
            value = raw
        }
    }

    struct Soft<T: Decodable>: Decodable {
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

extension KeyedDecodingContainer {
    func soft<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        (try? decodeIfPresent(RecompAchievements.Soft<T>.self, forKey: key))??.value
    }
}
