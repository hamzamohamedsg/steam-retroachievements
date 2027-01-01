import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol HTTPTransport: Sendable {
    /// Body and HTTP status.
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int)
    /// `get` plus the seconds of the reply's Retry-After header, if it had one.
    func response(_ url: URL, headers: [String: String]) async throws -> (data: Data, status: Int, retryAfter: Double?)
}

public extension HTTPTransport {
    func response(_ url: URL, headers: [String: String]) async throws -> (data: Data, status: Int, retryAfter: Double?) {
        let (data, status) = try await get(url, headers: headers)
        return (data, status, nil)
    }
    func get(_ url: URL) async throws -> (Data, Int) { try await get(url, headers: [:]) }
}

public struct URLSessionTransport: HTTPTransport {
    // The timeouts are on the session as well: on Windows a request's own timeoutInterval isn't always honoured.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    public init() {}
    public func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
        let (data, status, _) = try await response(url, headers: headers)
        return (data, status)
    }

    public func response(_ url: URL, headers: [String: String]) async throws -> (data: Data, status: Int, retryAfter: Double?) {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("steam-retroachievements/0.1", forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await Self.session.data(for: request)
        let http = response as? HTTPURLResponse
        return (data, http?.statusCode ?? 0, http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
    }
}

public enum RAError: Error, Equatable { case badCredentials, http(Int), decoding, network }

public protocol RAProviding: Sendable {
    func gameList(consoleId: Int) async throws -> [RAGameListEntry]
    func gameProgress(gameId: Int) async throws -> RAGameProgress
    /// 50 games of the user's play history, newest first, starting at `offset`.
    func recentlyPlayed(offset: Int) async throws -> [RARecentGame]
    /// The user's unlocks from the last `minutes`.
    func recentUnlocks(minutes: Int) async throws -> [RAUnlock]
}

public final class RAClient: RAProviding {
    let credentials: RACredentials
    let transport: HTTPTransport

    public init(credentials: RACredentials, transport: HTTPTransport = URLSessionTransport()) {
        self.credentials = credentials; self.transport = transport
    }

    public func checkCredentials() async throws {
        struct Profile: Decodable {
            let user: String
            enum CodingKeys: String, CodingKey { case user = "User" }
        }
        let data: Data
        do { data = try await request("API_GetUserProfile.php", ["u": credentials.username]) }
        catch RAError.http(404) { throw RAError.badCredentials }
        // A successful HTTP status alone can be a captive portal or an empty profile.
        guard let profile = try decode(Profile?.self, data), !profile.user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RAError.badCredentials }
    }

    public func gameList(consoleId: Int) async throws -> [RAGameListEntry] {
        try decode([RAGameListEntry].self, try await request("API_GetGameList.php", ["i": "\(consoleId)", "h": "1"]))
    }

    public func gameProgress(gameId: Int) async throws -> RAGameProgress {
        try decode(RAGameProgress.self, try await request("API_GetGameInfoAndUserProgress.php", ["g": "\(gameId)", "u": credentials.username, "a": "1"]))
    }

    public func recentlyPlayed(offset: Int) async throws -> [RARecentGame] {
        try decode([RARecentGame].self, try await request("API_GetUserRecentlyPlayedGames.php", ["u": credentials.username, "c": "\(Library.pageSize)", "o": "\(offset)"]))
    }

    public func recentUnlocks(minutes: Int) async throws -> [RAUnlock] {
        try decode([RAUnlock].self, try await request("API_GetUserRecentAchievements.php", ["u": credentials.username, "m": "\(minutes)"]))
    }

    func request(_ endpoint: String, _ params: [String: String]) async throws -> Data {
        guard let url = Self.url(base: "https://retroachievements.org/API/\(endpoint)", params: params.merging(["y": credentials.apiKey]) { $1 }) else {
            throw RAError.network
        }
        // URLError descriptions include the request URL, and with it the API key: never let them escape.
        let data: Data, status: Int
        do { (data, status) = try await transport.get(url) } catch { throw RAError.network }
        if status == 401 { throw RAError.badCredentials }
        guard (200..<300).contains(status) else { throw RAError.http(status) }
        return data
    }

    /// Builds the query by hand: URLComponents leaves "&" and "+" unescaped inside values, which would corrupt an API key.
    static func url(base: String, params: [String: String]) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        var pairs: [String] = []
        pairs.reserveCapacity(params.count)
        for (key, value) in params.sorted(by: { $0.key < $1.key }) {
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            pairs.append("\(key)=\(encoded)")
        }
        return URL(string: "\(base)?\(pairs.joined(separator: "&"))")
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try RADate.decoder.decode(type, from: data) } catch { throw RAError.decoding }
    }
}

