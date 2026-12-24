import Foundation

/// One answer to a question, resolved to an installed plugin. The card shows the plugin's own
/// facts (vendor, categories, character); the model's reasons were dropped because they mostly
/// repeated those facts and sometimes got them wrong. AskReason writes them from known facts instead.
nonisolated struct AskSuggestion: Identifiable, Hashable, Sendable {
    var plugin: Plugin
    /// What to aim for ("4:1, slow attack, 2-3 dB of gain reduction"), from Claude only: the on-device
    /// model's were mostly wrong. No control names: Claude got those wrong too often.
    var settings: String?

    var id: Plugin.ID { plugin.id }
}

/// Turns what the model wrote (complete or still streaming) into suggestions.
nonisolated enum AskResolver {
    /// What an answer may contain, beyond being installed.
    struct Constraints: Sendable {
        /// Only these refs (lowercased), when the candidates were picked in code.
        var refs: Set<String>?
        /// Only plugins in this category, when the question's keywords name one.
        var category: PluginCategory?
    }

    /// Keeps refs that name an installed plugin meeting the constraints, once each, in the
    /// model's order. Anything else is a plugin the model made up, one outside the candidates or
    /// category ("Fix muddy vocal" -> an amp), or a ref it hasn't finished writing.
    static func resolve(_ refs: [String], in catalog: PluginCatalog, constraints: Constraints = Constraints()) -> [AskSuggestion] {
        var seen: Set<Plugin.ID> = []
        return refs.compactMap { ref in
            // The model sometimes copies the whole line ("p12: Pro-Q 4 by FabFilter; EQ").
            let ref = ref.prefix { $0 != ":" }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard constraints.refs?.contains(ref) ?? true,
                  let plugin = catalog.plugin(ref: ref),
                  constraints.category.map(plugin.categories.contains) ?? true,
                  seen.insert(plugin.id).inserted
            else { return nil }
            return AskSuggestion(plugin: plugin)
        }
    }
}
