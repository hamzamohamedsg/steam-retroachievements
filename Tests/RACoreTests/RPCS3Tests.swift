import Foundation
import Testing
@testable import RACore

private let xml = Data("""
<?xml version="1.0" encoding="utf-8"?>
<trophyconf>
<npcommid>NPWR01234_00</npcommid>
<group id="01"><name>Extra &amp; More</name></group>
<trophy id="001" ttype="P" hidden="no"><name>All done</name><detail>Base game</detail></trophy>
<trophy id="000" ttype="B" hidden="yes" gid="01"><name>Secret</name><detail><![CDATA[Find <it>]]></detail></trophy>
</trophyconf>
""".utf8)

private extension Data {
    mutating func put(_ offset: Int, _ value: UInt64, width: Int = 4, little: Bool = false) {
        for i in 0..<width {
            self[offset + (little ? i : width - i - 1)] = UInt8(truncatingIfNeeded: value >> (8 * i))
        }
    }
}

private func dat(_ when: UInt64? = nil) -> Data {
    var result = Data(count: 0x130)
    result.put(0, 0x818f54ad)
    result.put(8, 1)
    result.put(48, 6)
    result.put(52, 0x60)
    result.put(60, 2)
    result.put(64, 80, width: 8)
    for i in 0...1 {
        let p = 80 + i * 112
        result.put(p, 6)
        result.put(p + 4, 96)
        result.put(p + 16, UInt64(i))
        result.put(p + 20, i == 1 || when != nil ? 1 : 0)
        result.put(p + 40, i == 1 ? 0 : when ?? 0, width: 8)
    }
    return result
}

func sfo(_ category: String, _ id: String) -> Data {
    let pairs = [("TITLE_ID", id), ("CATEGORY", category), ("TITLE", "Étoile 星")]
    var data = Data(count: 256)
    data.put(0, 0x00505346)
    data.put(4, 0x101, little: true)
    data.put(8, 68, little: true)
    data.put(12, 128, little: true)
    data.put(16, 3, little: true)
    for (i, pair) in pairs.enumerated() {
        let p = 20 + 16 * i, k = 68 + 16 * i, v = 128 + 32 * i
        data.put(p, UInt64(16 * i), width: 2, little: true)
        data.put(p + 2, 0x204, width: 2, little: true)
        data.put(p + 4, UInt64(pair.1.utf8.count + 1), little: true)
        data.put(p + 8, 32, little: true)
        data.put(p + 12, UInt64(32 * i), little: true)
        data.replaceSubrange(k..<(k + pair.0.utf8.count), with: pair.0.utf8)
        data.replaceSubrange(v..<(v + pair.1.utf8.count), with: pair.1.utf8)
    }
    return data
}

private func trp(_ name: String = "TROP_01.SFM", _ xml: Data = xml) -> Data {
    var data = Data(count: 128)
    data.put(0, 0xdca24d00)
    data.put(16, 1)
    data.put(20, 64)
    data.replaceSubrange(64..<(64 + name.utf8.count), with: name.utf8)
    data.put(96, 128, width: 8)
    data.put(104, UInt64(xml.count), width: 8)
    return data + xml
}

/// A disc image of `files`, by path. `long`: with Joliet's table, and only cut-off names in the plain one.
func iso(_ files: [String: Data], long: Bool = false) -> Data {
    var image = Data(count: 20 * 2048)
    func append(_ data: Data) -> Int {
        defer { image.append(data + Data(count: (2048 - data.count % 2048) % 2048)) }
        return image.count / 2048
    }
    func record(_ name: Data, _ start: Int, _ size: Int, folder: Bool) -> Data {
        var data = Data(count: 33) + name
        if data.count % 2 == 1 { data.append(0) }
        data[0] = UInt8(data.count)
        data.put(2, UInt64(start), little: true)
        data.put(10, UInt64(size), little: true)
        data[25] = folder ? 2 : 0
        data[32] = UInt8(name.count)
        return data
    }
    let starts = files.mapValues { append($0) }
    func folder(_ prefix: String, wide: Bool) -> (Int, Int) {
        var data = record(Data([0]), 0, 0, folder: true) + record(Data([1]), 0, 0, folder: true)
        for name in Set(files.keys.filter { $0.hasPrefix(prefix) }.map { $0.dropFirst(prefix.count).split(separator: "/")[0] }).sorted() {
            let file = files[prefix + name], (start, size) = file.map { (starts[prefix + name]!, $0.count) } ?? folder("\(prefix)\(name)/", wide: wide)
            let shown = (long && !wide ? String(name.prefix(5)) : String(name)) + (file == nil ? "" : ";1")
            let entry = record(wide ? shown.data(using: .utf16BigEndian)! : Data(shown.utf8), start, size, folder: file == nil)
            if data.count % 2048 + entry.count > 2048 { data.append(Data(count: 2048 - data.count % 2048)) }
            data.append(entry)
        }
        data.append(Data(count: (2048 - data.count % 2048) % 2048))
        return (append(data), data.count)
    }
    let volumes = long ? [false, true] : [false]
    for (i, wide) in volumes.enumerated() {
        let (start, size) = folder("", wide: wide), p = (16 + i) * 2048
        image[p] = wide ? 2 : 1
        image.replaceSubrange((p + 1)..<(p + 6), with: "CD001".utf8)
        image.replaceSubrange((p + 156)..<(p + 190), with: record(Data([0]), start, size, folder: true))
    }
    let end = (long ? 18 : 17) * 2048
    image[end] = 255
    image.replaceSubrange((end + 1)..<(end + 6), with: "CD001".utf8)
    return image
}

/// `age`: seconds since it was saved. A running game's trophies are read once RPCS3 is done saving them.
private func write(_ data: Data, _ root: URL, _ path: String, age: Double = 2) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
}

