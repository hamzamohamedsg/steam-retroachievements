import Foundation
import Testing
@testable import RACore

@Suite("FullAuditFixesTests")
struct FullAuditFixesTests {

    // MARK: - RetroAchievements: Consoles, Cores, Hashing, Matching & Subsets

    @Test func consoleCandidatesExpandRepresentativeAlgorithms() {
        // DSi (.nds emits 18 only)
        #expect(Consoles.candidates(emulator: .retroarch, coreFile: "melondsds_libretro.so",
                                    fingerprints: [ConsoleHash(consoleId: 18, hash: "h")]) == [18, 78])
        // FDS (.fds emits 7 only)
        #expect(Consoles.candidates(emulator: .retroarch, coreFile: "mesen_libretro.so",
                                    fingerprints: [ConsoleHash(consoleId: 7, hash: "h")]) == [7, 81])
        // Dual-mode GB/GBC (.gb emits 4 only)
        #expect(Consoles.candidates(emulator: .retroarch, coreFile: "gambatte_libretro.so",
                                    fingerprints: [ConsoleHash(consoleId: 4, hash: "h")]) == [4, 6])
        #expect(Consoles.candidates(emulator: .skyemu, coreFile: nil,
                                    fingerprints: [ConsoleHash(consoleId: 4, hash: "h")]) == [4, 6])
        // 32X (.bin emits 1 only)
        #expect(Consoles.candidates(emulator: .retroarch, coreFile: "picodrive_libretro.so",
                                    fingerprints: [ConsoleHash(consoleId: 1, hash: "h")]) == [1, 10])
    }

    @Test func missingRetroArchCoresAreRecognized() {
        #expect(Consoles.forCore(file: "lrps2_libretro.dll").map(\.id) == [21])
        #expect(Consoles.forCore(file: "mednafen_psx_libretro.so").map(\.id) == [12])
        #expect(Consoles.forCore(file: "blastem_libretro.so").map(\.id) == [1])
        #expect(Consoles.forCore(file: "azahar_libretro.dylib").map(\.id) == [62])
        #expect(Consoles.forCore(file: "geolith_libretro.so").map(\.id) == [27])
        #expect(Consoles.forCore(file: "mupen64plus_next_gles3_libretro.so").map(\.id) == [2])
        #expect(Consoles.forCore(file: "stella2023_libretro.so").map(\.id) == [25])
        #expect(Consoles.forCore(file: "quicknes_libretro.so").map(\.id) == [7])
        #expect(Consoles.forCore(file: "vba_next_libretro.so").map(\.id) == [5])
        #expect(Consoles.forCore(file: "snes9x2010_libretro.so").map(\.id) == [3])
        #expect(Consoles.forCore(file: "desmume2015_libretro.so").map(\.id) == [18])
    }

    @Test func multiConsoleMatcherHashesSecondaryConsole() async throws {
        struct FlycastHasher: Fingerprinting {
            func fingerprint(romPath: String, consoleId: Int) -> HashResult {
                consoleId == 27 ? .hash("naomi_hash") : .unsupportedFormat
            }
            func allFingerprints(romPath: String) -> [ConsoleHash] { [] }
        }
        let dir = tempDir()
        let rom = dir.appendingPathComponent("mvc2.zip")
        try Data("zip".utf8).write(to: rom)
        let ra = FakeRA(lists: [
            40: [],
            27: [RAGameListEntry(id: 500, title: "Marvel vs. Capcom 2", consoleId: 27, consoleName: "Arcade", imageIcon: "/i.png", numAchievements: 50, hashes: ["naomi_hash"])],
        ])
        let matcher = Matcher(ra: ra, hasher: FlycastHasher(), store: MatchStore(file: dir.appendingPathComponent("matches.json")))
        let res = try await matcher.resolve(ShortcutInfo(appid: 1, name: "MvC2", exe: "/usr/bin/flycast", launchOptions: "\"\(rom.path)\""))
        #expect(res == .matched(gameId: 500, consoleId: 27, verification: .verified))
    }

    @Test func staleUnrecognizedAutoMatchUpgradesWhenHashAppears() async throws {
        struct StaticHasher: Fingerprinting {
            func fingerprint(romPath: String, consoleId: Int) -> HashResult { .hash("new_hash") }
            func allFingerprints(romPath: String) -> [ConsoleHash] { [ConsoleHash(consoleId: 3, hash: "new_hash")] }
        }
        let dir = tempDir()
        let rom = dir.appendingPathComponent("Super Mario World.sfc")
        try Data("rom".utf8).write(to: rom)
        let store = MatchStore(file: dir.appendingPathComponent("matches.json"))

        // Initially RA does not recognize the hash, so Matcher saves a name-based automatic match.
        let raBefore = FakeRA(lists: [
            3: [RAGameListEntry(id: 228, title: "Super Mario World", consoleId: 3, consoleName: "SNES", imageIcon: "/i.png", numAchievements: 89, hashes: ["old_hash"])],
        ])
        let matcher1 = Matcher(ra: raBefore, hasher: StaticHasher(), store: store)
        let shortcut = ShortcutInfo(appid: 1, name: "Super Mario World", exe: "/usr/bin/retroarch", launchOptions: "-L snes9x_libretro.so \"\(rom.path)\"")
        #expect(try await matcher1.resolve(shortcut) == .matched(gameId: 228, consoleId: 3, verification: .unrecognizedHash))

        // Later RA adds the hash (even to a revised/hack set id 999); automatic match upgrades to verified without deleting MatchStore.
        let raAfter = FakeRA(lists: [
            3: [
                RAGameListEntry(id: 228, title: "Super Mario World", consoleId: 3, consoleName: "SNES", imageIcon: "/i.png", numAchievements: 89, hashes: ["old_hash"]),
                RAGameListEntry(id: 999, title: "Super Mario World Rev 2", consoleId: 3, consoleName: "SNES", imageIcon: "/i.png", numAchievements: 89, hashes: ["new_hash"]),
            ],
        ])
        let matcher2 = Matcher(ra: raAfter, hasher: StaticHasher(), store: store)
        #expect(try await matcher2.resolve(shortcut) == .matched(gameId: 999, consoleId: 3, verification: .verified))
    }

    @Test func pipeAliasedBaseGamesMatchTheirSubsets() async throws {
        struct EmptyHasher: Fingerprinting {
            func fingerprint(romPath: String, consoleId: Int) -> HashResult { .unsupportedFormat }
            func allFingerprints(romPath: String) -> [ConsoleHash] { [] }
        }
        let base = RAGameListEntry(id: 100, title: "Rockman X | Mega Man X", consoleId: 3, consoleName: "SNES", imageIcon: "/b.png", numAchievements: 40, hashes: ["basehash"])
        let subset = RAGameListEntry(id: 101, title: "Mega Man X [Subset - Buster Only]", consoleId: 3, consoleName: "SNES", imageIcon: "/s.png", numAchievements: 10, hashes: ["subhash"])
        let hackBase = RAGameListEntry(id: 200, title: "~Hack~ Rockman X | Mega Man X", consoleId: 3, consoleName: "SNES", imageIcon: "/hb.png", numAchievements: 10, hashes: [])
        let hackSub = RAGameListEntry(id: 201, title: "~Hack~ Mega Man X [Subset - Bonus]", consoleId: 3, consoleName: "SNES", imageIcon: "/hs.png", numAchievements: 5, hashes: [])
        let matcher = Matcher(ra: FakeRA(lists: [3: [base, subset, hackBase, hackSub]]), hasher: EmptyHasher(), store: MatchStore(file: tempDir().appendingPathComponent("m.json")))

        #expect(try await matcher.subsets(gameId: 100, consoleId: 3).map(\.id) == [101])
        #expect(try await matcher.subsets(gameId: 200, consoleId: 3).map(\.id) == [201])
    }

    @Test func titlesCleanCompoundExtensionsAndRomanNumerals() {
        #expect(Titles.clean("Super Smash Bros. Melee (USA).nkit.iso") == "Super Smash Bros. Melee")
        #expect(Titles.clean("Silent Hill 2.iso.gz") == "Silent Hill 2")
        #expect(Titles.clean("Final Fantasy VII - Disc 1.chd") == "Final Fantasy VII")
        #expect(!Titles.keys("Final Fantasy VII").isDisjoint(with: Titles.keys("Final Fantasy 7")))
        #expect(!Titles.keys("Dragon Quest III").isDisjoint(with: Titles.keys("Dragon Quest 3")))
    }

    @Test func zipReaderPrefersRomOverReadmeBeforeIt() throws {
        let dir = tempDir()
        let zip = dir.appendingPathComponent("game.zip")
        try makeZip([("00_readme.txt", Data("hello world".utf8)), ("cover.jpg", Data(repeating: 0xFF, count: 64)), ("game.nes", Data("NES\u{1A}".utf8) + Data(repeating: 0x42, count: 32))])
            .write(to: zip)
        let picked = try #require(RomHasher.firstZipEntry(zip.path))
        #expect(picked.0 == "game.nes")
    }

    @Test func allFingerprintsAvoidsFalseGameBoyFallbackAndHandlesArcadeZips() throws {
        let dir = tempDir()
        let hasher = RomHasher()

        // Unhashable compressed disc image must NOT fall back to Game Boy (4).
        let cso = dir.appendingPathComponent("game.cso")
        try Data(repeating: 0x11, count: 256).write(to: cso)
        #expect(hasher.allFingerprints(romPath: cso.path).isEmpty)

        // Unlisted .32x extension maps to 32X (10), not Game Boy (4).
        let rom32x = dir.appendingPathComponent("knuckles.32x")
        try Data(repeating: 0x22, count: 1024).write(to: rom32x)
        #expect(hasher.allFingerprints(romPath: rom32x.path).map(\.consoleId) == [10])

        // Arcade zip of chip files hashes as Arcade (27), not Game Boy (4).
        let arcadeZip = dir.appendingPathComponent("mslug.zip")
        try makeZip([("201-p1.p1", Data(repeating: 0xAA, count: 128)), ("201-s1.s1", Data(repeating: 0xBB, count: 128))]).write(to: arcadeZip)
        let arcadeFps = hasher.allFingerprints(romPath: arcadeZip.path)
        #expect(arcadeFps.map(\.consoleId) == [27])
    }

    @Test func scannerAsksConsoleForAmbiguousExtensionsAndSegaCDOrSaturnDiscs() {
        let root = tempDir()
        touch(root, "misc/Mystery.bin")
        touch(root, "misc/DiscGame.chd")
        struct FakeDiscHasher: Fingerprinting {
            func fingerprint(romPath: String, consoleId: Int) -> HashResult { .unsupportedFormat }
            func allFingerprints(romPath: String) -> [ConsoleHash] {
                romPath.hasSuffix(".bin") ? [ConsoleHash(consoleId: 1, hash: "a")] : [ConsoleHash(consoleId: 9, hash: "b")]
            }
        }
        let scanner = Scanner(installed: Installed(emulators: [.retroarch: Launcher(exe: "/A/RetroArch")], coresDirectories: []), hasher: FakeDiscHasher())
        let items = scanner.scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:])
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.status == .chooseConsole })
    }

    @Test func emulatorLaunchUnquotedWindowsWrappersOpenAndPCSX2Elf() {
        // Unquoted Windows paths with spaces for non-RPCS3 emulators
        let ra = EmulatorLaunch.parse(exe: #"C:\Program Files\RetroArch\retroarch.exe"#,
                                      launchOptions: #"-L "C:\Program Files\RetroArch\cores\snes9x_libretro.dll" "D:\ROMs\SMW.sfc""#,
                                      backslashEscapes: false)
        #expect(ra?.emulator == .retroarch && ra?.romPath == #"D:\ROMs\SMW.sfc"#)

        // PCSX2 -elf and --elf=
        let elf1 = EmulatorLaunch.parse(exe: "/usr/bin/pcsx2-qt", launchOptions: "-batch -elf \"/r/ps2/homebrew.elf\"")
        #expect(elf1?.emulator == .pcsx2 && elf1?.romPath == "/r/ps2/homebrew.elf")
        let elf2 = EmulatorLaunch.parse(exe: "/usr/bin/pcsx2-qt", launchOptions: "--elf=/r/ps2/test.elf")
        #expect(elf2?.emulator == .pcsx2 && elf2?.romPath == "/r/ps2/test.elf")

        // Linux wrappers in Target
        let gs = EmulatorLaunch.parse(exe: "gamescope", launchOptions: "-W 1920 -H 1080 -- /usr/bin/duckstation-qt -batch \"/r/psx/MGS.chd\"")
        #expect(gs?.emulator == .duckstation && gs?.romPath == "/r/psx/MGS.chd")
        let gm = EmulatorLaunch.parse(exe: "gamemoderun", launchOptions: "/usr/bin/dolphin-emu -b -e \"/r/gc/Melee.iso\"")
        #expect(gm?.emulator == .dolphin && gm?.romPath == "/r/gc/Melee.iso")
        let sh = EmulatorLaunch.parse(exe: "/bin/sh", launchOptions: "-c \"/usr/bin/flycast '/r/dc/SA.chd'\"")
        #expect(sh?.emulator == .flycast && sh?.romPath == "/r/dc/SA.chd")

        // macOS open -a without --args and open -b
        let openA = EmulatorLaunch.parse(exe: "/usr/bin/open", launchOptions: "-a /Applications/DuckStation.app \"/r/psx/FF7.chd\"")
        #expect(openA?.emulator == .duckstation && openA?.romPath == "/r/psx/FF7.chd")
        let openB = EmulatorLaunch.parse(exe: "/usr/bin/open", launchOptions: "-b org.dolphin-emu.dolphin --args -b -e \"/r/gc/WW.iso\"")
        #expect(openB?.emulator == .dolphin && openB?.romPath == "/r/gc/WW.iso")
    }

    // MARK: - RecompLauncher

    @Test func recompParsingAliasesHexIDsEmptyListPackAndDirectExecutable() throws {
        let dir = tempDir()
        // --play= syntax & unquoted Windows versioned exe with spaces
        let eq = RecompLauncher.parse(exe: #"C:\Program Files\RecompLauncher\RecompLauncher-x64.exe"#,
                                      launchOptions: "--play=my-game", home: dir.path, env: ["APPDATA": dir.path], backslashEscapes: false)
        #expect(eq?.id == "my-game")

        // Windows detection finds Programs\RecompLauncher
        let progExe = dir.appendingPathComponent("Programs/RecompLauncher/RecompLauncher-x64.exe")
        try FileManager.default.createDirectory(at: progExe.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: progExe)
        let detected = RecompLauncher.detectWindows(home: dir.path, env: ["LOCALAPPDATA": dir.path, "APPDATA": dir.path])
        #expect(detected.count == 1)

        // Direct executable matching against library.json
        let dataDir = dir.appendingPathComponent("rl-data")
        let gameDir = dir.appendingPathComponent("Games/UnleashedRecomp")
        let gameExe = gameDir.appendingPathComponent("UnleashedRecomp.exe")
        try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try Data().write(to: gameExe)
        try FileManager.default.createDirectory(at: dataDir.appendingPathComponent("achievements/lists"), withIntermediateDirectories: true)
        let libJSON = try JSONSerialization.data(withJSONObject: ["installed": ["unleashed": ["id": "unleashed", "name": "UnleashedRecomp", "path": gameDir.path]]])
        try libJSON.write(to: dataDir.appendingPathComponent("library.json"))
        let direct = RecompLauncher.matchDirectExecutable(exe: gameExe.path, in: [dataDir])
        #expect(direct?.id == "unleashed")

        // Chained alias + unlock under pre-alias ID + hex achievement ID + catalogOrigin fallback when list.console is nil
        try FileManager.default.createDirectory(at: dataDir.appendingPathComponent("cache"), withIntermediateDirectories: true)
        let catalogJSON = try JSONSerialization.data(withJSONObject: ["apps": [["id": "final-id", "origin": "ps3"]]])
        try catalogJSON.write(to: dataDir.appendingPathComponent("cache/pc-catalog.json"))
        let listJSON = #"{"source":"custom","achievements":[{"id":"0x10","title":"HexAch","points":10}]}"#
        try Data(listJSON.utf8).write(to: dataDir.appendingPathComponent("achievements/lists/final-id.json"))
        let storeJSON = #"{"alias":{"old-id":"mid-id","mid-id":"final-id"},"unlocks":[{"game":"old-id","id":"0x10","at":1700000000,"casual":false}]}"#
        try Data(storeJSON.utf8).write(to: dataDir.appendingPathComponent("achievements/store.json"))
        let prov = RecompAchievements(dataDirectory: dataDir, gameID: "old-id", title: "Chained")
        let panel = prov.panel(prov.snapshot())
        #expect(panel.state == .matched)
        #expect(panel.game?.consoleName == "PlayStation 3")
        #expect(panel.achievements.count == 1 && panel.achievements[0].unlocked && panel.achievements[0].title == "HexAch")

        // Empty list on pack root does not block pack--subgame resolution via unlocks
        try Data(#"{"source":"custom","achievements":[]}"#.utf8).write(to: dataDir.appendingPathComponent("achievements/lists/pack.json"))
        try Data(#"{"source":"custom","achievements":[{"id":1,"title":"SubAch","points":5}]}"#.utf8).write(to: dataDir.appendingPathComponent("achievements/lists/pack--a.json"))
        try Data(#"{"unlocks":[{"game":"pack--a","id":1,"at":1700000100,"casual":false}]}"#.utf8).write(to: dataDir.appendingPathComponent("achievements/store.json"))
        let packProv = RecompAchievements(dataDirectory: dataDir, gameID: "pack", title: "Pack")
        let packPanel = packProv.panel(packProv.snapshot())
        #expect(packPanel.state == .matched && packPanel.achievements.first?.title == "SubAch")
    }

    @Test func configureRecompCustomDirectoryAndRemoveRomFolderBySymlink() async throws {
        let dir = tempDir()
        let customRecomp = dir.appendingPathComponent("custom-recomp")
        try FileManager.default.createDirectory(at: customRecomp, withIntermediateDirectories: true)
        let romReal = dir.appendingPathComponent("RealROMs")
        let romLink = dir.appendingPathComponent("LinkROMs")
        try FileManager.default.createDirectory(at: romReal, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: romLink, withDestinationURL: romReal)

        let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in },
                                    folderFile: dir.appendingPathComponent("app/rom-folder.txt"), home: dir.path, environment: [:])
        let setRes = try await handler.handle(method: "configureRecomp", params: JSONSerialization.data(withJSONObject: ["directory": customRecomp.path]))
        let setObj = try #require(JSONSerialization.jsonObject(with: setRes) as? [String: Any])
        #expect(setObj["error"] == nil)
        #expect(handler.recompOptions(shortcuts: [])?.path == customRecomp.path)
        #expect(handler.recompOptions(shortcuts: [])?.custom == true)

        _ = try await handler.handle(method: "addRomFolder", params: JSONSerialization.data(withJSONObject: ["path": romReal.path]))
        _ = try await handler.handle(method: "removeRomFolder", params: JSONSerialization.data(withJSONObject: ["path": romLink.path]))
        let scanRaw = try await handler.handle(method: "scanGames", params: Data(#"{"shortcuts":[],"consoleOverrides":{},"emulatorOverrides":{}}"#.utf8))
        let scanObj = try #require(JSONSerialization.jsonObject(with: scanRaw) as? [String: Any])
        let folders = (scanObj["folders"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
        #expect(!folders.contains(romReal.path))
    }

    // MARK: - RPCS3: Nameless TROPCONF, UTF-16 SFM, YAML `#` Paths, Case-Insensitive Child

    @Test func rpcs3NamelessTropconfFallsThroughToTropSfmAndUtf16Parses() throws {
        // UTF-16 (BOM, LE, BE) TrophyMetadata parses cleanly; UTF-16 DOCTYPE is still rejected
        let xml = "<?xml version=\"1.0\" encoding=\"utf-16\"?><trophyconf><npcommid>NPWR01234_00</npcommid><trophy id=\"0\" ttype=\"B\" hidden=\"no\"><name>First</name><detail>Desc</detail></trophy></trophyconf>"
        for enc: String.Encoding in [.utf16, .utf16LittleEndian, .utf16BigEndian] {
            let encoded = try #require(xml.data(using: enc))
            let parsed = try #require(TrophyMetadata.parse(encoded))
            #expect(parsed.entries.count == 1 && parsed.entries[0].name == "First")
        }

        let hostile = "<?xml version=\"1.0\" encoding=\"utf-16\"?><!DOCTYPE x><trophyconf><trophy id=\"0\" ttype=\"B\" hidden=\"no\"><name>X</name></trophy></trophyconf>"
        #expect(TrophyMetadata.parse(try #require(hostile.data(using: .utf16))) == nil)

        // Nameless TROPCONF.SFM next to named TROP.SFM must not blank trophy titles
        let dir = tempDir()
        let trophyDir = dir.appendingPathComponent("dev_hdd0/home/00000001/trophy/NPWR01234_00")
        try FileManager.default.createDirectory(at: trophyDir, withIntermediateDirectories: true)
        let nameless = "<trophyconf><npcommid>NPWR01234_00</npcommid><trophy id=\"0\" ttype=\"B\" hidden=\"no\"/></trophyconf>"
        let named = "<trophyconf><npcommid>NPWR01234_00</npcommid><trophy id=\"0\" ttype=\"B\" hidden=\"no\"><name>Real Title</name><detail>Real Detail</detail></trophy></trophyconf>"
        try Data(nameless.utf8).write(to: trophyDir.appendingPathComponent("TROPCONF.SFM"))
        try Data(named.utf8).write(to: trophyDir.appendingPathComponent("TROP.SFM"))
        let lib = RPCS3Library(directory: dir, profile: "00000001")
        let game = RPCS3Game(serial: "BLUS01234", title: "Test", root: dir, icon: dir.appendingPathComponent("ICON0.PNG"),
                             sets: ["NPWR01234_00": dir.appendingPathComponent("missing.trp")], boot: dir)
        let prov = RPCS3Trophies(library: lib, game: game)
        let snap = RPCS3Trophies.Snapshot(profile: lib.trophies.path, states: [:], sets: ["NPWR01234_00"], unreadable: [])
        let panel = prov.panel(snap, artwork: false)
        #expect(panel.state == .matched)
        #expect(panel.achievements.first?.title == "Real Title")
    }

    @Test func rpcs3YamlPreservesHashInPaths() throws {
        let file = tempDir().appendingPathComponent("games.yml")
        try Data("BLUS12345: D:\\PS3\\Game #1\\\nBLES99999: /games/Game #2/ # trailing comment\n".utf8).write(to: file)
        let fields = RPCS3Library.fields(file)
        #expect(fields["BLUS12345"] == #"D:\PS3\Game #1\"#)
        #expect(fields["BLES99999"] == "/games/Game #2/")
    }

    // MARK: - SteamShortcuts VDF & BridgeRouter & Playtimes 429

    @Test func steamShortcutsSkipsColorAndUInt64VdfFields() {
        // Minimal binary VDF with type 5 (UTF-16LE wstring), type 6 (4-byte color), and type 10 (8-byte uint64) before "icon".
        var d = Data()
        func str(_ s: String) { d.append(contentsOf: s.utf8); d.append(0) }
        d.append(0); str("shortcuts")
        d.append(0); str("0")
        d.append(2); str("appid"); d.append(contentsOf: [0x2A, 0x00, 0x00, 0x00])
        d.append(5); str("wide"); d.append(contentsOf: [0x41, 0x00, 0x42, 0x00, 0x00, 0x00])
        d.append(6); str("color"); d.append(contentsOf: [1, 2, 3, 4])
        d.append(10); str("extra64"); d.append(contentsOf: [1, 2, 3, 4, 5, 6, 7, 8])
        d.append(1); str("icon"); str("/icons/a.png")
        d.append(8); d.append(8)
        #expect(SteamShortcuts.icons(in: d) == [42: "/icons/a.png"])
    }

    @Test func bridgeRouterSurfacesCommunityFailureCode() async throws {
        struct FailingHandler: BridgeHandling {
            func handle(method: String, params: Data) async throws -> Data {
                throw CommunityAchievements.Failure.unavailable
            }
        }
        let router = BridgeRouter(handler: FailingHandler())
        let reply = try #require(await router.respond(to: #"{"id":7,"method":"configureCommunity","params":{}}"#))
        #expect(reply.contains(#""error":"community:unavailable""#))
    }

    @Test func playtimesStopsHammeringOn429() async throws {
        actor Counter {
            var progressCalls = 0
            func bump() -> Int { progressCalls += 1; return progressCalls }
        }
        struct AsyncHTTP: HTTPTransport {
            let fn: @Sendable (URL) async -> (Data, Int)
            func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) { await fn(url) }
        }
        let counter = Counter()
        let dir = tempDir()
        let rom1 = dir.appendingPathComponent("Alpha.sfc"), rom2 = dir.appendingPathComponent("Beta.sfc")
        try Data(repeating: 0x11, count: 1024).write(to: rom1)
        try Data(repeating: 0x22, count: 1024).write(to: rom2)
        let h1 = if case .hash(let h) = RomHasher().fingerprint(romPath: rom1.path, consoleId: 3) { h } else { "" }
        let h2 = if case .hash(let h) = RomHasher().fingerprint(romPath: rom2.path, consoleId: 3) { h } else { "" }
        let listJSON = try JSONEncoder().encode([
            RAGameListEntry(id: 10, title: "Alpha", consoleId: 3, consoleName: "SNES", imageIcon: "/a.png", numAchievements: 5, hashes: [h1]),
            RAGameListEntry(id: 20, title: "Beta", consoleId: 3, consoleName: "SNES", imageIcon: "/b.png", numAchievements: 5, hashes: [h2]),
        ])
        let recentJSON = Data(#"[{"GameID":10,"ConsoleID":3,"Title":"Alpha","LastPlayed":"2026-01-01 00:00:00"},{"GameID":20,"ConsoleID":3,"Title":"Beta","LastPlayed":"2026-01-01 00:00:00"}]"#.utf8)
        let transport = AsyncHTTP { url in
            if url.path.contains("API_GetGameList") { return (listJSON, 200) }
            if url.path.contains("API_GetUserRecentlyPlayedGames") { return (recentJSON, 200) }
            _ = await counter.bump()
            return (Data(), 429)
        }
        let services = Services(credentials: RACredentials(username: "u", apiKey: "k"), dataDirectory: dir, transport: transport)
        let handler = BridgeHandler(services: { services }, actions: BridgeActions(), push: { _ in },
                                    folderFile: dir.appendingPathComponent("rom-folder.txt"), home: dir.path, environment: [:])
        let shortcuts = [
            ShortcutInfo(appid: 1, name: "Alpha", exe: "/usr/bin/retroarch", launchOptions: "-L snes9x_libretro.so \"\(rom1.path)\""),
            ShortcutInfo(appid: 2, name: "Beta", exe: "/usr/bin/retroarch", launchOptions: "-L snes9x_libretro.so \"\(rom2.path)\""),
        ]
        let raw = try await handler.handle(method: "playtimes", params: JSONEncoder().encode(["shortcuts": shortcuts]))
        let rows = try #require(JSONSerialization.jsonObject(with: raw) as? [[String: Any]])
        #expect(rows.count == 2 && rows.allSatisfy { $0["failed"] as? Bool == true })
        #expect(await counter.progressCalls == 1)
    }

    // Minimal uncompressed ZIP builder for multi-entry archive tests.
    private func makeZip(_ entries: [(String, Data)]) -> Data {
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
        func crc32(_ data: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for b in data {
                crc ^= UInt32(b)
                for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1) }
            }
            return ~crc
        }
        var out = Data(), central = Data()
        for (name, body) in entries {
            let nameBytes = Array(name.utf8), crc = crc32(body), offset = UInt32(out.count), len = UInt32(body.count)
            out.append(contentsOf: le32(0x0403_4b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
                + le32(crc) + le32(len) + le32(len) + le16(UInt16(nameBytes.count)) + le16(0) + nameBytes)
            out.append(body)
            central.append(contentsOf: le32(0x0201_4b50) + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
                + le32(crc) + le32(len) + le32(len) + le16(UInt16(nameBytes.count)) + le16(0) + le16(0)
                + le16(0) + le16(0) + le32(0) + le32(offset) + nameBytes)
        }
        let cdOffset = UInt32(out.count), cdSize = UInt32(central.count)
        out.append(central)
        out.append(contentsOf: le32(0x0605_4b50) + le16(0) + le16(0) + le16(UInt16(entries.count)) + le16(UInt16(entries.count))
            + le32(cdSize) + le32(cdOffset) + le16(0))
        return out
    }
}
