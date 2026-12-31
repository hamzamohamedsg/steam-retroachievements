import Foundation
import Testing
@testable import RACore

struct FakeRA: RAProviding {
    var lists: [Int: [RAGameListEntry]]
    func gameList(consoleId: Int) async throws -> [RAGameListEntry] { lists[consoleId] ?? [] }
    func gameProgress(gameId: Int) async throws -> RAGameProgress { fatalError("unused") }
    func recentlyPlayed(offset: Int) async throws -> [RARecentGame] { [] }
    func recentUnlocks(minutes: Int) async throws -> [RAUnlock] { [] }
}

struct FakeHasher: Fingerprinting {
    var result: HashResult
    var all: [ConsoleHash] = []
    func fingerprint(romPath: String, consoleId: Int) -> HashResult { result }
    func allFingerprints(romPath: String) -> [ConsoleHash] { all }
}

func smb(_ rom: String = "/r/nes/Super Mario Bros. (World).nes") -> ShortcutInfo {
    .init(appid: 1, name: "Super Mario Bros.", exe: raExe, launchOptions: "-L \"/c/fceumm_libretro.dylib\" \"\(rom)\"")
}

let smbEntry = RAGameListEntry(id: 1446, title: "Super Mario Bros.", consoleId: 7, consoleName: "NES/Famicom", imageIcon: "/Images/1.png", numAchievements: 30, hashes: ["abc"])

func matcher(_ result: HashResult, lists: [Int: [RAGameListEntry]] = [7: [smbEntry]], store: MatchStore = MatchStore(file: tempDir().appendingPathComponent("m.json"))) -> Matcher {
    Matcher(ra: FakeRA(lists: lists), hasher: FakeHasher(result: result), store: store)
}

@Test func notEmulator() async throws {
    let s = ShortcutInfo(appid: 2, name: "Calc", exe: "\"/System/Applications/Calculator.app\"", launchOptions: "")
    #expect(try await matcher(.hash("abc")).resolve(s) == .notEmulator)
}

@Test func emulatorWithoutRom() async throws {
    let s = ShortcutInfo(appid: 2, name: "RetroArch", exe: raExe, launchOptions: "")
    #expect(try await matcher(.hash("abc")).resolve(s) == .noRom)
}

@Test func hashMatchIsVerified() async throws {
    let store = MatchStore(file: tempDir().appendingPathComponent("m.json"))
    #expect(try await matcher(.hash("abc"), store: store).resolve(smb()) == .matched(gameId: 1446, consoleId: 7, verification: .verified))
    #expect(store.record(romPath: "/r/nes/Super Mario Bros. (World).nes")?.gameId == 1446)
}

@Test func aChoiceThatCantBeSavedFails() async throws {
    let blocker = tempDir().appendingPathComponent("a file")
    try Data().write(to: blocker)
    let store = MatchStore(file: blocker.appendingPathComponent("m.json"))  // its folder can't be made
    await #expect(throws: (any Error).self) { _ = try await matcher(.hash("abc"), store: store).choose(smb(), gameId: 1446, consoleId: 7) }
    #expect(store.record(romPath: "/r/nes/Super Mario Bros. (World).nes") == nil)  // so it doesn't look saved until the next start
}

@Test func nameMatchWithUnknownHashWarns() async throws {
    #expect(try await matcher(.hash("zzz")).resolve(smb()) == .matched(gameId: 1446, consoleId: 7, verification: .unrecognizedHash))
}

@Test func unsupportedFormatIsUnchecked() async throws {
    #expect(try await matcher(.unsupportedFormat).resolve(smb()) == .matched(gameId: 1446, consoleId: 7, verification: .unchecked))
}

@Test func blockedRomStillNameMatches() async throws {
    #expect(try await matcher(.unreadable(.blocked)).resolve(smb()) == .matched(gameId: 1446, consoleId: 7, verification: .blocked))
}

@Test func noMatchReportsConsole() async throws {
    #expect(try await matcher(.hash("zzz"), lists: [7: []]).resolve(smb()) == .notMatched(consoleId: 7, verification: .unrecognizedHash))
}

@Test func manualChoiceIsRemembered() async throws {
    let other = RAGameListEntry(id: 2000, title: "SMB Hack", consoleId: 7, consoleName: "NES/Famicom", imageIcon: "", numAchievements: 5, hashes: ["abc"])
    let store = MatchStore(file: tempDir().appendingPathComponent("m.json"))
    let m = matcher(.hash("abc"), lists: [7: [smbEntry, other]], store: store)
    #expect(try await m.choose(smb(), gameId: 2000, consoleId: 7) == .matched(gameId: 2000, consoleId: 7, verification: .verified))
    #expect(try await m.resolve(smb()) == .matched(gameId: 2000, consoleId: 7, verification: .verified))
}

