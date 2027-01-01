import Foundation

extension SteamGridDBKey {
    // shortcut: masking only keeps the key out of plain text; anyone determined can recover it from the binary. Upgrade to a small proxy server if the key gets abused.
    static func unmask(_ bytes: [UInt8]) -> String { String(decoding: bytes.map { $0 ^ 0x5A }, as: UTF8.self) }
    static var value: String { unmask(masked) }
}

/// One image for `SteamClient.Apps.SetCustomArtworkForApp`: its asset type, file extension and base64 contents.
public struct ArtworkImage: Encodable, Equatable, Sendable {
    public var assetType: Int
    public var ext, data: String
}

/// SteamGridDB's best image URL per Steam library slot, without downloading images.
public struct ArtworkURLs: Codable, Equatable, Sendable {
    public var grid, wide, hero, logo: String?
    public init(grid: String? = nil, wide: String? = nil, hero: String? = nil, logo: String? = nil) {
        self.grid = grid; self.wide = wide; self.hero = hero; self.logo = logo
    }
}

/// This build was made without a SteamGridDB key, so it can't look anything up.
enum SteamGridDBError: Error { case noKey }

/// What a game will look like: the SteamGridDB game its title was taken for, and the first image of each kind.
struct ArtworkMatch: Codable, Equatable, Sendable {
    var game: SteamGridDB.Match?
    var images: [String: SteamGridDB.Option]
}

/// Library artwork from SteamGridDB. The key stays here: it goes only in the API's Authorization header, never in a URL or to Steam's page.
public struct SteamGridDB: Sendable {
    static let api = "https://www.steamgriddb.com/api/v2"
    /// Images cross the bridge to Steam as base64.
    static let maxImageBytes = 20 * 1_048_576
    /// Below this Dice score a search hit is a different game: no art beats wrong art.
    static let minScore = 0.5
    /// Images tried per kind before giving up on it.
    static let triesPerKind = 3
    private static let photo = "mimes=image/png,image/jpeg&types=static&nsfw=false&humor=false"
    private static let cutout = "mimes=image/png&types=static&nsfw=false&humor=false"
    /// Steam's asset types; nil is the icon, which Steam takes as a file instead.
    private static let kinds: [(name: String, assetType: Int?, path: String, query: String)] = [
        ("grid", 0, "grids", "dimensions=600x900&" + photo),
        ("wide", 3, "grids", "dimensions=920x430,460x215&" + photo),
        ("hero", 1, "heroes", photo),
        ("logo", 2, "logos", cutout),
        ("icon", nil, "icons", cutout),
    ]

    let key: String
    let transport: HTTPTransport
    /// Seconds to wait before a retry; tests replace it.
    let sleep: @Sendable (Double) async -> Void

    public init(transport: HTTPTransport = URLSessionTransport()) { self.init(key: SteamGridDBKey.value, transport: transport) }
    init(key: String, transport: HTTPTransport, sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.key = key; self.transport = transport; self.sleep = sleep
    }

    private struct Reply<T: Decodable>: Decodable { var success: Bool?; var data: [T] }
    struct Game: Decodable, Equatable { var id: Int; var name: String; var verified: Bool?; var release_date: Double? }
    private struct Art: Decodable {
        struct Author: Decodable { var name: String? }
        var url: String; var thumb: String?; var width, height: Int?; var style: String?; var author: Author?
    }

    /// A search hit for the "Choose artwork" dialog.
    public struct Match: Codable, Equatable, Sendable { public var id: Int; public var name: String; public var year: Int?; public var verified: Bool }
    /// One image the dialog can offer.
    public struct Option: Codable, Equatable, Sendable { public var url, thumb: String; public var width, height: Int?; public var style, author: String? }

    // MARK: matching

