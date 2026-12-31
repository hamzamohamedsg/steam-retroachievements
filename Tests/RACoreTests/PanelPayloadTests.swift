import Foundation
import Testing
@testable import RACore

let utc = TimeZone(identifier: "UTC")!
let enUS = Locale(identifier: "en_US")

func ach(_ id: Int, order: Int, earned: Date? = nil, hardcore: Date? = nil, awarded: Int = 5, type: String? = nil) -> RAAchievement {
    RAAchievement(id: id, title: "A\(id)", description: "D\(id)", points: 10, badgeName: "b\(id)", displayOrder: order,
                  numAwarded: awarded, numAwardedHardcore: 0, dateEarned: earned, dateEarnedHardcore: hardcore, type: type)
}

func progress(_ achievements: [RAAchievement], players: Int = 10, award: String? = nil) -> RAGameProgress {
    RAGameProgress(id: 1446, title: "Super Mario Bros.", consoleId: 7, consoleName: "NES/Famicom", imageIcon: "/Images/1.png",
                   publisher: "Nintendo", developer: "", genre: nil, released: "1985-09-13 00:00:00",
                   numDistinctPlayers: players, achievements: achievements, highestAwardKind: award)
}

func build(_ p: RAGameProgress, _ v: Verification = .verified) -> PanelPayload {
    PanelBuilder.matched(p, verification: v, emulatorName: "RetroArch", stale: false, savedAt: nil, timeZone: utc, locale: enUS)
}

@Test func summaryAndOrder() {
    let d1 = Date(timeIntervalSince1970: 1_000_000), d2 = Date(timeIntervalSince1970: 2_000_000), d3 = Date(timeIntervalSince1970: 3_000_000)
    var list = (1...37).map { ach($0, order: $0 + 3) }
    list += [ach(100, order: 1, earned: d1), ach(101, order: 2, earned: d3, hardcore: d3), ach(102, order: 3, earned: d2)]
    let p = build(progress(list))
    #expect(p.state == "matched")
    #expect(p.summary?.text == "You've unlocked 3/40 (7%)")
    #expect(p.summary?.pointsText == "30 / 400 points")
    #expect(p.summary?.hardcoreText == "1 in hardcore")
    #expect(p.achievements.prefix(3).map(\.id) == [101, 102, 100])
    #expect(p.achievements[3].id == 1)
    #expect(p.achievements[0].hardcore)
    #expect(p.game?.details == [.init(label: "Console", value: "NES/Famicom"), .init(label: "Publisher", value: "Nintendo"),
                                .init(label: "Released", value: "Sep 13, 1985")])
    #expect(p.game?.iconURL == "https://media.retroachievements.org/Images/1.png")
    #expect(p.game?.raURL == "https://retroachievements.org/game/1446")
}

@Test func releasedShowsAsMuchOfTheDateAsRAKnows() {
    let released = { (date: String, granularity: String?) in
        var p = progress([]); p.released = date; p.releasedAtGranularity = granularity
        // A calendar day: it must not slip back in the Americas.
        return PanelBuilder.matched(p, verification: .verified, emulatorName: "", stale: false, savedAt: nil,
                                    timeZone: TimeZone(identifier: "America/Los_Angeles")!, locale: enUS).game?.details.first { $0.label == "Released" }?.value
    }
    #expect(released("1991-06-11", "day") == "Jun 11, 1991")  // what RA sends since it dropped the time
    #expect(released("1991-06-11 00:00:00", nil) == "Jun 11, 1991")
    #expect(released("1991-06-01", "month") == "Jun 1991")
    #expect(released("2010-01-01", "year") == "2010")
    #expect(released("", nil) == nil)
}

@Test func playersComeWithTheGame() {
    #expect(build(progress([ach(1, order: 1)], players: 27_080)).game?.players == 27_080)
}

