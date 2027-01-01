import Foundation

/// Extracts an original game's title from a recomp project's GitHub description.
/// Uses linear character/token scanning on the first 500 characters (no backtracking regexes).
enum RecompTitleExtractor {
    private static let maxLength = 500
    private static let platformWords: Set<String> = [
        "pc", "windows", "linux", "macos", "mac", "android", "ios", "ipados", "steam", "deck",
        "xbox", "playstation", "ps1", "ps2", "ps3", "ps4", "ps5", "psp", "psx", "nintendo",
        "switch", "wii", "u", "gamecube", "n64", "ds", "3ds", "usa", "native", "unofficial",
        "experimental", "a", "an", "vulkan", "metal", "arm64", "webassembly", "apple",
        "silicon", "direct3d", "bring", "no", "static", "port", "ports", "recomp",
        "recompiled", "recompiler", "recompilation", "requires", "x64", "x86", "360", "one",
        "version", "game", "games", "fighting", "homebrew", "rom", "roms", "dlc",
    ]
    /// Dropped from a title's start. Not every platform word: "Metal Gear Solid", "No More Heroes" and "Wii Sports" start with one too.
    private static let leadingNoise: Set<String> = [
        "pc", "windows", "linux", "android", "xbox", "360", "ps1", "ps2", "ps3", "ps4", "ps5", "psp", "psx",
        "gamecube", "n64", "3ds", "usa", "native", "unofficial", "static",
    ]
    /// What a description names after "for", "with" or "in" that isn't the title.
    private static let techWords = platformWords.subtracting(["a", "an", "no", "one", "bring", "game", "games", "fighting", "version"])
        .union(["c", "c++", "rust", "rt64", "rexglue", "original"])
    private static let abbreviations: Set<String> = [
        "bros.", "vs.", "dr.", "mr.", "mrs.", "ms.", "st.", "jr.", "sr.", "no.", "vol.", "ft.", "mt.",
    ]
    private static let linkWords: Set<String> = [
        "of", "the", "and", "in", "to", "for", "a", "an", "vs", "vs.", "no", "with", "from", "at", "on", "de", "la",
    ]
    private static let triggers: Set<String> = [
        "port", "ports", "version", "recompilation", "recompiled", "decompilation",
        "recomp", "preview", "reimplementation", "toolkit", "project",
    ]
    private static let dropPrepositions: Set<String> = ["for", "with", "to", "from", "on", "in", "at", "and"]
    private static let trailingNoise: Set<String> = ["recompiled", "recompilation", "recomp", "port", "native", "pc"]
    private static let commaStopWords: Set<String> = [
        "by", "now", "built", "made", "with", "for", "from", "using", "featuring", "available", "out", "in", "on", "not", "no", "via", "run",
    ]
    private static let sentenceStarts = commaStopWords.union(["bring", "requires", "play", "plays", "runs", "works", "supports", "this", "it", "download"])
    private static let startMarkers = [
        " (", ":", " recompiled", " statically recompiled", " native", " static recompilation",
        " pc port", " \u{2014} ", " - ", " // ", " on pc", ", native",
    ]
    private static let inlineMarkers = [
        " pc port", " on pc", " recompiled", " statically recompiled", " native", " static recompilation", ", native",
    ]
    private static let stripPunct = CharacterSet(charactersIn: ".,;:!?()[]\"'\u{2014}\u{2013}")
    private static let okStripPunct = CharacterSet(charactersIn: ".,;:!?()[]'\u{2019}\"-&+")
    private static let trailingTrim = CharacterSet(charactersIn: " .:,-")

    static func extract(_ raw: String) -> String? {
        let normalized = String(raw.prefix(maxLength)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !normalized.isEmpty else { return nil }
        let chars = Array(normalized)
        let tokens = tokenize(chars)

        // 1. "<trigger> [project] of|for [the] TITLE" anywhere in the description.
        for (idx, tok) in tokens.enumerated() {
            let word = tok.text.trimmingCharacters(in: stripPunct).lowercased()
            guard triggers.contains(word) else { continue }
            var k = idx + 1
            if k < tokens.count, tokens[k].text.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?")).lowercased() == "project" {
                k += 1
            }
            guard k < tokens.count else { continue }
            let prep = tokens[k].text.lowercased()
            guard prep == "of" || prep == "for" else { continue }
            k += 1
            // Only skip lowercase "the", keeping capitalized "The" in titles like "The Darkness".
            if k < tokens.count, tokens[k].text == "the" { k += 1 }
            guard k < tokens.count else { continue }
            if let (candidate, _) = readTitle(in: chars, from: tokens[k].start, stopAtMarker: false) {
                let cleaned = tidy(candidate)
                if isUsable(cleaned) { return cleaned }
            }
        }

        // 2. TITLE at the very start, followed by a phrase marking it as the game.
        if let (candidate, endPos) = readTitle(in: chars, from: 0, stopAtMarker: true) {
            let tail = String(chars[endPos...]).lowercased()
            if startMarkers.contains(where: { tail.hasPrefix($0) }) {
                let cleaned = tidy(candidate)
                if isUsable(cleaned) { return cleaned }
            }
        }
        return nil
    }

