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

    @Test func respectsLimit() {
        #expect(PluginSearch.results(for: "", in: library, limit: 2).count == 2)
    }
}
