import SwiftUI

/// Sidebar sections of the Library window.
enum LibrarySection: Hashable {
    case all, favorites, edited, uncategorized
    case category(PluginCategory)

    func contains(_ plugin: Plugin, edits: [String: PluginEdits]) -> Bool {
        switch self {
        case .all: true
        case .favorites: plugin.isFavorite
        case .edited: edits[plugin.id] != nil
        case .uncategorized: plugin.categories.isEmpty
        case .category(let category): plugin.categories.contains(category)
        }
    }
}

/// Browse every installed plugin by category and edit its categories, character and tags.
struct LibraryView: View {
    let store: PluginStore

    @State private var section: LibrarySection? = .all
    @State private var selection = Set<Plugin.ID>()
    @State private var query = ""
    @State private var sortOrder = [KeyPathComparator(\Plugin.name, comparator: .localizedStandard)]

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } content: {
            table
                .navigationSplitViewColumnWidth(min: 420, ideal: 560)
        } detail: {
            detail
                .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search plugins")
        .navigationTitle("Plugin Library")
        .frame(minWidth: 900, minHeight: 500)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        let plugins = store.plugins
        return List(selection: $section) {
            Section {
                row("All Plugins", "puzzlepiece.extension", .all, plugins)
                row("Favorites", "star", .favorites, plugins)
                row("Edited", "pencil", .edited, plugins)
                row("Uncategorized", "questionmark.square.dashed", .uncategorized, plugins)
            }
            Section("Effects") {
                ForEach(PluginCategory.allCases.filter { !$0.isInstrument }) { category in
                    row(category.displayName, category.symbol, .category(category), plugins)
                }
            }
            Section("Instruments") {
                ForEach(PluginCategory.allCases.filter(\.isInstrument)) { category in
                    row(category.displayName, category.symbol, .category(category), plugins)
                }
            }
        }
    }

    private func row(_ title: String, _ symbol: String, _ section: LibrarySection, _ plugins: [Plugin]) -> some View {
        let count = plugins.count { section.contains($0, edits: store.edits) }
        return Label(title, systemImage: symbol)
            .badge(count)
            .foregroundStyle(count == 0 ? .secondary : .primary)
            .tag(section)
    }

    // MARK: - Table

    private var visiblePlugins: [Plugin] {
        let section = section ?? .all
        let inSection = store.plugins.filter { section.contains($0, edits: store.edits) }
        return PluginSearch.results(for: query, in: inSection, limit: .max).sorted(using: sortOrder)
    }

    private var table: some View {
        Table(visiblePlugins, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { plugin in
                HStack(spacing: 4) {
                    Text(plugin.name)
                    if plugin.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .help("Favorite")
                    }
                    if store.edits[plugin.id] != nil {
                        Image(systemName: "pencil")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Edited")
                    }
                }
            }
            .width(min: 140, ideal: 200)
            TableColumn("Vendor", value: \.vendorName, comparator: .localizedStandard)
                .width(min: 80, ideal: 120)
            TableColumn("Category", value: \.categorySummary, comparator: .localizedStandard)
                .width(min: 80, ideal: 120)
            TableColumn("Character", value: \.characterSummary, comparator: .localizedStandard)
                .width(min: 80, ideal: 160)
            TableColumn("Formats") { plugin in
                Text(plugin.formats.map(\.rawValue).joined(separator: " "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 110)
        }
        .overlay {
            if visiblePlugins.isEmpty {
                ContentUnavailableView(
                    store.plugins.isEmpty ? "No Plugins" : "No Matches",
                    systemImage: "puzzlepiece.extension",
                    description: Text(store.plugins.isEmpty ? "Scanning finds AU, VST3, CLAP and AAX plugins." : "Try another section or search.")
                )
            }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if selection.count == 1, let id = selection.first, let plugin = store.plugins.first(where: { $0.id == id }) {
            PluginEditorView(store: store, plugin: plugin)
                .id(plugin.id)
        } else {
            ContentUnavailableView(
                selection.isEmpty ? "No Selection" : "\(selection.count) Plugins Selected",
                systemImage: "slider.horizontal.3",
                description: Text("Select one plugin to edit its categories, character and tags.")
            )
        }
    }
}
