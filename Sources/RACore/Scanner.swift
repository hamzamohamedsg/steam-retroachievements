import Foundation
#if os(macOS)
import AppKit
#endif

public enum ScanStatus: Equatable, Sendable { case ready, alreadyInSteam, noEmulator(String), chooseConsole }

public struct ScanItem: Identifiable, Equatable, Sendable {
    public var id: String { romPath }
    public var romPath, title: String
    public var consoleId: Int?
    public var emulator: Emulator?
    public var coreFile: String?
    public var status: ScanStatus

    public init(romPath: String, title: String, consoleId: Int?, emulator: Emulator?, coreFile: String?, status: ScanStatus) {
        self.romPath = romPath; self.title = title; self.consoleId = consoleId
        self.emulator = emulator; self.coreFile = coreFile; self.status = status
    }
}

/// How Steam starts an emulator: its executable plus any arguments that come before the emulator's own (`run <id>` for Flatpak).
public struct Launcher: Equatable, Sendable {
    public var exe: String
    public var args: String
    public init(exe: String, args: String = "") { self.exe = exe; self.args = args }
}

/// What's installed: emulator → launcher, and the folders RetroArch's cores can be in (searched in order).
public struct Installed: Sendable {
    public var emulators: [Emulator: Launcher]
    public var coresDirectories: [URL]

    public init(emulators: [Emulator: Launcher], coresDirectories: [URL]) {
        self.emulators = emulators; self.coresDirectories = coresDirectories
    }

