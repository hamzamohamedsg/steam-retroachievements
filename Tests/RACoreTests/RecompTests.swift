import Foundation
import Testing
@testable import RACore

private func writeFile(_ data: Data, _ root: URL, _ path: String, age: Double = 2) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
}

private func writeJSON(_ object: Any, _ root: URL, _ path: String, age: Double = 2) throws {
    try writeFile(try JSONSerialization.data(withJSONObject: object), root, path, age: age)
}

private func makeScript(_ data: URL, name: String = "sample.sh", body: String) throws -> String {
    try writeFile(Data(body.utf8), data, "steam-launch/\(name)")
    return data.appendingPathComponent("steam-launch/\(name)").path
}

private func makeBridge(home: URL, rpcs3Dir: URL? = nil, services: (@Sendable () async -> Services?)? = nil) async throws -> BridgeHandler {
    let bridge = BridgeHandler(services: services ?? { nil }, actions: .init(), push: { _ in },
                               folderFile: home.appendingPathComponent("sra/rom-folder.txt"), home: home.path, environment: [:])
    if let rpcs3Dir { _ = try await bridge.configurePS3(.init(directory: rpcs3Dir.path)) }
    return bridge
}

@Test func recompShortcutFormsAndRejections() throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = home.appendingPathComponent("portable-root/data")
    let script = try makeScript(data, body: "#!/bin/sh\nexport X=1\nexec '/opt/AnyNameHere.AppImage' --play 'script-game_1.0' \"$@\"\n")

    // Windows paths (backslashEscapes: false matches Windows runtime).
    let winCases: [(String, String)] = [
        (#""C:\Apps\RecompLauncher\recomplauncher.exe""#, "--play my-game"),
        (#""C:\Apps\RecompLauncher\recomplauncher.exe" --play my-game"#, ""),
        (#"C:\Program Files\RecompLauncher\recomplauncher.exe"#, "--play my-game"),
        (#""C:\Apps\RECOMPLAUNCHER.exe""#, "gamemoderun %command% --play my-game"),
    ]
    for (exe, opts) in winCases {
        let m = try #require(RecompLauncher.parse(exe: exe, launchOptions: opts, home: home.path, env: [:], backslashEscapes: false))
        #expect(m.id == "my-game")
    }

    // macOS, Linux AppImage with tilde, wrappers, flatpak.
    let unixCases: [(String, String, String)] = [
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "--play mac.game-1", "mac.game-1"),
        ("~/Apps/RecompLauncher_0.95.AppImage", "--play deck_game", "deck_game"),
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "env FOO=bar gamemoderun %command% --play wrapped", "wrapped"),
        ("/usr/bin/arch", "-arm64 /Applications/RecompLauncher.app/Contents/MacOS/recomplauncher --play arched", "arched"),
        ("/usr/bin/flatpak", "run com.recomplauncher.RecompLauncher --play flat-id", "flat-id"),
        ("/usr/bin/flatpak", "run --branch=stable --filesystem=/games com.recomplauncher.RecompLauncher --play flat2", "flat2"),
        ("gamemoderun", "/usr/bin/flatpak run com.recomplauncher.RecompLauncher --play flat3", "flat3"),
        (script, "", "script-game_1.0"),
        (script, "mangohud %command%", "script-game_1.0"),
        (script, "MANGOHUD=1 gamemoderun %command%", "script-game_1.0"),
    ]
    for (exe, opts, expectedID) in unixCases {
        let m = try #require(RecompLauncher.parse(exe: exe, launchOptions: opts, home: home.path, env: [:], backslashEscapes: true))
        #expect(m.id == expectedID)
    }
    // Script data folder is the folder containing steam-launch.
    #expect(RecompLauncher.parse(exe: script, launchOptions: "", home: home.path, env: [:])?.dataDirectory.path == data.path)
    // Flatpak data folder uses ~/.var/app/<flatpak id>/data/com.recomplauncher.app.
    let flatpak = try #require(RecompLauncher.parse(exe: "/usr/bin/flatpak", launchOptions: "run com.recomplauncher.RecompLauncher --play fp", home: home.path, env: [:]))
    #expect(flatpak.dataDirectory.path == home.appendingPathComponent(".var/app/com.recomplauncher.RecompLauncher/data/com.recomplauncher.app").path)

    // Oversized script (> 64 KB) is rejected.
    let huge = try makeScript(data, name: "huge.sh", body: String(repeating: "#\n", count: 35_000) + "exec '/x/a.AppImage' --play 'ok' \"$@\"\n")
    #expect(RecompLauncher.parse(exe: huge, launchOptions: "", home: home.path, env: [:]) == nil)
    // Script without exec, wrong folder, wrong extension, or non-empty launch options.
    let badScript = try makeScript(data, name: "bad.sh", body: "#!/bin/sh\n/x/a.AppImage --play 'ok'\n")
    let badIDScript = try makeScript(data, name: "badid.sh", body: "#!/bin/sh\nexec '/x/a.AppImage' --play '../evil' \"$@\"\n")
    try writeFile(Data("exec '/x/a.AppImage' --play 'ok' \"$@\"\n".utf8), data, "other/ok.sh")
    try writeFile(Data("exec '/x/a.AppImage' --play 'ok' \"$@\"\n".utf8), data, "steam-launch/ok.txt")

    let rejections: [(String, String)] = [
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "--bigpicture"),
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "--play"),
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "--play ../evil"),
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "--play -leading"),
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "--play .leading"),
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", "--play " + String(repeating: "a", count: 129)),
        ("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", #"--play "has space""#),
        ("/path/recomplauncher/other-app", "--play ok"),
        ("/usr/bin/env", "FOO=recomplauncher /usr/bin/other --play ok"),
        ("/usr/bin/flatpak", "run --filesystem=/tmp/recomplauncher com.example.Other --play ok"),
        (badScript, ""),
        (badIDScript, ""),
        (data.appendingPathComponent("other/ok.sh").path, ""),
        (data.appendingPathComponent("steam-launch/ok.txt").path, ""),
    ]
    for (exe, opts) in rejections {
        #expect(RecompLauncher.parse(exe: exe, launchOptions: opts, home: home.path, env: [:], backslashEscapes: true) == nil)
    }
}

