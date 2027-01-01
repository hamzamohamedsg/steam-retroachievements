import Foundation
#if os(macOS)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import SteamBridge

/// Only the catalog and the package client ship in SRA. Steam can request an app ID,
/// never a URL, executable, archive path, or command line.
actor CommunityAchievements {
    static let repository = "hamzamohamedsg/sra-community-achievements"
    static let releaseTag = "v1"

    #if os(macOS)
    static let platform = "macos"
    static let binaryName = "Integration"
    #elseif os(Windows)
    static let platform = "windows"
    static let binaryName = "Integration.exe"
    #else
    static let platform = "linux"
    static let binaryName = "Integration"
    #endif

    struct Game: Encodable, Sendable {
        let appid: UInt32
        let title, exe: String
        let count: Int
        var enabled = false
        var cached = false
    }

    struct Package: Sendable {
        let game: Game
        let tag: String
        var asset: String { "\(game.appid)-\(platform).tar.gz" }
    }

    struct VerifiedArchive: Sendable {
        let data: Data
        let sha256: String
    }

    static let packages: [UInt32: Package] = [
        32440: Package(
            game: Game(appid: 32440, title: "LEGO® Star Wars™: The Complete Saga", exe: "LEGOStarWarsSaga.exe", count: 41),
            tag: releaseTag
        )
    ]

    enum Failure: Error, Equatable { case unavailable, invalidPackage, busy, reader }
    typealias Download = @Sendable (Package) async throws -> VerifiedArchive

    private let directory: URL
    private let steamFolders: [URL]
    private let download: Download
    private var working = Set<UInt32>()
    private var readers = [UInt32: CommunityReader]()

    init(directory: URL, home: String, environment: [String: String] = ProcessInfo.processInfo.environment,
         steamFolders: [URL]? = nil, download: @escaping Download = fetch) {
        self.directory = directory
        self.steamFolders = steamFolders ?? Self.defaultSteamFolders(home: home, environment: environment)
        self.download = download
    }

    static func defaultSteamFolders(home: String, environment: [String: String]) -> [URL] {
        #if os(macOS)
        [URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Steam")]
        #elseif os(Windows)
        [URL(fileURLWithPath: EmulatorFinder.windowsSteamFolder(env: environment))]
        #else
        DebugMarker.linuxDirectories(home: URL(fileURLWithPath: home))
        #endif
    }

    private static var localPackageDirectory: URL {
        #if os(macOS)
        Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("community")
        #else
        URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("community")
        #endif
    }

    static func isValidHash(_ hex: String) -> Bool {
        hex.count == 64 && hex.allSatisfy(\.isHexDigit)
    }

    static func isReleaseAsset(_ url: URL, package: Package) -> Bool {
        Updater.isAllowedDownload(url) && url.host == "github.com"
            && url.path == "/\(repository)/releases/download/\(package.tag)/\(package.asset)"
    }

    static func fetch(_ package: Package) async throws -> VerifiedArchive {
        try await fetch(package, transport: URLSessionTransport(), download: ReleaseDownload(), localDirectory: localPackageDirectory)
    }

    static func fetch(_ package: Package, transport: HTTPTransport, download: HTTPTransport, localDirectory: URL? = nil) async throws -> VerifiedArchive {
        // A developer build can use the exact same release asset + .sha256 sidecar alongside the app.
        if let localDirectory {
            let local = localDirectory.appendingPathComponent(package.asset)
            let digestFile = localDirectory.appendingPathComponent(package.asset + ".sha256")
            if FileManager.default.fileExists(atPath: local.path),
               let rawHash = try? String(contentsOf: digestFile, encoding: .utf8) {
                let hash = rawHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard isValidHash(hash) else { throw Failure.invalidPackage }
                return VerifiedArchive(data: try Data(contentsOf: local), sha256: hash)
            }
        }

        let api = URL(string: "https://api.github.com/repos/\(repository)/releases/tags/\(package.tag)")!
        let (releaseData, releaseStatus) = try await transport.get(api)
        guard releaseStatus == 200, let release = try? JSONDecoder().decode(UpdateChecker.Release.self, from: releaseData),
              let asset = release.assets?.first(where: { $0.name == package.asset }),
              let expected = Updater.expectedHash(asset.digest),
              let url = asset.browser_download_url.flatMap(URL.init(string:)),
              isReleaseAsset(url, package: package) else {
            throw Failure.unavailable
        }

        let (data, status) = try await download.get(url)
        guard status == 200 else { throw Failure.unavailable }
        return VerifiedArchive(data: data, sha256: expected)
    }

    private func steamApps(_ game: Game) -> URL? {
        var seen = Set<String>()
        for folder in steamFolders {
            for path in Installed.steamLibraries(steamFolder: folder.path) {
                let normalized = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                guard seen.insert(normalized).inserted else { continue }
                let apps = URL(fileURLWithPath: path).appendingPathComponent("steamapps")
                let manifest = apps.appendingPathComponent("appmanifest_\(game.appid).acf")
                guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { continue }
                func value(_ key: String) -> String? {
                    for line in text.split(whereSeparator: \.isNewline) {
                        let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
                        if parts.count == 5, parts[1] == key { return String(parts[3]) }
                    }
                    return nil
                }
                guard value("appid") == String(game.appid), let flags = Int(value("StateFlags") ?? ""), flags & 4 != 0,
                      let folderName = value("installdir"), !folderName.isEmpty,
                      !folderName.contains("/"), !folderName.contains("\\"), folderName != "..",
                      FileManager.default.fileExists(atPath: apps.appendingPathComponent("common/\(folderName)/\(game.exe)").path)
                else { continue }
                return apps
            }
        }
        return nil
    }

    private var cache: URL { directory.appendingPathComponent("community") }
    private func archiveURL(_ sha256: String) -> URL { cache.appendingPathComponent(sha256 + ".tar.gz") }
    private func cachedHashFile(_ id: UInt32) -> URL { cache.appendingPathComponent("\(id).cached") }
    private func selectionFile(_ id: UInt32) -> URL { cache.appendingPathComponent("\(id).enabled") }

    private func readHash(at url: URL) -> String? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let hex = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.isValidHash(hex) ? hex : nil
    }

    private func cached(_ package: Package) -> VerifiedArchive? {
        guard let hash = readHash(at: cachedHashFile(package.game.appid)),
              let data = try? Data(contentsOf: archiveURL(hash)),
              Updater.sha256(data) == hash else { return nil }
        return VerifiedArchive(data: data, sha256: hash)
    }

    private func selected(_ package: Package, hash: String) -> Bool {
        readHash(at: selectionFile(package.game.appid)) == hash
    }

    func catalog() -> [Game] {
        Self.packages.values.map { package in
            var game = package.game
            let local = cached(package)
            game.cached = local != nil
            game.enabled = local.map { selected(package, hash: $0.sha256) } == true && steamApps(game) != nil
            if !game.enabled { stop(game.appid) }
            return game
        }.sorted { $0.title < $1.title }
    }

    func configure(_ id: UInt32, enabled: Bool) async throws -> [Game] {
        guard let package = Self.packages[id] else { throw Failure.unavailable }
        guard working.insert(id).inserted else { throw Failure.busy }
        defer { working.remove(id) }
        if enabled {
            guard steamApps(package.game) != nil else { throw Failure.unavailable }
            let verified: VerifiedArchive
            if let local = cached(package) {
                verified = local
            } else {
                let fetched = try await download(package)
                let expected = fetched.sha256.lowercased()
                guard Self.isValidHash(expected), Updater.sha256(fetched.data) == expected else { throw Failure.invalidPackage }
                verified = VerifiedArchive(data: fetched.data, sha256: expected)
            }
            guard let apps = steamApps(package.game) else { throw Failure.unavailable }
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            let reader = try CommunityReader(verified.data, directory: directory, steamApps: apps)
            let panel = try JSONDecoder().decode(PanelPayload.self, from: reader.request("panel"))
            guard panel.state == "matched", panel.achievements.count == package.game.count else { throw Failure.reader }
            try verified.data.write(to: archiveURL(verified.sha256), options: .atomic)
            try verified.sha256.write(to: cachedHashFile(id), atomically: true, encoding: .utf8)
            try verified.sha256.write(to: selectionFile(id), atomically: true, encoding: .utf8)
            readers[id] = reader
        } else {
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try "".write(to: selectionFile(id), atomically: true, encoding: .utf8)
            stop(id)
        }
        return catalog()
    }

    func stop(_ id: UInt32) { readers[id] = nil }

    func request(_ id: UInt32, _ command: String) throws -> Data {
        guard let package = Self.packages[id] else { throw Failure.unavailable }
        do {
            if readers[id] == nil {
                guard let local = cached(package), selected(package, hash: local.sha256),
                      let apps = steamApps(package.game) else { throw Failure.unavailable }
                readers[id] = try CommunityReader(local.data, directory: directory, steamApps: apps)
            }
            guard let reader = readers[id] else { throw Failure.reader }
            return try reader.request(command)
        } catch {
            stop(id)
            throw error
        }
    }
}

