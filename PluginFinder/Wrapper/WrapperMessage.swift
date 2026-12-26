import Foundation

/// What the wrapper plugin and the app say to each other: one JSON object per line.
/// The plugin's side is in Wrapper/Source/AppConnection.cpp; raise `version` when a change breaks it.
nonisolated enum WrapperProtocol {
    static let version = 1
    /// A longer line closes the connection. Questions are short; this only stops a runaway client.
    static let maxLineBytes = 16 * 1024
    static let maxQuestionLength = 1000

    /// The wrapper as scanners see it, so it isn't suggested to its own users.
    static func isWrapper(_ plugin: DiscoveredPlugin) -> Bool {
        plugin.name == "PluginFinder" && plugin.vendor == "PluginFinder"
    }
}

nonisolated enum WrapperRequest: Equatable, Sendable {
    /// Must come first.
    case hello(version: Int)
    /// Replaces the question that is running. Replies carry the same id.
    case ask(id: Int, question: String)
    case cancel
}

nonisolated enum WrapperReply: Equatable, Sendable {
    case hello(version: Int, app: String)
    /// The whole answer so far; each one replaces the last.
    case results(id: Int, WrapperAnswer)
    /// The last `results` is complete.
    case done(id: Int)
    /// No id when the problem isn't with one question (wrong version, unreadable message).
    case failed(id: Int?, message: String)
}

nonisolated struct WrapperAnswer: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var name: String
        var vendor: String
        var formats: [String]
        var installed: Bool
        /// Why it is listed; for a chain, its numbered step.
        var reason: String?
        /// What to aim for, from Claude only.
        var settings: String?
        /// Ways to load it inside the wrapper, best first; nil when there are none.
        var load: [Loadable]?
        /// Why it can't be loaded: "not installed", "instrument".
        var blocked: String?
    }

    /// One format of a plugin the wrapper can host.
    struct Loadable: Codable, Equatable, Sendable {
        var format: PluginFormat
        /// An Audio Unit's codes ("aumf,FQ4p,FabF") or a VST3 bundle's path.
        var id: String
        /// Which plugin, in a VST3 bundle that holds several.
        var name: String

        /// The formats the wrapper hosts: JUCE can't host CLAP, and only Pro Tools can host AAX.
        static func all(for plugin: Plugin, preferring format: PluginFormat = InsertFormat.preferred) -> [Loadable] {
            InsertFormat.order(preferring: format).flatMap { format in
                plugin.locations.filter { $0.format == format }.compactMap { location in
                    let id: String? = switch format {
                    case .au: location.audioUnit
                    case .vst3: location.path
                    case .clap, .aax: nil
                    }
                    return id.map { Loadable(format: format, id: $0, name: location.hostName ?? plugin.name) }
                }
            }
        }

        /// The wrapper is an effect, so it can only stand in for effects.
        static func problem(with plugin: Plugin) -> String? {
            if !plugin.isInstalled { return "not installed" }
            switch plugin.kind {
            case .instrument: return "instrument"
            case .midiEffect: return "MIDI effect"
            case .effect, .other, nil: break
            }
            return all(for: plugin).isEmpty ? "can't be loaded here" : nil
        }
    }

    /// "Asking Claude…" while a model is working.
    var status: String?
    /// "Vocal chain", when the results are a chain in signal order.
    var chain: String?
    /// What the results are, when not a model's answer: keyword matches and why, or alternatives to a plugin.
    var note: String?
    var items: [Item] = []
}

extension WrapperAnswer {
    @MainActor init(_ model: AskModel) {
        if model.isRunning { status = model.runningStatus }
        chain = model.chain?.title
        if case .fallback(let reason, let reading) = model.phase {
            note = AskFallback.note(reason: reason, reading: reading)
        }
        if let alternatives = model.alternatives { note = alternatives.title + "." }
        items = model.plugins.map { plugin in
            let blocked = Loadable.problem(with: plugin)
            return Item(name: plugin.name, vendor: plugin.vendorName, formats: plugin.formats.map(\.rawValue),
                 installed: plugin.isInstalled, reason: model.reason(for: plugin), settings: model.settings(for: plugin),
                 load: blocked == nil ? Loadable.all(for: plugin) : nil, blocked: blocked)
        }
    }
}

// MARK: - JSON

private nonisolated enum Key: String, CodingKey { case type, version, app, id, question, answer, message }

extension WrapperRequest: Codable {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(String.self, forKey: .type) {
        case "hello": self = .hello(version: try values.decode(Int.self, forKey: .version))
        case "ask":
            self = .ask(id: try values.decode(Int.self, forKey: .id), question: try values.decode(String.self, forKey: .question))
        case "cancel": self = .cancel
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "unknown request \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        switch self {
        case .hello(let version):
            try values.encode("hello", forKey: .type)
            try values.encode(version, forKey: .version)
        case .ask(let id, let question):
            try values.encode("ask", forKey: .type)
            try values.encode(id, forKey: .id)
            try values.encode(question, forKey: .question)
        case .cancel:
            try values.encode("cancel", forKey: .type)
        }
    }
}

extension WrapperReply: Codable {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(String.self, forKey: .type) {
        case "hello":
            self = .hello(version: try values.decode(Int.self, forKey: .version), app: try values.decode(String.self, forKey: .app))
        case "results":
            self = .results(id: try values.decode(Int.self, forKey: .id), try values.decode(WrapperAnswer.self, forKey: .answer))
        case "done": self = .done(id: try values.decode(Int.self, forKey: .id))
        case "failed":
            self = .failed(id: try values.decodeIfPresent(Int.self, forKey: .id), message: try values.decode(String.self, forKey: .message))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "unknown reply \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        switch self {
        case .hello(let version, let app):
            try values.encode("hello", forKey: .type)
            try values.encode(version, forKey: .version)
            try values.encode(app, forKey: .app)
        case .results(let id, let answer):
            try values.encode("results", forKey: .type)
            try values.encode(id, forKey: .id)
            try values.encode(answer, forKey: .answer)
        case .done(let id):
            try values.encode("done", forKey: .type)
            try values.encode(id, forKey: .id)
        case .failed(let id, let message):
            try values.encode("failed", forKey: .type)
            try values.encodeIfPresent(id, forKey: .id)
            try values.encode(message, forKey: .message)
        }
    }
}

/// Cuts a byte stream into lines, however it arrives.
nonisolated struct LineBuffer: Sendable {
    struct TooLong: Error {}

    var limit = WrapperProtocol.maxLineBytes
    private var pending = Data()

    init(limit: Int = WrapperProtocol.maxLineBytes) { self.limit = limit }

    mutating func append(_ bytes: Data) throws -> [Data] {
        pending.append(bytes)
        var lines: [Data] = []
        while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(pending[pending.startIndex..<end])
            pending = Data(pending[pending.index(after: end)...])
            if line.count > limit { throw TooLong() }
            if !line.isEmpty { lines.append(line) }
        }
        if pending.count > limit { throw TooLong() }
        return lines
    }
}