@Test func recompPortableDataFolder() throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let exe = home.appendingPathComponent("portable-app/RecompLauncher.AppImage").path
    try writeFile(Data([1]), home, "portable-app/RecompLauncher.AppImage")
    let expectedDefault = RecompLauncher.defaultDataDirectory(home: home.path, env: [:])!.path
    // A directory named `portable` must not trigger portable mode.
    try FileManager.default.createDirectory(at: home.appendingPathComponent("portable-app/portable"), withIntermediateDirectories: true)
    #expect(RecompLauncher.parse(exe: exe, launchOptions: "--play g1", home: home.path, env: [:])?.dataDirectory.path == expectedDefault)
    try FileManager.default.removeItem(at: home.appendingPathComponent("portable-app/portable"))
    for marker in ["portable", "portable.txt"] {
        try writeFile(Data(), home, "portable-app/\(marker)")
        #expect(RecompLauncher.parse(exe: exe, launchOptions: "--play g1", home: home.path, env: [:])?.dataDirectory.path == home.appendingPathComponent("portable-app/data").path)
        try FileManager.default.removeItem(at: home.appendingPathComponent("portable-app/\(marker)"))
    }
    #if os(Linux)
    let xdg = home.appendingPathComponent("xdg").path
    #expect(RecompLauncher.defaultDataDirectory(home: home.path, env: ["XDG_DATA_HOME": xdg])?.path == xdg + "/com.recomplauncher.app")
    #endif
}

