import Foundation
import Testing
@testable import RACore

struct PathHasher: Fingerprinting {
    var byFile: [String: [ConsoleHash]]
    func fingerprint(romPath: String, consoleId: Int) -> HashResult { .unsupportedFormat }
    func allFingerprints(romPath: String) -> [ConsoleHash] { byFile[(romPath as NSString).lastPathComponent] ?? [] }
}

func touch(_ root: URL, _ rel: String) {
    let url = root.appendingPathComponent(rel)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Retry: on Windows a just-created file can be briefly locked (virus scanner), and a failed create would otherwise go unnoticed.
    var failure: Error?
    for _ in 0..<40 where !FileManager.default.fileExists(atPath: url.path) {
        do { try Data([0]).write(to: url) } catch { failure = error; Thread.sleep(forTimeInterval: 0.05) }
    }
    precondition(FileManager.default.fileExists(atPath: url.path), "could not create \(url.path): \(String(describing: failure))")
}

func installed(cores: [String]) -> Installed {
    let dir = tempDir()
    for c in cores { touch(dir, "\(c)_libretro.\(Installed.coreExtension)") }
    return Installed(emulators: [.retroarch: Launcher(exe: "/A/RetroArch"), .duckstation: Launcher(exe: "/A/DuckStation")], coresDirectories: [dir])
}

@Test func scansFolderTree() {
    let root = tempDir()
    for f in ["snes/Super Mario World (USA).sfc", "misc/game.gbc", "psx/FF7/FF7 (Disc 1).cue", "psx/FF7/FF7 (Disc 1).bin", "psx/FF7/FF7.m3u", "notes.txt"] {
        touch(root, f)
    }
    let scanner = Scanner(installed: installed(cores: ["snes9x", "gambatte"]), hasher: PathHasher(byFile: ["game.gbc": [ConsoleHash(consoleId: 6, hash: "h")]]))
    let items = scanner.scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:]).sorted { $0.title < $1.title }
    #expect(items.count == 3)
    let smw = items.first { $0.title == "Super Mario World" }, gbc = items.first { $0.title == "game" }, ff7 = items.first { $0.title == "FF7" }
    #expect(smw?.consoleId == 3 && smw?.emulator == .retroarch && smw?.status == .ready)
    #expect(smw?.coreFile?.hasSuffix("/snes9x_libretro.\(Installed.coreExtension)") == true)
    #expect(gbc?.consoleId == 6 && gbc?.emulator == .retroarch && gbc?.coreFile?.hasSuffix("/gambatte_libretro.\(Installed.coreExtension)") == true,
            "gbc: \(String(describing: gbc)); root: \(root.path); items: \(items.map(\.romPath))")
    #expect(ff7?.consoleId == 12 && ff7?.emulator == .duckstation && ff7?.status == .ready)
}

@Test func existingPathIsAlreadyInSteam() {
    let root = tempDir()
    touch(root, "snes/a.sfc")
    let path = root.appendingPathComponent("snes/a.sfc").path
    let items = Scanner(installed: installed(cores: ["snes9x"]), hasher: PathHasher(byFile: [:]))
        .scan(folder: root, existingRomPaths: [path], consoleOverrides: [:], emulatorOverrides: [:])
    #expect(items.first?.status == .alreadyInSteam)
}

@Test func ambiguousFileAsksForConsole() {
    let root = tempDir()
    touch(root, "misc/game.bin")
    let hasher = PathHasher(byFile: ["game.bin": [ConsoleHash(consoleId: 1, hash: "a"), ConsoleHash(consoleId: 12, hash: "b")]])
    let scanner = Scanner(installed: installed(cores: ["genesis_plus_gx"]), hasher: hasher)
    #expect(scanner.scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:]).first?.status == .chooseConsole)
    let fixed = scanner.scan(folder: root, existingRomPaths: [], consoleOverrides: [root.appendingPathComponent("misc").path: 1], emulatorOverrides: [:])
    #expect(fixed.first?.consoleId == 1)
    #expect(fixed.first?.status == .ready)
}

