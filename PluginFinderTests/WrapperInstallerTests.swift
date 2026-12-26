import Foundation
import Testing
@testable import PluginFinder

/// A made-up app and home folder.
private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "PluginFinderTests-\(UUID().uuidString)")
    var installer: WrapperInstaller { .init(source: root.appending(path: "App"), plugIns: root.appending(path: "Plug-Ins")) }
    var vst3: URL { root.appending(path: "Plug-Ins/VST3/PluginFinder.vst3") }
    var component: URL { root.appending(path: "Plug-Ins/Components/PluginFinder.component") }

    func ship(version: String, code: String = "code") throws {
        for name in ["PluginFinder.vst3", "PluginFinder.component"] {
            try bundle(root.appending(path: "App/\(name)"), version: version, code: code)
        }
    }

    func bundle(_ url: URL, version: String = "1.0", code: String = "code", identifier: String = WrapperInstaller.bundleIdentifier) throws {
        let contents = url.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        try Data(code.utf8).write(to: contents.appending(path: "MacOS/PluginFinder"))
    }

    func code(_ url: URL) -> String? { try? String(contentsOf: url.appending(path: "Contents/MacOS/PluginFinder"), encoding: .utf8) }
    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

struct WrapperInstallerTests {
    @Test func installsAndRemovesBothFormats() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        #expect(await fixture.installer.status() == .unavailable)
        try fixture.ship(version: "1.0")
        #expect(await fixture.installer.status() == .notInstalled)

        try await fixture.installer.install()
        #expect(await fixture.installer.status() == .installed)
        #expect(fixture.exists(fixture.vst3) && fixture.exists(fixture.component))
        let left = try FileManager.default.contentsOfDirectory(atPath: fixture.vst3.deletingLastPathComponent().path)
        #expect(left == ["PluginFinder.vst3"])

        try await fixture.installer.remove()
        #expect(await fixture.installer.status() == .notInstalled)
        #expect(!fixture.exists(fixture.vst3) && !fixture.exists(fixture.component))
    }

    @Test func clearsTheDownloadMark() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        try fixture.ship(version: "1.0")
        let mark = Array("0083;0;Safari;".utf8)
        let paths = ["", "/Contents/MacOS/PluginFinder"]
        for path in paths {
            let shipped = fixture.root.path + "/App/PluginFinder.vst3" + path
            try #require(setxattr(shipped, "com.apple.quarantine", mark, mark.count, 0, 0) == 0)
        }
        try await fixture.installer.install()
        for path in paths {
            #expect(getxattr(fixture.vst3.path + path, "com.apple.quarantine", nil, 0, 0, 0) == -1)
        }
    }

    @Test func updatesOnlyTheFormatsThatAreThere() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        try fixture.ship(version: "1.9", code: "old")
        try await fixture.installer.install()
        try FileManager.default.removeItem(at: fixture.component)
        #expect(await fixture.installer.status() == .installed)

        try fixture.ship(version: "1.10", code: "new")
        #expect(await fixture.installer.status() == .outdated)
        try await fixture.installer.install()
        #expect(await fixture.installer.status() == .installed)
        #expect(fixture.code(fixture.vst3) == "new")
        #expect(!fixture.exists(fixture.component))
    }

    @Test func sameVersionWithOtherCodeIsOutdatedButANewerOneIsNot() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        try fixture.ship(version: "1.0")
        try fixture.bundle(fixture.vst3, version: "1.0", code: "other")
        #expect(await fixture.installer.status() == .outdated)
        try fixture.bundle(fixture.vst3, version: "1.1", code: "other")
        #expect(await fixture.installer.status() == .installed)
    }

    @Test func tipShowsOnlyWhileItHelps() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        let suite = "PluginFinderTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func isDue(hasReaper: Bool = false) async -> Bool {
            await WrapperTip.isDue(hasReaper: hasReaper, installer: fixture.installer, defaults: defaults)
        }
        #expect(await !isDue()) // nothing to install
        try fixture.ship(version: "1.0")
        #expect(await isDue())
        #expect(await !isDue(hasReaper: true))

        try await fixture.installer.install()
        #expect(await !isDue())
        try await fixture.installer.remove()
        #expect(await isDue())

        PanelState(ask: AskModel(lookUpKey: { .missing })).dismissWrapperTip(in: defaults)
        #expect(await !isDue())
    }

    @Test func leavesSomeoneElsesPluginAlone() async throws {
        let fixture = Fixture()
        defer { fixture.cleanUp() }
        try fixture.ship(version: "1.0")
        try fixture.bundle(fixture.vst3, code: "theirs", identifier: "com.example.other")
        await #expect(throws: (any Error).self) { try await fixture.installer.install() }
        try await fixture.installer.remove()
        #expect(fixture.code(fixture.vst3) == "theirs")
    }
}
