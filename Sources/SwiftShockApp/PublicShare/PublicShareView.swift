import NukeUI
import SwiftShockKit
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Opens the public share viewer sheet (RootView owns the presentation).
    @Entry var openPublicShare: @MainActor @Sendable (PublicShareID) -> Void = { _ in }
}

/// Parses a public share link or ID: `https://openshock.app/s/{id}`,
/// `…/shares/public/{id}`, `swiftshock://share/{id}` or a bare GUID.
enum PublicShareLink {
    static func parse(_ text: String) -> PublicShareID? {
        let pattern = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/
        guard let match = text.matches(of: pattern).last,
              let uuid = UUID(uuidString: String(match.output))
        else { return nil }
        return PublicShareID(rawValue: uuid)
    }

    /// Short link as the site builds it (`getSiteShortURL('s/{id}')`).
    static func url(site: URL, id: PublicShareID) -> URL {
        site.appending(path: "s/\(id.wireString)")
    }
}

extension PauseReason {
    /// Same wording as the site's `getPauseReason` (`shockerPause.ts`).
    var siteLabel: String? {
        if contains(.shocker) {
            if contains(.userShare) { return "Shocker and User Share" }
            if contains(.publicShare) { return "Shocker and Public Share" }
            return "Shocker"
        }
        if contains(.userShare) { return "User Share" }
        if contains(.publicShare) { return "Public Share" }
        return nil
    }
}

/// Public share viewer (`src/routes/shares/public/[shareId]/+page.svelte` + `ControlView.svelte`):
/// enter as guest (name) or as the signed-in user, then control the shared shockers over the
/// public share hub. Live Mode needs a signed-in session (the gateway lookup requires auth).
struct PublicShareView: View {
    let shareID: PublicShareID

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    @State private var share: PublicShare?
    @State private var loadError: String?
    @State private var guestName = ""
    @State private var entered = false
    @State private var hub: PublicShareHubClient?
    @State private var hubState: PublicShareHubClient.ConnectionState = .disconnected
    @State private var stateTask: Task<Void, Never>?

    private var canUseSession: Bool { model.phase == .signedIn && model.credentialIsSession }

