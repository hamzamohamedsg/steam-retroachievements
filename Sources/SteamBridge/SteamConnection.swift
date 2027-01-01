#if os(macOS)
import AppKit
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Windows)
import WinSDK
#endif

public struct CDPTarget: Decodable, Equatable, Sendable {
    public let id, title, type: String
    public let webSocketDebuggerUrl: String?
    public let url: String?

    public init(id: String, title: String, type: String, webSocketDebuggerUrl: String?, url: String? = nil) {
        self.id = id; self.title = title; self.type = type
        self.webSocketDebuggerUrl = webSocketDebuggerUrl; self.url = url
    }

    /// A different process can answer Steam's port. Never follow its debugger address off this machine.
    var localSocket: URL? {
        guard let webSocketDebuggerUrl, let url = URL(string: webSocketDebuggerUrl),
              url.scheme == "ws", url.host == "127.0.0.1" || url.host == "localhost" || url.host == "::1" || url.host == "[::1]",
              url.port == SteamConnection.listURL.port, url.user == nil, url.password == nil,
              url.path.hasPrefix("/devtools/page/") else { return nil }
        return url
    }

    /// Whether this target belongs to Steam's own CEF instance (including its login / Steam Guard window before SharedJSContext exists).
    var isSteamTarget: Bool {
        if title == "SharedJSContext" || title == "Steam" || title.lowercased().contains("sign in to steam") { return true }
        guard let url else { return false }
        return url.hasPrefix("https://steamloopback.host") || url.hasPrefix("https://login.steampowered.com")
            || url.hasPrefix("https://store.steampowered.com") || url.hasPrefix("https://steamcommunity.com")
    }
}

public enum SteamState: Equatable, Sendable {
    case steamNotRunning, needsRestart, connecting, connected
    /// Steam's folder can't be written, so Steam never learns to open its port.
    case cannotSetUp
    /// Something that isn't Steam answers on Steam's port.
    case portTaken
}

public enum SteamError: Error { case notConnected, timedOut, portTaken, evaluation(String) }

/// CDP results are plain JSON objects; they never leave the main actor.
struct JSONBox: @unchecked Sendable { let value: [String: Any] }

/// Keeps a CDP connection to Steam's SharedJSContext, injects the Steam-side script, and relays its binding calls.
@MainActor public final class SteamConnection {
    nonisolated static let bundleID = "com.valvesoftware.steam"
    nonisolated static let listURL = URL(string: "http://127.0.0.1:8080/json")!
    /// Seconds to wait for Steam to answer one DevTools command.
    nonisolated static let callTimeout = 20.0
    /// Seconds a Steam that has its UI but never reports being ready is waited for (signed out, or an update renamed the signal).
    nonisolated static let readyTimeout = 60.0
    /// Polls (3 s each) between two checks that the script is still there.
    nonisolated static let healthInterval = 5

    public private(set) var state: SteamState = .steamNotRunning {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    public var onStateChange: ((SteamState) -> Void)?
    public var onError: ((String) -> Void)?

    /// Serializes detached `marker.ensure()` calls against `stop()` so quitting/uninstalling can never race and recreate the debug marker.
    private final class MarkerGate: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false

        func setStopped(_ value: Bool) { lock.withLock { stopped = value } }

        func ensure(_ marker: DebugMarker) -> String? {
            lock.withLock {
                guard !stopped else { return nil }
                do { try marker.ensure(); return nil }
                catch { return "\(error)" }
            }
        }
    }

    let marker: DebugMarker
    private let markerGate = MarkerGate()
    let script: () -> String
    let onBinding: @Sendable (String) async -> String?
    private var socket: DevToolsSocket?
    private var nextId = 1
    private var pending: [Int: CheckedContinuation<JSONBox, Error>] = [:]
    private var poller: Task<Void, Never>?
    private var probe: Task<Void, Never>?
    private var context = 0
    private var reinject: Task<Void, Never>?
    private var healthCheck: Task<Void, Never>?
    /// When this app first saw Steam running: the launch time where the OS doesn't report one.
    private var steamSeen: Date?

    public init(marker: DebugMarker, script: @escaping () -> String, onBinding: @escaping @Sendable (String) async -> String?) {
        self.marker = marker; self.script = script; self.onBinding = onBinding
    }

