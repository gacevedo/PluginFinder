import Foundation

/// The Claude models offered in Settings.
nonisolated enum ClaudeModel: String, CaseIterable, Identifiable, Sendable {
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .opus: "Claude Opus 5.5 (best answers)"
        case .sonnet: "Claude Sonnet 5.5"
        case .haiku: "Claude Haiku 5.5 (fastest, cheapest)"
        }
    }

    /// Opus and Sonnet can hand a request their safety classifiers decline to another model,
    /// server side; Haiku has no such fallback.
    var hasServerFallback: Bool { self != .haiku }

    static let defaultsKey = "claudeModel"

    static var current: ClaudeModel {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(ClaudeModel.init(rawValue:)) ?? .opus
    }
}

/// Why a Claude answer failed, in words the user can act on.
nonisolated enum ClaudeError: Error, Equatable, LocalizedError {
    case missingKey
    /// A key may be saved, but the Keychain wouldn't give it out.
    case keychain(Int32)
    case unauthorized
    case billing
    case rateLimited(String)
    case overloaded
    case offline
    case refusal
    case badAnswer
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .missingKey: "Ask is set to use Claude, but no API key is saved. Add one in Settings › Cloud."
        case .keychain(let status): "The Claude API key couldn't be read from the Keychain (error \(status)). Allow access when macOS asks, or save the key again in Settings › Cloud."
        case .unauthorized: "Claude didn't accept the API key. Check it in Settings › Cloud."
        case .billing: "The Claude account has no credits left. Add some in the Claude Console."
        case .rateLimited(let message): message.isEmpty ? "Too many Claude requests. Try again in a moment." : message
        case .overloaded: "Claude is busy right now. Try again in a moment."
        case .offline: "Claude can't be reached. Check the internet connection."
        case .refusal: "Claude declined to answer. Try rewording the question."
        case .badAnswer: "Claude's answer couldn't be read. Try again."
        case .server(let status, let message): "Claude returned an error (\(status)): \(message)"
        }
    }

    /// True when Automatic mode should answer on device instead: Claude is unreachable, busy,
    /// down or declined, and the on-device model may still answer.
    var fallsBackToDevice: Bool {
        switch self {
        case .offline, .overloaded, .rateLimited, .refusal: true
        case .server(let status, _): status >= 500
        default: false
        }
    }

    /// The API's error status and body, mapped to a case.
    static func from(status: Int, body: Data) -> ClaudeError {
        let error = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? [String: Any]
        let type = error?["type"] as? String
        let message = error?["message"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: status)
        switch (status, type) {
        case (401, _), (_, "authentication_error"): return .unauthorized
        case (402, _), (_, "billing_error"): return .billing
        case (429, _), (_, "rate_limit_error"): return .rateLimited(message)
        case (529, _), (_, "overloaded_error"): return .overloaded
        default: return .server(status, message)
        }
    }

    static func from(_ error: URLError) -> ClaudeError {
        switch error.code {
        case .cancelled: .server(0, "Cancelled")
        default: .offline
        }
    }
}

/// The tokens one or more requests were billed for. Output includes thinking.
nonisolated struct ClaudeUsage: Equatable, Sendable {
    var input = 0
    var output = 0

    static func += (left: inout Self, right: Self) {
        left.input += right.input
        left.output += right.output
    }
}

