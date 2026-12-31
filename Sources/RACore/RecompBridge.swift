import Foundation

extension BridgeHandler {
    struct RecompOptions: Encodable { var path: String }
    struct LocalPoll: Decodable { var shortcut: ShortcutInfo; var start: Bool; var since: Double? }
    struct LocalProgress: Encodable { var appid: UInt32; var unlocked, total: Int; var provider: String }

    func isRecomp(_ shortcut: ShortcutInfo) -> Bool {
        RecompLauncher.parse(exe: shortcut.exe, launchOptions: shortcut.launchOptions, home: home, env: environment) != nil
    }

    func recompProvider(_ shortcut: ShortcutInfo, known: RecompAchievements? = nil) -> RecompAchievements? {
        if let known { return known }
        guard let match = RecompLauncher.parse(exe: shortcut.exe, launchOptions: shortcut.launchOptions, home: home, env: environment) else { return nil }
        return RecompAchievements(dataDirectory: match.dataDirectory, gameID: match.id, title: shortcut.name)
    }

    func recompOptions(shortcuts: [ShortcutLine]) -> RecompOptions? {
        if let dir = RecompLauncher.defaultDataDirectory(home: home, env: environment), RecompLauncher.isFolder(dir) {
            return RecompOptions(path: dir.path)
        }
        for line in shortcuts {
            if let match = RecompLauncher.parse(exe: line.exe, launchOptions: line.launchOptions, home: home, env: environment),
               RecompLauncher.isFolder(match.dataDirectory) {
                return RecompOptions(path: match.dataDirectory.path)
            }
        }
        return nil
    }

    func localProgress(_ shortcuts: [ShortcutInfo]) async -> [LocalProgress] {
        lazy var program = detectedRPCS3()
        var counts = [LocalProgress]()
        for shortcut in shortcuts {
            if Self.isPS3(shortcut) {
                // Its game is gone, or the data folder changed: no count, rather than the last one.
                guard let provider = ps3Provider(shortcut, detected: { program }) else {
                    counts.append(LocalProgress(appid: shortcut.appid, unlocked: 0, total: 0, provider: "rpcs3"))
                    continue
                }
                let panel = provider.panel(provider.snapshot(), artwork: false)
                guard panel.state != "error" else { continue }
                counts.append(LocalProgress(appid: shortcut.appid, unlocked: panel.achievements.filter(\.unlocked).count, total: panel.achievements.count, provider: "rpcs3"))
            } else if let provider = recompProvider(shortcut) {
                await provider.settled()
                let panel = provider.panel(provider.snapshot(), artwork: false)
                guard panel.state != "error" else { continue }
                counts.append(LocalProgress(appid: shortcut.appid, unlocked: panel.achievements.filter(\.unlocked).count, total: panel.achievements.count, provider: "recomp"))
            }
        }
        return counts
    }
}
