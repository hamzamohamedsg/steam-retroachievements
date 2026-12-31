import Foundation
import Testing
@testable import RACore

private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
private func entries(_ names: [String]) -> [RecompPictures.Entry] {
    names.enumerated().map { .init(id: $0.offset + 1, title: $0.element, description: "") }
}

@Test func forzaHorizon2sPicturesAreFoundByItsAchievementsNames() {
    let found = XboxPictures.shared.urls(entries(["WELCOME to Horizon Europe", "First of Many", "The Train’s in Vain", "Welcome to Sisteron", "Made up"]),
                                         titles: ["Forza Horizon 2"])
    #expect(found[1]?.absoluteString == "https://image-ssl.xboxlive.com/global/t.4d530aa4/ach/0/a7")
    #expect(found[2]?.absoluteString.hasSuffix("/a8") == true)
    #expect(found[3]?.absoluteString.hasSuffix("/ac") == true)
    #expect(found[4]?.absoluteString.hasSuffix("/b1") == true)
    #expect(found[5] == nil)
    // Another game's, too few of them, and a name used twice.
    #expect(XboxPictures.shared.urls(entries(["First of Many", "Nothing", "Of", "This", "Game"]), titles: ["Forza Horizon 2"]).isEmpty)
    #expect(XboxPictures.shared.urls(entries(["First of Many", "Sellout"]), titles: ["Forza Horizon 2"]).isEmpty)
    #expect(XboxPictures.shared.urls(entries(["Sellout", "Sellout", "User", "Addict", "Skilful"]), titles: []).keys.sorted() == [3, 4, 5])
}

@Test func xboxPictureListIsRejectedWhenCutShort() {
    let whole = Data(base64Encoded: XboxPictures.data, options: .ignoreUnknownCharacters)!
    for size in [0, 5, 9, 13, 40] { #expect(XboxPictures(whole.prefix(size)).urls(entries(["Sellout", "User", "Addict"]), titles: []).isEmpty) }
}

private final class Pushes: @unchecked Sendable {
    private let lock = NSLock()
    private var all = [String]()
    func add(_ s: String) { lock.withLock { all.append(s) } }
    var list: [String] { lock.withLock { all } }
}

@Test func aRecompGamesPageGetsItsRealPicturesOnceTheyAreFound() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = home.appendingPathComponent("Apps/data"), exe = home.appendingPathComponent("Apps/recomplauncher").path
    func write(_ object: Any, _ path: String) throws {
        let url = data.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -5)], ofItemAtPath: url.path)
    }
    let install = home.appendingPathComponent("Games/fh2")
    try FileManager.default.createDirectory(at: install, withIntermediateDirectories: true)
    try write(["installed": ["fh2": ["id": "fh2", "name": "Forza Horizon 2", "path": install.path]]], "library.json")
    try Data().write(to: home.appendingPathComponent("Apps/portable.txt"))
    try write(["profile": "p"], "achievements/store.json")
    let names = ["First of Many", "Sellout", "User", "Addict"]
    let list = names.enumerated().map { ["id": $0.offset + 1, "title": $0.element, "description": "d", "points": 5, "bonus": $0.offset == 3] as [String: Any] }
    try write(["source": "custom", "console": "x360", "achievements": list], "achievements/lists/fh2.json")

    let transport = FakeTransport { url in url.host == "image-ssl.xboxlive.com" ? (png, 200) : (Data(), 404) }
    let pushes = Pushes()
    let bridge = BridgeHandler(services: { nil }, actions: .init(), push: { pushes.add($0) },
                               folderFile: home.appendingPathComponent("sra/rom-folder.txt"), home: home.path, environment: [:], rpcs3: transport)
    let params = try JSONSerialization.data(withJSONObject: ["artwork": false, "shortcut": ["appid": 7, "exe": exe, "launchOptions": "--play fh2", "name": "Forza Horizon 2"]])

    let first = try JSONDecoder().decode(PanelPayload.self, from: await bridge.handle(method: "getPanel", params: params))
    try #require(first.state == "matched")
    #expect(first.achievements.allSatisfy { $0.badgeURL.isEmpty })
    for _ in 0..<200 where pushes.list.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
    let picture = "data:image/png;base64," + png.base64EncodedString()
    let pushed = try #require(pushes.list.first)
    #expect(pushed.hasPrefix("window.__sra.update({\"appid\":7,"))
    #expect(pushed.components(separatedBy: png.base64EncodedString()).count == 5)

    // From then on they come at once, and nobody is asked again.
    let asked = transport.urls.count
    let next = try JSONDecoder().decode(PanelPayload.self, from: await bridge.handle(method: "getPanel", params: params))
    #expect(next.achievements.map(\.badgeURL) == [picture, picture, picture])
    #expect(next.subsets.first?.achievements.map(\.badgeURL) == [picture])
    #expect(transport.urls.count == asked)
}