@Test func recompAliasAndPackResolution() throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    try writeJSON(["source": "custom", "console": "n64", "achievements": [["id": 1, "title": "Aliased"]]], data, "achievements/lists/real-id.json")
    try writeJSON(["source": "custom", "console": "ps3", "achievements": [["id": 1, "title": "Pack A"]]], data, "achievements/lists/pack--a.json")
    try writeJSON(["source": "custom", "console": "ps3", "achievements": [["id": 1, "title": "Pack B"]]], data, "achievements/lists/pack--b.json")
    try writeJSON([
        "alias": ["copy-game": "real-id", "alias-pack": "pack"],
        "sessions": [
            "s1": ["game": "pack--a", "started": 100],
            "s2": ["game": "pack--b", "started": 200],
        ],
    ], data, "achievements/store.json")

    let aliased = RecompAchievements(dataDirectory: data, gameID: "copy-game", title: "Copy").panel(RecompAchievements(dataDirectory: data, gameID: "copy-game", title: "Copy").snapshot())
    #expect(aliased.game?.localID == "recomp:real-id" && aliased.game?.raURL == "https://recomplauncher.com/game/real-id")
    #expect(aliased.achievements.map(\.title) == ["Aliased"] && aliased.game?.consoleName == "Nintendo 64")

    let packProv = RecompAchievements(dataDirectory: data, gameID: "alias-pack", title: "Pack")
    let pack = packProv.panel(packProv.snapshot())
    #expect(pack.game?.localID == "recomp:pack--b" && pack.game?.raURL == "https://recomplauncher.com/game/pack")
    #expect(pack.achievements.map(\.title) == ["Pack B"])

    // Local/own ids produce an empty raURL.
    try writeJSON(["source": "custom", "console": "zz", "achievements": [["id": 1, "title": "Own"]]], data, "achievements/lists/local-test.json")
    let ownProv = RecompAchievements(dataDirectory: data, gameID: "local-test", title: "Local")
    let own = ownProv.panel(ownProv.snapshot())
    #expect(own.game?.raURL == "" && own.game?.consoleName == "" && own.game?.details.isEmpty == true)
    // Giving `pack` its own list stops pack redirect.
    try writeJSON(["source": "custom", "console": "dc", "achievements": [["id": 1, "title": "Direct Pack"]]], data, "achievements/lists/pack.json")
    let directProv = RecompAchievements(dataDirectory: data, gameID: "pack", title: "Pack")
    #expect(directProv.panel(directProv.snapshot()).achievements.map(\.title) == ["Direct Pack"])
}

