import AppKit
import SwiftUI

struct SearchPanelView: View {
    let store: PluginStore
    @Bindable var state: PanelState
    let close: () -> Void

    /// Plugins named by the text in Ask, before it is asked.
    private var matches: [Plugin] { state.nameMatches(in: store.plugins) }

    private var results: [Plugin] {
        PluginSearch.results(for: state.query, in: store.plugins, filter: state.filter, limit: .max)
    }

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
                AskResultsView(ask: state.ask, nameMatches: matches, selection: $state.selection,
                               selectedMatch: $state.selectedMatch, askExample: askExample, choose: choose,
                               insertChain: state.insertableChain.map { chain in { insert(chain) } })
            }
            insertionStatus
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
                            PluginRow(plugin: plugin, isSelected: index == state.selection)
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

    /// What ↩ acts on: in Ask, a name match only once it is chosen.
    private func selected(in results: [Plugin]) -> Plugin? {
        let matches = matches
        if !matches.isEmpty { return matches.first { $0.id == state.selectedMatch } }
        let items = state.mode == .search ? results : state.ask.plugins
        return items.indices.contains(state.selection) ? items[state.selection] : nil
    }

    private func move(_ delta: Int, in results: [Plugin]) -> KeyPress.Result {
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

    private func sendQuestion() {
        state.selection = 0
        state.ask.ask(state.query, plugins: store.plugins)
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

    private func reveal(_ plugin: Plugin) {
        guard let url = plugin.revealURL else { return }
        close()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

struct PluginRow: View {
    let plugin: Plugin
    let isSelected: Bool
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

/// Category and character menus under the search field. Each menu lists only values that
/// still have matching plugins, so a choice never leads to an empty list.
private struct FilterBar: View {
    let plugins: [Plugin]
    @Binding var filter: PluginFilter

    var body: some View {
        HStack(spacing: 6) {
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

    /// Categories of the plugins that match the chosen character.
    private var categories: [PluginCategory] {
        let present = Set(plugins.filter { filter.character.isSubset(of: $0.character) }.flatMap(\.categories))
        return PluginCategory.allCases.filter { present.contains($0) || $0 == filter.category }
    }

    /// Character traits of the plugins in the chosen category that have the traits already chosen.
    private var characters: [PluginCharacter] {
        let matching = plugins.filter(filter.matches)
        let present = Set(matching.flatMap(\.character))
        return PluginCharacter.allCases.filter { present.contains($0) || filter.character.contains($0) }
    }
}
