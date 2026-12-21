import Foundation

/// Versions of one product: "bx_digital V2", "bx_digital V2 Mono", "bx_digital V3 mix";
/// "Neve 1073" and "Neve 1073SE Legacy"; plugins of one vendor modeling the same hardware.
/// Ask shows one plugin per family, so five versions of one EQ don't push out other EQs.
nonisolated enum PluginFamily {
    /// Words that name a variant or edition rather than a different product.
    static let variantWords: Set<String> = [
        "legacy", "se", "mono", "stereo", "mix", "master", "mastering", "ms", "mst", "live", "classic",
    ]

    static func key(_ plugin: Plugin) -> String {
        let vendor = plugin.vendor?.matchKey ?? ""
        if let hardware = plugin.emulates.map(\.matchKey).sorted().first {
            return "\(vendor)|hw:\(hardware)"
        }
        return "\(vendor)|\(coreWords(plugin.name).joined(separator: " "))"
    }

    /// The name without variant words, version numbers ("V2", "3") or edition suffixes.
    static func coreWords(_ name: String) -> [String] {
        let words = NameWords.words(name)
        var core: [String] = []
        for (index, word) in words.enumerated() {
            let next = index + 1 < words.count ? words[index + 1] : nil
            if variantWords.contains(word) { continue }
            if word == "v", next?.allSatisfy(\.isNumber) == true { continue } // "V2"
            if word.count == 1, word.allSatisfy(\.isNumber) { continue } // "Pro-Q 3", the "2" of "V2"
            core.append(word)
        }
        return core
    }

    /// How much a name looks like a variant; the family's plain version has 0.
    static func variantCount(_ name: String) -> Int {
        NameWords.words(name).filter(variantWords.contains).count
    }

    /// Keeps one item per family: the highest scored, then the plainest name, then the shortest.
    /// Items keep their order otherwise.
    static func collapse<Item>(_ items: [Item], plugin: (Item) -> Plugin, score: (Item) -> Int) -> [Item] {
        var best: [String: Int] = [:]
        for (index, item) in items.enumerated() {
            let key = key(plugin(item))
            guard let current = best[key] else { best[key] = index; continue }
            let (a, b) = (plugin(item), plugin(items[current]))
            let better = (score(item), -variantCount(a.name), -a.name.count) > (score(items[current]), -variantCount(b.name), -b.name.count)
            if better { best[key] = index }
        }
        let kept = Set(best.values)
        return items.indices.filter(kept.contains).map { items[$0] }
    }
}
