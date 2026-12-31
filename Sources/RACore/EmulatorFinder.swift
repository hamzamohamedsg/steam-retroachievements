import Foundation
#if os(Windows)
import SteamBridge
import WinSDK
#endif

/// Finds installed emulators on disk, learns them from Steam shortcuts, and validates user-located paths.
public enum EmulatorFinder {
    private static let buildAtoms: Set<String> = [
        // UI / frontend
        "qt6", "qt5", "qt2", "qt", "sdl2", "sdl", "wx", "gui", "nogui", "desktop", "bigpicture",
        // Platform / packaging
        "windows", "win64", "win32", "win", "linux", "macos", "osx", "mac", "appimage", "portable", "standalone", "emulator", "emu",
        // Architecture / ISA
        "x86_64", "x86", "x64", "x32", "amd64", "arm64", "aarch64", "universal",
        "avx512", "avx2", "avx", "sse4.2", "sse4.1", "sse42", "sse41", "sse4", "sse2", "sse", "64", "32",
        // Build config / backend
        "releaseltcg", "release", "ltcg", "debug", "angle", "metal", "vulkan", "opengl", "gl",
        "d3d", "dx11", "dx12", "msvc", "mingw", "clang", "gcc",
        "nightly", "dev", "beta", "alpha", "preview", "canary", "stable", "master", "git",
    ]

    /// One name-matching rule used both for finding executables on disk and recognizing Steam shortcut launchers.
    public static func match(_ path: String, allowBareDolphin: Bool = false) -> Emulator? {
        matchDetails(path, allowBareDolphin: allowBareDolphin)?.emulator
    }

    /// Picks the best matching executable from one folder: exact known `binaryNames`, then GUI over nogui, then avx2 over sse.
    public static func bestMatch(for emulator: Emulator, in candidates: [String], allowBareDolphin: Bool = false) -> String? {
        var best: (candidate: String, rank: CandidateRank)?
        for candidate in candidates {
            guard let details = matchDetails(candidate, allowBareDolphin: allowBareDolphin),
                  details.emulator == emulator else { continue }
            let rank = CandidateRank(candidate: candidate, details: details)
            if best == nil || rank < best!.rank { best = (candidate, rank) }
        }
        return best?.candidate
    }

    private struct MatchDetails {
        let emulator: Emulator
        let stem: String
        let tokens: [String]
        let isAppBundle: Bool
    }

    private struct CandidateRank: Comparable {
        let exactIndex: Int
        let isNoGui: Int
        let isDebug: Int
        let uiTier: Int
        let isaTier: Int
        let archTier: Int
        let lowerName: String
        let raw: String

        init(candidate: String, details: MatchDetails) {
            let known = (details.isAppBundle ? details.emulator.appNames : details.emulator.binaryNames).map { $0.lowercased() }
            exactIndex = known.firstIndex(of: details.stem) ?? Int.max
            let set = Set(details.tokens)
            isNoGui = set.contains("nogui") ? 1 : 0
            isDebug = set.contains("debug") ? 1 : 0
            if !set.isDisjoint(with: ["qt", "qt6", "qt5", "qt2", "gui"]) { uiTier = 0 }
            else if !set.isDisjoint(with: ["sdl", "sdl2", "windows", "win64", "win"]) { uiTier = 1 }
            else { uiTier = 2 }
            if !set.isDisjoint(with: ["avx512", "avx2"]) { isaTier = 0 }
            else if set.contains("avx") { isaTier = 1 }
            else if set.isDisjoint(with: ["sse4.2", "sse4.1", "sse42", "sse41", "sse4", "sse2", "sse"]) { isaTier = 2 }
            else if !set.isDisjoint(with: ["sse4.2", "sse4.1", "sse42", "sse41", "sse4"]) { isaTier = 3 }
            else { isaTier = 4 }
            if !set.isDisjoint(with: ["x64", "x86_64", "amd64", "arm64", "aarch64", "64", "win64"]) { archTier = 0 }
            else if set.isDisjoint(with: ["x32", "win32", "32"]) { archTier = 1 }
            else { archTier = 2 }
            lowerName = Self.lastComponent(candidate).lowercased()
            raw = candidate
        }

        static func < (lhs: CandidateRank, rhs: CandidateRank) -> Bool {
            let l1 = (lhs.exactIndex, lhs.isNoGui, lhs.isDebug, lhs.uiTier)
            let r1 = (rhs.exactIndex, rhs.isNoGui, rhs.isDebug, rhs.uiTier)
            if l1 != r1 { return l1 < r1 }
            return (lhs.isaTier, lhs.archTier, lhs.lowerName, lhs.raw) < (rhs.isaTier, rhs.archTier, rhs.lowerName, rhs.raw)
        }

