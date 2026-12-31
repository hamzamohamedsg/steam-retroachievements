import CHDReader
import Foundation
import Testing
@testable import RACore

// The ways RPCS3 and its games are really set up. What RPCS3 does is from its own source: Utilities/File.cpp, Emu/System.cpp and
// rpcs3qt/shortcut_utils.cpp.

private func write(_ data: Data, _ root: URL, _ path: String) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

private func game(_ root: URL, _ category: String, _ serial: String, program: String = "EBOOT.BIN") throws {
    try write(sfo(category, serial), root, "PARAM.SFO")
    try write(Data([1]), root, "USRDIR/" + program)
}

private let discFiles = ["PS3_DISC.SFB": Data([1]), "PS3_GAME/PARAM.SFO": sfo("DG", "BLUS12345"), "PS3_GAME/USRDIR/EBOOT.BIN": Data([1])]

private func handler(_ dir: URL, rpcs3 exe: String?) -> (BridgeHandler, Installed) {
    let found = Installed(emulators: exe.map { [.rpcs3: Launcher(exe: $0)] } ?? [:], coresDirectories: [])
    return (BridgeHandler(services: { nil }, actions: .init(), push: { _ in }, installed: { found }, folderFile: dir.appendingPathComponent("app/rom-folder.txt"), home: dir.path), found)
}

@Test func ps3PortableDataFolderIsNextToTheProgram() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    #if os(macOS)
    let exe = "PS3/RPCS3.app/Contents/MacOS/rpcs3"
    #elseif os(Windows)
    let exe = "PS3/rpcs3.exe"
    #else
    let exe = "PS3/rpcs3-v0.0.44_linux64.AppImage"
    #endif
    try write(Data([1]), dir, exe)
    let program = dir.appendingPathComponent(exe).path
    #expect(RPCS3Library.portable(beside: program) == nil)
    try write(Data("x".utf8), dir, "PS3/portable/config.yml")
    #expect(RPCS3Library.defaultDirectory(exe: program)?.resolvingSymlinksInPath().path == dir.appendingPathComponent("PS3/portable").resolvingSymlinksInPath().path)
    // RPCS3 cuts RPCS3_CONFIG_DIR after its last slash.
    #expect(RPCS3Library.configDirectory("/a/PS3/Config")?.path.hasSuffix("/a/PS3") == true)
    #expect(RPCS3Library.configDirectory("/a/PS3/Config/")?.path.hasSuffix("/a/PS3/Config") == true)
    #expect(RPCS3Library.configDirectory("Config") == nil)
}

@Test func ps3TrophyIconsComeFromTheFirmwareOnlyWhenAsked() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (bridge, _) = handler(dir, rpcs3: nil)
    _ = try await bridge.configurePS3(.init(directory: dir.path, profile: "00000002"))
    #expect(bridge.ps3Options(nil).consoleIcons == false && bridge.ps3Options(nil).firmware == false)
    _ = try await bridge.configurePS3(.init(consoleIcons: true))
    #expect(bridge.ps3TrophyIcons(nil) == nil)  // no firmware: the app's own
    let file = Data("PRF".utf8)
    try write(file, dir, "dev_flash/vsh/resource/explore_plugin_ft.rco")
    #expect(bridge.ps3TrophyIcons(nil) == file.base64EncodedString())
    let options = bridge.ps3Options(nil)
    #expect(options.consoleIcons && options.firmware && options.profile == "00000002" && options.path == dir.path)
    _ = try await bridge.configurePS3(.init(consoleIcons: false))
    #expect(bridge.ps3TrophyIcons(nil) == nil)
}

/// RPCS3 in a folder the app doesn't look in, known only from a game in Steam: Settings and the icons go by the same one.
@Test func ps3TrophyIconsComeFromAnRPCS3KnownFromAShortcut() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    #if os(macOS)
    let exe = "PS3/RPCS3.app/Contents/MacOS/rpcs3"
    #elseif os(Windows)
    let exe = "PS3/rpcs3.exe"
    #else
    let exe = "PS3/rpcs3-v0.0.44_linux64.AppImage"
    #endif
    try write(Data([1]), dir, exe)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appendingPathComponent(exe).path)
    let file = Data("PRF".utf8)
    try write(file, dir, "PS3/portable/dev_flash/vsh/resource/explore_plugin_ft.rco")
    let (bridge, _) = handler(dir, rpcs3: nil)
    _ = try await bridge.configurePS3(.init(consoleIcons: true))
    let shortcut = ["exe": "\"\(dir.appendingPathComponent(exe).path)\"", "launchOptions": "--no-gui \"%RPCS3_GAMEID%:BLUS12345\""]
    let params = try JSONSerialization.data(withJSONObject: ["shortcuts": [shortcut]])
    #expect(try JSONDecoder().decode(String?.self, from: try await bridge.handle(method: "ps3TrophyIcons", params: params)) == file.base64EncodedString())
}

