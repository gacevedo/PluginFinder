import Foundation
import Testing
@testable import PluginFinder

struct ReaperScriptTests {
    private func plugin(_ locations: [PluginLocation]) -> Plugin {
        Plugin(id: "fabfilter|proq4", name: "Pro-Q 4", vendor: "FabFilter", version: nil,
               formats: locations.map(\.format), tags: [], kind: .effect, locations: locations)
    }

    @Test func prefersVST3ThenAUThenCLAP() throws {
        let script = try #require(ReaperScript(plugin: plugin([
            PluginLocation(format: .au, path: "/Pro-Q 4.component", hostName: "FabFilter: Pro-Q 4"),
            PluginLocation(format: .clap, path: "/Pro-Q 4.clap", hostName: "Pro-Q 4"),
            PluginLocation(format: .vst3, path: "/Pro-Q 4.vst3", hostName: "FabFilter Pro-Q 4"),
            PluginLocation(format: .aax, path: "/Pro-Q 4.aaxplugin", hostName: "Pro-Q 4"),
        ])))
        #expect(script.items[0].choices.map(\.prefix) == ["VST3", "AU", "CLAP"])
        #expect(script.items[0].choices.map(\.ident) == ["/Pro-Q 4.vst3", "FabFilter: Pro-Q 4", nil])
    }

    @Test func triesThePreferredFormatFirst() throws {
        let all = plugin([
            PluginLocation(format: .au, path: "/Q.component", hostName: "FabFilter: Q"),
            PluginLocation(format: .clap, path: "/Q.clap", hostName: "Q"),
            PluginLocation(format: .vst3, path: "/Q.vst3", hostName: "Q"),
        ])
        let au = try #require(ReaperScript(plugin: all, preferring: .au))
        #expect(au.items[0].choices.map(\.prefix) == ["AU", "VST3", "CLAP"])
        let clap = try #require(ReaperScript(title: "Chain", plugins: [all, all], preferring: .clap))
        #expect(clap.items.map { $0.choices.map(\.prefix) } == Array(repeating: ["CLAP", "VST3", "AU"], count: 2))
        // Not installed in the preferred format: the others are still there.
        let vst3 = plugin([PluginLocation(format: .vst3, path: "/Q.vst3", hostName: "Q")])
        #expect(ReaperScript(plugin: vst3, preferring: .au)?.items[0].choices.map(\.prefix) == ["VST3"])
    }

    @Test func readsThePreferredFormat() throws {
        let suite = "InsertFormatTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(InsertFormat.preferred(in: defaults) == .vst3)
        defaults.set("AU", forKey: InsertFormat.defaultsKey)
        #expect(InsertFormat.preferred(in: defaults) == .au)
        defaults.set("AAX", forKey: InsertFormat.defaultsKey) // REAPER can't load it
        #expect(InsertFormat.preferred(in: defaults) == .vst3)
    }

    @Test func wavesAudioUnitsAreFoundAsVST3() throws {
        let script = try #require(ReaperScript(plugin: plugin([
            PluginLocation(format: .au, path: "/WaveShell.component", hostName: "Waves: Rogue Rack (m->s)"),
        ])))
        #expect(script.items[0].choices == [
            .init(prefix: "VST3", ident: nil, name: "Rogue Rack Mono/Stereo"),
            .init(prefix: "AU", ident: "Waves: Rogue Rack (m->s)", name: "Waves: Rogue Rack (m->s)"),
        ])
    }

    @Test func nothingToInsertWithoutAFormatReaperLoads() {
        #expect(ReaperScript(plugin: plugin([PluginLocation(format: .aax, path: "/a.aaxplugin", hostName: "a")])) == nil)
        #expect(ReaperScript(plugin: plugin([])) == nil)
        // Cached before the host name was kept.
        #expect(ReaperScript(plugin: plugin([PluginLocation(format: .au, path: "/a.component")])) == nil)
    }

    @Test func namesCannotEscapeTheLuaString() {
        #expect(ReaperScript.literal(#"a"..os.exit()--\"#) == #""a\034..os.exit()--\092""#)
        #expect(ReaperScript.literal("é\n") == #""\195\169\010""#)
    }

    @Test func scriptStartsWithTheRequest() throws {
        let script = try #require(ReaperScript(plugin: plugin([PluginLocation(format: .vst3, path: "/Q.vst3", hostName: "Q")])))
        let source = script.source(reply: URL(filePath: "/tmp/reply"), deadline: Date(timeIntervalSince1970: 100), body: "BODY")
        #expect(source.contains(#"reply = "/tmp/reply""#))
        #expect(source.contains("deadline = 100"))
        #expect(source.contains(#"{ prefix = "VST3", ident = "/Q.vst3", name = "Q" }"#))
        #expect(source.hasSuffix("}\nBODY"))
    }

    @Test func aChainKeepsItsOrderAndItsGaps() throws {
        let eq = plugin([PluginLocation(format: .vst3, path: "/Q.vst3", hostName: "Q")])
        let script = try #require(ReaperScript(title: "Vocal chain", plugins: [eq, plugin([]), eq]))
        // A step that isn't installed stays as an empty item, so REAPER's reply numbers still fit.
        #expect(script.items.map(\.choices.count) == [1, 0, 1])
        #expect(ReaperScript(title: "Vocal chain", plugins: [plugin([])]) == nil)
    }

    @Test func readsTheOutcome() throws {
        var chain = try #require(ReaperScript(plugin: plugin([PluginLocation(format: .vst3, path: "/Q.vst3", hostName: "Q")])))
        let single = chain
        chain.items = ["A", "B", "C"].map { .init(name: $0, choices: []) }
        typealias Failure = ReaperBridge.Failure
        #expect(Failure(reply: "done", script: chain) == nil)
        #expect(Failure(reply: "done\nnot-found 1\nnot-loaded 3", script: chain) == .leftOut(["A", "C"]))
        #expect(Failure(reply: "done\nnot-found 1", script: single) == .notFound)
        #expect(Failure(reply: "done\nnot-loaded 1", script: single) == .notLoaded)
        #expect(Failure(reply: "no-track", script: chain) == .noTrack)
        #expect(Failure(reply: "error", script: chain) == .failed)
        #expect(Failure(reply: "", script: chain) == .failed)
    }

    @Test func scannedNamesReachTheMergedPlugin() {
        let merged = PluginMerger.merge([DiscoveredPlugin(
            name: "FabFilter Pro-Q 4", vendor: "FabFilter", vendorIsReliable: true, format: .au,
            hostName: "FabFilter: FabFilter Pro-Q 4"
        )])
        #expect(merged.first?.name == "Pro-Q 4")
        #expect(merged.first?.locations.first?.hostName == "FabFilter: FabFilter Pro-Q 4")
    }

    @Test func oldCachesStillDecode() throws {
        let data = Data(#"[{"format":"AU","path":"/a.component"}]"#.utf8)
        #expect(try JSONDecoder().decode([PluginLocation].self, from: data).first?.hostName == nil)
    }

    @Test func keepsTheSettingsFolderOfTheRunningCopy() {
        #expect(ReaperBridge.settingsArguments(in: ["REAPER", "-newinst", "-cfgfile", "/a b/reaper.ini", "x.rpp"])
                == ["-cfgfile", "/a b/reaper.ini"])
        #expect(ReaperBridge.settingsArguments(in: ["REAPER", "-cfgfile"]).isEmpty)
    }

    @Test func readsProcessArguments() {
        let buffer = withUnsafeBytes(of: Int32(3)) { Array($0) } + Array("/bin/x\0\0\0x\0\0-b\0HOME=/\0".utf8)
        #expect(ProcessArguments.parse(buffer) == ["x", "", "-b"])
        #expect(ProcessArguments.parse([1]).isEmpty)
        #expect(ProcessArguments.of(getpid()).first == CommandLine.arguments.first)
    }
}

