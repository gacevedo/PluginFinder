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
        let vendor = vendorKey(plugin)
        if let hardware = plugin.emulates.map(\.matchKey).sorted().first {
            return "\(vendor)|hw:\(hardware)"
        }
        return "\(vendor)|\(coreWords(NameWords.coreName(plugin.name)).joined(separator: " "))"
    }

    /// "Universal Audio (UADx)" and "Universal Audio" are one vendor.
    private static func vendorKey(_ plugin: Plugin) -> String {
        (plugin.vendor ?? "").replacing(#/\s*\(.*\)/#, with: "").matchKey
    }

    // MARK: - UAD and UADx

    /// Universal Audio sells many plugins twice: for its DSP hardware ("UAD Studer A800") and
    /// native ("UADx Studer A800 Tape Recorder"). Words only one of the two names may carry.
    private static let platformWords: Set<String> = ["ua", "compressor", "reverb", "tape", "recorder", "master", "preamp", "and", "eq"]

    /// What the two versions share, and whether this is the native one; nil for other plugins.
    private static func platform(_ plugin: Plugin) -> (key: String, isNative: Bool)? {
        guard let prefix = plugin.name.split(separator: " ").first?.lowercased(), prefix == "uad" || prefix == "uadx" else { return nil }
        let words = NameWords.words(NameWords.coreName(plugin.name)).filter { !platformWords.contains($0) }
        return words.isEmpty ? nil : (words.joined(separator: " "), prefix == "uadx")
    }

    /// Keeps one of a plugin's UAD and UADx versions: the higher scored, else the favorite, else UADx,
    /// which runs without UA hardware. Two plugins of the same platform are never merged.
    static func mergingPlatforms<Item>(_ items: [Item], plugin: (Item) -> Plugin, score itemScore: (Item) -> Int) -> [Item] {
        func score(_ item: Item) -> Int { 2 * itemScore(item) + (plugin(item).isFavorite ? 1 : 0) }
        var best: [String: (native: Int?, dsp: Int?)] = [:]
        for item in items {
            guard let (key, isNative) = platform(plugin(item)) else { continue }
            var scores = best[key] ?? (nil, nil)
            if isNative { scores.native = max(scores.native ?? .min, score(item)) } else { scores.dsp = max(scores.dsp ?? .min, score(item)) }
            best[key] = scores
        }
        return items.filter { item in
            guard let (key, isNative) = platform(plugin(item)), let native = best[key]?.native, let dsp = best[key]?.dsp else { return true }
            return isNative == (native >= dsp)
        }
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

    /// The suite a module belongs to: "Ozone 12 Imager" and "Ozone 12 Clarity" -> Ozone.
    /// nil for plugins that aren't named like a module (product, version, module).
    static func suite(_ plugin: Plugin) -> String? {
        let parts = plugin.name.split(separator: " ")
        guard parts.count >= 3, parts[1].count <= 2, parts[1].allSatisfy(\.isNumber) else { return nil }
        return "\(plugin.vendor?.matchKey ?? "")|\(parts[0].lowercased())"
    }

    /// How many modules of a suite come before other plugins that fit equally well.
    static let modulesPerSuite = 2

    /// Among items with the same score, moves a suite's third and later modules behind the others.
    /// A module that fits better than the rest stays put: four RX denoisers can all answer "remove noise".
    static func spreadingSuites<Item>(_ sorted: [Item], plugin: (Item) -> Plugin, score: (Item) -> Int) -> [Item] {
        var counts: [String: Int] = [:]
        var result: [Item] = []
        var start = sorted.startIndex
        while start < sorted.endIndex {
            let end = sorted[start...].firstIndex { score($0) != score(sorted[start]) } ?? sorted.endIndex
            var later: [Item] = []
            for item in sorted[start..<end] {
                if let suite = suite(plugin(item)) {
                    counts[suite, default: 0] += 1
                    if counts[suite]! > modulesPerSuite { later.append(item); continue }
                }
                result.append(item)
            }
            result += later
            start = end
        }
        return result
    }

    /// Keeps one item per family: the highest scored, then a favorite, then the plainest name, then the shortest.
    /// Items keep their order otherwise.
    static func collapse<Item>(_ items: [Item], plugin: (Item) -> Plugin, score: (Item) -> Int) -> [Item] {
        let items = mergingPlatforms(items, plugin: plugin, score: score)
        var best: [String: Int] = [:]
        for (index, item) in items.enumerated() {
            let key = key(plugin(item))
            guard let current = best[key] else { best[key] = index; continue }
            let (a, b) = (plugin(item), plugin(items[current]))
            let better = (score(item), a.isFavorite ? 1 : 0, -variantCount(a.name), -a.name.count)
                > (score(items[current]), b.isFavorite ? 1 : 0, -variantCount(b.name), -b.name.count)
            if better { best[key] = index }
        }
        let kept = Set(best.values)
        return items.indices.filter(kept.contains).map { items[$0] }
    }
}
