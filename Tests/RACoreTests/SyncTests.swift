import Foundation
import Testing
@testable import RACore

// Steam can request a library sync, tile progress and a panel for the same game at once.
private actor DelayedResponses: HTTPTransport {
    var requests: [String: Int] = [:]

    func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
        requests[url.lastPathComponent, default: 0] += 1
        try await Task.sleep(for: .milliseconds(50))
        switch url.lastPathComponent {
        case "API_GetGameList.php": return (fixture("game-list"), 200)
        case "API_GetGameInfoAndUserProgress.php": return (fixture("game-progress"), 200)
        default: return (Data("[]".utf8), 200)
        }
    }
}

@Test func overlappingSyncsShareRequestsButRefreshesStillFetch() async throws {
    let server = DelayedResponses()
    let ra = Services(credentials: creds, dataDirectory: tempDir(), transport: server).ra
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<8 {
            group.addTask { _ = try await ra.gameList(consoleId: 1) }
            group.addTask { _ = try await ra.gameProgress(gameId: 1) }
            group.addTask { _ = try await ra.recentlyPlayed(offset: 0) }
        }
        try await group.waitForAll()
    }
    #expect(await server.requests == ["API_GetGameList.php": 1, "API_GetGameInfoAndUserProgress.php": 1, "API_GetUserRecentlyPlayedGames.php": 1])
    _ = try await ra.gameProgress(gameId: 1)
    #expect(await server.requests["API_GetGameInfoAndUserProgress.php"] == 2)
}

@Test func lateRefreshCannotReplaceAnotherAccountsProgress() async throws {
    let dir = tempDir()
    let first = Services(credentials: creds, dataDirectory: dir, transport: FakeTransport { _ in (fixture("game-progress"), 200) })
    let second = Services(credentials: .init(username: "second", apiKey: "k"), dataDirectory: dir)
    var current = progress([])
    current.id = 1
    second.ra.cache.put("progress-1", current)
    // The first user's refresh finishes after the switch, including its playtime and feed writes.
    _ = try await first.ra.gameProgress(gameId: 1)
    first.ra.cache.put("leaderboards-1", 42)
    first.ra.cache.put("masters-1", 42)
    _ = first.playtimeHistory.lastTwoWeeks(gameId: 1, total: 5400, lastPlayed: Date())
    #expect(second.ra.cachedProgress(gameId: 1)?.value == current)
    #expect(second.ra.cache.get("leaderboards-1", as: Int.self) == nil)
    #expect(second.ra.cache.get("masters-1", as: Int.self) == nil)
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("playtime.json").path))
}

@Test func recentActivityAcceptsTheSameDatesAsGameProgress() throws {
    let iso = "2023-10-27T00:30:04.123+00:00"
    let date = Date(timeIntervalSince1970: 1_698_366_604)
    #expect(LeaderboardBuilder.parseDate(iso) == date)
    let json = Data(#"[{"GameID":2,"LastPlayed":"\#(iso)"}]"#.utf8)
    #expect(try RADate.decoder.decode([RARecentGame].self, from: json).first?.lastPlayed == date)
}

@Test func batchPlaytimeUsesOneBaselinePerGame() {
    let file = tempDir().appendingPathComponent("playtime.json")
    let history = PlaytimeHistory(file: file)
    let now = Date()
    let first = history.lastTwoWeeks(totals: [1: (120, now), 2: (300, now)], now: now)
    #expect(first == [1: 0, 2: 0])
    let second = PlaytimeHistory(file: file).lastTwoWeeks(totals: [1: (180, now), 2: (420, now)], now: now + 1)
    #expect(second == [1: 60, 2: 120])
    #expect([Int.min, -1, 0, 1, 60, 61, Int.max].map(PlaytimeHistory.minutes) == [0, 0, 0, 1, 1, 2, Int.max / 60 + 1])
}