    /// The `libretro_directory` of a retroarch.cfg: `~` is the home folder, `:` the folder the cfg is in; nil when unset or `default`.
    static func libretroDirectory(config: String, configFolder: URL, home: URL) -> URL? {
        guard let line = config.split(whereSeparator: \.isNewline).first(where: {
            $0.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces) == "libretro_directory"
        }), let eq = line.firstIndex(of: "=") else { return nil }
        var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if let quote = value.first, quote == "\"" || quote == "'" {
            guard let end = value.dropFirst().firstIndex(of: quote) else { return nil }
            value = String(value[value.index(after: value.startIndex)..<end])
        } else {
            value = value.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
        }
        if value.isEmpty || value == "default" { return nil }
        if value.hasPrefix("~") { value = home.path + value.dropFirst() }
        else if value.hasPrefix(":") { value = configFolder.path + value.dropFirst() }
        return URL(fileURLWithPath: value)
    }

    #if os(macOS)
    public static let coreExtension = "dylib"
    #elseif os(Windows)
    public static let coreExtension = "dll"
    #else
    public static let coreExtension = "so"
    #endif

    public static func detect() -> Installed {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #if os(macOS)
        var found = EmulatorFinder.detectMacOS(searchDirectories: [URL(fileURLWithPath: "/Applications"),
                                                                   home.appendingPathComponent("Applications")])
        // RPCS3 comes as a plain download that runs from anywhere, under any name: macOS knows where it is.
        if found[.rpcs3] == nil {
            let copies = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "net.rpcs3.rpcs3").filter { !$0.path.contains("/.Trash/") }
            if let exe = copies.lazy.compactMap(EmulatorFinder.bundleExecutable(at:)).first { found[.rpcs3] = Launcher(exe: exe) }
        }
        let cores = home.appendingPathComponent("Library/Application Support/RetroArch/cores")
        let configFolder = home.appendingPathComponent("Library/Application Support/RetroArch/config")
        let extraCores = [URL]()
        #else
        let env = ProcessInfo.processInfo.environment
        #if os(Windows)
        let libraries = steamLibraries(steamFolder: EmulatorFinder.windowsSteamFolder(env: env))
        let found = EmulatorFinder.detectWindows(env: env, driveRoots: EmulatorFinder.windowsDriveRoots(), steamLibraries: libraries)
        let configFolder = URL(fileURLWithPath: found[.retroarch]?.exe ?? "C:\\RetroArch-Win64\\retroarch.exe").deletingLastPathComponent()
        let cores = configFolder.appendingPathComponent("cores")
        let extraCores = [URL]()
        #else
        // The app starts as a user service, whose PATH can be shorter than a terminal's.
        let found = EmulatorFinder.detectLinux(home: home, env: env, systemDirectories: ["/usr/local/bin", "/usr/bin", "/run/current-system/sw/bin",
                                                                                         "/etc/profiles/per-user/\(home.lastPathComponent)/bin"])
        let flatpak = found[.retroarch]?.exe == "/usr/bin/flatpak"
        let configFolder = home.appendingPathComponent(flatpak ? ".var/app/org.libretro.RetroArch/config/retroarch" : ".config/retroarch")
        let cores = configFolder.appendingPathComponent("cores")
        // The Flatpak sandbox can't load host libraries, so distro-packaged cores only count for a native RetroArch.
        let extraCores = flatpak ? [] : ["/usr/lib", "/usr/lib64", "/usr/lib/x86_64-linux-gnu", "/usr/lib/aarch64-linux-gnu", "/usr/local/lib"]
            .map { URL(fileURLWithPath: $0 + "/libretro") }
        #endif
        #endif
        let configured = (try? String(contentsOf: configFolder.appendingPathComponent("retroarch.cfg"), encoding: .utf8))
            .flatMap { libretroDirectory(config: $0, configFolder: configFolder, home: home) }
        var dirs = [URL]()
        for dir in [configured].compactMap({ $0 }) + [cores] + extraCores where !dirs.contains(where: { $0.path == dir.path }) { dirs.append(dir) }
        return Installed(emulators: found, coresDirectories: dirs)
    }

    /// Steam's install folder plus any other library folders it lists, as paths with backslashes.
    static func steamLibraries(steamFolder: String) -> [String] {
        var libraries = [steamFolder]
        let sep = steamFolder.contains("\\") ? "\\" : "/"
        let base = steamFolder.hasSuffix("\\") || steamFolder.hasSuffix("/") ? String(steamFolder.dropLast()) : steamFolder
        let vdfPath = [base, "steamapps", "libraryfolders.vdf"].joined(separator: sep)
        guard let vdf = try? String(contentsOfFile: vdfPath, encoding: .utf8) else { return libraries }
        for line in vdf.split(whereSeparator: \.isNewline) {
            // `"path"		"D:\\SteamLibrary"`: the value has its backslashes doubled.
            let words = line.split(separator: "\"").filter { !$0.allSatisfy(\.isWhitespace) }
            if words.count == 2, words[0] == "path" { libraries.append(words[1].replacingOccurrences(of: "\\\\", with: "\\")) }
        }
        return libraries
    }

    /// Where Windows emulators usually live besides PATH: default installers, Steam's RetroArch, EmuDeck, Scoop, and unzipped-in-place builds.
    static func windowsInstallDirs(for e: Emulator, env: [String: String], steamLibraries: [String], pathSeparator sep: String = "\\") -> [String] {
        var names = [e.displayName]
        if e == .dolphin { names += ["Dolphin-x64", "Dolphin Emulator"] }
        if e == .pcsx2 { names.append("PCSX2-Qt") }  // EmuDeck's folder
        var dirs: [String] = []
        if e == .retroarch {
            dirs.append("\(env["SystemDrive"] ?? "C:")\(sep)RetroArch-Win64")
            dirs += steamLibraries.map { $0 + "\(sep)steamapps\(sep)common\(sep)RetroArch" }
        }
        let roots = [env["ProgramFiles"], env["ProgramFiles(x86)"], env["LOCALAPPDATA"].map { $0 + "\(sep)Programs" },
                     env["APPDATA"].map { $0 + "\(sep)EmuDeck\(sep)Emulators" },
                     env["APPDATA"].map { $0 + "\(sep)emudeck\(sep)Emulators" }].compactMap { $0 }
        dirs += roots.flatMap { root in names.map { root + sep + $0 } }
        let scoops = [env["SCOOP"], env["USERPROFILE"].map { $0 + "\(sep)scoop" }, env["SCOOP_GLOBAL"], env["ProgramData"].map { $0 + "\(sep)scoop" }].compactMap { $0 }
        dirs += scoops.flatMap { root in names.map { root + "\(sep)apps\(sep)" + $0.lowercased() + "\(sep)current" } }
        return dirs
    }

    /// Every installed core as a full path, by name. A core in two folders counts once: the first folder is the one RetroArch uses.
    var cores: [String] {
        let suffix = "_libretro.\(Self.coreExtension)"
        var seen = Set<String>()
        return coresDirectories.flatMap { dir in
            ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
                .filter { $0.hasSuffix(suffix) && seen.insert($0).inserted }.map { dir.appendingPathComponent($0).path }
        }.sorted { ($0 as NSString).lastPathComponent < ($1 as NSString).lastPathComponent }
    }

    /// The first installed core RetroArch has for a console, as a full path.
    func core(for console: Console) -> String? {
        console.cores.lazy.flatMap { core in coresDirectories.map { $0.appendingPathComponent("\(core)_libretro.\(Self.coreExtension)").path } }
            .first { FileManager.default.fileExists(atPath: $0) }
    }
}

