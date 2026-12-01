import SwiftShockKit
import SwiftUI

extension EnvironmentValues {
    /// Switches the API base URL (`nil` = official server): signs out, rebuilds the API stack, boots again.
    @Entry var switchServer: @MainActor @Sendable (String?) async -> Void = { _ in }
}

/// Settings → Server: API base URL for self-hosted OpenShock instances.
struct ServerSettingsView: View {
    @Environment(\.switchServer) private var switchServer
    @Environment(\.dismiss) private var dismiss

    @State private var text = ServerSettings.currentBaseURL.absoluteString
    @State private var pending: String??
    @State private var switching = false

    private var validationError: String? {
        text.isEmpty ? nil : ServerSettings.validate(text)
    }

    private var normalized: String? { ServerSettings.normalized(text) }

    private var isUnchanged: Bool {
        normalized == ServerSettings.currentBaseURL.absoluteString
    }

    var body: some View {
        Form {
            Section {
                TextField("https://api.openshock.app", text: $text)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let validationError {
                    Label(validationError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Theme.warning)
                }
            } header: {
                Text("API Server")
            } footer: {
                Text("Only change this for a self-hosted OpenShock instance. The address must use HTTPS. Changing the server signs you out.")
            }

            Section {
                Button("Use This Server", systemImage: "checkmark.circle") {
                    pending = .some(normalized)
                }
                .disabled(normalized == nil || isUnchanged || switching)

                Button("Reset to the OpenShock Server", systemImage: "arrow.uturn.backward") {
                    pending = .some(nil)
                }
                .disabled(!ServerSettings.isCustom || switching)
            }

            Section("Current") {
                LabeledContent("Server", value: ServerSettings.currentBaseURL.host() ?? ServerSettings.currentBaseURL.absoluteString)
                LabeledContent("Type", value: ServerSettings.isCustom ? "Self-hosted" : "OpenShock")
            }
        }
        .navigationTitle("Server")
        .disabled(switching)
        .overlay { if switching { ProgressView("Switching server...") } }
        .alert(
            "Switch server and sign out?",
            isPresented: Binding(isPresent: $pending)
        ) {
            Button("Switch and Sign Out", role: .destructive) {
                guard let target = pending else { return }
                pending = nil
                Task {
                    switching = true
                    await switchServer(target)
                    switching = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Live sessions end and you sign in again on \(pending.flatMap { $0 } ?? APIConfiguration.defaultBaseURL.absoluteString).")
        }
    }
}
