import AudioToolbox
import Foundation
import Testing
@testable import PluginFinder

struct WrapperMessageTests {
    @Test func requestsMatchThePluginsJSON() throws {
        func decode(_ json: String) throws -> WrapperRequest { try JSONDecoder().decode(WrapperRequest.self, from: Data(json.utf8)) }
        #expect(try decode(#"{"type":"hello","version":1}"#) == .hello(version: 1))
        #expect(try decode(#"{"type":"ask","id":3,"question":"muddy vocal"}"#) == .ask(id: 3, question: "muddy vocal"))
        #expect(try decode(#"{"type":"cancel"}"#) == .cancel)
        #expect(throws: DecodingError.self) { try decode(#"{"type":"scan"}"#) }
    }

    @Test func repliesSurviveARoundTrip() throws {
        let item = WrapperAnswer.Item(name: "Q\n4", vendor: "V", formats: ["AU"], installed: true, reason: "1. Cut", settings: nil)
        for reply: WrapperReply in [.hello(version: 1, app: "0.1"), .results(id: 1, WrapperAnswer(chain: "Vocal chain", items: [item])),
                                    .done(id: 1), .failed(id: nil, message: "no")] {
            let data = try JSONEncoder().encode(reply)
            #expect(!data.contains(UInt8(ascii: "\n"))) // one line each
            #expect(try JSONDecoder().decode(WrapperReply.self, from: data) == reply)
        }
    }

    @Test func linesArriveInPieces() throws {
        var buffer = LineBuffer(limit: 8)
        #expect(try buffer.append(Data("ab".utf8)).isEmpty)
        #expect(try buffer.append(Data("c\n\nde\nf".utf8)) == [Data("abc".utf8), Data("de".utf8)])
        #expect(try buffer.append(Data("\n".utf8)) == [Data("f".utf8)])
        #expect(throws: LineBuffer.TooLong.self) { try buffer.append(Data("123456789".utf8)) }
    }

    @Test func resultsSayWhatToLoad() throws {
        let unit = DiscoveredPlugin(name: "Pro-Q 4", vendor: "FabFilter", vendorIsReliable: true, format: .au, kind: .effect,
                                    hostName: "FabFilter: Pro-Q 4", audioUnit: "aumf,FQ4p,FabF")
        let vst3 = DiscoveredPlugin(name: "Pro-Q 4", vendor: "FabFilter", vendorIsReliable: true, format: .vst3,
                                    url: URL(fileURLWithPath: "/Q.vst3"), hostName: "FabFilter Pro-Q 4")
        var plugin = try #require(PluginMerger.merge([unit, vst3]).first)
        // The codes come back from the cache.
        plugin.locations = try JSONDecoder().decode([PluginLocation].self, from: JSONEncoder().encode(plugin.locations))

        typealias Loadable = WrapperAnswer.Loadable
        let au = Loadable(format: .au, id: "aumf,FQ4p,FabF", name: "FabFilter: Pro-Q 4")
        let bundle = Loadable(format: .vst3, id: "/Q.vst3", name: "FabFilter Pro-Q 4")
        #expect(Loadable.all(for: plugin, preferring: .vst3) == [bundle, au])
        #expect(Loadable.all(for: plugin, preferring: .au) == [au, bundle])
        #expect(Loadable.problem(with: plugin) == nil)

        plugin.kind = .instrument
        #expect(Loadable.problem(with: plugin) == "instrument")
        plugin.kind = .effect
        plugin.locations = [PluginLocation(format: .aax, path: "/Q.aaxplugin", hostName: "Q")]
        #expect(Loadable.problem(with: plugin) == "can't be loaded here")
        plugin.formats = []
        #expect(Loadable.problem(with: plugin) == "not installed")
    }

    @Test func audioUnitCodesKeepTheirSpaces() {
        let description = AudioComponentDescription(componentType: 0x61756678, componentSubType: 0x4142_2043, componentManufacturer: 0x2155_4144,
                                                    componentFlags: 0, componentFlagsMask: 0)
        #expect(AudioUnitScanner.codes(description) == "aufx,AB C,!UAD")
    }

