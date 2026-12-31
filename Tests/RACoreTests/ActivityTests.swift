import Foundation
import Testing
@testable import RACore

private let me = RACredentials(username: "hamza", apiKey: "k")

private func made(_ id: Int, _ created: String?, points: Int = 10) -> RAAchievement {
    RAAchievement(id: id, title: "A\(id)", description: "", points: points, badgeName: "b\(id)", displayOrder: id,
                  numAwarded: 1, numAwardedHardcore: 0, dateEarned: nil, dateEarnedHardcore: nil, dateCreated: created)
}

private func game(_ achievements: [RAAchievement], released: String? = "1985-09-13", granularity: String? = "day") -> RAGameProgress {
    var p = progress(achievements)
    p.released = released; p.releasedAtGranularity = granularity
    p.imageTitle = "/Images/2.png"; p.imageIngame = "/Images/000002.png"
    return p
}

private func news(_ p: RAGameProgress) -> [ActivityNews] { ActivityBuilder.news(p, timeZone: utc, locale: enUS) }

@Test func setNewsComesFromWhenAchievementsWereMade() {
    let all = news(game([made(1, "2021-05-01 10:00:00"), made(2, "2021-05-10 10:00:00", points: 5),  // one batch: made over nine days
                         made(3, "2024-11-09 10:00:00"), made(4, "2024-11-09 12:00:00")]))
    #expect(all.map(\.kind) == ["added", "set", "release"])
    #expect(all[0].title == "2 new achievements" && all[0].text == "A3 and A4 joined the set, which now has 4 achievements.")
    #expect(all[0].badgeURLs == ["https://media.retroachievements.org/Badge/b3.png", "https://media.retroachievements.org/Badge/b4.png"])
    #expect(all[0].day == "November 9, 2024")
    #expect(all[1].title == "New achievement set for Super Mario Bros." && all[1].text == "2 achievements worth 15 points.")
    #expect(all[1].day == "May 10, 2021" && all[1].imageURL == nil)  // RA's "no screenshot" placeholder
}

@Test func longAndSingleAdditionsReadWell() {
    let base = [made(1, "2020-01-01 00:00:00")]
    #expect(news(game(base + [made(2, "2021-01-01 00:00:00")]))[0].title == "1 new achievement")
    let many = news(game(base + (2...9).map { made($0, "2021-01-01 00:00:00") }))[0]
    #expect(many.text == "A2, A3, A4 and 5 more joined the set, which now has 9 achievements.")
    #expect(many.badgeURLs.count == 6)
}

@Test func releaseNewsSaysOnlyWhatRAKnows() {
    let day = news(game([]))
    #expect(day.count == 1 && day[0].title == "Super Mario Bros." && day[0].text == "Released by Nintendo for the NES/Famicom.")
    #expect(day[0].day == "September 13, 1985" && day[0].imageURL == "https://media.retroachievements.org/Images/2.png")
    // The day is a calendar day, not a moment: it must not slip back in the Americas.
    #expect(ActivityBuilder.news(game([]), timeZone: TimeZone(identifier: "America/Los_Angeles")!, locale: enUS)[0].day == "September 13, 1985")
    // This year's has the same heading as everything else that day.
    let year = Calendar(identifier: .gregorian).dateComponents(in: utc, from: Date()).year!
    #expect(news(game([], released: "\(year)-01-02"))[0].day == "January 2")
    #expect(news(game([], released: "1985-09-01", granularity: "month"))[0].day == "September 1985")
    #expect(news(game([], released: "1985-01-01", granularity: "year"))[0].day == "1985")
    #expect(news(game([], released: "1985-09-13 00:00:00", granularity: nil)).isEmpty)
    #expect(news(game([made(1, nil)], released: nil)).isEmpty)  // progress cached before the app read the dates
}

@Test func panelCarriesNewsLinksAndAward() {
    var p = game([made(1, "2021-05-01 10:00:00")])
    p.forumTopicId = 112; p.guideURL = "https://github.com/RetroAchievements/guides/wiki/SMB"
    p.highestAwardKind = "mastered"; p.highestAwardDate = "2022-03-01T10:00:00+00:00"
    let out = build(p)
    #expect(out.news.map(\.kind) == ["set", "release"])
    #expect(out.game?.forumTopicId == 112 && out.game?.guideURL == p.guideURL)
    #expect(out.award == .init(kind: "mastered", at: 1_646_128_800, day: "March 1, 2022"))
    p.guideURL = "https://evil.example/"; p.highestAwardDate = nil
    #expect(build(p).game?.guideURL == nil && build(p).award == nil)
}

@Test func panelCarriesTheGamesPictures() {
    var p = game([])
    p.imageIngame = "/Images/3.png"; p.imageBoxArt = "/Images/000002.png"  // RA's "no picture"
    let g = build(p).game
    #expect(g?.titleURL == "https://media.retroachievements.org/Images/2.png" && g?.ingameURL == "https://media.retroachievements.org/Images/3.png")
    #expect(g?.boxArtURL == nil)
    p.imageBoxArt = ".example.org/Images/3.png"  // would change the address's host
    #expect(build(p).game?.boxArtURL == nil)
}

@Test func progressReadsTheNewFields() async throws {
    let p = try await RAClient(credentials: creds, transport: FakeTransport { _ in (fixture("game-progress"), 200) }).gameProgress(gameId: 1)
    #expect(p.forumTopicId == 112 && p.imageTitle == "/Images/054993.png" && p.imageIngame == "/Images/000010.png" && p.imageBoxArt == "/Images/051872.png")
    #expect(p.releasedAtGranularity == "day" && p.achievements[1].dateCreated == "2012-11-02 00:03:12")
}

