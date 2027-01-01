import Foundation

/// The RetroAchievements emulators that load ROM files and run on macOS, Linux and Windows.
public enum Emulator: String, Codable, CaseIterable, Sendable {
    case retroarch, duckstation, pcsx2, ppsspp, dolphin, flycast, skyemu, rpcs3

    public var displayName: String {
        switch self {
        case .retroarch: "RetroArch"
        case .duckstation: "DuckStation"
        case .pcsx2: "PCSX2"
        case .ppsspp: "PPSSPP"
        case .dolphin: "Dolphin"
        case .flycast: "Flycast"
        case .skyemu: "SkyEmu"
        case .rpcs3: "RPCS3"
        }
    }

    /// Lowercased stem that executable, bundle, and folder names start with.
    public var baseName: String { rawValue }

    /// Flags that consume the next command-line word for this emulator (same short letter means different things across emulators).
    var flagsWithValue: Set<String> {
        switch self {
        case .retroarch:
            ["-L", "--libretro", "-c", "--config", "--appendconfig", "-s", "--save", "-S", "--savestate",
             "-e", "--entryslot", "-C", "--connect", "-P", "--play-replay", "-R", "--record-replay",
             "-r", "--record", "--recordconfig", "--subsystem", "--log-file", "--set-shader",
             "--nick", "--port", "--password", "--spectate-password", "--size",
             "--ups", "--bps", "--ips", "--xdelta", "--max-frames", "--max-frames-ss-path",
             "--libretro-database", "--command"]
        case .dolphin:
            ["-e", "--exec", "-C", "--config", "-u", "--user", "-v", "--video_backend",
             "-a", "--audio_emulation", "-n", "--nand_title", "-m", "--movie", "--save_state", "--platform"]
        case .pcsx2:
            ["-elf", "--elf", "-state", "--state", "-statefile", "--statefile", "-logfile", "--logfile",
             "-gameargs", "--gameargs", "-cfg", "--cfg", "-cfgpath", "--cfgpath",
             "-gs", "-pad", "-spu2", "-cdvd", "-usb", "-fw", "-dev9"]
        case .duckstation:
            ["-state", "--state", "-statefile", "--statefile", "-settings", "--settings",
             "-logfile", "--logfile", "-log", "--log", "-controller", "--controller"]
        case .ppsspp:
            ["--state", "--log", "--loglevel", "--root", "--cpu", "--graphics", "--scale", "--timeout", "--appendconfig"]
        case .flycast:
            ["-config", "--config"]
        case .rpcs3:
            ["--user-id", "--config", "--input-config", "--savestate", "--last-savestate", "--rsx-capture", "--game-screen", "--hidpi",
             "--dpi-rounding", "--style", "--stylesheet", "--high-res-timer", "--installfw", "--installpkg", "--decrypt"]
        case .skyemu:
            []
        }
    }

    public var appNames: [String] {
        switch self {
        case .ppsspp: ["PPSSPPSDL", "PPSSPP"]
        default: [displayName]
        }
    }

    /// Executable names on Linux, then Windows (without `.exe`).
    public var binaryNames: [String] {
        switch self {
        case .retroarch: ["retroarch"]
        case .duckstation: ["duckstation-qt", "duckstation-qt-x64-ReleaseLTCG"]
        case .pcsx2: ["pcsx2-qt", "pcsx2-qtx64"]
        case .ppsspp: ["PPSSPPSDL", "PPSSPPWindows64"]
        case .dolphin: ["dolphin-emu", "Dolphin"]
        case .flycast: ["flycast"]
        case .skyemu: ["SkyEmu"]
        case .rpcs3: ["rpcs3"]
        }
    }

    /// The Flathub app id: how Steam Deck and many Linux desktops install emulators.
    public var flatpakID: String? {
        switch self {
        case .retroarch: "org.libretro.RetroArch"
        case .duckstation: "org.duckstation.DuckStation"
        case .pcsx2: "net.pcsx2.PCSX2"
        case .ppsspp: "org.ppsspp.PPSSPP"
        case .dolphin: "org.DolphinEmu.dolphin-emu"
        case .flycast: "org.flycast.Flycast"
        case .skyemu: nil
        case .rpcs3: "net.rpcs3.RPCS3"
        }
    }

