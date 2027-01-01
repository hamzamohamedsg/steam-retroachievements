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

private func makeBridge(home: URL, rpcs3Dir: URL? = nil, transport: any HTTPTransport = FakeTransport { _ in (Data(), 500) },
                        services: (@Sendable () async -> Services?)? = nil) async throws -> BridgeHandler {
    let bridge = BridgeHandler(services: services ?? { nil }, actions: .init(), push: { _ in },
                               folderFile: home.appendingPathComponent("sra/rom-folder.txt"), home: home.path, environment: [:], rpcs3: transport)
    if let rpcs3Dir { _ = try await bridge.configurePS3(.init(directory: rpcs3Dir.path)) }
    return bridge
}

private final class AsyncStubTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    var urls: [URL] = []
    var headers: [URL: [String: String]] = [:]
    let respond: @Sendable (URL) async throws -> (Data, Int)
    init(_ respond: @escaping @Sendable (URL) async throws -> (Data, Int)) { self.respond = respond }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
        lock.withLock { urls.append(url); self.headers[url] = headers }
        return try await respond(url)
    }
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
    #expect(beaten.summary?.text == "You've unlocked 2/3 (66%)")
    #expect(beaten.summary?.pointsText == "30 / 35 points")
    #expect(beaten.summary?.hardcoreText == "1 Ranked")
    #expect(beaten.summary?.awardText == "Beaten")
    // Order: unlocked newest first (100 then 0), then locked in list order.
    #expect(beaten.achievements.map(\.localID) == ["recomp:g:1", "recomp:g:2", "recomp:g:3"])
    // Bonus achievements are a subset, as RetroAchievements has them: RecompLauncher counts them apart too.
    let bonus = try #require(beaten.subsets.first)
    #expect(beaten.subsets.count == 1 && bonus.state == "matched" && bonus.provider == "recomp" && bonus.subsets.isEmpty)
    #expect(bonus.game?.title == "Game [Subset - Bonus]" && bonus.game?.localID == "recomp:g:bonus" && bonus.game?.raURL == beaten.game?.raURL)
    #expect(bonus.achievements.map(\.localID) == ["recomp:g:4"])
    #expect(bonus.summary?.text == "You've unlocked 0/1 (0%)" && bonus.summary?.pointsText == "0 / 50 points" && bonus.summary?.awardText == nil)
    #expect(beaten.achievements[1].unlockedAt == nil && beaten.achievements[1].unlockedDay == nil)
    #expect(beaten.achievements[2].missable && !bonus.achievements[0].missable)

    // All non-bonus unlocked (bonus still locked) -> Mastered.
    try writeJSON(["unlocks": [
        ["game": "g", "id": 1, "at": 100, "casual": false],
        ["game": "g", "id": 2, "at": 200, "casual": false],
        ["game": "g", "id": 3, "at": 300, "casual": true],
    ]], data, "achievements/store.json")
    let mastered = prov.panel(prov.snapshot())
    #expect(mastered.summary?.awardText == "Mastered" && mastered.summary?.hardcoreText == "2 Ranked")

    // A list with nothing but bonus achievements is simply the game's list.
    try writeJSON(["source": "custom", "achievements": [["id": 1, "title": "Only", "points": 5, "bonus": true]]], data, "achievements/lists/only.json")
    let only = RecompAchievements(dataDirectory: data, gameID: "only", title: "Only")
    #expect(only.panel(only.snapshot()).achievements.count == 1 && only.panel(only.snapshot()).subsets.isEmpty)

    // Messages: missing data folder, no list without/with status.json, corrupt store.json.
    let missing = RecompAchievements(dataDirectory: data.appendingPathComponent("nope"), gameID: "g", title: "G")
    #expect(missing.panel(missing.snapshot()).state == "noSet")
    #expect(missing.panel(missing.snapshot()).message == "Couldn't find RecompLauncher's data folder.")

    let noList = RecompAchievements(dataDirectory: data, gameID: "unknown", title: "Unknown")
    let signedOut = noList.panel(noList.snapshot())
    #expect(signedOut.state == "noSet" && signedOut.game?.localID == "recomp:unknown" && signedOut.message == "Sign in to RecompLauncher to earn achievements in this game.")
    try writeJSON(["signedIn": true], data, "achievements/status.json")
    #expect(noList.panel(noList.snapshot()).message == "Open this game's Achievements tab in RecompLauncher once to load its achievements. Not every game has them.")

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
        #expect(panel.state == "matched" && panel.provider == "recomp" && panel.summary?.text == "You've unlocked 3/4 (75%)")
    }

    try writeJSON(["installed": ["demo": ["id": "demo", "name": "Demo Recomp", "path": home.path, "repo": "someone/demo", "version": "1.2", "installed_at": started,
                                          "played_secs": 200, "last_played": started]]], data, "library.json")
    let aboutParams = try JSONSerialization.data(withJSONObject: ["shortcut": JSONSerialization.jsonObject(with: JSONEncoder().encode(recompGame)), "fetch": false])
    let about = try JSONDecoder().decode(RecompAbout.self, from: await bridge.handle(method: "recompAbout", params: aboutParams))
    #expect(about.version == "1.2" && about.history.map(\.kind) == ["installed"] && about.repoURL == "https://github.com/someone/demo" && about.stale)
    // The page may open the project's own pages, and no others on GitHub.
    for url in [about.repoURL, about.releasesURL, about.issuesURL, about.guideURL] {
        _ = try await bridge.handle(method: "openURL", params: JSONEncoder().encode(["url": url]))
    }
    for url in ["https://github.com/someone/else", "https://github.com/someone/demo/archive/main.zip"] {
        await #expect(throws: (any Error).self) { _ = try await bridge.handle(method: "openURL", params: JSONEncoder().encode(["url": url])) }
    }

    // localProgress covers both providers, with recomp's bonus achievements left out as in RecompLauncher.
    let progData = try await bridge.handle(method: "localProgress", params: JSONEncoder().encode(["shortcuts": [recompGame, ps3Game, smb()]]))
    let progress = try #require(JSONSerialization.jsonObject(with: progData) as? [[String: Any]])
    try #require(progress.count == 2)
    #expect(progress[0]["appid"] as? Int == 10 && progress[0]["unlocked"] as? Int == 3 && progress[0]["total"] as? Int == 4 && progress[0]["provider"] as? String == "recomp")
    #expect(progress[0]["minutes"] as? Int == 3 && progress[0]["lastPlayed"] as? Int == started)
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