@Test func prefersGameWithAchievements() async throws {
    let empty = RAGameListEntry(id: 5, title: "Super Mario Bros.", consoleId: 7, consoleName: "", imageIcon: "", numAchievements: 0, hashes: [])
    let full = RAGameListEntry(id: 9, title: "Super Mario Bros.", consoleId: 7, consoleName: "", imageIcon: "", numAchievements: 10, hashes: [])
    #expect(try await matcher(.hash("zzz"), lists: [7: [empty, full]]).resolve(smb()) == .matched(gameId: 9, consoleId: 7, verification: .unrecognizedHash))
}

@Test func searchFindsByKey() async throws {
    #expect(try await matcher(.hash("abc")).search(query: "mario bros", consoleId: 7).first == smbEntry)
}

final class CountingHasher: Fingerprinting, @unchecked Sendable {
    var allCalls = 0, oneCalls = 0
    func fingerprint(romPath: String, consoleId: Int) -> HashResult { oneCalls += 1; return .hash("abc") }
    func allFingerprints(romPath: String) -> [ConsoleHash] { allCalls += 1; return [ConsoleHash(consoleId: 7, hash: "abc")] }
}

@Test func unchangedRomIsNotRehashed() async throws {
    let rom = writeNES(tempDir(), "Super Mario Bros. (World).nes").path
    let hasher = CountingHasher()
    let m = Matcher(ra: FakeRA(lists: [7: [smbEntry]]), hasher: hasher, store: MatchStore(file: tempDir().appendingPathComponent("m.json")))
    #expect(try await m.resolve(smb(rom)) == .matched(gameId: 1446, consoleId: 7, verification: .verified))
    #expect(try await m.resolve(smb(rom)) == .matched(gameId: 1446, consoleId: 7, verification: .verified))
    #expect(hasher.allCalls + hasher.oneCalls == 1)
}

let bonusEntry = RAGameListEntry(id: 900, title: "Super Mario Bros. [Subset - Bonus]", consoleId: 7, consoleName: "NES/Famicom", imageIcon: "", numAchievements: 12, hashes: [])

@Test func parsesSubsetNames() {
    #expect(Titles.subsetName("Sonic the Hedgehog [Subset - Bonus]") == "Bonus")
    #expect(Titles.subsetName("Sonic the Hedgehog") == nil)
    #expect(Titles.subsetName("~Hack~ Sonic [Subset - Time Attack] (Beta)") == "Time Attack")
}

@Test func nameMatchSkipsSubsets() async throws {
    var early = bonusEntry; early.id = 5  // lower id and achievements: would win the tie-break if subsets weren't excluded
    #expect(try await matcher(.hash("zzz"), lists: [7: [early, smbEntry]]).resolve(smb()) == .matched(gameId: 1446, consoleId: 7, verification: .unrecognizedHash))
}

@Test func hashListedOnlyOnSubsetMatchesBaseGame() async throws {
    var base = smbEntry; base.hashes = []
    var bonus = bonusEntry; bonus.hashes = ["abc"]
    let store = MatchStore(file: tempDir().appendingPathComponent("m.json"))
    #expect(try await matcher(.hash("abc"), lists: [7: [bonus, base]], store: store).resolve(smb()) == .matched(gameId: 1446, consoleId: 7, verification: .verified))
    #expect(store.record(romPath: "/r/nes/Super Mario Bros. (World).nes")?.gameId == 1446)
}

@Test func oldSubsetMatchMovesToBaseGame() async throws {
    let rom = "/r/nes/Super Mario Bros. (World).nes"
    let store = MatchStore(file: tempDir().appendingPathComponent("m.json"))
    try store.save(romPath: rom, MatchRecord(gameId: 900, consoleId: 7, manual: false, hash: "abc", size: 0, modified: 0))
    #expect(try await matcher(.hash("abc"), lists: [7: [bonusEntry, smbEntry]], store: store).resolve(smb()) == .matched(gameId: 1446, consoleId: 7, verification: .verified))
    #expect(store.record(romPath: rom)?.gameId == 1446)
}

@Test func listsSubsetsOfTheGame() async throws {
    let other = RAGameListEntry(id: 901, title: "Other Game [Subset - Bonus]", consoleId: 7, consoleName: "", imageIcon: "", numAchievements: 3, hashes: [])
    let m = matcher(.hash("abc"), lists: [7: [smbEntry, bonusEntry, other]])
    #expect(try await m.subsets(gameId: 1446, consoleId: 7).map(\.id) == [900])
    #expect(try await m.subsets(gameId: 900, consoleId: 7).isEmpty)  // asking about a subset itself
    #expect(try await matcher(.hash("abc")).subsets(gameId: 1446, consoleId: 7).isEmpty)  // no subsets
}