@Test func recompNativeMergeDevListDraftPointsAndStringNumbers() throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    try writeJSON([
        "alias": [:],
        "mine": ["ignored": true],
        "native": [
            "g-merge": [
                ["id": "1", "title": "Native One", "description": "From native", "gamerscore": "20"],
                ["id": "2", "title": "Native Two", "description": "Mapped", "gamerscore": 100],
            ],
            "g-empty": [
                ["id": 5, "title": "Only Native", "description": "Desc", "gamerscore": 0],
                ["id": 6, "title": "Ten", "description": "D", "gamerscore": 10],
                ["id": 7, "title": "Eleven", "description": "D", "gamerscore": 11],
                ["id": 8, "title": "TwentyFive", "description": "D", "gamerscore": 25],
                ["id": 9, "title": "TwentySix", "description": "D", "gamerscore": 26],
                ["id": 10, "title": "Fifty", "description": "D", "gamerscore": 50],
                ["id": 11, "title": "FiftyOne", "description": "D", "gamerscore": 51],
            ],
            "g-only": [["id": 1, "title": "Bare", "description": "B", "gamerscore": 15]],
        ],
        "unlocks": [
            ["game": "g-merge", "id": "1", "at": "1700000000", "casual": false, "test": false],
            ["game": "g-merge", "id": 1, "at": 1700000100, "casual": false, "test": true],
            ["game": "g-merge", "id": 2, "at": 1700000200, "casual": true, "test": true],
        ],
    ], data, "achievements/store.json")

    // Merge list + native by `native ?? id`, keeping explicit list title/points.
    try writeJSON(["source": "native", "console": "x360", "total": 2, "achievements": [
        ["id": "1", "title": "", "description": "", "icon": "trophy:blue", "type": "missable"],
        ["id": "99", "native": "2", "title": "Override Title", "points": "15", "icon": "/media/ach/g-merge/0123456789abcdef.png"],
    ]], data, "achievements/lists/g-merge.json")
    let mergeProv = RecompAchievements(dataDirectory: data, gameID: "g-merge", title: "Merge")
    let merged = mergeProv.panel(mergeProv.snapshot())
    #expect(merged.achievements.count == 2)
    #expect(merged.achievements[0].title == "Native One" && merged.achievements[0].points == 10 && merged.achievements[0].unlocked && merged.achievements[0].icon == "trophy:blue" && !merged.achievements[0].missable)
    #expect(merged.achievements[1].title == "Override Title" && merged.achievements[1].description == "Mapped" && merged.achievements[1].points == 15 && !merged.achievements[1].unlocked && merged.achievements[1].icon == nil)
    #expect(merged.consoleId == nil && merged.provider == "recomp")

    // dev-lists wins over lists; draft matches only test unlocks and hides awardText.
    try writeJSON(["source": "custom", "console": "x360", "draft": true, "achievements": [
        ["id": 1, "title": "Draft One", "points": 5],
        ["id": 2, "title": "Draft Two", "points": 5],
    ]], data, "achievements/dev-lists/g-merge.json")
    let draft = mergeProv.panel(mergeProv.snapshot())
    #expect(draft.achievements.allSatisfy(\.unlocked) && draft.summary?.awardText == nil && draft.summary?.hardcoreText == "1 Ranked")
    // Corrupt dev-list falls back to live list.
    try writeFile(Data("{broken".utf8), data, "achievements/dev-lists/g-merge.json")
    #expect(mergeProv.panel(mergeProv.snapshot()).achievements.first?.title == "Native One")

    // List with `total` and empty achievements fills from native; verify gamerscore scale.
    try writeJSON(["source": "native", "console": "x360", "total": "7", "achievements": []], data, "achievements/lists/g-empty.json")
    let emptyList = RecompAchievements(dataDirectory: data, gameID: "g-empty", title: "Empty")
    #expect(emptyList.panel(emptyList.snapshot()).achievements.map(\.points) == [0, 5, 10, 10, 25, 25, 50])

    // No list at all -> native is the list with console x360.
    let nativeOnly = RecompAchievements(dataDirectory: data, gameID: "g-only", title: "Only")
    let onlyPanel = nativeOnly.panel(nativeOnly.snapshot())
    #expect(onlyPanel.game?.consoleName == "Xbox 360" && onlyPanel.achievements.map(\.points) == [10])
    #expect(RecompLauncher.points(points: 0, gamerscore: 50) == 0)
    #expect(RecompLauncher.validIcon("trophy:blue") == "trophy:blue")
    #expect(RecompLauncher.validIcon("a") == nil && RecompLauncher.validIcon("trophy:x") == nil && RecompLauncher.validIcon("Trophy") == nil)
}

