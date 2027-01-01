import Foundation
import rcheevos
import CHDReader

public enum Unreadable: Equatable, Sendable { case missing, blocked }
public enum HashResult: Equatable, Sendable { case hash(String), unsupportedFormat, unreadable(Unreadable) }
public struct ConsoleHash: Equatable, Sendable {
    public let consoleId: Int
    public let hash: String
    public init(consoleId: Int, hash: String) { self.consoleId = consoleId; self.hash = hash }
}

public protocol Fingerprinting: Sendable {
    func fingerprint(romPath: String, consoleId: Int) -> HashResult
    func allFingerprints(romPath: String) -> [ConsoleHash]
}

/// ROM fingerprints computed with RetroAchievements' own rcheevos library, the same code emulators use.
public struct RomHasher: Fingerprinting {
    static let arcade = 27, msDos = 26, gameCube = 16
    // The largest cartridge dump (DS) is 512 MiB; disc images in a zip or 7z aren't hashable from memory anyway.
    static let archiveLimit = 512 << 20
    private static let sevenZipTables: Void = sevenzip_init()

    public init() {}

    public func fingerprint(romPath: String, consoleId: Int) -> HashResult {
        guard let id = UInt32(exactly: consoleId), id > 0 else { return .unsupportedFormat }
        let romPath = Self.followPlaylist(romPath)
        if let problem = Self.precheck(romPath) { return problem }
        return withIterator(romPath: romPath, consoleId: consoleId, failed: .unsupportedFormat) { it, _ in
            var hash = [CChar](repeating: 0, count: 33)
            return rc_hash_generate(&hash, id, &it) != 0 ? .hash(Self.string(hash)) : .unsupportedFormat
        }
    }

    /// Extensions rcheevos doesn't list in its extension table (so it would otherwise fall back to Game Boy),
    /// mapped to their exact RA console ID.
    private static let extraExtensionConsoles: [String: Int] = [
        "gen": 1, "smd": 1, "32x": 10, "ngp": 14, "gcm": 16, "j64": 17, "a52": 50, "ws": 53, "dsi": 78,
    ]

    /// Extensions that rcheevos cannot hash directly (compressed disc images, archives, etc.) — prevent silent Game Boy fallback.
    private static let unhashableExtensions: Set<String> = [
        "cso", "zso", "wbfs", "gcz", "ciso", "wia", "cdi", "nkit", "rar", "gz", "img", "mdf", "mds", "ccd", "ecm", "nrg", "toc",
    ]

    public func allFingerprints(romPath: String) -> [ConsoleHash] {
        let romPath = Self.followPlaylist(romPath)
        if Self.precheck(romPath) != nil { return [] }
        let ext = URL(fileURLWithPath: romPath).pathExtension.lowercased()
        if Self.unhashableExtensions.contains(ext) { return [] }
        var openedArchive = false
        var skippedUnhashable = false
        var results: [ConsoleHash] = withIterator(romPath: romPath, consoleId: nil, failed: [ConsoleHash]()) { it, innerName in
            if innerName != nil { openedArchive = true }
            let effectiveExt = innerName.map { URL(fileURLWithPath: $0).pathExtension.lowercased() } ?? ext
            if Self.unhashableExtensions.contains(effectiveExt) {
                skippedUnhashable = true
                return [ConsoleHash]()
            }
            if let mapped = Self.extraExtensionConsoles[effectiveExt] {
                withUnsafeMutableBytes(of: &it.consoles) { buf in
                    for i in 0..<buf.count { buf[i] = 0 }
                    buf[0] = UInt8(mapped)
                }
            }
            var out: [ConsoleHash] = []
            var hash = [CChar](repeating: 0, count: 33)
            while rc_hash_iterate(&hash, &it) != 0 {
                let console = withUnsafeBytes(of: it.consoles) { Int($0[Int(it.index) - 1]) }
                // rcheevos falls back to RC_CONSOLE_GAMEBOY (4) for any unknown extension; drop that false match unless it's actually .gb.
                if console == 4 && effectiveExt != "gb" { continue }
                out.append(ConsoleHash(consoleId: console, hash: Self.string(hash)))
            }
            return out
        }
        // Valid Arcade ROM sets (.zip/.7z of chip files like 201-p1.p1) have no cartridge extension inside; hash the archive itself as Arcade.
        // Never fall back to filename hashing when opening the archive failed (corrupt/oversized) or held an unhashable disc format (e.g. .cso).
        if results.isEmpty && openedArchive && !skippedUnhashable && (ext == "zip" || ext == "7z") {
            if case .hash(let h) = fingerprint(romPath: romPath, consoleId: Self.arcade) {
                results.append(ConsoleHash(consoleId: Self.arcade, hash: h))
            }
        }
        return results
    }