@Test func ps3FormatsRejectTruncationAndInvalidOffsets() throws {
    let data = dat(62_135_596_800_000_000 + 1_700_000_000_000_000)
    let table = try #require(PS3File.states(data))
    #expect(table[0]?.date?.timeIntervalSince1970 == 1_700_000_000)
    #expect(table[1]?.earned == true && table[1]?.date == nil)
    #expect(PS3File.states(dat())?[0]?.earned == false)
    for n in 0..<data.count { #expect(PS3File.states(Data(data.prefix(n))) == nil) }
    var broken = data
    broken.put(64, .max, width: 8)
    #expect(PS3File.states(broken) == nil)
    broken = data
    broken.put(208, 0)
    #expect(PS3File.states(broken) == nil)
    #expect(PS3File.sfo(Data(data.prefix(21))) == nil)
    #expect(PS3File.sfo(sfo("DG", "BLUS12345") + Data(count: 65_536)) == nil)
    #expect(TrophyMetadata.parse(xml.dropLast(10)) == nil)
    let meta = try #require(TrophyMetadata.parse(xml))
    #expect(meta.entries.last?.detail == "Find <it>")
    #expect(meta.groups["01"] == "Extra & More")
}

@Test func ps3RegisteredDiscsAndDigitalTitlesDeduplicateWithoutRA() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let disc = dir.appendingPathComponent("external/Étoile 星")
    let exe = dir.appendingPathComponent("rpcs3.exe").path
    let hdd = dir.appendingPathComponent("PS3 data")
    try write(Data("BLES00001: '\(disc.path)'\n".utf8), dir, "config/games.yml")
    try write(Data("/dev_hdd0/: '\(hdd.path)'".utf8), dir, "config/vfs.yml")
    for (root, cat, serial) in [(disc.appendingPathComponent("PS3_GAME"), "DG", "BLES00001"),
                                (hdd.appendingPathComponent("game/NPUB00001"), "HG", "NPUB00001"),
                                (hdd.appendingPathComponent("game/BLES00001"), "GD", "BLES00001"),
                                (hdd.appendingPathComponent("game/DLC"), "SD", "NPUB00002")] {
        try write(sfo(cat, serial), root, "PARAM.SFO")
        try write(Data([1]), root, "USRDIR/EBOOT.BIN")
    }
    let lib = RPCS3Library(directory: dir)
    let games = lib.discover(folders: [disc])
    #expect(games.count == 2)
    #expect(games.first?.title == "Étoile 星")
    #expect(lib.resolve("%RPCS3_GAMEID%:BLES00001")?.region == "Europe")
    #expect(lib.resolve("%RPCS3_VFS%:/dev_hdd0/game/NPUB00001/USRDIR/EBOOT.BIN")?.serial == "NPUB00001")
    #expect(lib.resolve("%RPCS3_VFS%:/dev_hdd0/game/BLES00001/USRDIR/EBOOT.BIN")?.title == "Étoile 星")  // the disc's update
    let bridge = BridgeHandler(services: { nil }, actions: .init(), push: { _ in },
                               installed: { Installed(emulators: [.rpcs3: Launcher(exe: exe)], coresDirectories: []) },
                               folderFile: dir.appendingPathComponent("app/rom-folder.txt"))
    _ = try await bridge.configurePS3(.init(directory: dir.path))
    let rows = bridge.ps3Rows(Installed(emulators: [.rpcs3: Launcher(exe: exe)], coresDirectories: []), folders: [],
                              shortcuts: [.init(exe: "\"\(exe)\" --no-gui \"\(disc.path)\"", launchOptions: "", appid: 10, name: "Custom")])
    #expect(rows.count == 2 && rows.first?.title == "Custom")
    #expect(rows.first?.shortcut == nil)
    let launch = try #require(rows.last?.shortcut)
    #expect(launch.launchOptions.contains("--no-gui \""))  // macOS puts its overlay wrapper before it
    #expect(launch.launchOptions.hasSuffix("EBOOT.BIN\""))
    let shortcut = ShortcutInfo(appid: 11, name: "PS3", exe: launch.exe, launchOptions: launch.launchOptions)
    let p = try await bridge.handle(method: "getPanel", params: JSONEncoder().encode(["shortcut": shortcut]))
    let panel = try JSONDecoder().decode(PanelPayload.self, from: p)
    #expect(panel.state == "noSet" && panel.game?.localID == "rpcs3:NPUB00001")
}

