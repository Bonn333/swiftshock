import Foundation
import Tagged

/// A hub (device) owned by the user, with its shockers (`GET /1/shockers/own`).
public struct Hub: Codable, Hashable, Sendable, Identifiable {
    public var id: HubID
    public var name: String
    public var createdOn: Date?
    public var shockers: [Shocker]

    public init(id: HubID, name: String, createdOn: Date? = nil, shockers: [Shocker] = []) {
        self.id = id
        self.name = name
        self.createdOn = createdOn
        self.shockers = shockers
    }

    private enum CodingKeys: String, CodingKey { case id, name, createdOn, shockers }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(HubID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdOn = try? c.decodeIfPresent(Date.self, forKey: .createdOn)
        shockers = try c.decodeIfPresent([Shocker].self, forKey: .shockers) ?? []
    }
}

/// A shocker the user owns.
public struct Shocker: Codable, Hashable, Sendable, Identifiable {
    public var id: ShockerID
    public var name: String
    /// RF id of the collar (0...65535).
    public var rfId: Int
    public var model: ShockerModel
    public var isPaused: Bool
    public var createdOn: Date?

    public init(id: ShockerID, name: String, rfId: Int, model: ShockerModel, isPaused: Bool = false, createdOn: Date? = nil) {
        self.id = id
        self.name = name
        self.rfId = rfId
        self.model = model
        self.isPaused = isPaused
        self.createdOn = createdOn
    }

    private enum CodingKeys: String, CodingKey { case id, name, rfId, model, isPaused, createdOn }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ShockerID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        rfId = try c.decodeIfPresent(Int.self, forKey: .rfId) ?? 0
        model = try c.decodeIfPresent(ShockerModel.self, forKey: .model) ?? .unknown
        isPaused = try c.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
        createdOn = try? c.decodeIfPresent(Date.self, forKey: .createdOn)
    }
}

/// What a share allows (`ShockerPermissions`).
public struct ShockerPermissions: Codable, Hashable, Sendable {
    public var vibrate: Bool
    public var sound: Bool
    public var shock: Bool
    /// Live Mode (LCG) allowed.
    public var live: Bool

    /// Everything allowed (own shockers).
    public static let owner = ShockerPermissions(vibrate: true, sound: true, shock: true, live: true)

    public init(vibrate: Bool, sound: Bool, shock: Bool, live: Bool = false) {
        self.vibrate = vibrate
        self.sound = sound
        self.shock = shock
        self.live = live
    }

    private enum CodingKeys: String, CodingKey { case vibrate, sound, shock, live }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vibrate = try c.decodeIfPresent(Bool.self, forKey: .vibrate) ?? false
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? false
        shock = try c.decodeIfPresent(Bool.self, forKey: .shock) ?? false
        live = try c.decodeIfPresent(Bool.self, forKey: .live) ?? false
    }

    /// Mirrors the server rule for non-live commands: `Stop` is allowed if any action is (`PermissionUtils.cs`).
    public func allows(_ type: ControlType) -> Bool {
        switch type {
        case .shock: shock
        case .vibrate: vibrate
        case .sound: sound
        case .stop: shock || vibrate || sound
        case .unknown: false
        }
    }
}

/// Share limits. `nil` means "no limit" (full hardware range).
public struct ShockerLimits: Codable, Hashable, Sendable {
    /// Max intensity 0...100.
    public var intensity: Int?
    /// Max duration in milliseconds (300...65535).
    public var duration: Int?

    public static let none = ShockerLimits(intensity: nil, duration: nil)

    public init(intensity: Int?, duration: Int?) {
        self.intensity = intensity
        self.duration = duration
    }

    /// Effective maximum intensity (0...100).
    public var maxIntensity: Int { min(intensity ?? ControlLimits.intensity.upperBound, ControlLimits.intensity.upperBound) }
    /// Effective maximum duration in milliseconds.
    public var maxDurationMs: Int { min(duration ?? ControlLimits.durationMs.upperBound, ControlLimits.durationMs.upperBound) }
}

/// A user who shares shockers with me (`GET /1/shockers/shared`).
public struct SharedOwner: Codable, Hashable, Sendable, Identifiable {
    public var id: UserID
    public var name: String
    public var image: URL?
    public var devices: [SharedHub]

    private enum CodingKeys: String, CodingKey { case id, name, image, devices }

    public init(id: UserID, name: String, image: URL?, devices: [SharedHub]) {
        self.id = id
        self.name = name
        self.image = image
        self.devices = devices
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UserID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        image = try? c.decodeIfPresent(URL.self, forKey: .image)
        devices = try c.decodeIfPresent([SharedHub].self, forKey: .devices) ?? []
    }
}

/// A hub of another user, containing shockers shared with me.
public struct SharedHub: Codable, Hashable, Sendable, Identifiable {
    public var id: HubID
    public var name: String
    public var shockers: [SharedShocker]

    public init(id: HubID, name: String, shockers: [SharedShocker]) {
        self.id = id
        self.name = name
        self.shockers = shockers
    }
}

/// A shocker shared with me.
public struct SharedShocker: Codable, Hashable, Sendable, Identifiable {
    public var id: ShockerID
    public var name: String
    /// Paused by the owner or for this share. The backend does not say which.
    public var isPaused: Bool
    public var permissions: ShockerPermissions
    public var limits: ShockerLimits

    public init(id: ShockerID, name: String, isPaused: Bool, permissions: ShockerPermissions, limits: ShockerLimits) {
        self.id = id
        self.name = name
        self.isPaused = isPaused
        self.permissions = permissions
        self.limits = limits
    }
}
