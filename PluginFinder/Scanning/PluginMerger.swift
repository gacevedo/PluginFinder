import Foundation

/// Merges per-format discoveries into one entry per plugin ("Pro-Q 3" in AU + VST3 + AAX).
nonisolated enum PluginMerger {
    /// Names that mean nothing without the vendor in front.
    private static let genericNames: Set<String> = [
        "player", "plugin", "instrument", "effect", "effects", "fx", "synth", "synthesizer", "sampler",
    ]

    static func merge(_ items: [DiscoveredPlugin]) -> [Plugin] {
        // Group by plugin name with any vendor prefix removed ("FabFilter Pro-Q 3" == "Pro-Q 3").
        var groups: [String: [DiscoveredPlugin]] = [:]
        var order: [String] = []
        for item in namedAfterAudioUnits(items).sorted(by: { $0.format < $1.format }) {
            var item = item
            let stripped = stripVendorPrefix(item.name, vendor: item.vendor)
            let key = stripped.matchKey
            // Group "UVI Player" with "Player", but don't show a name that says nothing.
            if !genericNames.contains(key) { item.name = stripped }
            guard !key.isEmpty else { continue }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }

        return order
            .flatMap { key in clusters(groups[key]!).map { makePlugin(nameKey: key, from: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Gives bundles that carry no metadata of their own the name of the Audio Unit installed under
    /// the same file name: "uaudio_verve.vst3" is "UADx Vibe Analog Machines" because
    /// "uaudio_verve.component" says so. Bundles holding several plugins are left alone, since
    /// the file name doesn't say which one is meant.
    static func namedAfterAudioUnits(_ items: [DiscoveredPlugin]) -> [DiscoveredPlugin] {
        func fileKey(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent.lowercased() }

        var unitNames: [String: Set<String>] = [:]
        for item in items where item.format == .au {
            guard let url = item.url else { continue }
            unitNames[fileKey(url), default: []].insert(item.name)
        }
        let pluginsPerBundle = Dictionary(grouping: items.compactMap(\.url)) { $0 }.mapValues(\.count)

        return items.map { item in
            guard item.format != .au, !item.vendorIsReliable, let url = item.url, pluginsPerBundle[url] == 1,
                  let names = unitNames[fileKey(url)], names.count == 1, let name = names.first
            else { return item }
            var renamed = item
            renamed.name = name
            return renamed
        }
    }

    /// Splits a same-name group only when two reliable vendors clearly differ
    /// (e.g. two different vendors both shipping a "Compressor").
    static func clusters(_ items: [DiscoveredPlugin]) -> [[DiscoveredPlugin]] {
        var clusters: [(vendorKey: String?, items: [DiscoveredPlugin])] = []
        for item in items {
            let key = item.vendor?.matchKey.nilIfBlank
            if item.vendorIsReliable, let key {
                if let index = clusters.firstIndex(where: { $0.vendorKey == nil || compatible($0.vendorKey!, key) }) {
                    clusters[index].items.append(item)
                    if clusters[index].vendorKey == nil { clusters[index].vendorKey = key }
                } else {
                    clusters.append((key, [item]))
                }
            } else {
                let index = key.flatMap { key in
                    clusters.firstIndex { $0.vendorKey.map { compatible($0, key) } ?? false }
                } ?? clusters.indices.first
                if let index {
                    clusters[index].items.append(item)
                } else {
                    clusters.append((nil, [item]))
                }
            }
        }
        return clusters.map(\.items)
    }

    static func compatible(_ a: String, _ b: String) -> Bool {
        a == b || a.contains(b) || b.contains(a)
    }

    static func makePlugin(nameKey: String, from items: [DiscoveredPlugin]) -> Plugin {
        let primary = items[0]
        let vendor = items.first(where: \.vendorIsReliable)?.vendor ?? items.compactMap(\.vendor).first

        var seenTags = Set<String>()
        let tags = items.flatMap(\.tags).filter { seenTags.insert($0.lowercased()).inserted }

        var seenLocations = Set<PluginLocation>()
        let locations = items
            .map { PluginLocation(format: $0.format, path: $0.url?.path, hostName: $0.hostName, audioUnit: $0.audioUnit) }
            .filter { seenLocations.insert($0).inserted }

        return Plugin(
            id: "\(vendor?.matchKey ?? "")|\(nameKey)",
            name: primary.name,
            vendor: vendor,
            version: items.compactMap(\.version).first,
            formats: Array(Set(items.map(\.format))).sorted(),
            tags: tags,
            kind: items.compactMap(\.kind).first,
            locations: locations
        )
    }

    /// Removes a leading vendor name: ("FabFilter Pro-Q 3", "FabFilter") -> "Pro-Q 3".
    static func stripVendorPrefix(_ name: String, vendor: String?) -> String {
        guard let vendorKey = vendor?.matchKey, !vendorKey.isEmpty,
              name.matchKey.hasPrefix(vendorKey), name.matchKey.count > vendorKey.count
        else { return name }

        // Walk the original string, consuming characters until the vendor's alphanumerics are used up.
        var remaining = vendorKey[...]
        var index = name.startIndex
        while !remaining.isEmpty, index < name.endIndex {
            let key = String(name[index]).matchKey
            if !key.isEmpty {
                guard remaining.hasPrefix(key) else { return name }
                remaining = remaining.dropFirst(key.count)
            }
            index = name.index(after: index)
        }
        // Only strip at a word boundary, so "Wavesfactory" isn't cut by vendor "Waves".
        if index < name.endIndex, name[index].isLetter || name[index].isNumber { return name }
        let rest = name[index...].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "-–:_")))
        return rest.isEmpty ? name : rest
    }
}
