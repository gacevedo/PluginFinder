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
}
