import Foundation

/// One finished HTTP exchange, ALREADY REDACTED by the Kit (see `NetworkRedactor`).
/// Safe to hand to a logger such as Pulse's `LoggerStore.storeRequest(...)`.
public struct NetworkLogRecord: Sendable {
    public var id: UUID
    /// Copy of the request with secret headers replaced and sensitive bodies removed.
    public var request: URLRequest
    /// Copy of the response with secret headers (e.g. `Set-Cookie`) replaced. `nil` on transport errors.
    public var response: HTTPURLResponse?
    public var responseBody: Data?
    /// Transport error (not HTTP status errors), if any.
    public var error: URLError?
    public var errorDescription: String?
    public var startDate: Date
    public var duration: TimeInterval
    /// Timing metrics collected by URLSession.
    public var metrics: URLSessionTaskMetrics?
}

/// Receives every request made through `URLSessionTransport`. Called after completion,
/// on an arbitrary task; must not block.
public protocol NetworkObserver: Sendable {
    func record(_ record: NetworkLogRecord)
}

/// Strips secrets before anything leaves the Kit.
public enum NetworkRedactor {
    public static let placeholder = "<redacted>"

    /// Header names (lowercased) whose values are always replaced.
    public static let sensitiveHeaders: Set<String> = [
        "openshocksession", "openshocktoken", "open-shock-token", "shocklinktoken",
        "cookie", "set-cookie", "authorization", "x-openshock-automation-token", "devicetoken", "device-token",
    ]

    /// JSON keys (lowercased) whose values are replaced anywhere in a request or response body.
    public static let sensitiveKeys: Set<String> = [
        "password", "oldpassword", "newpassword", "currentpassword", "turnstileresponse",
        "token", "secret", "secrets", "sessiontoken", "apitoken",
    ]

    /// Path suffixes whose REQUEST body is dropped completely (credentials, password flows).
    static let sensitiveRequestPaths: [String] = [
        "/account/login", "/account/signup", "/account/password", "/account/password-reset",
        "/account/reset-password", "/account/email-change", "/signup-finalize", "/tokens/report",
    ]

    public static func isSensitiveHeader(_ name: String) -> Bool {
        sensitiveHeaders.contains(name.lowercased())
    }

    public static func redactHeaders(_ headers: [String: String]) -> [String: String] {
        headers.reduce(into: [:]) { result, pair in
            result[pair.key] = isSensitiveHeader(pair.key) ? placeholder : pair.value
        }
    }

    public static func redact(_ request: URLRequest) -> URLRequest {
        var copy = request
        for (name, _) in request.allHTTPHeaderFields ?? [:] where isSensitiveHeader(name) {
            copy.setValue(placeholder, forHTTPHeaderField: name)
        }
        copy.httpBody = redactRequestBody(request.httpBody, url: request.url, method: request.httpMethod)
        return copy
    }

    public static func redactRequestBody(_ body: Data?, url: URL?, method: String?) -> Data? {
        guard let body, !body.isEmpty else { return body }
        let path = url?.path.lowercased() ?? ""
        if sensitiveRequestPaths.contains(where: { path.hasSuffix($0) }) {
            return Data(placeholder.utf8)
        }
        return redactJSON(body)
    }

    public static func redact(_ response: HTTPURLResponse) -> HTTPURLResponse {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String else { continue }
            headers[name] = isSensitiveHeader(name) ? placeholder : "\(value)"
        }
        return HTTPURLResponse(url: response.url ?? URL(string: "about:blank")!, statusCode: response.statusCode,
                               httpVersion: "HTTP/1.1", headerFields: headers) ?? response
    }

    public static func redactResponseBody(_ body: Data?, url: URL?, method: String?) -> Data? {
        guard let body, !body.isEmpty else { return body }
        // PUT /1/devices/{id} returns a new hub token as a bare string.
        if method?.uppercased() == "PUT", let path = url?.path.lowercased(), path.contains("/devices/") {
            return Data(placeholder.utf8)
        }
        return redactJSON(body)
    }

    /// Replaces the values of `sensitiveKeys` anywhere in a JSON document. Non-JSON data is returned as is.
    public static func redactJSON(_ data: Data) -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return data }
        guard containsSensitiveKey(object) else { return data }
        let cleaned = scrub(object)
        return (try? JSONSerialization.data(withJSONObject: cleaned, options: [.sortedKeys, .fragmentsAllowed])) ?? Data(placeholder.utf8)
    }

    private static func containsSensitiveKey(_ value: Any) -> Bool {
        if let dict = value as? [String: Any] {
            return dict.contains { sensitiveKeys.contains($0.key.lowercased()) || containsSensitiveKey($0.value) }
        }
        if let array = value as? [Any] { return array.contains(where: containsSensitiveKey) }
        return false
    }

    private static func scrub(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, inner) in dict {
                result[key] = sensitiveKeys.contains(key.lowercased()) ? placeholder : scrub(inner)
            }
            return result
        }
        if let array = value as? [Any] { return array.map(scrub) }
        return value
    }
}
