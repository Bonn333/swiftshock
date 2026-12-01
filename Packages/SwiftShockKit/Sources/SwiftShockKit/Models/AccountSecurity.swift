import Foundation
import Tagged

public typealias SessionID = Tagged<LoginSession, UUID>
public typealias APITokenID = Tagged<APIToken, UUID>

// MARK: - Sessions

/// A login session (`GET /1/sessions`, `LoginSessionResponse`).
public struct LoginSession: Codable, Hashable, Sendable, Identifiable {
    /// Public id (not the secret session token).
    public var id: SessionID
    public var ip: String
    public var userAgent: String
    public var created: Date?
    public var expires: Date?
    public var lastUsed: Date?
    public var asnOrg: String?
    public var isVpn: Bool?
    public var countryCode: String?
    public var city: String?

    private enum CodingKeys: String, CodingKey {
        case id, ip, userAgent, created, expires, lastUsed, asnOrg, isVpn, countryCode, city
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(SessionID.self, forKey: .id)
        ip = try c.decodeIfPresent(String.self, forKey: .ip) ?? ""
        userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent) ?? ""
        created = try? c.decodeIfPresent(Date.self, forKey: .created)
        expires = try? c.decodeIfPresent(Date.self, forKey: .expires)
        lastUsed = try? c.decodeIfPresent(Date.self, forKey: .lastUsed)
        asnOrg = try c.decodeIfPresent(String.self, forKey: .asnOrg)
        isVpn = try c.decodeIfPresent(Bool.self, forKey: .isVpn)
        countryCode = try c.decodeIfPresent(String.self, forKey: .countryCode)
        city = try c.decodeIfPresent(String.self, forKey: .city)
    }

    /// True for sessions created by this app (`User-Agent: SwiftShock-iOS/…`, or `OpenShock-iOS/…` from builds before the rename).
    public var isFromThisApp: Bool { userAgent.hasPrefix("SwiftShock-iOS/") || userAgent.hasPrefix("OpenShock-iOS/") }
}

// MARK: - API tokens

/// API token permission. Wire: `"shockers.use"` etc.
public enum TokenPermission: TolerantEnum {
    case shockersUse, shockersEdit, shockersPause, devicesEdit, devicesAuth
    case usersharesEdit, usersharesPause, publicsharesPause, publicsharesEdit, unknown

    public static var unknownCase: TokenPermission { .unknown }
    public static var known: [TokenPermission] { allCases.filter { $0 != .unknown } }

    public var wireName: String {
        switch self {
        case .shockersUse: "shockers.use"
        case .shockersEdit: "shockers.edit"
        case .shockersPause: "shockers.pause"
        case .devicesEdit: "devices.edit"
        case .devicesAuth: "devices.auth"
        case .usersharesEdit: "usershares.edit"
        case .usersharesPause: "usershares.pause"
        case .publicsharesPause: "publicshares.pause"
        case .publicsharesEdit: "publicshares.edit"
        case .unknown: "unknown"
        }
    }

    public var wireNumber: Int? {
        switch self {
        case .shockersUse: 0
        case .shockersEdit: 1
        case .shockersPause: 2
        case .devicesEdit: 3
        case .devicesAuth: 4
        case .usersharesEdit: 5
        case .usersharesPause: 6
        case .publicsharesPause: 7
        case .publicsharesEdit: 8
        case .unknown: nil
        }
    }

    /// English label for the token editor.
    public var displayName: String {
        switch self {
        case .shockersUse: "Use shockers"
        case .shockersEdit: "Edit shockers"
        case .shockersPause: "Pause shockers"
        case .devicesEdit: "Edit hubs"
        case .devicesAuth: "Read hub tokens"
        case .usersharesEdit: "Edit user shares"
        case .usersharesPause: "Pause user shares"
        case .publicsharesPause: "Pause public shares"
        case .publicsharesEdit: "Edit public shares"
        case .unknown: "Unknown"
        }
    }
}

/// How a token's min/max limit is applied (`ControlLimitMode`).
public enum TokenLimitMode: TolerantEnum {
    /// Values outside the range are clamped.
    case clamp
    /// The full 0–100 / 300–65535 range is mapped linearly onto the token range.
    case lerp
    case unknown

    public static var unknownCase: TokenLimitMode { .unknown }

    public var wireName: String {
        switch self {
        case .clamp: "Clamp"
        case .lerp: "Lerp"
        case .unknown: "Unknown"
        }
    }

    public var wireNumber: Int? {
        switch self {
        case .clamp: 0
        case .lerp: 1
        case .unknown: nil
        }
    }
}

/// Per-token intensity or duration range.
public struct TokenLimit: Codable, Hashable, Sendable {
    public var min: Int
    public var max: Int
    public var mode: TokenLimitMode

    public init(min: Int, max: Int, mode: TokenLimitMode = .clamp) {
        self.min = min
        self.max = max
        self.mode = mode
    }
}

/// Per-token shocker control settings (`ShockerControlSettings`).
public struct TokenControlSettings: Codable, Hashable, Sendable {
    public var paused: Bool
    /// 0...100.
    public var intensity: TokenLimit
    /// Milliseconds, 300...65535.
    public var duration: TokenLimit

    /// No restrictions (the server's permissive default).
    public static let permissive = TokenControlSettings(
        paused: false,
        intensity: TokenLimit(min: ControlLimits.intensity.lowerBound, max: ControlLimits.intensity.upperBound),
        duration: TokenLimit(min: ControlLimits.durationMs.lowerBound, max: ControlLimits.durationMs.upperBound))

