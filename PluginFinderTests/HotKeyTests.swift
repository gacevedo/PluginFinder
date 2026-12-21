import Carbon.HIToolbox
import Foundation
import Testing
@testable import PluginFinder

struct HotKeyTests {
    @Test func choicesAreDistinct() {
        let combos = HotKeyChoice.allCases.map { "\($0.keyCode)-\($0.modifiers)" }
        #expect(Set(combos).count == combos.count)
        #expect(Set(HotKeyChoice.allCases.map(\.symbol)).count == HotKeyChoice.allCases.count)
    }

    @Test func managerRemembersChoice() throws {
        let suite = "PluginFinderTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(HotKeyManager(defaults: defaults, action: {}).choice == .default)
        HotKeyManager(defaults: defaults, action: {}).choice = .controlOptionSpace
        #expect(HotKeyManager(defaults: defaults, action: {}).choice == .controlOptionSpace)
    }

    /// A failed registration must be reported so the UI can warn. Carbon only refuses a duplicate
    /// within the same process, which is what this provokes, using a combination nobody else holds.
    @Test func reportsFailedRegistration() {
        let modifiers = controlKey | optionKey | shiftKey | cmdKey
        let first = GlobalHotKey(keyCode: kVK_F19, modifiers: modifiers, action: {})
        let second = GlobalHotKey(keyCode: kVK_F19, modifiers: modifiers, action: {})
        #expect(first.isRegistered)
        #expect(!second.isRegistered)
    }
}
