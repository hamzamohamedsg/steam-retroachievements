import Foundation

/// Identifies a non-RetroAchievements achievement source (RPCS3, RecompLauncher, or a community integration).
/// Extensible `RawRepresentable` so future community packages can add new IDs without breaking JSON decoding.
public struct PanelProvider: RawRepresentable, Codable, Hashable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public init(from decoder: any Decoder) throws {
        self.rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    public static let rpcs3: Self = "rpcs3"
    public static let recomp: Self = "recomp"
    public static let saga: Self = "saga"
}

/// What `steam/inject.js` draws. Field names are the contract with the script.
public struct PanelPayload: Codable, Equatable, Sendable {
    public enum State: String, Codable, Equatable, Sendable {
        case signedOut, hidden, notMatched, matched, noSet, error
    }

    public var provider: PanelProvider?
    public var state: State
    public var message: String?
    public var notice: String?
    public var consoleId: Int?
    public var game: Game?
    public var summary: Summary?
    public var achievements: [Row] = []
    public var boards: [Board]? = nil
    public var updatedText: String?
    /// One full panel per subset of the game, for the clickable subset icons; each opens like the game's own achievements view.
    public var subsets: [PanelPayload] = []
    /// The game's own news for the activity feed, newest first.
    public var news: [ActivityNews] = []
    public var award: Award?
    public struct Game: Codable, Equatable, Sendable {
        public var id: Int?
        public var localID: String?
        public var title, consoleName, iconURL, raURL: String
        public var details: [Detail]
        public var forumTopicId: Int?
        public var guideURL: String?
        /// Everyone who has played it on RetroAchievements.
        public var players: Int?
        public var titleURL, ingameURL, boxArtURL: String?
    }
    /// The best award the user has for the game, and when they got it.
    public struct Award: Codable, Equatable, Sendable { public var kind: String; public var at: Int; public var day: String }
    public struct Detail: Codable, Equatable, Sendable {
        public var label, value: String
        public init(label: String, value: String) { self.label = label; self.value = value }
    }
    public struct Summary: Codable, Equatable, Sendable { public var text, pointsText: String; public var hardcoreText, awardText: String?; public var percent: Int }
    public struct Board: Codable, Equatable, Sendable {
        public var id, title, description, kind: String
        public var lowerIsBetter: Bool
        public var score: String?
        public var ranked: Bool?
        public var at: Int?
        public var day: String?
        public init(id: String, title: String, description: String, kind: String, lowerIsBetter: Bool,
                    score: String? = nil, ranked: Bool? = nil, at: Int? = nil, day: String? = nil) {
            self.id = id; self.title = title; self.description = description; self.kind = kind
            self.lowerIsBetter = lowerIsBetter; self.score = score; self.ranked = ranked; self.at = at; self.day = day
        }
    }
    public struct Row: Codable, Equatable, Sendable {
        public struct Progress: Codable, Equatable, Sendable {
            public var value, target: Int
            public init(value: Int, target: Int) { self.value = value; self.target = target }
        }
        public var id: Int?
        public var localID: String?
        public var title, description: String
        public var grade, group: String?
        public var points: Int?
        public var badgeURL: String
        public var unlocked, hardcore: Bool
        public var rarityText: String?
        /// The unlock's day ("August 31", with the year when it isn't this one), for Big Picture's activity feed.
        public var unlockedDay: String?
        /// Percent of players who have it, for sorting the Global Achievements tab.
        public var rarity: Double?
        /// The unlock as Unix seconds, for Steam's own achievements store (the in-game overlay).
        public var unlockedAt: Int?
        /// Can be permanently missed and is still locked.
        public var missable: Bool
        /// Built-in icon name for local sources that ship their own icons (e.g. "trophy", "trophy:blue").
        public var icon: String? = nil
        /// Progress toward a locked RecompLauncher achievement when target > 1.
        public var progress: Progress? = nil
        /// A secret PS3 trophy that is still locked: the page masks its details, as Steam does a hidden achievement's.
        public var hidden: Bool? = nil
    }

