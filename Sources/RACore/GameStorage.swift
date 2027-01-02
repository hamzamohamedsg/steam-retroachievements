import Foundation
import SteamBridge
#if os(Windows)
import WinSDK
#endif

/// Steam's Storage page: what the games the app knows take up, and deleting their files.
extension BridgeHandler {
    struct StorageFolder: Decodable { var index: Int; var path: String }
    struct StorageParams: Decodable { var shortcuts: [ShortcutLine]; var folders: [StorageFolder] }
    /// `folder`: the Steam library on the same drive, as Steam only lists drives that have one.
    struct StorageGame: Encodable, Equatable { var appid: UInt32; var folder: Int; var size: UInt64 }
    struct GameFilesParams: Decodable {
        var appid: UInt32
        var shortcuts: [ShortcutLine]
        /// What the user saw and agreed to. Deleting only.
        var paths: [String]?
        /// Without the Trash. Only after it couldn't take them.
        var forever: Bool?
    }
    struct GameFile: Encodable, Equatable { var path: String; var size: UInt64; var isFolder: Bool }
    struct GameFilesResult: Encodable {
        var files: [GameFile] = []
        var trash = Trash.name
        /// Why they can't be deleted from here.
        var kept: String?
    }
    struct DeleteFilesResult: Encodable { var error: String?; var noTrash = false }

    /// Everything a shortcut's game is made of. What starts it comes last: without it, the rest couldn't be found again.
    private struct GameFiles {
        /// The real files: a link to one takes no space, and deleting it frees none.
        let urls: [URL]
        /// Why they can't be deleted from here.
        let kept: String?
        /// Every path the game needs, in both spellings where links are involved. Also what a playlist names outside its own folder.
        let needs: [String]
        init(urls: [URL], needs: [URL] = [], kept: String? = nil) {
            self.urls = urls.map { URL(fileURLWithPath: resolvePath($0.path)) }
            self.kept = kept
            self.needs = Array(Set((urls + needs).flatMap { [Self.plain($0.path), Self.plain(resolvePath($0.path))] }))
        }
        /// For comparing only: rather one match too many than a file of another game's deleted.
        static func plain(_ path: String) -> String { path.replacingOccurrences(of: "\\", with: "/").lowercased() }
    }

    private func gameFiles(_ line: ShortcutLine, rpcs3: () -> String?) -> GameFiles? {
        guard let launch = EmulatorLaunch.parse(exe: line.exe, launchOptions: line.launchOptions) else {
            guard let match = recompMatch(exe: line.exe, launchOptions: line.launchOptions),
                  let game = RecompLauncher.loadLibrary(in: match.dataDirectory).first(where: { $0.id == match.id }) else { return nil }
            return GameFiles(urls: [URL(fileURLWithPath: game.path)], kept: "RecompLauncher installed this game. Uninstall it there to free the space.")
        }
        if launch.emulator == .rpcs3 {
            let info = ShortcutInfo(appid: line.appid ?? 0, name: line.name ?? "", exe: line.exe, launchOptions: line.launchOptions)
            return ps3Provider(info, detected: rpcs3).flatMap { Self.ps3Files($0) }
        }
        guard let rom = launch.romPath, EmulatorFinder.isAbsolutePath(rom), FileManager.default.fileExists(atPath: rom) else { return nil }
        let url = URL(fileURLWithPath: rom)
        // A game kept as a folder can hold more than the game, such as its saves.
        if Self.isFolder(rom) { return GameFiles(urls: [url], kept: "This game is a folder, which can hold more than the game itself. Delete it by hand.") }
        return GameFiles(urls: Scanner.parts(of: url), needs: Scanner.parts(of: url, anywhere: true))
    }