@Test func ps3WindowsArgumentsAndAppendedOptions() {
    let target = #"D:\Émulation\遊び\PS3_GAME\USRDIR\EBOOT.BIN"#
    let exe = #""C:\Emulator Apps\rpcs3.exe""#
    let options = "--no-gui --user-id 00000002 \"\(target)\""
    for (command, args) in [(exe, options), (exe + " " + options, ""), (#"C:\Emulator Apps\rpcs3.exe"#, options)] {
        let launch = EmulatorLaunch.parse(exe: command, launchOptions: args, backslashEscapes: false)
        #expect(launch?.emulator == .rpcs3 && launch?.romPath == target)
    }
    let wrapped = EmulatorLaunch.parse(exe: "env FOO=1 /opt/rpcs3.exe", launchOptions: "--no-gui \"/games/BLUS12345\"", backslashEscapes: true)
    #expect(wrapped?.emulator == .rpcs3 && wrapped?.romPath == "/games/BLUS12345")
}

@Test func ps3TheUserInTheShortcutIsFoundInAnyWrapper() {
    func user(_ exe: String, _ options: String) -> String? { EmulatorLaunch.parse(exe: exe, launchOptions: options, backslashEscapes: false)?.userID }
    #expect(user("/opt/rpcs3", "--no-gui --user-id 00000002 \"/games/A\"") == "00000002")
    #expect(user("/opt/rpcs3", "--user-id=00000003 \"/games/A\"") == "00000003")
    #expect(user("powershell.exe", #"-Command "& {C:\EmuDeck\rpcs3.ps1 '--user-id' '00000002' 'D:\A'}""#) == "00000002")
    // What follows `--` is for the game itself.
    #expect(user("/opt/rpcs3", "\"/games/A\" -- --user-id 00000002") == nil)
}

@Test func ps3ArchiveProfilesSpoilersAndLiveChanges() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let root = dir.appendingPathComponent("dev_hdd0/game/NPUB12345")
    try write(sfo("HG", "NPUB12345"), root, "PARAM.SFO")
    try write(Data([1]), root, "USRDIR/EBOOT.BIN")
    try write(trp(), root, "TROPDIR/NPWR01234_00/TROPHY.TRP")
    let lib = RPCS3Library(directory: dir)
    let game = try #require(lib.game(at: root))
    let provider = RPCS3Trophies(library: lib, game: game)
    #expect(provider.panel(provider.snapshot()).summary?.percent == 0)
    #expect(!FileManager.default.fileExists(atPath: lib.trophies.path))
    let folder = lib.trophies.appendingPathComponent("NPWR01234_00")
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    let p = provider.panel(provider.snapshot())
    #expect(p.summary?.percent == 50 && p.achievements.first?.grade == "Platinum")
    // The page masks it and reveals it on request, as Steam does.
    #expect(p.achievements.last?.title == "Secret" && p.achievements.last?.hidden == true && p.achievements.first?.hidden == nil)
    #expect(p.achievements.last?.group == "Extra & More")
    #expect(p.achievements.last?.localID == "rpcs3:NPWR01234_00:0")
    #expect(p.achievements.first?.points == nil && p.achievements.first?.id == nil)
    let monitor = RPCS3Monitor()
    let start = await monitor.poll(provider, appid: 2, start: true)
    #expect(start.unlocks.isEmpty)
    try write(Data([0]), folder, "TROPUSR.DAT")
    #expect(provider.snapshot() == nil)
    let partial = await monitor.poll(provider, appid: 2, start: false)
    #expect(partial.panel == nil)
    let now = UInt64(Date().timeIntervalSince1970 * 1e6) + 62_135_596_800_000_000
    try write(dat(now), folder, "TROPUSR.DAT")
    let change = await monitor.poll(provider, appid: 2, start: false)
    #expect(change.unlocks == ["rpcs3:NPWR01234_00:0"])
    #expect(change.panel?.summary?.percent == 100 && change.panel?.achievements.first?.title == "Secret")
    #expect(change.panel?.achievements.first?.hidden == nil)
    let repeatPoll = await monitor.poll(provider, appid: 2, start: false)
    #expect(repeatPoll.panel == nil && repeatPoll.unlocks.isEmpty)
    let restart = await monitor.poll(provider, appid: 2, start: true)
    #expect(restart.unlocks.isEmpty)
    try write(Data("[Users]\nactive_user=00000002\n".utf8), dir, "GuiConfigs/persistent_settings.dat")
    let other = RPCS3Trophies(library: RPCS3Library(directory: dir), game: game)
    let switched = await monitor.poll(other, appid: 2, start: false)
    #expect(switched.unlocks.isEmpty && switched.panel?.summary?.percent == 0)
    let back = await monitor.poll(provider, appid: 2, start: false)
    #expect(back.unlocks.isEmpty && back.panel?.summary?.percent == 100)
    #expect(PS3File.read(folder.appendingPathComponent("TROPUSR.DAT")) == dat(now))
}

/// RPCS3 can save a trophy before the first look at a game that just started, and the app can lose track of one: neither may cost a pop-up.
@Test func ps3EarlyTrophiesAreAnnouncedAndALostGameIsLookedUpAgain() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(xml, folder, "TROPCONF.SFM")
    let started = Date(timeIntervalSinceNow: -30)
    try write(dat(ticks(Date(timeIntervalSinceNow: -10))), folder, "TROPUSR.DAT")  // 0 earned ten seconds ago, 1 long before
    let lib = RPCS3Library(directory: dir), provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: root)))
    #expect(await RPCS3Monitor().poll(provider, appid: 1, start: true, since: started).unlocks == ["rpcs3:NPWR01234_00:0"])
    #expect(await RPCS3Monitor().poll(provider, appid: 1, start: true, since: Date(timeIntervalSinceNow: -5)).unlocks.isEmpty)

    let bridge = BridgeHandler(services: { nil }, actions: .init(), push: { _ in }, folderFile: dir.appendingPathComponent("app/rom-folder.txt"))
    _ = try await bridge.configurePS3(.init(directory: dir.path))
    let game = ShortcutInfo(appid: 5, name: "PS3", exe: "\"\(dir.path)/rpcs3.exe\"", launchOptions: "--no-gui \"\(root.path)\"")
    struct Poll: Encodable { var shortcut: ShortcutInfo; var start: Bool; var since: Double }
    func poll(start: Bool) async throws -> [String: Any] {
        let reply = try await bridge.handle(method: "localPoll", params: JSONEncoder().encode(Poll(shortcut: game, start: start, since: started.timeIntervalSince1970)))
        return try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }
    #expect(try await poll(start: true)["unlocks"] as? [String] == ["rpcs3:NPWR01234_00:0"])
    _ = try await bridge.configurePS3(.init(profile: "00000001"))  // a change in Settings while it runs
    #expect(try await poll(start: false)["restart"] as? Bool == true)
    #expect(try await poll(start: true)["panel"] is [String: Any])
}