@Test func recompProgressDecodingClampingAndSnapshot() async throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    try writeJSON(["source": "custom", "console": "n64", "achievements": [
        ["id": 1, "title": "UnlockedWithProgress"],
        ["id": 2, "title": "LockedNormal"],
        ["id": 3, "title": "TargetZero"],
        ["id": 4, "title": "TargetOne"],
        ["id": 5, "title": "ClampedOver"],
        ["id": 6, "title": "ZeroOfThree"],
        ["id": 7, "title": "BigValueFitsInt64"],
        ["id": 8, "title": "HugeValueSmallTarget"],
        ["id": 9, "title": "HugeTargetOmitted"],
        ["id": 10, "title": "BadTypes"],
        ["id": 11, "title": "StringNumbers"],
        ["id": 12, "title": "ShortArray"],
        ["id": 13, "title": "LongArray"],
    ]], data, "achievements/lists/real.json")
    let storeJSON = """
    {"alias":{"aliased":"real"},
     "unlocks":[{"game":"real","id":1,"at":100,"casual":false}],
     "progress":{
       "other":{"2":[99,100]},
       "bad-game":"oops",
       "real":{
         "not-an-id":[1,5],
         "-1":[1,5],
         "1":[2,5],
         "2":[3,10],
         "3":[0,0],
         "4":[1,1],
         "5":[15,10],
         "6":[0,3],
         "7":[5000000000,10000000000],
         "8":[18446744073709551615,10],
         "9":[5,18446744073709551615],
         "10":[1e300,5],
         "11":["4","9"],
         "12":[2],
         "13":[2,5,99]
       }
     }}
    """
    try writeFile(Data(storeJSON.utf8), data, "achievements/store.json")
    let prov = RecompAchievements(dataDirectory: data, gameID: "aliased", title: "Aliased")
    let panel = prov.panel(prov.snapshot())
    let byID = Dictionary(uniqueKeysWithValues: panel.achievements.map { ($0.localID ?? "", $0) })
    #expect(byID["recomp:real:1"]?.progress == nil)
    #expect(byID["recomp:real:2"]?.progress == .init(value: 3, target: 10))
    #expect(byID["recomp:real:3"]?.progress == nil)
    #expect(byID["recomp:real:4"]?.progress == nil)
    #expect(byID["recomp:real:5"]?.progress == .init(value: 10, target: 10))
    #expect(byID["recomp:real:6"]?.progress == .init(value: 0, target: 3))
    #expect(byID["recomp:real:7"]?.progress == .init(value: 5_000_000_000, target: 10_000_000_000))
    #expect(byID["recomp:real:8"]?.progress == .init(value: 10, target: 10))
    #expect(byID["recomp:real:9"]?.progress == nil)
    #expect(byID["recomp:real:10"]?.progress == nil)
    #expect(byID["recomp:real:11"]?.progress == .init(value: 4, target: 9))
    #expect(byID["recomp:real:12"]?.progress == nil)
    #expect(byID["recomp:real:13"]?.progress == nil)

    // Wrong types at top level or game entry never crash or drop achievements.
    for bad in [
        #"{"alias":{"aliased":"real"},"unlocks":[],"progress":"nope"}"#,
        #"{"alias":{"aliased":"real"},"unlocks":[],"progress":[]}"#,
        #"{"alias":{"aliased":"real"},"unlocks":[],"progress":{"real":[1,2]}}"#,
    ] {
        try writeFile(Data(bad.utf8), data, "achievements/store.json")
        let p = prov.panel(prov.snapshot())
        #expect(p.state == "matched" && p.achievements.allSatisfy { $0.progress == nil })
    }

    // Wrong types inside a pair leave siblings intact.
    try writeFile(Data(#"{"alias":{"aliased":"real"},"unlocks":[],"progress":{"real":{"2":[3,"bad"],"5":[true,5],"6":[2,5]}}}"#.utf8), data, "achievements/store.json")
    let sib = Dictionary(uniqueKeysWithValues: prov.panel(prov.snapshot()).achievements.map { ($0.localID ?? "", $0) })
    #expect(sib["recomp:real:2"]?.progress == nil && sib["recomp:real:5"]?.progress == nil && sib["recomp:real:6"]?.progress == .init(value: 2, target: 5))

    // Changing progress while running pushes a new panel with no unlock pop-up.
    let monitor = LocalMonitor<RecompAchievements>()
    let started = Date(timeIntervalSinceNow: -30)
    try writeJSON(["alias": ["aliased": "real"], "unlocks": [], "progress": ["real": ["2": [3, 10]]]], data, "achievements/store.json")
    let first = await monitor.poll(prov, appid: 7, start: true, since: started)
    #expect(first.panel != nil && first.unlocks.isEmpty)
    try writeJSON(["alias": ["aliased": "real"], "unlocks": [], "progress": ["real": ["2": [4, 10]]]], data, "achievements/store.json")
    let updated = await monitor.poll(prov, appid: 7, start: false, since: started)
    #expect(updated.unlocks.isEmpty)
    let updatedRow = updated.panel?.achievements.first { $0.localID == "recomp:real:2" }
    #expect(updatedRow?.progress == .init(value: 4, target: 10))
}

@Test func recompLeaderboardFormatsAndBestRules() async throws {
    let us = Locale(identifier: "en_US")
    let de = Locale(identifier: "de_DE")
    #expect(RecompLauncher.formatScore(12_400, format: "score", locale: us) == "12,400")
    #expect(RecompLauncher.formatScore(12_400, format: "value", locale: de) == "12.400")
    #expect(RecompLauncher.formatScore(-12_400, format: "mystery", locale: us) == "-12,400")
    #expect(RecompLauncher.formatScore(Int64.min, format: "score", locale: us) == "-9,223,372,036,854,775,808")
    #expect(RecompLauncher.formatScore(3_741, format: "frames", locale: us) == "1:02.35")
    #expect(RecompLauncher.formatScore(59, format: "time", locale: us) == "0:00.98")
    #expect(RecompLauncher.formatScore(216_000, format: "frames", locale: us) == "1:00:00.00")
    #expect(RecompLauncher.formatScore(-60, format: "time", locale: us) == "-0:01.00")
    #expect(RecompLauncher.formatScore(Int64.min, format: "frames", locale: us).hasPrefix("-"))
    #expect(RecompLauncher.formatScore(62_350, format: "millisecs", locale: us) == "1:02.350")
    #expect(RecompLauncher.formatScore(3_661_007, format: "millisecs", locale: us) == "1:01:01.007")
    #expect(RecompLauncher.formatScore(-1_234, format: "millisecs", locale: us) == "-0:01.234")
    #expect(RecompLauncher.formatScore(65, format: "seconds", locale: us) == "1:05")
    #expect(RecompLauncher.formatScore(3_661, format: "seconds", locale: us) == "1:01:01")
    #expect(RecompLauncher.formatScore(-5, format: "seconds", locale: us) == "-0:05")
    #expect(RecompLauncher.formatScore(5, format: "minutes", locale: us) == "0:05")
    #expect(RecompLauncher.formatScore(1_500, format: "minutes", locale: us) == "25:00")
    #expect(RecompLauncher.formatScore(-90, format: "minutes", locale: us) == "-1:30")

    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    let listJSON = """
    {"source":"custom","console":"n64",
     "achievements":[{"id":1,"title":"A"}],
     "leaderboards":[
       {"id":7,"title":"Best Time","description":"Fastest run","format":"frames"},
       {"id":"7","title":"Duplicate 7","format":"score"},
       {"id":"","title":"No ID","format":"score"},
       {"id":8,"title":"","format":"score"},
       {"id":9,"title":"High Score","format":"score"},
       {"id":10,"title":"Low Score","format":"score","lower_is_better":true},
       {"id":11,"title":"Long Time","format":"seconds","lower_is_better":false},
       {"id":12,"title":"No Results","format":"minutes"},
       "bad-board"
     ]}
    """
    let storeJSON = """
    {"unlocks":[],
     "sessions":{
       "ranked1":{"game":"g","started":100,"casual":null},
       "casual1":{"game":"g","started":110,"casual":"save_state"},
       "corrupt":{"game":"g","started":120,"casual":123}
     },
     "lboards":[
       "oops",
       {"game":"other","session":"ranked1","board":7,"value":1,"at":50},
       {"game":"g","session":"casual1","board":"7","value":100,"at":110},
       {"game":"g","session":"missing","board":7,"value":90,"at":115},
       {"game":"g","session":"corrupt","board":7,"value":80,"at":116},
       {"game":"g","session":"ranked1","board":"7","value":3741,"at":120},
       {"game":"g","session":"ranked1","board":7,"value":3741,"at":111},
       {"game":"g","session":"ranked1","board":9,"value":12400,"at":200},
       {"game":"g","session":"ranked1","board":9,"value":1e300,"at":201},
       {"game":"g","session":"casual1","board":9,"value":99999,"at":202},
       {"game":"g","session":"ranked1","board":10,"value":50,"at":0},
       {"game":"g","session":"ranked1","board":10,"value":20,"at":0},
       {"game":"g","session":"ranked1","board":11,"value":120,"at":300},
       {"game":"g","session":"ranked1","board":11,"value":300,"at":301}
     ]}
    """
    try writeFile(Data(listJSON.utf8), data, "achievements/lists/g.json")
    try writeFile(Data(storeJSON.utf8), data, "achievements/store.json")
    let prov = RecompAchievements(dataDirectory: data, gameID: "g", title: "Game")
    let panel = prov.panel(prov.snapshot())
    let boards = try #require(panel.boards)
    #expect(boards.map(\.id) == ["7", "9", "10", "11", "12"])
    // Board 7: Ranked (3741, earlier at 111) beats better Casual (100), unknown (90), corrupt casual (80).
    #expect(boards[0].title == "Best Time" && boards[0].description == "Fastest run" && boards[0].kind == "time" && boards[0].lowerIsBetter)
    #expect(boards[0].score == "1:02.35" && boards[0].ranked == true && boards[0].at == 111 && boards[0].day != nil)
    // Board 9: Ranked 12,400 beats better Casual 99,999; 1e300 ignored.
    #expect(boards[1].kind == "score" && !boards[1].lowerIsBetter && boards[1].ranked == true && boards[1].at == 200)
    #expect(boards[1].score == RecompLauncher.formatScore(12_400, format: "score", locale: .current))
    // Board 10: lower_is_better override; at == 0 leaves at and day nil.
    #expect(boards[2].lowerIsBetter && boards[2].score == "20" && boards[2].at == nil && boards[2].day == nil)
    // Board 11: lower_is_better: false override on time format picks higher value (300 = 5:00).
    #expect(boards[3].kind == "time" && !boards[3].lowerIsBetter && boards[3].score == "5:00" && boards[3].at == 301)
    // Board 12: no results leaves score/ranked/at/day nil.
    #expect(boards[4].score == nil && boards[4].ranked == nil && boards[4].at == nil && boards[4].day == nil)

    // Unknown/Casual tie-break: equal tier picks better value; corrupt casual is ranked nil (unknown).
    try writeFile(Data("""
    {"unlocks":[],
     "sessions":{"cas":{"game":"g","started":1,"casual":"cheat"},"bad":{"game":"g","started":2,"casual":true}},
     "lboards":[
       {"game":"g","session":"cas","board":7,"value":300,"at":10},
       {"game":"g","session":"bad","board":7,"value":200,"at":11}
     ]}
    """.utf8), data, "achievements/store.json")
    let tieBoard = try #require(prov.panel(prov.snapshot()).boards?.first)
    #expect(tieBoard.score == "0:03.33" && tieBoard.ranked == nil && tieBoard.at == 11)

    // Draft list shows boards with no results.
    try writeFile(Data(#"{"source":"custom","draft":true,"achievements":[{"id":1,"title":"A"}],"leaderboards":[{"id":7,"title":"Draft Board","format":"score"}]}"#.utf8), data, "achievements/dev-lists/g.json")
    let draftBoard = try #require(prov.panel(prov.snapshot()).boards)
    #expect(draftBoard.count == 1 && draftBoard[0].title == "Draft Board" && draftBoard[0].score == nil && draftBoard[0].ranked == nil)

    // While running: better result updates panel with no unlock; worse result sends nothing.
    try FileManager.default.removeItem(at: data.appendingPathComponent("achievements/dev-lists/g.json"))
    let monitor = LocalMonitor<RecompAchievements>()
    let started = Date(timeIntervalSinceNow: -30)
    try writeJSON(["unlocks": [], "sessions": ["r": ["game": "g", "started": 1]],
                   "lboards": [["game": "g", "session": "r", "board": 7, "value": 600, "at": 10]]], data, "achievements/store.json")
    #expect(await monitor.poll(prov, appid: 9, start: true, since: started).panel != nil)
    try writeJSON(["unlocks": [], "sessions": ["r": ["game": "g", "started": 1]],
                   "lboards": [["game": "g", "session": "r", "board": 7, "value": 600, "at": 10],
                               ["game": "g", "session": "r", "board": 7, "value": 900, "at": 11]]], data, "achievements/store.json")
    #expect(await monitor.poll(prov, appid: 9, start: false, since: started).panel == nil)
    try writeJSON(["unlocks": [], "sessions": ["r": ["game": "g", "started": 1]],
                   "lboards": [["game": "g", "session": "r", "board": 7, "value": 600, "at": 10],
                               ["game": "g", "session": "r", "board": 7, "value": 300, "at": 12]]], data, "achievements/store.json")
    let better = await monitor.poll(prov, appid: 9, start: false, since: started)
    #expect(better.unlocks.isEmpty && better.panel?.boards?.first?.score == "0:05.00")
}

@Test func recompPayloadsOmitAbsentProgressAndBoards() throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    try writeJSON(["source": "custom", "console": "n64", "achievements": [["id": 1, "title": "A"]]], data, "achievements/lists/plain.json")
    try writeJSON(["unlocks": []], data, "achievements/store.json")
    let prov = RecompAchievements(dataDirectory: data, gameID: "plain", title: "Plain")
    let raw = try JSONEncoder().encode(prov.panel(prov.snapshot()))
    let obj = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
    #expect(obj["boards"] == nil)
    let row = try #require((obj["achievements"] as? [[String: Any]])?.first)
    #expect(row["progress"] == nil)

    // Non-recomp payloads also omit both keys.
    let ra = try JSONEncoder().encode(PanelBuilder.signedOut())
    let raObj = try #require(JSONSerialization.jsonObject(with: ra) as? [String: Any])
    #expect(raObj["boards"] == nil)
}

@Test func recompLibraryRowsDiscoveryRoundTripAndOrdering() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    let gameA = home.appendingPathComponent("games/alpha")
    let gameB = home.appendingPathComponent("games/beta")
    let gameC = home.appendingPathComponent("games/gamma")
    for g in [gameA, gameB, gameC] { try FileManager.default.createDirectory(at: g, withIntermediateDirectories: true) }

    try writeJSON(["installed": [
        "beta": ["id": "beta", "name": "Beta Game", "path": gameB.path],
        "alpha": ["id": "alpha", "name": "Alpha Game", "path": gameA.path],
        "gamma": ["id": "gamma", "name": "Gamma Game", "path": gameC.path],
        "missing-dir": ["id": "missing-dir", "name": "Gone", "path": home.appendingPathComponent("nope").path],
        "../bad": ["id": "../bad", "name": "Bad ID", "path": gameA.path],
        "no-name": ["id": "no-name", "path": gameA.path],
        "wrong-type": "oops",
    ]], data, "library.json")
    try writeJSON(["source": "custom", "console": "n64", "achievements": [
        ["id": 1, "title": "First"], ["id": 2, "title": "Second"],
    ]], data, "achievements/lists/alpha.json")
    try writeJSON(["unlocks": [["game": "alpha", "id": 1, "at": 100, "casual": false]]], data, "achievements/store.json")

    // Launcher missing: default data folder games still list as noEmulator with exact curly apostrophe text.
    let bridge = try await makeBridge(home: home)
    let missingRows = await bridge.recompRows(shortcuts: [], applicationsDirectories: [], systemDirectories: [],
                                                optDirectory: home.appendingPathComponent("empty-opt"), flatpakRoots: [])
    #expect(missingRows.map(\.id) == ["recomp:alpha", "recomp:beta", "recomp:gamma"])
    #expect(missingRows.allSatisfy { $0.status == "noEmulator" && $0.shortcut == nil && $0.consoleId == nil })
    #expect(missingRows.first?.statusText == "Couldn\u{2019}t find RecompLauncher. Add this game to Steam from RecompLauncher itself.")
    #expect(missingRows.first?.consoleName == "Nintendo 64" && missingRows[1].consoleName == "PC")

    // Portable data folder with a live AppImage + Flatpak app + dead shortcut program.
    let portableDir = home.appendingPathComponent("portable-recomp")
    let portableExe = portableDir.appendingPathComponent("RecompLauncher.AppImage").path
    try writeFile(Data([1]), portableDir, "RecompLauncher.AppImage")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: portableExe)
    try writeFile(Data(), portableDir, "portable.txt")
    let portableData = portableDir.appendingPathComponent("data")
    let pGame = home.appendingPathComponent("games/portable-one")
    try FileManager.default.createDirectory(at: pGame, withIntermediateDirectories: true)
    try writeJSON(["installed": ["p-one": ["id": "p-one", "name": "Portable One", "path": pGame.path]]], portableData, "library.json")

    let flatpakRoots = [home.appendingPathComponent("flatpak/app")]
    let fpAppID = "com.recomplauncher.RecompLauncher"
    try FileManager.default.createDirectory(at: flatpakRoots[0].appendingPathComponent(fpAppID), withIntermediateDirectories: true)
    let fpData = home.appendingPathComponent(".var/app/\(fpAppID)/data/com.recomplauncher.app")
    let fpGame = home.appendingPathComponent("games/fp-one")
    try FileManager.default.createDirectory(at: fpGame, withIntermediateDirectories: true)
    try writeJSON(["installed": ["fp-one": ["id": "fp-one", "name": "Flatpak One", "path": fpGame.path]]], fpData, "library.json")

    // macOS .app in injected Applications folder.
    let appsDir = home.appendingPathComponent("Apps")
    let macExe = appsDir.appendingPathComponent("RecompLauncher.app/Contents/MacOS/recomplauncher").path
    try writeFile(Data([1]), appsDir, "RecompLauncher.app/Contents/MacOS/recomplauncher")

    // Shortcut matching alpha in default data dir, same id `alpha` in portable dir doesn't collide,
    // plus unmatched shortcut -> steam-<appid>, plus dead shortcut program.
    let script = try makeScript(portableData, name: "p.sh", body: "#!/bin/sh\nexec '\(portableExe)' --play 'p-one' \"$@\"\n")
    let shortcuts: [BridgeHandler.ShortcutLine] = [
        .init(exe: "\"\(macExe)\"", launchOptions: "--play alpha", appid: 101, name: "Alpha Steam Name"),
        .init(exe: script, launchOptions: "", appid: 102, name: "Portable Steam"),
        .init(exe: "\"\(macExe)\"", launchOptions: "--play alpha", appid: 103, name: "Alpha Duplicate"),
        .init(exe: "\"\(macExe)\"", launchOptions: "--play gone-game", appid: 104, name: "Uninstalled"),
        .init(exe: "\"\(home.path)/deleted/RecompLauncher.AppImage\"", launchOptions: "--play dead-game", appid: 105, name: "Dead Path"),
    ]
    // Dead script target is parsed as a path, then ignored when missing on disk.
    let deadScript = try makeScript(data, name: "dead.sh", body: "#!/bin/sh\nexec '\(home.path)/deleted/RecompLauncher-old.AppImage' --play 'gamma' \"$@\"\n")
    let deadMatch = try #require(RecompLauncher.parse(exe: "\"\(deadScript)\"", launchOptions: "", home: home.path, env: [:]))
    #expect(deadMatch.id == "gamma" && deadMatch.target == .program("\(home.path)/deleted/RecompLauncher-old.AppImage"))

    // Linux detector finds native/AppImage and Flatpak.
    let binDir = home.appendingPathComponent("linux-bin")
    let linuxExe = binDir.appendingPathComponent("recomplauncher").path
    try writeFile(Data([1]), binDir, "recomplauncher")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: linuxExe)
    let linuxFound = RecompLauncher.detectLinux(home: home.path, env: ["PATH": binDir.path], systemDirectories: [],
                                                optDirectory: home.appendingPathComponent("empty-opt"), flatpakRoots: flatpakRoots)
    #if !os(Windows)  // a Linux PATH is split at ":", which cuts a Windows folder after its drive letter
    #expect(linuxFound.contains { $0.target == .program(linuxExe) })
    #endif
    #expect(linuxFound.contains { $0.target == .flatpak(fpAppID) && $0.dataDirectory.path == fpData.path })

    // Windows detector finds %LOCALAPPDATA%\RecompLauncher\recomplauncher.exe.
    let localApp = home.appendingPathComponent("LocalAppData")
    let winExe = localApp.appendingPathComponent("RecompLauncher/recomplauncher.exe").path
    try writeFile(Data([1]), localApp, "RecompLauncher/recomplauncher.exe")
    let winFound = RecompLauncher.detectWindows(home: home.path, env: ["LOCALAPPDATA": localApp.path])
    #expect(winFound.first?.target == .program(winExe))

    // Round-trip every shortcut kind through RecompLauncher.parse.
    let macSpec = RecompLauncher.shortcut(for: "alpha", name: "Alpha", target: .program("/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher"))
    #expect(macSpec.exe == "\"/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher\"" && macSpec.launchOptions == "--play alpha")
    #expect(macSpec.startDir == "\"/Applications/RecompLauncher.app/Contents/MacOS/\"")
    #if os(macOS)
    #expect(macSpec.bundle == "/Applications/RecompLauncher.app")
    #else
    #expect(macSpec.bundle == "/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher")
    #endif
    let macParsed = try #require(RecompLauncher.parse(exe: macSpec.exe, launchOptions: macSpec.launchOptions, home: home.path, env: [:]))
    #expect(macParsed.id == "alpha" && macParsed.dataDirectory.path == data.path)

    let fpSpec = RecompLauncher.shortcut(for: "fp-one", name: "Flatpak", target: .flatpak(fpAppID))
    #expect(fpSpec.exe == "\"/usr/bin/flatpak\"" && fpSpec.launchOptions == "run \(fpAppID) --play fp-one" && fpSpec.startDir == "\"/usr/bin/\"")
    let fpParsed = try #require(RecompLauncher.parse(exe: fpSpec.exe, launchOptions: fpSpec.launchOptions, home: home.path, env: [:]))
    #expect(fpParsed.id == "fp-one" && fpParsed.dataDirectory.path == fpData.path)

    let portSpec = RecompLauncher.shortcut(for: "p-one", name: "Portable", target: .program(portableExe))
    let portParsed = try #require(RecompLauncher.parse(exe: portSpec.exe, launchOptions: portSpec.launchOptions, home: home.path, env: [:]))
    #expect(portParsed.id == "p-one" && portParsed.dataDirectory.path == portableData.path)

    // macOS rows through recompRows with injected directories.
    let rows = await bridge.recompRows(shortcuts: shortcuts, applicationsDirectories: [appsDir], systemDirectories: [],
                                       optDirectory: home.appendingPathComponent("empty-opt"), flatpakRoots: flatpakRoots)
    // alpha (alreadyInSteam, appid 101), beta (ready, shortcut), gamma (ready, shortcut), Portable Steam (alreadyInSteam, appid 102)
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    #expect(byID["recomp:alpha"]?.status == "alreadyInSteam" && byID["recomp:alpha"]?.title == "Alpha Steam Name" && byID["recomp:alpha"]?.appid == 101)
    #expect(byID["recomp:alpha"]?.statusText == "RecompLauncher · 1 of 2 achievements")
    #expect(byID["recomp:beta"]?.status == "ready" && byID["recomp:beta"]?.statusText == "RecompLauncher" && byID["recomp:beta"]?.shortcut != nil)
    #expect(byID["recomp:gamma"]?.status == "ready")
    #expect(byID["recomp:p-one"]?.status == "alreadyInSteam" && byID["recomp:p-one"]?.appid == 102)
    #expect(rows.map(\.title) == rows.map(\.title).sorted())

    // scanGames places recomp rows after PS3 rows and before ROM rows, and appends steam-<appid> for unmatched/duplicate shortcuts.
    let ps3Dir = home.appendingPathComponent("ps3")
    try writeFile(sfo("HG", "NPUB12345"), ps3Dir, "dev_hdd0/game/NPUB12345/PARAM.SFO")
    try writeFile(Data([1]), ps3Dir, "dev_hdd0/game/NPUB12345/USRDIR/EBOOT.BIN")
    let roms = home.appendingPathComponent("roms")
    try writeFile(Data([1]), roms, "snes/Zelda.sfc")
    _ = try await bridge.configurePS3(.init(directory: ps3Dir.path))
    let scanParams: [String: Any] = [
        "folders": [roms.path],
        "consoleOverrides": [:],
        "emulatorOverrides": [:],
        "shortcuts": [
            ["exe": "\"\(macExe)\"", "launchOptions": "--play alpha", "appid": 101, "name": "Alpha Steam Name"],
            ["exe": "\"\(macExe)\"", "launchOptions": "--play alpha", "appid": 103, "name": "Alpha Duplicate"],
            ["exe": "\"\(macExe)\"", "launchOptions": "--play gone-game", "appid": 104, "name": "Uninstalled"],
        ],
    ]
    let scanData = try await bridge.handle(method: "scanGames", params: JSONSerialization.data(withJSONObject: scanParams))
    let scanObj = try #require(JSONSerialization.jsonObject(with: scanData) as? [String: Any])
    let scanItems = try #require(scanObj["items"] as? [[String: Any]])
    let scanIDs = scanItems.compactMap { $0["id"] as? String }
    let ps3Idx = try #require(scanIDs.firstIndex { $0.hasPrefix("rpcs3:") })
    let recompIdx = try #require(scanIDs.firstIndex { $0 == "recomp:alpha" })
    let romIdx = try #require(scanIDs.firstIndex { $0.hasSuffix("Zelda.sfc") })
    #expect(ps3Idx < recompIdx && recompIdx < romIdx)
    #expect(scanIDs.contains("steam-103") && scanIDs.contains("steam-104"))
    #expect(!scanIDs.contains("steam-101"))
    let dup = try #require(scanItems.first { $0["id"] as? String == "steam-103" })
    #expect(dup["status"] as? String == "alreadyInSteam" && dup["emulator"] as? String == "recomp")

    // Fresh library.json is waited for before opening.
    try writeJSON(["installed": ["fresh": ["id": "fresh", "name": "Fresh Game", "path": gameA.path]]], data, "library.json", age: 0)
    let before = Date()
    let freshRows = await bridge.recompRows(shortcuts: [], applicationsDirectories: [], systemDirectories: [],
                                            optDirectory: home.appendingPathComponent("empty-opt"), flatpakRoots: [])
    #expect(Date().timeIntervalSince(before) > 0.8 && freshRows.map(\.id) == ["recomp:fresh"])
}

