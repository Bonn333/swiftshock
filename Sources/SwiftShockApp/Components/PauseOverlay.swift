import SwiftUI

/// Overlay shown on the card body while a shocker is paused (`PauseOverlay.svelte`).
///
/// No blur, only opacity and a solid pill. The controls underneath are disabled and dimmed with
/// `pausedDimming(_:)`; this overlay blocks every touch on the card body and shows a solid pill
/// over the (disabled) button row, below the dial values. Owners can tap the pill to resume;
/// shared shockers show a label, public shares include the reason.
struct PauseOverlay: View {
    let isPaused: Bool
    var reason: String?
    /// When set (owner), the pill is a button that resumes the shocker.
    var resume: (() async -> Void)?

    @State private var resuming = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if isPaused {
                // Nobody can drag the dials or tap the buttons of a paused shocker.
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture {}
                    .accessibilityHidden(true)
                pill
                    .padding(.bottom, 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.easeOut(duration: 0.3), value: isPaused)
    }

    @ViewBuilder
    private var pill: some View {
        if let resume {
            Button {
                Task {
                    resuming = true
                    await resume()
                    resuming = false
                }
            } label: {
                HStack(spacing: 8) {
                    if resuming {
                        ProgressView()
                        Text("Resuming...")
                    } else {
                        Image(systemName: "pause.fill")
                            .foregroundStyle(Theme.warning)
                        Text("Paused")
                        Text("· Tap to resume")
                            .foregroundStyle(Theme.mutedForeground)
                    }
                }
                .modifier(PausePillStyle())
            }
            .buttonStyle(.plain)
            .disabled(resuming)
            .accessibilityLabel(resuming ? "Resuming" : "Paused. Tap to resume")
            .sensoryFeedback(.success, trigger: resuming == false && !isPaused)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "pause.fill")
                    .foregroundStyle(Theme.warning)
                Text(reason.map { "Paused at \($0) level" } ?? "Paused")
            }
            .modifier(PausePillStyle())
            .accessibilityElement(children: .combine)
        }
    }
}

/// Solid, readable capsule (not see-through glass, so nothing under it shows through).
private struct PausePillStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Color(white: 0.16), in: .capsule)
            .overlay(Capsule().strokeBorder(Theme.warning.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
    }
}

extension View {
    /// Disables and dims a paused shocker's controls (glass included: applied outside the
    /// `GlassEffectContainer`, so the container's output is dimmed as a whole).
    func pausedDimming(_ isPaused: Bool) -> some View {
        self
            .disabled(isPaused)
            .saturation(isPaused ? 0 : 1)
            .opacity(isPaused ? 0.35 : 1)
            .animation(.easeOut(duration: 0.3), value: isPaused)
    }
}
