import ConcurrencyExtras
import Foundation
@testable import SwiftShockKit

/// A recorded request as the stub saw it.
struct RecordedRequest: Sendable {
    var method: String
    var url: URL
    var headers: [String: String]
    var body: Data?

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    var jsonBody: [String: Any]? {
        body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

/// A canned response.
struct StubResponse: Sendable {
    var status: Int = 200
    var headers: [String: String] = ["Content-Type": "application/json"]
    var body: Data = Data()

    static func json(_ json: String, status: Int = 200, headers: [String: String] = [:]) -> StubResponse {
        StubResponse(status: status, headers: ["Content-Type": "application/json"].merging(headers) { $1 }, body: Data(json.utf8))
    }

    static func fixture(_ name: String, status: Int = 200) throws -> StubResponse {
        StubResponse(status: status, body: try Fixture.data(name))
    }

    static func problem(_ type: String, status: Int) -> StubResponse {
        .json(#"{"type":"\#(type)","title":"t","status":\#(status)}"#, status: status,
              headers: ["Content-Type": "application/problem+json"])
    }
}

/// `URLProtocol` that answers from an in-memory handler. Each test registers its handler under a
/// unique host, so tests can run in parallel.
final class StubURLProtocol: URLProtocol {
    typealias Handler = @Sendable (RecordedRequest) throws -> StubResponse

    private static let handlers = LockIsolated<[String: Handler]>([:])

    static func register(host: String, handler: @escaping Handler) {
        handlers.withValue { $0[host] = handler }
    }

    static func unregister(host: String) {
        handlers.withValue { $0[host] = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return handlers.value[host] != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host, let handler = Self.handlers.value[host] else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let recorded = RecordedRequest(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: request.allHTTPHeaderFields ?? [:],
            body: request.httpBody ?? request.httpBodyStream.map(Self.readAll)
        )
        do {
            let stub = try handler(recorded)
            let response = HTTPURLResponse(url: url, statusCode: stub.status, httpVersion: "HTTP/1.1", headerFields: stub.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: stub.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// An `APIClient` wired to a `StubURLProtocol` handler on a unique host, plus a request log.
final class StubbedAPI: Sendable {
    let host = "\(UUID().uuidString.lowercased()).stub.test"
    let requests = LockIsolated<[RecordedRequest]>([])
    let store: InMemorySessionStore
    let client: APIClient

    init(
        credential: Credential? = .session("test-session"),
        observer: (any NetworkObserver)? = nil,
        handler: @escaping @Sendable (RecordedRequest) throws -> StubResponse
    ) {
        store = InMemorySessionStore(credential)
        let configuration = URLSessionTransport.makeConfiguration()
        configuration.protocolClasses = [StubURLProtocol.self]
        client = APIClient(
            configuration: APIConfiguration(baseURL: URL(string: "https://\(host)")!, appVersion: "1.2.3"),
            sessionStore: store,
            transport: URLSessionTransport(configuration: configuration, observer: observer)
        )
        let requests = self.requests
        StubURLProtocol.register(host: host) { request in
            requests.withValue { $0.append(request) }
            return try handler(request)
        }
    }

    deinit {
        StubURLProtocol.unregister(host: host)
    }

    var lastRequest: RecordedRequest? { requests.value.last }
}
