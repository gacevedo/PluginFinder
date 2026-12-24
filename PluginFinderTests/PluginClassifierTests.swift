import Foundation
import Testing
@testable import PluginFinder

private func plugin(_ name: String, vendor: String? = nil, tags: [String] = [], kind: PluginKind? = .effect) -> Plugin {
    Plugin(id: name, name: name, vendor: vendor, version: nil, formats: [.au], tags: tags, kind: kind, locations: [])
}

private func knowledge(_ json: String) throws -> KnowledgeBase {
    try JSONDecoder().decode(KnowledgeBase.self, from: Data(json.utf8))
}

private let fixture = """
{
  "hardware": [
    { "name": "Teletronix LA-2A", "match": ["LA-2"], "categories": ["compressor"], "character": ["opto", "tube"] },
    { "name": "Ibanez Tube Screamer", "match": ["Tube Screamer"], "categories": ["saturation"] },
    { "name": "SSL console", "match": ["SSL"], "character": ["console"], "unit": false }
  ],
  "plugins": [
    { "vendor": "FabFilter", "names": ["Pro-Q"], "categories": ["eq"], "character": ["clean"] },
    { "vendor": "Waves", "names": ["CLA-2A"], "categories": ["compressor"], "emulates": ["Teletronix LA-2A"] },
    { "vendor": "Neural DSP", "categories": ["amp"] }
  ]
}
"""

struct NameWordsTests {
    @Test func splitsPunctuationCamelCaseAndDigits() {
        #expect(NameWords.words("LA-2A") == ["la", "2", "a"])
        #expect(NameWords.words("LA2A") == ["la", "2", "a"])
        #expect(NameWords.words("AUGraphicEQ") == ["au", "graphic", "eq"])
        #expect(NameWords.words("Nectar 5 DeEsser") == ["nectar", "5", "de", "esser"])
        #expect(NameWords.words("1176LN Rev E") == ["1176", "ln", "rev", "e"])
        #expect(NameWords.words("bx_saturator V2") == ["bx", "saturator", "v", "2"])
        #expect(NameWords.words("Équilibre") == ["equilibre"])
    }

    @Test func coreNameDropsPlatformPrefixAndLayoutSuffix() {
        #expect(NameWords.coreName("UAD Pultec EQP-1A") == "Pultec EQP-1A")
        #expect(NameWords.coreName("UADx 1176 FET Compressor") == "1176 FET Compressor")
        #expect(NameWords.coreName("CLA-76 (m->s)") == "CLA-76")
        #expect(NameWords.coreName("Pro-Q 4") == "Pro-Q 4")
    }

    @Test func phrasesMatchWholeWordsOrMarkedPrefixes() {
        let words = NameWords.words("RX 12 De-ess")
        #expect(NamePhrase("de ess*").range(in: words) == 2..<4)
        #expect(NamePhrase("de ess").range(in: words) == 2..<4)
        #expect(NamePhrase("de esser").range(in: words) == nil)
        #expect(NamePhrase("eq").range(in: NameWords.words("Equinox")) == nil)
    }
}

struct PluginClassifierTests {
    @Test func knowledgeBaseEntryMatchesNameWithVersion() throws {
        let kb = try knowledge(fixture)
        let result = PluginClassifier.classify(plugin("Pro-Q 4", vendor: "FabFilter"), knowledge: kb)
        #expect(result.categories == [.eq])
        #expect(result.character == [.clean])
    }

