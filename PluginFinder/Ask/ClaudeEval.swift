#if DEBUG
import Foundation

/// Grades Claude on `AskEval.cases`, as `make ask-eval` does the on-device model. Every question is
/// billed, so each is asked once and only the failures again, and a run stops at `spendingLimit`.
nonisolated enum ClaudeEval {
    /// Dollars. Checked before each question, so a run can end one answer above it.
    static let spendingLimit = 1.5
    /// How many more times a failed question is asked, to tell a one-off from a repeatable miss.
    static let retries = 2

    struct Answer: Sendable {
        var names: [String] = []
        /// How many of `names` Claude picked; code filled in the rest.
        var picked = 0
        var problems: [String] = []
        /// Why there is no answer: the request failed, which says nothing about how good Claude's picks are.
        var error: String?

        var passes: Bool { error == nil && problems.isEmpty }

        var line: String {
            if let error { return "- no answer: \(error)" }
            let verdict = problems.isEmpty ? "pass" : "FAIL (\(problems.joined(separator: "; ")))"
            return "- \(verdict): \(names.joined(separator: ", ")) [\(picked) picked by Claude]"
        }
    }

    struct Result: Sendable {
        var item: AskEval.Case
        var answers: [Answer]
    }

    struct Report: Sendable {
        var model: ClaudeModel
        var results: [Result] = []
        var usage = ClaudeUsage()
        var requests = 0
        /// Why the run ended early.
        var stopped: String?

        var cost: Double { usage.cost(model) }

        var summary: String {
            let graded = results.filter { $0.answers.first?.error == nil }
            let passed = graded.count { $0.answers[0].passes }
            let failed = results.count - graded.count
            var parts = ["\(passed) of \(graded.count) first answers pass."]
            if failed > 0 { parts.append("\(failed) got no answer.") }
            if let stopped { parts.append("Stopped after \(results.count) of \(AskEval.cases.count) questions: \(stopped)") }
            parts.append("\(requests) requests, \(usage.description(for: model)).")
            return parts.joined(separator: " ")
        }

        var markdown: String {
            var lines = ["# Ask evals on \(model.rawValue)", "", summary]
            // Failures first: they are what the report is read for.
            for result in results.filter({ !$0.answers[0].passes }) + results.filter({ $0.answers[0].passes }) {
                let passes = result.answers.count { $0.passes }
                lines += ["", "## \(result.item.question) (\(result.item.inventory.rawValue)): \(passes)/\(result.answers.count)"]
                lines += result.answers.map(\.line)
            }
            return lines.joined(separator: "\n") + "\n"
        }
    }

    static func run(_ cases: [AskEval.Case] = AskEval.cases, key: String, model: ClaudeModel, session: URLSession = .shared,
                    limit: Double = spendingLimit) async -> Report {
        var report = Report(model: model)
        for item in cases {
            let catalog = PluginCatalog(plugins: item.inventory.plugins)
            var answers: [Answer] = []
            repeat {
                guard report.cost < limit else {
                    report.stopped = "the spending limit of \(ClaudeUsage.dollars(limit)) was reached."
                    break
                }
                let counter = ClaudeUsageCounter()
                let provider = ClaudeProvider(key: key, model: model, session: session, onUsage: counter.add)
                var answer = Answer()
                do {
                    // The provider's last list is Claude's own picks filled out by code; the one before, if any, is the picks.
                    var lists: [[AskSuggestion]] = []
                    for try await suggestions in provider.answer(item.question, catalog: catalog) { lists.append(suggestions) }
                    answer.names = lists.last?.map(\.plugin.name) ?? []
                    answer.picked = lists.dropLast().last?.count ?? 0
                    answer.problems = item.problems(with: answer.names)
                } catch {
                    answer.error = AskEngine.message(for: error)
                    if endsRun(error) { report.stopped = answer.error }
                }
                report.requests += 1
                report.usage += counter.total
                answers.append(answer)
            } while report.stopped == nil && !answers[0].passes && answers.count <= retries
            if !answers.isEmpty { report.results.append(Result(item: item, answers: answers)) }
            if report.stopped != nil { break }
        }
        return report
    }

    /// True for errors every later question would hit too.
    private static func endsRun(_ error: Error) -> Bool {
        switch error as? ClaudeError {
        case .missingKey, .keychain, .unauthorized, .billing, .offline: true
        default: false
        }
    }

    /// Handles `--claude-eval <path>`: starts the run, which ends the process, and returns true.
    @MainActor
    static func runFromCommandLine(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard let flag = arguments.firstIndex(of: "--claude-eval") else { return false }
        guard arguments.indices.contains(flag + 1) else {
            print("Usage: PluginFinder --claude-eval <path> [-claudeModel <id>]")
            exit(2)
        }
        ClaudeReport.checkModel()
        let url = URL(fileURLWithPath: arguments[flag + 1])
        let key = ClaudeReport.savedKey()
        Task {
            let report = await run(key: key, model: .current)
            do {
                try report.markdown.write(to: url, atomically: true, encoding: .utf8)
                print("\(report.summary) Report: \(url.path)")
                exit(report.stopped == nil ? 0 : 1)
            } catch {
                print("\(report.summary) Could not write \(url.path): \(error.localizedDescription)")
                exit(1)
            }
        }
        dispatchMain()
    }
}

extension ClaudeUsage {
    /// Dollars at the model's list price (November 2026). A request handed to a fallback model costs that model's price instead.
    nonisolated func cost(_ model: ClaudeModel) -> Double {
        let price: (input: Double, output: Double) = switch model {
        case .opus: (4, 20)
        case .sonnet: (2, 10)
        case .haiku: (0.1, 0.5)
        }
        return (Double(input) * price.input + Double(output) * price.output) / 1_000_000
    }

    nonisolated func description(for model: ClaudeModel) -> String {
        "\(input) input and \(output) output tokens, about \(Self.dollars(cost(model)))"
    }

    nonisolated static func dollars(_ amount: Double) -> String { String(format: "$%.3f", amount) }
}

/// Adds up the usage of requests that report from other threads.
nonisolated final class ClaudeUsageCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var sum = ClaudeUsage()

    var total: ClaudeUsage { lock.withLock { sum } }

    @Sendable func add(_ usage: ClaudeUsage) { lock.withLock { sum += usage } }
}
#endif
