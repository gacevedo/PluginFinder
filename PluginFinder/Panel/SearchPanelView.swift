import AppKit
import SwiftUI

struct SearchPanelView: View {
    let store: PluginStore
    @Bindable var state: PanelState
    let close: () -> Void
    @Environment(\.openSettings) private var openSettings

    /// Plugins named by the text in Ask, before it is asked.
    private var matches: [Plugin] { state.nameMatches(in: store.plugins) }

    private var results: [Plugin] { state.results(in: store.plugins) }

    var body: some View {
        let results = results
        let matches = matches
        VStack(spacing: 0) {
            searchField(results)
            if state.mode == .search {
                FilterBar(plugins: store.plugins, filter: $state.filter)
                Divider()
                resultList(results)
            } else {
                Divider()
                AskResultsView(ask: state.ask, history: state.history, favorites: store.favorites, nameMatches: matches, selection: $state.selection,
                               selectedMatch: $state.selectedMatch, askExample: askExample, choose: choose,
                               actions: rowActions,
                               insertChain: state.insertableChain.map { chain in { insert(chain) } })
            }
            insertionStatus
            if state.showsWrapperTip {
                Divider()
                WrapperTipView(openSettings: showWrapperSettings, dismiss: { state.dismissWrapperTip() })
            }
            Divider()
            footer(results, matches)
        }
        .frame(minWidth: 480, minHeight: 280)
        .background(.regularMaterial)
        .onChange(of: state.query) { state.queryChanged() }
        .onChange(of: state.selection) { state.clearInsertionFailure() }
        .onChange(of: state.selectedMatch) { state.clearInsertionFailure() }
        .onChange(of: state.filter) { state.selection = 0 }
        .onChange(of: store.plugins) { state.selection = min(state.selection, max(results.count - 1, 0)) }
        .onExitCommand { state.handleEscape(close: close) }
    }

    // MARK: - Search field

    private func searchField(_ results: [Plugin]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: state.mode == .search ? "magnifyingglass" : "sparkles")
                .font(.title2)
                .foregroundStyle(state.mode == .search ? Color.secondary : Color.accentColor)
                .frame(width: 26)
            TextField(state.mode == .search ? "Search your plugins…" : "Describe what you need…", text: $state.query)
                .textFieldStyle(.plain)
                .font(.title2)
                .onKeyPress(.downArrow) { move(1, in: results) }
                .onKeyPress(.upArrow) { move(-1, in: results) }
                .onKeyPress(.tab) {
                    guard AskSettings.isEnabled else { return .ignored }
                    state.toggleMode()
                    return .handled
                }
                .onKeyPress(keys: [.return]) { press in
                    handleReturn(press.modifiers, in: results)
                }
            if store.isScanning || state.ask.isRunning {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .padding(.top, 6)
    }

    // MARK: - Results

