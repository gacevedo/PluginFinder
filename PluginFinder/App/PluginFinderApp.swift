import AppKit
import SwiftUI

@main
struct PluginFinderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("PluginFinder", systemImage: "puzzlepiece.extension") {
            MenuContent(store: appDelegate.store, panel: appDelegate.panel, hotKeys: appDelegate.hotKeys)
        }
        Settings {
            SettingsView(hotKeys: appDelegate.hotKeys, launchAtLogin: appDelegate.launchAtLogin)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PluginStore()
    lazy var panel = PanelController(store: store)
    lazy var hotKeys = HotKeyManager { [weak self] in self?.panel.toggle() }
    let launchAtLogin = LaunchAtLogin()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // When hosting unit tests, skip scanning, the hot key and folder watching.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        store.loadCache()
        hotKeys.start()
        store.startWatching()
        Task { await store.rescan() }
    }
}

private struct MenuContent: View {
    let store: PluginStore
    let panel: PanelController
    let hotKeys: HotKeyManager
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Search Plugins…  \(hotKeys.choice.symbol)") { panel.show() }
        if !hotKeys.isRegistered {
            Button("⚠︎ \(hotKeys.choice.symbol) couldn't be registered. Change…") { showSettings() }
        }
        Divider()
        Text("\(store.plugins.count) plugins")
        if store.isScanning {
            Text("Scanning…")
        } else if let lastScan = store.lastScan {
            Text("Scanned \(lastScan.formatted(.relative(presentation: .named)))")
        }
        Button("Rescan Now") { Task { await store.rescan() } }
            .disabled(store.isScanning)
        Divider()
        Button("Settings…") { showSettings() }
            .keyboardShortcut(",")
        Button("Quit PluginFinder") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// A menu-bar app isn't active, so bring it forward or the window opens behind the front app.
    private func showSettings() {
        NSApp.activate()
        openSettings()
    }
}
