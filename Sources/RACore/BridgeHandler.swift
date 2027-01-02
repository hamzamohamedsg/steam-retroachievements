import Foundation

/// Everything that needs a signed-in user.
public struct Services: Sendable {
    public let ra: CachedRA
    public let matcher: Matcher
    public let playtimeHistory: PlaytimeHistory
    /// Leaderboards go to RA directly, falling back to `ra`'s cache.
    let client: RAClient

    public init(credentials: RACredentials, dataDirectory: URL, transport: HTTPTransport = URLSessionTransport()) {
        let account = AccountFiles(credentials.username, in: dataDirectory)
        client = RAClient(credentials: credentials, transport: transport)
        ra = CachedRA(client: client, cache: DiskCache(directory: dataDirectory.appendingPathComponent("cache"), account: account))
        matcher = Matcher(ra: ra, hasher: RomHasher(), store: MatchStore(file: dataDirectory.appendingPathComponent("matches.json")))
        playtimeHistory = PlaytimeHistory(file: dataDirectory.appendingPathComponent("playtime.json"), account: account)
    }
}

/// What the Settings dialog in Steam asks the app to do.
public struct BridgeActions: Sendable {
    public var openURL: @Sendable (URL) async -> Void
    public var log: @Sendable (String, String) -> Void
    /// The signed-in username, and whether the app opens at login.
    public var account: @Sendable () async -> (username: String?, openAtLogin: Bool)
    /// nil on success, otherwise the error to show.
    public var signIn: @Sendable (_ username: String, _ apiKey: String) async -> String?
    public var signOut: @Sendable () async throws -> Void
    /// Returns the setting now in effect.
    public var setOpenAtLogin: @Sendable (Bool) async -> Bool
    /// Whether Steam's debug switch stays on after the app quits.
    public var keepDebugPort: @Sendable () async -> Bool
    /// Returns the setting now in effect.
    public var setKeepDebugPort: @Sendable (Bool) async -> Bool
    public var uninstall: @Sendable () async -> Void
    /// The newer version on GitHub, if there is one.
    public var updateVersion: @Sendable () async -> String?
    /// Takes no input, so the page can't choose what gets installed. nil when the new copy is starting, otherwise the error to show.
    public var installUpdate: @Sendable () async -> String?
    /// Takes no input, so the page can't choose what gets opened.
    public var openLog: @Sendable () async -> Void
    /// Copy Diagnostics only: whether signed in, and what to scrub.
    public var credentials: @Sendable () async -> RACredentials?
    public var steamState: @Sendable () async -> String
    /// A folder the user picked in the system's dialog, nil if they cancelled or there is none.
    public var chooseFolder: @Sendable () async -> String?
    /// A file the user picked in the system's dialog, nil if they cancelled or there is none.
    public var chooseFile: @Sendable () async -> String?

    public init(openURL: @escaping @Sendable (URL) async -> Void = { _ in }, log: @escaping @Sendable (String, String) -> Void = { _, _ in },
                account: @escaping @Sendable () async -> (username: String?, openAtLogin: Bool) = { (nil, false) },
                signIn: @escaping @Sendable (String, String) async -> String? = { _, _ in nil }, signOut: @escaping @Sendable () async throws -> Void = {},
                setOpenAtLogin: @escaping @Sendable (Bool) async -> Bool = { $0 },
                keepDebugPort: @escaping @Sendable () async -> Bool = { true }, setKeepDebugPort: @escaping @Sendable (Bool) async -> Bool = { $0 },
                uninstall: @escaping @Sendable () async -> Void = {},
                updateVersion: @escaping @Sendable () async -> String? = { nil }, installUpdate: @escaping @Sendable () async -> String? = { nil },
                openLog: @escaping @Sendable () async -> Void = {}, credentials: @escaping @Sendable () async -> RACredentials? = { nil },
                steamState: @escaping @Sendable () async -> String = { "" }, chooseFolder: @escaping @Sendable () async -> String? = { nil },
                chooseFile: @escaping @Sendable () async -> String? = { nil }) {
        self.openURL = openURL; self.log = log; self.account = account; self.signIn = signIn; self.signOut = signOut
        self.setOpenAtLogin = setOpenAtLogin; self.keepDebugPort = keepDebugPort; self.setKeepDebugPort = setKeepDebugPort; self.uninstall = uninstall; self.updateVersion = updateVersion; self.installUpdate = installUpdate
        self.openLog = openLog; self.credentials = credentials; self.steamState = steamState
        self.chooseFolder = chooseFolder; self.chooseFile = chooseFile
    }
}

/// The app side of the bridge protocol `steam/inject.js` speaks (plan Task 10).
public final class BridgeHandler: BridgeHandling {
    let services: @Sendable () async -> Services?
    let actions: BridgeActions
    let push: @Sendable (String) async -> Void
    let installed: @Sendable () -> Installed
    let hasher: any Fingerprinting
    /// The ROM folders the user added, as a JSON array of paths (older versions saved one plain path).
    let folderFile: URL?
    let settingsLock = NSLock()
    let locatedEmulators = LocatedEmulators()
    let artwork: SteamGridDB
    let rpcs3: any HTTPTransport
    let logFile: URL?
    let home: String
    let environment: [String: String]
    let shortcutFiles: @Sendable () -> [URL]
    private let community: CommunityAchievements?
    private struct CommunitySelection: Decodable { let appid: UInt32; let enabled: Bool }
    let monitor = RPCS3Monitor()
    let recompMonitor = LocalMonitor<RecompAchievements>()
    let ps3Titles = PS3Titles()
    let recompPictures = RecompPictureSearches()
    let recompLinks = RecompLinks()

    public init(services: @escaping @Sendable () async -> Services?, actions: BridgeActions, push: @escaping @Sendable (String) async -> Void,
                installed: @escaping @Sendable () -> Installed = { .detect() }, hasher: any Fingerprinting = RomHasher(), folderFile: URL? = nil,
                artwork: SteamGridDB = SteamGridDB(), logFile: URL? = nil, home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                rpcs3: any HTTPTransport = URLSessionTransport(), shortcutFiles: @escaping @Sendable () -> [URL] = { SteamShortcuts.files }) {
        community = folderFile.map { CommunityAchievements(directory: $0.deletingLastPathComponent(), home: home, environment: environment) }
        self.services = services; self.actions = actions; self.push = push; self.installed = installed; self.hasher = hasher
        self.folderFile = folderFile; self.artwork = artwork; self.logFile = logFile; self.home = home; self.environment = environment; self.rpcs3 = rpcs3; self.shortcutFiles = shortcutFiles
        for (e, path) in savedEmulators() { locatedEmulators.remember(e, at: path) }
    }

