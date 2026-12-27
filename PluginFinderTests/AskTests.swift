import Testing
@testable import PluginFinder

struct AskTests {
    private func plugin(
        _ name: String, _ vendor: String, _ categories: [PluginCategory], _ character: [PluginCharacter] = [],
        emulates: [String] = [], presets: [String] = []
    ) -> Plugin {
        var plugin = Plugin(id: "\(vendor)|\(name)", name: name, vendor: vendor, version: nil, formats: [.au, .vst3],
                            tags: [], kind: .effect, locations: [])
        plugin.categories = categories
        plugin.character = character
        plugin.emulates = emulates
        plugin.presetNames = presets
        return plugin
    }

    private var library: [Plugin] {
        [
            plugin("Pro-C 2", "FabFilter", [.compressor], [.clean, .modern]),
            plugin("CLA-2A", "Waves", [.compressor], [.opto, .vintage, .colored], emulates: ["Teletronix LA-2A"]),
            plugin("CLA-76", "Waves", [.compressor], [.fet, .vintage, .aggressive], emulates: ["UREI 1176"],
                   presets: (1...15).map { "Preset \($0)" }),
            plugin("Decapitator", "Soundtoys", [.saturation], [.analog, .colored, .aggressive]),
            plugin("ValhallaRoom", "Valhalla DSP", [.reverb], [.room, .modern]),
        ]
    }

    private var catalog: PluginCatalog { PluginCatalog(plugins: library) }

    // MARK: - Keyword reading and fallback

    @Test func readsCategoryAndCharacterFromAQuestion() {
        let reading = AskFallback.interpret("compress vocal with vintage color")
        #expect(reading.category == .compressor)
        #expect(reading.character.first == .vintage)
        #expect(reading.character.contains(.colored))
    }

    @Test func readsStemsAndSynonyms() {
        #expect(AskFallback.interpret("some big verbs on drums").category == .reverb)
        #expect(AskFallback.interpret("add warmth with tape").character == [.warm, .tape])
        #expect(AskFallback.interpret("tame sibilance").category == .deEsser)
        #expect(AskFallback.interpret("hello there friend").isEmpty)
    }

    @Test func firstCategoryWordWins() {
        // "color" is also a saturation word, but the question is about compression.
        #expect(AskFallback.interpret("compressor with color").category == .compressor)
        #expect(AskFallback.interpret("add color to vocals").category == .saturation)
    }

    @Test func problemWordsAndSpacesImplyACategory() {
        #expect(AskFallback.interpret("my mix sounds muddy in the low mids").category == .eq)
        #expect(AskFallback.interpret("fatten up a thin bass").category == .saturation)
        #expect(AskFallback.interpret("tame harsh s sounds on a vocal").category == .deEsser)
        #expect(AskFallback.interpret("make drums sound like they're in a small room").category == .reverb)
    }

    @Test func guitarIsMaterialNotAnAmp() {
        let reading = AskFallback.interpret("a big shimmering ambient space for a guitar")
        #expect(reading.category == .reverb)
        #expect(reading.character == [.shimmer])
        #expect(AskFallback.interpret("guitar amp with crunch").category == .amp)
    }

    @Test func instrumentsAreTheMaterialUnlessNothingElseIsNamed() {
        #expect(AskFallback.interpret("compress drums").category == .compressor)
        #expect(AskFallback.interpret("a warm synth for pads").category == .synth)
    }

    @Test func fallbackRequiresTheCharacterAskedFor() {
        // Only CLA-2A is both vintage and colored.
        #expect(AskFallback.results(for: "compress vocal with vintage color", in: library).map(\.name) == ["CLA-2A"])
        // Nothing is both vintage and clean: those with either, more first.
        #expect(AskFallback.results(for: "clean vintage compressor", in: library).map(\.name) == ["CLA-2A", "CLA-76", "Pro-C 2"])
    }

