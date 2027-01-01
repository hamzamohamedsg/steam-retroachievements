import Foundation

extension RecompPictures {
    // MARK: - Source 3: RetroAchievements

    static func raConsoleID(_ code: String) -> Int? {
        let lower = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if let c = Consoles.forFolder(lower) { return c.id }
        switch lower {
        case "ds": return 18
        case "s32x": return 10
        default: return nil
        }
    }

    struct NetworkResult {
        var images: [Int: Data] = [:]
        var failed = false
    }

    static func findInRA(_ request: Request,
                                 titleKeys: Set<String>,
                                 consoleID: Int,
                                 ra: any RAProviding,
                                 transport: any HTTPTransport,
                                 deadline: ContinuousClock.Instant) async -> NetworkResult {
        guard !titleKeys.isEmpty else { return NetworkResult() }
        let listOutcome = await runTimed(deadline: deadline) { try await ra.gameList(consoleId: consoleID) }
        guard case .value(let games) = listOutcome else {
            return NetworkResult(images: [:], failed: true)
        }

        // Order matching games by title priority, preferring base games over subsets.
        let orderedKeys = request.titles.map { Titles.keys($0) }.filter { !$0.isEmpty }
        let matchingGames = games.compactMap { game -> (rank: Int, isSubset: Bool, game: RAGameListEntry)? in
            guard game.numAchievements > 0 else { return nil }
            let gKeys = Titles.keys(game.title)
            guard let rank = orderedKeys.firstIndex(where: { !$0.isDisjoint(with: gKeys) }) else { return nil }
            return (rank, Titles.subsetName(game.title) != nil, game)
        }.sorted { a, b in
            if a.isSubset != b.isSubset { return !a.isSubset }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.game.id < b.game.id
        }

        var failed = false
        for item in matchingGames.prefix(3) {
            if ContinuousClock.now >= deadline { failed = true; break }
            let progOutcome = await runTimed(deadline: deadline) { try await ra.gameProgress(gameId: item.game.id) }
            guard case .value(let progress) = progOutcome else {
                failed = true
                continue
            }
            let candidates = progress.achievements.map { ach in
                Candidate(nativeID: nil, title: ach.title, descriptions: [ach.description], payload: ach.badgeName)
            }
            guard let pairs = match(request.entries, candidates: candidates, confirmNativeID: false) else { continue }
            let targets: [(Int, URL)] = pairs.compactMap { entryID, badge in
                guard isSafeFilename(badge),
                      let url = URL(string: "https://media.retroachievements.org/Badge/\(badge).png") else { return nil }
                return (entryID, url)
            }
            let dl = await downloadImages(targets, transport: transport, deadline: deadline)
            if !dl.images.isEmpty {
                return NetworkResult(images: dl.images, failed: failed || dl.failed)
            }
            if dl.failed { failed = true }
        }
        return NetworkResult(images: [:], failed: failed)
    }

    // MARK: - Source 4: Steam

    private struct SteamSearchResponse: Decodable {
        struct Item: Decodable {
            var type: String?
            var id: Int
            var name: String
        }
        var items: [Item]?
    }

    private struct SteamAchievementsResponse: Decodable {
        struct Inner: Decodable {
            var achievements: [Achievement]?
        }
        struct Achievement: Decodable {
            var localized_name: String?
            var localized_desc: String?
            var icon: String?
        }
        var response: Inner?
    }

    private static let steamEditionSuffixes = [
        "the definitive edition", "definitive edition",
        "hd remastered", "hd remaster",
        "remastered edition", "remastered", "remaster",
        "hd edition", "hd",
        "the complete edition", "complete edition",
        "enhanced edition", "special edition", "ultimate edition",
        "game of the year edition", "goty edition",
        "director's cut", "directors cut",
    ]

    private static func stripEditionSuffixes(_ title: String) -> String {
        var s = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let seps = CharacterSet(charactersIn: " :-–—,™®©")
        for _ in 0..<2 {
            let lower = s.lowercased().trimmingCharacters(in: seps)
            var matched = false
            for suffix in steamEditionSuffixes {
                if lower.hasSuffix(suffix), lower.count > suffix.count {
                    let cutIdx = lower.index(lower.endIndex, offsetBy: -suffix.count)
                    let before = lower[..<cutIdx]
                    if let last = before.unicodeScalars.last, seps.contains(last) {
                        s = String(before).trimmingCharacters(in: seps)
                        matched = true
                        break
                    }
                }
            }
            if !matched { break }
        }
        return s
    }

    private static func steamCandidateRank(_ candidateName: String, titleKeys: Set<String>) -> Int? {
        let exact = Titles.key(candidateName)
        if !exact.isEmpty, titleKeys.contains(exact) { return 0 }
        let stripped = Titles.key(stripEditionSuffixes(candidateName))
        if !stripped.isEmpty, titleKeys.contains(stripped) { return 1 }
        return nil
    }

