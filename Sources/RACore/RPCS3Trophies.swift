import Foundation

/// Local, read-only. Serial identifies the game, TROPDIR identifies its sets,
/// and the selected user owns the state. No title guesses or RA match records.
struct RPCS3Trophies: LocalSource {
    let library: RPCS3Library
    let game: RPCS3Game

    struct Snapshot: LocalSnapshot {
        var profile: String
        var states: [String: PS3File.State]
        var sets: [String]
        /// Installed sets whose state can't be read right now.
        var unreadable = Set<String>()

        var isComplete: Bool { unreadable.isEmpty }
        func states(of id: String) -> [String: PS3File.State] { states.filter { $0.key.hasPrefix("rpcs3:\(id):") } }

        /// A set RPCS3 is writing keeps what it last said.
        mutating func mergeUnreadable(from previous: Self) {
            guard previous.profile == profile else { return }
            for id in unreadable {
                let kept = previous.states(of: id)
                if !kept.isEmpty { states.merge(kept) { $1 }; unreadable.remove(id) }
            }
        }
    }

    var clockOffset: TimeInterval { library.clockOffset(game.serial) }

    private func folder(_ id: String) -> URL { library.trophies.appendingPathComponent(id) }
    private func key(_ id: String, _ number: Int) -> String { "rpcs3:\(id):\(number)" }

    /// When each set's state was last saved, asked of the folder on Windows so RPCS3's save never fails.
    func saved() -> [String: Date?] {
        Dictionary(uniqueKeysWithValues: game.sets.keys.map { id in
            #if os(Windows)
            // Never call PS3File.child/FileManager.fileExists here on Windows: opening a handle collides with RPCS3 saves.
            let path = folder(id).appendingPathComponent("TROPUSR.DAT").path
            #else
            let path = PS3File.child(folder(id), named: "TROPUSR.DAT").path
            #endif
            return (path, LocalFile.modified(path))
        })
    }

    // RPCS3 replaces TROPUSR.DAT on save. Read only the small state tables on
    // the existing running-shortcut timer. A torn/locked file is never a reset:
    // nil when it leaves nothing to show, else the set is named in `unreadable`.
    func snapshot() -> Snapshot? {
        var states = [String: PS3File.State](), unreadable = Set<String>()
        for id in game.sets.keys {
            let dir = folder(id)
            guard FileManager.default.fileExists(atPath: dir.path) else { continue }
            guard let bytes = PS3File.read(PS3File.child(dir, named: "TROPUSR.DAT")),
                  let table = PS3File.states(bytes) else { unreadable.insert(id); continue }
            for (number, state) in table { states[key(id, number)] = state }
        }
        if states.isEmpty, !unreadable.isEmpty { return nil }
        return Snapshot(profile: library.trophies.path, states: states, sets: game.sets.keys.sorted(), unreadable: unreadable)
    }

    func panel(_ snapshot: Snapshot?, artwork: Bool = true) -> PanelPayload { panel(snapshot, artwork: artwork, first: 0) }