    @ViewBuilder
    private func resultList(_ results: [Plugin]) -> some View {
        if results.isEmpty {
            ContentUnavailableView {
                Label(emptyTitle, systemImage: store.isScanning ? "hourglass" : "puzzlepiece.extension")
            } description: {
                Text(emptyMessage)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        // Rows are identified by plugin id only. An extra `.id(index)` here would
                        // replace that identity, and the lazy stack would keep showing stale rows.
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, plugin in
                            PluginRow(plugin: plugin, isSelected: index == state.selection, isFavorite: plugin.isFavorite,
                                      actions: rowActions)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { choose(plugin) }
                                .onTapGesture { state.selection = index }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: state.selection) { _, index in
                    if results.indices.contains(index) { proxy.scrollTo(results[index].id) }
                }
                // A new query starts at the top, even when the selection was already 0.
                .onChange(of: state.query) {
                    if let first = results.first { proxy.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: state.filter) {
                    if let first = results.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
    }

    /// A query of three or more words reads as a question for Ask mode.
    private var queryIsQuestion: Bool {
        AskSettings.isEnabled && state.query.split(whereSeparator: \.isWhitespace).count >= 3
    }

    private var emptyTitle: String {
        if store.isScanning, store.plugins.isEmpty { return "Scanning plugins…" }
        return store.plugins.isEmpty ? "No plugins found" : "No matches"
    }

    private var emptyMessage: String {
        if store.isScanning, store.plugins.isEmpty { return "Looking for AU, VST3, CLAP and AAX plugins." }
        if queryIsQuestion, !store.plugins.isEmpty {
            return "Press ↩ to ask: “\(state.query.trimmingCharacters(in: .whitespaces))”"
        }
        return store.plugins.isEmpty
            ? "PluginFinder looks in the standard Audio Units, VST3, CLAP and AAX folders."
            : state.filter.isEmpty
                ? "Try a plugin name, vendor, category (EQ, reverb) or character (vintage, opto)."
                : "Nothing matches these filters. Clear them or try other words."
    }

    // MARK: - Footer

    @ViewBuilder
    private var insertionStatus: some View {
        switch state.insertion {
        case .idle:
            EmptyView()
        case .running(let name):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Inserting \(name) in REAPER…").lineLimit(1)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(8)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
                .padding(8)
        }
    }

    /// The shortcuts that work right now. Each one can also be clicked.
    private func footer(_ results: [Plugin], _ matches: [Plugin]) -> some View {
        let plugin = selected(in: results)
        return HStack(spacing: 14) {
            if state.mode == .search {
                Text(state.query.isEmpty && state.filter.isEmpty
                     ? "\(store.plugins.count) plugins"
                     : "\(results.count) of \(store.plugins.count)")
            } else {
                Text(askStatus)
            }
            Spacer()
            if AskSettings.isEnabled {
                KeyHint(key: "⇥", label: state.mode == .search ? "Ask" : "Search") { state.toggleMode() }
            }
            if state.canRecall, state.recalled == nil {
                KeyHint(key: "↑", label: "Recent") { state.recall(1) }
            }
            if !matches.isEmpty, plugin == nil {
                KeyHint(key: "↓", label: "Select") { state.moveMatch(1, in: matches) }
            }
            if state.mode == .ask, plugin == nil || (matches.isEmpty && state.isNewQuestion) {
                KeyHint(key: "↩", label: "Ask", action: pressReturn)
            } else if let plugin {
                if state.canInsert(plugin) {
                    KeyHint(key: "↩", label: "Insert on track", action: pressReturn)
                    KeyHint(key: "⌥↩", label: "Copy name") { copyName(plugin) }
                } else {
                    KeyHint(key: "↩", label: "Copy name", action: pressReturn)
                }
                if plugin.revealURL != nil {
                    KeyHint(key: "⌘↩", label: "Show in Finder") { reveal(plugin) }
                }
            } else if queryIsQuestion, !store.plugins.isEmpty {
                KeyHint(key: "↩", label: "Ask", action: pressReturn) // Search found nothing, so ↩ asks
            }
            KeyHint(key: "esc", label: state.ask.isRunning ? "Stop" : "Close") { state.handleEscape(close: close) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var askStatus: String {
        guard state.ask.isRunning else { return "Ask" }
        return state.ask.runningStatus
    }

    // MARK: - Actions

    private func selected(in results: [Plugin]) -> Plugin? { state.selected(in: store.plugins, results: results) }

    private func move(_ delta: Int, in results: [Plugin]) -> KeyPress.Result {
        if state.canRecall {
            state.recall(-delta)
            return .handled
        }
        let matches = matches
        if !matches.isEmpty {
            state.moveMatch(delta, in: matches)
            return .handled
        }
        let items = state.mode == .search ? results : state.ask.plugins
        guard !items.isEmpty else { return .handled }
        state.selection = min(max(state.selection + delta, 0), items.count - 1)
        return .handled
    }

    /// The ↩ label in the footer.
    private func pressReturn() { _ = handleReturn([], in: results) }

    /// Return inserts the selected plugin in REAPER or copies its name (⌥ always copies, ⌘ shows it in
    /// Finder, ⇧ inserts the whole chain). In Ask mode it sends a new
    /// question, unless a name match is chosen; in search mode, a question with no matches is sent to Ask mode.
    private func handleReturn(_ modifiers: EventModifiers, in results: [Plugin]) -> KeyPress.Result {
        switch state.mode {
        case .search:
            if results.isEmpty, queryIsQuestion, !store.plugins.isEmpty {
                state.mode = .ask
                sendQuestion()
                return .handled
            }
        case .ask:
            let choseMatch = !matches.isEmpty && selected(in: results) != nil
            if !choseMatch, state.isNewQuestion || state.ask.phase == .idle {
                sendQuestion()
                return .handled
            }
        }
        guard let plugin = selected(in: results) else { return .handled }
        if modifiers.contains(.command) {
            reveal(plugin)
        } else if modifiers.contains(.option) {
            copyName(plugin)
        } else if modifiers.contains(.shift), state.mode == .ask, let chain = state.insertableChain {
            insert(chain)
        } else {
            choose(plugin)
        }
        return .handled
    }

    private func sendQuestion() { state.sendQuestion(plugins: store.plugins) }

    private var rowActions: PluginRow.Actions {
        PluginRow.Actions(toggleFavorite: { state.toggleFavorite($0, in: store) },
                          showAlternatives: AskSettings.isEnabled ? { state.showAlternatives(to: $0, in: store.plugins) } : nil)
    }

    private func askExample(_ question: String) {
        state.query = question
        sendQuestion()
    }

    private func choose(_ plugin: Plugin) {
        guard state.canInsert(plugin), let script = ReaperScript(plugin: plugin, preferring: InsertFormat.preferred) else { return copyName(plugin) }
        insert(script)
    }

    private func insert(_ script: ReaperScript) {
        Task { await state.insert(script, close: close) }
    }

    /// Copies the plugin name so it can be pasted into the DAW's plugin search.
    private func copyName(_ plugin: Plugin) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plugin.name, forType: .string)
        close()
    }

    private func showWrapperSettings() {
        close()
        SettingsTab.plugin.select()
        NSApp.activate() // or the window opens behind the front app
        openSettings()
    }

    private func reveal(_ plugin: Plugin) {
        guard let url = plugin.revealURL else { return }
        close()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

struct PluginRow: View {
    /// What the selected row's buttons do.
    struct Actions {
        var toggleFavorite: (Plugin) -> Void
        /// nil while Ask is turned off.
        var showAlternatives: ((Plugin) -> Void)?
    }

    let plugin: Plugin
    let isSelected: Bool
    /// Not read from `plugin`, which in an answer is as it was when asked.
    let isFavorite: Bool
    let actions: Actions
    /// Why it answers the question, in Ask mode.
    var reason: String?
    /// What to aim for with it, when Claude answered.
    var settings: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(isSelected ? .white : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(plugin.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(isSelected ? .white.opacity(0.8) : .secondary)
                    .lineLimit(1)
                if let reason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(isSelected ? .white : .primary.opacity(0.85))
                        .lineLimit(1)
                        .help(reason)
                }
                if let settings {
                    Label("Aim for: \(settings)", systemImage: "dial.medium")
                        .font(.caption)
                        .foregroundStyle(isSelected ? .white : .primary.opacity(0.85))
                        .lineLimit(2)
                        .help("Suggested by Claude. Adjust by ear.")
                }
            }
            Spacer(minLength: 8)
            if isSelected, let showAlternatives = actions.showAlternatives, !plugin.categories.isEmpty {
                rowButton("arrow.triangle.swap", "Alternatives", "⌘L") { showAlternatives(plugin) }
            }
            if plugin.isInstalled, isSelected || isFavorite {
                rowButton(isFavorite ? "star.fill" : "star", isFavorite ? "Remove from Favorites" : "Add to Favorites", "⌘D") {
                    actions.toggleFavorite(plugin)
                }
            }
            HStack(spacing: 4) {
                ForEach(plugin.formats, id: \.self) { FormatBadge(text: $0.rawValue, isSelected: isSelected) }
                if !plugin.isInstalled { FormatBadge(text: "Not installed", isSelected: isSelected) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(isSelected ? .white : .primary)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
    }

    private func rowButton(_ symbol: String, _ title: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(isSelected ? .white : .yellow)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false) // the text field keeps the keyboard
        .help("\(title) (\(key))")
        .accessibilityLabel(title)
    }

    /// "FabFilter · EQ · Clean, Modern": vendor, categories, then up to three character traits.
    private var subtitle: String {
        let character = plugin.cardCharacter.map(\.displayName).joined(separator: ", ")
        return [plugin.vendor, plugin.categorySummary.nilIfBlank, character.nilIfBlank]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var icon: String {
        if let category = plugin.categories.first { return category.symbol }
        return switch plugin.kind {
        case .instrument: "pianokeys"
        case .midiEffect: "pianokeys.inverse"
        case .effect: "slider.horizontal.3"
        case .other, nil: "puzzlepiece.extension"
        }
    }
}

struct FormatBadge: View {
    let text: String
    let isSelected: Bool

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold).monospaced())
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .foregroundStyle(isSelected ? .white : .secondary)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isSelected ? .white.opacity(0.7) : .secondary.opacity(0.5))
            )
    }
}

/// A shortcut and what it does; clicking it does the same.
struct KeyHint: View {
    let key: String
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(key)
                    .font(.caption.monospaced())
                    .padding(.horizontal, 4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                Text(label)
            }
            .foregroundStyle(isHovered ? .primary : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false) // the text field keeps the keyboard
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
    }
}

/// Favorites, category and character under the search field. Each menu lists only values that
/// still have matching plugins, so a choice never leads to an empty list.
private struct FilterBar: View {
    let plugins: [Plugin]
    @Binding var filter: PluginFilter

