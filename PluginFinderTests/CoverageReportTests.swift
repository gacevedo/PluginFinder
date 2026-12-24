import Foundation
import Testing
@testable import PluginFinder

private func plugin(_ name: String, vendor: String? = nil, tags: [String] = [], kind: PluginKind? = .effect, presets: [String] = []) -> Plugin {
    Plugin(id: name, name: name, vendor: vendor, version: nil, formats: [.au], tags: tags, kind: kind, locations: [], presetNames: presets)
}

private let knowledge = try! JSONDecoder().decode(KnowledgeBase.self, from: Data("""
{
  "hardware": [{ "name": "Teletronix LA-2A", "match": ["LA-2"], "categories": ["compressor"] }],
  "plugins": [
    { "vendor": "FabFilter", "names": ["Pro-Q"], "categories": ["eq"] },
    { "vendor": "Acme", "names": ["Squeezer"], "character": ["clean"] },
    { "vendor": "Neural DSP", "categories": ["amp"] }
  ]
}
""".utf8))

struct CoverageReportTests {
    @Test func recordsWhereCategoriesCameFrom() {
        let cases: [(Plugin, CategorySource)] = [
            (plugin("Pro-Q 4", vendor: "FabFilter"), .knowledgeBase),
            (plugin("LA-2A Compressor"), .hardware),
            (plugin("Plain Compressor", tags: ["Reverb"]), .keywords),
            (plugin("Gizmo", tags: ["Reverb"]), .tags),
            (plugin("Gizmo", tags: ["Dynamics"]), .tags),
            (plugin("Oxide Tape"), .weakHints),
            (plugin("Gizmo", presets: ["Long Delay", "Short Delay", "Dub Delay"]), .presets),
            (plugin("Archetype", vendor: "Neural DSP"), .vendor),
            (plugin("Mystery", kind: .instrument), .kind),
            (plugin("Reverb Machine", kind: .instrument), .kind),
            (plugin("Mystery"), .nothing),
            (plugin("Drum Thing"), .nothing), // an instrument category, dropped for an effect
        ]
        for (plugin, expected) in cases {
            #expect(PluginClassifier.profile(for: plugin, knowledge: knowledge).source == expected, "\(plugin.name)")
        }
    }

    @Test func entryWithoutCategoriesStillCountsAsAnEntry() {
        let profile = PluginClassifier.profile(for: plugin("Squeezer", vendor: "Acme"), knowledge: knowledge)
        #expect(profile.hasEntry)
        #expect(profile.source == .nothing)
    }

    @Test func listsMissingPluginsByVendorLargestFirst() throws {
        let report = CoverageReport(plugins: [
            plugin("Pro-Q 4", vendor: "FabFilter"),
            plugin("LA-2A Gray", vendor: "Gamma"),
            plugin("Solo", vendor: "Alpha"),
            plugin("Two", vendor: "Beta"), plugin("One EQ", vendor: "Beta"),
        ], knowledge: knowledge)
        #expect(report.missing.count == 3)
        let text = report.markdown
        #expect(text.contains("1 of 5 plugins have an entry, 1 are named after known hardware, 3 are left."))
        #expect(text.contains("- One EQ [AU]: eq (name keywords)"))
        let beta = try #require(text.range(of: "### Beta (2)"))
        let alpha = try #require(text.range(of: "### Alpha (1)"))
        let covered = try #require(text.range(of: "## Has an entry (1)"))
        #expect(beta.lowerBound < alpha.lowerBound && alpha.lowerBound < covered.lowerBound)
    }
}