    private struct Token {
        let text: String
        let start: Int
        let end: Int
    }

    private static func tokenize(_ chars: [Character]) -> [Token] {
        var out = [Token]()
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i] == " " { i += 1 }
            guard i < chars.count else { break }
            var j = i
            while j < chars.count, chars[j] != " " { j += 1 }
            out.append(Token(text: String(chars[i..<j]), start: i, end: j))
            i = j + 1
        }
        return out
    }

    private static func readTitle(in chars: [Character], from start: Int, stopAtMarker: Bool) -> (String, Int)? {
        var pos = start
        while pos < chars.count, chars[pos] == " " { pos += 1 }
        var outWords = [String]()
        var pending = [String]()
        var cur = pos
        var endPos = pos

        while cur < chars.count {
            if stopAtMarker, !outWords.isEmpty {
                let tail = String(chars[endPos...]).lowercased()
                if inlineMarkers.contains(where: { tail.hasPrefix($0) }) { break }
            }
            var sp = cur
            while sp < chars.count, chars[sp] != " " { sp += 1 }
            let raw = String(chars[cur..<sp])
            if raw == "\u{2014}" || raw == "\u{2013}" || raw == "-" || raw == "//" || raw == "->"
                || raw.hasPrefix("(") || (raw.hasPrefix("[") && !isBracketedYear(raw)) {
                break
            }
            if !outWords.isEmpty, isBracketedYear(raw) {
                outWords.append(raw)
                endPos = cur + raw.count
                cur = sp + 1
                continue
            }
            let versionCandidate = raw.trimmingTrailing(".,;:!?")
            if isVersion(versionCandidate) { break }

            let hasColon = raw.hasSuffix(":")
            let hasComma = raw.hasSuffix(",")
            let (core, stopped) = splitToken(raw)
            guard !core.isEmpty else { break }
            let lowCore = core.lowercased()

            if !outWords.isEmpty, pending.count < 3, !stopped, !hasColon, !hasComma, linkWords.contains(lowCore) {
                pending.append(core)
                cur = sp + 1
                continue
            }
            guard isWordStart(core) else { break }
            if pending.isEmpty, outWords.last?.hasSuffix("!") == true, sentenceStarts.contains(lowCore) { break }
            if let last = outWords.last, last.hasSuffix(","), commaStopWords.contains(lowCore) {
                outWords[outWords.count - 1] = String(last.dropLast())
                break
            }
            if !pending.isEmpty {
                outWords.append(contentsOf: pending)
                pending.removeAll()
            }
            let word = core + (hasColon ? ":" : hasComma ? "," : "")
            outWords.append(word)
            endPos = cur + word.count
            if stopped { break }
            cur = sp + 1
        }

        while let last = outWords.last, last == ":" || last == "," { outWords.removeLast() }
        guard !outWords.isEmpty else { return nil }
        return (outWords.joined(separator: " ").trimmingTrailing(":, "), endPos)
    }

    private static func splitToken(_ raw: String) -> (core: String, stopped: Bool) {
        let stripped = raw.trimmingTrailing(":;,")
        if abbreviations.contains(stripped.lowercased()) { return (stripped, false) }
        if isVersion(stripped) { return ("", true) }
        if let idx = stripped.firstIndex(where: { ".?()[]\u{2014}\u{2013}".contains($0) }) {
            return (String(stripped[..<idx]), true)
        }
        return (stripped, false)
    }

    private static func isWordStart(_ token: String) -> Bool {
        guard let first = token.first else { return false }
        if first.isUppercase || first.isNumber || first == "&" { return true }
        // Accept camelCase game titles such as "inFAMOUS".
        return first.isLowercase && token.dropFirst().contains(where: \.isUppercase)
    }

    private static func isVersion(_ token: String) -> Bool {
        let body = (token.hasPrefix("v") || token.hasPrefix("V")) ? token.dropFirst() : token[...]
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    private static func isBracketedYear(_ token: String) -> Bool {
        let chars = Array(token)
        guard chars.count == 6,
              (chars[0] == "(" && chars[5] == ")") || (chars[0] == "[" && chars[5] == "]") else { return false }
        return chars[1...4].allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func tidy(_ title: String) -> String {
        var parts = title.split(separator: " ").map(String.init)
        if parts.count >= 2, parts[0].lowercased() == "play" {
            parts.removeFirst()
        }
        if parts.count >= 3, parts[0].lowercased() == "the", parts[1].count == 4,
           parts[1].allSatisfy({ $0.isASCII && $0.isNumber }) {
            parts.removeFirst(2)
        }
        if parts.count >= 3, parts[0].lowercased() == "project", parts[1].hasSuffix(":") {
            parts.removeFirst(2)
        }
        if parts.count >= 3 {
            for i in 1..<(parts.count - 1) {
                let prep = parts[i].lowercased()
                let next = parts[i + 1].trimmingTrailing(".,;:!?").lowercased()
                if dropPrepositions.contains(prep), techWords.contains(next) {
                    parts = Array(parts[..<i])
                    break
                }
            }
        }
        while parts.count > 1, leadingNoise.contains(parts[0].trimmingTrailing(".,;:!?").lowercased()) {
            parts.removeFirst()
        }
        while let last = parts.last {
            if isBracketedYear(last) || isVersion(last) || trailingNoise.contains(last.trimmingTrailing(".,;:").lowercased()) {
                parts.removeLast()
            } else {
                break
            }
        }
        return parts.joined(separator: " ").trimmingTrailing(in: trailingTrim)
    }

    private static func isUsable(_ title: String) -> Bool {
        guard title.count > 2 else { return false }
        let words = title.split(separator: " ")
            .map { $0.trimmingCharacters(in: okStripPunct) }
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return false }
        return !words.allSatisfy { w in
            let low = w.lowercased()
            if platformWords.contains(low) { return true }
            if w.allSatisfy({ $0.isASCII && $0.isNumber }) { return true }
            if low.hasPrefix("v"), let second = low.dropFirst().first, second.isASCII && second.isNumber { return true }
            return false
        }
    }
}

