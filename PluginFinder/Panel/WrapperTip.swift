import AppKit
import SwiftUI

/// The panel's note about the wrapper plugin, for people without REAPER: elsewhere the panel can only copy names.
nonisolated enum WrapperTip {
    static let dismissedKey = "wrapperTipDismissed"

    @MainActor static var hasReaper: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: ReaperBridge.bundleIdentifier) != nil
    }

    static func isDue(hasReaper: Bool, installer: WrapperInstaller = .standard, defaults: UserDefaults = .standard) async -> Bool {
        guard !hasReaper, !defaults.bool(forKey: dismissedKey) else { return false }
        return await installer.status() == .notInstalled
    }
}

struct WrapperTipView: View {
    let openSettings: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "puzzlepiece.extension")
            Text("PluginFinder also comes as a plugin, to ask and load plugins inside your DAW.")
                .lineLimit(2)
            Spacer()
            Button("Set Up…", action: openSettings)
                .controlSize(.small)
            Button("Don't show again", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .help("Don't show this again")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