    static func findInSteam(_ request: Request,
                                    titleKeys: Set<String>,
                                    transport: any HTTPTransport,
                                    deadline: ContinuousClock.Instant) async -> NetworkResult {
        var seenTerms = Set<String>()
        var seenApps = Set<Int>()
        var failed = false

        for rawTitle in request.titles {
            let term = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seenTerms.insert(term.lowercased()).inserted else { continue }
            if ContinuousClock.now >= deadline { failed = true; break }
            guard let searchURL = steamSearchURL(term: term) else { continue }

            let searchRes = await fetchHTTP(searchURL, transport: transport, deadline: deadline)
            guard case .ok(let searchData) = searchRes else {
                if case .failed = searchRes { failed = true }
                if ContinuousClock.now >= deadline { break }
                continue
            }
            guard let parsedSearch = try? JSONDecoder().decode(SteamSearchResponse.self, from: searchData) else {
                failed = true
                continue
            }

            let candidates = (parsedSearch.items ?? []).compactMap { item -> (rank: Int, id: Int)? in
                guard item.type == nil || item.type == "app",
                      let rank = steamCandidateRank(item.name, titleKeys: titleKeys) else { return nil }
                return (rank, item.id)
            }.sorted { $0.rank < $1.rank }

            for app in candidates.prefix(4) {
                guard seenApps.insert(app.id).inserted else { continue }
                if ContinuousClock.now >= deadline { failed = true; break }
                guard let achURL = URL(string: "https://api.steampowered.com/IPlayerService/GetGameAchievements/v1/?appid=\(app.id)&language=english") else {
                    continue
                }
                let achRes = await fetchHTTP(achURL, transport: transport, deadline: deadline)
                guard case .ok(let achData) = achRes else {
                    if case .failed = achRes { failed = true }
                    if ContinuousClock.now >= deadline { break }
                    continue
                }
                guard let parsedAch = try? JSONDecoder().decode(SteamAchievementsResponse.self, from: achData) else {
                    failed = true
                    continue
                }
                let list = parsedAch.response?.achievements ?? []
                guard !list.isEmpty else { continue }

                let achCandidates = list.map { a in
                    Candidate(nativeID: nil,
                              title: a.localized_name ?? "",
                              descriptions: [a.localized_desc ?? ""],
                              payload: a.icon ?? "")
                }
                guard let pairs = match(request.entries, candidates: achCandidates, confirmNativeID: false) else { continue }
                let targets: [(Int, URL)] = pairs.compactMap { entryID, icon in
                    guard isSafeFilename(icon),
                          let url = URL(string: "https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/\(app.id)/\(icon)") else {
                        return nil
                    }
                    return (entryID, url)
                }
                let dl = await downloadImages(targets, transport: transport, deadline: deadline)
                if !dl.images.isEmpty {
                    return NetworkResult(images: dl.images, failed: failed || dl.failed)
                }
                if dl.failed { failed = true }
            }
        }
        return NetworkResult(images: [:], failed: failed)
    }

    private static func steamSearchURL(term: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let encoded = term.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://store.steampowered.com/api/storesearch/?cc=us&l=en&term=\(encoded)")
    }

    // MARK: - Bounded concurrent downloader & deadline helpers

    private enum TimedOutcome<T: Sendable>: Sendable {
        case value(T)
        case failed
    }

    private enum HTTPOutcome: Sendable {
        case ok(Data)
        case notFound
        case failed
    }

    private static func remainingNanos(until deadline: ContinuousClock.Instant) -> UInt64? {
        let now = ContinuousClock.now
        guard now < deadline else { return nil }
        let d = now.duration(to: deadline)
        let secs = max(0, d.components.seconds)
        let attos = max(0, d.components.attoseconds)
        return UInt64(secs) * 1_000_000_000 + UInt64(attos / 1_000_000_000)
    }

    private final class SingleWaitState<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<TimedOutcome<T>, Never>?
        private var task: Task<Void, Never>?
        private var done = false

        init(_ cont: CheckedContinuation<TimedOutcome<T>, Never>) { self.cont = cont }

        func attach(_ task: Task<Void, Never>) {
            let cancel = lock.withLock {
                if done { return true }
                self.task = task
                return false
            }
            if cancel { task.cancel() }
        }

