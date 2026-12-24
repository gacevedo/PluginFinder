import AppKit
import SwiftUI

/// State shared between the panel window and its SwiftUI content.
@Observable
final class PanelState {
    enum Mode { case search, ask }
    enum Insertion: Equatable {
        case idle
        case running(String)
        case failed(String)
    }

    var mode = Mode.search
    var query = ""
    var filter = PluginFilter()
    var selection = 0
    let ask: AskModel

    /// Puts a plugin on the DAW's selected tracks; nil when the panel isn't over a DAW that can.
    var insert: ((ReaperScript) async throws -> Void)?
    private(set) var insertion = Insertion.idle
    /// Tells a late reply apart from the insertion the panel is showing now.
    @ObservationIgnored private var insertionID = 0

    init(ask: AskModel = AskModel()) { self.ask = ask }

    /// True when ↩ inserts the plugin; otherwise it copies the name.
    func canInsert(_ plugin: Plugin) -> Bool {
        insert != nil && ReaperScript(plugin: plugin) != nil
    }

    /// The chain Ask answered with, when it can be inserted as a whole.
    var insertableChain: ReaperScript? {
        guard insert != nil, let chain = ask.chain else { return nil }
        return ReaperScript(title: chain.title, plugins: chain.steps.map(\.plugin), preferring: InsertFormat.preferred)
    }

    /// Closes the panel once everything is in. A problem is shown instead, and the panel stays.
    func insert(_ script: ReaperScript, close: @escaping () -> Void) async {
        guard let insert else { return }
        if case .running = insertion { return } // a second ↩ would insert it twice
        insertionID += 1
        let id = insertionID
        insertion = .running(script.title)
        do {
            try await insert(script)
            guard id == insertionID else { return }
            insertion = .idle
            close()
        } catch {
            guard id == insertionID else { return }
            insertion = .failed(error.localizedDescription)
        }
    }

    func resetInsertion() {
        insertionID += 1
        insertion = .idle
    }

    /// An old problem says nothing about another plugin.
    func clearInsertionFailure() {
        if case .failed = insertion { insertion = .idle }
    }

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
        state.resetInsertion()
        // The panel doesn't activate PluginFinder, so the app in front is the one the user came from.
        let reaper = ReaperBridge(app: NSWorkspace.shared.frontmostApplication)
        state.insert = reaper.map { reaper in { try await reaper.insert($0) } }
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
