import Foundation
import Testing
@testable import RACore

private func writeFile(_ data: Data, _ root: URL, _ path: String, age: Double = 2) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
}

private func writeJSON(_ object: Any, _ root: URL, _ path: String, age: Double = 2) throws {
    try writeFile(try JSONSerialization.data(withJSONObject: object), root, path, age: age)
}

private final class RoutedTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    var urls: [URL] = []
    let respond: @Sendable (URL) async throws -> (Data, Int)
    init(_ respond: @escaping @Sendable (URL) async throws -> (Data, Int)) { self.respond = respond }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
        lock.withLock { urls.append(url) }
        return try await respond(url)
    }
}

private func makeBridge(home: URL, transport: any HTTPTransport) -> BridgeHandler {
    BridgeHandler(services: { nil }, actions: .init(), push: { _ in },
                  folderFile: home.appendingPathComponent("sra/rom-folder.txt"),
                  home: home.path, environment: [:], rpcs3: transport)
}

private func recompShortcut(_ id: String = "odyssey", name: String = "Super Odyssey PC Recomp") -> ShortcutInfo {
    ShortcutInfo(appid: 77, name: name,
                 exe: "/Applications/RecompLauncher.app/Contents/MacOS/recomplauncher",
                 launchOptions: "--play \(id)")
}

