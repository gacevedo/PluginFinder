import Foundation

/// A model that answers Ask questions. The code picks the candidates (`AskEngine.plan`); a provider
/// only ranks them, and `AskResolver` checks every pick against the installed plugins.
nonisolated protocol AskProvider: Sendable {
    /// Streams the suggestions as the model writes them; each element replaces the previous one.
    func answer(_ question: String, catalog: PluginCatalog) -> AsyncThrowingStream<[AskSuggestion], Error>
}

/// The Apple Foundation Models model on this Mac (M3).
nonisolated struct AppleProvider: AskProvider {
    func answer(_ question: String, catalog: PluginCatalog) -> AsyncThrowingStream<[AskSuggestion], Error> {
        AskEngine.answer(question, catalog: catalog)
    }
}

/// Which model answers Ask questions, chosen in Settings.
nonisolated enum AskRoute: String, CaseIterable, Identifiable, Sendable {
    /// Claude when an API key is saved, otherwise the on-device model.
    case automatic
    case onDevice
    case cloud

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .onDevice: "On this Mac"
        case .cloud: "Claude (cloud)"
        }
    }

    static let defaultsKey = "askRoute"

    static var current: AskRoute {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(AskRoute.init(rawValue:)) ?? .automatic
    }

    /// The backend for one question.
    enum Backend: Equatable, Sendable {
        case apple
        case claude
        /// Cloud was chosen but no key is saved: say so instead of quietly using another model.
        case missingKey
    }

    func backend(hasKey: Bool) -> Backend {
        switch self {
        case .onDevice: .apple
        case .cloud: hasKey ? .claude : .missingKey
        case .automatic: hasKey ? .claude : .apple
        }
    }
}
