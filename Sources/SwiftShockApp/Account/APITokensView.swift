import SwiftShockKit
import SwiftUI

/// API tokens (`settings/api-tokens/+page.svelte` + `token-actions.svelte`): list, create, edit,
/// pause/resume and delete. The secret is only ever shown once, right after creation.
struct APITokensView: View {
    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @State private var tokens: [APIToken] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var editor: TokenEditorMode?
    @State private var deleting: APIToken?
    @State private var pausing: Set<APITokenID> = []

    var body: some View {
        List {
            if tokens.isEmpty {
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let loadError {
                    LoadErrorView(title: "Failed to load API tokens.", message: loadError) { await load() }
                } else {
                    ContentUnavailableView {
                        Label("No API tokens", systemImage: "key")
                    } description: {
                        Text("Generate a token to authenticate with the OpenShock API.")
                    } actions: {
                        Button("Generate Token", systemImage: "plus") { editor = .create }
                            .buttonStyle(.glassProminent)
                    }
                }
            } else {
                Section {
                    ForEach(tokens) { token in
                        row(token)
                    }
                } footer: {
                    Text("API Tokens are used to authenticate with the OpenShock API. Anyone with a token can act on your account within its permissions.")
                }
            }
        }
        .navigationTitle("API Tokens")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Generate Token", systemImage: "plus") { editor = .create }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $editor) { mode in
            APITokenEditorSheet(mode: mode) { await load() }
        }
        .alert(
            "Delete API token",
            isPresented: Binding(isPresent: $deleting),
            presenting: deleting
        ) { token in
            Button("Delete", role: .destructive) { Task { await delete(token) } }
            Button("Cancel", role: .cancel) {}
        } message: { token in
            Text("Are you sure you want to delete \(token.name)?\nThis action cannot be undone. This will permanently delete the token.")
        }
    }

    private func row(_ token: APIToken) -> some View {
        HStack(spacing: 12) {
            Button {
                editor = .edit(token)
            } label: {
                TokenRow(token: token)
                    // The text column takes all free width, so the pause button is pinned to the
                    // trailing edge at the same x for every row.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                Task { await togglePause(token) }
            } label: {
                Group {
                    if pausing.contains(token.id) {
                        ProgressView()
                    } else {
                        Image(systemName: token.shockerControl.paused ? "play.fill" : "pause.fill")
                    }
                }
                .frame(width: 20, height: 20)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(pausing.contains(token.id))
            .accessibilityLabel(token.shockerControl.paused ? "Resume token" : "Pause token")
        }
        .swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = token }
            Button("Edit", systemImage: "pencil") { editor = .edit(token) }
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editor = .edit(token) }
            Button(token.shockerControl.paused ? "Resume token" : "Pause token",
                   systemImage: token.shockerControl.paused ? "play" : "pause") {
                Task { await togglePause(token) }
            }
            Divider()
            Button("Copy ID", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = token.id.wireString
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = token }
                .tint(Theme.destructive)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            tokens = try await model.api.apiTokens()
            loadError = nil
        } catch {
            loadError = model.describe(error)
        }
    }

    private func togglePause(_ token: APIToken) async {
        guard !pausing.contains(token.id) else { return }
        pausing.insert(token.id)
        defer { pausing.remove(token.id) }
        do {
            let paused = try await model.api.setAPITokenPaused(token.id, paused: !token.shockerControl.paused)
            if let index = tokens.firstIndex(where: { $0.id == token.id }) {
                tokens[index].shockerControl.paused = paused
            }
            toasts.success(paused ? "Token paused" : "Token resumed")
        } catch {
            toasts.error("Couldn't change the token", message: model.describe(error))
        }
    }

    private func delete(_ token: APIToken) async {
        do {
            try await model.api.deleteAPIToken(token.id)
            tokens.removeAll { $0.id == token.id }
            toasts.success("Token deleted successfully")
        } catch {
            toasts.error("Couldn't delete the token", message: model.describe(error))
        }
    }
}

private struct TokenRow: View {
    let token: APIToken

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(token.name)
                    .font(.headline)
                    .lineLimit(1)
                if token.shockerControl.paused {
                    Text("Paused")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.warning)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Theme.warning.opacity(0.15), in: .capsule)
                }
            }
            Text(PermissionGroup.summary(token.permissions))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            // Compact: one "Created · Last used" line, then the expiry.
            Group {
                usageLine
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                ExpiryText(date: token.validUntil)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var usageLine: Text {
        let used = token.lastUsed.map { Text("Last used \($0, format: .relative(presentation: .named))") }
            ?? Text("Never used")
        guard let created = token.createdOn else { return used }
        return Text("Created \(created, format: .dateTime.day().month().year()) · \(used)")
    }
}
