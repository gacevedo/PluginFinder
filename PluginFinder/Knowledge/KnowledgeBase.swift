import Foundation
import os

/// Hand-curated facts bundled with the app (KnowledgeBase.json): hardware that plugins
/// emulate, recognised by words in their names, and well-known plugins by vendor and name.
nonisolated struct KnowledgeBase: Decodable, Sendable {
    /// A piece of hardware, recognised in any vendor's plugin name: "1176", "LA-2A", "Pultec".
    struct Hardware: Decodable, Sendable {
        var name: String
        var match: [NamePhrase]
        var categories: [PluginCategory]
        var character: [PluginCharacter]
        /// False for brands and consoles ("SSL", "Marshall"), which describe but aren't one unit.
        var isUnit: Bool

        enum CodingKeys: String, CodingKey { case name, match, categories, character, isUnit = "unit" }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            match = try c.decode([String].self, forKey: .match).map(NamePhrase.init)
            categories = try c.decodeIfPresent([PluginCategory].self, forKey: .categories) ?? []
            character = try c.decodeIfPresent([PluginCharacter].self, forKey: .character) ?? []
            isUnit = try c.decodeIfPresent(Bool.self, forKey: .isUnit) ?? true
        }
    }

    /// A specific plugin. `names` match the plugin name, optionally followed by a version or
    /// variant ("Pro-Q" matches "Pro-Q 4"); without names, the entry covers the whole vendor
    /// and applies only when nothing more specific is known.
    struct Entry: Decodable, Sendable {
        var vendor: String?
        var names: [[String]]
        var categories: [PluginCategory]
        var character: [PluginCharacter]
        var emulates: [String]

        enum CodingKeys: String, CodingKey { case vendor, names, categories, character, emulates }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            vendor = try c.decodeIfPresent(String.self, forKey: .vendor)
            names = try (c.decodeIfPresent([String].self, forKey: .names) ?? []).map(NameWords.words)
            categories = try c.decodeIfPresent([PluginCategory].self, forKey: .categories) ?? []
            character = try c.decodeIfPresent([PluginCharacter].self, forKey: .character) ?? []
            emulates = try c.decodeIfPresent([String].self, forKey: .emulates) ?? []
        }

        func matchesVendor(_ vendor: String?) -> Bool {
            guard let wanted = self.vendor?.matchKey else { return true }
            guard let actual = vendor?.matchKey, !actual.isEmpty else { return false }
            return actual.contains(wanted) || wanted.contains(actual)
        }
    }

    var hardware: [Hardware]
    var plugins: [Entry]

    static let empty = KnowledgeBase(hardware: [], plugins: [])

    init(hardware: [Hardware], plugins: [Entry]) {
        self.hardware = hardware
        self.plugins = plugins
    }

    static func load(from url: URL) throws -> KnowledgeBase {
        try JSONDecoder().decode(KnowledgeBase.self, from: Data(contentsOf: url))
    }

    /// The knowledge base shipped in the app bundle; empty (with a logged error) if it's broken.
    static let bundled: KnowledgeBase = {
        let log = Logger(subsystem: "com.gabrielacevedo.pluginfinder", category: "knowledge")
        guard let url = Bundle.main.url(forResource: "KnowledgeBase", withExtension: "json") else {
            log.error("KnowledgeBase.json is missing from the app bundle")
            return .empty
        }
        do {
            return try load(from: url)
        } catch {
            log.error("Could not read KnowledgeBase.json: \(String(describing: error))")
            return .empty
        }
    }()

    // MARK: - Lookup

    /// Words that may follow a known name without changing which plugin it is.
    private static let variantWords: Set<String> = [
        "v", "mk", "mkii", "mkiii", "ii", "iii", "se", "legacy", "mono", "stereo", "m", "s", "mix", "master", "live",
    ]

    /// The entry for this exact plugin, if the knowledge base has one.
    func entry(name words: [String], vendor: String?) -> Entry? {
        plugins.first { entry in
            entry.matchesVendor(vendor) && entry.names.contains { known in
                words.count >= known.count
                    && Array(words.prefix(known.count)) == known
                    && words.dropFirst(known.count).allSatisfy { $0.allSatisfy(\.isNumber) || Self.variantWords.contains($0) }
            }
        }
    }

    /// The vendor-wide entry (one without names), if any.
    func vendorEntry(_ vendor: String?) -> Entry? {
        guard vendor != nil else { return nil }
        return plugins.first { $0.vendor != nil && $0.names.isEmpty && $0.matchesVendor(vendor) }
    }

    /// Hardware whose name appears in the plugin name, and the positions of the words that named it.
    func hardware(in words: [String]) -> (units: [Hardware], words: Set<Int>) {
        var units: [Hardware] = []
        var used = Set<Int>()
        for unit in hardware {
            let ranges = unit.match.compactMap { $0.range(in: words) }
            guard !ranges.isEmpty else { continue }
            units.append(unit)
            ranges.forEach { used.formUnion($0) }
        }
        return (units, used)
    }
}