/// An installed digital game with one trophy set, not yet registered for any user.
private func installed(in dir: URL) throws -> (root: URL, folder: URL) {
    let root = dir.appendingPathComponent("dev_hdd0/game/NPUB12345")
    try write(sfo("HG", "NPUB12345"), root, "PARAM.SFO")
    try write(Data([1]), root, "USRDIR/EBOOT.BIN")
    try write(Data([0]), root, "TROPDIR/NPWR01234_00/TROPHY.TRP")
    return (root, dir.appendingPathComponent("dev_hdd0/home/00000001/trophy/NPWR01234_00"))
}

private func ticks(_ date: Date) -> UInt64 { UInt64(date.timeIntervalSince1970 * 1e6) + 62_135_596_800_000_000 }

@Test func ps3HistoricalSyncUpdatesWithoutAnnouncing() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    let lib = RPCS3Library(directory: dir)
    let provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: root)))
    let monitor = RPCS3Monitor()
    _ = await monitor.poll(provider, appid: 3, start: true)
    // RPCN sync or a restored save brings in a trophy earned last week.
    try write(dat(ticks(Date(timeIntervalSinceNow: -7 * 86_400))), folder, "TROPUSR.DAT")
    let synced = await monitor.poll(provider, appid: 3, start: false)
    #expect(synced.panel?.summary?.percent == 100 && synced.unlocks.isEmpty)
}

/// Windows refuses RPCS3's save while the file is open, and the trophy is lost: it's opened only after a save, never during one.
@Test func ps3PollsStayOutOfTheWayOfSaves() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(xml, folder, "TROPCONF.SFM")
    let lib = RPCS3Library(directory: dir)
    let provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: root)))
    let monitor = RPCS3Monitor(), file = folder.appendingPathComponent("TROPUSR.DAT")
    // RPCS3 is still setting the game's trophies up.
    #expect(await monitor.poll(provider, appid: 6, start: true).panel == nil)
    #expect(provider.saved() == [file.path: nil])
    try write(dat(), folder, "TROPUSR.DAT", age: 60)
    #expect(await monitor.poll(provider, appid: 6, start: false).panel?.summary?.percent == 50)
    #expect(abs(try #require(provider.saved()[file.path] ?? nil).timeIntervalSinceNow + 60) < 5)
    // Not saved since, by its date: not opened, or this would show.
    let date = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
    try dat(ticks(Date())).write(to: file)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    #expect(await monitor.poll(provider, appid: 6, start: false).panel == nil)
    // Just saved: another save can follow at once. The next poll reads it.
    try write(dat(ticks(Date())), folder, "TROPUSR.DAT", age: 0)
    #expect(await monitor.poll(provider, appid: 6, start: false).panel == nil)
    try write(dat(ticks(Date())), folder, "TROPUSR.DAT")
    #expect(await monitor.poll(provider, appid: 6, start: false).unlocks == ["rpcs3:NPWR01234_00:0"])
    // The same when the game has only just started.
    let started = Date(timeIntervalSinceNow: -5)
    try write(dat(ticks(Date())), folder, "TROPUSR.DAT", age: 0)
    #expect(await monitor.poll(provider, appid: 7, start: true, since: started).panel == nil)
    try write(dat(ticks(Date())), folder, "TROPUSR.DAT")
    #expect(await monitor.poll(provider, appid: 7, start: false, since: started).unlocks == ["rpcs3:NPWR01234_00:0"])
}

@Test func ps3MetadataPrefersTheSystemLanguageAndRejectsAnotherSet() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(Data("System:\n  Language: French\n".utf8), dir, "config/config.yml")
    let lib = RPCS3Library(directory: dir)
    let provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: root)))
    func edited(_ from: String, _ to: String) -> Data { Data(String(decoding: xml, as: UTF8.self).replacingOccurrences(of: from, with: to).utf8) }
    // Nothing to name the trophies with: say so, never an empty 0/0 or a made-up list.
    try write(dat(), folder, "TROPUSR.DAT")
    var p = provider.panel(provider.snapshot())
    #expect(p.state == "error" && p.achievements.isEmpty && p.summary == nil)
    try write(edited("NPWR01234_00", "NPWR55555_00"), folder, "TROPCONF.SFM")
    p = provider.panel(provider.snapshot())
    #expect(p.state == "error" && p.achievements.isEmpty)
    try write(xml, folder, "TROPCONF.SFM")
    #expect(provider.panel(provider.snapshot()).achievements.first?.title == "All done")
    try write(edited("All done", "Tout fini"), folder, "TROP_02.SFM")
    #expect(provider.panel(provider.snapshot()).achievements.first?.title == "Tout fini")
}