    struct ShortcutParams: Decodable { var shortcut: ShortcutInfo }
    /// `artwork`: false leaves out a PS3 game's pictures, which are megabytes. A recomp's are small and always come along.
    /// `first`: those of the trophies a page shows first come along even so.
    struct PanelParams: Decodable { var shortcut: ShortcutInfo; var artwork, first: Bool? }
    struct SearchParams: Decodable { var consoleId: Int; var query: String }
    struct ChooseParams: Decodable { var shortcut: ShortcutInfo; var gameId: Int; var consoleId: Int }
    struct LogParams: Decodable { var level: String; var message: String }
    struct URLParams: Decodable { var url: String }
    struct SearchResult: Encodable { var gameId: Int; var title, consoleName, iconURL: String; var numAchievements: Int }
    struct ConsoleResult: Encodable { var id: Int; var name: String }
    struct SignInParams: Decodable { var username, apiKey: String }
    struct SignInResult: Encodable { var error: String? }
    struct ToggleParams: Decodable { var on: Bool }
    struct EmulatorStatus: Encodable {
        var id, name: String
        var installed, chosen: Bool
        var path: String?
        enum CodingKeys: String, CodingKey { case id, name, installed, path, chosen }
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id); try c.encode(name, forKey: .name)
            try c.encode(installed, forKey: .installed); try c.encode(path, forKey: .path); try c.encode(chosen, forKey: .chosen)
        }
    }
    struct SettingsParams: Decodable { var shortcuts: [ShortcutLine]? }
    struct SettingsResult: Encodable { var ps3: PS3Options; var recomp: RecompOptions?; var username: String?; var openAtLogin, keepDebugPort: Bool; var emulators: [EmulatorStatus]; var updateVersion: String? }
    struct LocateEmulatorParams: Decodable { var emulator: Emulator; var path: String? }
    struct LocateEmulatorResult: Encodable {
        var path, error: String?
        enum CodingKeys: String, CodingKey { case path, error }
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(path, forKey: .path); try c.encode(error, forKey: .error)
        }
    }
    struct ForgetEmulatorParams: Decodable { var emulator: Emulator }
    struct ShortcutLine: Decodable { var exe, launchOptions: String; var appid: UInt32?; var name: String? }
    /// Override keys are a folder path and a console id (as text: JSON object keys).
    struct ScanParams: Decodable { var folders: [String]?; var folder: String?; var shortcuts: [ShortcutLine]; var consoleOverrides: [String: Int]; var emulatorOverrides: [String: Emulator] }
    struct Choice: Encodable { var id, name: String }
    struct ScanRow: Encodable {
        enum Status: String, Encodable, Equatable, Sendable {
            case ready, alreadyInSteam, noEmulator, chooseConsole
        }
        var id, title, folder: String
        var status: Status
        var statusText: String
        var consoleId: Int?, consoleName: String?, emulator: String?
        var emulatorChoices: [Choice]
        var shortcut: ShortcutSpec?
        /// The Steam game this ROM already is.
        var appid: UInt32?
        /// The files of the game's own icon and background, for `ps3Icon`.
        var iconPath, backgroundPath: String?
        /// The name to look for on SteamGridDB, when it's another one than the title.
        var artTitle: String?
        /// The real game name and the recomp project's own name (RecompLauncher rows only).
        var gameName, recompName: String?
    }
    struct FolderRow: Encodable { var path: String; var missing: Bool }
    struct ScanResult: Encodable { var folders: [FolderRow]; var items: [ScanRow] }
    struct PathParams: Decodable { var path: String }
    struct PathResult: Encodable { var path: String? }
    struct PlaytimeParams: Decodable { var shortcuts: [ShortcutInfo] }
    /// Steam's own units: whole minutes, and a Unix time. `unlocked`/`total`: the main set, for Steam's library tiles.
    /// `failed`: RA couldn't answer for it this time, so Steam keeps what it shows; absent otherwise.
    /// `recent`: what was unlocked in the last year, for the Friends tab in Big Picture.
    struct Playtime: Encodable { var appid: UInt32; var minutes = 0, lastPlayed = 0, twoWeeks = 0, unlocked = 0, total = 0; var failed: Bool?; var recent: [PanelPayload.Row]? }
    /// `since`: when the game started, a Unix time.
    struct UnlocksParams: Decodable { var since: Double }
    struct Unlock: Encodable { var id: Int; var title, description, image: String; var date: Int }
    struct ArtworkMatchParams: Decodable { var title: String; var gameId: Int?; var ps3: Bool? }
    /// `icon`: the same image as the file, base64: Steam only reads the file when it starts.
    struct ArtworkResult: Encodable { var images: [ArtworkImage]; var iconPath, icon: String? }
    struct ArtworkSearchParams: Decodable { var query: String }
    struct ArtworkOptionsParams: Decodable { var gameId: Int; var kind: String }
    struct ApplyArtworkParams: Decodable { var appid: UInt32; var kind, url: String }
    struct AutoArtworkParams: Decodable {
        var appid: UInt32
        var title: String?
        var gameId: Int?
        var kinds: Set<String>?
        var ps3, deferIcon: Bool?
    }
    struct ArtworkFileParams: Decodable { var kind: String }
    /// All nil when the user cancelled.
    struct ArtworkFileResult: Encodable { var name, ext, data, error: String? }
    struct MissingIconsParams: Decodable { var appids: [UInt32] }
    struct ArtworkIconParams: Decodable { var appid: UInt32; var data: Data }
    struct DiagnosticsParams: Decodable { var steamBuild: Int? }
    struct LeaderboardsParams: Decodable { var gameIds: [Int]; var fresh: Bool? }
    struct EntriesParams: Decodable { var id: Int; var offset: Int; var count: Int }
    struct ActivityParams: Decodable { var gameId: Int; var masters, comments, news: Bool }
    struct BestsParams: Decodable { var gameIds: [Int]; var since: Double }
    struct LibraryGame: Encodable, Equatable, Sendable {
        var gameId, consoleId: Int
        var title, consoleName, iconURL: String
        var boxArtURL: String?
        var lastPlayed, unlocked, total, minutes: Int
    }
    struct RomCandidatesParams: Decodable { var gameId, consoleId: Int; var title: String; var shortcuts: [ShortcutLine] }
    struct RomCandidate: Encodable, Equatable, Sendable { var path, name, folder: String; var likely, inSteam: Bool }
    struct RomCandidatesResult: Encodable { var consoleName: String; var folders: [FolderRow]; var items: [RomCandidate] }
    struct CheckRomParams: Decodable { var gameId, consoleId: Int; var title, path: String; var emulator: Emulator?; var shortcuts: [ShortcutInfo] }
    struct CheckRomResult: Encodable {
        var status: String
        var message, emulator: String?
        var emulatorChoices: [Choice]
        var problem: String?
        var shortcut: ShortcutSpec?
        /// The shortcut that already starts this ROM.
        var existing: ShortcutInfo?
    }
    struct ArtworkURLsParams: Decodable { var gameId: Int; var title: String }

    public func handle(method: String, params: Data) async throws -> Data {
        try await EmulatorLaunch.withLocated(locatedEmulators) {
            try await dispatch(method: method, params: params)
        }
    }

    private func dispatch(method: String, params: Data) async throws -> Data {
        let d = JSONDecoder()
        switch method {
        case "log":
            let p = try d.decode(LogParams.self, from: params)
            actions.log(p.level, p.message)
            return Data("null".utf8)
        case "communityGames":
            return try encode(await community?.catalog() ?? [])
        case "configureCommunity":
            let p = try d.decode(CommunitySelection.self, from: params)
            guard let community else { throw CommunityAchievements.Failure.unavailable }
            return try encode(await community.configure(p.appid, enabled: p.enabled))
        case "getPanel":
            let p = try d.decode(PanelParams.self, from: params)
            return try encode(await panel(p.shortcut, fresh: false, artwork: p.artwork ?? true, first: p.first ?? false))
        case "refreshPanel":
            let p = try d.decode(PanelParams.self, from: params)
            return try encode(await panel(p.shortcut, fresh: true, artwork: p.artwork ?? true, first: p.first ?? false))
        case "chooseGame":
            let p = try d.decode(ChooseParams.self, from: params)
            guard let s = await services() else { return try encode(PanelBuilder.signedOut()) }
            let resolution = try await s.matcher.choose(p.shortcut, gameId: p.gameId, consoleId: p.consoleId)
            return try encode(await payload(for: resolution, p.shortcut, s, fresh: true))
        case "searchGames":
            let p = try d.decode(SearchParams.self, from: params)
            guard let s = await services() else { return try encode([SearchResult]()) }
            return try encode(try await s.matcher.search(query: p.query, consoleId: p.consoleId).map {
                SearchResult(gameId: $0.id, title: $0.title, consoleName: $0.consoleName,
                             iconURL: PanelBuilder.media + $0.imageIcon, numAchievements: $0.numAchievements)
            })
        case "consoles":
            return try encode(Consoles.all.map { ConsoleResult(id: $0.id, name: $0.name) })
        case "settings":
            let (username, openAtLogin) = await actions.account()
            let shortcuts = (try? d.decode(SettingsParams.self, from: params))?.shortcuts ?? []
            let (found, chosen) = resolvedInstalled(shortcuts: shortcuts)
            return try encode(SettingsResult(ps3: ps3Options(found.emulators[.rpcs3]?.exe), recomp: recompOptions(shortcuts: shortcuts), username: username, openAtLogin: openAtLogin, keepDebugPort: await actions.keepDebugPort(),
                                             emulators: Emulator.allCases.map { e in
                                                 let launcher = found.emulators[e]
                                                 let path = launcher.map { $0.args.isEmpty ? $0.exe : "\($0.exe) \($0.args)" }
                                                 return EmulatorStatus(id: e.rawValue, name: e.displayName, installed: launcher != nil, chosen: chosen.contains(e), path: path)
                                             },
                                             updateVersion: await actions.updateVersion()))
        case "configurePS3":
            return try encode(await configurePS3(d.decode(PS3Selection.self, from: params)))
        case "configureRecomp":
            return try encode(await configureRecomp(d.decode(RecompSelection.self, from: params)))
        case "localProgress":
            return try encode(await localProgress(d.decode(PlaytimeParams.self, from: params).shortcuts))
        case "recompNames":
            return try encode(await recompNames(d.decode(PlaytimeParams.self, from: params).shortcuts))
        case "localPoll":
            let p = try d.decode(LocalPoll.self, from: params)
            if CommunityAchievements.packages[p.shortcut.appid] != nil, let community {
                return try await community.request(p.shortcut.appid, p.start ? "start" : "poll")
            }
            let since = p.since.map(Date.init(timeIntervalSince1970:))
            if Self.isPS3(p.shortcut) {
                // Looked up once, when the game starts: finding RPCS3 and the game can take a walk through the disk.
                let known = p.start ? nil : await monitor.provider(p.shortcut.appid)
                guard p.start || known != nil, let provider = ps3Provider(p.shortcut, known: known, detected: detectedRPCS3) else { return try encode(RPCS3Monitor.Update(restart: true)) }
                return try encode(await monitor.poll(provider, appid: p.shortcut.appid, start: p.start, since: since))
            }
            let known = p.start ? nil : await recompMonitor.provider(p.shortcut.appid)
            guard p.start || known != nil, var provider = recompProvider(p.shortcut, known: known) else { return try encode(LocalMonitor<RecompAchievements>.Update(restart: true)) }
            await provider.settled()
            var update = await recompMonitor.poll(provider, appid: p.shortcut.appid, start: p.start, since: since)
            // Only look up pictures on start or when a new matched snapshot was just read (e.g. a pack subgame resolved mid-session),
            // never re-opening store.json or walking ROM folders on idle 3 s polls.
            if (p.start || update.panel?.state == .matched), provider.pictures.isEmpty,
               let snap = await recompMonitor.snapshot(p.shortcut.appid) {
                provider = await withPictures(provider, snap, p.shortcut, cooldown: 300)
                if !provider.pictures.isEmpty {
                    await recompMonitor.replace(provider, p.shortcut.appid)
                    if update.panel != nil { update.panel = provider.panel(snap) }
                }
            }
            return try encode(update)
        case "ps3Icon":
            return try encode(ps3Icon(d.decode(PathParams.self, from: params).path))
        case "ps3TrophyIcons":
            let shortcuts = (try? d.decode(SettingsParams.self, from: params))?.shortcuts ?? []
            return try encode(ps3TrophyIcons(resolvedInstalled(shortcuts: shortcuts).installed.emulators[.rpcs3]?.exe))
        case "ps3About":
            return try encode(await ps3About(d.decode(PS3AboutParams.self, from: params)))
        case "recompAbout":
            return try encode(await recompAbout(d.decode(RecompAboutParams.self, from: params)))
        case "ps3Picture":
            return try encode(ps3Picture(d.decode(PS3PictureParams.self, from: params)))
        case "localStop":
            let appid = try d.decode(ShortcutParams.self, from: params).shortcut.appid
            if CommunityAchievements.packages[appid] != nil { await community?.stop(appid) }
            await monitor.reset(appid)
            await recompMonitor.reset(appid)
            return Data("null".utf8)
        case "locateEmulator":
            let p = try d.decode(LocateEmulatorParams.self, from: params)
            return try encode(await locateEmulator(p))
        case "forgetEmulator":
            let p = try d.decode(ForgetEmulatorParams.self, from: params)
            try forgetEmulator(p.emulator)
            return Data("null".utf8)
        case "signIn":
            let p = try d.decode(SignInParams.self, from: params)
            return try encode(SignInResult(error: await actions.signIn(p.username, p.apiKey)))
        case "signOut":
            try await actions.signOut()
            return Data("null".utf8)
        case "setOpenAtLogin":
            return try encode(await actions.setOpenAtLogin(try d.decode(ToggleParams.self, from: params).on))
        case "setKeepDebugPort":
            return try encode(await actions.setKeepDebugPort(try d.decode(ToggleParams.self, from: params).on))
        case "uninstall":
            await actions.uninstall()
            return Data("null".utf8)
        case "installUpdate":
            return try encode(SignInResult(error: await actions.installUpdate()))
        case "scanGames":
            return try encode(await scan(try d.decode(ScanParams.self, from: params)))
        case "manualGame":
            return try encode(manualGame(try d.decode(ManualGameParams.self, from: params)))
        case "browse":
            return try encode(browse(try d.decode(BrowseParams.self, from: params)))
        case "gameStorage":
            return try encode(gameStorage(try d.decode(StorageParams.self, from: params)))
        case "gameFiles":
            return try encode(gameFiles(try d.decode(GameFilesParams.self, from: params)))
        case "deleteGameFiles":
            return try encode(deleteGameFiles(try d.decode(GameFilesParams.self, from: params)))
        case "checkLaunch":
            let p = try d.decode(CheckLaunchParams.self, from: params)
            return try encode(CheckLaunchResult(tracked: tracksAchievements(exe: p.exe, launchOptions: p.launchOptions)))
        case "chooseFolder":
            return try encode(PathResult(path: await actions.chooseFolder()))
        case "chooseRomFile":
            return try encode(PathResult(path: await actions.chooseFile()))
        case "library":
            let p = try d.decode(PlaytimeParams.self, from: params)
            guard let s = await services() else { return try encode([LibraryGame]()) }
            return try encode(try await Library.load(shortcuts: p.shortcuts, services: s))
        case "romCandidates":
            let p = try d.decode(RomCandidatesParams.self, from: params)
            return try encode(romCandidates(p))
        case "checkRom":
            let p = try d.decode(CheckRomParams.self, from: params)
            guard let s = await services() else { throw BridgeError.signedOut }
            let shortcuts = p.shortcuts.map { ShortcutLine(exe: $0.exe, launchOptions: $0.launchOptions) }
            return try encode(try await Library.checkRom(p, services: s, installed: resolvedInstalled(shortcuts: shortcuts).installed, hasher: hasher))
        case "artworkURLs":
            let p = try d.decode(ArtworkURLsParams.self, from: params)
            return try encode(try await artworkURLs(p))
        case "addRomFolder":
            return try encode(SignInResult(error: addRomFolder(try d.decode(PathParams.self, from: params).path)))
        case "removeRomFolder":
            let path = Self.folderPath(try d.decode(PathParams.self, from: params).path)
            let key = MatchStore.key(Self.resolvePath(path))
            try settingsLock.withLock {
                try saveFolders(savedFolders().filter { $0 != path && MatchStore.key(Self.resolvePath($0)) != key })
            }
            return Data("null".utf8)
        case "playtimes":
            let p = try d.decode(PlaytimeParams.self, from: params)
            guard let s = await services() else { return try encode([Playtime]()) }
            return try encode(try await playtimes(p.shortcuts, s))
        case "unlocks":
            let p = try d.decode(UnlocksParams.self, from: params)
            guard let s = await services() else { return try encode([Unlock]()) }
            // Ten minutes back covers an unlock that reaches RA late; a minute before `since` allows for clock drift.
            let since = Date(timeIntervalSince1970: p.since - 60)
            return try encode(try await s.ra.recentUnlocks(minutes: 10).filter { $0.date >= since }.map {
                Unlock(id: $0.achievementId, title: $0.title, description: $0.description,
                       image: "\(PanelBuilder.media)/Badge/\($0.badgeName).png", date: Int($0.date.timeIntervalSince1970))
            })
        case "leaderboards":
            let p = try d.decode(LeaderboardsParams.self, from: params)
            guard let s = await services() else { return try encode([LeaderboardSet]()) }
            // The game's own boards, then each subset's; a subset RA can't answer for is left out rather than failing the rest.
            var sets: [LeaderboardSet] = []
            for (i, id) in p.gameIds.prefix(20).enumerated() {
                do { sets.append(try await s.leaderboards(gameId: id, fresh: p.fresh ?? false)) } catch { if i == 0 { throw error } }
            }
            return try encode(sets)
        case "activity":
            let p = try d.decode(ActivityParams.self, from: params)
            guard let s = await services() else { return try encode(CommunityActivity()) }
            return try encode(await s.activity(gameId: p.gameId, masters: p.masters, comments: p.comments, news: p.news))
        case "leaderboardEntries":
            let p = try d.decode(EntriesParams.self, from: params)
            guard let s = await services() else { return try encode(LeaderboardEntriesPage(total: 0, entries: [])) }
            return try encode(try await s.leaderboardEntries(id: p.id, offset: p.offset, count: p.count))
        case "leaderboardBests":
            let p = try d.decode(BestsParams.self, from: params)
            guard let s = await services() else { return try encode([LeaderboardBest]()) }
            // A minute before `since` allows for clock drift, as with unlocks.
            return try encode(try await s.leaderboardBests(gameIds: Array(p.gameIds.prefix(20)), since: Date(timeIntervalSince1970: p.since - 60)))
        case "artworkMatch":
            let p = try d.decode(ArtworkMatchParams.self, from: params)
            return try encode(try await artworkMatch(p))
        case "chooseArtworkFile":
            return try encode(await chooseArtworkFile(kind: try d.decode(ArtworkFileParams.self, from: params).kind))
        case "saveArtworkIcon":
            let p = try d.decode(ArtworkIconParams.self, from: params)
            guard SteamGridDB.imageType(p.data) == "png", p.data.count <= SteamGridDB.maxImageBytes else { throw RAError.decoding }
            return try encode(result([], icon: p.data, appid: p.appid))
        case "missingIcons":
            return try encode(SteamShortcuts.missingIcons(try d.decode(MissingIconsParams.self, from: params).appids, files: shortcutFiles()))
        case "artworkSearch":
            return try encode(try await artwork.search(try d.decode(ArtworkSearchParams.self, from: params).query))
        case "artworkOptions":
            let p = try d.decode(ArtworkOptionsParams.self, from: params)
            return try encode(try await artwork.options(gameId: p.gameId, kind: p.kind))
        case "applyArtwork":
            let p = try d.decode(ApplyArtworkParams.self, from: params)
            let r = try await artwork.fetch(kind: p.kind, url: p.url)
            return try encode(result(r.image.map { [$0] } ?? [], icon: r.icon, appid: p.appid))
        case "autoArtwork":
            let p = try d.decode(AutoArtworkParams.self, from: params)
            let art: (images: [ArtworkImage], icon: Data?)
            if let id = p.gameId { art = try await artwork.art(gameId: id, kinds: p.kinds) }
            else if let title = p.title { art = try await artwork.art(title: title, kinds: p.kinds, years: p.ps3 == true ? SteamGridDB.ps3Years : nil) } else { art = ([], nil) }
            // A bulk fill rechecks Steam before writing. The file may now contain the user's own icon.
            if p.deferIcon == true {
                return try encode(ArtworkResult(images: art.images, iconPath: nil, icon: art.icon?.base64EncodedString()))
            }
            return try encode(result(art.images, icon: art.icon, appid: p.appid))
        case "openLog":
            await actions.openLog()
            return Data("null".utf8)
        case "diagnostics":
            return try encode(await diagnostics(steamBuild: try d.decode(DiagnosticsParams.self, from: params).steamBuild))
        case "openURL":
            let p = try d.decode(URLParams.self, from: params)
            guard BridgeRouter.isAllowedExternalURL(p.url) || recompLinks.contains(p.url), let url = URL(string: p.url) else { throw BridgeError.urlNotAllowed }
            await actions.openURL(url)
            return Data("null".utf8)
        default:
            throw BridgeError.unknownMethod(method)
        }
    }

    enum BridgeError: Error { case unknownMethod(String), urlNotAllowed, signedOut }

    /// The whole text is scrubbed here, so the page never holds the raw log.
    private func diagnostics(steamBuild: Int?) async -> String {
        let credentials = await actions.credentials(), found = resolvedInstalled().installed.emulators
        let emulators = Emulator.allCases.filter { found[$0] != nil }.map(\.displayName)
        let report = """
        Steam RetroAchievements \(UpdateChecker.currentVersion)
        OS: \(Diagnostics.operatingSystem)
        Steam build: \(steamBuild.map(String.init) ?? "unknown")
        Signed in: \(credentials == nil ? "no" : "yes")
        Emulators detected: \(emulators.isEmpty ? "none" : emulators.joined(separator: ", "))
        Steam connection: \(await actions.steamState())

        Last \(Diagnostics.logLines) log lines:
        \(Diagnostics.lastLines(of: logFile) ?? "No log file")
        """
        return Diagnostics.scrub(report, home: home, secrets: [credentials?.username, credentials?.apiKey, artwork.key].compactMap { $0 })
    }

    private func result(_ images: [ArtworkImage], icon: Data?, appid: UInt32) -> ArtworkResult {
        ArtworkResult(images: images, iconPath: icon.flatMap { saveIcon($0, appid: appid) }, icon: icon?.base64EncodedString())
    }

    var cache: DiskCache? { folderFile.map { DiskCache(directory: $0.deletingLastPathComponent().appendingPathComponent("cache")) } }

    /// Remembered per title once found: a list of games asks for the same ones every time it opens.
    private func artworkMatch(_ p: ArtworkMatchParams) async throws -> ArtworkMatch {
        // Two games of the same name can be a PS3 one and an older one. "2": earlier versions saved the wrong game for some titles.
        let key = "art-" + (p.gameId.map { "game-\($0)" } ?? (p.ps3 == true ? "ps3-" : "2-") + String(Titles.key(SteamGridDB.clean(p.title)).prefix(100)))
        if let hit = cache?.get(key, as: ArtworkMatch.self), Date().timeIntervalSince(hit.savedAt) < Library.artworkMaxAge { return hit.value }
        let match = try await artwork.match(title: p.title, gameId: p.gameId, years: p.ps3 == true ? SteamGridDB.ps3Years : nil)
        if !match.images.isEmpty { cache?.put(key, match) }
        return match
    }

    private func chooseArtworkFile(kind: String) async -> ArtworkFileResult {
        guard let path = await actions.chooseFile() else { return ArtworkFileResult() }
        let name = (path as NSString).lastPathComponent
        let resolved = Self.resolvePath(path)
        guard let meta = LocalFile.metadata(resolved), meta.type == .typeRegular else {
            return ArtworkFileResult(error: "\(name) isn't a PNG or JPEG image.")
        }
        guard meta.size <= UInt64(SteamGridDB.maxImageBytes) else { return ArtworkFileResult(error: "\(name) is larger than 20 MB.") }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: resolved)), let ext = SteamGridDB.imageType(data) else {
            return ArtworkFileResult(error: "\(name) isn't a PNG or JPEG image.")
        }
        guard kind != "icon" || ext == "png" else { return ArtworkFileResult(error: "Icons have to be PNG images.") }
        return ArtworkFileResult(name: name, ext: ext, data: data.base64EncodedString())
    }

    /// Steam reads a shortcut's icon from a file, so it has to stay on disk.
    private func saveIcon(_ data: Data, appid: UInt32) -> String? {
        guard let folder = folderFile?.deletingLastPathComponent().appendingPathComponent("icons") else { return nil }
        let file = folder.appendingPathComponent("\(appid).png")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? data.write(to: file, options: .atomic)) == nil ? nil : file.path
    }

    static func isFolder(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    static func folderPath(_ path: String) -> String {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).path
    }
    private var defaultFolder: String { Scanner.defaultFolder(home: URL(fileURLWithPath: home)).path }
    static func resolvePath(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }

    func romFolders(_ override: [String]? = nil) -> [FolderRow] {
        let saved = savedFolders()
        let paths = (override ?? (saved.isEmpty ? [defaultFolder] : saved)).map(Self.folderPath)
        return paths.map { FolderRow(path: $0, missing: !Self.isFolder($0)) }
    }

    private func existingRomPaths(_ shortcuts: [ShortcutLine]) -> Set<String> {
        Set(shortcuts.compactMap { EmulatorLaunch.parse(exe: $0.exe, launchOptions: $0.launchOptions)?.romPath })
    }

    /// Folders that are gone (an SD card taken out) stay in the list so they work again when it's back.
    private func savedFolders() -> [String] {
        guard let data = folderFile.flatMap({ try? Data(contentsOf: $0) }) else { return [] }
        if let list = try? JSONDecoder().decode([String].self, from: data) { return list.filter { !$0.isEmpty } }
        let old = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return old.isEmpty ? [] : [old]
    }

    private func saveFolders(_ folders: [String]) throws {
        guard let folderFile else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: folderFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(folders).write(to: folderFile, options: .atomic)
    }

    /// nil on success, otherwise the error to show.
    private func addRomFolder(_ typed: String) -> String? {
        let path = Self.folderPath(typed)
        guard !path.isEmpty, Self.isFolder(path) else { return "That isn't a folder that exists." }
        do {
            try settingsLock.withLock {
                var saved = savedFolders()
                if saved.isEmpty { saved.append(defaultFolder) }
                let key = MatchStore.key(Self.resolvePath(path))
                if !saved.contains(where: { MatchStore.key(Self.resolvePath($0)) == key }) { try saveFolders(saved + [path]) }
            }
            return nil
        } catch { return "Couldn't save the ROM folders. Check that the app can write to its data folder." }
    }

    private var emulatorsFile: URL? { folderFile?.deletingLastPathComponent().appendingPathComponent("emulators.json") }

    private func savedEmulators() -> [Emulator: String] {
        guard let data = emulatorsFile.flatMap({ try? Data(contentsOf: $0) }),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var out: [Emulator: String] = [:]
        for (k, v) in raw { if let e = Emulator(rawValue: k) { out[e] = v } }
        return out
    }

    private func saveEmulators(_ map: [Emulator: String]) throws {
        guard let emulatorsFile else { throw CocoaError(.fileWriteUnknown) }
        let raw = Dictionary(uniqueKeysWithValues: map.map { ($0.key.rawValue, $0.value) })
        try FileManager.default.createDirectory(at: emulatorsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(raw).write(to: emulatorsFile, options: .atomic)
    }

    /// Applies chosen overrides (if still on disk) over detected emulators over launchers learned from Steam shortcuts.
    func resolvedInstalled(shortcuts: [ShortcutLine] = []) -> (installed: Installed, chosen: Set<Emulator>) {
        var inst = installed()
        if !shortcuts.isEmpty {
            inst = EmulatorFinder.learn(from: shortcuts.map { ($0.exe, $0.launchOptions) }, into: inst)
        }
        var chosen = Set<Emulator>()
        let fm = FileManager.default
        for (e, path) in savedEmulators() {
            var exe = path
            if path.lowercased().hasSuffix(".app") {
                guard let resolved = EmulatorFinder.bundleExecutable(at: URL(fileURLWithPath: path)) else { continue }
                exe = resolved
            }
            guard fm.fileExists(atPath: exe) else { continue }
            inst.emulators[e] = Launcher(exe: exe)
            chosen.insert(e)
            if e == .retroarch {
                let folder = URL(fileURLWithPath: exe).deletingLastPathComponent()
                let configured = (try? String(contentsOf: folder.appendingPathComponent("retroarch.cfg"), encoding: .utf8))
                    .flatMap { Installed.libretroDirectory(config: $0, configFolder: folder, home: URL(fileURLWithPath: home)) }
                let extra = [configured, folder.appendingPathComponent("cores")].compactMap { $0 }
                    .filter { dir in Self.isFolder(dir.path) && !inst.coresDirectories.contains { $0.path == dir.path } }
                if !extra.isEmpty { inst.coresDirectories = extra + inst.coresDirectories }
            }
        }
        return (inst, chosen)
    }

    func detectedRPCS3() -> String? { resolvedInstalled().installed.emulators[.rpcs3]?.exe }

    private func locateEmulator(_ p: LocateEmulatorParams) async -> LocateEmulatorResult {
        let raw: String
        if let typed = p.path {
            raw = typed
        } else if let picked = await actions.chooseFile() {
            raw = picked
        } else {
            return LocateEmulatorResult(path: nil, error: nil)
        }
        let resolved = EmulatorFinder.resolveLocated(raw, for: p.emulator)
        if let path = resolved.path {
            do {
                try settingsLock.withLock {
                    var saved = savedEmulators()
                    saved[p.emulator] = path
                    try saveEmulators(saved)
                    locatedEmulators.forget(p.emulator)
                    locatedEmulators.remember(p.emulator, at: path)
                }
            } catch { return LocateEmulatorResult(path: nil, error: "Couldn't save the emulator location. Check the app's data folder.") }
        }
        return LocateEmulatorResult(path: resolved.path, error: resolved.error)
    }

    private func forgetEmulator(_ emulator: Emulator) throws {
        try settingsLock.withLock {
            var saved = savedEmulators()
            saved.removeValue(forKey: emulator)
            try saveEmulators(saved)
            locatedEmulators.forget(emulator)
        }
    }

    private func scan(_ p: ScanParams) async -> ScanResult {
        let installed = resolvedInstalled(shortcuts: p.shortcuts).installed
        // Typed folders are a one-off; with nothing saved, the default folder is scanned.
        let folders = romFolders(p.folders ?? p.folder.map { [$0] })
        let emulatorOverrides = Dictionary(p.emulatorOverrides.compactMap { k, v in Int(k).map { ($0, v) } }) { a, _ in a }
        let scanner = Scanner(installed: installed, hasher: hasher)
        var seen = Set<String>()
        let items = folders.filter { !$0.missing }.flatMap {
            scanner.scan(folder: URL(fileURLWithPath: $0.path), existingRomPaths: [], consoleOverrides: p.consoleOverrides, emulatorOverrides: emulatorOverrides)
        }.filter { seen.insert(MatchStore.key($0.romPath)).inserted }
        // The Steam game each ROM already is. One of these doesn't need a console or an emulator any more.
        let launches = p.shortcuts.compactMap { line -> (ShortcutLine, EmulatorLaunch, String)? in
            guard let launch = EmulatorLaunch.parse(exe: line.exe, launchOptions: line.launchOptions), let rom = launch.romPath else { return nil }
            return (line, launch, rom)
        }
        let inSteam = Dictionary(launches.map { (MatchStore.key(Self.resolvePath($0.2)), $0.0) }) { a, _ in a }
        let ps3 = ps3Rows(installed, folders: folders, shortcuts: p.shortcuts)
        let recomp = await recompRows(shortcuts: p.shortcuts)
        // An encrypted image that RPCS3 knows is already one of its games.
        let listed = Set(ps3.map { MatchStore.key(Self.resolvePath($0.folder)) })
        let rows = ps3 + recomp + items.filter { !listed.contains(MatchStore.key($0.romPath)) }.map { item in
            let line = inSteam[MatchStore.key(item.romPath)]
            let (status, text): (ScanRow.Status, String) = switch line == nil ? item.status : .alreadyInSteam {
            case .ready: (.ready, "Ready")
            case .alreadyInSteam: (.alreadyInSteam, "Already in Steam")
            case .noEmulator(let hint): (.noEmulator, hint)
            case .chooseConsole: (.chooseConsole, "Choose a console")
            }
            let choices = item.consoleId.map(EmulatorPreference.order(for:)) ?? []
            return ScanRow(id: item.romPath, title: line?.name ?? item.title, folder: (item.romPath as NSString).deletingLastPathComponent, status: status, statusText: text,
                           consoleId: item.consoleId, consoleName: item.consoleId.flatMap(Consoles.byID)?.name, emulator: item.emulator?.rawValue,
                           emulatorChoices: choices.filter { installed.emulators[$0] != nil }.map { Choice(id: $0.rawValue, name: $0.displayName) },
                           shortcut: status == .ready ? Scanner.shortcut(for: item, installed: installed) : nil, appid: line?.appid)
        }
        // Emulated games in Steam whose ROM isn't in these folders: their name and artwork can be edited all the same.
        let shown = Set(rows.compactMap(\.appid))
        let others = launches.compactMap { line, launch, rom -> ScanRow? in
            guard let appid = line.appid, !shown.contains(appid) else { return nil }
            let console = Consoles.candidates(emulator: launch.emulator, coreFile: launch.coreFile, fingerprints: []).first.flatMap(Consoles.byID)
            return ScanRow(id: "steam-\(appid)", title: line.name ?? Titles.clean(rom), folder: (rom as NSString).deletingLastPathComponent,
                           status: .alreadyInSteam, statusText: "Already in Steam", consoleId: console?.id, consoleName: console?.name,
                           emulator: launch.emulator.rawValue, emulatorChoices: [Choice(id: launch.emulator.rawValue, name: launch.emulator.displayName)], appid: appid)
        }
        let recompOthers = await recompOtherRows(shortcuts: p.shortcuts, excluding: shown.union(others.compactMap(\.appid)))
        return ScanResult(folders: folders, items: rows + others + recompOthers)
    }

    private func romCandidates(_ p: RomCandidatesParams) -> RomCandidatesResult {
        let folders = romFolders()
        let existing = Set(existingRomPaths(p.shortcuts).map(Self.resolvePath))
        let items = Library.candidates(consoleId: p.consoleId, title: p.title, folders: folders.filter { !$0.missing }.map(\.path),
                                       existing: existing, scanner: Scanner(installed: resolvedInstalled(shortcuts: p.shortcuts).installed, hasher: hasher))
        return RomCandidatesResult(consoleName: Consoles.byID(p.consoleId)?.name ?? "", folders: folders, items: items)
    }

    private func artworkURLs(_ p: ArtworkURLsParams) async throws -> ArtworkURLs {
        let key = "artwork-\(p.gameId)"
        if let hit = cache?.get(key, as: ArtworkURLs.self), Date().timeIntervalSince(hit.savedAt) < Library.artworkMaxAge {
            return hit.value
        }
        let urls = try await artwork.artURLs(title: p.title)
        if !artwork.key.isEmpty { cache?.put(key, urls) }  // a later build with a key asks for itself
        return urls
    }

    /// RA's playtime and last-played time for the shortcuts whose games the user has played, for Steam's Play Time and Last Played,
    /// and every matched shortcut's achievement counts, for its library tiles.
    /// Progress is fetched only for games played since it was last saved, or never saved.
    private func playtimes(_ all: [ShortcutInfo], _ s: Services) async throws -> [Playtime] {
        // PS3 and RecompLauncher games aren't on RetroAchievements: with nothing else in the library, it isn't asked.
        let shortcuts = all.filter { !Self.isPS3($0) && !isRecomp($0) }
        if shortcuts.isEmpty { return [] }
        // A failed page fails the sync: Steam keeps the previous totals until a retry.
        let games = try await s.ra.playedGames(forLibrary: false)
        let lastPlayed = Dictionary(uniqueKeysWithValues: games.map { ($0.gameId, $0.lastPlayed ?? .distantPast) })
        var out: [Playtime] = [], historyRows: [(row: Int, gameId: Int)] = []
        var totals: [Int: (seconds: Int, lastPlayed: Date)] = [:]
        var rateLimited = false
        for shortcut in shortcuts {
            // Signed out or switched account meanwhile: a long sync must not save the old account's progress for the new one.
            guard await services()?.ra === s.ra else { throw BridgeError.signedOut }
            let failed = Playtime(appid: shortcut.appid, failed: true)
            let resolution: Resolution
            do { resolution = try await s.matcher.resolve(shortcut) } catch { out.append(failed); continue }
            guard case let .matched(gameId, _, _) = resolution else { continue }
            let played = lastPlayed[gameId], cached = s.ra.cachedProgress(gameId: gameId)
            // Not played lately: nothing has been unlocked since it was saved.
            var fetched = cached.flatMap { c in played.map { c.savedAt > $0 && c.value.userTotalPlaytime != nil } ?? true ? c.value : nil }
            if fetched == nil {
                if rateLimited {
                    fetched = cached?.value
                } else {
                    do {
                        fetched = try await s.ra.gameProgress(gameId: gameId)
                    } catch RAError.http(429) {
                        rateLimited = true
                        fetched = cached?.value
                    } catch {
                        fetched = cached?.value
                    }
                }
            }
            guard let progress = fetched else { out.append(failed); continue }
            let unlocked = progress.achievements.count { $0.dateEarned != nil || $0.dateEarnedHardcore != nil }
            var row = Playtime(appid: shortcut.appid, unlocked: unlocked, total: progress.achievements.count)
            if progress.achievements.contains(where: { PanelPayload.isRecent($0.dateEarnedHardcore ?? $0.dateEarned) }) {
                row.recent = PanelBuilder.matched(progress, verification: .verified, emulatorName: "", stale: false, savedAt: nil).recentUnlocks
            }
            if let played, let seconds = progress.userTotalPlaytime {
                totals[gameId] = (seconds, played)
                historyRows.append((out.count, gameId))
                row.minutes = PlaytimeHistory.minutes(seconds)
                row.lastPlayed = max(0, Int(played.timeIntervalSince1970))
            }
            out.append(row)
        }
        guard await services()?.ra === s.ra else { throw BridgeError.signedOut }
        let recent = s.playtimeHistory.lastTwoWeeks(totals: totals)
        for (index, id) in historyRows { out[index].twoWeeks = PlaytimeHistory.minutes(recent[id] ?? 0) }
        actions.log("info", "playtime for \(out.count) of \(shortcuts.count) shortcuts (\(lastPlayed.count) games played)")
        return out
    }

    private func panel(_ shortcut: ShortcutInfo, fresh: Bool, artwork: Bool, first: Bool) async -> PanelPayload {
        if CommunityAchievements.packages[shortcut.appid] != nil, let community {
            do { return try JSONDecoder().decode(PanelPayload.self, from: await community.request(shortcut.appid, "panel")) }
            catch { return PanelPayload(state: .error, message: "Couldn’t read community achievements.") }
        }
        if Self.isPS3(shortcut) {
            // RPCS3 itself, to open its menu.
            guard let game = EmulatorLaunch.parse(exe: shortcut.exe, launchOptions: shortcut.launchOptions)?.romPath else { return PanelBuilder.hidden() }
            guard let provider = ps3Provider(shortcut, detected: detectedRPCS3) else {
                var missing = PanelPayload(state: .noSet, message: game.lowercased().hasSuffix(".iso")
                    ? "Couldn’t read this disc image (.iso). Check that it’s still there and is a PS3 game. If it’s encrypted, start it once in RPCS3."
                    : "Couldn’t locate the PS3 game. Check the RPCS3 data folder in Settings.")
                missing.provider = .rpcs3
                return missing
            }
            return provider.panel(provider.snapshot(), artwork: artwork, first: first ? 10 : 0)  // as many as fit in a row
        }
        if let provider = recompProvider(shortcut) {
            await provider.settled()
            let snapshot = provider.snapshot()
            return await withPictures(provider, snapshot, shortcut).panel(snapshot)
        }
        guard let s = await services() else { return PanelBuilder.signedOut() }
        if let gameId = shortcut.gameId, let consoleId = shortcut.consoleId {
            return await payload(for: .matched(gameId: gameId, consoleId: consoleId, verification: .verified), shortcut, s, fresh: fresh)
        }
        do {
            return await payload(for: try await s.matcher.resolve(shortcut, refreshLists: fresh), shortcut, s, fresh: fresh)
        } catch {
            actions.log("error", "resolve: \(error)")
            return PanelBuilder.failed(cached: nil, savedAt: nil)
        }
    }

    /// Cached progress answers at once and a fresh copy is pushed later, unless `fresh` asks to wait for the network.
    /// Subsets (separate RA games) ride along as nested panels; one that can't be fetched falls back to its cached copy, or is left out.
    private func payload(for r: Resolution, _ shortcut: ShortcutInfo, _ s: Services, fresh: Bool) async -> PanelPayload {
        guard case let .matched(gameId, consoleId, verification) = r else {
            if case let .notMatched(consoleId, verification) = r { return PanelBuilder.notMatched(consoleId: consoleId, verification: verification) }
            return PanelBuilder.hidden()
        }
        let emulator = EmulatorLaunch.parse(exe: shortcut.exe, launchOptions: shortcut.launchOptions)?.emulator.displayName ?? "the emulator"
        let subsetIds = ((try? await s.matcher.subsets(gameId: gameId, consoleId: consoleId)) ?? []).map(\.id)
        @Sendable func build(_ base: RAGameProgress, _ subsets: [RAGameProgress], stale: Bool, savedAt: Date?) -> PanelPayload {
            var out = PanelBuilder.matched(base, verification: verification, emulatorName: emulator, stale: stale, savedAt: savedAt)
            out.subsets = subsets.map { PanelBuilder.matched($0, verification: .verified, emulatorName: emulator, stale: false, savedAt: nil) }
            return out
        }
        @Sendable func fetch() async throws -> PanelPayload {
            let base = try await s.ra.gameProgress(gameId: gameId)
            var subsets: [RAGameProgress] = []
            for id in subsetIds {
                if let p = (try? await s.ra.gameProgress(gameId: id)) ?? s.ra.cachedProgress(gameId: id)?.value { subsets.append(p) }
            }
            return build(base, subsets, stale: false, savedAt: nil)
        }
        let cached = s.ra.cachedProgress(gameId: gameId)
        let cachedPayload = cached.map { build($0.value, subsetIds.compactMap { s.ra.cachedProgress(gameId: $0)?.value }, stale: true, savedAt: $0.savedAt) }

        if let cachedPayload, !fresh {
            let push = push, actions = actions, appid = shortcut.appid, services = services  // the account can change before the push
            Task {
                do {
                    let payload = try await fetch()
                    guard await services()?.ra === s.ra, let json = try? Self.encoder.encode(payload) else { return }
                    actions.log("info", "pushing fresh progress for \(gameId)")
                    await push("window.__sra.update({\"appid\":\(appid),\"payload\":\(String(decoding: json, as: UTF8.self))})")
                } catch {
                    actions.log("error", "background refresh \(gameId): \(error)")
                }
            }
            return cachedPayload
        }
        do {
            return try await fetch()
        } catch {
            actions.log("error", "progress \(gameId): \(error)")
            return PanelBuilder.failed(cached: cachedPayload, savedAt: cached?.savedAt)
        }
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }

    private func encode<T: Encodable>(_ v: T) throws -> Data { try Self.encoder.encode(v) }
}
