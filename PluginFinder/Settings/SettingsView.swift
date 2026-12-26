import ServiceManagement
import SwiftUI

nonisolated enum SettingsTab: String {
    case general, cloud, plugin

    static let defaultsKey = "settingsTab"

    /// The Settings window shows this tab, now or when it opens.
    func select() { UserDefaults.standard.set(rawValue, forKey: Self.defaultsKey) }
}

/// The Settings window (⌘,). Add a tab per area as settings grow, e.g. format filters.
struct SettingsView: View {
    let hotKeys: HotKeyManager
    let launchAtLogin: LaunchAtLogin
    @AppStorage(SettingsTab.defaultsKey) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general) {
                GeneralSettingsView(hotKeys: hotKeys, launchAtLogin: launchAtLogin)
            }
            Tab("Cloud", systemImage: "cloud", value: SettingsTab.cloud) {
                CloudSettingsView()
            }
            Tab("DAW Plugin", systemImage: "puzzlepiece.extension", value: SettingsTab.plugin) {
                WrapperSettingsView()
            }
        }
        .frame(width: 460)
    }
}

private struct GeneralSettingsView: View {
    @Bindable var hotKeys: HotKeyManager
    let launchAtLogin: LaunchAtLogin
    @AppStorage(AskSettings.enabledKey) private var askEnabled = true
    @AppStorage(AskSettings.notInstalledKey) private var suggestsNotInstalled = true
    @AppStorage(PanelMode.defaultsKey) private var panelMode = PanelMode.standard
    @AppStorage(InsertFormat.defaultsKey) private var insertFormat = InsertFormat.standard
    @State private var askAvailability = AskAvailability.available

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin.isOn },
                    set: { launchAtLogin.setOn($0) }
                ))
                if launchAtLogin.status == .requiresApproval {
                    HStack {
                        Text("Allow PluginFinder in Login Items to finish turning this on.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let error = launchAtLogin.errorMessage {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Picker("Panel shortcut", selection: $hotKeys.choice) {
                    ForEach(HotKeyChoice.allCases) { Text($0.symbol).tag($0) }
                }
                if hotKeys.isRegistered {
                    Text("If the panel doesn't open, another app may use this shortcut. Pick a different one.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Label(
                        "\(hotKeys.choice.symbol) couldn't be registered. Choose a different shortcut.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                }
            }

            Section {
                Picker("Preferred format in REAPER", selection: $insertFormat) {
                    ForEach(InsertFormat.all, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text("Plugins you don't have in this format are inserted in another one.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Ask in plain language", isOn: $askEnabled)
                Picker("Open panel in", selection: Binding(
                    get: { askEnabled ? panelMode : .search },
                    set: { panelMode = $0 }
                )) {
                    ForEach(PanelMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!askEnabled)
                Toggle("Also suggest plugins I don't have", isOn: $suggestsNotInstalled)
                    .disabled(!askEnabled)
                switch askAvailability {
                case .available:
                    Text("Your own plugins come first. Choose the model in the Cloud tab.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case .unavailable(let reason):
                    Label("\(reason) Ask uses keyword matching until then.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            launchAtLogin.refresh()
            askAvailability = AskAvailability.current
        }
    }
}