    @Test func characterRequirementRelaxesStepByStep() {
        let items: [[PluginCharacter]] = [[.vintage, .warm], [.vintage], [.clean]]
        #expect(AskFallback.requiringCharacter([.vintage, .warm], in: items) { $0 } == [[.vintage, .warm]])
        #expect(AskFallback.requiringCharacter([.vintage, .tape], in: items) { $0 } == [[.vintage, .warm], [.vintage]])
        #expect(AskFallback.requiringCharacter([.tape], in: items) { $0 } == items)
        #expect(AskFallback.requiringCharacter([], in: items) { $0 } == items)
    }

    @Test func questionsWithNothingToGoOnAreNotRecognized() {
        #expect(!catalog.recognizes(AskFallback.interpret("testing")))
        #expect(!catalog.recognizes(AskFallback.interpret("hello there")))
        #expect(catalog.recognizes(AskFallback.interpret("something like an 1176"))) // modeled hardware
        #expect(catalog.recognizes(AskFallback.interpret("anything from soundtoys"))) // vendor
        #expect(catalog.recognizes(AskFallback.interpret("muddy vocal"))) // problem word
        #expect(catalog.recognizes(AskFallback.interpret("something warm"))) // character
    }

    @Test func fallbackFindsEmulatedHardware() {
        #expect(AskFallback.results(for: "something like an 1176", in: library).map(\.name) == ["CLA-76"])
        // "leveling" implies a compressor; the LA-2A emulation ranks first among them.
        #expect(AskFallback.results(for: "la-2a style leveling", in: library).map(\.name) == ["CLA-2A", "CLA-76", "Pro-C 2"])
    }

    @Test func fallbackIsEmptyWithoutKeywords() {
        #expect(AskFallback.results(for: "make it better please", in: library).isEmpty)
    }

    // MARK: - Tools

    @Test func searchFiltersByCategoryAndRanksByCharacter() {
        let found = catalog.search(category: .compressor, character: [.vintage, .opto], words: "", limit: 10)
        #expect(found.map(\.plugin.name) == ["CLA-2A", "CLA-76", "Pro-C 2"])
        #expect(found.first?.ref == "p2")
    }

    @Test func searchWithCharacterOnlyKeepsPluginsThatHaveIt() {
        let found = catalog.search(category: nil, character: [.aggressive], words: "", limit: 10)
        #expect(found.map(\.plugin.name) == ["CLA-76", "Decapitator"])
    }

    @Test func searchWordsNarrowButNeverEmptyTheList() {
        #expect(catalog.search(category: .compressor, character: [], words: "1176", limit: 10).map(\.plugin.name) == ["CLA-76"])
        #expect(catalog.search(category: .compressor, character: [], words: "vocal", limit: 10).count == 3)
    }

    @Test func searchWithAnUninstalledCategoryFallsBackToCharacter() {
        let found = catalog.search(category: .drums, character: [.room], words: "", limit: 10)
        #expect(found.map(\.plugin.name) == ["ValhallaRoom"])
        #expect(catalog.search(category: .drums, character: [], words: "", limit: 10).isEmpty)
    }

    @Test func searchRespectsLimit() {
        #expect(catalog.search(category: nil, character: [], words: "", limit: 2).count == 2)
    }

    @Test func searchReportReadsModelSpellings() {
        let report = catalog.searchReport(category: "Compressor", character: ["Opto"], words: "", limit: 10)
        #expect(report.hasPrefix("p2: CLA-2A by Waves; Compressor; character: opto, vintage, colored; models Teletronix LA-2A"))
        #expect(catalog.searchReport(category: "any", character: ["room"], words: "", limit: 10).hasPrefix("p5: ValhallaRoom"))
        #expect(catalog.searchReport(category: "deEsser", character: [], words: "", limit: 10).hasPrefix("No installed plugins"))
    }

