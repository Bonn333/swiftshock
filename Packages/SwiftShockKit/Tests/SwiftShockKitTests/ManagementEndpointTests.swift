import ConcurrencyExtras
import Foundation
import Logging
import Tagged
import Testing
@testable import SwiftShockKit

@Suite("Management endpoints")
struct ManagementEndpointTests {
    let hub = HubID(wireString: "0f6c1b2a-1111-4c3d-8e9f-000000000001")!
    let shocker = ShockerID(wireString: "0f6c1b2a-2222-4c3d-8e9f-000000000001")!
    let newID = "01928c3a-dddd-7bbb-8ccc-000000000001"

    @Test func hubList() async throws {
        let api = StubbedAPI { _ in
            .json(#"{"message":"","data":[{"id":"0f6c1b2a-1111-4c3d-8e9f-000000000001","name":"Bedroom hub","createdOn":"2025-01-02T03:04:05Z"}]}"#)
        }
        let hubs = try await api.client.hubs()
        #expect(hubs == [HubInfo(id: hub, name: "Bedroom hub", createdOn: OpenShockDate.parse("2025-01-02T03:04:05Z"))])
        #expect(api.lastRequest?.url.path == "/1/devices")
    }

    @Test func hubDetailsWithToken() async throws {
        let api = StubbedAPI { _ in
            .json(#"{"message":"","data":{"id":"0f6c1b2a-1111-4c3d-8e9f-000000000001","name":"Bedroom hub","createdOn":"2025-01-02T03:04:05Z","token":"hubsecret"}}"#)
        }
        let details = try await api.client.hub(hub)
        #expect(details.token == "hubsecret")
        #expect(api.lastRequest?.url.path == "/1/devices/0f6c1b2a-1111-4c3d-8e9f-000000000001")
    }

    @Test func createRenameDeleteHub() async throws {
        let id = newID
        let api = StubbedAPI { request in
            switch request.method {
            case "POST": StubResponse.json("\"\(id)\"", status: 201)
            default: StubResponse(status: 200)
            }
        }
        let created = try await api.client.createHub(name: "Kitchen")
        #expect(created.wireString == newID)
        #expect(api.lastRequest?.url.path == "/2/devices")
        #expect(api.lastRequest?.jsonBody?["name"] as? String == "Kitchen")

        try await api.client.renameHub(hub, name: "Living room")
        #expect(api.lastRequest?.method == "PATCH")
        #expect(api.lastRequest?.jsonBody?["name"] as? String == "Living room")

        try await api.client.deleteHub(hub)
        #expect(api.lastRequest?.method == "DELETE")
        #expect(api.lastRequest?.url.path == "/1/devices/0f6c1b2a-1111-4c3d-8e9f-000000000001")
    }

    @Test func pairCodeAndTokenRegeneration() async throws {
        let api = StubbedAPI { request in
            request.method == "PUT"
                ? StubResponse(status: 200, headers: ["Content-Type": "text/plain"], body: Data("newHubToken".utf8))
                : .json(#"{"message":"","data":"482913"}"#)
        }
        #expect(try await api.client.pairCode(for: hub) == "482913")
        #expect(api.lastRequest?.url.path == "/1/devices/0f6c1b2a-1111-4c3d-8e9f-000000000001/pair")
        #expect(try await api.client.regenerateHubToken(hub) == "newHubToken")
        #expect(api.lastRequest?.method == "PUT")
    }

    @Test func tooManyHubsIsAServerError() async throws {
        let api = StubbedAPI { _ in .problem("Device.TooManyHubs", status: 409) }
        do {
            try await api.client.createHub(name: "x")
            Issue.record("expected an error")
        } catch let error as OpenShockError {
            guard case .server(409, let problem) = error else { Issue.record("unexpected \(error)"); return }
            #expect(problem?.type == "Device.TooManyHubs")
        }
    }

    @Test func shockerCRUD() async throws {
        let id = newID
        let api = StubbedAPI { request in
            switch (request.method, request.url.path) {
            case ("POST", _): .json(#"{"message":"","data":"\#(id)"}"#, status: 201)
            case ("GET", _): .json(#"{"message":"","data":{"id":"0f6c1b2a-2222-4c3d-8e9f-000000000001","rfId":12345,"model":"WellturnT330","name":"Collar","isPaused":false,"createdOn":"2025-01-02T03:04:06Z","device":"0f6c1b2a-1111-4c3d-8e9f-000000000001"}}"#)
            default: .json(#"{"message":"Shocker updated successfully","data":null}"#)
            }
        }
        let draft = ShockerDraft(name: "Collar", rfId: 70_000, hub: hub, model: .wellturnT330)
        let created = try await api.client.createShocker(draft)
        #expect(created.wireString == newID)
        let body = try #require(api.lastRequest?.jsonBody)
        #expect(body["name"] as? String == "Collar")
        #expect(body["rfId"] as? Int == 65535) // clamped to ushort
        #expect(body["device"] as? String == hub.wireString)
        #expect(body["model"] as? String == "WellturnT330")

        let details = try await api.client.shocker(shocker)
        #expect(details.hub == hub)
        #expect(details.shocker.model == .wellturnT330)

        try await api.client.editShocker(shocker, draft)
        #expect(api.lastRequest?.method == "PATCH")
        try await api.client.deleteShocker(shocker)
        #expect(api.lastRequest?.method == "DELETE")
        #expect(api.lastRequest?.url.path == "/1/shockers/0f6c1b2a-2222-4c3d-8e9f-000000000001")
    }

    @Test func perShockerLogs() async throws {
        let api = StubbedAPI { _ in
            .json(#"{"message":"","data":[{"id":"01928c3a-aaaa-7bbb-8ccc-000000000001","createdOn":"2026-10-13T20:00:00Z","type":"Sound","controlledBy":{"id":"6a2b7c1e-0d5f-4a8e-9b3c-2f1e0d9c8b7a","name":"Alice","image":"https://x.test/a.png","customName":"Remote"},"intensity":0,"duration":300}]}"#)
        }
        let logs = try await api.client.shockerLogs(shocker, offset: 100, limit: 9999)
        #expect(logs.first?.type == .sound)
        #expect(logs.first?.controlledBy.displayName == "Remote")
        let query = URLComponents(url: try #require(api.lastRequest?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "offset" }?.value == "100")
        #expect(query.first { $0.name == "limit" }?.value == "500")
    }

    @Test func userSharesOverview() async throws {
        let api = StubbedAPI { _ in try .fixture("user-shares") }
        let overview = try await api.client.userShares()
        #expect(api.lastRequest?.url.path == "/2/shares/user")
        #expect(overview.outgoing.first?.name == "Carol")
        #expect(overview.outgoing.first?.shares.first?.paused == .userShare)
        #expect(overview.outgoing.first?.shares.first?.limits == ShockerLimits(intensity: 50, duration: nil))
        #expect(overview.incoming.first?.shares.first?.permissions.live == true)
        #expect(overview.incoming.first?.shares.first?.paused == [])
    }

    @Test func invites() async throws {
        let api = StubbedAPI { request in
            switch (request.method, request.url.path) {
            case ("GET", _): return try .fixture("invites-incoming")
            case ("POST", _): return .json(#"{"id":"7d1e2f30-3333-4a5b-8c6d-000000000001","name":"Bob","image":"https://www.gravatar.com/avatar/bob","shares":[]}"#)
            default: return StubResponse(status: 200)
            }
        }
        let incoming = try await api.client.incomingInvites()
        let invite = try #require(incoming.first)
        #expect(invite.owner.name == "Bob")
        #expect(invite.sharedWith == nil)
        #expect(invite.shockers.first?.limits.maxDurationMs == 3000)
        #expect(api.lastRequest?.url.path == "/2/shares/user/invites/incoming")

        let group = try await api.client.acceptInvite(invite.id)
        #expect(group?.name == "Bob")
        #expect(api.lastRequest?.method == "POST")
        #expect(api.lastRequest?.url.path == "/2/shares/user/invites/incoming/01928c3a-bbbb-7bbb-8ccc-000000000001")

        try await api.client.denyInvite(invite.id)
        #expect(api.lastRequest?.method == "DELETE")
        try await api.client.cancelInvite(invite.id)
        #expect(api.lastRequest?.url.path == "/2/shares/user/invites/outgoing/01928c3a-bbbb-7bbb-8ccc-000000000001")
        _ = try await api.client.outgoingInvites()
        #expect(api.lastRequest?.url.path == "/2/shares/user/invites/outgoing")
    }

    @Test func publicShareLinks() async throws {
        let id = newID
        let api = StubbedAPI { request in
            switch request.method {
            case "GET": .json(#"{"message":"","data":[{"id":"01928c3a-cccc-7bbb-8ccc-000000000001","name":"Party link","createdOn":"2026-10-01T12:00:00Z","expiresOn":"2026-11-01T00:00:00Z"}]}"#)
            case "POST": .json(#"{"message":"","data":"\#(id)"}"#)
            default: .json(#"{"message":"Deleted"}"#)
            }
        }
        let links = try await api.client.publicShares()
        #expect(links.first?.name == "Party link")
        #expect(links.first?.expiresOn != nil)
        #expect(api.lastRequest?.url.path == "/1/shares/links")

        let created = try await api.client.createPublicShare(name: "New", expiresOn: Date(timeIntervalSince1970: 1_791_921_600))
        #expect(created.wireString == newID)
        let body = try #require(api.lastRequest?.jsonBody)
        #expect(body["name"] as? String == "New")
        #expect(body["expiresOn"] as? String == "2026-10-13T20:00:00.000Z")

        try await api.client.deletePublicShare(created)
        #expect(api.lastRequest?.method == "DELETE")
    }

    @Test func publicShareViewWorksSignedOut() async throws {
        let api = StubbedAPI(credential: nil) { _ in try .fixture("public-share") }
        let share = try await api.client.publicShare(PublicShareID(wireString: "01928c3a-cccc-7bbb-8ccc-000000000001")!)
        #expect(api.lastRequest?.url.path == "/1/public/shares/links/01928c3a-cccc-7bbb-8ccc-000000000001")
        #expect(api.lastRequest?.header("OpenShockSession") == nil)
        #expect(share.author.name == "Alice")
        let shocker = try #require(share.devices.first?.shockers.first)
        #expect(shocker.paused == [.shocker, .publicShare])
        #expect(shocker.isPaused)
        #expect(shocker.limits.maxIntensity == 30)
    }
}

/// In-memory `PublicShareHubTransport`.
final class FakePublicShareTransport: PublicShareHubTransport {
    let handlers = LockIsolated<PublicShareHubHandlers?>(nil)
    let sent = LockIsolated<[[HubControlWire]]>([])
    let fail: Bool
    init(fail: Bool = false) { self.fail = fail }

    func start(handlers: PublicShareHubHandlers) async throws {
        if fail { throw URLError(.badServerResponse) }
        self.handlers.setValue(handlers)
    }
    func stop() async {}
    func control(_ shocks: [HubControlWire]) async throws { sent.withValue { $0.append(shocks) } }
}

@Suite("PublicShareHubClient")
struct PublicShareHubClientTests {
    let share = PublicShareID(wireString: "01928c3a-cccc-7bbb-8ccc-000000000001")!

    func makeClient(_ transport: FakePublicShareTransport, captured: LockIsolated<(URL, Credential?)?> = LockIsolated(nil)) -> PublicShareHubClient {
        PublicShareHubClient(share: share, baseURL: URL(string: "https://api.openshock.app")!, logger: Logger(label: "test")) { url, credential in
            captured.setValue((url, credential))
            return transport
        }
    }

    @Test func hubURLKeepsBasePathAndOmitsEmptyName() {
        let client = PublicShareHubClient(share: share, baseURL: URL(string: "https://example.net/api/")!,
                                          logger: Logger(label: "test")) { _, _ in FakePublicShareTransport() }
        #expect(client.hubURL(guestName: nil).absoluteString
            == "wss://example.net/api/1/hubs/share/link/01928c3a-cccc-7bbb-8ccc-000000000001")
        #expect(client.hubURL(guestName: "").absoluteString
            == "wss://example.net/api/1/hubs/share/link/01928c3a-cccc-7bbb-8ccc-000000000001")
    }

    @Test func guestConnectsWithName() async throws {
        let transport = FakePublicShareTransport()
        let captured = LockIsolated<(URL, Credential?)?>(nil)
        let client = makeClient(transport, captured: captured)
        try await client.connect(guestName: "Charlie", credential: nil)
        #expect(captured.value?.0.absoluteString == "wss://api.openshock.app/1/hubs/share/link/01928c3a-cccc-7bbb-8ccc-000000000001?name=Charlie")
        #expect(captured.value?.1 == nil)
        #expect(await client.state == .connected)
        await transport.handlers.value?.welcome(1)
        #expect(await client.identity == .guest)

        let shocker = ShockerID(wireString: "0f6c1b2a-2222-4c3d-8e9f-000000000001")!
        try await client.control([ControlCommand(shocker: shocker, type: .vibrate, intensity: 20, durationMs: 1000)])
        #expect(transport.sent.value.first?.first?.type == 2)
    }

    @Test func guestNeedsName() async {
        let client = makeClient(FakePublicShareTransport())
        await #expect(throws: OpenShockError.self) { try await client.connect(guestName: "  ", credential: nil) }
        // An API token does not count as signed in for this hub (server has no token auth there).
        await #expect(throws: OpenShockError.self) { try await client.connect(guestName: nil, credential: .apiToken("t")) }
    }

    @Test func sessionUserNeedsNoName() async throws {
        let transport = FakePublicShareTransport()
        let captured = LockIsolated<(URL, Credential?)?>(nil)
        let client = makeClient(transport, captured: captured)
        try await client.connect(guestName: nil, credential: .session("s"))
        #expect(captured.value?.0.query == nil)
        #expect(captured.value?.1 == .session("s"))
        await transport.handlers.value?.welcome(0)
        #expect(await client.identity == .authenticated)
        await transport.handlers.value?.closed()
        #expect(await client.state == .disconnected)
        await #expect(throws: OpenShockError.realtimeNotConnected) { try await client.control([.stop(ShockerID(rawValue: UUID()))]) }
    }

    @Test func refusedConnection() async {
        let client = makeClient(FakePublicShareTransport(fail: true))
        await #expect(throws: OpenShockError.network("Could not join the public share.")) {
            try await client.connect(guestName: "x", credential: nil)
        }
        #expect(await client.state == .disconnected)
    }
}
