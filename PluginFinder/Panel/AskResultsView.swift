import SwiftUI

/// Ask mode's result area: the model's ranked plugins, or keyword matches when the model is unavailable.
struct AskResultsView: View {
    let ask: AskModel
    @Binding var selection: Int
    /// Double click: insert or copy the name, like ↩.
    let choose: (Plugin) -> Void
    /// Inserts the whole chain; nil when it can't be.
    let insertChain: (() -> Void)?

    var body: some View {
        switch ask.phase {
        case .idle:
            message("Ask in plain language", "sparkles",
                    "Describe a problem or a goal, such as “compress vocal with vintage color” or “tame harsh cymbals”, then press ↩.")
        case .failed(let reason) where reason == AskEngine.unclear || reason == AskChain.unclear:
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
                if ask.plugins.isEmpty {
                    message("No matches", "magnifyingglass",
                            "Name a kind of plugin (compressor, reverb, EQ) or a character (vintage, tape, clean).")
                } else {
                    list(ask.plugins)
                }
            }
        case .running where ask.suggestions.isEmpty:
            VStack(spacing: 10) {
                ProgressView()
                Text("Looking through your plugins…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .done where ask.plugins.isEmpty:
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
                list(ask.plugins)
            }
        }
    }

    /// Rows get their item, never an index into the model's arrays: a new question empties those
    /// arrays while SwiftUI may still update the old rows, and indexing them then crashed.
    /// Installed plugins first, then the others under their own heading.
    private func list(_ items: [Plugin]) -> some View {
        // A chain keeps its order, so a missing step isn't set apart.
        let firstMissing = ask.chain == nil ? items.first { !$0.isInstalled }?.id : nil
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if let chain = ask.chain {
                        HStack {
                            Text("\(chain.title), first to last")
                            Spacer()
                            if let insertChain {
                                Button(action: insertChain) { KeyHint(key: "⇧↩", label: "Insert chain") }
                                    .buttonStyle(.plain)
                                    .help("Insert these plugins in this order on the selected tracks")
                            }
                        }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 4)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if item.id == firstMissing {
                            Text(index == 0 ? "Nothing installed fits. You could look at:" : "You don't have these, but they fit too")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                        }
                        PluginRow(plugin: item, isSelected: index == selection, reason: ask.reason(for: item),
                                  settings: ask.settings(for: item))
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { choose(item) }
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
