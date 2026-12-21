import AppKit
import SwiftUI

struct SearchPanelView: View {
    let store: PluginStore
    @Bindable var state: PanelState
    let close: () -> Void

    private var results: [Plugin] {
        PluginSearch.results(for: state.query, in: store.plugins, filter: state.filter, limit: .max)
    }

    var body: some View {
        let results = results
        VStack(spacing: 0) {
            searchField(results)
            FilterBar(plugins: store.plugins, filter: $state.filter)
            Divider()
            resultList(results)
            Divider()
            footer(results)
        }
        .frame(minWidth: 480, minHeight: 280)
        .background(.regularMaterial)
        .onChange(of: state.query) { state.selection = 0 }
        .onChange(of: state.filter) { state.selection = 0 }
        .onChange(of: store.plugins) { state.selection = min(state.selection, max(results.count - 1, 0)) }
        .onExitCommand(perform: close)
    }

    // MARK: - Search field

    private func searchField(_ results: [Plugin]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
            TextField("Search your plugins…", text: $state.query)
                .textFieldStyle(.plain)
                .font(.title2)
                .onKeyPress(.downArrow) { move(1, in: results) }
                .onKeyPress(.upArrow) { move(-1, in: results) }
                .onKeyPress(keys: [.return]) { press in
                    guard let plugin = selected(in: results) else { return .handled }
                    press.modifiers.contains(.command) ? reveal(plugin) : copyName(plugin)
                    return .handled
                }
            if store.isScanning {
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
                                .onTapGesture(count: 2) { copyName(plugin) }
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

    private var emptyTitle: String {
        if store.isScanning, store.plugins.isEmpty { return "Scanning plugins…" }
        return store.plugins.isEmpty ? "No plugins found" : "No matches"
    }

    private var emptyMessage: String {
        if store.isScanning, store.plugins.isEmpty { return "Looking for AU, VST3, CLAP and AAX plugins." }
        return store.plugins.isEmpty
            ? "PluginFinder looks in the standard Audio Units, VST3, CLAP and AAX folders."
            : state.filter.isEmpty
                ? "Try a plugin name, vendor, category (EQ, reverb) or character (vintage, opto)."
                : "Nothing matches these filters. Clear them or try other words."
    }

    // MARK: - Footer

    private func footer(_ results: [Plugin]) -> some View {
        HStack(spacing: 14) {
            Text(state.query.isEmpty && state.filter.isEmpty
                 ? "\(store.plugins.count) plugins"
                 : "\(results.count) of \(store.plugins.count)")
            Spacer()
            KeyHint(key: "↩", label: "Copy name")
            KeyHint(key: "⌘↩", label: "Show in Finder")
            KeyHint(key: "esc", label: "Close")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Actions

    private func selected(in results: [Plugin]) -> Plugin? {
        results.indices.contains(state.selection) ? results[state.selection] : nil
    }

    private func move(_ delta: Int, in results: [Plugin]) -> KeyPress.Result {
        guard !results.isEmpty else { return .handled }
        state.selection = min(max(state.selection + delta, 0), results.count - 1)
        return .handled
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

private struct PluginRow: View {
    let plugin: Plugin
    let isSelected: Bool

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
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(plugin.formats, id: \.self) { FormatBadge(format: $0, isSelected: isSelected) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(isSelected ? .white : .primary)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
    }

    /// "FabFilter · EQ · Clean, Modern": vendor, categories, then up to three character traits.
    private var subtitle: String {
        let character = plugin.character.prefix(3).map(\.displayName).joined(separator: ", ")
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

private struct FormatBadge: View {
    let format: PluginFormat
    let isSelected: Bool

    var body: some View {
        Text(format.rawValue)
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

private struct KeyHint: View {
    let key: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption.monospaced())
                .padding(.horizontal, 4)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
            Text(label)
        }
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
