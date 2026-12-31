import Foundation

/// About how many percent of players have each PS3 trophy. RPCS3 doesn't know, so these are estimates (scripts/ps3-rarity.py)
/// that come with the app. A game is found by its trophies' English names: its title and set ID differ per region.
struct RPCS3Rarity: Sendable {
    static let shared = RPCS3Rarity(Data(base64Encoded: data, options: .ignoreUnknownCharacters) ?? Data())

    private var sets = [[UInt32: Int]]()
    /// Fingerprint → the sets with that trophy.
    private var index = [UInt32: [Int]]()

    /// Per set: the number of trophies (2 bytes), then for each its name's fingerprint (4) and percent (1), little-endian.
    /// 255 is a game too few players have for a percentage. It's there so it isn't taken for one that resembles it.
    init(_ bytes: Data) {
        let bytes = [UInt8](bytes)
        var p = 0
        while p + 2 <= bytes.count {
            let count = Int(bytes[p]) | Int(bytes[p + 1]) << 8
            p += 2
            guard p + 5 * count <= bytes.count else { return }
            var set = [UInt32: Int]()
            for _ in 0..<count {
                let name = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[p + $1]) << (8 * $1) }
                set[name] = Int(bytes[p + 4])
                index[name, default: []].append(sets.count)
                p += 5
            }
            sets.append(set)
        }
    }

    /// Percent by trophy number, or nothing unless four in five names are those of one game. They have to be a good part of
    /// that game's too (all of them with its DLC): an episode has the names of the collection it's in.
    func percents(_ trophies: [TrophyMetadata.Entry]) -> [Int: Int] {
        let names = trophies.map { Self.fingerprint($0.name) }
        var hits = [Int: Int]()
        for name in Set(names) { for set in index[name] ?? [] { hits[set, default: 0] += 1 } }
        // Of those that fit as well, the one nearest in size, then the one with more players, which is first.
        func order(_ hit: (key: Int, value: Int)) -> (Int, Int, Int) { (-hit.value, abs(sets[hit.key].count - trophies.count), hit.key) }
        guard trophies.count >= 4, let best = hits.min(by: { order($0) < order($1) }),
              best.value * 5 >= trophies.count * 4, best.value * 5 >= sets[best.key].count * 2 else { return [:] }
        var found = [Int: Int]()
        for (trophy, name) in zip(trophies, names) { found[trophy.id] = sets[best.key][name].flatMap { $0 <= 100 ? $0 : nil } }
        return found
    }

    /// FNV-1a of a name's letters and digits, as sources differ in case and punctuation. The same as in scripts/ps3-rarity.py.
    static func fingerprint(_ name: String) -> UInt32 {
        var hash: UInt32 = 0x811C9DC5
        for c in name.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch c.value {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0xC0..<0x2000, 0x3040...:
                for byte in (c.isASCII ? c.properties.lowercaseMapping : String(c)).utf8 { hash = (hash ^ UInt32(byte)) &* 0x01000193 }
            default: break
            }
        }
        return hash
    }

    static func text(_ percent: Int) -> String {
        "\(percent < 1 ? "Under 1%" : "About \(percent)%") of players have this trophy (estimate)"
    }
}