@Test func missingCoreNamesIt() {
    let root = tempDir()
    touch(root, "n64/game.z64")
    let items = Scanner(installed: installed(cores: []), hasher: PathHasher(byFile: [:]))
        .scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:])
    #expect(items.first?.status == .noEmulator("In RetroArch, open Online Updater → Core Downloader and get mupen64plus_next."))
}

@Test func shortcutLaunchOptions() {
    let inst = installed(cores: ["snes9x"])
    let item = ScanItem(romPath: "/r/snes/Super Mario World (USA).sfc", title: "Super Mario World", consoleId: 3, emulator: .retroarch,
                        coreFile: inst.coresDirectories[0].appendingPathComponent("snes9x_libretro.dylib").path, status: .ready)
    let s = Scanner.shortcut(for: item, installed: inst, wrapInArch: true)
    // Steam on macOS launches games as x86_64; arch -arm64 keeps emulators native so arm64 cores load.
    #expect(s.exe == "\"/usr/bin/arch\"")
    #expect(s.launchOptions.hasPrefix("-arm64 -x86_64 -e DYLD_INSERT_LIBRARIES=\""))
    // What earlier versions wrote is still recognized.
    let old = s.launchOptions.replacingOccurrences(of: "-arm64 -x86_64 -e", with: "-arm64 /usr/bin/env")
    #expect(EmulatorLaunch.parse(exe: s.exe, launchOptions: old) == EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions))
    #if os(Windows)
    let expectedCore = Scanner.windowsCommandLinePath(item.coreFile!)
    #else
    let expectedCore = item.coreFile!
    #endif
    #expect(s.launchOptions.hasSuffix("gameoverlayrenderer.dylib\" \"/A/RetroArch\" -f -L \"\(expectedCore)\" \"/r/snes/Super Mario World (USA).sfc\""))
    #expect(EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions)?.romPath == "/r/snes/Super Mario World (USA).sfc")
    #expect(s.bundle == "/A/RetroArch")
    #expect(s.name == "Super Mario World")
}

@Test func windowsPathConversionPreservesUnixPaths() {
    #expect(Scanner.windowsCommandLinePath("D:/ROMs/ps2/Silent Hill 2 (USA).chd") == #"D:\ROMs\ps2\Silent Hill 2 (USA).chd"#)
    #expect(Scanner.windowsCommandLinePath("/r/snes/Super Mario World (USA).sfc") == "/r/snes/Super Mario World (USA).sfc")
    #expect(Scanner.windowsCommandLinePath("//server/roms/The Getaway.chd") == #"\\server\roms\The Getaway.chd"#)
}

@Test func shortcutWithoutArch() {
    let inst = Installed(emulators: [.retroarch: Launcher(exe: "/usr/bin/flatpak", args: "run org.libretro.RetroArch")], coresDirectories: [tempDir()])
    let item = ScanItem(romPath: "/r/nes/a.nes", title: "a", consoleId: 7, emulator: .retroarch, coreFile: "/c/mesen_libretro.so", status: .ready)
    let s = Scanner.shortcut(for: item, installed: inst, wrapInArch: false)
    #expect(s.exe == "\"/usr/bin/flatpak\"")
    #expect(s.launchOptions == "run org.libretro.RetroArch -f -L \"/c/mesen_libretro.so\" \"/r/nes/a.nes\"")
    #expect(s.startDir == "\"/usr/bin/\"" && s.bundle == "/usr/bin/flatpak")
    // The shortcut reads back as the same emulator, core and ROM.
    #expect(EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions) == EmulatorLaunch(emulator: .retroarch, coreFile: "/c/mesen_libretro.so", romPath: "/r/nes/a.nes"))
}

