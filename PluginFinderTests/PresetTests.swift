import Foundation
import Testing
@testable import PluginFinder

/// A temporary folder tree of preset files.
private struct PresetFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "PluginFinderPresets-\(UUID().uuidString)")

    func files(_ paths: String...) throws {
        for path in paths {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
    }

    func url(_ path: String) -> URL { root.appending(path: path) }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

private func plugin(_ name: String, vendor: String?, bundle: URL? = nil, kind: PluginKind = .effect, presets: [String] = []) -> Plugin {
    Plugin(
        id: name, name: name, vendor: vendor, version: nil, formats: [.vst3], tags: [], kind: kind,
        locations: [PluginLocation(format: .vst3, path: bundle?.path)], presetNames: presets
    )
}

struct PresetScannerTests {
    @Test func findsPresetsInBundleStandardAndVendorFolders() throws {
        let fixture = PresetFixture()
        defer { fixture.cleanUp() }
        try fixture.files(
            // Factory presets inside the bundle; images and help pages are not presets.
            "Plug-Ins/Verbatim.vst3/Contents/Resources/FactoryPresets/Halls/Big Hall.ffp",
            "Plug-Ins/Verbatim.vst3/Contents/Resources/Graphics/PresetBrowser.png",
            "Plug-Ins/Verbatim.vst3/Contents/Resources/Html/presets/loading.html",
            // Saved by a host in the standard folder, with numbering and a placeholder.
            "Presets/Acme Audio/Acme Audio Verbatim/03 Vocal Plate.vstpreset",
            "Presets/Acme Audio/Acme Audio Verbatim/Default.vstpreset",
            // A vendor's own layout in Application Support, a few levels down.
            "Support/Acme Audio/Presets/Verbatim/Artists/Drum Room.preset",
            // Another vendor's folder of the same name, and an unrelated app, are ignored.
            "Presets/Other Co/Verbatim/Wrong.vstpreset",
            "Support/SomeApp/Verbatim/Nope.preset"
        )
        let scanner = PresetScanner(presetRoots: [fixture.url("Presets")], vendorRoots: [fixture.url("Support")])
        let result = scanner.attach(to: [plugin("Verbatim", vendor: "Acme Audio", bundle: fixture.url("Plug-Ins/Verbatim.vst3"))])
        #expect(Set(result[0].presetNames) == ["Big Hall", "Vocal Plate", "Drum Room"])
    }

    @Test func vendorFoldersAreSearchedOnlyAFewLevelsDeep() throws {
        let fixture = PresetFixture()
        defer { fixture.cleanUp() }
        try fixture.files("Support/Acme/a/b/c/d/Verbatim/Too Deep.preset", "Support/Acme/a/Verbatim/Found.preset")
        let scanner = PresetScanner(presetRoots: [], vendorRoots: [fixture.url("Support")])
        #expect(scanner.attach(to: [plugin("Verbatim", vendor: "Acme")])[0].presetNames == ["Found"])
    }

    @Test func cleansNames() {
        #expect(PresetScanner.cleanName("19 Lead Vocal") == "Lead Vocal")
        #expect(PresetScanner.cleanName("07 - Bass_Fattener") == "Bass Fattener")
        #expect(PresetScanner.cleanName("1176 Smash") == "1176 Smash")
        #expect(PresetScanner.cleanName("610 Warm") == "610 Warm")
        #expect(PresetScanner.cleanName("007 Spy Echo") == "Spy Echo")
        #expect(PresetScanner.cleanName("Default Setting") == nil)
        #expect(PresetScanner.cleanName("INIT") == nil)
    }
}

struct PresetHintsTests {
    @Test func agreementGivesACategoryAndReverbSpaces() {
        let names = ["Big Hall", "Dark Hall", "Concert Hall", "Vocal Plate", "Snare Plate", "Bright Plate", "Drum Room", "Slap"]
        let result = PluginClassifier.classify(plugin("Mystery", vendor: nil, presets: names), knowledge: .empty)
        #expect(result.categories == [.reverb])
        #expect(Set(result.character) == [.hall, .plate])
    }

    @Test func sourceAndSettingWordsDoNotCount() {
        // Preset names mostly name the source ("Kick", "Bass") and setting ("Wide"), not the plugin.
        let names = ["Kick Drum Punch", "Snare Drum Crack", "Drum Bus", "Wide Stereo Keys", "Stereo Piano", "Wide Bass"]
        #expect(PluginClassifier.classify(plugin("Mystery", vendor: nil, presets: names), knowledge: .empty).categories.isEmpty)
    }

    @Test func weakAgreementIsIgnored() {
        let names = ["Tape Slap", "Gentle", "Crunchy", "Air", "Soft Knee", "Smooth", "Vocal Comp", "Bus Glue", "Fast", "Slow"]
        #expect(PluginClassifier.classify(plugin("Mystery", vendor: nil, presets: names), knowledge: .empty).categories.isEmpty)
    }

    @Test func presetsNeverOverrideTheName() {
        let names = ["Big Hall", "Vocal Plate", "Drum Room", "Long Reverb"]
        let result = PluginClassifier.classify(plugin("Mystery Compressor", vendor: nil, presets: names), knowledge: .empty)
        #expect(result.categories == [.compressor])
        #expect(result.character.isEmpty)
    }
}
