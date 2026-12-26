import Testing
@testable import PluginFinder

struct AlternativesTests {
    private func plugin(_ name: String, _ vendor: String, _ category: PluginCategory = .compressor, _ character: [PluginCharacter] = [],
                        emulates: [String] = []) -> Plugin {
        var plugin = Plugin(id: "\(vendor) \(name)", name: name, vendor: vendor, version: nil, formats: [.au], tags: [], kind: .effect, locations: [])
        plugin.categories = [category]
        plugin.character = character
        plugin.emulates = emulates
        return plugin
    }

    private func source(_ question: String, _ plugins: [Plugin] = []) -> String? {
        PluginAlternatives.read(question, installed: plugins)?.source.name
    }

    @Test func readsWhatToReplace() {
        let plugins = [plugin("Zed 3", "Maker"), plugin("Zed 4", "Maker"), plugin("EchoThing", "Maker", .delay)]
        #expect(source("alternatives to Zed 3", plugins) == "Zed 3")
        #expect(source("Alternative to zed?", plugins) == "Zed 4") // the latest
        #expect(source("something similar to the echothing", plugins) == "EchoThing")
        #expect(source("maker zed alternatives", plugins) == "Zed 4")
        #expect(source("alternatives to fabfilter pro-q") == "Pro-Q") // not installed
        #expect(source("alternatives to Pro-Q 3") == "Pro-Q")
        #expect(source("alternatives to CLA-3A", [plugin("CLA-2A", "Waves")]) != "CLA-2A") // not a version of it
        #expect(source("plugins like an LA-2A")?.contains("LA-2A") == true)
    }

    @Test func otherQuestionsAreLeftAlone() {
        for question in ["fix a muddy vocal", "make drums sound like a small room", "something like tape for drums", "alternatives to my vocal chain",
                         "use Pro-Q instead of a compressor", "alternatives", "Pro-Q", "a compressor instead of Pro-Q to fix mud"] {
            #expect(source(question) == nil, "\(question)")
        }
    }

    @Test func leavesOutOtherVersionsAndPutsTheSameHardwareFirst() {
        let source = plugin("Opto A", "One", .compressor, [.vintage, .opto], emulates: ["LA-2A"])
        let plugins = [source, plugin("Opto A Legacy", "One", .compressor, [.vintage, .opto], emulates: ["LA-2A"]),
                       plugin("Alike", "Two", .compressor, [.vintage, .opto]), plugin("Same", "Three", .compressor, [], emulates: ["LA-2A"]),
                       plugin("Unlike", "Four", .compressor, [.clean]), plugin("Verb", "Five", .reverb, [.vintage, .opto])]
        let found = PluginAlternatives.find(for: source, installed: plugins, suggestsNotInstalled: false)
        #expect(found.installed.map(\.name) == ["Same", "Alike"])
        #expect(AskReason.text(for: found.installed[0], insteadOf: source) == "Also models LA-2A")
        #expect(AskReason.text(for: found.installed[1], insteadOf: source) == nil) // the card shows it
    }

    @Test func suggestsOnlyMissingPluginsThatAreClose() throws {
        let owned = plugin("Pro-Q 4", "FabFilter", .eq, [.clean, .linearPhase])
        let missing = PluginAlternatives.find(for: owned, installed: [owned]).notInstalled
        #expect(!missing.isEmpty && missing.count <= NotInstalled.limit)
        #expect(missing.allSatisfy { !$0.isInstalled && $0.categories.first == .eq && $0.vendor != "FabFilter" })
    }

    @MainActor @Test func answersWithoutAModelOrAKey() {
        let ask = AskModel(lookUpKey: { Issue.record("read the key"); return .missing })
        let plugins = [plugin("One", "A", .compressor, [.clean]), plugin("Two", "B", .compressor, [.clean])]
        ask.askAlternatives(to: plugins[0], plugins: plugins)
        #expect(ask.phase == .done)
        #expect(ask.question == "alternatives to One")
        #expect(ask.plugins.first?.name == "Two")
        #expect(WrapperAnswer(ask).note == "Alternatives to One.")
        ask.ask("vocal chain", plugins: plugins)
        #expect(ask.alternatives == nil && ask.chain != nil)
    }
}
