import Testing
@testable import PluginFinder

struct AskReasonTests {
    private func reason(
        _ question: String, name: String = "Thing", _ character: [PluginCharacter] = [], goodFor: [String] = [],
        emulates: [String] = [], tags: [String] = []
    ) -> String? {
        var plugin = Plugin(id: name, name: name, vendor: "Maker", version: nil, formats: [.au], tags: [], kind: .effect, locations: [])
        plugin.character = character
        plugin.goodFor = goodFor
        plugin.emulates = emulates
        plugin.userTags = tags
        return AskReason.text(for: plugin, reading: AskFallback.interpret(question))
    }

    @Test func namesTheJobAPluginIsKnownFor() {
        #expect(reason("glue the drum bus", goodFor: ["glue"]) == "Often used for gluing sounds together")
    }

    @Test func namesOnlyTheCharacterAskedForThatThePluginHas() {
        #expect(reason("vintage tube EQ", [.analog, .vintage, .warm, .tube]) == "Vintage and tube, as you asked")
        #expect(reason("vintage tube EQ", [.analog, .warm, .smooth, .vintage]) == "Vintage, as you asked")
    }

    @Test func doesNotRepeatTraitsTheCardShows() {
        #expect(reason("vintage tube EQ", [.vintage, .warm, .tube]) == nil)
    }

    @Test func explainsWhatSuitsAProblem() {
        #expect(reason("fix a muddy vocal", [.clean, .modern, .dynamic]) == "Clean and dynamic, which suits muddy sounds")
    }

    @Test func namesHardwareUnlessThePluginNameDoes() {
        #expect(reason("a compressor", name: "CLA-76", emulates: ["UREI 1176"]) == "Models UREI 1176")
        #expect(reason("a compressor", name: "UA 1176AE", emulates: ["UREI 1176"]) == nil)
    }

    @Test func mentionsTheUsersOwnTag() {
        #expect(reason("a compressor for vocals", tags: ["Vocals"]) == "You tagged it “Vocals”")
    }

    @Test func givesNoFillerReason() {
        #expect(reason("a compressor for vocals", [.clean]) == nil)
    }
}