@Test func ps3GamesAreFoundHoweverAShortcutNamesThem() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let disc = dir.appendingPathComponent("Two Games"), hdd = dir.appendingPathComponent("dev_hdd0/game")
    try game(disc.appendingPathComponent("PS3_GAME"), "DG", "BLUS12345")
    try game(disc.appendingPathComponent("PS3_GM01"), "DG", "BLUS54321")
    try game(hdd.appendingPathComponent("BLUS12345"), "GD", "BLUS12345")  // its update
    try game(hdd.appendingPathComponent("OTHERNAME"), "HG", "NPUB11111")
    try game(hdd.appendingPathComponent("NPUZ00001"), "1P", "NPUZ00001", program: "ISO.BIN.EDAT")
    try game(hdd.appendingPathComponent("SAVEDATA1"), "SD", "NPUB22222")
    let lower = dir.appendingPathComponent("roms/Lower/PS3_GAME")
    try game(lower, "DG", "BLES11111", program: "eboot.bin")
    try write(Data("BLUS12345: \(disc.path)\nBLUS54321: \(disc.path)\n".utf8), dir, "config/games.yml")
    let lib = RPCS3Library(directory: dir)

    #expect(Set(lib.discover(folders: [dir.appendingPathComponent("roms")]).map(\.serial)) == ["BLUS12345", "BLUS54321", "NPUB11111", "NPUZ00001", "BLES11111"])
    #expect(lib.resolve("%RPCS3_GAMEID%:BLUS12345")?.serial == "BLUS12345")
    #expect(lib.resolve("%RPCS3_GAMEID%:BLUS54321/PS3_GM01")?.serial == "BLUS54321")
    #expect(lib.resolve("%RPCS3_GAMEID%:NPUB11111/OTHERNAME")?.serial == "NPUB11111")
    #expect(lib.resolve("NPUB11111")?.serial == "NPUB11111")
    #expect(lib.resolve(hdd.appendingPathComponent("NPUZ00001/USRDIR/ISO.BIN.EDAT").path)?.boot.lastPathComponent == "ISO.BIN.EDAT")
    #expect(lib.resolve(lower.appendingPathComponent("USRDIR/eboot.bin").path)?.boot.lastPathComponent == "eboot.bin")
    // A shortcut to the update starts the disc game.
    #expect(lib.resolve(hdd.appendingPathComponent("BLUS12345/USRDIR/EBOOT.BIN").path)?.root.lastPathComponent == "PS3_GAME")
    // The desktop entries RPCS3 makes, which EmuDeck's launcher starts.
    try write(Data("[Desktop Entry]\nName=Cube\nExec=\"/x/rpcs3.AppImage\" --no-gui \"%%RPCS3_GAMEID%%:NPUB11111\"\n".utf8), dir, "Cube.desktop")
    #expect(lib.resolve(dir.appendingPathComponent("Cube.desktop").path)?.serial == "NPUB11111")
    #expect(lib.resolve(dir.appendingPathComponent("None.desktop").path) == nil)
}

@Test func ps3AnUpdatesEmptyTrophyFolderLeavesTheDiscs() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let disc = dir.appendingPathComponent("Disc/PS3_GAME"), update = dir.appendingPathComponent("dev_hdd0/game/BLUS12345")
    try game(disc, "DG", "BLUS12345")
    try write(Data([1]), disc, "TROPDIR/NPWR01234_00/TROPHY.TRP")
    try write(sfo("GD", "BLUS12345"), update, "PARAM.SFO")
    try FileManager.default.createDirectory(at: update.appendingPathComponent("TROPDIR/NPWR01234_00"), withIntermediateDirectories: true)
    let lib = RPCS3Library(directory: dir)
    #expect(lib.game(at: disc)?.sets["NPWR01234_00"]?.path.contains("Disc") == true)
    try write(Data([1]), update, "TROPDIR/NPWR01234_00/TROPHY.TRP")
    #expect(lib.game(at: disc)?.sets["NPWR01234_00"]?.path.contains("dev_hdd0") == true)
}

