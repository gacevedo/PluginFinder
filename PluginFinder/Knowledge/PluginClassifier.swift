import Foundation

/// The evidence that decided a plugin's categories, most trusted first.
nonisolated enum CategorySource: String, CaseIterable, Sendable {
    case knowledgeBase = "knowledge base"
    case hardware = "hardware name"
    case keywords = "name keywords"
    case tags = "format tags"
    case weakHints = "weak name hints"
    case presets = "preset names"
    case vendor = "vendor-wide entry"
    /// Only the format's effect/instrument kind is known ("Instrument").
    case kind = "plugin kind"
    case nothing
}

/// What PluginFinder works out about a plugin before the user's edits.
nonisolated struct PluginProfile: Hashable, Sendable {
    var categories: [PluginCategory] = []
    var character: [PluginCharacter] = []
    var emulates: [String] = []
    var goodFor: [String] = []
    /// Where the categories came from.
    var source = CategorySource.nothing
    /// Whether the knowledge base has an entry for this exact plugin.
    var hasEntry = false
}

/// Works out categories, character and emulated hardware. In order of trust:
/// 1. a knowledge-base entry for the exact plugin;
/// 2. hardware named in the plugin name ("LA-2A") and name keywords ("De-esser", "Plate");
/// 3. AU tags and VST3 subcategories (often missing, and vague: "Dynamics");
/// 4. weak name hints ("Tape" alone suggests saturation);
/// 5. a category most of the plugin's preset names agree on;
/// 6. the vendor-wide entry.
/// Character comes from all of these, with two limits: name keywords are skipped when the entry
/// gives a character, and presets only add reverb spaces (plate, hall…).
/// User edits, when present, replace the categories and character entirely.
nonisolated enum PluginClassifier {
    static func classify(_ plugin: Plugin, knowledge: KnowledgeBase, edits: PluginEdits? = nil) -> Plugin {
        let profile = profile(for: plugin, knowledge: knowledge)
        var result = plugin
        result.categories = edits?.categories ?? profile.categories
        result.character = edits?.character ?? profile.character
        result.emulates = profile.emulates
        result.goodFor = profile.goodFor
        result.userTags = edits?.tags ?? []
        return result
    }

    static func profile(for plugin: Plugin, knowledge: KnowledgeBase) -> PluginProfile {
        let words = NameWords.words(NameWords.coreName(plugin.name))
        let entry = knowledge.entry(name: words, vendor: plugin.vendor)
        let (hardware, hardwareWords) = knowledge.hardware(in: words)
        // Words naming hardware aren't keywords: "Tube Screamer" is a pedal, not a tube.
        let keywords = NameKeywords.match(words, excluding: hardwareWords)
        let tags = TagMapping.map(plugin.tags)
        let presets = PresetHints.evidence(plugin.presetNames)

        var categories = Ordered<PluginCategory>()
        var character = Ordered<PluginCharacter>()
        var emulates = Ordered<String>()
        var source = CategorySource.nothing

        /// Adds categories, crediting the first evidence that had any.
        func add(_ found: [PluginCategory], from evidence: CategorySource) {
            if categories.isEmpty, !found.isEmpty { source = evidence }
            categories.add(found)
        }

        if let entry, !entry.categories.isEmpty {
            add(entry.categories, from: .knowledgeBase)
        } else {
            add(hardware.flatMap(\.categories), from: .hardware)
            add(keywords.categories, from: .keywords)
            if categories.isEmpty { add(tags.categories, from: .tags) }
            if categories.isEmpty { add(keywords.weakCategories, from: .weakHints) }
            if categories.isEmpty { add(presets.categories, from: .presets) }
            if categories.isEmpty, let vendor = knowledge.vendorEntry(plugin.vendor) { add(vendor.categories, from: .vendor) }
            // A vague "Dynamics" tag means compressor unless something more specific was found.
            if tags.isDynamics, categories.isEmpty { add([.compressor], from: .tags) }
        }

        character.add(entry?.character ?? [])
        character.add(hardware.flatMap(\.character))
        // An entry's character is complete; the name only misleads ("Enhancer Hz" adds bass, not air).
        if entry?.character.isEmpty ?? true { character.add(keywords.character) }
        character.add(tags.character)
        emulates.add(entry?.emulates ?? [])
        emulates.add(hardware.filter(\.isUnit).map(\.name))

        // An entry is a fact about this plugin, so the reported kind doesn't overrule it:
        // RX Monitor registers as an instrument but is a utility.
        let fitted = source == .knowledgeBase ? categories.items : fitKind(categories.items, plugin.kind)
        var goodFor = Ordered<String>()
        goodFor.add(entry?.goodFor ?? [])
        goodFor.add(knowledge.hardware.filter { emulates.items.contains($0.name) }.flatMap(\.goodFor))

        // Fitting the kind can drop every category found, or fall back to "Instrument".
        if fitted.isEmpty {
            source = .nothing
        } else if !fitted.contains(where: categories.items.contains) {
            source = .kind
        }
        if entry == nil, fitted.contains(.reverb) { character.add(presets.spaces) }

        return PluginProfile(
            categories: fitted,
            character: character.items,
            emulates: emulates.items,
            goodFor: goodFor.items,
            source: source,
            hasEntry: entry != nil
        )
    }

    /// Instruments keep instrument categories (falling back to "Instrument"); effects drop them.
    static func fitKind(_ categories: [PluginCategory], _ kind: PluginKind?) -> [PluginCategory] {
        switch kind {
        case .instrument:
            let instrument = categories.filter(\.isInstrument)
            return instrument.isEmpty ? [.instrument] : instrument
        case .effect, .midiEffect:
            return categories.filter { !$0.isInstrument }
        case .other, nil:
            return categories
        }
    }
}