    @Test func vendorAliasesMatchExactly() throws {
        let kb = try knowledge(#"""
        { "vendorAliases": { "Plugin Alliance": ["Brainworx", "SPL"] }, "hardware": [],
          "plugins": [{ "vendor": "Plugin Alliance", "names": ["Thing"], "categories": ["eq"] }] }
        """#)
        func categories(_ vendor: String) -> [PluginCategory] {
            PluginClassifier.classify(plugin("Thing", vendor: vendor), knowledge: kb).categories
        }
        #expect(categories("Plugin Alliance") == [.eq])
        #expect(categories("brainworx") == [.eq])
        #expect(categories("SPL") == [.eq])
        #expect(categories("Splice") == [])
    }

    @Test func knowledgeBaseEntryNeedsMatchingVendor() throws {
        let kb = try knowledge(fixture)
        #expect(PluginClassifier.classify(plugin("Pro-Q 4", vendor: "Other"), knowledge: kb).categories.isEmpty)
        #expect(PluginClassifier.classify(plugin("Pro-Q Something", vendor: "FabFilter"), knowledge: kb).categories.isEmpty)
    }

    @Test func entryMatchesAroundAVersionInTheMiddle() throws {
        let kb = try knowledge(#"""
        { "hardware": [], "plugins": [
          { "vendor": "iZotope", "names": ["Ozone"], "categories": ["channelStrip"] },
          { "vendor": "iZotope", "names": ["Ozone Bass Control"], "categories": ["eq"] },
          { "vendor": "iZotope", "names": ["RX Monitor"], "categories": ["utility"] }
        ] }
        """#)
        func categories(_ name: String, kind: PluginKind = .effect) -> [PluginCategory] {
            PluginClassifier.classify(plugin(name, vendor: "iZotope", kind: kind), knowledge: kb).categories
        }
        #expect(categories("Ozone 12") == [.channelStrip])
        #expect(categories("Ozone 12 Bass Control") == [.eq])
        #expect(categories("Ozone Bass Control") == [.eq])
        #expect(categories("Ozone 12 Bass Something") == [])
        // The entry overrules the kind the plugin reports.
        #expect(categories("RX 12 Monitor", kind: .instrument) == [.utility])
    }

    @Test func entryEmulatesAndLayoutSuffix() throws {
        let kb = try knowledge(fixture)
        let result = PluginClassifier.classify(plugin("CLA-2A (m)", vendor: "Waves"), knowledge: kb)
        #expect(result.categories == [.compressor])
        #expect(result.emulates == ["Teletronix LA-2A"])
    }

    @Test func hardwareInNameGivesCategoryCharacterAndEmulation() throws {
        let kb = try knowledge(fixture)
        let result = PluginClassifier.classify(plugin("UAD Teletronix LA-2A Silver", vendor: "Universal Audio"), knowledge: kb)
        #expect(result.categories == [.compressor])
        #expect(result.character == [.opto, .tube])
        #expect(result.emulates == ["Teletronix LA-2A"])
    }

    @Test func brandsDescribeButAreNotEmulatedUnits() throws {
        let kb = try knowledge(fixture)
        let result = PluginClassifier.classify(plugin("SSL Native Bus Compressor"), knowledge: kb)
        #expect(result.categories == [.compressor])
        #expect(result.character == [.console])
        #expect(result.emulates.isEmpty)
    }

    @Test func hardwareWordsAreNotReusedAsKeywords() throws {
        let kb = try knowledge(fixture)
        let result = PluginClassifier.classify(plugin("Ibanez Tube Screamer TS808"), knowledge: kb)
        #expect(result.categories == [.saturation])
        #expect(!result.character.contains(.tube))
    }

    @Test func nameKeywords() {
        let cases: [(String, [PluginCategory])] = [
            ("Nectar 5 DeEsser", [.deEsser]),
            ("RX 12 De-reverb", [.restoration]),
            ("Ozone 12 Maximizer", [.limiter]),
            ("Neutron 5 Transient Shaper", [.transient]),
            ("Pure Plate Reverb", [.reverb]),
            ("Brigade Chorus", [.modulation]),
            ("Softube Amp Room", [.amp]),
            ("Chandler Limited Curve Bender", []),
            ("Scheps Omni Channel 2", [.channelStrip]),
        ]
        for (name, expected) in cases {
            #expect(PluginClassifier.classify(plugin(name), knowledge: .empty).categories == expected, "\(name)")
        }
    }

    @Test func weakHintsOnlyWhenNothingElseIsKnown() {
        #expect(PluginClassifier.classify(plugin("Oxide Tape"), knowledge: .empty).categories == [.saturation])
        let echo = PluginClassifier.classify(plugin("Galaxy Tape Echo"), knowledge: .empty)
        #expect(echo.categories == [.delay])
        #expect(echo.character == [.tape])
    }

    @Test func tagsFillInWhenTheNameSaysNothing() {
        #expect(PluginClassifier.classify(plugin("Gizmo", tags: ["Fx", "Reverb"]), knowledge: .empty).categories == [.reverb])
        #expect(PluginClassifier.classify(plugin("Gizmo", tags: ["Fx|Delay"]), knowledge: .empty).categories == [.delay])
        #expect(PluginClassifier.classify(plugin("Gizmo", tags: ["Dynamics"]), knowledge: .empty).categories == [.compressor])
        // The name is more specific than the generic "Dynamics" tag.
        #expect(PluginClassifier.classify(plugin("AUPeakLimiter", tags: ["Effects", "Dynamics Processor"]), knowledge: .empty).categories == [.limiter])
    }

    @Test func vendorEntryIsALastResort() throws {
        let kb = try knowledge(fixture)
        #expect(PluginClassifier.classify(plugin("Archetype Nolly", vendor: "Neural DSP"), knowledge: kb).categories == [.amp])
        #expect(PluginClassifier.classify(plugin("Some Compressor", vendor: "Neural DSP"), knowledge: kb).categories == [.compressor])
    }

    @Test func kindDecidesBetweenInstrumentAndEffectCategories() {
        #expect(PluginClassifier.classify(plugin("Drum Bus Compressor"), knowledge: .empty).categories == [.compressor])
        #expect(PluginClassifier.classify(plugin("Handy Drums", kind: .instrument), knowledge: .empty).categories == [.drums])
        #expect(PluginClassifier.classify(plugin("Moog Filter Synth", kind: .instrument), knowledge: .empty).categories == [.synth])
        #expect(PluginClassifier.classify(plugin("Mystery", kind: .instrument), knowledge: .empty).categories == [.instrument])
    }

    @Test func userEditsReplaceAutomaticValues() throws {
        let kb = try knowledge(fixture)
        let edits = PluginEdits(categories: [.eq, .saturation], character: nil, tags: ["vocals"])
        let result = PluginClassifier.classify(plugin("UAD Teletronix LA-2A"), knowledge: kb, edits: edits)
        #expect(result.categories == [.eq, .saturation])
        #expect(result.character == [.opto, .tube]) // not edited, so still automatic
        #expect(result.userTags == ["vocals"])
    }
}

struct BundledKnowledgeBaseTests {
    @Test func decodesAndHasContent() throws {
        let url = try #require(Bundle.main.url(forResource: "KnowledgeBase", withExtension: "json"))
        let kb = try KnowledgeBase.load(from: url)
        #expect(kb.hardware.count > 50)
        #expect(kb.plugins.count > 30)
        #expect(kb.hardware.allSatisfy { !$0.match.isEmpty && $0.match.allSatisfy { !$0.words.isEmpty } })
    }

    // Unknown categories and characters already fail decoding, in the test above.

    @Test func hardwareNamesAreUniqueAndEmulatesNamesKnownHardware() {
        let names = KnowledgeBase.bundled.hardware.map(\.name)
        #expect(Set(names).count == names.count)
        for entry in KnowledgeBase.bundled.plugins {
            for unit in entry.emulates { #expect(names.contains(unit), "\(unit) is not in the hardware list") }
        }
    }

    /// Catches duplicates, and entries hidden by an earlier one that matches the same name.
    @Test func everyEntryIsReachable() {
        let kb = KnowledgeBase.bundled
        for entry in kb.plugins {
            #expect(!entry.categories.isEmpty, "\(entry.names) has no categories")
            #expect(Set(entry.names).count == entry.names.count, "\(entry.names) repeats a name")
            for name in entry.names {
                let found = kb.entry(name: name, vendor: entry.vendor)
                #expect(found?.names == entry.names && found?.vendor == entry.vendor, "\(name) is taken by an earlier entry")
            }
        }
    }

    /// A one-word match applies to every vendor's plugins, so it can't be an ordinary plugin
    /// word, a short number or a short abbreviation, except those checked by hand.
    @Test func hardwareMatchesAreNotTooBroad() {
        // Proper names, though keyword rules also cover the last three.
        let checked: Set<String> = ["dfc", "ibp", "echoplex", "leslie", "vitalizer"]
        for unit in KnowledgeBase.bundled.hardware {
            for phrase in unit.match where phrase.words.count == 1 {
                let word = phrase.words[0]
                #expect(phrase.prefixWords.isEmpty, "\(unit.name): \(word)* matches any word starting with it")
                #expect(checked.contains(word) || NameKeywords.match([word]) == NameKeywords.Match(), "\(unit.name): \(word) is a name keyword")
                #expect(word.count >= 3, "\(unit.name): \(word) is too short")
                if unit.isUnit, word.count == 3, !word.allSatisfy(\.isNumber) {
                    #expect(checked.contains(word), "\(unit.name): \(word) is a short abbreviation")
                }
            }
        }
    }

    @Test func recognisesWellKnownPlugins() {
        let cases: [(name: String, vendor: String, category: PluginCategory, character: PluginCharacter)] = [
            ("UADx 1176 FET Compressor", "Universal Audio (UADx)", .compressor, .fet),
            ("UAD Pultec EQP-1A", "Universal Audio", .eq, .passive),
            ("UAD Fairchild 670", "Universal Audio", .compressor, .variMu),
            ("UAD Studer A800", "Universal Audio", .saturation, .tape),
            ("UAD EMT 140", "Universal Audio", .reverb, .plate),
            ("Pro-L 2", "FabFilter", .limiter, .clean),
            ("soothe3", "oeksound", .eq, .dynamic),
            ("Weiss DS1-MK3", "Softube", .compressor, .digital),
            ("Tube-Tech CL 1B Mk II", "Softube", .compressor, .opto),
            ("Tape Echoes", "Softube", .delay, .tape),
            ("Model 84", "Softube", .synth, .analog),
            ("Comp DIODE-609", "Arturia", .compressor, .diodeBridge),
            ("Rev PLATE-140", "Arturia", .reverb, .plate),
            ("Jup-8 V4", "Arturia", .synth, .vintage),
            ("Solid Bus Comp", "Native Instruments", .compressor, .vca),
            ("Supercharger GT", "Native Instruments", .compressor, .tube),
            ("Raum", "Native Instruments", .reverb, .modern),
            ("FG-X 2", "Slate Digital", .limiter, .modern),
            ("FG-Stress", "Slate Digital", .compressor, .aggressive),
            ("H3000 Factory Mk II", "Eventide", .pitch, .digital),
            ("Instant Phaser Mk II", "Eventide", .modulation, .vintage),
            ("Serum 2", "Xfer Records", .synth, .digital),
            ("OTT", "Xfer Records", .compressor, .multiband),
            ("Presswerk", "u-he", .compressor, .analog),
            ("Smooth Operator Pro", "Baby Audio", .eq, .dynamic),
            ("TDR Nova", "Tokyo Dawn Labs", .eq, .dynamic),
            ("Oxford Inflator", "Sonnox", .enhancer, .digital),
            ("Portal", "Output", .modulation, .creative),
            ("BF-76", "Avid", .compressor, .fet),
            ("AMEK Mastering Compressor", "Brainworx", .compressor, .clean),
            ("SPL IRON", "SPL", .compressor, .variMu),
            ("Lindell SBC", "Lindell Audio", .compressor, .vca),
            ("bx_townhouse Buss Compressor", "Plugin Alliance", .compressor, .vca),
            ("bx_limiter True Peak", "Brainworx", .limiter, .clean),
            ("SSL G-Master Buss Compressor (s)", "Waves", .compressor, .vca),
            ("PuigChild 670 (s)", "Waves", .compressor, .variMu),
            ("RVox (m)", "Waves", .compressor, .smooth),
            ("F6 (s)", "Waves", .eq, .dynamic),
            ("C6 (s)", "Waves", .compressor, .multiband),
            ("L2 Ultramaximizer (s)", "Waves", .limiter, .digital),
            ("Abbey Road Plates (m->s)", "Waves", .reverb, .plate),
            ("EchoBoy Jr.", "Soundtoys", .delay, .tape),
            ("SpaceBlender", "Soundtoys", .reverb, .creative),
            ("Little Radiator", "Soundtoys", .saturation, .tube),
            ("ValhallaFutureVerb", "Valhalla DSP, LLC", .reverb, .modern),
            ("ValhallaVintageVerb", "Valhalla DSP, LLC", .reverb, .vintage),
            ("Pro-C 3", "FabFilter", .compressor, .clean),
            ("UAD Bermuda Triangle", "Universal Audio", .saturation, .aggressive),
            ("UADx Capitol Mastering Compressor", "Universal Audio (UADx)", .compressor, .tube),
            ("UADx Vibe Analog Machines", "Universal Audio (UADx)", .saturation, .tape),
            ("Ozone 12 Vintage EQ", "iZotope", .eq, .passive),
            ("Neutron 5 Sculptor", "iZotope", .eq, .dynamic),
            ("Nectar 5 Serial Compressor", "iZotope", .compressor, .opto),
        ]
        for item in cases {
            let result = PluginClassifier.classify(plugin(item.name, vendor: item.vendor), knowledge: .bundled)
            #expect(result.categories.contains(item.category), "\(item.name): \(result.categories)")
            #expect(result.character.contains(item.character), "\(item.name): \(result.character)")
        }
    }
}

struct UniversalAudioKnowledgeTests {
    private func classified(_ name: String) -> Plugin {
        PluginClassifier.classify(plugin(name, vendor: "Universal Audio"), knowledge: .bundled)
    }

    @Test func pultecsEmulateTheirOwnUnit() {
        #expect(classified("UAD Pultec EQP-1A Legacy").emulates == ["Pultec EQP-1A"])
        #expect(classified("UAD Pultec MEQ-5").emulates == ["Pultec MEQ-5"])
        #expect(classified("UAD Pultec HLF-3C").emulates == ["Pultec HLF-3C"])
        #expect(!classified("UAD Pultec HLF-3C").character.contains(.tube))
        #expect(classified("UAD Pultec-Pro Legacy").emulates == ["Pultec EQP-1A", "Pultec MEQ-5"])
    }

    @Test func nameKeywordsDoNotAddToAnEntrysCharacter() {
        #expect(classified("UAD Precision Enhancer Hz").character == [.warm])
        #expect(classified("UAD Precision Enhancer kHz").character == [.bright])
    }

    @Test func pluginsInheritWhatTheirHardwareIsGoodFor() {
        #expect(classified("UAD Brigade Chorus").goodFor == ["chorus"]) // through the CE-1 it emulates
        #expect(classified("UAD Roland Dimension D").goodFor == ["chorus"])
    }

    @Test func ampRoomsAreNotRooms() {
        let amp = classified("UAD Softube Metal Amp Room")
        #expect(amp.categories == [.amp])
        #expect(!amp.character.contains(.room))
    }
}

struct PluginEditsFileTests {
    @Test func roundTripsAndDropsEmptyEdits() throws {
        let file = PluginEditsFile(url: FileManager.default.temporaryDirectory.appending(path: "PluginFinderTests-\(UUID().uuidString)/Edits.json"))
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }

        #expect(try file.load().isEmpty)
        let edits = ["a": PluginEdits(categories: [.eq], tags: ["drums"]), "b": PluginEdits()]
        try file.save(edits)
        #expect(try file.load() == ["a": PluginEdits(categories: [.eq], tags: ["drums"])])
    }

    @Test func skipsValuesThisVersionDoesNotKnow() throws {
        let json = #"{ "a": { "categories": ["eq", "teleporter"], "character": ["warm", "sparkly"], "tags": [] } }"#
        let edits = try JSONDecoder().decode([String: PluginEdits].self, from: Data(json.utf8))
        #expect(edits["a"] == PluginEdits(categories: [.eq], character: [.warm]))
    }
}
