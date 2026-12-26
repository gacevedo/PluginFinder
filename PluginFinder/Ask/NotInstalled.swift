import Foundation

/// Well-known plugins from the knowledge base that fit a question and aren't on this Mac. Code
/// picks them, never the model, so none can be invented. The panel shows them below the user's
/// own plugins, labelled "Not installed".
nonisolated enum NotInstalled {
    static let limit = 2

    /// Only clear fits: a plugin known for the job, one with all the character asked for or some
    /// the named problem calls for, or one the question names. Leaves out products the user has
    /// (under any vendor: UAD's Oxford Inflator is Sonnox's), hardware their plugins already
    /// model (unless the question names the product or vendor), and vendors that don't sell plugins separately.
    static func suggestions(for reading: AskInterpretation, installed: [Plugin], knowledge: KnowledgeBase = .bundled,
                            limit: Int = limit) -> [Plugin] {
        let wanted = Set(reading.character)
        let prefer = Set(reading.prefer)
        let nameable = PluginCatalog.nameableWords(reading)
        let modeled = Set(installed.flatMap(\.emulates))

        var fits: [Fit] = []
        for entry in knowledge.plugins where !entry.names.isEmpty && !knowledge.notSold.contains(entry.vendor ?? "") {
            let named = entry.titles.first { names($0, nameable, isWholeQuestion: reading.tokens.count == 1) }
            let plugin = plugin(entry, title: named ?? entry.titles[0], knowledge: knowledge)
            let vendorNamed = mentionsVendor(plugin.vendorName, reading.tokens)
            let hardwareNamed = plugin.emulates.contains { isHardware($0, nameable) }

            var score = 0
            if reading.category != nil {
                guard let fit = PluginCatalog.score(plugin, for: reading) else { continue }
                let hasCharacter = !wanted.isEmpty && wanted.isSubset(of: plugin.character)
                let suitsProblem = wanted.isEmpty && !prefer.isDisjoint(with: plugin.character)
                guard reading.asksFor(plugin) || hasCharacter || suitsProblem || vendorNamed || hardwareNamed else { continue }
                score = fit
            } else {
                guard named != nil || vendorNamed || hardwareNamed else { continue }
            }
            score += (named != nil ? 20 : 0) + (vendorNamed ? 20 : 0) + (hardwareNamed ? 10 : 0)
            if named == nil, !vendorNamed, !modeled.isDisjoint(with: plugin.emulates) { continue }
            fits.append(Fit(entry: entry, plugin: plugin, score: score, vendorNamed: vendorNamed))
        }
        guard !fits.isEmpty else { return [] }
        fits.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.entry.isPopular != $1.entry.isPopular { return $0.entry.isPopular }
            if $0.plugin.categories.count != $1.plugin.categories.count { return $0.plugin.categories.count < $1.plugin.categories.count }
            return $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending
        }

        let owned = installed.map { NameWords.words(NameWords.coreName($0.name)) }
        var result: [Plugin] = []
        for fit in fits where result.count < limit {
            // Two suggestions from one vendor only when the question asks for that vendor.
            if !fit.vendorNamed, result.contains(where: { $0.vendor == fit.plugin.vendor }) { continue }
            if owned.contains(where: fit.entry.covers) { continue }
            result.append(fit.plugin)
        }
        return result
    }

    /// Every known plugin that is sold and that the user doesn't have, popular ones first.
    static func all(besides installed: [Plugin], knowledge: KnowledgeBase = .bundled) -> [Plugin] {
        let owned = installed.map { NameWords.words(NameWords.coreName($0.name)) }
        let missing = knowledge.plugins.filter { entry in
            !entry.names.isEmpty && !knowledge.notSold.contains(entry.vendor ?? "") && !owned.contains(where: entry.covers)
        }
        return (missing.filter(\.isPopular) + missing.filter { !$0.isPopular }).map { plugin($0, title: $0.titles[0], knowledge: knowledge) }
    }

    private struct Fit {
        var entry: KnowledgeBase.Entry
        var plugin: Plugin
        var score: Int
        var vendorNamed: Bool
    }

    static func plugin(_ entry: KnowledgeBase.Entry, title: String, knowledge: KnowledgeBase) -> Plugin {
        let vendor = entry.vendor ?? knowledge.unnamedVendor
        var plugin = Plugin(id: "not-installed|\(vendor ?? "")|\(title)", name: title, vendor: vendor, version: nil,
                            formats: [], tags: [], kind: nil, locations: [])
        plugin.categories = entry.categories
        plugin.character = entry.character
        plugin.emulates = entry.emulates
        plugin.goodFor = entry.goodFor + knowledge.hardware.filter { entry.emulates.contains($0.name) }.flatMap(\.goodFor)
        return plugin
    }

    // Stricter than the matching for installed plugins: with hundreds of products, prefixes and
    // short words would find one in almost any sentence.

    /// The question holds the whole product name ("pro-q") or a long word of it ("crystalline").
    /// Names of three letters or fewer ("OTT", "One") must be the whole question.
    private static func names(_ title: String, _ words: [String], isWholeQuestion: Bool) -> Bool {
        let key = title.matchKey
        guard key.count > 3 || isWholeQuestion else { return false }
        let long = NameWords.words(title).filter { $0.count >= 7 }
        return words.contains { $0.matchKey == key || long.contains($0) }
    }

    private static func isHardware(_ hardware: String, _ words: [String]) -> Bool {
        let parts = NameWords.words(hardware)
        return words.contains { word in
            let key = word.matchKey
            return (word.count >= 4 && parts.contains(word))
                || (key.count >= 3 && key.contains(where: \.isNumber) && hardware.matchKey.contains(key))
        }
    }

    /// The vendor's full name. "Output" is also an everyday word, so it needs "by" or "from".
    private static func mentionsVendor(_ vendor: String, _ tokens: [String]) -> Bool {
        let words = AskFallback.tokens(vendor)
        guard !words.isEmpty, tokens.count >= words.count else { return false }
        return (0...(tokens.count - words.count)).contains { start in
            guard Array(tokens[start..<(start + words.count)]) == words else { return false }
            return words != ["output"] || (start > 0 && ["by", "from"].contains(tokens[start - 1]))
        }
    }
}
