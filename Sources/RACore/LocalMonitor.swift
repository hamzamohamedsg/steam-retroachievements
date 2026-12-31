import Foundation
#if os(Windows)
import WinSDK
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
    /// Whether one was saved within the last second: another save can follow right after.
    static func areFresh(_ saved: [String: Date?]) -> Bool {
        saved.values.contains { $0.map { abs($0.timeIntervalSinceNow) < 1 } ?? false }
    }

    /// When a file was last saved. On Windows a save fails while anyone has that file open, even to
    /// ask its date, and RPCS3 and RecompLauncher don't try again: an unlock could be lost. So this
    /// asks the folder instead.
    static func modified(_ path: String) -> Date? {
        #if os(Windows)
        var found = WIN32_FIND_DATAW()
        // The prefix: without it, Windows doesn't find paths over 260 characters.
        let name = path.dropFirst().hasPrefix(":") ? #"\\?\"# + path.replacingOccurrences(of: "/", with: #"\"#) : path
        guard let handle = (Array(name.utf16) + [0]).withUnsafeBufferPointer({ FindFirstFileW($0.baseAddress, &found) }), handle != INVALID_HANDLE_VALUE else { return nil }
        FindClose(handle)
        let ticks = UInt64(found.ftLastWriteTime.dwHighDateTime) << 32 | UInt64(found.ftLastWriteTime.dwLowDateTime)
        return Date(timeIntervalSince1970: Double(ticks) / 1e7 - 11_644_473_600)
        #else
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        #endif
    }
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
        guard panel.state != "error" else { read[appid] = nil; return Update() }
        let now = Date()
        var session = sessions[appid] ?? LocalSession<Source>(since: since ?? now)
        let fresh = session.changes(current, now: now, offset: provider.clockOffset)
        sessions[appid] = session
        return Update(panel: panel, unlocks: Array(fresh))
    }
}
