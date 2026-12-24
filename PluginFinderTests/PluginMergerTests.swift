import Foundation
import Testing
@testable import PluginFinder

struct PluginMergerTests {
    private func found(
        _ name: String, _ vendor: String?, reliable: Bool = true, _ format: PluginFormat,
        version: String? = nil, path: String? = nil
    ) -> DiscoveredPlugin {
        DiscoveredPlugin(
            name: name, vendor: vendor, vendorIsReliable: reliable, version: version,
            format: format, url: path.map { URL(fileURLWithPath: $0) }
        )
    }

    @Test func mergesSamePluginAcrossFormats() {
        let plugins = PluginMerger.merge([
            found("FabFilter Pro-Q 3", "Fabfilter", reliable: false, .aax, path: "/a/Pro-Q 3.aaxplugin"),
            found("Pro-Q 3", "FabFilter", .vst3, version: "3.21", path: "/v/Pro-Q 3.vst3"),
            found("Pro-Q 3", "FabFilter", .au, version: "3.21.0", path: "/c/Pro-Q 3.component"),
        ])
        #expect(plugins.count == 1)
        let plugin = try! #require(plugins.first)
        #expect(plugin.name == "Pro-Q 3")
        #expect(plugin.vendor == "FabFilter")
        #expect(plugin.version == "3.21.0") // AU wins
        #expect(plugin.formats == [.au, .vst3, .aax])
        #expect(plugin.locations.count == 3)
    }

    @Test func keepsDifferentVendorsWithSameNameApart() {
        let plugins = PluginMerger.merge([
            found("Compressor", "Vendor One", .au),
            found("Compressor", "Other Audio", .au),
        ])
        #expect(plugins.count == 2)
    }

    @Test func compatibleVendorSpellingsMerge() {
        let plugins = PluginMerger.merge([
            found("Kontakt 8", "Native Instruments", .au),
            found("Kontakt 8", "Native Instruments GmbH", .vst3),
        ])
        #expect(plugins.count == 1)
        #expect(plugins.first?.formats == [.au, .vst3])
    }

    @Test func unreliableVendorAttachesToExistingPlugin() {
        let plugins = PluginMerger.merge([
            found("Valhalla VintageVerb", "Valhalla DSP, LLC", .au),
            found("ValhallaVintageVerb", "Valhalladsp", reliable: false, .clap),
        ])
        // Names differ only by spacing, so they share a key and merge.
        #expect(plugins.count == 1)
        #expect(plugins.first?.vendor == "Valhalla DSP, LLC")
    }

    @Test func bundleWithoutMetadataTakesTheNameOfItsAudioUnit() throws {
        let plugins = PluginMerger.merge([
            found("UADx Vibe Analog Machines", "Universal Audio (UADx)", .au, path: "/c/uaudio_verve.component"),
            found("UADx Vibe Analog Machines Essentials", "Universal Audio (UADx)", .au, path: "/c/uaudio_verve_essentials.component"),
            found("uaudio_verve", "Universal Audio", reliable: false, .vst3, path: "/v/uaudio_verve.vst3"),
            found("uaudio_verve_essentials", "Universal Audio", reliable: false, .vst3, path: "/v/uaudio_verve_essentials.vst3"),
        ])
        #expect(plugins.map(\.name) == ["UADx Vibe Analog Machines", "UADx Vibe Analog Machines Essentials"])
        #expect(plugins.allSatisfy { $0.formats == [.au, .vst3] && $0.vendor == "Universal Audio (UADx)" })
    }

    @Test func keepsItsOwnNameWhenTheAudioUnitBundleHoldsSeveral() {
        let plugins = PluginMerger.merge([
            found("One", "Acme", .au, path: "/c/Suite.component"),
            found("Two", "Acme", .au, path: "/c/Suite.component"),
            found("Suite", "Acme", reliable: false, .vst3, path: "/v/Suite.vst3"),
        ])
        #expect(plugins.map(\.name) == ["One", "Suite", "Two"])
    }

    @Test func genericNamesKeepTheVendorButStillMerge() {
        let plugins = PluginMerger.merge([
            found("UVI Player", "UVI", .au),
            found("Player", "UVI", .vst3),
        ])
        #expect(plugins.map(\.name) == ["UVI Player"])
        #expect(plugins.first?.formats == [.au, .vst3])
    }

    @Test func reliableMetadataBeatsTheAudioUnitName() {
        let plugins = PluginMerger.merge([
            found("Old Name", "Acme", .au, path: "/c/Thing.component"),
            found("New Name", "Acme", .vst3, path: "/v/Thing.vst3"),
        ])
        #expect(plugins.map(\.name) == ["New Name", "Old Name"])
    }

    @Test(arguments: [
        ("FabFilter Pro-Q 3", "FabFilter", "Pro-Q 3"),
        ("Soundtoys - Decapitator", "Soundtoys", "Decapitator"),
        ("Pro-Q 3", "FabFilter", "Pro-Q 3"),
        ("Wavesfactory Trackspacer", "Waves", "Wavesfactory Trackspacer"),
        ("Serum", "Serum", "Serum"),
    ])
    func stripsVendorPrefix(name: String, vendor: String, expected: String) {
        #expect(PluginMerger.stripVendorPrefix(name, vendor: vendor) == expected)
    }
}

struct VendorGuessTests {
    @Test(arguments: [
        ("Copyright © 2023 FabFilter", "FabFilter"),
        ("© 2019-2024 Native Instruments GmbH. All rights reserved.", "Native Instruments"),
        ("(c) 2021 by Soundtoys, Inc.", "Soundtoys"),
        ("5.0.3, Copyright 2026 UVI", "UVI"),
        ("v1.2 © 2024 Acme Audio", "Acme Audio"),
        ("Copyright 2020", nil),
    ] as [(String, String?)])
    func copyright(text: String, expected: String?) {
        #expect(VendorGuess.fromCopyright(text) == expected)
    }

    @Test func bundleIdentifier() {
        #expect(VendorGuess.fromBundleIdentifier("com.fabfilter.Pro-Q.3") == "Fabfilter")
        #expect(VendorGuess.fromBundleIdentifier("com.yourcompany.MyPlugin") == nil)
        #expect(VendorGuess.fromBundleIdentifier("plugin") == nil)
    }
}
