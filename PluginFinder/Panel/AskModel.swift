import Foundation
import Observation

nonisolated enum AskSettings {
    /// UserDefaults key for the Settings toggle; Ask mode is on unless turned off.
    static let enabledKey = "askEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }
}

/// The panel's Ask mode: one question at a time, answered by Claude or the on-device model
/// (AskRoute), or by the keyword fallback when the on-device model is unavailable.
@Observable
final class AskModel {
    enum Phase: Equatable {
        case idle
        case running
        case done
        case failed(String)
        /// The model is unavailable: results come from keywords. The string says why.
        case fallback(reason: String, reading: AskInterpretation)
    }

    private(set) var phase = Phase.idle
    /// The question the current results answer.
    private(set) var question = ""
    private(set) var suggestions: [AskSuggestion] = []
    private(set) var fallbackResults: [Plugin] = []

    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { phase == .running }

    /// Plugins in result order, for keyboard selection.
    var plugins: [Plugin] {
        if case .fallback = phase { return fallbackResults }
        return suggestions.map(\.plugin)
    }

    func ask(_ question: String, plugins: [Plugin]) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        cancel()
        self.question = question
        suggestions = []
        fallbackResults = []

        let catalog = PluginCatalog(plugins: plugins)
        guard catalog.recognizes(AskFallback.interpret(question)) else {
            // Nothing to go on ("testing"): the model would still find something, unrelated.
            phase = .failed(AskEngine.unclear)
            return
        }

        let route = AskRoute.current
        let key = APIKeyStore.claude.read()
        switch route.backend(hasKey: key != nil) {
        case .missingKey:
            phase = .failed(ClaudeError.missingKey.errorDescription ?? "")
        case .claude:
            // In Automatic mode an unreachable Claude falls back to the on-device model.
            run(question, provider: ClaudeProvider(key: key ?? ""), catalog: catalog, plugins: plugins,
                fallBackToDevice: route == .automatic)
        case .apple:
            askOnDevice(question, catalog: catalog, plugins: plugins)
        }
    }

    private func askOnDevice(_ question: String, catalog: PluginCatalog, plugins: [Plugin]) {
        if case .unavailable(let reason) = AskAvailability.current {
            showFallback(question, plugins: plugins, reason: reason)
            return
        }
        run(question, provider: AppleProvider(), catalog: catalog, plugins: plugins, fallBackToDevice: false)
    }

    private func run(_ question: String, provider: some AskProvider, catalog: PluginCatalog, plugins: [Plugin], fallBackToDevice: Bool) {
        phase = .running
        task = Task { [weak self] in
            do {
                for try await suggestions in provider.answer(question, catalog: catalog) {
                    self?.suggestions = suggestions
                }
                guard !Task.isCancelled else { return }
                self?.phase = .done
            } catch is CancellationError {
                // A newer question or esc replaced this one.
            } catch {
                guard !Task.isCancelled, let self else { return }
                if fallBackToDevice, error as? ClaudeError == .offline, suggestions.isEmpty {
                    askOnDevice(question, catalog: catalog, plugins: plugins)
                } else if AskEngine.ranOutOfContext(error), suggestions.isEmpty {
                    showFallback(question, plugins: plugins, reason: AskEngine.message(for: error))
                } else {
                    phase = .failed(AskEngine.message(for: error))
                }
            }
        }
    }

    private func showFallback(_ question: String, plugins: [Plugin], reason: String) {
        fallbackResults = AskFallback.results(for: question, in: plugins)
        phase = .fallback(reason: reason, reading: AskFallback.interpret(question))
    }

    /// Stops a running answer and keeps what has streamed so far.
    func cancel() {
        task?.cancel()
        task = nil
        if phase == .running { phase = .done }
    }

    func reset() {
        cancel()
        phase = .idle
        question = ""
        suggestions = []
        fallbackResults = []
    }
}
