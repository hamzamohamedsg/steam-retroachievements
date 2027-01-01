import Foundation

public struct RACredentials: Codable, Equatable, Sendable {
    public var username: String
    public var apiKey: String
    public init(username: String, apiKey: String) { self.username = username; self.apiKey = apiKey }
}

public struct RAGameListEntry: Codable, Equatable, Sendable {
    public var id: Int
    public var title: String
    public var consoleId: Int
    public var consoleName: String
    public var imageIcon: String
    public var numAchievements: Int
    public var hashes: [String]

    public init(id: Int, title: String, consoleId: Int, consoleName: String, imageIcon: String, numAchievements: Int, hashes: [String]) {
        self.id = id; self.title = title; self.consoleId = consoleId; self.consoleName = consoleName
        self.imageIcon = imageIcon; self.numAchievements = numAchievements; self.hashes = hashes
    }

    enum CodingKeys: String, CodingKey {
        case id = "ID", title = "Title", consoleId = "ConsoleID", consoleName = "ConsoleName"
        case imageIcon = "ImageIcon", numAchievements = "NumAchievements", hashes = "Hashes"
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        consoleId = try c.decode(Int.self, forKey: .consoleId)
        consoleName = try c.decodeIfPresent(String.self, forKey: .consoleName) ?? ""
        imageIcon = try c.decodeIfPresent(String.self, forKey: .imageIcon) ?? ""
        numAchievements = try c.decodeIfPresent(Int.self, forKey: .numAchievements) ?? 0
        hashes = try c.decodeIfPresent([String].self, forKey: .hashes) ?? []
    }
}

public struct RAAchievement: Codable, Equatable, Sendable {
    public var id: Int
    public var title: String
    public var description: String
    public var points: Int
    public var badgeName: String
    public var displayOrder: Int
    public var numAwarded: Int
    public var numAwardedHardcore: Int
    public var dateEarned: Date?
    public var dateEarnedHardcore: Date?
    /// "progression", "win_condition", "missable" or nil; nil too in progress cached before the app read it.
    public var type: String?
    /// When the achievement was made, as RA sent it; nil in progress cached before the app read it.
    public var dateCreated: String?

    public init(id: Int, title: String, description: String, points: Int, badgeName: String, displayOrder: Int,
                numAwarded: Int, numAwardedHardcore: Int, dateEarned: Date?, dateEarnedHardcore: Date?, type: String? = nil, dateCreated: String? = nil) {
        self.id = id; self.title = title; self.description = description; self.points = points
        self.badgeName = badgeName; self.displayOrder = displayOrder; self.numAwarded = numAwarded
        self.numAwardedHardcore = numAwardedHardcore; self.dateEarned = dateEarned; self.dateEarnedHardcore = dateEarnedHardcore
        self.type = type; self.dateCreated = dateCreated
    }

    enum CodingKeys: String, CodingKey {
        case id = "ID", title = "Title", description = "Description", points = "Points", badgeName = "BadgeName"
        case displayOrder = "DisplayOrder", numAwarded = "NumAwarded", numAwardedHardcore = "NumAwardedHardcore"
        case dateEarned = "DateEarned", dateEarnedHardcore = "DateEarnedHardcore", type, dateCreated = "DateCreated"
    }
}

public struct RAGameProgress: Codable, Equatable, Sendable {
    public var id: Int
    public var title: String
    public var consoleId: Int
    public var consoleName: String
    public var imageIcon: String
    public var publisher: String?
    public var developer: String?
    public var genre: String?
    public var released: String?
    public var numDistinctPlayers: Int
    public var achievements: [RAAchievement]
    /// Seconds the user has played; nil in progress cached before the app read it.
    public var userTotalPlaytime: Int?
    /// "mastered", "completed", "beaten-hardcore", "beaten-softcore" or nil; nil too in progress cached before the app read it.
    public var highestAwardKind: String?
    // All nil too in progress cached before the app read them.
    public var highestAwardDate, imageTitle, imageIngame, imageBoxArt, guideURL: String?
    /// How much of `released` is known: "day", "month" or "year".
    public var releasedAtGranularity: String?
    public var forumTopicId: Int?