    private static func ps3Files(_ provider: RPCS3Trophies) -> GameFiles? {
        let root = provider.game.root
        if let image = PS3Disc(root)?.image { return GameFiles(urls: [image]) }
        let installed = provider.library.hdd.appendingPathComponent("game")
        // Resolved first: a link in there can lead to any folder.
        if MatchStore.key(URL(fileURLWithPath: resolvePath(root.path)).deletingLastPathComponent().path) == MatchStore.key(resolvePath(installed.path)) { return GameFiles(urls: [root]) }
        let disc = root.deletingLastPathComponent()
        // PS3_GAME, or one of the other games on the disc: the whole disc goes with it.
        if root.lastPathComponent.uppercased().hasPrefix("PS3_G"), PS3File.exists(PS3File.child(disc, named: "PS3_DISC.SFB")) {
            // Unpacked straight into Downloads, say, that folder holds more than the disc.
            let onlyDisc = (try? FileManager.default.contentsOfDirectory(atPath: disc.path))?.allSatisfy {
                let name = $0.uppercased()
                return name.hasPrefix("PS3_") || name.hasSuffix(".IRD") || name.hasSuffix(".DKEY") || [".DS_STORE", "THUMBS.DB", "DESKTOP.INI"].contains(name)
            }
            return GameFiles(urls: [disc], kept: onlyDisc == true ? nil : "The disc's folder also holds other files. Delete the game by hand.")
        }
        return GameFiles(urls: [root], kept: "This folder isn't a complete PS3 disc or an installed game, so it may hold other files. Delete it by hand.")
    }

    func gameStorage(_ p: StorageParams) -> [StorageGame] {
        let folders = p.folders.compactMap { f in Self.volume(of: f.path).map { (f.index, $0) } }
        let rpcs3 = lazyRPCS3(p.shortcuts)
        var sizes = [String: UInt64]()
        return p.shortcuts.compactMap { line in
            guard let appid = line.appid, let files = gameFiles(line, rpcs3: rpcs3), let first = files.urls.last,
                  let volume = Self.volume(of: first.path), let folder = folders.first(where: { $0.1 == volume })?.0 else { return nil }
            let size = files.urls.reduce(UInt64(0)) { sum, url in
                let size = sizes[url.path] ?? Self.size(of: url)
                sizes[url.path] = size
                return sum + size
            }
            return size > 0 ? StorageGame(appid: appid, folder: folder, size: size) : nil
        }
    }