    /// Caches from before the codes were kept still load.
    @Test func readsLocationsWithoutCodes() throws {
        let old = Data(#"[{"format":"AU","path":"/Q.component","hostName":"V: Q"}]"#.utf8)
        #expect(try JSONDecoder().decode([PluginLocation].self, from: old).first?.audioUnit == nil)
    }

    @Test func theWrapperIsNotListed() {
        func found(_ name: String, _ vendor: String) -> DiscoveredPlugin {
            DiscoveredPlugin(name: name, vendor: vendor, vendorIsReliable: true, format: .au)
        }
        #expect(WrapperProtocol.isWrapper(found("PluginFinder", "PluginFinder")))
        #expect(!WrapperProtocol.isWrapper(found("PluginFinder", "Someone else")))
    }
}

@MainActor
struct WrapperServerTests {
    /// Short: a socket path has to fit in 104 bytes.
    private let path = "/tmp/pf-\(UUID().uuidString.prefix(8)).sock"

    private func plugin(_ name: String, _ category: PluginCategory) -> Plugin {
        Plugin(id: name, name: name, vendor: "V", version: nil, formats: [.vst3], tags: [], kind: .effect, locations: [], categories: [category])
    }

    private func server() -> WrapperServer {
        let plugins = [plugin("Q", .eq), plugin("Squash", .compressor)]
        return WrapperServer(path: path, plugins: { plugins }, makeModel: { AskModel(lookUpKey: { .missing }) })
    }

    /// Connects like the plugin does, waiting for the server to be up.
    private func connect() async throws -> Client {
        for _ in 0..<200 {
            if let client = Client(path: path) { return client }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CancellationError()
    }

    @Test(.timeLimit(.minutes(1))) func answersAChain() async throws {
        let server = server()
        server.start()
        defer { server.stop(); unlink(path) }
        let client = try await connect()
        client.send(#"{"type":"hello","version":1}"#)
        guard case .hello(1, _) = await client.next() else { Issue.record("no hello"); return }

        client.send(#"{"type":"ask","id":7,"question":"vocal chain"}"#)
        guard case .results(7, let answer) = await client.next() else { Issue.record("no results"); return }
        #expect(answer.chain == "Vocal chain")
        #expect(answer.items.contains { $0.name == "Squash" && $0.installed && $0.reason != nil })
        #expect(await client.next() == .done(id: 7))

        client.send(#"{"type":"ask","id":8,"question":"testing"}"#)
        #expect(await client.next() == .failed(id: 8, message: AskEngine.unclear))
        client.send("nonsense")
        guard case .failed(nil, _) = await client.next() else { Issue.record("no error"); return }
    }

    @Test(.timeLimit(.minutes(1))) func refusesOtherVersionsAndRunawayClients() async throws {
        let server = server()
        server.start()
        defer { server.stop(); unlink(path) }

        let old = try await connect()
        old.send(#"{"type":"hello","version":99}"#)
        guard case .hello(WrapperProtocol.version, _) = await old.next() else { Issue.record("no hello"); return }
        #expect(await old.next() == nil)

        let rude = try await connect()
        rude.send(#"{"type":"ask","id":1,"question":"vocal chain"}"#)
        #expect(await rude.next() == nil)

        let runaway = try await connect()
        runaway.send(String(repeating: "x", count: WrapperProtocol.maxLineBytes + 10))
        #expect(await runaway.next() == nil)
    }

    @Test(.timeLimit(.minutes(1))) func onlyThisUserCanOpenTheSocket() async throws {
        let server = server()
        server.start()
        defer { server.stop(); unlink(path) }
        _ = try await connect()
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test(.timeLimit(.minutes(1))) func takesOverWhenTheOtherCopyQuits() async throws {
        var first: WrapperListener? = try WrapperListener(path: path) { _ in }
        defer { unlink(path) }
        #expect(throws: WrapperListener.Failure.inUse) { try WrapperListener(path: path) { _ in } }

        let server = server()
        server.start(retryingEvery: .milliseconds(20))
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(60))
        withExtendedLifetime(first) {}
        first = nil
        for _ in 0..<100 { // the first connections may still reach the old copy
            if let client = Client(path: path) {
                client.send(#"{"type":"hello","version":1}"#)
                if case .hello = await client.next() { return }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("never took over")
    }
}

/// The plugin's end of the socket, built on the same connection type.
private final class Client {
    private let descriptor: Int32
    private let connection: WrapperConnection

    init?(path: String) {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard (try? WrapperListener.withAddress(path) { Darwin.connect(descriptor, $0, $1) }) == 0 else {
            Darwin.close(descriptor)
            return nil
        }
        self.descriptor = descriptor
        connection = WrapperConnection(descriptor: descriptor)
    }

    deinit { connection.close() }

    func send(_ line: String) {
        let data = Data((line + "\n").utf8)
        _ = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    }

    func next() async -> WrapperReply? {
        for await line in connection.lines { return try? JSONDecoder().decode(WrapperReply.self, from: line) }
        return nil
    }
}
