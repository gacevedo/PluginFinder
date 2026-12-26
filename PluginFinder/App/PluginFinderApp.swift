import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        #if DEBUG
        if CoverageReport.runFromCommandLine() || AskReport.runFromCommandLine() || AskEval.runFromCommandLine()
            || ClaudeReport.runFromCommandLine() || ClaudeEval.runFromCommandLine() { return }
        #endif
        PluginFinderApp.main()
    }
}

struct PluginFinderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("PluginFinder", systemImage: "puzzlepiece.extension") {
            MenuContent(store: appDelegate.store, panel: appDelegate.panel, hotKeys: appDelegate.hotKeys)
        }
        Window("Plugin Library", id: LibraryWindow.id) {
            LibraryView(store: appDelegate.store)
        }
        .defaultSize(width: 1100, height: 680)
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
    lazy var wrappers = WrapperServer(plugins: { [store] in store.plugins })

    func applicationDidFinishLaunching(_ notification: Notification) {
        // When hosting unit tests, skip scanning, the hot key and folder watching.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        store.loadCache()
        hotKeys.start()
        wrappers.start()
        store.startWatching()
        Task { await store.rescan() }
    }
}

private struct MenuContent: View {
    let store: PluginStore
    let panel: PanelController
    let hotKeys: HotKeyManager
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Find a Plugin…  \(hotKeys.choice.symbol)") { panel.show() }
        if !hotKeys.isRegistered {
            Button("⚠︎ \(hotKeys.choice.symbol) couldn't be registered. Change…") { showSettings() }
        }
        Button("Plugin Library…") { showLibrary() }
            .keyboardShortcut("l")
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

    private func showLibrary() {
        NSApp.activate()
        openWindow(id: LibraryWindow.id)
    }

    /// A menu-bar app isn't active, so bring it forward or the window opens behind the front app.
    private func showSettings() {
        NSApp.activate()
        openSettings()
    }
}

enum LibraryWindow {
    static let id = "library"
}
