#if os(macOS)
import AppKit
#endif
import Foundation
import Observation
import RACore
import SteamBridge
#if os(Windows)
import WinSDK
#endif

/// Everything the app does on every platform. Settings and Add Games are dialogs inside Steam (steam/inject.js).
@MainActor @Observable final class AppModel {
    static let shared: AppModel = AppModel()

    var credentials: RACredentials? = CredentialStore.load()
    var steamState: SteamState = .steamNotRunning
    /// A newer release on GitHub, if there is one.
    var update: (version: String, page: URL)?
    var updating = false
    @ObservationIgnored private var signInAttempt: Foundation.UUID?
    @ObservationIgnored private var welcomed = false
    /// Prevents `quitting()` from deleting Steam's debug marker when a newly installed update stops this older copy.
    private nonisolated static let updateHandoverLock = NSLock()
    nonisolated(unsafe) private static var handingOverToUpdate = false

    @ObservationIgnored let marker: DebugMarker
    @ObservationIgnored let steam: SteamConnection
    @ObservationIgnored var services: Services?
    @ObservationIgnored let router: BridgeRouter

    init() {
        let marker = DebugMarker()
        self.marker = marker
        steam = SteamConnection(
            marker: marker,
            script: { AppPaths.injectScript() },
            onBinding: { payload in await AppModel.shared.router.respond(to: payload) })
        router = BridgeRouter(handler: BridgeHandler(
            services: { await AppModel.shared.services },
            actions: BridgeActions(
                openURL: { url in AppModel.open(url) },
                log: { level, message in level == "error" ? Log.error("steam: \(message)") : Log.info("steam: \(message)") },
                account: { await MainActor.run { (AppModel.shared.credentials?.username, LoginItem.isEnabled) } },
                signIn: { username, apiKey in await AppModel.shared.signIn(username: username, apiKey: apiKey) },
                signOut: { try await AppModel.shared.signOut() },
                setOpenAtLogin: { on in await AppModel.shared.setOpenAtLogin(on) },
                keepDebugPort: { await MainActor.run { AppModel.keepDebugPort } },
                setKeepDebugPort: { on in await AppModel.setKeepDebugPort(on) },
                uninstall: { await AppModel.shared.uninstall() },
                updateVersion: { await MainActor.run { AppModel.shared.update?.version } },
                installUpdate: { await AppModel.shared.installUpdate() },
                openLog: { AppModel.open(AppPaths.log) },
                credentials: { await MainActor.run { AppModel.shared.credentials } },
                steamState: { await MainActor.run { "\(AppModel.shared.steamState)" } },
                chooseFolder: { await AppModel.chooseFolder() },
                chooseFile: { await AppModel.chooseFile() }),
            push: { js in await AppModel.shared.run(js) },
            folderFile: AppPaths.data.appendingPathComponent("rom-folder.txt"), logFile: AppPaths.log))
        services = credentials.map { Services(credentials: $0, dataDirectory: AppPaths.data) }
    }

    /// Evaluates JS in Steam and drops the result (pushes from the bridge).
    func run(_ js: String) async { _ = try? await steam.evaluate(js) }

    var statusText: String {
        switch steamState {
        case .connected: return credentials == nil ? "Connected to Steam. Sign in from Steam's library" : "Connected to Steam"
        case .connecting, .steamNotRunning: return "Waiting for Steam to open"
        case .needsRestart: return "Restart Steam to finish setup"
        case .portTaken: return "Another program is using port 8080, which Steam needs. Close it and restart Steam"
        case .cannotSetUp: return "Can't write to Steam's folder. The log has the details"
        }
    }