        func finish(_ outcome: TimedOutcome<T>) {
            let pending: (CheckedContinuation<TimedOutcome<T>, Never>, Task<Void, Never>?)? = lock.withLock {
                guard !done, let c = cont else { return nil }
                done = true
                cont = nil
                let t = task
                task = nil
                return (c, t)
            }
            if let (c, t) = pending {
                t?.cancel()
                c.resume(returning: outcome)
            }
        }
    }

    private static func runTimed<T: Sendable>(deadline: ContinuousClock.Instant,
                                              _ work: @escaping @Sendable () async throws -> T) async -> TimedOutcome<T> {
        guard let nanos = remainingNanos(until: deadline) else { return .failed }
        return await withCheckedContinuation { cont in
            let state = SingleWaitState<T>(cont)
            let timer = Task {
                try? await Task.sleep(nanoseconds: max(1, nanos))
                guard !Task.isCancelled else { return }
                state.finish(.failed)
            }
            let job = Task {
                do {
                    let v = try await work()
                    timer.cancel()
                    state.finish(.value(v))
                } catch {
                    timer.cancel()
                    state.finish(.failed)
                }
            }
            state.attach(job)
        }
    }

    private static func fetchHTTP(_ url: URL,
                                  transport: any HTTPTransport,
                                  deadline: ContinuousClock.Instant) async -> HTTPOutcome {
        let res = await runTimed(deadline: deadline) { try await transport.get(url) }
        guard case .value(let (data, status)) = res else { return .failed }
        if status == 200 { return .ok(data) }
        if status == 404 { return .notFound }
        return .failed
    }

    private final class DownloadPoolState: @unchecked Sendable {
        private let lock = NSLock()
        private let targets: [(Int, URL)]
        private let transport: any HTTPTransport
        private var nextIndex = 0
        private var active = 0
        private var tasks: [Task<Void, Never>] = []
        private var images: [Int: Data] = [:]
        private var failed = false
        private var finished = false
        private var cont: CheckedContinuation<NetworkResult, Never>?
        private var timer: Task<Void, Never>?

        init(targets: [(Int, URL)], transport: any HTTPTransport, cont: CheckedContinuation<NetworkResult, Never>) {
            self.targets = targets
            self.transport = transport
            self.cont = cont
        }

        func start(nanos: UInt64) {
            let timerTask = Task { [self] in
                try? await Task.sleep(nanoseconds: max(1, nanos))
                guard !Task.isCancelled else { return }
                timeout()
            }
            lock.withLock { timer = timerTask }
            let initial = min(RecompPictures.maxDownloadConcurrency, targets.count)
            for _ in 0..<initial { launchNext() }
        }

        private func launchNext() {
            let item: (Int, URL)? = lock.withLock {
                guard !finished, nextIndex < targets.count else { return nil }
                let pair = targets[nextIndex]
                nextIndex += 1
                active += 1
                return pair
            }
            guard let (entryID, url) = item else { return }
            let task = Task { [self] in
                var gotImage: Data?
                var transientFailure = false
                do {
                    let (data, status) = try await transport.get(url)
                    if status == 200 {
                        if data.count <= RecompPictures.maxDownloadBytes && XboxGame.isImage(data) {
                            gotImage = data
                        }
                    } else if status != 404 {
                        transientFailure = true
                    }
                } catch {
                    transientFailure = true
                }
                completeOne(entryID: entryID, image: gotImage, transientFailure: transientFailure)
            }
            let cancel = lock.withLock {
                if finished { return true }
                tasks.append(task)
                return false
            }
            if cancel { task.cancel() }
        }

        private func completeOne(entryID: Int, image: Data?, transientFailure: Bool) {
            enum Action { case next, done(NetworkResult, CheckedContinuation<NetworkResult, Never>, Task<Void, Never>?) }
            let action: Action? = lock.withLock {
                guard !finished else { return nil }
                if let image { images[entryID] = image }
                if transientFailure { failed = true }
                active -= 1
                if nextIndex < targets.count {
                    return .next
                }
                if active == 0, let c = cont {
                    finished = true
                    cont = nil
                    let t = timer
                    timer = nil
                    tasks.removeAll()
                    return .done(NetworkResult(images: images, failed: failed), c, t)
                }
                return nil
            }
            switch action {
            case .next:
                launchNext()
            case .done(let result, let c, let t):
                t?.cancel()
                c.resume(returning: result)
            case nil:
                break
            }
        }

        private func timeout() {
            let pending: ([Task<Void, Never>], NetworkResult, CheckedContinuation<NetworkResult, Never>)? = lock.withLock {
                guard !finished, let c = cont else { return nil }
                finished = true
                failed = true
                cont = nil
                timer = nil
                let running = tasks
                tasks.removeAll()
                return (running, NetworkResult(images: images, failed: true), c)
            }
            if let (running, result, c) = pending {
                for task in running { task.cancel() }
                c.resume(returning: result)
            }
        }
    }

    static func downloadImages(_ targets: [(Int, URL)],
                                       transport: any HTTPTransport,
                                       deadline: ContinuousClock.Instant) async -> NetworkResult {
        guard !targets.isEmpty else { return NetworkResult() }
        guard let nanos = remainingNanos(until: deadline) else { return NetworkResult(images: [:], failed: true) }
        return await withCheckedContinuation { cont in
            let pool = DownloadPoolState(targets: targets, transport: transport, cont: cont)
            pool.start(nanos: nanos)
        }
    }
}
