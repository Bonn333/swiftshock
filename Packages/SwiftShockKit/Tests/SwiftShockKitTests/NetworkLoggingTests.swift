import ConcurrencyExtras
import Foundation
import Testing
@testable import SwiftShockKit

final class RecordingObserver: NetworkObserver {
    let records = LockIsolated<[NetworkLogRecord]>([])
    func record(_ record: NetworkLogRecord) { records.withValue { $0.append(record) } }
    var last: NetworkLogRecord? { records.value.last }
}

extension NetworkLogRecord {
    /// Everything a logger could see, as one string, to grep for secrets.
    var everything: String {
        var parts: [String] = []
        parts.append(request.url?.absoluteString ?? "")
        parts.append((request.allHTTPHeaderFields ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
        parts.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        parts.append((response?.allHeaderFields ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
        parts.append(String(decoding: responseBody ?? Data(), as: UTF8.self))
        return parts.joined(separator: "\n")
    }
}

@Suite("Network logging")
struct NetworkLoggingTests {
    @Test func loginIsFullyRedacted() async throws {
        let observer = RecordingObserver()
        let api = StubbedAPI(credential: nil, observer: observer) { _ in
            var stub = try StubResponse.fixture("login-ok")
            stub.headers["Set-Cookie"] = "openShockSession=SUPERSECRETSESSION; domain=openshock.app; httponly"
            return stub
        }
        try await api.client.login(usernameOrEmail: "alice", password: "hunter2-PASSWORD", turnstileResponse: "CF-TURNSTILE-TOKEN")

        let record = try #require(observer.last)
        let text = record.everything
        for secret in ["SUPERSECRETSESSION", "hunter2-PASSWORD", "CF-TURNSTILE-TOKEN"] {
            #expect(!text.contains(secret), "\(secret) leaked")
        }
        #expect(String(decoding: record.request.httpBody ?? Data(), as: UTF8.self) == "<redacted>")
        #expect(record.response?.value(forHTTPHeaderField: "Set-Cookie") == "<redacted>")
        #expect(record.response?.statusCode == 200)
        // The response body itself is harmless and stays readable.
        #expect(String(decoding: record.responseBody ?? Data(), as: UTF8.self).contains("Alice"))
        // The real request still carried the secrets (redaction only affects the log copy).
        #expect(api.lastRequest?.jsonBody?["password"] as? String == "hunter2-PASSWORD")
    }

    @Test func authHeadersAreRedacted() async throws {
        let observer = RecordingObserver()
        let api = StubbedAPI(credential: .session("SESSION-123"), observer: observer) { _ in try .fixture("users-self") }
        _ = try await api.client.currentUser()
        let record = try #require(observer.last)
        #expect(record.request.value(forHTTPHeaderField: "OpenShockSession") == "<redacted>")
        #expect(record.request.value(forHTTPHeaderField: "User-Agent") == "SwiftShock-iOS/1.2.3")
        #expect(!record.everything.contains("SESSION-123"))
        #expect(record.duration >= 0)

        let tokenObserver = RecordingObserver()
        let tokenAPI = StubbedAPI(credential: .apiToken("TOKEN-456"), observer: tokenObserver) { _ in try .fixture("users-self") }
        _ = try await tokenAPI.client.currentUser()
        #expect(tokenObserver.last?.request.value(forHTTPHeaderField: "OpenShockToken") == "<redacted>")
        #expect(tokenObserver.last.map { !$0.everything.contains("TOKEN-456") } == true)
    }

    @Test func controlBodyIsKept() async throws {
        let observer = RecordingObserver()
        let api = StubbedAPI(observer: observer) { _ in .json(#"{"message":"ok"}"#) }
        try await api.client.control([.stop(ShockerID(rawValue: uuid("0F6C1B2A-2222-4C3D-8E9F-000000000001")))])
        let body = String(decoding: observer.last?.request.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("0f6c1b2a-2222-4c3d-8e9f-000000000001"))
        #expect(body.contains("Stop"))
    }

    @Test func jsonSecretsAreScrubbedAnywhere() {
        let json = #"{"name":"t","token":"abc","nested":[{"Password":"p","ok":1}],"Secrets":["x"]}"#
        let cleaned = String(decoding: NetworkRedactor.redactJSON(Data(json.utf8)), as: UTF8.self)
        #expect(!cleaned.contains("abc"))
        #expect(!cleaned.contains("\"p\""))
        #expect(!cleaned.contains("\"x\""))
        #expect(cleaned.contains("\"name\":\"t\""))
        #expect(cleaned.contains("\"ok\":1"))
        // Untouched when nothing sensitive is inside (byte-identical).
        let plain = Data(#"{"a":1}"#.utf8)
        #expect(NetworkRedactor.redactJSON(plain) == plain)
    }

    @Test func hubTokenRegenerationResponseIsDropped() {
        let url = URL(string: "https://api.openshock.app/1/devices/0f6c1b2a-1111-4c3d-8e9f-000000000001")
        let body = NetworkRedactor.redactResponseBody(Data(#""rawHubToken""#.utf8), url: url, method: "PUT")
        #expect(body == Data("<redacted>".utf8))
    }

    @Test(arguments: ["/2/account/signup", "/1/account/password", "/2/account/password-reset", "/1/oauth/discord/signup-finalize"])
    func sensitiveRequestBodiesAreDropped(_ path: String) {
        let url = URL(string: "https://api.openshock.app\(path)")
        let body = NetworkRedactor.redactRequestBody(Data(#"{"email":"a@b.c","x":"y"}"#.utf8), url: url, method: "POST")
        #expect(body == Data("<redacted>".utf8))
    }

    @Test func transportErrorsAreRecorded() async throws {
        let observer = RecordingObserver()
        let api = StubbedAPI(observer: observer) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: OpenShockError.self) { try await api.client.ownHubs() }
        let record = try #require(observer.last)
        #expect(record.response == nil)
        #expect(record.errorDescription != nil)
    }
}
