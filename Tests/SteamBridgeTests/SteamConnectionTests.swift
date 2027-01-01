import Foundation
import Testing
@testable import SteamBridge
#if os(Windows)
import WinSDK
#endif
#if canImport(JavaScriptCore)
import JavaScriptCore

// Steam's globals exist before Steam has started. Injecting then failed half-way ("appStore is not defined") or got in Steam's way.
@Test func waitsUntilSteamHasStarted() throws {
    let js = try #require(JSContext())
    let state = { js.evaluateScript(SteamConnection.readiness)?.toObject() as? String }
    js.evaluateScript("var window = this")
    #expect(state() == nil)
    js.evaluateScript("var webpackChunksteamui = []")
    #expect(state() == "starting")
    js.evaluateScript("var appStore = { m_mapApps: new Map(), m_bIsInitialized: false }, SteamUIStore = {}, g_PopupManager = {}, collectionStore = {}")
    #expect(state() == "starting")
    js.evaluateScript("var ready = false, App = { BFinishedInitStageOne: () => ready }")  // webpack builds
    #expect(state() == "starting")
    js.evaluateScript("ready = true")
    #expect(state() == "starting")
    js.evaluateScript("appStore.m_bIsInitialized = true")
    #expect(state() == "webpack")
    js.evaluateScript("ready = false; webpackChunksteamui = undefined; App = { BFinishedInitBeforeLogin: () => ready }")  // Vite builds
    #expect(state() == "starting")
    js.evaluateScript("ready = true")
    #expect(state() == "vite")
}
#endif

#if os(Windows)
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var value: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}

// A child inherits every inheritable handle open while it starts. One on an atomic write's temp file makes the rename fail (error 32).
@Test func launchesDontBreakAtomicWrites() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sra-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let stop = Flag()
    defer { stop.set() }
    Thread.detachNewThread { while !stop.value { runProcessData("C:\\Windows\\System32\\tar.exe", ["--version"]) } }
    let failures = (0..<400).filter { (try? Data(count: 2048).write(to: dir.appendingPathComponent("f\($0 % 8)"), options: .atomic)) == nil }.count
    #expect(failures == 0)
    let (status, output) = runProcess("C:\\Windows\\System32\\tar.exe", ["--version"])  // launches still work, with their output
    #expect(status == 0 && output.contains("bsdtar"))
}
#endif

@Test func markerEnsureAndRemove() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sra-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let m = DebugMarker(directories: [dir])
    #expect(!m.exists())
    try m.ensure()
    #expect(m.exists())
    #expect(m.createdAt != nil)
    try m.remove()
    #expect(!m.exists())
}

// Linux can have several Steam installs, and only the one the user starts reads the marker.
@Test func markerCoversEverySteamInstall() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("sra-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let native = home.appendingPathComponent(".local/share/Steam"), flatpak = home.appendingPathComponent(".var/app/com.valvesoftware.Steam/.local/share/Steam")
    for dir in [native, flatpak, home.appendingPathComponent(".steam")] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".steam/steam"), withDestinationURL: native)
    let found = DebugMarker.linuxDirectories(home: home)
    #expect(found.map { $0.resolvingSymlinksInPath().path } == [native, flatpak].map { $0.resolvingSymlinksInPath().path })
    // One that can't be written doesn't keep the other from getting it.
    let marker = DebugMarker(directories: [home.appendingPathComponent("missing"), flatpak])
    #expect(throws: (any Error).self) { try marker.ensure() }
    #expect(FileManager.default.fileExists(atPath: flatpak.appendingPathComponent(".cef-enable-remote-debugging").path))
    #expect(DebugMarker.linuxDirectories(home: home.appendingPathComponent("nobody")).count == 1)
}

#if !os(Windows)
// Nor does one that can't be cleaned up: a file can't be deleted from a folder that isn't writable.
@Test(.enabled(if: geteuid() != 0, "root ignores file permissions"))
func markerRemovalContinuesPastFailures() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("sra-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let flatpak = home.appendingPathComponent("flatpak")
    try FileManager.default.createDirectory(at: flatpak, withIntermediateDirectories: true)
    let locked = home.appendingPathComponent("locked")
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    let both = DebugMarker(directories: [locked, flatpak])
    try both.ensure()
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    #expect(throws: (any Error).self) { try both.remove() }
    #expect(!FileManager.default.fileExists(atPath: flatpak.appendingPathComponent(".cef-enable-remote-debugging").path))
}
#endif