/// An account change and writes by an earlier sync must not interleave. Keep public data
/// (game lists, artwork, etc.) reusable, and accept an older install's unlabelled cache once.
struct AccountFiles: Sendable {
    private static let lock = NSLock()
    private let note: URL
    private let name: String

    static func personal(_ key: String) -> Bool {
        key.hasPrefix("progress-") || key.hasPrefix("leaderboards-") || key.hasPrefix("masters-")
    }

    init(_ username: String, in data: URL) {
        note = data.appendingPathComponent("account.txt")
        name = username.lowercased()
        Self.lock.withLock {
            let fm = FileManager.default
            do {
                if fm.fileExists(atPath: note.path) {
                    guard try String(contentsOf: note, encoding: .utf8) != name else { return }
                    let cache = data.appendingPathComponent("cache")
                    if fm.fileExists(atPath: cache.path) {
                        for file in try fm.contentsOfDirectory(atPath: cache.path) where Self.personal(file) {
                            try fm.removeItem(at: cache.appendingPathComponent(file))
                        }
                    }
                    let history = data.appendingPathComponent("playtime.json")
                    if fm.fileExists(atPath: history.path) { try fm.removeItem(at: history) }
                }
                try fm.createDirectory(at: data, withIntermediateDirectories: true)
                try Data(name.utf8).write(to: note, options: .atomic)
            } catch {
                // Leave the old label in place. The new account can use the network without reading the old files.
            }
        }
    }

    func ifCurrent<T>(_ body: () -> T?) -> T? {
        Self.lock.withLock {
            guard (try? String(contentsOf: note, encoding: .utf8)) == name else { return nil }
            return body()
        }
    }
}

/// Small JSON-on-disk cache; each entry remembers when it was saved.
public final class DiskCache: @unchecked Sendable {
    let directory: URL
    private let account: AccountFiles?
    public convenience init(directory: URL) { self.init(directory: directory, account: nil) }

    init(directory: URL, account: AccountFiles?) {
        self.directory = directory
        self.account = account
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    struct Entry<T: Codable>: Codable { var savedAt: Date; var value: T }

    public func get<T: Codable>(_ key: String, as: T.Type) -> (value: T, savedAt: Date)? {
        func read() -> Data? { try? Data(contentsOf: file(key)) }
        let bytes = if let account, AccountFiles.personal(key) { account.ifCurrent(read) } else { read() }
        guard let data = bytes,
              let e = try? RADate.decoder.decode(Entry<T>.self, from: data) else { return nil }
        return (e.value, e.savedAt)
    }

    public func put<T: Codable>(_ key: String, _ value: T, savedAt: Date = Date()) {
        guard let data = try? RADate.encoder.encode(Entry(savedAt: savedAt, value: value)) else { return }
        func write() -> Void? { try? data.write(to: file(key), options: .atomic) }
        if let account, AccountFiles.personal(key) { _ = account.ifCurrent(write) } else { _ = write() }
    }

    private func file(_ key: String) -> URL { directory.appendingPathComponent("\(key).json") }
}

/// Only overlapping requests share work. The next refresh can retry even after a failure.
private actor InFlight<Value: Sendable> {
    private var requests: [Int: Task<Value, Error>] = [:]

    func load(_ id: Int, _ fetch: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let request = requests[id] { return try await request.value }
        let request = Task { try await fetch() }
        requests[id] = request
        defer { requests[id] = nil }
        return try await request.value
    }
}

/// Game lists come from the cache for 7 days; progress always comes fresh and is cached for fallback.
public final class CachedRA: RAProviding, @unchecked Sendable {
    private let loadingLists = InFlight<[RAGameListEntry]>()
    private let loadingProgress = InFlight<RAGameProgress>()
    private let loadingHistory = InFlight<[RARecentGame]>()
    private var recentHistory: (games: [RARecentGame], savedAt: Date)?
    static let gameListMaxAge: TimeInterval = 7 * 86_400
    /// Manual refresh can re-fetch a game list older than an hour to pick up newly published sets or ROM hashes.
    static let refreshListMaxAge: TimeInterval = 3600
    let client: RAProviding
    let cache: DiskCache
    let now: @Sendable () -> Date
    private let lock = NSLock()
    /// Each list read from disk once: they run to megabytes, and matching one shortcut asks for the same one several times.
    private var lists: [Int: (value: [RAGameListEntry], savedAt: Date)] = [:]

