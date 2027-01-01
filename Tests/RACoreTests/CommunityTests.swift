import Foundation
import Testing
@testable import RACore

@Suite struct CommunityTests {
    private let id: UInt32 = 32440
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("sra-community-test-\(UUID().uuidString)")
    private var steam: URL { root.appendingPathComponent("Steam") }
    private var apps: URL { steam.appendingPathComponent("steamapps") }

    private struct FakeHTTP: HTTPTransport {
        let respond: @Sendable (URL) async throws -> (Data, Int)
        func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) { try await respond(url) }
    }

    private func install(flags: Int = 4) throws {
        let folder = apps.appendingPathComponent("common/Saga")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("LEGOStarWarsSaga.exe"))
        try """
        "appid" "32440"
        "StateFlags" "\(flags)"
        "installdir" "Saga"
        """.write(to: apps.appendingPathComponent("appmanifest_32440.acf"), atomically: true, encoding: .utf8)
    }

    @Test func noInstallNoDownload() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let community = CommunityAchievements(directory: root, home: root.path, steamFolders: [steam]) { _ in
            Issue.record("Browsing or selecting a missing game downloaded a package")
            return .init(data: Data(), sha256: String(repeating: "0", count: 64))
        }
        let game = try #require(await community.catalog().first)
        #expect(game.appid == id && !game.cached && !game.enabled)
        await #expect(throws: CommunityAchievements.Failure.unavailable) { try await community.configure(id, enabled: true) }
        try install(flags: 2)
        await #expect(throws: CommunityAchievements.Failure.unavailable) { try await community.configure(id, enabled: true) }
        await #expect(throws: CommunityAchievements.Failure.unavailable) { try await community.configure(123, enabled: true) }
    }

    @Test func badDownloadCannotEnable() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try install()
        let community = CommunityAchievements(directory: root, home: root.path, steamFolders: [steam]) { _ in
            .init(data: Data("incorrect package".utf8), sha256: String(repeating: "a", count: 64))
        }
        await #expect(throws: CommunityAchievements.Failure.invalidPackage) { try await community.configure(id, enabled: true) }
        let game = try #require(await community.catalog().first)
        #expect(!game.cached && !game.enabled)
        await #expect(throws: CommunityAchievements.Failure.unavailable) { try await community.request(id, "panel") }
    }

    @Test func fetchVerifiesGitHubReleaseAndLocalSidecar() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try #require(CommunityAchievements.packages[id])
        let bytes = Data("archive-bytes".utf8)
        let hash = Updater.sha256(bytes)
        let validURL = "https://github.com/\(CommunityAchievements.repository)/releases/download/\(package.tag)/\(package.asset)"
        let releaseJSON = """
        {"tag_name":"\(package.tag)","html_url":"https://github.com/\(CommunityAchievements.repository)/releases/tag/\(package.tag)","assets":[
          {"name":"\(package.asset)","browser_download_url":"\(validURL)","digest":"sha256:\(hash)"}
        ]}
        """
        let fetched = try await CommunityAchievements.fetch(
            package,
            transport: FakeHTTP { url in
                #expect(url.absoluteString == "https://api.github.com/repos/\(CommunityAchievements.repository)/releases/tags/\(package.tag)")
                return (Data(releaseJSON.utf8), 200)
            },
            download: FakeHTTP { url in
                #expect(url.absoluteString == validURL)
                return (bytes, 200)
            }
        )
        #expect(fetched.data == bytes && fetched.sha256 == hash)

        // Foreign download host is rejected before downloading.
        let badRelease = releaseJSON.replacingOccurrences(of: "github.com", with: "evil.example")
        await #expect(throws: CommunityAchievements.Failure.unavailable) {
            _ = try await CommunityAchievements.fetch(
                package,
                transport: FakeHTTP { _ in (Data(badRelease.utf8), 200) },
                download: FakeHTTP { _ in Issue.record("Should not download foreign URL"); return (Data(), 200) }
            )
        }

        // Local developer sidecar works without touching the network.
        let localDir = root.appendingPathComponent("local-community")
        try FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)
        try bytes.write(to: localDir.appendingPathComponent(package.asset))
        try (hash + "\n").write(to: localDir.appendingPathComponent(package.asset + ".sha256"), atomically: true, encoding: .utf8)
        let local = try await CommunityAchievements.fetch(
            package,
            transport: FakeHTTP { _ in Issue.record("Should not query GitHub when local sidecar exists"); return (Data(), 500) },
            download: FakeHTTP { _ in Issue.record("Should not download when local sidecar exists"); return (Data(), 500) },
            localDirectory: localDir
        )
        #expect(local.data == bytes && local.sha256 == hash)
    }

    @Test func unsafeArchiveRejected() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try install()
        let stage = root.appendingPathComponent("evil")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        let link = stage.appendingPathComponent(CommunityAchievements.binaryName)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/bin/sh")
        let archive = root.appendingPathComponent("evil.tar.gz")
        #expect(Updater.tar(["-czf", archive.path, "-C", stage.path, CommunityAchievements.binaryName]).status == 0)
        let bytes = try Data(contentsOf: archive)
        let community = CommunityAchievements(directory: root, home: root.path, steamFolders: [steam]) { _ in
            .init(data: bytes, sha256: Updater.sha256(bytes))
        }
        await #expect(throws: CommunityAchievements.Failure.invalidPackage) { try await community.configure(id, enabled: true) }
        #expect(await community.catalog().first?.enabled == false)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SRA_COMMUNITY_PACKAGE"] != nil))
    func packageRoundTrip() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try install()
        let path = try #require(ProcessInfo.processInfo.environment["SRA_COMMUNITY_PACKAGE"])
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
        let hash = Updater.sha256(bytes)
        let community = CommunityAchievements(directory: root, home: root.path, steamFolders: [steam]) { _ in
            .init(data: bytes, sha256: hash)
        }
        #expect(try await community.configure(id, enabled: true).first?.enabled == true)
        let panel = try JSONDecoder().decode(PanelPayload.self, from: await community.request(id, "panel"))
        #expect(panel.achievements.count == 41)
        #expect(panel.achievements.allSatisfy { $0.badgeURL.hasPrefix("data:image/png;base64,") })
        #expect(panel.achievements.first?.rarity == 42.03)
        let poll = try await community.request(id, "start")
        #expect(try JSONSerialization.jsonObject(with: poll) is [String: Any])
        await community.stop(id)
        let restart = CommunityAchievements(directory: root, home: root.path, steamFolders: [steam]) { _ in
            Issue.record("Re-enabling should use the verified cache")
            return .init(data: Data(), sha256: hash)
        }
        #expect(await restart.catalog().first?.enabled == true)
        #expect(try await restart.configure(id, enabled: false).first?.enabled == false)
        await #expect(throws: CommunityAchievements.Failure.unavailable) { try await restart.request(id, "panel") }
        #expect(try await restart.configure(id, enabled: true).first?.enabled == true)
        try install(flags: 1)
        #expect(await restart.catalog().first?.enabled == false)
        await #expect(throws: CommunityAchievements.Failure.unavailable) { try await restart.request(id, "poll") }
    }
}
