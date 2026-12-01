import Foundation
import Tagged

/// `GET /1` — public information about the backend instance.
public struct BackendInfo: Decodable, Hashable, Sendable {
    public var version: String
    public var commit: String?
    public var currentTime: Date?
    public var frontendUrl: URL?
    public var shortLinkUrl: URL?
    /// Cloudflare Turnstile site key. `nil`/empty means Turnstile is disabled on this instance.
    public var turnstileSiteKey: String?
    /// OAuth providers enabled on this instance, e.g. `["discord", "twitter"]`.
    public var oAuthProviders: [String]
    public var isMailEnabled: Bool
    public var isUserAuthenticated: Bool

    public var isTurnstileEnabled: Bool { !(turnstileSiteKey ?? "").isEmpty }

    public init(
        version: String, commit: String? = nil, currentTime: Date? = nil, frontendUrl: URL? = nil,
        shortLinkUrl: URL? = nil, turnstileSiteKey: String? = nil, oAuthProviders: [String] = [],
        isMailEnabled: Bool = true, isUserAuthenticated: Bool = false
    ) {
        self.version = version
        self.commit = commit
        self.currentTime = currentTime
        self.frontendUrl = frontendUrl
        self.shortLinkUrl = shortLinkUrl
        self.turnstileSiteKey = turnstileSiteKey
        self.oAuthProviders = oAuthProviders
        self.isMailEnabled = isMailEnabled
        self.isUserAuthenticated = isUserAuthenticated
    }

    private enum CodingKeys: String, CodingKey {
        case version, commit, currentTime, frontendUrl, shortLinkUrl, turnstileSiteKey, oAuthProviders
        case isMailEnabled, isUserAuthenticated
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "unknown"
        commit = try c.decodeIfPresent(String.self, forKey: .commit)
        currentTime = try? c.decodeIfPresent(Date.self, forKey: .currentTime)
        frontendUrl = try? c.decodeIfPresent(URL.self, forKey: .frontendUrl)
        shortLinkUrl = try? c.decodeIfPresent(URL.self, forKey: .shortLinkUrl)
        turnstileSiteKey = try c.decodeIfPresent(String.self, forKey: .turnstileSiteKey)
        oAuthProviders = try c.decodeIfPresent([String].self, forKey: .oAuthProviders) ?? []
        isMailEnabled = try c.decodeIfPresent(Bool.self, forKey: .isMailEnabled) ?? true
        isUserAuthenticated = try c.decodeIfPresent(Bool.self, forKey: .isUserAuthenticated) ?? false
    }
}

/// The signed-in account (`GET /1/users/self`).
public struct User: Codable, Hashable, Sendable, Identifiable {
    public var id: UserID
    public var name: String
    public var email: String
    public var image: URL?
    public var roles: [Role]
    public var rank: String
    /// False for OAuth-only accounts.
    public var hasPassword: Bool

    public init(id: UserID, name: String, email: String, image: URL?, roles: [Role] = [], rank: String = "User", hasPassword: Bool = true) {
        self.id = id
        self.name = name
        self.email = email
        self.image = image
        self.roles = roles
        self.rank = rank
        self.hasPassword = hasPassword
    }

    private enum CodingKeys: String, CodingKey { case id, name, email, image, roles, rank, hasPassword }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UserID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        image = try? c.decodeIfPresent(URL.self, forKey: .image)
        roles = try c.decodeIfPresent([Role].self, forKey: .roles) ?? []
        rank = try c.decodeIfPresent(String.self, forKey: .rank) ?? "User"
        hasPassword = try c.decodeIfPresent(Bool.self, forKey: .hasPassword) ?? true
    }
}

/// Body of a successful `POST /2/account/login` (`LoginV2OkResponse`). The session token is
/// NOT here: it only comes as the `openShockSession` cookie.
public struct LoginResponse: Decodable, Hashable, Sendable {
    public var accountId: UserID
    public var accountName: String
    public var accountEmail: String
    public var isVerified: Bool
    public var profileImage: URL?
    public var accountRoles: [Role]

    private enum CodingKeys: String, CodingKey {
        case accountId, accountName, accountEmail, isVerified, profileImage, accountRoles
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accountId = try c.decode(UserID.self, forKey: .accountId)
        accountName = try c.decode(String.self, forKey: .accountName)
        accountEmail = try c.decodeIfPresent(String.self, forKey: .accountEmail) ?? ""
        isVerified = try c.decodeIfPresent(Bool.self, forKey: .isVerified) ?? true
        profileImage = try? c.decodeIfPresent(URL.self, forKey: .profileImage)
        accountRoles = try c.decodeIfPresent([Role].self, forKey: .accountRoles) ?? []
    }

    /// A `User` built from the login response (password login implies `hasPassword`).
    public var user: User {
        User(id: accountId, name: accountName, email: accountEmail, image: profileImage, roles: accountRoles, hasPassword: true)
    }
}