    func launch() {
        #if os(Linux)
        quitOnSignals()
        RunningCopy.takeOver()
        DesktopEntry.install()
        // The login service starts this copy from now on, so an update unpacked somewhere else takes over at the next login too.
        if LoginItem.isEnabled, (try? String(contentsOf: LoginItem.unitFile, encoding: .utf8))?.contains(LoginItem.systemdQuoted(AppPaths.executable)) != true {
            _ = setOpenAtLogin(true)
        }
        let freshMarker = !marker.exists()
        #elseif os(Windows)
        // The Run value starts the copy that set it: point it at this one, so an update unzipped somewhere else is the one that starts at login.
        if !CommandLine.arguments.contains("--no-login-change"), LoginItem.isEnabled, !LoginItem.startsThisCopy { _ = setOpenAtLogin(true) }
        #endif
        #if !os(macOS)  // macOS clears up after itself; listing a Mac app's folder at every start could raise a privacy prompt
        Updater.removeLeftovers(in: URL(fileURLWithPath: AppPaths.executable).deletingLastPathComponent())
        #endif
        steam.onStateChange = { [weak self] state in
            guard let self else { return }
            steamState = state
            Log.info(statusText)
            #if os(Windows)
            updateTray()
            #elseif os(Linux)
            // Only on first setup: a Steam that is slow to open its port at login isn't worth a notice.
            if state == .portTaken || state == .cannotSetUp {
                AppModel.notify("Steam RetroAchievements can't connect to Steam", statusText)
            }
            if state == .needsRestart, freshMarker {
                AppModel.notify("Restart Steam to finish setup", "Steam reads the setting Steam RetroAchievements needs only when it starts. On a Steam Deck, going back to Game Mode restarts it.")
            }
            #endif
            // First run: put the sign-in dialog in front of the user once per launch (not for a library that only has local games).
            if state == .connected, credentials == nil, !welcomed {
                welcomed = true
                Task { await self.run("window.__sra.welcome()") }
            }
        }
        steam.onError = { Log.error("steam: \($0)") }
        // The handler only hears about changes: show the starting state too, or a Steam that isn't open leaves the tray at "Starting".
        steam.onStateChange?(steam.state)
        steam.start()  // also while signed out: the Steam panel then shows the sign-in prompt
        Log.info("launched")
        Task {
            // Keep checking periodically even after finding an update so long-running instances notice newer releases too.
            while !Task.isCancelled {
                if let found = await UpdateChecker.newerRelease(), found.version != update?.version {
                    update = found
                    Log.info("update available: \(found.version) \(found.page)")
                    #if os(Windows)
                    Tray.update.withLock { $0 = found }
                    #elseif os(Linux)
                    AppModel.notify("Steam RetroAchievements \(found.version) is out", found.page.absoluteString)
                    #endif
                }
                try? await Task.sleep(for: .seconds(3 * 3600))
            }
        }
    }

    #if os(Windows)
    private func updateTray() {
        Tray.status.withLock { $0 = statusText }
        Tray.steam.withLock { $0 = steamState }
    }
    #endif

    /// nil on success, otherwise the error text for the Settings dialog.
    func signIn(username: String, apiKey: String) async -> String? {
        let c = RACredentials(username: username.trimmingCharacters(in: .whitespacesAndNewlines), apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !c.username.isEmpty, !c.apiKey.isEmpty else { return "Enter your username and Web API key." }
        let attempt = Foundation.UUID()
        signInAttempt = attempt
        do { try await RAClient(credentials: c).checkCredentials() } catch RAError.badCredentials {
            return "Couldn't sign in. Check your username and Web API key."
        } catch {
            return "Couldn't reach RetroAchievements. Try again in a moment."
        }
        guard signInAttempt == attempt else { return "Sign-in cancelled." }
        do { try CredentialStore.save(c) } catch {
            Log.error("saving the sign-in: \(error)")
            return "Couldn't save your sign-in on this computer. The log has the details."
        }
        credentials = c
        services = Services(credentials: c, dataDirectory: AppPaths.data)
        // Enable Open at login on first sign-in only; respect an explicit user preference afterwards.
        if !FileManager.default.fileExists(atPath: Self.loginPreferenceFile.path) {
            _ = setOpenAtLogin(true)
        }
        try? marker.ensure()
        #if os(Windows)
        updateTray()  // no longer "Sign in…"
        #endif
        return nil
    }

    func signOut() throws {
        signInAttempt = nil
        try CredentialStore.delete()
        credentials = nil
        services = nil
        #if os(Windows)
        updateTray()
        #endif
    }

    private static let loginPreferenceFile = AppPaths.data.appendingPathComponent("open-at-login-chosen")

    func setOpenAtLogin(_ on: Bool) -> Bool {
        do {
            try LoginItem.set(on)
            try? FileManager.default.createDirectory(at: AppPaths.data, withIntermediateDirectories: true)
            try? Data().write(to: Self.loginPreferenceFile)
        } catch {
            Log.error("login item: \(error)")
        }
        return LoginItem.isEnabled
    }

    /// Present when the user turned off "Keep Steam's debug port on after quitting" (issue #14); absent, the default, keeps it on.
    static let closePortFile = AppPaths.data.appendingPathComponent("close-debug-port-on-quit")
    static var keepDebugPort: Bool { !FileManager.default.fileExists(atPath: closePortFile.path) }

    static func setKeepDebugPort(_ on: Bool) -> Bool {
        if on {
            try? FileManager.default.removeItem(at: closePortFile)
        } else {
            try? FileManager.default.createDirectory(at: AppPaths.data, withIntermediateDirectories: true)
            try? Data().write(to: closePortFile)
        }
        return keepDebugPort
    }

    /// Every way the app quits by choice runs this last. Steam keeps the port open until it restarts; it just won't open it again.
    /// On the main actor, so the connection's poll can't put the marker back before the process ends.
    func quitting(closePort: Bool = false) {
        steam.stop()
        if !closePort, Self.updateHandoverLock.withLock({ Self.handingOverToUpdate }) { return }
        guard closePort || !Self.keepDebugPort else { return }
        do { try marker.remove(); Log.info("removed Steam's debug switch") } catch { Log.error("debug switch: \(error)") }
    }

    #if os(Linux)
    /// systemd stops the login service, and a session ends, with SIGTERM; Ctrl-C in a terminal is SIGINT.
    @ObservationIgnored private var signalSources: [any DispatchSourceSignal] = []

    func quitOnSignals() {
        signalSources = [SIGTERM, SIGINT].map { sig in
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { AppModel.shared.quitting() }; exit(0) }
            source.resume()
            return source
        }
    }
    #endif

