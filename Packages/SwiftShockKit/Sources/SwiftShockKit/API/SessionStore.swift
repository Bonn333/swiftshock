import Foundation

/// What authenticates requests: a login session (preferred) or a user-supplied API token.
///
/// The secret is never printed: `description` is redacted so it cannot leak into logs.
public enum Credential: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    /// Value of the `openShockSession` cookie, sent as the `OpenShockSession` header.
    case session(String)
    /// API token, sent as the `OpenShockToken` header. Some features need a session.
    case apiToken(String)

    public static let sessionHeader = "OpenShockSession"
    public static let apiTokenHeader = "OpenShockToken"

    var headerName: String {
        switch self {
        case .session: Self.sessionHeader
        case .apiToken: Self.apiTokenHeader
        }
    }

    var secret: String {
        switch self {
        case .session(let value), .apiToken(let value): value
        }
    }

    /// True for a login session (full feature set).
    public var isSession: Bool {
        if case .session = self { return true }
        return false
    }

    /// HTTP headers that authenticate a request (REST, SignalR upgrade, LCG upgrade).
    public var headers: [String: String] { [headerName: secret] }

    public var description: String {
        switch self {
        case .session: "Credential.session(<redacted>)"
        case .apiToken: "Credential.apiToken(<redacted>)"
        }
    }

    public var debugDescription: String { description }
}

/// Persists the credential. The app provides a Keychain implementation (Valet);
/// `InMemorySessionStore` is for tests and previews.
public protocol SessionStore: Sendable {
    func load() async -> Credential?
    func save(_ credential: Credential) async throws
    func clear() async throws
}

/// Non-persistent `SessionStore`.
public actor InMemorySessionStore: SessionStore {
    private var credential: Credential?

    public init(_ credential: Credential? = nil) {
        self.credential = credential
    }

    public func load() -> Credential? { credential }
    public func save(_ credential: Credential) { self.credential = credential }
    public func clear() { credential = nil }
}