@Test func defaultFolderFindsEmuDeckOnTheSDCard() {
    let home = tempDir(), sd = tempDir().appendingPathComponent("Emulation/roms")
    touch(home, ".config/EmuDeck/settings.sh")
    try! "emulationPath=~/Emulation\nromsPath=~/Emulation/roms\nromsPath=\"\(sd.path)\"\n".write(to: home.appendingPathComponent(".config/EmuDeck/settings.sh"), atomically: true, encoding: .utf8)
    #expect(Scanner.defaultFolder(home: home).path == home.appendingPathComponent("ROMs").path)  // the setting's folder doesn't exist yet
    try! FileManager.default.removeItem(at: home.appendingPathComponent("ROMs"))
    try! FileManager.default.createDirectory(at: sd, withIntermediateDirectories: true)
    #expect(Scanner.defaultFolder(home: home).path == sd.path)
    #expect(Scanner.emuDeckRomsPath(settings: "romsPath=$HOME/Emulation/roms", home: "/home/deck") == "/home/deck/Emulation/roms")
}

#if os(Windows)
@Test func ps2ShortcutUsesNativeWindowsRomPath() {
    let inst = Installed(emulators: [.pcsx2: Launcher(exe: #"C:\Program Files\PCSX2\pcsx2-qt.exe"#)], coresDirectories: [tempDir()])
    let item = ScanItem(romPath: "D:/ROMs/ps2/Silent Hill 2 (USA).chd", title: "Silent Hill 2", consoleId: 21,
                        emulator: .pcsx2, coreFile: nil, status: .ready)
    let shortcut = Scanner.shortcut(for: item, installed: inst)
    #expect(shortcut.launchOptions == #"-batch -- "D:\ROMs\ps2\Silent Hill 2 (USA).chd""#)
    #expect(EmulatorLaunch.parse(exe: shortcut.exe, launchOptions: shortcut.launchOptions)?.romPath == #"D:\ROMs\ps2\Silent Hill 2 (USA).chd"#)
}

@Test func steamLibrariesComeFromLibraryFolders() throws {
    let steam = tempDir()
    try FileManager.default.createDirectory(at: steam.appendingPathComponent("steamapps"), withIntermediateDirectories: true)
    let vdf = "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"C:\\\\Program Files (x86)\\\\Steam\"\n\t}\n\t\"1\"\n\t{\n\t\t\"path\"\t\t\"D:\\\\SteamLibrary\"\n\t}\n}\n"
    try vdf.write(to: steam.appendingPathComponent("steamapps/libraryfolders.vdf"), atomically: true, encoding: .utf8)
    let libs = Installed.steamLibraries(steamFolder: steam.path.replacingOccurrences(of: "/", with: "\\"))
    #expect(libs.count == 3 && libs.last == "D:\\SteamLibrary")
}

@Test func windowsInstallDirsCoverSteamAndDolphin() {
    let env = ["ProgramFiles": "C:\\Program Files", "ProgramFiles(x86)": "C:\\Program Files (x86)", "LOCALAPPDATA": "C:\\Users\\u\\AppData\\Local", "USERPROFILE": "C:\\Users\\u"]
    let ra = Installed.windowsInstallDirs(for: .retroarch, env: env, steamLibraries: ["D:\\SteamLibrary"])
    #expect(ra.contains("D:\\SteamLibrary\\steamapps\\common\\RetroArch") && ra.contains("C:\\RetroArch-Win64") && ra.contains("C:\\Program Files (x86)\\RetroArch"))
    let dolphin = Installed.windowsInstallDirs(for: .dolphin, env: env, steamLibraries: [])
    #expect(dolphin.contains("C:\\Program Files\\Dolphin-x64") && dolphin.contains("C:\\Users\\u\\scoop\\apps\\dolphin\\current"))
    // EmuDeck for Windows keeps its emulators in %APPDATA%\emudeck\Emulators.
    let emudeck = env.merging(["APPDATA": "C:\\Users\\u\\AppData\\Roaming"]) { $1 }, root = "C:\\Users\\u\\AppData\\Roaming\\emudeck\\Emulators\\"
    #expect(Installed.windowsInstallDirs(for: .duckstation, env: emudeck, steamLibraries: []).contains(root + "DuckStation"))
    #expect(Installed.windowsInstallDirs(for: .pcsx2, env: emudeck, steamLibraries: []).contains(root + "PCSX2-Qt"))
    #expect(Installed.windowsInstallDirs(for: .ppsspp, env: emudeck, steamLibraries: []).contains(root + "PPSSPP"))
}
#endif

// A recognised PS2 folder with a CHD must not invoke the hasher or read its data.
@Test func scansPS2CHDFromFolderWithoutHashing() {
    let root = tempDir()
    touch(root, "ps2/Silent Hill 2.chd")
    let inst = Installed(emulators: [.pcsx2: Launcher(exe: "/portable/PCSX2/pcsx2-qt.exe")], coresDirectories: [tempDir()])
    let items = Scanner(installed: inst, hasher: PathHasher(byFile: [:]))
        .scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:])
    #expect(items.count == 1)
    #expect(items.first?.consoleId == 21)
    #expect(items.first?.emulator == .pcsx2)
    #expect(items.first?.status == .ready)
}

// Wii and GameCube run on Dolphin or RetroArch's Dolphin core, whichever is there; Dolphin wins when both are.
@Test func wiiUsesEitherDolphinOrRetroArch() {
    let root = tempDir()
    touch(root, "wii/game.rvz")
    let scan = { (emulators: [Emulator], cores: [String], overrides: [Int: Emulator]) -> ScanItem? in
        let inst = installed(cores: cores)
        let found = Installed(emulators: Dictionary(uniqueKeysWithValues: emulators.map { ($0, Launcher(exe: "/A/\($0.displayName)")) }), coresDirectories: inst.coresDirectories)
        return Scanner(installed: found, hasher: PathHasher(byFile: [:]))
            .scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: overrides).first
    }
    let retroarch = scan([.retroarch], ["dolphin"], [:])
    #expect(retroarch?.emulator == .retroarch && retroarch?.status == .ready)
    #expect(retroarch?.coreFile?.hasSuffix("/dolphin_libretro.\(Installed.coreExtension)") == true)
    #expect(scan([.dolphin, .retroarch], ["dolphin"], [:])?.emulator == .dolphin)
    #expect(scan([.dolphin, .retroarch], ["dolphin"], [19: .retroarch])?.emulator == .retroarch)
    #expect(scan([.retroarch], [], [:])?.status == .noEmulator("In RetroArch, open Online Updater → Core Downloader and get dolphin, or install Dolphin."))
    #expect(scan([], [], [:])?.status == .noEmulator("Install Dolphin or RetroArch."))
}

