import Foundation

/// The backend's error body (`application/problem+json`, C# `OpenShockProblem`).
///
/// All fields are optional: the class lives in an external NuGet package, so the client must not
/// depend on any single field being present.
public struct ProblemDetails: Codable, Hashable, Sendable {
    /// Machine-readable code, e.g. `"Login.InvalidCredentials"`, `"Authentication.SessionInvalid"`.
    public var type: String?
    public var title: String?
    public var status: Int?
    public var detail: String?
    public var instance: String?
    public var requestId: String?
    public var traceId: String?
    /// Deprecated mirror of `title`.
    public var message: String?
    /// Validation errors (`"Validation.Error"`), keyed by field name.
    public var errors: [String: [String]]?
    /// Set on `Shocker.Control.*` problems.
    public var shockerId: UUID?
    /// Set on `Account.Username.Invalid` (`UsernameError` extension).
    public var usernameError: UsernameError?

    /// Why a username was rejected (`OpenShock.Common.Validation.UsernameError`).
    public struct UsernameError: Codable, Hashable, Sendable {
        /// e.g. "Username is too short."
        public var message: String?
        /// e.g. "TooShort", "Taken" (string enum on the wire).
        public var type: String?

        public init(message: String? = nil, type: String? = nil) {
            self.message = message
            self.type = type
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            message = try? c.decodeIfPresent(String.self, forKey: .message)
            type = (try? c.decodeIfPresent(String.self, forKey: .type))
                ?? (try? c.decodeIfPresent(Int.self, forKey: .type)).flatMap { $0.map(String.init) }
        }

        private enum CodingKeys: String, CodingKey { case message, type }
    }

    public init(
        type: String? = nil, title: String? = nil, status: Int? = nil, detail: String? = nil,
        instance: String? = nil, requestId: String? = nil, traceId: String? = nil, message: String? = nil,
        errors: [String: [String]]? = nil, shockerId: UUID? = nil, usernameError: UsernameError? = nil
    ) {
        self.type = type
        self.title = title
        self.status = status
        self.detail = detail
        self.instance = instance
        self.requestId = requestId
        self.traceId = traceId
        self.message = message
        self.errors = errors
        self.shockerId = shockerId
        self.usernameError = usernameError
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        status = try? c.decodeIfPresent(Int.self, forKey: .status)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        instance = try? c.decodeIfPresent(String.self, forKey: .instance)
        requestId = try? c.decodeIfPresent(String.self, forKey: .requestId)
        traceId = try? c.decodeIfPresent(String.self, forKey: .traceId)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        errors = try? c.decodeIfPresent([String: [String]].self, forKey: .errors)
        shockerId = try? c.decodeIfPresent(UUID.self, forKey: .shockerId)
        usernameError = try? c.decodeIfPresent(UsernameError.self, forKey: .usernameError)
    }

    /// Best human-readable text the server gave us.
    public var serverMessage: String? {
        [detail, title, message].compactMap { $0 }.first { !$0.isEmpty }
    }
}
