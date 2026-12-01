import Clocks
import Foundation
import Logging
import Tagged
import Testing
@testable import SwiftShockKit

@Suite("Account & security endpoints")
struct AccountEndpointTests {
    let tokenID = APITokenID(wireString: "01928c3a-eeee-7bbb-8ccc-000000000001")!
    static let tokenJSON = #"{"id":"01928c3a-eeee-7bbb-8ccc-000000000001","name":"Home Assistant","createdOn":"2026-09-01T10:00:00Z","validUntil":null,"lastUsed":"2026-10-13T19:00:00.25Z","permissions":["shockers.use","devices.edit","future.permission"],"shockerControl":{"paused":false,"intensity":{"min":0,"max":60,"mode":"Lerp"},"duration":{"min":300,"max":5000,"mode":"Clamp"}}}"#

    @Test func sessions() async throws {
        let api = StubbedAPI { request in
            .json(request.url.path.hasSuffix("/self")
                ? #"{"id":"01928c3a-ffff-7bbb-8ccc-000000000001","ip":"203.0.113.7","userAgent":"OpenShock-iOS/1.0","created":"2026-10-01T00:00:00+00:00","expires":"2026-10-31T00:00:00+00:00","lastUsed":null,"asnOrg":null,"isVpn":false,"countryCode":"PL","city":"Warsaw"}"#
                : #"[{"id":"01928c3a-ffff-7bbb-8ccc-000000000002","ip":"2001:db8::1","userAgent":"Mozilla/5.0","created":"2026-10-02T00:00:00+00:00","expires":"2026-11-01T00:00:00+00:00","lastUsed":"2026-10-13T12:00:00.123+00:00"}]"#)
        }
        let list = try await api.client.sessions()
        #expect(list.first?.ip == "2001:db8::1")
        #expect(list.first?.lastUsed != nil)
        #expect(list.first?.isFromThisApp == false)
        #expect(api.lastRequest?.url.path == "/1/sessions")

        let current = try await api.client.currentSession()
        #expect(current.isFromThisApp)
        #expect(current.city == "Warsaw")

        try await api.client.revokeSession(current.id)
        #expect(api.lastRequest?.method == "DELETE")
        #expect(api.lastRequest?.url.path == "/1/sessions/01928c3a-ffff-7bbb-8ccc-000000000001")
    }

    @Test func tokenListAndSelf() async throws {
        let api = StubbedAPI { request in
            .json(request.url.path == "/2/tokens" ? "[\(Self.tokenJSON)]" : Self.tokenJSON)
        }
        let tokens = try await api.client.apiTokens()
        let token = try #require(tokens.first)
        #expect(api.lastRequest?.url.path == "/2/tokens")
        #expect(token.permissions == [.shockersUse, .devicesEdit, .unknown])
        #expect(token.shockerControl.intensity == TokenLimit(min: 0, max: 60, mode: .lerp))
        #expect(token.shockerControl.duration.max == 5000)
        #expect(!token.isExpired)

        _ = try await api.client.currentAPIToken()
        #expect(api.lastRequest?.url.path == "/2/tokens/self")
        _ = try await api.client.apiToken(tokenID)
        #expect(api.lastRequest?.url.path == "/2/tokens/01928c3a-eeee-7bbb-8ccc-000000000001")
    }

    @Test func createTokenReturnsSecretOnceAndLogsNothing() async throws {
        let observer = RecordingObserver()
        let api = StubbedAPI(observer: observer) { _ in
            .json(#"{"id":"01928c3a-eeee-7bbb-8ccc-000000000001","name":"HA","token":"TOKEN-SECRET-64","createdAt":"2026-10-14T00:00:00Z","validUntil":null,"lastUsed":null,"permissions":["shockers.use"],"shockerControl":{"paused":false,"intensity":{"min":0,"max":100,"mode":"Clamp"},"duration":{"min":300,"max":65535,"mode":"Clamp"}}}"#)
        }
        let draft = APITokenDraft(
            name: "HA", permissions: [.shockersUse, .unknown],
            shockerControl: TokenControlSettings(paused: false, intensity: TokenLimit(min: 80, max: 20), duration: TokenLimit(min: 10, max: 99_999)))
        let created = try await api.client.createAPIToken(draft)
        #expect(created.secret == "TOKEN-SECRET-64")
        #expect(created.token.createdOn != nil)
        #expect(!"\(created)".contains("TOKEN-SECRET-64"))
        #expect(observer.last.map { !$0.everything.contains("TOKEN-SECRET-64") } == true)

        let body = try #require(api.lastRequest?.jsonBody)
        #expect(body["permissions"] as? [String] == ["shockers.use"]) // unknown dropped
        let control = try #require(body["shockerControl"] as? [String: Any])
        let intensity = try #require(control["intensity"] as? [String: Any])
        #expect(intensity["min"] as? Int == 20)  // min/max ordered
        #expect(intensity["max"] as? Int == 80)
        #expect(intensity["mode"] as? String == "Clamp")
        let duration = try #require(control["duration"] as? [String: Any])
        #expect(duration["min"] as? Int == 300)  // clamped to hard limits
        #expect(duration["max"] as? Int == 65535)
        #expect(body.keys.contains("validUntil"))
    }

    @Test func editPauseDeleteToken() async throws {
        let api = StubbedAPI { request in
            request.url.path.hasSuffix("/paused") ? .json(#"{"paused":true}"#) : StubResponse(status: 200)
        }
        try await api.client.editAPIToken(tokenID, APITokenDraft(name: "New", permissions: [.shockersUse], validUntil: Date()))
        #expect(api.lastRequest?.method == "PATCH")
        #expect(api.lastRequest?.url.path == "/2/tokens/01928c3a-eeee-7bbb-8ccc-000000000001")
        #expect(api.lastRequest?.jsonBody?["validUntil"] is NSNull)

        #expect(try await api.client.setAPITokenPaused(tokenID, paused: true))
        #expect(api.lastRequest?.jsonBody?["paused"] as? Bool == true)

        try await api.client.deleteAPIToken(tokenID)
        #expect(api.lastRequest?.method == "DELETE")
        #expect(api.lastRequest?.url.path == "/1/tokens/01928c3a-eeee-7bbb-8ccc-000000000001")
    }

    @Test func accountChanges() async throws {
        let observer = RecordingObserver()
        let api = StubbedAPI(observer: observer) { _ in StubResponse(status: 200) }
        try await api.client.changeUsername("alice2")
        #expect(api.lastRequest?.url.path == "/1/account/username")
        #expect(api.lastRequest?.jsonBody?["username"] as? String == "alice2")

        try await api.client.changeEmail(to: "new@example.com", currentPassword: "PW-SECRET-1")
        #expect(api.lastRequest?.url.path == "/1/account/email-change")
        #expect(api.lastRequest?.jsonBody?["currentPassword"] as? String == "PW-SECRET-1")

        try await api.client.changePassword(current: "PW-SECRET-1", new: "PW-SECRET-2")
        #expect(api.lastRequest?.url.path == "/1/account/password")
        #expect(api.lastRequest?.jsonBody?["newPassword"] as? String == "PW-SECRET-2")

        for record in observer.records.value {
            #expect(!record.everything.contains("PW-SECRET"))
        }
    }

    @Test(arguments: [
        ("Account.Password.OldPasswordInvalid", 403, OpenShockError.wrongPassword),
        ("Account.Username.Taken", 409, .usernameTaken),
        ("Account.Username.RecentlyChanged", 403, .usernameRecentlyChanged),
        ("Account.Email.AlreadyInUse", 409, .emailInUse),
        ("Account.Email.Unchanged", 400, .emailUnchanged),
        ("Account.Email.TooManyRequests", 429, .tooManyEmailChanges),
        ("Account.Password.NotSet", 409, .passwordNotSet),
    ])
    func accountErrors(_ type: String, _ status: Int, _ expected: OpenShockError) async {
        let api = StubbedAPI { _ in .problem(type, status: status) }
        await #expect(throws: expected) { try await api.client.changePassword(current: "a", new: "b") }
        #expect(await api.store.load() != nil) // a wrong password is not a lost session
        #expect(expected.errorDescription?.isEmpty == false)
    }

    @Test func editKeepsUnknownPermissions() async throws {
        let api = StubbedAPI { request in
            request.method == "GET" ? .json(Self.tokenJSON) : StubResponse(status: 200)
        }
        let token = try await api.client.apiToken(tokenID)
        #expect(token.unknownPermissionNames == ["future.permission"])
        var draft = APITokenDraft(editing: token)
        draft.permissions.append(.shockersPause)
        try await api.client.editAPIToken(token.id, draft)
        #expect(api.lastRequest?.method == "PATCH")
        #expect(api.lastRequest?.jsonBody?["permissions"] as? [String]
            == ["shockers.use", "devices.edit", "shockers.pause", "future.permission"])
    }

    @Test func accountErrorsUseServerTitles() {
        #expect(OpenShockError.wrongPassword.errorDescription == "The old password is invalid")
        #expect(OpenShockError.usernameTaken.errorDescription == "This username is already in use")
        #expect(OpenShockError.emailUnchanged.errorDescription == "The new email address is the same as the current one")
    }

    @Test func invalidUsernameCarriesServerReason() async {
        let api = StubbedAPI { _ in
            StubResponse(status: 400, headers: ["Content-Type": "application/problem+json"], body: Data(
                #"{"type":"Account.Username.Invalid","title":"This username is invalid","status":400,"usernameError":{"message":"Username is too short.","type":"TooShort"}}"#.utf8))
        }
        await #expect(throws: OpenShockError.usernameInvalid("Username is too short.")) {
            try await api.client.changeUsername("ab")
        }
    }

    @Test func checkUsername() async throws {
        let api = StubbedAPI { request in
            let name = request.jsonBody?["username"] as? String
            return switch name {
            case "free": .json(#"{"availability":"Available","error":null}"#)
            case "alice": .json(#"{"availability":"Taken"}"#)
            case "ab": .json(#"{"availability":"Invalid","error":{"message":"Username is too short.","type":"TooShort"}}"#)
            case "num": .json(#"{"availability":1}"#)
            default: .json(#"{"availability":"SomethingNew"}"#)
            }
        }
        #expect(try await api.client.checkUsername("free") == .available)
        #expect(api.lastRequest?.method == "POST")
        #expect(api.lastRequest?.url.path == "/1/account/username/check")
        #expect(try await api.client.checkUsername("alice") == .taken)
        #expect(try await api.client.checkUsername("ab") == .invalid("Username is too short."))
        #expect(try await api.client.checkUsername("num") == .taken)
        #expect(try await api.client.checkUsername("zzz") == .unknown)
    }

    @Test func oauthConnections() async throws {
        let api = StubbedAPI { request in
            request.method == "GET"
                ? .json(#"[{"providerKey":"discord","externalId":"1234","displayName":"alice#0","linkedAt":"2026-05-01T08:00:00Z"}]"#)
                : StubResponse(status: 204)
        }
        let connections = try await api.client.oauthConnections()
        #expect(connections.first?.id == "discord")
        #expect(connections.first?.displayName == "alice#0")
        #expect(api.lastRequest?.url.path == "/1/account/connections")
        try await api.client.unlinkOAuth(provider: "discord")
        #expect(api.lastRequest?.method == "DELETE")
        #expect(api.lastRequest?.url.path == "/1/account/connections/discord")

        let missing = StubbedAPI { _ in StubResponse(status: 404) }
        await #expect(throws: OpenShockError.server(status: 404, problem: nil)) {
            try await missing.client.unlinkOAuth(provider: "google")
        }
    }
}

@Suite("Safety hardening")
struct SafetyHardeningTests {
    @Test func releaseWithoutHoldStillSendsZeroStop() async throws {
        let socket = FakeLiveSocket()
        let client = LiveGatewayClient(hub: HubID(rawValue: UUID()), gateway: LiveGatewayInfo(host: "gw.test"),
                                       requestedTPS: 10, clock: TestClock(), logger: Logger(label: "t")) { socket }
        socket.push(#"{"ResponseType":"DeviceConnected"}"#)
        try await client.connect()
        let shocker = ShockerID(wireString: "0f6c1b2a-2222-4c3d-8e9f-000000000001")!
        await client.release(shocker)
        let data = try #require(socket.sentJSON.last?["Data"] as? [String: Any])
        #expect(data["Intensity"] as? Int == 0)
        #expect(data["Type"] as? String == "Stop")
    }

    @Test func repeatedRejectionsAreReportedOnce() async throws {
        let socket = FakeLiveSocket()
        let client = LiveGatewayClient(hub: HubID(rawValue: UUID()), gateway: LiveGatewayInfo(host: "gw.test"),
                                       requestedTPS: 10, clock: TestClock(), logger: Logger(label: "t")) { socket }
        socket.push(#"{"ResponseType":"DeviceConnected"}"#)
        try await client.connect()
        var events = client.events.makeAsyncIterator()
        _ = await events.next(); _ = await events.next() // connecting, connected
        for _ in 0..<5 { socket.push(#"{"ResponseType":"ShockerPaused"}"#) }
        socket.push(#"{"ResponseType":"TokenPaused"}"#)
        #expect(await events.next() == .rejected(.shockerPaused))
        #expect(await events.next() == .rejected(.tokenPaused)) // the 4 repeats were dropped
    }

    @Test func stopAllSkipsPausedAndReports() async throws {
        let api = StubbedAPI { request in
            switch request.url.path {
            case "/1/shockers/own": return try .fixture("shockers-own")
            case "/1/shockers/shared": return try .fixture("shockers-shared")
            default: return .json(#"{"message":"ok"}"#)
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sa-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory); withExtendedLifetime(api) {} }
        let service = ControlService(api: api.client, cacheDirectory: directory)
        let result = try await service.stopAll()
        #expect(result.stopped.map(\.name) == ["Collar", "Bob collar"])
        #expect(result.skippedPaused.map(\.name) == ["Spare", "Bob spare"])
        #expect(result.failed.isEmpty)
        #expect(result.summary == "Stopped all 2 shockers. 2 paused.")
        let stops = api.requests.value.filter { $0.url.path == "/2/shockers/control" }
        #expect(stops.count == 2)
        #expect(stops.allSatisfy { $0.jsonBody?["customName"] is NSNull })
    }

    @Test func stopAllFallsBackToCacheWhenOffline() async throws {
        let online = LockIsolatedFlag()
        let api = StubbedAPI { request in
            if request.url.path.hasPrefix("/1/shockers/"), !online.value { throw URLError(.notConnectedToInternet) }
            switch request.url.path {
            case "/1/shockers/own": return try .fixture("shockers-own")
            case "/1/shockers/shared": return try .fixture("shockers-shared")
            default: return .problem("Shocker.Control.NotFound", status: 404)
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sa-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory); withExtendedLifetime(api) {} }
        let service = ControlService(api: api.client, cacheDirectory: directory)
        online.set(true)
        _ = try await service.refreshSnapshot()
        online.set(false)
        let result = try await service.stopAll()
        #expect(result.usedCachedList)
        #expect(result.failed.count == 2)
        #expect(result.summary.hasPrefix("Stopped 0 of 2 shockers. Not stopped: Collar, Bob collar (Bob)."))
        #expect(result.summary.hasSuffix("(Offline list.)"))
    }
}

/// Tiny thread-safe Bool for stub handlers.
final class LockIsolatedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func set(_ newValue: Bool) { lock.lock(); flag = newValue; lock.unlock() }
}
