import Foundation
import Tagged
import Testing
@testable import SwiftShockKit

@Suite("APIClient")
struct APIClientTests {
    let shockerA = ShockerID(rawValue: uuid("0F6C1B2A-2222-4C3D-8E9F-000000000001"))
    let shockerB = ShockerID(rawValue: uuid("0F6C1B2A-2222-4C3D-8E9F-000000000002"))
    let hub = HubID(rawValue: uuid("0F6C1B2A-1111-4C3D-8E9F-000000000001"))

    @Test func backendInfoIsAnonymousAndSendsUserAgent() async throws {
        let api = StubbedAPI(credential: nil) { _ in try .fixture("backend-info") }
        let info = try await api.client.backendInfo()
        #expect(info.version == "3.4.0")
        let request = try #require(api.lastRequest)
        #expect(request.method == "GET")
        #expect(request.url.path == "/1")
        #expect(request.header("User-Agent") == "SwiftShock-iOS/1.2.3")
        #expect(request.header("OpenShockSession") == nil)
    }

    @Test func authenticatedCallsSendSessionHeader() async throws {
        let api = StubbedAPI { _ in try .fixture("users-self") }
        let user = try await api.client.currentUser()
        #expect(user.name == "Alice")
        #expect(api.lastRequest?.header("OpenShockSession") == "test-session")
        #expect(api.lastRequest?.header("OpenShockToken") == nil)
        #expect(api.lastRequest?.header("Cookie") == nil)
    }

    @Test func apiTokenUsesTokenHeader() async throws {
        let api = StubbedAPI(credential: .apiToken("tok")) { _ in try .fixture("shockers-own") }
        let hubs = try await api.client.ownHubs()
        #expect(hubs.count == 2)
        #expect(api.lastRequest?.header("OpenShockToken") == "tok")
        #expect(api.lastRequest?.header("OpenShockSession") == nil)
    }

    @Test func notSignedInDoesNotHitTheNetwork() async {
        let api = StubbedAPI(credential: nil) { _ in try .fixture("users-self") }
        await #expect(throws: OpenShockError.notSignedIn) { try await api.client.currentUser() }
        #expect(api.requests.value.isEmpty)
    }

    @Test func loginExtractsSessionCookie() async throws {
        let api = StubbedAPI(credential: nil) { _ in
            var stub = try StubResponse.fixture("login-ok")
            stub.headers["Set-Cookie"] =
                "openShockSession=s3cr3tToken42; expires=Thu, 12 Nov 2026 20:00:00 GMT; domain=openshock.app; path=/; secure; samesite=lax; httponly"
            return stub
        }
        let login = try await api.client.login(usernameOrEmail: "alice", password: "pw", turnstileResponse: "cf-token")
        #expect(login.accountName == "Alice")
        #expect(await api.store.load() == .session("s3cr3tToken42"))

        let request = try #require(api.lastRequest)
        #expect(request.method == "POST")
        #expect(request.url.path == "/2/account/login")
        #expect(request.header("OpenShockSession") == nil)
        let body = try #require(request.jsonBody)
        #expect(body["usernameOrEmail"] as? String == "alice")
        #expect(body["password"] as? String == "pw")
        #expect(body["turnstileResponse"] as? String == "cf-token")
    }