// Shapes from RA's API docs, 2026-12-28.
private let masters = Data(#"""
[{"User":"A","ULID":"x","NumAchievements":76,"TotalScore":773,"LastAward":"2023-06-07 14:43:18"},{"User":"B","LastAward":null},{"User":"Hamza","LastAward":"2023-06-07 10:00:00"},
 {"User":"C","LastAward":"2023-06-06 14:43:18"},{"User":"D","LastAward":"2023-06-05 14:43:18"},{"User":"E","LastAward":"2023-06-04 14:43:18"}]
"""#.utf8)
private let comments = Data(#"""
{"Count":2,"Total":2,"Results":[{"User":"Server","Submitted":"2024-08-31T11:22:23.000000Z","CommentText":"X edited this game"},
 {"User":"PlayTester","ULID":"y","Submitted":"2024-07-31T11:22:23.000000Z","CommentText":" Great set! "}]}
"""#.utf8)
private let rss = Data("""
<?xml version="1.0"?><rss version="2.0"><channel><title>RetroAchievements.org news feed</title>
<item><title><![CDATA[Weekly Topic [28 December - 3 January]]]></title><link><![CDATA[https://retroachievements.org/forums/topic/38973]]></link>
<description><![CDATA[
Join <b>us</b> &amp; have fun]]></description><pubDate>Mon, 28 Dec 2026 13:38:49 +0000</pubDate></item>
<item><title>Elsewhere</title><link>https://evil.example/</link><description></description><pubDate>Thu, 24 Dec 2026 00:13:39 +0000</pubDate></item>
<item><title>No date</title></item></channel></rss>
""".utf8)

private func transport(failing: String? = nil) -> FakeTransport {
    FakeTransport { url in
        if url.lastPathComponent == failing { return (Data(), 500) }
        return switch url.lastPathComponent {
        case "API_GetGameRankAndScore.php": (masters, 200)
        case "API_GetComments.php": (comments, 200)
        case "rss-news": (rss, 200)
        default: (Data(), 404)
        }
    }
}

@Test func communityActivityAndSiteNews() async throws {
    let t = transport(), s = Services(credentials: me, dataDirectory: tempDir(), transport: t)
    let a = await s.activity(gameId: 1446, masters: true, comments: true, news: true)
    #expect(a.masters?.map(\.user) == ["A", "C", "D", "E"])
    #expect(a.masters?.first?.at == 1_686_148_998 && a.masters?.first?.avatarURL == "https://media.retroachievements.org/UserPic/A.png")
    #expect(a.comments?.map(\.user) == ["PlayTester"] && a.comments?.first?.text == "Great set!")  // RA's own log lines are left out
    #expect(a.news?.map(\.title) == ["Weekly Topic [28 December - 3 January]", "Elsewhere"])
    #expect(a.news?.first?.text == "Join us & have fun" && a.news?.first?.url == "https://retroachievements.org/forums/topic/38973")
    #expect(a.news?.last?.url == "https://retroachievements.org")
    #expect(!t.urls.contains { $0.lastPathComponent == "rss-news" && $0.query != nil })  // the key stays out of a public feed's address
}

@Test func onlyChosenActivityIsAskedForAndItsReused() async throws {
    let t = transport(), s = Services(credentials: me, dataDirectory: tempDir(), transport: t), start = Date()
    let a = await s.activity(gameId: 1, masters: false, comments: true, news: false, now: start)
    #expect(a.masters == nil && a.news == nil && t.urls.map(\.lastPathComponent) == ["API_GetComments.php"])
    _ = await s.activity(gameId: 1, masters: false, comments: true, news: false, now: start.addingTimeInterval(1800))
    #expect(t.urls.count == 1)
    _ = await s.activity(gameId: 1, masters: false, comments: true, news: false, now: start.addingTimeInterval(4000))
    #expect(t.urls.count == 2)
}

@Test func aFailingPartFallsBackAloneToWhatWasSaved() async throws {
    let dir = tempDir(), start = Date()
    _ = await Services(credentials: me, dataDirectory: dir, transport: transport()).activity(gameId: 1, masters: true, comments: true, news: false, now: start)
    let later = await Services(credentials: me, dataDirectory: dir, transport: transport(failing: "API_GetComments.php"))
        .activity(gameId: 1, masters: true, comments: true, news: false, now: start.addingTimeInterval(9000))
    #expect(later.masters?.count == 4 && later.comments?.count == 1)
    let never = await Services(credentials: me, dataDirectory: tempDir(), transport: transport(failing: "API_GetComments.php"))
        .activity(gameId: 1, masters: true, comments: true, news: false)
    #expect(never.masters?.count == 4 && never.comments == nil)
}

@Test func guidesMayOpenFromRAsOwnGitHubOnly() {
    #expect(BridgeRouter.isAllowedExternalURL("https://github.com/RetroAchievements/guides/wiki/SMB"))
    #expect(!BridgeRouter.isAllowedExternalURL("https://github.com/RetroAchievementsEvil/guides"))
    #expect(!BridgeRouter.isAllowedExternalURL("https://github.com/RetroAchievements/../evil/repo"))
    #expect(!BridgeRouter.isAllowedExternalURL("https://github.com/"))
}

@Test func historicalAdditionsShowTheCountAtThatTime() {
    let history = news(game([made(1, "2020-01-01"), made(2, "2021-01-01"), made(3, "2022-01-01")]))
    #expect(history[1].text == "A2 joined the set, which now has 2 achievements.")
}