@Test func ps3BridgeKeepsARunningGameAndFollowsTheActiveUser() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    let transport = FakeTransport { _ in (Data("[]".utf8), 200) }
    let services = Services(credentials: creds, dataDirectory: dir.appendingPathComponent("app"), transport: transport)
    let bridge = BridgeHandler(services: { services }, actions: .init(), push: { _ in }, folderFile: dir.appendingPathComponent("app/rom-folder.txt"))
    _ = try await bridge.configurePS3(.init(directory: dir.path))
    let exe = dir.appendingPathComponent("rpcs3.exe").path
    let game = ShortcutInfo(appid: 5, name: "PS3", exe: "\"\(exe)\"", launchOptions: "--no-gui \"\(root.appendingPathComponent("USRDIR/EBOOT.BIN").path)\"")
    let gone = ShortcutInfo(appid: 6, name: "Gone", exe: "\"\(exe)\"", launchOptions: "--no-gui \"\(dir.path)/missing/USRDIR/EBOOT.BIN\"")
    func json(_ method: String, _ params: Data) async throws -> Any {
        try JSONSerialization.jsonObject(with: try await bridge.handle(method: method, params: params))
    }
    // A shortcut whose game can't be found gives its old progress back; one that isn't RPCS3's isn't answered for.
    let list = try JSONEncoder().encode(["shortcuts": [game, gone, smb()]])
    let counts = try #require(try await json("localProgress", list) as? [[String: Any]])
    #expect(counts.count == 2)
    #expect(counts[0]["appid"] as? Int == 5 && counts[0]["unlocked"] as? Int == 1 && counts[0]["total"] as? Int == 2 && counts[0]["provider"] as? String == "rpcs3")
    #expect(counts[1]["appid"] as? Int == 6 && counts[1]["unlocked"] as? Int == 0 && counts[1]["total"] as? Int == 0 && counts[1]["provider"] as? String == "rpcs3")
    // RetroAchievements has nothing to say about PS3 games: it isn't asked.
    let times = try await json("playtimes", try JSONEncoder().encode(["shortcuts": [game, gone]]))
    #expect((times as? [Any])?.isEmpty == true && transport.urls.isEmpty)

    struct Poll: Encodable { var shortcut: ShortcutInfo; var start: Bool }
    func percent(start: Bool) async throws -> Int? {
        let update = try await json("localPoll", try JSONEncoder().encode(Poll(shortcut: game, start: start))) as? [String: Any]
        return ((update?["panel"] as? [String: Any])?["summary"] as? [String: Any])?["percent"] as? Int
    }
    #expect(try await percent(start: true) == 50)
    // Nor are RPCS3's own settings while the user is the same: its saves of those fail in the same way.
    let known = try #require(bridge.ps3Provider(game, detected: { nil }))
    try write(Data("NPUB12345: /elsewhere/\n".utf8), dir, "config/games.yml")
    #expect(bridge.ps3Provider(game, known: known, detected: { nil })?.library.registered.isEmpty == true)
    // The game was looked up when it started; the files that identify it aren't read again every few seconds.
    try FileManager.default.removeItem(at: root.appendingPathComponent("PARAM.SFO"))
    try write(Data("[Users]\nactive_user=00000002\n".utf8), dir, "GuiConfigs/persistent_settings.dat")
    try write(xml, dir, "dev_hdd0/home/00000002/trophy/NPWR01234_00/TROPCONF.SFM")
    try write(dat(ticks(Date())), dir, "dev_hdd0/home/00000002/trophy/NPWR01234_00/TROPUSR.DAT")
    #expect(try await percent(start: false) == 100)
}

@Test func ps3TrophiesAddedByAnUpdateAreLocked() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    // RPCS3 replaces the list but keeps the TROPUSR.DAT that only knows the first two.
    let grown = String(decoding: xml, as: UTF8.self).replacingOccurrences(
        of: "</trophyconf>", with: #"<trophy id="002" ttype="S" hidden="n"><name>New</name><detail>Added</detail></trophy></trophyconf>"#)
    try write(Data(grown.utf8), folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    let lib = RPCS3Library(directory: dir)
    let provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: root)))
    let p = provider.panel(provider.snapshot())
    #expect(p.state == "matched" && p.achievements.count == 3 && p.achievements.filter(\.unlocked).count == 1)
    #expect(p.achievements.first { $0.title == "New" }?.unlocked == false)
}

@Test func ps3OneUnreadableSetLeavesTheOthers() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    // Never installed, and its archive is damaged.
    try write(Data([0]), root, "TROPDIR/NPWR55555_00/TROPHY.TRP")
    let lib = RPCS3Library(directory: dir)
    let provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: root)))
    let p = provider.panel(provider.snapshot())
    #expect(p.state == "matched" && p.achievements.count == 2 && p.notice?.hasPrefix("1 of this game's 2 trophy sets") == true)

    // Both installed, then one can't be read: it keeps what it last said and the other's trophy still pops up.
    let second = folder.deletingLastPathComponent().appendingPathComponent("NPWR55555_00")
    try write(Data(String(decoding: xml, as: UTF8.self).replacingOccurrences(of: "NPWR01234_00", with: "NPWR55555_00").utf8), second, "TROPCONF.SFM")
    try write(dat(), second, "TROPUSR.DAT")
    let monitor = RPCS3Monitor()
    #expect(await monitor.poll(provider, appid: 4, start: true).panel?.achievements.count == 4)
    try write(Data([0]), second, "TROPUSR.DAT")
    #expect(await monitor.poll(provider, appid: 4, start: false).panel == nil)
    try write(dat(ticks(Date())), folder, "TROPUSR.DAT")
    let change = await monitor.poll(provider, appid: 4, start: false)
    #expect(change.unlocks == ["rpcs3:NPWR01234_00:0"])
    #expect(change.panel?.achievements.count == 4 && change.panel?.notice == nil && change.panel?.achievements.filter(\.unlocked).count == 3)
}

@Test(arguments: [("config/config.yml", 3600.0), ("config/config.yml", -86_400), ("config/custom_configs/config_NPUB12345.yml", 7200)])
func ps3ConsoleClockOffsetStillAnnounces(file: String, offset: Double) async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    try write(Data("System:\n  Console time offset (s): \(Int(offset))\n".utf8), dir, file)
    let lib = RPCS3Library(directory: dir)
    let provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: root)))
    let monitor = RPCS3Monitor()
    _ = await monitor.poll(provider, appid: 5, start: true)
    try write(dat(ticks(Date(timeIntervalSinceNow: offset))), folder, "TROPUSR.DAT")
    #expect(await monitor.poll(provider, appid: 5, start: false).unlocks == ["rpcs3:NPWR01234_00:0"])
}

