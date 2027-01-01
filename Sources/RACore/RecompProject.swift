import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

struct RecompAbout: Codable, Equatable {
    struct Event: Codable, Equatable { var kind: String; var version: String?; var at: Int; var day: String }          // kind: "installed" or "updated"
    struct Update: Codable, Equatable { var version, title, text: String; var at: Int; var day, url: String }          // newest first, at most 5
    struct Picture: Codable, Equatable { var url, caption: String }                                                    // at most 8
    var name: String?            // "Super Odyssey PC Recomp"
    var version: String?         // installed version
    var history: [Event]
    var minutes: Int?            // from played_secs, rounded down; nil when absent
    var lastPlayed: Int?         // unix seconds; nil when 0 or absent
    var repoURL, releasesURL, issuesURL, guideURL: String?
    var updates: [Update]
    var pictures: [Picture]
    var stale: Bool              // GitHub hasn't been asked in a day
}

extension BridgeHandler {
    struct RecompAboutParams: Decodable { var shortcut: ShortcutInfo; var fetch: Bool }

    func recompAbout(_ p: RecompAboutParams) async -> RecompAbout? {
        guard let match = recompMatch(p.shortcut) else { return nil }
        let about = await RecompProject.about(dataDirectory: match.dataDirectory, gameID: match.id,
                                              cache: cache, transport: rpcs3, fetch: p.fetch)
        recompLinks.add(about)
        return about
    }
}

enum RecompProject {
    static let freshAge: TimeInterval = 86_400
    static let retryPause: TimeInterval = 600
    static let responseLimit = 2 << 20
    private static let updateLimit = 5
    private static let pictureLimit = 8
    private static let maxTextLength = 280
    private static let maxTitleLength = 80
    private static let maxCaptionLength = 120
    private static let maxEntries = 50
    private static let maxContentLength = 131_072
    private static let maxFieldLength = 4_096

    private static let skippedHeadings: Set<String> = [
        "new", "what's new", "whats new", "what's changed", "whats changed",
        "changelog", "full changelog", "fixes", "bug fixes", "bugfixes",
        "downloads", "download", "changes", "features", "improvements",
        "highlights", "notes", "release notes", "other", "misc",
        "known issues", "assets", "checksums", "sha256", "installation", "install",
        "how to update", "updating", "how to install",
    ]
    private static let skippedSections: Set<String> = [
        "how to update", "updating", "how to install", "installation", "install",
        "downloads", "download", "assets", "checksums", "sha256",
    ]
    private static let bannedPictureTerms = [
        "badge", "shield", "logo", "icon", "banner", "button",
        "star-history", "installer", "sponsor", "donate", "flag",
        "buymeacoffee", "buy me a coffee",
    ]
    private static let bannedPicturePrefixes = ["nav_", "nav-", "support_", "support-"]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
    private static let genericCaptions: Set<String> = [
        "image", "img", "screenshot", "screen shot", "picture", "photo",
        "preview", "media", "attachment", "alt", "figure", "fig", "untitled", "readme",
    ]
    private static let abbrevSuffixes = ["e.g.", "i.e.", "vs.", "etc.", "dr.", "mr.", "mrs.", "ms.", "st.", "jr.", "sr."]

    private struct SavedUpdate: Codable, Sendable {
        var version, title, text: String
        var at: Int
        var url: String
    }

    private struct CachedAbout: Codable, Sendable {
        var updates: [SavedUpdate]?
        var pictures: [RecompAbout.Picture]?
        var freshAt: Date?
        var retryAfter: Date?
    }

