import Foundation

/// Picks a file or folder from Big Picture, where a controller can't use the system's dialog.
extension BridgeHandler {
    struct BrowseParams: Decodable { var path: String? }
    struct BrowseEntry: Encodable, Equatable { var name, path: String; var isFolder: Bool }
    struct BrowseResult: Encodable {
        /// nil for the starting points.
        var path: String?
        /// The folder above; nil at the top of a drive, where the starting points are next.
        var parent: String?
        var entries: [BrowseEntry] = []
        var error: String?
    }

    func browse(_ p: BrowseParams) -> BrowseResult {
        guard let path = p.path else { return BrowseResult(entries: places()) }
        let url = URL(fileURLWithPath: path).standardizedFileURL, parent = url.deletingLastPathComponent().standardizedFileURL.path
        var r = BrowseResult(path: url.path, parent: parent == url.path || url.path == "/" ? nil : parent)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
            r.error = "This folder can't be opened."
            return r
        }
        r.entries = names.filter { !$0.hasPrefix(".") }.map { name in
            let path = url.appendingPathComponent(name).path
            return BrowseEntry(name: name, path: path, isFolder: Self.isFolder(path) && !(Scanner.wrapsInArch && name.lowercased().hasSuffix(".app")))
        }.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return a.name.compare(b.name, options: [.caseInsensitive, .numeric]) == .orderedAscending
        }
        return r
    }

    /// The user's ROM folders, their home folder and the drives.
    private func places() -> [BrowseEntry] {
        let fm = FileManager.default
        func inside(_ dir: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }.sorted().map { dir + "/" + $0 } }
        var cards = Set<String>()
        #if os(Windows)
        let drives = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { "\($0):/" }
        #elseif os(macOS)
        let drives = inside("/Volumes")  // the startup disk's entry is a link to /
        #else
        let user = URL(fileURLWithPath: home).lastPathComponent
        // SteamOS names the Deck's card after its partition or its id, and links one to the other.
        cards = Set(inside("/run/media").filter { $0.contains("/mmcblk") }.map(Self.resolvePath))
        let drives = inside("/run/media/\(user)") + inside("/run/media").filter { $0 != "/run/media/\(user)" } + inside("/media/\(user)") + inside("/mnt")
        #endif
        var seen = Set<String>()
        func entry(_ name: String, _ path: String) -> BrowseEntry? {
            Self.isFolder(path) && seen.insert(MatchStore.key(path)).inserted ? BrowseEntry(name: name, path: path, isFolder: true) : nil
        }
        return romFolders().compactMap { entry("ROM folder: " + URL(fileURLWithPath: $0.path).lastPathComponent, $0.path) }
            + [entry("Home", home)].compactMap { $0 }
            + drives.compactMap { drive in
                let path = Self.resolvePath(drive)
                return entry(cards.contains(path) ? "SD card" : drive.count <= 3 ? String(drive.prefix(2)) : URL(fileURLWithPath: drive).lastPathComponent, path)
            }
    }
}
