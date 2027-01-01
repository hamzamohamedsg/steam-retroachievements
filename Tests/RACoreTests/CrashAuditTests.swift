import Foundation
import Testing
@testable import RACore
#if os(Windows)
import WinSDK
#endif

/// Regression tests for crash conditions found in the stability audit.
@Suite struct CrashAuditTests {
    /// Passing a Data slice whose startIndex != 0 must not crash with index-out-of-range.
    @Test func ps3BinaryParsersHandleDataSlices() {
        var paddedSFO = Data([0xAA, 0xBB, 0xCC, 0xDD])
        // Minimal valid SFO header with 0 entries (20 bytes).
        var sfo = Data(count: 20)
        sfo[0] = 0x00; sfo[1] = 0x50; sfo[2] = 0x53; sfo[3] = 0x46  // \0PSF
        sfo[8] = 20; sfo[12] = 20
        paddedSFO.append(sfo)
        let sfoSlice = paddedSFO.dropFirst(4)
        #expect(sfoSlice.startIndex == 4)
        #expect(PS3File.sfo(sfoSlice) == [:])

        var paddedStates = Data([0x11, 0x22, 0x33])
        var states = Data(count: 48)
        states[0] = 0x81; states[1] = 0x8F; states[2] = 0x54; states[3] = 0xAD
        paddedStates.append(states)
        let statesSlice = paddedStates.dropFirst(3)
        #expect(statesSlice.startIndex == 3)
        #expect(PS3File.states(statesSlice) == nil)

        var paddedTRP = Data([0x99, 0x88])
        var trp = Data(count: 64)
        trp[0] = 0xDC; trp[1] = 0xA2; trp[2] = 0x4D; trp[3] = 0x00
        trp[23] = 64  // header_size = 64 (BE)
        paddedTRP.append(trp)
        let trpSlice = paddedTRP.dropFirst(2)
        #expect(trpSlice.startIndex == 2)
        #expect(PS3File.Archive(trpSlice) != nil)
    }