/// The fields a Steam shortcut needs. `bundle` is what Steam's AddShortcut gets before the exe is set (an .app on macOS).
public struct ShortcutSpec: Encodable, Equatable, Sendable {
    public var name, exe, launchOptions, startDir, bundle: String
}

/// Every emulator that can run a console, default first (spec "Adding games").
public enum EmulatorPreference {
    public static func order(for consoleId: Int) -> [Emulator] {
        if consoleId == Consoles.ps3.id { return [.rpcs3] }
        let standalone = Emulator.allCases.filter { $0.consoles.contains(consoleId) }
        // shortcut: Flycast is offered for all arcade games but only runs Naomi and Atomiswave; tell them apart by folder if that bites
        return [4, 5, 6, 27].contains(consoleId) ? [.retroarch] + standalone : standalone + [.retroarch]
    }
}

public struct Scanner: Sendable {
    static let skipped: Set<String> = ["txt", "nfo", "jpg", "jpeg", "png", "pdf", "sav", "srm", "state", "cfg", "xml", "dat",
                                       "gif", "webp", "bmp", "mp4", "json", "html", "htm", "url", "lnk", "ini", "db", "log",
                                       "auto", "rtc", "sub", "ips", "bps", "ups", "xdelta",  // auto: RetroArch's game.state.auto
                                       "sfb", "pup", "pkg", "rap", "edat", "dkey", "key"]  // what lies around PS3 games: keys, licences, updates
    let installed: Installed
    let hasher: Fingerprinting

    public init(installed: Installed, hasher: Fingerprinting) { self.installed = installed; self.hasher = hasher }

