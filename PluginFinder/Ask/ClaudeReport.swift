#if DEBUG
import Foundation

/// Asks Claude a few fixed questions with the saved key and this Mac's plugins, to read the picks
/// and starting settings by eye. Each question is a billed request, so this is short and asked once.
nonisolated enum ClaudeReport {
    static let questions = [
        "fix a muddy vocal",
        "even out the level of a vocal",
        "glue the drum bus",
        "warm tape saturation",
        "plate reverb for a vocal",
        "1176 on a snare",
    ]

    /// Handles `--claude-report <path>`: starts the report, which ends the process, and returns true.
    @MainActor
    static func runFromCommandLine(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard let flag = arguments.firstIndex(of: "--claude-report") else { return false }
        guard arguments.indices.contains(flag + 1) else {
            print("Usage: PluginFinder --claude-report <path> [-claudeModel <id>]")
            exit(2)
        }
        let url = URL(fileURLWithPath: arguments[flag + 1])
        checkModel()
        let key = savedKey()
        Task {
            let counter = ClaudeUsageCounter()
            let report = await markdown(key: key, counter: counter)
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                print("Asked Claude \(questions.count) questions: \(counter.total.description(for: .current)). Report: \(url.path)")
                exit(0)
            } catch {
                print("Could not write \(url.path): \(error.localizedDescription)")
                exit(1)
            }
        }
        dispatchMain()
    }

    /// Ends the process if `-claudeModel` names no model: a misspelled one would quietly run, and bill, the default.
    static func checkModel() {
        guard let name = UserDefaults.standard.string(forKey: ClaudeModel.defaultsKey), ClaudeModel(rawValue: name) == nil else { return }
        print("Unknown model \(name). Use one of: \(ClaudeModel.allCases.map(\.rawValue).joined(separator: ", "))")
        exit(2)
    }

    /// The saved key; without one, says why and ends the process.
    static func savedKey() -> String {
        switch APIKeyStore.claude.lookup() {
        case .found(let saved): return saved
        case .missing: print("No Claude API key is saved. Add one in Settings › Cloud.")
        case .failed(let status): print(ClaudeError.keychain(status).errorDescription ?? "")
        }
        exit(1)
    }

    private static func markdown(key: String, counter: ClaudeUsageCounter) async -> String {
        let catalog = PluginCatalog(plugins: PluginScanner().scan().map { PluginClassifier.classify($0, knowledge: .bundled) })
        var lines = ["# Ask with \(ClaudeModel.current.rawValue)"]
        for question in questions {
            lines += ["", "## \(question)"]
            let start = ContinuousClock.now
            var firstPick: Duration?
            var answer: [AskSuggestion] = []
            do {
                for try await suggestions in ClaudeProvider(key: key, onUsage: counter.add).answer(question, catalog: catalog) {
                    if firstPick == nil, !suggestions.isEmpty { firstPick = .now - start }
                    answer = suggestions
                }
            } catch {
                lines.append("- failed: \(AskEngine.message(for: error))")
                continue
            }
            let seconds = { (time: Duration) in time.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))) }
            lines.append("- first pick after \(firstPick.map(seconds) ?? "none"), done after \(seconds(.now - start))")
            lines += answer.map { "- \($0.plugin.name): \($0.settings ?? "no settings")" }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
#endif
