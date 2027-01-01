import Foundation

/// News about a game for its activity feed in Steam. RA has no such thing, so it's worked out from the game's own data.
/// Field names are the contract with `steam/inject.js`.
public struct ActivityNews: Codable, Equatable, Sendable {
    /// "set" (its first achievements), "added" (later ones) or "release" (the game itself).
    public var kind: String
    public var title, text: String
    public var imageURL: String?
    public var badgeURLs: [String] = []
    /// Unix seconds, and the feed's day heading.
    public var at: Int
    public var day: String
}

/// What other players did, and RA's site news. A part that wasn't asked for, or that RA couldn't answer, is nil.
public struct CommunityActivity: Codable, Equatable, Sendable {
    public struct Post: Codable, Equatable, Sendable {
        public var user, avatarURL: String
        public var text: String?
        public var at: Int
        public var day: String
    }
    public struct SiteNews: Codable, Equatable, Sendable { public var title, text, url: String; public var at: Int; public var day: String }
    public var masters, comments: [Post]?
    public var news: [SiteNews]?
}

public enum ActivityBuilder {
    /// Achievements made within this of each other count as one batch: a set takes its author days or weeks.
    static let batchGap: TimeInterval = 14 * 86_400
    static let shown = 3

    static func news(_ p: RAGameProgress, timeZone: TimeZone, locale: Locale) -> [ActivityNews] {
        let day = PanelBuilder.dayText(timeZone, locale)
        let dated = p.achievements.compactMap { a in a.dateCreated.flatMap(RADate.parse).map { (made: $0, a: a) } }.sorted { ($0.made, $0.a.displayOrder) < ($1.made, $1.a.displayOrder) }
        var batches: [[(made: Date, a: RAAchievement)]] = []
        for x in dated {
            if let last = batches.last?.last, x.made.timeIntervalSince(last.made) <= batchGap { batches[batches.count - 1].append(x) } else { batches.append([x]) }
        }
        var total = 0
        var out = batches.enumerated().map { i, batch in
            total += batch.count
            let made = batch.last!.made, list = batch.map(\.a), at = Int(made.timeIntervalSince1970)
            if i == 0 {
                return ActivityNews(kind: "set", title: "New achievement set for \(p.title)",
                                    text: "\(count(list.count)) worth \(list.reduce(0) { $0 + $1.points }) points.", imageURL: image(p.imageIngame), at: at, day: day(made))
            }
            return ActivityNews(kind: "added", title: "\(list.count) new achievement\(list.count == 1 ? "" : "s")",
                                text: "\(names(list.map(\.title))) joined the set, which now has \(count(total)).",
                                badgeURLs: list.prefix(6).map { "\(PanelBuilder.media)/Badge/\($0.badgeName).png" }, at: at, day: day(made))
        }
        if let release = release(p, locale: locale) { out.insert(release, at: 0) }
        return out.sorted { $0.at > $1.at }
    }

    /// Only for a date RA vouches for; a calendar day, so it's read and written in UTC.
    private static func release(_ p: RAGameProgress, locale: Locale) -> ActivityNews? {
        guard let known = p.releasedAtGranularity, ["day", "month", "year"].contains(known), let date = p.released.flatMap(RADate.parse) else { return nil }
        let utc = TimeZone(identifier: "UTC")!, f = PanelBuilder.formatter(.none, .none, utc, locale)
        f.setLocalizedDateFormatFromTemplate(known == "month" ? "yMMMM" : "y")
        let by = [p.publisher, p.developer].compactMap { $0 }.first { !$0.isEmpty }
        return ActivityNews(kind: "release", title: p.title, text: "Released\(by.map { " by \($0)" } ?? "") for the \(p.consoleName).",
                            imageURL: image(p.imageTitle), at: Int(date.timeIntervalSince1970), day: known == "day" ? PanelBuilder.dayText(utc, locale)(date) : f.string(from: date))
    }

    private static func count(_ n: Int) -> String { "\(n) achievement\(n == 1 ? "" : "s")" }

    /// "A", "A and B", "A, B and C", "A, B, C and 5 more".
    private static func names(_ titles: [String]) -> String {
        guard titles.count > 1 else { return titles.first ?? "" }
        if titles.count <= shown { return titles.dropLast().joined(separator: ", ") + " and " + titles.last! }
        return titles.prefix(shown).joined(separator: ", ") + " and \(titles.count - shown) more"
    }

    /// RA answers with this picture for a game that has none.
    static func image(_ path: String?) -> String? {
        path.flatMap { !$0.hasPrefix("/Images/") || $0 == "/Images/000002.png" ? nil : PanelBuilder.media + $0 }
    }

