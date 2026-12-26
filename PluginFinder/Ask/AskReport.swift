#if DEBUG
import Foundation

/// Runs fixed questions through Ask on the on-device model, with the plugins installed on this
/// Mac, so a knowledge or prompt change can be compared before and after. Unit tests can't run
/// the model, and its answers vary, so each question is asked several times.
nonisolated enum AskReport {
    static let questions = [
        "fix a muddy vocal",
        "tame harsh resonances",
        "even out the level of a vocal",
        "glue the drum bus",
        "add air to a vocal",
        "make the master louder",
        "remove noise from dialogue",
        "tighten the low end",
        "restore punch to an over-compressed mix",
        "warm tape saturation",
        "vintage tube EQ",
        "small room for drums",
        "plate reverb for a vocal",
        "wide chorus for guitar",
        "clean guitar amp",
        "vocal harmonies",
        "1176",
        "Pultec",
        "Big Muff",
        "something vintage and warm",
    ]
    static let runs = 3

    /// Handles `--ask-report <path>`: starts the report, which ends the process, and returns true.
    @MainActor
    static func runFromCommandLine(_ arguments: [String] = CommandLine.arguments) -> Bool {
        guard let flag = arguments.firstIndex(of: "--ask-report") else { return false }
        guard arguments.indices.contains(flag + 1) else {
            print("Usage: PluginFinder --ask-report <path>")
            exit(2)
        }
        let url = URL(fileURLWithPath: arguments[flag + 1])
        if case .unavailable(let reason) = AskAvailability.current {
            print(reason)
            exit(1)
        }
        Task {
            let report = await markdown()
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                print("Asked \(questions.count) questions \(runs) times. Report: \(url.path)")
                exit(0)
            } catch {
                print("Could not write \(url.path): \(error.localizedDescription)")
                exit(1)
            }
        }
        dispatchMain()
    }

    private static func markdown() async -> String {
        let plugins = PluginScanner().scan().map { PluginClassifier.classify($0, knowledge: .bundled) }
        let catalog = PluginCatalog(plugins: plugins)
        var lines = ["# Ask on the on-device model", "", "\(plugins.count) plugins."]
        for question in questions {
            lines += ["", "## \(question)"]
            guard catalog.recognizes(AskFallback.interpret(question)) else {
                lines.append("- not understood")
                continue
            }
            let missing = NotInstalled.suggestions(for: AskFallback.interpret(question), installed: plugins)
            lines.append("- not installed: " + (missing.isEmpty ? "none" : missing.map(\.name).joined(separator: ", ")))
            let plan = AskEngine.plan(for: question, catalog: catalog)
            let candidates = plan.ranked.compactMap { catalog.plugin(ref: $0)?.name }
            lines.append("- candidates: " + (candidates.isEmpty ? "none, the model searches" : candidates.joined(separator: ", ")))
            let reading = AskFallback.interpret(question)
            for plugin in plan.ranked.prefix(5).compactMap(catalog.plugin(ref:)) + missing {
                lines.append("- why \(plugin.name): " + (AskReason.text(for: plugin, reading: reading) ?? "no reason"))
            }
            for run in 1...runs {
                lines.append("- answer \(run): " + (await answer(question, catalog: catalog)))
            }
        }
        for question in ["vocal chain", "vintage vocal chain", "vocal recording", "vintage vocal recording chain", "podcast chain", "drum bus chain", "acoustic guitar chain",
                         "guitar chain", "bass chain", "master chain", "clean master chain", "fabfilter vocal chain", "vocal chain with an 1176"] {
            let chain = AskChain.build(for: AskFallback.interpret(question), catalog: catalog)
            lines += ["", "## \(question)"]
            lines += chain?.steps.map { "- step: \($0.purpose): \($0.plugin.name)" + ($0.plugin.isInstalled ? "" : " (not installed)") } ?? ["- none"]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The final list, with a bar before the plugins filled in from the code's ranking. Before it are
    /// the model's picks, led by any plugins known for the job.
    private static func answer(_ question: String, catalog: PluginCatalog) async -> String {
        var updates: [[AskSuggestion]] = []
        do {
            for try await suggestions in AppleProvider().answer(question, catalog: catalog) { updates.append(suggestions) }
        } catch {
            return "failed: \(AskEngine.message(for: error))"
        }
        let final = updates.last ?? []
        let picked = AskEngine.plan(for: question, catalog: catalog).directPrompt == nil
            ? final.count : (updates.dropLast().last?.count ?? 0)
        let names = final.map(\.plugin.name)
        return names.prefix(picked).joined(separator: ", ") + " | " + names.dropFirst(picked).joined(separator: ", ")
    }
}
#endif
