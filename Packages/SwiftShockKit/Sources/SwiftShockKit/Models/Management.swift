import Foundation
import Tagged

public typealias ShareInviteID = Tagged<ShareInvite, UUID>
public typealias PublicShareID = Tagged<PublicShare, UUID>

// MARK: - Hubs (devices)

/// A hub without shockers (`GET /1/devices`).
public struct HubInfo: Codable, Hashable, Sendable, Identifiable {
    public var id: HubID
    public var name: String
    public var createdOn: Date?

    public init(id: HubID, name: String, createdOn: Date? = nil) {
        self.id = id
        self.name = name
        self.createdOn = createdOn
    }
}

/// `GET /1/devices/{id}`. `token` is the hub's secret (only with the `devices.auth` permission or a session).
/// Never log or display it without the user asking.
public struct HubDetails: Codable, Hashable, Sendable, Identifiable {
    public var id: HubID
    public var name: String
    public var createdOn: Date?
    public var token: String?
}

// MARK: - Shockers

/// `GET /1/shockers/{id}`: a shocker plus the hub it belongs to.
public struct ShockerDetails: Hashable, Sendable, Decodable {
    public var shocker: Shocker
    public var hub: HubID

    private enum CodingKeys: String, CodingKey { case device }

    public init(from decoder: any Decoder) throws {
        shocker = try Shocker(from: decoder)
        hub = try decoder.container(keyedBy: CodingKeys.self).decode(HubID.self, forKey: .device)
    }
}

/// Body for creating or editing a shocker (`NewShocker`).
public struct ShockerDraft: Encodable, Hashable, Sendable {
    public var name: String
    /// 0...65535.
    public var rfId: Int
    public var hub: HubID
    public var model: ShockerModel

    public init(name: String, rfId: Int, hub: HubID, model: ShockerModel) {
        self.name = name
        self.rfId = rfId
        self.hub = hub
        self.model = model
    }

    private enum CodingKeys: String, CodingKey { case name, rfId, device, model }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(min(max(rfId, 0), 65535), forKey: .rfId)
        try c.encode(hub.wireString, forKey: .device)
        try c.encode(model, forKey: .model)
    }
}

// MARK: - Users

/// `BasicUserInfo`: id, name, avatar.
public struct UserSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: UserID
    public var name: String
    public var image: URL?

    public init(id: UserID, name: String, image: URL? = nil) {
        self.id = id
        self.name = name
        self.image = image
    }

    private enum CodingKeys: String, CodingKey { case id, name, image }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UserID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        image = try? c.decodeIfPresent(URL.self, forKey: .image)
    }
}

// MARK: - User shares (v2)

/// `GET /2/shares/user`.
public struct UserSharesOverview: Codable, Hashable, Sendable {
    /// Users I share my shockers with.
    public var outgoing: [UserShareGroup]
    /// Users who share their shockers with me.
    public var incoming: [UserShareGroup]

    public init(outgoing: [UserShareGroup], incoming: [UserShareGroup]) {
        self.outgoing = outgoing
        self.incoming = incoming
    }
}

/// One other user and the shares between us (`V2UserSharesListItem`).
public struct UserShareGroup: Codable, Hashable, Sendable, Identifiable {
    public var id: UserID
    public var name: String
    public var image: URL?
    public var shares: [UserShare]

    private enum CodingKeys: String, CodingKey { case id, name, image, shares }

    public init(id: UserID, name: String, image: URL? = nil, shares: [UserShare]) {
        self.id = id
        self.name = name
        self.image = image
        self.shares = shares
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UserID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        image = try? c.decodeIfPresent(URL.self, forKey: .image)
        shares = try c.decodeIfPresent([UserShare].self, forKey: .shares) ?? []
    }
}

/// One shared shocker (`UserShareInfo`).
public struct UserShare: Codable, Hashable, Sendable, Identifiable {
    public var id: ShockerID
    public var name: String
    public var createdOn: Date?
    public var permissions: ShockerPermissions
    public var limits: ShockerLimits
    public var paused: PauseReason

    private enum CodingKeys: String, CodingKey { case id, name, createdOn, permissions, limits, paused }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ShockerID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdOn = try? c.decodeIfPresent(Date.self, forKey: .createdOn)
        permissions = try c.decode(ShockerPermissions.self, forKey: .permissions)
        limits = try c.decodeIfPresent(ShockerLimits.self, forKey: .limits) ?? .none
        paused = try c.decodeIfPresent(PauseReason.self, forKey: .paused) ?? []
    }
}

/// A share invite (`ShareInviteBaseDetails`).
public struct ShareInvite: Codable, Hashable, Sendable, Identifiable {
    public struct Shocker: Codable, Hashable, Sendable, Identifiable {
        public var id: ShockerID
        public var name: String
        public var permissions: ShockerPermissions
        public var limits: ShockerLimits
    }

    public var id: ShareInviteID
    public var createdAt: Date?
    public var owner: UserSummary
    /// `nil` for an open invite (anyone with the link can accept).
    public var sharedWith: UserSummary?
    public var shockers: [Shocker]

    private enum CodingKeys: String, CodingKey { case id, createdAt, owner, sharedWith, shockers }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ShareInviteID.self, forKey: .id)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        owner = try c.decode(UserSummary.self, forKey: .owner)
        sharedWith = try c.decodeIfPresent(UserSummary.self, forKey: .sharedWith)
        shockers = try c.decodeIfPresent([Shocker].self, forKey: .shockers) ?? []
    }
}

// MARK: - Public shares

/// One of my public share links (`GET /1/shares/links`).
public struct PublicShareSummary: Codable, Hashable, Sendable, Identifiable {
    public var id: PublicShareID
    public var name: String
    public var createdOn: Date?
    public var expiresOn: Date?
}

/// A public share as anyone with the link sees it (`GET /1/public/shares/links/{id}`).
public struct PublicShare: Codable, Hashable, Sendable, Identifiable {
    public var id: PublicShareID
    public var name: String
    public var createdOn: Date?
    public var expiresOn: Date?
    public var author: UserSummary
    public var devices: [PublicShareDevice]

    private enum CodingKeys: String, CodingKey { case id, name, createdOn, expiresOn, author, devices }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(PublicShareID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdOn = try? c.decodeIfPresent(Date.self, forKey: .createdOn)
        expiresOn = try? c.decodeIfPresent(Date.self, forKey: .expiresOn)
        author = try c.decode(UserSummary.self, forKey: .author)
        devices = try c.decodeIfPresent([PublicShareDevice].self, forKey: .devices) ?? []
    }
}

/// A hub inside a public share.
public struct PublicShareDevice: Codable, Hashable, Sendable, Identifiable {
    public var id: HubID
    public var name: String
    public var shockers: [PublicShareShocker]
}

/// A shocker inside a public share.
public struct PublicShareShocker: Codable, Hashable, Sendable, Identifiable {
    public var id: ShockerID
    public var name: String
    public var permissions: ShockerPermissions
    public var limits: ShockerLimits
    public var paused: PauseReason

    public var isPaused: Bool { !paused.isEmpty }

    private enum CodingKeys: String, CodingKey { case id, name, permissions, limits, paused }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ShockerID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        permissions = try c.decode(ShockerPermissions.self, forKey: .permissions)
        limits = try c.decodeIfPresent(ShockerLimits.self, forKey: .limits) ?? .none
        paused = try c.decodeIfPresent(PauseReason.self, forKey: .paused) ?? []
    }
}
