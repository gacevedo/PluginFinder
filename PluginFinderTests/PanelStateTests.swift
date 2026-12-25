import Foundation
import Testing
@testable import PluginFinder

@MainActor
struct PanelStateTests {
    @Test func emptyingTheFieldClearsAskResults() {
        let state = PanelState(ask: AskModel(lookUpKey: { .missing }))
        state.mode = .ask
        state.query = "compress vocal"
        // With no plugins the fallback or the model has nothing to show, but the question is recorded.
        state.ask.ask(state.query, plugins: [])
        #expect(state.ask.question == "compress vocal")

        state.query = "compress"
        state.queryChanged()
        #expect(state.ask.question == "compress vocal") // edits keep the answer until ↩

        state.query = "  "
        state.queryChanged()
        #expect(state.ask.question.isEmpty)
        #expect(state.ask.phase == .idle)
        #expect(state.selection == 0)
    }

    private func plugin(_ name: String) -> Plugin {
        Plugin(id: name, name: name, vendor: "FabFilter", version: nil, formats: [.au], tags: [], kind: .effect, locations: [])
    }

    @Test func opensInAskUnlessChosenOtherwise() throws {
        let suite = "PanelModeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(PanelMode.opening(in: defaults) == .ask)
        defaults.set("search", forKey: PanelMode.defaultsKey)
        #expect(PanelMode.opening(in: defaults) == .search)
        defaults.set("ask", forKey: PanelMode.defaultsKey)
        defaults.set(false, forKey: AskSettings.enabledKey)
        #expect(PanelMode.opening(in: defaults) == .search)
    }

    @Test func nameMatchesAreChosenOnlyWithTheArrows() {
        let state = PanelState(ask: AskModel(lookUpKey: { .missing }))
        let plugins = [plugin("Pro-C 2"), plugin("Pro-Q 4")]
        state.query = "pro"
        let matches = state.nameMatches(in: plugins)
        #expect(matches.map(\.name) == ["Pro-C 2", "Pro-Q 4"])
        #expect(state.selectedMatch == nil)

        state.moveMatch(-1, in: matches)
        #expect(state.selectedMatch == nil)
        state.moveMatch(1, in: matches)
        #expect(state.selectedMatch == "Pro-C 2")
        state.moveMatch(1, in: matches)
        state.moveMatch(1, in: matches)
        #expect(state.selectedMatch == "Pro-Q 4") // stops at the last one
        state.moveMatch(-1, in: matches)
        state.moveMatch(-1, in: matches)
        #expect(state.selectedMatch == nil) // back to the question

        state.moveMatch(1, in: matches)
        state.query = "pro-q"
        state.queryChanged()
        #expect(state.selectedMatch == nil)
    }

    @Test func nameMatchesGiveWayToTheAnswer() {
        let state = PanelState(ask: AskModel(lookUpKey: { .missing }))
        let plugins = [plugin("Vocal Chain Maker")]
        state.query = "vocal chain"
        #expect(state.nameMatches(in: plugins).count == 1)
        state.ask.ask(state.query, plugins: plugins) // built in code, no model
        #expect(state.nameMatches(in: plugins).isEmpty)
        state.query = "vocal"
        #expect(state.nameMatches(in: plugins).count == 1)
        state.toggleMode()
        #expect(state.mode == .search)
        #expect(state.nameMatches(in: plugins).isEmpty)
    }
}
