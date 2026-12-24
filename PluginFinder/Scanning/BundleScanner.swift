import Foundation

/// Finds VST3, CLAP and AAX bundles on disk and reads their metadata without loading any code.
nonisolated struct BundleScanner: Sendable {
    struct Root: Hashable, Sendable {
        var url: URL
        var format: PluginFormat
    }

    var roots: [Root]

    static func defaultRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Root] {
        let system = URL(fileURLWithPath: "/")
        return [system, home].flatMap { base in
            [
                Root(url: base.appending(path: "Library/Audio/Plug-Ins/VST3"), format: .vst3),
                Root(url: base.appending(path: "Library/Audio/Plug-Ins/CLAP"), format: .clap),
                Root(url: base.appending(path: "Library/Application Support/Avid/Audio/Plug-Ins"), format: .aax),
            ]
        }
    }

    static func bundleExtension(for format: PluginFormat) -> String? {
        switch format {
        case .vst3: "vst3"
        case .clap: "clap"
        case .aax: "aaxplugin"
        case .au: nil
        }
    }

    func scan() -> [DiscoveredPlugin] {
        roots.flatMap { root in
            Self.bundles(in: root).flatMap { Self.plugins(inBundle: $0, format: root.format) }
        }
    }

    /// Bundle URLs under a root, searching subfolders (vendors often nest) but not inside bundles.
    static func bundles(in root: Root) -> [URL] {
        guard let ext = bundleExtension(for: root.format),
              let enumerator = FileManager.default.enumerator(
                  at: root.url,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles, .skipsPackageDescendants]
              )
        else { return [] }

        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == ext {
            enumerator.skipDescendants()
            if !isShell(url) { result.append(url) }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// Container bundles (e.g. Waves' WaveShell) that load many plugins; the
    /// plugins inside are listed through their AU registrations instead.
    static func isShell(_ url: URL) -> Bool {
        url.lastPathComponent.lowercased().hasPrefix("waveshell")
    }

    static func plugins(inBundle url: URL, format: PluginFormat) -> [DiscoveredPlugin] {
        let resolved = url.resolvingSymlinksInPath()
        let info = readPlist(resolved.appending(path: "Contents/Info.plist")) ?? [:]
        let fallbackName = (info["CFBundleName"] as? String)?.nilIfBlank
            ?? url.deletingPathExtension().lastPathComponent
        let plistVersion = (info["CFBundleShortVersionString"] as? String)?.nilIfBlank
        let guessedVendor = VendorGuess.fromCopyright(info["NSHumanReadableCopyright"] as? String)
            ?? VendorGuess.fromBundleIdentifier(info["CFBundleIdentifier"] as? String)

        if format == .vst3, let module = readModuleInfo(resolved), !module.isEmpty {
            return module.map { cls in
                DiscoveredPlugin(
                    name: cls.name,
                    vendor: cls.vendor ?? guessedVendor,
                    vendorIsReliable: cls.vendor != nil,
                    version: cls.version ?? plistVersion,
                    format: .vst3,
                    url: url,
                    tags: cls.subCategories,
                    kind: cls.kind,
                    hostName: cls.name
                )
            }
        }

        return [DiscoveredPlugin(
            name: fallbackName,
            vendor: guessedVendor,
            vendorIsReliable: false,
            version: plistVersion,
            format: format,
            url: url,
            hostName: fallbackName
        )]
    }

    // MARK: - VST3 moduleinfo.json

    struct ModuleClass: Equatable {
        var name: String
        var vendor: String?
        var version: String?
        var subCategories: [String]

        var kind: PluginKind? {
            let lowered = subCategories.map { $0.lowercased() }
            if lowered.contains("instrument") { return .instrument }
            if lowered.contains("fx") { return .effect }
            return nil
        }
    }

    /// Audio processor classes from Contents/Resources/moduleinfo.json (VST3 SDK 3.7+).
    static func readModuleInfo(_ bundle: URL) -> [ModuleClass]? {
        let url = bundle.appending(path: "Contents/Resources/moduleinfo.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any]
        else { return nil }

        let factoryVendor = ((root["Factory Info"] as? [String: Any])?["Vendor"] as? String)?.nilIfBlank
        let classes = root["Classes"] as? [[String: Any]] ?? []
        return classes.compactMap { cls in
            guard cls["Category"] as? String == "Audio Module Class",
                  let name = (cls["Name"] as? String)?.nilIfBlank
            else { return nil }
            return ModuleClass(
                name: name,
                vendor: (cls["Vendor"] as? String)?.nilIfBlank ?? factoryVendor,
                version: (cls["Version"] as? String)?.nilIfBlank ?? (root["Version"] as? String)?.nilIfBlank,
                subCategories: cls["Sub Categories"] as? [String] ?? []
            )
        }
    }

    private static func readPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}

/// Best-effort vendor names when a bundle has no reliable vendor metadata.
nonisolated enum VendorGuess {
    static func fromCopyright(_ copyright: String?) -> String? {
        guard var text = copyright?.nilIfBlank else { return nil }
        let patterns = [
            #"(?i)all rights reserved\.?"#,
            #"(?i)copyright"#,
            #"(?i)\(c\)"#,
            "©",
            #"\b(19|20)\d{2}(\s*[-–]\s*((19|20)\d{2}|\d{2}))?\b"#,
            #"(?i)\bv?\d+(\.\d+)+\b"#, // a version: "5.0.3, Copyright 2026 UVI"
            #"(?i)^\s*by\s+"#,
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        text = text.replacingOccurrences(
            of: #"(?i)[,\s]+(GmbH|Inc|Ltd|LLC|B\.?V|AB|S\.?L|SAS|Pty|Co|Limited|Corporation|Corp|AG|Oy|ApS)\.?$"#,
            with: "", options: .regularExpression
        )
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !text.isEmpty, text.count <= 40 else { return nil }
        return text
    }

    /// "com.fabfilter.Pro-Q.3" -> "Fabfilter". Ignores template identifiers.
    static func fromBundleIdentifier(_ identifier: String?) -> String? {
        guard let parts = identifier?.split(separator: "."), parts.count >= 3 else { return nil }
        let candidate = String(parts[1])
        guard !["yourcompany", "mycompany", "juce", "company"].contains(candidate.lowercased()) else { return nil }
        return candidate.prefix(1).uppercased() + candidate.dropFirst()
    }
}
