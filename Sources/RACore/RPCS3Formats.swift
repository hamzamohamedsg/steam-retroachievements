import Foundation
import CHDReader
#if canImport(FoundationXML)
import FoundationXML
#endif

// The loaders mirror RPCS3's Loader/{PSF,TRP,TROPUSR}. No extraction or recovery
// writes. Each header and its count are checked before accessing fixed fields.
enum PS3File {
    static func read(_ url: URL, limit: Int = 2 << 20) -> Data? {
        if let disc = PS3Disc(url) { return disc.read(limit: limit) }
        guard LocalFile.isRegularFile(url, followSymlinks: true),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0, size <= limit,
              (try? handle.seek(toOffset: 0)) != nil,
              let bytes = try? handle.read(upToCount: Int(size)), bytes.count == size else { return nil }
        return bytes
    }

    static func exists(_ url: URL) -> Bool {
        PS3Disc(url)?.exists ?? FileManager.default.fileExists(atPath: url.path)
    }

    static func children(_ dir: URL) -> [String] {
        PS3Disc(dir)?.children ?? (try? FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()) ?? []
    }

    static func png(_ data: Data?) -> String? {
        guard let data, data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return nil }
        return "data:image/png;base64," + data.base64EncodedString()
    }

    static func sfo(_ data: Data) -> [String: String]? {
        // Real ones are a few kilobytes. In a big one, thousands of entries could each name all of it.
        guard (20...65_536).contains(data.count), data.le(0) == 0x46535000 else { return nil }
        let keys = data.le(8), values = data.le(12), count = data.le(16)
        guard count <= 4096, 20 + count * 16 <= keys, keys <= values, values <= data.count else { return nil }
        var result = [String: String]()
        let base = data.startIndex
        for i in 0..<count {
            let p = 20 + i * 16, key = keys + data.le(p, 2), type = data.le(p + 2, 2)
            let length = data.le(p + 4), start = values + data.le(p + 12)
            guard key < values, start <= data.count, length <= data.count - start, length <= data.le(p + 8),
                  let end = data[(base + key)..<(base + values)].firstIndex(of: 0) else { return nil }
            let name = String(decoding: data[(base + key)..<end], as: UTF8.self)
            if type == 0x0204 || type == 4 {
                result[name] = String(decoding: data[(base + start)..<(base + start + length)].prefix { $0 != 0 }, as: UTF8.self)
            } else if type == 0x0404, length == 4 {
                result[name] = String(data.le(start))
            }
        }
        return result
    }

    struct State: Equatable, Sendable {
        var earned: Bool
        var date: Date?
    }

    static func states(_ data: Data) -> [Int: State]? {
        guard data.count >= 48, data.be(0) == 0x818f54ad else { return nil }
        let count = data.be(8), end = 48 + 32 * count
        guard count <= 64, end <= data.count else { return nil }
        var states = [Int: State]()
        for i in 0..<count {
            let h = 48 + 32 * i
            guard data.be(h) == 6 else { continue }
            // entries_size excludes each 16-byte entry header.
            let n = data.be(h + 12)
            guard states.isEmpty, data.be(h + 4) == 0x60, (1...4096).contains(n),
                  let start = Int(exactly: data.wide(h + 16)), start >= end,
                  start <= data.count - n * 0x70 else { return nil }
            for j in 0..<n {
                let p = start + j * 0x70, id = data.be(p + 16), flag = data.be(p + 20)
                guard data.be(p) == 6, data.be(p + 4) == 0x60, flag <= 1, states[id] == nil else { return nil }
                // GetTrophyTimestamp uses timestamp2. cellRtc ticks are microseconds since year 1.
                let tick = data.wide(p + 40), epoch: UInt64 = 62_135_596_800_000_000
                let date = flag == 1 && tick > epoch && tick < 315_537_897_600_000_000
                    ? Date(timeIntervalSince1970: Double(tick - epoch) / 1e6) : nil
                states[id] = State(earned: flag == 1, date: date)
            }
        }
        return states.isEmpty ? nil : states
    }

    struct Archive {
        private let bytes: Data
        private var files = [String: Range<Int>]()

        init?(_ data: Data) {
            guard data.count >= 64, data.be(0) == 0xdca24d00, data.be(20) == 64 else { return nil }
            let count = data.be(16), end = 64 + count * 64
            guard count <= 4096, end <= data.count else { return nil }
            let base = data.startIndex
            bytes = data
            for i in 0..<count {
                let p = 64 + 64 * i
                let name = String(decoding: data[(base + p)..<(base + p + 32)].prefix { $0 != 0 }, as: UTF8.self)
                guard let start = Int(exactly: data.wide(p + 32)), let size = Int(exactly: data.wide(p + 40)),
                      start >= end, size <= data.count, start <= data.count - size else { return nil }
                files[name] = (base + start)..<(base + start + size)
            }
        }

        subscript(name: String) -> Data? {
            let range = files[name] ?? files.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
            guard let range, range.count <= 2 << 20 else { return nil }
            return Data(bytes[range])
        }
    }

    /// Exact child first; on case-sensitive filesystems (Linux) or inside disc images, falls back to a case-insensitive match.
    static func child(_ dir: URL, named name: String) -> URL {
        let exact = dir.appendingPathComponent(name)
        #if os(Windows)
        // Windows filesystem paths are case-insensitive; skip FileManager.fileExists to avoid unnecessary handle opens.
        if PS3Disc(dir) == nil { return exact }
        #endif
        if exists(exact) { return exact }
        if let hit = children(dir).first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return dir.appendingPathComponent(hit)
        }
        return exact
    }
}

