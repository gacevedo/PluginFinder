import Foundation
import Security
import Testing
@testable import PluginFinder

struct ClaudeProviderTests {
    private func plugin(_ name: String, _ vendor: String, _ categories: [PluginCategory], _ character: [PluginCharacter] = []) -> Plugin {
        var plugin = Plugin(id: "\(vendor)|\(name)", name: name, vendor: vendor, version: nil, formats: [.au],
                            tags: [], kind: .effect, locations: [])
        plugin.categories = categories
        plugin.character = character
        return plugin
    }

    private var catalog: PluginCatalog {
        PluginCatalog(plugins: [
            plugin("Pro-C 2", "FabFilter", [.compressor], [.clean, .modern]),
            plugin("CLA-2A", "Waves", [.compressor], [.opto, .vintage, .colored]),
            plugin("Decapitator", "Soundtoys", [.saturation], [.analog, .colored]),
        ])
    }

    // MARK: - Routing

    @Test func routesByChoiceAndKey() {
        #expect(AskRoute.automatic.backend(hasKey: true) == .claude)
        #expect(AskRoute.automatic.backend(hasKey: false) == .apple)
        #expect(AskRoute.onDevice.backend(hasKey: true) == .apple)
        #expect(AskRoute.cloud.backend(hasKey: true) == .claude)
        #expect(AskRoute.cloud.backend(hasKey: false) == .missingKey)
    }

    // MARK: - Request

    @Test func requestAsksForJSONAtLowEffortWithFallback() throws {
        let body = ClaudeAPI.body(prompt: "Request: x", model: .opus)
        #expect(body["model"] as? String == "claude-opus-5-5")
        #expect(body["stream"] as? Bool == true)
        #expect(body["fallbacks"] as? String == "default")
        #expect(body["thinking"] == nil)
        let config = try #require(body["output_config"] as? [String: Any])
        #expect(config["effort"] as? String == "low")
        #expect((config["format"] as? [String: Any])?["type"] as? String == "json_schema")
        #expect(ClaudeAPI.headers(key: "k", model: .opus)["anthropic-beta"] == ClaudeAPI.fallbackBeta)
        #expect(ClaudeAPI.headers(key: "k", model: .opus)["anthropic-version"] == "2026-10-21")
        // The body must serialize: JSONSerialization throws on anything it can't encode.
        _ = try ClaudeAPI.request(prompt: "Request: x", model: .opus, key: "k")
    }

    @Test func haikuHasNoServerFallback() {
        #expect(ClaudeAPI.body(prompt: "x", model: .haiku)["fallbacks"] == nil)
        #expect(ClaudeAPI.headers(key: "k", model: .haiku)["anthropic-beta"] == nil)
    }

    @Test func promptCarriesCodePickedCandidates() {
        let prompt = ClaudeAPI.prompt(for: "vintage compressor", catalog: catalog)
        #expect(prompt.text.contains("CLA-2A"))
        #expect(!prompt.text.contains("Decapitator"))
        #expect(prompt.constraints.category == .compressor)
        #expect(!prompt.ranked.isEmpty)
    }

    @Test func inventoryPromptKeepsTheKeywordHintAndOnlyListedRefs() {
        // No EQ installed: no code-picked candidates, so the inventory goes with the hint.
        let prompt = ClaudeAPI.prompt(for: "fix muddy vocal", catalog: catalog)
        #expect(prompt.text.contains("Keyword hint: category eq"))
        #expect(prompt.text.contains("Installed plugins:"))
        #expect(prompt.constraints.refs == ["p1", "p2", "p3"])
        #expect(prompt.ranked.isEmpty)
        #expect(AskResolver.resolve(["p4"], in: catalog, constraints: prompt.constraints).isEmpty)
    }

    @Test func truncatedInventoryKeepsTheMostRelevantPlugins() {
        let filler = (1...5).map { plugin("Synth \($0)", "Acme", [.instrument]) }
        let catalog = PluginCatalog(plugins: filler + [plugin("Decapitator", "Soundtoys", [.saturation], [.analog, .colored])])
        let prompt = ClaudeAPI.prompt(for: "fix muddy vocal like decapitator", catalog: catalog, limit: 2)
        #expect(prompt.text.contains("Decapitator"))
        #expect(prompt.text.contains("the 2 most relevant of 6"))
        #expect(prompt.constraints.refs?.count == 2)
        #expect(prompt.constraints.refs?.contains("p6") == true)
    }

    // MARK: - Keychain and fallback

    @Test func tellsAFailedKeychainReadFromAMissingKey() {
        #expect(APIKeyStore.lookup(status: errSecSuccess, data: Data("sk-ant-1".utf8)) == .found("sk-ant-1"))
        #expect(APIKeyStore.lookup(status: errSecItemNotFound, data: nil) == .missing)
        #expect(APIKeyStore.lookup(status: errSecInteractionNotAllowed, data: nil) == .failed(errSecInteractionNotAllowed))
        #expect(APIKeyStore.lookup(status: errSecAuthFailed, data: nil).key == nil)
    }