@Test func recompRankedAwardsOrderingAndMessages() throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    try writeJSON(["source": "custom", "console": "x360", "achievements": [
        ["id": 1, "title": "Prog", "points": 10, "type": "progression"],
        ["id": 2, "title": "Win", "points": 20, "type": "win"],
        ["id": 3, "title": "Side", "points": 5, "type": "missable"],
        ["id": 4, "title": "Bonus", "points": 50, "bonus": true],
    ]], data, "achievements/lists/g.json")
    // Ranked overrides casual; missing ranked falls back to !casual.
    try writeJSON(["unlocks": [
        ["game": "g", "id": 1, "at": 100, "casual": true, "ranked": true],
        ["game": "g", "id": 2, "at": 0, "casual": false, "ranked": false],
    ]], data, "achievements/store.json")
    let prov = RecompAchievements(dataDirectory: data, gameID: "g", title: "Game")
    let beaten = prov.panel(prov.snapshot())
    #expect(beaten.summary?.text == "You've unlocked 2/4 (50%)")
    #expect(beaten.summary?.pointsText == "30 / 85 points")
    #expect(beaten.summary?.hardcoreText == "1 Ranked")
    #expect(beaten.summary?.awardText == "Beaten")
    // Order: unlocked newest first (100 then 0), then locked in list order (3, 4).
    #expect(beaten.achievements.map(\.localID) == ["recomp:g:1", "recomp:g:2", "recomp:g:3", "recomp:g:4"])
    #expect(beaten.achievements[1].unlockedAt == nil && beaten.achievements[1].unlockedDay == nil)
    #expect(beaten.achievements[2].missable && !beaten.achievements[3].missable)

    // All non-bonus unlocked (bonus still locked) -> Mastered.
    try writeJSON(["unlocks": [
        ["game": "g", "id": 1, "at": 100, "casual": false],
        ["game": "g", "id": 2, "at": 200, "casual": false],
        ["game": "g", "id": 3, "at": 300, "casual": true],
    ]], data, "achievements/store.json")
    let mastered = prov.panel(prov.snapshot())
    #expect(mastered.summary?.awardText == "Mastered" && mastered.summary?.hardcoreText == "2 Ranked")

    // Messages: missing data folder, no list without/with status.json, corrupt store.json.
    let missing = RecompAchievements(dataDirectory: data.appendingPathComponent("nope"), gameID: "g", title: "G")
    #expect(missing.panel(missing.snapshot()).state == "noSet")
    #expect(missing.panel(missing.snapshot()).message == "Couldn't find RecompLauncher's data folder.")

    let noList = RecompAchievements(dataDirectory: data, gameID: "unknown", title: "Unknown")
    let signedOut = noList.panel(noList.snapshot())
    #expect(signedOut.state == "noSet" && signedOut.game?.localID == "recomp:unknown" && signedOut.message == "Sign in to RecompLauncher to earn achievements in this game.")
    try writeJSON(["signedIn": true], data, "achievements/status.json")
    #expect(noList.panel(noList.snapshot()).message == "Play this game once from RecompLauncher to load its achievements. Not every game has them.")

    for broken in ["{bad", "[]", "", #"{"unlocks": {}}"#, #"{"unlocks": "x"}"#] {
        try writeFile(Data(broken.utf8), data, "achievements/store.json")
        let err = prov.panel(prov.snapshot())
        #expect(err.state == "error" && err.message == "RecompLauncher's achievements can't be read right now.")
    }
}

