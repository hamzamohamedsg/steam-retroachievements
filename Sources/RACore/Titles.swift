import Foundation

public enum Titles {
    /// A display title from a ROM file name or shortcut name: no folder, extension, or `(...)`/`[...]` tags.
    public static func clean(_ fileOrName: String) -> String {
        var s = (fileOrName as NSString).lastPathComponent
        if let dot = s.lastIndex(of: ".") {
            let ext = s[s.index(after: dot)...]
            if (1...4).contains(ext.count), ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
                s = String(s[..<dot])
            }
        }
        s = s.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: "", options: .regularExpression)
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

    /// The keys of every name RA gives a game: "Spirits & Spells | Castleween" goes by either.
    public static func keys(_ title: String) -> Set<String> {
        Set(title.split(separator: "|").map { key(String($0)) }.filter { !$0.isEmpty })
    }

    /// What a shortcut's game can be called: by its name in Steam (whose slashes and dots are part of the title) or its ROM's file name.
    static func keys(name: String, rom: String?) -> Set<String> {
        Set([key(name), rom.map { key(clean($0)) } ?? ""].filter { !$0.isEmpty })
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