    @Test func automaticFallsBackWhenClaudeCantAnswer() {
        #expect(ClaudeError.offline.fallsBackToDevice)
        #expect(ClaudeError.overloaded.fallsBackToDevice)
        #expect(ClaudeError.rateLimited("").fallsBackToDevice)
        #expect(ClaudeError.refusal.fallsBackToDevice)
        #expect(ClaudeError.server(503, "").fallsBackToDevice)
        #expect(!ClaudeError.server(400, "").fallsBackToDevice)
        #expect(!ClaudeError.unauthorized.fallsBackToDevice)
        #expect(!ClaudeError.billing.fallsBackToDevice)
    }

    // MARK: - Response

    @Test func readsStreamEvents() {
        #expect(ClaudeAPI.event(fromLine: "event: content_block_delta") == nil)
        #expect(ClaudeAPI.event(fromLine: #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"re"}}"#) == .text(#"{"re"#))
        #expect(ClaudeAPI.event(fromLine: #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#) == .other)
        #expect(ClaudeAPI.event(fromLine: #"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#) == .stop("refusal"))
        #expect(ClaudeAPI.event(fromLine: #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#) == .failure(.overloaded))
    }

    @Test func readsUsageAsRunningTotals() {
        var usage = ClaudeUsage()
        for line in [
            #"data: {"type":"message_start","message":{"id":"msg_1","usage":{"input_tokens":1400,"output_tokens":1}}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\"usage\""}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":400}}"#,
        ] { ClaudeAPI.readUsage(fromLine: line, into: &usage) }
        #expect(usage == ClaudeUsage(input: 1400, output: 400))
        #expect(abs(usage.cost(.opus) - 0.0136) < 1e-9)
    }

    @Test func readsOnlyFinishedRefsFromAPartialAnswer() {
        #expect(ClaudeAPI.refs(inPartialAnswer: #"{"refs":["p2","p1"#) == ["p2"])
        #expect(ClaudeAPI.refs(inPartialAnswer: #"{"refs":["p2","p12"]}"#) == ["p2", "p12"])
        #expect(ClaudeAPI.refs(inPartialAnswer: "") == [])
    }

    @Test func readsSettingsAsTheyComplete() {
        let partial = #"{"refs":["p2","p1"],"settings":[{"ref":"p2","start":"Peak reduction for 3 dB, \"Compress\" mode"},{"ref":"p1","start":"4:1 ra"#
        #expect(ClaudeAPI.refs(inPartialAnswer: partial) == ["p2", "p1"])
        #expect(ClaudeAPI.settings(inPartialAnswer: partial) == ["p2": "Peak reduction for 3 dB, \"Compress\" mode"])
        // A ref only in settings isn't a pick.
        #expect(ClaudeAPI.refs(inPartialAnswer: #"{"refs":["p2"],"settings":[{"ref":"p3","#) == ["p2"])
        #expect(ClaudeAPI.settings(inPartialAnswer: #"{"refs":["p2"],"settings":[]}"#).isEmpty)
    }

    @Test func asksForRefsBeforeSettings() throws {
        let request = try ClaudeAPI.request(prompt: "x", model: .opus, key: "k")
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        let refs = try #require(body.range(of: #""refs":{"#)), settings = try #require(body.range(of: #""settings":{"#))
        #expect(refs.lowerBound < settings.lowerBound)
    }

    @Test func attachesSettingsToTheirPlugin() async throws {
        let provider = ClaudeProvider(key: "settings", model: .opus, session: stubSession)
        var last: [AskSuggestion] = []
        for try await suggestions in provider.answer("compressor for vocals", catalog: catalog) { last = suggestions }
        #expect(last.map(\.plugin.name) == ["CLA-2A", "Pro-C 2"])
        #expect(last.map(\.settings) == ["3 dB of gain reduction", nil]) // the filled-in plugin has none
    }

