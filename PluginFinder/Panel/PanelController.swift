import AppKit
import SwiftUI

/// State shared between the panel window and its SwiftUI content.
@Observable
final class PanelState {
    enum Mode { case search, ask }

    var mode = Mode.search
    var query = ""
    var filter = PluginFilter()
    var selection = 0
    let ask: AskModel

    init(ask: AskModel = AskModel()) { self.ask = ask }

    /// Typing starts the selection over. Emptying the field also clears the Ask answers (and stops
    /// a running one), so they never sit under a question that is gone. Edits that leave text keep
    /// them until ↩, since a new answer takes several seconds.
    func queryChanged() {
        selection = 0
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ask.reset() }
    }

    /// Esc stops a running answer first; otherwise it closes the panel.
    func handleEscape(close: () -> Void) {
        if ask.isRunning { ask.cancel() } else { close() }
    }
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
        state.mode = .search
        state.query = ""
        state.filter = PluginFilter()
        state.ask.reset()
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
        state.ask.cancel()
        panel.orderOut(nil)
    }

    private func makePanel() -> FloatingPanel {
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420))
        let view = SearchPanelView(store: store, state: state, close: { [weak self] in self?.hide() })
        panel.contentView = NSHostingView(rootView: view)
        panel.onResignKey = { [weak self] in self?.hide() } // clicking back into the DAW dismisses it
        panel.onCancel = { [weak self] in self?.state.handleEscape { self?.hide() } }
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