/// The Messages API request and streamed response, kept free of networking so tests can check them.
nonisolated enum ClaudeAPI {
    static let messagesURL = URL(string: "https://api.anthropic.com/v1/messages")!
    static let modelsURL = URL(string: "https://api.anthropic.com/v1/models?limit=1")!
    static let version = "2026-10-21"
    static let fallbackBeta = "server-side-fallback-2026-07-01"

    static let instructions = """
        You help a music producer choose an audio plugin from the plugins installed on their Mac.
        Pick up to five plugins from the list that best fit the request, best fit first, using their exact ref (such as p12).
        Judge fit from what each plugin is: its category, character, modeled hardware and the producer's own tags.
        Prefer a few plugins that clearly fit over a full list. If none fits, return an empty list.

        Then give each plugin you picked a target for this request: the result to aim for, in one line of at most
        100 characters, such as "4:1, slow attack, fast release, 2-3 dB of gain reduction" or "cut 2-4 dB around
        250-400 Hz, only when it builds up". Use frequencies, amounts, ratios and times, and only what this kind
        of plugin can do. Never name the plugin's knobs, switches, modes, positions, tape types or models: their
        names differ between versions and are often wrong. Leave the plugin out of settings if you have nothing
        specific. The producer sets the final values by ear, so don't add that advice.
        """

    /// The answer's shape, enforced by structured outputs.
    static var answerSchema: [String: Any] { [
        "type": "object",
        "properties": [
            "refs": [
                "type": "array",
                "items": ["type": "string"],
                "description": "Refs of the plugins that fit the request, exactly as listed, best fit first",
            ],
            "settings": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "ref": ["type": "string", "description": "One of the refs above"],
                        "start": ["type": "string", "description": "What to aim for with this request, in one short line, without control names"],
                    ],
                    "required": ["ref", "start"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["refs", "settings"],
        "additionalProperties": false,
    ] }

    static func headers(key: String, model: ClaudeModel?) -> [String: String] {
        var headers = ["x-api-key": key, "anthropic-version": version, "content-type": "application/json"]
        if model?.hasServerFallback == true { headers["anthropic-beta"] = fallbackBeta }
        return headers
    }

    static func body(prompt: String, model: ClaudeModel) -> [String: Any] {
        var body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": 16000,
            "stream": true,
            "system": instructions,
            "messages": [["role": "user", "content": prompt]],
            // Ranking a short list needs little thought; low effort keeps the panel quick.
            "output_config": [
                "effort": "low",
                "format": ["type": "json_schema", "schema": answerSchema],
            ],
        ]
        if model.hasServerFallback { body["fallbacks"] = "default" }
        return body
    }

    static func request(prompt: String, model: ClaudeModel, key: String) throws -> URLRequest {
        var request = URLRequest(url: messagesURL, timeoutInterval: 60)
        request.httpMethod = "POST"
        for (field, value) in headers(key: key, model: model) { request.setValue(value, forHTTPHeaderField: field) }
        // The model writes the answer in the schema's order: sorted, "refs" come before "settings",
        // so the plugins show at once and their settings follow.
        request.httpBody = try JSONSerialization.data(withJSONObject: body(prompt: prompt, model: model), options: .sortedKeys)
        return request
    }

    /// Up to this many installed plugins go in a prompt when the code picked no candidates.
    static let inventoryLimit = 400

    /// What one question sends, and how the answer is checked and filled out.
    struct Prompt: Sendable {
        var text: String
        var constraints: AskResolver.Constraints
        /// The code-picked candidates, best first, to fill out a short answer; empty for the inventory.
        var ranked: [String] = []
    }

    /// What one question sends: the code-picked candidates when there are some, as the on-device
    /// model gets them; otherwise the installed plugins, which the larger context can hold, with
    /// the keyword hint the on-device tool prompt carries. Only listed refs may come back.
    static func prompt(for question: String, catalog: PluginCatalog, limit: Int = inventoryLimit) -> Prompt {
        let plan = AskEngine.plan(for: question, catalog: catalog)
        if let direct = plan.directPrompt { return Prompt(text: direct, constraints: plan.constraints, ranked: plan.ranked) }
        let listed = inventory(for: AskFallback.interpret(question), catalog: catalog, limit: limit)
        let refs = listed.map { PluginCatalog.ref(for: $0) }
        let lines = zip(refs, listed).map { PluginCatalog.summaryLine(ref: $0, plugin: catalog.plugins[$1]) }
        let heading = listed.count < catalog.plugins.count
            ? "Installed plugins (the \(listed.count) most relevant of \(catalog.plugins.count)):"
            : "Installed plugins:"
        return Prompt(text: plan.toolPrompt + "\n" + heading + "\n" + lines.joined(separator: "\n"),
                      constraints: .init(refs: Set(refs)))
    }

    /// The installed plugins' indices to list, up to `limit`. When there are more, the question's
    /// category, character and words pick them, so the cut isn't by scan order.
    static func inventory(for reading: AskInterpretation, catalog: PluginCatalog, limit: Int) -> [Int] {
        let indices = Array(catalog.plugins.indices)
        guard indices.count > limit else { return indices }
        let wanted = Set(reading.character)
        let scores = indices.map { index in
            let plugin = catalog.plugins[index]
            var score = 4 * wanted.intersection(plugin.character).count
            if let category = reading.category, plugin.categories.contains(category) { score += 6 }
            for word in reading.words { score += min(PluginSearch.score(word, plugin), 12) }
            return score
        }
        // Stable: equal scores keep catalog order.
        return indices
            .sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }
            .prefix(limit)
            .sorted()
    }

    /// One server-sent event of the streamed response.
    enum Event: Equatable {
        case text(String)
        case stop(String)
        case failure(ClaudeError)
        case other
    }

    /// Reads one line of the event stream; only `data:` lines carry anything.
    static func event(fromLine line: String) -> Event? {
        guard line.hasPrefix("data:") else { return nil }
        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        switch object["type"] as? String {
        case "content_block_delta":
            let delta = object["delta"] as? [String: Any]
            guard delta?["type"] as? String == "text_delta", let text = delta?["text"] as? String else { return .other }
            return .text(text)
        case "message_delta":
            guard let reason = (object["delta"] as? [String: Any])?["stop_reason"] as? String else { return .other }
            return .stop(reason)
        case "error":
            let error = object["error"] as? [String: Any]
            let type = error?["type"] as? String
            let message = error?["message"] as? String ?? "Unknown error"
            return .failure(type == "overloaded_error" ? .overloaded : .server(200, message))
        default:
            return .other
        }
    }

    /// Updates `usage` from one line of the event stream. The counts are running totals: `message_start`
    /// has the input, and each `message_delta` replaces what came before.
    static func readUsage(fromLine line: String, into usage: inout ClaudeUsage) {
        guard line.hasPrefix("data:"), line.contains(#""usage""#),
              let object = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any],
              let counts = (object["usage"] ?? (object["message"] as? [String: Any])?["usage"]) as? [String: Any] else { return }
        if let input = counts["input_tokens"] as? Int { usage.input = input }
        if let output = counts["output_tokens"] as? Int { usage.output = output }
    }

    /// The refs written so far. A ref counts once its closing quote has arrived, so a streaming
    /// "p1" isn't read as p1 when the model is writing p12.
    static func refs(inPartialAnswer text: String) -> [String] {
        if let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let refs = object["refs"] as? [String] {
            return refs
        }
        let refs = text.firstRange(of: #/"settings"/#).map { text[..<$0.lowerBound] } ?? text[...]
        return refs.matches(of: #/"(p\d+)"/#).map { String($0.output.1) }
    }

    /// The targets written so far, by ref; one counts once its object is complete.
    static func settings(inPartialAnswer text: String) -> [String: String] {
        var result: [String: String] = [:]
        for match in text.matches(of: #/\{\s*"ref"\s*:\s*"p\d+"\s*,\s*"start"\s*:\s*"(?:[^"\\]|\\.)*"\s*\}/#) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(match.output.utf8)) as? [String: String],
                  let ref = object["ref"],
                  let start = object["start"]?.split(whereSeparator: \.isNewline).joined(separator: " ").nilIfBlank
            else { continue }
            result[ref] = result[ref] ?? start
        }
        return result
    }
}

/// Answers Ask questions with Claude over the Messages API. Swift has no official Anthropic SDK,
/// so this speaks HTTPS directly.
nonisolated struct ClaudeProvider: AskProvider {
    let key: String
    var model: ClaudeModel = .current
    var session: URLSession = .shared
    /// Told what each answered request used, also when the answer was cut short. For the reports.
    var onUsage: (@Sendable (ClaudeUsage) -> Void)?

    func answer(_ question: String, catalog: PluginCatalog) -> AsyncThrowingStream<[AskSuggestion], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let prompt = ClaudeAPI.prompt(for: question, catalog: catalog)
                    let constraints = prompt.constraints
                    let request = try ClaudeAPI.request(prompt: prompt.text, model: model, key: key)
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var body = Data()
                        for try await byte in bytes { body.append(byte) }
                        throw ClaudeError.from(status: status, body: body)
                    }

                    var text = ""
                    var picks: [AskSuggestion] = []
                    var stopReason: String?
                    var usage = ClaudeUsage()
                    defer { onUsage?(usage) }
                    for try await line in bytes.lines {
                        if onUsage != nil { ClaudeAPI.readUsage(fromLine: line, into: &usage) }
                        switch ClaudeAPI.event(fromLine: line) {
                        case .text(let delta):
                            text += delta
                            var resolved = AskResolver.resolve(ClaudeAPI.refs(inPartialAnswer: text), in: catalog, constraints: constraints)
                            for (ref, start) in ClaudeAPI.settings(inPartialAnswer: text) {
                                guard let id = catalog.plugin(ref: ref)?.id,
                                      let index = resolved.firstIndex(where: { $0.id == id }) else { continue }
                                resolved[index].settings = start
                            }
                            if resolved != picks {
                                picks = resolved
                                continuation.yield(picks)
                            }
                        case .stop(let reason):
                            stopReason = reason
                        case .failure(let error):
                            throw error
                        case .other, nil:
                            break
                        }
                    }
                    // A refusal after some picks streamed keeps them rather than showing both.
                    if picks.isEmpty, stopReason == "refusal" { throw ClaudeError.refusal }
                    if picks.isEmpty, stopReason != "end_turn" { throw ClaudeError.badAnswer }
                    // As on device: a short answer is filled out from the code's ranked candidates.
                    continuation.yield(AskEngine.filled(picks, ranked: prompt.ranked, catalog: catalog))
                    continuation.finish()
                } catch let error as URLError where error.code != .cancelled {
                    continuation.finish(throwing: ClaudeError.from(error))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Checks a key with a free request (listing one model).
    static func check(key: String, session: URLSession = .shared) async -> Result<Void, ClaudeError> {
        var request = URLRequest(url: ClaudeAPI.modelsURL, timeoutInterval: 20)
        for (field, value) in ClaudeAPI.headers(key: key, model: nil) { request.setValue(value, forHTTPHeaderField: field) }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return status == 200 ? .success(()) : .failure(ClaudeError.from(status: status, body: data))
        } catch let error as URLError {
            return .failure(ClaudeError.from(error))
        } catch {
            return .failure(.server(0, error.localizedDescription))
        }
    }
}