/// Something in a disc image (.iso or .chd), read in place: `Game.iso/PS3_GAME/PARAM.SFO`, as if the image were a folder.
/// An encrypted image has the same names, but most of its files are unreadable.
struct PS3Disc {
    private struct Item { var start, size: Int; var isFolder: Bool }

    /// The image's bytes, unpacked where it's a CHD.
    private final class Source {
        private let file: FileHandle?, chd: OpaquePointer?

        init?(_ image: URL) {
            if image.pathExtension.lowercased() == "chd" {
                file = nil
                chd = image.withUnsafeFileSystemRepresentation { $0.flatMap { chd_image_open($0) } }
                if chd == nil { return nil }
            } else {
                chd = nil
                file = try? FileHandle(forReadingFrom: image)
                if file == nil { return nil }
            }
        }
        deinit {
            try? file?.close()
            chd_image_close(chd)
        }

        func read(_ offset: UInt64, _ count: Int) -> Data? {
            guard count >= 0 else { return nil }
            if let file {
                guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: count), data.count == count else { return nil }
                return data
            }
            var data = Data(count: count)
            let got = data.withUnsafeMutableBytes { chd_image_read(chd, offset, $0.baseAddress, count) }
            return got == count ? data : nil
        }
    }

    let image: URL
    private let path: [Substring]

    init?(_ url: URL) {
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false)
        for i in parts.indices where parts[i].lowercased().hasSuffix(".iso") || parts[i].lowercased().hasSuffix(".chd") {
            let file = parts[...i].joined(separator: "/")
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            image = URL(fileURLWithPath: file)
            path = parts[(i + 1)...].filter { !$0.isEmpty }
            return
        }
        return nil
    }

    var exists: Bool { open { _, _, _ in true } ?? false }
    var children: [String] { open { file, item, wide in Self.list(file, item, wide).map(\.name).sorted() } ?? [] }

    func read(limit: Int) -> Data? {
        open { file, item, _ in
            item.isFolder || item.size == 0 || item.size > limit ? nil : Self.bytes(file, item.start, item.size)
        }
    }

    private func open<T>(_ body: (Source, Item, Bool) -> T?) -> T? {
        guard let file = Source(image) else { return nil }
        // Like RPCS3, the last table counts: the plain one (1), or Joliet's (2), which has long names in UTF-16.
        var item: Item?, wide = false
        for sector in 16..<32 {
            guard let table = Self.bytes(file, sector, 2048), table[1..<6].elementsEqual("CD001".utf8), table[0] != 255 else { break }
            if table[0] == 1 || table[0] == 2 { (item, wide) = (Self.item(table, 156), table[0] == 2) }
        }
        for name in path {
            guard let folder = item else { return nil }
            item = Self.list(file, folder, wide).first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.item
        }
        return item.flatMap { body(file, $0, wide) }
    }

    private static func bytes(_ file: Source, _ sector: Int, _ count: Int) -> Data? {
        guard sector >= 0, count >= 0 else { return nil }
        return file.read(UInt64(sector) * 2048, count)
    }

    private static func item(_ data: Data, _ p: Int) -> Item {
        Item(start: data.le(p + 2), size: data.le(p + 10), isFolder: data[data.startIndex + p + 25] & 2 != 0)
    }

    private static func list(_ file: Source, _ folder: Item, _ wide: Bool) -> [(name: String, item: Item)] {
        guard folder.isFolder, folder.size >= 0, folder.size <= 1 << 20, let data = bytes(file, folder.start, folder.size) else { return [] }
        let base = data.startIndex
        var result = [(name: String, item: Item)](), p = 0
        while p + 33 < data.count {
            let length = Int(data[base + p]), name = p + 33, end = name + Int(data[base + p + 32])
            // Entries don't cross sectors: the rest of this one is empty.
            guard length > 0 else { p = (p / 2048 + 1) * 2048; continue }
            guard end <= p + length, p + length <= data.count else { break }
            // The first two are the folder itself and the one it's in, named 0 and 1.
            if end > name, !(end == name + 1 && data[base + name] < 2) {
                let text = String(data: data[(base + name)..<(base + end)], encoding: wide ? .utf16BigEndian : .utf8) ?? ""
                result.append((text.hasSuffix(";1") ? String(text.dropLast(2)) : text, item(data, p)))
            }
            p += length
        }
        return result
    }
}