/// Resolves real game names for RecompLauncher entries using metadata, GitHub descriptions, and fallback cleanup.
enum RecompNames {
    static let maxAge: TimeInterval = 30 * 86_400
    /// Saved when GitHub limits this address, which lasts up to an hour.
    private static let limitKey = "recomp-gh-limited"

    private struct CachedDescription: Codable, Sendable {
        var description: String?
    }

    private struct RepoResponse: Decodable {
        var description: String?
    }

    private static let fallbackWords: Set<String> = [
        "recomp", "recompiled", "recompilation", "port", "pc", "native", "unofficial",
    ]
    private static let edgePunct = CharacterSet(charactersIn: ":;,.-–—/|\\()[] \t\r\n")

    static func validRepo(_ repo: String) -> (owner: String, name: String)? {
        guard !repo.contains("..") else { return nil }
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let owner = String(parts[0]), name = String(parts[1])
        let allowed = { (c: UInt8) in
            (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 95 || c == 46 || c == 45
        }
        guard !owner.isEmpty, !name.isEmpty, owner != ".", name != ".",
              owner.utf8.allSatisfy(allowed), name.utf8.allSatisfy(allowed) else { return nil }
        return (owner, name)
    }

    /// Removes common recomp descriptors and leftover edge punctuation; returns `recompName` if nothing remains.
    static func fallback(_ recompName: String) -> String {
        let chars = Array(recompName)
        struct WordSpan { let lower: String; let start: Int; let end: Int }
        var spans = [WordSpan]()
        var i = 0
        while i < chars.count {
            if chars[i].isLetter || chars[i].isNumber {
                var j = i + 1
                while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
                spans.append(WordSpan(lower: String(chars[i..<j]).lowercased(), start: i, end: j))
                i = j
            } else {
                i += 1
            }
        }
        var remove = [Range<Int>]()
        var idx = 0
        while idx < spans.count {
            let w = spans[idx]
            if w.lower == "recompilation", idx + 1 < spans.count, spans[idx + 1].lower == "project",
               chars[w.end..<spans[idx + 1].start].allSatisfy(\.isWhitespace) {
                remove.append(w.start..<spans[idx + 1].end)
                idx += 2
                continue
            }
            if fallbackWords.contains(w.lower) {
                remove.append(w.start..<w.end)
            }
            idx += 1
        }
        var kept = String()
        var cursor = 0
        for r in remove {
            if cursor < r.lowerBound { kept.append(contentsOf: chars[cursor..<r.lowerBound]) }
            cursor = r.upperBound
        }
        if cursor < chars.count { kept.append(contentsOf: chars[cursor...]) }

        // Remove empty brackets left behind after dropping words such as "(PC Recomp)".
        var collapsed = kept.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for pair in [("(", ")"), ("[", "]")] {
            collapsed = collapsed.replacingOccurrences(of: "\(pair.0) \(pair.1)", with: "")
            collapsed = collapsed.replacingOccurrences(of: "\(pair.0)\(pair.1)", with: "")
        }
        collapsed = collapsed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let cleaned = collapsed.trimmingCharacters(in: edgePunct)
        return cleaned.isEmpty ? recompName : cleaned
    }

    static func resolve(games: [RecompLauncher.LibraryGame],
                        cache: DiskCache?,
                        transport: any HTTPTransport,
                        timeout: TimeInterval = 5,
                        now: @escaping @Sendable () -> Date = { Date() }) async -> [String: String] {
        var resolved = [String: String]()
        var pendingByGame = [String: (recompName: String, cacheKey: String)]()
        var missingRepos = [String: (owner: String, name: String)]()
        var cachedDescriptions = [String: String?]()
        let startedAt = now()
        let limited = cache?.get(limitKey, as: Bool.self).map { startedAt.timeIntervalSince($0.savedAt) < 3_600 } ?? false

        for game in games {
            // a. library.json `game`
            if let explicit = nonEmpty(game.game) {
                resolved[game.id] = explicit
                continue
            }
            // b. library.json `release_file.games`
            switch releaseFileName(game.releaseGames) {
            case .single(let name):
                resolved[game.id] = name
                continue
            case .pack:
                resolved[game.id] = game.name
                continue
            case .none:
                break
            }
            // c. GitHub description (strictly validated repo, 30-day cache)
            if let rawRepo = game.repo, let repo = validRepo(rawRepo) {
                let key = cacheKey(owner: repo.owner, name: repo.name)
                if let hit = cachedDescriptions[key] {
                    resolved[game.id] = hit.flatMap(RecompTitleExtractor.extract) ?? fallback(game.name)
                } else if let disk = cache?.get(key, as: CachedDescription.self),
                          startedAt.timeIntervalSince(disk.savedAt) < maxAge {
                    cachedDescriptions[key] = disk.value.description
                    resolved[game.id] = disk.value.description.flatMap(RecompTitleExtractor.extract) ?? fallback(game.name)
                } else if limited {
                    resolved[game.id] = fallback(game.name)
                } else {
                    pendingByGame[game.id] = (game.name, key)
                    missingRepos[key] = repo
                }
            } else {
                // d. Fallback cleanup
                resolved[game.id] = fallback(game.name)
            }
        }

        if !missingRepos.isEmpty {
            let fetched = await fetchDescriptions(missingRepos, cache: cache, transport: transport, timeout: timeout, now: now)
            for (gameID, info) in pendingByGame {
                let desc = fetched[info.cacheKey] ?? nil
                resolved[gameID] = desc.flatMap(RecompTitleExtractor.extract) ?? fallback(info.recompName)
            }
        }
        return resolved
    }

    private enum ReleaseName { case single(String), pack, none }

    private static func releaseFileName(_ games: [RecompLauncher.ReleaseGame]?) -> ReleaseName {
        guard let list = games, let first = list.first else { return .none }
        // Several entries are one game when all but one are editions of that one.
        let bases = list.filter { nonEmpty($0.editionOf) == nil }
        let game = list.count == 1 ? first : bases.count == 1 ? bases[0] : nil
        guard let game, list.count == 1 || nonEmpty(game.id) != nil && list.allSatisfy({ nonEmpty($0.editionOf).map { $0 == game.id } ?? true }) else { return .pack }
        return nonEmpty(game.name).map(ReleaseName.single) ?? .none
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// `~` cannot appear in valid GitHub owner or repo names, so this key is unique per repo and filesystem-safe.
    private static func cacheKey(owner: String, name: String) -> String {
        "recomp-gh-\(owner.lowercased())~\(name.lowercased())"
    }

    private final class FetchState: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<[String: String?], Never>?
        private let jobs: [(key: String, owner: String, name: String)]
        private var nextIndex = 0
        private var active = 0
        private var stopped = false
        private var results = [String: String?]()
        private var finished = false

        init(jobs: [(key: String, owner: String, name: String)], continuation: CheckedContinuation<[String: String?], Never>) {
            self.jobs = jobs
            self.continuation = continuation
        }

        func nextJob() -> (key: String, owner: String, name: String)? {
            lock.withLock {
                guard !stopped, nextIndex < jobs.count else { return nil }
                let job = jobs[nextIndex]
                nextIndex += 1
                active += 1
                return job
            }
        }

        func markRateLimited() {
            lock.withLock { stopped = true }
        }

        func finishJob(key: String, value: String??) -> Bool {
            let resumeWith: ([String: String?], CheckedContinuation<[String: String?], Never>)? = lock.withLock {
                if let value { results[key] = value }
                active -= 1
                let done = stopped || nextIndex >= jobs.count
                guard !finished, done, active == 0, let cont = continuation else { return nil }
                finished = true
                continuation = nil
                return (results, cont)
            }
            if let (out, cont) = resumeWith {
                cont.resume(returning: out)
                return true
            }
            return false
        }

        func finishIfIdle() -> Bool {
            let resumeWith: ([String: String?], CheckedContinuation<[String: String?], Never>)? = lock.withLock {
                guard !finished, active == 0, (stopped || nextIndex >= jobs.count), let cont = continuation else { return nil }
                finished = true
                continuation = nil
                return (results, cont)
            }
            if let (out, cont) = resumeWith {
                cont.resume(returning: out)
                return true
            }
            return false
        }

        func stopAndResume() {
            let pending: ([String: String?], CheckedContinuation<[String: String?], Never>)? = lock.withLock {
                stopped = true
                guard !finished, let cont = continuation else { return nil }
                finished = true
                continuation = nil
                return (results, cont)
            }
            if let (out, cont) = pending { cont.resume(returning: out) }
        }
    }

    private final class StateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var state: FetchState?
        private var timer: Task<Void, Never>?
        private var cancelled = false

        func attach(state: FetchState, timer: Task<Void, Never>) -> Bool {
            lock.withLock {
                self.state = state
                self.timer = timer
                return cancelled
            }
        }

        func cancel() {
            let (s, t): (FetchState?, Task<Void, Never>?) = lock.withLock {
                cancelled = true
                return (state, timer)
            }
            t?.cancel()
            s?.stopAndResume()
        }
    }

