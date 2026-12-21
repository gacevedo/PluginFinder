import SwiftUI

/// Ask mode's result area: the model's ranked plugins, or keyword matches when the model is unavailable.
struct AskResultsView: View {
    let ask: AskModel
    @Binding var selection: Int
    let copyName: (Plugin) -> Void

    var body: some View {
        switch ask.phase {
        case .idle:
            message("Ask in plain language", "sparkles",
                    "Describe a problem or a goal, such as “compress vocal with vintage color” or “tame harsh cymbals”, then press ↩.")
        case .failed(let reason) where reason == AskEngine.unclear:
            message("Not sure what you need", "questionmark.bubble", reason)
        case .failed(let reason) where ask.suggestions.isEmpty:
            message("No answer", "exclamationmark.triangle", reason)
        case .fallback(let reason, let reading):
            VStack(spacing: 0) {
                Label(fallbackNote(reason: reason, reading: reading), systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                if ask.fallbackResults.isEmpty {
                    message("No matches", "magnifyingglass",
                            "Name a kind of plugin (compressor, reverb, EQ) or a character (vintage, tape, clean).")
                } else {
                    list(ask.fallbackResults, plugin: { $0 }) { plugin, index in
                        PluginRow(plugin: plugin, isSelected: index == selection)
                    }
                }
            }
        case .running where ask.suggestions.isEmpty:
            VStack(spacing: 10) {
                ProgressView()
                Text("Looking through your plugins…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .done where ask.suggestions.isEmpty:
            message("Nothing installed fits", "puzzlepiece.extension",
                    "Try describing the sound differently, or search by name with ⇥.")
        default:
            VStack(spacing: 0) {
                if case .failed(let reason) = ask.phase {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .padding(8)
                }
                list(ask.suggestions, plugin: \.plugin) { suggestion, index in
                    PluginRow(plugin: suggestion.plugin, isSelected: index == selection)
                }
            }
        }
    }

    /// Rows get their item, never an index into the model's arrays: a new question empties those
    /// arrays while SwiftUI may still update the old rows, and indexing them then crashed.
    private func list<Item: Identifiable>(
        _ items: [Item], plugin: @escaping (Item) -> Plugin, @ViewBuilder row: @escaping (Item, Int) -> some View
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(item, index)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { copyName(plugin(item)) }
                            .onTapGesture { selection = index }
                    }
                }
                .padding(6)
            }
            .onChange(of: selection) { _, index in
                if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
            }
        }
    }

    private func message(_ title: String, _ symbol: String, _ text: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(text)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fallbackNote(reason: String, reading: AskInterpretation) -> String {
        reading.isEmpty
            ? "\(reason) Showing keyword matches."
            : "\(reason) Showing keyword matches: \(reading.summary)."
    }
}
