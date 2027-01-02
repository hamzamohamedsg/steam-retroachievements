import Foundation
import Testing
@testable import RACore

private struct Storage {
    let root = URL(fileURLWithPath: tempDir().resolvingSymlinksInPath().path)
    let handler: BridgeHandler
    var shortcuts = [[String: Any]]()

    init() {
        handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, installed: { Installed(emulators: [:], coresDirectories: []) },
                                folderFile: root.appendingPathComponent("settings/folders.json"), home: root.path, environment: [:])
    }

    @discardableResult
    func file(_ rel: String, _ size: Int) throws -> String { try file(rel, Data(count: size)) }
    @discardableResult
    func file(_ rel: String, _ data: Data) throws -> String {
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url.path
    }
    mutating func add(_ appid: Int, _ path: String, exe: String = "/A/duckstation") {
        shortcuts.append(["appid": appid, "name": "Game \(appid)", "exe": exe, "launchOptions": "\"\(path)\""])
    }
    func call(_ method: String, _ more: [String: Any] = [:]) async throws -> Any {
        let params = try JSONSerialization.data(withJSONObject: ["shortcuts": shortcuts].merging(more) { $1 })
        return try JSONSerialization.jsonObject(with: try await handler.handle(method: method, params: params))
    }
    func sizes() async throws -> [Int: Int] {
        let rows = try await call("gameStorage", ["folders": [["index": 4, "path": root.path]]]) as? [[String: Any]] ?? []
        #expect(rows.allSatisfy { $0["folder"] as? Int == 4 })
        return Dictionary(uniqueKeysWithValues: rows.compactMap { r in (r["appid"] as? Int).flatMap { id in (r["size"] as? Int).map { (id, $0) } } })
    }
    func files(_ appid: Int) async throws -> (paths: [String], kept: String?) {
        let r = try await call("gameFiles", ["appid": appid]) as? [String: Any] ?? [:]
        return ((r["files"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }, r["kept"] as? String)
    }
    func delete(_ appid: Int, _ paths: [String]) async throws -> String? {
        (try await call("deleteGameFiles", ["appid": appid, "paths": paths, "forever": true]) as? [String: Any])?["error"] as? String
    }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
}

@Test func storageCountsEveryDiscAndTrack() async throws {
    var s = Storage()
    try s.file("psx/FF7/Disc 1.bin", 1000)
    let cue = Data("FILE \"Disc 1.bin\" BINARY\n".utf8)
    try s.file("psx/FF7/Disc 1.cue", cue)
    try s.file("psx/FF7/.discs/Disc 2.chd", 500)
    let outside = try s.file("private.txt", 9000)
    let list = Data("Disc 1.cue\n.discs/Disc 2.chd\n../../private.txt\n\(outside)\nmissing.chd\n".utf8)
    let m3u = try s.file("psx/FF7/FF7.m3u", list)
    s.add(1, m3u)
    s.add(2, try s.file("psx/One.chd", 70))
    s.add(3, s.root.appendingPathComponent("gone.chd").path)
    s.shortcuts.append(["appid": 4, "name": "Notes", "exe": "/A/Notes", "launchOptions": "\"\(outside)\""])
    #expect(try await s.sizes() == [1: 1500 + cue.count + list.count, 2: 70])
    let files = try await s.files(1)
    #expect(files.paths.last == m3u && files.paths.count == 4 && !files.paths.contains(outside) && files.kept == nil)
}

@Test func deletesOnlyWhatTheUserSaw() async throws {
    var s = Storage()
    let bin = try s.file("psx/A.bin", 10), cue = try s.file("psx/A.cue", Data("FILE \"A.bin\" BINARY\n".utf8)), save = try s.file("psx/A.srm", 5)
    s.add(1, cue)
    #expect(try await s.delete(1, [cue]) != nil)
    #expect(try await s.delete(1, [bin, save, cue]) != nil)
    #expect(s.exists(bin) && s.exists(cue))
    #expect(try await s.delete(1, [bin, cue]) == nil)
    #expect(!s.exists(bin) && !s.exists(cue) && s.exists(save))
}