@Test func ps3TheFirstArgumentIsTheGame() {
    for (options, game) in [
        ("--no-gui \"%RPCS3_GAMEID%:BLUS12345\" --game-screen 1", "%RPCS3_GAMEID%:BLUS12345"),
        ("--style fusion --hidpi 1 /games/Folder", "/games/Folder"),
        ("--no-gui /games/Folder level.bin", "/games/Folder"),
    ] {
        #expect(EmulatorLaunch.parse(exe: "/usr/bin/rpcs3", launchOptions: options)?.romPath == game)
    }
}

@Test func ps3PanelForRPCS3ItselfDiscImagesAndLauncherScripts() async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    let icon = Data([137, 80, 78, 71, 13, 10, 26, 10])
    try write(icon, root, "ICON0.PNG")
    let exe = dir.appendingPathComponent("rpcs3.exe").path
    let found = Installed(emulators: [.rpcs3: Launcher(exe: exe)], coresDirectories: [])
    let bridge = BridgeHandler(services: { nil }, actions: .init(), push: { _ in }, installed: { found }, folderFile: dir.appendingPathComponent("app/rom-folder.txt"))
    func panel(_ exe: String, _ options: String) async throws -> PanelPayload {
        let shortcut = ShortcutInfo(appid: 7, name: "PS3", exe: exe, launchOptions: options)
        return try JSONDecoder().decode(PanelPayload.self, from: try await bridge.handle(method: "getPanel", params: JSONEncoder().encode(["shortcut": shortcut])))
    }
    #expect(try await panel("\"\(exe)\"", "").state == "hidden")
    #expect(try await panel("\"\(exe)\"", "--no-gui \"\(dir.path)/Game.iso\"").message?.contains("disc image") == true)
    #if os(Windows)
    // EmuDeck starts its own script, which says nothing about where RPCS3 is.
    let shell = #""C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe""#, script = #"C:\Emulation\tools\launchers\rpcs3.ps1"#
    for options in ["-File \"\(script)\" \"\(root.path)\"", "-Command \"& {\(script) '\(root.path)'}\""] {
        #expect(try await panel(shell, options).summary?.percent == 50)
    }
    #expect(RPCS3Library.defaultDirectory(exe: shell.replacingOccurrences(of: "\"", with: "")) == nil)
    #endif

    // The scan names the icon; only a PS3 icon file is read for it.
    _ = try await bridge.configurePS3(.init(directory: dir.path))
    // The page asks without the pictures first, and compares that with what it already shows.
    let game = ShortcutInfo(appid: 7, name: "PS3", exe: exe, launchOptions: "--no-gui \"\(root.path)\"")
    let shortcut = String(decoding: try JSONEncoder().encode(game), as: UTF8.self)
    func asked(_ options: String) async throws -> PanelPayload {
        try JSONDecoder().decode(PanelPayload.self, from: try await bridge.handle(method: "getPanel", params: Data("{\"shortcut\":\(shortcut)\(options)}".utf8)))
    }
    let quick = try await asked(",\"artwork\":false"), whole = try await asked("")
    #expect(whole.game?.iconURL.hasPrefix("data:image/png") == true)
    #expect(quick.game?.iconURL == "")
    #expect(quick.summary?.percent == 50 && quick.achievements.map(\.title) == whole.achievements.map(\.title))
    // A page with nothing to show yet gets the pictures it shows first along with the quick answer: no generic ones in their place.
    #expect(quick.achievements.allSatisfy { $0.badgeURL.isEmpty })
    let rows = (0..<30).map { "<trophy id=\"\($0)\" hidden=\"\($0 == 29 ? "yes" : "no")\" ttype=\"B\"><name>T\($0)</name><detail>D</detail></trophy>" }.joined()
    try write(Data("<trophyconf><npcommid>NPWR01234_00</npcommid><title-name>G</title-name>\(rows)</trophyconf>".utf8), folder, "TROPCONF.SFM")
    for i in 0..<30 { try write(icon, folder, String(format: "TROP%03d.PNG", i)) }
    let first = try await asked(",\"artwork\":false,\"first\":true"), all = try await asked("")
    #expect(all.achievements.count == 30 && all.achievements.allSatisfy { !$0.badgeURL.isEmpty })
    let unlocked = first.achievements.filter(\.unlocked), locked = first.achievements.filter { !$0.unlocked }
    #expect(!unlocked.isEmpty && unlocked.allSatisfy { !$0.badgeURL.isEmpty })
    #expect(locked.prefix(10).allSatisfy { !$0.badgeURL.isEmpty } && locked.dropFirst(10).allSatisfy { $0.badgeURL.isEmpty })
    let path = try #require(bridge.ps3Rows(found, folders: [], shortcuts: []).first?.iconPath)
    #expect(bridge.ps3Icon(path) == "data:image/png;base64," + icon.base64EncodedString())
    try write(icon, dir, "private.png")
    #expect(bridge.ps3Icon(dir.appendingPathComponent("private.png").path) == nil)
}

private let png = Data([137, 80, 78, 71, 13, 10, 26, 10])

/// The files of a disc game. Its 70 others make the folder's list longer than a sector.
private func disc(trophies: Data = trp()) -> [String: Data] {
    var files = ["PS3_DISC.SFB": Data([1]), "PS3_GAME/PARAM.SFO": sfo("DG", "BLUS12345"), "PS3_GAME/ICON0.PNG": png,
                 "PS3_GAME/USRDIR/EBOOT.BIN": Data([1]), "PS3_GAME/TROPDIR/NPWR01234_00/TROPHY.TRP": trophies]
    for i in 10..<80 { files["PS3_GAME/FILLER\(i).DAT"] = Data([1]) }
    return files
}

