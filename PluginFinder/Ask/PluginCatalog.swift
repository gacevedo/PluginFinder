import Foundation

/// A snapshot of the installed plugins for one question. The model's tools read only this,
/// never the store, and refer to plugins by short refs ("p12") that are cheap to generate.
nonisolated struct PluginCatalog: Sendable {
    let plugins: [Plugin]
    private let indexByRef: [String: Int]

    init(plugins: [Plugin]) {
        self.plugins = plugins
        indexByRef = Dictionary(uniqueKeysWithValues: plugins.indices.map { (Self.ref(for: $0), $0) })
    }

    static func ref(for index: Int) -> String { "p\(index + 1)" }

    func plugin(ref: String) -> Plugin? {
        let key = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return indexByRef[key].map { plugins[$0] }
    }

    // MARK: - searchPlugins

    /// Candidates for a category, ranked by how much of the wanted character they have.
    /// Words narrow the list when some plugin matches all of them, and are ignored otherwise,
    /// so a model that adds an unhelpful word still gets candidates.
    /// With no installed plugin in the category, searches every category by character and words.
    func search(category: PluginCategory?, character: [PluginCharacter], words: String, limit: Int) -> [(ref: String, plugin: Plugin)] {
        var category = category
        let hasWords = !words.trimmingCharacters(in: .whitespaces).isEmpty
        if let wanted = category, !character.isEmpty || hasWords, !plugins.contains(where: { $0.categories.contains(wanted) }) {
            category = nil
        }
        var candidates = plugins.indices.filter { index in
            category.map { plugins[index].categories.contains($0) } ?? true
        }
        if hasWords {
            let matching = Set(PluginSearch.results(for: words, in: candidates.map { plugins[$0] }, limit: .max).map(\.id))
            let narrowed = candidates.filter { matching.contains(plugins[$0].id) }
            if !narrowed.isEmpty { candidates = narrowed }
        }

        let wanted = Set(character)
        let scored = candidates.map { (index: $0, score: wanted.intersection(plugins[$0].character).count) }
        // Without a category or words, character is the only signal: keep plugins that have some.
        let kept = category == nil && !hasWords && !wanted.isEmpty ? scored.filter { $0.score > 0 } : scored
        return kept
            .sorted {
                $0.score != $1.score
                    ? $0.score > $1.score
                    : plugins[$0.index].name.localizedStandardCompare(plugins[$1.index].name) == .orderedAscending
            }
            .prefix(max(limit, 1))
            .map { (Self.ref(for: $0.index), plugins[$0.index]) }
    }

    // MARK: - Code-picked candidates

    /// Plugins for a question whose keywords name a category, picked without the model: the
    /// small model chooses categories badly ("Fix muddy vocal" -> amps) but ranks well.
    ///
    /// Keeps one plugin per family (PluginFamily). Within the category, requires the question's character (see AskFallback.requiringCharacter),
    /// then ranks by how much of it a plugin has, whether it is known for the job asked about
    /// (Plugin.goodFor), then by the character the named problem
    /// prefers (knowledge base), then by the question's words (a name,
    /// tag or modeled hardware they match), then plugins whose main category it is, then
    /// third-party over Apple's built-in Audio Units, then the user's favorites, then dedicated over
    /// multi-purpose plugins.
    /// Among equally good plugins, one suite's modules don't crowd out the rest.
    func candidates(for reading: AskInterpretation, limit: Int) -> [(ref: String, plugin: Plugin)] {
        guard reading.category != nil else { return [] }
        let wanted = Set(reading.character)
        let scored: [(index: Int, score: Int)] = plugins.indices.compactMap { index in
            Self.score(plugins[index], for: reading).map { (index, $0) }
        }
        let required = AskFallback.requiringCharacter(wanted, in: scored) { plugins[$0.index].character }
        let sorted = PluginFamily.collapse(required, plugin: { plugins[$0.index] }, score: \.score)
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                let (a, b) = (plugins[$0.index], plugins[$1.index])
                if a.isFavorite != b.isFavorite { return a.isFavorite }
                if a.categories.count != b.categories.count { return a.categories.count < b.categories.count }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        return PluginFamily.spreadingSuites(sorted, plugin: { plugins[$0.index] }, score: \.score)
            .prefix(max(limit, 1))
            .map { (Self.ref(for: $0.index), plugins[$0.index]) }
    }

    /// How well a plugin fits a question that names a category; nil outside that category.
    static func score(_ plugin: Plugin, for reading: AskInterpretation) -> Int? {
        guard let category = reading.category, plugin.categories.contains(category) else { return nil }
        var score = 4 * Set(reading.character).intersection(plugin.character).count
        // The problem's preferred character ("muddy" -> clean, linear phase): above name words.
        score += 2 * Set(reading.prefer).intersection(plugin.character).count
        // Known for exactly this ("resonances" -> soothe, "chorus" -> a CE-1, not a flanger).
        let jobs = reading.jobs(of: plugin)
        if jobs > 0 { score += 4 + jobs }
        for word in reading.words {
            if isShort(word), !names(plugin, word), PluginSearch.score(word, plugin) == PluginSearch.insideName { continue }
            let match = PluginSearch.score(word, plugin)
            // 12+ is a name, hardware, category or character match; below that, tags and formats.
            score += match >= 12 ? 3 : match > 0 ? 1 : 0
        }
        if plugin.categories.first == category { score += 2 }
        if plugin.vendor != "Apple" { score += 1 }
        return score
    }

    /// Plugins of any category with the character a question asks for ("something warm"):
    /// see AskFallback.requiringCharacter, but never plugins with none of it.
    func characterMatches(for reading: AskInterpretation, limit: Int) -> [(ref: String, plugin: Plugin)] {
        let wanted = Set(reading.character)
        let having = plugins.indices.filter { !wanted.isDisjoint(with: plugins[$0].character) }
        let required = AskFallback.requiringCharacter(wanted, in: having) { plugins[$0].character }
        return PluginFamily.collapse(required, plugin: { plugins[$0] }, score: { wanted.intersection(plugins[$0].character).count })
            .sorted {
                let (a, b) = (wanted.intersection(plugins[$0].character).count, wanted.intersection(plugins[$1].character).count)
                if a != b { return a > b }
                if plugins[$0].isFavorite != plugins[$1].isFavorite { return plugins[$0].isFavorite }
                return plugins[$0].name.localizedStandardCompare(plugins[$1].name) == .orderedAscending
            }
            .prefix(max(limit, 1))
            .map { (Self.ref(for: $0), plugins[$0]) }
    }

    /// Plugins a question names by hardware, name or vendor ("1176", "Pro-Q", "Soundtoys"), those
    /// matching more of its words first. Category and character words ("compressor", "warm") don't
    /// count: they are handled by `candidates(for:limit:)`.
    func namedMatches(for reading: AskInterpretation, limit: Int) -> [(ref: String, plugin: Plugin)] {
        let words = Self.nameableWords(reading)
        guard !words.isEmpty else { return [] }
        let scored: [(index: Int, score: Int, byName: Int)] = plugins.indices.compactMap { index in
            let score = words.filter { Self.names(plugins[index], $0) }.count
            return score > 0 ? (index, score, words.filter { Self.nameOrVendor(of: plugins[index], has: $0) }.count) : nil
        }
        return PluginFamily.mergingPlatforms(scored, plugin: { plugins[$0.index] }, score: { 100 * $0.score + $0.byName })
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                // "1176": plugins called 1176 before a channel strip that contains one.
                if $0.byName != $1.byName { return $0.byName > $1.byName }
                if plugins[$0.index].isFavorite != plugins[$1.index].isFavorite { return plugins[$0.index].isFavorite }
                let variants = (PluginFamily.variantCount(plugins[$0.index].name), PluginFamily.variantCount(plugins[$1.index].name))
                if variants.0 != variants.1 { return variants.0 < variants.1 } // Legacy versions last
                return plugins[$0.index].name.localizedStandardCompare(plugins[$1.index].name) == .orderedAscending
            }
            .prefix(max(limit, 1))
            .map { (Self.ref(for: $0.index), plugins[$0.index]) }
    }

    /// Everything by a maker, when the question is only its name or how that starts ("fabfilter",
    /// "native"); nil otherwise. Never cut short: a plugin left out here seems not to be installed.
    /// The best `AskEngine.resultCount` that match in another way ("brainworx" in a UAD name) stay too.
    func byMaker(_ question: String, reading: AskInterpretation) -> [Plugin]? {
        let key = question.matchKey
        guard key.count >= 3, reading.isEmpty else { return nil }
        func isByMaker(_ plugin: Plugin) -> Bool { plugin.vendor?.matchKey.hasPrefix(key) ?? false }
        let named = namedMatches(for: reading, limit: .max).map(\.plugin)
        guard named.contains(where: isByMaker) else { return nil }
        return named.enumerated().filter { $0.offset < AskEngine.resultCount || isByMaker($0.element) }.map(\.element)
    }

    /// The question's words that could name a product: not category or character words.
    static func nameableWords(_ reading: AskInterpretation) -> [String] {
        reading.words.filter { word in
            !PluginCategory.allCases.contains { $0.searchTerms.contains(word) }
                && !PluginCharacter.allCases.contains { $0.searchTerms.contains(word) }
        }
    }

    /// True when a question word names this plugin: a word of its name or vendor, or of the
    /// hardware it models ("1176", "la-2a" ~ "LA-2A").
    static func names(_ plugin: Plugin, _ word: String) -> Bool {
        if nameOrVendor(of: plugin, has: word) { return true }
        let key = word.matchKey
        return plugin.emulates.contains { hardware in
            NameWords.words(hardware).contains { fold($0).hasPrefix(word) } || (key.count >= 3 && hardware.matchKey.contains(key))
        }
    }

    /// Three letters or fewer are inside too many names to mean one: "rap" is in "AUGraphicEQ".
    static func isShort(_ word: String) -> Bool {
        word.count <= 3 && word.allSatisfy(\.isLetter)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func nameOrVendor(of plugin: Plugin, has word: String) -> Bool {
        let key = word.matchKey
        if NameWords.words(plugin.name).contains(where: { fold($0).hasPrefix(word) }) { return true }
        if key.count >= 3, !isShort(word), plugin.name.matchKey.contains(key) { return true }
        return plugin.vendor.map { fold($0).hasPrefix(word) } ?? false
    }

    /// True when the question names a category or character, or some word of it matches a
    /// plugin's name, vendor or modeled hardware: "testing" matches nothing, so isn't about plugins.
    func recognizes(_ reading: AskInterpretation) -> Bool {
        if reading.category != nil || !reading.character.isEmpty { return true }
        return reading.words.contains { word in
            plugins.contains { PluginSearch.score(word, $0) >= 12 }
        }
    }

    /// The searchPlugins tool's answer: one line per plugin.
    func searchReport(category: String, character: [String], words: String, limit: Int) -> String {
        let category = PluginCategory(modelValue: category)
        let character = character.compactMap(PluginCharacter.init(modelValue:))
        let found = search(category: category, character: character, words: words, limit: min(limit, 20))
        guard !found.isEmpty else {
            return "No installed plugins match. Try another category, fewer character traits or no words."
        }
        return found.map { Self.summaryLine(ref: $0.ref, plugin: $0.plugin) }.joined(separator: "\n")
    }

    static func summaryLine(ref: String, plugin: Plugin) -> String {
        var parts = ["\(ref): \(plugin.name)"]
        if let vendor = plugin.vendor { parts[0] += " by \(vendor)" }
        if !plugin.categories.isEmpty { parts.append(plugin.categories.map(\.displayName).joined(separator: ", ")) }
        if !plugin.character.isEmpty { parts.append("character: " + plugin.characterSummary.lowercased()) }
        if !plugin.emulates.isEmpty { parts.append("models " + plugin.emulates.joined(separator: ", ")) }
        if !plugin.goodFor.isEmpty { parts.append("good for: " + plugin.goodFor.joined(separator: ", ")) }
        // The user's own Library tags say what they use a plugin for, so they are worth the tokens.
        if !plugin.userTags.isEmpty { parts.append("tags: " + plugin.userTags.joined(separator: ", ")) }
        return parts.joined(separator: "; ")
    }
}

extension PluginCategory {
    /// Reads the model's spelling of a category: raw value, display name or search term.
    nonisolated init?(modelValue: String) {
        let key = modelValue.matchKey
        guard !key.isEmpty, key != "any" else { return nil }
        guard let match = Self.allCases.first(where: { $0.rawValue.matchKey == key })
            ?? Self.allCases.first(where: { $0.displayName.matchKey == key || $0.shortName.matchKey == key })
            ?? Self.allCases.first(where: { $0.searchTerms.contains { $0.matchKey == key } })
        else { return nil }
        self = match
    }
}

extension PluginCharacter {
    nonisolated init?(modelValue: String) {
        let key = modelValue.matchKey
        guard !key.isEmpty,
              let match = Self.allCases.first(where: { $0.rawValue.matchKey == key || $0.displayName.matchKey == key })
                ?? Self.allCases.first(where: { $0.searchTerms.contains { $0.matchKey == key } })
        else { return nil }
        self = match
    }
}
