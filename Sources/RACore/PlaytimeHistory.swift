import Foundation

/// Each game's RA playtime total as the app saw it over time, keyed by game id, in one JSON file:
/// RA only reports the total, and Steam also shows the last two weeks.
public final class PlaytimeHistory: @unchecked Sendable {
    struct Sample: Codable, Equatable { var at: Date; var seconds: Int }
    static let window: TimeInterval = 14 * 86_400
    let file: URL
    private let lock = NSLock()
    private var samples: [String: [Sample]]  // oldest first

    private let account: AccountFiles?
    public convenience init(file: URL) { self.init(file: file, account: nil) }

    init(file: URL, account: AccountFiles?) {
        self.file = file
        self.account = account
        func read() -> [String: [Sample]]? { try? JSONDecoder().decode([String: [Sample]].self, from: Data(contentsOf: file)) }
        samples = if let account { account.ifCurrent(read) ?? [:] } else { read() ?? [:] }
    }

    /// Records `total` (seconds) as the game's playtime at `now` and returns the seconds played in the 14 days before it.
    public func lastTwoWeeks(gameId: Int, total: Int, lastPlayed: Date, now: Date = Date()) -> Int {
        lastTwoWeeks(totals: [gameId: (total, lastPlayed)], now: now)[gameId] ?? 0
    }

    static func minutes(_ seconds: Int) -> Int { seconds > 0 ? 1 + (seconds - 1) / 60 : 0 }

    /// One sync can change hundreds of totals. Persist the history just once, with the same timestamp for all of them.
    func lastTwoWeeks(totals: [Int: (seconds: Int, lastPlayed: Date)], now: Date = Date()) -> [Int: Int] {
        let start = now - Self.window
        return lock.withLock {
            var changed = false, result: [Int: Int] = [:]
            for (gameId, value) in totals {
                let total = max(0, value.seconds)
                let old = samples["\(gameId)"] ?? []
                var list = old
                if list.last?.seconds != total { list.append(Sample(at: now, seconds: total)) }
                // Keep the newest sample from before the window as its starting total.
                if let i = list.lastIndex(where: { $0.at <= start }) { list.removeFirst(i) }
                if list != old {
                    samples["\(gameId)"] = list
                    changed = true
                }
                // Until we have a sample from before the window, count only what changed since the first sync.
                let first = max(0, list.first?.seconds ?? total)
                result[gameId] = value.lastPlayed < start ? 0 : max(0, total - first)
            }
            if changed {
                func write() -> Void? {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    return try? JSONEncoder().encode(samples).write(to: file, options: .atomic)
                }
                if let account { _ = account.ifCurrent(write) } else { _ = write() }
            }
            return result
        }
    }
}