    static func string(_ chars: [CChar]) -> String {
        String(decoding: chars.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// rcheevos only follows .m3u for whole-file consoles, so resolve the first entry here.
    static func followPlaylist(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        guard url.pathExtension.lowercased() == "m3u",
              let entry = Scanner.playlistEntries(url)?.first else { return path }
        return Scanner.referencedURL(entry, in: url).path
    }

    /// Missing and unreadable files never reach rcheevos.
    static func precheck(_ path: String) -> HashResult? {
        #if os(Windows)
        // The C runtime's open() reads the path in the ANSI code page, so a name like "Pokémon.nes" looks missing.
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return .unreadable(.missing) }
        guard !isDirectory.boolValue else { return .unsupportedFormat }
        guard FileManager.default.isReadableFile(atPath: path) else { return .unreadable(.blocked) }
        #else
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 {
            return errno == ENOENT ? .unreadable(.missing) : (errno == EACCES || errno == EPERM ? .unreadable(.blocked) : .unsupportedFormat)
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .unsupportedFormat }
        #endif
        return nil
    }

    /// Runs `body` with an iterator over the file, the first file inside a zip or 7z (except arcade and MS-DOS, where
    /// rcheevos hashes the archive itself), or the disc inside a GameCube rvz. `failed` is the answer for unreadable contents.
    private func withIterator<T>(romPath: String, consoleId: Int?, failed: T, _ body: (inout rc_hash_iterator_t, String?) -> T) -> T {
        var it = rc_hash_iterator_t()
        defer { rc_hash_destroy_iterator(&it) }
        let ext = URL(fileURLWithPath: romPath).pathExtension.lowercased()
        // Empty or nested playlists must never recurse back through the C reader.
        if ext == "m3u" { return failed }
        if ext == "zip" || ext == "7z", consoleId != Self.arcade, consoleId != Self.msDos {
            if let (name, bytes) = ext == "zip" ? Self.firstZipEntry(romPath) : Self.firstSevenZipEntry(romPath) {
                return bytes.withUnsafeBytes { buf in
                    rc_hash_initialize_iterator(&it, name, buf.bindMemory(to: UInt8.self).baseAddress, buf.count)
                    return body(&it, name)
                }
            }
            return failed  // hashing the archive's own bytes would give a wrong hash
        }
        if ext == "rvz" {
            guard consoleId == nil || consoleId == Self.gameCube else { return failed }
            rc_hash_initialize_iterator(&it, romPath, nil, 0)
            rvz_filereader_install(&it)
            if consoleId == nil { withUnsafeMutableBytes(of: &it.consoles) { $0[0] = UInt8(Self.gameCube) } }
            let result = body(&it, nil)
            return rvz_read_failed() != 0 ? failed : result
        }
        rc_hash_initialize_iterator(&it, romPath, nil, 0)
        if ext == "chd" { chd_cdreader_install(&it) }
        return body(&it, nil)
    }

    // shortcut: hashes the first file in the zip; upgrade if multi-file zips show up
    static func firstZipEntry(_ path: String, limit: Int = archiveLimit) -> (String, Data)? {
        // Mapped, so only the first file's bytes are read; Foundation opens any Unicode path, which Windows' tar couldn't.
        guard let zip = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
        var name: UnsafeMutablePointer<CChar>?, bytes: UnsafeMutablePointer<UInt8>?, size = 0
        guard zip.withUnsafeBytes({ zip_first_file($0.baseAddress, $0.count, limit, &name, &bytes, &size) }) != 0, let name, let bytes else { return nil }
        defer { free(name) }
        return (String(cString: name), Data(bytesNoCopy: bytes, count: size, deallocator: .free))
    }

    // shortcut: decodes the whole solid block into memory, so a block over the limit is refused; upgrade to streaming if big sets need it
    static func firstSevenZipEntry(_ path: String, limit: Int = archiveLimit) -> (String, Data)? {
        _ = sevenZipTables
        var name: UnsafeMutablePointer<UInt16>?, nameLength = 0, bytes: UnsafeMutablePointer<UInt8>?, size = 0
        guard sevenzip_first_file(path, limit, &name, &nameLength, &bytes, &size) != 0, let name, let bytes else { return nil }
        defer { free(name) }
        return (String(decoding: UnsafeBufferPointer(start: name, count: nameLength), as: UTF16.self),
                Data(bytesNoCopy: bytes, count: size, deallocator: .free))
    }
}