// Every console offers each emulator that can run it, not just the default.
@Test func everyConsoleOffersAllItsEmulators() {
    #expect(EmulatorPreference.order(for: 12) == [.duckstation, .retroarch])
    #expect(EmulatorPreference.order(for: 21) == [.pcsx2, .retroarch])
    #expect(EmulatorPreference.order(for: 41) == [.ppsspp, .retroarch])
    #expect(EmulatorPreference.order(for: 16) == [.dolphin, .retroarch])
    #expect(EmulatorPreference.order(for: 19) == [.dolphin, .retroarch])
    #expect(EmulatorPreference.order(for: 40) == [.flycast, .retroarch])
    #expect(EmulatorPreference.order(for: 27) == [.retroarch, .flycast])
    for gameBoy in [4, 5, 6] { #expect(EmulatorPreference.order(for: gameBoy) == [.retroarch, .skyemu]) }
    #expect(EmulatorPreference.order(for: 3) == [.retroarch])
}

@Test func libretroDirectoryFromConfig() {
    let cfg = URL(fileURLWithPath: "/cfg"), home = URL(fileURLWithPath: "/home/me")
    let dir = { (text: String) in Installed.libretroDirectory(config: text, configFolder: cfg, home: home)?.path }
    #expect(dir("video_fullscreen = \"true\"\nlibretro_directory = \"/opt/cores\"\n") == "/opt/cores")
    #expect(dir("libretro_directory = \"~/Library/Application Support/RetroArch/cores\"") == "/home/me/Library/Application Support/RetroArch/cores")
    #expect(dir("libretro_directory = \":/cores\"") == "/cfg/cores")
    #expect(dir("libretro_directory = \"default\"") == nil)
    #expect(dir("video_fullscreen = \"true\"") == nil)
}

@Test func coreIsFoundInALaterDirectory() {
    let first = tempDir(), second = tempDir()
    touch(second, "snes9x_libretro.\(Installed.coreExtension)")
    let inst = Installed(emulators: [.retroarch: Launcher(exe: "/A/RetroArch")], coresDirectories: [first, second])
    #expect(inst.core(for: Consoles.byID(3)!) == second.appendingPathComponent("snes9x_libretro.\(Installed.coreExtension)").path)
}

@Test func ps2RunsOnRetroArchWithoutPCSX2() {
    let root = tempDir()
    touch(root, "ps2/game.iso")
    let item = Scanner(installed: installed(cores: ["pcsx2"]), hasher: PathHasher(byFile: [:]))
        .scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:]).first
    #expect(item?.emulator == .retroarch && item?.status == .ready)
}

