import Foundation
import rcheevos

/// A RetroAchievements console (ids match rcheevos' RC_CONSOLE_* and the RA API).
public struct Console: Equatable, Sendable {
    public let id: Int
    public let folders: [String]
    /// RetroArch cores without the `_libretro.<ext>` suffix, default first.
    public let cores: [String]
    public var name: String {
        if id == Consoles.ps3.id { return "PlayStation 3" }
        guard let raw = UInt32(exactly: id) else { return "" }
        return String(cString: rc_console_name(raw))
    }
}

public enum Consoles {
    // Local platform only. Keep it out of RA's console lists and hash matching.
    static let ps3 = Console(id: -3, folders: ["ps3"], cores: [])
    // Consoles with no libretro core on macOS are left out: nothing can launch them.
    // Folder names include EmuDeck's (ES-DE's); cores include the ones its Steam ROM Manager parsers launch.
    public static let all: [Console] = [
        (1, ["genesis", "megadrive", "md", "megadrivejp", "genesiswide"], ["genesis_plus_gx", "picodrive", "genesis_plus_gx_wide", "blastem"]),
        (2, ["n64"], ["mupen64plus_next", "mupen64plus_next_gles3", "mupen64plus_next_gles2", "parallel_n64"]),
        (3, ["snes", "sfc", "superfamicom", "snesna", "sneshd"], ["snes9x", "bsnes", "mesen-s", "bsnes_hd_beta", "snes9x2010", "snes9x2005", "snes9x2002", "bsnes_mercury_balanced", "bsnes_mercury_accuracy", "bsnes_mercury_performance", "bsnes2014_balanced", "bsnes2014_accuracy", "bsnes2014_performance"]),
        (4, ["gb", "sgb"], ["gambatte", "sameboy", "mgba", "gearboy", "mesen-s"]),
        (5, ["gba"], ["mgba", "vbam", "vba_next", "gpsp"]),
        (6, ["gbc"], ["gambatte", "sameboy", "mgba", "gearboy"]),
        (7, ["nes", "famicom", "fc"], ["mesen", "fceumm", "nestopia", "quicknes"]),
        (8, ["pce", "pcengine", "tg16", "supergrafx"], ["mednafen_pce_fast", "mednafen_pce", "mednafen_supergrafx"]),
        (9, ["segacd", "megacd", "megacdjp"], ["genesis_plus_gx", "picodrive", "genesis_plus_gx_wide"]),
        (10, ["sega32x", "32x", "sega32xjp", "sega32xna"], ["picodrive"]),
        (11, ["mastersystem", "sms"], ["genesis_plus_gx", "picodrive", "gearsystem", "genesis_plus_gx_wide"]),
        (12, ["psx", "ps1", "playstation"], ["swanstation", "mednafen_psx_hw", "mednafen_psx", "pcsx_rearmed"]),
        (13, ["lynx", "atarilynx"], ["handy", "mednafen_lynx"]),
        (14, ["ngp", "ngpc"], ["mednafen_ngp", "race"]),
        (15, ["gamegear", "gg"], ["genesis_plus_gx", "gearsystem", "genesis_plus_gx_wide"]),
        (16, ["gamecube", "gc", "ngc"], ["dolphin"]),
        (17, ["jaguar", "atarijaguar"], ["virtualjaguar"]),
        (18, ["nds"], ["melondsds", "melonds", "desmume", "desmume2015"]),
        (19, ["wii"], ["dolphin"]),
        (21, ["ps2"], ["lrps2", "pcsx2"]),
        (23, ["odyssey2", "videopac"], ["o2em"]),
        (24, ["pokemini"], ["pokemini"]),
        (25, ["atari2600"], ["stella", "stella2023", "stella2014"]),
        (26, ["dos", "msdos"], ["dosbox_pure"]),
        (27, ["arcade", "fbneo", "fba", "mame", "neogeo", "naomi", "naomi2", "naomigd", "atomiswave", "cps", "cps1", "cps2", "cps3"], ["fbneo", "mame2003_plus", "mame", "mame2003", "mame2010", "mame2016", "fbalpha2012", "geolith", "flycast"]),
        (28, ["virtualboy", "vb"], ["mednafen_vb"]),
        (29, ["msx", "msx1", "msx2", "msxturbor"], ["bluemsx", "fmsx"]),
        (30, ["c64"], ["vice_x64sc", "vice_x64"]),
        (31, ["zx81"], ["81"]),
        (33, ["sg1000", "sg-1000"], ["genesis_plus_gx", "gearsystem"]),
        (34, ["vic20"], ["vice_xvic"]),
        (35, ["amiga", "amiga600", "amiga1200"], ["puae"]),
        (36, ["atarist"], ["hatari"]),
        (37, ["amstradcpc", "cpc"], ["cap32", "crocods"]),
        (39, ["saturn", "saturnjp"], ["mednafen_saturn", "yabause", "kronos"]),
        (40, ["dreamcast", "dc"], ["flycast"]),
        (41, ["psp"], ["ppsspp"]),
        (42, ["cdi", "cdimono1"], ["same_cdi"]),
        (43, ["3do"], ["opera"]),
        (44, ["colecovision", "coleco"], ["gearcoleco", "bluemsx"]),
        (45, ["intellivision"], ["freeintv"]),
        (46, ["vectrex"], ["vecx"]),
        (47, ["pc88"], ["quasi88"]),
        (48, ["pc98"], ["np2kai"]),
        (49, ["pcfx"], ["mednafen_pcfx"]),
        (50, ["atari5200"], ["a5200", "atari800"]),
        (51, ["atari7800"], ["prosystem"]),
        (52, ["x68000"], ["px68k"]),
        (53, ["wonderswan", "ws", "wsc", "wonderswancolor"], ["mednafen_wswan"]),
        (56, ["neogeocd", "neogeocdjp"], ["neocd"]),
        (57, ["channelf"], ["freechaf"]),
        (59, ["zxspectrum"], ["fuse"]),
        (60, ["gameandwatch"], ["gw"]),
        (62, ["3ds", "n3ds"], ["citra", "azahar", "lime3ds", "citra2018"]),
        (63, ["supervision"], ["potator"]),
        (64, ["x1"], ["x1"]),
        (65, ["tic80"], ["tic80"]),
        (66, ["to8", "thomson"], ["theodore"]),
        (68, ["pico"], ["picodrive"]),
        (69, ["megaduck"], ["sameduck"]),
        (71, ["arduboy"], ["arduous"]),
        (72, ["wasm4"], ["wasm4"]),
        (76, ["pcenginecd", "pcecd", "tgcd", "tg-cd"], ["mednafen_pce_fast", "mednafen_pce"]),
        (77, ["jaguarcd", "atarijaguarcd"], ["virtualjaguar"]),
        (78, ["dsi"], ["melondsds"]),
        (79, ["ti83"], ["numero"]),
        (80, ["uzebox"], ["uzem"]),
        (81, ["fds"], ["mesen", "fceumm", "nestopia"]),
    ].map { Console(id: $0.0, folders: $0.1, cores: $0.2) }