    static func about(dataDirectory: URL,
                      gameID: String,
                      cache: DiskCache?,
                      transport: any HTTPTransport,
                      fetch: Bool,
                      now: @escaping @Sendable () -> Date = { Date() }) async -> RecompAbout {
        let libURL = dataDirectory.appendingPathComponent("library.json")
        await RecompLauncher.waitUntilSettled { [libURL.path: LocalFile.modified(libURL.path)] }
        let entry = loadEntry(url: libURL, gameID: gameID)
        let formatDay = PanelBuilder.dayText(.current, .current)

        let version = nonEmpty(entry?.version) ?? nonEmpty(entry?.tag).map(stripLeadingV)
        let installedAt = entry?.installedAt.flatMap { $0 > 0 ? $0 : nil }
        let updatedAt = entry?.updatedAt.flatMap { $0 > 0 ? $0 : nil }
        let wasUpdated = updatedAt.map { u in installedAt.map { u > $0 + 600 } ?? true } ?? false

        var history = [RecompAbout.Event]()
        if let u = updatedAt, wasUpdated {
            history.append(.init(kind: "updated", version: version, at: u, day: formatDay(Date(timeIntervalSince1970: TimeInterval(u)))))
        }
        if let i = installedAt {
            history.append(.init(kind: "installed", version: wasUpdated ? nil : version, at: i, day: formatDay(Date(timeIntervalSince1970: TimeInterval(i)))))
        }
        let minutes = entry?.playedSecs.map { $0 / 60 }
        let lastPlayed = entry?.lastPlayed.flatMap { $0 > 0 ? $0 : nil }

        guard let rawRepo = entry?.repo, let repo = RecompNames.validRepo(rawRepo) else {
            return RecompAbout(name: nonEmpty(entry?.name), version: version, history: history, minutes: minutes, lastPlayed: lastPlayed,
                               repoURL: nil, releasesURL: nil, issuesURL: nil, guideURL: nil, updates: [], pictures: [], stale: false)
        }

        let repoBase = "https://github.com/\(repo.owner)/\(repo.name)"
        let key = "recomp-about-\(repo.owner.lowercased())~\(repo.name.lowercased())"
        var saved = cache?.get(key, as: CachedAbout.self)?.value
        let currentTime = now()
        let paused = saved?.retryAfter.map { currentTime < $0 } ?? false

        if fetch && !paused {
            async let atomResult = fetchReleases(owner: repo.owner, name: repo.name, transport: transport)
            async let readmeResult = fetchPictures(owner: repo.owner, name: repo.name, transport: transport)
            let (updates, pictures) = await (atomResult, readmeResult)
            var next = saved ?? CachedAbout()
            if let updates { next.updates = updates }
            if let pictures { next.pictures = pictures }
            if updates != nil && pictures != nil {
                next.freshAt = now()
                next.retryAfter = nil
            } else {
                next.freshAt = nil
                next.retryAfter = now().addingTimeInterval(retryPause)
            }
            cache?.put(key, next, savedAt: now())
            saved = next
        }

        let fresh = saved?.freshAt.map { now().timeIntervalSince($0) < freshAge } ?? false
        let updates = (saved?.updates ?? []).map { u in
            RecompAbout.Update(version: u.version, title: u.title, text: u.text, at: u.at,
                               day: formatDay(Date(timeIntervalSince1970: TimeInterval(u.at))), url: u.url)
        }
        return RecompAbout(name: nonEmpty(entry?.name), version: version, history: history, minutes: minutes, lastPlayed: lastPlayed,
                           repoURL: repoBase, releasesURL: repoBase + "/releases", issuesURL: repoBase + "/issues",
                           guideURL: repoBase + "#readme", updates: updates, pictures: saved?.pictures ?? [], stale: !fresh)
    }

    /// The launcher's own count, for Steam's play bar.
    static func played(dataDirectory: URL, gameID: String) async -> (minutes: Int?, last: Int?) {
        let url = dataDirectory.appendingPathComponent("library.json")
        await RecompLauncher.waitUntilSettled { [url.path: LocalFile.modified(url.path)] }
        let entry = loadEntry(url: url, gameID: gameID)
        return (entry?.playedSecs.map { $0 / 60 }, entry?.lastPlayed.flatMap { $0 > 0 ? $0 : nil })
    }

    // MARK: - Local library.json decoding