        private static func lastComponent(_ path: String) -> String {
            path.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? path
        }
    }

    private static func matchDetails(_ path: String, allowBareDolphin: Bool) -> MatchDetails? {
        var norm = path.replacingOccurrences(of: "\\", with: "/")
        while norm.count > 1, norm.hasSuffix("/") { norm.removeLast() }
        guard !norm.isEmpty else { return nil }
        let parts = norm.split(separator: "/").map(String.init)
        guard let last = parts.last else { return nil }
        let lowerLast = last.lowercased()

        // Flatpak app ids match directly.
        if let e = Emulator.allCases.first(where: { $0.flatpakID?.lowercased() == lowerLast }) {
            return MatchDetails(emulator: e, stem: lowerLast, tokens: [], isAppBundle: false)
        }

        // macOS .app bundle itself (e.g. /Applications/PCSX2-v2.2.0.app).
        if lowerLast.hasSuffix(".app") {
            let stem = String(lowerLast.dropLast(4))
            guard let (e, tokens) = matchStem(stem, allowBareDolphin: true) else { return nil }
            return MatchDetails(emulator: e, stem: stem, tokens: tokens, isAppBundle: true)
        }

        // Inside a macOS .app bundle (e.g. /Applications/Dolphin.app/Contents/MacOS/Dolphin): allow bare Dolphin,
        // but still require the executable itself to match so bundled helpers like DolphinTool are rejected.
        let insideMatchingApp = parts.dropLast().contains { part in
            let low = part.lowercased()
            guard low.hasSuffix(".app") else { return false }
            return matchStem(String(low.dropLast(4)), allowBareDolphin: true) != nil
        }

        var stem = lowerLast
        var allowDolphin = allowBareDolphin || insideMatchingApp
        if stem.hasSuffix(".appimage") {
            stem = withoutGearLever(String(stem.dropLast(9))); allowDolphin = true
        } else if stem.hasSuffix(".exe") || stem.hasSuffix(".ps1") {
            stem.removeLast(4); allowDolphin = true
        } else if stem.hasSuffix(".sh") {
            stem.removeLast(3); allowDolphin = true
        }
        guard let (e, tokens) = matchStem(stem, allowBareDolphin: allowDolphin) else {
            // Nothing but the emulator itself comes as an AppImage, so any suffix will do.
            guard lowerLast.hasSuffix(".appimage"), let e = Emulator.allCases.first(where: { stem.hasPrefix($0.baseName) }) else { return nil }
            return MatchDetails(emulator: e, stem: stem, tokens: [], isAppBundle: false)
        }
        return MatchDetails(emulator: e, stem: stem, tokens: tokens, isAppBundle: false)
    }

    /// Gear Lever renames the AppImages it manages to `gearlever_<name>_<id>.appimage`.
    private static func withoutGearLever(_ lowerName: String) -> String {
        lowerName.hasPrefix("gearlever_") ? String(lowerName.dropFirst(10)) : lowerName
    }

    private static func matchStem(_ stem: String, allowBareDolphin: Bool) -> (Emulator, [String])? {
        for e in Emulator.allCases {
            let base = e.baseName
            guard stem.hasPrefix(base) else { continue }
            var rest = stem.dropFirst(base.count)
            if rest.isEmpty {
                // On Linux `/usr/bin/dolphin` is KDE's file manager; Dolphin the emulator is `dolphin-emu`.
                if e == .dolphin && !allowBareDolphin { return nil }
                return (e, [])
            }
            // Reject trailing separator like `pcsx2-`.
            if let last = rest.last, last == "-" || last == "_" || last == " " { return nil }
            // Allow `PCSX2.v2.2.0` / `Dolphin.2409`, but keep dots before non-versions (`pcsx2.debug`, `pcsx2.cfg`) rejected.
            if rest.first == "." {
                let afterDot = rest.dropFirst()
                if let first = afterDot.first, first.isNumber || (first == "v" && afterDot.dropFirst().first?.isNumber == true) {
                    rest = afterDot
                }
            }
            let segments = rest.split { $0 == "-" || $0 == "_" || $0 == " " }.map(String.init)
            guard !segments.isEmpty else { return nil }
            var tokens: [String] = []
            var valid = true
            for seg in segments {
                if let parts = decomposeBuildSegment(seg) {
                    tokens.append(contentsOf: parts)
                } else {
                    valid = false; break
                }
            }
            guard valid else { return nil }
            if e == .dolphin && !allowBareDolphin && !tokens.contains("emu") && !tokens.contains("emulator") {
                return nil
            }
            return (e, tokens)
        }
        return nil
    }