@Test func recompBridgePollProgressSettingsAndNoAccount() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    let ps3Dir = home.appendingPathComponent("ps3")
    let ps3Root = ps3Dir.appendingPathComponent("dev_hdd0/game/NPUB12345")
    try writeFile(sfo("HG", "NPUB12345"), ps3Root, "PARAM.SFO")
    try writeFile(Data([1]), ps3Root, "USRDIR/EBOOT.BIN")

    let listFile = "achievements/lists/demo.json"
    try writeJSON(["source": "custom", "console": "n64", "achievements": [
        ["id": 1, "title": "A", "points": 5],
        ["id": 2, "title": "B", "points": 10, "bonus": true],
        ["id": 3, "title": "C", "points": 5],
        ["id": 4, "title": "D", "points": 5],
        ["id": 5, "title": "E", "points": 5],
    ]], data, listFile)
    let started = Int(Date().timeIntervalSince1970) - 30
    try writeJSON(["unlocks": [
        ["game": "demo", "id": 1, "at": started - 10, "casual": true],
        ["game": "demo", "id": 2, "at": started + 5, "casual": false, "earlier": true],
        ["game": "demo", "id": 3, "at": started + 6, "casual": false, "reason": "save_loaded"],
        ["game": "demo", "id": 4, "at": 0, "casual": false],
    ]], data, "achievements/store.json")

    let bridge = try await makeBridge(home: home, rpcs3Dir: ps3Dir)
    let recompGame = ShortcutInfo(appid: 10, name: "Demo", exe: "/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher", launchOptions: "--play demo")
    let ps3Game = ShortcutInfo(appid: 11, name: "PS3", exe: "\"\(ps3Dir.path)/rpcs3.exe\"", launchOptions: "--no-gui \"\(ps3Root.path)\"")

    // Old method names are gone.
    for old in ["ps3Poll", "ps3Stop", "ps3Progress"] {
        await #expect(throws: BridgeHandler.BridgeError.self) { try await bridge.handle(method: old, params: Data("{}".utf8)) }
    }

    // getPanel and refreshPanel work without an RA account.
    for method in ["getPanel", "refreshPanel"] {
        let raw = try await bridge.handle(method: method, params: JSONEncoder().encode(["shortcut": recompGame]))
        let panel = try JSONDecoder().decode(PanelPayload.self, from: raw)
        #expect(panel.state == "matched" && panel.provider == "recomp" && panel.summary?.text == "You've unlocked 4/5 (80%)")
    }

    // localProgress covers both providers and counts bonus achievements for recomp.
    let progData = try await bridge.handle(method: "localProgress", params: JSONEncoder().encode(["shortcuts": [recompGame, ps3Game, smb()]]))
    let progress = try #require(JSONSerialization.jsonObject(with: progData) as? [[String: Any]])
    try #require(progress.count == 2)
    #expect(progress[0]["appid"] as? Int == 10 && progress[0]["unlocked"] as? Int == 4 && progress[0]["total"] as? Int == 5 && progress[0]["provider"] as? String == "recomp")
    #expect(progress[1]["appid"] as? Int == 11 && progress[1]["unlocked"] as? Int == 0 && progress[1]["total"] as? Int == 0 && progress[1]["provider"] as? String == "rpcs3")

    // playtimes ignores recomp shortcuts (and never contacts RA).
    let transport = FakeTransport { _ in (Data("[]".utf8), 200) }
    let services = Services(credentials: creds, dataDirectory: home.appendingPathComponent("sra"), transport: transport)
    let raBridge = try await makeBridge(home: home, rpcs3Dir: ps3Dir, services: { services })
    let pt = try await raBridge.handle(method: "playtimes", params: JSONEncoder().encode(["shortcuts": [recompGame, ps3Game]]))
    #expect(String(decoding: pt, as: UTF8.self) == "[]" && transport.urls.isEmpty)

    // localPoll: initial poll does not announce old, earlier, save_loaded, or at==0 unlocks.
    struct Poll: Encodable { var shortcut: ShortcutInfo; var start: Bool; var since: Double }
    func poll(start: Bool) async throws -> [String: Any] {
        let raw = try await bridge.handle(method: "localPoll", params: JSONEncoder().encode(Poll(shortcut: recompGame, start: start, since: Double(started))))
        return try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
    }
    let first = try await poll(start: true)
    #expect((first["unlocks"] as? [String])?.isEmpty == true && first["panel"] is [String: Any])

    // New unlock announced once; Casual -> Ranked updates panel without announcing again.
    let baseUnlocks: [[String: Any]] = [
        ["game": "demo", "id": 1, "at": started - 10, "casual": true],
        ["game": "demo", "id": 2, "at": started + 5, "casual": false, "earlier": true],
        ["game": "demo", "id": 3, "at": started + 6, "casual": false, "reason": "save_loaded"],
        ["game": "demo", "id": 4, "at": 0, "casual": false],
        ["game": "demo", "id": 5, "at": started + 10, "casual": true],
    ]
    try writeJSON(["unlocks": baseUnlocks], data, "achievements/store.json")
    let unlocked = try await poll(start: false)
    #expect(unlocked["unlocks"] as? [String] == ["recomp:demo:5"])
    #expect((try await poll(start: false))["panel"] == nil)

    var upgraded = baseUnlocks
    upgraded[0]["ranked"] = true
    try writeJSON(["unlocks": upgraded], data, "achievements/store.json")
    let rankedUpdate = try await poll(start: false)
    #expect((rankedUpdate["unlocks"] as? [String])?.isEmpty == true && rankedUpdate["panel"] is [String: Any])

    // List change sends a new panel.
    try writeJSON(["source": "custom", "console": "n64", "achievements": [
        ["id": 1, "title": "A Renamed", "points": 5],
        ["id": 2, "title": "B", "points": 10, "bonus": true],
        ["id": 3, "title": "C", "points": 5],
        ["id": 4, "title": "D", "points": 5],
        ["id": 5, "title": "E", "points": 5],
    ]], data, listFile)
    let listUpdate = try await poll(start: false)
    #expect((listUpdate["unlocks"] as? [String])?.isEmpty == true)
    let updatedTitles = ((listUpdate["panel"] as? [String: Any])?["achievements"] as? [[String: Any]])?.compactMap { $0["title"] as? String }
    #expect(updatedTitles?.contains("A Renamed") == true)

    // Corrupt store.json never pushes a reset to 0.
    try writeFile(Data("{broken".utf8), data, "achievements/store.json")
    #expect((try await poll(start: false))["panel"] == nil)

    // A store.json saved just now is waited for, so an unlock right before quitting isn't lost and Windows saves stay unblocked.
    upgraded.append(["game": "demo", "id": 6, "at": started + 20, "casual": false])
    try writeJSON(["source": "custom", "achievements": (1...6).map { ["id": $0, "title": "T"] }], data, listFile)
    for method in ["localPoll", "getPanel", "localProgress"] {
        try writeJSON(["unlocks": upgraded], data, "achievements/store.json", age: 0)
        let saved = Date()
        if method == "localPoll" {
            #expect((try await poll(start: false))["unlocks"] as? [String] == ["recomp:demo:6"])
        } else {
            let params = try method == "getPanel" ? JSONEncoder().encode(["shortcut": recompGame]) : JSONEncoder().encode(["shortcuts": [recompGame]])
            _ = try await bridge.handle(method: method, params: params)
        }
        #expect(Date().timeIntervalSince(saved) > 0.8, "\(method) opened it too early")
    }

    // localStop clears running state so the next non-start poll asks for restart.
    _ = try await bridge.handle(method: "localStop", params: JSONEncoder().encode(["shortcut": recompGame]))
    #expect((try await poll(start: false))["restart"] as? Bool == true)
}