/// Row ids have to be unique: a game that two launchers' folders have is listed for the first of them.
@Test func recompGameInTwoLauncherFoldersIsListedOnce() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    var lines = [BridgeHandler.ShortcutLine]()
    for name in ["one", "two"] {
        let root = home.appendingPathComponent(name), game = root.appendingPathComponent("games/dup")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("data"), withIntermediateDirectories: true)
        for file in ["recomplauncher", "portable.txt"] { try Data().write(to: root.appendingPathComponent(file)) }
        let library = ["installed": ["dup": ["id": "dup", "name": "Dup", "path": game.path]]]
        try JSONSerialization.data(withJSONObject: library).write(to: root.appendingPathComponent("data/library.json"))
        lines.append(BridgeHandler.ShortcutLine(exe: "\"\(root.path)/recomplauncher\"", launchOptions: "--play dup", appid: UInt32(lines.count + 1), name: "Dup \(name)"))
    }
    let bridge = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, installed: { Installed(emulators: [:], coresDirectories: []) }, home: home.path, rpcs3: FakeTransport { _ in (Data(), 500) })
    let rows = await bridge.recompRows(shortcuts: lines, applicationsDirectories: [])
    #expect(rows.map(\.id) == ["recomp:dup"] && rows.first?.appid == 1)
    let others = await bridge.recompOtherRows(shortcuts: lines, excluding: [1])
    #expect(others.map(\.id) == ["steam-2"])
}