/// Keyword rules for plugin names. Earlier rules claim their words first, so "De-reverb"
/// is restoration rather than reverb, and "Amp Room" is an amp rather than a reverb.
nonisolated enum NameKeywords {
    struct Rule: Sendable {
        var phrases: [NamePhrase]
        var categories: [PluginCategory] = []
        var character: [PluginCharacter] = []
        /// Categories that count only when nothing else is known ("Tape" alone means a tape
        /// saturator, but "Tape Echo" is a delay).
        var weakCategories: [PluginCategory] = []

        init(_ phrases: [String], _ categories: [PluginCategory] = [], character: [PluginCharacter] = [], weak: [PluginCategory] = []) {
            self.phrases = phrases.map(NamePhrase.init)
            self.categories = categories
            self.character = character
            self.weakCategories = weak
        }
    }

    struct Match: Hashable, Sendable {
        var categories: [PluginCategory] = []
        var weakCategories: [PluginCategory] = []
        var character: [PluginCharacter] = []
    }

    static let rules: [Rule] = [
        // Restoration first: its phrases contain other categories' words.
        Rule(["de noise*", "denoise*", "de click*", "declick*", "de hum", "dehum*", "de clip*", "declip*",
              "de crackle*", "de plosive*", "de reverb*", "dereverb*", "de bleed*", "debleed*", "noise reduc*",
              "breath control", "isolat*", "restor*", "repair*", "spectral edit*"], [.restoration]),
        Rule(["de ess*", "deess*", "esser", "sibilan*"], [.deEsser]),
        Rule(["transient*", "envelope shap*"], [.transient]),
        Rule(["dynamic eq*", "dynamic equal*"], [.eq], character: [.dynamic]),
        Rule(["linear phase"], character: [.linearPhase]),
        Rule(["multiband", "multi band"], character: [.multiband], weak: [.compressor]),
        Rule(["noise gate*", "gate*", "expander*"], [.gate]),
        Rule(["limiter*", "limiting", "maximi*", "ultramaximi*", "clipper*", "brickwall*"], [.limiter]),
        Rule(["comp", "compress*", "dynamics", "leveler*", "leveling*", "squash*"], [.compressor]),
        Rule(["eq", "eqs", "equali*", "equalis*", "shelf", "shelving", "tilt"], [.eq]),
        Rule(["filter*", "lowpass", "hipass", "highpass", "bandpass", "hpf", "lpf"], [.filter]),
        Rule(["exciter*", "enhanc*", "vitaliz*", "inflator", "air"], [.enhancer], character: [.bright]),
        Rule(["channel strip*", "channel*", "strip"], [.channelStrip]),
        Rule(["console*", "desk"], character: [.console], weak: [.channelStrip]),
        Rule(["amp room*"], [.amp]), // a guitar amp, not a room reverb
        Rule(["amp", "amps", "amplifier*", "cab", "cabs", "cabinet*", "guitar rig*"], [.amp]),
        Rule(["saturat*", "distort*", "overdrive*", "fuzz*", "crush*", "bitcrush*", "decimat*", "harmonic*"],
             [.saturation]),
        Rule(["preamp*", "pre amp*"], [.preamp, .saturation]),
        Rule(["lo fi", "lofi*"], [.saturation], character: [.lofi]),
        Rule(["reverb*", "verb", "verbs"], [.reverb]),
        Rule(["plate", "plates"], [.reverb], character: [.plate]),
        Rule(["spring", "springs"], [.reverb], character: [.spring]),
        Rule(["chamber*"], [.reverb], character: [.chamber]),
        Rule(["shimmer*"], [.reverb], character: [.shimmer]),
        Rule(["hall", "halls"], character: [.hall], weak: [.reverb]),
        Rule(["room", "rooms"], character: [.room], weak: [.reverb]),
        Rule(["delay*", "echo*", "dly"], [.delay]),
        Rule(["chorus*", "flang*", "phaser*", "tremolo*", "vibrato*", "rotary", "leslie", "ensemble", "doubler*",
              "dimension", "modulat*"], [.modulation]),
        Rule(["auto tune*", "autotune*", "pitch*", "tune", "harmoniz*", "harmonis*", "formant*", "transpos*",
              "octav*"], [.pitch]),
        Rule(["stereo*", "imager*", "imaging", "widen*", "width", "panner*", "pan", "spatial*", "binaural*",
              "surround*", "mid side"], [.stereo]),
        Rule(["analy*", "meter*", "metering", "scope*", "spectrum*", "tuner", "loudness", "lufs", "correlat*"],
             [.analyzer]),
        Rule(["gain", "trim", "utility", "utilities", "tool", "tools", "phase", "polarity"],
             [.utility]),
        Rule(["synth*"], [.synth]),
        Rule(["sampler*"], [.sampler]),
        Rule(["drum*", "percussion*", "kit"], [.drums]),
        Rule(["piano*", "orchestra*", "strings", "keys", "organ*", "choir*"], [.instrument]),
        // Character words.
        Rule(["vintage", "classic", "retro"], character: [.vintage]),
        Rule(["modern"], character: [.modern]),
        Rule(["analog*", "analogue*"], character: [.analog]),
        Rule(["digital"], character: [.digital]),
        Rule(["clean", "transparent"], character: [.clean]),
        Rule(["warm*"], character: [.warm]),
        Rule(["tape*"], character: [.tape], weak: [.saturation]),
        Rule(["tube*", "valve*"], character: [.tube], weak: [.saturation]),
        Rule(["fet"], character: [.fet], weak: [.compressor]),
        Rule(["opto*", "optical"], character: [.opto], weak: [.compressor]),
        Rule(["vca"], character: [.vca], weak: [.compressor]),
        Rule(["vari mu", "varimu", "variable mu"], character: [.variMu], weak: [.compressor]),
        Rule(["passive"], character: [.passive]),
    ]

    static func match(_ words: [String], excluding excluded: Set<Int> = []) -> Match {
        var used = excluded
        var categories = Ordered<PluginCategory>()
        var weak = Ordered<PluginCategory>()
        var character = Ordered<PluginCharacter>()
        for rule in rules {
            var matched = false
            for phrase in rule.phrases {
                // Claim every occurrence, so a later rule can't reuse the same word.
                while let range = phrase.range(in: words, excluding: used) {
                    used.formUnion(range)
                    matched = true
                }
            }
            guard matched else { continue }
            categories.add(rule.categories)
            weak.add(rule.weakCategories)
            character.add(rule.character)
        }
        return Match(categories: categories.items, weakCategories: weak.items, character: character.items)
    }
}

