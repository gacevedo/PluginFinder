import Foundation
import Observation

/// Owns the global hot key: remembers the user's choice and reports whether it could be registered.
@Observable
final class HotKeyManager {
    /// False when the system refused the shortcut (see GlobalHotKey.isRegistered for the limits).
    private(set) var isRegistered = false

    var choice: HotKeyChoice {
        didSet {
            guard choice != oldValue else { return }
            defaults.set(choice.rawValue, forKey: Self.choiceKey)
            if isStarted { register() }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let action: () -> Void
    @ObservationIgnored private var hotKey: GlobalHotKey?
    @ObservationIgnored private var isStarted = false

    private static let choiceKey = "hotKey"

    init(defaults: UserDefaults = .standard, action: @escaping () -> Void) {
        self.defaults = defaults
        self.action = action
        choice = defaults.string(forKey: Self.choiceKey).flatMap(HotKeyChoice.init(rawValue:)) ?? .default
    }

    /// Registers the saved shortcut. Changing `choice` afterwards re-registers it.
    func start() {
        isStarted = true
        register()
    }

    private func register() {
        hotKey = nil // release the old shortcut before claiming the new one
        let hotKey = GlobalHotKey(keyCode: choice.keyCode, modifiers: choice.modifiers, action: action)
        self.hotKey = hotKey
        isRegistered = hotKey.isRegistered
    }
}