    static func post(user: String, date: String?, text: String? = nil, day: (Date) -> String) -> CommunityActivity.Post? {
        date.flatMap(RADate.parse).map {
            .init(user: user, avatarURL: "\(PanelBuilder.media)/UserPic/\(user).png", text: text, at: Int($0.timeIntervalSince1970), day: day($0))
        }
    }

    // shortcut: a scan for the feed's few tags instead of XMLParser, which needs another library on Linux and Windows
    static func siteNews(_ rss: String, day: (Date) -> String) -> [CommunityActivity.SiteNews] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return rss.components(separatedBy: "<item>").dropFirst().compactMap { item in
            func tag(_ name: String) -> String {
                guard let open = item.range(of: "<\(name)>"), let close = item.range(of: "</\(name)>", range: open.upperBound..<item.endIndex) else { return "" }
                var s = item[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                if s.hasPrefix("<![CDATA["), s.hasSuffix("]]>") { s = String(s.dropFirst(9).dropLast(3)) }
                s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                for (entity, text) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#039;", "'"), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] { s = s.replacingOccurrences(of: entity, with: text) }
                s = s.replacingOccurrences(of: "</?[A-Za-z][^>]*>", with: "", options: .regularExpression)
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let date = f.date(from: tag("pubDate")) else { return nil }
            let link = tag("link")
            return .init(title: tag("title"), text: tag("description"), url: BridgeRouter.isAllowedExternalURL(link) ? link : "https://retroachievements.org",
                         at: Int(date.timeIntervalSince1970), day: day(date))
        }
    }
}

private struct RAMaster: Decodable {
    var user: String
    var lastAward: String?
    enum CodingKeys: String, CodingKey { case user = "User", lastAward = "LastAward" }
}

private struct RAComments: Decodable {
    struct Comment: Decodable {
        var user, submitted, text: String
        enum CodingKeys: String, CodingKey { case user = "User", submitted = "Submitted", text = "CommentText" }
    }
    var results: [Comment]
    enum CodingKeys: String, CodingKey { case results = "Results" }
}

extension Services {
    /// Other players' activity changes slowly, and every game page would ask for it.
    static let activityReuse: TimeInterval = 3600

    func activity(gameId: Int, masters: Bool, comments: Bool, news: Bool, now: Date = Date()) async -> CommunityActivity {
        async let mastered: [CommunityActivity.Post]? = masters ? reused("masters-\(gameId)", now) {
            let list = try JSONDecoder().decode([RAMaster].self, from: try await client.request("API_GetGameRankAndScore.php", ["g": "\(gameId)", "t": "1"]))
            let day = PanelBuilder.dayText(.current, .current)
            // The user's own is in the feed already, as their award.
            return list.filter { $0.user.lowercased() != client.credentials.username.lowercased() }.compactMap { ActivityBuilder.post(user: $0.user, date: $0.lastAward, day: day) }
        } : nil
        async let commented: [CommunityActivity.Post]? = comments ? reused("comments-\(gameId)", now) {
            let page = try JSONDecoder().decode(RAComments.self, from: try await client.request("API_GetComments.php", ["t": "1", "i": "\(gameId)", "c": "25", "sort": "-submitted"]))
            let day = PanelBuilder.dayText(.current, .current)
            // "Server" is RA's own log of edits to the game.
            return page.results.filter { $0.user != "Server" }.compactMap {
                ActivityBuilder.post(user: $0.user, date: $0.submitted, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), day: day)
            }
        } : nil
        async let posted: [CommunityActivity.SiteNews]? = news ? reused("site-news", now) {
            let (data, status) = try await client.transport.get(URL(string: "https://retroachievements.org/rss-news")!)
            guard status == 200 else { throw RAError.http(status) }
            return Array(ActivityBuilder.siteNews(String(decoding: data, as: UTF8.self), day: PanelBuilder.dayText(.current, .current)).prefix(ActivityBuilder.shown))
        } : nil
        return await CommunityActivity(masters: mastered, comments: commented, news: posted)
    }

    /// The saved answer while it's recent, else a new one, else the old one after all.
    private func reused<T: Codable & Sendable>(_ key: String, _ now: Date, _ fetch: @Sendable () async throws -> T) async -> T? {
        let saved = ra.cache.get(key, as: T.self)
        if let saved, now.timeIntervalSince(saved.savedAt) < Self.activityReuse { return saved.value }
        guard let value = try? await fetch() else { return saved?.value }
        ra.cache.put(key, value, savedAt: now)
        return value
    }
}
