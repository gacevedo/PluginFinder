import Foundation

/// What the panel's text field does: ask in plain language, or search by name.
nonisolated enum PanelMode: String, CaseIterable, Sendable {
    case ask, search

    var title: String { self == .ask ? "Ask" : "Search" }

    /// UserDefaults key for the mode the panel opens in.
    static let defaultsKey = "panelOpensIn"
    static let standard = PanelMode.ask

    /// The mode chosen in Settings, or Search while Ask is turned off.
    static func opening(in defaults: UserDefaults = .standard) -> PanelMode {
        guard AskSettings.isEnabled(in: defaults) else { return .search }
        return defaults.string(forKey: defaultsKey).flatMap(PanelMode.init(rawValue:)) ?? standard
    }
}