    /// `consoleOverrides` is keyed by folder path; `emulatorOverrides` by console id.
    public func scan(folder: URL, existingRomPaths: Set<String>, consoleOverrides: [String: Int], emulatorOverrides: [Int: Emulator]) -> [ScanItem] {
        // Compare resolved paths: the enumerator reports /private/var for /var, for example.
        let resolve = { (p: String) in URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
        let existingRomPaths = Set(existingRomPaths.map { MatchStore.key(resolve($0)) })
        let consoleOverrides = Dictionary(consoleOverrides.map { (resolve($0.key), $0.value) }) { a, _ in a }
        var picks: [Int: (emulator: Emulator?, coreFile: String?, hint: String?)] = [:]
        // Use the visible folder for console hints, even when it links to a differently named SD card directory.
        return roms(in: folder).compactMap { url in
            let ext = url.pathExtension.lowercased()
            let known = folderConsole(for: url, root: folder)
            // PS3 images appear with RPCS3's games. Don't probe every cartridge or open CHDs for other consoles.
            if ext == "iso" || (ext == "chd" && (known == nil || known == Consoles.ps3.id)),
               PS3File.read(url.appendingPathComponent("PS3_GAME/PARAM.SFO")).flatMap(PS3File.sfo) != nil { return nil }
            let path = url.resolvingSymlinksInPath().path, title = Titles.display(Titles.clean(url.lastPathComponent))
            guard let consoleId = known ?? console(for: path, overrides: consoleOverrides) else {
                return ScanItem(romPath: path, title: title, consoleId: nil, emulator: nil, coreFile: nil, status: .chooseConsole)
            }
            // An image that can't be read may be encrypted, and RPCS3 may have its key. It can't start anything else, such as a .zip.
            if consoleId == Consoles.ps3.id, !["iso", "chd"].contains(url.pathExtension.lowercased()) { return nil }
            let pick = picks[consoleId] ?? pickEmulator(consoleId: consoleId, override: emulatorOverrides[consoleId])
            picks[consoleId] = pick
            guard let emulator = pick.emulator else {
                return ScanItem(romPath: path, title: title, consoleId: consoleId, emulator: nil, coreFile: nil, status: .noEmulator(pick.hint ?? ""))
            }
            return item(path, title, consoleId, emulator, pick.coreFile, existingRomPaths)
        }
    }

    /// Picks the emulator (and RetroArch core) for a console, or returns the hint explaining what to install.
    public func pickEmulator(consoleId: Int, override: Emulator? = nil) -> (emulator: Emulator?, coreFile: String?, hint: String?) {
        let prefs = override.map { [$0] } ?? EmulatorPreference.order(for: consoleId)
        let console = Consoles.byID(consoleId)
        for e in prefs where installed.emulators[e] != nil {
            if e == .retroarch {
                guard let console, let core = installed.core(for: console) else { continue }
                return (e, core, nil)
            }
            return (e, nil, nil)
        }
        // Anything installed here is RetroArch without the core: another emulator would have been picked above.
        let missing = prefs.filter { installed.emulators[$0] == nil }
        let install = missing.map(\.displayName).joined(separator: " or ")
        let getCore = "In RetroArch, open Online Updater → Core Downloader and get \(console?.cores.first ?? "a core for this console")"
        let hint = missing.count == prefs.count ? "Install \(install)." : missing.isEmpty ? "\(getCore)." : "\(getCore), or install \(install)."
        return (nil, nil, hint)
    }

    /// ROM files under `folder` with the console their folder name implies (nil if none), without reading or hashing any file.
    public func files(in folder: URL) -> [(romPath: String, folderConsoleId: Int?)] {
        roms(in: folder).map { raw in
            (raw.resolvingSymlinksInPath().path, folderConsole(for: raw, root: folder))
        }
    }

    #if os(macOS)
    public static let wrapsInArch = true
    #else
    public static let wrapsInArch = false
    #endif

    /// Normalize genuine Windows paths in Steam launch arguments, while preserving
    /// POSIX paths (including paths used by the existing cross-platform tests).
    static func windowsCommandLinePath(_ path: String) -> String {
        let bytes = Array(path.utf8)
        let hasDrivePrefix = bytes.count >= 2 &&
            ((bytes[0] >= 65 && bytes[0] <= 90) || (bytes[0] >= 97 && bytes[0] <= 122)) &&
            bytes[1] == 58
        guard hasDrivePrefix || path.hasPrefix("//") else { return path }
        return path.replacingOccurrences(of: "/", with: "\\")
    }

    /// Steam on macOS launches games as x86_64, which can't load arm64 cores, so there the emulator runs through `arch -arm64`
    /// (`-x86_64` after it: for an emulator that only comes for Intel).
    public static func shortcut(for item: ScanItem, installed: Installed, wrapInArch: Bool = Scanner.wrapsInArch) -> ShortcutSpec {
        let emulator = item.emulator ?? .retroarch
        let launcher = installed.emulators[emulator] ?? Launcher(exe: "")
        // Windows drive/UNC paths may contain forward slashes from Foundation URLs.
        // Avoid changing POSIX-style paths used elsewhere or in test fixtures.
        #if os(Windows)
        let rom = windowsCommandLinePath(item.romPath)
        let core = item.coreFile.map(windowsCommandLinePath)
        #else
        let rom = item.romPath
        let core = item.coreFile
        #endif
        return shortcut(name: item.title, launcher: launcher, args: emulator.launchOptions(rom: rom, coreFile: core), wrapInArch: wrapInArch)
    }

    /// A shortcut that starts `launcher` with `args`.
    static func shortcut(name: String, launcher: Launcher, args: String, wrapInArch: Bool = Scanner.wrapsInArch) -> ShortcutSpec {
        let exe = launcher.exe
        let sep = exe.lastIndex { $0 == "/" || $0 == "\\" }
        let dir = sep.map { String(exe[...$0]) } ?? ""
        guard wrapInArch else {
            return ShortcutSpec(name: name, exe: "\"\(exe)\"", launchOptions: launcher.args.isEmpty ? args : "\(launcher.args) \(args)",
                                startDir: "\"\(dir)\"", bundle: exe)
        }
        let bundle = exe.range(of: ".app/").map { String(exe[..<$0.lowerBound]) + ".app" } ?? exe
        // arch is SIP-protected and strips DYLD_INSERT_LIBRARIES, which carries Steam's overlay; `-e` puts it back for the emulator.
        // Not with /usr/bin/env: where SIP is off, it gets Steam's own library, which it can't load, and the game never starts.
        let overlay = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/gameoverlayrenderer.dylib").path
        return ShortcutSpec(name: name, exe: "\"/usr/bin/arch\"", launchOptions: "-arm64 -x86_64 -e DYLD_INSERT_LIBRARIES=\"\(overlay)\" \"\(exe)\" " + args, startDir: "\"\(dir)\"", bundle: bundle)
    }

    /// `~/ROMs`, or EmuDeck's ROM folder when only that exists (it uses the same per-console folder names): its `romsPath`
    /// setting, which points at the SD card or another drive when EmuDeck was installed there, else `~/Emulation/roms`.
    public static func defaultFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let roms = home.appendingPathComponent("ROMs")
        let settings = try? String(contentsOf: home.appendingPathComponent(".config/EmuDeck/settings.sh"), encoding: .utf8)
        let emudeck = [settings.flatMap { emuDeckRomsPath(settings: $0, home: home.path) }, home.appendingPathComponent("Emulation/roms").path]
            .compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0) }
        if !FileManager.default.fileExists(atPath: roms.path), let emudeck { return URL(fileURLWithPath: emudeck) }
        try? FileManager.default.createDirectory(at: roms, withIntermediateDirectories: true)
        return roms
    }

    /// The last `romsPath=` line of EmuDeck's settings.sh, unquoted, with `~` and `$HOME` expanded.
    static func emuDeckRomsPath(settings: String, home: String) -> String? {
        guard let line = settings.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("romsPath=") }) else { return nil }
        var value = line.dropFirst("romsPath=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t"))
        if value.hasPrefix("~") { value = home + value.dropFirst() }
        value = value.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home)
        return value.isEmpty ? nil : value
    }

    private func item(_ path: String, _ title: String, _ console: Int, _ e: Emulator, _ core: String?, _ existing: Set<String>) -> ScanItem {
        ScanItem(romPath: path, title: title, consoleId: console, emulator: e, coreFile: core,
                 status: existing.contains(MatchStore.key(path)) ? .alreadyInSteam : .ready)
    }

    /// The console of one file picked by hand: what its folder or the one above is named after, else what the file itself says.
    func console(forFile url: URL) -> Int? {
        folderConsole(for: url, root: url.deletingLastPathComponent().deletingLastPathComponent())
            ?? console(for: url.resolvingSymlinksInPath().path, overrides: [:])
    }

    private func folderConsole(for url: URL, root: URL) -> Int? {
        var dir = url.deletingLastPathComponent()
        while dir.path.count >= root.path.count {
            if Consoles.ps3.folders.contains(dir.lastPathComponent.lowercased()) { return Consoles.ps3.id }
            if let c = Consoles.forFolder(dir.lastPathComponent) { return c.id }
            if dir.path == root.path { break }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    /// Extensions whose rcheevos representative console ID covers several unrelated systems; outside a named console folder, ask the user.
    private static let ambiguousExtensions: Set<String> = ["bin", "rom", "tap"]

    private func console(for path: String, overrides: [String: Int]) -> Int? {
        if let c = overrides[(path as NSString).deletingLastPathComponent] { return c }
        let ext = (path as NSString).pathExtension.lowercased()
        if Self.ambiguousExtensions.contains(ext) { return nil }
        let fps = Set(hasher.allFingerprints(romPath: path).map(\.consoleId))
        // rcheevos hashes both Sega CD and Saturn discs under representative ID 9; ask the user outside a console folder.
        if fps == [9] && ["chd", "cue", "iso"].contains(ext) { return nil }
        return fps.count == 1 ? fps.first : nil
    }

    /// ROM files under `folder`. `.m3u` hides only listed files (and their `.cue`/`.gdi` tracks); `.cue`/`.gdi` hide only named tracks.
    private func roms(in folder: URL) -> [URL] {
        // Avoid per-file URL metadata queries, which can crash in Foundation.dll on
        // Windows while enumerating PS2 CHDs. Walk names and distinguish directories
        // without reading the ROM contents.
        let manager = FileManager.default
        let maxDepth = 12, maxVisited = 250_000
        var files: [URL] = []
        var pending: [(url: URL, depth: Int)] = [(folder, 0)]
        var head = 0
        var visited = Set<String>()
        var seenEntries = 0
        while head < pending.count, seenEntries < maxVisited {
            let (dir, depth) = pending[head]
            head += 1
            let key = dir.resolvingSymlinksInPath().standardizedFileURL.path
            guard visited.insert(key).inserted,
                  let names = try? manager.contentsOfDirectory(atPath: dir.path) else { continue }
            // Disc and digital game trees contain many .bin files, none standalone ROMs. A disc's folder has more next to PS3_GAME.
            if names.contains("PARAM.SFO") && names.contains("USRDIR") || names.contains("PS3_GAME") || names.contains("PS3_DISC.SFB") { continue }
            for name in names where !name.hasPrefix(".") && name != "dev_hdd0" {
                seenEntries += 1
                if seenEntries > maxVisited { break }
                let child = dir.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard manager.fileExists(atPath: child.path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if depth < maxDepth { pending.append((child, depth + 1)) }
                } else {
                    files.append(child)
                }
            }
        }
        let manifests = files.filter { ["m3u", "cue", "gdi"].contains($0.pathExtension.lowercased()) }
        let paths = manifests.isEmpty ? [] : files.map { $0.standardizedFileURL.path }
        let exactPaths = Set(paths)
        let lowerLookup = Dictionary(paths.map { ($0.lowercased(), $0) }) { a, _ in a }

        var hiddenPaths = Set<String>()
        var fallbackM3UFolders = Set<String>()
        var fallbackSheetFolders = Set<String>()

        func markHidden(_ ref: String, relativeTo sheetURL: URL) {
            let resolved = Self.referencedURL(ref, in: sheetURL).path
            guard resolved != sheetURL.standardizedFileURL.path else { return }
            if exactPaths.contains(resolved) {
                hiddenPaths.insert(resolved)
            } else if let hit = lowerLookup[resolved.lowercased()] {
                hiddenPaths.insert(hit)
            }
        }

        // Read only small playlist/sheet text files, never ROMs.
        for file in manifests {
            let ext = file.pathExtension.lowercased()
            let folderKey = file.deletingLastPathComponent().standardizedFileURL.path
            if ext == "m3u" {
                if let entries = Self.playlistEntries(file) {
                    for entry in entries { markHidden(entry, relativeTo: file) }
                } else {
                    fallbackM3UFolders.insert(folderKey)
                }
            } else if ext == "cue" {
                if let text = Self.readSmallText(file), let refs = Self.parseCue(text) {
                    for ref in refs { markHidden(ref, relativeTo: file) }
                } else {
                    fallbackSheetFolders.insert(folderKey)
                }
            } else if ext == "gdi" {
                if let text = Self.readSmallText(file), let refs = Self.parseGDI(text) {
                    for ref in refs { markHidden(ref, relativeTo: file) }
                } else {
                    fallbackSheetFolders.insert(folderKey)
                }
            }
        }

        let fallbackTrackExts: Set<String> = ["bin", "raw", "img"]
        return files.filter { u in
            let ext = u.pathExtension.lowercased()
            guard !ext.isEmpty, !Self.skipped.contains(ext), !ext.hasPrefix("state") else { return false }  // game.state1
            if !fallbackM3UFolders.isEmpty || !fallbackSheetFolders.isEmpty {
                let folderKey = u.deletingLastPathComponent().standardizedFileURL.path
                if fallbackM3UFolders.contains(folderKey) && ext != "m3u" { return false }
                if fallbackSheetFolders.contains(folderKey) && fallbackTrackExts.contains(ext) { return false }
            }
            return hiddenPaths.isEmpty || !hiddenPaths.contains(u.standardizedFileURL.path)
        }.sorted { $0.path < $1.path }
    }

    /// Reads small text manifests (`.m3u`, `.cue`, `.gdi`); returns nil if unreadable or binary (e.g. contains NUL bytes).
    private static func readSmallText(_ url: URL) -> String? {
        guard RomHasher.precheck(url.path) == nil, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 256 * 1024) else { return nil }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if data.contains(0) { return nil }
        let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1)
    }

    static func referencedURL(_ ref: String, in sheet: URL) -> URL {
        let path = ref.replacingOccurrences(of: "\\", with: "/")
        let url = EmulatorFinder.isAbsolutePath(path) ? URL(fileURLWithPath: path) : sheet.deletingLastPathComponent().appendingPathComponent(path)
        return url.standardizedFileURL
    }

    static func playlistEntries(_ url: URL) -> [String]? {
        guard let text = readSmallText(url) else { return nil }
        return text.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { return nil }
            // RetroArch allows `disc1.chd|Disc 1` labels.
            if let bar = line.firstIndex(of: "|") { line = String(line[..<bar]).trimmingCharacters(in: .whitespaces) }
            if line.count > 1, (line.hasPrefix("\"") && line.hasSuffix("\"")) || (line.hasPrefix("'") && line.hasSuffix("'")) {
                line = String(line.dropFirst().dropLast())
            }
            return line.isEmpty ? nil : line
        }
    }

    /// The tracks a .cue or .gdi names.
    static func sheetEntries(_ url: URL) -> [String]? {
        readSmallText(url).flatMap(url.pathExtension.lowercased() == "gdi" ? parseGDI : parseCue)
    }

    /// Extracts referenced filenames from `FILE "..." ...` lines; returns nil when the sheet has no valid `FILE` directives.
    private static func parseCue(_ text: String) -> [String]? {
        var refs: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.count > 5, line.prefix(4).lowercased() == "file", line[line.index(line.startIndex, offsetBy: 4)].isWhitespace else { continue }
            let rest = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
            if let quote = rest.first, quote == "\"" || quote == "'" {
                let inner = rest.dropFirst()
                if let end = inner.firstIndex(of: quote) {
                    let name = String(inner[..<end])
                    if !name.isEmpty { refs.append(name) }
                }
            } else if let name = rest.split(whereSeparator: \.isWhitespace).first, !name.isEmpty {
                refs.append(String(name))
            }
        }
        return refs.isEmpty ? nil : refs
    }

    /// Extracts track filenames from `.gdi` track rows (`<n> <lba> <type> <sector> <file> <offset>`); returns nil when none parse.
    private static func parseGDI(_ text: String) -> [String]? {
        var refs: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let words = EmulatorLaunch.tokenize(line, backslashEscapes: false)
            guard words.count >= 5, Int(words[0]) != nil, Int(words[1]) != nil, Int(words[2]) != nil, Int(words[3]) != nil else { continue }
            if words.count == 6 || (words.count == 5 && Int(words[4]) == nil) {
                refs.append(words[4])
            } else if words.count > 6, Int(words.last!) != nil {
                refs.append(words[4..<(words.count - 1)].joined(separator: " "))
            }
        }
        return refs.isEmpty ? nil : refs
    }
}
