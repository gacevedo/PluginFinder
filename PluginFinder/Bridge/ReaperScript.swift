import Foundation

/// The Lua script that inserts a plugin, or a chain in order, on REAPER's selected tracks: a request table followed
/// by the bundled ReaperInsert.lua.
nonisolated struct ReaperScript: Equatable, Sendable {
    /// The plugin in one format, as REAPER lists it.
    struct Choice: Equatable, Sendable {
        /// Start of REAPER's own name for it: "VST3" in "VST3: Pro-Q 4 (FabFilter)".
        var prefix: String
        /// REAPER's identifier; nil to look it up by name.
        var ident: String?
        var name: String
    }

    struct Item: Equatable, Sendable {
        var name: String
        /// Best format first. Empty when the plugin isn't installed in a format REAPER can load.
        var choices: [Choice]
    }

    /// What is inserted, for the undo step and the panel: "Pro-Q 4", "Vocal chain".
    var title: String
    /// In signal order.
    var items: [Item]

    init?(plugin: Plugin) { self.init(title: plugin.name, plugins: [plugin]) }

    /// nil when REAPER can load none of the plugins.
    init?(title: String, plugins: [Plugin]) {
        self.title = title
        items = plugins.map { plugin in
            Item(name: plugin.name, choices: [PluginFormat.vst3, .au, .clap].flatMap { format in
                plugin.locations.filter { $0.format == format }.flatMap(Self.choices)
            })
        }
        guard items.contains(where: { !$0.choices.isEmpty }) else { return nil }
    }

    private static func choices(for location: PluginLocation) -> [Choice] {
        let name = location.hostName
        switch location.format {
        case .vst3:
            return location.path.map { [Choice(prefix: "VST3", ident: $0, name: name ?? "")] } ?? []
        case .au:
            guard let name else { return [] }
            return [wavesVST3(name), Choice(prefix: "AU", ident: name, name: name)].compactMap { $0 }
        case .clap:
            // How REAPER identifies CLAP plugins is unchecked, so these go by name.
            return name.map { [Choice(prefix: "CLAP", ident: nil, name: $0)] } ?? []
        case .aax:
            return []
        }
    }

    /// REAPER leaves out Waves' Audio Units and lists the VST3 versions from the WaveShell, which
    /// our scan skips: "Waves: Rogue Rack (m->s)" is "VST3: Rogue Rack Mono/Stereo (Waves)" there.
    private static func wavesVST3(_ audioUnit: String) -> Choice? {
        let vendor = "Waves: "
        guard audioUnit.hasPrefix(vendor) else { return nil }
        for (short, long) in [(" (m)", " Mono"), (" (s)", " Stereo"), (" (m->s)", " Mono/Stereo")] where audioUnit.hasSuffix(short) {
            return Choice(prefix: "VST3", ident: nil, name: audioUnit.dropFirst(vendor.count).dropLast(short.count) + long)
        }
        return nil
    }

    func source(reply: URL, deadline: Date, body: String) -> String {
        let items = items.map { item in
            let choices = item.choices.map { choice in
                "{ prefix = \(Self.literal(choice.prefix)), ident = \(choice.ident.map(Self.literal) ?? "nil"), name = \(Self.literal(choice.name)) }"
            }
            return "    { \(choices.joined(separator: ", ")) },"
        }
        return """
            local request = {
              reply = \(Self.literal(reply.path)),
              deadline = \(Int(deadline.timeIntervalSince1970)),
              title = \(Self.literal("PluginFinder: insert \(title)")),
              items = {
            \(items.joined(separator: "\n"))
              },
            }

            """ + body
    }

    /// A Lua string. Everything but plain ASCII letters, digits and a few signs is written as a
    /// byte escape, so no plugin name can end the string and run as code.
    static func literal(_ text: String) -> String {
        let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-./:()".utf8)
        let bytes = text.utf8.map { byte in
            safe.contains(byte) ? String(UnicodeScalar(byte)) : String(format: "\\%03d", Int(byte))
        }
        return "\"\(bytes.joined())\""
    }
}