@Test func recompSettingsAndURLAllowlist() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let bridge = try await makeBridge(home: home)
    func settings(_ shortcuts: [[String: String]] = []) async throws -> [String: Any] {
        let params = try JSONSerialization.data(withJSONObject: ["shortcuts": shortcuts])
        return try #require(try JSONSerialization.jsonObject(with: try await bridge.handle(method: "settings", params: params)) as? [String: Any])
    }
    #expect(try await settings()["recomp"] == nil)

    // Portable shortcut whose data folder exists surfaces settings.recomp.
    let pApp = home.appendingPathComponent("portable")
    try writeFile(Data(), pApp, "portable.txt")
    try FileManager.default.createDirectory(at: pApp.appendingPathComponent("data"), withIntermediateDirectories: true)
    let shortcut = ["exe": pApp.appendingPathComponent("RecompLauncher.AppImage").path, "launchOptions": "--play demo"]
    #expect((try await settings([shortcut])["recomp"] as? [String: String])?["path"] == pApp.appendingPathComponent("data").path)

    // Default data folder wins when present.
    let def = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    try FileManager.default.createDirectory(at: def, withIntermediateDirectories: true)
    #expect((try await settings()["recomp"] as? [String: String])?["path"] == def.path)

    // URL allowlist.
    for ok in ["https://recomplauncher.com/game/my-game_1.0", "https://recomplauncher.com/game/A0"] {
        #expect(BridgeRouter.isAllowedExternalURL(ok))
    }
    for bad in [
        "http://recomplauncher.com/game/my-game",
        "https://recomplauncher.com/game/../secret",
        "https://recomplauncher.com/game/..",
        "https://recomplauncher.com/game/a..b",
        "https://recomplauncher.com/game/a/b",
        "https://recomplauncher.com/game/",
        "https://recomplauncher.com/other/my-game",
        "https://recomplauncher.com/",
        "https://recomplauncher.com/game/my-game?x=1",
        "https://recomplauncher.com/game/my-game#top",
        "https://recomplauncher.com:443/game/my-game",
        "https://user@recomplauncher.com/game/my-game",
        "https://www.recomplauncher.com/game/my-game",
        "https://recomplauncher.com.evil.example/game/my-game",
        "https://recomplauncher.com/game/a%2fb",
        "https://recomplauncher.com:/game/my-game",
        "https://recomplauncher.com:99999999999999999999/game/my-game",
        "https://recomplauncher%2ecom/game/my-game",
    ] {
        #expect(!BridgeRouter.isAllowedExternalURL(bad), "expected rejected: \(bad)")
    }
}