    @Test func summaryIncludesUserTags() {
        var plugin = library[0]
        plugin.userTags = ["vocal bus"]
        #expect(PluginCatalog.summaryLine(ref: "p1", plugin: plugin).hasSuffix("; tags: vocal bus"))
    }

    @Test func uninstalledCategoryWithWordsSearchesEverything() {
        #expect(catalog.search(category: .drums, character: [], words: "1176", limit: 10).map(\.plugin.name) == ["CLA-76"])
    }

    // MARK: - Resolving the model's answer

    @Test func dropsUnknownDuplicateAndUnfinishedRefs() {
        let refs = [
            "p2",
            "p42",
            "p2",
            "p", // still streaming
            "P3",
        ]
        let suggestions = AskResolver.resolve(refs, in: catalog)
        #expect(suggestions.map(\.plugin.name) == ["CLA-2A", "CLA-76"])
    }

    // MARK: - Answer plan

    @Test func keywordCategoryGetsCodePickedCandidates() {
        let plan = AskEngine.plan(for: "compress vocal with vintage color", catalog: catalog)
        #expect(plan.directPrompt?.contains("Candidates (Compressor plugins with vintage, colored character):\np2: CLA-2A") == true)
        #expect(plan.directPrompt?.contains("Decapitator") == false)
        #expect(plan.constraints.category == .compressor)
        #expect(plan.constraints.refs == ["p2"])
    }

    @Test func namedHardwareGetsThosePlugins() {
        let plan = AskEngine.plan(for: "something like an 1176 for drums", catalog: catalog)
        #expect(plan.directPrompt?.contains("Candidates (plugins named in the request):\np3: CLA-76") == true)
        #expect(!plan.toolPrompt.contains("hint")) // drums are the material, not the category
        #expect(plan.constraints.refs == ["p3"])
        #expect(AskEngine.plan(for: "anything by soundtoys", catalog: catalog).constraints.refs == ["p4"])
    }

    @MainActor @Test func aMakersNameListsEverythingByThatMaker() {
        let names = ["Pro-C 3", "Pro-DS", "Pro-L 2", "Pro-MB", "Pro-Q 4", "Pro-R 2", "Timeless 3"]
        let plugins = names.map { plugin($0, "FabFilter", [.eq]) } + library.filter { $0.vendor != "FabFilter" }
            + [plugin("Tape One", "Warm Audio", [.saturation], [.warm])]
        let ask = AskModel(lookUpKey: { Issue.record("read the key"); return .missing })
        for question in ["Fabfilter", " FabFilter ", "fabf"] {
            ask.ask(question, plugins: plugins)
            #expect(ask.phase == .done)
            #expect(ask.suggestions.map(\.plugin.name) == names, "\(question)")
        }
        // Anything more than a maker's name is still a question to rank.
        let catalog = PluginCatalog(plugins: plugins)
        for question in ["fabfilter eq", "warm", "1176", "anything by fabfilter"] {
            #expect(catalog.byMaker(question, reading: AskFallback.interpret(question)) == nil, "\(question)")
        }
    }

    @Test func characterOnlyQuestionsGetPluginsWithThatCharacter() {
        let plan = AskEngine.plan(for: "something aggressive", catalog: catalog)
        #expect(plan.directPrompt?.contains("Candidates (plugins with aggressive character):") == true)
        #expect(plan.constraints.refs == ["p3", "p4"]) // CLA-76, Decapitator
        #expect(catalog.characterMatches(for: AskFallback.interpret("something tape"), limit: 10).isEmpty)
    }

    @Test func uninstalledKeywordCategoryFallsBackToTheTool() {
        let plan = AskEngine.plan(for: "tame sibilance", catalog: catalog) // no de-esser in the library
        #expect(plan.directPrompt == nil)
        #expect(plan.toolPrompt.contains("Keyword hint: category deEsser"))
    }

