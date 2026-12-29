#if os(macOS)
import AppKit
import RACore
import SwiftUI

@main
struct SteamRetroAchievementsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    let model: AppModel

    init() {
        // The updater runs a new copy with this before replacing the old one, so every release must keep answering it, first.
        if CommandLine.arguments.contains("--version") { print(UpdateChecker.currentVersion); exit(0) }
        model = AppModel.shared
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.credentials == nil || [.needsRestart, .portTaken, .cannotSetUp].contains(model.steamState) ? "exclamationmark.triangle" : "trophy")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.launch() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.quitting() }
    }
}

struct MenuContent: View {
    let model: AppModel

    var body: some View {
        Text(model.statusText)
        if model.steamState == .needsRestart {
            Button("Restart Steam…") { confirmRestartSteam() }
        }
        Divider()
        Button("Add Games…") { openInSteam("openAddGames") }.disabled(model.steamState != .connected)
        Button("Settings…") { openInSteam("openSettings") }.disabled(model.steamState != .connected)
        if let update = model.update {
            Divider()
            Button(model.updating ? "Updating…" : "Update Now (\(update.version))") { Task { _ = await model.installUpdate() } }.disabled(model.updating)
            Button("Update Available: \(update.version)…") { AppModel.open(update.page) }
        }
        Divider()
        Button("Uninstall…") { confirmUninstall() }
        Button("Quit Steam RetroAchievements") { NSApp.terminate(nil) }
        Button("Quit and Close Steam's Debug Port") { model.quitting(closePort: true); NSApp.terminate(nil) }
    }

    /// The dialogs live in Steam's library window.
    func openInSteam(_ function: String) {
        model.steam.activateSteam()
        Task { await model.run("window.__sra.\(function)()") }
    }

    func confirmUninstall() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Uninstall Steam RetroAchievements?"
        alert.informativeText = "This turns off Steam's debug switch and Open at login, deletes your saved sign-in and cached data, and moves the app to the Trash. Games it added stay in your library. Restart Steam afterwards."
        let uninstall = alert.addButton(withTitle: "Uninstall")
        uninstall.hasDestructiveAction = true
        uninstall.keyEquivalent = ""  // the first button answers Return otherwise
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await model.uninstallFromMenu() }
    }

    func confirmRestartSteam() {
        let alert = NSAlert()
        alert.messageText = "Restart Steam?"
        alert.informativeText = "This quits Steam and any game running in it, then opens Steam again."
        alert.addButton(withTitle: "Restart Steam")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await model.steam.restartSteam() }
    }
}
#else
import Foundation
import RACore

/// Linux and Windows: no menu bar, just the background program. Status goes to the terminal (Linux), the tray (Windows) and the log.
@main
enum Headless {
    @MainActor static func main() async {
        // The updater runs a new copy with this before replacing the old one, so every release must keep answering it, first.
        if CommandLine.arguments.contains("--version") { print(UpdateChecker.currentVersion); exit(0) }
        #if os(Linux)
        if CommandLine.arguments.contains("--uninstall") { AppModel.shared.uninstallCommand() }
        #endif
        #if os(Windows)
        Tray.replaceRunningCopy()
        Tray.start()
        #endif
        AppModel.shared.launch()
        while true { try? await Task.sleep(for: .seconds(3600)) }
    }
}
#endif