/// Cross-platform line-buffered pipe reader with bounded size and wait timeout.
private final class LineReader: @unchecked Sendable {
    private let condition = NSCondition()
    private var buffer = Data()
    private var ended = false
    private let maxBytes = 8_388_608

    init(_ handle: FileHandle) {
        Thread.detachNewThread { [weak self] in
            defer { try? handle.close() }
            while true {
                // `read(upToCount:)` throws a Swift error instead of raising an uncaught ObjC exception like `availableData`.
                let chunk = (try? handle.read(upToCount: 65_536)) ?? Data()
                guard let self else { return }
                condition.lock()
                if chunk.isEmpty || buffer.count + chunk.count > maxBytes {
                    ended = true
                    condition.broadcast()
                    condition.unlock()
                    return
                }
                buffer.append(chunk)
                if chunk.contains(10) { condition.broadcast() }
                condition.unlock()
            }
        }
    }

    func readLine(timeout: TimeInterval) -> Data? {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while true {
            if let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[...newline])
                buffer.removeSubrange(...newline)
                return line
            }
            if ended { return nil }
            if !condition.wait(until: deadline) { return nil }
        }
    }
}

/// Keep each helper isolated from the app and its credentials. Extract only verified bytes
/// to a private temporary directory, never launch an executable from the download cache.
private final class CommunityReader {
    private let process = Process(), input = Pipe(), output = Pipe()
    private let reader: LineReader
    private let temp = FileManager.default.temporaryDirectory.appendingPathComponent("sra-community-\(UUID().uuidString)")

