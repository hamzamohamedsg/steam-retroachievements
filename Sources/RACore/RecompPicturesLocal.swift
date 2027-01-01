import Foundation

extension RecompPictures {
    // MARK: - Source 1: Local folders

    private struct FolderFiles {
        var tomls: [URL] = []
        var xexs: [URL] = []
        var isos: [URL] = []
        var trps: [URL] = []
    }

    static func findInFolders(_ request: Request, titleKeys: Set<String>) -> [Int: Data]? {
        var seenFolders = Set<String>()
        var visited = 0

        for folder in request.folders {
            let folderKey = folder.standardizedFileURL.path
            guard seenFolders.insert(folderKey).inserted else { continue }
            var found = FolderFiles()
            walkFolder(folder, titleKeys: titleKeys, visited: &visited, found: &found)

            // 1a. ReXGlue achievements.toml
            for url in found.tomls {
                if let images = loadReXGlueToml(url, entries: request.entries), !images.isEmpty {
                    return images
                }
            }

            // 1b. Xbox 360 .xex (default.xex first) and title-matched .iso
            let sortedXex = found.xexs.sorted { a, b in
                let aDef = a.lastPathComponent.lowercased() == "default.xex"
                let bDef = b.lastPathComponent.lowercased() == "default.xex"
                if aDef != bDef { return aDef }
                return a.path < b.path
            }
            for url in sortedXex {
                if let list = XboxGame.achievements(inXEX: url),
                   let images = matchXbox(list, entries: request.entries), !images.isEmpty {
                    return images
                }
            }
            for url in found.isos {
                if let list = XboxGame.achievements(inISO: url),
                   let images = matchXbox(list, entries: request.entries), !images.isEmpty {
                    return images
                }
            }

            // 1c. PS3 TROPHY.TRP
            let inDiscs = found.isos.flatMap { iso in
                let sets = iso.appendingPathComponent("PS3_GAME/TROPDIR")
                return (PS3Disc(sets)?.children ?? []).map { sets.appendingPathComponent($0 + "/TROPHY.TRP") }
            }
            for url in found.trps + inDiscs {
                if let images = loadTRP(url, entries: request.entries), !images.isEmpty {
                    return images
                }
            }
        }
        return nil
    }

    #if os(Windows)
    // Even a type-only URL.resourceValues query in Swift 6.4.2 converts the size to
    // a signed 32-bit value and traps on files between 2 and 4 GiB (#29).
    private static let fileKeys: [URLResourceKey] = []
    #else
    private static let fileKeys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
    #endif

    static func fileType(_ url: URL) -> FileAttributeType? {
        LocalFile.fileType(url)
    }

