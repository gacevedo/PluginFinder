import Foundation
import Observation

nonisolated enum AskSettings {
    /// UserDefaults key for the Settings toggle; Ask mode is on unless turned off.
    static let enabledKey = "askEnabled"

    /// Settings toggle for suggesting plugins that aren't installed; on unless turned off.
    static let notInstalledKey = "askSuggestsNotInstalled"

    static var suggestsNotInstalled: Bool {
        UserDefaults.standard.object(forKey: notInstalledKey) as? Bool ?? true
    }

    static var isEnabled: Bool { isEnabled(in: .standard) }

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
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
    /// What code read in that question, for the reasons under the results.
    private var reading = AskInterpretation()
    private(set) var suggestions: [AskSuggestion] = []
    /// The answer when the question asks for a chain; replaces the suggestions.
    private(set) var chain: AskChain?
    /// The answer when the question asks for alternatives to a plugin; replaces the suggestions.
    private(set) var alternatives: PluginAlternatives?
    private(set) var fallbackResults: [Plugin] = []
    /// Fitting plugins the user doesn't have; shown below the results once the answer is complete.
    private var found: [Plugin] = []
    var notInstalled: [Plugin] {
        switch phase {
        case .done, .fallback: found
        case .idle, .running, .failed: []
        }
    }
    /// The model answering the current question, for the panel's status line.
    private(set) var backend = AskRoute.Backend.apple

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Reads the Claude key. Tests pass their own, so they never use the saved key or reach Claude.
    @ObservationIgnored private let lookUpKey: () -> APIKeyStore.Lookup

    init(lookUpKey: @escaping () -> APIKeyStore.Lookup = { APIKeyStore.claude.lookup() }) {
        self.lookUpKey = lookUpKey
    }

    var isRunning: Bool { phase == .running }
    var runningStatus: String { backend == .claude ? "Asking Claude…" : "Thinking on device…" }

    /// Plugins in result order, for keyboard selection.
    var plugins: [Plugin] {
        if let chain { return chain.steps.map(\.plugin) }
        if let alternatives { return alternatives.plugins }
        if case .fallback = phase { return fallbackResults + notInstalled }
        return suggestions.map(\.plugin) + notInstalled
    }

    /// Why a plugin is listed: its step in a chain, what it shares with the plugin it could replace,
    /// or how it fits the question.
    func reason(for plugin: Plugin) -> String? {
        if let chain, let index = chain.steps.firstIndex(where: { $0.plugin.id == plugin.id }) {
            return "\(index + 1). \(chain.steps[index].purpose)"
        }
        if let alternatives { return AskReason.text(for: plugin, insteadOf: alternatives.source) }
        return AskReason.text(for: plugin, reading: reading)
    }

    func settings(for plugin: Plugin) -> String? { suggestions.first { $0.id == plugin.id }?.settings }

    /// Asks for alternatives to this very plugin, which its name alone may not tell apart.
    func askAlternatives(to plugin: Plugin, plugins: [Plugin]) {
        reset()
        question = PluginAlternatives.question(for: plugin)
        showAlternatives(to: plugin, character: [], plugins: plugins)
    }

    private func showAlternatives(to source: Plugin, character: [PluginCharacter], plugins: [Plugin]) {
        alternatives = PluginAlternatives.find(for: source, character: character, installed: plugins,
                                               suggestsNotInstalled: AskSettings.suggestsNotInstalled)
        phase = .done
    }

    func ask(_ question: String, plugins: [Plugin]) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        cancel()
        self.question = question
        suggestions = []
        fallbackResults = []

        let catalog = PluginCatalog(plugins: plugins)
        let reading = AskFallback.interpret(question)
        self.reading = reading
        chain = nil
        alternatives = nil
        found = []
        if let (source, character) = PluginAlternatives.read(question, installed: plugins) {
            // Built in code, like a chain.
            showAlternatives(to: source, character: character, plugins: plugins)
            return
        }
        // Built in code: instant, and nothing is sent anywhere.
        chain = AskChain.build(for: reading, catalog: catalog, suggestsNotInstalled: AskSettings.suggestsNotInstalled)
        if chain != nil || AskChain.isAsked(for: reading) {
            phase = chain == nil ? .failed(AskChain.unclear) : .done
            return
        }
        found = AskSettings.suggestsNotInstalled ? NotInstalled.suggestions(for: reading, installed: plugins) : []
        if let plugins = catalog.byMaker(question, reading: reading) {
            // Nothing to rank, so no model, which would pick only some.
            suggestions = plugins.map { AskSuggestion(plugin: $0) }
            phase = .done
            return
        }
        guard catalog.recognizes(reading) else {
            // "Crystalline": nothing installed, but a product we know.
            if !found.isEmpty { phase = .done; return }
            // Nothing to go on ("testing"): the model would still find something, unrelated.
            phase = .failed(AskEngine.unclear)
            return
        }

        let route = AskRoute.current
        let lookup = route == .onDevice ? .missing : lookUpKey()
        if case .failed(let status) = lookup {
            // A key may be saved: say so rather than quietly answering on device or calling it missing.
            phase = .failed(ClaudeError.keychain(status).errorDescription ?? "")
            return
        }
        switch route.backend(hasKey: lookup.key != nil) {
        case .missingKey:
            phase = .failed(ClaudeError.missingKey.errorDescription ?? "")
        case .claude:
            // In Automatic mode, a Claude that can't answer falls back to the on-device model.
            run(question, provider: ClaudeProvider(key: lookup.key ?? ""), backend: .claude, catalog: catalog,
                plugins: plugins, fallBackToDevice: route == .automatic)
        case .apple:
            askOnDevice(question, catalog: catalog, plugins: plugins)
        }
    }

    private func askOnDevice(_ question: String, catalog: PluginCatalog, plugins: [Plugin]) {
        if case .unavailable(let reason) = AskAvailability.current {
            showFallback(question, plugins: plugins, reason: reason)
            return
        }
        run(question, provider: AppleProvider(), backend: .apple, catalog: catalog, plugins: plugins, fallBackToDevice: false)
    }

    private func run(_ question: String, provider: some AskProvider, backend: AskRoute.Backend, catalog: PluginCatalog,
                     plugins: [Plugin], fallBackToDevice: Bool) {
        self.backend = backend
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
                if fallBackToDevice, (error as? ClaudeError)?.fallsBackToDevice == true, suggestions.isEmpty {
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
        found = []
        chain = nil
        alternatives = nil
    }
}