    /// Splits a single dash/space-delimited segment into build atoms (e.g. `qtx64` -> `["qt", "x64"]`) or a version token.
    private static func decomposeBuildSegment(_ seg: String) -> [String]? {
        if isVersionToken(seg) { return [seg] }
        if buildAtoms.contains(seg) { return [seg] }
        let chars = Array(seg)
        let n = chars.count
        var dp: [[String]?] = Array(repeating: nil, count: n + 1)
        dp[0] = []
        for i in 0..<n {
            guard let prefix = dp[i] else { continue }
            for j in (i + 1)...n where dp[j] == nil {
                let piece = String(chars[i..<j])
                if buildAtoms.contains(piece) { dp[j] = prefix + [piece] }
            }
        }
        return dp[n]
    }

    private static func isVersionToken(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        var rest = s[...]
        if rest.hasPrefix("rc") {
            let digits = rest.dropFirst(2)
            return !digits.isEmpty && digits.allSatisfy(\.isNumber)
        }
        if rest.first == "v" || rest.first == "r" { rest = rest.dropFirst() }
        guard !rest.isEmpty, rest.first?.isNumber == true, rest.last?.isNumber == true else { return false }
        var prevDot = false
        for ch in rest {
            if ch == "." {
                if prevDot { return false }
                prevDot = true
            } else if ch.isNumber {
                prevDot = false
            } else {
                return false
            }
        }
        return true
    }

    // MARK: Cross-platform detection