private extension Data {
    func le(_ p: Int, _ count: Int = 4) -> Int {
        let i = startIndex + p
        return self[i..<(i + count)].reversed().reduce(0) { ($0 << 8) | Int($1) }
    }
    func be(_ p: Int) -> Int {
        let i = startIndex + p
        return self[i..<(i + 4)].reduce(0) { ($0 << 8) | Int($1) }
    }
    func wide(_ p: Int) -> UInt64 {
        let i = startIndex + p
        return self[i..<(i + 8)].reduce(0) { ($0 << 8) | UInt64($1) }
    }
}

enum SafeXML {
    private static let lock = NSLock()

    /// Normalizes UTF-16 XML (LE/BE, with or without BOM) to UTF-8 and rejects invalid UTF-8.
    /// swift-corelibs-foundation's XMLParser (libxml2 on Linux and Windows) traps with SIGILL
    /// in _NSXMLParserStartElementNs if given invalid UTF-8 bytes (e.g., damaged SFM files).
    static func normalizeToUTF8(_ bytes: Data) -> Data? {
        let encoding: String.Encoding?
        let body: Data
        if bytes.starts(with: [0xFF, 0xFE]) {
            encoding = .utf16LittleEndian
            body = Data(bytes.dropFirst(2))
        } else if bytes.starts(with: [0xFE, 0xFF]) {
            encoding = .utf16BigEndian
            body = Data(bytes.dropFirst(2))
        } else if bytes.count >= 4, bytes.count % 2 == 0 {
            let b0 = bytes[bytes.startIndex]
            let b1 = bytes[bytes.index(after: bytes.startIndex)]
            if b0 == 0x3C && b1 == 0x00 {
                encoding = .utf16LittleEndian
                body = bytes
            } else if b0 == 0x00 && b1 == 0x3C {
                encoding = .utf16BigEndian
                body = bytes
            } else {
                encoding = nil
                body = bytes
            }
        } else {
            encoding = nil
            body = bytes
        }
        if let encoding {
            guard var text = String(data: body, encoding: encoding) else { return nil }
            if text.hasPrefix("<?xml"), let end = text.range(of: "?>") {
                let decl = String(text[..<end.upperBound])
                let rewritten = decl.replacingOccurrences(
                    of: #"(encoding\s*=\s*["'])utf-16(?:le|be)?(["'])"#,
                    with: "$1utf-8$2",
                    options: [.regularExpression, .caseInsensitive]
                )
                text.replaceSubrange(..<end.upperBound, with: rewritten)
            }
            return Data(text.utf8)
        }
        // Reject raw invalid UTF-8 so libxml2 never passes malformed bytes to _NSXMLParserStartElementNs.
        guard String(data: bytes, encoding: .utf8) != nil else { return nil }
        return bytes
    }

    static func parse(_ bytes: Data, delegate: XMLParserDelegate) -> Bool {
        guard let normalized = normalizeToUTF8(bytes) else { return false }
        return lock.withLock {
            let parser = XMLParser(data: normalized)
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            return parser.parse() && parser.parserError == nil
        }
    }
}

final class TrophyMetadata: NSObject, XMLParserDelegate {
    struct Entry {
        let id: Int, grade: String, hidden: Bool, group: String?
        var name = "", detail = ""
    }
    private(set) var entries = [Entry]()
    private(set) var groups = [String: String]()
    private(set) var communicationID: String?
    private var group: String?
    private var trophy: Entry?
    private var text = ""
    private var ids = Set<Int>()
    private var root = false

    static func parse(_ bytes: Data) -> TrophyMetadata? {
        guard !containsDoctype(bytes) else { return nil }
        let document = TrophyMetadata()
        guard SafeXML.parse(bytes, delegate: document), document.root, !document.entries.isEmpty else { return nil }
        return document
    }

    /// Rejects DTD declarations across UTF-8, UTF-16 (LE/BE), and legacy single-byte encodings without dropping valid non-UTF-8 SFM files.
    private static func containsDoctype(_ bytes: Data) -> Bool {
        for encoding: String.Encoding in [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian] {
            if let s = String(data: bytes, encoding: encoding),
               s.range(of: "<!DOCTYPE", options: .caseInsensitive) != nil {
                return true
            }
        }
        // Fallback byte scan for Shift-JIS / ISO-8859-1 or mixed-encoding XML.
        return bytes.range(of: Data("<!DOCTYPE".utf8)) != nil || bytes.range(of: Data("<!doctype".utf8)) != nil
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        text = ""
        switch elementName {
        case "trophyconf": root = true
        case "group": group = a["id"]
        case "trophy":
            guard root, let id = Int(a["id"] ?? ""), (0...4095).contains(id), ids.insert(id).inserted,
                  let grade = ["B": "Bronze", "S": "Silver", "G": "Gold", "P": "Platinum"][a["ttype"] ?? ""] else {
                parser.abortParsing()
                return
            }
            trophy = Entry(id: id, grade: grade, hidden: a["hidden"]?.hasPrefix("y") == true, group: a["gid"])
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "npcommid": communicationID = value
        case "group": group = nil
        case "name":
            if let group { groups[group] = value } else { trophy?.name = value }
        case "detail": trophy?.detail = value
        case "trophy":
            if let trophy { entries.append(trophy) }
            trophy = nil
        default: break
        }
        text = ""
    }
}
