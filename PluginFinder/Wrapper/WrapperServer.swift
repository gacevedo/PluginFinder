import Foundation
import Observation
import os

/// Answers the wrapper plugins loaded in DAWs. Each instance has its own connection and its own
/// AskModel, so they don't disturb the panel or each other.
final class WrapperServer {
    /// The plugin looks in the same place (Wrapper/Source/AppConnection.cpp).
    static let standardPath = URL.applicationSupportDirectory.appending(path: "PluginFinder/wrapper.sock").path

    private let path: String
    private let plugins: () -> [Plugin]
    private let makeModel: () -> AskModel
    private var listener: WrapperListener?
    private var retry: Task<Void, Never>?

    private static let log = Logger(subsystem: "com.gabrielacevedo.pluginfinder", category: "wrapper")

    init(path: String = WrapperServer.standardPath, plugins: @escaping () -> [Plugin],
         makeModel: @escaping () -> AskModel = { AskModel() }) {
        self.path = path
        self.plugins = plugins
        self.makeModel = makeModel
    }

    /// Keeps trying while another copy holds the socket: when the app is relaunched, the old copy
    /// can take a moment to quit.
    func start(retryingEvery delay: Duration = .seconds(2)) {
        guard retry == nil, listener == nil else { return }
        retry = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.listen() else { break }
                try? await Task.sleep(for: delay)
            }
            self?.retry = nil
        }
    }

    func stop() {
        retry?.cancel()
        retry = nil
        listener = nil
    }

    /// False when it is worth trying again.
    private func listen() -> Bool {
        do {
            listener = try WrapperListener(path: path) { [weak self] connection in
                Task { @MainActor in await self?.serve(connection) }
            }
            return true
        } catch WrapperListener.Failure.inUse {
            return false
        } catch {
            Self.log.error("Wrapper plugins can't connect: \(String(describing: error))")
            return true
        }
    }

    private func serve(_ connection: WrapperConnection) async {
        let model = makeModel()
        var answering: Task<Void, Never>?
        var greeted = false

        for await line in connection.lines {
            guard let request = try? JSONDecoder().decode(WrapperRequest.self, from: line) else {
                connection.send(.failed(id: nil, message: "PluginFinder couldn't read that request."))
                continue
            }
            switch request {
            case .hello(let version):
                connection.send(.hello(version: WrapperProtocol.version, app: Self.appVersion))
                // The plugin compares versions too, and says which side to update.
                guard version == WrapperProtocol.version else {
                    connection.close()
                    continue
                }
                greeted = true
            case .ask where !greeted:
                connection.close()
            case .ask(let id, let question):
                answering?.cancel()
                guard AskSettings.isEnabled else {
                    connection.send(.failed(id: id, message: "Ask is turned off in PluginFinder's settings."))
                    continue
                }
                model.reset()
                model.ask(String(question.prefix(WrapperProtocol.maxQuestionLength)), plugins: plugins())
                answering = Task { await Self.stream(model, id: id, to: connection) }
            case .cancel:
                model.cancel()
            }
        }
        answering?.cancel()
        model.reset() // the plugin is gone: stop a model that is still working
    }

    /// Sends the answer each time it changes, until it is complete.
    private static func stream(_ model: AskModel, id: Int, to connection: WrapperConnection) async {
        let snapshots = Observations { (answer: WrapperAnswer(model), phase: model.phase) }
        for await (answer, phase) in snapshots {
            guard !Task.isCancelled else { return }
            switch phase {
            case .running:
                connection.send(.results(id: id, answer))
            case .failed(let message):
                if !answer.items.isEmpty { connection.send(.results(id: id, answer)) }
                return connection.send(.failed(id: id, message: message))
            case .idle: // an empty question
                return connection.send(.done(id: id))
            case .done, .fallback:
                connection.send(.results(id: id, answer))
                return connection.send(.done(id: id))
            }
        }
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}