    /// Empty for RetroArch, whose console comes from the core.
    public var consoles: [Int] {
        switch self {
        case .retroarch: []
        case .duckstation: [12]
        case .pcsx2: [21]
        case .ppsspp: [41]
        case .dolphin: [16, 19]
        case .flycast: [40, 27]
        case .skyemu: [4, 6, 5]
        case .rpcs3: [Consoles.ps3.id]
        }
    }

    public func launchOptions(rom: String, coreFile: String?) -> String {
        switch self {
        case .retroarch: "-f -L \"\(coreFile ?? "")\" \"\(rom)\""
        case .duckstation, .pcsx2: "-batch -- \"\(rom)\""
        case .rpcs3: "--no-gui \"\(rom)\""
        case .dolphin: "-b -e \"\(rom)\""
        case .ppsspp, .flycast, .skyemu: "\"\(rom)\""
        }
    }
}

public struct EmulatorLaunch: Equatable, Sendable {
    public let emulator: Emulator
    public let coreFile: String?
    public let romPath: String?
    /// The RPCS3 user the shortcut asks for.
    public let userID: String?

    public init(emulator: Emulator, coreFile: String?, romPath: String?, userID: String? = nil) {
        self.emulator = emulator; self.coreFile = coreFile; self.romPath = romPath; self.userID = userID
    }

    /// ROM-like extensions preferred over unknown flag leftovers when picking the ROM from positional arguments.
    static let romExtensions: Set<String> = [
        "m3u", "chd", "cue", "iso", "cso", "zso", "pbp", "gdi", "cdi", "rvz", "wbfs", "gcz", "gcm", "ciso", "wia", "dol", "elf", "wad", "nkit",
        "sfc", "smc", "fig", "swc", "bs", "nes", "unf", "unif", "fds", "gb", "gbc", "gba", "nds", "dsi", "3ds", "cci", "cxi", "cia",
        "z64", "n64", "v64", "ndd", "md", "gen", "smd", "32x", "sms", "gg", "sg", "bin", "pce", "sgx", "lnx", "ngp", "ngc",
        "j64", "jag", "min", "a26", "a52", "a78", "dosz", "vb", "rom", "mx1", "mx2", "dsk", "d64", "t64", "prg", "crt",
        "p", "tzx", "adf", "hdf", "lha", "st", "msa", "stx", "sna", "cdt", "col", "int", "vec", "d88", "d98", "fdi", "hdi",
        "dim", "xdf", "ws", "wsc", "chf", "tap", "z80", "mgw", "sv", "2d", "tic", "k7", "fd", "sap", "hex", "wasm", "8xp", "8xk", "uze",
        "zip", "7z", "rar", "gz", "img", "mdf", "mds", "ccd", "ecm", "nrg", "toc",
    ]

    #if os(Windows)
    public static let backslashEscapes = false  // backslashes are path separators there
    #else
    public static let backslashEscapes = true
    #endif

    /// nil when the shortcut doesn't launch a supported emulator. Words after the Target's path are arguments too:
    /// Steam ROM Manager's "append arguments to executable" (EmuDeck's default) puts them there and leaves Launch Options empty.
    /// Launch Options with `%command%` get the Target in its place, so what comes before it is env vars and wrappers (gamemoderun, mangohud).
    /// An unquoted Windows path ending directly in an executable (no trailing arguments), e.g. `C:\Program Files\RetroArch\retroarch.exe`.
    private static func isBareWindowsExe(_ exe: String) -> Bool {
        guard exe.dropFirst().hasPrefix(":"), !exe.contains("\"") else { return false }
        let lower = exe.lowercased()
        guard !lower.contains(".exe "), !lower.contains(".bat "), !lower.contains(".cmd ") else { return false }
        return lower.hasSuffix(".exe") || lower.hasSuffix(".bat") || lower.hasSuffix(".cmd")
    }

