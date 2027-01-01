import Foundation
import Testing
@testable import RACore

// Windows goes by the file name instead of a permission.
#if os(Windows)
private let exe = ".exe"
#else
private let exe = ""
#endif

private func touchExec(_ root: URL, _ rel: String) -> URL {
    touch(root, rel)
    let url = root.appendingPathComponent(rel)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

private func makeApp(_ dir: URL, _ appName: String, exeName: String? = nil) -> URL {
    let app = dir.appendingPathComponent(appName)
    let binary = exeName ?? (appName as NSString).deletingPathExtension
    _ = touchExec(app, "Contents/MacOS/\(binary)")
    return app
}

// MARK: 1. Name matching & ranking

@Test func nameMatchingAcceptsRealEmulatorVariants() {
    // Windows portable and older builds
    #expect(EmulatorLaunch.match(#"C:\Emulators\PCSX2\pcsx2.exe"#) == .pcsx2)
    #expect(EmulatorLaunch.match(#"C:\Emulators\PCSX2\pcsx2-qtx64-avx2.exe"#) == .pcsx2)
    #expect(EmulatorLaunch.match(#"C:\Emulators\PCSX2\pcsx2-qtx64-sse4.exe"#) == .pcsx2)
    #expect(EmulatorLaunch.match(#"D:\Duck\duckstation-qt-x64-ReleaseLTCG-SSE2.exe"#) == .duckstation)
    #expect(EmulatorLaunch.match(#"D:\Duck\duckstation.exe"#) == .duckstation)
    #expect(EmulatorLaunch.match(#"D:\PSP\PPSSPPWindows.exe"#) == .ppsspp)
    #expect(EmulatorLaunch.match(#"D:\PSP\PPSSPPQt.exe"#) == .ppsspp)
    #expect(EmulatorLaunch.match(#"C:\RetroArch\retroarch_angle.exe"#) == .retroarch)
    #expect(EmulatorLaunch.match(#"C:\Dolphin\Dolphin.exe"#) == .dolphin)
    // Linux variants
    #expect(EmulatorLaunch.match("/usr/bin/dolphin-emu-nogui") == .dolphin)
    #expect(EmulatorLaunch.match("/usr/bin/dolphin-emu") == .dolphin)
    #expect(EmulatorLaunch.match("/home/deck/Applications/pcsx2-Qt.AppImage") == .pcsx2)
    #expect(EmulatorLaunch.match("/home/deck/Applications/DuckStation-x64.AppImage") == .duckstation)
    #expect(EmulatorLaunch.match("/home/deck/Applications/Dolphin_Emulator-x86_64.AppImage") == .dolphin)
    // macOS versioned apps and bundles
    #expect(EmulatorLaunch.match("/Applications/PCSX2-v2.2.0.app") == .pcsx2)
    #expect(EmulatorLaunch.match("/Applications/PCSX2-v2.2.0.app/Contents/MacOS/PCSX2") == .pcsx2)
    #expect(EmulatorLaunch.match("/Applications/DuckStation 0.1.app") == .duckstation)
    #expect(EmulatorLaunch.match("/Applications/Dolphin.app") == .dolphin)
    #expect(EmulatorLaunch.match("/Applications/Dolphin.app/Contents/MacOS/Dolphin") == .dolphin)
    // Launchers and Flatpak ids
    #expect(EmulatorLaunch.match("/home/deck/Emulation/tools/launchers/pcsx2-qt.sh") == .pcsx2)
    #expect(EmulatorLaunch.match(#"D:\Emulation\tools\launchers\dolphin.ps1"#) == .dolphin)
    #expect(EmulatorLaunch.match("org.DolphinEmu.dolphin-emu") == .dolphin)
}

@Test func nameMatchingRejectsHelperToolsAndKDEDolphin() {
    #expect(EmulatorLaunch.match(#"C:\Dolphin\DolphinTool.exe"#) == nil)
    #expect(EmulatorLaunch.match("/Applications/Dolphin.app/Contents/MacOS/DolphinTool") == nil)
    #expect(EmulatorLaunch.match(#"C:\PCSX2\updater.exe"#) == nil)
    #expect(EmulatorLaunch.match(#"C:\PCSX2\pcsx2-updater.exe"#) == nil)
    #expect(EmulatorLaunch.match(#"C:\PCSX2\uninstall.exe"#) == nil)
    #expect(EmulatorLaunch.match(#"C:\PCSX2\uninstall-pcsx2.exe"#) == nil)
    #expect(EmulatorLaunch.match("/usr/bin/retroarch-core-info") == nil)
    #expect(EmulatorLaunch.match("/usr/bin/retroarch-cg2glsl") == nil)
    #expect(EmulatorLaunch.match("/usr/bin/dolphin") == nil)
    #expect(EmulatorLaunch.match("dolphin") == nil)
    #expect(EmulatorLaunch.match(#"C:\PCSX2\pcsx2.cfg"#) == nil)
    #expect(EmulatorLaunch.match("/usr/bin/pcsx2.debug") == nil)
}

@Test func bestMatchRanksDeterministically() {
    // Exact binaryNames beats other matching builds
    #expect(EmulatorFinder.bestMatch(for: .pcsx2, in: ["pcsx2-qtx64-avx2.exe", "pcsx2.exe", "pcsx2-qt.exe"]) == "pcsx2-qt.exe")
    // Qt/GUI beats nogui
    #expect(EmulatorFinder.bestMatch(for: .duckstation, in: ["duckstation-nogui-x64-ReleaseLTCG.exe", "duckstation-qt-x64-ReleaseLTCG-SSE2.exe"]) == "duckstation-qt-x64-ReleaseLTCG-SSE2.exe")
    #expect(EmulatorFinder.bestMatch(for: .dolphin, in: ["dolphin-emu-nogui", "dolphin-emu-qt"]) == "dolphin-emu-qt")
    // avx2 beats sse4 and sse2
    #expect(EmulatorFinder.bestMatch(for: .pcsx2, in: ["pcsx2-qtx64-sse4.exe", "pcsx2-qtx64-sse2.exe", "pcsx2-qtx64-avx2.exe"]) == "pcsx2-qtx64-avx2.exe")
    #expect(EmulatorFinder.bestMatch(for: .pcsx2, in: ["pcsx2-qtx64-sse2.exe", "pcsx2-qtx64-sse4.exe"]) == "pcsx2-qtx64-sse4.exe")
    // Ignores helper tools
    #expect(EmulatorFinder.bestMatch(for: .dolphin, in: ["DolphinTool.exe", "Updater.exe", "Dolphin.exe"]) == "Dolphin.exe")
}

// MARK: 2. Cross-platform detection

@Test func detectsWindowsPortableAndPrefixedFolders() {
    let root = tempDir()
    let driveD = root.appendingPathComponent("DriveD")
    let profile = root.appendingPathComponent("UserProfile")
    let programFiles = root.appendingPathComponent("ProgramFiles")
    let localAppData = root.appendingPathComponent("LocalAppData")
    let appData = root.appendingPathComponent("AppData")
    let steamLib = root.appendingPathComponent("SteamLib")

    // Drive root portable folder with older pcsx2.exe
    touch(driveD, "PCSX2 v2.0/pcsx2.exe")
    touch(driveD, "PCSX2 v2.0/updater.exe")
    // Downloads folder with versioned duckstation folder
    touch(profile, "Downloads/duckstation-windows-x64-release/duckstation-qt-x64-ReleaseLTCG-SSE2.exe")
    // Drive Emulators folder with PPSSPP
    touch(driveD, "Emulators/PPSSPP/PPSSPPWindows.exe")
    // RetroBat folder with Dolphin (and DolphinTool alongside)
    touch(driveD, "RetroBat/emulators/Dolphin-x64/DolphinTool.exe")
    touch(driveD, "RetroBat/emulators/Dolphin-x64/Dolphin.exe")
    // LaunchBox folder with Flycast
    touch(driveD, "LaunchBox/Emulators/Flycast 2.3/flycast.exe")
    // Steam library from custom path with RetroArch
    touch(steamLib, "steamapps/common/RetroArch/retroarch_angle.exe")
    // EmuDeck Windows folder with SkyEmu
    touch(appData, "EmuDeck/Emulators/SkyEmu/SkyEmu.exe")
    // Too deep (3 levels under DriveD/Games/Emulators) must NOT be walked
    touch(driveD, "Games/Emulators/Too/Deep/Folder/pcsx2-qt.exe")

    let env = [
        "SystemDrive": root.path,  // not this computer's own C:\RetroArch-Win64
        "ProgramFiles": programFiles.path,
        "ProgramFiles(x86)": programFiles.path,
        "LOCALAPPDATA": localAppData.path,
        "APPDATA": appData.path,
        "USERPROFILE": profile.path,
        "Path": "",
    ]
    let found = EmulatorFinder.detectWindows(env: env, driveRoots: [driveD.path], steamLibraries: [steamLib.path], pathSeparator: "/")
    #expect(found[.pcsx2]?.exe == driveD.appendingPathComponent("PCSX2 v2.0/pcsx2.exe").path)
    #expect(found[.duckstation]?.exe == profile.appendingPathComponent("Downloads/duckstation-windows-x64-release/duckstation-qt-x64-ReleaseLTCG-SSE2.exe").path)
    #expect(found[.ppsspp]?.exe == driveD.appendingPathComponent("Emulators/PPSSPP/PPSSPPWindows.exe").path)
    #expect(found[.dolphin]?.exe == driveD.appendingPathComponent("RetroBat/emulators/Dolphin-x64/Dolphin.exe").path)
    #expect(found[.flycast]?.exe == driveD.appendingPathComponent("LaunchBox/Emulators/Flycast 2.3/flycast.exe").path)
    #expect(found[.retroarch]?.exe == steamLib.appendingPathComponent("steamapps/common/RetroArch/retroarch_angle.exe").path)
    #expect(found[.skyemu]?.exe == appData.appendingPathComponent("EmuDeck/Emulators/SkyEmu/SkyEmu.exe").path)
}

/// Issue #21: standalone emulators in folders that aren't named after them.
@Test func detectsWindowsEmulatorsInFoldersNamedOtherwise() {
    let root = tempDir()
    let drive = root.appendingPathComponent("DriveD"), profile = root.appendingPathComponent("UserProfile")
    touch(drive, "Emulators/PS2/pcsx2.exe")
    touch(drive, "Emulators/Sony/PS1/duckstation-qt-x64-ReleaseLTCG.exe")
    touch(drive, "Games/Dolphin-x64/Dolphin.exe")
    touch(profile, "PPSSPP/PPSSPPWindows64.exe")
    // Only folders for emulators are searched whatever their subfolders are called.
    touch(drive, "Games/Dreamcast/flycast.exe")
    // A folder named after the emulator wins over any other.
    touch(drive, "Emulators/Backup/SkyEmu.exe")
    touch(drive, "Games/SkyEmu/SkyEmu.exe")

    let found = EmulatorFinder.detectWindows(env: ["USERPROFILE": profile.path], driveRoots: [drive.path], steamLibraries: [], pathSeparator: "/")
    #expect(found[.pcsx2]?.exe == drive.appendingPathComponent("Emulators/PS2/pcsx2.exe").path)
    #expect(found[.duckstation]?.exe == drive.appendingPathComponent("Emulators/Sony/PS1/duckstation-qt-x64-ReleaseLTCG.exe").path)
    #expect(found[.dolphin]?.exe == drive.appendingPathComponent("Games/Dolphin-x64/Dolphin.exe").path)
    #expect(found[.ppsspp]?.exe == profile.appendingPathComponent("PPSSPP/PPSSPPWindows64.exe").path)
    #expect(found[.flycast] == nil)
    #expect(found[.skyemu]?.exe == drive.appendingPathComponent("Games/SkyEmu/SkyEmu.exe").path)
}

// These two rely on the executable permission, which Windows doesn't have.
#if !os(Windows)
@Test func detectsLinuxPathsAppImagesFlatpaksAndEmuDeckLaunchers() {
    let root = tempDir()
    let home = root.appendingPathComponent("home")
    let opt = root.appendingPathComponent("opt")
    let usrBin = root.appendingPathComponent("usr/bin")
    let flatpakRoot = root.appendingPathComponent("flatpak/app")

    // KDE dolphin in /usr/bin must NOT be detected as Dolphin emulator
    _ = touchExec(usrBin, "dolphin")
    // ~/.local/bin without being in PATH (systemd user service case)
    let ra = touchExec(home, ".local/bin/retroarch")
    // ~/AppImages
    let pcsx2 = touchExec(home, "AppImages/pcsx2-v2.2.0-linux-appimage-x64-Qt.AppImage")
    // ~/Downloads
    let duck = touchExec(home, "Downloads/DuckStation-x64.AppImage")
    // /opt/<name>
    let flycast = touchExec(opt, "flycast/flycast")
    // Flatpak for PPSSPP (beats EmuDeck .sh launcher)
    try! FileManager.default.createDirectory(at: flatpakRoot.appendingPathComponent("org.ppsspp.PPSSPP"), withIntermediateDirectories: true)
    _ = touchExec(home, "Emulation/tools/launchers/ppsspp.sh")
    // EmuDeck .sh launcher for Dolphin when no native/AppImage/Flatpak exists
    let dolphinSh = touchExec(home, "Emulation/tools/launchers/dolphin-emu.sh")
    // ~/bin for SkyEmu
    let sky = touchExec(home, "bin/SkyEmu")

    let found = EmulatorFinder.detectLinux(home: home, env: ["PATH": usrBin.path], optDirectory: opt, flatpakRoots: [flatpakRoot])
    #expect(found[.retroarch] == Launcher(exe: ra.path))
    #expect(found[.pcsx2] == Launcher(exe: pcsx2.path))
    #expect(found[.duckstation] == Launcher(exe: duck.path))
    #expect(found[.flycast] == Launcher(exe: flycast.path))
    #expect(found[.ppsspp] == Launcher(exe: "/usr/bin/flatpak", args: "run org.ppsspp.PPSSPP"))
    #expect(found[.dolphin] == Launcher(exe: dolphinSh.path))
    #expect(found[.skyemu] == Launcher(exe: sky.path))
}

@Test func detectsMacOSNestedAndVersionedApps() {
    let root = tempDir()
    let apps = root.appendingPathComponent("Applications")
    let userApps = root.appendingPathComponent("UserApplications")

    // Versioned app directly in /Applications
    let pcsx2 = makeApp(apps, "PCSX2-v2.2.0.app", exeName: "PCSX2")
    // Versioned app with space in ~/Applications
    let duck = makeApp(userApps, "DuckStation 0.1.app", exeName: "DuckStation")
    // One level down under /Applications/Emulators/
    let dolphin = makeApp(apps.appendingPathComponent("Emulators"), "Dolphin.app", exeName: "Dolphin")
    // Two levels down must NOT be found
    _ = makeApp(apps.appendingPathComponent("Emulators/Deep"), "Flycast.app", exeName: "Flycast")

    let found = EmulatorFinder.detectMacOS(searchDirectories: [apps, userApps])
    #expect(found[.pcsx2]?.exe == pcsx2.appendingPathComponent("Contents/MacOS/PCSX2").path)
    #expect(found[.duckstation]?.exe == duck.appendingPathComponent("Contents/MacOS/DuckStation").path)
    #expect(found[.dolphin]?.exe == dolphin.appendingPathComponent("Contents/MacOS/Dolphin").path)
    #expect(found[.flycast] == nil)
}
#endif

// MARK: 3. Learning from Steam shortcuts

@Test func learnsMissingEmulatorsAndCoreDirsFromShortcuts() {
    let root = tempDir()
    let raExe = touchExec(root, "Custom/RetroArch.app/Contents/MacOS/RetroArch")
    let coreDir = root.appendingPathComponent("CustomCores")
    touch(coreDir, "snes9x_libretro.dylib")
    let pcsx2Exe = touchExec(root, "Portable/pcsx2-qtx64-avx2.exe")
    let duckSh = touchExec(root, "Emulation/tools/launchers/duckstation.sh")
    let duckBin = touchExec(root, "Portable/duckstation-qt")
    let flycastSh = touchExec(root, "Emulation/tools/launchers/flycast.sh")
    let fakeFlatpak = touchExec(root, "bin/flatpak")
    let ps1 = root.appendingPathComponent("Emulation/tools/launchers/ppsspp.ps1")
    touch(root, "Emulation/tools/launchers/ppsspp.ps1")

    let base = Installed(emulators: [:], coresDirectories: [root.appendingPathComponent("DefaultCores")])
    let shortcuts: [(exe: String, launchOptions: String)] = [
        // Chained arch + env wrapper yields RetroArch's own path + core dir
        ("\"/usr/bin/arch\"", "-arm64 /usr/bin/env DYLD_INSERT_LIBRARIES=\"/x\" \"\(raExe.path)\" -f -L \"\(coreDir.path)/snes9x_libretro.dylib\" \"/r/a.sfc\""),
        // Direct binary
        ("\"\(pcsx2Exe.path)\"", "-batch \"/r/a.chd\""),
        // Both .sh and direct binary for DuckStation -> direct binary wins over .sh
        ("\"\(duckSh.path)\"", "-batch \"/r/a.chd\""),
        ("\"\(duckBin.path)\"", "-batch \"/r/b.chd\""),
        // Only .sh for Flycast -> .sh is used as fallback
        ("\"\(flycastSh.path)\"", "\"/r/a.chd\""),
        // Flatpak yields Flatpak launcher
        ("\"\(fakeFlatpak.path)\"", "run --branch=stable org.DolphinEmu.dolphin-emu -b -e \"/r/a.rvz\""),
        // Non-existent executable must NOT be learned
        ("\"/does/not/exist/SkyEmu\"", "\"/r/a.gba\""),
        // EmuDeck Windows cmd -Command .ps1 wrapper cannot be started by appending args -> NOT learned
        (#""C:\Windows\System32\cmd.exe" /k start /min "Loading" "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "& {\#(ps1.path) 'D:\a.iso'}""#, ""),
    ]

    let learned = EmulatorFinder.learn(from: shortcuts, into: base, backslashEscapes: false)
    #expect(learned.emulators[.retroarch] == Launcher(exe: raExe.path))
    #expect(learned.emulators[.pcsx2] == Launcher(exe: pcsx2Exe.path))
    #expect(learned.emulators[.duckstation] == Launcher(exe: duckBin.path))
    #expect(learned.emulators[.flycast] == Launcher(exe: flycastSh.path))
    #expect(learned.emulators[.dolphin] == Launcher(exe: fakeFlatpak.path, args: "run org.DolphinEmu.dolphin-emu"))
    #expect(learned.emulators[.skyemu] == nil)
    #expect(learned.emulators[.ppsspp] == nil)
    // Learned core folder is appended AFTER existing coresDirectories
    #expect(learned.coresDirectories.map(\.path) == [root.appendingPathComponent("DefaultCores").path, coreDir.path])
}

@Test func detectedEmulatorBeatsLearnedShortcut() {
    let root = tempDir()
    let detected = touchExec(root, "Detected/pcsx2-qt")
    let shortcut = touchExec(root, "Other/pcsx2-qtx64")
    let base = Installed(emulators: [.pcsx2: Launcher(exe: detected.path)], coresDirectories: [])
    let learned = EmulatorFinder.learn(from: [("\"\(shortcut.path)\"", "\"/r/a.iso\"")], into: base)
    #expect(learned.emulators[.pcsx2] == Launcher(exe: detected.path))
}

// MARK: 4. Locate support & BridgeHandler

@Test func locateEmulatorValidationAndPersistence() async throws {
    let dir = tempDir()
    let folderFile = dir.appendingPathComponent("rom-folder.txt")
    let detected = touchExec(dir, "detected/pcsx2-qt")
    let renamedBin = touchExec(dir, "renamed-ps2-emu\(exe)")
    let nonExec = dir.appendingPathComponent("notes.txt")
    touch(dir, "notes.txt")
    let wrongEmu = touchExec(dir, "DuckStation\(exe)")
    let folderWithEmu = dir.appendingPathComponent("pcsx2-folder")
    let emuInFolder = touchExec(folderWithEmu, "pcsx2-qtx64-avx2\(exe)")
    let emptyFolder = dir.appendingPathComponent("empty-folder")
    try FileManager.default.createDirectory(at: emptyFolder, withIntermediateDirectories: true)

    let inst = Installed(emulators: [.pcsx2: Launcher(exe: detected.path)], coresDirectories: [])
    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(chooseFile: { nil }), push: { _ in },
                                installed: { inst }, hasher: PathHasher(byFile: [:]), folderFile: folderFile)

    func call(_ method: String, _ params: String) async throws -> [String: Any] {
        (try JSONSerialization.jsonObject(with: try await handler.handle(method: method, params: Data(params.utf8)), options: .fragmentsAllowed) as? [String: Any]) ?? [:]
    }

    // Cancelled picker returns both path and error null
    let cancelled = try await call("locateEmulator", #"{"emulator":"pcsx2"}"#)
    #expect(cancelled["path"] is NSNull)
    #expect(cancelled["error"] is NSNull)

    // Non-existing path refused
    let missing = try await call("locateEmulator", #"{"emulator":"pcsx2","path":"\#(dir.path)/nope"}"#)
    #expect(missing["path"] is NSNull && (missing["error"] as? String)?.isEmpty == false)

    // Non-executable file refused
    let badFile = try await call("locateEmulator", #"{"emulator":"pcsx2","path":"\#(nonExec.path)"}"#)
    #expect(badFile["path"] is NSNull && (badFile["error"] as? String)?.contains("notes.txt") == true)

    // Different known emulator refused
    let wrong = try await call("locateEmulator", #"{"emulator":"pcsx2","path":"\#(wrongEmu.path)"}"#)
    #expect(wrong["path"] is NSNull && (wrong["error"] as? String)?.contains("DuckStation") == true)

    // Empty folder refused
    let noEmuFolder = try await call("locateEmulator", #"{"emulator":"pcsx2","path":"\#(emptyFolder.path)"}"#)
    #expect(noEmuFolder["path"] is NSNull && (noEmuFolder["error"] as? String)?.isEmpty == false)

    // Renamed executable file accepted (people rename files)
    let renamed = try await call("locateEmulator", #"{"emulator":"pcsx2","path":"\#(renamedBin.path)"}"#)
    #expect(renamed["path"] as? String == renamedBin.path && renamed["error"] is NSNull)

    // Folder containing the emulator accepted
    let fromFolder = try await call("locateEmulator", #"{"emulator":"pcsx2","path":"\#(folderWithEmu.path)"}"#)
    #expect(fromFolder["path"] as? String == emuInFolder.path && fromFolder["error"] is NSNull)

    // macOS .app bundle resolves to its executable; the last choice beats detected in settings
    #if os(Windows)
    let chosenExe = emuInFolder.path
    #else
    let customApp = makeApp(dir, "MyPCSX2.app", exeName: "PCSX2")
    let fromApp = try await call("locateEmulator", #"{"emulator":"pcsx2","path":"\#(customApp.path)"}"#)
    let chosenExe = customApp.appendingPathComponent("Contents/MacOS/PCSX2").path
    #expect(fromApp["path"] as? String == chosenExe && fromApp["error"] is NSNull)
    #endif

    // Saved next to folderFile in emulators.json
    let emulatorsJson = dir.appendingPathComponent("emulators.json")
    #expect(FileManager.default.fileExists(atPath: emulatorsJson.path))

    // settings returns id, name, installed, path, chosen and accepts optional shortcuts
    let learnedFlycast = touchExec(dir, "learned/flycast")
    let settings = try await call("settings", #"{"shortcuts":[{"exe":"\"\#(learnedFlycast.path)\"","launchOptions":"\"/r/a.chd\""}]}"#)
    let emus = settings["emulators"] as? [[String: Any]] ?? []
    let pcsx2Row = emus.first { $0["id"] as? String == "pcsx2" }
    #expect(pcsx2Row?["installed"] as? Bool == true)
    #expect(pcsx2Row?["chosen"] as? Bool == true)
    #expect(pcsx2Row?["path"] as? String == chosenExe)
    let flycastRow = emus.first { $0["id"] as? String == "flycast" }
    #expect(flycastRow?["installed"] as? Bool == true)
    #expect(flycastRow?["chosen"] as? Bool == false)
    #expect(flycastRow?["path"] as? String == learnedFlycast.path)

    // settings still works with empty params
    let settingsNoParams = try await call("settings", "{}")
    #expect((settingsNoParams["emulators"] as? [[String: Any]])?.count == Emulator.allCases.count)

    // forgetEmulator clears the override and falls back to detected
    _ = try await handler.handle(method: "forgetEmulator", params: Data(#"{"emulator":"pcsx2"}"#.utf8))
    let afterForget = try await call("settings", "{}")
    let pcsx2After = (afterForget["emulators"] as? [[String: Any]])?.first { $0["id"] as? String == "pcsx2" }
    #expect(pcsx2After?["chosen"] as? Bool == false)
    #expect(pcsx2After?["path"] as? String == detected.path)
}

/// Issue #21: a located program can have any name, and the games added with it still have to be recognized, also after a restart.
@Test func gamesOfALocatedRenamedEmulatorAreRecognized() async throws {
    let dir = tempDir()
    let folderFile = dir.appendingPathComponent("rom-folder.txt")
    func handler() -> BridgeHandler {
        BridgeHandler(services: { nil }, actions: BridgeActions(chooseFile: { nil }), push: { _ in },
                      installed: { Installed(emulators: [:], coresDirectories: []) }, hasher: PathHasher(byFile: [:]), folderFile: folderFile)
    }
    func parse(_ exe: URL) -> EmulatorLaunch? {
        let item = ScanItem(romPath: "/roms/ps2/Ico.iso", title: "Ico", consoleId: 21, emulator: .pcsx2, coreFile: nil, status: .ready)
        let spec = Scanner.shortcut(for: item, installed: Installed(emulators: [.pcsx2: Launcher(exe: exe.path)], coresDirectories: []))
        return EmulatorLaunch.parse(exe: spec.exe, launchOptions: spec.launchOptions)
    }
    let expected = EmulatorLaunch(emulator: .pcsx2, coreFile: nil, romPath: "/roms/ps2/Ico.iso")

    let located = touchExec(dir, "My PS2\(exe)")
    #expect(parse(located) == nil)
    let first = handler()
    let params = try JSONSerialization.data(withJSONObject: ["emulator": "pcsx2", "path": located.path])
    _ = try await first.handle(method: "locateEmulator", params: params)
    #expect(EmulatorLaunch.withLocated(first.locatedEmulators) { parse(located) } == expected)
    // Isolated per handler: does not leak into global matching.
    #expect(parse(located) == nil)

    // Saved by an earlier run of the app.
    let saved = touchExec(dir, "Old PS2\(exe)")
    try JSONEncoder().encode(["pcsx2": saved.path]).write(to: dir.appendingPathComponent("emulators.json"))
    let reloaded = handler()
    #expect(EmulatorLaunch.withLocated(reloaded.locatedEmulators) { parse(saved) } == expected)
}

// MARK: 5. Per-emulator shortcut parsing

@Test func parsesPerEmulatorFlagsWithoutTakingValuesAsRom() {
    // Dolphin: -C, -u, -v, -a, -n take values; -c is boolean (--confirm), not --config!
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/dolphin-emu",
                                 launchOptions: "-b -e \"/r/gc/Melee.iso\" -C Dolphin.Display.Fullscreen=True")?.romPath == "/r/gc/Melee.iso")
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/dolphin-emu",
                                 launchOptions: "-b -e \"/r/gc/Melee.iso\" -u \"/home/u/.dolphin\" -v Vulkan -a HLE")?.romPath == "/r/gc/Melee.iso")
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/dolphin-emu",
                                 launchOptions: "-b -c \"/r/gc/Melee.iso\"")?.romPath == "/r/gc/Melee.iso")
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/dolphin-emu",
                                 launchOptions: "-b -n 0001000148414241")?.romPath == nil)

    // PCSX2: -statefile, -logfile, -gameargs, -state, -elf, -cfg, -cfgpath
    #expect(EmulatorLaunch.parse(exe: #""C:\PCSX2\pcsx2-qt.exe""#,
                                 launchOptions: #"-batch -fullscreen "D:\PS2\Silent Hill 2.chd" -statefile "D:\saves\sh2.p2s""#, backslashEscapes: false)?.romPath == #"D:\PS2\Silent Hill 2.chd"#)
    #expect(EmulatorLaunch.parse(exe: #""C:\PCSX2\pcsx2-qt.exe""#,
                                 launchOptions: #"-batch "D:\PS2\FFX.iso" -logfile "C:\temp\pcsx2.log" -gameargs "debug=1""#, backslashEscapes: false)?.romPath == #"D:\PS2\FFX.iso"#)

    // DuckStation: -statefile, -state, -settings; -resume is boolean
    #expect(EmulatorLaunch.parse(exe: #""C:\Duck\duckstation-qt-x64-ReleaseLTCG.exe""#,
                                 launchOptions: #"-batch -resume "D:\PSX\MGS.chd" -statefile "D:\saves\mgs.sav""#, backslashEscapes: false)?.romPath == #"D:\PSX\MGS.chd"#)

    // Flycast: -config <section:key=value>
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/flycast",
                                 launchOptions: "\"/r/dc/Sonic Adventure.chd\" -config window:fullscreen=yes")?.romPath == "/r/dc/Sonic Adventure.chd")

    // RetroArch: -e is entryslot (not ROM!), --set-shader / -C take values
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/retroarch",
                                 launchOptions: "-L /c/snes9x_libretro.so \"/r/snes/SMW.sfc\" -e 1 --set-shader /s/crt.slangp")?.romPath == "/r/snes/SMW.sfc")

    // Unknown flag leftover: prefer word with ROM-like extension or existing file
    let dir = tempDir()
    touch(dir, "actual-rom.custom")
    let realFile = dir.appendingPathComponent("actual-rom.custom").path
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/retroarch",
                                 launchOptions: "-L /c/snes9x_libretro.so \"/r/snes/SMW.sfc\" --future-flag somevalue")?.romPath == "/r/snes/SMW.sfc")
    #expect(EmulatorLaunch.parse(exe: "/usr/bin/retroarch",
                                 launchOptions: "-L /c/snes9x_libretro.so \"\(realFile)\" --future-flag somevalue")?.romPath == realFile)
}

