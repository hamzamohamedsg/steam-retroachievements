import Foundation

extension RecompProject {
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

    static func parseHTMLAttributes(_ raw: String) -> [String: String] {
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
    static func containsDTD(_ data: Data) -> Bool {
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

    static func decodeEntities(_ text: String) -> String {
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

    static func stripIssueNumbers(_ text: String) -> String {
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

    static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func truncate(_ text: String, limit: Int) -> String {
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

    static func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
