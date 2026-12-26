import Testing
@testable import PluginFinder

struct AskChainTests {
    private func plugin(_ name: String, _ category: PluginCategory, _ character: [PluginCharacter] = [], vendor: String = "Maker") -> Plugin {
        var plugin = Plugin(id: name, name: name, vendor: vendor, version: nil, formats: [.au], tags: [], kind: .effect, locations: [])
        plugin.categories = [category]
        plugin.character = character
        return plugin
    }

    private var catalog: PluginCatalog {
        PluginCatalog(plugins: [
            plugin("Clean EQ", .eq, [.clean, .dynamic]), plugin("Old EQ", .eq, [.vintage, .tube]),
            plugin("Opto Comp", .compressor, [.opto, .smooth, .vintage]), plugin("Zephyr Comp", .compressor, [.clean, .punchy]),
            plugin("Esser", .deEsser), plugin("Tape", .saturation, [.tape, .vintage]), plugin("Plate", .reverb, [.plate, .vintage]),
        ])
    }

    private func chain(_ question: String, suggestsNotInstalled: Bool = false) -> [String]? {
        AskChain.build(for: AskFallback.interpret(question), catalog: catalog, suggestsNotInstalled: suggestsNotInstalled)?
            .steps.map(\.plugin.name)
    }

    @Test func picksThePluginsInSignalOrder() {
        // The corrective EQ stays clean although the chain is vintage.
        #expect(chain("vintage vocal chain") == ["Clean EQ", "Opto Comp", "Esser", "Tape", "Plate"])
    }

    @Test func namedPluginsWin() {
        #expect(chain("vocal chain with the zephyr")?.contains("Zephyr Comp") == true)
    }

    @Test func namedHardwareOnlyFillsStepsItCanDo() {
        var strip = plugin("Strip", .channelStrip, [.tube])
        strip.categories = [.channelStrip, .preamp]
        strip.emulates = ["UA 610", "UREI 1176"]
        var fet = plugin("Blue Stripe", .compressor, [.fet])
        fet.emulates = ["UREI 1176"]
        let catalog = PluginCatalog(plugins: [strip, plugin("Iron", .preamp, [.transformer, .warm]), fet])
        let chain = AskChain.build(for: AskFallback.interpret("record a vocal with an 1176"), catalog: catalog, suggestsNotInstalled: false)
        #expect(chain?.steps.prefix(2).map(\.plugin.name) == ["Iron", "Blue Stripe"])
    }

    @Test func suggestsAPreampForRecordingButNotForMixing() {
        #expect(chain("vocal recording", suggestsNotInstalled: true)?.count == 4)
        #expect(chain("vocal recording")?.count == 3)
        #expect(chain("vintage vocal chain", suggestsNotInstalled: true)?.count == 5)
    }

    @Test func leavesOutOrSuggestsStepsWithNothingInstalled() {
        #expect(chain("drum bus chain") == ["Clean EQ", "Zephyr Comp", "Tape"]) // no transient shaper
        #expect(chain("drum bus chain", suggestsNotInstalled: true)?.count == 4)
    }

    @Test func onlyChainQuestionsGetChains() {
        #expect(chain("fix a muddy vocal") == nil)
        #expect(!AskChain.isAsked(for: AskFallback.interpret("side chain compressor for vocals")))
        #expect(!AskChain.isAsked(for: AskFallback.interpret("sidechain compressor")))
        #expect(chain("a nice chain") == nil) // doesn't say what for
    }

    @Test func recipesNeverRepeatAPlugin() {
        #expect(!KnowledgeBase.bundled.recipes.isEmpty)
        for recipe in KnowledgeBase.bundled.recipes {
            #expect(recipe.steps.count >= 3)
            let names = chain("\(recipe.words[0]) chain") ?? []
            #expect(!names.isEmpty && Set(names).count == names.count, "\(recipe.title)")
        }
    }

    @MainActor @Test func answersWithoutAModelOrAKey() {
        let ask = AskModel(lookUpKey: { Issue.record("read the key"); return .missing })
        ask.ask("vintage vocal chain", plugins: catalog.plugins)
        #expect(ask.phase == .done)
        #expect(ask.plugins.count == 5)
        #expect(ask.reason(for: ask.plugins[0]) == "1. Cut rumble and mud")
        ask.ask("a nice chain", plugins: catalog.plugins)
        #expect(ask.phase == .failed(AskChain.unclear))
    }
}