    @Test func candidatesPreferCharacterWordsAndMainCategory() {
        var strip = plugin("Channel One", "Acme", [.channelStrip, .eq], [.console])
        strip.id = "strip"
        var proQ = plugin("Pro-Q 3", "FabFilter", [.eq], [.clean])
        proQ.id = "proq"
        let appleEQ = plugin("AUNBandEQ", "Apple", [.eq])
        let pultec = plugin("Pultec EQP-1A", "Universal Audio", [.eq], [.vintage, .tube], emulates: ["Pultec EQP-1A"])
        let catalog = PluginCatalog(plugins: [appleEQ, strip, proQ, pultec] + library)

        let muddy = catalog.candidates(for: AskFallback.interpret("fix muddy vocal"), limit: 10).map(\.plugin.name)
        #expect(muddy == ["Pro-Q 3", "Pultec EQP-1A", "AUNBandEQ", "Channel One"])
        let vintage = catalog.candidates(for: AskFallback.interpret("vintage eq for air"), limit: 10).map(\.plugin.name)
        #expect(vintage == ["Pultec EQP-1A"])
        let pultecByName = catalog.candidates(for: AskFallback.interpret("eq like a pultec"), limit: 1).map(\.plugin.name)
        #expect(pultecByName == ["Pultec EQP-1A"])
    }

