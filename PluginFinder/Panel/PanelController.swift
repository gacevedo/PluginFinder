import AppKit
import SwiftUI

/// State shared between the panel window and its SwiftUI content.
@Observable
final class PanelState {
    enum Insertion: Equatable {
        case idle
        case running(String)
        case failed(String)
    }

    var mode = PanelMode.standard
    var query = ""
    var filter = PluginFilter()
    var selection = 0
    /// The name match chosen while typing in Ask. Nothing is chosen until ↓, so ↩ asks.
    var selectedMatch: Plugin.ID?
    let ask: AskModel
    let history: AskHistory
    /// Which earlier question ↑ brought back; nil once it is edited or asked.
    private(set) var recalled: Int?

    /// Puts a plugin on the DAW's selected tracks; nil when the panel isn't over a DAW that can.
    var insert: ((ReaperScript) async throws -> Void)?
    private(set) var insertion = Insertion.idle
    /// Tells a late reply apart from the insertion the panel is showing now.
    @ObservationIgnored private var insertionID = 0

    /// Whether the note about the wrapper plugin shows.
    private(set) var showsWrapperTip = false

    init(ask: AskModel = AskModel(), history: AskHistory = AskHistory()) {
        self.ask = ask
        self.history = history
    }

    /// True when the text in the field isn't the question the Ask results answer.
    var isNewQuestion: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines) != ask.question
    }

    /// Plugins the text names, listed in Ask while the user types so that a plugin they can name
    /// needs no question.
    func nameMatches(in plugins: [Plugin]) -> [Plugin] {
        guard mode == .ask, !ask.isRunning, isNewQuestion, recalled == nil else { return [] }
        return PluginSearch.nameMatches(for: query, in: plugins)
    }

    /// What Search lists.
    func results(in plugins: [Plugin]) -> [Plugin] {
        PluginSearch.results(for: query, in: plugins, filter: filter, limit: .max)
    }

    /// What ↩ and the other shortcuts act on: in Ask, a name match only once it is chosen.
    /// Pass `results` when they are at hand, to save searching again.
    func selected(in plugins: [Plugin], results: [Plugin]? = nil) -> Plugin? {
        let matches = nameMatches(in: plugins)
        if !matches.isEmpty { return matches.first { $0.id == selectedMatch } }
        let items = mode == .search ? results ?? self.results(in: plugins) : ask.plugins
        return items.indices.contains(selection) ? items[selection] : nil
    }

    /// In Search a favorite moves to the top of its equals: the selection goes with it.
    func toggleFavorite(_ plugin: Plugin, in store: PluginStore) {
        let selected = selected(in: store.plugins)?.id
        store.toggleFavorite(plugin.id)
        if mode == .search, let index = results(in: store.plugins).firstIndex(where: { $0.id == selected }) { selection = index }
    }

    /// ⌘D and ⌘L, for the selected plugin. False for other keys.
    func handleCommand(_ key: String, store: PluginStore) -> Bool {
        switch key {
        case "d":
            if let plugin = selected(in: store.plugins) { toggleFavorite(plugin, in: store) }
        case "l":
            if AskSettings.isEnabled, let plugin = selected(in: store.plugins), !plugin.categories.isEmpty {
                showAlternatives(to: plugin, in: store.plugins)
            }
        default: return false
        }
        return true
    }

    /// ↓ goes into the matches; ↑ from the first one goes back to the question.
    func moveMatch(_ delta: Int, in matches: [Plugin]) {
        let current = matches.firstIndex { $0.id == selectedMatch } ?? -1
        let next = min(max(current + delta, -1), matches.count - 1)
        selectedMatch = matches.indices.contains(next) ? matches[next].id : nil
    }

    /// True while ↑ goes back through earlier questions: in an empty Ask field, or already in them.
    var canRecall: Bool {
        mode == .ask && ask.phase == .idle && !history.questions.isEmpty && (query.isEmpty || recalled != nil)
    }

    /// ↑ (1) goes to the question asked before, ↓ (-1) to the one after, down to the empty field.
    func recall(_ delta: Int) {
        let index = min((recalled ?? -1) + delta, history.questions.count - 1)
        recalled = index < 0 ? nil : index
        query = recalled.map { history.questions[$0] } ?? ""
    }

    /// Asks what is in the field, and remembers it unless it made no sense.
    func sendQuestion(plugins: [Plugin]) {
        selection = 0
        recalled = nil
        ask.ask(query, plugins: plugins)
        if case .failed = ask.phase { return }
        history.add(query)
    }

    /// Shows what could stand in for a plugin, as if the user had asked for it.
    func showAlternatives(to plugin: Plugin, in plugins: [Plugin]) {
        mode = .ask
        selection = 0
        selectedMatch = nil
        recalled = nil
        query = PluginAlternatives.question(for: plugin)
        ask.askAlternatives(to: plugin, plugins: plugins)
        history.add(query)
    }

    func toggleMode() {
        mode = mode == .search ? .ask : .search
        recalled = nil
        selection = 0
        selectedMatch = nil
    }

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

    func updateWrapperTip() async {
        showsWrapperTip = await WrapperTip.isDue(hasReaper: WrapperTip.hasReaper)
    }

    /// For good.
    func dismissWrapperTip(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: WrapperTip.dismissedKey)
        showsWrapperTip = false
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
        selectedMatch = nil
        if let recalled, !history.questions.indices.contains(recalled) || history.questions[recalled] != query { self.recalled = nil }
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
        state.mode = .opening()
        state.query = ""
        state.filter = PluginFilter()
        state.ask.reset()
        state.selection = 0
        state.selectedMatch = nil
        state.resetInsertion()
        // The panel doesn't activate PluginFinder, so the app in front is the one the user came from.
        let reaper = ReaperBridge(app: NSWorkspace.shared.frontmostApplication)
        state.insert = reaper.map { reaper in { try await reaper.insert($0) } }
        Task { await state.updateWrapperTip() }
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
        panel.onCommand = { [weak self] key in
            guard let self else { return false }
            return state.handleCommand(key, store: store)
        }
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