/// What a plugin's preset names say when many of them agree. Preset names mostly describe
/// the source ("Kick Punch", "Lead Vocal") and the setting ("Wide", "Clean"), not the plugin,
/// so only strong agreement counts: one category, never an instrument or stereo category
/// (those words describe the source and the setting), and character only for reverb spaces.
nonisolated enum PresetHints {
    struct Evidence: Hashable, Sendable {
        var categories: [PluginCategory] = []
        /// Reverb spaces ("Big Hall", "Vocal Plate"); used only for reverbs.
        var spaces: [PluginCharacter] = []
    }

    /// Share of presets that must agree, and at least how many.
    static let share = 0.25, minimum = 3
    static let ignoredCategories: Set<PluginCategory> = [.stereo, .utility, .analyzer]

    static func evidence(_ presetNames: [String]) -> Evidence {
        guard !presetNames.isEmpty else { return Evidence() }
        var categoryCounts: [PluginCategory: Int] = [:]
        var characterCounts: [PluginCharacter: Int] = [:]
        for name in presetNames {
            let match = NameKeywords.match(NameWords.words(name))
            Set(match.categories + match.weakCategories)
                .filter { !$0.isInstrument && !ignoredCategories.contains($0) }
                .forEach { categoryCounts[$0, default: 0] += 1 }
            Set(match.character).filter { $0.group == .space }.forEach { characterCounts[$0, default: 0] += 1 }
        }
        let total = Double(presetNames.count)
        func strong<T>(_ counts: [T: Int], share: Double, minimum: Int) -> [(T, Int)] {
            counts.filter { $0.value >= minimum && Double($0.value) >= share * total }
                .sorted { $0.value > $1.value }
                .map { ($0.key, $0.value) }
        }
        // Ties sort by declaration order so results don't depend on dictionary order.
        func ordered<T: CaseIterable & Hashable>(_ pairs: [(T, Int)]) -> [T] {
            let order = Dictionary(uniqueKeysWithValues: T.allCases.enumerated().map { ($1, $0) })
            return pairs.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : order[$0.0]! < order[$1.0]! }.map(\.0)
        }
        return Evidence(
            categories: Array(ordered(strong(categoryCounts, share: share, minimum: minimum)).prefix(1)),
            spaces: ordered(strong(characterCounts, share: share, minimum: minimum))
        )
    }
}

