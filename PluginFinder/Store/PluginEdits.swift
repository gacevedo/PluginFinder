import Foundation

/// The user's changes to one plugin, made in the Library. nil means "use what PluginFinder worked out".
nonisolated struct PluginEdits: Hashable, Sendable, Codable {
    var categories: [PluginCategory]?
    var character: [PluginCharacter]?
    var tags: [String] = []

    var isEmpty: Bool { categories == nil && character == nil && tags.isEmpty }

    init(categories: [PluginCategory]? = nil, character: [PluginCharacter]? = nil, tags: [String] = []) {
        self.categories = categories
        self.character = character
        self.tags = tags
    }

    enum CodingKeys: String, CodingKey { case categories, character, tags }

    // Decodes values by name and skips ones this version doesn't know, so a renamed or
    // removed category never makes the whole file unreadable.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        categories = try c.decodeIfPresent([String].self, forKey: .categories)?.compactMap(PluginCategory.init(rawValue:))
        character = try c.decodeIfPresent([String].self, forKey: .character)?.compactMap(PluginCharacter.init(rawValue:))
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

/// The user's edits, saved as JSON in Application Support. Unlike the scan cache this is
/// user data, so it lives in its own small, readable file that never gets rebuilt.
nonisolated struct PluginEditsFile: Sendable {
    var url: URL

    static var standard: PluginEditsFile {
        PluginEditsFile(url: URL.applicationSupportDirectory.appending(path: "PluginFinder/Edits.json"))
    }

    /// Edits by plugin id; empty when the file doesn't exist yet.
    func load() throws -> [String: PluginEdits] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([String: PluginEdits].self, from: Data(contentsOf: url))
    }

    func save(_ edits: [String: PluginEdits]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(edits.filter { !$0.value.isEmpty }).write(to: url, options: .atomic)
    }
}
