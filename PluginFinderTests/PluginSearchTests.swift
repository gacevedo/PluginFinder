import Testing
@testable import PluginFinder

struct PluginSearchTests {
    private func plugin(_ name: String, _ vendor: String?, _ formats: [PluginFormat] = [.au], tags: [String] = []) -> Plugin {
        Plugin(id: name, name: name, vendor: vendor, version: nil, formats: formats, tags: tags, kind: .effect, locations: [])
    }

    private var library: [Plugin] {
        [
            plugin("Pro-Q 3", "FabFilter", [.au, .vst3], tags: ["EQ"]),
            plugin("Pro-C 2", "FabFilter", [.au], tags: ["Dynamics"]),
            plugin("CLA-76", "Waves", [.vst3], tags: ["Dynamics"]),
            plugin("Decapitator", "Soundtoys", [.aax]),
            plugin("Équilibre", "Eventide", [.clap]),
        ]
    }

    @Test func emptyQueryReturnsEverything() {
        #expect(PluginSearch.results(for: "  ", in: library).count == library.count)
    }

    @Test func namePrefixRanksAboveVendorMatch() {
        let results = PluginSearch.results(for: "pro", in: library).map(\.name)
        #expect(results == ["Pro-C 2", "Pro-Q 3"])
    }

    @Test func nameMatchesNeedTheName() {
        func names(_ query: String) -> [String] { PluginSearch.nameMatches(for: query, in: library).map(\.name) }
        #expect(names("proq") == ["Pro-Q 3"])
        #expect(names("fabfilter pro") == ["Pro-C 2", "Pro-Q 3"])
        #expect(names("fabfilter").isEmpty)
        #expect(names("dynamics").isEmpty)
        #expect(names("pro for vocals").isEmpty)
        #expect(names("p").isEmpty)
        #expect(names(" ").isEmpty)
    }

    @Test func ignoresPunctuationAndCase() {
        #expect(PluginSearch.results(for: "proq", in: library).map(\.name) == ["Pro-Q 3"])
        #expect(PluginSearch.results(for: "Pro-Q", in: library).map(\.name) == ["Pro-Q 3"])
        #expect(PluginSearch.results(for: "cla76", in: library).map(\.name) == ["CLA-76"])
    }

    @Test func everyWordMustMatch() {
        #expect(PluginSearch.results(for: "fabfilter dynamics", in: library).map(\.name) == ["Pro-C 2"])
        #expect(PluginSearch.results(for: "waves vst3", in: library).map(\.name) == ["CLA-76"])
        #expect(PluginSearch.results(for: "waves aax", in: library).isEmpty)
    }

    @Test func ignoresDiacritics() {
        #expect(PluginSearch.results(for: "equi", in: library).map(\.name) == ["Équilibre"])
    }

    private var classified: [Plugin] {
        var la2a = plugin("LA-2A Silver", "Universal Audio")
        la2a.categories = [.compressor]
        la2a.character = [.opto, .tube, .vintage]
        la2a.emulates = ["Teletronix LA-2A"]
        var cla2a = plugin("CLA-2A", "Waves")
        cla2a.categories = [.compressor]
        cla2a.character = [.opto, .vintage]
        cla2a.emulates = ["Teletronix LA-2A"]
        var proC = plugin("Pro-C 2", "FabFilter")
        proC.categories = [.compressor]
        proC.character = [.clean]
        var plate = plugin("Pure Plate", "Universal Audio")
        plate.categories = [.reverb]
        plate.character = [.plate, .vintage]
        plate.userTags = ["snare"]
        return [la2a, cla2a, proC, plate]
    }

    @Test func matchesCategoryCharacterHardwareAndUserTags() {
        #expect(PluginSearch.results(for: "vintage comp", in: classified).map(\.name) == ["CLA-2A", "LA-2A Silver"])
        #expect(PluginSearch.results(for: "verb", in: classified).map(\.name) == ["Pure Plate"])
        #expect(PluginSearch.results(for: "teletronix", in: classified).map(\.name) == ["CLA-2A", "LA-2A Silver"])
        #expect(PluginSearch.results(for: "la-2a", in: classified).map(\.name) == ["LA-2A Silver", "CLA-2A"])
        #expect(PluginSearch.results(for: "snare", in: classified).map(\.name) == ["Pure Plate"])
    }

    @Test func filterNeedsCategoryAndEveryCharacter() {
        let opto = PluginFilter(category: .compressor, character: [.opto])
        #expect(PluginSearch.results(for: "", in: classified, filter: opto).map(\.name) == ["LA-2A Silver", "CLA-2A"])
        let tubeOpto = PluginFilter(category: .compressor, character: [.opto, .tube])
        #expect(PluginSearch.results(for: "", in: classified, filter: tubeOpto).map(\.name) == ["LA-2A Silver"])
        let vintage = PluginFilter(character: [.vintage])
        #expect(PluginSearch.results(for: "pure", in: classified, filter: vintage).map(\.name) == ["Pure Plate"])
        #expect(PluginSearch.results(for: "", in: classified, filter: PluginFilter(category: .eq)).isEmpty)
    }

    @Test func respectsLimit() {
        #expect(PluginSearch.results(for: "", in: library, limit: 2).count == 2)
    }
}
