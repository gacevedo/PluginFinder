import SwiftUI

/// Settings › DAW Plugin: installs the wrapper plugin that ships with the app.
struct WrapperSettingsView: View {
    var installer = WrapperInstaller.standard
    @State private var status: WrapperInstaller.Status?
    @State private var isWorking = false
    @State private var changed = false
    @State private var errorMessage: String?
    @State private var confirmsRemoval = false

    /// The source of the plugin in this build. `make release` checks that the version's tag is on GitHub.
    private static let source: URL = {
        #if DEBUG
        let ref = "main"
        #else
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let ref = version.map { "v\($0)" } ?? "main"
        #endif
        return URL(string: "https://github.com/gacevedo/PluginFinder/tree/\(ref)/Wrapper")!
    }()

    var body: some View {
        Form {
            Section {
                LabeledContent("PluginFinder plugin") {
                    HStack {
                        switch status {
                        case nil: ProgressView().controlSize(.small)
                        case .unavailable: Text("Not in this build").foregroundStyle(.secondary)
                        case .notInstalled: Button("Install") { run { try await installer.install() } }
                        case .installed:
                            Text("Installed").foregroundStyle(.secondary)
                            removeButton
                        case .outdated:
                            Button("Update") { run { try await installer.install() } }
                            removeButton
                        }
                    }
                    .disabled(isWorking)
                }
                Text("Optional. Ask PluginFinder from a track in your DAW, and load the plugins it suggests there. It comes as an Audio Unit and a VST3, and needs this app running.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if changed {
                    Label("Restart your DAW or rescan its plugins to see the change.", systemImage: "arrow.clockwise")
                        .font(.callout)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Text("In REAPER, the search panel already inserts plugins without it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Text("The plugin is built with JUCE, under the AGPLv3.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Link("Source and license", destination: Self.source)
                }
                .font(.callout)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .task { status = await installer.status() }
        .confirmationDialog("Remove the PluginFinder plugin?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) { run { try await installer.remove() } }
        } message: {
            Text("Projects that use it lose the plugins loaded in it until you install it again.")
        }
    }

    private var removeButton: some View {
        Button("Remove…", role: .destructive) { confirmsRemoval = true }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await action()
                changed = true
            } catch {
                errorMessage = error.localizedDescription
            }
            status = await installer.status()
            isWorking = false
        }
    }
}