    deinit {
        poller?.cancel()
        probe?.cancel()
        reinject?.cancel()
        healthCheck?.cancel()
        socket?.close()
        for (_, c) in pending { c.resume(throwing: SteamError.notConnected) }
    }

    public func start() {
        guard poller?.isCancelled != false else { return }
        markerGate.setStopped(false)
        poller = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                self?.tick()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Uninstalling from inside Steam needs the current socket just long enough to deliver its reply.
    public func stop(keepingSocketForReply: Bool = false) {
        markerGate.setStopped(true)
        poller?.cancel()
        probe?.cancel()
        reinject?.cancel()
        healthCheck?.cancel()
        if !keepingSocketForReply { disconnect() }
    }

    /// Evaluates JS in SharedJSContext and returns its value (promises awaited).
    public func evaluate(_ js: String) async throws -> Any? {
        let res = try await call("Runtime.evaluate", ["expression": js, "awaitPromise": true, "returnByValue": true])
        if let ex = res["exceptionDetails"] as? [String: Any] {
            throw SteamError.evaluation(((ex["exception"] as? [String: Any])?["description"] as? String) ?? "\(ex)")
        }
        return (res["result"] as? [String: Any])?["value"]
    }

    #if os(macOS)
    public func restartSteam() async {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else { return }
        let url = app.bundleURL
        app.terminate()
        for _ in 0..<60 where !app.isTerminated { try? await Task.sleep(for: .milliseconds(500)) }
        if let url { _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
    }

    /// Brings Steam's window forward, e.g. after opening one of our dialogs in it.
    public func activateSteam() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.activate()
    }
    #elseif os(Windows)
    /// Not run yet (written on a Mac). A second steam.exe hands `-shutdown` to the running one; restarts steam.exe directly (with steam:// fallback).
    public func restartSteam() async {
        let exeURL = DebugMarker.defaultDirectories[0].appendingPathComponent("steam.exe")
        let steam = exeURL.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? exeURL.path
        await Task.detached { _ = runProcess(steam, ["-shutdown"]) }.value
        for _ in 0..<60 where Self.steamProcess().running { try? await Task.sleep(for: .milliseconds(500)) }
        guard !Self.steamProcess().running else { return }
        if FileManager.default.fileExists(atPath: steam) {
            let started = await Task.detached { () -> Bool in
                var si = STARTUPINFOW(), pi = PROCESS_INFORMATION()
                si.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
                var commandLine = Array("\"\(steam)\"".utf16) + [0]
                let ok = commandLine.withUnsafeMutableBufferPointer {
                    CreateProcessW(nil, $0.baseAddress, nil, nil, false, 0, nil, nil, &si, &pi)
                }
                if ok { CloseHandle(pi.hProcess); CloseHandle(pi.hThread) }
                return ok
            }.value
            if started { return }
        }
        await openSteam("main")
    }

    /// Steam's window, on the page of a steam://open/ link.
    public func openSteam(_ page: String) async {
        await Task.detached { _ = runProcess("C:\\Windows\\System32\\rundll32.exe", ["url.dll,FileProtocolHandler", "steam://open/\(page)"]) }.value
    }
    #endif

    public nonisolated static func sharedJSContext(in targets: [CDPTarget]) -> CDPTarget? {
        targets.first { $0.type == "page" && $0.title == "SharedJSContext" && $0.localSocket != nil }
    }

    /// Steam reads the marker only at launch, so a Steam started before the marker (or one that never opens the port) needs a restart.
    /// A port that answers wins: the process check can miss Steam (a Flatpak's own process names, say), and must not block connecting.
    public nonisolated static func decide(steamRunning: Bool, steamLaunched: Date?, markerCreated: Date?, portAnswered: Bool, portTaken: Bool = false, now: Date) -> SteamState {
        if portAnswered { return .connecting }
        guard steamRunning else { return .steamNotRunning }
        if portTaken { return .portTaken }
        if markerCreated == nil { return .cannotSetUp }
        if let launched = steamLaunched, let created = markerCreated, launched < created { return .needsRestart }
        if let launched = steamLaunched, now.timeIntervalSince(launched) >= 20 { return .needsRestart }
        return .connecting
    }

    // MARK: - Polling

    private var ticksSinceCheck = 0
    private var lastMarkerError: String?

    private func tick() {
        guard probe == nil, poller?.isCancelled == false else { return }  // stopped: a connection that ends now must not put the marker back
        guard state != .connected else {
            ticksSinceCheck += 1
            if ticksSinceCheck >= Self.healthInterval { ticksSinceCheck = 0; checkHealth() }
            return
        }
        probe = Task {
            defer { probe = nil }
            guard !Task.isCancelled else { return }
            let marker = self.marker, gate = self.markerGate
            let (markerError, running, launched, markerCreated) = await Task.detached(priority: .utility) { () -> (String?, Bool, Date?, Date?) in
                let err = gate.ensure(marker)
                let (running, launched) = Self.steamProcess()
                return (err, running, launched, marker.createdAt)
            }.value
            guard !Task.isCancelled else { return }
            if let markerError, markerError != lastMarkerError {
                lastMarkerError = markerError
                onError?("Couldn't write Steam's debug switch: \(markerError)")
            }
            steamSeen = running ? steamSeen ?? Date() : nil
            let fetched = await Self.fetchTargets()
            guard !Task.isCancelled else { return }
            let targets = try? fetched.get()
            // Not Steam's list of pages, or for a minute one with no Steam target at all: another program has the port.
            // Sitting on Steam's login / 2FA window still exposes Steam targets (steamloopback.host / Sign in to Steam), so don't flag that as portTaken.
            let taken = Self.isPortTaken(fetched: fetched, launched: launched ?? steamSeen, now: Date())
            if running, case .failure(let error) = fetched, "\(error)" != lastPortError {
                lastPortError = "\(error)"
                onError?("Steam's port check failed: \(error)")
            }
            let answered = Self.portAnsweredBySteam(running: running, targets: targets, portTaken: taken)
            let next = Self.decide(steamRunning: running, steamLaunched: launched ?? steamSeen, markerCreated: markerCreated,
                                   portAnswered: answered, portTaken: taken, now: Date())
            state = next
            if next == .connecting, let target = targets.flatMap(Self.sharedJSContext(in:)),
               let ws = target.localSocket {
                await connect(ws)
            }
        }
    }

    /// When Steam isn't detected as running (e.g. a sandboxed Flatpak), only trust port 8080 if it actually exposes a Steam target,
    /// so an unrelated Chromium/Electron DevTools server doesn't leave the app stuck in `.connecting` while Steam is closed.
    public nonisolated static func portAnsweredBySteam(running: Bool, targets: [CDPTarget]?, portTaken: Bool) -> Bool {
        guard let targets, !portTaken else { return false }
        if running { return true }
        return sharedJSContext(in: targets) != nil || targets.contains(where: \.isSteamTarget)
    }

    /// Whether port 8080 is answered by something other than Steam.
    public nonisolated static func isPortTaken(fetched: Result<[CDPTarget], Error>, launched: Date?, now: Date) -> Bool {
        switch fetched {
        case .failure(let error):
            if error is DecodingError { return true }
            if case SteamError.portTaken = error { return true }
            return false
        case .success(let targets):
            guard !targets.isEmpty else { return false }
            if sharedJSContext(in: targets) != nil || targets.contains(where: \.isSteamTarget) { return false }
            return launched.map { now.timeIntervalSince($0) > 60 } ?? false
        }
    }

    /// Whether Steam is running, and when it started if the OS says.
    nonisolated static func steamProcess() -> (running: Bool, launched: Date?) {
        #if os(macOS)
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        return (app != nil, app?.launchDate)
        #elseif os(Windows)
        return runningProgram("steam.exe")
        #else
        let pids = (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
        let running = pids.contains { pid in
            guard pid.allSatisfy(\.isNumber),
                  let comm = try? String(contentsOfFile: "/proc/\(pid)/comm", encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            return comm == "steam" || comm == "steamwebhelper"
        }
        return (running, nil)
        #endif
    }

    #if os(Windows)
    /// Whether a program with this file name is running, and when it started. In-process: starting tasklist.exe every 3 s
    /// while Steam is closed cost more CPU than anything else the app did then.
    nonisolated static func runningProgram(_ exe: String) -> (running: Bool, launched: Date?) {
        let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0)
        guard let snapshot, snapshot != INVALID_HANDLE_VALUE else { return (false, nil) }
        defer { CloseHandle(snapshot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        var more = Process32FirstW(snapshot, &entry)
        while more {
            let name = withUnsafeBytes(of: entry.szExeFile) { String(decoding: $0.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self) }
            if name.lowercased() == exe.lowercased() { return (true, processStart(entry.th32ProcessID)) }
            more = Process32NextW(snapshot, &entry)
        }
        return (false, nil)
    }

    nonisolated static func processStart(_ pid: DWORD) -> Date? {
        guard let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, pid) else { return nil }
        defer { CloseHandle(process) }
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(process, &created, &exited, &kernel, &user) else { return nil }
        // FILETIME counts 100 ns steps since 1601.
        let ticks = UInt64(created.dwHighDateTime) << 32 | UInt64(created.dwLowDateTime)
        return Date(timeIntervalSince1970: Double(ticks) / 10_000_000 - 11_644_473_600)
    }
    #endif

    /// A session of its own: on Windows a request's `timeoutInterval` isn't honoured for a refused connection (it took 60 s to fail),
    /// so the timeouts are set on the session too, which keeps the "is Steam's port open" check quick.
    private nonisolated static let probeSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 2
        return URLSession(configuration: config)
    }()

    nonisolated static func fetchTargets() async -> Result<[CDPTarget], Error> {
        var req = URLRequest(url: listURL, timeoutInterval: 2)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await probeSession.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .failure(SteamError.portTaken)
            }
            return .success(try JSONDecoder().decode([CDPTarget].self, from: data))
        } catch {
            return .failure(error)
        }
    }

