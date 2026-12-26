import Foundation

/// Plugins that could stand in for another one: "alternatives to Pro-Q 4", or the panel's
/// Alternatives button. Code compares known facts (kind, modeled hardware, jobs, character), so no
/// model is asked and nothing is sent.
nonisolated struct PluginAlternatives: Equatable, Sendable {
    /// The plugin to replace. It needn't be installed, and can be a piece of hardware.
    var source: Plugin
    /// Installed ones, most alike first.
    var installed: [Plugin]
    var notInstalled: [Plugin] = []

    var title: String { "Alternatives to \(source.name)" }
    var plugins: [Plugin] { installed + notInstalled }

    static let limit = 8

    /// The question that asks for them, as the panel writes it.
    static func question(for plugin: Plugin) -> String {
        "alternatives to \(plugin.name)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Finding them

    /// `character` narrows them like in any question: "a vintage alternative to Pro-C 2".
    static func find(for source: Plugin, character: [PluginCharacter] = [], installed: [Plugin],
                     knowledge: KnowledgeBase = .bundled, suggestsNotInstalled: Bool = true) -> PluginAlternatives {
        let wanted = Set(character)
        let family = PluginFamily.key(source)
        func others(_ plugins: [Plugin]) -> [(plugin: Plugin, likeness: Likeness)] {
            plugins.compactMap { plugin in
                guard plugin.id != source.id, PluginFamily.key(plugin) != family else { return nil }
                return Likeness(of: plugin, to: source).map { (plugin, $0) }
            }
        }

        let alike = others(installed)
        // Same kind but nothing else in common: only when there is nothing better, or when the question
        // says how it should differ ("vintage", for a clean compressor).
        let related = alike.filter(\.likeness.isRelated)
        let own = AskFallback.requiringCharacter(wanted, in: related.isEmpty || !wanted.isEmpty ? alike : related, \.plugin.character)
        let sorted = PluginFamily.collapse(own, plugin: \.plugin, score: \.likeness.score).sorted(by: isBetter)
        let found = PluginFamily.spreadingSuites(sorted, plugin: \.plugin, score: \.likeness.score)
            .prefix(limit).map(\.plugin)

        var missing: [Plugin] = []
        if suggestsNotInstalled {
            let known = others(NotInstalled.all(besides: installed, knowledge: knowledge))
                .filter { $0.likeness.isClose && wanted.isSubset(of: $0.plugin.character) }
            for (plugin, _) in known.sorted(by: isBetter) where missing.count < NotInstalled.limit {
                if !missing.contains(where: { $0.vendor == plugin.vendor }) { missing.append(plugin) }
            }
        }
        return PluginAlternatives(source: source, installed: found, notInstalled: missing)
    }

    private static func isBetter(_ a: (plugin: Plugin, likeness: Likeness), _ b: (plugin: Plugin, likeness: Likeness)) -> Bool {
        if a.likeness.score != b.likeness.score { return a.likeness.score > b.likeness.score }
        if a.plugin.isFavorite != b.plugin.isFavorite { return a.plugin.isFavorite }
        if a.plugin.categories.count != b.plugin.categories.count { return a.plugin.categories.count < b.plugin.categories.count }
        return a.plugin.name.localizedStandardCompare(b.plugin.name) == .orderedAscending
    }

    /// How alike two plugins are; nil unless the other does the source's main job.
    struct Likeness: Equatable, Sendable {
        var hardware: Int
        var jobs: Int
        /// Shared traits out of all the traits either has, 0 to 1.
        var character: Double
        var isSameKind: Bool
        var isThirdParty: Bool

        init?(of plugin: Plugin, to source: Plugin) {
            guard let category = source.categories.first, plugin.categories.contains(category) else { return nil }
            hardware = Set(plugin.emulates).intersection(source.emulates).count
            jobs = Set(plugin.goodFor).intersection(source.goodFor).count
            let all = Set(plugin.character).union(source.character).count
            character = all == 0 ? 0 : Double(Set(plugin.character).intersection(source.character).count) / Double(all)
            isSameKind = plugin.categories.first == category
            isThirdParty = plugin.vendor != "Apple"
        }

        var isRelated: Bool { hardware > 0 || jobs > 0 || character > 0 }
        /// Enough to suggest one the user would have to buy.
        var isClose: Bool { isSameKind && (hardware > 0 || jobs > 0 || character >= 0.5) }

        /// The same hardware says most, then being known for the same jobs, then a like character.
        var score: Int {
            (hardware > 0 ? 10 : 0) + 3 * min(jobs, 2) + Int((6 * character).rounded()) + (isSameKind ? 4 : 0) + (isThirdParty ? 2 : 0)
        }
    }

    // MARK: - Reading the question

    /// "a vintage alternative to Pro-C 2" -> Pro-C 2, vintage. nil when the question doesn't ask for
    /// alternatives, or not to something we know: then it is answered like any other.
    static func read(_ question: String, installed: [Plugin], knowledge: KnowledgeBase = .bundled) -> (source: Plugin, character: [PluginCharacter])? {
        guard let (name, rest) = asked(question), let source = source(named: name, installed: installed, knowledge: knowledge) else { return nil }
        return (source, AskFallback.interpret(rest, problems: []).character)
    }

    /// The name asked about, and what comes before it.
    private static func asked(_ question: String) -> (name: String, rest: String)? {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?!.")))
        if let match = text.firstMatch(of: /(?i)\b(?:(?:alternatives?|replacements?|substitutes?)\s+(?:to|for|of)|similar\s+to|instead\s+of)\s+(.+)$/) {
            return (String(match.1), String(text[..<match.range.lowerBound]))
        }
        if let match = text.firstMatch(of: /(?i)\b(?:something|anything|plugins?)\s+like\s+(.+)$/) {
            return (String(match.1), String(text[..<match.range.lowerBound]))
        }
        if let match = text.wholeMatch(of: /(?i)(.+?)\s+alternatives?/) { return (String(match.1), "") }
        return nil
    }

    /// The plugin or hardware with this name, all of it: "Pro-Q to fix mud" is a question, not a name.
    /// Installed plugins first, then the knowledge base's, then hardware.
    private static func source(named text: String, installed: [Plugin], knowledge: KnowledgeBase) -> Plugin? {
        let name = text.replacing(/(?i)^(?:the|an?|my)\s+/, with: "")
        let key = name.matchKey
        guard key.count >= 2 else { return nil }

        func matches(_ title: String, _ vendor: String?) -> (isMatch: Bool, isExact: Bool) {
            let vendorKey = vendor?.matchKey ?? ""
            let full = [title.matchKey, NameWords.coreName(title).matchKey]
            if full.contains(where: { $0 == key || vendorKey + $0 == key }) { return (true, true) }
            // "Pro-Q" for Pro-Q 4, and Pro-Q 3 for the user who has only Pro-Q 4.
            let core = versionless(title), wanted = versionless(name)
            return (!core.isEmpty && (core == wanted || vendorKey + core == wanted), false)
        }

        let named = installed.compactMap { plugin in
            let match = matches(plugin.name, plugin.vendor)
            return match.isMatch ? (plugin: plugin, isExact: match.isExact) : nil
        }
        // The exact name, else the latest version.
        if let best = named.max(by: {
            if $0.isExact != $1.isExact { return $1.isExact }
            return $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending
        }) { return best.plugin }

        for entry in knowledge.plugins {
            if let title = entry.titles.first(where: { matches($0, entry.vendor).isMatch }) {
                return NotInstalled.plugin(entry, title: title, knowledge: knowledge)
            }
        }

        // Only a unit's name or part of it: "LA-2A" for the Teletronix LA-2A.
        let units = knowledge.hardware(in: NameWords.words(name)).units
        guard key.count >= 3, let unit = units.first(where: { $0.isUnit && $0.name.matchKey.contains(key) }) else { return nil }
        var plugin = Plugin(id: "hardware|\(unit.name)", name: unit.name, vendor: nil, version: nil, formats: [], tags: [], kind: nil, locations: [])
        plugin.categories = unit.categories
        plugin.character = unit.character
        plugin.emulates = [unit.name]
        plugin.goodFor = unit.goodFor
        return plugin
    }

    /// The name's key without a version at the end: "Pro-Q 4" and "Mini V4", but "CLA-2A" stays whole.
    private static func versionless(_ name: String) -> String {
        var words = NameWords.words(NameWords.coreName(name))
        if words.count > 1, let last = words.last, last.count == 1, last.allSatisfy(\.isNumber) {
            words.removeLast()
            if words.count > 1, words.last == "v" { words.removeLast() }
        }
        return words.joined()
    }
}