@MainActor
struct InsertionTests {
    private let plugin = Plugin(id: "q", name: "Q", formats: [.vst3], tags: [],
                                locations: [PluginLocation(format: .vst3, path: "/Q.vst3", hostName: "Q")])

    private var script: ReaperScript { ReaperScript(plugin: plugin)! }

    private func state(_ insert: ((ReaperScript) async throws -> Void)?) -> PanelState {
        let state = PanelState(ask: AskModel(lookUpKey: { .missing }))
        state.insert = insert
        return state
    }

    @Test func insertsOnlyOverReaper() {
        #expect(!state(nil).canInsert(plugin))
        #expect(state { _ in }.canInsert(plugin))
        #expect(ReaperBridge(app: .current) == nil)
    }

    @Test func offersAChainOnlyOverReaper() {
        var compressor = plugin
        compressor.categories = [.compressor]
        let state = state { _ in }
        #expect(state.insertableChain == nil)
        state.ask.ask("vocal chain", plugins: [compressor])
        #expect(state.insertableChain?.title == "Vocal chain")
        #expect(state.insertableChain?.items.contains { $0.name == "Q" && !$0.choices.isEmpty } == true)
        state.insert = nil
        #expect(state.insertableChain == nil)
    }

    @Test func closesWhenInserted() async {
        let state = state { _ in }
        var closed = false
        await state.insert(script) { closed = true }
        #expect(closed)
        #expect(state.insertion == .idle)
    }

    @Test func staysOpenWithTheProblem() async {
        let state = state { _ in throw ReaperBridge.Failure.noTrack }
        var closed = false
        await state.insert(script) { closed = true }
        #expect(!closed)
        #expect(state.insertion == .failed("Select a track in REAPER first."))
        state.clearInsertionFailure()
        #expect(state.insertion == .idle)
    }

    @Test func aLateReplyLeavesAReopenedPanelAlone() async {
        let state = state { _ in }
        state.insert = { _ in state.resetInsertion() } // the panel was closed and opened meanwhile
        var closed = false
        await state.insert(script) { closed = true }
        #expect(!closed)
    }
}