    /// The last reason the port check failed, so a steady "connection refused" is reported once, not every few seconds.
    private var lastPortError: String?

    private func connect(_ url: URL) async {
        do {
            let ws = try await DevToolsSocket.open(url, maximumMessageSize: 64 * 1024 * 1024)
            guard !Task.isCancelled else { ws.close(); return }
            socket = ws
            receiveLoop(ws)
            _ = try await call("Runtime.enable", [:])
            _ = try await call("Runtime.addBinding", ["name": "__sra_send"])
            try await inject()
            guard !Task.isCancelled, socket === ws else { return }
            state = .connected
        } catch {
            guard !Task.isCancelled else { return }
            onError?("inject failed: \(error)")
            disconnect()
        }
    }

    /// Steam's bundle once its UI is up ("webpack" or "vite"), "starting" while its stores exist but aren't filled, else null.
    /// Steam creates its globals well before it has started, seconds on a slow machine. A script that comes in between finds half of
    /// them missing, and listing webpack's modules then runs them before Steam does, which can keep Steam from starting at all.
    nonisolated static let readiness = """
        (() => {
          if (!window.appStore && !window.webpackChunksteamui) return null;
          const started = window.App && (App.BFinishedInitBeforeLogin?.() ?? App.BFinishedInitStageOne?.() ?? true);
          return started && window.appStore?.m_bIsInitialized && window.SteamUIStore && window.g_PopupManager && window.collectionStore
            ? (window.webpackChunksteamui ? "webpack" : "vite") : "starting";
        })()
        """

