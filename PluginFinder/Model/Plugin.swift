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

    /// First location that exists on disk, preferring AU, then VST3, CLAP, AAX.
    var revealURL: URL? {
        locations.sorted { $0.format < $1.format }.lazy.compactMap(\.url).first
    }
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