/// An uncompressed CHD (version 5) of `image`.
private func chd(_ image: Data, hunk: Int = 4096, unit: Int = 2048) -> Data {
    func be(_ value: Int, _ width: Int) -> Data { Data((0..<width).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
    let hunks = (image.count + hunk - 1) / hunk, first = (124 + 4 * hunks + hunk - 1) / hunk
    var data = Data("MComprHD".utf8) + be(124, 4) + be(5, 4) + Data(count: 16) + be(image.count, 8) + be(124, 8) + be(0, 8) + be(hunk, 4) + be(unit, 4)
    data.append(Data(count: 124 - data.count))
    for i in 0..<hunks { data.append(be(first + i, 4)) }
    data.append(Data(count: first * hunk - data.count))
    return data + image + Data(count: hunks * hunk - image.count)
}

@Test func ps3CompressedDiscImages() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let roms = dir.appendingPathComponent("roms"), whole = iso(discFiles, long: true)
    try write(chd(whole), roms, "Jeu été.chd")
    try write(chd(Data(count: 9 * 2448), hunk: 2448 * 2, unit: 2448), roms, "A CD.chd")
    try write(Data(repeating: 7, count: 5000), roms, "Damaged.chd")
    try write(chd(whole), roms, "ps2/Elsewhere.chd")
    let lib = RPCS3Library(directory: dir), games = lib.discover(folders: [roms])
    #expect(games.map(\.serial) == ["BLUS12345"])
    #expect(games.first?.boot.lastPathComponent.hasSuffix("été.chd") == true)
    // Reads that begin and end inside a hunk.
    let image = try #require(chd_image_open(roms.appendingPathComponent("Jeu été.chd").path))
    defer { chd_image_close(image) }
    var part = Data(count: 9000)
    #expect(part.withUnsafeMutableBytes { chd_image_read(image, 3000, $0.baseAddress, 9000) } == 9000)
    #expect(part == whole.subdata(in: 3000..<12_000))
    #expect(part.withUnsafeMutableBytes { chd_image_read(image, UInt64(whole.count - 10), $0.baseAddress, 9000) } == 10)
}

/// Without the key even a game's details can be unreadable. RPCS3 has listed it by serial since it was added there.
@Test func ps3EncryptedImagesAreKnownByRPCS3sList() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    var files = discFiles
    files["PS3_GAME/PARAM.SFO"] = Data(repeating: 9, count: 256)
    files["PS3_GAME/TROPDIR/NPWR01234_00/TROPHY.TRP"] = Data(repeating: 9, count: 64)
    try write(iso(files), dir, "Cube (USA).iso")
    let image = dir.appendingPathComponent("Cube (USA).iso")
    #expect(RPCS3Library(directory: dir).game(at: image) == nil)
    try write(Data("BLUS12345: \(image.path)\n".utf8), dir, "config/games.yml")
    let game = try #require(RPCS3Library(directory: dir).game(at: image))
    #expect(game.serial == "BLUS12345" && game.title == "Cube" && Array(game.sets.keys) == ["NPWR01234_00"])
    // Bazzite's /home is a link to /var/home, and RPCS3 can have saved either.
    let link = dir.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir)
    #expect(RPCS3Library(directory: dir).game(at: link.appendingPathComponent("Cube (USA).iso"))?.serial == "BLUS12345")
}

/// Before RPCS3 has seen it, an encrypted image is listed by its file's name; afterwards, once, as the game it is.
@Test func ps3EncryptedImagesAreListedOnce() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    var files = discFiles
    files["PS3_GAME/PARAM.SFO"] = Data(repeating: 9, count: 256)
    try write(iso(files), dir, "roms/ps3/Cube (USA).iso")
    let (bridge, _) = handler(dir, rpcs3: dir.appendingPathComponent("rpcs3.exe").path)
    _ = try await bridge.configurePS3(.init(directory: dir.path))
    func ids() async throws -> [String] {
        let params = try JSONSerialization.data(withJSONObject: ["folders": [dir.path + "/roms"], "shortcuts": [], "consoleOverrides": [:], "emulatorOverrides": [:]] as [String: Any])
        let reply = try JSONSerialization.jsonObject(with: try await bridge.handle(method: "scanGames", params: params)) as? [String: Any]
        return try #require(reply?["items"] as? [[String: Any]]).compactMap { $0["id"] as? String }
    }
    let before = try await ids()
    #expect(before.count == 1 && before.first?.hasPrefix("rpcs3:") == false)
    try write(Data("BLUS12345: \(dir.path)/roms/ps3/Cube (USA).iso\n".utf8), dir, "config/games.yml")
    #expect(try await ids() == ["rpcs3:BLUS12345"])
}