    @Test func candidateHeadingSaysWhatWasRelaxed() {
        let clean = library[0], cla2a = library[1], cla76 = library[2]
        #expect(AskEngine.candidateHeading(.compressor, [], [clean]) == "Compressor plugins")
        #expect(AskEngine.candidateHeading(.compressor, [.vintage], [cla2a, cla76]) == "Compressor plugins with vintage character")
        #expect(AskEngine.candidateHeading(.compressor, [.tape], [clean]) == "Compressor plugins; none installed has tape character")
        #expect(AskEngine.candidateHeading(.compressor, [.opto, .fet], [cla2a, cla76])
                == "Compressor plugins; none installed has all of opto, fet, these have some")
    }

    @Test func shortAnswersAreFilledFromTheCodeRanking() {
        let pick = AskResolver.resolve(["p3"], in: catalog)
        let filled = AskEngine.filled(pick, ranked: ["p2", "p3", "p1", "p99"], catalog: catalog)
        #expect(filled.map(\.plugin.name) == ["CLA-76", "CLA-2A", "Pro-C 2"])
        #expect(AskEngine.filled([], ranked: ["p1", "p2", "p3", "p4", "p5", "p1"], catalog: catalog).count == 5)
        #expect(AskEngine.plan(for: "compress vocal", catalog: catalog).ranked == ["p2", "p3", "p1"]) // ties by name
    }

    @Test func familiesGroupVersionsAndEditions() {
        func key(_ name: String, _ vendor: String = "UA", emulates: [String] = []) -> String {
            PluginFamily.key(plugin(name, vendor, [.eq], emulates: emulates))
        }
        #expect(Set(["UAD bx_digital V2", "UAD bx_digital V2 Mono", "UAD bx_digital V3", "UAD bx_digital V3 mix"].map { key($0) }).count == 1)
        #expect(key("UAD Neve 1073") == key("UAD Neve 1073SE Legacy"))
        #expect(key("UAD Neve 1073") != key("UAD Neve 1081"))
        #expect(key("Pro-Q 3", "FabFilter") == key("Pro-Q 4", "FabFilter"))
        #expect(key("Pro-Q 4", "FabFilter") != key("Pro-L 2", "FabFilter"))
        #expect(key("UAD API 550A", emulates: ["API 550/560"]) == key("UAD API 560", emulates: ["API 550/560"]))
        #expect(key("CLA-2A", "Waves", emulates: ["Teletronix LA-2A"]) != key("LA-2A Gray", emulates: ["Teletronix LA-2A"]))
    }

    @Test func candidatesShowOnePluginPerFamily() {
        let eqs = ["UAD bx_digital V2 Mono", "UAD bx_digital V2", "UAD bx_digital V3 mix", "Pro-Q 4", "UAD Neve 1073SE Legacy", "UAD Neve 1073"]
            .map { plugin($0, $0.hasPrefix("UAD") ? "Universal Audio" : "FabFilter", [.eq]) }
        let found = PluginCatalog(plugins: eqs).candidates(for: AskFallback.interpret("fix muddy vocal"), limit: 12).map(\.plugin.name)
        #expect(found == ["Pro-Q 4", "UAD bx_digital V2", "UAD Neve 1073"])
    }

    // MARK: - Problem types

    @Test func bundledKnowledgeBaseHasProblems() {
        let problems = KnowledgeBase.bundled.problems
        #expect(problems.contains { $0.words.contains("muddy") && $0.category == .eq && $0.prefer.contains(.clean) })
        let words = problems.flatMap(\.words)
        #expect(Set(words).count == words.count) // a word names one problem
    }

    @Test func problemsSetCategoryAndPreference() {
        let muddy = AskFallback.interpret("Fix muddy vocal")
        #expect(muddy.category == .eq)
        #expect(muddy.prefer == [.clean, .digital, .linearPhase, .dynamic])
        #expect(AskFallback.interpret("add air to a vocal").prefer.first == .vintage)
        // The effect named wins, and a muddiness preference doesn't apply to compressors.
        let compress = AskFallback.interpret("compress a muddy vocal")
        #expect(compress.category == .compressor)
        #expect(compress.prefer.isEmpty)
    }

    @Test func problemPreferenceRanksButNeverExcludes() {
        let eqs = [
            plugin("Pultec EQP-1A", "Universal Audio", [.eq], [.vintage, .tube, .passive], emulates: ["Pultec EQP-1A"]),
            plugin("Cambridge", "Universal Audio", [.eq]),
            plugin("Pro-Q 4", "FabFilter", [.eq], [.clean, .modern, .linearPhase, .dynamic]),
        ]
        let catalog = PluginCatalog(plugins: eqs)
        let muddy = catalog.candidates(for: AskFallback.interpret("Fix muddy vocal"), limit: 10).map(\.plugin.name)
        #expect(muddy == ["Pro-Q 4", "Cambridge", "Pultec EQP-1A"])
        let air = catalog.candidates(for: AskFallback.interpret("add air to a vocal"), limit: 10).map(\.plugin.name)
        #expect(air == ["Pultec EQP-1A", "Cambridge", "Pro-Q 4"])
        #expect(AskFallback.results(for: "Fix muddy vocal", in: eqs).map(\.name) == ["Pro-Q 4", "Cambridge", "Pultec EQP-1A"])
        // An explicit character still wins over the problem's preference.
        #expect(catalog.candidates(for: AskFallback.interpret("vintage eq for a muddy vocal"), limit: 10).map(\.plugin.name) == ["Pultec EQP-1A"])
    }

    @Test func pluginsKnownForTheJobComeFirst() {
        var chorus = plugin("Brigade Chorus", "Universal Audio", [.modulation, .stereo])
        chorus.goodFor = ["chorus"]
        var focus = plugin("Low Focus", "Acme", [.eq])
        focus.goodFor = ["low end"]
        let catalog = PluginCatalog(plugins: [plugin("ADA Flanger", "Universal Audio", [.modulation]), chorus,
                                              plugin("Alpha EQ", "Acme", [.eq], [.dynamic]), focus])
        func first(_ question: String) -> String? {
            catalog.candidates(for: AskFallback.interpret(question), limit: 5).first?.plugin.name
        }
        #expect(first("wide chorus for guitar") == "Brigade Chorus")
        #expect(first("tighten the low end") == "Low Focus")
        #expect(!AskFallback.interpret("end on a low note").asksFor(focus))
    }

    @Test func pluginsKnownForMoreOfTheJobLead() {
        var one = plugin("Alpha", "Acme", [.transient])
        one.goodFor = ["punch"]
        var both = plugin("Beta", "Acme", [.transient])
        both.goodFor = ["punch", "over-compressed"]
        let plan = AskEngine.plan(for: "restore punch to an over-compressed mix", catalog: PluginCatalog(plugins: [one, both]))
        #expect(plan.ranked == ["p2", "p1"])
        #expect(plan.known == ["p2"])
    }

    @Test func theOnDeviceModelIsNotOfferedLesserAppleUnits() {
        let catalog = PluginCatalog(plugins: [plugin("AUPeakLimiter", "Apple", [.limiter]), plugin("Pro-L 2", "FabFilter", [.limiter])])
        let plan = AskEngine.plan(for: "limiter", catalog: catalog)
        #expect(plan.onDeviceRefs == ["p2"])
        #expect(plan.ranked == ["p2", "p1"]) // still fills out the answer
        // An Apple unit that fits better stays.
        let better = PluginCatalog(plugins: [plugin("AUParametricEQ", "Apple", [.eq], [.clean, .digital]), plugin("Old EQ", "Acme", [.eq])])
        #expect(AskEngine.plan(for: "fix a muddy vocal", catalog: better).onDeviceRefs == ["p1", "p2"])
    }

    @Test func readsEssAndBleed() {
        #expect(AskFallback.interpret("too much ess in the vocal").category == .deEsser)
        #expect(AskFallback.interpret("de-ess a vocal").category == .deEsser)
        #expect(AskFallback.interpret("stop drum bleed").category == .gate)
    }

    @Test func readsHarmoniesPunchAndLowEnd() {
        #expect(AskFallback.interpret("vocal harmonies").category == .pitch)
        #expect(AskFallback.interpret("tighten the low end").category == .eq)
        #expect(AskFallback.interpret("restore punch to an over-compressed mix").category == .transient)
        #expect(AskFallback.interpret("punchy compressor").category == .compressor)
        // A character on its own still isn't a problem.
        #expect(AskFallback.interpret("something punchy").category == nil)
        #expect(!AskFallback.interpret("widen the mix").words.contains("mix"))
    }

    @Test func suiteModulesDoNotCrowdOutEquallyGoodPlugins() {
        let all = ["Ozone 12 A", "Ozone 12 B", "Ozone 12 C", "Ozone 12 D"].map { plugin($0, "iZotope", [.eq]) }
            + [plugin("Pro-Q 4", "FabFilter", [.eq]), plugin("soothe3", "oeksound", [.eq])]
        let spread = PluginFamily.spreadingSuites(all, plugin: { $0 }, score: { _ in 1 }).map(\.name)
        #expect(spread == ["Ozone 12 A", "Ozone 12 B", "Pro-Q 4", "soothe3", "Ozone 12 C", "Ozone 12 D"])
        // Better-scoring modules keep their place.
        let ranked = PluginFamily.spreadingSuites(all, plugin: { $0 }, score: { $0.vendor == "iZotope" ? 2 : 1 }).map(\.name)
        #expect(ranked == all.map(\.name))
        #expect(PluginFamily.suite(plugin("Pro-Q 4", "FabFilter", [.eq])) == nil)
        #expect(PluginFamily.suite(plugin("UAD Neve 1073", "Universal Audio", [.eq])) == nil)
    }

    @Test func knownPluginsLeadTheModelsPicks() {
        let catalog = catalog // p1 Pro-C 2, p2 CLA-2A, p3 CLA-76, p4 Decapitator, p5 ValhallaRoom
        let picks = AskResolver.resolve(["p1", "p3"], in: catalog)
        func names(_ known: [String]) -> [String] {
            AskEngine.leading(picks, known: known, catalog: catalog).map(\.plugin.name)
        }
        #expect(names([]) == ["Pro-C 2", "CLA-76"])
        #expect(names(["p2", "p3"]) == ["CLA-76", "CLA-2A", "Pro-C 2"])
    }

    @Test func resolverReadsARefFromACopiedLine() {
        let found = AskResolver.resolve(["p2: CLA-2A by Waves; Compressor"], in: catalog)
        #expect(found.map(\.plugin.name) == ["CLA-2A"])
    }

    @Test func answerSchemaBuildsForFewCandidates() throws {
        _ = try AskEngine.schema(refs: ["p1"])
        _ = try AskEngine.schema(refs: (1...12).map { "p\($0)" })
    }

    @Test func aNameMatchComesBeforeEmulatedHardware() {
        let catalog = PluginCatalog(plugins: [
            plugin("LA-6176 Channel Strip", "Universal Audio", [.channelStrip], emulates: ["UREI 1176"]),
            plugin("UA 1176AE", "Universal Audio", [.compressor], emulates: ["UREI 1176"]),
        ])
        let found = catalog.namedMatches(for: AskFallback.interpret("1176"), limit: 5).map(\.plugin.name)
        #expect(found == ["UA 1176AE", "LA-6176 Channel Strip"])
    }

    @Test func showsOneOfAPluginsUADAndUADxVersions() {
        let (uad, uadx) = ("Universal Audio", "Universal Audio (UADx)")
        let catalog = PluginCatalog(plugins: [
            plugin("UAD Studer A800", uad, [.saturation], [.tape], emulates: ["Studer A800"]),
            plugin("UADx Studer A800 Tape Recorder", uadx, [.saturation], [.tape], emulates: ["Studer A800"]),
            plugin("UAD Pure Plate", uad, [.reverb], [.plate]),
            plugin("UADx Pure Plate Reverb", uadx, [.reverb], [.plate]),
            plugin("UAD UA 1176 Rev A", uad, [.compressor], emulates: ["UREI 1176"]),
            plugin("UAD UA 1176AE", uad, [.compressor], emulates: ["UREI 1176"]),
            plugin("UAD UA 1176 Legacy", uad, [.compressor], emulates: ["UREI 1176"]),
            plugin("UADx 1176 Rev A Compressor", uadx, [.compressor], emulates: ["UREI 1176"]),
        ])
        func candidates(_ question: String) -> [String] {
            catalog.candidates(for: AskFallback.interpret(question), limit: 5).map(\.plugin.name)
        }
        #expect(candidates("tape saturation") == ["UADx Studer A800 Tape Recorder"])
        #expect(candidates("plate reverb") == ["UADx Pure Plate Reverb"])
        // Different 1176 revisions stay when the question names the hardware.
        let named = catalog.namedMatches(for: AskFallback.interpret("1176"), limit: 5).map(\.plugin.name)
        #expect(named == ["UAD UA 1176AE", "UADx 1176 Rev A Compressor", "UAD UA 1176 Legacy"])
    }

    @Test func tremoloIsModulation() {
        #expect(AskFallback.interpret("add tremolo to a guitar").category == .modulation)
    }

    @Test func promptNamesTheProblemPreference() {
        let plan = AskEngine.plan(for: "glue the mix bus", catalog: catalog)
        #expect(plan.directPrompt?.contains("Compressor plugins; for this problem, prefer vca, console, punchy") == true)
    }

    @Test func resolverDropsPluginsOutsideTheCandidatesOrCategory() {
        let refs = [
            "p4",
            "p3",
            "P2",
        ]
        let byCategory = AskResolver.resolve(refs, in: catalog, constraints: .init(category: .compressor))
        #expect(byCategory.map(\.plugin.name) == ["CLA-76", "CLA-2A"])
        let byRefs = AskResolver.resolve(refs, in: catalog, constraints: .init(refs: ["p1", "p2"], category: .compressor))
        #expect(byRefs.map(\.plugin.name) == ["CLA-2A"])
    }
}
