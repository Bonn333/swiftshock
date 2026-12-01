import SwiftShockKit
import SwiftUI

/// OAuth connections (`settings/connections/+page.svelte`): list and unlink.
/// Linking is a browser form POST to `/1/oauth/{provider}/authorize?flow=Link` that needs the
/// website's session cookie, so the app opens the website's Connections page instead of handing
/// its own session to a web view. The list reloads when the app becomes active again.
struct ConnectionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var connections: [OAuthConnection] = []
    @State private var hasPassword: Bool?
    @State private var loading = true
    @State private var loadError: String?
    @State private var unlinking: OAuthConnection?
    @State private var busy = false

    private var providers: [String] { model.backendInfo?.oAuthProviders ?? [] }
    private var unlinkedProviders: [String] {
        providers.filter { provider in !connections.contains { $0.providerKey.caseInsensitiveCompare(provider) == .orderedSame } }
    }

    /// The server does not stop you from removing your last way to sign in.
    private var isLastSignInMethod: Bool { hasPassword == false && connections.count <= 1 }

    var body: some View {
        List {
            if connections.isEmpty {
                emptyState
            } else {
                connectionsSection
            }

            linkProviderSection
        }
        .navigationTitle("Connections")
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
        .alert(
            unlinking.map { "Unlink \($0.displayName ?? Self.providerTitle($0.providerKey))?" } ?? "Unlink this account?",
            isPresented: Binding(isPresent: $unlinking),
            presenting: unlinking
        ) { connection in
            Button("Unlink", role: .destructive) { Task { await unlink(connection) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You'll no longer be able to sign in with this provider unless you link it again.")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity)
        } else if let loadError {
            LoadErrorView(title: "Failed to load OAuth connections.", message: loadError) { await load() }
        } else {
            ContentUnavailableView(
                "No connections yet", systemImage: "link",
                description: Text("Choose “Link new provider” to connect available providers."))
        }
    }

    private func connectionRow(_ connection: OAuthConnection) -> some View {
        HStack(spacing: 12) {
            ProviderIcon(provider: connection.providerKey, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.providerTitle(connection.providerKey))
                    .font(.headline)
                Text(connection.displayName ?? connection.providerKey)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let linkedAt = connection.linkedAt {
                    Text("Linked \(linkedAt, format: .relative(presentation: .named))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Unlink", systemImage: "link.badge.minus", role: .destructive) {
                unlinking = connection
            }
            .buttonStyle(.glass)
            .tint(Theme.destructive)
            .disabled(busy || isLastSignInMethod)
        }
        .accessibilityElement(children: .contain)
    }

    private var connectionsSection: some View {
        Section {
            ForEach(connections) { connection in
                connectionRow(connection)
            }
        } footer: {
            if isLastSignInMethod {
                Text("This is your only way to sign in, because the account has no password. Link another provider or set a password on the website before unlinking it.")
            } else {
                Text("Link or unlink third-party accounts to sign in faster and keep your profile in sync.")
            }
        }
    }

    @ViewBuilder
    private var linkProviderSection: some View {
        if !unlinkedProviders.isEmpty {
            Section {
                Menu {
                    ForEach(unlinkedProviders, id: \.self) { provider in
                        Button(Self.providerTitle(provider)) { openWebsite() }
                    }
                } label: {
                    Label("Link new provider", systemImage: "plus")
                }
            } footer: {
                Text("Linking opens the OpenShock website in your browser. Sign in there, link the account, then come back.")
            }
        }
    }

    static func providerTitle(_ key: String) -> String {
        switch key.lowercased() {
        case "discord": "Discord"
        case "google": "Google"
        case "x", "twitter": "X"
        case "github": "GitHub"
        default: key.prefix(1).uppercased() + key.dropFirst()
        }
    }

    private func openWebsite() {
        openURL(model.siteURL.appending(path: "settings/connections"))
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let list = model.api.oauthConnections()
            async let me = try? model.api.currentUser()
            connections = try await list
            hasPassword = await me?.hasPassword ?? model.user?.hasPassword
            loadError = nil
        } catch {
            loadError = model.describe(error)
        }
    }

    private func unlink(_ connection: OAuthConnection) async {
        guard !isLastSignInMethod else { return }
        busy = true
        defer { busy = false }
        do {
            try await model.api.unlinkOAuth(provider: connection.providerKey)
            connections.removeAll { $0.providerKey == connection.providerKey }
            toasts.success("Connection removed")
        } catch {
            toasts.error("Couldn't unlink the account", message: model.describe(error))
        }
    }
}
