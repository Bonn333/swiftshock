import SwiftUI

/// Design tokens mirroring the OpenShock web app (dark theme only).
/// Source: svelte-core `theme.css` (`.dark` block).
enum Theme {
    // MARK: Solid content colours (oklch values from the site converted to sRGB)

    /// Pure black, the same as the system background of lists and forms, so every screen matches
    /// (the site's `--background: oklch(0.145 0 0)` is a slightly lighter #0A0A0A).
    static let background = Color.black
    /// `--card: oklch(0.205 0 0)`
    static let card = Color(red: 0.090, green: 0.090, blue: 0.090)
    /// `--muted` / `--secondary: oklch(0.269 0 0)`
    static let muted = Color(red: 0.149, green: 0.149, blue: 0.149)
    /// `--muted-foreground: oklch(0.708 0 0)`
    static let mutedForeground = Color(red: 0.631, green: 0.631, blue: 0.631)
    /// `--border: oklch(1 0 0 / 10%)`
    static let border = Color.white.opacity(0.10)
    /// `--success: oklch(0.7 0.15 155)`
    static let success = Color(red: 0.235, green: 0.737, blue: 0.408)
    /// `--destructive: oklch(0.704 0.191 22.216)`
    static let destructive = Color(red: 0.984, green: 0.369, blue: 0.341)
    /// `--warning: oklch(0.78 0.16 80)`
    static let warning = Color(red: 0.937, green: 0.694, blue: 0.161)

    // MARK: Accents

    /// Circle slider value arc (`stroke-blue-400`).
    static let sliderAccent = Color(red: 0x60 / 255, green: 0xA5 / 255, blue: 0xFA / 255)
    /// Activity pulse colour (`#0dd`, ActionButtons.svelte).
    static let activityA = Color(red: 0, green: 0xDD / 255, blue: 0xDD / 255)
    /// LIVE gradient (`rgb(185,123,255)` → `#e100ff`).
    static let liveGradientStart = Color(red: 185 / 255, green: 123 / 255, blue: 1)
    static let liveGradientEnd = Color(red: 0xE1 / 255, green: 0, blue: 1)
    /// Single tint used for the LIVE glass pill (midpoint of the gradient).
    static let liveTint = Color(red: 0xC0 / 255, green: 0x4B / 255, blue: 1)
    static let stopTint = Color.red

    static var liveGradient: LinearGradient {
        LinearGradient(colors: [liveGradientStart, liveGradientEnd], startPoint: .leading, endPoint: .trailing)
    }

    // MARK: Metrics

    static let cardCornerRadius: CGFloat = 12
    static let cardSpacing: CGFloat = 16
    static let cardMinWidth: CGFloat = 320
    /// Period of the "active" pulse animation (`party 0.33s`).
    static let pulsePeriod: Double = 0.33
}

/// Control limits and defaults from `src/lib/constants/ControlConstants.ts`.
enum ControlDefaults {
    static let intensity: Double = 25
    static let intensityRange: ClosedRange<Double> = 0...100
    static let intensityStep: Double = 1

    /// Durations are in seconds in the UI and sent as milliseconds.
    static let duration: Double = 1.0
    static let durationRange: ClosedRange<Double> = 0.3...30
    static let durationStep: Double = 0.1
}

/// UI-side control action. Raw values match the SignalR `ControlType` numbers.
enum ControlAction: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case stop = 0
    case shock = 1
    case vibrate = 2
    case sound = 3

    var id: Int { rawValue }

    /// Button order on the site: Sound, Vibrate, Shock.
    static let buttonOrder: [ControlAction] = [.sound, .vibrate, .shock]

    var title: String {
        switch self {
        case .stop: "Stop"
        case .shock: "Shock"
        case .vibrate: "Vibrate"
        case .sound: "Sound"
        }
    }

    var systemImage: String {
        switch self {
        case .stop: "stop.fill"
        case .shock: "bolt.fill"
        case .vibrate: "water.waves"
        case .sound: "speaker.wave.2.fill"
        }
    }

    /// Glass tint used while the action is active or selected.
    var tint: Color {
        switch self {
        case .stop: Theme.stopTint
        case .shock: .orange
        case .vibrate: Theme.activityA
        case .sound: Theme.sliderAccent
        }
    }
}

/// Formats a duration in seconds like the site's `formatDurationSeconds` ("1s", "1.5s").
func formatDurationSeconds(_ seconds: Double) -> String {
    let rounded = (seconds * 10).rounded() / 10
    if rounded == rounded.rounded() {
        return "\(Int(rounded))s"
    }
    return String(format: "%.1fs", rounded)
}