    /// A year of unlocks is more than Steam's own activity feed shows.
    static func isRecent(_ date: Date?) -> Bool { date.map { $0.timeIntervalSinceNow > -365 * 86400 } ?? false }
    /// Absent when there are none, so most rows of a sync stay small.
    var recentUnlocks: [Row]? {
        let rows = achievements.filter { $0.unlocked && Self.isRecent($0.unlockedAt.map { Date(timeIntervalSince1970: Double($0)) }) }
        return rows.isEmpty ? nil : rows
    }

    init(state: State, message: String? = nil, notice: String? = nil, consoleId: Int? = nil) {
        self.state = state; self.message = message; self.notice = notice; self.consoleId = consoleId
    }
}

public enum PanelBuilder {
    static let media = "https://media.retroachievements.org"
    static let awards = ["mastered": "Mastered", "completed": "Completed", "beaten-hardcore": "Beaten (Hardcore)", "beaten-softcore": "Beaten"]

    public static func matched(_ p: RAGameProgress, verification: Verification, emulatorName: String, stale: Bool, savedAt: Date?,
                               timeZone: TimeZone = .current, locale: Locale = .current) -> PanelPayload {
        var out = PanelPayload(state: p.achievements.isEmpty ? .noSet : .matched,
                               notice: notice(verification, emulatorName: emulatorName), consoleId: p.consoleId)
        if p.achievements.isEmpty { out.message = "No achievements for this game on RetroAchievements yet." }

        let details: [(String, String?)] = [
            ("Console", p.consoleName), ("Developer", p.developer), ("Publisher", p.publisher), ("Genre", p.genre),
            ("Released", released(p, locale)),
        ]
        out.game = .init(id: p.id, title: p.title, consoleName: p.consoleName, iconURL: media + p.imageIcon,
                         raURL: "https://retroachievements.org/game/\(p.id)",
                         details: details.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : .init(label: label, value: $0) } },
                         forumTopicId: p.forumTopicId.flatMap { $0 > 0 ? $0 : nil }, guideURL: p.guideURL.flatMap { BridgeRouter.isAllowedExternalURL($0) ? $0 : nil },
                         players: p.numDistinctPlayers > 0 ? p.numDistinctPlayers : nil,
                         titleURL: ActivityBuilder.image(p.imageTitle), ingameURL: ActivityBuilder.image(p.imageIngame), boxArtURL: ActivityBuilder.image(p.imageBoxArt))
        out.news = ActivityBuilder.news(p, timeZone: timeZone, locale: locale)

        let earned = { (a: RAAchievement) in a.dateEarnedHardcore ?? a.dateEarned }
        let unlocked = p.achievements.filter { earned($0) != nil }.sorted { earned($0)! > earned($1)! }
        let locked = p.achievements.filter { earned($0) == nil }.sorted { $0.displayOrder < $1.displayOrder }
        let day = dayText(timeZone, locale)
        if let kind = p.highestAwardKind, awards[kind] != nil, let date = p.highestAwardDate.flatMap(RADate.parse) {
            out.award = .init(kind: kind, at: Int(date.timeIntervalSince1970), day: day(date))
        }
        let rarity = { (a: RAAchievement) in p.numDistinctPlayers > 0 ? Double(a.numAwarded) * 100 / Double(p.numDistinctPlayers) : nil }
        out.achievements = (unlocked + locked).map { a in
            let isUnlocked = earned(a) != nil
            return .init(id: a.id, title: a.title, description: a.description, points: a.points,
                         badgeURL: "\(media)/Badge/\(a.badgeName)\(isUnlocked ? "" : "_lock").png",
                         unlocked: isUnlocked, hardcore: a.dateEarnedHardcore != nil,
                         rarityText: rarity(a).map { String(format: "%.1f%% of players have this achievement", $0) },
                         unlockedDay: earned(a).map(day), rarity: rarity(a), unlockedAt: earned(a).map { Int($0.timeIntervalSince1970) },
                         missable: !isUnlocked && a.type == "missable")
        }

        if !p.achievements.isEmpty {
            let total = p.achievements.count, pct = unlocked.count * 100 / total
            let hardcore = p.achievements.filter { $0.dateEarnedHardcore != nil }.count
            out.summary = .init(text: "You've unlocked \(pct == 100 ? "all achievements! " : "")\(unlocked.count)/\(total) (\(pct)%)",
                                pointsText: "\(unlocked.reduce(0) { $0 + $1.points }) / \(p.achievements.reduce(0) { $0 + $1.points }) points",
                                hardcoreText: hardcore > 0 ? "\(hardcore) in hardcore" : nil,
                                awardText: p.highestAwardKind.flatMap { awards[$0] }, percent: pct)
        }
        if stale, let savedAt { out.updatedText = lastUpdated(savedAt) }
        return out
    }

    public static func signedOut() -> PanelPayload { .init(state: .signedOut, message: "Sign in to RetroAchievements to see your achievements here.") }
    public static func hidden() -> PanelPayload { .init(state: .hidden) }

    public static func notMatched(consoleId: Int?, verification: Verification) -> PanelPayload {
        .init(state: .notMatched, message: "Couldn't find this game on RetroAchievements.", consoleId: consoleId)
    }

    public static func failed(cached: PanelPayload?, savedAt: Date?) -> PanelPayload {
        guard var cached else { return .init(state: .error, message: "Couldn't reach RetroAchievements.") }
        if let savedAt { cached.updatedText = lastUpdated(savedAt) }
        return cached
    }

    static func notice(_ v: Verification, emulatorName: String) -> String? {
        switch v {
        case .verified: nil
        case .unrecognizedHash: "RetroAchievements doesn't recognize this ROM version, so \(emulatorName) won't unlock these achievements."
        case .unchecked: "Couldn't check this ROM version."
        case .blocked:
            #if os(macOS)
            "macOS won't let Steam RetroAchievements read this ROM. Move it to the ROMs folder in your home folder."
            #else
            "Steam RetroAchievements can't read this ROM. Check the file and folder permissions."
            #endif
        case .missing: "Can't find this game's ROM file."
        }
    }

    /// "Sep 13, 1985", "Sep 1985" or "1985", as much as RA knows. A calendar day, so it's read and written in UTC.
    private static func released(_ p: RAGameProgress, _ locale: Locale) -> String? {
        let f = formatter(.medium, .none, TimeZone(identifier: "UTC")!, locale)
        if let template = ["month": "yMMM", "year": "y"][p.releasedAtGranularity ?? ""] { f.setLocalizedDateFormatFromTemplate(template) }
        return p.released.flatMap(RADate.parse).map(f.string)
    }

    static func lastUpdated(_ d: Date) -> String {
        "Last updated " + formatter(Calendar.current.isDateInToday(d) ? .none : .medium, .short, .current, .current).string(from: d)
    }

    /// The activity feed's day headings: "August 31", with the year when it isn't this one.
    static func dayText(_ timeZone: TimeZone, _ locale: Locale) -> (Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let thisYear = formatter(.none, .none, timeZone, locale), otherYear = formatter(.none, .none, timeZone, locale)
        thisYear.setLocalizedDateFormatFromTemplate("MMMMd")
        otherYear.setLocalizedDateFormatFromTemplate("yMMMMd")
        return { [calendar] d in (calendar.isDate(d, equalTo: Date(), toGranularity: .year) ? thisYear : otherYear).string(from: d) }
    }

    static func formatter(_ date: DateFormatter.Style, _ time: DateFormatter.Style, _ tz: TimeZone, _ locale: Locale) -> DateFormatter {
        let f = DateFormatter()
        f.dateStyle = date; f.timeStyle = time; f.timeZone = tz; f.locale = locale
        return f
    }
}