    @Test func loginWithoutCookieFails() async throws {
        let api = StubbedAPI(credential: nil) { _ in try .fixture("login-ok") }
        await #expect(throws: OpenShockError.missingSessionCookie) {
            try await api.client.login(usernameOrEmail: "a", password: "b", turnstileResponse: "c")
        }
        #expect(await api.store.load() == nil)
    }

    @Test func loginErrorsMap() async throws {
        let cases: [(String, Int, OpenShockError)] = [
            ("Login.InvalidCredentials", 401, .invalidCredentials),
            ("Turnstile.Invalid", 403, .turnstileInvalid),
            ("Account.OAuthOnly", 401, .accountOAuthOnly),
            ("Account.AccountNotActivated", 401, .accountNotActivated),
        ]
        for (type, status, expected) in cases {
            let api = StubbedAPI(credential: nil) { _ in .problem(type, status: status) }
            await #expect(throws: expected) {
                try await api.client.login(usernameOrEmail: "a", password: "b", turnstileResponse: "c")
            }
        }
    }

    @Test func sessionLostClearsStoreAndNotifies() async throws {
        let api = StubbedAPI { _ in .problem("Authentication.SessionInvalid", status: 401) }
        var events = api.client.sessionLost.makeAsyncIterator()
        await #expect(throws: OpenShockError.self) { try await api.client.ownHubs() }
        #expect(await api.store.load() == nil)
        #expect(await events.next() != nil)
    }

    @Test func rateLimitReadsRetryAfterFromTextBody() async throws {
        let api = StubbedAPI { _ in
            StubResponse(status: 429, headers: ["Content-Type": "text/plain", "Retry-After": "12"],
                         body: Data("Too Many Requests. Please try again later.".utf8))
        }
        await #expect(throws: OpenShockError.rateLimited(retryAfter: 12)) { try await api.client.ownHubs() }
        #expect(await api.store.load() != nil) // not a session problem
    }

    @Test func controlBody() async throws {
        let api = StubbedAPI { _ in .json(#"{"message":"Successfully sent control messages","data":null}"#) }
        try await api.client.control(
            [ControlCommand(shocker: shockerA, type: .vibrate, intensity: 25, durationMs: 1000)], customName: "Remote")
        let request = try #require(api.lastRequest)
        #expect(request.method == "POST")
        #expect(request.url.path == "/2/shockers/control")
        #expect(request.header("Content-Type") == "application/json")
        let body = try #require(request.jsonBody)
        #expect(body["customName"] as? String == "Remote")
        let shock = try #require((body["shocks"] as? [[String: Any]])?.first)
        #expect(shock["id"] as? String == "0f6c1b2a-2222-4c3d-8e9f-000000000001")
        #expect(shock["type"] as? String == "Vibrate")
        #expect(shock["intensity"] as? Int == 25)
        #expect(shock["duration"] as? Int == 1000)
        #expect(shock["exclusive"] as? Bool == false)
    }

    @Test func controlErrorCarriesShockerId() async throws {
        let api = StubbedAPI { _ in try .fixture("problem-control-paused", status: 412) }
        await #expect(throws: OpenShockError.shockerPaused(shockerB.rawValue)) {
            try await api.client.control([.stop(shockerB)])
        }
    }

    @Test func stopAllSendsOneRequestPerShocker() async throws {
        let paused = shockerB.wireString
        let api = StubbedAPI { request in
            let body = String(decoding: request.body ?? Data(), as: UTF8.self)
            return body.contains(paused) ? .problem("Shocker.Control.Paused", status: 412) : .json(#"{"message":"ok"}"#)
        }
        let failures = await api.client.stopAll([shockerA, shockerB])
        #expect(api.requests.value.count == 2)
        #expect(failures.keys.sorted { $0.wireString < $1.wireString } == [shockerB])
    }

    @Test func pause() async throws {
        let api = StubbedAPI { _ in .json(#"{"message":"","data":true}"#) }
        let paused = try await api.client.setPaused(true, shocker: shockerA)
        #expect(paused)
        let request = try #require(api.lastRequest)
        #expect(request.url.path == "/1/shockers/0f6c1b2a-2222-4c3d-8e9f-000000000001/pause")
        #expect(request.jsonBody?["pause"] as? Bool == true)
    }

    @Test func liveGateway() async throws {
        let api = StubbedAPI { _ in try .fixture("lcg-v2") }
        let info = try await api.client.liveGateway(for: hub)
        #expect(info.host == "de1-gateway.openshock.app")
        #expect(api.lastRequest?.url.path == "/2/devices/0f6c1b2a-1111-4c3d-8e9f-000000000001/lcg")

        let offline = StubbedAPI { _ in .problem("Device.NotOnline", status: 404) }
        await #expect(throws: OpenShockError.hubOffline) { try await offline.client.liveGateway(for: hub) }
    }

    @Test func logsQuery() async throws {
        let api = StubbedAPI { _ in try .fixture("logs-page") }
        let page = try await api.client.logs(LogQuery(page: 2, pageSize: 50, sort: .intensity, descending: false, shockerIds: [shockerA, shockerB]))
        #expect(page.items.count == 2)
        let url = try #require(api.lastRequest?.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = components.queryItems ?? []
        #expect(components.path == "/1/shockers/logs")
        #expect(items.first { $0.name == "page" }?.value == "2")
        #expect(items.first { $0.name == "pageSize" }?.value == "50")
        #expect(items.first { $0.name == "sort" }?.value == "intensity")
        #expect(items.first { $0.name == "sortDir" }?.value == "Asc")
        #expect(items.filter { $0.name == "shockerIds" }.count == 2)
    }

    @Test func logoutClearsEvenOnFailure() async throws {
        let api = StubbedAPI { _ in StubResponse(status: 500) }
        await api.client.logout()
        #expect(api.lastRequest?.url.path == "/1/account/logout")
        #expect(await api.store.load() == nil)
    }

    @Test func baseURLWithPathPrefix() {
        let configuration = APIConfiguration(baseURL: URL(string: "https://example.net/api/")!, appVersion: "1")
        #expect(configuration.url("1/users/self").absoluteString == "https://example.net/api/1/users/self")
        #expect(configuration.userHubURL.absoluteString == "wss://example.net/api/1/hubs/user")
        #expect(APIConfiguration(appVersion: "1").userHubURL.absoluteString == "wss://api.openshock.app/1/hubs/user")
    }

    @Test(arguments: [
        ("openShockSession=abc; path=/", "abc"),
        ("other=1; path=/, openShockSession=xyz; expires=Thu, 12 Nov 2026 20:00:00 GMT; httponly", "xyz"),
        ("openShockSession=; expires=Thu, 01 Jan 1970 00:00:00 GMT", nil),
        ("notopenShockSession=zzz", nil),
    ] as [(String, String?)])
    func sessionCookieParsing(_ header: String, _ expected: String?) {
        let response = HTTPURLResponse(url: URL(string: "https://api.openshock.app")!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Set-Cookie": header])!
        #expect(APIClient.sessionToken(from: response) == expected)
    }

    @Test func credentialDescriptionIsRedacted() {
        #expect("\(Credential.session("secret"))" == "Credential.session(<redacted>)")
        #expect(String(reflecting: Credential.apiToken("secret")).contains("secret") == false)
    }
}
