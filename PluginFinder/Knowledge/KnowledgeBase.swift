import Foundation
import os

/// Hand-curated facts bundled with the app (KnowledgeBase.json): hardware that plugins
/// emulate, recognised by words in their names, well-known plugins by vendor and name, and
/// problems a question can name ("muddy") with the plugins that address them.
nonisolated struct KnowledgeBase: Decodable, Sendable {
    /// A piece of hardware, recognised in any vendor's plugin name: "1176", "LA-2A", "Pultec".
    struct Hardware: Decodable, Sendable {
        var name: String
        var match: [NamePhrase]
        var categories: [PluginCategory]
        var character: [PluginCharacter]
        /// Jobs and effects it is known for ("chorus"), in the words of a question. Ask ranks by them.
        var goodFor: [String]
        /// False for brands and consoles ("SSL", "Marshall"), which describe but aren't one unit.
        var isUnit: Bool

        enum CodingKeys: String, CodingKey { case name, match, categories, character, goodFor, isUnit = "unit" }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            match = try c.decode([String].self, forKey: .match).map(NamePhrase.init)
            categories = try c.decodeIfPresent([PluginCategory].self, forKey: .categories) ?? []
            character = try c.decodeIfPresent([PluginCharacter].self, forKey: .character) ?? []
            goodFor = try c.decodeIfPresent([String].self, forKey: .goodFor) ?? []
            isUnit = try c.decodeIfPresent(Bool.self, forKey: .isUnit) ?? true
        }
    }

    /// A specific plugin. `names` match the plugin name, optionally followed by a version or
    /// variant ("Pro-Q" matches "Pro-Q 4") and with any version in the middle skipped
    /// ("Ozone Imager" matches "Ozone 12 Imager"); without names, the entry covers the whole vendor
    /// and applies only when nothing more specific is known.
    struct Entry: Decodable, Sendable {
        var vendor: String?
        var names: [[String]]
        /// The names as written, for showing a plugin that isn't installed.
        var titles: [String]
        var categories: [PluginCategory]
        var character: [PluginCharacter]
        var emulates: [String]
        /// See Hardware.goodFor; a plugin also gets the words of the hardware it emulates.
        var goodFor: [String]
        /// Widely used: breaks ties between suggestions that aren't installed.
        var isPopular: Bool

        enum CodingKeys: String, CodingKey { case vendor, names, categories, character, emulates, goodFor, isPopular = "popular" }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            vendor = try c.decodeIfPresent(String.self, forKey: .vendor)
            titles = try c.decodeIfPresent([String].self, forKey: .names) ?? []
            names = titles.map(NameWords.words)
            isPopular = try c.decodeIfPresent(Bool.self, forKey: .isPopular) ?? false
            categories = try c.decodeIfPresent([PluginCategory].self, forKey: .categories) ?? []
            character = try c.decodeIfPresent([PluginCharacter].self, forKey: .character) ?? []
            emulates = try c.decodeIfPresent([String].self, forKey: .emulates) ?? []
            goodFor = try c.decodeIfPresent([String].self, forKey: .goodFor) ?? []
        }

        /// True when a plugin's name words are one of these names, give or take a version or variant.
        func covers(_ words: [String]) -> Bool {
            names.contains { known in
                guard let rest = KnowledgeBase.remainder(of: words, after: known) else { return false }
                return rest.allSatisfy { $0.allSatisfy(\.isNumber) || KnowledgeBase.variantWords.contains($0) }
            }
        }

        /// `names` are the vendor name a plugin reports and the one it is an alias of.
        fileprivate func matchesVendor(_ names: [String]) -> Bool {
            guard let wanted = vendor?.matchKey else { return true }
            return names.contains { $0.contains(wanted) || wanted.contains($0) }
        }
    }

    /// A problem or goal in a question ("muddy", "glue"): the kind of plugin that addresses it, and
    /// the character an engineer would reach for. Muddiness is corrective work for a clean, precise
    /// EQ; air is a tone goal for a vintage one. Used by Ask to rank, never to exclude.
    struct Problem: Decodable, Sendable {
        var words: [String]
        var category: PluginCategory
        var prefer: [PluginCharacter]

        enum CodingKeys: String, CodingKey { case words, category, prefer }

        init(words: [String], category: PluginCategory, prefer: [PluginCharacter] = []) {
            self.words = words
            self.category = category
            self.prefer = prefer
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            words = try c.decode([String].self, forKey: .words)
            category = try c.decode(PluginCategory.self, forKey: .category)
            prefer = try c.decodeIfPresent([PluginCharacter].self, forKey: .prefer) ?? []
        }
    }

    /// A chain for one source ("vocal"): what each step does and the kind of plugin that does it.
    struct Recipe: Decodable, Sendable {
        struct Step: Decodable, Sendable {
            var category: PluginCategory
            var purpose: String
            var prefer: [PluginCharacter]
            /// The job word plugins are known for (`goodFor`), such as "glue".
            var job: String?
            /// Whether the character asked for ("vintage") applies; not for corrective steps.
            var takesCharacter: Bool
            /// Left out when nothing installed can do it, rather than suggesting a plugin to buy.
            var isOptional: Bool
            /// Only in a chain asked for with one of these: a mix gets a preamp when it should sound vintage.
            var onlyFor: [PluginCharacter]
            /// Not in a chain asked for with one of these: a transparent master needs no added warmth.
            var notFor: [PluginCharacter]
            /// Plugins with any of these are wrong for the step (an opto compressor on a master), unless the
            /// question names the plugin or asks for that character.
            var avoid: [PluginCharacter]

            enum CodingKeys: String, CodingKey {
                case category, purpose, prefer, job, takesCharacter, isOptional = "optional", onlyFor, notFor, avoid
            }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                category = try c.decode(PluginCategory.self, forKey: .category)
                purpose = try c.decode(String.self, forKey: .purpose)
                prefer = try c.decodeIfPresent([PluginCharacter].self, forKey: .prefer) ?? []
                job = try c.decodeIfPresent(String.self, forKey: .job)
                takesCharacter = try c.decodeIfPresent(Bool.self, forKey: .takesCharacter) ?? false
                isOptional = try c.decodeIfPresent(Bool.self, forKey: .isOptional) ?? false
                onlyFor = try c.decodeIfPresent([PluginCharacter].self, forKey: .onlyFor) ?? []
                notFor = try c.decodeIfPresent([PluginCharacter].self, forKey: .notFor) ?? []
                avoid = try c.decodeIfPresent([PluginCharacter].self, forKey: .avoid) ?? []
            }
        }

        var title: String
        /// Sources that ask for it; the first recipe that matches wins.
        var words: [String]
        /// Phrases that ask for it whatever source is also named: "mastering chain for a guitar track".
        var leads: [String]
        /// For recording the source, not mixing it: only when the question says so ("vocal recording").
        var isForRecording: Bool
        /// In signal order.
        var steps: [Step]

        enum CodingKeys: String, CodingKey { case title, words, leads, isForRecording = "recording", steps }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decode(String.self, forKey: .title)
            words = try c.decode([String].self, forKey: .words)
            leads = try c.decodeIfPresent([String].self, forKey: .leads) ?? []
            isForRecording = try c.decodeIfPresent(Bool.self, forKey: .isForRecording) ?? false
            steps = try c.decode([Step].self, forKey: .steps)
        }
    }

    var hardware: [Hardware]
    var plugins: [Entry]
    var problems: [Problem]
    /// Other names plugins report for a vendor: "Brainworx" and its partner brands are entered
    /// under "Plugin Alliance". Matched exactly, so "SPL" isn't "Splice".
    var vendorAliases: [String: [String]] = [:]
    /// Who sells the plugins entered without a vendor (they match any: UAD has bx_digital too).
    var unnamedVendor: String?
    /// Vendors never suggested when missing: their plugins come with a system, DAW or service.
    var notSold: [String] = []
    var recipes: [Recipe] = []

    static let empty = KnowledgeBase(hardware: [], plugins: [])

    init(hardware: [Hardware], plugins: [Entry], problems: [Problem] = []) {
        self.hardware = hardware
        self.plugins = plugins
        self.problems = problems
    }

    enum CodingKeys: String, CodingKey { case hardware, plugins, problems, vendorAliases, unnamedVendor, notSold, recipes }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hardware = try c.decode([Hardware].self, forKey: .hardware)
        plugins = try c.decode([Entry].self, forKey: .plugins)
        problems = try c.decodeIfPresent([Problem].self, forKey: .problems) ?? []
        vendorAliases = try c.decodeIfPresent([String: [String]].self, forKey: .vendorAliases) ?? [:]
        unnamedVendor = try c.decodeIfPresent(String.self, forKey: .unnamedVendor)
        notSold = try c.decodeIfPresent([String].self, forKey: .notSold) ?? []
        recipes = try c.decodeIfPresent([Recipe].self, forKey: .recipes) ?? []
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

    private func vendorNames(_ vendor: String?) -> [String] {
        guard let key = vendor?.matchKey, !key.isEmpty else { return [] }
        return [key] + vendorAliases.filter { $0.value.contains { $0.matchKey == key } }.map(\.key.matchKey)
    }

    /// The entry for this exact plugin, if the knowledge base has one.
    func entry(name words: [String], vendor: String?) -> Entry? {
        let vendors = vendorNames(vendor)
        return plugins.first { entry in
            // The name first: it's a cheap check, and cleaning up vendor names for every entry isn't.
            entry.covers(words) && entry.matchesVendor(vendors)
        }
    }

    /// The words left after `known`, skipping version numbers between its words;
    /// nil when `words` doesn't start with it.
    private static func remainder(of words: [String], after known: [String]) -> ArraySlice<String>? {
        var rest = words[...]
        for (index, word) in known.enumerated() {
            if index > 0 {
                while let next = rest.first, next != word, next.allSatisfy(\.isNumber) { rest = rest.dropFirst() }
            }
            guard rest.first == word else { return nil }
            rest = rest.dropFirst()
        }
        return rest
    }

    /// The vendor-wide entry (one without names), if any.
    func vendorEntry(_ vendor: String?) -> Entry? {
        guard vendor != nil else { return nil }
        let vendors = vendorNames(vendor)
        return plugins.first { $0.vendor != nil && $0.names.isEmpty && $0.matchesVendor(vendors) }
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
