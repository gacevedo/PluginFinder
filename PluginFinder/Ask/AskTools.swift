import Foundation
import FoundationModels
import Synchronization

/// Tool calls left for one question. The on-device model has a 4,096-token context, and a model
/// that keeps searching fills it before answering, so after a few calls the tools tell it to answer.
nonisolated final class ToolBudget: Sendable {
    private let remaining: Mutex<Int>

    init(calls: Int) { remaining = Mutex(calls) }

    /// Takes one call; false when none are left.
    func spend() -> Bool {
        remaining.withLock { count in
            guard count > 0 else { return false }
            count -= 1
            return true
        }
    }

    static let exhausted = "No more searches. Answer now with the plugins already found."
}

/// Finds installed plugins for a category and character. The text it returns comes from
/// PluginCatalog, which is tested without the model.
nonisolated struct SearchPluginsTool: Tool {
    let catalog: PluginCatalog
    let budget: ToolBudget

    let name = "searchPlugins"
    let description = "Finds installed plugins by category and character. Each line starts with the plugin's ref."

    @Generable
    struct Arguments {
        @Guide(description: "What the plugin does, or any", .anyOf(["any"] + PluginCategory.allCases.map(\.rawValue)))
        var category: String

        // Free text rather than a list of allowed values: listing all of PluginCharacter costs
        // hundreds of tokens of context. PluginCharacter(modelValue:) reads it leniently.
        @Guide(description: "Up to 3 sound traits such as vintage, clean, warm, tape, tube, opto, plate; can be empty", .maximumCount(3))
        var character: [String]

        @Guide(description: "Words to match in names or modeled hardware, such as 1176; usually empty")
        var words: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        guard budget.spend() else { return ToolBudget.exhausted }
        return catalog.searchReport(category: arguments.category, character: arguments.character, words: arguments.words, limit: 8)
    }
}

/// What the model answers with: up to five installed plugins, best fit first.
@Generable
nonisolated struct GeneratedSuggestions {
    @Guide(description: "Refs of the plugins that fit the request, exactly as listed (such as p12), best fit first", .maximumCount(5))
    var refs: [String]
}
