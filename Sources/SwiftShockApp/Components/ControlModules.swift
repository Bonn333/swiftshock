import SwiftUI

/// Share limits as shown in the UI. Duration is in seconds here (the API sends milliseconds).
struct SliderLimits: Equatable, Sendable {
    var maxIntensity: Double?
    var maxDurationSeconds: Double?

    static let none = SliderLimits()

    var hasLimits: Bool { maxIntensity != nil || maxDurationSeconds != nil }

    var intensityRange: ClosedRange<Double> {
        let upper = min(maxIntensity ?? ControlDefaults.intensityRange.upperBound, ControlDefaults.intensityRange.upperBound)
        return ControlDefaults.intensityRange.lowerBound...max(upper, ControlDefaults.intensityRange.lowerBound)
    }

    var durationRange: ClosedRange<Double> {
        let upper = min(maxDurationSeconds ?? ControlDefaults.durationRange.upperBound, ControlDefaults.durationRange.upperBound)
        return ControlDefaults.durationRange.lowerBound...max(upper, ControlDefaults.durationRange.lowerBound)
    }
}

/// Which actions the user may send (shared shockers); own shockers allow everything.
struct ControlPermissions: Equatable, Sendable {
    var sound = true
    var vibrate = true
    var shock = true
    var live = true

    static let all = ControlPermissions()

    var disabledActions: Set<ControlAction> {
        var set: Set<ControlAction> = []
        if !sound { set.insert(.sound) }
        if !vibrate { set.insert(.vibrate) }
        if !shock { set.insert(.shock) }
        return set
    }
}

/// Command produced by a control module. Duration is in seconds; the sender converts to ms.
struct ControlInput: Equatable, Sendable {
    let action: ControlAction
    let intensity: Int
    let durationSeconds: Double

    var durationMilliseconds: Int { Int((durationSeconds * 1000).rounded()) }
}

/// Classic module (default): two circle sliders + action buttons (`ClassicControlModule.svelte`).
struct ClassicControlModule: View {
    var limits: SliderLimits = .none
    var permissions: ControlPermissions = .all
    var isPaused: Bool
    var active: ControlAction?
    var glassNamespace: Namespace.ID?
    let send: (ControlInput) -> Void

    @State private var intensity = ControlDefaults.intensity
    @State private var duration = ControlDefaults.duration

    private var clampedIntensity: Double { min(intensity, limits.intensityRange.upperBound) }
    private var clampedDuration: Double { min(duration, limits.durationRange.upperBound) }

    var body: some View {
        VStack(spacing: 8) {
            if limits.hasLimits {
                LimitsDisplay(
                    maxIntensity: limits.intensityRange.upperBound,
                    maxDuration: limits.durationRange.upperBound
                )
            }
            HStack(spacing: 8) {
                CircleSlider(
                    name: "Intensity",
                    value: $intensity,
                    range: limits.intensityRange,
                    step: ControlDefaults.intensityStep,
                    hapticEvery: 5
                )
                CircleSlider(
                    name: "Duration",
                    value: $duration,
                    range: limits.durationRange,
                    step: ControlDefaults.durationStep,
                    hapticEvery: 0.5
                )
            }
            .frame(maxWidth: .infinity)
            ActionButtons(
                duration: clampedDuration,
                active: active,
                disabled: isPaused,
                disabledActions: permissions.disabledActions,
                glassNamespace: glassNamespace
            ) { action in
                send(ControlInput(action: action, intensity: Int(clampedIntensity), durationSeconds: clampedDuration))
            }
        }
    }
}

/// Rich module: linear sliders with icons (`RichControlModule.svelte`).
struct RichControlModule: View {
    var limits: SliderLimits = .none
    var permissions: ControlPermissions = .all
    var isPaused: Bool
    var active: ControlAction?
    var glassNamespace: Namespace.ID?
    let send: (ControlInput) -> Void

    @State private var intensity = ControlDefaults.intensity
    @State private var duration = ControlDefaults.duration

    var body: some View {
        VStack(spacing: 10) {
            sliderRow(systemImage: "cellularbars", value: $intensity, range: limits.intensityRange,
                      step: ControlDefaults.intensityStep, text: "\(Int(min(intensity, limits.intensityRange.upperBound)))%",
                      label: "Intensity")
            sliderRow(systemImage: "timer", value: $duration, range: limits.durationRange,
                      step: ControlDefaults.durationStep, text: formatDurationSeconds(min(duration, limits.durationRange.upperBound)),
                      label: "Duration")
            ActionButtons(
                duration: min(duration, limits.durationRange.upperBound),
                active: active,
                disabled: isPaused,
                disabledActions: permissions.disabledActions,
                glassNamespace: glassNamespace
            ) { action in
                send(ControlInput(
                    action: action,
                    intensity: Int(min(intensity, limits.intensityRange.upperBound)),
                    durationSeconds: min(duration, limits.durationRange.upperBound)
                ))
            }
        }
    }

    private func sliderRow(
        systemImage: String, value: Binding<Double>, range: ClosedRange<Double>,
        step: Double, text: String, label: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .frame(width: 24)
                .foregroundStyle(Theme.mutedForeground)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(label)
            Text(text)
                .font(.footnote.monospacedDigit())
                .frame(width: 44, alignment: .trailing)
        }
    }
}

/// Values shared by every card in Simple mode.
struct SimpleControlValues: Equatable {
    var shockIntensity = ControlDefaults.intensity
    var vibrationIntensity = ControlDefaults.intensity
    var duration = ControlDefaults.duration
}

/// Global panel shown above the list in Simple mode (`SimpleControlHeader.svelte`).
struct SimpleControlHeader: View {
    @Binding var values: SimpleControlValues

    var body: some View {
        HStack(spacing: 8) {
            CircleSlider(name: "Shock", value: $values.shockIntensity,
                         range: ControlDefaults.intensityRange, step: ControlDefaults.intensityStep, hapticEvery: 5)
            CircleSlider(name: "Vibration", value: $values.vibrationIntensity,
                         range: ControlDefaults.intensityRange, step: ControlDefaults.intensityStep, hapticEvery: 5)
            CircleSlider(name: "Duration", value: $values.duration,
                         range: ControlDefaults.durationRange, step: ControlDefaults.durationStep, hapticEvery: 0.5)
        }
        .padding(12)
        .background(Theme.card, in: .rect(cornerRadius: Theme.cardCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCornerRadius).stroke(Theme.border, lineWidth: 1))
    }
}

/// Simple module: buttons only, values from the shared header (`SimpleControlModule.svelte`).
/// Sound and Stop send intensity 0, like the site.
struct SimpleControlModule: View {
    let values: SimpleControlValues
    var isPaused: Bool
    var permissions: ControlPermissions = .all
    var active: ControlAction?
    var glassNamespace: Namespace.ID?
    let send: (ControlInput) -> Void

    var body: some View {
        ActionButtons(
            duration: values.duration,
            active: active,
            disabled: isPaused,
            disabledActions: permissions.disabledActions,
            glassNamespace: glassNamespace
        ) { action in
            let intensity: Double = switch action {
            case .shock: values.shockIntensity
            case .vibrate: values.vibrationIntensity
            case .sound, .stop: 0
            }
            send(ControlInput(action: action, intensity: Int(intensity), durationSeconds: values.duration))
        }
    }
}
