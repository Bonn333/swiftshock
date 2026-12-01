import Foundation
import Tagged

// Wire DTOs for the user hub (`/1/hubs/user`, OpenShock `Common/Hubs/IUserHub.cs`).
//
// The dotnet SignalR client decodes container arguments with a plain `JSONDecoder()` and hands
// primitive arguments over as raw JSONSerialization values. So: dates and GUIDs are `String`,
// enums are tolerant (the server sends them as integers), and primitives are parsed by hand.

/// `DeviceStatus(IList<DeviceOnlineState>)` element.
struct DeviceOnlineStateWire: Codable, Sendable {
    var device: String
    var online: Bool
    var firmwareVersion: String?

    var model: DeviceStatus? {
        HubID(wireString: device).map { DeviceStatus(hub: $0, isOnline: online, firmwareVersion: firmwareVersion) }
    }
}

/// `Log(ControlLogSender sender, ...)` first argument.
struct ControlLogSenderWire: Codable, Sendable {
    var id: String
    var name: String
    var image: String?
    var customName: String?
    var connectionId: String?

    var model: ControlLogSender {
        ControlLogSender(
            id: UserID(wireString: id) ?? guestUserID,
            name: name,
            image: image.flatMap(URL.init(string:)),
            customName: customName)
    }
}

/// `Log(..., IEnumerable<ControlLog> logs)` element.
struct ControlLogWire: Codable, Sendable {
    struct ShockerInfo: Codable, Sendable {
        var id: String
        var name: String
    }

    var shocker: ShockerInfo
    var type: ControlType
    var intensity: Int
    var duration: Int
    var executedAt: String

    var model: ControlLog? {
        guard let id = ShockerID(wireString: shocker.id) else { return nil }
        return ControlLog(
            shocker: id, shockerName: shocker.name, type: type, intensity: intensity, duration: duration,
            executedAt: OpenShockDate.parse(executedAt) ?? Date())
    }
}

/// `ControlV2(IReadOnlyList<Control> shocks, string? customName)` element.
/// The hub's JSON options have no string-enum converter, so `type` must be the integer.
struct HubControlWire: Codable, Hashable, Sendable {
    var id: String
    var type: Int
    var intensity: Int
    var duration: Int
    var exclusive: Bool

    init(_ command: ControlCommand) {
        let safe = command.clamped()
        id = safe.shocker.wireString
        type = safe.type.wireNumber ?? 0
        intensity = safe.intensity
        duration = safe.durationMs
        exclusive = safe.exclusive
    }
}

/// Parses a primitive hub argument that may arrive as Int, NSNumber, Double or String.
func hubInt(_ value: Any) -> Int? {
    switch value {
    case let int as Int: int
    case let number as NSNumber: number.intValue
    case let double as Double: Int(double)
    case let string as String: Int(string)
    default: nil
    }
}

func hubString(_ value: Any) -> String? {
    switch value {
    case let string as String: string
    case let string as NSString: String(describing: string)
    default: nil
    }
}
