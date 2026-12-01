import SwiftShockKit
import SwiftUI
import UIKit

/// Everything a card needs, independent of own vs shared shockers.
struct ShockerCardData: Identifiable, Equatable {
    let id: ShockerID
    let name: String
    let hubID: HubID
    let hubName: String
    let isPaused: Bool
    let isOwn: Bool
    let permissions: ShockerPermissions
    let limits: ShockerLimits

    init(own shocker: Shocker, hub: Hub) {
        id = shocker.id
        name = shocker.name
        hubID = hub.id
        hubName = hub.name
        isPaused = shocker.isPaused
        isOwn = true
        permissions = .owner
        limits = .none
    }

    init(shared shocker: SharedShocker, hub: SharedHub) {
        id = shocker.id
        name = shocker.name
        hubID = hub.id
        hubName = hub.name
        isPaused = shocker.isPaused
        isOwn = false
        permissions = shocker.permissions
        limits = shocker.limits
    }

    var sliderLimits: SliderLimits {
        guard !isOwn else { return .none }
        return SliderLimits(
            maxIntensity: limits.intensity.map(Double.init),
            maxDurationSeconds: limits.duration.map { Double($0) / 1000 }
        )
    }

    var controlPermissions: ControlPermissions {
        ControlPermissions(sound: permissions.sound, vibrate: permissions.vibrate,
                           shock: permissions.shock, live: permissions.live)
    }
}

/// A shocker card wired to the app model: header controls, control module by mode,
/// Live module while live, pause overlay.
struct ShockerCard: View {
    let data: ShockerCardData
    var showHubBadge: Bool
    var mode: ControlMode
    var simpleValues: SimpleControlValues
    /// Own shockers: opens the logs filtered to this shocker.
    var onViewLogs: (() -> Void)?
    /// Own shockers: opens the edit sheet.
    var onEdit: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @AppStorage(PreferenceKey.confirmShockAbove) private var confirmShockAbove = 0
    @Namespace private var glassNamespace
    @State private var pauseLoading = false
    @State private var pendingShock: ControlInput?
    /// Set by the dialog's Shock button, so a dismissal without it counts as a cancel.
    @State private var shockConfirmed = false
    @State private var cancelledConfirmations = 0
    @State private var confirmDelete = false

    var body: some View {
        let liveButton = model.live.buttonState(hub: data.hubID, shocker: data.id)
        let liveState = model.live.state(hub: data.hubID, shocker: data.id)
        let session = model.live.sessions[data.hubID]

        ShockerCardView(
            name: data.name,
            hubName: data.hubName,
            hubOnline: model.isOnline(data.hubID),
            showHubBadge: showHubBadge,
            subtitle: nil
        ) {
            liveToggle(liveButton, session: session)
            pauseButton
            shockerMenu
        } content: {
            cardContent(liveButton: liveButton, liveState: liveState, session: session)
        }
        .modifier(DeleteShockerConfirmation(isPresented: $confirmDelete, name: data.name, shocker: data.id))
        .alert(
            "Shock \(data.name) at \(pendingShock?.intensity ?? 0)%?",
            isPresented: Binding(isPresent: $pendingShock)
        ) {
            Button("Shock", role: .destructive) {
                shockConfirmed = true
                if let input = pendingShock { model.send(input, to: data.id, limits: data.limits) }
                pendingShock = nil
            }
            Button("Cancel", role: .cancel) { pendingShock = nil }
        } message: {
            Text("This is above your confirmation level in Settings.")
        }
        // Dialog closed without "Shock": tell the buttons so the spinner stops.
        .onChange(of: pendingShock != nil) { _, isPending in
            guard !isPending else { return }
            if !shockConfirmed { cancelledConfirmations += 1 }
            shockConfirmed = false
        }
    }

    @ViewBuilder
    private func liveToggle(_ liveButton: LiveButtonState, session: LiveHubSession?) -> some View {
        if data.permissions.live {
            LiveButton(
                state: liveButton,
                hubIsLive: session?.anyLive ?? false,
                toggle: { model.live.toggle(hub: data.hubID, shocker: data.id) },
                setHubLive: { model.live.setHubLive(hub: data.hubID, $0) }
            )
        }
    }

