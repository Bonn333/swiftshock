import Foundation
import Tagged

// Instance info, sign-in, shocker lists, control, pause, logs and the Live gateway lookup.
// Shapes follow OpenShock/API @ 5a36a5f.

extension APIClient {
    // MARK: Meta & account

    /// `GET /1` — instance info (Turnstile site key, OAuth providers). No auth needed;
    /// the stored credential is sent if present so `isUserAuthenticated` is meaningful.
    public func backendInfo() async throws -> BackendInfo {
        try await get("1", auth: .optional)
    }

    /// `GET /1/users/self`.
    public func currentUser() async throws -> User {
        try await get("1/users/self")
    }

    /// `POST /2/account/login`. On success the `openShockSession` cookie is extracted, saved in the
    /// `SessionStore` as `.session`, and never logged.
    ///
    /// - Parameter turnstileResponse: token from the Turnstile widget. Pass an empty string when the
    ///   instance has Turnstile disabled; it is sent as `"disabled"` because the server still requires the field.
    @discardableResult
    public func login(usernameOrEmail: String, password: String, turnstileResponse: String) async throws -> LoginResponse {
        struct Body: Encodable {
            let usernameOrEmail: String
            let password: String
            let turnstileResponse: String
        }
        let token = turnstileResponse.isEmpty ? "disabled" : turnstileResponse
        let body = try encode(Body(usernameOrEmail: usernameOrEmail, password: password, turnstileResponse: token))
        let (data, response) = try await send(Request(method: "POST", path: "2/account/login", body: body, auth: .none))
        guard let session = Self.sessionToken(from: response) else { throw OpenShockError.missingSessionCookie }
        let login = try decode(LoginResponse.self, from: data)
        try await sessionStore.save(.session(session))
        return login
    }

    /// Stores a session token obtained elsewhere (e.g. the web login sheet's cookie).
    public func adoptSession(_ token: String) async throws {
        try await sessionStore.save(.session(token))
    }

    /// Stores an API token entered by the user (limited mode).
    public func adoptAPIToken(_ token: String) async throws {
        try await sessionStore.save(.apiToken(token))
    }

    /// `POST /1/account/logout` (best effort) and clears the stored credential in all cases.
    public func logout() async {
        if let credential = await sessionStore.load(), credential.isSession {
            _ = try? await send(Request(method: "POST", path: "1/account/logout", auth: .required))
        }
        try? await sessionStore.clear()
    }

    // MARK: Shockers

    /// `GET /1/shockers/own` — my hubs with their shockers.
    public func ownHubs() async throws -> [Hub] {
        try await get("1/shockers/own")
    }

    /// `GET /1/shockers/shared` — shockers other users share with me, grouped by owner and hub.
    public func sharedOwners() async throws -> [SharedOwner] {
        try await get("1/shockers/shared")
    }

    /// `POST /2/shockers/control`. Values are clamped to the hard limits. The first invalid shocker
    /// (paused, not found, no permission) makes the server reject the WHOLE batch; for "stop all"
    /// send one request per shocker (see `stopAll`).
    public func control(_ commands: [ControlCommand], customName: String? = nil) async throws {
        guard !commands.isEmpty else { return }
        let body = try encode(ControlRequest(shocks: commands, customName: customName))
        _ = try await send(Request(method: "POST", path: "2/shockers/control", body: body))
    }

    /// Sends `Stop` to each shocker separately so one paused shocker cannot block the others.
    /// Returns the shockers that failed.
    @discardableResult
    public func stopAll(_ shockers: [ShockerID], customName: String? = nil) async -> [ShockerID: OpenShockError] {
        await withTaskGroup(of: (ShockerID, OpenShockError?).self) { group in
            for shocker in shockers {
                group.addTask {
                    do {
                        try await self.control([.stop(shocker)], customName: customName)
                        return (shocker, nil)
                    } catch let error as OpenShockError {
                        return (shocker, error)
                    } catch {
                        return (shocker, .network(error.localizedDescription))
                    }
                }
            }
            var failures: [ShockerID: OpenShockError] = [:]
            for await (shocker, error) in group {
                if let error { failures[shocker] = error }
            }
            return failures
        }
    }

    /// `POST /1/shockers/{id}/pause` (owner only). Returns the new paused state.
    @discardableResult
    public func setPaused(_ paused: Bool, shocker: ShockerID) async throws -> Bool {
        struct Body: Encodable { let pause: Bool }
        let (data, _) = try await send(Request(
            method: "POST", path: "1/shockers/\(shocker.wireString)/pause", body: try encode(Body(pause: paused))))
        return (try? decode(EnvelopeOrBare<Bool>.self, from: data).value) ?? paused
    }

    /// `GET /1/shockers/logs` — paged control logs across my shockers.
    public func logs(_ query: LogQuery = LogQuery()) async throws -> PagedResult<LogEntry> {
        try await get("1/shockers/logs", query: query.queryItems)
    }

    // MARK: Hubs

    /// `GET /2/devices/{id}/lcg` — gateway for Live Mode. Throws `.hubOffline` if the hub is offline.
    public func liveGateway(for hub: HubID) async throws -> LiveGatewayInfo {
        try await get("2/devices/\(hub.wireString)/lcg")
    }

    // MARK: Cookie

    static let sessionCookieName = "openShockSession"

    /// Extracts `openShockSession` from `Set-Cookie` (one or several headers, possibly folded with ", ").
    static func sessionToken(from response: HTTPURLResponse) -> String? {
        var headerValues: [String] = []
        for (key, value) in response.allHeaderFields {
            guard let key = key as? String, key.caseInsensitiveCompare("Set-Cookie") == .orderedSame else { continue }
            if let value = value as? String { headerValues.append(value) }
        }
        let marker = sessionCookieName + "="
        for header in headerValues {
            var searchRange = header.startIndex..<header.endIndex
            while let range = header.range(of: marker, options: [.caseInsensitive], range: searchRange) {
                // Must start a cookie: beginning of string or after ", " / ",".
                let isStart = range.lowerBound == header.startIndex
                    || header[header.index(before: range.lowerBound)] == ","
                    || header[header.index(before: range.lowerBound)] == " "
                let valueStart = range.upperBound
                let valueEnd = header[valueStart...].firstIndex(where: { $0 == ";" || $0 == "," }) ?? header.endIndex
                let value = header[valueStart..<valueEnd].trimmingCharacters(in: .whitespaces)
                if isStart, !value.isEmpty { return value }
                searchRange = range.upperBound..<header.endIndex
            }
        }
        return nil
    }
}
