import Foundation

/// What a plain-language question asks for, read from its words alone:
/// "compress vocal with vintage color" -> compressor, vintage + colored.
nonisolated struct AskInterpretation: Hashable, Sendable {
    var category: PluginCategory?
    /// In the order the question mentions them.
    var character: [PluginCharacter] = []
    /// Words that might name emulated hardware ("1176", "la-2a", "pultec").
    var words: [String] = []
    /// Character the named problem calls for ("muddy" -> clean, precise EQs): ranks, never excludes.
    /// Empty unless the problem's category is the question's category.
    var prefer: [PluginCharacter] = []
    /// The problem as the knowledge base words it ("muddy", "low end"), when it set `prefer`.
    var problem: String?
    /// Every word of the question, for matching the phrases in `Plugin.goodFor`.
    var tokens: [String] = []

    /// True when the question asks for a job this plugin is known for ("tame resonances" -> soothe).
    func asksFor(_ plugin: Plugin) -> Bool {
        jobs(of: plugin) > 0
    }

    /// How many of the jobs this plugin is known for the question mentions.
    func jobs(of plugin: Plugin) -> Int {
        plugin.goodFor.count { AskFallback.mentions($0, in: tokens) }
    }

    var isEmpty: Bool { category == nil && character.isEmpty }

    /// "Compressor · Vintage, Colored"
    var summary: String {
        [category?.displayName, character.map(\.displayName).joined(separator: ", ").nilIfBlank]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

/// Keyword reading of a question. Used when Apple Intelligence is unavailable, and as a hint
/// in the prompt so the model starts from the right category.
nonisolated enum AskFallback {
    /// Shown above keyword matches, with why no model answered.
    static func note(reason: String, reading: AskInterpretation) -> String {
        reading.isEmpty
            ? "\(reason) Showing keyword matches."
            : "\(reason) Showing keyword matches: \(reading.summary)."
    }

    /// Reads the category and character a question asks for.
    ///
    /// The category is the first effect named ("compress", "reverb"), else one implied by a
    /// problem word ("muddy" -> EQ) or a space ("room" -> reverb), else an instrument. Instruments
    /// come last because they are usually the material: "make drums sound like a small room".
    /// Problems come from the knowledge base.
    static func interpret(_ question: String, problems: [KnowledgeBase.Problem] = KnowledgeBase.bundled.problems) -> AskInterpretation {
        var result = AskInterpretation()
        var effect: PluginCategory?
        var problem: (word: String, entry: KnowledgeBase.Problem)?
        var instrument: PluginCategory?
        let tokens = tokens(question)
        result.tokens = tokens
        for (index, token) in tokens.enumerated() {
            if materialWords.contains(token) {
                // Not a category: "space for a guitar" asks for a reverb, not an amp.
            } else if let category = PluginCategory.allCases.first(where: { $0.searchTerms.contains { matches(token, $0) } }) {
                if category.isInstrument { instrument = instrument ?? category } else { effect = effect ?? category }
            } else if problem == nil, !isCharacter(token),
                      let named = problems.lazy.compactMap({ entry in
                          entry.words.first { begins($0, at: index, of: tokens) }.map { (word: $0, entry: entry) }
                      }).first {
                problem = named
            }
            for character in PluginCharacter.allCases
            where !result.character.contains(character) && character.searchTerms.contains(where: { matches(token, $0) }) {
                result.character.append(character)
            }
            if token.count >= 3, !stopWords.contains(token) { result.words.append(token) }
        }
        // "Clean up a vocal recording" is repair work, not a clean character, unless a problem says otherwise.
        if effect == nil, problem == nil, mentions("clean up", in: tokens) || tokens.contains("cleanup") {
            effect = .restoration
            result.character.removeAll { $0 == .clean }
            result.tokens.append("noise") // the job such plugins are known for
        }
        let space = result.character.contains { $0.group == .space } ? PluginCategory.reverb : nil
        result.category = effect ?? problem?.entry.category ?? space ?? instrument
        // "compress a muddy vocal": the muddiness asks for EQ traits, not compressor ones.
        if let problem, problem.entry.category == result.category {
            result.prefer = problem.entry.prefer
            result.problem = problem.word
        }
        return result
    }

    /// Sources that are also category search terms; in a question they are the material.
    private static let materialWords: Set<String> = ["guitar", "guitars"]

    /// Keeps the items with every wanted trait; if none has them all, those with any; if none
    /// has any, all of them. Asking for "vintage" shows only vintage plugins when there are some.
    static func requiringCharacter<Item>(_ wanted: Set<PluginCharacter>, in items: [Item], _ character: (Item) -> [PluginCharacter]) -> [Item] {
        guard !wanted.isEmpty else { return items }
        let all = items.filter { wanted.isSubset(of: character($0)) }
        if !all.isEmpty { return all }
        let some = items.filter { !wanted.isDisjoint(with: character($0)) }
        return some.isEmpty ? items : some
    }

    /// Plugins in the question's category, those with more of its character (or emulating
    /// hardware it names) first. Empty when the question names neither a category nor a character.
    static func results(for question: String, in plugins: [Plugin], limit: Int = 50) -> [Plugin] {
        let reading = interpret(question)
        let hardwareKeys = reading.words.map(\.matchKey).filter { $0.count >= 3 }
        guard !reading.isEmpty || !hardwareKeys.isEmpty else { return [] }

        let wanted = Set(reading.character)
        let preferred = Set(reading.prefer)
        var scored: [(plugin: Plugin, score: Int)] = []
        for plugin in plugins {
            if let category = reading.category, !plugin.categories.contains(category) { continue }
            var score = 2 * wanted.intersection(plugin.character).count + preferred.intersection(plugin.character).count
            if plugin.emulates.contains(where: { hardware in hardwareKeys.contains { hardware.matchKey.contains($0) } }) {
                score += 3
            }
            if reading.asksFor(plugin) { score += 3 }
            if reading.category != nil || score > 0 { scored.append((plugin, score)) }
        }
        let required = requiringCharacter(wanted, in: scored) { $0.plugin.character }
        return PluginFamily.collapse(required, plugin: \.plugin, score: \.score)
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                if $0.plugin.isFavorite != $1.plugin.isFavorite { return $0.plugin.isFavorite }
                return $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.plugin)
    }

    static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacing(/\bs[ -]sounds?\b|\besses\b/, with: "sibilance")
            .replacing(/(^|\s)ess\b/, with: " sibilance") // not "de-ess"
            .replacing(/\b(?:mic(?:rophone)?[ -])?pre[ -]?amp(?:s|lifiers?)?\b|\bmic[ -]pres?\b/, with: "preamp") // "mic pre"
            .split { !$0.isLetter && !$0.isNumber && $0 != "-" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            .filter { !$0.isEmpty }
    }

    /// "punchy" asks for a character, although it shares a stem with the problem word "punch".
    private static func isCharacter(_ token: String) -> Bool {
        PluginCharacter.allCases.contains { $0.searchTerms.contains(token) }
    }

    /// True when the words of `phrase` ("low end") start at this position of the question.
    private static func begins(_ phrase: String, at index: Int, of tokens: [String]) -> Bool {
        let words = phrase.split(separator: " ").map(String.init)
        guard !words.isEmpty, index + words.count <= tokens.count else { return false }
        return zip(tokens[index...], words).allSatisfy { matches($0, $1) }
    }

    static func mentions(_ phrase: String, in tokens: [String]) -> Bool {
        tokens.indices.contains { begins(phrase, at: $0, of: tokens) }
    }

    /// A word matches a search term exactly, or as a stem of at least four letters either way:
    /// "compress" ~ "compressor", "verbs" ~ "verb", "warmth" ~ "warm".
    static func matches(_ token: String, _ term: String) -> Bool {
        if token == term { return true }
        guard token.count >= 4, term.count >= 4 else { return false }
        return term.hasPrefix(token) || token.hasPrefix(term)
    }

    static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "some", "more", "less", "like", "make", "want",
        "need", "add", "get", "give", "plugin", "plugins", "sound", "sounds", "something", "from", "into",
        "on", "my", "a", "an", "to", "of",
        // What the plugin goes on, though many names contain them ("elysia alpha mix").
        "mix", "master", "track", "song",
    ]
}
