import AppKit
import SwiftUI

@main
struct PluginFinderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("PluginFinder", systemImage: "puzzlepiece.extension") {
            MenuContent(store: appDelegate.store, panel: appDelegate.panel)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = PluginStore()
    lazy var panel = PanelController(store: store)
    private var hotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // When hosting unit tests, skip scanning, the hot key and folder watching.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        store.loadCache()
        hotKey = GlobalHotKey { [weak self] in self?.panel.toggle() }
        store.startWatching()
        Task { await store.rescan() }
    }
}

private struct MenuContent: View {
    let store: PluginStore
    let panel: PanelController

    var body: some View {
        Button("Search Plugins…  ⌥Space") { panel.show() }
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
        Button("Quit PluginFinder") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