    public init(id: Int, title: String, consoleId: Int, consoleName: String, imageIcon: String, publisher: String?, developer: String?,
                genre: String?, released: String?, numDistinctPlayers: Int, achievements: [RAAchievement], userTotalPlaytime: Int? = nil, highestAwardKind: String? = nil) {
        self.id = id; self.title = title; self.consoleId = consoleId; self.consoleName = consoleName; self.imageIcon = imageIcon
        self.publisher = publisher; self.developer = developer; self.genre = genre; self.released = released
        self.numDistinctPlayers = numDistinctPlayers; self.achievements = achievements; self.userTotalPlaytime = userTotalPlaytime
        self.highestAwardKind = highestAwardKind
    }

    enum CodingKeys: String, CodingKey {
        case id = "ID", title = "Title", consoleId = "ConsoleID", consoleName = "ConsoleName", imageIcon = "ImageIcon"
        case publisher = "Publisher", developer = "Developer", genre = "Genre", released = "Released"
        case numDistinctPlayers = "NumDistinctPlayers", achievements = "Achievements", userTotalPlaytime = "UserTotalPlaytime"
        case highestAwardKind = "HighestAwardKind", highestAwardDate = "HighestAwardDate", imageTitle = "ImageTitle", imageIngame = "ImageIngame"
        case imageBoxArt = "ImageBoxArt", guideURL = "GuideURL", releasedAtGranularity = "ReleasedAtGranularity", forumTopicId = "ForumTopicID"
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        consoleId = try c.decode(Int.self, forKey: .consoleId)
        consoleName = try c.decodeIfPresent(String.self, forKey: .consoleName) ?? ""
        imageIcon = try c.decodeIfPresent(String.self, forKey: .imageIcon) ?? ""
        publisher = try c.decodeIfPresent(String.self, forKey: .publisher)
        developer = try c.decodeIfPresent(String.self, forKey: .developer)
        genre = try c.decodeIfPresent(String.self, forKey: .genre)
        released = try c.decodeIfPresent(String.self, forKey: .released)
        numDistinctPlayers = try c.decodeIfPresent(Int.self, forKey: .numDistinctPlayers) ?? 0
        userTotalPlaytime = try c.decodeIfPresent(Int.self, forKey: .userTotalPlaytime)
        highestAwardKind = try c.decodeIfPresent(String.self, forKey: .highestAwardKind)
        highestAwardDate = try c.decodeIfPresent(String.self, forKey: .highestAwardDate)
        imageTitle = try c.decodeIfPresent(String.self, forKey: .imageTitle)
        imageIngame = try c.decodeIfPresent(String.self, forKey: .imageIngame)
        imageBoxArt = try c.decodeIfPresent(String.self, forKey: .imageBoxArt)
        guideURL = try c.decodeIfPresent(String.self, forKey: .guideURL)
        releasedAtGranularity = try c.decodeIfPresent(String.self, forKey: .releasedAtGranularity)
        forumTopicId = try c.decodeIfPresent(Int.self, forKey: .forumTopicId)
        // RA sends achievements as an object keyed by ID, or as [] when the game has none;
        // our own cache stores them as an array.
        if let byID = try? c.decode([String: RAAchievement].self, forKey: .achievements) {
            achievements = byID.values.sorted { ($0.displayOrder, $0.id) < ($1.displayOrder, $1.id) }
        } else {
            achievements = try c.decodeIfPresent([RAAchievement].self, forKey: .achievements) ?? []
        }
    }
}

/// A game from the user's recently played list, which RA keeps for every game they've played, newest first.
public struct RARecentGame: Codable, Equatable, Sendable {
    public var gameId: Int
    /// nil for games RA has no last-played time for.
    public var lastPlayed: Date?
    public var title: String?
    public var consoleId: Int?
    public var consoleName: String?
    public var imageIcon: String?
    public var imageBoxArt: String?
    public var numAchieved: Int?
    public var achievementsTotal: Int?

