import Foundation
import Testing
@testable import PluginFinder

struct FavoritesTests {
    private func plugin(_ name: String, favorite: Bool = false) -> Plugin {
        Plugin(id: name, name: name, vendor: "V", version: nil, formats: [.au], tags: [], kind: .effect, locations: [],
               categories: [.compressor], isFavorite: favorite)
    }

    @Test func breakTiesButDontBeatBetterMatches() {
        let plugins = [plugin("Comp A"), plugin("Comp B", favorite: true), plugin("My Comp", favorite: true)]
        #expect(PluginSearch.results(for: "comp", in: plugins).map(\.name) == ["Comp B", "Comp A", "My Comp"])
        #expect(PluginSearch.results(for: "", in: plugins).map(\.name) == ["Comp B", "My Comp", "Comp A"])
        #expect(PluginSearch.results(for: "", in: plugins, filter: PluginFilter(favoritesOnly: true)).count == 2)

        let found = PluginCatalog(plugins: plugins).candidates(for: AskFallback.interpret("compressor"), limit: 1)
        #expect(found.first?.plugin.isFavorite == true)
    }

    @Test func aFavoriteStandsForItsFamily() {
        let plugins = [plugin("Zed"), plugin("Zed Legacy", favorite: true)]
        #expect(PluginFamily.collapse(plugins, plugin: { $0 }, score: { _ in 1 }).map(\.name) == ["Zed Legacy"])
        let layouts = [plugin("Zed (m)"), plugin("Zed (s)")]
        #expect(PluginFamily.collapse(layouts, plugin: { $0 }, score: { _ in 1 }).count == 1)
        let twins = [plugin("UAD Zed", favorite: true), plugin("UADx Zed")]
        #expect(PluginFamily.mergingPlatforms(twins, plugin: { $0 }, score: { _ in 1 }).map(\.name) == ["UAD Zed"])
    }

    /// ⌘D in the list of everything moves the plugin up; the next ⌘D has to mean the same plugin.
    @MainActor @Test func selectionFollowsAFavorite() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = FavoritesFile(url: folder.appending(path: "Favorites.json"))
        let store = PluginStore(container: nil, editsFile: nil, favoritesFile: file)
        store.show([plugin("A"), plugin("B"), plugin("C")])
        let state = PanelState(ask: AskModel(lookUpKey: { .missing }))
        state.mode = .search
        state.selection = 2
        #expect(state.handleCommand("d", store: store))
        #expect(state.results(in: store.plugins).map(\.name) == ["C", "A", "B"])
        #expect(state.selected(in: store.plugins)?.name == "C")
        #expect(try file.load() == ["C"])
        #expect(state.handleCommand("d", store: store))
        #expect(state.results(in: store.plugins).map(\.name) == ["A", "B", "C"])
        #expect(state.selected(in: store.plugins)?.name == "C")
        #expect(!state.handleCommand("c", store: store))
    }

    @Test func fileSurvivesARoundTrip() throws {
        let file = FavoritesFile(url: .temporaryDirectory.appending(path: "\(UUID().uuidString)/Favorites.json"))
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        #expect(try file.load().isEmpty)
        try file.save(["b", "a"])
        #expect(try file.load() == ["a", "b"])
    }
}

@MainActor
struct AskHistoryTests {
    private func withHistory(_ body: (AskHistory, UserDefaults) throws -> Void) throws {
        let suite = "AskHistoryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(AskHistory(defaults: defaults), defaults)
    }

    @Test func keepsTheLatestOnce() throws {
        try withHistory { history, defaults in
            ["one", "two", " One ", "  "].forEach(history.add)
            #expect(history.questions == ["One", "two"])
            #expect(AskHistory(defaults: defaults).questions == ["One", "two"])
            (0..<30).forEach { history.add("q\($0)") }
            #expect(history.questions.count == AskHistory.limit)
            history.clear()
            #expect(AskHistory(defaults: defaults).questions.isEmpty)
        }
    }

    @Test func arrowsGoThroughEarlierQuestions() throws {
        try withHistory { history, _ in
            let state = PanelState(ask: AskModel(lookUpKey: { .missing }), history: history)
            #expect(!state.canRecall)
            ["old", "new"].forEach(history.add)
            for (delta, expected) in [(1, "new"), (1, "old"), (1, "old"), (-1, "new"), (-1, "")] {
                #expect(state.canRecall)
                state.recall(delta)
                state.queryChanged()
                #expect(state.query == expected)
            }
            state.recall(1)
            state.query = "new plugin"
            state.queryChanged()
            #expect(state.recalled == nil && !state.canRecall)
        }
    }

    @Test func remembersQuestionsThatMadeSense() throws {
        try withHistory { history, _ in
            let state = PanelState(ask: AskModel(lookUpKey: { .missing }), history: history)
            var plugin = Plugin(id: "a", name: "Zed", vendor: "V", version: nil, formats: [.au], tags: [], kind: .effect, locations: [])
            plugin.categories = [.compressor]
            state.query = "testing"
            state.sendQuestion(plugins: [plugin])
            #expect(history.questions.isEmpty)
            state.query = "vocal chain"
            state.sendQuestion(plugins: [plugin])
            state.showAlternatives(to: plugin, in: [plugin])
            #expect(history.questions == ["alternatives to Zed", "vocal chain"])
            #expect(state.mode == .ask && !state.isNewQuestion)
        }
    }
}
