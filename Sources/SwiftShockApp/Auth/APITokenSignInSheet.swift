import SwiftShockKit
import SwiftUI

/// Sign in by pasting an API token. The token is checked with `GET /1/users/self`
/// before the app switches to signed in; it is stored only in the Keychain and never logged
/// (Pulse records are redacted by the Kit).
struct APITokenSignInSheet: View {
    /// Closes this sheet and starts the website's token flow (`/t`, `ASWebAuthenticationSession`).
    let createOnWebsite: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var token = ""
    @State private var revealed = false
    @State private var signingIn = false
    @State private var errorText: String?
    @FocusState private var fieldFocused: Bool

    private var trimmed: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSubmit: Bool { !trimmed.isEmpty && !signingIn }

    var body: some View {
        NavigationStack {
            Form {
                tokenSection

                signInSection

                websiteSection
            }
            .navigationTitle("Sign In with API Token")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(signingIn)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .onChange(of: token) { _, _ in errorText = nil }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(signingIn)
    }

    private var tokenField: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.horizontal.fill")
                .foregroundStyle(.secondary)
            Group {
                if revealed {
                    TextField("API Token", text: $token)
                } else {
                    SecureField("API Token", text: $token)
                }
            }
            .font(.body.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(.password)
            .privacySensitive()
            .focused($fieldFocused)
            .submitLabel(.go)
            .onSubmit { Task { await signIn() } }
            Button(revealed ? "Hide Token" : "Show Token", systemImage: revealed ? "eye.slash" : "eye") {
                revealed.toggle()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }

    private var pasteRow: some View {
        HStack {
            // System paste control: no "Allow Paste" prompt.
            PasteButton(payloadType: String.self) { strings in
                let pasted = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                Task { @MainActor in
                    token = pasted
                    errorText = nil
                }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            Spacer()
            if !token.isEmpty {
                Button("Clear", role: .destructive) {
                    token = ""
                    errorText = nil
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private var tokenSection: some View {
        Section {
            tokenField
            pasteRow
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.destructive)
            }
        } header: {
            Text("Paste your API token")
        } footer: {
            Text("Create a token on the website under Settings → API Tokens. The app needs these permissions: \(TokenGrant.readablePermissions). The token is stored in this device's Keychain and only sent to \(model.apiURL.host() ?? "the OpenShock server").")
        }
    }

    private var signInSection: some View {
        Section {
            Button {
                Task { await signIn() }
            } label: {
                HStack(spacing: 8) {
                    if signingIn { ProgressView() }
                    Text(signingIn ? "Checking Token..." : "Sign In")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(!canSubmit)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private var websiteSection: some View {
        Section {
            Button {
                createOnWebsite()
            } label: {
                Label("Create a Token on the Website", systemImage: "safari")
            }
            Button {
                openURL(model.siteURL.appending(path: "settings/api-tokens"))
            } label: {
                Label("Manage API Tokens", systemImage: "arrow.up.right.square")
            }
        } header: {
            Text("Don't have a token?")
        } footer: {
            Text("“Create a Token on the Website” opens OpenShock in the browser; after you sign in and confirm, the token comes back to the app automatically.")
        }
    }

    private func signIn() async {
        guard canSubmit else { return }
        signingIn = true
        defer { signingIn = false }
        errorText = nil
        do {
            try await model.signIn(apiToken: trimmed)
            token = ""
            dismiss()
        } catch let error as OpenShockError where error.isSessionLost || error == .notSignedIn {
            errorText = "This token was not accepted. Check that you pasted all of it and that it has not expired, been paused or been deleted."
        } catch {
            errorText = model.describe(error)
        }
    }
}

extension TokenGrant {
    /// `permissions` in words, for the token sheet footer.
    static var readablePermissions: String {
        permissions.map { permission in
            let parts = permission.split(separator: ".")
            guard parts.count == 2 else { return permission }
            let subject: String = switch parts[0] {
            case "shockers": "shockers"
            case "devices": "hubs"
            case "usershares": "user shares"
            case "publicshares": "public shares"
            default: String(parts[0])
            }
            let verb: String = switch parts[1] {
            case "use": "use"
            case "edit": "edit"
            case "pause": "pause"
            default: String(parts[1])
            }
            return "\(verb) \(subject)"
        }
        .joined(separator: ", ")
    }
}
