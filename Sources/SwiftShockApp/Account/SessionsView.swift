import SwiftShockKit
import SwiftUI

/// Login sessions (`settings/sessions/+page.svelte`). "This device" is the session the app uses
/// (`GET /1/sessions/self`); revoking it signs the app out through the normal sign-out path.
struct SessionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @State private var sessions: [LoginSession] = []
    @State private var currentID: SessionID?
    @State private var loading = true
    @State private var loadError: String?
    @State private var revoking: LoginSession?

    /// This device first, then most recently used.
    private var sorted: [LoginSession] {
        sessions.sorted { a, b in
            if a.id == currentID { return true }
            if b.id == currentID { return false }
            return (a.lastUsed ?? a.created ?? .distantPast) > (b.lastUsed ?? b.created ?? .distantPast)
        }
    }

    var body: some View {
        List {
            if sessions.isEmpty {
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let loadError {
                    LoadErrorView(title: "Failed to load sessions.", message: loadError) { await load() }
                } else {
                    ContentUnavailableView(
                        "No active sessions", systemImage: "laptopcomputer.and.iphone",
                        description: Text("Sessions appear here once you sign in from a browser or app."))
                }
            } else {
                Section {
                    ForEach(sorted) { session in
                        SessionRow(session: session, isCurrent: session.id == currentID)
                            .swipeActions {
                                Button("Revoke", systemImage: "nosign", role: .destructive) {
                                    revoking = session
                                }
                            }
                            .contextMenu {
                                Button("Copy ID", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = session.id.wireString
                                }
                                Divider()
                                Button("Revoke", systemImage: "nosign", role: .destructive) {
                                    revoking = session
                                }
                                .tint(Theme.destructive)
                            }
                    }
                } footer: {
                    Text("Every active session on your account. Revoke any you do not recognize. Swipe left on a session to revoke it.")
                }
            }
        }
        .navigationTitle("Sessions")
        .refreshable { await load() }
        .task { await load() }
        .alert(
            "Revoke session",
            isPresented: Binding(isPresent: $revoking),
            presenting: revoking
        ) { session in
            Button(session.id == currentID ? "Revoke and Sign Out" : "Revoke", role: .destructive) {
                Task { await revoke(session) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { session in
            if session.id == currentID {
                Text("This is the session this app uses. Revoking it ends live control and signs you out of the app.")
            } else {
                Text("Are you sure you want to revoke this session?\nSession logged in from \(session.ip) using \(UserAgentName.readable(session.userAgent))")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            async let list = model.api.sessions()
            async let current = try? model.api.currentSession()
            sessions = try await list
            currentID = await current?.id
            loadError = nil
        } catch {
            loadError = model.describe(error)
        }
    }

    private func revoke(_ session: LoginSession) async {
        if session.id == currentID {
            // Same as Settings → Sign Out: stops live sessions, closes realtime, logs out on the server
            // (which deletes this session) and clears the Keychain.
            await model.signOut()
            return
        }
        do {
            try await model.api.revokeSession(session.id)
            sessions.removeAll { $0.id == session.id }
            toasts.success("Session revoked successfully")
        } catch {
            toasts.error("Couldn't revoke the session", message: model.describe(error))
        }
    }
}

private struct SessionRow: View {
    let session: LoginSession
    let isCurrent: Bool

    private var location: String? {
        let parts = [session.city, session.countryCode].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleRow
            networkRow
            if !session.userAgent.isEmpty {
                Text(session.userAgent)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
            dates
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "iphone" : "globe")
                .foregroundStyle(.secondary)
            Text(UserAgentName.readable(session.userAgent))
                .font(.headline)
                .lineLimit(1)
            if isCurrent {
                Text("This device")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .foregroundStyle(Theme.success)
                    .background(Theme.success.opacity(0.15), in: .capsule)
            }
        }
    }

    private var networkRow: some View {
        HStack(spacing: 6) {
            Text(session.ip)
                .monospaced()
                .textSelection(.enabled)
            if let location {
                Text("· \(location)")
            }
            if session.isVpn == true {
                Text("· VPN")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    private var dates: some View {
        Group {
            if let lastUsed = session.lastUsed {
                Text("Last seen \(lastUsed, format: .relative(presentation: .named))")
            } else {
                Text("Never used")
            }
            if let created = session.created {
                Text("Signed in \(created, format: .relative(presentation: .named))")
            }
            if let expires = session.expires {
                Text("Expires \(expires, format: .relative(presentation: .named))")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
