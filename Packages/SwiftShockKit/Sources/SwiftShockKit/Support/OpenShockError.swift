import Foundation

/// Every error SwiftShockKit surfaces. Messages are English and safe to show in the UI.
public enum OpenShockError: Error, Sendable, Equatable {
    /// The session/token is no longer valid (any 401 with an `Authentication.*` problem type).
    /// `APIClient` has already cleared the stored credential; the app should return to the login screen.
    case sessionLost(ProblemDetails?)
    /// No session or API token is stored.
    case notSignedIn
    case invalidCredentials
    case turnstileInvalid
    case accountNotActivated
    case accountDeactivated
    /// The account has no password; it signs in through an OAuth provider only.
    case accountOAuthOnly
    /// Login returned 200 but no `openShockSession` cookie.
    case missingSessionCookie
    /// HTTP 429. `retryAfter` comes from the `Retry-After` header (seconds).
    case rateLimited(retryAfter: TimeInterval?)
    case shockerNotFound(UUID?)
    case shockerPaused(UUID?)
    case noPermission(UUID?)
    /// The API token used is paused and may not control shockers.
    case tokenPaused
    case hubNotFound
    case hubOffline
    /// Request validation failed (`Validation.Error`), keyed by field.
    case validation([String: [String]])
    /// Any other non-2xx response.
    case server(status: Int, problem: ProblemDetails?)
    case decoding(String)
    case network(String)
    case invalidResponse
    case cancelled
    /// The realtime (SignalR) connection is not up.
    case realtimeNotConnected
    /// The action needs a login session; an API token is not enough (e.g. emergency stop).
    case sessionRequired
    /// Account changes: the current password was wrong.
    case wrongPassword
    case usernameTaken
    /// Username rejected; the server's explanation if any.
    case usernameInvalid(String?)
    case usernameRecentlyChanged
    case emailInUse
    case emailUnchanged
    case tooManyEmailChanges
    /// OAuth-only account: there is no password to change.
    case passwordNotSet

    /// True when the app must drop the stored session.
    public var isSessionLost: Bool {
        if case .sessionLost = self { return true }
        return false
    }

    /// Maps an HTTP error response to an `OpenShockError`.
    public static func from(status: Int, problem: ProblemDetails?, retryAfter: TimeInterval? = nil) -> OpenShockError {
        let type = problem?.type ?? ""
        if type == "Account.Email.TooManyRequests" { return .tooManyEmailChanges }
        if status == 429 { return .rateLimited(retryAfter: retryAfter) }
        if status == 401, type.hasPrefix("Authentication.") { return .sessionLost(problem) }
        switch type {
        case "Login.InvalidCredentials": return .invalidCredentials
        case "Turnstile.Invalid": return .turnstileInvalid
        case "Account.AccountNotActivated": return .accountNotActivated
        case "Account.Deactivated": return .accountDeactivated
        case "Account.OAuthOnly": return .accountOAuthOnly
        case "Shocker.Control.NotFound", "Shocker.NotFound": return .shockerNotFound(problem?.shockerId)
        case "Shocker.Control.Paused": return .shockerPaused(problem?.shockerId)
        case "Shocker.Control.NoPermission": return .noPermission(problem?.shockerId)
        case "ApiToken.Paused": return .tokenPaused
        case "Device.NotFound": return .hubNotFound
        case "Device.NotOnline": return .hubOffline
        case "Validation.Error": return .validation(problem?.errors ?? [:])
        case "Account.Password.OldPasswordInvalid": return .wrongPassword
        case "Account.Username.Taken": return .usernameTaken
        case "Account.Username.Invalid": return .usernameInvalid(problem?.usernameError?.message ?? problem?.detail)
        case "Account.Username.RecentlyChanged": return .usernameRecentlyChanged
        case "Account.Email.AlreadyInUse": return .emailInUse
        case "Account.Email.Unchanged": return .emailUnchanged
        case "Account.Password.NotSet": return .passwordNotSet
        default: return .server(status: status, problem: problem)
        }
    }
}

extension OpenShockError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .sessionLost: "Your session has expired. Please sign in again."
        case .notSignedIn: "You are not signed in."
        case .invalidCredentials: "Incorrect username or password."
        case .turnstileInvalid: "The security check failed. Please try again."
        case .accountNotActivated: "Your account is not activated yet. Check your email for the activation link."
        case .accountDeactivated: "This account has been deactivated."
        case .accountOAuthOnly: "This account has no password. Sign in with the provider you used to create it."
        case .missingSessionCookie: "The server did not return a session. Please try again."
        case .rateLimited(let retryAfter):
            if let retryAfter, retryAfter > 0 {
                "Too many requests. Try again in \(Int(retryAfter.rounded(.up))) seconds."
            } else {
                "Too many requests. Please wait a moment and try again."
            }
        case .shockerNotFound: "Shocker not found."
        case .shockerPaused: "This shocker is paused."
        case .noPermission: "You don't have permission to do that with this shocker."
        case .tokenPaused: "This API token is paused and cannot control shockers."
        case .hubNotFound: "Hub not found."
        case .hubOffline: "The hub is offline."
        case .validation(let errors):
            errors.values.flatMap { $0 }.first.map { "Invalid request: \($0)" } ?? "Invalid request."
        case .server(let status, let problem):
            problem?.serverMessage.map { "Server error (\(status)): \($0)" } ?? "Server error (\(status))."
        case .decoding: "The server sent an unexpected response."
        case .network(let message): "Network error: \(message)"
        case .invalidResponse: "The server sent an invalid response."
        case .cancelled: "The request was cancelled."
        case .realtimeNotConnected: "Not connected to the server. Reconnecting…"
        case .sessionRequired: "This action requires signing in with your account. An API token is not enough."
        // Account changes use the server's problem titles verbatim (Common/Errors/AccountError.cs),
        // which is what the website shows.
        case .wrongPassword: "The old password is invalid"
        case .usernameTaken: "This username is already in use"
        case .usernameInvalid(let reason):
            reason.map { "This username is invalid: \($0)" } ?? "This username is invalid"
        case .usernameRecentlyChanged:
            "You have recently changed your username. You can only change your username every 7 days"
        case .emailInUse: "This email address is already in use"
        case .emailUnchanged: "The new email address is the same as the current one"
        case .tooManyEmailChanges: "You have too many pending email change requests"
        // The server title points at an API route; this is the website's wording for the same state.
        case .passwordNotSet: "This account signs in via OAuth and has no password."
        }
    }
}