    var body: some View {
        Group {
            if let share {
                if entered {
                    controlView(share)
                } else {
                    entryView(share)
                }
            } else if let loadError {
                ContentUnavailableView {
                    Label("Couldn't Open Share", systemImage: "link.badge.plus")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Try Again") { Task { await load() } }
                        .buttonStyle(.glassProminent)
                }
            } else {
                ProgressView("Loading share details...")
            }
        }
        .navigationTitle(share.map { "Public Share: \($0.name)" } ?? "Public Share")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { dismiss() }
            }
            if share != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: PublicShareLink.url(site: model.siteURL, id: shareID)) {
                        Label("Share Link", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .background(Theme.background)
        .task { await load() }
        .onDisappear { leave() }
    }

    // MARK: Entry (guest or account)

    private func entryView(_ share: PublicShare) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                authorHeader(share)
                Text("Enter as a guest or use your OpenShock account.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.mutedForeground)
                    .multilineTextAlignment(.center)
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        if canUseSession, let user = model.user {
                            Button {
                                Task { await enter(guest: nil) }
                            } label: {
                                FullWidthButtonLabel("Continue as \(user.name)", systemImage: "person.crop.circle")
                            }
                            .buttonStyle(.glassProminent)
                            .controlSize(.large)
                        }
                        TextField("Guest Name", text: $guestName)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.join)
                            .onSubmit { if !trimmedGuest.isEmpty { Task { await enter(guest: trimmedGuest) } } }
                            .padding(12)
                            .background(Theme.muted.opacity(0.5), in: .rect(cornerRadius: 10))
                        Button {
                            Task { await enter(guest: trimmedGuest) }
                        } label: {
                            FullWidthButtonLabel("Enter as Guest", systemImage: "person.fill.questionmark")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .disabled(trimmedGuest.isEmpty)
                    }
                }
            }
            .frame(maxWidth: 380)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private var trimmedGuest: String { guestName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func authorHeader(_ share: PublicShare) -> some View {
        VStack(spacing: 8) {
            OwnerAvatar(url: share.author.image)
                .scaleEffect(1.6)
                .padding(.vertical, 10)
            Text(share.name)
                .font(.title2.bold())
            Text("Shared by \(share.author.name)")
                .font(.subheadline)
                .foregroundStyle(Theme.mutedForeground)
            if let expires = share.expiresOn {
                Text("Expires \(expires.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(Theme.mutedForeground)
            }
        }
    }

    // MARK: Control

    private func controlView(_ share: PublicShare) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(hubState == .connected ? Theme.success : Theme.destructive)
                        .frame(width: 8, height: 8)
                    Text(stateTitle)
                        .font(.caption)
                        .foregroundStyle(Theme.mutedForeground)
                    Spacer()
                    Text("Shared by \(share.author.name)")
                        .font(.caption)
                        .foregroundStyle(Theme.mutedForeground)
                }
                .accessibilityElement(children: .combine)
                if share.devices.flatMap(\.shockers).isEmpty {
                    ContentUnavailableView("No shockers in this share", systemImage: "bolt.slash")
                }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: Theme.cardMinWidth), spacing: Theme.cardSpacing)],
                    spacing: Theme.cardSpacing
                ) {
                    ForEach(share.devices) { device in
                        ForEach(device.shockers) { shocker in
                            PublicShareCard(
                                shocker: shocker,
                                hubID: device.id,
                                hubName: device.name,
                                liveAvailable: canUseSession
                            ) { input in
                                send(input, shocker: shocker)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .scrollDisabled(model.live.anyDragging)
        .refreshable { await load() }
    }

    private var stateTitle: String {
        switch hubState {
        case .connected: "Connected"
        case .connecting: "Connecting..."
        case .reconnecting: "Reconnecting..."
        case .disconnected: "Disconnected"
        }
    }

    // MARK: Actions

    private func load() async {
        loadError = nil
        do {
            let loaded = try await model.api.publicShare(shareID)
            share = loaded
            if canUseSession { model.live.register(publicShare: loaded) }
        } catch {
            loadError = model.describe(error)
        }
    }

    private func enter(guest: String?) async {
        let client = PublicShareHubClient(share: shareID, configuration: model.api.configuration)
        hub = client
        let states = client.connectionStates
        stateTask?.cancel()
        stateTask = Task {
            for await state in states { hubState = state }
        }
        let credential: Credential? = guest == nil ? await model.api.sessionStore.load() : nil
        do {
            try await client.connect(guestName: guest, credential: credential)
            entered = true
        } catch {
            toasts.error("Couldn't join the share", message: model.describe(error))
            stateTask?.cancel()
            hub = nil
        }
    }

    /// Commands are clamped to the share limits locally: the server drops invalid ones silently.
    private func send(_ input: ControlInput, shocker: PublicShareShocker) {
        guard let hub else { return }
        guard !shocker.isPaused || input.action == .stop else {
            toasts.warning("\(shocker.name) is paused")
            return
        }
        guard shocker.permissions.allows(input.action.controlType) else {
            toasts.warning("Not allowed", message: "This share does not allow \(input.action.title) on \(shocker.name).")
            return
        }
        let command = ControlCommand(
            shocker: shocker.id,
            type: input.action.controlType,
            intensity: input.intensity,
            durationMs: input.durationMilliseconds
        )
        .clamped(to: shocker.limits)
        // Queued behind the previous command, so a Stop never overtakes it.
        let delivery = model.serialized { try await hub.control([command]) }
        Task {
            do {
                try await delivery.value
            } catch {
                toasts.error("Command failed", message: model.describe(error))
            }
        }
    }

    private func leave() {
        stateTask?.cancel()
        if let share {
            for device in share.devices { model.live.setHubLive(hub: device.id, false) }
        }
        if let hub {
            Task { await hub.disconnect() }
        }
        hub = nil
    }
}

/// One shocker card inside a public share: Classic module with limits/permissions,
/// Live when the share allows it and the user is signed in, pause reason overlay.
private struct PublicShareCard: View {
    let shocker: PublicShareShocker
    let hubID: HubID
    let hubName: String
    let liveAvailable: Bool
    let send: (ControlInput) -> Void

    @Environment(AppModel.self) private var model
    @Namespace private var glassNamespace

    private var limits: SliderLimits {
        SliderLimits(
            maxIntensity: shocker.limits.intensity.map(Double.init),
            maxDurationSeconds: shocker.limits.duration.map { Double($0) / 1000 }
        )
    }

    private var permissions: ControlPermissions {
        ControlPermissions(sound: shocker.permissions.sound, vibrate: shocker.permissions.vibrate,
                           shock: shocker.permissions.shock, live: shocker.permissions.live)
    }

    var body: some View {
        let liveButton = model.live.buttonState(hub: hubID, shocker: shocker.id)
        let liveState = model.live.state(hub: hubID, shocker: shocker.id)
        let session = model.live.sessions[hubID]

        ShockerCardView(name: shocker.name, subtitle: hubName) {
            if shocker.permissions.live && liveAvailable {
                LiveButton(
                    state: liveButton,
                    hubIsLive: session?.anyLive ?? false,
                    toggle: { model.live.toggle(hub: hubID, shocker: shocker.id) },
                    setHubLive: { model.live.setHubLive(hub: hubID, $0) }
                )
            }
        } content: {
            VStack(spacing: 6) {
                if liveButton == .live, let session {
                    LiveGatewayLabel(gateway: session.gateway, country: session.country, latencyMs: session.latency)
                }
                GlassEffectContainer(spacing: 12) {
                    if liveButton == .live, let liveState {
                        PublicLiveBridge(state: liveState, glassNamespace: glassNamespace) {
                            model.live.update(hub: hubID, shocker: shocker.id)
                        } onRelease: {
                            model.live.release(hub: hubID, shocker: shocker.id)
                        }
                    } else {
                        ClassicControlModule(
                            limits: limits, permissions: permissions, isPaused: shocker.isPaused,
                            glassNamespace: glassNamespace, send: send)
                    }
                }
                .pausedDimming(shocker.isPaused)
                .overlay { PauseOverlay(isPaused: shocker.isPaused, reason: shocker.paused.siteLabel) }
                .animation(.smooth, value: liveButton == .live)
            }
        }
    }
}

private struct PublicLiveBridge: View {
    @Bindable var state: LiveShockerState
    let glassNamespace: Namespace.ID
    let onChange: () -> Void
    let onRelease: () -> Void

    var body: some View {
        LiveControlModule(
            type: $state.type,
            intensity: $state.intensity,
            isDragging: $state.isDragging,
            maxIntensity: state.maxIntensity,
            glassNamespace: glassNamespace,
            onRelease: onRelease
        )
        .onChange(of: state.isDragging) { _, _ in onChange() }
        .onChange(of: state.intensity) { _, _ in onChange() }
        .onChange(of: state.type) { _, _ in onChange() }
    }
}

/// Settings / Login → "Open Public Share": paste a link or ID.
struct OpenPublicShareSheet: View {
    @Environment(\.openPublicShare) private var openPublicShare
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var parsed: PublicShareID? { PublicShareLink.parse(text) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://openshock.app/s/…", text: $text, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Paste from Clipboard", systemImage: "doc.on.clipboard") {
                        text = UIPasteboard.general.string ?? ""
                    }
                } header: {
                    Text("Link or ID")
                } footer: {
                    if !text.isEmpty && parsed == nil {
                        Text("This doesn't look like a public share link.")
                    } else {
                        Text("Paste a public share link someone sent you, or its ID.")
                    }
                }
            }
            .navigationTitle("Open Public Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open", systemImage: "arrow.right") {
                        guard let parsed else { return }
                        dismiss()
                        openPublicShare(parsed)
                    }
                    .disabled(parsed == nil)
                }
            }
        }
        .presentationDetents([.height(300)])
    }
}