    public static func byID(_ id: Int) -> Console? { id == ps3.id ? ps3 : all.first { $0.id == id } }

    private static let byFolder = Dictionary(all.flatMap { c in c.folders.map { ($0, c) } }) { first, _ in first }

    public static func forFolder(_ folderName: String) -> Console? { byFolder[folderName.lowercased()] }

    /// Every console listing this core. Accepts a full path or a bare `x_libretro.dylib` (`.so`, `.dll`) name.
    public static func forCore(file: String) -> [Console] {
        let name = ((file.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        let core = name.hasSuffix("_libretro") ? String(name.dropLast("_libretro".count)) : name
        return all.filter { $0.cores.contains(core) }
    }

    /// Consoles that share a single representative console ID in rcheevos' extension iterator (`rc_hash_iterate`),
    /// because they use the exact same hashing algorithm.
    static let hashEquivalents: [Int: [Int]] = [
        1: [1, 10, 25, 57, 63, 69],  // .bin: Genesis, 32X, Atari 2600, Channel F, Supervision, Mega Duck
        4: [4, 6],                    // .gb: Game Boy and dual-mode GBC carts
        7: [7, 81],                   // .fds/.nes: NES and Famicom Disk System
        9: [9, 39],                   // .chd/.cue/.iso: Sega CD and Saturn
        18: [18, 78],                 // .nds: Nintendo DS and DSi
        29: [29, 57, 66],             // .rom: MSX, Channel F, Thomson TO-8
        30: [30, 59],                 // .tap: C64 and ZX Spectrum
    ]

    /// All console IDs whose RA hash algorithm matches `consoleId` when emitted by `rc_hash_iterate`.
    static func equivalentConsoles(for consoleId: Int) -> [Int] {
        hashEquivalents[consoleId] ?? [consoleId]
    }

    /// Consoles to try for a ROM: the emulator's own consoles narrowed by rcheevos' extension-based
    /// candidates (expanded to algorithm-equivalent consoles); the emulator's alone if they don't overlap;
    /// the fingerprints' if the emulator says nothing.
    public static func candidates(emulator: Emulator, coreFile: String?, fingerprints: [ConsoleHash]) -> [Int] {
        let own = emulator == .retroarch ? (coreFile.map { forCore(file: $0).map(\.id) } ?? []) : emulator.consoles
        let fromHashes = fingerprints.map(\.consoleId)
        let expanded = Set(fromHashes.flatMap(equivalentConsoles(for:)))
        let both = own.filter(expanded.contains)
        if !both.isEmpty { return both }
        return own.isEmpty ? fromHashes : own
    }
}
