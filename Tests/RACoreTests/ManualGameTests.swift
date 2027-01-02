import Foundation
import Testing
@testable import RACore

private func manual(_ path: String, installed inst: Installed = installed(cores: ["snes9x", "bsnes"]), hashes: [String: [ConsoleHash]] = [:],
                    _ more: [String: Any] = [:]) async throws -> [String: Any] {
    let handler = BridgeHandler(services: { nil }, actions: BridgeActions(), push: { _ in }, installed: { inst }, hasher: PathHasher(byFile: hashes))
    let params = try JSONSerialization.data(withJSONObject: ["path": path, "shortcuts": [[String: Any]]()].merging(more) { $1 })
    return try JSONSerialization.jsonObject(with: try await handler.handle(method: "manualGame", params: params)) as? [String: Any] ?? [:]
}
private func file(_ rel: String) -> String {
    let root = tempDir()
    touch(root, rel)
    return root.appendingPathComponent(rel).resolvingSymlinksInPath().path
}
private func options(_ r: [String: Any]) -> String { ((r["shortcut"] as? [String: Any])?["launchOptions"] as? String ?? "").replacingOccurrences(of: "\\", with: "/") }
private func exe(_ r: [String: Any]) -> String { ((r["shortcut"] as? [String: Any])?["exe"] as? String ?? "").replacingOccurrences(of: "\\", with: "/") }

@Test func manualRomGetsItsConsolesEmulatorAndCore() async throws {
    let rom = file("snes/Super Mario World (USA).sfc")
    let r = try await manual(rom)
    #expect(r["title"] as? String == "Super Mario World" && r["consoleId"] as? Int == 3 && r["opener"] as? String == "retroarch")
    #expect(r["isProgram"] as? Bool == false && r["tracked"] as? Bool == true)
    #expect(options(r).contains("snes9x_libretro") && options(r).hasSuffix("\"\(rom.replacingOccurrences(of: "\\", with: "/"))\""))
    // Any other installed core can be chosen.
    let cores = try #require(r["cores"] as? [[String: String]])
    let bsnes = try #require(cores.first { $0["name"] == "bsnes" }?["id"])
    #expect(options(try await manual(rom, ["core": bsnes])).contains("bsnes_libretro"))
}

@Test func manualFileWithoutAConsoleAsksAndThenKeepsTheChoice() async throws {
    let rom = file("misc/game.bin")
    let r = try await manual(rom)
    #expect(r["shortcut"] == nil && r["problem"] as? String != nil)
    let chosen = try await manual(rom, ["consoleId": 12])
    #expect(chosen["opener"] as? String == "duckstation" && options(chosen).contains("-batch --"))
}

@Test func manualFileOpensWithAnyProgram() async throws {
    let rom = file("snes/a game.sfc"), program = file("tools/My Emulator.exe")
    let r = try await manual(rom, ["opener": "program", "program": program])
    #expect((exe(r) + options(r)).contains("My Emulator.exe") && options(r).hasSuffix("a game.sfc\""))
    #expect(r["programName"] as? String == "My Emulator" && r["tracked"] as? Bool == false)
    // Another copy of a known emulator gets that emulator's own arguments, and its achievements.
    let copy = try await manual(file("psx/b.cue"), ["opener": "program", "program": file("other/duckstation-qt.exe")])
    #expect(options(copy).contains("-batch --") && copy["tracked"] as? Bool == true)
}

@Test func manualProgramRunsByItself() async throws {
    let program = file("pc games/Some Game.exe")
    let r = try await manual(program)
    #expect(r["isProgram"] as? Bool == true && r["opener"] as? String == "itself" && r["title"] as? String == "Some Game")
    #expect(exe(r).hasPrefix("\"") && exe(r).hasSuffix("/pc games/Some Game.exe\"") && options(r).isEmpty && r["tracked"] as? Bool == false)
    #if os(macOS)
    #expect(((r["shortcut"] as? [String: Any])?["bundle"] as? String)?.hasSuffix(".app") == true)
    #endif
}

@Test func manualGameRefusesWhatItCannotAdd() async throws {
    #expect((try await manual("game.sfc"))["error"] as? String == "Type the file's full path, or use Browse…")
    #expect((try await manual(tempDir().appendingPathComponent("gone.sfc").path))["error"] as? String == "Can't find gone.sfc.")
    #expect(((try await manual(tempDir().path))["error"] as? String)?.contains("is a folder") == true)
}

@Test func manualGameSaysWhatIsAlreadyInSteam() async throws {
    let rom = file("snes/a.sfc")
    let r = try await manual(rom, ["shortcuts": [["name": "My Game", "exe": raExe, "launchOptions": "-L \"/c/snes9x_libretro.dylib\" \"\(rom)\""]]])
    #expect(r["existing"] as? String == "My Game")
}