// RA lists some games under several names: "Spirits & Spells | Castleween".
@Test func matchesAnyOfAGamesNames() async throws {
    let both = RAGameListEntry(id: 5, title: "Mario Brothers, The | Super Mario Bros.", consoleId: 7, consoleName: "NES", imageIcon: "", numAchievements: 3, hashes: [])
    let r = try await matcher(.hash("zzz"), lists: [7: [both]]).resolve(smb())
    #expect(r == .matched(gameId: 5, consoleId: 7, verification: .unrecognizedHash))
    #expect(Titles.keys("~Hack~ A | B [Subset - Bonus]") == ["a", "b"])
}

// A prototype or hack with the game's name isn't what an unknown ROM with that name most likely is.
@Test func nameMatchPrefersTheReleasedGame() async throws {
    let proto = RAGameListEntry(id: 2, title: "~Prototype~ Super Mario Bros.", consoleId: 7, consoleName: "NES", imageIcon: "", numAchievements: 9, hashes: [])
    let r = try await matcher(.hash("zzz"), lists: [7: [proto, smbEntry]]).resolve(smb())
    #expect(r == .matched(gameId: smbEntry.id, consoleId: 7, verification: .unrecognizedHash))
}

// Shortcut names aren't file names: slashes and dots belong to the title.
@Test func shortcutNamesKeepTheirPunctuation() async throws {
    func matched(_ name: String, _ raTitle: String) async throws -> Bool {
        let game = RAGameListEntry(id: 5, title: raTitle, consoleId: 7, consoleName: "NES", imageIcon: "", numAchievements: 3, hashes: [])
        let s = ShortcutInfo(appid: 1, name: name, exe: raExe, launchOptions: "-L \"/c/fceumm_libretro.dylib\" \"/r/nes/rom1.nes\"")
        return try await matcher(.hash("zzz"), lists: [7: [game]]).resolve(s) == .matched(gameId: 5, consoleId: 7, verification: .unrecognizedHash)
    }
    #expect(try await matched(".hack//Infection", ".hack//Infection"))
    #expect(try await matched("Kingdom Hearts 358/2 Days", "Kingdom Hearts 358/2 Days"))
    #expect(try await matched("M.U.S.H.A", "M.U.S.H.A."))
    #expect(try await matched("A Bug's Life", "Bug's Life, A"))
    #expect(try await matched("An American Tail: Fievel Goes West", "American Tail, An: Fievel Goes West"))
}

// Each console can have its own fingerprint for one disc. The stored match needs the winning one.
@Test func matchesWithEachConsolesOwnFingerprint() async throws {
    let game = RAGameListEntry(id: 42, title: "Rally", consoleId: 19, consoleName: "Wii", imageIcon: "", numAchievements: 5, hashes: ["wii"])
    let fp = FakeHasher(result: .unsupportedFormat, all: [.init(consoleId: 16, hash: "gc"), .init(consoleId: 19, hash: "wii")])
    let store = MatchStore(file: tempDir().appendingPathComponent("m.json"))
    let m = Matcher(ra: FakeRA(lists: [19: [game]]), hasher: fp, store: store)
    let shortcut = ShortcutInfo(appid: 5, name: "Game", exe: "/apps/dolphin-emu", launchOptions: "-b -e /games/disc.iso")
    #expect(try await m.resolve(shortcut) == .matched(gameId: 42, consoleId: 19, verification: .verified))
    #expect(store.record(romPath: "/games/disc.iso")?.hash == "wii")
}

@Test func replacingARomRematchesAutomaticLinksOnly() async throws {
    let path = "/r/nes/Super Mario Bros. (World).nes"
    let other = RAGameListEntry(id: 314, title: "New Game", consoleId: 7, consoleName: "NES", imageIcon: "", numAchievements: 5, hashes: ["new"])
    for manual in [false, true] {
        let store = MatchStore(file: tempDir().appendingPathComponent("m.json"))
        try store.save(romPath: path, MatchRecord(gameId: 1446, consoleId: 7, manual: manual, hash: "abc", size: 123, modified: 10))
        let m = matcher(.hash("new"), lists: [7: [smbEntry, other]], store: store)
        let expected = Resolution.matched(gameId: manual ? 1446 : 314, consoleId: 7, verification: manual ? .unrecognizedHash : .verified)
        #expect(try await m.resolve(smb(path)) == expected)
        #expect(store.record(romPath: path)?.gameId == (manual ? 1446 : 314))
    }
}

@Test func subsetOfAHackStaysWithTheHack() async throws {
    var hack = smbEntry, extra = bonusEntry
    hack.id = 222
    hack.title = "~Hack~ " + hack.title
    extra.id = 223
    extra.title = "~Hack~ " + extra.title
    let m = matcher(.hash("unknown"), lists: [7: [smbEntry, hack, bonusEntry, extra]])
    #expect(try await m.subsets(gameId: 1446, consoleId: 7) == [bonusEntry])
    #expect(try await m.subsets(gameId: 222, consoleId: 7) == [extra])
}