    @ViewBuilder
    private var pauseButton: some View {
        if data.isOwn {
            Button {
                Task {
                    pauseLoading = true
                    await model.setPaused(!data.isPaused, shocker: data.id)
                    pauseLoading = false
                }
            } label: {
                HeaderGlassIcon(systemImage: data.isPaused ? "play.fill" : "pause.fill", isLoading: pauseLoading)
            }
            .buttonStyle(.plain)
            .disabled(pauseLoading)
            .accessibilityLabel(data.isPaused ? "Resume shocker" : "Pause shocker")
        }
    }

    private var shockerMenu: some View {
        Menu {
            Section("Shocker") {
                if data.isOwn, let onEdit {
                    Button("Edit", systemImage: "pencil", action: onEdit)
                }
                if data.isOwn, let onViewLogs {
                    Button("View Logs", systemImage: "list.bullet.rectangle", action: onViewLogs)
                }
            }
            Section {
                Button("Copy ID", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = data.id.wireString
                    toasts.success("ID copied to clipboard")
                }
            }
            if data.isOwn {
                Section {
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        .tint(Theme.destructive)
                }
            }
        } label: {
            HeaderGlassIcon(systemImage: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Shocker menu")
    }

    private func cardContent(liveButton: LiveButtonState, liveState: LiveShockerState?, session: LiveHubSession?) -> some View {
        VStack(spacing: 6) {
            if liveButton == .live, let session {
                LiveGatewayLabel(gateway: session.gateway, country: session.country, latencyMs: session.latency)
            }
            GlassEffectContainer(spacing: 12) {
                controls(liveButton: liveButton, liveState: liveState)
                    .environment(\.cancelledShockConfirmations, cancelledConfirmations)
            }
            // Paused: the controls themselves are disabled and dimmed (glass is composited by the
            // container, so a dimming layer on top does not cover it).
            .pausedDimming(data.isPaused)
            // Outside the glass container, so the pill never merges with the knobs.
            .overlay {
                PauseOverlay(
                    isPaused: data.isPaused,
                    resume: data.isOwn ? { await model.setPaused(false, shocker: data.id) } : nil
                )
            }
            .animation(.smooth, value: liveButton == .live)
        }
    }

    @ViewBuilder
    private func controls(liveButton: LiveButtonState, liveState: LiveShockerState?) -> some View {
        if liveButton == .live, let liveState {
            LiveModuleBridge(state: liveState, glassNamespace: glassNamespace) {
                model.live.update(hub: data.hubID, shocker: data.id)
            } onRelease: {
                model.live.release(hub: data.hubID, shocker: data.id)
            }
        } else {
            // Commands fall back to REST when SignalR is down, so controls stay enabled.
            switch mode {
            case .classic:
                ClassicControlModule(
                    limits: data.sliderLimits, permissions: data.controlPermissions,
                    isPaused: data.isPaused,
                    active: model.activity[data.id], glassNamespace: glassNamespace, send: send)
            case .rich:
                RichControlModule(
                    limits: data.sliderLimits, permissions: data.controlPermissions,
                    isPaused: data.isPaused,
                    active: model.activity[data.id], glassNamespace: glassNamespace, send: send)
            case .simple:
                SimpleControlModule(
                    values: simpleValues, isPaused: data.isPaused,
                    permissions: data.controlPermissions, active: model.activity[data.id],
                    glassNamespace: glassNamespace, send: send)
            }
        }
    }

    private func send(_ input: ControlInput) {
        if input.action == .shock, confirmShockAbove > 0, input.intensity >= confirmShockAbove {
            pendingShock = input
            return
        }
        model.send(input, to: data.id, limits: data.limits)
    }
}

/// Binds the observable live state to the Live module.
private struct LiveModuleBridge: View {
    @Bindable var state: LiveShockerState
    let glassNamespace: Namespace.ID
    /// Drag, intensity or type changed: forward to the gateway client (it owns the ticker).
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
