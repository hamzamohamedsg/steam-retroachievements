import Foundation
#if os(macOS)
import ServiceManagement

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
#elseif os(Windows)
import SteamBridge

/// A value under the user's Run key.
enum LoginItem {
    static let key = "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run", name = "SteamRetroAchievements"
    static let reg = "C:\\Windows\\System32\\reg.exe"

    static var isEnabled: Bool { runProcess(reg, ["query", key, "/v", name]).status == 0 }

    static func set(_ on: Bool) throws {
        let args = on ? ["add", key, "/v", name, "/t", "REG_SZ", "/d", windowsRunCommand(AppPaths.executable), "/f"] : ["delete", key, "/v", name, "/f"]
        if runProcess(reg, args).status != 0, isEnabled != on { throw CocoaError(.fileWriteUnknown) }
    }

    /// Whether the Run value starts this copy of the program, rather than one in another folder (an older version's),
    /// or nothing: up to 0.1.18 it was written with forward slashes, so those have to count as different.
    static var startsThisCopy: Bool {
        let out = runProcess(reg, ["query", key, "/v", name]).output
        let value = out.components(separatedBy: "REG_SZ").dropFirst().first ?? ""
        return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == windowsRunCommand(AppPaths.executable).lowercased()
    }
}
#else
import SteamBridge

/// A systemd user service: it starts in Steam Deck's Game Mode too, where desktop autostart entries don't run.
enum LoginItem {
    static let unit = "steam-retroachievements.service"
    static var unitFile: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/systemd/user/\(unit)") }

    static var isEnabled: Bool { runProcess("/usr/bin/env", ["systemctl", "--user", "is-enabled", "--quiet", unit]).status == 0 }

    private static func systemdQuoted(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "%", with: "%%")
    }

    static func set(_ on: Bool) throws {
        if on {
            try FileManager.default.createDirectory(at: unitFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try """
            [Unit]
            Description=Steam RetroAchievements

            [Service]
            ExecStart="\(systemdQuoted(AppPaths.executable))"
            Restart=on-failure

            [Install]
            WantedBy=default.target

            """.write(to: unitFile, atomically: true, encoding: .utf8)
            runProcess("/usr/bin/env", ["systemctl", "--user", "daemon-reload"])
            // enable without --now: this process is already the running copy.
            guard runProcess("/usr/bin/env", ["systemctl", "--user", "enable", unit]).status == 0 else { throw CocoaError(.fileWriteUnknown) }
        } else {
            runProcess("/usr/bin/env", ["systemctl", "--user", "disable", unit])
            try? FileManager.default.removeItem(at: unitFile)
            runProcess("/usr/bin/env", ["systemctl", "--user", "daemon-reload"])
        }
    }
}

/// One copy at a time, the newest: a copy started by hand (an update, or from the app menu) replaces the one the login
/// service started, so an old version never keeps answering Steam beside the new one.
enum RunningCopy {
    static var pidFile: URL { AppPaths.data.appendingPathComponent("steam-retroachievements.pid") }

    /// The other copy that's running, if any.
    private static var pid: Int32? {
        guard let pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }),
              pid != getpid(),
              // A pid can be reused: signal it only while it's still this program (comm is cut to 15 characters).
              (try? String(contentsOfFile: "/proc/\(pid)/comm", encoding: .utf8))?.hasPrefix("steam-retroach") == true else { return nil }
        return pid
    }

    /// Before uninstalling: waits until it's gone, or it would write its files back.
    static func stop() {
        guard let pid else { return }
        kill(pid, SIGTERM)
        for _ in 0..<50 where kill(pid, 0) == 0 { usleep(100_000) }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
    }

    static func takeOver() {
        stop()
        try? FileManager.default.createDirectory(at: AppPaths.data, withIntermediateDirectories: true)
        try? "\(getpid())".write(to: pidFile, atomically: true, encoding: .utf8)
    }
}

/// An app-menu entry with the icon and, on right-click, Uninstall…, pointing at wherever this copy of the program is (it's rewritten on every launch).
enum DesktopEntry {
    static var file: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/applications/steam-retroachievements.desktop") }

    private static func desktopExec(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "%", with: "%%")
    }

    static func install() {
        let icon = URL(fileURLWithPath: AppPaths.executable).deletingLastPathComponent().appendingPathComponent("icon.png").path
        let exec = desktopExec(AppPaths.executable)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? """
        [Desktop Entry]
        Type=Application
        Name=Steam RetroAchievements
        Comment=Shows your RetroAchievements in the Steam library
        Exec="\(exec)"
        Icon=\(icon)
        Terminal=false
        Categories=Game;
        Actions=uninstall;

        [Desktop Action uninstall]
        Name=Uninstall…
        Exec="\(exec)" --uninstall

        """.write(to: file, atomically: true, encoding: .utf8)
    }
}
#endif
