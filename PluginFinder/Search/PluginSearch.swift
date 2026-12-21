import Foundation

/// Narrows results to one category and a set of character traits, all of which must apply.
nonisolated struct PluginFilter: Hashable, Sendable {
    var category: PluginCategory?
    var character: Set<PluginCharacter> = []

    var isEmpty: Bool { category == nil && character.isEmpty }

    func matches(_ plugin: Plugin) -> Bool {
        if let category, !plugin.categories.contains(category) { return false }
        return character.isSubset(of: plugin.character)
    }
}

/// Type-ahead search: every word must match somewhere (name, vendor, category, character,
/// emulated hardware, tag or format); name matches rank above everything else.
nonisolated enum PluginSearch {
    static func results(for query: String, in plugins: [Plugin], filter: PluginFilter = PluginFilter(), limit: Int = 200) -> [Plugin] {
        let plugins = filter.isEmpty ? plugins : plugins.filter(filter.matches)
        let tokens = query
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else { return Array(plugins.prefix(limit)) }

        var scored: [(plugin: Plugin, score: Int)] = []
        for plugin in plugins {
            var total = 0
            var matchedAll = true
            for token in tokens {
                let score = score(token, plugin)
                if score == 0 { matchedAll = false; break }
                total += score
            }
            if matchedAll { scored.append((plugin, total)) }
        }

        return scored
            .sorted {
                $0.score != $1.score
                    ? $0.score > $1.score
                    : $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.plugin)
    }

    /// Score for a single lowercased query word against one plugin; 0 means no match.
    static func score(_ token: String, _ plugin: Plugin) -> Int {
        let name = fold(plugin.name)
        let words = name.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let tokenKey = token.matchKey

        var best = 0
        if name.hasPrefix(token) { best = max(best, 100) }
        if words.contains(where: { $0.hasPrefix(token) }) { best = max(best, 60) }
        if !tokenKey.isEmpty, plugin.name.matchKey.contains(tokenKey) { best = max(best, 30) } // "proq" ~ "Pro-Q"

        if let vendor = plugin.vendor.map(fold) {
            if vendor.hasPrefix(token) { best = max(best, 20) }
            else if !tokenKey.isEmpty, vendor.matchKey.contains(tokenKey) { best = max(best, 10) }
        }
        if plugin.categories.contains(where: { $0.searchTerms.contains { $0.hasPrefix(token) } }) { best = max(best, 15) }
        if plugin.character.contains(where: { $0.searchTerms.contains { $0.hasPrefix(token) } }) { best = max(best, 12) }
        if plugin.emulates.contains(where: { hardware in
            NameWords.words(hardware).contains { $0.hasPrefix(token) }
                || (tokenKey.count >= 3 && hardware.matchKey.contains(tokenKey)) // "la-2a" ~ "LA-2A"
        }) { best = max(best, 12) }
        if (plugin.tags + plugin.userTags).contains(where: { fold($0).hasPrefix(token) }) { best = max(best, 8) }
        if plugin.formats.contains(where: { $0.rawValue.lowercased() == token }) { best = max(best, 5) }
        return best
    }

    private static func fold(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