    public static func parse(exe: String, launchOptions: String, backslashEscapes: Bool = EmulatorLaunch.backslashEscapes) -> EmulatorLaunch? {
        let target = isBareWindowsExe(exe) ? [exe] : tokenize(exe, backslashEscapes: backslashEscapes), options = tokenize(launchOptions, backslashEscapes: backslashEscapes)
        if let args = rpcs3AppArguments(target.first ?? exe) { return parse(exePath: "rpcs3", args: args) }
        let after = options.firstIndex(of: "%command%").map { options[($0 + 1)...] } ?? options[...]
        return parse(exePath: target.first ?? exe, args: Array(target.dropFirst() + after))
    }

    /// On macOS, RPCS3's own Steam shortcut is a small app named after the game, whose script opens RPCS3 with the game's arguments.
    private static func rpcs3AppArguments(_ exe: String) -> [String]? {
        let inside = "/Contents/MacOS/launcher"
        guard exe.hasSuffix(".app") || exe.hasSuffix(".app" + inside) else { return nil }
        let script = URL(fileURLWithPath: exe.hasSuffix(inside) ? exe : exe + inside)
        guard let bytes = PS3File.read(script, limit: 4096) else { return nil }
        let text = String(decoding: bytes, as: UTF8.self)
        return text.range(of: "open -b net.rpcs3.rpcs3 --args ").map { tokenize(String(text[$0.upperBound...]), backslashEscapes: true) }
    }

    /// Where the program is in `arch`'s arguments: after its options, of which `-e NAME=value` and `-d NAME` are two words.
    private static func archProgram(_ args: [String]) -> Int? {
        args.indices.first { i in !args[i].hasPrefix("-") && (i == 0 || !["-e", "-d", "-arch"].contains(args[i - 1])) }
    }

