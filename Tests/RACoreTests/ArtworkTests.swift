import Foundation
import Testing
@testable import RACore

private let secret = "SECRETKEY123"
private let cdn = "https://cdn2.steamgriddb.com"

private func reply(_ items: String) -> (Data, Int) { (Data(#"{"success":true,"data":[\#(items)]}"#.utf8), 200) }

private func imageBytes(_ name: String) -> Data {
    let header: [UInt8] = name.hasSuffix(".jpg") ? [0xFF, 0xD8, 0xFF] : [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    return Data(header) + Data(name.utf8)
}

/// SteamGridDB as it answers for a game that has every kind of art. `override` replaces the reply to URLs containing its key.
private func gridDB(override: [String: (Data, Int)] = [:]) -> FakeTransport {
    FakeTransport { url in
        let s = url.absoluteString
        if let hit = override.first(where: { s.contains($0.key) }) { return hit.value }
        if s.contains("/search/autocomplete/") { return reply(#"{"id":77,"name":"Chrono Trigger","types":[],"verified":true}"#) }
        if s.contains("/grids/game/77"), s.contains("600x900") { return reply(#"{"id":1,"url":"\#(cdn)/p.png","mime":"image/png","nsfw":false}"#) }
        if s.contains("/grids/game/77") { return reply(#"{"id":2,"url":"\#(cdn)/banner.jpg","mime":"image/jpeg","nsfw":false}"#) }
        if s.contains("/heroes/game/77") { return reply(#"{"id":3,"url":"\#(cdn)/hero.png","mime":"image/png","nsfw":false}"#) }
        if s.contains("/logos/game/77") { return reply(#"{"id":4,"url":"\#(cdn)/logo.png","mime":"image/png","nsfw":false}"#) }
        if s.contains("/icons/game/77") { return reply(#"{"id":5,"url":"\#(cdn)/icon.png","mime":"image/png","nsfw":false}"#) }
        if s.hasPrefix(cdn) { return (imageBytes(url.lastPathComponent), 200) }
        return (Data(), 404)
    }
}

@Test func artworkLandsInSteamsAssetSlots() async throws {
    let art = try await SteamGridDB(key: secret, transport: gridDB()).art(title: "Chrono Trigger")
    // Steam's slots: 0 portrait, 3 banner, 1 hero, 2 logo. The fixture puts its name after the image signature.
    #expect(art.images == [
        ArtworkImage(assetType: 0, ext: "png", data: imageBytes("p.png").base64EncodedString()),
        ArtworkImage(assetType: 3, ext: "jpg", data: imageBytes("banner.jpg").base64EncodedString()),
        ArtworkImage(assetType: 1, ext: "png", data: imageBytes("hero.png").base64EncodedString()),
        ArtworkImage(assetType: 2, ext: "png", data: imageBytes("logo.png").base64EncodedString()),
    ])
    #expect(art.icon == imageBytes("icon.png"))
}

@Test func keyGoesOnlyToTheAPIAndNeverInAURL() async throws {
    let fake = gridDB()
    _ = try await SteamGridDB(key: secret, transport: fake).art(title: "Chrono Trigger")
    #expect(fake.urls.count == 11)
    for url in fake.urls {
        #expect(!url.absoluteString.contains(secret))
        let auth = fake.headers[url]?["Authorization"]
        #expect(auth == (url.host == "www.steamgriddb.com" ? "Bearer \(secret)" : nil), "\(url)")
    }
}

@Test func titleIsEscapedInTheSearchPath() async throws {
    let fake = gridDB()
    _ = try await SteamGridDB(key: secret, transport: fake).art(title: "Fate/Stay + Night? #1")
    #expect(fake.urls[0].absoluteString.hasSuffix("/search/autocomplete/Fate%2FStay%20%2B%20Night%3F%20%231"))
}

@Test func noKeyMeansNoRequests() async throws {
    let fake = gridDB()
    let db = SteamGridDB(key: "", transport: fake)
    await #expect(throws: SteamGridDBError.noKey) { try await db.art(title: "Chrono Trigger") }
    await #expect(throws: SteamGridDBError.noKey) { try await db.art(gameId: 77) }
    await #expect(throws: SteamGridDBError.noKey) { try await db.search("Chrono Trigger") }
    // The page has to hear why.
    let reply = await BridgeRouter(handler: artBridge(fake, key: "")).respond(to: #"{"id":1,"method":"artworkMatch","params":{"title":"x"}}"#)
    #expect(reply?.contains("noKey") == true)
    #expect(fake.urls.isEmpty)
}

@Test func imagesOffSteamGridDBAreNotDownloaded() async throws {
    let lookalike = reply(#"{"id":1,"url":"https://steamgriddb.com.evil.example/p.png","mime":"image/png"}"#)
    let plain = reply(#"{"id":1,"url":"http://cdn2.steamgriddb.com/p.png","mime":"image/png"}"#)
    for bad in [lookalike, plain] {
        let fake = gridDB(override: ["600x900": bad])
        let art = try await SteamGridDB(key: secret, transport: fake).art(title: "Chrono Trigger")
        #expect(!art.images.contains { $0.assetType == 0 })
        #expect(!fake.urls.contains { $0.lastPathComponent == "p.png" })
    }
}

@Test func takedownPlaceholdersAreSkippedForTheNextImage() async throws {
    // SteamGridDB marks images removed by a DMCA notice with a URL ending in "?".
    let list = reply(#"{"id":1,"url":"\#(cdn)/gone.png?","mime":"image/png"},{"id":2,"url":"\#(cdn)/p.png","mime":"image/png"}"#)
    let art = try await SteamGridDB(key: secret, transport: gridDB(override: ["600x900": list])).art(title: "Chrono Trigger")
    #expect(art.images.first == ArtworkImage(assetType: 0, ext: "png", data: imageBytes("p.png").base64EncodedString()))
}

@Test func gameNotFoundMeansNoArt() async throws {
    for answer in [(Data(), 404), reply("")] {
        let art = try await SteamGridDB(key: secret, transport: gridDB(override: ["/search/": answer])).art(title: "Chrono Trigger")
        #expect(art.images.isEmpty && art.icon == nil)
    }
}

@Test func missingKindIsLeftOutButTheRestStillCome() async throws {
    let art = try await SteamGridDB(key: secret, transport: gridDB(override: ["/heroes/": (Data(), 404), "\(cdn)/logo.png": (Data(), 500)])).art(title: "Chrono Trigger")
    #expect(art.images.map(\.assetType) == [0, 3])
    #expect(art.icon != nil)
}

@Test func oversizedImageIsDropped() async throws {
    let huge = (Data(count: SteamGridDB.maxImageBytes + 1), 200)
    let art = try await SteamGridDB(key: secret, transport: gridDB(override: ["\(cdn)/p.png": huge])).art(title: "Chrono Trigger")
    #expect(!art.images.contains { $0.assetType == 0 })
}

@Test func rateLimitStopsTheFetch() async {
    await #expect(throws: RAError.http(429)) {
        try await SteamGridDB(key: secret, transport: gridDB(override: ["/search/": (Data(), 429)]), sleep: { _ in }).art(title: "Chrono Trigger")
    }
    await #expect(throws: RAError.http(429)) {
        try await SteamGridDB(key: secret, transport: gridDB(override: ["/heroes/": (Data(), 429)]), sleep: { _ in }).art(title: "Chrono Trigger")
    }
}

@Test func networkFailureNeverCarriesTheKey() async {
    await #expect(throws: RAError.network) { try await SteamGridDB(key: secret, transport: ThrowingTransport()).art(title: "Chrono Trigger") }
}

@Test func bridgeSavesTheIconAndNeverSendsTheKeyToSteam() async throws {
    let dir = tempDir()
    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in },
                                folderFile: dir.appendingPathComponent("folder.txt"), artwork: SteamGridDB(key: secret, transport: gridDB()))
    let out = try await handler.handle(method: "autoArtwork", params: Data(#"{"title":"Chrono Trigger","appid":123}"#.utf8))
    #expect(!String(decoding: out, as: UTF8.self).contains(secret))
    let json = try #require(JSONSerialization.jsonObject(with: out) as? [String: Any])
    #expect((json["images"] as? [Any])?.count == 4)
    let path = try #require(json["iconPath"] as? String)
    #expect(URL(fileURLWithPath: path).lastPathComponent == "123.png")
    #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == imageBytes("icon.png"))
}

@Test func unmaskRestoresTheBuildTimeKey() {
    // "ab" with each byte XORed with 0x5A, as scripts/embed-sgdb-key.sh writes it.
    #expect(SteamGridDBKey.unmask([59, 56]) == "ab")
    #expect(SteamGridDBKey.unmask([]) == "")
}

@Test func titlesAreCleanedForSearch() {
    let cases = [
        ("Legend of Zelda, The - A Link to the Past (USA) (Rev 1)", "The Legend of Zelda - A Link to the Past"),
        ("Super Mario World (USA).zip", "Super Mario World"),
        ("Pokemon - Red Version", "Pokemon - Red Version"),
        ("~Hack~ Something", "Something"),
        ("Final Fantasy VII (Disc 1)", "Final Fantasy VII"),
        ("Final Fantasy VII (USA) (Disc 2) [!]", "Final Fantasy VII"),
        ("Pilotwings 64 Rev A", "Pilotwings 64"),
        ("Last of Us, The: Part II", "The Last of Us: Part II"),
        ("Disk Warrior", "Disk Warrior"),
        ("Dr. Mario", "Dr. Mario"),
        ("God of War® III", "God of War III"), ("Uncharted™: Drake's Fortune™", "Uncharted: Drake's Fortune"), ("inFAMOUS™2", "inFAMOUS 2"),
    ]
    for (raw, want) in cases { #expect(SteamGridDB.clean(raw) == want, "\(raw)") }
    #expect(SteamGridDB.searchTerms("Pokemon - Red Version") == ["Pokemon - Red Version", "Pokemon: Red Version", "Pokemon"])
    #expect(SteamGridDB.searchTerms("Chrono Trigger") == ["Chrono Trigger"])
}

@Test func scoringPrefersTheRightGame() {
    #expect(SteamGridDB.score("The Legend of Zelda: A Link to the Past", "Legend of Zelda, A Link to the Past") == 1)
    #expect(SteamGridDB.score("Pokemon Red", "Pokémon Red & Blue") > SteamGridDB.minScore)
    #expect(SteamGridDB.score("Final Fantasy VII", "Final Fantasy 7") == 1)
    #expect(SteamGridDB.score("Final Fantasy VII", "Final Fantasy VIII") < SteamGridDB.minScore)
    #expect(SteamGridDB.score("Sonic", "Mega Man X") == 0)
    #expect(SteamGridDB.score("Sonic Advance", "Sonic Advance 2", verified: true) > SteamGridDB.score("Sonic Advance", "Sonic Advance 2"))
    let games = [SteamGridDB.Game(id: 1, name: "Zelda II: The Adventure of Link", verified: true),
                 SteamGridDB.Game(id: 2, name: "The Legend of Zelda: A Link to the Past", verified: false)]
    #expect(SteamGridDB.ranked("Legend of Zelda - A Link to the Past", games).map(\.game.id) == [2, 1])
}

@Test func firstHitIsNotTrustedWhenTheSecondMatches() async throws {
    let search = reply(#"{"id":5,"name":"Chrono Cross","verified":true},{"id":77,"name":"Chrono Trigger","verified":false}"#)
    let fake = gridDB(override: ["/search/": search])
    let art = try await SteamGridDB(key: secret, transport: fake).art(title: "Chrono Trigger (USA)")
    #expect(art.images.count == 4)
    #expect(fake.urls.contains { $0.path.hasSuffix("/grids/game/77") })
}

@Test func noConvincingMatchMeansNoArt() async throws {
    let fake = gridDB(override: ["/search/": reply(#"{"id":5,"name":"Mega Man X","verified":true}"#)])
    let art = try await SteamGridDB(key: secret, transport: fake).art(title: "Chrono Trigger")
    #expect(art.images.isEmpty && art.icon == nil)
    #expect(!fake.urls.contains { $0.path.contains("/grids/") })
}

@Test func subtitleIsDroppedForASecondSearch() async throws {
    // Only the bare title finds the game.
    let fake = FakeTransport { url in
        url.absoluteString.hasSuffix("/search/autocomplete/Pokemon") ? reply(#"{"id":9,"name":"Pokemon","verified":true}"#) : reply("")
    }
    _ = try await SteamGridDB(key: secret, transport: fake).art(title: "Pokemon - Red Version")
    #expect(fake.urls.filter { $0.path.contains("/search/") }.count == 3)
    #expect(fake.urls.contains { $0.path.hasSuffix("/grids/game/9") })
}

private final class Naps: @unchecked Sendable {
    var seconds: [Double] = []
    private let lock = NSLock()
    func add(_ s: Double) { lock.withLock { seconds.append(s) } }
}

@Test func rateLimitIsRetriedWithBackoffThenSucceeds() async throws {
    let calls = Naps(), naps = Naps()
    let transport = FakeTransport { url in
        if url.path.contains("/search/") { calls.add(0); return calls.seconds.count < 3 ? (Data(), 429) : reply(#"{"id":77,"name":"Chrono Trigger"}"#) }
        return gridDB().respond(url)
    }
    let art = try await SteamGridDB(key: secret, transport: transport, sleep: { naps.add($0) }).art(title: "Chrono Trigger")
    #expect(naps.seconds == [1, 3])
    #expect(art.images.count == 4)
}

@Test func retriesStopAfterTwoAndServerErrorsCount() async {
    let naps = Naps()
    await #expect(throws: RAError.http(503)) {
        try await SteamGridDB(key: secret, transport: gridDB(override: ["/search/": (Data(), 503)]), sleep: { naps.add($0) }).art(title: "Chrono Trigger")
    }
    #expect(naps.seconds.count == 2)
    let bad = Naps()
    await #expect(throws: RAError.http(403)) {
        try await SteamGridDB(key: secret, transport: gridDB(override: ["/search/": (Data(), 403)]), sleep: { bad.add($0) }).art(title: "Chrono Trigger")
    }
    #expect(bad.seconds.isEmpty)
}

@Test func nextImageIsTriedWhenADownloadFails() async throws {
    let list = reply(#"{"id":1,"url":"\#(cdn)/a.png"},{"id":2,"url":"\#(cdn)/b.png"},{"id":3,"url":"\#(cdn)/c.png"},{"id":4,"url":"\#(cdn)/d.png"}"#)
    let fake = gridDB(override: ["600x900": list, "\(cdn)/a.png": (Data(), 404), "\(cdn)/b.png": (Data(), 500)])
    let art = try await SteamGridDB(key: secret, transport: fake).art(title: "Chrono Trigger")
    #expect(art.images.first == ArtworkImage(assetType: 0, ext: "png", data: imageBytes("c.png").base64EncodedString()))
    // Three tries at most: d.png is never asked for.
    let none = gridDB(override: ["600x900": list, "\(cdn)/a.png": (Data(), 404), "\(cdn)/b.png": (Data(), 404), "\(cdn)/c.png": (Data(), 404)])
    #expect(!(try await SteamGridDB(key: secret, transport: none).art(title: "Chrono Trigger")).images.contains { $0.assetType == 0 })
    #expect(!none.urls.contains { $0.lastPathComponent == "d.png" })
}

@Test func applyArtworkOnlyFetchesSteamGridDBImages() async throws {
    let fake = gridDB()
    let db = SteamGridDB(key: secret, transport: fake)
    for bad in ["https://evil.example/p.png", "http://cdn2.steamgriddb.com/p.png", "\(cdn)/p.gif"] {
        await #expect(throws: RAError.decoding) { try await db.fetch(kind: "grid", url: bad) }
    }
    #expect(fake.urls.isEmpty)
    let ok = try await db.fetch(kind: "hero", url: "\(cdn)/hero.png")
    #expect(ok.image == ArtworkImage(assetType: 1, ext: "png", data: imageBytes("hero.png").base64EncodedString()) && ok.icon == nil)
    let icon = try await db.fetch(kind: "icon", url: "\(cdn)/icon.png")
    #expect(icon.image == nil && icon.icon == imageBytes("icon.png"))
}

@Test func artworkSearchAndOptionsThroughTheBridge() async throws {
    let search = reply(#"{"id":5,"name":"Chrono Cross","verified":true,"release_date":946684800},{"id":77,"name":"Chrono Trigger","verified":true,"release_date":792979200}"#)
    let list = reply(#"{"id":1,"url":"\#(cdn)/a.png","thumb":"\#(cdn)/t/a.jpg","width":600,"height":900,"style":"alternate","author":{"name":"bob"}},{"id":2,"url":"https://evil.example/b.png"}"#)
    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, folderFile: tempDir().appendingPathComponent("folder.txt"),
                                artwork: SteamGridDB(key: secret, transport: gridDB(override: ["/search/": search, "600x900": list])))
    func call(_ m: String, _ p: String) async throws -> [[String: Any]] {
        try #require(JSONSerialization.jsonObject(with: try await handler.handle(method: m, params: Data(p.utf8))) as? [[String: Any]])
    }
    let hits = try await call("artworkSearch", #"{"query":"Chrono Trigger (USA)"}"#)
    #expect(hits.map { $0["id"] as? Int } == [77, 5])
    #expect(hits[0]["year"] as? Int == 1995)
    let options = try await call("artworkOptions", #"{"gameId":77,"kind":"grid"}"#)
    #expect(options.count == 1 && options[0]["thumb"] as? String == "\(cdn)/t/a.jpg" && options[0]["author"] as? String == "bob")
}

private func artBridge(_ fake: FakeTransport, key: String = secret, file: URL = tempDir().appendingPathComponent("folder.txt"), chosen: String? = nil) -> BridgeHandler {
    BridgeHandler(services: { nil }, actions: BridgeActions(chooseFile: { chosen }), push: { _ in }, folderFile: file, artwork: SteamGridDB(key: key, transport: fake))
}

private func object(_ h: BridgeHandler, _ method: String, _ params: String) async throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: try await h.handle(method: method, params: Data(params.utf8))) as? [String: Any])
}

// What a game will look like, before it's added: the game it was taken for and the first image of each kind.
@Test func matchShowsTheGameAndItsBestImages() async throws {
    let fake = gridDB(override: ["/logos/game/77": reply("")]), handler = artBridge(fake)
    let r = try await object(handler, "artworkMatch", #"{"title":"Chrono Trigger (USA)"}"#)
    #expect((r["game"] as? [String: Any])?["name"] as? String == "Chrono Trigger")
    let images = try #require(r["images"] as? [String: [String: Any]])
    #expect(Set(images.keys) == ["grid", "wide", "hero", "icon"])
    #expect(images["grid"]?["url"] as? String == "\(cdn)/p.png")
    #expect(!fake.urls.contains { $0.absoluteString.hasPrefix(cdn) })  // addresses only: the page shows small versions
    let asked = fake.urls.count
    _ = try await object(handler, "artworkMatch", #"{"title":"Chrono Trigger"}"#)
    #expect(fake.urls.count == asked)  // remembered, so opening the list again asks nothing
    // Another game picked by hand: no search.
    let picked = try await object(handler, "artworkMatch", #"{"title":"x","gameId":77}"#)
    #expect((picked["images"] as? [String: Any])?.count == 4)
    #expect(!fake.urls.contains { $0.absoluteString.contains("autocomplete/x") })
}

// "Not found" and "couldn't look" are different things to a user.
@Test func matchTellsNotFoundFromFailure() async throws {
    let none = try await object(artBridge(gridDB(override: ["/search/": reply("")])), "artworkMatch", #"{"title":"Nothing"}"#)
    #expect(none["game"] == nil && (none["images"] as? [String: Any])?.isEmpty == true)
    await #expect(throws: SteamGridDBError.noKey) { try await artBridge(gridDB(), key: "").handle(method: "artworkMatch", params: Data(#"{"title":"Chrono Trigger"}"#.utf8)) }
    let garbled = artBridge(gridDB(override: ["/search/": (Data("<html>".utf8), 200)]))
    await #expect(throws: RAError.decoding) { try await garbled.handle(method: "artworkMatch", params: Data(#"{"title":"Chrono Trigger"}"#.utf8)) }
}

@Test func autoArtworkFetchesOnlyTheKindsAsked() async throws {
    let fake = gridDB()
    let r = try await object(artBridge(fake), "autoArtwork", #"{"appid":9,"gameId":77,"kinds":["grid","icon"]}"#)
    #expect((r["images"] as? [[String: Any]])?.map { $0["assetType"] as? Int } == [0])
    #expect((r["iconPath"] as? String)?.hasSuffix("icons/9.png") == true && r["icon"] as? String == imageBytes("icon.png").base64EncodedString())
    #expect(!fake.urls.contains { $0.absoluteString.contains("/heroes/") })
}

@Test func ownImagesAreCheckedBeforeUse() async throws {
    let dir = tempDir(), png = dir.appendingPathComponent("Mine.PNG"), jpg = dir.appendingPathComponent("photo.png"), text = dir.appendingPathComponent("notes.png")
    try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1]).write(to: png)
    try Data([0xFF, 0xD8, 0xFF, 0xE0]).write(to: jpg)
    try Data("hello".utf8).write(to: text)
    func choose(_ file: String?, _ kind: String) async throws -> [String: Any] { try await object(artBridge(gridDB(), chosen: file), "chooseArtworkFile", #"{"kind":"\#(kind)"}"#) }
    let ok = try await choose(png.path, "logo")
    #expect(ok["ext"] as? String == "png" && ok["name"] as? String == "Mine.PNG" && (ok["data"] as? String)?.isEmpty == false && ok["error"] == nil)
    #expect(try await choose(jpg.path, "grid")["ext"] as? String == "jpg")  // by what's in the file, not its name
    #expect(try await choose(jpg.path, "icon")["error"] as? String != nil)  // Steam reads icons as PNG
    #expect(try await choose(text.path, "grid")["error"] as? String != nil)
    #expect(try await choose(nil, "grid").isEmpty)  // cancelled
    let big = dir.appendingPathComponent("big.png"), link = dir.appendingPathComponent("link.png")
    try (Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: SteamGridDB.maxImageBytes)).write(to: big)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: big)
    #expect((try await choose(link.path, "grid")["error"] as? String)?.contains("20 MB") == true)
    let saved = try await object(artBridge(gridDB()), "saveArtworkIcon", #"{"appid":9,"data":"\#(ok["data"] as! String)"}"#)
    #expect(try Data(contentsOf: URL(fileURLWithPath: try #require(saved["iconPath"] as? String))) == Data(contentsOf: png))
}

// "Get missing artwork" also restores icons: uninstalling deletes the files the games in Steam point to.
@Test func missingIconsAreFoundInSteamsShortcuts() async throws {
    let dir = tempDir(), file = dir.appendingPathComponent("shortcuts.vdf"), kept = dir.appendingPathComponent("kept ü.png")
    try Data("png".utf8).write(to: kept)
    let icons: [(appid: UInt32, icon: String)] = [(3_400_669_316, dir.appendingPathComponent("gone.png").path), (2, kept.path), (3, "\"\(kept.path)\""), (4, ""), (5, "retroarch")]
    var whole = Data("\0shortcuts\0".utf8)
    for (i, game) in icons.enumerated() {
        whole += Data("\0\(i)\0\u{2}appid\0".utf8)
        whole += (0..<4).map { UInt8(truncatingIfNeeded: game.appid >> ($0 * 8)) }
        whole += Data("\u{1}AppName\0Game \(i)\0\u{1}icon\0\(game.icon)\0\0tags\0\u{1}0\0RPG\0\u{8}\u{8}".utf8)
    }
    whole += [8, 8]
    try whole.write(to: file)
    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, shortcutFiles: { [dir.appendingPathComponent("none.vdf"), file] })
    let out = try await handler.handle(method: "missingIcons", params: Data(#"{"appids":[3400669316,2,3,4,5,99]}"#.utf8))
    #expect(try JSONDecoder().decode([UInt32].self, from: out) == [3_400_669_316, 4])
    for cut in 0..<whole.count { #expect(SteamShortcuts.icons(in: whole.prefix(cut)).count <= 5) }  // a file cut short doesn't crash

    // Binary VDF types 3/4/6/7 must not abort parsing subsequent shortcuts, and a folder path does not count as an icon.
    let folderIcon = dir.appendingPathComponent("not-a-file")
    try FileManager.default.createDirectory(at: folderIcon, withIntermediateDirectories: true)
    var extended = Data("\0shortcuts\0".utf8)
    extended += Data("\00\0\u{2}appid\0".utf8) + [10, 0, 0, 0]
    extended += Data("\u{7}LastPlayTime64\0".utf8) + Data(repeating: 1, count: 8)
    extended += Data("\u{3}Score\0".utf8) + Data(repeating: 0, count: 4)
    extended += Data("\u{1}icon\0\(folderIcon.path)\0\u{8}".utf8)
    extended += Data("\01\0\u{2}appid\0".utf8) + [11, 0, 0, 0]
    extended += Data("\u{1}icon\0\(kept.path)\0\u{8}\u{8}\u{8}".utf8)
    let extFile = dir.appendingPathComponent("ext.vdf")
    try extended.write(to: extFile)
    #expect(SteamShortcuts.icons(in: extended) == [10: folderIcon.path, 11: kept.path])
    #expect(SteamShortcuts.missingIcons([10, 11], files: [extFile]) == [10])
}

@Test func artworkIgnoresErrorPagesAndDetectsTheActualImageType() async throws {
    let wrong = Data("<html>temporarily unavailable</html>".utf8)
    let jpg = Data([0xff, 0xd8, 0xff, 0xe0])
    let list = reply(#"{"url":"\#(cdn)/a.png"},{"url":"\#(cdn)/b.png"}"#)
    let fake = gridDB(override: ["600x900": list, "\(cdn)/a.png": (wrong, 200), "\(cdn)/b.png": (jpg, 200), "\(cdn)/icon.png": (jpg, 200)])
    let db = SteamGridDB(key: secret, transport: fake)
    let art = try await db.art(gameId: 77, kinds: ["grid", "icon"])
    #expect(art.images == [ArtworkImage(assetType: 0, ext: "jpg", data: jpg.base64EncodedString())])
    #expect(art.icon == nil)
    await #expect(throws: (any Error).self) { try await db.fetch(kind: "hero", url: "\(cdn)/a.png") }
    #expect(SteamGridDB.imageURL("https://user@cdn2.steamgriddb.com/a.png") == nil)
    #expect(SteamGridDB.imageURL("https://cdn2.steamgriddb.com:8080/a.png") == nil)
}

@Test func failedArtworkSearchIsNotAnEmptySuccessfulMatch() async {
    let db = SteamGridDB(key: secret, transport: gridDB(override: ["/search/": (Data(#"{"success":false,"data":[]}"#.utf8), 200)]))
    await #expect(throws: RAError.decoding) { try await db.search("Game") }
    #expect(SteamGridDB.score("Grand Theft Auto", "Grand Theft Auto IV", verified: true) < SteamGridDB.minScore)
}

@Test func fillingGapsWaitsForConfirmationBeforeReplacingAnIcon() async throws {
    let dir = tempDir(), destination = dir.appendingPathComponent("icons/9.png")
    let handler = artBridge(gridDB(), file: dir.appendingPathComponent("folder.txt"))
    let original = imageBytes("mine.png")
    _ = try await object(handler, "saveArtworkIcon", #"{"appid":9,"data":"\#(original.base64EncodedString())"}"#)
    let download = try await object(handler, "autoArtwork", #"{"appid":9,"gameId":77,"kinds":["icon"],"deferIcon":true}"#)
    #expect(download["iconPath"] == nil)
    #expect(download["icon"] as? String == imageBytes("icon.png").base64EncodedString())
    #expect(try Data(contentsOf: destination) == original)
}
