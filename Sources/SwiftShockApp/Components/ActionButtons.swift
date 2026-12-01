import SwiftUI

/// The Sound / Vibrate / Shock row, a port of the site's `ActionButtons.svelte`.
///
/// - A tap sends the action and marks the button as "self active" for `duration` seconds
///   (spinner instead of the icon).
/// - Tapping the self-active button again sends **Stop** instead (same intensity/duration).
/// - A button also pulses while `active` (from SignalR `Log` events) equals its action.
/// - No cooldown, like the site. The optional shock confirmation (Settings) is up to the parent.
struct ActionButtons: View {
    /// Duration in seconds; used for the self-active timeout.
    let duration: Double
    /// Action currently reported as running by SignalR `Log` events (any sender).
    var active: ControlAction?
    var disabled: Bool = false
    var disabledActions: Set<ControlAction> = []
    /// Optional namespace so the buttons can morph into the Live type selector.
    var glassNamespace: Namespace.ID?
    let send: (ControlAction) -> Void

    @State private var selfActive: ControlAction?
    @State private var resetTask: Task<Void, Never>?
    @State private var feedback = HapticEvent()
    @Environment(\.cancelledShockConfirmations) private var cancelledConfirmations

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ControlAction.buttonOrder) { action in
                ControlGlassButton(
                    action: action,
                    isHighlighted: action == active || action == selfActive,
                    showsSpinner: action == selfActive,
                    isDisabled: disabled || disabledActions.contains(action),
                    glassNamespace: glassNamespace
                ) {
                    trigger(action)
                }
            }
        }
        .sensoryFeedback(trigger: feedback) { _, event in event.feedback }
        .onDisappear { resetTask?.cancel() }
        // The parent's shock confirmation was cancelled, so nothing is running: clear the spinner.
        .onChange(of: cancelledConfirmations) { _, _ in
            guard selfActive == .shock else { return }
            resetTask?.cancel()
            selfActive = nil
        }
    }

    private func trigger(_ tapped: ControlAction) {
        resetTask?.cancel()
        var action = tapped
        if tapped == selfActive {
            action = .stop
            selfActive = nil
        } else {
            selfActive = tapped
            let nanoseconds = UInt64(max(duration, 0) * 1_000_000_000)
            resetTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: nanoseconds)
                guard !Task.isCancelled else { return }
                selfActive = nil
            }
        }
        feedback = feedback.next(action)
        send(action)
    }
}

extension EnvironmentValues {
    /// Bumped by a parent each time the user cancels its shock confirmation dialog.
    @Entry var cancelledShockConfirmations = 0
}

/// One glass capsule button with the site's pulsing "active" state.
struct ControlGlassButton: View {
    let action: ControlAction
    var isHighlighted: Bool
    var showsSpinner: Bool = false
    var isDisabled: Bool = false
    var isSelected: Bool = false
    var glassNamespace: Namespace.ID?
    let onTap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onTap) {
            ZStack {
                if showsSpinner {
                    ProgressView()
                } else {
                    Image(systemName: action.systemImage)
                        .font(.body.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isDisabled ? Theme.mutedForeground : .primary)
        .glassEffect(glass, in: .capsule)
        .modifier(OptionalGlassID(id: action, namespace: glassNamespace))
        .modifier(PulseModifier(active: isHighlighted && !reduceMotion, color: action.tint))
        .opacity(isDisabled ? 0.45 : 1)
        .disabled(isDisabled)
        .accessibilityLabel(action.title)
        .accessibilityAddTraits(isHighlighted || isSelected ? .isSelected : [])
    }

    private var glass: Glass {
        if isHighlighted || isSelected {
            return .regular.tint(action.tint.opacity(isSelected && !isHighlighted ? 0.35 : 0.6)).interactive()
        }
        return .regular.interactive()
    }
}

/// Pulsing coloured glow (0.33 s period), the native take on the site's `party` keyframes.
struct PulseModifier: ViewModifier {
    let active: Bool
    let color: Color

    func body(content: Content) -> some View {
        if active {
            content.phaseAnimator([false, true]) { view, phase in
                view.shadow(color: color.opacity(phase ? 0.9 : 0.35), radius: phase ? 8 : 3)
            } animation: { _ in
                .easeInOut(duration: Theme.pulsePeriod / 2)
            }
        } else {
            content
        }
    }
}

/// Applies `glassEffectID` only when a namespace is provided.
struct OptionalGlassID<ID: Hashable & Sendable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
    }
}

/// Equatable haptic trigger carrying the feedback to play.
struct HapticEvent: Equatable {
    private(set) var counter = 0
    private(set) var action: ControlAction = .stop

    func next(_ action: ControlAction) -> HapticEvent {
        HapticEvent(counter: counter + 1, action: action)
    }

    var feedback: SensoryFeedback? {
        guard counter > 0 else { return nil }
        switch action {
        case .shock: return .impact(weight: .heavy)
        case .vibrate: return .impact(weight: .medium)
        case .sound: return .impact(weight: .light)
        case .stop: return .warning
        }
    }
}