@Test func m3uHidesOnlyListedDiscsAndTheirTracks() throws {
    let root = tempDir()
    let psx = root.appendingPathComponent("psx")
    try FileManager.default.createDirectory(at: psx, withIntermediateDirectories: true)
    try "FF7 (Disc 1).cue\nFF7 (Disc 2).cue\n".write(to: psx.appendingPathComponent("FF7.m3u"), atomically: true, encoding: .utf8)
    try "FILE \"FF7 (Disc 1).bin\" BINARY\n  TRACK 01 MODE2/2352\n".write(to: psx.appendingPathComponent("FF7 (Disc 1).cue"), atomically: true, encoding: .utf8)
    try "FILE \"FF7 (Disc 2).bin\" BINARY\n  TRACK 01 MODE2/2352\n".write(to: psx.appendingPathComponent("FF7 (Disc 2).cue"), atomically: true, encoding: .utf8)
    touch(root, "psx/FF7 (Disc 1).bin")
    touch(root, "psx/FF7 (Disc 2).bin")
    touch(root, "psx/Crash Bandicoot.chd")
    try "FILE \"Spyro.bin\" BINARY\n  TRACK 01 MODE2/2352\n".write(to: psx.appendingPathComponent("Spyro.cue"), atomically: true, encoding: .utf8)
    touch(root, "psx/Spyro.bin")

    let scanner = Scanner(installed: installed(cores: []), hasher: PathHasher(byFile: [:]))
    let names = scanner.files(in: root).map { ($0.romPath as NSString).lastPathComponent }.sorted()
    #expect(names == ["Crash Bandicoot.chd", "FF7.m3u", "Spyro.cue"])
}

@Test func cueAndGdiHideOnlyNamedTracksWithFallbackWhenUnreadable() throws {
    let root = tempDir()
    let dc = root.appendingPathComponent("dreamcast")
    try FileManager.default.createDirectory(at: dc, withIntermediateDirectories: true)
    try "2\n1 0 4 2352 \"Sonic (Track 1).bin\" 0\n2 450 0 2352 \"Sonic (Track 2).raw\" 0\n"
        .write(to: dc.appendingPathComponent("Sonic.gdi"), atomically: true, encoding: .utf8)
    touch(root, "dreamcast/Sonic (Track 1).bin")
    touch(root, "dreamcast/Sonic (Track 2).raw")
    touch(root, "dreamcast/Standalone.bin")

    // Unreadable/corrupt cue in another folder falls back to hiding sibling .bin/.raw/.img
    touch(root, "psx/Broken.cue")
    touch(root, "psx/Broken.bin")

    let scanner = Scanner(installed: installed(cores: []), hasher: PathHasher(byFile: [:]))
    let names = scanner.files(in: root).map { ($0.romPath as NSString).lastPathComponent }.sorted()
    #expect(names == ["Broken.cue", "Sonic.gdi", "Standalone.bin"])
}