@Test func recompDecodableEdgeCases() throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    // Raw JSON to exercise 0/1, Int.max, 1e300, -1, mismatched bool/number/string types, and broken array/dict elements.
    let listJSON = """
    {"source":"custom","console":"x360","draft":"not-a-bool","achievements":[
      {"id":0,"title":"ZeroNum","points":5,"bonus":"not-a-bool"},
      {"id":1,"title":"OneNum","points":true,"gamerscore":15},
      {"id":"9223372036854775807","title":"MaxStr","points":0},
      {"id":9223372036854775807,"title":"MaxNumDup","points":0},
      {"id":1e300,"title":"HugeFloat","points":5},
      {"id":-1,"title":"Neg","points":5},
      {"id":true,"title":"BoolID","points":5},
      "broken-element",
      {"id":2,"title":"Frac","points":12.9},
      {"id":3,"title":"MaxPoints","points":9223372036854775807},
      {"id":4,"title":"MaxPointsToo","points":"9223372036854775807"}
    ]}
    """
    let storeJSON = """
    {"mine":{"bad":[1,2,3]},"alias":{"ok":"target","bad":42},"native":{"bad":99,"good":[{"id":"0","title":"N0","gamerscore":0},"oops"]},
     "sessions":{"bad":"nope","ok":{"game":"g","started":"100"}},
     "unlocks":[
       "oops",
       {"game":"g","id":"0","at":100,"casual":"nope","earlier":"nope","ranked":1},
       {"game":"g","id":"1","at":1e300,"casual":false},
       {"game":"g","id":2,"at":-1,"casual":false}
     ]}
    """
    try writeFile(Data(listJSON.utf8), data, "achievements/lists/g.json")
    try writeFile(Data(storeJSON.utf8), data, "achievements/store.json")
    let prov = RecompAchievements(dataDirectory: data, gameID: "g", title: "Edge")
    let panel = prov.panel(prov.snapshot())
    #expect(panel.state == "matched")
    #expect(panel.achievements.map(\.localID) == ["recomp:g:0", "recomp:g:1", "recomp:g:2", "recomp:g:3", "recomp:g:4"])
    #expect(panel.achievements[0].unlocked && panel.achievements[0].hardcore && panel.achievements[0].points == 5)
    #expect(panel.achievements[1].unlocked && panel.achievements[1].unlockedAt == nil && panel.achievements[1].points == 10)
    #expect(panel.achievements[2].unlocked && panel.achievements[2].unlockedAt == nil && panel.achievements[2].points == 12)
    // Numbers no real file has are left out: two of these would overflow the sum.
    #expect(panel.achievements[3].points == 0 && panel.achievements[4].points == 0)

    // String IDs "0" and "1" also decode cleanly.
    let stringIDs = """
    {"source":"custom","achievements":[{"id":"0","title":"Z"},{"id":"1","title":"O"}]}
    """
    try writeFile(Data(stringIDs.utf8), data, "achievements/lists/str.json")
    let strProv = RecompAchievements(dataDirectory: data, gameID: "str", title: "Str")
    #expect(strProv.panel(strProv.snapshot()).achievements.map(\.localID) == ["recomp:str:0", "recomp:str:1"])
}

@Test func recompPackFoundWhileRunningAnnouncesItsFirstUnlock() async throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    let started = Int(Date().timeIntervalSince1970) - 30
    try writeJSON(["source": "custom", "achievements": [["id": 1, "title": "A"]]], data, "achievements/lists/pack--a.json")
    try writeJSON(["unlocks": []], data, "achievements/store.json")
    let monitor = LocalMonitor<RecompAchievements>(), provider = RecompAchievements(dataDirectory: data, gameID: "pack", title: "Pack")
    let since = Date(timeIntervalSince1970: Double(started))
    #expect(await monitor.poll(provider, appid: 1, start: true, since: since).panel?.state == "noSet")
    // Only now does the launcher say which of the pack's games it started.
    try writeJSON(["sessions": ["s": ["game": "pack--a", "started": started]], "unlocks": [["game": "pack--a", "id": 1, "at": started + 5]]], data, "achievements/store.json")
    let update = await monitor.poll(provider, appid: 1, start: false, since: since)
    #expect(update.unlocks == ["recomp:pack--a:1"] && update.panel?.state == "matched")
}