/// Neon's review: with one launcher's copy in Steam, that's the copy to list, whichever folder comes first.
@Test func recompGameInTwoLauncherFoldersPrefersTheOneInSteam() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    for name in ["one", "two"] {
        let root = home.appendingPathComponent(name), game = root.appendingPathComponent("games/x")
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try writeFile(Data(), root, "recomplauncher")
        try writeFile(Data(), root, "portable.txt")
        try writeJSON(["installed": ["dup": ["id": "dup", "name": "Dup", "path": game.path], "other": ["id": "other", "name": "Other", "path": game.path]]], root, "data/library.json")
    }
    let lines: [BridgeHandler.ShortcutLine] = [
        .init(exe: "\"\(home.path)/one/recomplauncher\"", launchOptions: "--play other", appid: 1, name: "Other"),
        .init(exe: "\"\(home.path)/two/recomplauncher\"", launchOptions: "--play dup", appid: 2, name: "Dup"),
    ]
    let bridge = try await makeBridge(home: home)
    let rows = await bridge.recompRows(shortcuts: lines, applicationsDirectories: [], systemDirectories: [], optDirectory: home, flatpakRoots: [])
    #expect(rows.map(\.id) == ["recomp:dup", "recomp:other"])
    #expect(rows.map(\.appid) == [2, 1])
    #expect(await bridge.recompOtherRows(shortcuts: lines, excluding: [1, 2]).isEmpty)
}

/// A launcher script can start a program whose name doesn't say RecompLauncher; a shortcut to that program couldn't be recognised later.
@Test func recompScriptTargetIsOnlyKeptWhenItsShortcutIsRecognised() throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = home.appendingPathComponent("root/data")
    for (i, (exec, kept)) in [("'/opt/Recomp-Launcher.AppImage'", false), ("flatpak run org.example.Renamed", false),
                              ("'/opt/RecompLauncher_1.AppImage'", true), ("flatpak run com.recomplauncher.RecompLauncher", true)].enumerated() {
        let script = try makeScript(data, name: "s\(i).sh", body: "exec \(exec) --play 'g' \"$@\"\n")
        let match = try #require(RecompLauncher.parse(exe: script, launchOptions: "", home: home.path, env: [:]))
        #expect(match.id == "g")
        #expect((match.target != nil) == kept, "\(exec)")
    }
}

/// Neon's review: words that are platforms in one description are part of the title in another.
@Test func recompTitlesKeepTheirOwnWords() {
    #expect(RecompTitleExtractor.extract("A static recompilation of the Wii U version (USA) that runs natively") == nil)
    for (description, want) in [
        ("An unofficial PC port of Metal Gear Solid via static recompilation.", "Metal Gear Solid"),
        ("Static recompilation of No More Heroes (Wii) for PC", "No More Heroes"),
        ("Static recompilation of One Piece: Pirate Warriors for PC", "One Piece: Pirate Warriors"),
        ("Static recompilation of A Link to the Past for PC", "A Link to the Past"),
        ("Static recompilation of Wii Sports for PC", "Wii Sports"),
        ("Native PC port of Nintendo Land", "Nintendo Land"),
        ("Native PC port of PlayStation All-Stars Battle Royale", "PlayStation All-Stars Battle Royale"),
        ("Native PC port of Fighting Force", "Fighting Force"),
        ("Native PC port of Game & Watch Gallery", "Game & Watch Gallery"),
        ("Native PC port of Journey to a Savage Planet", "Journey to a Savage Planet"),
        ("Native PC port of Super Mario 64! Built from your own ROM.", "Super Mario 64!"),
        ("Native Windows port of Pokémon: Let's Go, Eevee! Bring your own dump.", "Pokémon: Let's Go, Eevee!"),
        ("Native decompilation and recompilation of Yu-Gi-Oh! Forbidden Memories", "Yu-Gi-Oh! Forbidden Memories"),
        ("Static recompilation of Super Mario 64 with RT64", "Super Mario 64"),
        ("Static recompilation of Super Mario 64 in Rust", "Super Mario 64"),
        ("Static recompilation of Dinosaur Planet to C", "Dinosaur Planet"),
        ("Static recompilation of Halo: Combat Evolved on Original Xbox", "Halo: Combat Evolved"),
        ("Static Recomp of PSX USA MediEvil, By BlackLabelHQ", "MediEvil"),
        ("Work In Progress", nil), ("Coming Soon!", nil), ("Archived.", nil),
        ("Conker's Bad Fur Day Recompiled", "Conker's Bad Fur Day"),
    ] as [(String, String?)] {
        #expect(RecompTitleExtractor.extract(description) == want, "\(description)")
    }
}