/// AU tags ("Equalizer", "Dynamics Processor") and VST3 subcategories ("Fx|EQ").
nonisolated enum TagMapping {
    struct Result: Hashable, Sendable {
        var categories: [PluginCategory] = []
        var character: [PluginCharacter] = []
        /// A generic "Dynamics" tag: some dynamics processor, not necessarily a compressor.
        var isDynamics = false
    }

    static let categories: [String: PluginCategory] = [
        "eq": .eq, "equalizer": .eq, "filter": .filter,
        "reverb": .reverb, "delay": .delay, "distortion": .saturation,
        "pitch": .pitch, "pitch shift": .pitch, "modulation": .modulation,
        "imaging": .stereo, "spatial": .stereo, "surround": .stereo, "panner": .stereo, "up-downmix": .stereo,
        "analyzer": .analyzer, "restoration": .restoration, "tools": .utility,
        "synth": .synth, "synthesizer": .synth, "sampler": .sampler, "drum": .drums, "drums": .drums,
        "piano": .instrument, "dynamics eq": .eq,
    ]

    static func map(_ tags: [String]) -> Result {
        var result = Result()
        var categories = Ordered<PluginCategory>()
        // VST3 subcategories can arrive joined ("Fx|Dynamics").
        for tag in tags.flatMap({ $0.split(separator: "|") }) {
            let key = tag.trimmingCharacters(in: .whitespaces).lowercased()
            if let category = Self.categories[key] { categories.add([category]) }
            if key == "dynamics" || key == "dynamics processor" { result.isDynamics = true }
            if key == "dynamics eq" { result.character.append(.dynamic) }
        }
        result.categories = categories.items
        return result
    }
}

/// An array that ignores duplicates and keeps first-seen order.
nonisolated struct Ordered<Element: Hashable> {
    private(set) var items: [Element] = []
    private var seen = Set<Element>()

    var isEmpty: Bool { items.isEmpty }

    mutating func add(_ elements: some Sequence<Element>) {
        for element in elements where seen.insert(element).inserted { items.append(element) }
    }
}
