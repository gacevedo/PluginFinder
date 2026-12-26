import Testing
@testable import PluginFinder

extension AskEval.Case: CustomTestStringConvertible {
    public var testDescription: String { "\(question) (\(inventory.rawValue))" }
}

extension AskEval.ChainCase: CustomTestStringConvertible {
    public var testDescription: String { "\(question) (\(inventory.rawValue))" }
}

/// Grades the answers code picks, without a model. See AskEval.
struct AskEvalTests {
    @Test(arguments: AskEval.cases) func answers(_ item: AskEval.Case) {
        let answer = AskEval.codeAnswer(item.question, catalog: PluginCatalog(plugins: item.inventory.plugins))
        let problems = item.problems(with: answer)
        #expect(problems.isEmpty, "\(item.question): \(problems.joined(separator: "; ")). Answer: \(answer.joined(separator: ", "))")
    }

    @Test(arguments: AskEval.chains) func chains(_ item: AskEval.ChainCase) {
        let chain = AskChain.build(for: AskFallback.interpret(item.question), catalog: PluginCatalog(plugins: item.inventory.plugins))
        let names = chain?.steps.map(\.plugin.name) ?? []
        #expect(names.count == item.steps.count && zip(names, item.steps).allSatisfy { $1.contains($0) },
                "\(item.question): \(names.joined(separator: ", "))")
    }

    /// Whatever is being mastered, "mastering" decides the chain. A podcast is the exception: its chain ends in a limiter.
    @Test func masteringASourceIsMastering() throws {
        let master = try #require(KnowledgeBase.bundled.recipes.first { $0.words.contains("mastering") })
        let catalog = PluginCatalog(plugins: AskEval.Inventory.studio.plugins)
        for source in Set(KnowledgeBase.bundled.recipes.flatMap(\.words)) where source != "podcast" && source != "voice over" {
            let chain = AskChain.build(for: AskFallback.interpret("mastering chain for a \(source) track"), catalog: catalog)
            #expect(chain?.title == master.title, "\(source)")
        }
    }

    /// Whatever is installed, a master never gets a guitar amp, an opto compressor or a distortion.
    @Test(arguments: [AskEval.Inventory.studio, .starter]) func mastersStayClean(_ inventory: AskEval.Inventory) {
        for character in PluginCharacter.allCases where ![.opto, .fet, .multiband, .digital, .aggressive].contains(character) {
            let reading = AskFallback.interpret("\(character.displayName) mastering chain")
            for step in AskChain.build(for: reading, catalog: PluginCatalog(plugins: inventory.plugins))?.steps ?? [] {
                #expect(!step.plugin.categories.contains(.amp) && !step.plugin.character.contains(.opto), "\(character): \(step.plugin.name)")
                #expect(step.plugin.name != "AUDistortion", "\(character)")
            }
        }
    }

    @Test(arguments: AskEval.notChains) func notAChain(_ question: String) {
        let chain = AskChain.build(for: AskFallback.interpret(question), catalog: PluginCatalog(plugins: AskEval.Inventory.studio.plugins))
        #expect(chain == nil, "\(question): \(chain?.title ?? "")")
    }

    @Test(arguments: AskEval.alternatives) func alternatives(_ item: AskEval.Case) throws {
        let plugins = item.inventory.plugins
        let read = try #require(PluginAlternatives.read(item.question, installed: plugins))
        let answer = PluginAlternatives.find(for: read.source, character: read.character, installed: plugins).installed.map(\.name)
        let problems = item.problems(with: answer)
        #expect(problems.isEmpty, "\(item.question): \(problems.joined(separator: "; ")). Answer: \(answer.joined(separator: ", "))")
    }

    /// A misspelled name in an expectation would fail for no reason, or never fail.
    @Test func expectationsNamePluginsInTheInventory() {
        for item in AskEval.cases + AskEval.alternatives {
            let unknown = item.first.union(item.includes).union(item.excludes).subtracting(item.inventory.plugins.map(\.name))
            #expect(unknown.isEmpty, "\(item.question): \(unknown)")
        }
        for item in AskEval.chains {
            let unknown = Set(item.steps.joined()).subtracting(item.inventory.plugins.map(\.name))
            #expect(unknown.isEmpty, "\(item.question): \(unknown)")
        }
    }

    @Test(arguments: [AskEval.Inventory.studio, .starter]) func everyPluginHasACategory(_ inventory: AskEval.Inventory) {
        for plugin in inventory.plugins { #expect(!plugin.categories.isEmpty, "\(plugin.name)") }
    }
}
