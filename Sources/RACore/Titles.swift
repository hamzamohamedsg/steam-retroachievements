import Foundation

public enum Titles {
    /// A display title from a ROM file name or shortcut name: no folder, extension, or `(...)`/`[...]` tags.
    public static func clean(_ fileOrName: String) -> String {
        var s = (fileOrName as NSString).lastPathComponent
        let lower = s.lowercased()
        for compound in [".nkit.iso", ".nkit.gcz", ".iso.gz", ".bin.gz", ".img.gz"] where lower.hasSuffix(compound) {
            s = String(s.dropLast(compound.count))
            break
        }
        if let dot = s.lastIndex(of: ".") {
            let ext = s[s.index(after: dot)...]
            if (1...4).contains(ext.count), ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
                s = String(s[..<dot])
            }
        }
        s = s.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(
            of: #"(?i)(?:\s*[-–—]\s*|\s+)(?:(?:disc|disk|cd)\s*(?:[0-9]+(?:\s+of\s+[0-9]+)?|[a-d])|(?:rev\.?|ver\.?|version)\s+(?:v?[0-9]+(?:\.[0-9]+)*|[a-z]))$"#,
            with: "",
            options: .regularExpression
        )
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A title for display: moves trailing ", The"/A/An forward and drops alternate names after "|". RA tags stay put.
    public static func display(_ title: String) -> String {
        let first = title.split(separator: "|", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? title
        return first.replacingOccurrences(of: #"^((?:~[^~]*~\s*)*)(.+?),\s*(The|An|A)(?= - |:|\s*$)"#, with: "$1$3 $2", options: .regularExpression)
    }

    /// "Bonus" for RA's `Sonic the Hedgehog [Subset - Bonus]`; nil for a base game.
    public static func subsetName(_ title: String) -> String? {
        guard title.contains("[Subset - "), let r = title.range(of: #"\[Subset - ([^\]]+)\]"#, options: .regularExpression) else { return nil }
        return String(title[r].dropFirst("[Subset - ".count).dropLast())
    }

    /// Subsets of a ~Hack~ or ~Prototype~ belong to that version, even if the released game has the same name.
    static func family(_ title: String) -> String { key(title.replacingOccurrences(of: "~", with: " ")) }

    /// Every `|`-separated family key of a game title, carrying any leading `~Tag~` prefixes across aliases
    /// so subsets of multi-title games (`"Rockman X | Mega Man X"` ↔ `"Mega Man X [Subset - ...]"`) link together.
    static func families(_ title: String) -> Set<String> {
        let prefix = title.range(of: #"^(?:~[^~]*~\s*)+"#, options: .regularExpression).map { String(title[$0]) } ?? ""
        let body = prefix.isEmpty ? title : String(title.dropFirst(prefix.count))
        let parts = body.split(separator: "|").map { part -> String in
            let s = part.trimmingCharacters(in: .whitespaces)
            return family(s.hasPrefix("~") ? s : prefix + s)
        }.filter { !$0.isEmpty }
        return Set(parts)
    }

    private static let romanMap: [String: String] = [
        "ii": "2", "iii": "3", "iv": "4", "vi": "6", "vii": "7", "viii": "8",
        "ix": "9", "xi": "11", "xii": "12", "xiii": "13", "xiv": "14", "xv": "15",
    ]

    private static func romanNormalizedKey(_ title: String) -> String {
        let spaced = title.lowercased().replacingOccurrences(of: #"(?<![a-z0-9])(ii|iii|iv|vi|vii|viii|ix|xi|xii|xiii|xiv|xv)(?![a-z0-9])"#, with: " $1 ", options: .regularExpression)
        let replaced = spaced.split(whereSeparator: \.isWhitespace).map { romanMap[String($0)] ?? String($0) }.joined(separator: " ")
        return key(replaced)
    }

    /// The keys of every name RA gives a game: "Spirits & Spells | Castleween" goes by either.
    public static func keys(_ title: String) -> Set<String> {
        var out = Set<String>()
        for part in title.split(separator: "|") {
            let s = String(part)
            let k = key(s)
            if !k.isEmpty { out.insert(k) }
            let r = romanNormalizedKey(s)
            if !r.isEmpty { out.insert(r) }
        }
        return out
    }

    /// What a shortcut's game can be called: by its name in Steam (whose slashes and dots are part of the title) or its ROM's file name.
    static func keys(name: String, rom: String?) -> Set<String> {
        var out = Set<String>()
        for raw in [name, rom.map(clean) ?? ""] where !raw.isEmpty {
            let k = key(raw)
            if !k.isEmpty { out.insert(k) }
            let r = romanNormalizedKey(raw)
            if !r.isEmpty { out.insert(r) }
        }
        return out
    }

    /// A matching key that ignores case, accents, punctuation, RA's `~Tag~` prefixes and a leading/trailing "The", "A" or "An".
    public static func key(_ title: String) -> String {
        var s = title.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        s = s.replacingOccurrences(of: #"~[^~]*~|\([^)]*\)|\[[^\]]*\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "&", with: " and ")
        // "Legend of Zelda, The" and "Legend of Zelda, The: Ocarina", but not the ", the" inside "Breathe, theory".
        s = s.replacingOccurrences(of: #",\s*(the|an|a)(?![a-z0-9])"#, with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespaces)
        for article in ["the ", "an ", "a "] where s.hasPrefix(article) { s.removeFirst(article.count); break }
        return String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}