    @Test func mapsHTTPErrors() {
        let body = Data(#"{"type":"error","error":{"type":"rate_limit_error","message":"Slow down"}}"#.utf8)
        #expect(ClaudeError.from(status: 401, body: Data()) == .unauthorized)
        #expect(ClaudeError.from(status: 429, body: body) == .rateLimited("Slow down"))
        #expect(ClaudeError.from(status: 529, body: Data()) == .overloaded)
        #expect(ClaudeError.from(URLError(.notConnectedToInternet)) == .offline)
    }

    // MARK: - Grading (ClaudeEval), against the same stub

    /// None of the stub's refs is a compressor, so these answers are the code's candidates.
    private let passing = AskEval.Case(question: "compress a vocal", inventory: .starter, first: ["TDR Kotelnikov", "AUDynamicsProcessor", "AUMultibandCompressor"])
    private let failing = AskEval.Case(question: "compress a vocal", inventory: .starter, first: ["Not there"])

    @Test func asksOnlyFailuresAgain() async {
        let report = await ClaudeEval.run([passing, failing], key: "good", model: .opus, session: stubSession)
        #expect(report.results.map(\.answers.count) == [1, 1 + ClaudeEval.retries])
        #expect(report.requests == 2 + ClaudeEval.retries)
        #expect(report.usage.output == 12 * report.requests)
        #expect(report.summary.hasPrefix("1 of 2 first answers pass."))
    }

    @Test func tellsClaudesPicksFromTheOnesCodeFilledIn() async {
        let report = await ClaudeEval.run([passing], key: "empty", model: .opus, session: stubSession)
        #expect(report.results.first?.answers.first?.picked == 0)
        #expect(report.results.first?.answers.first?.names.isEmpty == false)
    }

    @Test func gradingStopsAtTheSpendingLimit() async {
        let report = await ClaudeEval.run([failing, failing], key: "good", model: .opus, session: stubSession, limit: 0.0001)
        #expect(report.requests == 1)
        #expect(report.stopped != nil)
    }

    @Test func gradingStopsOnARejectedKey() async {
        let report = await ClaudeEval.run([passing, passing], key: "bad", model: .opus, session: stubSession)
        #expect(report.requests == 1)
        #expect(report.stopped != nil)
        #expect(report.summary.contains("0 of 0"))
    }

    // MARK: - End to end, against a stubbed server

    private var stubSession: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ClaudeStub.self]
        return URLSession(configuration: configuration)
    }

    @Test func streamsResolvedSuggestions() async throws {
        let provider = ClaudeProvider(key: "good", model: .opus, session: stubSession)
        var last: [AskSuggestion] = []
        for try await suggestions in provider.answer("compressor for vocals", catalog: catalog) { last = suggestions }
        // p3 (Decapitator) is outside the compressor candidates and is dropped.
        #expect(last.map(\.plugin.name) == ["CLA-2A", "Pro-C 2"])
    }

    @Test func fillsAShortAnswerFromTheRankedCandidates() async throws {
        let provider = ClaudeProvider(key: "empty", model: .opus, session: stubSession)
        var last: [AskSuggestion] = []
        for try await suggestions in provider.answer("compressor for vocals", catalog: catalog) { last = suggestions }
        #expect(Set(last.map(\.plugin.name)) == ["CLA-2A", "Pro-C 2"])
    }

    @Test func keepsPicksWhenARefusalFollowsThem() async throws {
        let provider = ClaudeProvider(key: "refuse", model: .opus, session: stubSession)
        var last: [AskSuggestion] = []
        for try await suggestions in provider.answer("compressor for vocals", catalog: catalog) { last = suggestions }
        #expect(last.first?.plugin.name == "CLA-2A")
    }

    @Test func reportsARejectedKey() async {
        let provider = ClaudeProvider(key: "bad", model: .opus, session: stubSession)
        await #expect(throws: ClaudeError.unauthorized) {
            for try await _ in provider.answer("vintage compressor", catalog: catalog) {}
        }
    }
}

/// Answers by API key: "good" streams an answer, "empty" an empty one, "refuse" one pick and then
/// a refusal; anything else is rejected.
nonisolated final class ClaudeStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "x-api-key") ?? ""
        let streams = ["good": Self.stream, "empty": Self.emptyStream, "refuse": Self.refusalStream, "settings": Self.settingsStream]
        let good = streams[key] != nil
        let body = good ? streams[key]! : #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: good ? 200 : 401, httpVersion: "HTTP/1.1",
                                       headerFields: ["content-type": good ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static let stream = [
        #"event: message_start"#,
        #"data: {"type":"message_start","message":{"id":"msg_1","type":"message"}}"#,
        "",
        #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"refs\":[\"p2\","}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\"p3\",\"p1\"]}"}}"#,
        #"data: {"type":"content_block_stop","index":0}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":12}}"#,
        #"data: {"type":"message_stop"}"#,
        "",
    ].joined(separator: "\n")

    private static let emptyStream = [
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"refs\":[]}"}}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#,
        "",
    ].joined(separator: "\n")

    private static let settingsStream = [
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"refs\":[\"p2\"],\"settings\":[{\"ref\":\"p2\","}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\"start\":\"3 dB of gain reduction\"},{\"ref\":\"p3\",\"start\":\"Drive 4\"}]}"}}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#,
        "",
    ].joined(separator: "\n")

    private static let refusalStream = [
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"refs\":[\"p2\","}}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#,
        "",
    ].joined(separator: "\n")
}
