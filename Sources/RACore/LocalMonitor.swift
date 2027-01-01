import Foundation
#if os(Windows)
import WinSDK
#elseif os(macOS)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

protocol LocalSnapshot: Equatable, Sendable {
    var profile: String { get }
    var states: [String: PS3File.State] { get }
    /// False when a temporarily unreadable file shouldn't freeze `saved()`.
    var isComplete: Bool { get }
    /// Keep any previously read data for parts the source is still writing.
    mutating func mergeUnreadable(from previous: Self)
}

extension LocalSnapshot {
    var isComplete: Bool { true }
    mutating func mergeUnreadable(from previous: Self) {}
}

protocol LocalSource: Sendable {
    associatedtype Snapshot: LocalSnapshot
    func saved() -> [String: Date?]
    func snapshot() -> Snapshot?
    func panel(_ snapshot: Snapshot?, artwork: Bool) -> PanelPayload
    var clockOffset: TimeInterval { get }
}

extension LocalSource {
    var clockOffset: TimeInterval { 0 }
}

enum LocalFile {
    struct Metadata: Sendable {
        let size: UInt64
        let modified: Date
        let type: FileAttributeType
    }

    /// Whether one was saved within the last second: another save can follow right after.
    static func areFresh(_ saved: [String: Date?]) -> Bool {
        saved.values.contains { $0.map { abs($0.timeIntervalSinceNow) < 1 } ?? false }
    }

    /// Classifies Win32 file attributes, treating only symlink/mount-point reparse points as symbolic links
    /// so cloud placeholders (OneDrive `IO_REPARSE_TAG_CLOUD*`) still read as normal files or folders.
    static func classifyWindowsAttributes(flags: UInt32, reparseTag: UInt32) -> FileAttributeType {
        let reparsePoint: UInt32 = 0x0000_0400 // FILE_ATTRIBUTE_REPARSE_POINT
        let device: UInt32       = 0x0000_0040 // FILE_ATTRIBUTE_DEVICE
        let directory: UInt32    = 0x0000_0010 // FILE_ATTRIBUTE_DIRECTORY
        let symlinkTag: UInt32   = 0xA000_000C // IO_REPARSE_TAG_SYMLINK
        let mountTag: UInt32     = 0xA000_0003 // IO_REPARSE_TAG_MOUNT_POINT
        if flags & reparsePoint != 0, reparseTag == symlinkTag || reparseTag == mountTag {
            return .typeSymbolicLink
        }
        if flags & device != 0 { return .typeUnknown }
        if flags & directory != 0 { return .typeDirectory }
        return .typeRegular
    }

    #if os(Windows)
    /// Normalizes a path for Win32 wide APIs (`\\?\` avoids the 260-char limit and strips Foundation's leading slash on `/C:/...`).
    static func windowsPath(_ raw: String) -> String {
        var path = raw.replacingOccurrences(of: "/", with: #"\"#)
        if path.hasPrefix(#"\"#), path.dropFirst(2).hasPrefix(":") { path.removeFirst() }
        if path.hasPrefix(#"\\?\"#) { return path }
        return path.dropFirst().hasPrefix(":") ? #"\\?\"# + path : path
    }

    /// File size, modification date and type via Win32, avoiding both Foundation's signed 32-bit size
    /// conversion in Swift 6.4.2 (#29, traps on 2-4 GiB files) and opening the file handle (which breaks
    /// RPCS3/RecompLauncher saves on Windows).
    static func metadata(_ path: String) -> Metadata? {
        var found = WIN32_FIND_DATAW()
        var name = windowsPath(path)
        while name.count > 7, name.hasSuffix(#"\"#), !name.hasSuffix(#":\"#) { name.removeLast() }
        guard let handle = (Array(name.utf16) + [0]).withUnsafeBufferPointer({ FindFirstFileW($0.baseAddress, &found) }),
              handle != INVALID_HANDLE_VALUE else { return nil }
        FindClose(handle)
        let size = UInt64(found.nFileSizeHigh) << 32 | UInt64(found.nFileSizeLow)
        let ticks = UInt64(found.ftLastWriteTime.dwHighDateTime) << 32 | UInt64(found.ftLastWriteTime.dwLowDateTime)
        let modified = Date(timeIntervalSince1970: Double(ticks) / 1e7 - 11_644_473_600)
        let type = classifyWindowsAttributes(flags: UInt32(found.dwFileAttributes), reparseTag: UInt32(found.dwReserved0))
        return Metadata(size: size, modified: modified, type: type)
    }

    static func fileType(_ url: URL) -> FileAttributeType? {
        let name = windowsPath(url.path)
        let flags = name.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
        guard flags != DWORD.max else { return nil }
        let type: FileAttributeType
        if flags & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 {
            guard let meta = metadata(url.path) else { return nil }
            type = meta.type
        } else {
            type = classifyWindowsAttributes(flags: UInt32(flags), reparseTag: 0)
        }
        return type == .typeDirectory || type == .typeRegular ? type : nil
    }

    static func isSymlink(_ url: URL) -> Bool {
        let name = windowsPath(url.path)
        let flags = name.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
        guard flags != DWORD.max, flags & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) != 0 else { return false }
        return metadata(url.path)?.type == .typeSymbolicLink
    }

    static func isRegularFile(_ url: URL, followSymlinks: Bool = false) -> Bool {
        let target = followSymlinks ? url.resolvingSymlinksInPath() : url
        return fileType(target) == .typeRegular
    }

    static func modified(_ path: String) -> Date? { metadata(path)?.modified }
    #else
    static func metadata(_ path: String) -> Metadata? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let modified = (attrs[.modificationDate] as? Date) ?? .distantPast
        let type = (attrs[.type] as? FileAttributeType) ?? .typeUnknown
        return Metadata(size: size, modified: modified, type: type)
    }

    static func fileType(_ url: URL) -> FileAttributeType? {
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]),
              values.isSymbolicLink != true else { return nil }
        if values.isDirectory == true { return .typeDirectory }
        return values.isRegularFile == true ? .typeRegular : nil
    }

