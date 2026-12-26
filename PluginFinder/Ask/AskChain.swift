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

    /// The recipe for what goes through the chain; one for recording only when the question says so.
    private static func recipe(for reading: AskInterpretation, knowledge: KnowledgeBase) -> KnowledgeBase.Recipe? {
        let isRecording = !recordingWords.isDisjoint(with: reading.tokens)
        let recipes = knowledge.recipes.filter { isRecording || !$0.isForRecording }
        // A master stays a master whatever is in it. Then the word itself before its stem: "voiceover"
        // is dialogue, although it starts with "voice".
        return recipes.first { leads($0, in: reading.tokens) }
            ?? recipes.first { $0.words.contains { holds($0, in: reading.tokens) } }
            ?? recipes.first { $0.words.contains { AskFallback.mentions($0, in: reading.tokens) } }
    }

    private static func leads(_ recipe: KnowledgeBase.Recipe, in tokens: [String]) -> Bool {
        recipe.leads.contains { holds($0, in: tokens) }
    }

    /// True when the question has exactly these words in a row.
    private static func holds(_ phrase: String, in tokens: [String]) -> Bool {
        " \(tokens.joined(separator: " ")) ".contains(" \(phrase) ")
    }

    private static let recordingWords: Set<String> = ["record", "recording", "recordings", "tracking"]

    /// Words around a source that say nothing about a plugin, though some names contain them.
    private static let fillers: Set<String> = [
        "best", "good", "great", "nice", "what", "which", "should", "use", "using", "help", "setup",
        "lead", "studio", "home", "live", "session", "bus", "buss",
    ]

    /// True for "vocal recording" or "warm vocal": a source, and no effect, problem or product. Matched
    /// as names, such words found only the plugins that happen to be called "Vocal" something.
    static func isImplied(by reading: AskInterpretation, catalog: PluginCatalog, knowledge: KnowledgeBase = .bundled) -> Bool {
        // "Drums" alone can ask for an instrument; "drum recording" doesn't.
        guard reading.category == nil || (reading.category == .drums && !recordingWords.isDisjoint(with: reading.tokens)),
              !isSidechain(reading) else { return false }
        // Whole words only: "VoiceAssist" is a product. "Mix" is where a plugin goes, not enough alone.
        // "Master my song" and "mix bus" are, but "make the master warm" asks for something warm.
        let sources = Set(knowledge.recipes.flatMap(\.words))
        guard reading.words.contains(where: sources.contains)
            || (reading.character.isEmpty && knowledge.recipes.contains { leads($0, in: reading.tokens) }) else { return false }
        let question = reading.tokens.joined().matchKey
        guard !catalog.plugins.contains(where: { $0.name.matchKey == question }) else { return false }

        // "Record a vocal with an 1176": the named gear is a step of the chain, not the whole answer.
        if reading.tokens.contains("with"), !recordingWords.isDisjoint(with: reading.tokens) { return true }

        var rest = reading
        rest.words = PluginCatalog.nameableWords(reading).filter { word in
            !sources.contains(word) && !recordingWords.contains(word) && !fillers.contains(word)
        }
        return !rest.words.contains { word in catalog.plugins.contains { PluginCatalog.names($0, word) } }
            && NotInstalled.suggestions(for: rest, installed: catalog.plugins, knowledge: knowledge).isEmpty
    }

    private static func isSidechain(_ reading: AskInterpretation) -> Bool {
        reading.tokens.contains { $0.hasPrefix("sidechain") || $0.hasPrefix("side-chain") } || AskFallback.mentions("side chain", in: reading.tokens)
    }

    /// nil when the question isn't about a chain, no recipe matches it, or no step has a plugin.
    static func build(for reading: AskInterpretation, catalog: PluginCatalog, knowledge: KnowledgeBase = .bundled,
                      suggestsNotInstalled: Bool = true) -> AskChain? {
        guard isAsked(for: reading) || isImplied(by: reading, catalog: catalog, knowledge: knowledge),
              let recipe = recipe(for: reading, knowledge: knowledge)
        else { return nil }
        let unwanted = Unwanted(in: reading)
        let reading = unwanted.rest

        // Words naming hardware, a product or a vendor steer the picks; those naming the recipe don't.
        let sources = Set(knowledge.recipes.flatMap(\.words))
        let named = PluginCatalog.nameableWords(reading).filter { word in
            !["chain", "chains", "recipe", "recipes"].contains(word) && !recordingWords.contains(word)
                && !fillers.contains(word) && !sources.contains(word) && !recipe.words.contains { AskFallback.mentions($0, in: [word]) }
        }
        var used: Set<Plugin.ID> = []
        let steps: [Step] = recipe.steps.compactMap { step in
            guard step.onlyFor.isEmpty || step.onlyFor.contains(where: reading.character.contains),
                  !step.notFor.contains(where: reading.character.contains),
                  !unwanted.categories.contains(step.category) else { return nil }
            var wanted = AskInterpretation(category: step.category, prefer: step.prefer)
            // "Vintage" colors a chain; its corrective steps stay clean.
            if step.takesCharacter { wanted.character = reading.character }
            wanted.tokens = step.job.map(AskFallback.tokens) ?? []
            wanted.words = named
            let free = catalog.plugins.filter { !used.contains($0.id) && !unwanted.includes($0) }
            func fitting(_ plugins: [Plugin]) -> [Plugin] {
                PluginCatalog(plugins: plugins).candidates(for: wanted, limit: .max).map(\.plugin)
            }
            // Left out before ranking: else "aggressive" could leave only an avoided plugin.
            let avoided = Set(step.avoid).subtracting(reading.character)
            let own = fitting(free).first { plugin in
                // "With an 1176" isn't a wish for the preamp of a channel strip that also has an 1176.
                var plugin = plugin
                plugin.emulates.removeAll { name in
                    knowledge.hardware.contains { $0.name == name && !$0.categories.isEmpty && !$0.categories.contains(step.category) }
                }
                return named.contains { PluginCatalog.names(plugin, $0) }
            } ?? fitting(free.filter { avoided.isDisjoint(with: $0.character) }).first
            let missing = own == nil && suggestsNotInstalled && !step.isOptional
                ? NotInstalled.suggestions(for: wanted, installed: catalog.plugins, knowledge: knowledge).first {
                    !used.contains($0.id) && !unwanted.includes($0) && avoided.isDisjoint(with: $0.character)
                }
                : nil
            guard let plugin = own ?? missing else { return nil }
            used.insert(plugin.id)
            return Step(purpose: step.purpose, plugin: plugin)
        }
        return steps.isEmpty ? nil : AskChain(title: recipe.title, steps: steps)
    }

    /// What the question rules out: "without a limiter", "no de-esser", "dry".
    private struct Unwanted {
        var categories: Set<PluginCategory> = []
        var character: Set<PluginCharacter> = []
        /// Words that may name a plugin or hardware: "without the Pultec".
        var words: [String] = []
        /// The question without them, so "without tape" doesn't ask for tape.
        var rest: AskInterpretation

        init(in reading: AskInterpretation) {
            var kept: [String] = []
            var dropped: [String] = []
            var isDropping = false
            for token in reading.tokens {
                if ["without", "no", "minus", "except"].contains(token) {
                    isDropping = true
                } else if isDropping, ["with", "but", "for", "on", "chain", "chains", "recipe"].contains(token) {
                    isDropping = false
                }
                if isDropping { dropped.append(token) } else { kept.append(token) }
            }
            rest = reading
            if !dropped.isEmpty {
                rest = AskFallback.interpret(kept.joined(separator: " "))
                let ruledOut = AskFallback.interpret(dropped.joined(separator: " "))
                character = Set(ruledOut.character)
                words = PluginCatalog.nameableWords(ruledOut).filter { $0 != "without" && $0 != "minus" && $0 != "except" }
                // Every effect listed, where a reading keeps only the first.
                categories = Set(PluginCategory.allCases.filter { category in
                    dropped.contains { token in category.searchTerms.contains { AskFallback.matches(token, $0) } }
                })
            }
            if kept.contains("dry") { categories.formUnion([.reverb, .delay]) }
        }

        func includes(_ plugin: Plugin) -> Bool {
            !character.isDisjoint(with: plugin.character) || words.contains { PluginCatalog.names(plugin, $0) }
        }
    }
}
