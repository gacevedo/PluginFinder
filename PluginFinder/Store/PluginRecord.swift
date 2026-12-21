import Foundation
import SwiftData

/// Persisted copy of a scanned plugin, so the panel is useful instantly at launch.
@Model
final class PluginRecord {
    @Attribute(.unique) var key: String
    var name: String
    var vendor: String?
    var version: String?
    var formats: [String]
    var tags: [String]
    var kind: String?
    var locationsData: Data
    var presetNames: [String] = []

    init(_ plugin: Plugin) {
        key = plugin.id
        name = plugin.name
        vendor = plugin.vendor
        version = plugin.version
        formats = plugin.formats.map(\.rawValue)
        tags = plugin.tags
        kind = plugin.kind?.rawValue
        locationsData = (try? JSONEncoder().encode(plugin.locations)) ?? Data()
        presetNames = plugin.presetNames
    }

    var plugin: Plugin {
        Plugin(
            id: key,
            name: name,
            vendor: vendor,
            version: version,
            formats: formats.compactMap(PluginFormat.init(rawValue:)),
            tags: tags,
            kind: kind.flatMap(PluginKind.init(rawValue:)),
            locations: (try? JSONDecoder().decode([PluginLocation].self, from: locationsData)) ?? [],
            presetNames: presetNames
        )
    }
}
