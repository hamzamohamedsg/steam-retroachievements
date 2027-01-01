import Foundation
import Testing
@testable import RACore

private struct TrapHasher: Fingerprinting {
    func fingerprint(romPath: String, consoleId: Int) -> HashResult { Issue.record("unexpected fingerprint"); return .unsupportedFormat }
    func allFingerprints(romPath: String) -> [ConsoleHash] { Issue.record("unexpected allFingerprints"); return [] }
}

private struct FixedHasher: Fingerprinting {
    let result: HashResult
    func fingerprint(romPath: String, consoleId: Int) -> HashResult { result }
    func allFingerprints(romPath: String) -> [ConsoleHash] { [] }
}

private final class Recorder: @unchecked Sendable {
    private var stored: [String] = []
    private let lock = NSLock()
    var items: [String] { lock.withLock { stored } }
    func add(_ s: String) { lock.withLock { stored.append(s) } }
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [String: Any])
}

private func jsonArray(_ data: Data) throws -> [[String: Any]] {
    try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
}

private func sgdbReply(_ items: String) -> (Data, Int) { (Data(#"{"success":true,"data":[\#(items)]}"#.utf8), 200) }

private let sgdbCDN = "https://cdn2.steamgriddb.com"

private func sgdbTransport(override: [String: (Data, Int)] = [:]) -> FakeTransport {
    FakeTransport { url in
        let s = url.absoluteString
        if let hit = override.first(where: { s.contains($0.key) }) { return hit.value }
        if s.contains("/search/autocomplete/") { return sgdbReply(#"{"id":77,"name":"Chrono Trigger","verified":true}"#) }
        if s.contains("/grids/game/77"), s.contains("600x900") { return sgdbReply(#"{"id":1,"url":"\#(sgdbCDN)/gone.png?"},{"id":2,"url":"\#(sgdbCDN)/grid.png","thumb":"\#(sgdbCDN)/thumb.jpg"}"#) }
        if s.contains("/grids/game/77") { return sgdbReply(#"{"id":3,"url":"\#(sgdbCDN)/wide.jpg"}"#) }
        if s.contains("/heroes/game/77") { return sgdbReply(#"{"id":4,"url":"\#(sgdbCDN)/hero.png"}"#) }
        if s.contains("/logos/game/77") { return sgdbReply(#"{"id":5,"url":"\#(sgdbCDN)/logo.png"}"#) }
        return (Data(), 404)
    }
}

private func recentJSON(_ rows: [[String: Any]]) throws -> Data {
    try JSONSerialization.data(withJSONObject: rows)
}

@Test func displayTitlesFormatArticlesAlternatesAndTags() {
    #expect(Titles.display("Legend of Zelda, The: Ocarina of Time") == "The Legend of Zelda: Ocarina of Time")
    #expect(Titles.display("Legend of Zelda, The - A Link to the Past") == "The Legend of Zelda - A Link to the Past")
    #expect(Titles.display("Simpsons, The") == "The Simpsons")
    #expect(Titles.display("Boy and His Blob, A") == "A Boy and His Blob")
    #expect(Titles.display("Apple, An: Story") == "An Apple: Story")
    #expect(Titles.display("Pokemon Red Version | Pokemon Blue Version") == "Pokemon Red Version")
    #expect(Titles.display("Legend of Zelda, The | Zelda II, The") == "The Legend of Zelda")
    #expect(Titles.display("~Hack~ Super Mario Kaizo") == "~Hack~ Super Mario Kaizo")
    #expect(Titles.display("~Hack~ Legend of Zelda, The: Master Quest") == "~Hack~ The Legend of Zelda: Master Quest")
    #expect(Titles.display("Breathe, theory") == "Breathe, theory")
}

@Test func recentGameDecodesTotalsFallbackAndRoundTrips() throws {
    let raw = Data(#"""
    [{"GameID":1,"Title":"A","ConsoleID":7,"ConsoleName":"NES","ImageIcon":"/Images/1.png","ImageBoxArt":"/Images/2.png","LastPlayed":"2023-10-27 00:30:04","NumAchieved":3,"AchievementsTotal":10},
     {"GameID":2,"Title":"B","ConsoleID":7,"NumPossibleAchievements":25}]
    """#.utf8)
    let games = try RADate.decoder.decode([RARecentGame].self, from: raw)
    #expect(games[0].achievementsTotal == 10 && games[0].imageBoxArt == "/Images/2.png" && games[0].numAchieved == 3)
    #expect(games[1].achievementsTotal == 25 && games[1].lastPlayed == nil)
    let roundTripped = try RADate.decoder.decode([RARecentGame].self, from: try RADate.encoder.encode(games))
    #expect(roundTripped == games)
}

@Test func libraryPagesFiltersAndMapsFields() async throws {
    let data = tempDir()
    let cache = DiskCache(directory: data.appendingPathComponent("cache"))
    cache.put("gamelist-7", [smbEntry])
    var p = progress([ach(1, order: 1)])
    p.id = 100; p.userTotalPlaytime = 121  // rounds up to 3 minutes
    cache.put("progress-100", p)

    let played = "2024-06-01 12:00:00"
    let page0: [[String: Any]] = (1...45).map { i in
        ["GameID": 500 + i, "ConsoleID": 7, "Title": "Filler \(i)", "ImageIcon": "/Images/f.png", "ImageBoxArt": "/Images/000002.png", "NumAchieved": 1, "NumPossibleAchievements": 5]
    } + [
        ["GameID": 100, "ConsoleID": 7, "Title": "Legend of Zelda, The | Zelda", "ConsoleName": "NES/Famicom", "ImageIcon": "/Images/060249.png", "ImageBoxArt": "/Images/box.png", "LastPlayed": played, "NumAchieved": 4, "AchievementsTotal": 12],
        ["GameID": 1446, "ConsoleID": 7, "Title": "Super Mario Bros.", "ImageIcon": "/Images/1.png", "NumAchieved": 2, "NumPossibleAchievements": 30],  // installed
        ["GameID": 200, "ConsoleID": 7, "Title": "Super Mario Bros. [Subset - Bonus]", "ImageIcon": "/Images/s.png"],  // subset
        ["GameID": 300, "ConsoleID": 999, "Title": "Unknown Console Game", "ImageIcon": "/Images/u.png"],  // a console with no emulator here still shows
        ["GameID": 301, "ConsoleID": 101, "Title": "Achievement of the Week", "ImageIcon": "/Images/e.png"],  // an event
    ]
    let page1: [[String: Any]] = [
        ["GameID": 100, "ConsoleID": 7, "Title": "Duplicate Zelda", "ImageIcon": "/Images/dup.png"],  // duplicate across pages
        ["GameID": 101, "ConsoleID": 3, "Title": "Chrono Trigger", "ImageIcon": "/Images/ct.png", "ImageBoxArt": "/Images/000002.png", "NumAchieved": 0, "NumPossibleAchievements": 50],
        ["GameID": 102, "ConsoleID": 3, "Title": "~Hack~ Kaizo", "ImageIcon": "", "ImageBoxArt": ""],
    ]
    let p0Data = try recentJSON(page0), p1Data = try recentJSON(page1)
    let transport = FakeTransport { url in
        if url.path.hasSuffix("RecentlyPlayedGames.php") {
            return (url.query?.contains("o=50") == true ? p1Data : p0Data, 200)
        }
        return (Data(), 500)
    }
    let services = Services(credentials: creds, dataDirectory: data, transport: transport)
    let handler = BridgeHandler(services: { services }, actions: BridgeActions(), push: { _ in })
    let params = try JSONEncoder().encode(["shortcuts": [smb()]])
    let rows = try jsonArray(try await handler.handle(method: "library", params: params))

    #expect(transport.urls.filter { $0.path.hasSuffix("RecentlyPlayedGames.php") }.count == 2)
    #expect(!transport.urls.contains { $0.path.hasSuffix("UserProgress.php") })  // minutes come only from cache
    #expect(rows.count == 49)

    let zelda = try #require(rows.first { $0["gameId"] as? Int == 100 })
    #expect(zelda["consoleId"] as? Int == 7)
    #expect(zelda["title"] as? String == "The Legend of Zelda")
    #expect(zelda["consoleName"] as? String == "NES/Famicom")
    #expect(zelda["iconURL"] as? String == "https://media.retroachievements.org/Images/060249.png")
    #expect(zelda["boxArtURL"] as? String == "https://media.retroachievements.org/Images/box.png")
    #expect(zelda["lastPlayed"] as? Int == Int(RADate.formatter.date(from: played)!.timeIntervalSince1970))
    #expect(zelda["unlocked"] as? Int == 4 && zelda["total"] as? Int == 12 && zelda["minutes"] as? Int == 3)

    let ct = try #require(rows.first { $0["gameId"] as? Int == 101 })
    #expect(ct["boxArtURL"] == nil)
    #expect(ct["lastPlayed"] as? Int == 0 && ct["total"] as? Int == 50 && ct["minutes"] as? Int == 0)
    #expect(ct["consoleName"] as? String == Consoles.byID(3)?.name)

    let hack = try #require(rows.first { $0["gameId"] as? Int == 102 })
    #expect(hack["title"] as? String == "~Hack~ Kaizo" && hack["iconURL"] as? String == "" && hack["boxArtURL"] == nil)

    #expect(!rows.contains { [1446, 200, 301].contains($0["gameId"] as? Int ?? -1) })
}

@Test func libraryReadsEveryPageAndFailsOnBadPage() async throws {
    let full = try recentJSON((0..<50).map { ["GameID": $0 + 1, "ConsoleID": 7, "Title": "G\($0)"] })
    let pages = Recorder()
    let manyTransport = FakeTransport { url in
        pages.add(url.query ?? "")
        let offset = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "o" }?.value.flatMap(Int.init) ?? 0
        let first = min(offset, 2_450)  // past 2,500 games it repeats the last page
        let batch = try! recentJSON((0..<50).map { ["GameID": first + $0 + 1, "ConsoleID": 7, "Title": "G\(first + $0)"] })
        return (batch, 200)
    }
    let handler = BridgeHandler(services: { Services(credentials: creds, dataDirectory: tempDir(), transport: manyTransport) },
                                actions: BridgeActions(), push: { _ in })
    let rows = try jsonArray(try await handler.handle(method: "library", params: Data(#"{"shortcuts":[]}"#.utf8)))
    #expect(pages.items.count == 51)
    #expect(rows.count == 2_500)

    let failingTransport = FakeTransport { url in
        (url.query?.contains("o=50") == true ? (Data(), 500) : (full, 200))
    }
    let failHandler = BridgeHandler(services: { Services(credentials: creds, dataDirectory: tempDir(), transport: failingTransport) },
                                    actions: BridgeActions(), push: { _ in })
    await #expect(throws: (any Error).self) {
        try await failHandler.handle(method: "library", params: Data(#"{"shortcuts":[]}"#.utf8))
    }

    let signedOut = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in })
    #expect(try jsonArray(try await signedOut.handle(method: "library", params: Data(#"{"shortcuts":[]}"#.utf8))).isEmpty)
}

@Test func installedGameIsTheBaseGameAndSurvivesARefusedGameList() async throws {
    let rom = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).nes").path
    try Data("rom".utf8).write(to: URL(fileURLWithPath: rom))
    let shortcut = ShortcutInfo(appid: 1, name: "x", exe: "/A/RetroArch.app/Contents/MacOS/RetroArch", launchOptions: "-L /c/mesen_libretro.dylib \"\(rom)\"")
    let data = tempDir(), cache = DiskCache(directory: data.appendingPathComponent("cache"))
    cache.put("gamelist-7", [RAGameListEntry(id: 1, title: "SMB", consoleId: 7, consoleName: "NES", imageIcon: "", numAchievements: 1, hashes: []),
                             RAGameListEntry(id: 2, title: "SMB [Subset - Bonus]", consoleId: 7, consoleName: "NES", imageIcon: "", numAchievements: 1, hashes: [])])
    let matcher = Services(credentials: creds, dataDirectory: data, transport: FakeTransport { _ in (Data(), 500) }).matcher
    _ = try await matcher.choose(shortcut, gameId: 2, consoleId: 7)  // picked by hand
    #expect(await matcher.installedGame(shortcut) == 1)
    try FileManager.default.removeItem(at: data.appendingPathComponent("cache"))
    let offline = Services(credentials: creds, dataDirectory: data, transport: FakeTransport { _ in (Data(), 500) }).matcher
    #expect(await offline.installedGame(shortcut) == 2)
}

@Test func getPanelWithKnownGameSkipsResolve() async throws {
    let data = tempDir()
    let cache = DiskCache(directory: data.appendingPathComponent("cache"))
    cache.put("progress-1446", progress([ach(1, order: 1)]))
    var fresh = progress([ach(1, order: 1), ach(2, order: 2)])
    fresh.id = 1446
    let freshJSON = try RADate.encoder.encode(fresh)
    let pushed = Recorder()
    let transport = FakeTransport { url in
        url.path.hasSuffix("UserProgress.php") ? (freshJSON, 200) : (Data(), 500)
    }
    let services = Services(credentials: creds, dataDirectory: data, transport: transport)
    let handler = BridgeHandler(services: { services }, actions: BridgeActions(), push: { pushed.add($0) })
    let ghost = ShortcutInfo(appid: 99, name: "SMB", exe: "", launchOptions: "", gameId: 1446, consoleId: 7)
    let params = try JSONEncoder().encode(["shortcut": ghost])
    let payload = try JSONDecoder().decode(PanelPayload.self, from: try await handler.handle(method: "getPanel", params: params))
    #expect(payload.state == "matched" && payload.game?.id == 1446 && payload.notice == nil && payload.achievements.count == 1)

    for _ in 0..<50 where pushed.items.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    #expect(pushed.items.first?.contains(#""appid":99"#) == true)
    #expect(pushed.items.first?.contains(#""id":2"#) == true)

    let refreshed = try JSONDecoder().decode(PanelPayload.self, from: try await handler.handle(method: "refreshPanel", params: params))
    #expect(refreshed.achievements.count == 2 && refreshed.updatedText == nil)
}

@Test func romCandidatesFilterSortAndMarkExistingWithoutHashing() async throws {
    let root = tempDir()
    let folderFile = tempDir().appendingPathComponent("rom-folder.txt")
    try JSONEncoder().encode([root.path]).write(to: folderFile)

    touch(root, "snes/Chrono Trigger (USA).sfc")
    touch(root, "snes/Alpha Unrelated.sfc")
    touch(root, "snes/Beta Unrelated.sfc")
    touch(root, "misc/Chrono Trigger (Japan).sfc")  // no console folder, likely -> included
    touch(root, "misc/Unrelated.sfc")               // no console folder, unlikely -> excluded
    touch(root, "nes/Chrono Trigger.nes")           // wrong console folder -> excluded

    let linkDir = tempDir()
    let realPath = root.appendingPathComponent("snes/Chrono Trigger (USA).sfc").resolvingSymlinksInPath().path
    let symlink = linkDir.appendingPathComponent("ct-link.sfc")
    try FileManager.default.createSymbolicLink(atPath: symlink.path, withDestinationPath: realPath)

    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in },
                                installed: { installed(cores: ["snes9x"]) }, hasher: TrapHasher(), folderFile: folderFile)
    let params = #"{"gameId":1,"consoleId":3,"title":"Chrono Trigger","shortcuts":[{"exe":"/A/RetroArch","launchOptions":"\"\#(symlink.path)\""}]}"#
    let res = try jsonObject(try await handler.handle(method: "romCandidates", params: Data(params.utf8)))
    #expect(res["consoleName"] as? String == Consoles.byID(3)?.name)
    #expect((res["folders"] as? [[String: Any]])?.count == 1)

    let items = try #require(res["items"] as? [[String: Any]])
    #expect(items.map { $0["name"] as? String } == ["Chrono Trigger (Japan).sfc", "Chrono Trigger (USA).sfc", "Alpha Unrelated.sfc", "Beta Unrelated.sfc"])
    #expect(items.map { $0["likely"] as? Bool } == [true, true, false, false])
    #expect(items.map { $0["inSteam"] as? Bool } == [false, true, false, false])
    #expect(items[1]["folder"] as? String == root.appendingPathComponent("snes").resolvingSymlinksInPath().path)
}

@Test func checkRomCoversEveryStatusAndEmulatorCase() async throws {
    let data = tempDir()
    let cache = DiskCache(directory: data.appendingPathComponent("cache"))
    let base = RAGameListEntry(id: 1, title: "Super Mario Bros.", consoleId: 7, consoleName: "NES", imageIcon: "/1.png", numAchievements: 10, hashes: ["basehash"])
    let subset = RAGameListEntry(id: 2, title: "Super Mario Bros. [Subset - Bonus]", consoleId: 7, consoleName: "NES", imageIcon: "/2.png", numAchievements: 5, hashes: ["subsethash"])
    let otherBase = RAGameListEntry(id: 3, title: "Legend of Zelda, The", consoleId: 7, consoleName: "NES", imageIcon: "/3.png", numAchievements: 10, hashes: ["otherhash"])
    let otherSubset = RAGameListEntry(id: 4, title: "Legend of Zelda, The [Subset - Low%]", consoleId: 7, consoleName: "NES", imageIcon: "/4.png", numAchievements: 3, hashes: ["othersubsethash"])
    cache.put("gamelist-7", [base, subset, otherBase, otherSubset])
    let services = Services(credentials: creds, dataDirectory: data, transport: FakeTransport { _ in (Data(), 500) })

    func check(hash: HashResult, consoleId: Int = 7, title: String = "Super Mario Bros.", emulator: String? = nil, inst: Installed = installed(cores: ["mesen"]), shortcuts: [ShortcutInfo] = []) async throws -> [String: Any] {
        let handler = BridgeHandler(services: { services }, actions: BridgeActions(), push: { _ in },
                                    installed: { inst }, hasher: FixedHasher(result: hash))
        var body: [String: Any] = ["gameId": 1, "consoleId": consoleId, "title": title, "path": "/r/nes/game.nes",
                                   "shortcuts": shortcuts.map { ["appid": $0.appid, "name": $0.name, "exe": $0.exe, "launchOptions": $0.launchOptions] }]
        if let emulator { body["emulator"] = emulator }
        return try jsonObject(try await handler.handle(method: "checkRom", params: JSONSerialization.data(withJSONObject: body)))
    }

    let ok = try await check(hash: .hash("basehash"))
    #expect(ok["status"] as? String == "match" && ok["message"] == nil && ok["emulator"] as? String == "retroarch")
    #expect((ok["shortcut"] as? [String: Any])?["name"] as? String == "Super Mario Bros.")

    let sub = try await check(hash: .hash("subsethash"))
    #expect(sub["status"] as? String == "match" && sub["message"] == nil)

    let wrong = try await check(hash: .hash("otherhash"))
    #expect(wrong["status"] as? String == "wrongGame")
    #expect(wrong["message"] as? String == "This ROM is The Legend of Zelda, not Super Mario Bros.")

    let wrongSub = try await check(hash: .hash("othersubsethash"))
    #expect(wrongSub["status"] as? String == "wrongGame")
    #expect(wrongSub["message"] as? String == "This ROM is The Legend of Zelda, not Super Mario Bros.")

    let zelda = ShortcutInfo(appid: 9, name: "Zelda", exe: "/A/RetroArch", launchOptions: #""/r/nes/game.nes""#)
    #expect(wrong["existing"] == nil)
    let taken = try await check(hash: .hash("otherhash"), shortcuts: [zelda])
    #expect((taken["existing"] as? [String: Any])?["appid"] as? Int == 9)

    let unrecognized = try await check(hash: .hash("nope"))
    #expect(unrecognized["status"] as? String == "unrecognized")
    #expect(unrecognized["message"] as? String == "RetroAchievements doesn't recognize this ROM version, so it won't unlock achievements.")
    #expect(unrecognized["shortcut"] != nil)

    let unchecked = try await check(hash: .unsupportedFormat)
    #expect(unchecked["status"] as? String == "unchecked")
    #expect(unchecked["message"] as? String == "Couldn't check this ROM version. It may still unlock achievements.")
    #expect(unchecked["shortcut"] != nil)

    let missing = try await check(hash: .unreadable(.missing))
    #expect(missing["status"] as? String == "missing" && missing["message"] as? String == "Can't find this file." && missing["shortcut"] == nil)

    let blocked = try await check(hash: .unreadable(.blocked))
    #expect(blocked["status"] as? String == "blocked" && blocked["message"] as? String == PanelBuilder.notice(.blocked, emulatorName: "") && blocked["shortcut"] == nil)

    // Wii with both Dolphin and RetroArch: override switches to RetroArch.
    let wiiInst = Installed(emulators: [.dolphin: Launcher(exe: "/A/Dolphin"), .retroarch: Launcher(exe: "/A/RetroArch")],
                            coresDirectories: installed(cores: ["dolphin"]).coresDirectories)
    cache.put("gamelist-19", [RAGameListEntry(id: 1, title: "Galaxy", consoleId: 19, consoleName: "Wii", imageIcon: "/g.png", numAchievements: 1, hashes: ["wii"])])
    let overridden = try await check(hash: .hash("wii"), consoleId: 19, title: "Galaxy", emulator: "retroarch", inst: wiiInst)
    #expect(overridden["emulator"] as? String == "retroarch")
    #expect((overridden["emulatorChoices"] as? [[String: Any]])?.map { $0["id"] as? String } == ["dolphin", "retroarch"])

    let noEmu = try await check(hash: .hash("basehash"), inst: Installed(emulators: [:], coresDirectories: []))
    #expect(noEmu["status"] as? String == "match" && noEmu["emulator"] == nil && noEmu["shortcut"] == nil)
    #expect((noEmu["problem"] as? String)?.hasPrefix("Install RetroArch") == true)

    let signedOut = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, hasher: FixedHasher(result: .hash("basehash")))
    await #expect(throws: (any Error).self) {
        try await signedOut.handle(method: "checkRom", params: Data(#"{"gameId":1,"consoleId":7,"title":"SMB","path":"/r/a.nes","shortcuts":[]}"#.utf8))
    }
}

@Test func chooseRomFileUsesBridgeAction() async throws {
    let picked = BridgeHandler(services: { nil }, actions: BridgeActions(chooseFile: { "/r/snes/a.sfc" }), push: { _ in })
    #expect(try jsonObject(try await picked.handle(method: "chooseRomFile", params: Data("{}".utf8)))["path"] as? String == "/r/snes/a.sfc")
    let cancelled = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in })
    #expect(try jsonObject(try await cancelled.handle(method: "chooseRomFile", params: Data("{}".utf8)))["path"] == nil)
}

@Test func artworkURLsFetchOnceCacheEmptyAndSkipErrors() async throws {
    let dir = tempDir()
    let folderFile = dir.appendingPathComponent("rom-folder.txt")
    let cache = DiskCache(directory: dir.appendingPathComponent("cache"))
    let fake = sgdbTransport()
    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, folderFile: folderFile,
                                artwork: SteamGridDB(key: "SECRET", transport: fake))

    let first = try jsonObject(try await handler.handle(method: "artworkURLs", params: Data(#"{"gameId":77,"title":"Chrono Trigger"}"#.utf8)))
    #expect(first["grid"] as? String == "\(sgdbCDN)/grid.png")
    #expect(first["wide"] as? String == "\(sgdbCDN)/wide.jpg")
    #expect(first["hero"] as? String == "\(sgdbCDN)/hero.png")
    #expect(first["logo"] as? String == "\(sgdbCDN)/logo.png")
    #expect(!fake.urls.contains { $0.host == "cdn2.steamgriddb.com" })
    #expect(!fake.urls.contains { $0.path.contains("/icons/") })

    let count = fake.urls.count
    _ = try await handler.handle(method: "artworkURLs", params: Data(#"{"gameId":77,"title":"Chrono Trigger"}"#.utf8))
    #expect(fake.urls.count == count)  // served from 30-day cache

    // Expired entry triggers a fresh fetch.
    cache.put("artwork-77", ArtworkURLs(grid: "\(sgdbCDN)/old.png"), savedAt: Date().addingTimeInterval(-31 * 86_400))
    let refreshed = try jsonObject(try await handler.handle(method: "artworkURLs", params: Data(#"{"gameId":77,"title":"Chrono Trigger"}"#.utf8)))
    #expect(refreshed["grid"] as? String == "\(sgdbCDN)/grid.png")

    // Empty result (no convincing match) is cached too.
    let miss = sgdbTransport(override: ["/search/": sgdbReply("")])
    let missHandler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, folderFile: folderFile,
                                    artwork: SteamGridDB(key: "SECRET", transport: miss))
    #expect(try jsonObject(try await missHandler.handle(method: "artworkURLs", params: Data(#"{"gameId":88,"title":"Nothing"}"#.utf8))).isEmpty)
    let missCalls = miss.urls.count
    #expect(try jsonObject(try await missHandler.handle(method: "artworkURLs", params: Data(#"{"gameId":88,"title":"Nothing"}"#.utf8))).isEmpty)
    #expect(miss.urls.count == missCalls)

    // Errors throw and are not cached.
    let err = sgdbTransport(override: ["/heroes/": (Data(), 429)])
    let errHandler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, folderFile: folderFile,
                                   artwork: SteamGridDB(key: "SECRET", transport: err, sleep: { _ in }))
    await #expect(throws: RAError.http(429)) {
        try await errHandler.handle(method: "artworkURLs", params: Data(#"{"gameId":99,"title":"Chrono Trigger"}"#.utf8))
    }
    #expect(cache.get("artwork-99", as: ArtworkURLs.self) == nil)

    // No folderFile means no caching.
    let uncached = sgdbTransport()
    let noCacheHandler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, folderFile: nil,
                                       artwork: SteamGridDB(key: "SECRET", transport: uncached))
    _ = try await noCacheHandler.handle(method: "artworkURLs", params: Data(#"{"gameId":55,"title":"Chrono Trigger"}"#.utf8))
    let firstCount = uncached.urls.count
    _ = try await noCacheHandler.handle(method: "artworkURLs", params: Data(#"{"gameId":55,"title":"Chrono Trigger"}"#.utf8))
    #expect(uncached.urls.count == firstCount * 2)
}

/// Steam freezes for a moment each time it unpacks a huge logo, and nothing can shrink one that comes straight from the web.
@Test func hugeLogosOfGamesNotInstalledUseTheirThumbnail() async throws {
    for (width, height, name) in [(6406, 5101, "small"), (4139, 2112, "logo")] {
        let logo = sgdbReply(#"{"url":"\#(sgdbCDN)/logo.png","thumb":"\#(sgdbCDN)/small.png","width":\#(width),"height":\#(height)}"#)
        let artwork = SteamGridDB(key: "SECRET", transport: sgdbTransport(override: ["/logos/": logo]))
        #expect(try await artwork.artURLs(title: "Chrono Trigger").logo == "\(sgdbCDN)/\(name).png")
    }
}

private func libraryIds(played: [[String: Any]], shortcuts: [ShortcutInfo]) async throws -> Set<Int> {
    let page = try recentJSON(played)
    let transport = FakeTransport { url in url.path.hasSuffix("RecentlyPlayedGames.php") ? (page, 200) : (Data("[]".utf8), 200) }
    let services = Services(credentials: creds, dataDirectory: tempDir(), transport: transport)
    let handler = BridgeHandler(services: { services }, actions: BridgeActions(), push: { _ in })
    let rows = try jsonArray(try await handler.handle(method: "library", params: try JSONEncoder().encode(["shortcuts": shortcuts])))
    return Set(rows.compactMap { $0["gameId"] as? Int })
}

// A game that's already a shortcut isn't listed again, even when its ROM version isn't on RA or its launcher can't be read.
@Test func libraryLeavesOutGamesAlreadyInSteamByName() async throws {
    let played: [[String: Any]] = [
        ["GameID": 1, "ConsoleID": 1, "Title": "Sonic the Hedgehog"],
        ["GameID": 2, "ConsoleID": 15, "Title": "Sonic the Hedgehog"],
        ["GameID": 3, "ConsoleID": 1, "Title": "~Prototype~ Sonic the Hedgehog"],
        ["GameID": 4, "ConsoleID": 12, "Title": "Tomb Raider | Lara Croft"],
        ["GameID": 5, "ConsoleID": 3, "Title": "Legend of Zelda, The: A Link to the Past"],
        ["GameID": 6, "ConsoleID": 3, "Title": "~Hack~ Kaizo"],
    ]
    // Played last, a subset has the game's name but isn't what a shortcut stands for.
    let subset: [String: Any] = ["GameID": 9, "ConsoleID": 1, "Title": "Sonic the Hedgehog [Subset - Bonus]"]
    #expect(try await libraryIds(played: [subset] + played, shortcuts: [ShortcutInfo(appid: 1, name: "Sonic the Hedgehog", exe: "", launchOptions: "")]) == [2, 3, 4, 5, 6])
    let all: Set = [1, 2, 3, 4, 5, 6]
    func left(_ name: String, _ exe: String, _ options: String = "") async throws -> Set<Int> {
        all.subtracting(try await libraryIds(played: played, shortcuts: [ShortcutInfo(appid: 1, name: name, exe: exe, launchOptions: options)]))
    }
    #expect(try await left("Sonic The Hedgehog", "\"/usr/bin/retroarch\"", #"-L "/c/genesis_plus_gx_libretro.so" "/r/megadrive/sonic-edited.md""#) == [1])
    #expect(try await left("Lara Croft", "\"/opt/frontend\"", #"--system psx "/r/psx/tr.chd""#) == [4])  // a launcher the app can't read
    #expect(try await left("The Legend of Zelda - A Link to the Past (USA)", #""/home/deck/play.sh""#, #""/games/zelda.sfc""#) == [5])
    #expect(try await left("Kaizo", #""/home/deck/play.sh""#, #""/games/snes/kaizo.zip""#) == [6])
    #expect(try await left("Sonic the Hedgehog", #""/home/deck/play.sh""#, #""/games/sonic.zip""#) == [1])  // no console to tell: only the latest one
    #expect(try await left("Sonic the Hedgehog", "") == [1])  // Steam hasn't said yet what it starts
    // One shortcut is one game: a core for several consoles doesn't take the others with it.
    #expect(try await left("Sonic the Hedgehog", "\"/usr/bin/retroarch\"", #"-L "/c/genesis_plus_gx_libretro.so" "/games/sonic-edited.bin""#) == [1])
    // EmuDeck: ROMs in quotes inside quotes, and PowerShell on Windows.
    #expect(try await left("Kaizo", #""/home/deck/tools/launchers/snes9x.sh""#, #""'/games/kaizo.sfc'""#) == [6])
    #expect(try await left("Kaizo", "\"C:/Windows/System32/cmd.exe\"", #"/k start /min powershell -Command "& {C:/tools/launchers/melonds.ps1 'D:/ROMs/kaizo.nds'}""#) == [6])
    // The same name on a PC game, or on another console's ROM, isn't the RetroAchievements game.
    #expect(try await left("Tomb Raider", #""C:/Games/PlayStation/Tomb Raider/TombRaider.exe""#) == [])
    #expect(try await left("Tomb Raider", #""C:/Games/Tomb Raider/TombRaider.exe""#) == [])
    #expect(try await left("Tomb Raider", "\"/usr/bin/pcsx2-qt\"", #"-batch -- "/r/ps2/x.iso""#) == [])
}