    /// ROM and RA names to something SteamGridDB knows: no trademark signs, tags, revision or disc suffixes, "Zelda, The" as "The Zelda".
    static func clean(_ title: String) -> String {
        var s = title
        for (pattern, template) in [
            ("\u{03A3}", " Sigma "),  // NINJA GAIDEN Σ2
            (#"[\u2122\u00AE\u00A9](?=\w)"#, " "), (#"[\u2122\u00AE\u00A9]"#, ""),  // PS3 titles have them
            (#"\.(zip|7z|nes|sfc|smc|gba|gbc|gb|n64|z64|v64|nds|3ds|iso|cue|chd|bin|gen|md|sms|gg|pce|a26|rom)$"#, ""),
            (#"\([^)]*\)|\[[^\]]*\]|~[^~]*~"#, " "),
            (#"\s+(?:Rev\s+[0-9A-Z]{1,2}|(?:Rev|Disc|Disk)\s*[0-9]+)\s*$"#, ""),
            (#"^(.+?),\s*(The|An|A)(?= - |:|\s*$)"#, "$2 $1"),
        ] { s = s.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive]) }
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Search terms in the order to try: the cleaned title, SteamGridDB's "Title: Subtitle" form, then the title without its subtitle.
    static func searchTerms(_ title: String) -> [String] {
        let cleaned = clean(title)
        let cut = [cleaned.range(of: ":"), cleaned.range(of: " - ")].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
        let base = cut.map { String(cleaned[..<$0.lowerBound]).trimmingCharacters(in: .whitespaces) } ?? ""
        // SteamGridDB lists most games once, whatever their editions.
        let plain = cleaned.replacingOccurrences(of: #"[\s:-]+(Game of the Year|GOTY|Greatest Hits|Complete|Ultimate|Special|Limited|Platinum|Essentials|Move|HD)( Edition)?$"#,
                                                 with: "", options: [.regularExpression, .caseInsensitive])
        var seen = Set<String>()
        return [cleaned, cleaned.replacingOccurrences(of: " - ", with: ": "), plain, base].filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static let roman = ["ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10",
                                "xi": "11", "xii": "12", "xiii": "13", "xiv": "14", "xv": "15"]
    private static func tokens(_ s: String) -> [String] {
        var t = s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if t.first == "the" { t.removeFirst() }
        return t.map { roman[$0] ?? $0 }
    }

    /// 1 for the same title; else the Dice overlap of the words, halved when both name different numbers (VII is not VIII), plus a little for verified games.
    static func score(_ query: String, _ name: String, verified: Bool = false) -> Double {
        let q = tokens(query), n = tokens(name)
        guard !q.isEmpty, !n.isEmpty else { return 0 }
        if q == n { return 1 }
        let a = Set(q), b = Set(n)
        var s = 2 * Double(a.intersection(b).count) / Double(a.count + b.count)
        let na = a.filter { $0.allSatisfy(\.isNumber) }, nb = b.filter { $0.allSatisfy(\.isNumber) }
        // "Grand Theft Auto" isn't IV either. A first game's 1 is often left out.
        if na != nb, !na.isEmpty && !nb.isEmpty || na.union(nb) != ["1"] { s *= 0.5 }
        return min(0.99, s + (verified ? 0.05 : 0))
    }

    /// The PS3's years: of two games with the same name, such as Sonic the Hedgehog, its own came out in one of these.
    static let ps3Years = 2006...2017

    /// Best first; of hits that score the same, one from `years`, then SteamGridDB's order.
    static func ranked(_ term: String, _ games: [Game], years: ClosedRange<Int>? = nil) -> [(game: Game, score: Double)] {
        func other(_ game: Game) -> Int { years.flatMap { years in match(game).year.map(years.contains) } == true ? 0 : 1 }
        return games.enumerated().map { ($0.offset, $0.element, score(term, $0.element.name, verified: $0.element.verified == true)) }
            .sorted { $0.2 != $1.2 ? $0.2 > $1.2 : (other($0.1), $0.0) < (other($1.1), $1.0) }.map { ($0.1, $0.2) }
    }

    private func hits(_ term: String) async throws -> [Game] {
        var pathSafe = CharacterSet.urlPathAllowed
        pathSafe.remove(charactersIn: "/+")
        guard let escaped = term.addingPercentEncoding(withAllowedCharacters: pathSafe) else { return [] }
        return try await list("/search/autocomplete/\(escaped)")
    }

    /// Every hit for what the user typed, best first.
    public func search(_ query: String) async throws -> [Match] {
        let term = Self.clean(query)
        guard !term.isEmpty else { return [] }
        return Self.ranked(term, try await hits(term)).map { Self.match($0.game) }
    }

    private static func match(_ g: Game) -> Match {
        Match(id: g.id, name: g.name, year: g.release_date.flatMap { Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: Date(timeIntervalSince1970: $0)).year }, verified: g.verified == true)
    }

    private func bestGame(title: String, years: ClosedRange<Int>? = nil) async throws -> Match? {
        for term in Self.searchTerms(title) {
            if let best = Self.ranked(term, try await hits(term), years: years).first, best.score >= Self.minScore { return Self.match(best.game) }
        }
        return nil
    }

    /// The game for a title (or the one picked by hand) and its first image of each kind, fetched together, without downloading any.
    func match(title: String, gameId: Int? = nil, years: ClosedRange<Int>? = nil, includeIcon: Bool = true) async throws -> ArtworkMatch {
        let game = gameId == nil ? try await bestGame(title: title, years: years) : nil
        guard let id = gameId ?? game?.id else { return ArtworkMatch(game: nil, images: [:]) }
        let images = try await withThrowingTaskGroup(of: (String, Option?).self) { group in
            for kind in Self.kinds where includeIcon || kind.name != "icon" { group.addTask { (kind.name, try await options(gameId: id, kind: kind.name).first) } }
            return try await group.reduce(into: [String: Option]()) { all, found in all[found.0] = found.1 }
        }
        return ArtworkMatch(game: game, images: images)
    }

    // MARK: images

    /// Empty when SteamGridDB has no convincing match; any kind it lacks is left out.
    /// Throws what should stop further requests: no key, a rate limit, a rejected key, no network.
    func art(title: String, kinds: Set<String>? = nil, years: ClosedRange<Int>? = nil) async throws -> (images: [ArtworkImage], icon: Data?) {
        guard let id = try await bestGame(title: title, years: years)?.id else { return ([], nil) }
        return try await art(gameId: id, kinds: kinds)
    }

    /// The first image URL for each of the 4 library slots (grid, wide, hero, logo), without downloading images.
    public func artURLs(title: String) async throws -> ArtworkURLs {
        guard !key.isEmpty else { return ArtworkURLs() }
        let images = try await match(title: title, includeIcon: false).images, found = images.mapValues(\.url)
        // Steam freezes for a moment while it unpacks a huge one, and only saved logos can be shrunk (`smallerLogo` in inject.js).
        let logo = images["logo"].map { opt -> String in
            let w = opt.width ?? 0, h = opt.height ?? 0
            return (w > 0 && h > 0 && w > 12_000_000 / h) ? opt.thumb : opt.url
        }
        return ArtworkURLs(grid: found["grid"], wide: found["wide"], hero: found["hero"], logo: logo)
    }

    /// `kinds`: only these; nil for all.
    func art(gameId: Int, kinds: Set<String>? = nil) async throws -> (images: [ArtworkImage], icon: Data?) {
        // All kinds at once: one after another took 10 round trips per game.
        let found = try await withThrowingTaskGroup(of: (Int, String, Data)?.self) { group in
            for (i, kind) in Self.kinds.enumerated() where kinds?.contains(kind.name) != false {
                group.addTask {
                    let found: [Art] = try await list("/\(kind.path)/game/\(gameId)?\(kind.query)")
                    for url in found.lazy.compactMap({ Self.imageURL($0.url) }).prefix(Self.triesPerKind) {
                        if let (ext, bytes) = await download(url, icon: kind.name == "icon") { return (i, ext, bytes) }
                    }
                    return nil
                }
            }
            return try await group.reduce(into: [Int: (String, Data)]()) { all, hit in if let hit { all[hit.0] = (hit.1, hit.2) } }
        }
        var images: [ArtworkImage] = [], icon: Data?
        for (i, kind) in Self.kinds.enumerated() {
            guard let (ext, bytes) = found[i] else { continue }
            if let assetType = kind.assetType { images.append(Self.image(assetType, ext, bytes)) } else { icon = bytes }
        }
        return (images, icon)
    }

    /// The images SteamGridDB has for a game, best rated first.
    public func options(gameId: Int, kind: String) async throws -> [Option] {
        guard let k = Self.kinds.first(where: { $0.name == kind }) else { return [] }
        let found: [Art] = try await list("/\(k.path)/game/\(gameId)?\(k.query)")
        return found.compactMap { a in
            guard let url = Self.imageURL(a.url) else { return nil }
            return Option(url: url.absoluteString, thumb: a.thumb.flatMap(Self.secureURL)?.absoluteString ?? url.absoluteString,
                          width: a.width, height: a.height, style: a.style, author: a.author?.name)
        }.prefix(40).map { $0 }
    }

    /// Downloads one image the user picked. Only SteamGridDB's own images: the page can't make the app fetch anything else.
    public func fetch(kind: String, url: String) async throws -> (image: ArtworkImage?, icon: Data?) {
        guard let k = Self.kinds.first(where: { $0.name == kind }), let url = Self.imageURL(url) else { throw RAError.decoding }
        guard let (ext, bytes) = await download(url, icon: kind == "icon") else { throw RAError.network }
        return (k.assetType.map { Self.image($0, ext, bytes) }, k.assetType == nil ? bytes : nil)
    }

    private static func image(_ assetType: Int, _ ext: String, _ bytes: Data) -> ArtworkImage {
        ArtworkImage(assetType: assetType, ext: ext, data: bytes.base64EncodedString())
    }

    /// Retries a rate limit or server error twice, waiting what Retry-After says (at most 10 s).
    private func list<T: Decodable>(_ path: String) async throws -> [T] {
        guard !key.isEmpty else { throw SteamGridDBError.noKey }
        guard let url = URL(string: Self.api + path) else { return [] }
        var attempt = 0
        while true {
            let r: (data: Data, status: Int, retryAfter: Double?)
            // URLError descriptions aren't let out, as in RAClient.
            do { r = try await transport.response(url, headers: ["Authorization": "Bearer \(key)"]) } catch { throw RAError.network }
            if (r.status == 429 || r.status >= 500) && attempt < 2 {
                let delay = r.retryAfter.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? Double(1 + 2 * attempt)
                await sleep(min(delay, 10))
                try Task.checkCancellation()
                attempt += 1
                continue
            }
            if r.status == 404 { return [] }
            guard (200..<300).contains(r.status) else { throw RAError.http(r.status) }
            // Not an answer this app understands: a failure to show, not "no images".
            guard let reply = try? JSONDecoder().decode(Reply<T>.self, from: r.data), reply.success != false else { throw RAError.decoding }
            return reply.data
        }
    }

    private func download(_ url: URL, icon: Bool) async -> (String, Data)? {
        guard let (data, status) = try? await transport.get(url), status == 200, data.count <= Self.maxImageBytes,
              let ext = Self.imageType(data), !icon || ext == "png" else { return nil }
        return (ext, data)
    }

    /// "png" or "jpg" by what's in the file, whatever its name says; nil for anything else.
    static func imageType(_ data: Data) -> String? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "png" }
        return data.starts(with: [0xFF, 0xD8, 0xFF]) ? "jpg" : nil
    }

    static func secureURL(_ s: String) -> URL? {
        guard let url = URL(string: s), url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased(), host == "steamgriddb.com" || host.hasSuffix(".steamgriddb.com") else { return nil }
        return url
    }

    /// Only SteamGridDB's own HTTPS images in a format Steam takes. A URL ending in "?" is an image removed by a takedown.
    static func imageURL(_ s: String) -> URL? {
        guard !s.hasSuffix("?"), let url = secureURL(s), ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }
}
