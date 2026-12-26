import Foundation
import FoundationModels

/// Whether the on-device model can answer, and if not, why in words the user can act on.
nonisolated enum AskAvailability: Equatable, Sendable {
    case available
    case unavailable(String)

    static var current: AskAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("Apple Intelligence is turned off. Turn it on in System Settings to ask in plain language.")
        case .unavailable(.modelNotReady):
            return .unavailable("The Apple Intelligence model is still downloading. Try again later.")
        case .unavailable(.deviceNotEligible):
            return .unavailable("This Mac doesn't support Apple Intelligence.")
        case .unavailable:
            return .unavailable("Apple Intelligence is unavailable.")
        }
    }
}

/// Answers a plain-language question with installed plugins on the on-device model.
///
/// When the question's keywords name an effect category ("muddy" -> EQ), the candidates are
/// picked in code and the model only ranks them: given a searchPlugins tool, the
/// small model often searched the wrong category ("Fix muddy vocal" -> amps). Questions naming
/// hardware, a plugin, a vendor, an instrument type or a character get code-picked candidates too.
/// The tool is left for a category with nothing installed ("tame sibilance" without a de-esser).
///
/// Suggested starting settings and one-line reasons were tried and removed: the on-device model's
/// settings were mostly wrong for the plugin type (a threshold for an EQ), and its reasons repeated
/// the card or misstated facts. Code now writes the reasons (AskReason) and only Claude suggests settings.
///
/// The model's context is 4,096 tokens. A getPluginDetails tool (tags, presets) was tried and
/// dropped: its schema and the extra rounds it caused ran questions out of room.
nonisolated enum AskEngine {
    static let instructions = """
        You help a music producer choose an audio plugin from the plugins installed on their Mac.
        Call searchPlugins to find candidates; search once more only if the results don't fit. \
        Suggest only plugins the tools returned, using their exact ref, best fit first.
        If no installed plugin fits, return an empty list.
        """

    /// When the candidates are already in the prompt.
    static let directInstructions = """
        You help a music producer choose an audio plugin from the plugins installed on their Mac.
        Pick the three to five candidates that best fit the request, using their exact ref, best fit first.
        """

    /// Shown instead of calling the model for a question with nothing to go on.
    static let unclear = "Describe a problem or a sound, such as “muddy vocal”, “vintage compressor” or “small room for drums”."

    /// How one question is answered.
    struct Plan: Sendable {
        /// Code-picked candidates in the prompt, no tools; nil means the model searches with the tool.
        var directPrompt: String?
        /// The same for the on-device model, which isn't offered every candidate (`withoutLesserBuiltIns`).
        var onDevicePrompt: String?
        var onDeviceRefs: [String] = []
        /// The code-picked candidates' refs, best first, to fill out a short answer.
        var ranked: [String] = []
        /// Those of `ranked` known for most of the jobs asked about (Plugin.goodFor); they lead the answer.
        var known: [String] = []
        var toolPrompt: String
        var constraints: AskResolver.Constraints
    }

    static func plan(for question: String, catalog: PluginCatalog, limit: Int = 12) -> Plan {
        let hint = AskFallback.interpret(question)
        let request = "Request: \(question.trimmingCharacters(in: .whitespacesAndNewlines))"
        var toolPrompt = request
        // Instruments are left out of the check and the hint: in "1176 for drums" the drums are the material.
        func direct(_ found: [(ref: String, plugin: Plugin)], _ heading: String, category: PluginCategory? = nil) -> Plan {
            func prompt(_ found: [(ref: String, plugin: Plugin)]) -> String {
                let lines = found.map { PluginCatalog.summaryLine(ref: $0.ref, plugin: $0.plugin) }
                return "\(request)\nCandidates (\(heading)):\n" + lines.joined(separator: "\n")
            }
            let offered = withoutLesserBuiltIns(found)
            // "Harsh resonances": a plugin known for both leads, before one known only for resonances.
            let jobs = found.map { hint.jobs(of: $0.plugin) }
            let most = max(jobs.max() ?? 0, 1)
            return Plan(directPrompt: prompt(found), onDevicePrompt: prompt(offered), onDeviceRefs: offered.map(\.ref),
                        ranked: found.map(\.ref),
                        known: zip(found, jobs).filter { $0.1 == most }.map(\.0.ref), toolPrompt: toolPrompt,
                        constraints: .init(refs: Set(found.map(\.ref)), category: category))
        }
        guard let category = hint.category, !category.isInstrument else {
            // Without an effect category, the code still picks: plugins named by hardware, name or
            // vendor, then the instrument type, then the character. Left to search, the model
            // answered "1176" with a bass amp and "something warm" with a bright plugin.
            let named = catalog.namedMatches(for: hint, limit: limit)
            if !named.isEmpty { return direct(named, "plugins named in the request") }
            if let instrument = hint.category {
                let found = catalog.candidates(for: hint, limit: limit)
                if !found.isEmpty { return direct(found, candidateHeading(instrument, hint.character, found.map(\.plugin)), category: instrument) }
            }
            let characterFound = catalog.characterMatches(for: hint, limit: limit)
            if !characterFound.isEmpty {
                let names = hint.character.map(\.displayName).joined(separator: ", ").lowercased()
                return direct(characterFound, "plugins with \(names) character")
            }
            return Plan(directPrompt: nil, toolPrompt: toolPrompt, constraints: .init())
        }
        toolPrompt += "\nKeyword hint: category \(category.rawValue)"
        if !hint.character.isEmpty { toolPrompt += ", character " + hint.character.map(\.rawValue).joined(separator: ", ") }

        let found = catalog.candidates(for: hint, limit: limit)
        guard !found.isEmpty else {
            // Nothing installed in that category: let the model look more widely, unchecked.
            return Plan(directPrompt: nil, toolPrompt: toolPrompt, constraints: .init())
        }
        var heading = candidateHeading(category, hint.character, found.map(\.plugin))
        if !hint.prefer.isEmpty {
            heading += "; for this problem, prefer " + hint.prefer.map(\.displayName).joined(separator: ", ").lowercased()
        }
        return direct(found, heading, category: category)
    }

    /// The candidates without the Apple units code ranks below another plugin. They can still fill
    /// out the answer, but the on-device model isn't offered them: it put AUPeakLimiter before Pro-L.
    static func withoutLesserBuiltIns(_ found: [(ref: String, plugin: Plugin)]) -> [(ref: String, plugin: Plugin)] {
        guard let best = found.firstIndex(where: { $0.plugin.vendor != "Apple" }) else { return found }
        return found[..<best] + found[best...].filter { $0.plugin.vendor != "Apple" }
    }

    /// "Compressor plugins with vintage character", or what was relaxed when none have it all,
    /// so the model doesn't claim a character the candidates lack.
    static func candidateHeading(_ category: PluginCategory, _ character: [PluginCharacter], _ found: [Plugin]) -> String {
        let plugins = "\(category.displayName) plugins"
        guard !character.isEmpty else { return plugins }
        let names = character.map(\.displayName).joined(separator: ", ").lowercased()
        let wanted = Set(character)
        if found.allSatisfy({ wanted.isSubset(of: $0.character) }) { return "\(plugins) with \(names) character" }
        if found.allSatisfy({ wanted.isDisjoint(with: $0.character) }) { return "\(plugins); none installed has \(names) character" }
        return "\(plugins); none installed has all of \(names), these have some"
    }

    /// Up to this many suggestions; a shorter answer from the model is filled from the code's ranking.
    static let resultCount = 5

    /// The model's picks, led by the plugins known for the job (in the model's order where it picked
    /// them). Left to itself, the model answered "tame harsh resonances" without soothe.
    static func leading(_ picks: [AskSuggestion], known: [String], catalog: PluginCatalog) -> [AskSuggestion] {
        let known = known.compactMap { catalog.plugin(ref: $0) }.map { AskSuggestion(plugin: $0) }
        let picked = picks.filter(known.contains)
        return Array((picked + known.filter { !picked.contains($0) } + picks.filter { !known.contains($0) }).prefix(resultCount))
    }

    /// An answer that can only be candidates' refs. Asked for refs as free text, the model often
    /// copied the candidate's whole line instead, which matched nothing.
    static func schema(refs: [String]) throws -> GenerationSchema {
        let list = DynamicGenerationSchema(
            arrayOf: DynamicGenerationSchema(name: "Ref", anyOf: refs),
            minimumElements: min(3, refs.count),
            maximumElements: min(resultCount, refs.count)
        )
        let root = DynamicGenerationSchema(name: "Suggestions", properties: [
            .init(name: "refs", description: "Refs of the candidates that fit the request, best fit first", schema: list),
        ])
        return try GenerationSchema(root: root, dependencies: [])
    }

    /// The model's picks first, then the code's ranked candidates it left out, up to `resultCount`.
    /// The small model, asked only for refs, often picked one plugin or none.
    static func filled(_ picks: [AskSuggestion], ranked: [String], catalog: PluginCatalog) -> [AskSuggestion] {
        var result = Array(picks.prefix(resultCount))
        for ref in ranked where result.count < resultCount {
            guard let plugin = catalog.plugin(ref: ref), !result.contains(where: { $0.id == plugin.id }) else { continue }
            result.append(AskSuggestion(plugin: plugin))
        }
        return result
    }

    /// Streams the suggestions as the model writes them; each element replaces the previous one.
    static func answer(_ question: String, catalog: PluginCatalog) -> AsyncThrowingStream<[AskSuggestion], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let plan = plan(for: question, catalog: catalog)
                let options = GenerationOptions(maximumResponseTokens: 100)

                do {
                    if let direct = plan.onDevicePrompt {
                        var picks: [AskSuggestion] = []
                        let stream = LanguageModelSession(instructions: directInstructions)
                            .streamResponse(to: direct, schema: try schema(refs: plan.onDeviceRefs), options: options)
                        for try await snapshot in stream {
                            // Missing until the model starts the list.
                            let refs = (try? snapshot.content.value([String].self, forProperty: "refs")) ?? []
                            let found = AskResolver.resolve(refs, in: catalog, constraints: plan.constraints)
                            picks = leading(found, known: plan.known, catalog: catalog)
                            continuation.yield(picks)
                        }
                        continuation.yield(filled(picks, ranked: plan.ranked, catalog: catalog))
                    } else {
                        let session = LanguageModelSession(
                            tools: [SearchPluginsTool(catalog: catalog, budget: ToolBudget(calls: 2))],
                            instructions: instructions
                        )
                        let stream = session.streamResponse(to: plan.toolPrompt, generating: GeneratedSuggestions.self, options: options)
                        for try await snapshot in stream {
                            continuation.yield(AskResolver.resolve(snapshot.content.refs ?? [], in: catalog, constraints: plan.constraints))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// True when the question needed more context than the model has; the panel then shows
    /// keyword matches instead of an error.
    static func ranOutOfContext(_ error: Error) -> Bool {
        if #available(macOS 27.0, *), let error = error as? LanguageModelError, case .contextSizeExceeded = error {
            return true
        }
        if let error = error as? LanguageModelSession.GenerationError, case .exceededContextWindowSize = error {
            return true
        }
        // Some failures arrive as a private error type whose text names the context window.
        return String(describing: error).contains("context window")
    }

    /// A short message for a failed answer.
    static func message(for error: Error) -> String {
        if let error = error as? ClaudeError { return error.errorDescription ?? "Claude's answer failed." }
        if ranOutOfContext(error) { return tooLong }
        if #available(macOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .guardrailViolation, .refusal: return declined
            case .unsupportedLanguageOrLocale: return language
            default: break
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: return declined
            case .unsupportedLanguageOrLocale: return language
            default: break
            }
        }
        return "The answer failed: \(error.localizedDescription)"
    }

    private static let tooLong = "The on-device model ran out of room for this question."
    private static let declined = "The on-device model declined to answer. Try rewording the question."
    private static let language = "The on-device model doesn't support this language yet."
}