    /// Pure Windows detection over injected env, drive roots, and Steam libraries (at most 2 levels deep per container).
    static func detectWindows(env: [String: String], driveRoots: [String], steamLibraries: [String],
                              pathSeparator sep: String = "\\", isExecutable: ((String) -> Bool)? = nil) -> [Emulator: Launcher] {
        let fm = FileManager.default
        var listCache: [String: [String]] = [:]
        func list(_ dir: String) -> [String] {
            let query = (dir.count == 2 && dir.hasSuffix(":")) ? dir + sep : dir
            if let cached = listCache[query] { return cached }
            let entries = ((try? fm.contentsOfDirectory(atPath: query)) ?? []).sorted()
            listCache[query] = entries
            return entries
        }
        func isDir(_ path: String) -> Bool {
            var d: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &d) && d.boolValue
        }
        let isExec: (String) -> Bool = isExecutable ?? { path in
            guard path.lowercased().hasSuffix(".exe") else { return false }
            var d: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &d) && !d.boolValue
        }
        func join(_ a: String, _ b: String) -> String {
            a.hasSuffix(sep) ? a + b : a + sep + b
        }
        func bestExe(in dir: String, for e: Emulator) -> String? {
            let entries = list(dir)
            guard !entries.isEmpty else { return nil }
            let paths = entries.filter { $0.lowercased().hasPrefix(e.baseName) }.map { join(dir, $0) }.filter(isExec)
            return bestMatch(for: e, in: paths, allowBareDolphin: true)
        }
        var subfolderCache: [String: [String]] = [:]
        func subfolders(_ dir: String) -> [String] {
            if let cached = subfolderCache[dir] { return cached }
            let folders = list(dir).map { join(dir, $0) }.filter(isDir)
            subfolderCache[dir] = folders
            return folders
        }

        // Container roots checked once per scan (subfolders starting with emulator name, at most 2 levels deep).
        var rawContainers: [String] = []
        if let pf = env["ProgramFiles"] { rawContainers.append(pf) }
        if let pf86 = env["ProgramFiles(x86)"] { rawContainers.append(pf86) }
        if let local = env["LOCALAPPDATA"] { rawContainers.append(join(local, "Programs")) }
        if let appData = env["APPDATA"] {
            rawContainers.append(join(appData, "EmuDeck\(sep)Emulators"))
            rawContainers.append(join(appData, "emudeck\(sep)Emulators"))
        }
        if let profile = env["USERPROFILE"] {
            for sub in ["Emulators", "Emulation", "Emulation\(sep)tools"] {
                rawContainers.append(join(profile, sub))
            }
            rawContainers.append(profile)
        }
        for rawDrive in driveRoots {
            var drive = rawDrive
            while drive.count > 2, drive.hasSuffix(sep) || drive.hasSuffix("/") { drive.removeLast() }
            for sub in ["Emulators", "Emulation", "Emus", "Emulator",
                        "RetroBat\(sep)emulators", "LaunchBox\(sep)Emulators", "Games\(sep)Emulators", "Games"] {
                rawContainers.append(join(drive, sub))
            }
            rawContainers.append(drive)
        }
        var seenContainers = Set<String>()
        let containers = rawContainers.filter { seenContainers.insert($0).inserted && isDir(($0.count == 2 && $0.hasSuffix(":")) ? $0 + sep : $0) }
        // Folders that are for emulators: a subfolder there can have any name (`Emulators\PS2`).
        let emulatorFolders = containers.filter { path in
            ["emulators", "emulation", "emus", "emulator"].contains(path.split { $0 == "/" || $0 == "\\" }.last?.lowercased() ?? "")
        }
        // Last, after PATH: what lies here may be an old copy, and a program file directly in them is as likely an installer.
        let looseContainers = env["USERPROFILE"].map { profile in ["Desktop", "Downloads", "Documents"].map { join(profile, $0) }.filter(isDir) } ?? []
        let pathDirs = (env["Path"] ?? env["PATH"] ?? "").split(separator: ";").map(String.init).filter { !$0.isEmpty }
        // RPCS3 has no installer, so any rpcs3.exe is the emulator: `C:\PS3\rpcs3.exe`, `D:\Games\PS3 Emulator\rpcs3.exe`.
        let anyNameContainers = containers.filter { !emulatorFolders.contains($0) } + looseContainers

        var found: [Emulator: Launcher] = [:]
        for e in Emulator.allCases {
            // 1. Existing direct install dirs (Steam RetroArch, Scoop, EmuDeck, default names).
            let directDirs = Installed.windowsInstallDirs(for: e, env: env, steamLibraries: steamLibraries, pathSeparator: sep)
            if let exe = directDirs.lazy.compactMap({ bestExe(in: $0, for: e) }).first {
                found[e] = Launcher(exe: exe); continue
            }
            // 2. Matching subfolders (e.g. `PCSX2 v2.0`, `duckstation-windows-x64-release`) up to 2 levels deep.
            func inSubfolders(of container: String) -> String? {
                for entry in list(container) where entry.lowercased().hasPrefix(e.baseName) {
                    let level1 = join(container, entry)
                    guard isDir(level1) else { continue }
                    if let exe = bestExe(in: level1, for: e) { return exe }
                    for child in list(level1) {
                        let level2 = join(level1, child)
                        if isDir(level2), let exe = bestExe(in: level2, for: e) { return exe }
                    }
                }
                return nil
            }
            func inAnySubfolder(of container: String) -> String? {
                for level1 in subfolders(container) {
                    if let exe = bestExe(in: level1, for: e) { return exe }
                    if let exe = subfolders(level1).lazy.compactMap({ bestExe(in: $0, for: e) }).first { return exe }
                }
                return nil
            }
            // 3. Executables on PATH, 4. emulator folders whatever their subfolders are called, then 5. the loose folders.
            var exe: String? = containers.lazy.compactMap({ bestExe(in: $0, for: e) ?? inSubfolders(of: $0) }).first
                ?? pathDirs.lazy.compactMap({ bestExe(in: $0, for: e) }).first
                ?? emulatorFolders.lazy.compactMap({ inAnySubfolder(of: $0) }).first
                ?? looseContainers.lazy.compactMap({ inSubfolders(of: $0) }).first
            for container in anyNameContainers where e == .rpcs3 && exe == nil {
                exe = subfolders(container).lazy.compactMap({ bestExe(in: $0, for: e) }).first
            }
            if let exe { found[e] = Launcher(exe: exe) }
        }
        return found
    }

    /// Pure Linux detection over injected home, env, `/opt`, and Flatpak roots. Native/AppImage beats Flatpak beats what lies in Downloads
    /// or on the Desktop beats EmuDeck `.sh`.
    static func detectLinux(home: URL, env: [String: String], systemDirectories: [String] = [], optDirectory: URL = URL(fileURLWithPath: "/opt"),
                            flatpakRoots: [URL]? = nil, isExecutable: ((String) -> Bool)? = nil) -> [Emulator: Launcher] {
        let fm = FileManager.default
        let flatpaks = flatpakRoots ?? [URL(fileURLWithPath: "/var/lib/flatpak/app"), home.appendingPathComponent(".local/share/flatpak/app")]
        var listCache: [String: [String]] = [:]
        func list(_ dir: String) -> [String] {
            if let cached = listCache[dir] { return cached }
            let entries = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            listCache[dir] = entries
            return entries
        }
        func isDir(_ path: String) -> Bool {
            var d: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &d) && d.boolValue
        }
        let checkExec = isExecutable ?? { fm.isExecutableFile(atPath: $0) }
        func isRunnable(_ path: String, scriptsOnly: Bool) -> Bool {
            guard !isDir(path), checkExec(path) else { return false }
            let isSh = path.lowercased().hasSuffix(".sh")
            return scriptsOnly ? isSh : !isSh
        }
        func bestInDir(_ dir: String, for e: Emulator, scriptsOnly: Bool = false) -> String? {
            let entries = list(dir)
            guard !entries.isEmpty else { return nil }
            let paths = entries.filter { withoutGearLever($0.lowercased()).hasPrefix(e.baseName) }.map { dir + "/" + $0 }.filter { isRunnable($0, scriptsOnly: scriptsOnly) }
            return bestMatch(for: e, in: paths, allowBareDolphin: false)
        }

        let pathDirs = (env["PATH"] ?? "/usr/bin").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        var directDirs = pathDirs + systemDirectories + [
            home.appendingPathComponent(".nix-profile/bin").path,
            home.appendingPathComponent(".local/bin").path,
            home.appendingPathComponent("bin").path,
            home.appendingPathComponent("Applications").path,
            home.appendingPathComponent("AppImages").path,
            optDirectory.path,
            home.appendingPathComponent("Emulation/tools").path,
        ]
        var seenDirect = Set<String>()
        directDirs = directDirs.filter { seenDirect.insert($0).inserted && isDir($0) }

        var containerDirs = [
            optDirectory.path,
            home.appendingPathComponent("Applications").path,
            home.appendingPathComponent("AppImages").path,
            home.appendingPathComponent("Emulation/tools").path,
        ]
        var seenContainers = Set<String>()
        containerDirs = containerDirs.filter { seenContainers.insert($0).inserted && isDir($0) }
        let looseDirs = ["Downloads", "Desktop"].map { home.appendingPathComponent($0).path }.filter(isDir)

        var launcherDirs = [home.appendingPathComponent("Emulation/tools/launchers").path]
        if let settings = try? String(contentsOf: home.appendingPathComponent(".config/EmuDeck/settings.sh"), encoding: .utf8),
           let emuPath = emuDeckSetting(settings, key: "emulationPath", home: home.path) {
            let extra = emuPath + "/tools/launchers"
            if !launcherDirs.contains(extra) { launcherDirs.append(extra) }
        }
        launcherDirs = launcherDirs.filter(isDir)

        func inSubfolders(of container: String, for e: Emulator) -> String? {
            for entry in list(container) where entry.lowercased().hasPrefix(e.baseName) {
                let level1 = container + "/" + entry
                guard isDir(level1) else { continue }
                if let exe = bestInDir(level1, for: e) { return exe }
                for child in list(level1) {
                    let level2 = level1 + "/" + child
                    if isDir(level2), let exe = bestInDir(level2, for: e) { return exe }
                }
            }
            return nil
        }
        func detect(_ e: Emulator) -> Launcher? {
            // 1. Direct binaries and AppImages, then 2. named subfolders.
            for dir in directDirs {
                if let exe = bestInDir(dir, for: e) { return Launcher(exe: exe) }
            }
            for dir in containerDirs {
                if let exe = inSubfolders(of: dir, for: e) { return Launcher(exe: exe) }
            }
            // 3. System and user Flatpak.
            if let id = e.flatpakID, flatpaks.contains(where: { fm.fileExists(atPath: $0.appendingPathComponent(id).path) }) {
                return Launcher(exe: "/usr/bin/flatpak", args: "run \(id)")
            }
            // 4. Loose copies.
            for dir in looseDirs {
                if let exe = bestInDir(dir, for: e) ?? inSubfolders(of: dir, for: e) { return Launcher(exe: exe) }
            }
            if e == .rpcs3 {
                for container in looseDirs + containerDirs {
                    for entry in list(container) {
                        let sub = container + "/" + entry
                        if isDir(sub), let exe = bestInDir(sub, for: e) { return Launcher(exe: exe) }
                    }
                }
            }
            // 5. EmuDeck `.sh` launchers only when nothing better was found.
            for dir in launcherDirs {
                if let sh = bestInDir(dir, for: e, scriptsOnly: true) { return Launcher(exe: sh) }
            }
            return nil
        }

        var found: [Emulator: Launcher] = [:]
        for e in Emulator.allCases {
            if let launcher = detect(e) { found[e] = launcher }
        }
        return found
    }

    /// Pure macOS detection over Applications folders: exact app name (via `installedApp`), versioned `.app` names, and one subfolder deep.
    static func detectMacOS(searchDirectories: [URL], bundleExecutable: ((URL) -> String?)? = nil) -> [Emulator: Launcher] {
        let fm = FileManager.default
        let resolveBundle = bundleExecutable ?? Self.bundleExecutable(at:)
        var listCache: [String: [String]] = [:]
        func list(_ dir: URL) -> [String] {
            if let cached = listCache[dir.path] { return cached }
            let entries = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            listCache[dir.path] = entries
            return entries
        }
        func isDir(_ url: URL) -> Bool {
            var d: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
        }

        // Collect all `.app` bundles at level 1 and one level down (`/Applications/*/`).
        var level1Apps: [URL] = []
        var level2Apps: [URL] = []
        for dir in searchDirectories where isDir(dir) {
            for entry in list(dir) {
                let child = dir.appendingPathComponent(entry)
                if entry.lowercased().hasSuffix(".app") {
                    level1Apps.append(child)
                } else if isDir(child) {
                    for sub in list(child) where sub.lowercased().hasSuffix(".app") {
                        level2Apps.append(child.appendingPathComponent(sub))
                    }
                }
            }
        }

        var found: [Emulator: Launcher] = [:]
        for e in Emulator.allCases {
            #if os(macOS)
            if let exact = e.installedApp(searchDirectories: searchDirectories), let exe = resolveBundle(exact) {
                found[e] = Launcher(exe: exe); continue
            }
            #endif
            for tier in [level1Apps, level2Apps] {
                let matching = tier.filter { match($0.path, allowBareDolphin: true) == e }
                guard !matching.isEmpty else { continue }
                if let picked = bestAppBundle(for: e, in: matching), let exe = resolveBundle(picked) {
                    found[e] = Launcher(exe: exe); break
                }
            }
        }
        return found
    }

    private static func bestAppBundle(for emulator: Emulator, in bundles: [URL]) -> URL? {
        let exactNames = Set(emulator.appNames.map { "\($0.lowercased()).app" })
        return bundles.sorted { a, b in
            let aExact = exactNames.contains(a.lastPathComponent.lowercased())
            let bExact = exactNames.contains(b.lastPathComponent.lowercased())
            if aExact != bExact { return aExact }
            // Prefer higher version numbers (e.g. PCSX2-v2.2.0.app over PCSX2-v2.0.0.app).
            let cmp = a.lastPathComponent.localizedStandardCompare(b.lastPathComponent)
            if cmp != .orderedSame { return cmp == .orderedDescending }
            return a.path < b.path
        }.first
    }

    /// Resolves a macOS `.app` bundle to its runnable executable, falling back to `Contents/MacOS/` when Info.plist is absent.
    public static func bundleExecutable(at appURL: URL) -> String? {
        let fm = FileManager.default
        if let exe = Bundle(url: appURL)?.executableURL?.path, fm.fileExists(atPath: exe) {
            return exe
        }
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS")
        let entries = ((try? fm.contentsOfDirectory(atPath: macOSDir.path)) ?? []).sorted()
        let execs = entries.map { macOSDir.appendingPathComponent($0).path }.filter { path in
            var d: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &d) && !d.boolValue && fm.isExecutableFile(atPath: path)
        }
        if let e = match(appURL.path, allowBareDolphin: true), let best = bestMatch(for: e, in: execs, allowBareDolphin: true) {
            return best
        }
        let appStem = appURL.deletingPathExtension().lastPathComponent.lowercased()
        return execs.first { ($0 as NSString).lastPathComponent.lowercased() == appStem } ?? execs.first
    }

    // MARK: Learning from Steam shortcuts

    /// Adds missing emulators and extra RetroArch core folders learned from the user's existing Steam shortcuts.
    static func learn(from shortcuts: [(exe: String, launchOptions: String)], into installed: Installed,
                      backslashEscapes: Bool = EmulatorLaunch.backslashEscapes,
                      fileExists: ((String) -> Bool)? = nil,
                      dirExists: ((String) -> Bool)? = nil,
                      bundleExecutable: ((URL) -> String?)? = nil) -> Installed {
        let fm = FileManager.default
        let checkFile = fileExists ?? { path in
            var d: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &d) && !d.boolValue
        }
        let checkDir = dirExists ?? { path in
            var d: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &d) && d.boolValue
        }
        let resolveBundle = bundleExecutable ?? Self.bundleExecutable(at:)

        var out = installed
        var directLearned: [Emulator: Launcher] = [:]
        var scriptLearned: [Emulator: Launcher] = [:]
        var seenCoreDirs = Set(out.coresDirectories.map(\.path))

        for s in shortcuts {
            if let parsed = EmulatorLaunch.parse(exe: s.exe, launchOptions: s.launchOptions, backslashEscapes: backslashEscapes),
               parsed.emulator == .retroarch, let core = parsed.coreFile, isAbsolutePath(core) {
                let parent = parentDirectory(of: core)
                if !parent.isEmpty, checkDir(parent), seenCoreDirs.insert(parent).inserted {
                    out.coresDirectories.append(URL(fileURLWithPath: parent))
                }
            }
            guard let extracted = EmulatorLaunch.extractLauncher(exe: s.exe, launchOptions: s.launchOptions, backslashEscapes: backslashEscapes),
                  out.emulators[extracted.emulator] == nil else { continue }
            var launcher = extracted.launcher
            if launcher.exe.lowercased().hasSuffix(".app") {
                guard let resolved = resolveBundle(URL(fileURLWithPath: launcher.exe)) else { continue }
                launcher.exe = resolved
            }
            guard checkFile(launcher.exe) else { continue }
            if extracted.isWrapperScript {
                if scriptLearned[extracted.emulator] == nil { scriptLearned[extracted.emulator] = launcher }
            } else if directLearned[extracted.emulator] == nil {
                directLearned[extracted.emulator] = launcher
            }
        }
        for (e, launcher) in directLearned where out.emulators[e] == nil { out.emulators[e] = launcher }
        for (e, launcher) in scriptLearned where out.emulators[e] == nil { out.emulators[e] = launcher }
        return out
    }

    // MARK: User-located emulator validation

    /// Validates a path typed or picked by the user for `emulator`. Refuses only missing paths, folders without the
    /// emulator, non-executable files, and files that clearly name a different known emulator.
    static func resolveLocated(_ rawPath: String, for emulator: Emulator,
                               isWindows: Bool = Self.isWindowsHost,
                               isExecutable: ((String) -> Bool)? = nil,
                               bundleExecutable: ((URL) -> String?)? = nil) -> (path: String?, error: String?) {
        let fm = FileManager.default
        let cleaned = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'"))
        guard !cleaned.isEmpty else { return (nil, "Choose a file for \(emulator.displayName).") }
        let expanded = (cleaned as NSString).expandingTildeInPath
        let name = (expanded.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        let resolveBundle = bundleExecutable ?? Self.bundleExecutable(at:)
        let checkExec: (String) -> Bool = isExecutable ?? { path in
            if isWindows {
                let ext = (path as NSString).pathExtension.lowercased()
                return ["exe", "bat", "cmd", "com"].contains(ext) && fm.fileExists(atPath: path)
            }
            return fm.isExecutableFile(atPath: path)
        }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: expanded, isDirectory: &isDir) else {
            return (nil, "Can't find \(name).")
        }

        if isDir.boolValue {
            if expanded.lowercased().hasSuffix(".app") {
                if let other = match(expanded, allowBareDolphin: true), other != emulator {
                    return (nil, "\(name) is \(other.displayName), not \(emulator.displayName).")
                }
                guard let exe = resolveBundle(URL(fileURLWithPath: expanded)) else {
                    return (nil, "\(name) doesn't contain a runnable app.")
                }
                if let other = match(exe, allowBareDolphin: true), other != emulator {
                    return (nil, "\(name) is \(other.displayName), not \(emulator.displayName).")
                }
                return (exe, nil)
            }
            // Folder: search directly inside and one level down for the emulator.
            if let found = findEmulator(emulator, inFolder: expanded, isWindows: isWindows, isExecutable: checkExec, bundleExecutable: resolveBundle) {
                return (found, nil)
            }
            return (nil, "Couldn't find \(emulator.displayName) in \(name).")
        }

        if let other = match(expanded, allowBareDolphin: isWindows), other != emulator {
            return (nil, "\(name) is \(other.displayName), not \(emulator.displayName).")
        }
        guard checkExec(expanded) else {
            return (nil, "\(name) isn't an executable file.")
        }
        return (expanded, nil)
    }

    private static func findEmulator(_ emulator: Emulator, inFolder folder: String, isWindows: Bool,
                                     isExecutable: (String) -> Bool, bundleExecutable: (URL) -> String?) -> String? {
        let fm = FileManager.default
        let sep = isWindows && folder.contains("\\") ? "\\" : "/"
        func searchLevel(_ dir: String) -> String? {
            let entries = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            let fullPaths = entries.map { dir.hasSuffix(sep) ? dir + $0 : dir + sep + $0 }
            let apps = fullPaths.filter { p in
                var d: ObjCBool = false
                return p.lowercased().hasSuffix(".app") && fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue
            }.map(URL.init(fileURLWithPath:))
            if let app = bestAppBundle(for: emulator, in: apps.filter { match($0.path, allowBareDolphin: true) == emulator }),
               let exe = bundleExecutable(app) {
                return exe
            }
            let execs = fullPaths.filter { p in
                var d: ObjCBool = false
                return fm.fileExists(atPath: p, isDirectory: &d) && !d.boolValue && isExecutable(p)
            }
            return bestMatch(for: emulator, in: execs, allowBareDolphin: isWindows)
        }
        if let direct = searchLevel(folder) { return direct }
        let subdirs = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted().map { folder.hasSuffix(sep) ? folder + $0 : folder + sep + $0 }
        for sub in subdirs {
            var d: ObjCBool = false
            guard fm.fileExists(atPath: sub, isDirectory: &d), d.boolValue, !sub.lowercased().hasSuffix(".app") else { continue }
            if let hit = searchLevel(sub) { return hit }
        }
        return nil
    }

    // MARK: Helpers

    #if os(Windows)
    static let isWindowsHost = true
    #else
    static let isWindowsHost = false
    #endif

    /// Parses the value after `REG_SZ` from `reg.exe query` output and normalizes forward slashes to backslashes.
    static func parseWindowsRegistryPath(_ output: String) -> String? {
        guard let raw = output.components(separatedBy: "REG_SZ").dropFirst().first?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return raw.replacingOccurrences(of: "/", with: "\\")
    }

    #if os(Windows)
    /// Existing local/removable drive letters (skips optical and missing roots so scanning stays fast).
    static func windowsDriveRoots() -> [String] {
        let mask = GetLogicalDrives()
        var drives: [String] = []
        for i in 0..<26 where (mask & (DWORD(1) << DWORD(i))) != 0 {
            let letter = Character(UnicodeScalar(65 + i)!)
            let root = "\(letter):\\"
            let kind = root.withCString(encodedAs: UTF16.self) { GetDriveTypeW($0) }
            if kind == UINT(DRIVE_FIXED) || kind == UINT(DRIVE_REMOVABLE) || kind == UINT(DRIVE_RAMDISK) {
                drives.append("\(letter):")
            }
        }
        return drives
    }

    /// Steam's install folder from the Windows registry, falling back to Program Files (x86).
    static func windowsSteamFolder(env: [String: String]) -> String {
        let reg = runProcess("C:\\Windows\\System32\\reg.exe", ["query", "HKCU\\Software\\Valve\\Steam", "/v", "SteamPath"]).output
        return parseWindowsRegistryPath(reg) ?? ((env["ProgramFiles(x86)"] ?? "C:\\Program Files (x86)") + "\\Steam")
    }
    #endif

    private static func emuDeckSetting(_ settings: String, key: String, home: String) -> String? {
        let prefix = "\(key)="
        guard let line = settings.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix(prefix) }) else { return nil }
        var value = line.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t"))
        if value.hasPrefix("~") { value = home + value.dropFirst() }
        value = value.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home)
        return value.isEmpty ? nil : value
    }

    static func isAbsolutePath(_ path: String) -> Bool {
        if path.hasPrefix("/") || path.hasPrefix("\\\\") { return true }
        let bytes = Array(path.utf8)
        return bytes.count >= 3
            && ((bytes[0] >= 65 && bytes[0] <= 90) || (bytes[0] >= 97 && bytes[0] <= 122))
            && bytes[1] == 58
            && (bytes[2] == 92 || bytes[2] == 47)
    }

    private static func parentDirectory(of path: String) -> String {
        guard let idx = path.lastIndex(where: { $0 == "/" || $0 == "\\" }) else { return "" }
        if idx == path.startIndex { return String(path[...idx]) }
        return String(path[..<idx])
    }
}