    func gameFiles(_ p: GameFilesParams) -> GameFilesResult {
        let rpcs3 = lazyRPCS3(p.shortcuts)
        guard let line = p.shortcuts.first(where: { $0.appid == p.appid }), let found = gameFiles(line, rpcs3: rpcs3) else { return GameFilesResult() }
        var result = GameFilesResult(files: found.urls.map { GameFile(path: $0.path, size: Self.size(of: $0), isFolder: Self.isFolder($0.path)) }, kept: found.kept)
        guard result.kept == nil else { return result }
        let others = p.shortcuts.filter { $0.appid != p.appid }
        if others.contains(where: { $0.exe.isEmpty }) {
            result.kept = "Steam didn't say which files your other games use. Try again in a moment."
        } else if let other = others.first(where: { other in
            let needs = gameFiles(other, rpcs3: rpcs3)?.needs ?? [], command = GameFiles.plain("\(other.exe) \(other.launchOptions)")
            return found.needs.contains { path in command.contains(path) || needs.contains { $0 == path || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") } }
        }) {
            result.kept = "\(other.name ?? "Another game in Steam") uses the same files."
        }
        return result
    }

    /// Deletes exactly what the user was shown, and only while it's still what the game is made of.
    func deleteGameFiles(_ p: GameFilesParams) -> DeleteFilesResult {
        let now = gameFiles(p)
        if let kept = now.kept { return DeleteFilesResult(error: kept) }
        guard !now.files.isEmpty, now.files.map(\.path) == p.paths else { return DeleteFilesResult(error: "The game's files have changed. Check them and try again.") }
        for file in now.files {
            do {
                let url = URL(fileURLWithPath: file.path)
                if p.forever == true { try FileManager.default.removeItem(at: url) } else { try Trash.move(url) }
            } catch {
                actions.log("error", "delete files: \(error)")
                let name = URL(fileURLWithPath: file.path).lastPathComponent
                return DeleteFilesResult(error: p.forever == true ? "\(name) couldn't be deleted. It may be in use, or on a drive you can't write to." : "\(name) couldn't go to the \(Trash.name).",
                                         noTrash: p.forever != true)
            }
        }
        actions.log("info", "deleted \(now.files.count) game file(s)\(p.forever == true ? " for good" : " to the Trash")")
        return DeleteFilesResult()
    }

    /// Looked up once, and only when a PS3 game needs it.
    private func lazyRPCS3(_ shortcuts: [ShortcutLine]) -> () -> String? {
        var found: String??
        return {
            if found == nil { found = .some(self.resolvedInstalled(shortcuts: shortcuts).installed.emulators[.rpcs3]?.exe) }
            return found ?? nil
        }
    }

    private static func volume(of path: String) -> String? {
        #if os(Windows)
        let path = LocalFile.windowsPath(resolvePath(path)).replacingOccurrences(of: #"\\?\"#, with: "")
        return path.dropFirst().first == ":" ? path.prefix(1).uppercased() : nil
        #else
        return ((try? FileManager.default.attributesOfItem(atPath: resolvePath(path)))?[.systemNumber] as? NSNumber)?.stringValue
        #endif
    }

    private static func size(of url: URL) -> UInt64 {
        guard isFolder(url.path) else { return LocalFile.metadata(url.path)?.size ?? 0 }
        guard let all = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return 0 }
        var sum: UInt64 = 0
        for case let file as URL in all {
            if let found = LocalFile.metadata(file.path), found.type == .typeRegular { sum += found.size }
        }
        return sum
    }
}

extension Scanner {
    /// A ROM with the files it lists (an .m3u's discs, a sheet's tracks), the ROM itself last.
    /// Only games in its own folder or below, wherever links lead: a list can name any file on the computer. `anywhere` is for asking what it needs.
    static func parts(of rom: URL, anywhere: Bool = false) -> [URL] {
        let real = { (url: URL) in url.resolvingSymlinksInPath().path }
        let home = real(rom.deletingLastPathComponent()) + "/"
        #if os(Linux)
        let same = { (path: String) in path }
        #else
        let same = { (path: String) in path.lowercased() }  // "Disc 1.bin" and "disc 1.bin" are one file here
        #endif
        let first = rom.standardizedFileURL
        var seen: Set<String> = [], parts = [URL]()
        func add(_ url: URL) {
            guard anywhere || url == first || real(url).hasPrefix(home), seen.insert(same(real(url))).inserted, LocalFile.isRegularFile(url, followSymlinks: true) else { return }
            for ref in references(url) { add(ref) }
            parts.append(url)
        }
        add(first)
        return parts
    }

    private static func references(_ url: URL) -> [URL] {
        let stem = url.deletingPathExtension()
        func named(_ entries: [String]?) -> [URL] { (entries ?? []).map { referencedURL($0, in: url) }.filter { !skipped.contains($0.pathExtension.lowercased()) } }  // never a save
        switch url.pathExtension.lowercased() {
        case "m3u": return named(playlistEntries(url))
        case "cue", "gdi": return named(sheetEntries(url))
        case "ccd": return ["img", "sub", "cue"].map(stem.appendingPathExtension)
        case "mds": return [stem.appendingPathExtension("mdf")]
        default: return []
        }
    }
}

enum Trash {
    struct Failure: Error { let message: String }
    #if os(Windows)
    static let name = "Recycle Bin"
    #else
    static let name = "Trash"
    #endif

    static func move(_ url: URL) throws {
        #if os(macOS)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        #elseif os(Windows)
        let path = LocalFile.windowsPath(url.path).replacingOccurrences(of: #"\\?\"#, with: "")
        // Windows deletes for good, without a word, where there's no Recycle Bin: USB sticks, SD cards and network drives.
        guard GetDriveTypeW(Array((path.prefix(3) + "\0").utf16)) == UINT(DRIVE_FIXED) else { throw Failure(message: "no Recycle Bin") }
        // The list of paths ends with a second zero.
        let status = (Array(path.utf16) + [0, 0]).withUnsafeBufferPointer { path in
            var op = SHFILEOPSTRUCTW()
            op.wFunc = UINT(FO_DELETE)
            op.pFrom = path.baseAddress
            op.fFlags = FILEOP_FLAGS(FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT | FOF_WANTNUKEWARNING)
            let code = SHFileOperationW(&op)
            return code == 0 && op.fAnyOperationsAborted.boolValue ? -1 : code
        }
        if status != 0 { throw Failure(message: "SHFileOperation \(status)") }
        #else
        let status = runProcess("/usr/bin/env", ["timeout", "300", "gio", "trash", "--", url.path]).status
        if status != 0 { throw Failure(message: "gio trash \(status)") }
        #endif
    }
}
