import Foundation

/// Shocker command type. Wire: `"Stop"/"Shock"/"Vibrate"/"Sound"` (REST, LCG) or `0...3` (SignalR).
public enum ControlType: TolerantEnum {
    case stop, shock, vibrate, sound, unknown

    public static var unknownCase: ControlType { .unknown }
    public static var actions: [ControlType] { [.sound, .vibrate, .shock] }

    public var wireName: String {
        switch self {
        case .stop: "Stop"
        case .shock: "Shock"
        case .vibrate: "Vibrate"
        case .sound: "Sound"
        case .unknown: "Unknown"
        }
    }

    public var wireNumber: Int? {
        switch self {
        case .stop: 0
        case .shock: 1
        case .vibrate: 2
        case .sound: 3
        case .unknown: nil
        }
    }
}

/// Shocker hardware model.
public enum ShockerModel: TolerantEnum {
    case caiXianlin, petTrainer, petrainer998DR, wellturnT330, unknown

    public static var unknownCase: ShockerModel { .unknown }
    public static var known: [ShockerModel] { [.caiXianlin, .petTrainer, .petrainer998DR, .wellturnT330] }

    public var wireName: String {
        switch self {
        case .caiXianlin: "CaiXianlin"
        case .petTrainer: "PetTrainer"
        case .petrainer998DR: "Petrainer998DR"
        case .wellturnT330: "WellturnT330"
        case .unknown: "Unknown"
        }
    }

    public var wireNumber: Int? {
        switch self {
        case .caiXianlin: 0
        case .petTrainer: 1
        case .petrainer998DR: 2
        case .wellturnT330: 3
        case .unknown: nil
        }
    }

    public var displayName: String {
        switch self {
        case .caiXianlin: "CaiXianlin"
        case .petTrainer: "PetTrainer"
        case .petrainer998DR: "Petrainer 998DR"
        case .wellturnT330: "Wellturn T330"
        case .unknown: "Unknown"
        }
    }
}

/// Account role.
public enum Role: TolerantEnum {
    case support, staff, admin, system, unknown

    public static var unknownCase: Role { .unknown }

    public var wireName: String {
        switch self {
        case .support: "Support"
        case .staff: "Staff"
        case .admin: "Admin"
        case .system: "System"
        case .unknown: "Unknown"
        }
    }

    public var wireNumber: Int? {
        switch self {
        case .support: 0
        case .staff: 1
        case .admin: 2
        case .system: 3
        case .unknown: nil
        }
    }
}

/// Why a hub's data changed (SignalR `DeviceUpdate`, sent as an integer).
public enum DeviceUpdateKind: TolerantEnum {
    case created, updated, shockerUpdated, deleted, paired, unknown

    public static var unknownCase: DeviceUpdateKind { .unknown }

    public var wireName: String {
        switch self {
        case .created: "Created"
        case .updated: "Updated"
        case .shockerUpdated: "ShockerUpdated"
        case .deleted: "Deleted"
        case .paired: "Paired"
        case .unknown: "Unknown"
        }
    }

    public var wireNumber: Int? {
        switch self {
        case .created: 0
        case .updated: 1
        case .shockerUpdated: 2
        case .deleted: 3
        case .paired: 4
        case .unknown: nil
        }
    }
}

/// Why a shocker is paused (bit field). Wire: integer.
public struct PauseReason: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let shocker = PauseReason(rawValue: 1)
    public static let userShare = PauseReason(rawValue: 2)
    public static let publicShare = PauseReason(rawValue: 4)

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let number = try? c.decode(Int.self) {
            self.init(rawValue: number)
            return
        }
        // Tolerate a flags string such as "Shocker, Share".
        let text = (try? c.decode(String.self)) ?? ""
        var value: PauseReason = []
        for part in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) {
            switch part {
            case "shocker": value.insert(.shocker)
            case "share", "usershare": value.insert(.userShare)
            case "sharelink", "publicshare": value.insert(.publicShare)
            default: break
            }
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    /// English description, e.g. "Paused by the owner".
    public var displayText: String? {
        if contains(.shocker) { return "Paused by the owner" }
        if contains(.userShare) { return "Paused for this share" }
        if contains(.publicShare) { return "Paused for this public share" }
        return nil
    }
}
