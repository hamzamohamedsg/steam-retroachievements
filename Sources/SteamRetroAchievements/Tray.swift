#if os(Windows)
import Foundation
import SteamBridge
import Synchronization
import WinSDK

/// The notification-area icon: shows the app is running, and its menu has the status and Quit.
/// Runs its own Win32 message loop on a background thread, so the main actor keeps serving Steam.
enum Tray {
    static let status = Mutex("Starting")
    static let callbackMessage = UINT(WM_APP + 1)
    static let quitCommand = 1
    static let updateCommand = 2
    static let installCommand = 3
    static let closePortCommand = 4
    static let addGamesCommand = 5
    static let settingsCommand = 6
    static let restartCommand = 7
    static let uninstallCommand = 8
    static let steam = Mutex(SteamState.steamNotRunning)
    static let update = Mutex<(version: String, page: URL)?>(nil)
    static let updating = Mutex(false)

    static func start() {
        Thread.detachNewThread { run() }
    }

    /// One copy at a time, the newest (as on Linux): a copy started by hand, an update say, asks the one already running
    /// to quit the way its Quit item does, so an old version doesn't keep answering Steam beside it. Runs before this copy's own icon.
    static func replaceRunningCopy() {
        "SteamRetroAchievementsTray".withCString(encodedAs: UTF16.self) { className in
            // A few rounds at most: a copy that can't be stopped must not keep this one from starting.
            for _ in 0..<4 {
                // Up to 0.1.14 the window was message-only; since then it's a hidden top-level one.
                guard let hwnd = FindWindowExW(HWND(bitPattern: -3), nil, className, nil) ?? FindWindowW(className, nil) else { return }
                var pid: DWORD = 0
                GetWindowThreadProcessId(hwnd, &pid)
                guard pid != GetCurrentProcessId(), let process = OpenProcess(DWORD(SYNCHRONIZE) | DWORD(PROCESS_TERMINATE), false, pid) else { return }
                PostMessageW(hwnd, UINT(WM_COMMAND), WPARAM(quitCommand), 0)
                if WaitForSingleObject(process, 5000) != 0 { TerminateProcess(process, 1) }  // 0: it exited
                CloseHandle(process)
            }
        }
    }

    private static func run() {
        let instance = GetModuleHandleW(nil)
        "SteamRetroAchievementsTray".withCString(encodedAs: UTF16.self) { className in
            var wc = WNDCLASSW()
            wc.lpfnWndProc = { hwnd, msg, wParam, lParam in Tray.handle(hwnd, msg, wParam, lParam) }
            wc.hInstance = instance
            wc.lpszClassName = className
            RegisterClassW(&wc)
            // A hidden top-level window, never shown: it receives the icon's clicks and the TaskbarCreated broadcast, which
            // a message-only window never gets. At login the taskbar is often not up yet, so the first NIM_ADD fails and that broadcast re-adds it.
            guard let hwnd = CreateWindowExW(0, className, nil, 0, 0, 0, 0, 0, nil, nil, instance, nil) else { return }

            addIcon(hwnd)

            var msg = MSG()
            while IsWindow(hwnd), GetMessageW(&msg, nil, 0, 0) {  // Swift imports BOOL as a Bool, so -1 (error) also continues
                TranslateMessage(&msg)
                DispatchMessageW(&msg)
            }
        }
    }

    private static func addIcon(_ hwnd: HWND?) {
        var nid = notifyData(hwnd)
        nid.uFlags = UINT(NIF_ICON | NIF_MESSAGE | NIF_TIP)
        nid.uCallbackMessage = callbackMessage
        nid.hIcon = LoadIconW(GetModuleHandleW(nil), UnsafePointer<WCHAR>(bitPattern: 1))  // icon resource 1, from Resources/AppIcon.rc
        withUnsafeMutableBytes(of: &nid.szTip) { tip in
            let text = Array("Steam RetroAchievements".utf16.prefix(127))
            tip.bindMemory(to: WCHAR.self).baseAddress!.update(from: text, count: text.count)
        }
        Shell_NotifyIconW(DWORD(NIM_ADD), &nid)
    }

    /// Explorer broadcasts this when it restarts (or crashes), after which every notification-area icon is gone.
    private static let taskbarCreated: UINT = "TaskbarCreated".withCString(encodedAs: UTF16.self) { RegisterWindowMessageW($0) }

    private static func notifyData(_ hwnd: HWND?) -> NOTIFYICONDATAW {
        var nid = NOTIFYICONDATAW()
        nid.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        nid.hWnd = hwnd
        nid.uID = 1
        return nid
    }

