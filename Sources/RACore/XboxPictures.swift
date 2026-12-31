import Foundation

/// Which of Microsoft's achievement pictures belongs to which achievement of an Xbox 360 game. Its image server has the pictures
/// but only by number, so the numbers come with the app (scripts/xbox-pictures.py). The pictures don't.
struct XboxPictures: Sendable {
    static let shared = XboxPictures(Data(base64Encoded: data, options: .ignoreUnknownCharacters) ?? Data())

    private struct Game: Sendable {
        var titleID, name: UInt32
        var numbers: [UInt32: Int]
    }
    private var games = [Game]()

    /// Per game, little-endian: its title ID (4 bytes), its name's fingerprint (4) and the number of achievements (2),
    /// then for each its name's fingerprint (4) and its picture's number (2). Fingerprints are RPCS3Rarity's.
    init(_ bytes: Data) {
        let bytes = [UInt8](bytes)
        var p = 0
        func read(_ size: Int) -> UInt32 {
            defer { p += size }
            return (0..<size).reduce(0) { $0 | UInt32(bytes[p + $1]) << (8 * $1) }
        }
        while p + 10 <= bytes.count {
            var game = Game(titleID: read(4), name: read(4), numbers: [:])
            let count = Int(read(2))
            guard p + 6 * count <= bytes.count else { return }
            for _ in 0..<count {
                let name = read(4)
                game.numbers[name] = Int(read(2))
            }
            games.append(game)
        }
    }

    /// Picture addresses by achievement number, or nothing unless half of the names (three at least) are those of one game.
    func urls(_ entries: [RecompPictures.Entry], titles: [String]) -> [Int: URL] {
        var names = [UInt32: [Int]]()
        for entry in entries { names[RPCS3Rarity.fingerprint(entry.title), default: []].append(entry.id) }
        let titles = Set(titles.map { RPCS3Rarity.fingerprint(Titles.clean($0)) })
        // Yearly sports games share many names: of those that fit as well, the one with the game's own title.
        func order(_ game: Game) -> (Int, Int) { (names.keys.count { game.numbers[$0] != nil }, titles.contains(game.name) ? 1 : 0) }
        guard let best = games.max(by: { order($0) < order($1) }), order(best).0 >= max(3, (entries.count + 1) / 2) else { return [:] }
        var found = [Int: URL]()
        let hex = String(best.titleID, radix: 16), id = String(repeating: "0", count: 8 - hex.count) + hex
        for (name, ids) in names where ids.count == 1 {
            guard let number = best.numbers[name] else { continue }
            found[ids[0]] = URL(string: "https://image-ssl.xboxlive.com/global/t.\(id)/ach/0/\(String(number, radix: 16))")
        }
        return found
    }
}
