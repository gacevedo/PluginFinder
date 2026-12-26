import Foundation

nonisolated enum PluginFormat: String, Codable, CaseIterable, Sendable, Comparable {
    case au = "AU"
    case vst3 = "VST3"
    case clap = "CLAP"
    case aax = "AAX"

    /// Display and merge priority: AU metadata is the most reliable, so it wins.
    var order: Int { Self.allCases.firstIndex(of: self)! }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.order < rhs.order }
}

nonisolated enum PluginKind: String, Codable, Sendable {
    case effect, instrument, midiEffect, other
}

nonisolated struct PluginLocation: Codable, Hashable, Sendable {
    var format: PluginFormat
    var path: String?
    /// What a DAW calls it: "FabFilter: Pro-Q 4" for an Audio Unit, the plugin's own name in
    /// the bundle for the rest. nil in caches written before this was kept, until the next scan.
    var hostName: String?
    /// An Audio Unit's type, subtype and manufacturer, "aumf,FQ4p,FabF": how a host finds it.
    /// nil for the other formats, and in caches written before this was kept.
    var audioUnit: String?

    var url: URL? { path.map { URL(fileURLWithPath: $0) } }
}

/// One plugin as the user thinks of it, merged across all formats it is installed in.
nonisolated struct Plugin: Identifiable, Codable, Hashable, Sendable {
    var id: String
    var name: String
    var vendor: String?
    var version: String?
    var formats: [PluginFormat]
    var tags: [String]
    var kind: PluginKind?
    var locations: [PluginLocation]
    /// Names of factory and saved presets, found by PresetScanner.
    var presetNames: [String] = []

    // Filled in by PluginClassifier from the knowledge base, heuristics and the user's edits;
    // empty straight out of a scan.
    var categories: [PluginCategory] = []
    var character: [PluginCharacter] = []
    /// Hardware this plugin models, e.g. "Teletronix LA-2A".
    var emulates: [String] = []
    /// Jobs it is known for, in a question's words: "resonance", "low end", "chorus".
    var goodFor: [String] = []
    /// Free-form tags the user added in the Library.
    var userTags: [String] = []
    /// Starred by the user: comes first among equals. Set by PluginStore.
    var isFavorite = false

    /// First location that exists on disk, preferring AU, then VST3, CLAP, AAX.
    var revealURL: URL? {
        locations.sorted { $0.format < $1.format }.lazy.compactMap(\.url).first
    }

    /// False for a suggestion from the knowledge base (NotInstalled): scanned plugins have a format.
    var isInstalled: Bool { !formats.isEmpty }

    var vendorName: String { vendor ?? "" }
    var categorySummary: String { categories.map(\.shortName).joined(separator: ", ") }
    /// The traits a result row has room for.
    var cardCharacter: [PluginCharacter] { Array(character.prefix(3)) }
    var characterSummary: String { character.map(\.displayName).joined(separator: ", ") }
}

/// A single plugin as found by one scanner, before merging across formats.
nonisolated struct DiscoveredPlugin: Hashable, Sendable {
    var name: String
    var vendor: String?
    /// True when the vendor comes from plugin metadata (AU manufacturer, VST3 moduleinfo),
    /// false when guessed (copyright string, bundle identifier).
    var vendorIsReliable: Bool
    var version: String?
    var format: PluginFormat
    var url: URL?
    var tags: [String] = []
    var kind: PluginKind?
    /// See PluginLocation.hostName.
    var hostName: String?
    /// See PluginLocation.audioUnit.
    var audioUnit: String?
}

extension String {
    nonisolated var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Lowercased, diacritic-free, alphanumerics only: "Pro-Q 3" -> "proq3".
    nonisolated var matchKey: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains)
            .map(String.init).joined()
    }
}
