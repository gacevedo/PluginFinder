import Foundation

/// Copies the wrapper plugin that ships inside the app to the user's plug-in folders, and removes it.
nonisolated struct WrapperInstaller: Sendable {
    enum Status: Equatable, Sendable {
        /// This build of the app doesn't contain the plugin.
        case unavailable
        case notInstalled
        case installed
        /// Installed, but not the copy that ships with this version of the app.
        case outdated
    }

    /// The bundles, and where hosts look for them inside the plug-in folder.
    private static let bundles = [(name: "PluginFinder.vst3", folder: "VST3"), (name: "PluginFinder.component", folder: "Components")]
    static let bundleIdentifier = "com.gabrielacevedo.pluginfinder.wrapper"

    /// Where the plugin ships: the app's Contents/PlugIns.
    var source: URL?
    /// ~/Library/Audio/Plug-Ins.
    var plugIns: URL

    static let standard = WrapperInstaller(
        source: Bundle.main.builtInPlugInsURL,
        plugIns: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Audio/Plug-Ins")
    )

    private struct Item {
        var shipped: URL
        var installed: URL

        var isInstalled: Bool { WrapperInstaller.info(installed)?.identifier == WrapperInstaller.bundleIdentifier }

        /// A newer copy, from a newer app, is left alone.
        var isOutdated: Bool {
            guard isInstalled else { return false }
            let versions = (WrapperInstaller.info(installed)?.version ?? "", WrapperInstaller.info(shipped)?.version ?? "")
            switch versions.0.compare(versions.1, options: .numeric) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return !FileManager.default.contentsEqual(atPath: installed.path, andPath: shipped.path)
            }
        }
    }

    /// nil when the app doesn't contain all of them.
    private var items: [Item]? {
        guard let source else { return nil }
        let items = Self.bundles.map {
            Item(shipped: source.appending(path: $0.name), installed: plugIns.appending(path: "\($0.folder)/\($0.name)"))
        }
        return items.allSatisfy { FileManager.default.fileExists(atPath: $0.shipped.path) } ? items : nil
    }

    @concurrent func status() async -> Status {
        guard let items else { return .unavailable }
        if items.contains(where: \.isOutdated) { return .outdated }
        return items.contains(where: \.isInstalled) ? .installed : .notInstalled
    }

    /// Installs both formats, or updates the ones that are there: someone may have deleted one on purpose.
    @concurrent func install() async throws {
        guard let items else { throw CocoaError(.fileNoSuchFile) }
        let present = items.filter(\.isInstalled)
        for item in present.isEmpty ? items : present.filter(\.isOutdated) { try Self.copy(item) }
    }

    @concurrent func remove() async throws {
        for item in items ?? [] where item.isInstalled { try FileManager.default.removeItem(at: item.installed) }
    }

    /// Prepares a hidden copy next to its destination, so a host never finds half a plugin.
    private static func copy(_ item: Item) throws {
        let files = FileManager.default
        let folder = item.installed.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: ".\(UUID().uuidString)-\(item.installed.lastPathComponent)")
        defer { try? files.removeItem(at: copy) } // gone already unless something failed
        try files.copyItem(at: item.shipped, to: copy)
        try clearQuarantine(copy)
        if item.isInstalled {
            _ = try files.replaceItemAt(item.installed, withItemAt: copy, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: copy, to: item.installed) // fails if something else has that name
        }
    }

    /// A downloaded app's files carry this mark, and hosts can't load a plugin that has it and isn't notarized.
    private static func clearQuarantine(_ bundle: URL) throws {
        let contents = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for url in [bundle] + contents
        where removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW) != 0 && errno != ENOATTR {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Read from disk each time: `Bundle` would keep the details of a copy that was replaced.
    private static func info(_ bundle: URL) -> (identifier: String?, version: String?)? {
        guard let data = try? Data(contentsOf: bundle.appending(path: "Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return (plist["CFBundleIdentifier"] as? String, plist["CFBundleShortVersionString"] as? String)
    }
}
