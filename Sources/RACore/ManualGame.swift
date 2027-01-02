import Foundation

/// Add Games' "Add game…": one file the user picks, started by an emulator, by another program, or on its own.
extension BridgeHandler {
    struct ManualGameParams: Decodable {
        var path: String
        var consoleId: Int?
        /// What starts the file: an emulator's id, `program` or `itself`. Without one, the app picks.
        var opener: String?
        /// The program for `program`.
        var program: String?
        /// A RetroArch core's full path.
        var core: String?
        var shortcuts: [ShortcutLine]
    }
    struct ManualGameResult: Encodable {
        /// Why the file can't be added; the rest is empty then.
        var error: String?
        var path = "", title = "", folder = ""
        var isProgram = false
        var consoleId: Int?, consoleName: String?
        var opener: String?
        var openers: [Choice] = []
        var program, programName: String?
        var core: String?
        var cores: [Choice] = []
        /// What's missing, or what may keep it from starting.
        var problem: String?
        var shortcut: ShortcutSpec?
        /// What to give Steam when the target is typed by hand: on macOS it only takes an .app, and the real target replaces it right after.
        var bundle: String?
        var tracked = false
        /// The name of the shortcut that already starts this file.
        var existing: String?
    }
    struct CheckLaunchParams: Decodable { var exe, launchOptions: String }
    struct CheckLaunchResult: Encodable { var tracked: Bool }

    /// Whether achievements can show for a shortcut: it starts an emulator the app knows, with a game for a console it knows.
    func tracksAchievements(exe: String, launchOptions: String) -> Bool {
        guard let launch = EmulatorLaunch.parse(exe: exe, launchOptions: launchOptions), let rom = launch.romPath else { return false }
        return !Consoles.candidates(emulator: launch.emulator, coreFile: launch.coreFile, fingerprints: []).isEmpty
            || !hasher.allFingerprints(romPath: rom).isEmpty
    }

