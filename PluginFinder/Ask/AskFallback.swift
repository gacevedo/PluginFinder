import Foundation

/// What a plain-language question asks for, read from its words alone:
/// "compress vocal with vintage color" -> compressor, vintage + colored.
nonisolated struct AskInterpretation: Hashable, Sendable {
    var category: PluginCategory?
    /// In the order the question mentions them.
    var character: [PluginCharacter] = []
    /// Words that might name emulated hardware ("1176", "la-2a", "pultec").
    var words: [String] = []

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
    /// Reads the category and character a question asks for.
    ///
    /// The category is the first effect named ("compress", "reverb"), else one implied by a
    /// problem word ("muddy" -> EQ) or a space ("room" -> reverb), else an instrument. Instruments
    /// come last because they are usually the material: "make drums sound like a small room".
    static func interpret(_ question: String) -> AskInterpretation {
        var result = AskInterpretation()
        var effect: PluginCategory?
        var implied: PluginCategory?
        var instrument: PluginCategory?
        for token in tokens(question) {
            if materialWords.contains(token) {
                // Not a category: "space for a guitar" asks for a reverb, not an amp.
            } else if let category = PluginCategory.allCases.first(where: { $0.searchTerms.contains { matches(token, $0) } }) {
                if category.isInstrument { instrument = instrument ?? category } else { effect = effect ?? category }
            } else if let category = problemWords.first(where: { $0.words.contains { matches(token, $0) } })?.category {
                implied = implied ?? category
            }
            for character in PluginCharacter.allCases
            where !result.character.contains(character) && character.searchTerms.contains(where: { matches(token, $0) }) {
                result.character.append(character)
            }
            if token.count >= 3, !stopWords.contains(token) { result.words.append(token) }
        }
        let space = result.character.contains { $0.group == .space } ? PluginCategory.reverb : nil
        result.category = effect ?? implied ?? space ?? instrument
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

    /// Words for a problem or goal rather than a kind of plugin.
    private static let problemWords: [(category: PluginCategory, words: [String])] = [
        (.eq, ["muddy", "mud", "boxy", "boomy", "honky", "nasal", "harsh", "dull", "resonance", "resonant"]),
        (.compressor, ["glue", "level", "leveling", "levelling", "squash"]),
        (.saturation, ["fatten", "fat", "thicken", "thick", "grit", "gritty", "dirt", "dirty", "crunch"]),
        (.limiter, ["louder", "loudness", "loud", "peaks"]),
        (.reverb, ["space", "ambience", "ambient", "depth"]),
        (.stereo, ["wide", "wider", "widen", "narrow", "mono"]),
        (.restoration, ["noise", "hiss", "hum", "clicks", "crackle"]),
        (.transient, ["attack", "snap", "sustain"]),
    ]

    /// Plugins in the question's category, those with more of its character (or emulating
    /// hardware it names) first. Empty when the question names neither a category nor a character.
    static func results(for question: String, in plugins: [Plugin], limit: Int = 50) -> [Plugin] {
        let reading = interpret(question)
        let hardwareKeys = reading.words.map(\.matchKey).filter { $0.count >= 3 }
        guard !reading.isEmpty || !hardwareKeys.isEmpty else { return [] }

        let wanted = Set(reading.character)
        var scored: [(plugin: Plugin, score: Int)] = []
        for plugin in plugins {
            if let category = reading.category, !plugin.categories.contains(category) { continue }
            var score = 2 * wanted.intersection(plugin.character).count
            if plugin.emulates.contains(where: { hardware in hardwareKeys.contains { hardware.matchKey.contains($0) } }) {
                score += 3
            }
            if reading.category != nil || score > 0 { scored.append((plugin, score)) }
        }
        let required = requiringCharacter(wanted, in: scored) { $0.plugin.character }
        return PluginFamily.collapse(required, plugin: \.plugin, score: \.score)
            .sorted {
                $0.score != $1.score
                    ? $0.score > $1.score
                    : $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.plugin)
    }

    static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacing(/\bs[ -]sounds?\b|\besses\b/, with: "sibilance")
            .split { !$0.isLetter && !$0.isNumber && $0 != "-" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            .filter { !$0.isEmpty }
    }

    /// A word matches a search term exactly, or as a stem of at least four letters either way:
    /// "compress" ~ "compressor", "verbs" ~ "verb", "warmth" ~ "warm".
    static func matches(_ token: String, _ term: String) -> Bool {
        if token == term { return true }
        guard token.count >= 4, term.count >= 4 else { return false }
        return term.hasPrefix(token) || token.hasPrefix(term)
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "some", "more", "less", "like", "make", "want",
        "need", "add", "get", "give", "plugin", "plugins", "sound", "sounds", "something", "from", "into",
        "on", "my", "a", "an", "to", "of",
    ]
}
