import Foundation
import Tagged

// Hubs, shocker CRUD, per-shocker logs, user shares, invites and public shares.
// Shapes follow OpenShock/API @ 5a36a5f (API/Controller/Devices, Shockers, Shares, Public).

extension APIClient {
    // MARK: Hubs

    /// `GET /1/devices` — my hubs (without shockers).
    public func hubs() async throws -> [HubInfo] {
        try await get("1/devices")
    }

    /// `GET /1/devices/{id}` — includes the hub token when allowed. Never log it.
    public func hub(_ id: HubID) async throws -> HubDetails {
        try await get("1/devices/\(id.wireString)")
    }

    /// `POST /2/devices` — creates a hub and returns its id (server limit: `Device.TooManyHubs`).
    @discardableResult
    public func createHub(name: String) async throws -> HubID {
        struct Body: Encodable { let name: String }
        let (data, _) = try await send(Request(method: "POST", path: "2/devices", body: try encode(Body(name: name))))
        return HubID(rawValue: try parseGUID(data))
    }

    /// `PATCH /1/devices/{id}` — rename.
    public func renameHub(_ id: HubID, name: String) async throws {
        struct Body: Encodable { let name: String }
        _ = try await send(Request(method: "PATCH", path: "1/devices/\(id.wireString)", body: try encode(Body(name: name))))
    }

    /// `DELETE /1/devices/{id}`.
    public func deleteHub(_ id: HubID) async throws {
        _ = try await send(Request(method: "DELETE", path: "1/devices/\(id.wireString)"))
    }

    /// `GET /1/devices/{id}/pair` — a 6-digit pair code, valid for 15 minutes.
    public func pairCode(for id: HubID) async throws -> String {
        let (data, _) = try await send(Request(method: "GET", path: "1/devices/\(id.wireString)/pair"))
        return try parseString(data)
    }

    /// `PUT /1/devices/{id}` — regenerates the hub token (the hub must be re-paired). Returns the new token.
    public func regenerateHubToken(_ id: HubID) async throws -> String {
        let (data, _) = try await send(Request(method: "PUT", path: "1/devices/\(id.wireString)"))
        return try parseString(data)
    }

    // MARK: Shockers

    /// `GET /1/shockers/{id}` (own shockers only).
    public func shocker(_ id: ShockerID) async throws -> ShockerDetails {
        try await get("1/shockers/\(id.wireString)")
    }

    /// `POST /1/shockers` — returns the new shocker's id (server limit: `Device.TooManyShockers`).
    @discardableResult
    public func createShocker(_ draft: ShockerDraft) async throws -> ShockerID {
        let (data, _) = try await send(Request(method: "POST", path: "1/shockers", body: try encode(draft)))
        return ShockerID(rawValue: try parseGUID(data))
    }

    /// `PATCH /1/shockers/{id}` — name, RF id, model and hub.
    public func editShocker(_ id: ShockerID, _ draft: ShockerDraft) async throws {
        _ = try await send(Request(method: "PATCH", path: "1/shockers/\(id.wireString)", body: try encode(draft)))
    }

    /// `DELETE /1/shockers/{id}`.
    public func deleteShocker(_ id: ShockerID) async throws {
        _ = try await send(Request(method: "DELETE", path: "1/shockers/\(id.wireString)"))
    }

    /// `GET /1/shockers/{id}/logs?offset&limit` — newest first, limit 1...500 (owner only).
    public func shockerLogs(_ id: ShockerID, offset: Int = 0, limit: Int = 100) async throws -> [LogEntry] {
        try await get("1/shockers/\(id.wireString)/logs", query: [
            URLQueryItem(name: "offset", value: String(max(0, offset))),
            URLQueryItem(name: "limit", value: String(min(max(1, limit), 500))),
        ])
    }

    // MARK: User shares (v2)

    /// `GET /2/shares/user` — outgoing and incoming shares grouped by user.
    public func userShares() async throws -> UserSharesOverview {
        try await get("2/shares/user")
    }

    /// `GET /2/shares/user/invites/incoming`.
    public func incomingInvites() async throws -> [ShareInvite] {
        try await get("2/shares/user/invites/incoming")
    }

    /// `GET /2/shares/user/invites/outgoing`.
    public func outgoingInvites() async throws -> [ShareInvite] {
        try await get("2/shares/user/invites/outgoing")
    }

    /// `POST /2/shares/user/invites/incoming/{id}` — accept; returns the resulting share group.
    @discardableResult
    public func acceptInvite(_ id: ShareInviteID) async throws -> UserShareGroup? {
        let (data, _) = try await send(Request(method: "POST", path: "2/shares/user/invites/incoming/\(id.wireString)"))
        return try? decode(EnvelopeOrBare<UserShareGroup>.self, from: data).value
    }

    /// `DELETE /2/shares/user/invites/incoming/{id}` — deny.
    public func denyInvite(_ id: ShareInviteID) async throws {
        _ = try await send(Request(method: "DELETE", path: "2/shares/user/invites/incoming/\(id.wireString)"))
    }

    /// `DELETE /2/shares/user/invites/outgoing/{id}` — withdraw my invite.
    public func cancelInvite(_ id: ShareInviteID) async throws {
        _ = try await send(Request(method: "DELETE", path: "2/shares/user/invites/outgoing/\(id.wireString)"))
    }

    // MARK: Public shares

    /// `GET /1/shares/links` — my unexpired public share links.
    public func publicShares() async throws -> [PublicShareSummary] {
        try await get("1/shares/links")
    }

    /// `POST /1/shares/links` — returns the new link id. `expiresOn` must be in the future.
    @discardableResult
    public func createPublicShare(name: String, expiresOn: Date? = nil) async throws -> PublicShareID {
        struct Body: Encodable {
            let name: String
            let expiresOn: Date?
            func encode(to encoder: any Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(name, forKey: .name)
                try c.encode(expiresOn, forKey: .expiresOn)
            }
            enum CodingKeys: String, CodingKey { case name, expiresOn }
        }
        let (data, _) = try await send(Request(method: "POST", path: "1/shares/links",
                                               body: try encode(Body(name: name, expiresOn: expiresOn))))
        return PublicShareID(rawValue: try parseGUID(data))
    }

    /// `DELETE /1/shares/links/{id}`.
    public func deletePublicShare(_ id: PublicShareID) async throws {
        _ = try await send(Request(method: "DELETE", path: "1/shares/links/\(id.wireString)"))
    }

    /// `GET /1/public/shares/links/{id}` — works signed out (guest view).
    public func publicShare(_ id: PublicShareID) async throws -> PublicShare {
        try await get("1/public/shares/links/\(id.wireString)", auth: .optional)
    }

    // MARK: Helpers

    /// A GUID returned as `{"data":"…"}`, as a JSON string, or as plain text.
    func parseGUID(_ data: Data) throws -> UUID {
        guard let uuid = UUID(uuidString: try parseString(data)) else {
            throw OpenShockError.decoding("UUID")
        }
        return uuid
    }

    /// A string returned as `{"data":"…"}`, as a JSON string, or as plain text.
    func parseString(_ data: Data) throws -> String {
        if let value = try? JSONDecoder().decode(EnvelopeOrBare<String>.self, from: data).value {
            return value
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("{"), !text.hasPrefix("[") else { throw OpenShockError.decoding("String") }
        return text
    }
}
