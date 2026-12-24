import SwiftUI

/// Settings › Cloud: which model answers Ask questions, and the Claude API key (kept in the Keychain).
struct CloudSettingsView: View {
    @AppStorage(AskRoute.defaultsKey) private var route = AskRoute.automatic
    @AppStorage(ClaudeModel.defaultsKey) private var model = ClaudeModel.opus
    @State private var hasKey = false
    @State private var keyField = ""
    @State private var status: Status = .idle

    private enum Status: Equatable {
        case idle
        case checking
        case ok(String)
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                Picker("Answer with", selection: $route) {
                    ForEach(AskRoute.allCases) { Text($0.displayName).tag($0) }
                }
                Text(routeNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Claude") {
                Picker("Model", selection: $model) {
                    ForEach(ClaudeModel.allCases) { Text($0.displayName).tag($0) }
                }
                if hasKey {
                    LabeledContent("API key") {
                        HStack {
                            Text("Saved in the Keychain").foregroundStyle(.secondary)
                            Button("Test") { Task { await testSavedKey() } }
                            Button("Remove", role: .destructive) {
                                APIKeyStore.claude.delete()
                                hasKey = false
                                status = .idle
                            }
                        }
                    }
                } else {
                    SecureField("API key", text: $keyField, prompt: Text("sk-ant-…"))
                    HStack {
                        Text("Create a key in the Claude Console (platform.claude.com). Usage is billed to that account.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Save") { Task { await saveKey() } }
                            .disabled(keyField.nilIfBlank == nil || status == .checking)
                    }
                }
                switch status {
                case .idle: EmptyView()
                case .checking: ProgressView().controlSize(.small)
                case .ok(let message): Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed(let message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }

            Section {
                Text("With Claude, each question and the plugins picked for it (name, vendor, category, character, modeled hardware and your tags) are sent to Anthropic. When no plugins match the question's keywords, your installed plugin list is sent instead.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: readKey)
    }

    private func readKey() {
        switch APIKeyStore.claude.lookup() {
        case .found: hasKey = true
        case .missing: hasKey = false
        case .failed(let code):
            // Show the saved-key row so Remove still works, with why Test can't use it.
            hasKey = true
            status = .failed(ClaudeError.keychain(code).errorDescription ?? "")
        }
    }

    private func testSavedKey() async {
        switch APIKeyStore.claude.lookup() {
        case .found(let key): await test(key)
        case .missing: hasKey = false; status = .idle
        case .failed(let code): status = .failed(ClaudeError.keychain(code).errorDescription ?? "")
        }
    }

    private var routeNote: String {
        switch route {
        case .automatic: "Claude when an API key is saved; otherwise, or when Claude is offline, busy or declines, Apple Intelligence on this Mac."
        case .onDevice: "Apple Intelligence on this Mac. Nothing leaves your Mac."
        case .cloud: "Claude only. Questions fail when it can't be reached."
        }
    }

    private func saveKey() async {
        let key = keyField.trimmingCharacters(in: .whitespacesAndNewlines)
        guard await test(key) else { return }
        if APIKeyStore.claude.save(key) {
            hasKey = true
            keyField = ""
        } else {
            status = .failed("The key couldn't be saved in the Keychain.")
        }
    }

    @discardableResult
    private func test(_ key: String) async -> Bool {
        status = .checking
        switch await ClaudeProvider.check(key: key) {
        case .success:
            status = .ok("Claude accepted the key.")
            return true
        case .failure(let error):
            status = .failed(error.errorDescription ?? "The key couldn't be checked.")
            return false
        }
    }
}