    private static func walkFolder(_ root: URL, titleKeys: Set<String>, visited: inout Int, found: inout FolderFiles) {
        let fm = FileManager.default
        var queue: [(url: URL, depth: Int)] = [(root, 0)]
        var head = 0

        while head < queue.count && visited < maxWalkVisited {
            let (dir, depth) = queue[head]
            head += 1
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: fileKeys, options: []) else {
                continue
            }
            let sorted = items.sorted { $0.lastPathComponent < $1.lastPathComponent }
            for item in sorted {
                visited += 1
                if visited > maxWalkVisited { break }
                let name = item.lastPathComponent
                if name.hasPrefix(".") { continue }
                guard let type = fileType(item) else { continue }

                if type == .typeDirectory {
                    if depth < maxWalkDepth {
                        queue.append((item, depth + 1))
                    }
                } else if type == .typeRegular {
                    let lower = name.lowercased()
                    if lower == "achievements.toml" {
                        found.tomls.append(item)
                    } else if lower.hasSuffix(".xex") {
                        found.xexs.append(item)
                    } else if lower.hasSuffix(".iso") {
                        if isoMatchesTitles(item, titleKeys: titleKeys) {
                            found.isos.append(item)
                        }
                    } else if lower == "trophy.trp" {
                        found.trps.append(item)
                    }
                }
            }
        }
    }

    private static func isoMatchesTitles(_ url: URL, titleKeys: Set<String>) -> Bool {
        guard !titleKeys.isEmpty else { return false }
        let fileKey = Titles.key(Titles.clean(url.lastPathComponent))
        if !fileKey.isEmpty, titleKeys.contains(fileKey) { return true }
        let parentKey = Titles.key(Titles.clean(url.deletingLastPathComponent().lastPathComponent))
        return !parentKey.isEmpty && titleKeys.contains(parentKey)
    }

    // MARK: - 1a. ReXGlue achievements.toml

    private struct TomlEntry {
        var id: Int?
        var title = ""
        var descriptions: [String] = []
        var imageID: String?
        var iconPath: String?
    }

    private static func loadReXGlueToml(_ url: URL, entries: [Entry]) -> [Int: Data]? {
        guard let raw = readLimited(url, limit: 4 << 20),
              let text = String(data: raw, encoding: .utf8) else { return nil }
        let parsed = parseReXGlueToml(text)
        guard !parsed.isEmpty else { return nil }

        let baseDir = url.deletingLastPathComponent()
        let candidates = parsed.map { item in
            Candidate(nativeID: item.id, title: item.title, descriptions: item.descriptions, payload: item)
        }
        guard let pairs = match(entries, candidates: candidates, confirmNativeID: true) else { return nil }

        var images: [Int: Data] = [:]
        var total = 0
        for (entryID, item) in pairs {
            if let iconURL = resolveTomlIcon(item, in: baseDir),
               let data = readLimited(iconURL, limit: min(maxLocalImageBytes, maxTotalBytes - total)),
               XboxGame.isImage(data) {
                images[entryID] = data
                total += data.count
            }
        }
        return images.isEmpty ? nil : images
    }

    private static func parseReXGlueToml(_ text: String) -> [TomlEntry] {
        var results: [TomlEntry] = []
        var current: TomlEntry?
        var inAchievements = false

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = stripTomlComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("[") {
                if let item = current { results.append(item); current = nil }
                if line == "[[achievements]]" {
                    inAchievements = true
                    current = TomlEntry()
                } else {
                    inAchievements = false
                }
                continue
            }
            guard inAchievements, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "id":
                current?.id = parseTomlInt(val)
            case "name", "label", "title":
                if let s = parseTomlString(val), !s.isEmpty, current?.title.isEmpty == true {
                    current?.title = s
                }
            case "description", "desc", "unachieved", "locked_description":
                if let s = parseTomlString(val), !s.isEmpty {
                    current?.descriptions.append(s)
                }
            case "image_id":
                if let n = parseTomlInt(val) {
                    current?.imageID = String(n)
                } else if let s = parseTomlString(val), !s.isEmpty {
                    current?.imageID = s
                }
            case "icon_path":
                if let s = parseTomlString(val), !s.isEmpty {
                    current?.iconPath = s
                }
            default:
                break
            }
        }
        if let item = current { results.append(item) }
        return results
    }

    private static func stripTomlComment(_ line: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        for (idx, ch) in line.enumerated() {
            if inDouble {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else {
                if ch == "\"" { inDouble = true }
                else if ch == "'" { inSingle = true }
                else if ch == "#" {
                    return String(line.prefix(idx))
                }
            }
        }
        return line
    }

    private static func parseTomlInt(_ raw: String) -> Int? {
        let s = raw.replacingOccurrences(of: "_", with: "")
        if s.hasPrefix("0x") || s.hasPrefix("0X") { return Int(s.dropFirst(2), radix: 16) }
        return Int(s)
    }

    private static func parseTomlString(_ raw: String) -> String? {
        guard raw.count >= 2 else { return nil }
        if raw.hasPrefix("'"), raw.hasSuffix("'") {
            return String(raw.dropFirst().dropLast())
        }
        guard raw.hasPrefix("\""), raw.hasSuffix("\"") else { return nil }
        var out = ""
        var escaped = false
        for ch in raw.dropFirst().dropLast() {
            if escaped {
                switch ch {
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "\\": out.append("\\")
                case "\"": out.append("\"")
                default: out.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func resolveTomlIcon(_ item: TomlEntry, in baseDir: URL) -> URL? {
        let relPath: String
        if let iconPath = item.iconPath {
            relPath = iconPath.replacingOccurrences(of: "\\", with: "/")
        } else if let imageID = item.imageID, isSafeFilename(imageID) {
            relPath = "icons/\(imageID).png"
        } else {
            return nil
        }
        guard !relPath.isEmpty, !relPath.hasPrefix("/"), !relPath.contains(":") else { return nil }
        let parts = relPath.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(".."), !parts.contains(".") else { return nil }

        let baseStd = baseDir.standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = baseDir.appendingPathComponent(relPath).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath().path
        let prefix = baseStd.hasSuffix("/") ? baseStd : baseStd + "/"
        guard resolved.hasPrefix(prefix) else { return nil }
        return candidate
    }

    // MARK: - 1b. Xbox 360 matching

    private static func matchXbox(_ list: [XboxGame.Achievement], entries: [Entry]) -> [Int: Data]? {
        let candidates = list.map { ach in
            Candidate(nativeID: ach.id, title: ach.title, descriptions: [ach.description, ach.unachieved], payload: ach.image)
        }
        guard let pairs = match(entries, candidates: candidates, confirmNativeID: true) else { return nil }
        var images: [Int: Data] = [:]
        for (entryID, data) in pairs {
            if let data, data.count <= maxLocalImageBytes, XboxGame.isImage(data) {
                images[entryID] = data
            }
        }
        return images.isEmpty ? nil : images
    }

    // MARK: - 1c. PS3 TROPHY.TRP & Source 2: RPCS3 installed trophy sets

    private static let ps3MetadataNames = ["TROP_01.SFM", "TROP_18.SFM", "TROP.SFM", "TROPCONF.SFM"]  // TROPCONF has no names inside a TROPHY.TRP

    private static func loadTRP(_ url: URL, entries: [Entry]) -> [Int: Data]? {
        guard let data = PS3File.read(url, limit: 64 << 20),
              let archive = PS3File.Archive(data),
              let meta = ps3MetadataNames.lazy.compactMap({ archive[$0].flatMap(TrophyMetadata.parse) }).first else {
            return nil
        }
        let candidates = meta.entries.map { t in
            Candidate(nativeID: t.id, title: t.name, descriptions: [t.detail], payload: t.id)
        }
        guard let pairs = match(entries, candidates: candidates, confirmNativeID: true) else { return nil }
        var images: [Int: Data] = [:]
        var total = 0
        for (entryID, trophyID) in pairs {
            let iconName = "TROP\(pad3(trophyID)).PNG"
            if let png = archive[iconName], png.count <= maxLocalImageBytes, total + png.count <= maxTotalBytes, XboxGame.isImage(png) {
                images[entryID] = png
                total += png.count
            }
        }
        return images.isEmpty ? nil : images
    }

    static func findInRPCS3(_ request: Request, trophiesDir: URL) -> [Int: Data]? {
        let fm = FileManager.default
        guard let sets = try? fm.contentsOfDirectory(at: trophiesDir, includingPropertiesForKeys: fileKeys, options: []) else {
            return nil
        }
        for setDir in sets.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(2000) {
            let name = setDir.lastPathComponent
            if name.hasPrefix(".") { continue }
            guard fileType(setDir) == .typeDirectory else { continue }
            guard let meta = ps3MetadataNames.lazy.compactMap({
                readLimited(PS3File.child(setDir, named: $0), limit: 2 << 20).flatMap(TrophyMetadata.parse)
            }).first else { continue }

            let candidates = meta.entries.map { t in
                Candidate(nativeID: t.id, title: t.name, descriptions: [t.detail], payload: t.id)
            }
            guard let pairs = match(request.entries, candidates: candidates, confirmNativeID: true) else { continue }
            var images: [Int: Data] = [:]
            var total = 0
            for (entryID, trophyID) in pairs {
                let iconURL = PS3File.child(setDir, named: "TROP\(pad3(trophyID)).PNG")
                if let png = readLimited(iconURL, limit: min(maxLocalImageBytes, maxTotalBytes - total)), XboxGame.isImage(png) {
                    images[entryID] = png
                    total += png.count
                }
            }
            if !images.isEmpty { return images }
        }
        return nil
    }

    private static func pad3(_ n: Int) -> String {
        let s = String(n)
        return s.count >= 3 ? s : String(repeating: "0", count: 3 - s.count) + s
    }
}