    /// Waits for Steam's UI. While Steam loads or reloads, evaluating fails or finds nothing: neither is an error yet.
    private func waitUntilReady() async throws -> String {
        var waited = 0.0, empty = 0.0
        while true {
            var answer: String?
            do { answer = try await evaluate(Self.readiness) as? String } catch SteamError.evaluation {}
            if let bundle = answer, bundle != "starting" { return bundle }
            if answer != nil, waited >= Self.readyTimeout {
                onError?("Steam's UI hasn't reported being ready for \(Int(waited)) s: starting anyway")
                return try await evaluate("window.webpackChunksteamui ? 'webpack' : 'vite'") as? String ?? "vite"
            }
            // Nothing of Steam's at all for this long: connect afresh, the page may have been replaced.
            if empty >= Self.readyTimeout { throw SteamError.timedOut }
            try await Task.sleep(for: .milliseconds(500))
            waited = answer == nil ? 0 : waited + 0.5
            empty = answer == nil ? empty + 0.5 : 0
        }
    }

    private func inject() async throws {
        if try await waitUntilReady() == "vite" { await exposeModules() }
        try Task.checkCancellation()  // exposeModules reports its failures and returns: a newer inject may have taken over
        _ = try await evaluate(script())
        guard try await isInjected() else { throw SteamError.evaluation("the script didn't start") }
    }