    init(_ bytes: Data, directory: URL, steamApps: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: Updater.privateFolder)
        do {
            let archive = temp.appendingPathComponent("package.tar.gz")
            let unpacked = temp.appendingPathComponent("files")
            try bytes.write(to: archive)
            try fm.createDirectory(at: unpacked, withIntermediateDirectories: false, attributes: Updater.privateFolder)
            guard Updater.archiveIsSafe(archive),
                  Updater.tar(["-xf", archive.path, "-C", unpacked.path]).status == 0,
                  !Updater.containsSymlink(unpacked) else {
                throw CommunityAchievements.Failure.invalidPackage
            }
            let binary = unpacked.appendingPathComponent(CommunityAchievements.binaryName)
            guard LocalFile.isRegularFile(binary) else {
                throw CommunityAchievements.Failure.invalidPackage
            }
            process.executableURL = binary
            process.arguments = [directory.path, steamApps.path]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.environment = Self.sanitizedEnvironment()
            #if os(macOS)
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            #elseif os(Linux)
            _ = signal(SIGPIPE, SIG_IGN)
            #endif
            try process.run()
            reader = LineReader(output.fileHandleForReading)
        } catch {
            try? input.fileHandleForReading.close()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    private static func sanitizedEnvironment() -> [String: String] {
        let env = ProcessInfo.processInfo.environment
        #if os(Windows)
        let allowed: Set<String> = [
            "LOCALAPPDATA", "APPDATA", "USERPROFILE", "SYSTEMROOT", "WINDIR",
            "TEMP", "TMP", "PATH", "PATHEXT", "COMSPEC", "PROGRAMFILES", "PROGRAMFILES(X86)", "SYSTEMDRIVE"
        ]
        var result = env.filter { allowed.contains($0.key.uppercased()) }
        // Share SRA's bundled Swift runtime DLLs without duplicating them inside each integration package.
        let appDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path
        let pathKey = result.keys.first { $0.caseInsensitiveCompare("PATH") == .orderedSame } ?? "PATH"
        result[pathKey] = result[pathKey].map { appDir + ";" + $0 } ?? appDir
        return result
        #elseif os(Linux)
        let allowed: Set<String> = [
            "HOME", "USER", "PATH", "TMPDIR", "LANG",
            "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_RUNTIME_DIR",
            "DISPLAY", "WAYLAND_DISPLAY", "DBUS_SESSION_BUS_ADDRESS"
        ]
        return env.filter { allowed.contains($0.key) }
        #else
        let allowed: Set<String> = ["HOME", "USER", "PATH", "TMPDIR", "LANG"]
        return env.filter { allowed.contains($0.key) }
        #endif
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: temp)
    }

    func request(_ command: String) throws -> Data {
        guard process.isRunning else { throw CommunityAchievements.Failure.reader }
        try input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
        guard let line = reader.readLine(timeout: 5) else { throw CommunityAchievements.Failure.reader }
        return line
    }
}
