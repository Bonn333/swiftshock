import SwiftUI

/// Circular 270° gauge slider, a port of the site's `CircleSlider.svelte`.
///
/// Geometry (in a 100×100 view box): centre 50/50, radius 40, arc from 135° to 405°
/// (gap at the bottom), track stroke 20, value stroke 10, knob radius 10.
/// Behaviour: touching jumps to the finger, dragging follows it with wrap protection
/// across the bottom gap, the value snaps to `step`, and the drawn arc animates (0.4 s ease-out).
struct CircleSlider: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// Emit a selection haptic every time the value crosses a multiple of this amount.
    var hapticEvery: Double? = nil

    @State private var lastFraction: Double?
    @State private var displayedFraction: Double = 0
    @State private var isDragging = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    private static let arcSpan: Double = 270
    private static let startAngle: Double = 135

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let unit = size / 100
            let radius = 40 * unit
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)

            ZStack {
                arc(to: 1)
                    .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 20 * unit, lineCap: .round))
                    .frame(width: radius * 2, height: radius * 2)

                arc(to: displayedFraction)
                    .stroke(Theme.sliderAccent, style: StrokeStyle(lineWidth: 10 * unit, lineCap: .round))
                    .frame(width: radius * 2, height: radius * 2)

                // The knob keeps its own d×d frame (its glass is sized from that frame) and is placed
                // with plain `.position`. No rotation/offset effects: inside a GlassEffectContainer
                // those made the glass render as a large, displaced bubble. The point is computed
                // from the *animated* fraction by `ArcPlacement`, so animations follow the arc
                // instead of a straight chord through the dial.
                knob(diameter: 20 * unit)
                    .modifier(ArcPlacement(
                        fraction: displayedFraction, center: center, radius: radius,
                        startAngle: Self.startAngle, arcSpan: Self.arcSpan))
                    .allowsHitTesting(false)

                // Touch target: a ring around the arc only, so the centre field stays tappable.
                Color.clear
                    .frame(width: size, height: size)
                    .contentShape(
                        Circle()
                            .inset(by: 10 * unit)
                            .stroke(style: StrokeStyle(lineWidth: 30 * unit))
                    )
                    .highPriorityGesture(dragGesture(center: CGPoint(x: size / 2, y: size / 2)))
                    .position(center)

                valueField
                    .frame(width: 56)
                    .position(center)

                Text(name)
                    .font(.caption)
                    .foregroundStyle(Theme.mutedForeground)
                    .position(x: center.x, y: center.y + radius + 2 * unit)
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 150)
        .onAppear { displayedFraction = fraction(of: value) }
        .onChange(of: value) { _, newValue in
            setDisplayed(fraction(of: newValue), animated: !isDragging)
        }
        .onChange(of: range) { _, _ in
            setDisplayed(fraction(of: value), animated: !isDragging)
        }
        .sensoryFeedback(.selection, trigger: hapticBucket)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(formattedValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = snap(value + step)
            case .decrement: value = snap(value - step)
            @unknown default: break
            }
        }
    }

    // MARK: Drawing

    private func arc(to fraction: Double) -> some Shape {
        Circle()
            .trim(from: 0, to: 0.75 * min(max(fraction, 0), 1))
            .rotation(.degrees(Self.startAngle))
    }

    @ViewBuilder
    private func knob(diameter: CGFloat) -> some View {
        let dot = Circle()
            .fill(Color.white.opacity(0.85))
            .frame(width: diameter * 0.6, height: diameter * 0.6)
            .frame(width: diameter, height: diameter)
        if isEnabled {
            // Not `.interactive()`: the knob never receives touches (the ring gesture does).
            dot
                .glassEffect(.regular, in: .circle)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        } else {
            // Disabled (e.g. paused): a plain knob, so it dims with the card instead of being
            // composited as glass above everything else.
            dot.background(Theme.muted, in: .circle)
        }
    }

    /// Finger on the dial: follow it exactly. Programmatic changes animate (arc and knob share the
    /// same animated fraction, so they stay together).
    private func setDisplayed(_ fraction: Double, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.4)) { displayedFraction = fraction }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { displayedFraction = fraction }
        }
    }

    private var valueField: some View {
        TextField(name, value: $value, format: .number.precision(.fractionLength(step < 1 ? 1 : 0)))
            .font(.title3.bold())
            .multilineTextAlignment(.center)
            .keyboardType(.decimalPad)
            .focused($fieldFocused)
            .contentTransition(.numericText())
            .onChange(of: fieldFocused) { _, focused in
                if !focused { value = snap(value) }
            }
            .toolbar {
                if fieldFocused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { fieldFocused = false }
                    }
                }
            }
    }

    // MARK: Interaction

    private func dragGesture(center: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                isDragging = true
                var newFraction = fraction(at: gesture.location, center: center)
                if gesture.translation == .zero {
                    // First touch: jump straight to the finger (no wrap protection).
                    lastFraction = nil
                } else {
                    newFraction = applyWrapProtection(newFraction)
                }
                lastFraction = newFraction
                value = snap(range.lowerBound + newFraction * (range.upperBound - range.lowerBound))
            }
            .onEnded { _ in
                lastFraction = nil
                isDragging = false
            }
    }

    /// Maps a touch point to a 0…1 position on the arc (0 = start at 135°, 1 = end at 405°).
    private func fraction(at point: CGPoint, center: CGPoint) -> Double {
        // atan2(dx, -dy): 0° at the top, positive clockwise (same as the site).
        let angle = atan2(point.x - center.x, center.y - point.y) * 180 / .pi
        return min(max(angle / Self.arcSpan + 0.5, 0), 1)
    }

    /// Prevents jumping between min and max across the bottom gap.
    private func applyWrapProtection(_ fraction: Double) -> Double {
        guard let last = lastFraction, abs(fraction - last) > 0.5 else { return fraction }
        if last > 0.75 && fraction < 0.25 { return 1 }
        if last < 0.25 && fraction > 0.75 { return 0 }
        return fraction
    }

    private func fraction(of value: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    private func snap(_ raw: Double) -> Double {
        let steps = ((raw - range.lowerBound) / step).rounded()
        let snapped = range.lowerBound + steps * step
        let decimals = step < 1 ? 10.0 : 1.0
        return min(max((snapped * decimals).rounded() / decimals, range.lowerBound), range.upperBound)
    }

    private var hapticBucket: Int {
        guard let every = hapticEvery, every > 0 else { return 0 }
        return Int((value / every).rounded(.down))
    }

    private var formattedValue: String {
        step < 1 ? formatDurationSeconds(value) : "\(Int(value)) percent"
    }
}

/// Places a view on a circle at `fraction` of the arc with plain `.position` (layout, not a render
/// effect). `fraction` is animatable, so SwiftUI interpolates the *angle* and the view moves along
/// the arc, staying in step with the arc's animated trim.
private struct ArcPlacement: ViewModifier, Animatable {
    var fraction: Double
    let center: CGPoint
    let radius: CGFloat
    let startAngle: Double
    let arcSpan: Double

    // `Animatable` is not main-actor isolated; the property only touches a Sendable stored value.
    nonisolated var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func body(content: Content) -> some View {
        let radians = (startAngle + fraction * arcSpan) * .pi / 180
        content.position(x: center.x + radius * cos(radians), y: center.y + radius * sin(radians))
    }
}