import Foundation

enum AppPaths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    #if os(macOS)
    static let data = home.appendingPathComponent("Library/Application Support/steam-retroachievements")
    static let log = home.appendingPathComponent("Library/Logs/steam-retroachievements.log")
    // A command-line development build reports its build directory as the bundle.
    static let app: URL? = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL : nil
    #else
    #if os(Windows)
    static let data = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LOCALAPPDATA"].flatMap { $0.isEmpty ? nil : $0 } ?? home.appendingPathComponent("AppData/Local").path)
        .appendingPathComponent("steam-retroachievements")
    #else
    static let data = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home.appendingPathComponent(".local/share").path)
        .appendingPathComponent("steam-retroachievements")
    #endif
    static let log = data.appendingPathComponent("steam-retroachievements.log")
    static let app: URL? = nil
    #endif

    static var executable: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    /// The Steam-side script: in the app bundle on macOS, next to the program elsewhere.
    static func injectScript() -> String {
        let url = Bundle.main.url(forResource: "inject", withExtension: "js")
            ?? URL(fileURLWithPath: executable).deletingLastPathComponent().appendingPathComponent("inject.js")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

enum Log {
    static func info(_ s: String) { write("INFO", s) }
    static func error(_ s: String) { write("ERROR", s) }

    private static let queue = DispatchQueue(label: "steam-retroachievements.log")
    /// Cap log size at 2 MiB; rotate to `.old` so long-running sessions never grow unbounded on disk.
    private static let maxBytes: UInt64 = 2 << 20
    nonisolated(unsafe) private static let formatter = ISO8601DateFormatter()
    nonisolated(unsafe) private static var disabled = false

    /// Stops further log writes and waits for any queued writes to finish (used before uninstall removes the data/log files).
    static func disableAndDrain() {
        queue.sync { disabled = true }
    }

    private static func write(_ level: String, _ msg: String) {
        let now = Date()
        queue.async {
            guard !disabled else { return }
            let line = "\(formatter.string(from: now)) \(level) \(msg)\n"
            #if !os(macOS)
            print(line, terminator: "")  // no menu bar here: the terminal is where people look
            #endif
            let url = AppPaths.log
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = (attrs[.size] as? NSNumber)?.uint64Value, size >= maxBytes {
                let backup = url.appendingPathExtension("old")
                try? fm.removeItem(at: backup)
                try? fm.moveItem(at: url, to: backup)
            }
            if !fm.fileExists(atPath: url.path) {
                try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                _ = fm.createFile(atPath: url.path, contents: nil)
            }
            guard let h = try? FileHandle(forWritingTo: url) else { return }
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(line.utf8))
        }
    }
}