    private static func handle(_ hwnd: HWND?, _ msg: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        if msg == UINT(WM_COMMAND), [quitCommand, closePortCommand].contains(Int(wParam & 0xFFFF)) {
            var nid = notifyData(hwnd)
            Shell_NotifyIconW(DWORD(NIM_DELETE), &nid)
            let closePort = Int(wParam & 0xFFFF) == closePortCommand
            // On the main actor, where the connection's poll runs, so it can't put the marker back before the exit.
            Task { @MainActor in AppModel.shared.quitting(closePort: closePort); exit(0) }
            return 0
        }
        if msg == UINT(WM_COMMAND), Int(wParam & 0xFFFF) == updateCommand, let page = update.withLock({ $0?.page }) {
            Task { @MainActor in AppModel.open(page) }
            return 0
        }
        if msg == UINT(WM_COMMAND), Int(wParam & 0xFFFF) == installCommand {
            Task { @MainActor in _ = await AppModel.shared.installUpdate() }
            return 0
        }
        if msg == UINT(WM_COMMAND), let function = [addGamesCommand: "openAddGames", settingsCommand: "openSettings"][Int(wParam & 0xFFFF)] {
            Task { @MainActor in
                await AppModel.shared.steam.openSteam("games")
                await AppModel.shared.run("window.__sra.\(function)()")
            }
            return 0
        }
        if msg == UINT(WM_COMMAND), Int(wParam & 0xFFFF) == restartCommand {
            Task { @MainActor in await AppModel.shared.steam.restartSteam() }
            return 0
        }
        // The question disables its owner while it's open: a second click must not ask again.
        if msg == UINT(WM_COMMAND), Int(wParam & 0xFFFF) == uninstallCommand {
            guard IsWindowEnabled(hwnd), confirmUninstall(hwnd) else { return 0 }
            var nid = notifyData(hwnd)
            Shell_NotifyIconW(DWORD(NIM_DELETE), &nid)
            Task { @MainActor in await AppModel.shared.uninstallFromMenu() }
            return 0
        }
        if msg == taskbarCreated {
            addIcon(hwnd)
            return 0
        }
        guard msg == callbackMessage else { return DefWindowProcW(hwnd, msg, wParam, lParam) }
        let mouse = UINT(lParam & 0xFFFF)
        if mouse == UINT(WM_RBUTTONUP) || mouse == UINT(WM_LBUTTONUP) { showMenu(hwnd) }
        return 0
    }

    static var programFolder: String {
        let url = URL(fileURLWithPath: AppPaths.executable).deletingLastPathComponent()
        return url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? url.path
    }

    private static func confirmUninstall(_ hwnd: HWND?) -> Bool {
        message("Uninstall Steam RetroAchievements?", """
            This turns off Steam's debug switch and Open at login, and deletes your saved sign-in and cached data. Games it added stay in your library.

            Afterwards, delete the program's folder yourself and restart Steam:
            \(programFolder)
            """, owner: hwnd, style: MB_OKCANCEL | MB_ICONWARNING | MB_DEFBUTTON2) == IDOK
    }

    /// Waits until the user closes it. MB_SETFOREGROUND: the app has no window of its own to put it in front of.
    @discardableResult static func message(_ title: String, _ text: String, owner: HWND? = nil, style: Int32 = MB_OK) -> Int32 {
        text.withCString(encodedAs: UTF16.self) { text in
            title.withCString(encodedAs: UTF16.self) { MessageBoxW(owner, text, $0, UINT(style | MB_SETFOREGROUND)) }
        }
    }

    private static func showMenu(_ hwnd: HWND?) {
        let menu = CreatePopupMenu()
        status.withLock { $0 }.withCString(encodedAs: UTF16.self) { _ = AppendMenuW(menu, UINT(MF_STRING | MF_GRAYED), 0, $0) }
        _ = AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil)
        let state = steam.withLock { $0 }
        // The dialogs live in Steam's library window; these also reach them when the buttons there are missing.
        let items = state == .connected ? [("Add Games", addGamesCommand), ("Settings", settingsCommand)]
            : state == .needsRestart ? [("Restart Steam (closes running games)", restartCommand)] : []
        for (title, command) in items {
            title.withCString(encodedAs: UTF16.self) { _ = AppendMenuW(menu, UINT(MF_STRING), UINT_PTR(command), $0) }
        }
        if !items.isEmpty { _ = AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil) }
        if let version = update.withLock({ $0?.version }) {
            let busy = updating.withLock { $0 }
            let label = busy ? "Updating…" : "Update Now (\(version))"
            let flags = UINT(MF_STRING | (busy ? MF_GRAYED : 0))
            label.withCString(encodedAs: UTF16.self) { _ = AppendMenuW(menu, flags, UINT_PTR(installCommand), $0) }
            "Update available: \(version)".withCString(encodedAs: UTF16.self) { _ = AppendMenuW(menu, UINT(MF_STRING), UINT_PTR(updateCommand), $0) }
        }
        "Uninstall…".withCString(encodedAs: UTF16.self) { _ = AppendMenuW(menu, UINT(MF_STRING), UINT_PTR(uninstallCommand), $0) }
        "Quit Steam RetroAchievements".withCString(encodedAs: UTF16.self) { _ = AppendMenuW(menu, UINT(MF_STRING), UINT_PTR(quitCommand), $0) }
        "Quit and Close Steam's Debug Port".withCString(encodedAs: UTF16.self) { _ = AppendMenuW(menu, UINT(MF_STRING), UINT_PTR(closePortCommand), $0) }
        var point = POINT()
        GetCursorPos(&point)
        SetForegroundWindow(hwnd)  // otherwise the menu doesn't close when clicking elsewhere
        // The chosen item arrives as WM_COMMAND (TPM_RETURNCMD's id would be lost: Swift imports the BOOL result as a Bool).
        TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), point.x, point.y, 0, hwnd, nil)
        DestroyMenu(menu)
    }
}
#endif