/// Neon's review: a missing project is remembered, and nothing more is asked while GitHub limits this address.
@Test func recompNamesRememberMissingProjectsAndGitHubsLimit() async throws {
    let root = tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let game = { (id: String) in RecompLauncher.LibraryGame(id: id, name: "\(id) PC Recomp", path: "/x", repo: "dev/\(id)") }
    let cache = DiskCache(directory: root)
    let gone = AsyncStubTransport { _ in (Data(), 404) }
    for _ in 0..<2 { #expect(await RecompNames.resolve(games: [game("Gone")], cache: cache, transport: gone) == ["Gone": "Gone"]) }
    #expect(gone.urls.count == 1)

    let limited = AsyncStubTransport { _ in (Data(), 429) }
    for id in ["A", "B"] { #expect(await RecompNames.resolve(games: [game(id)], cache: cache, transport: limited) == [id: id]) }
    #expect(limited.urls.count == 1)
    let open = AsyncStubTransport { _ in (Data(#"{"description":"Native PC port of Real Name."}"#.utf8), 200) }
    let later = Date().addingTimeInterval(3_700)
    #expect(await RecompNames.resolve(games: [game("A")], cache: cache, transport: open, now: { later }) == ["A": "Real Name"])
}

@Test func recompReleaseEditionsInAnyOrderAndPacksWithoutIDs() async {
    let none = AsyncStubTransport { _ in (Data(), 500) }
    let name = { (games: [RecompLauncher.ReleaseGame]) in
        await RecompNames.resolve(games: [.init(id: "g", name: "Own Name PC Recomp", path: "/g", releaseGames: games)], cache: nil, transport: none)["g"]
    }
    #expect(await name([.init(id: "dx", name: "Game DX", editionOf: "main"), .init(id: "main", name: "Game", editionOf: nil)]) == "Game")
    #expect(await name([.init(id: "", name: "One", editionOf: nil), .init(id: "two", name: "Two", editionOf: nil)]) == "Own Name PC Recomp")
}

#if os(Linux)
/// A Flatpak or portable launcher has its settings before any of its games are in Steam.
@Test func recompSettingsShowForAPortableLauncherWithoutShortcuts() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let root = home.appendingPathComponent("Applications")
    try writeFile(Data(), root, "recomplauncher")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("recomplauncher").path)
    try writeFile(Data(), root, "portable.txt")
    try writeFile(Data(), root, "data/library.json")
    #expect(try await makeBridge(home: home).recompOptions(shortcuts: [])?.path == root.appendingPathComponent("data").path)
}
#elseif os(macOS)
@Test func recompSettingsShowForAPortableLauncherWithoutShortcuts() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let root = home.appendingPathComponent("Applications/RecompLauncher.app/Contents/MacOS")
    try writeFile(Data(), root, "recomplauncher")
    try writeFile(Data(), home, "Applications/portable.txt")
    try writeFile(Data(), home, "Applications/data/library.json")
    let found = try #require(RecompLauncher.detectMacOS(home: home.path, env: [:], applicationsDirectories: [home.appendingPathComponent("Applications")]).first)
    #expect(try await makeBridge(home: home).recompOptions(shortcuts: [])?.path == found.dataDirectory.path)
}
#endif

@Test func recompTitleExtractorDescriptionsAndHostileInput() {
    let cases: [(String, String, String?)] = [
        ("UnleashedRecomp", "An unofficial PC port of the Xbox 360 version of Sonic Unleashed created through the process of static recompilation.", "Sonic Unleashed"),
        ("S2Arm", "Run your own Switch games natively on iPhone, iPad, Mac and Android (Beta): game code rewritten to ARM64, graphics direct to Metal on Apple and Vulkan on Android, one app for the whole library. Bring your own games and keys. 把你自己的 Switch 游戏原生带到 iPhone / iPad / Mac / 安卓（Beta）。", nil),
        ("PS2Recomp", "Playstation 2 Static Recompiler & Runtime Tool to make native PC ports", nil),
        ("dkb-pc-recomp", "Static recompilation of Donkey Kong Bananza (Switch 2) to native Windows and Linux with Vulkan. 0.7.0 out: ambient occlusion, FXAA, XeSS, high-res and far shadows, NVIDIA Reflex, DLSS model choice, DLSS and AMD FSR 4 frame generation on Linux, RomFS straight from .nup. Requirements: docs/requirements.md. Roadmap: #10. No game files included.", "Donkey Kong Bananza"),
        ("Recompia", "A cozy life-simulation and sandbox builder with fantastical creatures (Switch 2), recompiled to run natively on Windows, Linux and macOS. Multiplayer, all events, modding, enhancements and more.", nil),
        ("pinyon-shift", "A playable preview of Forza Horizon static recompilation", "Forza Horizon"),
        ("LostOdysseyRecomp", "Experimental native PC port of Lost Odyssey using static recompilation. No game assets included.", "Lost Odyssey"),
        ("BLACK-XBERecomp", "An unofficial original Xbox version PC port of BLACK (2006) via static recompilation.", "BLACK"),
        ("MarathonRecomp", "An unofficial PC port of the Xbox 360 version of Sonic the Hedgehog (2006) created through the process of static recompilation", "Sonic the Hedgehog"),
        ("super-odyssey-pc-recomp", "A native Windows PC port of Super Mario Odyssey by static recompilation. Bring your own game: no game files included.", "Super Mario Odyssey"),
        ("hells-gate-recomp", "Xbox 360 to PC port of Dante's Inferno using ReXGlue (static recompilation)", "Dante's Inferno"),
        ("ultratears", "Unofficial native PC and Steam Deck port of Tears of the Kingdom 1.4.3 using static recompilation. Builds locally from the player's own extracted game dump; no game files included.", "Tears of the Kingdom"),
        ("kartpad", "Mario Kart Wii and Retro Rewind, native for Android, iOS, iPadOS and macOS, with an experimental tvOS preview.", "Mario Kart Wii and Retro Rewind"),
        ("speedbreaker", "Unofficial static recompilation of the Xbox 360 version of Need for Speed: Most Wanted (2005): a native port for Steam Deck, Steam Machine, Steam Frame, Linux and Mac, plus Windows and Android betas (iPhone/iPad: sideload the experimental IPA or build it yourself). Bring your own disc: no game files included. Not affiliated with EA or Valve.", "Need for Speed: Most Wanted"),
        ("fefw-recomp", "Native Windows PC port of Fire Emblem: Fortune's Weave by static recompilation. Bring your own dump; no game files included.", "Fire Emblem: Fortune's Weave"),
        ("bluewake", "The Legend of Zelda: The Wind Waker Recompiled. Native for macOS, iOS, Windows, Linux, and Android.", "The Legend of Zelda: The Wind Waker"),
        ("takedawn", "Unofficial native PC/handheld port of Burnout 3: Takedown (static recompilation). Bring your own disc.", "Burnout 3: Takedown"),
        ("Yakumo", "Static recompilation of a PSP game into a native executable. Vulkan and SDL3. Bring your own copy of the game.", nil),
        ("Donkey-Kong-64-Recompiled", "", nil),
        ("ForzaHorizon1-ReImagined", "The 2012 Forza Horizon, native on Windows and Linux, and online again: Horizon World, leaderboards and Rivals on a public server you can also self-host. Bring your own copy.", "Forza Horizon"),
        ("Metroid-Dread-Recomp", "Static recompilation of Metroid Dread (Switch, 2.1.0) for Windows, Linux and Steam Deck. Bring your own dump: no game files, keys or dumping tools included.", "Metroid Dread"),
        ("console-skill", "11 Claude skills that port PlayStation 2 games you own to PC: reverse engineer the code, rebuild the graphics and backend, any controller, play it anywhere, then mod it however you want.", nil),
        ("SCDA-XBERecomp", "An unofficial original Xbox version PC port of Splinter Cell: Double Agent via static recompilation.", "Splinter Cell: Double Agent"),
        ("EdgeOfTimeRecomp", "An unofficial PC port of the Xbox 360 version of Spider-Man: Edge of Time created through the process of static recompilation.", "Spider-Man: Edge of Time"),
        ("ProjectDodo", "Project Dodo (formerly ACNHRecomp): a fan-made native port of Animal Crossing: New Horizons for Windows, Linux, macOS and Android, by static recompilation. You need your own copy of the game.", "Animal Crossing: New Horizons"),
        ("RecompStore", "RecompStore: the free homebrew app store for jailbroken PS5. Installs and updates recompiled game ports, emulators, apps and tools from the console. Bring your own disc.", nil),
        ("decomp.wtf", "What The Function: your AI agent decompiles games you own into C that compiles to the exact same bytes. Runs locally.", nil),
        ("ShadowRecomp", "An unofficial PC port of the Xbox version of Shadow the Hedgehog, created through the process of static recompilation. ", "Shadow the Hedgehog"),
        ("infamous2-port", "inFAMOUS 2 (PS3) as a native PC program for Windows and Linux: Setup recompiles YOUR copy on your PC (static recompilation, Vulkan). No game files included.", "inFAMOUS 2"),
        ("nfsu2-recompiled", "Static recompilation of Need for Speed Underground 2 (SPEED2.EXE x86-32 -> C) with pcrecomp. Bring your own game; no game code or data included.", "Need for Speed Underground 2"),
        ("WindowSmash", "Experimental Windows x64 native porting toolkit for Super Smash Bros. Ultimate: static AArch64 recompilation, a D3D11 runtime, and Local Wireless relay netplay.", "Super Smash Bros. Ultimate"),
        ("ngbrecomp", "Ninja Gaiden Black (Xbox, 2005) statically recompiled into native Linux, Windows and Android, drawn by its own Vulkan renderer. A steady 60 fps, widescreen and ultrawide, keyboard and mouse, touch controls on Android, Steam Deck ready. Bring your own copy of the game.", "Ninja Gaiden Black"),
        ("gb-recompiled", "Static recompiler for Game Boy and Game Boy Color ROMs that emits portable C projects with an SDL2 runtime.", nil),
        ("decomp-buddy", "Decomp Buddy: set up fan-made PC ports and decomps of your games from your own game files. Free, GPL-3.0. Downloads: https://decompbuddy.com", nil),
        ("ng2recomp", "Ninja Gaiden II (Xbox 360, 2008) statically recompiled into native Linux and Windows builds, drawn by its own Vulkan renderer. A steady 60 fps, up to 8x render scale, widescreen and ultrawide, keyboard and mouse, mods, Steam Deck ready. Bring your own copy of the game.", "Ninja Gaiden II"),
        ("psp-web-recomp", "PSP games in the browser, static recompilation to WebAssembly, an HLE kernel and a WebGL2 renderer", nil),
        ("MK8-online", "Experimental static recompilation of Mario Kart 8 Deluxe 4.0.1 for Windows x64 and Linux amd64. Native Vulkan runtime, Mii creator, online play and Steam rooms. Bring your own game files and keys: no ROMs, assets or keys included.", "Mario Kart 8 Deluxe"),
        ("ScarletNX", "Static ARM64 to x86 recompiler (GPLv3)", nil),
        ("liberty-pro-max", "GTA IV (PC 1.0.8.0) statically recompiled to run natively on Apple silicon Macs and iPads (Apple TV experimental): Metal renderer, the episodes, ~100 fixes, saves through iCloud. Build it from your own copy with the Builder app; no game data included.", "GTA IV"),
        ("luigis-mansion-recompiled", "Luigi's Mansion Recompiled: a PC port of Luigi's Mansion (GameCube) built from your own disc", "Luigi's Mansion"),
        ("BotW-Native", "Breath of the Wild (Wii U, v1.5.0) statically recompiled to a native Windows program with a Vulkan renderer. ", "Breath of the Wild"),
        ("NFSU2Recomp", "Play Need for Speed: Underground 2 natively on Apple Silicon Macs (M1+). Static recompilation of the PC game (x86, Direct3D 9) to ARM64 + Metal: no Wine, CrossOver or emulator; 119 fps vs 10-15 fps under Wine. Bring your own copy; no game code or assets included.", "Need for Speed: Underground 2"),
        ("DownpourRecomp", "Silent Hill: Downpour — native Windows PC port via static recompilation of the Xbox 360 binary. v1.0 stable: 60 FPS unlocked, ROV warm-cache, standalone launcher, DualSense adaptive triggers, portable saves. Tested on USA + Europe X360 dumps.", "Silent Hill: Downpour"),
        ("Yu-Gi-Oh-Forbidden-Memories-Recompiled", "Native decompilation and recompilation of Yu-Gi-Oh! Forbidden Memories", "Yu-Gi-Oh! Forbidden Memories"),
        ("CBFD-Recompiled", "Conker's Bad Fur Day Recompiled", "Conker's Bad Fur Day"),
        ("weeping-of-the-empire", "Zelda: Tears of the Kingdom (TotK) 1.0.0 recompiled to native Windows and Vulkan. Frame cap up to 240, DLSS option, mouse and keyboard. Open source, mostly written by AI agents. You build it from your own dump; no game files included. Measured on one PC so far.", "Zelda: Tears of the Kingdom"),
        ("ProjectReCity", "Project ReCity: GTA VI (Xbox Series) static recompilation for Windows, built on your PC from your own copy. No game files included.", "GTA VI"),
        ("MediEvilRecomp", "Static Recomp of PSX USA MediEvil, By BlackLabelHQ", "MediEvil"),
        ("ps2-native-recomp", "Turns a PS2 disc image into a native PC program by static recompilation; builds on ps2-web-recomp (MIT). Work in progress. Bring your own disc.", nil),
        ("redalert2-recomp", "C&C: Red Alert 2 and Yuri's Revenge (Westwood, 2000) statically recompiled to native C with pcrecomp: playable up to 4K. Bring your own copy.", "C&C: Red Alert 2 and Yuri's Revenge"),
        ("OrbitalsPCRecomp", "Liftoff — an unofficial native PC port of Orbitals (Windows, Linux, Steam Deck) by static recompilation, built on SwitchRecomp by MZ Labs. Bring your own copy.", "Orbitals"),
        ("Skate3-Mobile", "Play Skate 3 natively on Android. Download one APK, select your own ISO, and skate. ARM64 recompilation with Vulkan rendering.", "Skate 3"),
        ("ShizzoX", "Native Windows port of an Xbox game, built by static recompilation with a hand-written runtime. Requires your own copy of the game.", nil),
        ("Ascension-R", "God of War: Ascension PC port: an unofficial, native Windows port of the PS3 game by static recompilation, no emulator. No game files included: you build it from your own copy.", "God of War: Ascension"),
        ("PS5_Longshot", "Longshot for the PlayStation 5: a port of Longshot (static recompilation) to the PS5, with the Longshot PS5 Builder for Linux and Windows. No PC builds of the game.", "Longshot"),
        ("DimensionsRecomp", "LEGO Dimensions recompiled for PC. Final Native GPU 0.2.0 and original 0.1.38 downloads, source, and handoff.", "LEGO Dimensions"),
        ("BrawlRecompiled", "Native PC port of Super Smash Bros. Brawl (static recompilation): 4K, widescreen, gamepads, and Wii SD mods (Project+, Project+Ex, REX, Brawl Minus, Legacy XP). Bring your own disc.", "Super Smash Bros. Brawl"),
        ("EternalDarknessRecomp", "Eternal Darkness: Sanity's Requiem static recompilation (DolRecomp + GXRuntime) for Mac, Windows and Linux / Steam Deck. Bring your own disc.", "Eternal Darkness: Sanity's Requiem"),
        ("Mercenaries-Recompiled", "A recompilation project for Mercenaries: Playground of Destruction", "Mercenaries: Playground of Destruction"),
        ("phantom-tracks", "Native PC and Android port of The Legend of Zelda: Phantom Hourglass by static recompilation. Bring your own ROM: no game data included.", "The Legend of Zelda: Phantom Hourglass"),
        ("project-helghast", "Killzone 3 // Unofficial PC Port (static recompilation). Work in progress, partly playable. Builds on your PC from your own game.", "Killzone 3"),
        ("OpenTricky", "SSX Tricky on PC, now with online play for up to 6 riders. An unofficial PC port. Bring your own disc.", "SSX Tricky"),
        ("RingOut", "Native PC port of a GameCube fighting game via static recompilation - PowerPC translated to C, run as native x86-64 on a Dolphin-derived runtime", nil),
        ("GHWoR-Ultimate-Edition", "Guitar Hero: Warriors of Rock (Xbox 360) recompiled to run natively on PC. Xbox 360 guitars, up to 240 FPS, ultrawide, achievements, DLC read from your own folder, and a launcher that installs the game from your own ISO.", "Guitar Hero: Warriors of Rock"),
        ("UprisingRecompiled", "Kid Icarus: Uprising Recompiled — Native self-bootstrapping AOT & Vulkan port for Windows, macOS (Apple Silicon), Linux/Steam Deck & Nintendo Switch. Compiles from your own decrypted USA/EU/JP ROM.", "Kid Icarus: Uprising"),
        ("wwe-svr2011-pc", "Unofficial native PC port of WWE SmackDown vs. Raw 2011 (Xbox 360). Bring your own disc.", "WWE SmackDown vs. Raw 2011"),
        ("Estacado-The-Darkness-Recomp", "Estacado: a native PC recompilation of The Darkness (Xbox 360). Unofficial fan port; bring your own copy of the game.", "The Darkness"),
        ("gta-stories-recompiled", "GTA Liberty City Stories and Vice City Stories recompiled for PC (Windows, Mac) and Android, joined into one world, with a mod loader. Unofficial fan project: bring your own discs.", "GTA Liberty City Stories and Vice City Stories"),
        ("RogueSquadron64Recomp", "A fully playable (AI assisted) static recompilation of Star Wars: Rogue Squadron on N64 for Windows 10, Linux, MacOS & Android", "Star Wars: Rogue Squadron"),
        ("Ceus", "⏸️ Development paused, looking for a new maintainer. Native PC port of Pokémon Legends: Arceus (static recompilation).", "Pokémon Legends: Arceus"),
        ("recompstore-ps5-homebrew-store", "Add ROMs and DLC, then install and update PS5 ports with RecompStore.", nil),
        ("dropped-triggers", "Copy of Sonic Adventure extracted from your own Halo disc", nil),
        ("dr-mario-abbrev", "Dr. Mario Recompiled. Not a next sentence.", "Dr. Mario"),
        ("year-brackets", "Chrono Trigger [1995] - native PC port", "Chrono Trigger"),
        ("sentence-boundary", "Abandoned. Some other text with no marker.", nil),
    ]
    for (name, desc, want) in cases {
        #expect(RecompTitleExtractor.extract(desc) == want, "\(name): expected \(String(describing: want)), got \(String(describing: RecompTitleExtractor.extract(desc)))")
    }
    let letsGo = RecompTitleExtractor.extract("Native Windows port of Pokémon: Let's Go, Eevee! (Switch v1.0.0) by static recompilation, built on LAS Recomp. No game files included.")
    #expect(letsGo?.hasPrefix("Pokémon: Let's Go") == true)

    // Hostile and Unicode inputs stay safe and finish quickly.
    let hostile = [
        "",
        "   \n\t  ",
        String(repeating: "port of ", count: 2000),
        String(repeating: "a", count: 50_000),
        String(repeating: "(.!?:", count: 1000),
        "🎮🚀👨‍👩‍👧‍👦🇺🇸 " + String(repeating: "of the ", count: 200) + "Super Mario Odyssey",
        "Native PC port of " + String(repeating: "e\u{0301}", count: 400),
        "مرحبا بالعالم Recomp of " + String(repeating: "أ", count: 300),
        String(repeating: "A ", count: 600) + "port of Hidden Beyond Limit (PC)",
    ]
    for text in hostile {
        _ = RecompTitleExtractor.extract(text)
    }
    // Truncated at 500 characters: trigger past the limit is ignored.
    let pastLimit = String(repeating: "x ", count: 260) + "port of Hidden Game (PC)"
    #expect(RecompTitleExtractor.extract(pastLimit) == nil)
}

@Test func recompNameResolutionOrderPackCacheFailureTimeoutAndValidation() async throws {
    let root = tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = DiskCache(directory: root.appendingPathComponent("cache"))

    // Fallback rules.
    #expect(RecompNames.fallback("Super Odyssey PC Recomp") == "Super Odyssey")
    #expect(RecompNames.fallback("Zelda 64: Recompiled") == "Zelda 64")
    #expect(RecompNames.fallback("Sonic Unleashed Recompilation Project") == "Sonic Unleashed")
    #expect(RecompNames.fallback("My Game - Unofficial Native PC Port") == "My Game")
    #expect(RecompNames.fallback("Super Mario 64 (PC Recomp)") == "Super Mario 64")
    #expect(RecompNames.fallback("PC Recomp") == "PC Recomp")
    #expect(RecompNames.fallback("Portal") == "Portal")

    // Repo validation.
    for valid in ["owner/repo", "A_1.b-2/c_3.d-4"] {
        #expect(RecompNames.validRepo(valid) != nil)
    }
    for invalid in ["", "owner", "a/b/c", "../repo", "owner/..", "a..b/c", "./repo", "owner/.", "a b/c", "a/b?x=1", "a/b#frag", "a\\b/c"] {
        #expect(RecompNames.validRepo(invalid) == nil, "expected invalid: \(invalid)")
    }

    let games: [RecompLauncher.LibraryGame] = [
        // a wins over b and c.
        .init(id: "g-a", name: "Recomp A", path: "/a", game: "Real A",
              releaseGames: [.init(id: "x", name: "Release A", editionOf: nil)], repo: "org/a"),
        // b single entry wins over c.
        .init(id: "g-b1", name: "Recomp B1", path: "/b1", game: "  ",
              releaseGames: [.init(id: "x", name: "Release B1", editionOf: nil)], repo: "org/b1"),
        // b multi-entry all editions of first -> first's name.
        .init(id: "g-b2", name: "Recomp B2", path: "/b2",
              releaseGames: [.init(id: "main", name: "Main Game", editionOf: nil),
                             .init(id: "dx", name: "Main Game DX", editionOf: "main")], repo: "org/b2"),
        // b pack -> keep recomp's own name and skip c and d.
        .init(id: "g-pack", name: "Mario Collection PC Recomp", path: "/pack",
              releaseGames: [.init(id: "m1", name: "Mario 1", editionOf: nil),
                             .init(id: "m2", name: "Mario 2", editionOf: nil)], repo: "org/pack"),
        // c valid repo -> GitHub description.
        .init(id: "g-c", name: "Super Odyssey PC Recomp", path: "/c", repo: "dev/super-odyssey"),
        // c description is null -> remember "none", fall back to d.
        .init(id: "g-null", name: "Zelda 64: Recompiled", path: "/null", repo: "dev/zelda-null"),
        // c fails -> fall back to d and do not cache.
        .init(id: "g-fail", name: "Fail Game PC Recomp", path: "/fail", repo: "dev/fail"),
        // c invalid repo -> no request, fall back to d.
        .init(id: "g-bad", name: "Bad Repo PC Port", path: "/bad", repo: "dev/../evil"),
        // d no metadata at all.
        .init(id: "g-d", name: "Star Fox Native Recomp", path: "/d"),
    ]

    let transport = AsyncStubTransport { url in
        switch url.path {
        case "/repos/dev/super-odyssey":
            return (Data(#"{"description":"A native Windows PC port of Super Mario Odyssey by static recompilation."}"#.utf8), 200)
        case "/repos/dev/zelda-null":
            return (Data(#"{"description":null}"#.utf8), 200)
        case "/repos/dev/fail":
            return (Data(), 500)
        default:
            Issue.record("unexpected request: \(url.absoluteString)")
            return (Data(), 404)
        }
    }

    let first = await RecompNames.resolve(games: games, cache: cache, transport: transport)
    #expect(first["g-a"] == "Real A")
    #expect(first["g-b1"] == "Release B1")
    #expect(first["g-b2"] == "Main Game")
    #expect(first["g-pack"] == "Mario Collection PC Recomp")
    #expect(first["g-c"] == "Super Mario Odyssey")
    #expect(first["g-null"] == "Zelda 64")
    #expect(first["g-fail"] == "Fail Game")
    #expect(first["g-bad"] == "Bad Repo")
    #expect(first["g-d"] == "Star Fox")
    #expect(Set(transport.urls.map(\.absoluteString)) == [
        "https://api.github.com/repos/dev/super-odyssey",
        "https://api.github.com/repos/dev/zelda-null",
        "https://api.github.com/repos/dev/fail",
    ])

    // Second resolve: cached hits (including "none") make no request; failed request retries.
    let retryTransport = AsyncStubTransport { url in
        #expect(url.path == "/repos/dev/fail")
        return (Data(#"{"description":"Native PC port of Retry Success by static recompilation."}"#.utf8), 200)
    }
    let second = await RecompNames.resolve(games: games, cache: cache, transport: retryTransport)
    #expect(second["g-c"] == "Super Mario Odyssey")
    #expect(second["g-null"] == "Zelda 64")
    #expect(second["g-fail"] == "Retry Success")
    #expect(retryTransport.urls.map(\.path) == ["/repos/dev/fail"])

    // Expired cache (> 30 days) refetches.
    let future = Date().addingTimeInterval(31 * 86_400)
    let expiredTransport = AsyncStubTransport { url in
        return (Data(#"{"description":"Native PC port of Updated Title by static recompilation."}"#.utf8), 200)
    }
    let expired = await RecompNames.resolve(games: [games[4]], cache: cache, transport: expiredTransport, now: { future })
    #expect(expired["g-c"] == "Updated Title")
    #expect(expiredTransport.urls.count == 1)

    // Throwing transport is not remembered.
    let throwGame = RecompLauncher.LibraryGame(id: "g-err", name: "Offline Game PC Recomp", path: "/err", repo: "dev/offline")
    let throwTransport = AsyncStubTransport { _ in throw URLError(.notConnectedToInternet) }
    let offline = await RecompNames.resolve(games: [throwGame], cache: cache, transport: throwTransport)
    #expect(offline["g-err"] == "Offline Game")
    let onlineTransport = AsyncStubTransport { _ in (Data(#"{"description":"Native PC port of Online Now."}"#.utf8), 200) }
    let online = await RecompNames.resolve(games: [throwGame], cache: cache, transport: onlineTransport)
    #expect(online["g-err"] == "Online Now")

    // Timeout returns fallback promptly even if the transport ignores cancellation.
    let slowGame = RecompLauncher.LibraryGame(id: "g-slow", name: "Slow Game PC Recomp", path: "/slow", repo: "dev/slow")
    let slowTransport = AsyncStubTransport { _ in
        try? await Task.sleep(for: .seconds(2))
        return (Data(#"{"description":"Native PC port of Too Late."}"#.utf8), 200)
    }
    let start = Date()
    let timedOut = await RecompNames.resolve(games: [slowGame], cache: cache, transport: slowTransport, timeout: 0.15)
    #expect(timedOut["g-slow"] == "Slow Game")
    #expect(Date().timeIntervalSince(start) < 1.0)

    // The late answer is kept for the next time.
    let unused = AsyncStubTransport { _ in throw URLError(.notConnectedToInternet) }
    var late: String?
    for _ in 0..<100 where late != "Too Late" {
        try await Task.sleep(for: .milliseconds(100))
        late = await RecompNames.resolve(games: [slowGame], cache: cache, transport: unused)["g-slow"]
    }
    #expect(late == "Too Late")
}

@Test func recompNamesComeFromTheLaunchersCatalog() async throws {
    let root = tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    func installed(_ id: String, _ name: String, _ more: [String: String] = [:]) -> [String: String] {
        ["id": id, "name": name, "path": root.path, "repo": "dev/\(id)"].merging(more) { $1 }
    }
    try writeJSON(["installed": [
        "wind": installed("wind", "Savage Wind Recomp"),
        "own": installed("own", "Own Recomp", ["game": "Library Name"]),
        "pack": installed("pack", "COGBox"),
        "pair": installed("pair", "Oracle Portable"),
        "editions": installed("editions", "Lagoon Recomp"),
        "nameless": installed("nameless", "Nameless Recomp"),
        "unlisted": installed("unlisted", "Unlisted Recomp"),
    ]], root, "library.json")
    try writeJSON(["apps": [
        ["id": "wind", "name": "Savage Wind Recomp", "game": "The Legend of Zelda: Breath of the Wild"],
        ["id": "own", "game": "Catalog Name"],
        ["id": "pack", "game": "Gears of War collection", "games": [["id": "g1", "name": "Gears of War"], ["id": "g2", "name": "Gears of War 2"]]],
        ["id": "pair", "game": "Oracle of Ages / Oracle of Seasons"],
        ["id": "editions", "game": "Lagoon", "games": [["id": "us", "name": "Lagoon"], ["id": "jp", "name": "Lagoon (Japan)", "edition_of": "us"]]],
        ["id": "nameless", "game": ""],
        ["id": 7],
    ]], root, "cache/pc-catalog.json")
    let github = AsyncStubTransport { _ in (Data(#"{"description":"Native PC port of Real Name."}"#.utf8), 200) }
    #expect(await RecompNames.resolve(games: RecompLauncher.loadLibrary(in: root), cache: nil, transport: github) == [
        "wind": "The Legend of Zelda: Breath of the Wild", "own": "Library Name", "pack": "COGBox", "pair": "Oracle Portable",
        "editions": "Lagoon", "nameless": "Real Name", "unlisted": "Real Name",
    ])
    // GitHub is only asked about the two without a name.
    #expect(Set(github.urls.map(\.lastPathComponent)) == ["nameless", "unlisted"])
}

@Test func recompRowsAndRecompNamesBridge() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    let g1 = home.appendingPathComponent("games/odyssey")
    let g2 = home.appendingPathComponent("games/in-steam")
    let g3 = home.appendingPathComponent("games/pack")
    for g in [g1, g2, g3] { try FileManager.default.createDirectory(at: g, withIntermediateDirectories: true) }
    let appsDir = home.appendingPathComponent("Apps")
    let macExe = appsDir.appendingPathComponent("RecompLauncher.app/Contents/MacOS/recomplauncher").path
    try writeFile(Data([1]), appsDir, "RecompLauncher.app/Contents/MacOS/recomplauncher")

    try writeJSON(["installed": [
        "odyssey": ["id": "odyssey", "name": "Super Odyssey PC Recomp", "path": g1.path, "repo": "dev/odyssey"],
        "in-steam": ["id": "in-steam", "name": "Zelda 64: Recompiled", "path": g2.path, "game": "The Legend of Zelda: Ocarina of Time"],
        "pack": [
            "id": "pack",
            "name": "Dual Pack PC Recomp",
            "path": g3.path,
            "repo": "dev/pack",
            "release_file": ["games": [
                ["id": "a", "name": "Game A"],
                ["id": "b", "name": "Game B"],
            ]],
        ],
    ]], data, "library.json")

    let transport = AsyncStubTransport { url in
        #expect(url.absoluteString == "https://api.github.com/repos/dev/odyssey")
        return (Data(#"{"description":"A native Windows PC port of Super Mario Odyssey by static recompilation."}"#.utf8), 200)
    }
    let bridge = try await makeBridge(home: home, transport: transport)
    let shortcuts: [BridgeHandler.ShortcutLine] = [
        .init(exe: "\"\(macExe)\"", launchOptions: "--play in-steam", appid: 42, name: "My Custom Zelda"),
    ]
    let rows = await bridge.recompRows(shortcuts: shortcuts, applicationsDirectories: [appsDir], systemDirectories: [],
                                       optDirectory: home.appendingPathComponent("empty-opt"), flatpakRoots: [])
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    let ody = try #require(byID["recomp:odyssey"])
    #expect(ody.title == "Super Mario Odyssey")
    #expect(ody.gameName == "Super Mario Odyssey")
    #expect(ody.recompName == "Super Odyssey PC Recomp")
    #expect(ody.artTitle == "Super Mario Odyssey")
    #expect(ody.shortcut?.name == "Super Mario Odyssey")

    let zelda = try #require(byID["recomp:in-steam"])
    #expect(zelda.title == "My Custom Zelda")
    #expect(zelda.gameName == "The Legend of Zelda: Ocarina of Time")
    #expect(zelda.recompName == "Zelda 64: Recompiled")
    #expect(zelda.artTitle == "The Legend of Zelda: Ocarina of Time")

    let pack = try #require(byID["recomp:pack"])
    #expect(pack.title == "Dual Pack PC Recomp")
    #expect(pack.gameName == "Dual Pack PC Recomp")
    #expect(pack.recompName == "Dual Pack PC Recomp")
    #expect(pack.artTitle == "Dual Pack PC Recomp")

    // Non-recomp rows omit gameName and recompName from JSON.
    let romRow = BridgeHandler.ScanRow(id: "r", title: "ROM", folder: "/r", status: "ready", statusText: "Ready",
                                       consoleId: 1, consoleName: "NES", emulator: "retroarch", emulatorChoices: [])
    let romJSON = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(romRow)) as? [String: Any])
    #expect(romJSON["gameName"] == nil && romJSON["recompName"] == nil)

    // recompNames returns only RecompLauncher shortcuts found in a library.json, reusing the cache (0 new requests).
    let nameInputs: [ShortcutInfo] = [
        ShortcutInfo(appid: 42, name: "My Custom Zelda", exe: "\"\(macExe)\"", launchOptions: "--play in-steam"),
        ShortcutInfo(appid: 43, name: "Super Odyssey PC Recomp", exe: "\"\(macExe)\"", launchOptions: "--play odyssey"),
        ShortcutInfo(appid: 44, name: "Gone", exe: "\"\(macExe)\"", launchOptions: "--play not-in-library"),
        smb(),
    ]
    let raw = try await bridge.handle(method: "recompNames", params: JSONEncoder().encode(["shortcuts": nameInputs]))
    let decoded = try #require(JSONSerialization.jsonObject(with: raw) as? [[String: Any]])
    try #require(decoded.count == 2)
    #expect(decoded[0]["appid"] as? Int == 42)
    #expect(decoded[0]["gameName"] as? String == "The Legend of Zelda: Ocarina of Time")
    #expect(decoded[0]["recompName"] as? String == "Zelda 64: Recompiled")
    #expect(decoded[1]["appid"] as? Int == 43)
    #expect(decoded[1]["gameName"] as? String == "Super Mario Odyssey")
    #expect(decoded[1]["recompName"] as? String == "Super Odyssey PC Recomp")
    #expect(decoded[1]["cleanName"] as? String == "Super Odyssey")
    #expect(transport.urls.count == 1)
}

@Test func recompPS3CatalogOriginAndTrophyGrades() throws {
    let data = tempDir()
    defer { try? FileManager.default.removeItem(at: data) }
    try writeJSON(["apps": [
        ["id": "ps3-game", "origin": "ps3"],
        ["id": "ps3-pack", "origin": "ps3"],
        ["id": "ps3-native", "origin": "ps3"],
        ["id": "xbox-game", "origin": "x360"],
        ["id": "switch-game", "origin": "ps3"],
        ["id": "mystery-game", "origin": "notarealconsole"],
    ]], data, "cache/pc-catalog.json")

    // x360 list with ps3 catalog origin -> PlayStation 3 + Bronze/Silver/Gold on main and bonus, points kept.
    try writeJSON(["source": "custom", "console": "x360", "achievements": [
        ["id": 1, "title": "B", "points": 5],
        ["id": 2, "title": "S", "points": 10],
        ["id": 3, "title": "G25", "points": 25],
        ["id": 4, "title": "G50", "points": 50],
        ["id": 5, "title": "BonusGold", "points": 25, "bonus": true],
        ["id": 6, "title": "BonusBronze", "points": 5, "bonus": true],
    ]], data, "achievements/lists/ps3-game.json")
    let ps3Prov = RecompAchievements(dataDirectory: data, gameID: "ps3-game", title: "PS3 Game")
    let ps3Snap = try #require(ps3Prov.snapshot())
    #expect(ps3Snap.list?.console == "ps3")
    let ps3Panel = ps3Prov.panel(ps3Snap)
    #expect(ps3Panel.game?.consoleName == "PlayStation 3")
    #expect(ps3Panel.achievements.map(\.grade) == ["Bronze", "Silver", "Gold", "Gold"])
    #expect(ps3Panel.achievements.map(\.points) == [5, 10, 25, 50])
    #expect(ps3Panel.subsets.first?.achievements.map(\.grade) == ["Gold", "Bronze"])
    #expect(ps3Panel.subsets.first?.achievements.map(\.points) == [25, 5])

    // Pack id foo--bar falls back to foo in the catalog.
    try writeJSON(["source": "custom", "console": "x360", "achievements": [
        ["id": 1, "title": "PackTrophy", "points": 10],
    ]], data, "achievements/lists/ps3-pack--part1.json")
    let packProv = RecompAchievements(dataDirectory: data, gameID: "ps3-pack--part1", title: "Pack")
    let packPanel = packProv.panel(packProv.snapshot())
    #expect(packPanel.game?.consoleName == "PlayStation 3")
    #expect(packPanel.achievements.map(\.grade) == ["Silver"])

    // Gamerscore-only (native list, no points): <=10 Bronze, <=30 Silver, >30 Gold.
    try writeJSON(["native": ["ps3-native": [
        ["id": 1, "title": "G0", "gamerscore": 0],
        ["id": 2, "title": "G10", "gamerscore": 10],
        ["id": 3, "title": "G11", "gamerscore": 11],
        ["id": 4, "title": "G30", "gamerscore": 30],
        ["id": 5, "title": "G31", "gamerscore": 31],
        ["id": 6, "title": "G50", "gamerscore": 50],
    ]]], data, "achievements/store.json")
    let nativeProv = RecompAchievements(dataDirectory: data, gameID: "ps3-native", title: "Native PS3")
    let nativePanel = nativeProv.panel(nativeProv.snapshot())
    #expect(nativePanel.game?.consoleName == "PlayStation 3")
    #expect(nativePanel.achievements.map(\.grade) == ["Bronze", "Bronze", "Silver", "Silver", "Gold", "Gold"])

    // Origin x360, unknown origin, and non-x360 ("switch") list keep their console and have no grades.
    try writeJSON(["source": "custom", "console": "x360", "achievements": [["id": 1, "title": "X", "points": 25]]], data, "achievements/lists/xbox-game.json")
    let xboxPanel = RecompAchievements(dataDirectory: data, gameID: "xbox-game", title: "Xbox").panel(RecompAchievements(dataDirectory: data, gameID: "xbox-game", title: "Xbox").snapshot())
    #expect(xboxPanel.game?.consoleName == "Xbox 360" && xboxPanel.achievements.allSatisfy { $0.grade == nil })

    try writeJSON(["source": "custom", "console": "x360", "achievements": [["id": 1, "title": "M", "points": 25]]], data, "achievements/lists/mystery-game.json")
    let mysteryPanel = RecompAchievements(dataDirectory: data, gameID: "mystery-game", title: "Mystery").panel(RecompAchievements(dataDirectory: data, gameID: "mystery-game", title: "Mystery").snapshot())
    #expect(mysteryPanel.game?.consoleName == "Xbox 360" && mysteryPanel.achievements.allSatisfy { $0.grade == nil })

    try writeJSON(["source": "custom", "console": "switch", "achievements": [["id": 1, "title": "S", "points": 25]]], data, "achievements/lists/switch-game.json")
    let switchPanel = RecompAchievements(dataDirectory: data, gameID: "switch-game", title: "Switch").panel(RecompAchievements(dataDirectory: data, gameID: "switch-game", title: "Switch").snapshot())
    #expect(switchPanel.game?.consoleName == "Nintendo Switch" && switchPanel.achievements.allSatisfy { $0.grade == nil })

    // Missing or damaged catalog keeps x360 and produces no grades.
    let noCat = tempDir()
    defer { try? FileManager.default.removeItem(at: noCat) }
    try writeJSON(["source": "custom", "console": "x360", "achievements": [["id": 1, "title": "A", "points": 10]]], noCat, "achievements/lists/ps3-game.json")
    let noCatProv = RecompAchievements(dataDirectory: noCat, gameID: "ps3-game", title: "NoCat")
    let noCatPanel = noCatProv.panel(noCatProv.snapshot())
    #expect(noCatPanel.game?.consoleName == "Xbox 360" && noCatPanel.achievements.allSatisfy { $0.grade == nil })

    try writeFile(Data("{broken".utf8), noCat, "cache/pc-catalog.json")
    let badCatPanel = noCatProv.panel(noCatProv.snapshot())
    #expect(badCatPanel.game?.consoleName == "Xbox 360" && badCatPanel.achievements.allSatisfy { $0.grade == nil })
}
