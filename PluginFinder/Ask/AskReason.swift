import Foundation

/// One line on why a plugin answers a question, written by code from the facts that ranked it.
/// The model's own reasons were dropped in M3: they repeated the card or got the facts wrong.
nonisolated enum AskReason {
    /// "Often used for gluing sounds together · Models SSL G-Series Bus Compressor". nil when nothing beyond the
    /// category connects the plugin to the question: no reason is better than a filler one.
    static func text(for plugin: Plugin, reading: AskInterpretation, knowledge: KnowledgeBase = .bundled) -> String? {
        var parts: [String] = []

        let job = plugin.goodFor.first { AskFallback.mentions($0, in: reading.tokens) }
        if let job { parts.append("Often used for " + phrase(job)) }

        let asked = reading.character.filter(plugin.character.contains)
        if !asked.isEmpty {
            // The card already shows the first traits; repeating them explains nothing.
            if !Set(asked).isSubset(of: plugin.cardCharacter) { parts.append(list(asked) + ", as you asked") }
        } else if job == nil, let problem = reading.problem {
            let suited = reading.prefer.filter(plugin.character.contains)
            if !suited.isEmpty { parts.append("\(list(suited)), which suits \(phrase(problem))") }
        }

        // Hardware the name already gives away ("UA 1176AE") isn't news.
        let inName = Set(knowledge.hardware(in: NameWords.words(plugin.name)).units.map(\.name))
        let modeled = plugin.emulates.filter { !inName.contains($0) }
        if !modeled.isEmpty { parts.append("Models " + modeled.prefix(2).joined(separator: " and ")) }

        if let tag = plugin.userTags.first(where: { AskFallback.mentions($0.lowercased(), in: reading.tokens) }) {
            parts.append("You tagged it “\(tag)”")
        }
        return parts.isEmpty ? nil : parts.prefix(2).joined(separator: " · ")
    }

    /// What an alternative has in common with the plugin it could replace: "Also models Teletronix LA-2A".
    static func text(for plugin: Plugin, insteadOf source: Plugin) -> String? {
        var parts: [String] = []
        let modeled = plugin.emulates.filter(source.emulates.contains)
        if !modeled.isEmpty { parts.append("Also models " + modeled.prefix(2).joined(separator: " and ")) }
        if let job = plugin.goodFor.first(where: source.goodFor.contains) { parts.append("Also used for " + phrase(job)) }
        let shared = source.character.filter(plugin.character.contains)
        if parts.isEmpty, !Set(shared).isSubset(of: plugin.cardCharacter) { parts.append("Also " + list(shared).lowercased()) }
        return parts.isEmpty ? nil : parts.prefix(2).joined(separator: " · ")
    }

    /// A problem or job word as it reads after "for": "muddy" -> "muddy sounds". Nouns stay as they are.
    static func phrase(_ word: String) -> String {
        switch word {
        case "muddy", "boxy", "boomy", "honky", "nasal", "harsh", "resonant", "dull": "\(word) sounds"
        case "airy", "fat", "thick", "gritty", "dirty", "wide", "loud", "narrow", "mono": "a \(word) sound".replacing("a airy", with: "an airy")
        case "mud": "muddiness"
        case "resonance": "resonances"
        case "level", "levelling": "leveling"
        case "louder": "loudness"
        case "wider", "widen": "width"
        case "fatten", "thicken": "\(word)ing"
        case "low end": "the low end"
        case "glue": "gluing sounds together"
        case "squash": "squashing"
        case "pump": "pumping"
        case "over-compressed", "overcompressed": "over-compressed mixes"
        default: word
        }
    }

    /// "Vintage, warm and tube"
    private static func list(_ character: [PluginCharacter]) -> String {
        let names = character.prefix(3).enumerated().map { $0.offset == 0 ? $0.element.displayName : $0.element.displayName.lowercased() }
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