@Test func m3uHidesCueAndTracksInSubfolder() throws {
    let root = tempDir()
    let psx = root.appendingPathComponent("psx")
    let discs = psx.appendingPathComponent("discs")
    try FileManager.default.createDirectory(at: discs, withIntermediateDirectories: true)
    try "discs/MGS (Disc 1).cue\n".write(to: psx.appendingPathComponent("MGS.m3u"), atomically: true, encoding: .utf8)
    try "FILE \"MGS (Disc 1).bin\" BINARY\n".write(to: discs.appendingPathComponent("MGS (Disc 1).cue"), atomically: true, encoding: .utf8)
    touch(root, "psx/discs/MGS (Disc 1).bin")
    touch(root, "psx/Tekken 3.chd")

    let scanner = Scanner(installed: installed(cores: []), hasher: PathHasher(byFile: [:]))
    let names = scanner.files(in: root).map { ($0.romPath as NSString).lastPathComponent }.sorted()
    #expect(names == ["MGS.m3u", "Tekken 3.chd"])
}

@Test func scannedNamesReadNaturally() {
    let root = tempDir()
    touch(root, "snes/Legend of Zelda, The - A Link to the Past (USA).sfc")
    let items = Scanner(installed: installed(cores: ["snes9x"]), hasher: PathHasher(byFile: [:])).scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:])
    #expect(items.map(\.title) == ["The Legend of Zelda - A Link to the Past"])
}

@Test func playlistsAndHashingAgreeOnDiscs() throws {
    let root = tempDir(), folder = root.appendingPathComponent("discs")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let disc = writeNES(folder, "Game One.nes")
    let scanner = Scanner(installed: installed(cores: []), hasher: RomHasher())
    let playlist = root.appendingPathComponent("Game.m3u")
    for (text, encoding) in [("\u{FEFF}#EXTM3U\r\n\"discs\\Game One.nes\"|Disc 1\r\n", String.Encoding.utf8),
                             ("'\(disc.path)'|first\n", .utf16), ("\(disc.path)\n", .utf8)] {
        try text.write(to: playlist, atomically: true, encoding: encoding)
        #expect(scanner.files(in: root).map(\.romPath) == [playlist.resolvingSymlinksInPath().path])
        #expect(RomHasher().fingerprint(romPath: playlist.path, consoleId: 7) == .hash(md5(payload)))
    }
}

#if !os(Windows)
@Test func symlinkedConsoleFolderKeepsItsNameForMatching() throws {
    let root = tempDir(), sd = tempDir()
    touch(sd, "Game.sfc")
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("snes"), withDestinationURL: sd)
    try FileManager.default.createSymbolicLink(at: sd.appendingPathComponent("loop"), withDestinationURL: root)
    let scanner = Scanner(installed: installed(cores: ["snes9x"]), hasher: PathHasher(byFile: [:]))
    let rows = scanner.scan(folder: root, existingRomPaths: [], consoleOverrides: [:], emulatorOverrides: [:])
    #expect(rows.map(\.consoleId) == [3])
    #expect(rows.map(\.status) == [.ready])
    #expect(rows.map(\.romPath) == [sd.appendingPathComponent("Game.sfc").resolvingSymlinksInPath().path])
}
#endif

@Test func portableRetroArchConfigAndMixedCaseCore() {
    let dir = tempDir()
    let config = "libretro_directory_extra = \"/wrong\"\n  libretro_directory = \":/My Cores\" # removable"
    #expect(Installed.libretroDirectory(config: config, configFolder: dir, home: dir)?.path == dir.appendingPathComponent("My Cores").path)
    #expect(Consoles.forCore(file: #"C:\RetroArch\cores\SNES9X_LIBRETRO.DLL"#).map(\.id).contains(3))
}