    /// The Settings dialog asked first. Quits once the bridge reply has had time to reach Steam.
    func uninstall() {
        removeEverything(keepingSocketForReply: true)
        Task {
            try? await Task.sleep(for: .seconds(1))
            exit(0)
        }
    }

    /// Returns what couldn't be removed, for the menu's Uninstall… to show.
    @discardableResult private func removeEverything(keepingSocketForReply: Bool = false) -> [String] {
        var left: [String] = []
        signInAttempt = nil
        steam.stop(keepingSocketForReply: keepingSocketForReply)
        do { try marker.remove() } catch {  // first: the log goes next
            Log.error("debug switch: \(error)")
            left.append("Steam's debug switch, the file .cef-enable-remote-debugging in Steam's folder")
        }
        // Drain and silence the async log writer before deleting data/log files so pending writes don't recreate them.
        Log.disableAndDrain()
        try? Uninstaller.run(UninstallPaths(dataDir: AppPaths.data, log: AppPaths.log, app: AppPaths.app),
                             deleteCredentials: {
                                 do { try CredentialStore.delete() } catch { left.append("Saved sign-in") }
                             }, disableLogin: { try? LoginItem.set(false) })
        // Looked up rather than caught: macOS also throws for a login item that was never on.
        if LoginItem.isEnabled { left.append("Open at login") }
        #if os(Linux)
        try? FileManager.default.removeItem(at: DesktopEntry.file)
        let files = [AppPaths.data, DesktopEntry.file]
        #else
        let files = [AppPaths.data, AppPaths.log, AppPaths.app].compactMap { $0 }
        #endif
        left += files.map(\.path).filter(FileManager.default.fileExists)
        return left
    }

    #if os(Linux)
    /// `--uninstall`: typed in a terminal, which then asks and answers there, or Uninstall… on the app-menu entry, which uses dialogs.
    func uninstallCommand() -> Never {
        let terminal = isatty(STDIN_FILENO) == 1
        let folder = URL(fileURLWithPath: AppPaths.executable).deletingLastPathComponent().path
        let title = "Uninstall Steam RetroAchievements?"
        let question = "This turns off Steam's debug switch and Open at login, and deletes your saved sign-in and cached data. Games it added stay in your library."
        if terminal {
            print("\(title)\n\(question)\nType y to uninstall, anything else to cancel:")
            guard ["y", "yes"].contains(readLine()?.trimmingCharacters(in: .whitespaces).lowercased() ?? "") else { print("Cancelled."); exit(1) }
        } else {
            let answer = Self.dialog(kdialog: ["--title", title, "--warningcontinuecancel", question, "--continue-label", "Uninstall"],
                                     zenity: ["--question", "--no-markup", "--default-cancel", "--title", title, "--text", question, "--ok-label", "Uninstall"])
            if answer.status == 127 { Self.notify("Uninstall from a terminal", "This needs kdialog or zenity to ask first. In a terminal, run: \"\(AppPaths.executable)\" --uninstall") }
            guard answer.status == 0 else { exit(1) }
        }
        RunningCopy.stop()
        let left = removeEverything()
        let result = (left.isEmpty ? "Steam RetroAchievements was removed." : "Some things couldn't be removed. Delete these yourself:\n- \(left.joined(separator: "\n- "))")
            + "\n\nTo finish, delete the program's folder and restart Steam if it's open:\n\(folder)"
        if terminal { print(result) } else {
            _ = Self.dialog(kdialog: ["--title", "Steam RetroAchievements", "--msgbox", result],
                            zenity: ["--info", "--no-markup", "--title", "Steam RetroAchievements", "--text", result])
        }
        exit(left.isEmpty ? 0 : 1)
    }

