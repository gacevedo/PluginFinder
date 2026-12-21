import Carbon.HIToolbox

/// The shortcuts the user can pick for opening the search panel.
nonisolated enum HotKeyChoice: String, CaseIterable, Identifiable, Sendable {
    case optionSpace
    case controlOptionSpace
    case shiftOptionSpace
    case shiftCommandSpace

    static let `default` = HotKeyChoice.optionSpace

    var id: String { rawValue }

    var keyCode: Int { kVK_Space }

    /// Carbon modifier flags.
    var modifiers: Int {
        switch self {
        case .optionSpace: optionKey
        case .controlOptionSpace: controlKey | optionKey
        case .shiftOptionSpace: shiftKey | optionKey
        case .shiftCommandSpace: shiftKey | cmdKey
        }
    }

    /// Display form, in Apple's modifier order (⌃⌥⇧⌘).
    var symbol: String {
        switch self {
        case .optionSpace: "⌥Space"
        case .controlOptionSpace: "⌃⌥Space"
        case .shiftOptionSpace: "⌥⇧Space"
        case .shiftCommandSpace: "⇧⌘Space"
        }
    }
}