    private static let maxConcurrentFetches = 4

    private static func fetchDescriptions(_ repos: [String: (owner: String, name: String)],
                                          cache: DiskCache?,
                                          transport: any HTTPTransport,
                                          timeout: TimeInterval,
                                          now: @escaping @Sendable () -> Date) async -> [String: String?] {
        let jobs = repos.keys.sorted().map { key -> (key: String, owner: String, name: String) in
            let r = repos[key]!
            return (key, r.owner, r.name)
        }
        guard !jobs.isEmpty else { return [:] }
        let nanos = max(1, UInt64(timeout * 1_000_000_000))
        let workers = min(maxConcurrentFetches, jobs.count)
        let box = StateBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let state = FetchState(jobs: jobs, continuation: continuation)
                let timer = Task {
                    try? await Task.sleep(nanoseconds: nanos)
                    guard !Task.isCancelled else { return }
                    state.stopAndResume()
                }
                if box.attach(state: state, timer: timer) {
                    timer.cancel()
                    state.stopAndResume()
                    return
                }
                for _ in 0..<workers {
                    Task {
                        while let job = state.nextJob() {
                            guard let url = URL(string: "https://api.github.com/repos/\(job.owner)/\(job.name)") else {
                                if state.finishJob(key: job.key, value: nil) { timer.cancel() }
                                continue
                            }
                            let answer = try? await transport.get(url)
                            if let status = answer?.1, status == 403 || status == 429 {
                                cache?.put(limitKey, true, savedAt: now())
                                state.markRateLimited()
                            }
                            // A project that's gone (404) has no description either.
                            guard let (data, status) = answer, status == 200 || status == 404,
                                  let decoded = status == 404 ? RepoResponse() : try? JSONDecoder().decode(RepoResponse.self, from: data) else {
                                if state.finishJob(key: job.key, value: nil) { timer.cancel() }
                                continue
                            }
                            let clean = nonEmpty(decoded.description)
                            // Also when it's too late for this call: the next one has it.
                            cache?.put(job.key, CachedDescription(description: clean), savedAt: now())
                            if state.finishJob(key: job.key, value: .some(clean)) { timer.cancel() }
                        }
                        if state.finishIfIdle() { timer.cancel() }
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}

private extension String {
    func trimmingTrailing(_ chars: String) -> String {
        var out = self
        while let last = out.last, chars.contains(last) { out.removeLast() }
        return out
    }

    func trimmingTrailing(in set: CharacterSet) -> String {
        var scalars = unicodeScalars
        while let last = scalars.last, set.contains(last) { scalars.removeLast() }
        return String(scalars)
    }
}