@Test func parsesWindowsRegistrySteamPathAndFallbackOnDeletedChoice() async throws {
    let regOut = "\r\nHKEY_CURRENT_USER\\Software\\Valve\\Steam\r\n    SteamPath    REG_SZ    d:/games/steam\r\n"
    #expect(EmulatorFinder.parseWindowsRegistryPath(regOut) == #"d:\games\steam"#)
    #expect(EmulatorFinder.parseWindowsRegistryPath("") == nil)

    // Chosen emulator beats detected while it exists, and falls back to detected if deleted later.
    let dir = tempDir()
    let folderFile = dir.appendingPathComponent("rom-folder.txt")
    let detected = touchExec(dir, "detected/pcsx2-qt")
    let picked = touchExec(dir, "picked/pcsx2-custom\(exe)")
    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(chooseFile: { picked.path }), push: { _ in },
                                installed: { Installed(emulators: [.pcsx2: Launcher(exe: detected.path)], coresDirectories: []) },
                                hasher: PathHasher(byFile: [:]), folderFile: folderFile)
    let located = try JSONSerialization.jsonObject(with: try await handler.handle(method: "locateEmulator", params: Data(#"{"emulator":"pcsx2"}"#.utf8))) as? [String: Any]
    #expect(located?["path"] as? String == picked.path && located?["error"] is NSNull)
    try FileManager.default.removeItem(at: picked)
    let settings = try JSONSerialization.jsonObject(with: try await handler.handle(method: "settings", params: Data("{}".utf8))) as? [String: Any]
    let row = (settings?["emulators"] as? [[String: Any]])?.first { $0["id"] as? String == "pcsx2" }
    #expect(row?["chosen"] as? Bool == false && row?["path"] as? String == detected.path)
}

// Something left in Downloads must not win over the copy the user installed.
@Test func installedEmulatorsBeatDownloads() {
    let home = tempDir(), flatpaks = home.appendingPathComponent("flatpak")
    let run = { (p: String) in FileManager.default.fileExists(atPath: p) }
    func file(_ path: String) -> String {
        let url = home.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: url)
        return url.path
    }
    _ = file("Downloads/RetroArch-Linux-x86_64.AppImage")
    _ = file("flatpak/org.libretro.RetroArch/current")
    let linux = EmulatorFinder.detectLinux(home: home, env: ["PATH": "/nowhere"], optDirectory: home.appendingPathComponent("opt"), flatpakRoots: [flatpaks], isExecutable: run)
    #expect(linux[.retroarch] == Launcher(exe: "/usr/bin/flatpak", args: "run org.libretro.RetroArch"))

    _ = file("Downloads/pcsx2-old/pcsx2.exe")
    _ = file("Downloads/dolphin-x64-5.0.exe")  // an installer, not the emulator
    let onPath = file("tools/pcsx2-qt.exe")
    let windows = EmulatorFinder.detectWindows(env: ["USERPROFILE": home.path, "Path": home.appendingPathComponent("tools").path], driveRoots: [], steamLibraries: [],
                                               pathSeparator: "/", isExecutable: run)
    #expect(windows[.pcsx2]?.exe == onPath)
    #expect(windows[.dolphin] == nil)
}

@Test func appImagesMatchByPrefix() {
    #expect(EmulatorFinder.match("/a/PPSSPP-v1.18.1-anylinux-x86_64.AppImage") == .ppsspp)
    #expect(EmulatorFinder.match("/a/ppsspp-anylinux") == nil)
}
