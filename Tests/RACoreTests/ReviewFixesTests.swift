import Foundation
import Testing
@testable import RACore

@Suite("Codebase Review Fixes")
struct ReviewFixesTests {
    // MARK: - Mega Drive .md ROM vs Markdown docs in ZIP

    @Test func zipReaderPrefersMegaDriveMdOverMarkdownDocs() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let romData = Data(repeating: 0xAB, count: 512)
        let zipData = makeZip([
            ("README.md", Data("# Documentation\n".utf8)),
            ("notes.md", Data("Some notes\n".utf8)),
            ("Sonic The Hedgehog.md", romData),
        ])
        let archive = dir.appendingPathComponent("sonic.zip")
        try zipData.write(to: archive)

        let entry = try #require(RomHasher.firstZipEntry(archive.path))
        #expect(entry.0 == "Sonic The Hedgehog.md")
        #expect(entry.1 == romData)
    }

    // MARK: - Windows reparse-point classification (OneDrive vs symlinks)

    @Test func windowsAttributeClassifierAllowsCloudPlaceholdersAndFlagsSymlinks() {
        let reparse: UInt32 = 0x0000_0400
        let dir: UInt32     = 0x0000_0010
        let device: UInt32  = 0x0000_0040
        let cloudTag: UInt32   = 0x9000_001A
        let symlinkTag: UInt32 = 0xA000_000C
        let mountTag: UInt32   = 0xA000_0003

        #expect(LocalFile.classifyWindowsAttributes(flags: reparse | 0x20, reparseTag: cloudTag) == .typeRegular)
        #expect(LocalFile.classifyWindowsAttributes(flags: reparse | dir, reparseTag: cloudTag) == .typeDirectory)
        #expect(LocalFile.classifyWindowsAttributes(flags: reparse, reparseTag: symlinkTag) == .typeSymbolicLink)
        #expect(LocalFile.classifyWindowsAttributes(flags: reparse | dir, reparseTag: mountTag) == .typeSymbolicLink)
        #expect(LocalFile.classifyWindowsAttributes(flags: device, reparseTag: 0) == .typeUnknown)
        #expect(LocalFile.classifyWindowsAttributes(flags: dir, reparseTag: 0) == .typeDirectory)
        #expect(LocalFile.classifyWindowsAttributes(flags: 0x20, reparseTag: 0) == .typeRegular)
    }

    // MARK: - EmulatorLaunch.forget

    @Test func forgetClearsLocatedEmulatorPath() {
        let customPath = "/opt/custom-\(UUID().uuidString)/my-emu"
        EmulatorLaunch.remember(.skyemu, at: customPath)
        #expect(EmulatorLaunch.match(customPath) == .skyemu)
        EmulatorLaunch.forget(.skyemu)
        #expect(EmulatorLaunch.match(customPath) == nil)
    }

    // MARK: - Matcher multi-console upgrade on unchanged file

    @Test func matcherUpgradesUnchangedAutoMatchAcrossCandidateConsoles() async throws {
        struct MultiConsoleHasher: Fingerprinting {
            let byConsole: [Int: String]
            func fingerprint(romPath: String, consoleId: Int) -> HashResult {
                byConsole[consoleId].map { .hash($0) } ?? .unsupportedFormat
            }
            func allFingerprints(romPath: String) -> [ConsoleHash] {
                byConsole.sorted(by: { $0.key < $1.key }).map { ConsoleHash(consoleId: $0.key, hash: $0.value) }
            }
        }

        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let rom = dir.appendingPathComponent("Metroid.iso")
        try Data(repeating: 0x55, count: 64).write(to: rom)
        let meta = try #require(LocalFile.metadata(rom.path))

        let store = MatchStore(file: dir.appendingPathComponent("matches.json"))
        // Previously auto-matched by title on GameCube (16) with unrecognized hash.
        try store.save(romPath: rom.path, MatchRecord(
            gameId: 100, consoleId: 16, manual: false, hash: "gc-unknown-hash",
            size: Int64(bitPattern: meta.size), modified: meta.modified.timeIntervalSince1970
        ))

        let ra = FakeRA(lists: [
            16: [RAGameListEntry(id: 100, title: "Metroid", consoleId: 16, consoleName: "GameCube", imageIcon: "/a.png", numAchievements: 5, hashes: ["other"])],
            19: [RAGameListEntry(id: 200, title: "Metroid Prime 3", consoleId: 19, consoleName: "Wii", imageIcon: "/b.png", numAchievements: 10, hashes: ["wii-real-hash"])],
        ])
        let hasher = MultiConsoleHasher(byConsole: [16: "gc-unknown-hash", 19: "wii-real-hash"])
        let matcher = Matcher(ra: ra, hasher: hasher, store: store)
        let shortcut = ShortcutInfo(appid: 7, name: "Metroid", exe: "/Applications/Dolphin.app/Contents/MacOS/Dolphin", launchOptions: "-e \"\(rom.path)\"")

        let resolution = try await matcher.resolve(shortcut)
        #expect(resolution == .matched(gameId: 200, consoleId: 19, verification: .verified))
    }

    // MARK: - RPCS3 case-insensitive icon and background lookups

    @Test func ps3IconAndBackgroundMatchLowercaseFilenames() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Minimal valid PNG header (8-byte signature + IHDR chunk)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0])
        let iconLower = dir.appendingPathComponent("icon0.png")
        let picLower = dir.appendingPathComponent("pic1.png")
        let other = dir.appendingPathComponent("other.png")
        try png.write(to: iconLower)
        try png.write(to: picLower)
        try png.write(to: other)

        let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in })
        #expect(handler.ps3Icon(iconLower.path) != nil)
        #expect(handler.ps3Icon(picLower.path) != nil)
        #expect(handler.ps3Icon(other.path) == nil)

        let game = RPCS3Game(serial: "BLUS12345", title: "Test", root: dir, icon: iconLower, sets: [:], boot: dir)
        #expect(game.background.lastPathComponent.lowercased() == "pic1.png")
        #expect(PS3File.exists(game.background))
    }

    // MARK: - RecompBridge custom directory & direct exe parity + picture search retry

    @Test func recompBridgeSupportsDirectExecutableAndCustomDirectoryEverywhere() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let customData = root.appendingPathComponent("custom-recomp")
        let gameDir = root.appendingPathComponent("MyRecompGame")
        let gameExe = gameDir.appendingPathComponent("MyRecompGame")
        let settingsDir = root.appendingPathComponent("settings")
        try FileManager.default.createDirectory(at: customData, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: gameExe)

        let lib: [String: Any] = [
            "installed": [
                "my-recomp": [
                    "id": "my-recomp",
                    "name": "My Recomp PC Recomp",
                    "game": "My Classic Game",
                    "path": gameDir.path,
                    "repo": "dev/my-recomp",
                    "version": "1.2.3",
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: lib).write(to: customData.appendingPathComponent("library.json"))
        // Backdate library.json so waitUntilSettled doesn't pause.
        let past = Date().addingTimeInterval(-10)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: customData.appendingPathComponent("library.json").path)

        let transport = FakeTransport { _ in (Data(), 404) }
        let handler = BridgeHandler(
            services: { nil },
            actions: BridgeActions(),
            push: { _ in },
            folderFile: settingsDir.appendingPathComponent("folders.json"),
            home: root.path,
            environment: [:],
            rpcs3: transport
        )
        let cfg = try await handler.configureRecomp(.init(directory: customData.path))
        #expect(cfg.error == nil)

        let shortcut = ShortcutInfo(appid: 55, name: "My Classic Game", exe: "\"\(gameExe.path)\"", launchOptions: "")
        let about = await handler.recompAbout(.init(shortcut: shortcut, fetch: false))
        #expect(about?.version == "1.2.3")
        #expect(about?.repoURL == "https://github.com/dev/my-recomp")

        let names = await handler.recompNames([shortcut])
        #expect(names.count == 1)
        #expect(names[0].appid == 55)
        #expect(names[0].gameName == "My Classic Game")

        let line = BridgeHandler.ShortcutLine(exe: "\"\(gameExe.path)\"", launchOptions: "", appid: 55, name: "My Classic Game")
        let rows = await handler.recompRows(shortcuts: [line], applicationsDirectories: [], systemDirectories: [], flatpakRoots: [])
        #expect(rows.first(where: { $0.id == "recomp:my-recomp" })?.status == .alreadyInSteam)
        #expect(rows.first(where: { $0.id == "recomp:my-recomp" })?.appid == 55)

        let otherRows = await handler.recompOtherRows(shortcuts: [line], excluding: [])
        #expect(otherRows.count == 1)
        #expect(otherRows[0].appid == 55)
    }

    @Test func recompPictureSearchesDeduplicatesInFlightOnly() async {
        let tracker = RecompPictureSearches()
        #expect(await tracker.begin("game-1"))
        #expect(!(await tracker.begin("game-1")))
        await tracker.end("game-1")
        // After finishing, a subsequent search (e.g. after network recovery or adding local files) is permitted.
        #expect(await tracker.begin("game-1"))
    }

    // MARK: - RecompLauncher Windows mixed-case Path

    @Test func recompLauncherDetectWindowsReadsMixedCasePath() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let binDir = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let exe = binDir.appendingPathComponent("RecompLauncher.exe")
        try Data().write(to: exe)

        let found = RecompLauncher.detectWindows(home: root.path, env: ["Path": binDir.path])
        #expect(found.count == 1)
        #expect(found[0].target == .program(exe.path))
    }

    // MARK: - RecompProject UTF-16 DTD rejection & strict GitHub links

    @Test func recompProjectRejectsUTF16DoctypeAndInvalidReleaseLinks() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib: [String: Any] = ["installed": ["g": ["id": "g", "name": "Game", "repo": "dev/game"]]]
        let libURL = dir.appendingPathComponent("library.json")
        try JSONSerialization.data(withJSONObject: lib).write(to: libURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-10)], ofItemAtPath: libURL.path)

        // 1. BOM-less UTF-16LE Atom feed containing <!DOCTYPE ...> must be rejected.
        let xml = """
        <?xml version="1.0" encoding="UTF-16"?>
        <!DOCTYPE feed [<!ENTITY xxe "evil">]>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <title>v1.0.0</title>
            <updated>2026-01-01T00:00:00Z</updated>
            <link rel="alternate" href="https://github.com/dev/game/releases/tag/v1.0.0"/>
            <content type="html">&lt;p&gt;Body&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let utf16LE = try #require(xml.data(using: .utf16LittleEndian))
        let dtdTransport = FakeTransport { url in
            if url.absoluteString.hasSuffix("releases.atom") { return (utf16LE, 200) }
            return (Data(), 404)
        }
        let dtdAbout = await RecompProject.about(dataDirectory: dir, gameID: "g", cache: nil, transport: dtdTransport, fetch: true)
        #expect(dtdAbout.updates.isEmpty)

        // 2. http:// links and links pointing to another GitHub repo must be dropped; matching https link kept.
        let mixedFeed = """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <title>HTTP release</title>
            <updated>2026-01-03T00:00:00Z</updated>
            <link rel="alternate" href="http://github.com/dev/game/releases/tag/v1.2.0"/>
            <content type="html">&lt;p&gt;Insecure&lt;/p&gt;</content>
          </entry>
          <entry>
            <title>Foreign repo release</title>
            <updated>2026-01-02T00:00:00Z</updated>
            <link rel="alternate" href="https://github.com/attacker/phish/releases/tag/v1.1.0"/>
            <content type="html">&lt;p&gt;Wrong repo&lt;/p&gt;</content>
          </entry>
          <entry>
            <title>Legit release</title>
            <updated>2026-01-01T00:00:00Z</updated>
            <link rel="alternate" href="https://github.com/dev/game/releases/tag/v1.0.0"/>
            <content type="html">&lt;p&gt;Good&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let linksTransport = FakeTransport { url in
            if url.absoluteString.hasSuffix("releases.atom") { return (Data(mixedFeed.utf8), 200) }
            return (Data(), 404)
        }
        let linksAbout = await RecompProject.about(dataDirectory: dir, gameID: "g", cache: nil, transport: linksTransport, fetch: true)
        #expect(linksAbout.updates.count == 1)
        #expect(linksAbout.updates[0].url == "https://github.com/dev/game/releases/tag/v1.0.0")
    }

    // MARK: - RecompNames bounded concurrency and 429 stop

    @Test func recompNamesBoundsConcurrencyAndStopsOnRateLimit() async {
        final class Meter: @unchecked Sendable {
            private let lock = NSLock()
            var inFlight = 0
            var maxInFlight = 0
            var requests = 0
            func enter() -> Int {
                lock.withLock {
                    requests += 1
                    inFlight += 1
                    if inFlight > maxInFlight { maxInFlight = inFlight }
                    return requests
                }
            }
            func leave() { lock.withLock { inFlight -= 1 } }
        }
        struct MeteredTransport: HTTPTransport {
            let meter: Meter
            let rateLimitAt: Int?
            func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
                let n = meter.enter()
                defer { meter.leave() }
                try? await Task.sleep(for: .milliseconds(25))
                if let limit = rateLimitAt, n >= limit { return (Data(), 429) }
                return (Data(#"{"description":"Native PC port of Game \#(n)."}"#.utf8), 200)
            }
        }

        let games = (1...12).map { i in
            RecompLauncher.LibraryGame(id: "g\(i)", name: "Game \(i) PC Recomp", path: "/g\(i)", repo: "dev/repo-\(i)")
        }

        let meter1 = Meter()
        _ = await RecompNames.resolve(games: games, cache: nil, transport: MeteredTransport(meter: meter1, rateLimitAt: nil), timeout: 5)
        #expect(meter1.requests == 12)
        #expect(meter1.maxInFlight <= 4)

        let meter2 = Meter()
        _ = await RecompNames.resolve(games: games, cache: nil, transport: MeteredTransport(meter: meter2, rateLimitAt: 1), timeout: 5)
        // Only the initial bounded batch (<= 4 workers) should ever start once 429 is seen.
        #expect(meter2.requests <= 4)
    }

    // MARK: - ActivityBuilder RSS entity-encoded HTML tag stripping

    @Test func siteNewsStripsEntityEncodedHtmlTagsWithoutEatingComparisons() {
        let rss = """
        <rss><channel><item>
          <title>Update</title>
          <description>&lt;p&gt;Score &lt; 100 and time &gt; 5 &lt;strong&gt;wins&lt;/strong&gt;&lt;/p&gt;</description>
          <link>https://retroachievements.org/news/1</link>
          <pubDate>Mon, 01 Jan 2026 12:00:00 +0000</pubDate>
        </item></channel></rss>
        """
        let items = ActivityBuilder.siteNews(rss) { _ in "Jan 1" }
        #expect(items.count == 1)
        #expect(items[0].text == "Score < 100 and time > 5 wins")
    }

    // MARK: - Scanner directory depth bound

    @Test func scannerRespectsMaxDirectoryDepth() throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let shallow = root.appendingPathComponent("nes")
        try FileManager.default.createDirectory(at: shallow, withIntermediateDirectories: true)
        writeNES(shallow, "shallow.nes")

        var deep = root
        for i in 1...14 { deep = deep.appendingPathComponent("d\(i)") }
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        writeNES(deep, "too-deep.nes")

        let scanner = Scanner(installed: Installed(emulators: [:], coresDirectories: []), hasher: RomHasher())
        let files = scanner.files(in: root).map { URL(fileURLWithPath: $0.romPath).lastPathComponent }
        #expect(files.contains("shallow.nes"))
        #expect(!files.contains("too-deep.nes"))
    }

    // MARK: - Extensible PanelProvider & Isolated LocatedEmulators

    @Test func panelProviderRoundTripsKnownAndFutureCommunityIDs() throws {
        let json = Data(#"{"provider":"future-community","state":"matched","achievements":[],"subsets":[],"news":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(PanelPayload.self, from: json)
        #expect(decoded.provider == PanelProvider(rawValue: "future-community"))
        #expect(decoded.state == .matched)

        var ps3 = PanelPayload(state: .noSet)
        ps3.provider = .rpcs3
        let encoded = try JSONEncoder().encode(ps3)
        let obj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(obj["provider"] as? String == "rpcs3")
        #expect(obj["state"] as? String == "noSet")
    }

    @Test func bridgeHandlersIsolateLocatedEmulatorsPerInstance() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let exeA = root.appendingPathComponent("MyEmulatorA")
        let exeB = root.appendingPathComponent("MyEmulatorB")
        for exe in [exeA, exeB] {
            try Data("#!/bin/sh\n".utf8).write(to: exe)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        }

        let handlerA = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in },
                                     folderFile: root.appendingPathComponent("a/folders.json"))
        let handlerB = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in },
                                     folderFile: root.appendingPathComponent("b/folders.json"))

        _ = try await handlerA.handle(method: "locateEmulator",
                                      params: JSONSerialization.data(withJSONObject: ["emulator": "dolphin", "path": exeA.path]))
        _ = try await handlerB.handle(method: "locateEmulator",
                                      params: JSONSerialization.data(withJSONObject: ["emulator": "dolphin", "path": exeB.path]))

        #expect(EmulatorLaunch.withLocated(handlerA.locatedEmulators) { EmulatorLaunch.match(exeA.path) } == .dolphin)
        #expect(EmulatorLaunch.withLocated(handlerA.locatedEmulators) { EmulatorLaunch.match(exeB.path) } == nil)
        #expect(EmulatorLaunch.withLocated(handlerB.locatedEmulators) { EmulatorLaunch.match(exeB.path) } == .dolphin)
        #expect(EmulatorLaunch.withLocated(handlerB.locatedEmulators) { EmulatorLaunch.match(exeA.path) } == nil)
        #expect(EmulatorLaunch.match(exeA.path) == nil)
    }

    // Minimal uncompressed ZIP builder for archive tests.
    private func makeZip(_ entries: [(String, Data)]) -> Data {
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
        func crc32(_ data: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for b in data {
                crc ^= UInt32(b)
                for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1) }
            }
            return ~crc
        }
        var out = Data(), central = Data()
        for (name, body) in entries {
            let nameBytes = Array(name.utf8), crc = crc32(body), offset = UInt32(out.count), len = UInt32(body.count)
            out.append(contentsOf: le32(0x0403_4b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
                + le32(crc) + le32(len) + le32(len) + le16(UInt16(nameBytes.count)) + le16(0) + nameBytes)
            out.append(body)
            central.append(contentsOf: le32(0x0201_4b50) + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
                + le32(crc) + le32(len) + le32(len) + le16(UInt16(nameBytes.count)) + le16(0) + le16(0)
                + le16(0) + le16(0) + le32(0) + le32(offset) + nameBytes)
        }
        let cdOffset = UInt32(out.count), cdSize = UInt32(central.count)
        out.append(central)
        out.append(contentsOf: le32(0x0605_4b50) + le16(0) + le16(0) + le16(UInt16(entries.count)) + le16(UInt16(entries.count))
            + le32(cdSize) + le32(cdOffset) + le16(0))
        return out
    }
}