private func atomFeed(_ entries: String) -> Data {
    Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/">
      <id>tag:github.com,2008:https://github.com/dev/game/releases</id>
      <title>Release notes from game</title>
      \(entries)
    </feed>
    """.utf8)
}

@Test func recompAboutLocalOnlyAndNonRecomp() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    let transport = RoutedTransport { _ in
        Issue.record("Unexpected network request on local-only call")
        return (Data(), 500)
    }
    let bridge = makeBridge(home: home, transport: transport)

    // Non-recomp shortcut returns nil.
    #expect(await bridge.recompAbout(.init(shortcut: smb(), fetch: true)) == nil)
    #expect(transport.urls.isEmpty)

    // Real-shaped entry with updated_at > 10 minutes after installed_at, plus a broken sibling entry.
    let libJSON = """
    {"installed":{
      "broken":"not-an-object",
      "odyssey":{
        "name":"Super Odyssey PC Recomp",
        "repo":"Simon3Sarkis/super-odyssey-pc-recomp",
        "tag":"v1.7.0",
        "version":"1.7.0",
        "installed_at":1796654233,
        "updated_at":1798741878,
        "played_secs":13,
        "last_played":1796658366
      },
      "fresh":{
        "name":"Fresh Recomp",
        "repo":"dev/fresh",
        "tag":"v0.2.0",
        "installed_at":"1700000000",
        "updated_at":1700000600,
        "played_secs":125.9,
        "last_played":0
      }
    }}
    """
    try writeFile(Data(libJSON.utf8), data, "library.json")

    let about = try #require(await bridge.recompAbout(.init(shortcut: recompShortcut("odyssey"), fetch: false)))
    #expect(about.name == "Super Odyssey PC Recomp")
    #expect(about.version == "1.7.0")
    #expect(about.minutes == 0)
    #expect(about.lastPlayed == 1_796_658_366)
    #expect(about.repoURL == "https://github.com/Simon3Sarkis/super-odyssey-pc-recomp")
    #expect(about.releasesURL == "https://github.com/Simon3Sarkis/super-odyssey-pc-recomp/releases")
    #expect(about.issuesURL == "https://github.com/Simon3Sarkis/super-odyssey-pc-recomp/issues")
    #expect(about.guideURL == "https://github.com/Simon3Sarkis/super-odyssey-pc-recomp#readme")
    #expect(about.updates.isEmpty && about.pictures.isEmpty && about.stale)
    #expect(transport.urls.isEmpty)

    // Installed has no version when later updated; updated appears when > 600s after installed_at.
    #expect(about.history.count == 2)
    let installed = try #require(about.history.first { $0.kind == "installed" })
    let updated = try #require(about.history.first { $0.kind == "updated" })
    #expect(installed.at == 1_796_654_233 && installed.version == nil && !installed.day.isEmpty)
    #expect(updated.at == 1_798_741_878 && updated.version == "1.7.0" && !updated.day.isEmpty)

    // Exactly 10 minutes after install (600s) is not an update, so installed keeps the version.
    // played_secs 125.9 rounds down to 2 minutes; last_played 0 becomes nil; tag strips leading v.
    let fresh = try #require(await bridge.recompAbout(.init(shortcut: recompShortcut("fresh"), fetch: false)))
    #expect(fresh.version == "0.2.0")
    #expect(fresh.minutes == 2)
    #expect(fresh.lastPlayed == nil)
    #expect(fresh.history.count == 1)
    #expect(fresh.history[0].kind == "installed" && fresh.history[0].version == "0.2.0" && fresh.history[0].at == 1_700_000_000)

    // JSON keys match the contract exactly.
    let encoded = try JSONEncoder().encode(about)
    let obj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    for key in ["name", "version", "history", "minutes", "lastPlayed", "repoURL", "releasesURL", "issuesURL", "guideURL", "updates", "pictures", "stale"] {
        #expect(obj[key] != nil, "missing key \(key)")
    }
}

@Test func recompAboutWaitsForFreshLibrary() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    try writeJSON(["installed": ["odyssey": ["name": "Fresh", "installed_at": 1_700_000_000]]], data, "library.json", age: 0)
    let bridge = makeBridge(home: home, transport: RoutedTransport { _ in (Data(), 500) })
    let started = Date()
    let about = try #require(await bridge.recompAbout(.init(shortcut: recompShortcut("odyssey"), fetch: false)))
    #expect(about.name == "Fresh")
    #expect(Date().timeIntervalSince(started) > 0.8)
}

@Test func recompAboutFetchTitleFromNotesAndTextCleaning() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    try writeJSON(["installed": [
        "odyssey": ["name": "Super Odyssey PC Recomp", "repo": "dev/game", "version": "1.7.0", "installed_at": 1_700_000_000],
    ]], data, "library.json")

    let entries = """
    <entry>
      <id>tag:github.com,2008:Repository/1/v1.7.0</id>
      <updated>2026-12-20T12:00:00Z</updated>
      <link rel="alternate" type="text/html" href="https://github.com/dev/game/releases/tag/v1.7.0"/>
      <title>1.7.0</title>
      <content type="html">&lt;h2&gt;What&#39;s new&lt;/h2&gt;&lt;ul&gt;&lt;li&gt;&lt;strong&gt;Hide stutters:&lt;/strong&gt; compiles shaders ahead of time (#309) &amp;amp; keeps 60 fps &amp;lt;smooth&amp;gt;.&lt;/li&gt;&lt;li&gt;Fixed audio crackle (#310).&lt;/li&gt;&lt;/ul&gt;&lt;script&gt;alert(1)&lt;/script&gt;</content>
    </entry>
    <entry>
      <id>tag:github.com,2008:Repository/1/v1.6.0</id>
      <updated>2026-12-10T12:00:00Z</updated>
      <link rel="alternate" type="text/html" href="https://github.com/dev/game/releases/tag/v1.6.0"/>
      <title>v1.6.0</title>
      <content type="html">&lt;h3&gt;Fixes&lt;/h3&gt;&lt;h3&gt;Changelog&lt;/h3&gt;&lt;ul&gt;&lt;li&gt;Better shadows on AMD. \(String(repeating: "word ", count: 80))&lt;/li&gt;&lt;/ul&gt;&lt;h3&gt;Downloads&lt;/h3&gt;</content>
    </entry>
    <entry>
      <id>tag:github.com,2008:Repository/1/v1.5.0</id>
      <updated>2026-12-05T12:00:00Z</updated>
      <link rel="alternate" type="text/html" href="https://github.com/dev/game/releases/tag/v1.5.0"/>
      <title>The Ultrawide Update</title>
      <content type="html">&lt;h2&gt;The Ultrawide Update&lt;/h2&gt;&lt;p&gt;Adds 21:9 &amp;amp; 32:9 aspect ratios (#12).&lt;/p&gt;</content>
    </entry>
    <entry>
      <id>tag:github.com,2008:Repository/1/v1.4.0</id>
      <updated>2026-12-04T12:00:00Z</updated>
      <link rel="alternate" type="text/html" href="https://github.com/dev/game/releases/tag/v1.4.0"/>
      <title>1.4.0</title>
      <content type="html">&lt;p&gt;&lt;strong&gt;\(String(repeating: "Very long highlight ", count: 6))&lt;/strong&gt; More details.&lt;/p&gt;</content>
    </entry>
    <entry>
      <id>tag:github.com,2008:Repository/1/v1.3.0</id>
      <updated>2026-12-03T12:00:00Z</updated>
      <link rel="alternate" type="text/html" href="https://github.com/dev/game/releases/tag/v1.3.0"/>
      <title>v1.3.0</title>
      <content type="html">&lt;div class=&quot;markdown-alert markdown-alert-note&quot;&gt;&lt;p class=&quot;markdown-alert-title&quot;&gt;Note&lt;/p&gt;&lt;p&gt;&lt;strong&gt;Keep your old saves&lt;/strong&gt;&lt;/p&gt;&lt;/div&gt;&lt;h2&gt;How to Update&lt;/h2&gt;&lt;ul&gt;&lt;li&gt;Extract the zip. &lt;strong&gt;Do not move it.&lt;/strong&gt;&lt;/li&gt;&lt;/ul&gt;&lt;h2&gt;Changelog&lt;/h2&gt;&lt;ul&gt;&lt;li&gt;Fixed a very long crash scenario where loading into the big desert stage after a cutscene would drop frames and crash (#401).&lt;/li&gt;&lt;li&gt;Added cloud save sync.&lt;/li&gt;&lt;/ul&gt;</content>
    </entry>
    <entry>
      <id>tag:github.com,2008:Repository/1/v1.2.0</id>
      <updated>2026-12-02T12:00:00Z</updated>
      <link rel="alternate" type="text/html" href="https://github.com/dev/game/releases/tag/v1.2.0"/>
      <title>Sixth release should be dropped</title>
      <content type="html">&lt;p&gt;Older.&lt;/p&gt;</content>
    </entry>
    """
    let feed = atomFeed(entries)
    let readme = Data("""
    # Game
    ![Metro Kingdom at 4K](docs/metro.png)
    <img src="https://github.com/dev/game/blob/main/docs/sand.jpg?raw=true" alt="Sand Kingdom">
    """.utf8)
    let transport = RoutedTransport { url in
        if url.absoluteString == "https://github.com/dev/game/releases.atom" { return (feed, 200) }
        if url.absoluteString == "https://raw.githubusercontent.com/dev/game/HEAD/README.md" { return (readme, 200) }
        Issue.record("Unexpected URL: \(url)")
        return (Data(), 404)
    }
    let bridge = makeBridge(home: home, transport: transport)
    let about = try #require(await bridge.recompAbout(.init(shortcut: recompShortcut("odyssey"), fetch: true)))
    #expect(!about.stale)
    #expect(about.updates.count == 5)

    // 1.7.0: title came from first <strong> up to colon, removed from text; entities decoded; (#309) and script removed.
    let u0 = about.updates[0]
    #expect(u0.version == "1.7.0")
    #expect(u0.title == "Hide stutters")
    #expect(u0.url == "https://github.com/dev/game/releases/tag/v1.7.0")
    #expect(!u0.text.contains("Hide stutters"))
    #expect(!u0.text.contains("What's new"))
    #expect(!u0.text.contains("#309"))
    #expect(!u0.text.contains("alert(1)"))
    #expect(u0.text.hasPrefix("Compiles shaders ahead of time"))
    #expect(u0.text.contains("& keeps 60 fps <smooth>"))
    #expect(u0.text.contains("Fixed audio crackle."))
    #expect(!u0.day.isEmpty && u0.at > 0)

    // 1.6.0: title came from first list item up to sentence end; boilerplate headings skipped; text cut at word around 280 chars with ….
    let u1 = about.updates[1]
    #expect(u1.title == "Better shadows on AMD")
    #expect(!u1.text.contains("Fixes") && !u1.text.contains("Changelog") && !u1.text.contains("Downloads"))
    #expect(u1.text.hasSuffix("…"))
    #expect(u1.text.count <= 285)

    // 1.5.0: non-version title kept intact and repeated heading dropped from text.
    #expect(about.updates[2].title == "The Ultrawide Update")
    #expect(about.updates[2].text == "Adds 21:9 & 32:9 aspect ratios.")

    // 1.4.0: long extracted title capped at 80 chars.
    #expect(about.updates[3].title.count <= 80)

    // 1.3.0: markdown-alert and "How to Update" skipped; truncated <li> drops the full first sentence.
    let u4 = about.updates[4]
    #expect(u4.title.hasPrefix("Fixed a very long crash scenario"))
    #expect(u4.title.count <= 80)
    #expect(u4.text == "Added cloud save sync.")

    // Cached: second call without fetch returns same data, still fresh, no new requests.
    let cached = try #require(await bridge.recompAbout(.init(shortcut: recompShortcut("odyssey"), fetch: false)))
    #expect(cached == about)
    #expect(transport.urls.count == 2)
}

@Test func recompAboutPicturesFilteringResolvingAndCap() async throws {
    let readme = Data("""
    # Title
    ![Logo](logo.png)
    ![Badge](https://raw.githubusercontent.com/dev/game/HEAD/status_badge.png)
    ![Shield](https://raw.githubusercontent.com/dev/game/HEAD/ci.png)
    ![Game Icon](icon.png)
    ![Main Banner](banner.jpg)
    ![Download Button](button.png)
    ![Star History](https://raw.githubusercontent.com/dev/game/HEAD/chart.png)
    ![Installer](setup_installer.png)
    ![Sponsor](sponsor.png)
    ![Donate](donate.png)
    ![Flag](flag.png)
    ![Download](docs/nav_download.png)
    ![Coffee](docs/support_coffee.png)
    ![Foreign](https://evil.example/shot.png)
    ![Insecure](http://raw.githubusercontent.com/dev/game/HEAD/http.png)
    ![Script](javascript:alert(1))
    ![Vector](diagram.svg)
    ![Relative](docs/shot1.png)
    ![Duplicate](./docs/shot1.png)
    ![Metro Kingdom at 4K](https://github.com/dev/game/blob/main/media/metro.png)
    <img src="https://github.com/dev/game/raw/main/media/wooded.webp" alt="screenshot 1" />
    <img src='https://user-images.githubusercontent.com/1/shot2.jpeg' alt='image' />
    ![Asset](https://github.com/user-attachments/assets/abc-123)
    ![Subdomain](https://private-user-images.githubusercontent.com/1/sub.gif)
    ![Five](shots/5.png)
    ![Six](shots/6.png)
    ![Seven](shots/7.png)
    ![Eight](shots/8.png)
    ![Nine](shots/9.png)
    ```md
    ![InCode](shots/ignored.png)
    ```
    <!-- ![InComment](shots/comment.png) -->
    """.utf8)
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    try writeJSON(["installed": ["g": ["name": "G", "repo": "dev/game"]]], data, "library.json")
    let transport = RoutedTransport { url in
        url.path.hasSuffix("releases.atom") ? (atomFeed(""), 200) : (readme, 200)
    }
    let about = try #require(await makeBridge(home: home, transport: transport).recompAbout(.init(shortcut: recompShortcut("g"), fetch: true)))
    let urls = about.pictures.map(\.url)
    #expect(urls.count == 8)
    #expect(urls[0] == "https://raw.githubusercontent.com/dev/game/HEAD/docs/shot1.png")
    #expect(urls[1] == "https://raw.githubusercontent.com/dev/game/main/media/metro.png")
    #expect(about.pictures[1].caption == "Metro Kingdom at 4K")
    #expect(urls[2] == "https://raw.githubusercontent.com/dev/game/main/media/wooded.webp")
    #expect(about.pictures[2].caption == "")
    #expect(urls[3] == "https://user-images.githubusercontent.com/1/shot2.jpeg")
    #expect(about.pictures[3].caption == "")
    #expect(urls[4] == "https://github.com/user-attachments/assets/abc-123")
    #expect(urls[5] == "https://private-user-images.githubusercontent.com/1/sub.gif")
    #expect(urls[6] == "https://raw.githubusercontent.com/dev/game/HEAD/shots/5.png")
    #expect(urls[7] == "https://raw.githubusercontent.com/dev/game/HEAD/shots/6.png")
}

@Test func recompAboutHostileInputs() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    try writeJSON(["installed": ["g": ["name": "G", "repo": "dev/game"]]], data, "library.json")

    // javascript: and foreign host links in Atom are dropped.
    let hostileLinks = atomFeed("""
    <entry>
      <updated>2026-12-20T12:00:00Z</updated>
      <link rel="alternate" href="javascript:alert(1)"/>
      <title>Bad JS</title>
      <content type="html">&lt;p&gt;no&lt;/p&gt;</content>
    </entry>
    <entry>
      <updated>2026-12-20T12:00:00Z</updated>
      <link rel="alternate" href="https://github.com.evil.example/dev/game/releases/tag/v1.0"/>
      <title>Bad Host</title>
      <content type="html">&lt;p&gt;no&lt;/p&gt;</content>
    </entry>
    <entry>
      <updated>2026-12-20T12:00:00Z</updated>
      <link rel="alternate" href="https://github.com/dev/game/releases/tag/v1.0"/>
      <title>Good</title>
      <content type="html">&lt;p&gt;ok&lt;/p&gt;</content>
    </entry>
    """)
    let goodBridge = makeBridge(home: home, transport: RoutedTransport { url in
        url.path.hasSuffix("releases.atom") ? (hostileLinks, 200) : (Data(), 404)
    })
    let safe = try #require(await goodBridge.recompAbout(.init(shortcut: recompShortcut("g"), fetch: true)))
    #expect(safe.updates.map(\.title) == ["Good"])
    #expect(safe.pictures.isEmpty && !safe.stale)

    // Broken XML, DOCTYPE XML, and oversized (> 2 MB) answers are rejected as failures (stay stale).
    let huge = Data(repeating: 65, count: (2 << 20) + 1)
    let doctype = Data("<!DOCTYPE feed [<!ENTITY lol \"boom\">]><feed></feed>".utf8)
    let broken = Data("<feed><entry><title>oops".utf8)
    for (i, payload) in [huge, doctype, broken].enumerated() {
        let h = tempDir()
        defer { try? FileManager.default.removeItem(at: h) }
        let d = try #require(RecompLauncher.defaultDataDirectory(home: h.path, env: [:]))
        try writeJSON(["installed": ["g": ["name": "G", "repo": "dev/game"]]], d, "library.json")
        let b = makeBridge(home: h, transport: RoutedTransport { url in
            url.path.hasSuffix("releases.atom") ? (payload, 200) : (Data(), 404)
        })
        let r = try #require(await b.recompAbout(.init(shortcut: recompShortcut("g"), fetch: true)))
        #expect(r.stale, "case \(i) should stay stale")
        #expect(r.updates.isEmpty)
    }
}

@Test func recompAboutPartialFailureAndRetryPause() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    let cache = DiskCache(directory: home.appendingPathComponent("cache"))
    try writeJSON(["installed": ["g": ["name": "G", "repo": "dev/game"]]], data, "library.json")

    let feed = atomFeed("""
    <entry>
      <updated>2026-12-20T12:00:00Z</updated>
      <link rel="alternate" href="https://github.com/dev/game/releases/tag/v1.0"/>
      <title>Initial Release</title>
      <content type="html">&lt;p&gt;First.&lt;/p&gt;</content>
    </entry>
    """)
    let readme = Data("![Level](docs/level.png)".utf8)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // First full success populates cache and marks fresh.
    let ok = RoutedTransport { url in url.path.hasSuffix("releases.atom") ? (feed, 200) : (readme, 200) }
    let first = await RecompProject.about(dataDirectory: data, gameID: "g", cache: cache, transport: ok, fetch: true, now: { t0 })
    #expect(!first.stale && first.updates.count == 1 && first.pictures.count == 1)

    // One day + 1s later: stale again; releases.atom returns 429, README succeeds.
    // Must keep cached updates, stay stale, and pause for 10 minutes.
    let t1 = t0.addingTimeInterval(86_401)
    #expect(await RecompProject.about(dataDirectory: data, gameID: "g", cache: cache, transport: ok, fetch: false, now: { t1 }).stale)
    let partial = RoutedTransport { url in
        url.path.hasSuffix("releases.atom") ? (Data(), 429) : (Data("![New](docs/new.png)".utf8), 200)
    }
    let afterPartial = await RecompProject.about(dataDirectory: data, gameID: "g", cache: cache, transport: partial, fetch: true, now: { t1 })
    #expect(afterPartial.stale)
    #expect(afterPartial.updates.map(\.title) == ["Initial Release"])
    #expect(afterPartial.pictures.map(\.url) == ["https://raw.githubusercontent.com/dev/game/HEAD/docs/new.png"])
    #expect(partial.urls.count == 2)

    // 5 minutes later: still paused, zero requests.
    let t2 = t1.addingTimeInterval(300)
    let paused = RoutedTransport { _ in
        Issue.record("Should not ask during 10-minute pause")
        return (Data(), 500)
    }
    let stillPaused = await RecompProject.about(dataDirectory: data, gameID: "g", cache: cache, transport: paused, fetch: true, now: { t2 })
    #expect(stillPaused.stale && paused.urls.isEmpty)

    // After 10 minutes total: allowed to ask again and becomes fresh on full success.
    let t3 = t2.addingTimeInterval(301)
    let recovered = await RecompProject.about(dataDirectory: data, gameID: "g", cache: cache, transport: ok, fetch: true, now: { t3 })
    #expect(!recovered.stale && recovered.updates.count == 1)

    // Throwing transport also pauses for 10 minutes.
    let t4 = t3.addingTimeInterval(86_401)
    let down = RoutedTransport { _ in throw URLError(.timedOut) }
    let afterDown = await RecompProject.about(dataDirectory: data, gameID: "g", cache: cache, transport: down, fetch: true, now: { t4 })
    #expect(afterDown.stale && down.urls.count == 2)
    let stillDown = await RecompProject.about(dataDirectory: data, gameID: "g", cache: cache, transport: paused, fetch: true, now: { t4 })
    #expect(stillDown.stale && paused.urls.isEmpty)
}

@Test func recompAboutNoRepoAndInvalidRepo() async throws {
    let home = tempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let data = try #require(RecompLauncher.defaultDataDirectory(home: home.path, env: [:]))
    try writeJSON(["installed": [
        "norepo": ["name": "No Repo", "version": "1.0.0"],
        "badrepo": ["name": "Bad Repo", "repo": "dev/../evil"],
    ]], data, "library.json")
    let transport = RoutedTransport { _ in
        Issue.record("Should never fetch without valid repo")
        return (Data(), 500)
    }
    let bridge = makeBridge(home: home, transport: transport)
    for id in ["norepo", "badrepo", "missing"] {
        let about = try #require(await bridge.recompAbout(.init(shortcut: recompShortcut(id), fetch: true)))
        #expect(about.repoURL == nil && about.releasesURL == nil && about.issuesURL == nil && about.guideURL == nil)
        #expect(about.updates.isEmpty && about.pictures.isEmpty && !about.stale)
    }
    #expect(transport.urls.isEmpty)
}
