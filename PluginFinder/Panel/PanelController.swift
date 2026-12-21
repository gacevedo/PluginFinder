import AppKit
import SwiftUI

/// State shared between the panel window and its SwiftUI content.
@Observable
final class PanelState {
    var query = ""
    var filter = PluginFilter()
    var selection = 0
}

/// Shows and hides the search panel over whatever app is in front.
final class PanelController {
    private let store: PluginStore
    private let state = PanelState()
    private lazy var panel: FloatingPanel = makePanel()

    init(store: PluginStore) {
        self.store = store
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        state.query = ""
        state.filter = PluginFilter()
        state.selection = 0
        position(panel) // creates the panel and its view on first use
        panel.makeKeyAndOrderFront(nil)
        // Focus the search field through AppKit. SwiftUI's @FocusState request was dropped on the
        // first open when show() ran from the Carbon hot key handler, leaving the panel itself as
        // first responder: typing just beeped until the panel was reopened.
        panel.focusSearchField()
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func makePanel() -> FloatingPanel {
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420))
        let view = SearchPanelView(store: store, state: state, close: { [weak self] in self?.hide() })
        panel.contentView = NSHostingView(rootView: view)
        panel.onResignKey = { [weak self] in self?.hide() } // clicking back into the DAW dismisses it
        panel.onCancel = { [weak self] in self?.hide() }
        return panel
    }

    /// Centers the panel horizontally in the upper third of the screen with the mouse pointer.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.maxY - visible.height / 4 - size.height / 2
        )
        panel.setFrameOrigin(NSPoint(x: origin.x, y: max(visible.minY, origin.y)))
    }
}
