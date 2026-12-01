import SwiftUI

/// Vertical "touch and drag" live intensity pad, a port of the site's `LiveSlider.svelte`.
///
/// - Finger Y maps to `intensity = round((1 - y) * maxIntensity)` (top = max, bottom = 0).
/// - Releasing the finger resets to 0 and calls `onRelease` (the caller sends a 0 frame).
/// - Background graph: 3 s window, one sample per 16 ms, exponential smoothing τ = 50 ms,
///   newest sample on the right, 4 pt line with an alpha gradient and a soft glow pass.
struct LiveSliderView: View {
    @Binding var intensity: Double
    @Binding var isDragging: Bool
    var maxIntensity: Double = 100
    var onRelease: () -> Void = {}

    @State private var fraction: Double = 1 // 0 = top, 1 = bottom
    @State private var graph = LiveGraphBuffer()

    private let padding: CGFloat = 16

    var body: some View {
        GeometryReader { proxy in
            let area = CGRect(
                x: padding, y: padding,
                width: max(proxy.size.width - padding * 2, 1),
                height: max(proxy.size.height - padding * 2, 1)
            )
            ZStack(alignment: .topLeading) {
                graphLayer
                    .frame(width: area.width, height: area.height)
                    .background(Theme.muted.opacity(0.35), in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                    .clipShape(.rect(cornerRadius: 10))
                    .offset(x: area.minX, y: area.minY)

                handle
                    .position(x: area.midX, y: area.minY + fraction * area.height)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            // High priority so a vertical drag controls intensity instead of scrolling the list.
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        fraction = min(max((gesture.location.y - area.minY) / area.height, 0), 1)
                        intensity = ((1 - fraction) * maxIntensity).rounded()
                    }
                    .onEnded { _ in release() }
            )
        }
        .sensoryFeedback(.selection, trigger: Int(intensity / 10))
        .sensoryFeedback(.impact(weight: .heavy), trigger: intensity >= maxIntensity && isDragging)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live intensity")
        .accessibilityValue("\(Int(intensity)) percent")
        .accessibilityAdjustableAction { direction in
            // Mirrors the site's keyboard handling: 5% steps.
            switch direction {
            case .increment: fraction = max(0, fraction - 0.05)
            case .decrement: fraction = min(1, fraction + 0.05)
            @unknown default: break
            }
            intensity = ((1 - fraction) * maxIntensity).rounded()
        }
        .onChange(of: isDragging) { _, dragging in
            // An external reset (e.g. disconnect) puts the handle back to the bottom.
            if !dragging && intensity == 0 { fraction = 1 }
        }
    }

    private func release() {
        isDragging = false
        fraction = 1
        intensity = 0
        onRelease()
    }

    private var handle: some View {
        let size: CGFloat = isDragging ? 48 : 40
        return Text("\(Int(intensity))%")
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.black)
            .frame(width: size, height: size)
            .glassEffect(.regular.tint(.white.opacity(0.85)).interactive(), in: .circle)
            .animation(.snappy(duration: 0.15), value: isDragging)
    }

    private var graphLayer: some View {
        TimelineView(.animation) { timeline in
            let points = graph.advance(to: timeline.date, target: intensity)
            Canvas { context, size in
                LiveGraphBuffer.draw(points: points, max: maxIntensity, now: timeline.date, in: &context, size: size)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Rolling sample buffer for the live graph. Reference type so drawing does not
/// invalidate SwiftUI state; only touched from the main actor.
@MainActor
final class LiveGraphBuffer {
    struct Sample {
        let time: Date
        let value: Double
    }

    static let window: TimeInterval = 3
    static let sampleInterval: TimeInterval = 0.016
    static let smoothingTau: TimeInterval = 0.05

    private var samples: [Sample] = []
    private var smoothed: Double = 0
    private var lastFrame: Date?
    private var lastSample: Date?

    func advance(to now: Date, target: Double) -> [Sample] {
        let dt = lastFrame.map { now.timeIntervalSince($0) } ?? 0
        lastFrame = now
        let alpha = 1 - exp(-dt / Self.smoothingTau)
        smoothed += (target - smoothed) * alpha

        if lastSample.map({ now.timeIntervalSince($0) >= Self.sampleInterval }) ?? true {
            samples.append(Sample(time: now, value: smoothed))
            lastSample = now
            let cutoff = now.addingTimeInterval(-Self.window - 0.1)
            if let firstValid = samples.firstIndex(where: { $0.time >= cutoff }), firstValid > 0 {
                samples.removeFirst(firstValid)
            }
        }
        return samples
    }

    static func draw(points: [Sample], max maxValue: Double, now: Date, in context: inout GraphicsContext, size: CGSize) {
        guard points.count >= 2, maxValue > 0 else { return }
        var path = Path()
        for (index, sample) in points.enumerated() {
            let age = now.timeIntervalSince(sample.time)
            let x = size.width - CGFloat(age / window) * size.width
            let y = size.height - CGFloat(Swift.min(sample.value, maxValue) / maxValue) * size.height
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        let gradient = Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .white, location: 0.4),
            .init(color: .white, location: 1),
        ])
        let shading = GraphicsContext.Shading.linearGradient(
            gradient, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
        )
        // Outer blurred glow pass.
        context.drawLayer { glow in
            glow.opacity = 0.35
            glow.addFilter(.blur(radius: 4))
            glow.stroke(path, with: shading, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
        }
        // Crisp inner pass.
        context.stroke(path, with: shading, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
    }
}

/// The Live module that replaces the card body while a shocker is live
/// (`LiveControlModule.svelte`): type selector + 200 pt live pad.
struct LiveControlModule: View {
    @Binding var type: ControlAction
    @Binding var intensity: Double
    @Binding var isDragging: Bool
    var maxIntensity: Double = 100
    var glassNamespace: Namespace.ID?
    var onRelease: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(ControlAction.buttonOrder) { action in
                    ControlGlassButton(
                        action: action,
                        isHighlighted: false,
                        isSelected: type == action,
                        glassNamespace: glassNamespace
                    ) {
                        type = action
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: type)

            LiveSliderView(
                intensity: $intensity,
                isDragging: $isDragging,
                maxIntensity: maxIntensity,
                onRelease: onRelease
            )
            .frame(height: 200)
        }
    }
}