    /// `first`: without `artwork`, how many unlocked and how many locked trophies get their picture all the same.
    func panel(_ snapshot: Snapshot?, artwork: Bool, first: Int) -> PanelPayload {
        var p = PanelPayload(state: .noSet, message: "No trophy set found for this game.", consoleId: Consoles.ps3.id)
        p.provider = .rpcs3
        var details = [PanelPayload.Detail(label: "Serial", value: game.serial), .init(label: "RPCS3 user", value: library.profile)]
        if let region = game.region { details.append(.init(label: "Region", value: region)) }
        let cover = artwork ? PS3File.png(PS3File.read(game.icon)) : nil
        p.game = .init(localID: game.key, title: game.title, consoleName: Consoles.ps3.name, iconURL: cover ?? "", raURL: "", details: details)
        guard !game.sets.isEmpty else { return p }
        p.state = .error
        p.message = "Trophy data is incomplete or busy. Waiting for RPCS3."
        guard let snapshot else { return p }
        let day = PanelBuilder.dayText(.current, .current)
        var rows = [PanelPayload.Row](), pictures = [String: () -> String?](), skipped = 0
        for id in snapshot.sets {
            guard let path = game.sets[id], !snapshot.unreadable.contains(id) else { skipped += 1; continue }
            let dir = folder(id)
            lazy var archive = PS3File.read(path, limit: 64 << 20).flatMap(PS3File.Archive.init)
            let localized = "TROP_\(library.language).SFM"
            let sources = [localized, "TROPCONF.SFM", "TROP.SFM"]
            let hasNames: (TrophyMetadata) -> Bool = { $0.entries.contains { !$0.name.isEmpty } }
            let installedNamed = sources.lazy.compactMap { PS3File.read(PS3File.child(dir, named: $0)).flatMap(TrophyMetadata.parse) }.first(where: hasNames)
            let archiveNamed = [localized, "TROP.SFM", "TROPCONF.SFM"].lazy.compactMap { archive?[$0].flatMap(TrophyMetadata.parse) }.first(where: hasNames)
            let fallbackInstalled = sources.lazy.compactMap { PS3File.read(PS3File.child(dir, named: $0)).flatMap(TrophyMetadata.parse) }.first
            let fallbackArchive = [localized, "TROP.SFM", "TROPCONF.SFM"].lazy.compactMap { archive?[$0].flatMap(TrophyMetadata.parse) }.first
            let metadata = installedNamed ?? archiveNamed ?? fallbackInstalled ?? fallbackArchive
            guard let metadata, metadata.communicationID.map({ $0 == id || $0 == String(id.prefix(9)) }) ?? true else {
                p.message = "Trophy information unavailable. Start this game in RPCS3 to install its trophies."
                skipped += 1
                continue
            }
            // Found by the English names, which the usual list has whatever language is shown. Not from the archive for a
            // whole library at once (no `artwork`): it can be big.
            var percents = RPCS3Rarity.shared.percents(metadata.entries)
            for inGame in artwork ? [false, true] : [false] {
                for name in ["TROP_01.SFM", "TROP_18.SFM", "TROP.SFM", "TROPCONF.SFM"] where percents.isEmpty {
                    guard let list = (inGame ? archive?[name] : PS3File.read(PS3File.child(dir, named: name))).flatMap(TrophyMetadata.parse) else { continue }
                    percents = RPCS3Rarity.shared.percents(list.entries)
                }
            }
            for entry in metadata.entries {
                let identifier = key(id, entry.id)
                // None for a trophy that a game update added: RPCS3 keeps the old, shorter TROPUSR.DAT next to the new list.
                let state = snapshot.states[identifier]
                let unlocked = state?.earned == true, date = state?.date
                let hidden = entry.hidden && !unlocked
                let file = String(format: "TROP%03d.PNG", entry.id)
                pictures[identifier] = { PS3File.png(PS3File.read(PS3File.child(dir, named: file))) ?? PS3File.png(archive?[file]) }
                let group = entry.group.flatMap { gid in
                    gid.isEmpty ? nil : metadata.groups[gid] ?? "Group " + gid
                }
                rows.append(.init(localID: identifier,
                                  title: entry.name,
                                  description: entry.detail,
                                  grade: entry.grade, group: group ?? (game.sets.count > 1 ? id : nil),
                                  badgeURL: "", unlocked: unlocked, hardcore: false,
                                  rarityText: percents[entry.id].map(RPCS3Rarity.text),
                                  unlockedDay: date.map(day), rarity: percents[entry.id].map(Double.init), unlockedAt: date.map { Int($0.timeIntervalSince1970) }, missable: false, hidden: hidden ? true : nil))
            }
        }
        guard !rows.isEmpty else { return p }
        p.achievements = rows.sorted {
            if $0.unlocked != $1.unlocked { return $0.unlocked }
            if $0.hidden != $1.hidden { return $1.hidden == true }  // last, as on Steam
            return ($0.unlockedAt ?? 0) > ($1.unlockedAt ?? 0)
        }
        var left = [true: first, false: first]
        for (i, row) in p.achievements.enumerated() {
            if !artwork {
                guard row.hidden != true, left[row.unlocked, default: 0] > 0 else { continue }
                left[row.unlocked, default: 0] -= 1
            }
            p.achievements[i].badgeURL = row.localID.flatMap { pictures[$0]?() } ?? ""
        }
        let earned = rows.filter(\.unlocked)
        let percent = earned.count * 100 / rows.count
        p.summary = .init(text: "\(earned.count)/\(rows.count) trophies (\(percent)%)", pointsText: "", percent: percent)
        p.state = .matched
        p.message = nil
        if skipped > 0 { p.notice = "\(skipped) of this game's \(snapshot.sets.count) trophy sets can't be read, so its trophies aren't shown." }
        return p
    }
}

typealias RPCS3Session = LocalSession<RPCS3Trophies>
typealias RPCS3Monitor = LocalMonitor<RPCS3Trophies>
