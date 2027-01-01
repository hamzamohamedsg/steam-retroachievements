import Foundation
import SteamBridge

/// Steam's own list of non-Steam games, a file per Steam account. Steam's interface doesn't tell where a game's icon is, or that it's gone.
public enum SteamShortcuts {
    public static var files: [URL] {
        #if os(macOS)
        let folders = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Steam")]
        #else
        let folders = DebugMarker.defaultDirectories
        #endif
        return folders.map { $0.appendingPathComponent("userdata") }.flatMap { users in
            ((try? FileManager.default.contentsOfDirectory(atPath: users.path)) ?? []).map { users.appendingPathComponent("\($0)/config/shortcuts.vdf") }
        }
    }

    /// Those of `appids` without an icon, or with one whose file is gone. A game that's in none of the files isn't one: nothing is known about it.
    static func missingIcons(_ appids: [UInt32], files: [URL]) -> [UInt32] {
        var icons: [UInt32: [String]] = [:]
        for file in files {
            guard let data = try? Data(contentsOf: file) else { continue }
            icons.merge(Self.icons(in: data).mapValues { [$0] }, uniquingKeysWith: +)
        }
        return appids.filter { id in icons[id]?.contains(where: hasIcon) == false }
    }

    private static func hasIcon(_ icon: String) -> Bool {
        let path = icon.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: ["\""])
        guard !path.isEmpty else { return false }
        // A bare name could be an icon of the system's: not ours to replace.
        guard path.contains(where: { $0 == "/" || $0 == "\\" }) else { return true }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }

    /// appid → icon. The file is a type byte, a name and a value, over and over: 0 opens a group, 1 is text, 2 a 32-bit number, 8 closes a group.
    /// The games are the groups inside the outermost one. Stops at anything else, with what it has.
    static func icons(in data: Data) -> [UInt32: String] {
        var rest = data[...], depth = 0, appid: UInt32?, icon = "", out: [UInt32: String] = [:]
        func text() -> String? {
            guard let end = rest.firstIndex(of: 0) else { return nil }
            defer { rest = rest[(end + 1)...] }
            return String(decoding: rest[..<end], as: UTF8.self)
        }
        while let type = rest.popFirst() {
            if type == 8 {
                if depth == 2, let appid { out[appid] = icon }
                guard depth > 0 else { return out }
                depth -= 1
                continue
            }
            guard let name = text()?.lowercased() else { return out }
            switch type {
            case 0:
                depth += 1
                if depth == 2 { appid = nil; icon = "" }
            case 1:
                guard let value = text() else { return out }
                if depth == 2, name == "icon" { icon = value }
            case 2:
                guard rest.count >= 4 else { return out }
                if depth == 2, name == "appid" { appid = rest.prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) } }
                rest = rest.dropFirst(4)
            case 3, 4, 6:
                guard rest.count >= 4 else { return out }
                rest = rest.dropFirst(4)
            case 5:
                // Binary VDF TYPE_WSTRING: NUL-terminated UTF-16LE string (2 zero bytes).
                while true {
                    guard rest.count >= 2 else { return out }
                    let lo = rest.removeFirst(), hi = rest.removeFirst()
                    if lo == 0 && hi == 0 { break }
                }
            case 7, 10:
                guard rest.count >= 8 else { return out }
                rest = rest.dropFirst(8)
            default: return out
            }
        }
        return out
    }
}