    func manualGame(_ p: ManualGameParams) -> ManualGameResult {
        let typed = Self.cleaned(p.path)
        let name = Self.fileName(typed)
        guard !typed.isEmpty else { return ManualGameResult(error: "Type the file's full path, or use Browse…") }
        guard FileManager.default.fileExists(atPath: typed) else { return ManualGameResult(error: "Can't find \(name).") }
        let isApp = Scanner.wrapsInArch && typed.lowercased().hasSuffix(".app")
        if Self.isFolder(typed), !isApp { return ManualGameResult(error: "\(name) is a folder. Pick a file, or use Add folder… for a folder of ROMs.") }

        let installed = resolvedInstalled(shortcuts: p.shortcuts).installed
        let scanner = Scanner(installed: installed, hasher: hasher)
        // A program keeps the path it was picked by: many are links that read the name they were started with.
        let isProgram = Self.isProgram(typed), path = isProgram ? typed : Self.resolvePath(typed)
        let consoleId = p.consoleId ?? (isProgram ? nil : scanner.console(forFile: URL(fileURLWithPath: typed)))
        let order = consoleId.map(EmulatorPreference.order(for:)) ?? []
        let emulators = (order + Emulator.allCases.filter { !order.contains($0) }).filter { installed.emulators[$0] != nil }

        var r = ManualGameResult(path: path, title: isProgram ? Self.programName(typed) : Titles.display(Titles.clean(name)),
                                 folder: URL(fileURLWithPath: path).deletingLastPathComponent().path, isProgram: isProgram,
                                 consoleId: consoleId, consoleName: consoleId == Consoles.ps3.id ? Consoles.ps3.name : consoleId.flatMap(Consoles.byID)?.name,
                                 openers: emulators.map { Choice(id: $0.rawValue, name: $0.displayName) })
        r.existing = p.shortcuts.first { line in
            let rom = EmulatorLaunch.parse(exe: line.exe, launchOptions: line.launchOptions)?.romPath ?? Self.cleaned(line.exe)
            return MatchStore.key(Self.resolvePath(rom)) == MatchStore.key(Self.resolvePath(path))
        }?.name

        let picked = consoleId.map { scanner.pickEmulator(consoleId: $0) }
        r.opener = p.opener ?? (isProgram ? "itself" : picked?.emulator?.rawValue)
        #if os(Windows)
        let file = Scanner.windowsCommandLinePath(path)
        #else
        let file = path
        #endif
        // RetroArch's core: the one chosen, else the console's.
        func options(for emulator: Emulator) -> String? {
            guard emulator == .retroarch else { return emulator.launchOptions(rom: file, coreFile: nil) }
            r.cores = installed.cores.map { Choice(id: $0, name: Self.fileName($0).replacingOccurrences(of: "_libretro.\(Installed.coreExtension)", with: "")) }
            r.core = p.core ?? consoleId.flatMap(Consoles.byID).flatMap(installed.core(for:))
            guard let core = r.core else {
                r.problem = r.cores.isEmpty ? picked?.hint ?? "RetroArch has no cores yet. Get one in its Online Updater → Core Downloader." : "Choose the RetroArch core that plays this game."
                return nil
            }
            #if os(Windows)
            return emulator.launchOptions(rom: file, coreFile: Scanner.windowsCommandLinePath(core))
            #else
            return emulator.launchOptions(rom: file, coreFile: core)
            #endif
        }
        switch r.opener {
        case nil:
            r.problem = picked?.hint ?? "Choose the console, or what to open this file with."
        case "itself":
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
            #if os(Windows)
            let startDir = Scanner.windowsCommandLinePath(folder)
            #else
            let startDir = folder.hasSuffix("/") ? folder : folder + "/"
            #endif
            r.shortcut = ShortcutSpec(name: r.title, exe: "\"\(file)\"", launchOptions: "", startDir: "\"\(startDir)\"", bundle: file)
            #if os(macOS)
            if ["exe", "bat", "cmd"].contains((path as NSString).pathExtension.lowercased()) { r.problem = "This is a Windows program, so it won't start on a Mac by itself." }
            else if !FileManager.default.isExecutableFile(atPath: path) { r.problem = "This file isn't marked as a program, so it may not start." }
            #elseif !os(Windows)
            if (path as NSString).pathExtension.lowercased() == "exe" { r.problem = "For a Windows program, turn on Proton in the game's Properties > Compatibility after adding it." }
            else if !FileManager.default.isExecutableFile(atPath: path) { r.problem = "This file isn't marked as executable, so it may not start." }
            #endif
        case "program":
            let program = Self.cleaned(p.program ?? "")
            let exe = Scanner.wrapsInArch && program.lowercased().hasSuffix(".app") ? EmulatorFinder.bundleExecutable(at: URL(fileURLWithPath: program)) : program
            guard let exe, !exe.isEmpty, FileManager.default.fileExists(atPath: exe), !Self.isFolder(exe) else {
                r.problem = program.isEmpty ? "Choose a program to open this file with." : "\(Self.fileName(program)) isn't a program."
                break
            }
            #if os(Windows)
            let command = Scanner.windowsCommandLinePath(exe)
            #else
            let command = exe
            if !FileManager.default.isExecutableFile(atPath: exe) { r.problem = "\(Self.fileName(program)) isn't marked as executable, so it may not start." }
            #endif
            r.program = program
            r.programName = Self.programName(program)
            // Another copy of an emulator the app knows still gets that emulator's own arguments.
            let args = if let emulator = EmulatorLaunch.match(exe) { options(for: emulator) } else { "\"\(file)\"" }
            if let args { r.shortcut = Scanner.shortcut(name: r.title, launcher: Launcher(exe: command), args: args) }
        case let id?:
            guard let emulator = Emulator(rawValue: id), let launcher = installed.emulators[emulator] else {
                r.problem = "This emulator isn't installed any more."
                break
            }
            if let args = options(for: emulator) { r.shortcut = Scanner.shortcut(name: r.title, launcher: launcher, args: args) }
        }
        #if os(macOS)
        r.bundle = "/System/Applications/Chess.app"  // comes with every macOS
        if let bundle = r.shortcut?.bundle, let any = r.bundle, !bundle.lowercased().hasSuffix(".app") { r.shortcut?.bundle = any }
        #endif
        if let s = r.shortcut { r.tracked = tracksAchievements(exe: s.exe, launchOptions: s.launchOptions) }
        return r
    }

    private static func cleaned(_ path: String) -> String {
        let path = path.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'"))
        return path.hasPrefix("~") || EmulatorFinder.isAbsolutePath(path) ? folderPath(path) : ""  // never relative to this app's own folder
    }

    private static func fileName(_ path: String) -> String { String(path.split { $0 == "/" || $0 == "\\" }.last ?? "") }

    private static func programName(_ path: String) -> String {
        let name = fileName(path), ext = (name as NSString).pathExtension.lowercased()
        return programExtensions.contains(ext) ? (name as NSString).deletingPathExtension : name
    }

    private static let programExtensions: Set<String> = ["app", "exe", "bat", "cmd", "com", "sh", "command", "appimage", "run", "x86_64", "x86"]

    /// By its name: on the exFAT and NTFS drives many Linux users keep ROMs on, every file counts as executable.
    private static func isProgram(_ path: String) -> Bool {
        let ext = (fileName(path) as NSString).pathExtension.lowercased()
        return programExtensions.contains(ext) || (ext.isEmpty && FileManager.default.isExecutableFile(atPath: path))
    }
}