    static func parse(exePath: String, args: [String]) -> EmulatorLaunch? {
        var args = args
        let last = exePath.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? exePath
        let lowerLast = last.lowercased()
        // `arch -arm64 <emulator> …`: Steam on macOS launches games as x86_64, so shortcuts wrap emulators in arch.
        if last == "arch" {
            guard let i = archProgram(args) else { return nil }
            return parse(exePath: args[i], args: Array(args[(i + 1)...]))
        }
        // `env VAR=value … <emulator> …`
        if last == "env" {
            guard let i = args.firstIndex(where: { !$0.hasPrefix("-") && !$0.contains("=") }) else { return nil }
            return parse(exePath: args[i], args: Array(args[(i + 1)...]))
        }
        // Common Linux/macOS wrappers placed directly in Target.
        if ["gamemoderun", "mangohud", "prime-run", "steam-run"].contains(lowerLast) {
            guard let i = args.firstIndex(where: { !$0.hasPrefix("-") && !$0.contains("=") }) else { return nil }
            return parse(exePath: args[i], args: Array(args[(i + 1)...]))
        }
        if lowerLast == "gamescope", let sep = args.firstIndex(of: "--"), sep + 1 < args.count {
            return parse(exePath: args[sep + 1], args: Array(args[(sep + 2)...]))
        }
        if lowerLast == "firejail" {
            guard let i = args.firstIndex(where: { !$0.hasPrefix("-") }) else { return nil }
            return parse(exePath: args[i], args: Array(args[(i + 1)...]))
        }
        if ["sh", "bash", "zsh"].contains(lowerLast),
           let c = args.firstIndex(of: "-c"), c + 1 < args.count {
            let words = tokenize(args[c + 1], backslashEscapes: true)
            guard let first = words.first else { return nil }
            return parse(exePath: first, args: Array(words.dropFirst()))
        }
        // EmuDeck for Windows: `cmd /k start … powershell … -Command "& {<launcher>.ps1 '<arg>' '<rom>'}" …`, or `powershell -File <launcher>.ps1 …`.
        if ["cmd", "cmd.exe", "powershell.exe", "pwsh.exe"].contains(lowerLast) {
            if let i = args.firstIndex(where: { $0.lowercased() == "-file" }), i + 1 < args.count {
                return parse(exePath: args[i + 1], args: Array(args[(i + 2)...]))
            }
            guard let i = args.firstIndex(where: { $0.lowercased() == "-command" }), i + 1 < args.count else { return nil }
            var script = args[i + 1].trimmingCharacters(in: .whitespaces)
            if script.hasPrefix("&") { script = script.dropFirst().trimmingCharacters(in: .whitespaces) }
            if script.hasPrefix("{"), script.hasSuffix("}") { script = String(script.dropFirst().dropLast()) }
            let words = tokenize(script, backslashEscapes: false)
            guard let launcher = words.first else { return nil }
            return parse(exePath: launcher, args: Array(words.dropFirst()))
        }
        // `flatpak run [options] <app id> …`
        if last == "flatpak" {
            guard let r = args.firstIndex(of: "run"), let i = args[(r + 1)...].firstIndex(where: { !$0.hasPrefix("-") }) else { return nil }
            return parse(exePath: args[i], args: Array(args[(i + 1)...]))
        }
        let emulator: Emulator
        if ["open", "/usr/bin/open"].contains(exePath) {
            let bundleMap: [String: Emulator] = [
                "net.rpcs3.rpcs3": .rpcs3, "org.libretro.retroarch": .retroarch,
                "org.duckstation.duckstation": .duckstation, "net.pcsx2.pcsx2": .pcsx2,
                "org.dolphin-emu.dolphin": .dolphin, "org.ppsspp.ppsspp": .ppsspp, "org.flycast.flycast": .flycast,
            ]
            if let i = args.firstIndex(where: { $0 == "-a" }), i + 1 < args.count,
               let e = EmulatorFinder.match(args[i + 1], allowBareDolphin: true) {
                emulator = e
                if let sep = args.firstIndex(of: "--args") {
                    args = Array(args[(sep + 1)...])
                } else {
                    // `open -a App.app "/path/to/rom"` passes the file directly without `--args`.
                    var rest = args
                    rest.removeSubrange(i...(i + 1))
                    args = rest.filter { !$0.hasPrefix("-") }
                }
            } else if let i = args.firstIndex(where: { $0 == "-b" }), i + 1 < args.count,
                      let e = bundleMap[args[i + 1].lowercased()] ?? EmulatorFinder.match(args[i + 1], allowBareDolphin: true) {
                emulator = e
                if let sep = args.firstIndex(of: "--args") {
                    args = Array(args[(sep + 1)...])
                } else {
                    var rest = args
                    rest.removeSubrange(i...(i + 1))
                    args = rest.filter { !$0.hasPrefix("-") }
                }
            } else {
                return nil
            }
        } else {
            guard let e = match(exePath) else { return nil }
            emulator = e
        }

        let valueFlags = emulator.flagsWithValue
        let takesValue = { (flag: String) -> Bool in
            if valueFlags.contains(flag) { return true }
            return flag.count > 2 && valueFlags.contains(flag.lowercased())
        }

        var core: String?, explicitRom: String?, elfPath: String?, userID: String?
        var positionals: [String] = []
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--" {
                // For RPCS3, what follows goes to the game that was already named.
                if i + 1 < args.count, emulator != .rpcs3 || positionals.isEmpty { explicitRom = args[i + 1] }
                break
            } else if emulator == .retroarch, a.hasPrefix("--libretro=") {
                core = String(a.dropFirst("--libretro=".count))
            } else if emulator == .dolphin, a.hasPrefix("--exec=") {
                explicitRom = String(a.dropFirst("--exec=".count))
            } else if emulator == .pcsx2, a.lowercased().hasPrefix("--elf=") {
                elfPath = String(a.dropFirst("--elf=".count))
            } else if emulator == .rpcs3, a.hasPrefix("--user-id=") {
                userID = String(a.dropFirst("--user-id=".count))
            } else if takesValue(a) {
                if emulator == .retroarch, (a == "-L" || a == "--libretro"), i + 1 < args.count { core = args[i + 1] }
                if emulator == .dolphin, (a == "-e" || a == "--exec"), i + 1 < args.count { explicitRom = args[i + 1] }
                if emulator == .pcsx2, (a.lowercased() == "-elf" || a.lowercased() == "--elf"), i + 1 < args.count { elfPath = args[i + 1] }
                if emulator == .rpcs3, a == "--last-savestate", i + 1 < args.count { explicitRom = args[i + 1] }  // by its game
                if emulator == .rpcs3, a == "--user-id", i + 1 < args.count { userID = args[i + 1] }
                i += 1
            } else if !a.hasPrefix("-") {
                positionals.append(a)
            }
            i += 1
        }
        // RPCS3 starts the first one and hands the rest to the game.
        let candidates = emulator == .rpcs3 ? Array(positionals.prefix(1)) : positionals
        let rom = explicitRom.map(stripLegacyQuotes) ?? bestRomCandidate(candidates.map(stripLegacyQuotes)) ?? elfPath.map(stripLegacyQuotes)
        return EmulatorLaunch(emulator: emulator, coreFile: core, romPath: rom, userID: userID)
    }

    /// Extracts the runnable launcher from a shortcut (unwrapping `arch`/`env`/`flatpak`/`open`); skips `.ps1` `-Command` wrappers
    /// that can't be started by appending emulator arguments.
    static func extractLauncher(exe: String, launchOptions: String,
                                backslashEscapes: Bool = EmulatorLaunch.backslashEscapes) -> (emulator: Emulator, launcher: Launcher, isWrapperScript: Bool)? {
        let target = isBareWindowsExe(exe) ? [exe] : tokenize(exe, backslashEscapes: backslashEscapes), options = tokenize(launchOptions, backslashEscapes: backslashEscapes)
        let after = options.firstIndex(of: "%command%").map { options[($0 + 1)...] } ?? options[...]
        return extractLauncher(exePath: target.first ?? exe, args: Array(target.dropFirst() + after))
    }

    private static func extractLauncher(exePath: String, args: [String]) -> (emulator: Emulator, launcher: Launcher, isWrapperScript: Bool)? {
        let last = exePath.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? exePath
        let lowerLast = last.lowercased()
        if last == "arch" {
            guard let i = archProgram(args) else { return nil }
            return extractLauncher(exePath: args[i], args: Array(args[(i + 1)...]))
        }
        if last == "env" {
            guard let i = args.firstIndex(where: { !$0.hasPrefix("-") && !$0.contains("=") }) else { return nil }
            return extractLauncher(exePath: args[i], args: Array(args[(i + 1)...]))
        }
        if ["cmd", "cmd.exe", "powershell.exe", "pwsh.exe"].contains(lowerLast) {
            if ["powershell.exe", "pwsh.exe"].contains(lowerLast),
               let i = args.firstIndex(where: { $0.lowercased() == "-file" }), i + 1 < args.count,
               let e = match(args[i + 1]) {
                let prefix = args[..<i].joined(separator: " ")
                let fileArg = "-File \"\(args[i + 1])\""
                return (e, Launcher(exe: exePath, args: prefix.isEmpty ? fileArg : "\(prefix) \(fileArg)"), true)
            }
            return nil
        }
        if last == "flatpak" {
            guard let r = args.firstIndex(of: "run"), let i = args[(r + 1)...].firstIndex(where: { !$0.hasPrefix("-") }),
                  let e = match(args[i]) else { return nil }
            // `--filesystem=…` is what lets it reach games on another drive.
            let access = args[r..<i].filter { $0.hasPrefix("--filesystem=") }.map { "\"\($0)\" " }.joined()
            return (e, Launcher(exe: exePath, args: "run \(access)\(args[i])"), false)
        }
        if ["open", "/usr/bin/open"].contains(exePath) {
            guard let i = args.firstIndex(where: { $0 == "-a" }), i + 1 < args.count else { return nil }
            let app = args[i + 1]
            guard app.contains("/") || app.lowercased().hasSuffix(".app"),
                  let e = EmulatorFinder.match(app, allowBareDolphin: true) else { return nil }
            return (e, Launcher(exe: app), false)
        }
        guard let e = match(exePath) else { return nil }
        let lower = exePath.lowercased()
        if lower.hasSuffix(".ps1") { return nil }
        return (e, Launcher(exe: exePath), lower.hasSuffix(".sh"))
    }

    private static func stripLegacyQuotes(_ s: String) -> String {
        // Older EmuDeck parsers quote the ROM as "'/path'"; its launchers strip the inner quotes too.
        s.count > 1 && s.hasPrefix("'") && s.hasSuffix("'") ? String(s.dropFirst().dropLast()) : s
    }

    private static func bestRomCandidate(_ candidates: [String]) -> String? {
        guard candidates.count > 1 else { return candidates.first }
        let fm = FileManager.default
        var best: (value: String, score: Int)?
        for c in candidates {
            let ext = (c.replacingOccurrences(of: "\\", with: "/") as NSString).pathExtension.lowercased()
            let hasRomExt = !ext.isEmpty && romExtensions.contains(ext)
            var isDir: ObjCBool = false
            let isFile = fm.fileExists(atPath: c, isDirectory: &isDir) && !isDir.boolValue
            let score = (hasRomExt ? 2 : 0) + (isFile ? 1 : 0)
            if best == nil || score >= best!.score { best = (c, score) }
        }
        return best?.value
    }

    @TaskLocal static var scopedLocated: LocatedEmulators?
    private static let globalLocated = LocatedEmulators()

    static func withLocated<T>(_ store: LocatedEmulators, _ body: () throws -> T) rethrows -> T {
        try $scopedLocated.withValue(store, operation: body)
    }

    static func withLocated<T>(_ store: LocatedEmulators, _ body: () async throws -> T) async rethrows -> T {
        try await $scopedLocated.withValue(store, operation: body)
    }

    /// Has the games of a located emulator recognized by its path (scoped to the active handler when inside `withLocated`).
    static func remember(_ emulator: Emulator, at path: String) {
        (scopedLocated ?? globalLocated).remember(emulator, at: path)
    }

    /// Drops previously located paths for `emulator` so forgotten or replaced paths stop matching.
    static func forget(_ emulator: Emulator) {
        (scopedLocated ?? globalLocated).forget(emulator)
    }

    /// Unified name matcher shared with on-disk emulator detection, plus the programs the user located.
    static func match(_ path: String) -> Emulator? {
        EmulatorFinder.match(path) ?? (scopedLocated ?? globalLocated).match(path)
    }

    /// Shell-style splitting: double quotes, single quotes and (unless turned off) backslash escapes.
    static func tokenize(_ s: String, backslashEscapes: Bool = EmulatorLaunch.backslashEscapes) -> [String] {
        var tokens: [String] = [], current = "", inToken = false
        var quote: Character?
        var escaped = false
        for ch in s {
            if escaped { current.append(ch); escaped = false; inToken = true; continue }
            if backslashEscapes && ch == "\\" && quote != "'" { escaped = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; inToken = true; continue }
            if ch.isWhitespace {
                if inToken { tokens.append(current); current = ""; inToken = false }
                continue
            }
            current.append(ch); inToken = true
        }
        if inToken { tokens.append(current) }
        return tokens
    }
}

/// Instance-owned map of user-located emulator paths so parallel handlers and tests never leak state globally.
final class LocatedEmulators: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: Emulator] = [:]

    private static func key(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/").lowercased()
    }

    func remember(_ emulator: Emulator, at path: String) {
        lock.withLock { entries[Self.key(path)] = emulator }
    }

    func forget(_ emulator: Emulator) {
        lock.withLock { entries = entries.filter { $0.value != emulator } }
    }

    func match(_ path: String) -> Emulator? {
        lock.withLock { entries[Self.key(path)] }
    }
}
