import Foundation

public struct ShortcutInfo: Codable, Equatable, Sendable {
    public var appid: UInt32
    public var name: String
    public var exe: String
    public var launchOptions: String
    /// Set for an uninstalled library entry: nothing to launch, but the RA game is already known.
    public var gameId: Int?
    public var consoleId: Int?

    public init(appid: UInt32, name: String, exe: String, launchOptions: String, gameId: Int? = nil, consoleId: Int? = nil) {
        self.appid = appid; self.name = name; self.exe = exe; self.launchOptions = launchOptions
        self.gameId = gameId; self.consoleId = consoleId
    }
}

public enum Verification: String, Codable, Sendable { case verified, unrecognizedHash, unchecked, blocked, missing }

public enum Resolution: Equatable, Sendable {
    case notEmulator, noRom
    case matched(gameId: Int, consoleId: Int, verification: Verification)
    case notMatched(consoleId: Int?, verification: Verification)
}

/// Finds a shortcut's RetroAchievements game: remembered link, then fingerprint, then name (spec "Matching").
public actor Matcher {
    let ra: RAProviding
    let hasher: Fingerprinting
    let store: MatchStore

    public init(ra: RAProviding, hasher: Fingerprinting, store: MatchStore) {
        self.ra = ra; self.hasher = hasher; self.store = store
    }

    /// The same console list serves every shortcut, search and subset lookup. Keep the expensive
    /// title keys lazy: a library that matches by fingerprint usually doesn't need them at all.
    private final class Catalog {
        let list: [RAGameListEntry]
        var byID: [Int: Int] = [:], byHash: [String: Int] = [:]
        var extras: [String: [RAGameListEntry]] = [:]
        lazy var byTitle: [String: [Int]] = {
            var names: [String: [Int]] = [:]
            for (i, game) in list.enumerated() where !game.title.contains("[Subset - ") {
                for key in Titles.keys(game.title) { names[key, default: []].append(i) }
            }
            return names
        }()
        lazy var searchKeys = list.map { Titles.key($0.title) }

        init(_ list: [RAGameListEntry]) {
            self.list = list
            for (i, game) in list.enumerated() {
                if byID[game.id] == nil { byID[game.id] = i }
                for hash in game.hashes where byHash[hash] == nil { byHash[hash] = i }
                if game.title.contains("[Subset - "), Titles.subsetName(game.title) != nil {
                    for fam in Titles.families(game.title) { extras[fam, default: []].append(game) }
                }
            }
        }

        func subsets(_ gameId: Int) -> [RAGameListEntry] {
            guard !extras.isEmpty, let i = byID[gameId], Titles.subsetName(list[i].title) == nil else { return [] }
            var seen = Set<Int>(), out: [RAGameListEntry] = []
            for fam in Titles.families(list[i].title) {
                for sub in extras[fam] ?? [] where seen.insert(sub.id).inserted { out.append(sub) }
            }
            return out.sorted { $0.id < $1.id }
        }

        func baseID(_ gameId: Int) -> Int? {
            guard let i = byID[gameId] else { return nil }
            let title = list[i].title
            guard title.contains("[Subset - "), Titles.subsetName(title) != nil else { return gameId }
            let keys = Titles.families(title)
            return list.first { !$0.title.contains("[Subset - ") && !Titles.families($0.title).isDisjoint(with: keys) }?.id ?? gameId
        }

        func bestMatch(_ keys: Set<String>) -> RAGameListEntry? {
            // Prefer achievements, then the released game. The ID makes a tie independent of key order.
            let rank = { (g: RAGameListEntry) in (g.numAchievements == 0 ? 1 : 0, g.title.hasPrefix("~") ? 1 : 0, g.id) }
            return keys.flatMap { byTitle[$0] ?? [] }.map { list[$0] }.min { rank($0) < rank($1) }
        }
    }

    private var catalogs: [Int: Catalog] = [:]
    /// Avoids re-hashing unchanged multi-console ROMs on every visit once secondary consoles have been checked.
    private var checkedMultiConsole: [String: (size: Int64, modified: Double)] = [:]
    private func catalog(_ consoleId: Int, refresh: Bool = false) async throws -> Catalog {
        let list: [RAGameListEntry]
        if refresh, let cached = ra as? CachedRA {
            list = try await cached.gameList(consoleId: consoleId, maxAge: CachedRA.refreshListMaxAge)
        } else {
            list = try await ra.gameList(consoleId: consoleId)
        }
        // CachedRA returns the same array storage until the next refresh.
        if let saved = catalogs[consoleId], saved.list == list { return saved }
        let next = Catalog(list)
        catalogs[consoleId] = next
        return next
    }

    private struct RomState {
        var hash: String?
        var base: Verification
        var consoles: [Int]
        var size: Int64
        var modified: Double
        var hashesByConsole: [Int: String] = [:]

        var hasAnyHash: Bool { hash != nil || !hashesByConsole.isEmpty }
        func hash(for console: Int) -> String? { hashesByConsole[console] ?? (consoles.count <= 1 ? hash : nil) }
    }

    public func resolve(_ s: ShortcutInfo, refreshLists: Bool = false) async throws -> Resolution {
        guard let launch = EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions), launch.emulator != .rpcs3 else { return .notEmulator }
        guard let rom = launch.romPath else { return .noRom }
        let record = store.record(romPath: rom)
        let state = romState(rom, launch, preferred: record?.manual == true ? record?.consoleId : nil)
        // A different ROM under the same path gets a fresh automatic match. Manual choices stick.
        if let record, record.manual || !state.hasAnyHash || record.hash == state.hash(for: record.consoleId) {
            let console = record.consoleId
            var id = record.gameId
            if !record.manual { id = try await catalog(console, refresh: refreshLists).baseID(id) ?? id }
            let verified = try await verification(state, gameId: id, consoleId: console, refresh: refreshLists)
            if store.record(romPath: rom) != record { return try await resolve(s, refreshLists: refreshLists) }
            // Re-check hash lookup for automatic name-only matches whose ROM hash RA may have since added.
            if !record.manual, verified == .unrecognizedHash, state.hasAnyHash {
                let own = launch.emulator == .retroarch ? (launch.coreFile.map { Consoles.forCore(file: $0).map(\.id) } ?? []) : launch.emulator.consoles
                let hasOtherCandidates = own.isEmpty || own.contains { $0 != console }
                let romKey = MatchStore.key(rom)
                let alreadyChecked = !refreshLists && checkedMultiConsole[romKey].map { $0.size == state.size && $0.modified == state.modified } == true
                let shouldRehash = state.consoles == [console] && hasOtherCandidates && !alreadyChecked
                let lookupState = shouldRehash
                    ? romState(rom, launch, preferred: nil, bypassCache: true)
                    : state
                for candidate in lookupState.consoles {
                    guard let hash = lookupState.hash(for: candidate) else { continue }
                    let games = try await catalog(candidate, refresh: refreshLists)
                    if store.record(romPath: rom) != record { return try await resolve(s, refreshLists: refreshLists) }
                    if let i = games.byHash[hash], let matchedId = games.baseID(games.list[i].id) {
                        checkedMultiConsole.removeValue(forKey: romKey)
                        try? save(rom, matchedId, candidate, manual: false, lookupState)
                        return .matched(gameId: matchedId, consoleId: candidate, verification: .verified)
                    }
                }
                if shouldRehash { checkedMultiConsole[romKey] = (state.size, state.modified) }
            }
            if id != record.gameId || record.hash != state.hash(for: console) || record.size != state.size || record.modified != state.modified {
                try? save(rom, id, console, manual: record.manual, state)
            }
            return .matched(gameId: id, consoleId: console, verification: verified)
        }

        for console in state.consoles {
            guard let hash = state.hash(for: console) else { continue }
            let games = try await catalog(console, refresh: refreshLists)
            // A choice made while RA was answering takes priority over the automatic match.
            if store.record(romPath: rom)?.manual == true { return try await resolve(s, refreshLists: refreshLists) }
            if let i = games.byHash[hash], let id = games.baseID(games.list[i].id) {
                try? save(rom, id, console, manual: false, state)
                return .matched(gameId: id, consoleId: console, verification: .verified)
            }
        }

        let keys = Titles.keys(name: s.name, rom: rom)
        for console in state.consoles {
            let games = try await catalog(console, refresh: refreshLists)
            if store.record(romPath: rom)?.manual == true { return try await resolve(s, refreshLists: refreshLists) }
            if let best = games.bestMatch(keys) {
                try? save(rom, best.id, console, manual: false, state)
                return .matched(gameId: best.id, consoleId: console, verification: state.base)
            }
        }
        return .notMatched(consoleId: state.consoles.first, verification: state.base)
    }

    /// The base game a shortcut stands for in the library: its match, or the remembered one when RA can't be asked.
    func installedGame(_ s: ShortcutInfo) async -> Int? {
        guard EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions)?.emulator != .rpcs3 else { return nil }
        if case let .matched(gameId, consoleId, _) = try? await resolve(s) {
            return (try? await catalog(consoleId).baseID(gameId)) ?? gameId
        }
        return EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions)?.romPath.flatMap { store.record(romPath: $0)?.gameId }
    }

    public func choose(_ s: ShortcutInfo, gameId: Int, consoleId: Int) async throws -> Resolution {
        guard let launch = EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions), launch.emulator != .rpcs3 else { return .notEmulator }
        guard let rom = launch.romPath else { return .noRom }
        let state = romState(rom, launch, preferred: consoleId)
        try save(rom, gameId, consoleId, manual: true, state)
        return .matched(gameId: gameId, consoleId: consoleId, verification: try await verification(state, gameId: gameId, consoleId: consoleId))
    }

    public func search(query: String, consoleId: Int) async throws -> [RAGameListEntry] {
        let key = Titles.key(query)
        let games = try await catalog(consoleId)
        return Array(games.list.indices
            .filter { key.isEmpty || games.searchKeys[$0].contains(key) }
            .map { games.list[$0] }
            .sorted { ($0.numAchievements == 0 ? 1 : 0, $0.title) < ($1.numAchievements == 0 ? 1 : 0, $1.title) }
            .prefix(50))
    }

    /// The subsets of a game: same title plus a `[Subset - Name]` tag. Empty for a subset itself.
    public func subsets(gameId: Int, consoleId: Int) async throws -> [RAGameListEntry] {
        try await catalog(consoleId).subsets(gameId)
    }

    /// Hash, base verification and candidate consoles; the stored hash is reused while the file is unchanged.
    private func romState(_ rom: String, _ launch: EmulatorLaunch, preferred: Int?, bypassCache: Bool = false) -> RomState {
        let target = RomHasher.followPlaylist(rom)
        let meta = LocalFile.metadata(target)
        let size = meta.map { Int64(bitPattern: $0.size) } ?? 0
        let modified = meta?.modified.timeIntervalSince1970 ?? 0
        // Unchanged file with a stored fingerprint: skip hashing, disc images are slow to read.
        if !bypassCache, let r = store.record(romPath: rom), preferred == nil || preferred == r.consoleId,
           r.size == size, r.modified == modified, meta != nil, let h = r.hash {
            return RomState(hash: h, base: .unrecognizedHash, consoles: [r.consoleId], size: size, modified: modified, hashesByConsole: [r.consoleId: h])
        }
        let fps = hasher.allFingerprints(romPath: rom)
        let consoles = preferred.map { [$0] } ?? Consoles.candidates(emulator: launch.emulator, coreFile: launch.coreFile, fingerprints: fps)
        var hashesByConsole: [Int: String] = [:]
        var firstHash: String?
        var fallbackBase: Verification = .unchecked
        func fingerprintHash(for console: Int) -> String? {
            if let exact = fps.first(where: { $0.consoleId == console }) { return exact.hash }
            return fps.first(where: { Consoles.equivalentConsoles(for: $0.consoleId).contains(console) })?.hash
        }
        let toTry = consoles.isEmpty ? [0] : consoles
        for c in toTry {
            if c > 0, let h = fingerprintHash(for: c) {
                hashesByConsole[c] = h
                if firstHash == nil { firstHash = h }
                continue
            }
            switch hasher.fingerprint(romPath: rom, consoleId: c) {
            case .hash(let h):
                if c > 0 { hashesByConsole[c] = h }
                if firstHash == nil { firstHash = h }
            case .unsupportedFormat:
                break
            case .unreadable(.missing):
                return RomState(hash: nil, base: .missing, consoles: consoles, size: size, modified: modified)
            case .unreadable(.blocked):
                return RomState(hash: nil, base: .blocked, consoles: consoles, size: size, modified: modified)
            }
        }
        if firstHash != nil { fallbackBase = .unrecognizedHash }
        return RomState(hash: firstHash, base: fallbackBase, consoles: consoles, size: size, modified: modified, hashesByConsole: hashesByConsole)
    }

    private func verification(_ state: RomState, gameId: Int, consoleId: Int, refresh: Bool = false) async throws -> Verification {
        guard let hash = state.hash(for: consoleId) else { return state.base }
        let games = try await catalog(consoleId, refresh: refresh)
        if let i = games.byID[gameId], games.list[i].hashes.contains(hash) { return .verified }
        return games.subsets(gameId).contains { $0.hashes.contains(hash) } ? .verified : .unrecognizedHash
    }

    private func save(_ rom: String, _ gameId: Int, _ consoleId: Int, manual: Bool, _ state: RomState) throws {
        try store.save(romPath: rom, MatchRecord(gameId: gameId, consoleId: consoleId, manual: manual, hash: state.hash(for: consoleId), size: state.size, modified: state.modified))
    }
}