@Test(arguments: [false, true]) func ps3DiscImagesAreGames(long: Bool) async throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    // As people keep them: beside other consoles' images, in a folder whose name ends in .iso too.
    let roms = dir.appendingPathComponent("roms"), path = "My.iso/Razor's Edge (USA) (En,Ja).iso"
    try write(iso(disc(), long: long), roms, path)
    try write(iso(["SYSTEM.CNF": Data([1])]), roms, "Other console.iso")
    let image = roms.appendingPathComponent(path)
    let lib = RPCS3Library(directory: dir)
    #expect(lib.discover(folders: [roms]).map(\.serial) == ["BLUS12345"])
    // Images placed inside another console's folder (e.g. ps2/) are skipped during PS3 discovery.
    let otherConsole = dir.appendingPathComponent("other-console")
    try write(iso(disc(), long: long), otherConsole, "ps2/NotPS3.iso")
    #expect(lib.discover(folders: [otherConsole]).isEmpty)
    try write(Data("BLUS12345: \(image.path)\n".utf8), dir, "config/games.yml")
    #expect(RPCS3Library(directory: dir).resolve("%RPCS3_GAMEID%:BLUS12345")?.boot.path == image.path)

    let game = try #require(lib.resolve(image.path)), provider = RPCS3Trophies(library: lib, game: game)
    #expect(provider.panel(provider.snapshot()).summary?.text == "0/2 trophies (0%)")
    #expect(provider.panel(provider.snapshot()).game?.iconURL.hasPrefix("data:image/png") == true)
    let folder = lib.trophies.appendingPathComponent("NPWR01234_00")
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    #expect(provider.panel(provider.snapshot()).summary?.percent == 50)

    let exe = dir.appendingPathComponent("rpcs3.exe").path
    let found = Installed(emulators: [.rpcs3: Launcher(exe: exe)], coresDirectories: [])
    let bridge = BridgeHandler(services: { nil }, actions: .init(), push: { _ in }, installed: { found }, folderFile: dir.appendingPathComponent("app/rom-folder.txt"))
    _ = try await bridge.configurePS3(.init(directory: dir.path))
    let row = try #require(bridge.ps3Rows(found, folders: [], shortcuts: []).first)
    let added = try #require(row.shortcut)
    #expect(added.launchOptions.hasSuffix(".iso\""))
    #expect(bridge.ps3Icon(try #require(row.iconPath)) == PS3File.png(png))
    let line = BridgeHandler.ShortcutLine(exe: added.exe, launchOptions: added.launchOptions, appid: 9, name: "Mine")
    #expect(bridge.ps3Rows(found, folders: [], shortcuts: [line]).first?.appid == 9)
    // Listed once: not again as a ROM of an unknown console.
    let items = Scanner(installed: found, hasher: RomHasher()).scan(folder: roms, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:])
    #expect(items.map(\.title) == ["Other console"])
}

@Test func ps3DamagedAndEncryptedDiscImages() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let lib = RPCS3Library(directory: dir), file = dir.appendingPathComponent("Game.iso"), whole = iso(disc())
    // The folder lists come last: every cut loses some of them.
    for size in stride(from: 0, to: whole.count, by: 2048) {
        try whole.prefix(size).write(to: file)
        #expect(lib.game(at: file) == nil)
    }
    // A folder that contains itself, or a file past the end, is only looked at as far as the path goes.
    var broken = whole
    broken.put(16 * 2048 + 156 + 2, 0xffff_ffff, little: true)
    try broken.write(to: file)
    #expect(lib.game(at: file) == nil)

    // An encrypted image still names its trophy set. RPCS3, which has the key, installs the rest.
    try iso(disc(trophies: Data(repeating: 7, count: 4096))).write(to: file)
    let provider = RPCS3Trophies(library: lib, game: try #require(lib.game(at: file)))
    #expect(provider.panel(provider.snapshot()).state == "error")
    let folder = lib.trophies.appendingPathComponent("NPWR01234_00")
    try write(xml, folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    #expect(provider.panel(provider.snapshot()).summary?.percent == 50)
}

/// Random damage to each kind of file: whatever is read from it, the app goes on.
@Test func ps3DamagedFilesNeverStopTheApp() throws {
    var seed: UInt64 = 0x5EED
    func random(_ n: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) % n }
    func damaged(_ data: Data, in range: Range<Int>) -> Data {
        var data = data
        for _ in 0...random(4) { data[range.lowerBound + random(range.count)] = [0, 1, 2, 0x7f, 0x80, 0xff, UInt8(random(256))][random(7)] }
        return random(8) == 0 ? data.prefix(random(data.count)) + Data() : data
    }
    for _ in 0..<20_000 {
        _ = PS3File.sfo(damaged(sfo("DG", "BLUS12345"), in: 0..<256))
        _ = PS3File.states(damaged(dat(), in: 0..<0x130))
        _ = PS3File.Archive(damaged(trp(), in: 0..<128))?["TROP_01.SFM"]
    }
    for _ in 0..<2_000 { _ = TrophyMetadata.parse(damaged(xml, in: 0..<xml.count)) }

    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let lib = RPCS3Library(directory: dir), file = dir.appendingPathComponent("Game.iso"), whole = iso(disc(), long: true)
    // Its folder lists: the names, places and sizes everything else is found by.
    let lists = (whole.count - 14 * 2048)..<whole.count
    for i in 0..<300 {
        try damaged(whole, in: i % 3 == 0 ? (16 * 2048)..<(18 * 2048) : lists).write(to: file)
        if let game = lib.game(at: file) { _ = RPCS3Trophies(library: lib, game: game).panel(RPCS3Trophies(library: lib, game: game).snapshot()) }
    }
}