    /// KDE (Steam Deck desktop) has kdialog; 127 means env didn't find it.
    nonisolated private static func dialog(kdialog: [String], zenity: [String]) -> (status: Int32, output: String) {
        let out = runProcess("/usr/bin/env", ["kdialog"] + kdialog)
        return out.status == 127 || out.status == -1 ? runProcess("/usr/bin/env", ["zenity"] + zenity) : out
    }
    #else
    /// Uninstall… in the menu bar or tray, which asked first. It works without Steam, where the Settings dialog can't be reached.
    func uninstallFromMenu() async {
        await run("window.__sra?.uninstall()")  // Steam's dialog does this itself; without a connection it fails at once
        let left = removeEverything()
        let list = "Delete these yourself:\n- \(left.joined(separator: "\n- "))"
        #if os(macOS)
        if !left.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Some things couldn't be removed"
            alert.informativeText = list
            NSApp.activate()
            alert.runModal()
        }
        #else
        // The message holds the main actor until the exit, so nothing of the app's can write a file back.
        Tray.message(left.isEmpty ? "Steam RetroAchievements was removed" : "Some things couldn't be removed",
                     (left.isEmpty ? "" : list + "\n\n")
                        + "To finish, delete the program's folder and restart Steam if it's open:\n\(Tray.programFolder)")
        #endif
        exit(0)
    }
    #endif

    /// Update Now, from the menu, the tray or the Steam dialog. nil when the new copy is starting, otherwise the error to show.
    /// Whatever goes wrong, the old copy keeps running and the release page opens.
    func installUpdate() async -> String? {
        guard let update, !updating else { return "An update is already running." }
        updating = true
        #if os(Windows)
        Tray.updating.withLock { $0 = true }
        #endif
        defer {
            updating = false
            #if os(Windows)
            Tray.updating.withLock { $0 = false }
            #endif
        }
        // Read now: once the running program is renamed aside, its reported path can be the aside name.
        let executable = AppPaths.executable
        do {
            guard let layout = Updater.layout(executable: executable, app: AppPaths.app) else { throw UpdateFailure.notWritable }
            try await Updater.install(layout: layout, check: AppModel.runs, relaunch: {
                Self.updateHandoverLock.withLock { Self.handingOverToUpdate = true }
                let ok = AppModel.relaunch(layout, executable: executable)
                if !ok { Self.updateHandoverLock.withLock { Self.handingOverToUpdate = false } }
                return ok
            })
            Log.info("updated to \(update.version)")
            #if os(macOS)
            // Linux's and Windows's new copies stop this one when they start; macOS has no such handover.
            Task {
                try? await Task.sleep(for: .seconds(1))
                exit(0)
            }
            #endif
            return nil
        } catch {
            Log.error("update: \(error)")
            AppModel.open(update.page)
            return "The update couldn't be installed here, so its release page has opened instead."
        }
    }

    /// Tries the staged copy before anything is replaced. A release that ignored --version would hang here with the old copy still running.
    nonisolated static func runs(_ program: URL) -> Bool {
        #if os(macOS)
        let app = program.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]).status == 0 else { return false }
        #endif
        return runProcess(program.path, ["--version"]).status == 0
    }

    /// Starts the new copy, which is in place by now. False puts the old copy back.
    nonisolated static func relaunch(_ layout: UpdateLayout, executable: String) -> Bool {
        #if os(macOS)
        return runProcess("/usr/bin/open", ["-n", layout.folder.appendingPathComponent(layout.program.components(separatedBy: "/")[0]).path]).status == 0
        #else
        #if os(Linux)
        // Under the login service, restart it so the new copy stays under the service. --no-block: the restart stops this process.
        if (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8))?.contains("/\(LoginItem.unit)") == true {
            return runProcess("/usr/bin/env", ["systemctl", "--user", "--no-block", "restart", LoginItem.unit]).status == 0
        }
        #endif
        #if os(Windows)
        // Not Process: it hands the child every inheritable handle open here, and this child runs for good, holding them.
        var si = STARTUPINFOW(), pi = PROCESS_INFORMATION()
        si.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var commandLine = Array("\"\(executable)\"".utf16) + [0]
        let started = commandLine.withUnsafeMutableBufferPointer {
            CreateProcessW(nil, $0.baseAddress, nil, nil, false, 0, nil, nil, &si, &pi)
        }
        if started { CloseHandle(pi.hProcess); CloseHandle(pi.hThread) }
        return started
        #else
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        return (try? process.run()) != nil
        #endif
        #endif
    }

    nonisolated static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #elseif os(Windows)
        DispatchQueue.global(qos: .userInitiated).async {
            runProcess("C:\\Windows\\System32\\rundll32.exe", ["url.dll,FileProtocolHandler", url.absoluteString])
        }
        #else
        // Off the caller's actor: xdg-open can stay attached until the launched viewer/browser exits.
        DispatchQueue.global(qos: .userInitiated).async {
            runProcess("/usr/bin/env", ["xdg-open", url.absoluteString])
        }
        #endif
    }

    nonisolated static func chooseFolder() async -> String? { await choosePath(directory: true) }
    nonisolated static func chooseFile() async -> String? { await choosePath(directory: false) }

    /// The system's folder or file dialog; nil when cancelled. The Linux and Windows pickers haven't been run (written on a Mac).
    nonisolated private static func choosePath(directory: Bool) async -> String? {
        #if os(macOS)
        // Asking from here also gets the app permission for Desktop, Documents and external drives.
        return await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSOpenPanel()
            panel.canChooseDirectories = directory
            panel.canChooseFiles = !directory
            return panel.runModal() == .OK ? panel.url?.path : nil
        }
        #else
        return await Task.detached {
            #if os(Windows)
            // TopMost owner form keeps the picker in front of maximized Steam instead of spawning behind it.
            let owner = "$f = New-Object System.Windows.Forms.Form -Property @{TopMost=$true; ShowInTaskbar=$false; WindowState='Minimized'}; $f.Show(); $f.Activate(); "
            let script = directory
                ? "Add-Type -AssemblyName System.Windows.Forms; \(owner)$d = New-Object System.Windows.Forms.FolderBrowserDialog; try { if ($d.ShowDialog($f) -eq 'OK') { $d.SelectedPath } } finally { $f.Dispose() }"
                : "Add-Type -AssemblyName System.Windows.Forms; \(owner)$d = New-Object System.Windows.Forms.OpenFileDialog; try { if ($d.ShowDialog($f) -eq 'OK') { $d.FileName } } finally { $f.Dispose() }"
            // PowerShell pipes text in the system's old code page otherwise, which garbles names like Pokémon.
            let utf8 = "[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false; "
            let out = runProcess("C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe", ["-NoProfile", "-STA", "-Command", utf8 + script])
            #else
            // A cancel exits 1 with no output.
            let out = dialog(kdialog: [directory ? "--getexistingdirectory" : "--getopenfilename", NSHomeDirectory()],
                             zenity: directory ? ["--file-selection", "--directory"] : ["--file-selection"])
            #endif
            let path = out.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return out.status == 0 && !path.isEmpty ? path : nil
        }.value
        #endif
    }

    #if os(Linux)
    /// A desktop notification (Linux has no menu or tray): notify-send, or where that isn't installed the notification
    /// service over D-Bus with busctl, which comes with systemd (SteamOS, Bazzite). Nothing shows if neither works.
    static func notify(_ title: String, _ body: String) {
        guard runProcess("/usr/bin/env", ["notify-send", title, body]).status != 0 else { return }
        runProcess("/usr/bin/env", ["busctl", "--user", "call", "org.freedesktop.Notifications", "/org/freedesktop/Notifications",
                                    "org.freedesktop.Notifications", "Notify", "susssasa{sv}i", "Steam RetroAchievements", "0", "", title, body, "0", "0", "-1"])
    }
    #endif
}
