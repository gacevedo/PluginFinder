import Testing
@testable import PluginFinder

struct NotInstalledTests {
    private func plugin(_ name: String, _ vendor: String, emulates: [String] = []) -> Plugin {
        var plugin = Plugin(id: "\(vendor)|\(name)", name: name, vendor: vendor, version: nil, formats: [.au],
                            tags: [], kind: .effect, locations: [])
        plugin.emulates = emulates
        return plugin
    }

    private func names(_ question: String, installed: [Plugin] = []) -> [String] {
        NotInstalled.suggestions(for: AskFallback.interpret(question), installed: installed).map(\.name)
    }

    @Test func suggestsClearFitsFromDifferentVendors() {
        let found = NotInstalled.suggestions(for: AskFallback.interpret("fix a muddy vocal"), installed: [])
        #expect(found.count == NotInstalled.limit)
        #expect(found.allSatisfy { $0.categories.contains(.eq) && !$0.isInstalled })
        #expect(Set(found.map(\.vendorName)).count == found.count)
    }

    @Test func neverSuggestsAnInstalledPlugin() {
        #expect(names("fix a muddy vocal").contains("Pro-Q"))
        #expect(!names("fix a muddy vocal", installed: [plugin("Pro-Q 4", "FabFilter")]).contains("Pro-Q"))
        // The same product from another vendor or with a platform prefix.
        #expect(names("anything by sonnox").contains("Oxford Inflator"))
        #expect(!names("anything by sonnox", installed: [plugin("UAD Oxford Inflator", "Universal Audio")]).contains("Oxford Inflator"))
    }

    @Test func skipsHardwareTheUsersPluginsAlreadyModel() {
        #expect(!names("1176").isEmpty)
        let owned = [plugin("UADx 1176 FET Compressor", "Universal Audio", emulates: ["UREI 1176"])]
        #expect(names("1176", installed: owned).isEmpty)
    }

    @Test func findsNamedProductsAndVendors() {
        #expect(names("crystalline").first == "Crystalline")
        #expect(names("OTT") == ["OTT"])
        #expect(NotInstalled.suggestions(for: AskFallback.interpret("something by soundtoys"), installed: [])
            .allSatisfy { $0.vendor == "Soundtoys" })
    }

    @Test func staysQuietWithoutAClearFit() {
        #expect(names("testing one two").isEmpty)
        #expect(names("my output is broken").isEmpty)
        #expect(names("a compressor for vocals").isEmpty) // nothing says which kind
        #expect(names("something warm").isEmpty)
    }

    @Test func neverSuggestsStockPlugins() {
        #expect(names("anything by apple").isEmpty)
        #expect(names("anything by avid").isEmpty)
    }

    @Test func entriesWithoutAVendorShowTheirSeller() {
        let found = NotInstalled.suggestions(for: AskFallback.interpret("bx_townhouse"), installed: [])
        #expect(found.allSatisfy { $0.vendor != nil })
    }
}
