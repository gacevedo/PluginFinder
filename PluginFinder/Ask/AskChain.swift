import Foundation

/// A chain of the user's own plugins for a question such as "vintage vocal chain". The knowledge
/// base's recipe gives the steps and code picks each step's plugin, so no model is needed.
nonisolated struct AskChain: Equatable, Sendable {
    struct Step: Equatable, Sendable {
        var purpose: String
        /// Installed, unless nothing installed can do this step and a known plugin can.
        var plugin: Plugin
    }

    /// "Vocal chain"
    var title: String
    /// In signal order.
    var steps: [Step]

    /// Shown when a chain is asked for without saying what goes through it.
    static let unclear = "Say what the chain is for: a vocal, drums, bass, guitar, dialogue or the master."

    /// True for "vocal chain" and "a recipe for drums", not for "side chain" or "sidechain".
    static func isAsked(for reading: AskInterpretation) -> Bool {
        let tokens = reading.tokens
        return tokens.indices.contains { index in
            switch tokens[index] {
            case "chain", "chains": index == 0 || tokens[index - 1] != "side"
            case "recipe", "recipes": true
            default: false
            }
        }
    }

    /// nil when no recipe matches what the question is about, or no step has a plugin.
    static func build(for reading: AskInterpretation, catalog: PluginCatalog, knowledge: KnowledgeBase = .bundled,
                      suggestsNotInstalled: Bool = true) -> AskChain? {
        guard isAsked(for: reading),
              let recipe = knowledge.recipes.first(where: { $0.words.contains { AskFallback.mentions($0, in: reading.tokens) } })
        else { return nil }

        // Words naming hardware, a product or a vendor steer the picks; those naming the recipe don't.
        let named = PluginCatalog.nameableWords(reading).filter { word in
            !["chain", "chains", "recipe", "recipes"].contains(word)
                && !recipe.words.contains { AskFallback.mentions($0, in: [word]) }
        }
        var used: Set<Plugin.ID> = []
        let steps: [Step] = recipe.steps.compactMap { step in
            var wanted = AskInterpretation(category: step.category, prefer: step.prefer)
            // "Vintage" colors a chain; its corrective steps stay clean.
            if step.takesCharacter { wanted.character = reading.character }
            wanted.tokens = step.job.map(AskFallback.tokens) ?? []
            wanted.words = named
            let fitting = catalog.candidates(for: wanted, limit: .max).map(\.plugin).filter { !used.contains($0.id) }
            let own = fitting.first { plugin in named.contains { PluginCatalog.names(plugin, $0) } } ?? fitting.first
            let missing = own == nil && suggestsNotInstalled
                ? NotInstalled.suggestions(for: wanted, installed: catalog.plugins, knowledge: knowledge).first { !used.contains($0.id) }
                : nil
            guard let plugin = own ?? missing else { return nil }
            used.insert(plugin.id)
            return Step(purpose: step.purpose, plugin: plugin)
        }
        return steps.isEmpty ? nil : AskChain(title: recipe.title, steps: steps)
    }
}