@Test func keepsFilesAnotherGameUses() async throws {
    var s = Storage()
    let disc = try s.file("psx/A (Disc 1).chd", 10), m3u = try s.file("psx/A.m3u", Data("A (Disc 1).chd\n".utf8))
    s.add(1, m3u)
    s.add(2, disc)
    #expect(try await s.files(1).kept == "Game 2 uses the same files.")
    #expect(try await s.delete(1, [disc, m3u]) != nil && s.exists(disc) && s.exists(m3u))
}

@Test func folderGamesAreCountedButNotDeleted() async throws {
    var s = Storage()
    try s.file("games/Folder Game/a.bin", 10)
    try s.file("games/Folder Game/save/b.bin", 5)
    let folder = s.root.appendingPathComponent("games/Folder Game").path
    s.add(1, folder)
    #expect(try await s.sizes() == [1: 15])
    #expect(try await s.files(1).kept != nil)
    #expect(try await s.delete(1, [folder]) != nil && s.exists(folder))
}

@Test func ps3GamesAreTheirWholeFolder() async throws {
    var s = Storage()
    let data = sfo("HG", "NPUB12345")
    try s.file("rpcs3/dev_hdd0/game/NPUB12345/PARAM.SFO", data)
    let boot = try s.file("rpcs3/dev_hdd0/game/NPUB12345/USRDIR/EBOOT.BIN", 100)
    let save = try s.file("rpcs3/dev_hdd0/home/00000001/savedata/NPUB12345/SAVE", 7)
    let disc = sfo("DG", "BLUS12345")
    try s.file("discs/Game/PS3_DISC.SFB", 3)
    try s.file("discs/Game/PS3_GAME/PARAM.SFO", disc)
    let discBoot = try s.file("discs/Game/PS3_GAME/USRDIR/EBOOT.BIN", 50)
    _ = try await s.call("configurePS3", ["directory": s.root.appendingPathComponent("rpcs3").path])
    s.add(1, boot, exe: "/A/rpcs3")
    s.add(2, discBoot, exe: "/A/rpcs3")
    #expect(try await s.sizes() == [1: 100 + data.count, 2: 53 + disc.count])
    let one = s.root.appendingPathComponent("rpcs3/dev_hdd0/game/NPUB12345").path, two = s.root.appendingPathComponent("discs/Game").path
    #expect(try await s.files(1).paths == [one])
    #expect(try await s.files(2).paths == [two])
    #expect(try await s.delete(1, [one]) == nil && !s.exists(one) && s.exists(save))
}

@Test func aListOnlyBringsDiscsFromTheGamesOwnFolder() async throws {
    var s = Storage()
    let outside = try s.file("other/disc.chd", 10), disc = try s.file("psx/A.chd", 10), save = try s.file("psx/A.srm", 5)
    try FileManager.default.createSymbolicLink(atPath: s.root.appendingPathComponent("psx/linked").path, withDestinationPath: s.root.appendingPathComponent("other").path)
    let m3u = try s.file("psx/A.m3u", Data("A.chd\nlinked/disc.chd\nA.srm\n".utf8))
    s.add(1, m3u)
    #expect(try await s.files(1).paths == [disc, m3u])
    #expect(s.exists(outside) && s.exists(save))
    // EmuDeck's ROM folders are often links themselves: everything behind one is still the game's own folder.
    try FileManager.default.createSymbolicLink(atPath: s.root.appendingPathComponent("roms").path, withDestinationPath: s.root.appendingPathComponent("psx").path)
    s.shortcuts = []
    s.add(1, s.root.appendingPathComponent("roms/A.m3u").path)
    #expect(try await s.files(1).paths == [disc, m3u])
}

