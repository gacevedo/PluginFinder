import Foundation

/// Narrows results to one category, a set of character traits and favorites, all of which must apply.
nonisolated struct PluginFilter: Hashable, Sendable {
    var category: PluginCategory?
    var character: Set<PluginCharacter> = []
    var favoritesOnly = false

    var isEmpty: Bool { category == nil && character.isEmpty && !favoritesOnly }

    func matches(_ plugin: Plugin) -> Bool {
        if favoritesOnly, !plugin.isFavorite { return false }
        if let category, !plugin.categories.contains(category) { return false }
        return character.isSubset(of: plugin.character)
    }
}

/// Type-ahead search: every word must match somewhere (name, vendor, category, character,
/// emulated hardware, tag or format); name matches rank above everything else. Favorites come
/// first among equals, and at the top of the whole list.
nonisolated enum PluginSearch {
    static func results(for query: String, in plugins: [Plugin], filter: PluginFilter = PluginFilter(), limit: Int = 200) -> [Plugin] {
        let plugins = filter.isEmpty ? plugins : plugins.filter(filter.matches)
        let tokens = query
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else {
            return Array((plugins.filter(\.isFavorite) + plugins.filter { !$0.isFavorite }).prefix(limit))
        }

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
                if $0.score != $1.score { return $0.score > $1.score }
                if $0.plugin.isFavorite != $1.plugin.isFavorite { return $0.plugin.isFavorite }
                return $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.plugin)
    }

    /// Plugins the text names, for Ask while the user types: every word must be in the name or the
    /// vendor, and at least one in the name. "warm" is a character, so it only finds plugins called that.
    static func nameMatches(for query: String, in plugins: [Plugin], limit: Int = 5) -> [Plugin] {
        let tokens = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard query.matchKey.count >= 2 else { return [] } // one letter matches half the library
        let named = plugins.filter { plugin in
            var inName = false
            for token in tokens {
                if nameScore(token, plugin) > 0 { inName = true }
                else if vendorScore(token, plugin) == 0 { return false }
            }
            return inName
        }
        return results(for: query, in: named, limit: limit)
    }

    /// The score of a word found only inside a name, not at the start of one of its words.
    static let insideName = 30

    private static func nameScore(_ token: String, _ plugin: Plugin) -> Int {
        let name = fold(plugin.name)
        let words = name.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let tokenKey = token.matchKey
        if name.hasPrefix(token) { return 100 }
        if words.contains(where: { $0.hasPrefix(token) }) { return 60 }
        return !tokenKey.isEmpty && plugin.name.matchKey.contains(tokenKey) ? insideName : 0 // "proq" ~ "Pro-Q"
    }

    private static func vendorScore(_ token: String, _ plugin: Plugin) -> Int {
        guard let vendor = plugin.vendor.map(fold) else { return 0 }
        let tokenKey = token.matchKey
        if vendor.hasPrefix(token) { return 20 }
        return !tokenKey.isEmpty && vendor.matchKey.contains(tokenKey) ? 10 : 0
    }

    /// Score for a single lowercased query word against one plugin; 0 means no match.
    static func score(_ token: String, _ plugin: Plugin) -> Int {
        let tokenKey = token.matchKey
        var best = max(nameScore(token, plugin), vendorScore(token, plugin))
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