@Test func ps3RarityFindsAGameByItsTrophies() throws {
    func entries(_ names: [String]) -> [TrophyMetadata.Entry] {
        names.enumerated().map { .init(id: $0.offset, grade: "Bronze", hidden: false, group: nil, name: $0.element) }
    }
    func list(_ sets: [[(String, UInt8)]]) -> Data {
        sets.reduce(into: Data()) { data, set in
            data += [UInt8(set.count), 0]
            for (name, percent) in set {
                let f = RPCS3Rarity.fingerprint(name)
                data += [UInt8(truncatingIfNeeded: f), UInt8(truncatingIfNeeded: f >> 8), UInt8(truncatingIfNeeded: f >> 16), UInt8(f >> 24), percent]
            }
        }
    }
    let sequel = ["Two", "Three", "Six", "Seven", "Eight", "Nine"].map { ($0, UInt8(51)) }, episode = ["A", "B", "C", "D"].map { ($0, UInt8(20)) }
    let bytes = list([[("All Done!", 4), ("Two", 50), ("Three", 60), ("Four", 70), ("Five", 0)], sequel, sequel.map { ($0.0, 9) },
                      sequel.dropLast() + [("Eleven", 255)], episode + (0..<30).map { ("Other \($0)", 7) }, episode + [("Finale", 8)]])
    let rarity = RPCS3Rarity(bytes)
    #expect(rarity.percents(entries(["all done", "TWO", "Three™", "Four", "New"])) == [0: 4, 1: 50, 2: 60, 3: 70])  // one the list doesn't have
    #expect(rarity.percents(entries(["All done", "Two", "Three", "New", "Newer"])).isEmpty)                         // too few to be sure
    #expect(rarity.percents(entries(sequel.map(\.0))) == [0: 51, 1: 51, 2: 51, 3: 51, 4: 51, 5: 51])                // more players come first
    #expect(rarity.percents(entries(sequel.dropLast().map(\.0) + ["Eleven"])) == [0: 51, 1: 51, 2: 51, 3: 51, 4: 51])
    #expect(rarity.percents(entries(episode.map(\.0) + ["Finale"])) == [0: 20, 1: 20, 2: 20, 3: 20, 4: 8])         // not the collection's
    #expect(RPCS3Rarity(list([episode + (0..<30).map { ("Other \($0)", 7) }])).percents(entries(episode.map(\.0))).isEmpty)
    #expect(rarity.percents(entries(["Two"])).isEmpty && rarity.percents([]).isEmpty)
    // Last year's game has these trophies too, but this year's own set says that nobody knows.
    #expect(RPCS3Rarity(list([sequel, sequel.dropLast().map { ($0.0, 255) } + [("Eleven", 255)]])).percents(entries(sequel.dropLast().map(\.0) + ["Eleven"])).isEmpty)
    for n in 0..<bytes.count { _ = RPCS3Rarity(bytes.prefix(n)) }
    // What the script and the app make of a name has to agree.
    #expect(RPCS3Rarity.fingerprint("Étoile 星 – It's 1!") == 0x2ADFB402)
    #expect(RPCS3Rarity.text(0) == "Under 1% of players have this trophy (estimate)")
}

@Test func ps3PanelsShowEstimatedRarity() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (root, folder) = try installed(in: dir)
    // Ninja Gaiden 3: Razor's Edge's first trophies, then in another language with the English names next to them.
    let names = ["Master of the Secret Arts", "Falcon Dive", "Sliding", "Flying Bird Flip", "Kunai Climb", "Wall Run",
                 "Izuna Drop", "Obliteration Technique", "Ultimate Technique", "Ninpo Master", "Steel on Bone",
                 "Steel on Steel", "The Grip of Murder", "Bumpy Ride", "Cooperation", "Antediluvian Slumber",
                 "The Great Escape", "The Karma of a Shinobi", "Waiting", "On Your Own", "Advent of the Goddess", "Shinobi",
                 "Mentor", "Master Ninja"]
    func set(_ names: [String]) -> Data {
        Data(("<trophyconf><npcommid>NPWR01234_00</npcommid>" + names.enumerated().map { "<trophy id=\"\($0.offset)\" ttype=\"B\" hidden=\"n\"><name>\($0.element)</name><detail>-</detail></trophy>" }.joined() + "</trophyconf>").utf8)
    }
    try write(set(names), folder, "TROPCONF.SFM")
    try write(dat(), folder, "TROPUSR.DAT")
    let library = RPCS3Library(directory: dir), game = try #require(library.game(at: root))
    func rows() -> [PanelPayload.Row] {
        let source = RPCS3Trophies(library: library, game: game)
        return source.panel(source.snapshot()).achievements.sorted { Int($0.localID!.split(separator: ":")[2])! < Int($1.localID!.split(separator: ":")[2])! }
    }
    let english = rows()
    #expect(english.count == names.count && english.allSatisfy { $0.rarity != nil })
    #expect((english[0].rarity ?? 99) < 10 && (english[1].rarity ?? 0) > 50)
    #expect(english[0].rarityText == RPCS3Rarity.text(Int(english[0].rarity!)))
    try write(set(names.indices.map { "Trophäe \($0)" }), folder, "TROP_\(library.language).SFM")
    #expect(rows().map(\.rarity) == english.map(\.rarity) && rows()[0].title == "Trophäe 0")
    try write(xml, folder, "TROPCONF.SFM")
    #expect(rows().allSatisfy { $0.rarity == nil && $0.rarityText == nil })
    // RPCS3 installs only its own language's list, as TROPCONF.SFM. The English one stays in the game.
    for name in ["TROP.SFM", "TROPCONF.SFM"] {
        try write(trp(name, set(names)), root, "TROPDIR/NPWR01234_00/TROPHY.TRP")
        #expect(rows().map(\.rarity) == english.map(\.rarity))
    }
}