    public init(paused: Bool, intensity: TokenLimit, duration: TokenLimit) {
        self.paused = paused
        self.intensity = intensity
        self.duration = duration
    }

    /// Clamps ranges into the hard limits and orders min ≤ max (the server rejects min > max).
    public func normalized() -> TokenControlSettings {
        func fix(_ limit: TokenLimit, _ range: ClosedRange<Int>) -> TokenLimit {
            let a = Swift.min(Swift.max(limit.min, range.lowerBound), range.upperBound)
            let b = Swift.min(Swift.max(limit.max, range.lowerBound), range.upperBound)
            return TokenLimit(min: Swift.min(a, b), max: Swift.max(a, b), mode: limit.mode == .unknown ? .clamp : limit.mode)
        }
        return TokenControlSettings(paused: paused, intensity: fix(intensity, ControlLimits.intensity),
                                    duration: fix(duration, ControlLimits.durationMs))
    }
}

/// An API token as listed (`TokenResponseV2`). The secret is never returned after creation.
public struct APIToken: Codable, Hashable, Sendable, Identifiable {
    public var id: APITokenID
    public var name: String
    public var createdOn: Date?
    public var validUntil: Date?
    public var lastUsed: Date?
    public var permissions: [TokenPermission]
    /// Wire names of permissions this client does not know (decoded as `.unknown` in `permissions`).
    /// Editors must send them back so saving never strips a newer permission.
    public var unknownPermissionNames: [String]
    public var shockerControl: TokenControlSettings

    private enum CodingKeys: String, CodingKey {
        case id, name, createdOn, createdAt, validUntil, lastUsed, permissions, shockerControl
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(APITokenID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdOn = (try? c.decodeIfPresent(Date.self, forKey: .createdOn)) ?? (try? c.decodeIfPresent(Date.self, forKey: .createdAt))
        validUntil = try? c.decodeIfPresent(Date.self, forKey: .validUntil)
        lastUsed = try? c.decodeIfPresent(Date.self, forKey: .lastUsed)
        permissions = try c.decodeIfPresent([TokenPermission].self, forKey: .permissions) ?? []
        let rawPermissions = (try? c.decodeIfPresent([String].self, forKey: .permissions)) ?? []
        unknownPermissionNames = rawPermissions.filter { TokenPermission(wireValue: $0) == .unknown }
        shockerControl = try c.decodeIfPresent(TokenControlSettings.self, forKey: .shockerControl) ?? .permissive
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(createdOn, forKey: .createdOn)
        try c.encodeIfPresent(validUntil, forKey: .validUntil)
        try c.encodeIfPresent(lastUsed, forKey: .lastUsed)
        try c.encode(permissions.filter { $0 != .unknown }.map(\.wireName) + unknownPermissionNames, forKey: .permissions)
        try c.encode(shockerControl, forKey: .shockerControl)
    }

    public var isExpired: Bool { validUntil.map { $0 < Date() } ?? false }
}

/// Result of creating a token (`TokenCreatedResponseV2`). `secret` is shown ONCE; never log or persist it
/// outside what the user explicitly copies.
public struct CreatedAPIToken: Sendable, Hashable, CustomStringConvertible {
    public var token: APIToken
    public var secret: String

    public var description: String { "CreatedAPIToken(\(token.name), secret: <redacted>)" }
}

/// Body for creating or editing an API token.
public struct APITokenDraft: Encodable, Hashable, Sendable {
    public var name: String
    public var permissions: [TokenPermission]
    public var shockerControl: TokenControlSettings
    /// Only used on create; `nil` = never expires.
    public var validUntil: Date?
    /// Raw permission names this client does not know, sent back unchanged (see `APIToken.unknownPermissionNames`).
    public var preservedPermissionNames: [String]

    public init(name: String, permissions: [TokenPermission], shockerControl: TokenControlSettings = .permissive,
                validUntil: Date? = nil, preservedPermissionNames: [String] = []) {
        self.name = name
        self.permissions = permissions
        self.shockerControl = shockerControl
        self.validUntil = validUntil
        self.preservedPermissionNames = preservedPermissionNames
    }

    /// Edit draft for an existing token, keeping permissions this client does not know.
    public init(editing token: APIToken) {
        self.init(name: token.name, permissions: token.permissions.filter { $0 != .unknown },
                  shockerControl: token.shockerControl, preservedPermissionNames: token.unknownPermissionNames)
    }

    private enum CodingKeys: String, CodingKey { case name, permissions, shockerControl, validUntil }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        var names: [String] = []
        for wire in permissions.filter({ $0 != .unknown }).map(\.wireName) + preservedPermissionNames
        where !names.contains(wire) {
            names.append(wire)
        }
        try c.encode(names, forKey: .permissions)
        try c.encode(shockerControl.normalized(), forKey: .shockerControl)
        try c.encode(validUntil, forKey: .validUntil)
    }
}

// MARK: - Account

/// Result of `POST /1/account/username/check`.
public enum UsernameAvailability: Hashable, Sendable {
    case available
    case taken
    /// Rejected by the server's validator; the server's reason, e.g. "Username is too short.".
    case invalid(String?)
    /// The server answered with a state this client does not know.
    case unknown
}

// MARK: - OAuth connections

/// A linked external account (`GET /1/account/connections`).
public struct OAuthConnection: Codable, Hashable, Sendable, Identifiable {
    /// e.g. `"discord"`.
    public var providerKey: String
    public var externalId: String
    public var displayName: String?
    public var linkedAt: Date?

    public var id: String { providerKey }
}
