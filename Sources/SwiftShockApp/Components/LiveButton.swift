import SwiftUI

/// Visual state of the LIVE pill (`LiveButton.svelte`).
enum LiveButtonState: Equatable, Sendable {
    case off
    case connecting
    case live
    /// Shocker is paused and not live: the pill is dimmed and not tappable.
    case disabled
}

/// The small "LIVE" glass pill in the card header.
/// Tap toggles live control for this shocker; the context menu (long press) toggles the
/// whole hub, the touch equivalent of Ctrl+click on the site.
struct LiveButton: View {
    let state: LiveButtonState
    /// True if any shocker on the same hub is live (decides "Start" vs "Stop" for the hub).
    var hubIsLive: Bool = false
    let toggle: () -> Void
    var setHubLive: ((Bool) -> Void)?

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                label
                if state == .connecting {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(glass, in: .capsule)
        .disabled(state == .disabled)
        .opacity(state == .disabled ? 0.4 : 1)
        .contextMenu {
            if let setHubLive {
                Button {
                    setHubLive(!hubIsLive)
                } label: {
                    Label(
                        hubIsLive ? "Stop Live for Whole Hub" : "Start Live for Whole Hub",
                        systemImage: hubIsLive ? "stop.circle" : "dot.radiowaves.left.and.right"
                    )
                }
            }
        }
        .sensoryFeedback(.selection, trigger: state)
        .accessibilityLabel("Live control")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Double-tap to toggle live control for this shocker.")
    }

    @ViewBuilder
    private var label: some View {
        let text = Text("LIVE")
            .font(.caption2.weight(.bold))
            .tracking(1)
        if state == .live {
            text.foregroundStyle(Theme.liveGradient)
        } else {
            text.foregroundStyle(Theme.mutedForeground)
        }
    }

    private var glass: Glass {
        state == .live ? .regular.tint(Theme.liveTint.opacity(0.35)).interactive() : .regular.interactive()
    }

    private var accessibilityValue: String {
        switch state {
        case .off: "Off"
        case .connecting: "Connecting"
        case .live: "On"
        case .disabled: "Unavailable while paused"
        }
    }
}

/// "{gateway} ({country}) · {latency} ms" line shown under the header while live.
struct LiveGatewayLabel: View {
    let gateway: String?
    let country: String?
    let latencyMs: Int

    var body: some View {
        if let gateway {
            Text("\(gateway)\(country.map { " (\($0))" } ?? "") · \(latencyMs) ms")
                .font(.caption2)
                .foregroundStyle(Theme.mutedForeground)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