    private func isInjected() async throws -> Bool {
        try await evaluate("typeof window.__sra?.receive === 'function'") as? Bool == true
    }

    /// "Connected" has to mean the script is there: Steam can drop it without closing the connection or announcing a reload.
    func checkHealth() {
        guard reinject == nil, healthCheck == nil else { return }
        healthCheck = Task {
            do {
                let there = try await isInjected()
                guard !Task.isCancelled else { return }  // disconnected meanwhile; what's connected now is somebody else's
                healthCheck = nil
                if !there, reinject == nil, state == .connected {
                    onError?("The script was gone from Steam: putting it back")
                    injectAgain()
                }
            } catch {
                guard !Task.isCancelled else { return }
                onError?("Steam stopped answering: \(error)")
                disconnect()
            }
        }
    }

    private func injectAgain() {
        reinject?.cancel()
        reinject = Task {
            do { try await inject() } catch {
                // A newer reload or a lost connection already took over.
                guard !Task.isCancelled else { return }
                onError?("re-inject failed: \(error)")
                disconnect()
            }
            if !Task.isCancelled { reinject = nil }
        }
    }

    private func disconnect() {
        context += 1
        reinject?.cancel()
        reinject = nil
        healthCheck?.cancel()
        healthCheck = nil
        socket?.close()
        socket = nil
        for (_, c) in pending { c.resume(throwing: SteamError.notConnected) }
        pending = [:]
        state = .steamNotRunning
        tick()
    }

    func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        try Task.checkCancellation()  // an inject that was replaced must not write to the connection after it
        guard let socket else { throw SteamError.notConnected }
        let id = nextId
        nextId += 1
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        // Cancel the timeout as soon as the reply arrives. A scan can make hundreds of calls in a few seconds.
        let timeout = Task { @MainActor [weak self] in
            try await Task.sleep(for: .seconds(Self.callTimeout))
            self?.pending.removeValue(forKey: id)?.resume(throwing: SteamError.timedOut)
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<JSONBox, Error>) in
                pending[id] = c
                socket.send(String(decoding: data, as: UTF8.self)) { [weak self] error in
                    guard let error else { return }
                    Task { @MainActor in self?.pending.removeValue(forKey: id)?.resume(throwing: error) }
                }
            }.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.pending.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    private func receiveLoop(_ ws: DevToolsSocket) {
        Task { [weak self] in
            for await text in ws.messages {
                guard let self, self.socket === ws else { return }
                self.handle(text)
            }
            // The connection ended: Steam quit or closed it.
            guard let self, self.socket === ws else { return }
            self.disconnect()
        }
    }

    private func handle(_ text: String) {
        guard let msg = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
        if let id = msg["id"] as? Int, let c = pending.removeValue(forKey: id) {
            if let err = msg["error"] as? [String: Any] {
                c.resume(throwing: SteamError.evaluation(err["message"] as? String ?? "CDP error"))
            } else {
                c.resume(returning: JSONBox(value: msg["result"] as? [String: Any] ?? [:]))
            }
        } else if msg["method"] as? String == "Runtime.bindingCalled",
                  let params = msg["params"] as? [String: Any], params["name"] as? String == "__sra_send",
                  let payload = params["payload"] as? String {
            guard poller?.isCancelled == false else { return }
            let source = context
            Task {
                guard source == context, poller?.isCancelled == false else { return }
                if let reply = await onBinding(payload), source == context { _ = try? await evaluate(reply) }
            }
        } else if msg["method"] as? String == "Runtime.executionContextsCleared" {
            // SharedJSContext reloaded (e.g. Steam's web helper restarted): re-inject once its UI is back,
            // or reconnect from scratch so the next tick retries. Before the first inject, `connect` is still waiting for the UI itself.
            context += 1
            if state == .connected, poller?.isCancelled == false { injectAgain() }
        }
    }
}