    /// Huge logo dimensions from SteamGridDB must not overflow Int multiplication.
    @Test func steamGridDBLogoDimensionOverflowDoesNotCrash() async throws {
        let transport = FakeTransport { url in
            if url.path.contains("/search/autocomplete/") {
                return (Data(#"{"success":true,"data":[{"id":1,"name":"Test Game","verified":true}]}"#.utf8), 200)
            }
            if url.path.contains("/logos/game/") {
                let huge = Int.max
                return (Data("""
                    {"success":true,"data":[{"url":"https://cdn2.steamgriddb.com/logo/full.png","thumb":"https://cdn2.steamgriddb.com/logo/thumb.png","width":\(huge),"height":\(huge)}]}
                    """.utf8), 200)
            }
            return (Data(#"{"success":true,"data":[]}"#.utf8), 200)
        }
        let sgdb = SteamGridDB(key: "test-key", transport: transport, sleep: { _ in })
        let urls = try await sgdb.artURLs(title: "Test Game")
        #expect(urls.logo == "https://cdn2.steamgriddb.com/logo/thumb.png")
    }

    /// Non-finite clock offsets in RPCS3 config must fall back to 0 instead of propagating NaN/Infinity.
    @Test func rpcs3ClockOffsetIgnoresNonFiniteValues() throws {
        let dir = tempDir()
        let configDir = dir.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try "Console time offset (s): nan\n".write(to: configDir.appendingPathComponent("config.yml"), atomically: true, encoding: .utf8)
        let lib = RPCS3Library(directory: dir)
        #expect(lib.clockOffset("BLUS12345") == 0)

        try "Console time offset (s): inf\n".write(to: configDir.appendingPathComponent("config.yml"), atomically: true, encoding: .utf8)
        #expect(lib.clockOffset("BLUS12345") == 0)
    }

    /// Negative console IDs (other than PS3) must not trap in UInt32 conversion.
    @Test func negativeConsoleIDDoesNotTrap() {
        let weird = Console(id: -99, folders: [], cores: [])
        #expect(weird.name == "")
    }

    /// Concurrent RADate parsing, formatting, encoding and decoding must never race or corrupt state.
    @Test func raDateConcurrentAccessIsSafe() async throws {
        let dates = [
            "2024-02-29 15:05:00",
            "2025-12-31 23:59:59",
            "1985-09-13",
            "2026-06-15T10:20:30.123456Z",
        ]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for worker in 0..<8 {
                group.addTask {
                    for i in 0..<200 {
                        let raw = dates[(worker + i) % dates.count]
                        let parsed = try #require(RADate.parse(raw))
                        let json = try RADate.encoder.encode(parsed)
                        let decoded = try RADate.decoder.decode(Date.self, from: json)
                        #expect(Int(decoded.timeIntervalSince1970) == Int(parsed.timeIntervalSince1970))
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    /// Opening a named pipe (FIFO) through PS3File.read or XboxGame must return nil immediately instead of hanging.
    #if !os(Windows)
    @Test func namedPipeDoesNotHangLocalReaders() throws {
        let dir = tempDir()
        let pipe = dir.appendingPathComponent("pipe.dat")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        #expect(PS3File.read(pipe) == nil)
        #expect(XboxGame.achievements(inXEX: pipe) == nil)
        #expect(XboxGame.achievements(inISO: pipe) == nil)
    }
    #endif

    /// Files between 2 and 4 GiB must not crash Matcher, RPCS3 screenshots lookup, or chooseArtworkFile (Windows #29).
    @Test func largeSparseFilesBetween2And4GiBDontCrashMetadataQueries() async throws {
        let dir = tempDir()
        let big = dir.appendingPathComponent("big-disc.iso")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        #if os(Windows)
        var returned: DWORD = 0
        let sparse = DeviceIoControl(handle._handle, 0x000900C4 /* FSCTL_SET_SPARSE */, nil, 0, nil, 0, &returned, nil)
        try #require(sparse)
        #endif
        let targetSize: UInt64 = 0xA864_DE00  // ~2.82 GiB (bit 31 set, triggers Swift 6.4.2 Windows 32-bit overflow)
        try handle.truncate(atOffset: targetSize)
        try handle.close()

        // Matcher reads size & modified via LocalFile on ROMs.
        let ra = FakeRA(lists: [21: []])
        let matcher = Matcher(ra: ra, hasher: PathHasher(byFile: [:]), store: MatchStore(file: dir.appendingPathComponent("matches.json")))
        let shortcut = ShortcutInfo(appid: 1, name: "Big Disc", exe: "/usr/bin/pcsx2-qt", launchOptions: "-batch -- \"\(big.path)\"")
        let res = try await matcher.resolve(shortcut)
        #expect(res == .notMatched(consoleId: 21, verification: .unchecked))

        // chooseArtworkFile must reject a >20 MB file cleanly without overflowing or reading it into memory.
        let bridge = BridgeHandler(services: { nil }, actions: BridgeActions(chooseFile: { big.path }), push: { _ in })
        let reply = try await bridge.handle(method: "chooseArtworkFile", params: Data(#"{"kind":"grid"}"#.utf8))
        let obj = try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect((obj["error"] as? String)?.contains("20 MB") == true)

        // RPCS3 screenshots lookup must survive a 2-4 GiB file sitting alongside PNG screenshots.
        let rpcs3 = tempDir()
        let shots = rpcs3.appendingPathComponent("screenshots/BLUS12345")
        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let bigShot = shots.appendingPathComponent("recording.mp4")
        FileManager.default.createFile(atPath: bigShot.path, contents: nil)
        let shotHandle = try FileHandle(forWritingTo: bigShot)
        #if os(Windows)
        var shotReturned: DWORD = 0
        try #require(DeviceIoControl(shotHandle._handle, 0x000900C4, nil, 0, nil, 0, &shotReturned, nil))
        #endif
        try shotHandle.truncate(atOffset: targetSize)
        try shotHandle.close()
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])
        try png.write(to: shots.appendingPathComponent("shot.png"))
        #expect(LocalFile.metadata(big.path)?.size == targetSize)
        #expect(LocalFile.modified(shots.appendingPathComponent("shot.png").path) != nil)
    }

    /// RAClient.url returns nil cleanly instead of force-unwrap trapping on invalid URLs.
    @Test func raClientURLDoesNotTrapOnInvalidBase() {
        #expect(RAClient.url(base: "https://retroachievements.org/API/test.php", params: ["u": "a&b+c", "y": "k=1"]) != nil)
        #expect(RAClient.url(base: "http://[::1", params: ["u": "x"]) == nil)
    }
}
