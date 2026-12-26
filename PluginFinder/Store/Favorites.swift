import Foundation

/// The plugins the user starred, by id, saved as JSON in Application Support next to their Library
/// edits. Kept when a plugin is removed, so reinstalling it brings the star back.
nonisolated struct FavoritesFile: Sendable {
    var url: URL

    static var standard: FavoritesFile {
        FavoritesFile(url: URL.applicationSupportDirectory.appending(path: "PluginFinder/Favorites.json"))
    }

    /// Empty when the file doesn't exist yet.
    func load() throws -> Set<Plugin.ID> {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode(Set<Plugin.ID>.self, from: Data(contentsOf: url))
    }

    func save(_ favorites: Set<Plugin.ID>) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        try encoder.encode(favorites.sorted()).write(to: url, options: .atomic)
    }
}