@Test func picksSharedJSContext() throws {
    let json = #"""
    [{"id":"a","title":"Steam","type":"page","webSocketDebuggerUrl":"ws://127.0.0.1:8080/devtools/page/a"},
     {"id":"b","title":"SharedJSContext","type":"page","webSocketDebuggerUrl":"ws://127.0.0.1:8080/devtools/page/b"},
     {"id":"c","title":"Friends List","type":"page"}]
    """#
    let targets = try JSONDecoder().decode([CDPTarget].self, from: Data(json.utf8))
    #expect(SteamConnection.sharedJSContext(in: targets)?.id == "b")
    let others = ["ws://elsewhere.test:8080/devtools/page/b", "ws://127.0.0.1:4321/devtools/page/b", "ws://127.0.0.1:8080/other"].map {
        CDPTarget(id: "x", title: "SharedJSContext", type: "page", webSocketDebuggerUrl: $0)
    }
    #expect(SteamConnection.sharedJSContext(in: others) == nil)
    #expect(SteamConnection.sharedJSContext(in: others + targets)?.id == "b")
}

@Test func decideRules() {
    let t0 = Date(timeIntervalSince1970: 1_000)
    #expect(SteamConnection.decide(steamRunning: false, steamLaunched: nil, markerCreated: t0, portAnswered: false, now: t0) == .steamNotRunning)
    #expect(SteamConnection.decide(steamRunning: true, steamLaunched: t0, markerCreated: t0 + 5, portAnswered: false, now: t0 + 6) == .needsRestart)
    #expect(SteamConnection.decide(steamRunning: true, steamLaunched: t0 + 10, markerCreated: t0, portAnswered: true, now: t0 + 11) == .connecting)
    #expect(SteamConnection.decide(steamRunning: true, steamLaunched: t0 + 10, markerCreated: t0, portAnswered: false, now: t0 + 20) == .connecting)
    #expect(SteamConnection.decide(steamRunning: true, steamLaunched: t0 + 10, markerCreated: t0, portAnswered: false, now: t0 + 31) == .needsRestart)
    // Steam's port answering proves it's open with the switch on, even if the process check missed it.
    #expect(SteamConnection.decide(steamRunning: false, steamLaunched: nil, markerCreated: t0, portAnswered: true, now: t0) == .connecting)
    // Restarting Steam fixes neither of these, so they don't ask for it.
    #expect(SteamConnection.decide(steamRunning: true, steamLaunched: t0 + 10, markerCreated: t0, portAnswered: false, portTaken: true, now: t0 + 60) == .portTaken)
    #expect(SteamConnection.decide(steamRunning: true, steamLaunched: t0 + 10, markerCreated: nil, portAnswered: false, now: t0 + 60) == .cannotSetUp)
}

#if os(Windows)
@Test func findsARunningProgramAndWhenItStarted() throws {
    let me = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0]).lastPathComponent
    let found = SteamConnection.runningProgram(me.uppercased())
    #expect(found.running)
    let started = try #require(found.launched)
    #expect(started <= Date() && started > Date() - 3600)
    #expect(!SteamConnection.runningProgram("no-such-program-\(UUID().uuidString).exe").running)
}
#endif

@Test func windowsRunCommandHasBackslashes() {
    #expect(windowsRunCommand("C:/My Apps/SRA/a.exe") == #""C:\My Apps\SRA\a.exe""#)
}

#if os(Windows)
/// The check Windows does on a Run value at login: one it refuses is skipped without a word.
@Test func windowsAcceptsTheRunCommand() {
    func accepted(_ command: String) -> Bool {
        var program: PWSTR?, line: PWSTR?, parameters: PWSTR?
        defer { for text in [program, line, parameters] { CoTaskMemFree(text) } }
        return command.withCString(encodedAs: UTF16.self) { SHEvaluateSystemCommandTemplate($0, &program, &line, &parameters) } == 0
    }
    #expect(accepted(windowsRunCommand("C:/Windows/System32/reg.exe")))
    #expect(!accepted(#""C:/Windows/System32/reg.exe""#))
}
#endif

@Test func isPortTakenDistinguishesSteamLoginFromForeignServer() {
    let t0 = Date(timeIntervalSince1970: 1_000)
    // Sitting on Steam's login / 2FA window for >60s exposes Steam CEF targets without SharedJSContext: not portTaken.
    let login = [CDPTarget(id: "1", title: "Sign in to Steam", type: "page", webSocketDebuggerUrl: "ws://127.0.0.1:8080/devtools/page/1", url: "https://steamloopback.host/login")]
    #expect(!SteamConnection.isPortTaken(fetched: .success(login), launched: t0, now: t0 + 120))

    // Non-Steam DevTools target after 60s IS portTaken.
    let foreign = [CDPTarget(id: "2", title: "My Node App", type: "page", webSocketDebuggerUrl: "ws://127.0.0.1:8080/devtools/page/2", url: "http://127.0.0.1:8080/")]
    #expect(!SteamConnection.isPortTaken(fetched: .success(foreign), launched: t0, now: t0 + 30))
    #expect(SteamConnection.isPortTaken(fetched: .success(foreign), launched: t0, now: t0 + 120))

    // Non-200 HTTP response (SteamError.portTaken) and non-JSON (DecodingError) are immediately portTaken.
    #expect(SteamConnection.isPortTaken(fetched: .failure(SteamError.portTaken), launched: t0, now: t0 + 5))
    #expect(SteamConnection.isPortTaken(fetched: .failure(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "html"))), launched: t0, now: t0 + 5))
}

@Test func windowsCommandLineQuotesLikeCommandLineToArgvW() {
    #expect(windowsCommandLine([#"C:\Windows\System32\tasklist.exe"#, "/FI", "IMAGENAME eq steam.exe", "/NH"])
        == #"C:\Windows\System32\tasklist.exe /FI "IMAGENAME eq steam.exe" /NH"#)
    // The Run key's value is the exe path in quotes; a folder ending in a backslash keeps it; an empty argument survives.
    #expect(windowsCommandLine([#""C:\Program Files\SRA\a.exe""#, #"C:\My Games\"#, ""]) == #""\"C:\Program Files\SRA\a.exe\"" "C:\My Games\\" """#)
}

