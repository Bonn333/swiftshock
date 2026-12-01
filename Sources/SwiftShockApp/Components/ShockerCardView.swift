import SwiftUI

/// Online/offline dot (`bg-success` / `bg-destructive`).
struct StatusDot: View {
    let isOnline: Bool
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(isOnline ? Theme.success : Theme.destructive)
            .frame(width: size, height: size)
            .accessibilityLabel(isOnline ? "Online" : "Offline")
    }
}

/// Max intensity / duration line shown when share limits apply (`LimitsDisplay.svelte`).
struct LimitsDisplay: View {
    let maxIntensity: Double
    let maxDuration: Double

    var body: some View {
        HStack(spacing: 12) {
            Label("\(Int(maxIntensity))%", systemImage: "gauge.with.dots.needle.50percent")
                .accessibilityLabel("Max intensity \(Int(maxIntensity)) percent")
            Label(formatDurationSeconds(maxDuration), systemImage: "timer")
                .accessibilityLabel("Max duration \(formatDurationSeconds(maxDuration))")
        }
        .labelStyle(CompactLabelStyle())
        .font(.caption)
        .foregroundStyle(Theme.mutedForeground)
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

/// Card container for one shocker (`ShockerCard.svelte`).
///
/// The card itself is solid content (not glass); the header controls are glass and share
/// one `GlassEffectContainer` so they blend when close.
struct ShockerCardView<HeaderAccessories: View, Body: View>: View {
    let name: String
    var hubName: String?
    var hubOnline: Bool = false
    var showHubBadge: Bool = false
    var subtitle: String?
    @ViewBuilder var accessories: () -> HeaderAccessories
    @ViewBuilder var content: () -> Body

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.border)
            content()
                .padding(8)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCornerRadius)
                .stroke(Theme.border, lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if showHubBadge, let hubName {
                    HStack(spacing: 6) {
                        StatusDot(isOnline: hubOnline, size: 6)
                        Text(hubName)
                            .lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.mutedForeground)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(Theme.mutedForeground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 6) {
                    accessories()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Round glass icon button used in card headers (pause/resume, menu).
struct HeaderGlassIcon: View {
    let systemImage: String
    var isLoading: Bool = false

    var body: some View {
        ZStack {
            if isLoading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.semibold))
            }
        }
        .frame(width: 32, height: 32)
        .contentShape(.circle)
        .glassEffect(.regular.interactive(), in: .circle)
    }
}
