import Foundation
import Tagged

// Sessions, API tokens, account changes and OAuth connections.
// Shapes follow OpenShock/API @ 5a36a5f (API/Controller/Sessions, Tokens, Account/Authenticated).
// Sessions, token management and account endpoints require a login SESSION (not an API token).

extension APIClient {
    // MARK: Sessions

    /// `GET /1/sessions` — my login sessions.
    public func sessions() async throws -> [LoginSession] {
        try await get("1/sessions")
    }

    /// `GET /1/sessions/self` — the session this app uses.
    public func currentSession() async throws -> LoginSession {
        try await get("1/sessions/self")
    }

    /// `DELETE /1/sessions/{id}` — revoke a session (`Session.NotFound` → `.server(404, …)`).
    /// Revoking the current session signs this app out on the next request.
    public func revokeSession(_ id: SessionID) async throws {
        _ = try await send(Request(method: "DELETE", path: "1/sessions/\(id.wireString)"))
    }

    // MARK: API tokens

    /// `GET /2/tokens`.
    public func apiTokens() async throws -> [APIToken] {
        try await get("2/tokens")
    }

    /// `GET /2/tokens/{id}`.
    public func apiToken(_ id: APITokenID) async throws -> APIToken {
        try await get("2/tokens/\(id.wireString)")
    }

    /// `GET /2/tokens/self` — only when signed in with an API token.
    public func currentAPIToken() async throws -> APIToken {
        try await get("2/tokens/self")
    }

    /// `POST /2/tokens` — returns the token with its secret (shown once).
    public func createAPIToken(_ draft: APITokenDraft) async throws -> CreatedAPIToken {
        let (data, _) = try await send(Request(method: "POST", path: "2/tokens", body: try encode(draft)))
        struct Created: Decodable {
            let token: String
        }
        let token = try decode(APIToken.self, from: data)
        let secret = try decode(Created.self, from: data).token
        return CreatedAPIToken(token: token, secret: secret)
    }

    /// `PATCH /2/tokens/{id}` — name, permissions and control settings (`validUntil` is ignored).
    public func editAPIToken(_ id: APITokenID, _ draft: APITokenDraft) async throws {
        var edit = draft
        edit.validUntil = nil
        _ = try await send(Request(method: "PATCH", path: "2/tokens/\(id.wireString)", body: try encode(edit)))
    }

    /// `PATCH /2/tokens/{id}/paused` — returns the new state.
    @discardableResult
    public func setAPITokenPaused(_ id: APITokenID, paused: Bool) async throws -> Bool {
        struct Body: Encodable { let paused: Bool }
        struct Response: Decodable { let paused: Bool }
        let (data, _) = try await send(Request(
            method: "PATCH", path: "2/tokens/\(id.wireString)/paused", body: try encode(Body(paused: paused))))
        return (try? decode(Response.self, from: data).paused) ?? paused
    }

    /// `DELETE /1/tokens/{id}` (v1 only on the server).
    public func deleteAPIToken(_ id: APITokenID) async throws {
        _ = try await send(Request(method: "DELETE", path: "1/tokens/\(id.wireString)"))
    }

    // MARK: Account

    /// `POST /1/account/username/check` — live availability check while typing (not rate limited).
    public func checkUsername(_ username: String) async throws -> UsernameAvailability {
        struct Body: Encodable { let username: String }
        struct Response: Decodable {
            let availability: JSONValue?
            let error: ProblemDetails.UsernameError?
        }
        let (data, _) = try await send(Request(method: "POST", path: "1/account/username/check",
                                               body: try encode(Body(username: username))))
        let response = try decode(Response.self, from: data)
        // REST enums are PascalCase strings; accept the numeric form too.
        let state: String? = switch response.availability {
        case .string(let value): value.lowercased()
        case .number(let value): ["available", "taken", "invalid"].indices.contains(Int(value))
            ? ["available", "taken", "invalid"][Int(value)] : nil
        default: nil
        }
        switch state {
        case "available": return .available
        case "taken": return .taken
        case "invalid": return .invalid(response.error?.message)
        default: return .unknown
        }
    }

    /// `POST /1/account/username`. Errors: `.usernameTaken`, `.usernameInvalid`, `.usernameRecentlyChanged`.
    public func changeUsername(_ username: String) async throws {
        struct Body: Encodable { let username: String }
        _ = try await send(Request(method: "POST", path: "1/account/username", body: try encode(Body(username: username))))
    }

    /// `POST /1/account/email-change` — sends a verification mail to `email`.
    /// Errors: `.wrongPassword`, `.emailInUse`, `.emailUnchanged`, `.tooManyEmailChanges`, `.accountOAuthOnly`.
    public func changeEmail(to email: String, currentPassword: String) async throws {
        struct Body: Encodable {
            let currentPassword: String
            let email: String
        }
        _ = try await send(Request(method: "POST", path: "1/account/email-change",
                                   body: try encode(Body(currentPassword: currentPassword, email: email))))
    }

    /// `POST /1/account/password`. Errors: `.wrongPassword`, `.passwordNotSet`, `.validation` (weak password).
    public func changePassword(current: String, new: String) async throws {
        struct Body: Encodable {
            let currentPassword: String
            let newPassword: String
        }
        _ = try await send(Request(method: "POST", path: "1/account/password",
                                   body: try encode(Body(currentPassword: current, newPassword: new))))
    }

    // MARK: OAuth connections

    /// `GET /1/account/connections`.
    public func oauthConnections() async throws -> [OAuthConnection] {
        try await get("1/account/connections")
    }

    /// `DELETE /1/account/connections/{provider}` (204; 404 when not linked).
    public func unlinkOAuth(provider: String) async throws {
        let escaped = provider.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? provider
        _ = try await send(Request(method: "DELETE", path: "1/account/connections/\(escaped)"))
    }
}