    var body: some View {
        HStack(spacing: 6) {
            if filter.favoritesOnly || plugins.contains(where: \.isFavorite) {
                Toggle(isOn: $filter.favoritesOnly) {
                    Label("Favorites", systemImage: filter.favoritesOnly ? "star.fill" : "star")
                }
                .toggleStyle(.button)
                .help("Show only your favorites")
            }

            Menu {
                Button("Any Category") { filter.category = nil }
                Divider()
                ForEach(categories, id: \.self) { category in
                    Toggle(isOn: Binding(
                        get: { filter.category == category },
                        set: { filter.category = $0 ? category : nil }
                    )) {
                        Label(category.displayName, systemImage: category.symbol)
                    }
                }
            } label: {
                Label(filter.category?.displayName ?? "Category", systemImage: filter.category?.symbol ?? "square.grid.2x2")
            }
            .fixedSize()

            Menu {
                ForEach(PluginCharacter.Group.allCases, id: \.self) { group in
                    let values = characters.filter { $0.group == group }
                    if !values.isEmpty {
                        Section(group.rawValue) {
                            ForEach(values, id: \.self) { character in
                                Toggle(character.displayName, isOn: Binding(
                                    get: { filter.character.contains(character) },
                                    set: { isOn in
                                        if isOn { filter.character.insert(character) } else { filter.character.remove(character) }
                                    }
                                ))
                            }
                        }
                    }
                }
            } label: {
                Label(characterTitle, systemImage: "paintpalette")
            }
            .fixedSize()

            if !filter.isEmpty {
                Button("Clear") { filter = PluginFilter() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            Spacer()
        }
        .menuStyle(.button)
        .buttonStyle(.accessoryBar)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var characterTitle: String {
        guard !filter.character.isEmpty else { return "Character" }
        return PluginCharacter.allCases.filter(filter.character.contains).map(\.displayName).joined(separator: " + ")
    }

    /// Categories of the plugins that match the other choices.
    private var categories: [PluginCategory] {
        var others = filter
        others.category = nil
        let present = Set(plugins.filter(others.matches).flatMap(\.categories))
        return PluginCategory.allCases.filter { present.contains($0) || $0 == filter.category }
    }

    /// Character traits of the plugins in the chosen category that have the traits already chosen.
    private var characters: [PluginCharacter] {
        let matching = plugins.filter(filter.matches)
        let present = Set(matching.flatMap(\.character))
        return PluginCharacter.allCases.filter { present.contains($0) || filter.character.contains($0) }
    }
}