@Test func acceptsIPv6LoopbackSocket() {
    let ipv6 = CDPTarget(id: "v6", title: "SharedJSContext", type: "page", webSocketDebuggerUrl: "ws://[::1]:8080/devtools/page/v6")
    #expect(SteamConnection.sharedJSContext(in: [ipv6])?.id == "v6")
    #expect(ipv6.localSocket?.absoluteString == "ws://[::1]:8080/devtools/page/v6")
    let wrongPort = CDPTarget(id: "bad", title: "SharedJSContext", type: "page", webSocketDebuggerUrl: "ws://[::1]:9222/devtools/page/bad")
    #expect(wrongPort.localSocket == nil)
}

@Test func portAnsweredBySteamRejectsForeignDevToolsWhenSteamIsStopped() {
    let foreign = [CDPTarget(id: "1", title: "My Electron App", type: "page", webSocketDebuggerUrl: "ws://127.0.0.1:8080/devtools/page/1", url: "http://localhost:3000")]
    let steamLogin = [CDPTarget(id: "2", title: "Sign in to Steam", type: "page", webSocketDebuggerUrl: "ws://127.0.0.1:8080/devtools/page/2", url: "https://steamloopback.host/login")]
    let shared = [CDPTarget(id: "3", title: "SharedJSContext", type: "page", webSocketDebuggerUrl: "ws://127.0.0.1:8080/devtools/page/3")]
    #expect(!SteamConnection.portAnsweredBySteam(running: false, targets: foreign, portTaken: false))
    #expect(SteamConnection.portAnsweredBySteam(running: false, targets: steamLogin, portTaken: false))
    #expect(SteamConnection.portAnsweredBySteam(running: false, targets: shared, portTaken: false))
    #expect(SteamConnection.portAnsweredBySteam(running: true, targets: foreign, portTaken: false))
    #expect(!SteamConnection.portAnsweredBySteam(running: true, targets: foreign, portTaken: true))
}