@Test func ps3FoldersAddNoOtherRowsToTheList() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let roms = dir.appendingPathComponent("roms")
    for (path, data) in discFiles { try write(data, roms, "ps3/Cube/" + path) }
    for path in ["ps3/Cube/PS3_UPDATE/PS3UPDAT.PUP", "ps3/Cube.dkey", "ps3/Cube.zip", "ps3/Update.pkg", "ps3/Update.rap", "ps3/Locked.iso", "rpcs3/dev_hdd0/x/thing.bin"] {
        try write(Data([1]), roms, path)
    }
    let (bridge, found) = handler(dir, rpcs3: dir.appendingPathComponent("rpcs3.exe").path)
    let items = Scanner(installed: found, hasher: RomHasher()).scan(folder: roms, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:])
    // An image that can't be read may be encrypted: RPCS3 may have its key.
    #expect(items.map(\.title) == ["Locked"])
    #expect(items.first?.emulator == .rpcs3)
    _ = try await bridge.configurePS3(.init(directory: dir.path))
    #expect(bridge.ps3Rows(found, folders: [.init(path: roms.path, missing: false)], shortcuts: []).map(\.status) == ["ready"])
}

@Test func ps3GamesAreListedWithoutRPCS3() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try write(iso(discFiles), dir, "roms/Cube.iso")
    let (bridge, found) = handler(dir, rpcs3: nil)
    let row = try #require(bridge.ps3Rows(found, folders: [.init(path: dir.appendingPathComponent("roms").path, missing: false)], shortcuts: []).first { $0.id == "rpcs3:BLUS12345" })
    #expect(row.status == "noEmulator" && row.shortcut == nil && row.statusText.contains("Install RPCS3"))
}

@Test func ps3ShortcutsOfEveryKindAreRecognized() throws {
    func rom(_ exe: String, _ options: String) -> String? { EmulatorLaunch.parse(exe: exe, launchOptions: options, backslashEscapes: false)?.romPath }
    #expect(rom("/x/rpcs3", "--no-gui /g/Game.iso -- -argument") == "/g/Game.iso")
    #expect(rom("/x/rpcs3", "--no-gui -- /g/Game.iso") == "/g/Game.iso")
    #expect(rom("/x/rpcs3", "--no-gui --last-savestate BLUS12345") == "BLUS12345")
    #expect(rom("/usr/bin/arch", #"-arm64 -x86_64 -e DYLD_INSERT_LIBRARIES="/a b/x.dylib" "/A/RPCS3.app/Contents/MacOS/rpcs3" --no-gui "/g/Razor's Edge.iso""#) == "/g/Razor's Edge.iso")
    #expect(rom("/x/gearlever_rpcs3_ab12cd.appimage", "--no-gui /g/Game.iso") == "/g/Game.iso")
    let flatpak = EmulatorLaunch.extractLauncher(exe: "flatpak", launchOptions: "run --branch=stable --filesystem=/run/media net.rpcs3.RPCS3 --no-gui /g/Game.iso")
    #expect(flatpak?.launcher.args == "run \"--filesystem=/run/media\" net.rpcs3.RPCS3")

    // RPCS3's own "Create Steam shortcut" on macOS: an app named after the game.
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let script = Data("#!/bin/bash\nopen -b net.rpcs3.rpcs3 --args --no-gui \"%RPCS3_GAMEID%:BLUS12345\"".utf8)
    try write(script, dir, "Demon's Souls.app/Contents/MacOS/launcher")
    try write(Data("#!/bin/bash\nopen -a Safari".utf8), dir, "Other.app/Contents/MacOS/launcher")
    let app = EmulatorLaunch.parse(exe: "\"\(dir.path)/Demon's Souls.app\"", launchOptions: "", backslashEscapes: false)
    #expect(app?.emulator == .rpcs3 && app?.romPath == "%RPCS3_GAMEID%:BLUS12345")
    #expect(EmulatorLaunch.parse(exe: "\"\(dir.path)/Other.app\"", launchOptions: "", backslashEscapes: false) == nil)
}

