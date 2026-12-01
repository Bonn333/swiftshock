import Foundation
import Tagged

/// Hard limits enforced by the backend (`HardLimits`, `ApiTokenControlLimits.cs`).
public enum ControlLimits {
    /// Intensity in percent.
    public static let intensity: ClosedRange<Int> = 0...100
    /// Duration in milliseconds.
    public static let durationMs: ClosedRange<Int> = 300...65535
    /// Duration used when sending `Stop` (any valid value; the device ignores it).
    public static let stopDurationMs = 300
}

/// One command for one shocker (element of `shocks` in `POST /2/shockers/control`,
/// or of `ControlV2` on the user hub).
public struct ControlCommand: Hashable, Sendable {
    public var shocker: ShockerID
    public var type: ControlType
    /// 0...100. Clamped when encoded.
    public var intensity: Int
    /// Milliseconds, 300...65535. Clamped when encoded.
    public var durationMs: Int
    /// If true, overrides Live Mode on this shocker for the command's duration.
    public var exclusive: Bool

    public init(shocker: ShockerID, type: ControlType, intensity: Int, durationMs: Int, exclusive: Bool = false) {
        self.shocker = shocker
        self.type = type
        self.intensity = intensity
        self.durationMs = durationMs
        self.exclusive = exclusive
    }

    /// A stop command (valid intensity and duration, which the server requires).
    public static func stop(_ shocker: ShockerID) -> ControlCommand {
        ControlCommand(shocker: shocker, type: .stop, intensity: 0, durationMs: ControlLimits.stopDurationMs)
    }

    /// Clamps to the hard limits and, if given, to share limits.
    public func clamped(to limits: ShockerLimits = .none) -> ControlCommand {
        var copy = self
        copy.intensity = min(max(intensity, ControlLimits.intensity.lowerBound), limits.maxIntensity)
        copy.durationMs = min(max(durationMs, ControlLimits.durationMs.lowerBound), limits.maxDurationMs)
        return copy
    }
}

extension ControlCommand: Codable {
    private enum CodingKeys: String, CodingKey { case id, type, intensity, duration, exclusive }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shocker = try c.decode(ShockerID.self, forKey: .id)
        type = try c.decode(ControlType.self, forKey: .type)
        intensity = try c.decode(Int.self, forKey: .intensity)
        durationMs = try c.decode(Int.self, forKey: .duration)
        exclusive = try c.decodeIfPresent(Bool.self, forKey: .exclusive) ?? false
    }

    /// REST form: `type` as a string. Values are clamped to the hard limits.
    public func encode(to encoder: any Encoder) throws {
        let safe = clamped()
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(shocker.wireString, forKey: .id)
        try c.encode(safe.type.wireName, forKey: .type)
        try c.encode(safe.intensity, forKey: .intensity)
        try c.encode(safe.durationMs, forKey: .duration)
        try c.encode(safe.exclusive, forKey: .exclusive)
    }
}

/// Body of `POST /2/shockers/control`.
public struct ControlRequest: Encodable, Hashable, Sendable {
    public var shocks: [ControlCommand]
    /// Shown in logs instead of the user name, e.g. `"Remote"`.
    public var customName: String?

    public init(shocks: [ControlCommand], customName: String? = nil) {
        self.shocks = shocks
        self.customName = customName
    }

    private enum CodingKeys: String, CodingKey { case shocks, customName }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(shocks, forKey: .shocks)
        try c.encode(customName, forKey: .customName) // explicit null, like the website
    }
}
