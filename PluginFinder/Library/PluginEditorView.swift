import AppKit
import SwiftUI

/// Edits one plugin's categories, character and tags. The first change to categories or
/// character turns that list into the user's own; "Use Automatic" goes back to the knowledge base.
struct PluginEditorView: View {
    let store: PluginStore
    let plugin: Plugin

    @State private var newTag = ""

    private var edits: PluginEdits? { store.edits[plugin.id] }

    var body: some View {
        Form {
            Section {
                header
            }

            Section {
                ChipGrid(items: categoryChoices, isOn: { plugin.categories.contains($0) }, label: \.shortName) { category, isOn in
                    store.edit(plugin.id) { $0.categories = toggled(plugin.categories, category, isOn) }
                }
            } header: {
                sectionHeader("Category", isEdited: edits?.categories != nil) {
                    store.edit(plugin.id) { $0.categories = nil }
                }
            }

            ForEach(PluginCharacter.Group.allCases, id: \.self) { group in
                Section {
                    ChipGrid(items: PluginCharacter.allCases.filter { $0.group == group }, isOn: { plugin.character.contains($0) }, label: \.displayName) { character, isOn in
                        store.edit(plugin.id) { $0.character = toggled(plugin.character, character, isOn) }
                    }
                } header: {
                    if group == PluginCharacter.Group.allCases.first {
                        sectionHeader("Character · \(group.rawValue)", isEdited: edits?.character != nil) {
                            store.edit(plugin.id) { $0.character = nil }
                        }
                    } else {
                        Text("Character · \(group.rawValue)")
                    }
                }
            }

            Section("Your Tags") {
                if !plugin.userTags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(plugin.userTags, id: \.self) { tag in
                            RemovableTag(text: tag) {
                                store.edit(plugin.id) { $0.tags.removeAll { $0 == tag } }
                            }
                        }
                    }
                }
                TextField("Add a tag", text: $newTag)
                    .onSubmit(addTag)
            }

            if !plugin.tags.isEmpty {
                Section("Plugin Metadata Tags") {
                    Text(plugin.tags.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if !plugin.presetNames.isEmpty {
                Section("Presets (\(plugin.presetNames.count))") {
                    let shown = plugin.presetNames.prefix(12)
                    Text(shown.joined(separator: ", ") + (plugin.presetNames.count > shown.count ? ", …" : ""))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if edits != nil {
                Section {
                    Button("Reset All Edits", role: .destructive) { store.resetEdits(for: plugin.id) }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(plugin.name)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                Spacer()
                Button { store.toggleFavorite(plugin.id) } label: {
                    Image(systemName: plugin.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(plugin.isFavorite ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                .help(plugin.isFavorite ? "Remove from Favorites" : "Add to Favorites")
                .accessibilityLabel(plugin.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            }
            Text([plugin.vendor, plugin.version.map { "v\($0)" }, plugin.formats.map(\.rawValue).joined(separator: " · ")]
                .compactMap { $0?.nilIfBlank }
                .joined(separator: "  ·  "))
                .foregroundStyle(.secondary)
            if !plugin.emulates.isEmpty {
                Label("Models \(plugin.emulates.joined(separator: ", "))", systemImage: "cpu")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            if let url = plugin.revealURL {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(.link)
                    .padding(.top, 2)
            }
        }
    }

    private func sectionHeader(_ title: String, isEdited: Bool, reset: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            if isEdited {
                Button("Use Automatic", action: reset)
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("Go back to what PluginFinder worked out: \(automaticSummary(title))")
            }
        }
    }

    private func automaticSummary(_ title: String) -> String {
        let profile = store.automaticProfile(for: plugin)
        let values = title.hasPrefix("Category")
            ? profile.categories.map(\.shortName)
            : profile.character.map(\.displayName)
        return values.isEmpty ? "nothing" : values.joined(separator: ", ")
    }

    /// Instruments choose from instrument categories, effects from effect categories,
    /// plus anything already assigned.
    private var categoryChoices: [PluginCategory] {
        PluginCategory.allCases.filter { category in
            if plugin.categories.contains(category) { return true }
            return switch plugin.kind {
            case .instrument: category.isInstrument
            case .effect, .midiEffect: !category.isInstrument
            case .other, nil: true
            }
        }
    }

    private func toggled<T: Equatable>(_ values: [T], _ value: T, _ isOn: Bool) -> [T] {
        var values = values.filter { $0 != value }
        if isOn { values.append(value) }
        return values
    }

    private func addTag() {
        let tag = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        newTag = ""
        guard !tag.isEmpty, !plugin.userTags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
        store.edit(plugin.id) { $0.tags.append(tag) }
    }
}

/// Toggle chips that wrap onto as many lines as they need.
private struct ChipGrid<Item: Hashable>: View {
    let items: [Item]
    let isOn: (Item) -> Bool
    let label: KeyPath<Item, String>
    let set: (Item, Bool) -> Void

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { item in
                let on = isOn(item)
                Button { set(item, !on) } label: {
                    Text(item[keyPath: label])
                        .font(.callout)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .foregroundStyle(on ? .white : .primary)
                        .background(on ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct RemovableTag: View {
    let text: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Remove \(text)")
        }
        .font(.callout)
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

/// Lays out views left to right, wrapping to a new line when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > maxWidth, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
