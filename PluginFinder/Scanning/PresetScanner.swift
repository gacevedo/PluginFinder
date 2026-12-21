import Foundation

/// Finds the names of a plugin's presets without loading it. Names like "Vintage Vocal" or
/// "Big Hall" hint at what a plugin is for when nothing else says. Looks in:
/// - the plugin's own bundles (factory presets in Contents/Resources);
/// - the standard preset folders, Library/Audio/Presets/<Vendor>/<Plugin>/, where AU and VST3
///   hosts save presets;
/// - vendor folders in Library/Application Support, where many vendors keep factory presets in
///   their own layout (<Vendor>/Presets/<Plugin>/, <Vendor>/<Plugin>/NKS/Presets/…): any folder
///   named after the plugin, a few levels down.
/// It never looks in Documents, Desktop or Downloads: reading those makes macOS ask the user.
nonisolated struct PresetScanner: Sendable {
    var presetRoots: [URL] = PresetScanner.defaultRoots()
    var vendorRoots: [URL] = PresetScanner.defaultVendorRoots()

    /// How deep below a vendor folder to look for a folder named after a plugin.
    static let vendorFolderDepth = 3

    /// Most names kept per plugin; enough to see a pattern, small enough to cache.
    static let limit = 300

    static let extensions: Set<String> = [
        "aupreset", "vstpreset", "fxp", "fxb", "ffp", "nksf", "nksfx", "h2p", "preset",
    ]

    static func defaultRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [URL(fileURLWithPath: "/"), home].map { $0.appending(path: "Library/Audio/Presets") }
    }

    static func defaultVendorRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [URL(fileURLWithPath: "/"), home].map { $0.appending(path: "Library/Application Support") }
    }

    /// A preset folder in a standard location: <root>/<vendor>/<plugin>/.
    struct Folder: Sendable {
        var vendor: String
        var plugin: String
        var url: URL
    }

    /// Returns the plugins with `presetNames` filled in.
    func attach(to plugins: [Plugin]) -> [Plugin] {
        // Index folders by name once, rather than comparing every plugin with every folder.
        var byName: [String: [Folder]] = [:]
        for folder in folders(vendors: plugins.compactMap(\.vendor)) {
            for key in Set([folder.plugin.matchKey, PluginMerger.stripVendorPrefix(folder.plugin, vendor: folder.vendor).matchKey])
            where !key.isEmpty {
                byName[key, default: []].append(folder)
            }
        }
        // Several plugins can share one bundle (a vendor's shell), so read each folder once.
        var cache: [URL: [String]] = [:]
        func cachedNames(in folder: URL) -> [String] {
            if let cached = cache[folder] { return cached }
            let names = Self.presetNames(in: folder)
            cache[folder] = names
            return names
        }

        return plugins.map { plugin in
            var plugin = plugin
            let bundles = plugin.locations.compactMap(\.url)
            let standard = (byName[plugin.name.matchKey] ?? []).filter { Self.folder($0, belongsTo: plugin) }.map(\.url)
            var seen = Set<String>()
            var names: [String] = []
            for folder in bundles.map({ $0.appending(path: "Contents/Resources") }) + standard {
                for name in cachedNames(in: folder) where names.count < Self.limit {
                    if seen.insert(name.lowercased()).inserted { names.append(name) }
                }
            }
            plugin.presetNames = names
            return plugin
        }
    }

    /// Candidate preset folders. Only vendor folders matching one of `vendors` are searched
    /// in Application Support, which also holds every other app's data.
    func folders(vendors: [String]) -> [Folder] {
        let standard = presetRoots.flatMap { root in
            Self.subfolders(of: root).flatMap { vendor in
                Self.subfolders(of: vendor).map {
                    Folder(vendor: vendor.lastPathComponent, plugin: $0.lastPathComponent, url: $0)
                }
            }
        }
        let vendorKeys = Set(vendors.map(\.matchKey).filter { $0.count >= 3 })
        let vendorSpecific = vendorRoots.flatMap { root in
            Self.subfolders(of: root)
                .filter { folder in
                    let key = folder.lastPathComponent.matchKey
                    return key.count >= 3 && vendorKeys.contains { PluginMerger.compatible($0, key) }
                }
                .flatMap { vendor in
                    Self.folders(under: vendor, depth: Self.vendorFolderDepth).map {
                        Folder(vendor: vendor.lastPathComponent, plugin: $0.lastPathComponent, url: $0)
                    }
                }
        }
        return standard + vendorSpecific
    }

    /// True when a preset folder is named after the plugin ("FabFilter Pro-Q 4" or "Pro-Q 4")
    /// and its vendor folder doesn't name a different vendor.
    static func folder(_ folder: Folder, belongsTo plugin: Plugin) -> Bool {
        let name = plugin.name.matchKey
        let folderName = PluginMerger.stripVendorPrefix(folder.plugin, vendor: folder.vendor).matchKey
        guard !name.isEmpty, folderName == name || folder.plugin.matchKey == name else { return false }
        guard let vendor = plugin.vendor?.matchKey.nilIfBlank, let folderVendor = folder.vendor.matchKey.nilIfBlank
        else { return true }
        return PluginMerger.compatible(vendor, folderVendor)
    }

    /// Cleaned names of preset files anywhere under `folder`.
    static func presetNames(in folder: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var names: [String] = []
        for case let url as URL in enumerator where extensions.contains(url.pathExtension.lowercased()) {
            if let name = cleanName(url.deletingPathExtension().lastPathComponent) { names.append(name) }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// "19 Lead Vocal" -> "Lead Vocal"; drops placeholders such as "Default Setting".
    /// Only short or zero-padded numbers count as numbering, so "1176 Smash" keeps its 1176.
    static func cleanName(_ name: String) -> String? {
        let cleaned = name
            .replacingOccurrences(of: #"^\s*(\d{1,2}|0\d+)\s*[-_.:)]?\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let placeholders: Set<String> = ["default", "defaultsetting", "defaultsettings", "init", "initialize", "factorydefault"]
        guard !cleaned.isEmpty, !placeholders.contains(cleaned.matchKey) else { return nil }
        return cleaned
    }

    /// Every folder up to `depth` levels below `url`, not looking inside bundles.
    private static func folders(under url: URL, depth: Int) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var result: [URL] = []
        for case let child as URL in enumerator {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            result.append(child)
            if enumerator.level >= depth { enumerator.skipDescendants() }
        }
        return result
    }

    private static func subfolders(of url: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }
}