@Test func perfectSetSaysSoLikeSteam() {
    let p = build(progress([ach(1, order: 1, earned: Date(timeIntervalSince1970: 0)), ach(2, order: 2, earned: Date(timeIntervalSince1970: 0))]))
    #expect(p.summary?.text == "You've unlocked all achievements! 2/2 (100%)")
}

@Test func rarityAndBadges() {
    let p = build(progress([ach(1, order: 1, awarded: 5), ach(2, order: 2, earned: Date(timeIntervalSince1970: 0))]))
    let locked = p.achievements.first { !$0.unlocked }!, unlocked = p.achievements.first { $0.unlocked }!
    #expect(locked.rarityText == "50.0% of players have this achievement")
    #expect(locked.rarity == 50)
    #expect(locked.badgeURL == "https://media.retroachievements.org/Badge/b1_lock.png")
    #expect(unlocked.badgeURL == "https://media.retroachievements.org/Badge/b2.png")
    #expect(unlocked.unlockedDay == "January 1, 1970")
    #expect(locked.unlockedDay == nil)
    #expect(unlocked.unlockedAt == 0 && locked.unlockedAt == nil)
    #expect(build(progress([ach(1, order: 1)], players: 0)).achievements[0].rarityText == nil)
}

@Test func awardText() {
    let kinds: [(String?, String?)] = [("mastered", "Mastered"), ("completed", "Completed"), ("beaten-hardcore", "Beaten (Hardcore)"),
                                       ("beaten-softcore", "Beaten"), (nil, nil), ("platinum", nil)]
    for (kind, text) in kinds { #expect(build(progress([ach(1, order: 1)], award: kind)).summary?.awardText == text) }
}

@Test func missableTagOnlyOnLockedMissable() {
    let at = Date(timeIntervalSince1970: 0)
    let p = build(progress([ach(1, order: 1, type: "missable"), ach(2, order: 2, earned: at, type: "missable"), ach(3, order: 3, hardcore: at, type: "missable"),
                            ach(4, order: 4, type: "progression"), ach(5, order: 5), ach(6, order: 6, type: "secret")]))
    #expect(p.achievements.filter(\.missable).map(\.id) == [1])
}

@Test func noticesPerVerification() {
    let p = progress([ach(1, order: 1)])
    #expect(build(p, .verified).notice == nil)
    #expect(PanelBuilder.matched(p, verification: .unrecognizedHash, emulatorName: "DuckStation", stale: false, savedAt: nil).notice
            == "RetroAchievements doesn't recognize this ROM version, so DuckStation won't unlock these achievements.")
    #expect(build(p, .unchecked).notice == "Couldn't check this ROM version.")
    #if os(macOS)
    #expect(build(p, .blocked).notice == "macOS won't let Steam RetroAchievements read this ROM. Move it to the ROMs folder in your home folder.")
    #else
    #expect(build(p, .blocked).notice?.contains("permissions") == true)
    #endif
    #expect(build(p, .missing).notice == "Can't find this game's ROM file.")
}

@Test func emptySetIsNoSet() {
    let p = build(progress([]))
    #expect(p.state == "noSet")
    #expect(p.message == "No achievements for this game on RetroAchievements yet.")
    #expect(p.game?.title == "Super Mario Bros.")
}

@Test func failedUsesCache() {
    let cached = build(progress([ach(1, order: 1)]))
    #expect(PanelBuilder.failed(cached: cached, savedAt: Date()).updatedText?.hasPrefix("Last updated") == true)
    let none = PanelBuilder.failed(cached: nil, savedAt: nil)
    #expect(none.state == "error")
    #expect(none.message == "Couldn't reach RetroAchievements.")
    #expect(PanelBuilder.signedOut().message == "Sign in to RetroAchievements to see your achievements here.")
    #expect(PanelBuilder.notMatched(consoleId: 7, verification: .unchecked).message == "Couldn't find this game on RetroAchievements.")
    #expect(PanelBuilder.hidden().state == "hidden")
}