    public init(gameId: Int, lastPlayed: Date?, title: String? = nil, consoleId: Int? = nil, consoleName: String? = nil,
                imageIcon: String? = nil, imageBoxArt: String? = nil, numAchieved: Int? = nil, achievementsTotal: Int? = nil) {
        self.gameId = gameId; self.lastPlayed = lastPlayed; self.title = title; self.consoleId = consoleId
        self.consoleName = consoleName; self.imageIcon = imageIcon; self.imageBoxArt = imageBoxArt
        self.numAchieved = numAchieved; self.achievementsTotal = achievementsTotal
    }

    enum CodingKeys: String, CodingKey {
        case gameId = "GameID", lastPlayed = "LastPlayed", title = "Title", consoleId = "ConsoleID"
        case consoleName = "ConsoleName", imageIcon = "ImageIcon", imageBoxArt = "ImageBoxArt"
        case numAchieved = "NumAchieved", achievementsTotal = "AchievementsTotal", numPossibleAchievements = "NumPossibleAchievements"
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        gameId = try c.decode(Int.self, forKey: .gameId)
        lastPlayed = try c.decodeIfPresent(Date.self, forKey: .lastPlayed)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        consoleId = try c.decodeIfPresent(Int.self, forKey: .consoleId)
        consoleName = try c.decodeIfPresent(String.self, forKey: .consoleName)
        imageIcon = try c.decodeIfPresent(String.self, forKey: .imageIcon)
        imageBoxArt = try c.decodeIfPresent(String.self, forKey: .imageBoxArt)
        numAchieved = try c.decodeIfPresent(Int.self, forKey: .numAchieved)
        achievementsTotal = try c.decodeIfPresent(Int.self, forKey: .achievementsTotal)
            ?? c.decodeIfPresent(Int.self, forKey: .numPossibleAchievements)
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(gameId, forKey: .gameId)
        try c.encodeIfPresent(lastPlayed, forKey: .lastPlayed)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(consoleId, forKey: .consoleId)
        try c.encodeIfPresent(consoleName, forKey: .consoleName)
        try c.encodeIfPresent(imageIcon, forKey: .imageIcon)
        try c.encodeIfPresent(imageBoxArt, forKey: .imageBoxArt)
        try c.encodeIfPresent(numAchieved, forKey: .numAchieved)
        try c.encodeIfPresent(achievementsTotal, forKey: .achievementsTotal)
    }
}

/// An achievement the user unlocked, from RA's recent unlocks.
public struct RAUnlock: Codable, Equatable, Sendable {
    public var achievementId: Int
    public var title: String
    public var description: String
    public var badgeName: String
    public var date: Date

    enum CodingKeys: String, CodingKey {
        case achievementId = "AchievementID", title = "Title", description = "Description", badgeName = "BadgeName", date = "Date"
    }
}

enum RADate {
    private static let formatterLock = NSLock()
    /// DateFormatter wraps mutable ICU state and is not thread-safe on Linux/Windows.
    private static let sharedFormatter: DateFormatter = makeFormatter()

    /// RA's endpoints write dates three ways: "2012-11-02 00:03:12", ISO 8601 with or without fractions, and "1985-09-13".
    static func parse(_ s: String) -> Date? {
        if s.contains("T") {
            // All times in the panel are whole seconds, including when the API sends fractions.
            let stamp = s.contains(".") ? s.replacingOccurrences(of: #"\.[0-9]+"#, with: "", options: .regularExpression) : s
            return try? Date.ISO8601FormatStyle().parse(stamp)
        }
        let text = s.count == 10 ? s + " 00:00:00" : s
        return formatterLock.withLock { sharedFormatter.date(from: text) }
    }

    static func format(_ date: Date) -> String {
        formatterLock.withLock { sharedFormatter.string(from: date) }
    }

    static var formatter: DateFormatter { makeFormatter() }

    private static func makeFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            guard let date = parse(s) else {
                throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "bad RA date \(s)"))
            }
            return date
        }
        return d
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(format(date))
        }
        return e
    }
}
