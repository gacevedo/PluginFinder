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

    /// A misspelled name in an expectation would fail for no reason, or never fail.
    @Test func expectationsNamePluginsInTheInventory() {
        for item in AskEval.cases {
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