@Test func rpcs3IsFoundInAnyFolder() {
    let root = tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    func touch(_ path: String) -> String {
        let url = root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data([1]).write(to: url)
        return url.path
    }
    let runs = { (p: String) in FileManager.default.fileExists(atPath: p) }
    for (i, path) in ["C/PS3/rpcs3.exe", "C/Games/PS3 Emulator/rpcs3.exe", "C/user/Desktop/Emulator PS3/rpcs3.exe", "C/user/scoop/apps/rpcs3/current/rpcs3.exe"].enumerated() {
        let exe = touch("\(i)/" + path), drive = root.appendingPathComponent("\(i)/C").path
        let found = EmulatorFinder.detectWindows(env: ["USERPROFILE": drive + "/user"], driveRoots: [drive], steamLibraries: [], pathSeparator: "/", isExecutable: runs)
        #expect(found[.rpcs3]?.exe == exe)
    }
    for (i, path) in ["AppImages/gearlever_rpcs3_ab12cd.appimage", "Applications/rpcs3-v0.0.44-20806-43cc2751_linux64.AppImage", "Downloads/PS3 stuff/rpcs3-v0.0.44_linux64.AppImage",
                      "opt/rpcs3/rpcs3", ".nix-profile/bin/rpcs3"].enumerated() {
        let exe = touch("home\(i)/" + path), home = root.appendingPathComponent("home\(i)")
        let found = EmulatorFinder.detectLinux(home: home, env: ["PATH": "/nowhere"], optDirectory: home.appendingPathComponent("opt"), flatpakRoots: [], isExecutable: { $0.hasPrefix(home.path) && runs($0) })
        #expect(found[.rpcs3]?.exe == exe)
    }
}

@Test func ps3TitlesComeFromRPCS3sList() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(PS3Titles().load(dir).name("BLJS10001") == nil)
    try write(Data(#"{"return_code":0,"results":{"BLJS10001":{"title":"Tekken 6 (JP)","wiki-id":5},"BLUS30359":{"title":"Tekken 6","wiki-id":5},"BLJM60001":{"title":"Only Here","wiki-id":0}}}"#.utf8),
              dir, "GuiConfigs/compat_database.dat")
    let titles = PS3Titles().load(dir)
    #expect(titles.name("BLJS10001") == "Tekken 6" && titles.name("BLUS30359") == "Tekken 6" && titles.name("BLJM60001") == "Only Here")
}

/// SteamGridDB's own answers (30 December 2026) for titles as PS3 games spell them.
@Test(arguments: [("Grand Theft Auto IV", "Grand Theft Auto IV: The Complete Edition", 2008), ("NINJA GAIDEN Σ2", "Ninja Gaiden Sigma 2", 2009), ("flOw", "Flow", 2006),
                  ("Sonic the Hedgehog™", "Sonic the Hedgehog", 2006), ("Assassin's Creed® IV", "Assassin's Creed IV: Black Flag", 2013), ("FINAL FANTASY XIII", "Final Fantasy XIII", 2009),
                  ("Final Fantasy 13-2", "Final Fantasy XIII-2", 2011), ("LittleBigPlanet™ Game of the Year Edition", "LittleBigPlanet", 2008),
                  ("Fallout 3 Game of the Year Edition", "Fallout 3: Game of the Year Edition", 2009), ("NINJA GAIDEN 3: Razor's Edge", "Ninja Gaiden 3: Razor's Edge", 2012)])
func ps3TitlesGetTheirOwnArtwork(title: String, name: String, year: Int) async throws {
    let file = try #require(Bundle.module.url(forResource: "Fixtures/sgdb-ps3", withExtension: "json"))
    // term → [id, name, year]
    let recorded = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [[Any]]])
    var answers = [String: Data]()
    for (term, games) in recorded {
        let rows = games.map { g -> [String: Any] in
            var row: [String: Any] = ["id": g[0], "name": g[1], "verified": true]
            if let year = g[2] as? Int { row["release_date"] = Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: .gmt, year: year, month: 6))!.timeIntervalSince1970 }
            return row
        }
        answers[term.lowercased()] = try JSONSerialization.data(withJSONObject: ["data": rows])
    }
    let transport = FakeTransport { [answers] url in
        let term = url.absoluteString.components(separatedBy: "/autocomplete/").dropFirst().first?.removingPercentEncoding
        return (term.flatMap { answers[$0.lowercased()] } ?? Data(#"{"data":[]}"#.utf8), 200)
    }
    let game = try await SteamGridDB(key: "k", transport: transport).match(title: title, years: SteamGridDB.ps3Years).game
    #expect(game?.name == name && game?.year == year)
}