@Test func aDiscListedTwiceCountsOnce() async throws {
    var s = Storage()
    let disc = try s.file("psx/A.chd", 10)
    try FileManager.default.createSymbolicLink(atPath: s.root.appendingPathComponent("psx/Same.chd").path, withDestinationPath: disc)
    let m3u = try s.file("psx/A.m3u", Data("A.chd\na.CHD\nSame.chd\n".utf8))
    s.add(1, m3u)
    #expect(try await s.files(1).paths == [disc, m3u])
}

@Test func keepsFilesAnyOtherShortcutNames() async throws {
    var s = Storage()
    let disc = try s.file("discs/A.chd", 10)
    s.add(1, disc)
    #expect(try await s.files(1).kept == nil)
    // A playlist elsewhere, whose own files those aren't.
    let m3u = try s.file("playlists/B.m3u", Data("../discs/A.chd\n".utf8))
    s.add(2, m3u)
    #expect(try await s.files(1).kept == "Game 2 uses the same files.")
    // A program the app doesn't know.
    s.shortcuts[1] = ["appid": 3, "name": "Other", "exe": "/A/SomeEmulator", "launchOptions": "--disc=\"\(disc)\""]
    #expect(try await s.files(1).kept == "Other uses the same files.")
    // Steam didn't say what it starts.
    s.shortcuts[1] = ["appid": 3, "name": "Other", "exe": "", "launchOptions": ""]
    #expect(try await s.files(1).kept != nil)
    #expect(try await s.delete(1, [disc]) != nil && s.exists(disc))
}

@Test func ps3FoldersHoldingAnythingElseStay() async throws {
    var s = Storage()
    try s.file("Downloads/PS3_DISC.SFB", 3)
    try s.file("Downloads/PS3_GAME/PARAM.SFO", sfo("DG", "BLUS12345"))
    let boot = try s.file("Downloads/PS3_GAME/USRDIR/EBOOT.BIN", 50), mine = try s.file("Downloads/Taxes.pdf", 5)
    try s.file("elsewhere/NPUB12345/PARAM.SFO", sfo("HG", "NPUB12345"))
    try s.file("elsewhere/NPUB12345/USRDIR/EBOOT.BIN", 5)
    try s.file("rpcs3/dev_hdd0/game/.keep", 0)
    let link = s.root.appendingPathComponent("rpcs3/dev_hdd0/game/NPUB12345").path
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: s.root.appendingPathComponent("elsewhere/NPUB12345").path)
    _ = try await s.call("configurePS3", ["directory": s.root.appendingPathComponent("rpcs3").path])
    s.add(1, boot, exe: "/A/rpcs3")
    s.add(2, link + "/USRDIR/EBOOT.BIN", exe: "/A/rpcs3")
    #expect(try await s.files(1).kept != nil)
    #expect(try await s.delete(1, [s.root.appendingPathComponent("Downloads").path]) != nil && s.exists(mine))
    #expect(try await s.files(2).kept != nil)
}

@Test func browsesFoldersFirstAndStartsAtTheUsersPlaces() async throws {
    let s = Storage()
    try s.file("games/b.sfc", 1)
    try s.file("games/Disc 10/a.chd", 1)
    try s.file("games/Disc 2/a.chd", 1)
    try s.file("games/.hidden", 1)
    let roms = s.root.appendingPathComponent("games").path
    let r = try #require(try await s.call("browse", ["path": roms]) as? [String: Any])
    #expect((r["entries"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["Disc 2", "Disc 10", "b.sfc"])
    #expect((r["entries"] as? [[String: Any]])?.map { $0["isFolder"] as? Bool } == [true, true, false] && r["parent"] as? String == s.root.path)
    _ = try await s.call("addRomFolder", ["path": roms])
    let places = try #require(try await s.call("browse") as? [String: Any])
    #expect((places["entries"] as? [[String: Any]])?.prefix(3).compactMap { $0["path"] as? String } == [s.root.appendingPathComponent("ROMs").path, roms, s.root.path] && places["path"] == nil)
    #expect((try await s.call("browse", ["path": roms + "/nowhere"]) as? [String: Any])?["error"] != nil)
}
