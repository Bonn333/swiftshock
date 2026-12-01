import PulseUI
import SwiftUI

/// `@AppStorage` keys shared by screens.
enum PreferenceKey {
    static let controlMode = "shockerControlMode"
    /// 0 = off; otherwise ask before sending Shock at or above this intensity.
    static let confirmShockAbove = "confirmShockAbove"
    static let didOnboard = "didCompleteOnboarding"
}

/// Shocker control layout (`ModuleType.ts`; Map is disabled on the production site).
enum ControlMode: String, CaseIterable, Identifiable {
    case classic, rich, simple

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: "Classic"
        case .rich: "Rich"
        case .simple: "Simple"
        }
    }
}

/// Minimal account data for the Settings header.
struct AccountSummary: Equatable, Sendable {
    var name: String
    var email: String?
    /// "a session" or "an API token", shown as "Signed in with …".
    var authModeDescription: String
}

/// Settings tab shell.
struct SettingsView: View {
    var account: AccountSummary?
    var server: AboutServerInfo?
    var signOut: () async -> Void

    @AppStorage(PreferenceKey.confirmShockAbove) private var confirmShockAbove = 0
    @State private var confirmSignOut = false
    @State private var openingShare = false
    @State private var signingOut = false

    var body: some View {
        Form {
            accountSection
            controlSection
            Section("Shares & Server") {
                Button {
                    openingShare = true
                } label: {
                    Label("Open Public Share", systemImage: "link")
                }
                NavigationLink {
                    ServerSettingsView()
                } label: {
                    LabeledContent {
                        Text(ServerSettings.currentBaseURL.host() ?? "Custom")
                    } label: {
                        Label("Server", systemImage: "server.rack")
                    }
                }
            }
            Section("Support") {
                NavigationLink {
                    ConsoleView()
                        .closeButtonHidden()
                        .navigationTitle("Diagnostics")
                } label: {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
                NavigationLink {
                    AboutView(server: server)
                } label: {
                    Label("About", systemImage: "info.circle")
                }
            }
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $openingShare) { OpenPublicShareSheet() }
    }

    @ViewBuilder
    private var accountSection: some View {
        Section("Account") {
            if let account {
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                        .font(.headline)
                    if let email = account.email {
                        Text(email)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("Signed in with \(account.authModeDescription)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            NavigationLink { AccountSecurityView() } label: { Label("Account & Security", systemImage: "lock.shield") }
            Button(role: .destructive) {
                confirmSignOut = true
            } label: {
                HStack {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    if signingOut {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(signingOut)
            .alert("Sign out of OpenShock?", isPresented: $confirmSignOut) {
                Button("Sign Out", role: .destructive) {
                    Task {
                        signingOut = true
                        await signOut()
                        signingOut = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Live sessions end and the stored session is removed from this device.")
            }
        }
    }

    private var controlSection: some View {
        Section {
            Picker("Confirm Shock", selection: $confirmShockAbove) {
                Text("Never").tag(0)
                Text("At 50% or more").tag(50)
                Text("At 75% or more").tag(75)
                Text("At 100%").tag(100)
            }
        } header: {
            Text("Controls")
        } footer: {
            Text("The website never asks for confirmation. Turn this on for an extra safety check before strong shocks.")
        }
    }
}