    public init(client: RAProviding, cache: DiskCache, now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client; self.cache = cache; self.now = now
    }

    public func gameList(consoleId: Int) async throws -> [RAGameListEntry] {
        try await gameList(consoleId: consoleId, maxAge: Self.gameListMaxAge)
    }

    func gameList(consoleId: Int, maxAge: TimeInterval) async throws -> [RAGameListEntry] {
        if let hit = savedList(consoleId), now().timeIntervalSince(hit.savedAt) < maxAge {
            return hit.value
        }
        return try await loadingLists.load(consoleId) { [self] in
            // A previous download may have finished between the cache check and joining the request.
            let saved = savedList(consoleId)
            if let saved, now().timeIntervalSince(saved.savedAt) < maxAge { return saved.value }
            do {
                let list = try await client.gameList(consoleId: consoleId)
                let savedAt = now()
                cache.put("gamelist-\(consoleId)", list, savedAt: savedAt)
                lock.withLock { lists[consoleId] = (list, savedAt) }
                return list
            } catch {
                if let saved { return saved.value }
                throw error
            }
        }
    }

    private func savedList(_ consoleId: Int) -> (value: [RAGameListEntry], savedAt: Date)? {
        lock.withLock {
            if lists[consoleId] == nil { lists[consoleId] = cache.get("gamelist-\(consoleId)", as: [RAGameListEntry].self) }
            return lists[consoleId]
        }
    }

    public func gameProgress(gameId: Int) async throws -> RAGameProgress {
        try await loadingProgress.load(gameId) { [self] in
            let p = try await client.gameProgress(gameId: gameId)
            cache.put("progress-\(gameId)", p, savedAt: now())
            return p
        }
    }

    public func recentlyPlayed(offset: Int) async throws -> [RARecentGame] {
        try await loadingHistory.load(offset) { [client] in try await client.recentlyPlayed(offset: offset) }
    }

    /// Steam asks for the library immediately after a playtime sync. Reuse the completed pages for that
    /// request only. A playtime refresh (including one after closing a game) always asks RA again.
    func playedGames(forLibrary: Bool) async throws -> [RARecentGame] {
        if forLibrary, let saved = lock.withLock({ let saved = recentHistory; recentHistory = nil; return saved }),
           now().timeIntervalSince(saved.savedAt) < 30 { return saved.games }
        var played: [RARecentGame] = [], seen = Set<Int>(), offset = 0
        while true {
            try Task.checkCancellation()
            let games = try await recentlyPlayed(offset: offset), before = played.count
            for game in games where seen.insert(game.gameId).inserted { played.append(game) }
            if games.count < Library.pageSize || played.count == before { break }
            offset += games.count
        }
        if !forLibrary { lock.withLock { recentHistory = (played, now()) } }
        return played
    }

    public func recentUnlocks(minutes: Int) async throws -> [RAUnlock] { try await client.recentUnlocks(minutes: minutes) }

    public func cachedProgress(gameId: Int) -> (value: RAGameProgress, savedAt: Date)? {
        cache.get("progress-\(gameId)", as: RAGameProgress.self)
    }
}