    static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    static func isRegularFile(_ url: URL, followSymlinks: Bool = false) -> Bool {
        if !followSymlinks { return fileType(url) == .typeRegular }
        // O_NONBLOCK keeps a FIFO/named pipe from blocking while fstat checks the target file type.
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        return fstat(fd, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    static func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
    #endif
}

struct LocalSession<Source: LocalSource> {
    var previous: Source.Snapshot?
    var announced = Set<String>()
    var since: Date

    /// `offset`: how far the clock that dates the entries is ahead.
    mutating func changes(_ current: Source.Snapshot, now: Date, offset: TimeInterval = 0) -> Set<String> {
        defer { previous = current }
        if let previous, previous.profile != current.profile {
            since = now
            announced.removeAll()
            return []
        }
        var fresh = Set<String>()
        // The first look comes a few seconds after the game started: what was earned in between is new too.
        for (key, state) in current.states where state.earned && previous?.states[key]?.earned != true {
            // Imports, syncs, and entries without a usable date update the panel without announcing.
            guard let date = state.date?.addingTimeInterval(-offset), date >= since, date <= now.addingTimeInterval(2),
                  announced.insert(key).inserted else { continue }
            fresh.insert(key)
        }
        return fresh
    }
}

/// One watcher per running Steam shortcut. No background work while idle.
actor LocalMonitor<Source: LocalSource> {
    struct Update: Encodable {
        var panel: PanelPayload?
        var unlocks: [String] = []
        /// The game has to be looked up again: the settings changed, or it wasn't found.
        var restart = false
    }
    private var sessions = [UInt32: LocalSession<Source>]()
    private var running = [UInt32: Source]()
    private var read = [UInt32: [String: Date?]]()

    /// What this shortcut was found to be when it started.
    func provider(_ appid: UInt32) -> Source? { running[appid] }

    /// The last snapshot read for this running shortcut, without re-opening disk files.
    func snapshot(_ appid: UInt32) -> Source.Snapshot? { sessions[appid]?.previous }

    /// The same game with more known about it. Not for one that isn't running.
    func replace(_ provider: Source, _ appid: UInt32) { if running[appid] != nil { running[appid] = provider } }

    func reset(_ appid: UInt32? = nil) {
        if let appid {
            sessions[appid] = nil
            running[appid] = nil
            read[appid] = nil
        } else {
            sessions.removeAll()
            running.removeAll()
            read.removeAll()
        }
    }

    /// `since`: when the game started.
    func poll(_ provider: Source, appid: UInt32, start: Bool, since: Date? = nil) -> Update {
        if start { reset(appid) }
        running[appid] = provider
        // Opens the files only after a save, and once it's over: another save can follow right after.
        let saved = provider.saved()
        if LocalFile.areFresh(saved) || !start && saved == read[appid] { return Update() }
        guard var current = provider.snapshot() else { return Update() }
        read[appid] = current.isComplete ? saved : nil
        if let previous = sessions[appid]?.previous { current.mergeUnreadable(from: previous) }
        guard sessions[appid]?.previous != current else { return Update() }
        let panel = provider.panel(current, artwork: true)
        guard panel.state != .error else { read[appid] = nil; return Update() }
        let now = Date()
        var session = sessions[appid] ?? LocalSession<Source>(since: since ?? now)
        let fresh = session.changes(current, now: now, offset: provider.clockOffset)
        sessions[appid] = session
        return Update(panel: panel, unlocks: Array(fresh))
    }
}