    private struct Soft<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: any Decoder) throws { value = try? decoder.singleValueContainer().decode(T.self) }
    }

    private struct FlexInt: Decodable {
        let value: Int
        init(from decoder: any Decoder) throws {
            let c = try decoder.singleValueContainer()
            let number = (try? c.decode(Int.self))
                ?? (try? c.decode(Double.self)).flatMap { d -> Int? in
                    guard d.isFinite, d >= 0, d <= Double(UInt32.max) else { return nil }
                    return Int(exactly: d.rounded(.down))
                }
                ?? (try? c.decode(String.self)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let number, (0...Int(UInt32.max)).contains(number) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid number")
            }
            value = number
        }
    }

    private struct RawEntry: Decodable {
        var id, name, repo, tag, version: String?
        var installedAt, updatedAt, playedSecs, lastPlayed: Int?

        enum CodingKeys: String, CodingKey {
            case id, name, repo, tag, version
            case installedAt = "installed_at", updatedAt = "updated_at"
            case playedSecs = "played_secs", lastPlayed = "last_played"
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func str(_ k: CodingKeys) -> String? { (try? c.decodeIfPresent(Soft<String>.self, forKey: k))??.value }
            func int(_ k: CodingKeys) -> Int? { (try? c.decodeIfPresent(Soft<FlexInt>.self, forKey: k))??.value?.value }
            id = str(.id); name = str(.name); repo = str(.repo); tag = str(.tag); version = str(.version)
            installedAt = int(.installedAt); updatedAt = int(.updatedAt)
            playedSecs = int(.playedSecs); lastPlayed = int(.lastPlayed)
        }
    }

    private struct RawLibrary: Decodable {
        var installed: [String: RawEntry]
        enum CodingKeys: String, CodingKey { case installed }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let map = (try? c.decodeIfPresent(Soft<[String: Soft<RawEntry>]>.self, forKey: .installed))??.value ?? [:]
            installed = map.compactMapValues(\.value)
        }
    }

    private static func loadEntry(url: URL, gameID: String) -> RawEntry? {
        guard let data = PS3File.read(url, limit: 16 << 20),
              let library = try? JSONDecoder().decode(RawLibrary.self, from: data),
              let entry = library.installed[gameID],
              entry.id == nil || entry.id == gameID else { return nil }
        return entry
    }

    // MARK: - Network fetch

    private static func fetchReleases(owner: String, name: String, transport: any HTTPTransport) async -> [SavedUpdate]? {
        guard let url = URL(string: "https://github.com/\(owner)/\(name)/releases.atom"),
              let (data, status) = try? await transport.get(url),
              data.count <= responseLimit else { return nil }
        if status == 404 { return [] }
        guard status == 200 else { return nil }
        return parseReleasesAtom(data, owner: owner, name: name)
    }

    private static func fetchPictures(owner: String, name: String, transport: any HTTPTransport) async -> [RecompAbout.Picture]? {
        guard let url = URL(string: "https://raw.githubusercontent.com/\(owner)/\(name)/HEAD/README.md"),
              let (data, status) = try? await transport.get(url),
              data.count <= responseLimit else { return nil }
        if status == 404 { return [] }
        guard status == 200 else { return nil }
        return parseReadmePictures(data, owner: owner, name: name)
    }

    // MARK: - Atom releases parsing

    private static func parseReleasesAtom(_ data: Data, owner: String, name: String) -> [SavedUpdate]? {
        guard data.count <= responseLimit, !containsDTD(data) else { return nil }
        let parserDelegate = AtomParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = parserDelegate
        guard parser.parse(), parser.parserError == nil, parserDelegate.sawFeed else { return nil }

        let updates = parserDelegate.entries.compactMap { raw -> SavedUpdate? in
            guard let link = validateGitHubLink(raw.link, owner: owner, name: name),
                  let date = parseISO8601(raw.updated) else { return nil }
            let version = versionFromLink(link)
            let rawTitle = collapseWhitespace(raw.title)
            let useNotesTitle = rawTitle.isEmpty || isVersionOnly(rawTitle, version: version)
            let (notesTitle, notesText) = parseReleaseNotes(raw.content, extractTitle: useNotesTitle, entryTitle: rawTitle)
            let title = useNotesTitle ? (notesTitle ?? (rawTitle.isEmpty ? version : rawTitle)) : rawTitle
            return SavedUpdate(version: version, title: truncate(title, limit: maxTitleLength),
                               text: notesText, at: Int(date.timeIntervalSince1970), url: link.absoluteString)
        }
        return Array(updates.sorted { $0.at > $1.at }.prefix(updateLimit))
    }

    private final class AtomParser: NSObject, XMLParserDelegate {
        struct Entry {
            var title = "", updated = "", link = "", content = ""
        }
        var sawFeed = false
        var entries = [Entry]()
        private var current: Entry?
        private var entryDepth = 0
        private var activeField: String?
        private var buffer = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            if elementName == "feed", current == nil {
                sawFeed = true
                return
            }
            if elementName == "entry", sawFeed, current == nil {
                if entries.count < maxEntries { current = Entry() }
                entryDepth = 0
                return
            }
            guard current != nil else { return }
            entryDepth += 1
            guard entryDepth == 1 else { return }
            switch elementName {
            case "link":
                let rel = a["rel"]?.lowercased()
                if current?.link.isEmpty == true, rel == nil || rel == "alternate", let href = a["href"] {
                    current?.link = href.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case "title", "updated", "content":
                activeField = elementName
                buffer = ""
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            appendBuffer(string)
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            appendBuffer(String(decoding: data, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            if elementName == "entry", entryDepth == 0, let entry = current {
                entries.append(entry)
                current = nil
                activeField = nil
                buffer = ""
                return
            }
            guard current != nil else { return }
            if entryDepth == 1, activeField == elementName {
                switch elementName {
                case "title": current?.title = buffer
                case "updated": current?.updated = buffer
                case "content": current?.content = buffer
                default: break
                }
                activeField = nil
                buffer = ""
            }
            entryDepth = max(0, entryDepth - 1)
        }

        private func appendBuffer(_ piece: String) {
            guard let field = activeField else { return }
            let limit = field == "content" ? maxContentLength : maxFieldLength
            guard buffer.count < limit else { return }
            let remaining = limit - buffer.count
            buffer.append(contentsOf: piece.prefix(remaining))
        }
    }

    private static func validateGitHubLink(_ raw: String, owner: String, name: String) -> URL? {
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(), scheme == "https",
              let host = components.host?.lowercased(), host == "github.com",
              components.user == nil, components.password == nil, components.port == nil,
              !components.path.contains(".."),
              components.path.lowercased().hasPrefix("/\(owner.lowercased())/\(name.lowercased())/"),
              let url = components.url else { return nil }
        return url
    }

    private static func versionFromLink(_ url: URL) -> String {
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path
        let marker = "/releases/tag/"
        let rawTag: String
        if let range = path.range(of: marker) {
            let tail = String(path[range.upperBound...])
            rawTag = tail.removingPercentEncoding ?? tail
        } else {
            rawTag = url.lastPathComponent
        }
        return stripLeadingV(rawTag)
    }

    private static func stripLeadingV(_ tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "v" || first == "V",
              let second = trimmed.dropFirst().first, second.isASCII && second.isNumber else { return trimmed }
        return String(trimmed.dropFirst())
    }

    private static func isVersionOnly(_ title: String, version: String) -> Bool {
        var clean = title.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n-:–—.")).lowercased()
        let lowVer = version.lowercased()
        for prefix in ["release ", "version "] {
            if clean.hasPrefix(prefix) { clean.removeFirst(prefix.count) }
        }
        clean = clean.trimmingCharacters(in: .whitespaces)
        if clean == lowVer || clean == "v" + lowVer { return true }
        let body = clean.hasPrefix("v") ? clean.dropFirst() : clean[...]
        let allowed = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyz._+-")
        return !body.isEmpty
            && body.contains(where: { $0.isASCII && $0.isNumber })
            && body.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = f1.date(from: text) { return date }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: text)
    }

    // MARK: - HTML release notes extraction

    private struct NoteBlock {
        enum Kind { case heading(Int), listItem, paragraph }
        var kind: Kind
        var text = ""
        var leadingStrong: String?
        var inAlert = false
        var inSkippedSection = false
    }

    private static func parseReleaseNotes(_ html: String, extractTitle: Bool, entryTitle: String = "") -> (title: String?, text: String) {
        let blocks = extractBlocks(html)
        var primary = [(kind: NoteBlock.Kind, text: String, leadingStrong: String?)]()
        var fallback = [String]()
        let lowEntryTitle = entryTitle.lowercased()

        for block in blocks {
            let text = stripIssueNumbers(collapseWhitespace(block.text))
            guard !text.isEmpty else { continue }
            if case .heading = block.kind, isSkippedHeading(text) { continue }
            if case .paragraph = block.kind, isSkippedHeading(text) { continue }
            if block.inAlert || block.inSkippedSection {
                fallback.append(text)
                continue
            }
            let strong = block.leadingStrong
                .map { stripIssueNumbers(collapseWhitespace($0)) }
                .flatMap { !$0.isEmpty && !isSkippedHeading($0) ? $0 : nil }
            primary.append((block.kind, text, strong))
        }

        // Drop a leading heading/paragraph that simply repeats the release title.
        if !extractTitle, !lowEntryTitle.isEmpty, let first = primary.first,
           first.text.lowercased() == lowEntryTitle {
            primary.removeFirst()
        }

        var chosenTitle: String?
        if extractTitle {
            for i in primary.indices {
                let item = primary[i]
                if case .heading = item.kind { continue }
                if let strong = item.leadingStrong, let candidate = cutTitle(strong) {
                    chosenTitle = candidate
                    let remainder = removeLeadingPhrase(candidate, orRaw: strong, from: primary[i].text)
                    primary[i].text = capitalizeFirstLetter(remainder)
                    break
                }
                if case .listItem = item.kind, let candidate = cutTitle(item.text) {
                    chosenTitle = candidate
                    let remainder = removeLeadingPhrase(candidate, orRaw: nil, from: primary[i].text)
                    primary[i].text = capitalizeFirstLetter(remainder)
                    break
                }
            }
        }

        let bodyParts = primary.map(\.text).filter { !$0.isEmpty }
        let chosenParts = bodyParts.isEmpty && chosenTitle == nil ? fallback : bodyParts
        let joined = joinSentences(chosenParts)
        let cleaned = truncate(collapseWhitespace(joined), limit: maxTextLength)
        return (chosenTitle, cleaned.lowercased() == "no content." ? "" : cleaned)
    }

    private static func extractBlocks(_ html: String) -> [NoteBlock] {
        let chars = Array(html)
        var blocks = [NoteBlock]()
        var current = NoteBlock(kind: .paragraph)
        var inStrong = false
        var strongAtStart = false
        var strongBuffer = ""
        var inListItem = false
        var skipUntil: String?
        var divDepth = 0
        var alertDivDepths = [Int]()
        var skippedSectionLevel: Int?
        var i = 0

        func flush() {
            if inStrong {
                let s = strongBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if strongAtStart, current.leadingStrong == nil, !s.isEmpty { current.leadingStrong = s }
                strongBuffer = ""
                inStrong = false
                strongAtStart = false
            }
            let trimmed = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if case .heading(let level) = current.kind {
                    let norm = normalizeHeading(trimmed)
                    if skippedSections.contains(norm) {
                        skippedSectionLevel = level
                    } else if let skipLevel = skippedSectionLevel, level <= skipLevel {
                        skippedSectionLevel = nil
                    }
                }
                current.inSkippedSection = skippedSectionLevel != nil
                blocks.append(current)
            }
            current = NoteBlock(kind: inListItem ? .listItem : .paragraph,
                                inAlert: !alertDivDepths.isEmpty,
                                inSkippedSection: skippedSectionLevel != nil)
        }

        while i < chars.count {
            if chars[i] == "<" {
                if i + 3 < chars.count, chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
                    i += 4
                    while i + 2 < chars.count, !(chars[i] == "-" && chars[i + 1] == "-" && chars[i + 2] == ">") { i += 1 }
                    i = min(chars.count, i + 3)
                    continue
                }
                guard let gt = chars[i...].firstIndex(of: ">") else { break }
                let inside = String(chars[(i + 1)..<gt]).trimmingCharacters(in: .whitespacesAndNewlines)
                i = gt + 1
                let closing = inside.hasPrefix("/")
                let body = closing ? inside.dropFirst() : inside[...]
                let name = String(body.prefix { !$0.isWhitespace && $0 != "/" }).lowercased()

                if let skip = skipUntil {
                    if closing && name == skip { skipUntil = nil }
                    continue
                }
                if !closing && (name == "script" || name == "style" || name == "svg") {
                    skipUntil = name
                    continue
                }
                switch name {
                case "div":
                    flush()
                    if !closing {
                        divDepth += 1
                        let attrs = parseHTMLAttributes(String(body.dropFirst(name.count)))
                        if let cls = attrs["class"]?.lowercased(), cls.contains("markdown-alert") {
                            alertDivDepths.append(divDepth)
                            current.inAlert = true
                        }
                    } else {
                        if alertDivDepths.last == divDepth { alertDivDepths.removeLast() }
                        divDepth = max(0, divDepth - 1)
                        current.inAlert = !alertDivDepths.isEmpty
                    }
                case "strong", "b":
                    if !closing {
                        strongAtStart = current.text.allSatisfy(\.isWhitespace)
                        inStrong = true
                        strongBuffer = ""
                    } else if inStrong {
                        let s = strongBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                        if strongAtStart, current.leadingStrong == nil, !s.isEmpty { current.leadingStrong = s }
                        strongBuffer = ""
                        inStrong = false
                        strongAtStart = false
                    }
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    flush()
                    let level = Int(String(name.dropFirst())) ?? 6
                    current = NoteBlock(kind: closing ? .paragraph : .heading(level),
                                        inAlert: !alertDivDepths.isEmpty,
                                        inSkippedSection: skippedSectionLevel != nil)
                case "li":
                    flush()
                    inListItem = !closing
                    current = NoteBlock(kind: closing ? .paragraph : .listItem,
                                        inAlert: !alertDivDepths.isEmpty,
                                        inSkippedSection: skippedSectionLevel != nil)
                case "p", "tr", "hr", "pre", "blockquote", "details", "summary", "table", "ul", "ol":
                    if closing && (name == "ul" || name == "ol") { inListItem = false }
                    if inListItem && name == "p" {
                        if !current.text.isEmpty && current.text.last != " " { current.text.append(" ") }
                    } else {
                        flush()
                    }
                case "br", "td", "th":
                    if !current.text.isEmpty && current.text.last != " " { current.text.append(" ") }
                    if inStrong && !strongBuffer.isEmpty && strongBuffer.last != " " { strongBuffer.append(" ") }
                default:
                    break
                }
                continue
            }
            if skipUntil != nil {
                i += 1
                continue
            }
            var end = i
            while end < chars.count, chars[end] != "<" { end += 1 }
            let decoded = decodeEntities(String(chars[i..<end]))
            current.text.append(decoded)
            if inStrong { strongBuffer.append(decoded) }
            i = end
        }
        flush()
        return blocks
    }

    private static func normalizeHeading(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n:.-–—!#")).lowercased()
    }

    private static func isSkippedHeading(_ text: String) -> Bool {
        skippedHeadings.contains(normalizeHeading(text))
    }

    private static func cutOffset(in chars: [Character]) -> Int {
        for i in chars.indices {
            let c = chars[i]
            let nextIsBreak = i + 1 >= chars.count || chars[i + 1].isWhitespace
            if c == ":" && nextIsBreak { return i }
            if (c == "." || c == "!" || c == "?") && nextIsBreak {
                let prefix = String(chars[...i]).lowercased()
                let isAbbrev = c == "." && abbrevSuffixes.contains {
                    prefix.hasSuffix($0) && (prefix.count == $0.count || prefix.dropLast($0.count).last?.isWhitespace == true)
                }
                if !isAbbrev { return i }
            }
        }
        return chars.count
    }

    private static func cutTitle(_ raw: String) -> String? {
        var text = collapseWhitespace(raw)
        guard !text.isEmpty else { return nil }
        let chars = Array(text)
        let cut = cutOffset(in: chars)
        text = String(chars[..<cut]).trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n:-–—"))
        guard !text.isEmpty else { return nil }
        return truncate(text, limit: maxTitleLength)
    }

    private static func removeLeadingPhrase(_ title: String, orRaw raw: String?, from text: String) -> String {
        let trimChars = CharacterSet(charactersIn: " \t\r\n:-–—.,;!?")
        if let raw, let r = text.range(of: raw, options: [.anchored, .caseInsensitive]) {
            var copy = text
            copy.removeSubrange(r)
            copy = collapseWhitespace(copy).trimmingCharacters(in: trimChars)
            // "**Stereoscopic 3D** (Display > 3D display, off by default): the scene is…"
            if copy.hasPrefix("("), let close = copy.firstIndex(of: ")") { copy = String(copy[copy.index(after: close)...]) }
            return copy.trimmingCharacters(in: trimChars)
        }
        let chars = Array(text)
        let cut = cutOffset(in: chars)
        if cut < chars.count {
            return collapseWhitespace(String(chars[cut...])).trimmingCharacters(in: trimChars)
        }
        return ""
    }

    private static func capitalizeFirstLetter(_ text: String) -> String {
        guard let first = text.first, first.isASCII, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func joinSentences(_ parts: [String]) -> String {
        var out = ""
        for part in parts {
            guard !part.isEmpty else { continue }
            if out.isEmpty {
                out = part
            } else if let last = out.last, ".!?:;…".contains(last) {
                out += " " + part
            } else {
                out += ". " + part
            }
        }
        return out
    }

    // MARK: - README picture extraction

    static func parseReadmePictures(_ data: Data, owner: String, name: String) -> [RecompAbout.Picture] {
        guard data.count <= responseLimit,
              let base = URL(string: "https://raw.githubusercontent.com/\(owner)/\(name)/HEAD/") else { return [] }
        let markdown = stripFencedCodeAndComments(String(decoding: data, as: UTF8.self))
        let chars = Array(markdown)
        var seen = Set<String>()
        var pictures = [RecompAbout.Picture]()
        var i = 0

        func add(rawURL: String, rawAlt: String) {
            guard pictures.count < pictureLimit,
                  let resolved = resolvePictureURL(rawURL, base: base),
                  !isBannedPicture(url: resolved, alt: rawAlt),
                  seen.insert(resolved.absoluteString).inserted else { return }
            pictures.append(.init(url: resolved.absoluteString, caption: meaningfulCaption(rawAlt)))
        }

        while i < chars.count, pictures.count < pictureLimit {
            // Markdown image: ![alt](target)
            if chars[i] == "!", i + 1 < chars.count, chars[i + 1] == "[",
               let closeBracket = findMatchingBracket(chars, from: i + 1),
               closeBracket + 1 < chars.count, chars[closeBracket + 1] == "(",
               let closeParen = findClosingParen(chars, from: closeBracket + 1) {
                let alt = String(chars[(i + 2)..<closeBracket])
                let inner = String(chars[(closeBracket + 2)..<closeParen])
                let target = extractMarkdownURL(inner)
                add(rawURL: target, rawAlt: decodeEntities(alt))
                i = closeParen + 1
                continue
            }
            // HTML image tag: <img ...>
            if chars[i] == "<", hasPrefixCI(chars, at: i + 1, "img"),
               i + 4 < chars.count, chars[i + 4].isWhitespace || chars[i + 4] == "/" || chars[i + 4] == ">",
               let gt = chars[i...].prefix(4_000).firstIndex(of: ">") {
                let attrs = parseHTMLAttributes(String(chars[(i + 4)..<gt]))
                if let src = attrs["src"] {
                    add(rawURL: decodeEntities(src), rawAlt: decodeEntities(attrs["alt"] ?? ""))
                }
                i = gt + 1
                continue
            }
            i += 1
        }
        return pictures
    }

    private static func stripFencedCodeAndComments(_ text: String) -> String {
        var withoutComments = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i] == "<", i + 3 < chars.count, chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
                i += 4
                while i + 2 < chars.count, !(chars[i] == "-" && chars[i + 1] == "-" && chars[i + 2] == ">") { i += 1 }
                i = min(chars.count, i + 3)
                continue
            }
            withoutComments.append(chars[i])
            i += 1
        }
        var out = [String]()
        var fence: (char: Character, count: Int)?
        for line in withoutComments.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop(while: { $0 == " " })
            if let f = fence {
                let run = trimmed.prefix(while: { $0 == f.char }).count
                if run >= f.count, trimmed.dropFirst(run).allSatisfy(\.isWhitespace) { fence = nil }
                continue
            }
            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            if leadingSpaces <= 3, let first = trimmed.first, first == "`" || first == "~" {
                let run = trimmed.prefix(while: { $0 == first }).count
                if run >= 3 {
                    fence = (first, run)
                    continue
                }
            }
            out.append(String(line))
        }
        return out.joined(separator: "\n")
    }

    private static func resolvePictureURL(_ raw: String, base: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let resolved = URL(string: trimmed, relativeTo: base)?.standardized.absoluteURL,
              var components = URLComponents(url: resolved, resolvingAgainstBaseURL: false) else { return nil }

        // Rewrite github.com/<owner>/<repo>/(blob|raw)/<ref>/<path> -> raw.githubusercontent.com/<owner>/<repo>/<ref>/<path>
        if components.host?.lowercased() == "github.com" {
            let parts = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true)
            if parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" {
                components.host = "raw.githubusercontent.com"
                components.percentEncodedPath = "/" + ([parts[0], parts[1]] + parts[3...]).joined(separator: "/")
                if let items = components.queryItems {
                    let filtered = items.filter { !($0.name.lowercased() == "raw" && ($0.value == nil || $0.value == "true" || $0.value == "1")) }
                    components.queryItems = filtered.isEmpty ? nil : filtered
                }
            }
        }

        guard let scheme = components.scheme?.lowercased(), scheme == "https",
              let host = components.host?.lowercased(),
              components.user == nil, components.password == nil, components.port == nil,
              isAllowedImageHost(host) else { return nil }

        let path = components.path
        let ext = (path as NSString).pathExtension.lowercased()
        let isUserAttachment = host == "github.com" && path.hasPrefix("/user-attachments/assets/") && path.count > "/user-attachments/assets/".count
        guard imageExtensions.contains(ext) || isUserAttachment else { return nil }
        return components.url
    }

    private static func isAllowedImageHost(_ host: String) -> Bool {
        if host.contains("..") { return false }
        if host == "raw.githubusercontent.com" || host == "github.com" || host == "user-images.githubusercontent.com" {
            return true
        }
        return host.hasSuffix(".githubusercontent.com") && host.count > ".githubusercontent.com".count
    }

    private static func isBannedPicture(url: URL, alt: String) -> Bool {
        let path = url.path.lowercased()
        let filename = url.lastPathComponent.lowercased()
        let lowAlt = alt.lowercased()
        let normAlt = lowAlt.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-")
        if bannedPicturePrefixes.contains(where: { filename.hasPrefix($0) }) { return true }
        return bannedPictureTerms.contains { path.contains($0) || lowAlt.contains($0) || normAlt.contains($0) }
    }

    private static func meaningfulCaption(_ alt: String) -> String {
        let clean = collapseWhitespace(alt)
        guard !clean.isEmpty else { return "" }
        let low = clean.lowercased()
        if !low.contains(" "), imageExtensions.contains((low as NSString).pathExtension) { return "" }
        var stem = low
        for ext in imageExtensions where stem.hasSuffix("." + ext) {
            stem.removeLast(ext.count + 1)
            break
        }
        let stripped = stem.trimmingCharacters(in: CharacterSet(charactersIn: "0123456789 _-.:"))
        if stripped.isEmpty || genericCaptions.contains(stripped) { return "" }
        return truncate(clean, limit: maxCaptionLength)
    }

    // MARK: - Linear text & HTML helpers

    private static func findMatchingBracket(_ chars: [Character], from open: Int) -> Int? {
        var depth = 0
        for i in open..<min(chars.count, open + 4_000) {  // unclosed ones would read the rest of the file, each
            if chars[i] == "[" { depth += 1 }
            else if chars[i] == "]" {
                depth -= 1
                if depth == 0 { return i }
            }
        }
        return nil
    }

    private static func findClosingParen(_ chars: [Character], from open: Int) -> Int? {
        var depth = 0
        for i in open..<min(chars.count, open + 4_000) {  // unclosed ones would read the rest of the file, each
            if chars[i] == "(" { depth += 1 }
            else if chars[i] == ")" {
                depth -= 1
                if depth == 0 { return i }
            }
        }
        return nil
    }

    private static func extractMarkdownURL(_ inner: String) -> String {
        let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), let close = trimmed.firstIndex(of: ">") {
            return String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
        }
        return String(trimmed.prefix { !$0.isWhitespace })
    }

    private static func parseHTMLAttributes(_ raw: String) -> [String: String] {
        var attrs = [String: String]()
        let chars = Array(raw)
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace || chars[i] == "/" { i += 1 }
            let nameStart = i
            while i < chars.count, !chars[i].isWhitespace && chars[i] != "=" && chars[i] != "/" { i += 1 }
            let key = String(chars[nameStart..<i]).lowercased()
            guard !key.isEmpty else { break }
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            guard i < chars.count, chars[i] == "=" else { continue }
            i += 1
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            guard i < chars.count else { break }
            let value: String
            if chars[i] == "\"" || chars[i] == "'" {
                let quote = chars[i]
                i += 1
                let start = i
                while i < chars.count, chars[i] != quote { i += 1 }
                value = String(chars[start..<i])
                if i < chars.count { i += 1 }
            } else {
                let start = i
                while i < chars.count, !chars[i].isWhitespace { i += 1 }
                value = String(chars[start..<i])
            }
            if attrs[key] == nil { attrs[key] = value }
        }
        return attrs
    }

    private static func hasPrefixCI(_ chars: [Character], at index: Int, _ target: String) -> Bool {
        let t = Array(target)
        guard index + t.count <= chars.count else { return false }
        for offset in t.indices where chars[index + offset].lowercased() != String(t[offset]) { return false }
        return true
    }

    /// Rejects DTD/entity declarations across UTF-8, UTF-16 (with or without BOM), and legacy single-byte encodings.
    private static func containsDTD(_ data: Data) -> Bool {
        for encoding: String.Encoding in [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian] {
            if let text = String(data: data, encoding: encoding),
               text.range(of: "<!doctype", options: .caseInsensitive) != nil
                || text.range(of: "<!entity", options: .caseInsensitive) != nil {
                return true
            }
        }
        return containsASCII(data, "<!doctype") || containsASCII(data, "<!entity")
    }

    private static func containsASCII(_ data: Data, _ lowercaseNeedle: String) -> Bool {
        let needle = Array(lowercaseNeedle.utf8)
        guard !needle.isEmpty, data.count >= needle.count else { return false }
        var matched = 0
        for byte in data {
            let lower = (65...90).contains(byte) ? byte + 32 : byte
            if lower == needle[matched] {
                matched += 1
                if matched == needle.count { return true }
            } else {
                matched = lower == needle[0] ? 1 : 0
            }
        }
        return false
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let chars = Array(text)
        var out = String()
        out.reserveCapacity(text.count)
        var i = 0
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "nbsp": " ", "mdash": "\u{2014}", "ndash": "\u{2013}", "hellip": "\u{2026}",
            "rsquo": "\u{2019}", "lsquo": "\u{2018}", "rdquo": "\u{201D}", "ldquo": "\u{201C}",
            "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}", "times": "\u{00D7}",
        ]
        while i < chars.count {
            if chars[i] == "&", let semi = chars[(i + 1)...].prefix(12).firstIndex(of: ";") {
                let entity = String(chars[(i + 1)..<semi])
                if let replacement = named[entity.lowercased()] {
                    out.append(replacement)
                    i = semi + 1
                    continue
                }
                if entity.hasPrefix("#") {
                    let body = entity.dropFirst()
                    let code: UInt32?
                    if body.hasPrefix("x") || body.hasPrefix("X") {
                        code = UInt32(body.dropFirst(), radix: 16)
                    } else {
                        code = UInt32(body, radix: 10)
                    }
                    if let code, let scalar = Unicode.Scalar(code) {
                        out.unicodeScalars.append(scalar)
                        i = semi + 1
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func stripIssueNumbers(_ text: String) -> String {
        guard text.contains("#") else { return text }
        let chars = Array(text)
        var out = String()
        out.reserveCapacity(text.count)
        var i = 0
        while i < chars.count {
            if chars[i] == "(", let close = chars[(i + 1)...].prefix(40).firstIndex(of: ")") {
                let inner = chars[(i + 1)..<close]
                if isIssueList(inner) {
                    if out.last == " ", close + 1 < chars.count, ".,;:!?".contains(chars[close + 1]) {
                        out.removeLast()
                    }
                    i = close + 1
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return collapseWhitespace(out)
    }

    private static func isIssueList(_ slice: ArraySlice<Character>) -> Bool {
        let parts = slice.split(separator: ",").map { $0.drop(while: \.isWhitespace) }
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            let body = part.reversed().drop(while: \.isWhitespace).reversed()
            return body.first == "#" && body.count > 1 && body.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }
        }
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit - 1))
        let cut: String
        if let space = head.lastIndex(where: \.isWhitespace), head.distance(from: head.startIndex, to: space) >= limit / 2 {
            cut = String(head[..<space])
        } else {
            cut = head
        }
        return cut.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n,:;-–—")) + "…"
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
