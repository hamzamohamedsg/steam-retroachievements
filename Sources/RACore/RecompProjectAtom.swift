import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

extension RecompProject {
    // MARK: - Atom releases parsing

    static func parseReleasesAtom(_ data: Data, owner: String, name: String) -> [SavedUpdate]? {
        guard data.count <= responseLimit, !containsDTD(data) else { return nil }
        let parserDelegate = AtomParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = parserDelegate
        guard parser.parse(), parser.parserError == nil, parserDelegate.sawFeed else { return nil }

        let canonical = canonicalFeedRepo(parserDelegate.feedLink) ?? (owner, name)
        let updates = parserDelegate.entries.compactMap { raw -> SavedUpdate? in
            guard let link = validateGitHubLink(raw.link, owner: canonical.owner, name: canonical.name),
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
        var feedLink = ""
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
            if sawFeed, current == nil, elementName == "link", feedLink.isEmpty {
                let rel = a["rel"]?.lowercased()
                if rel == "alternate" || rel == nil, let href = a["href"] {
                    feedLink = href.trimmingCharacters(in: .whitespacesAndNewlines)
                }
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

    /// Extracts `(owner, name)` from a redirected GitHub releases feed's `<link rel="alternate" href="https://github.com/owner/name/releases"/>`.
    private static func canonicalFeedRepo(_ raw: String) -> (owner: String, name: String)? {
        guard !raw.isEmpty,
              let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "github.com",
              components.user == nil, components.password == nil, components.port == nil,
              !components.path.contains("..") else { return nil }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].lowercased() == "releases",
              let repo = RecompNames.validRepo("\(parts[0])/\(parts[1])") else { return nil }
        return repo
    }

    private static func validateGitHubLink(_ raw: String, owner: String, name: String) -> URL? {
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(), scheme == "https",
              let host = components.host?.lowercased(), host == "github.com",
              components.user == nil, components.password == nil, components.port == nil,
              !components.path.contains(".."),
              components.path.lowercased().hasPrefix("/\(owner.lowercased())/\(name.lowercased())/releases/"),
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

    static func stripLeadingV(_ tag: String) -> String {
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
}
