import Foundation
import Logging

/// Static settings of an `APIClient`.
public struct APIConfiguration: Sendable, Hashable {
    /// Production API.
    public static let defaultBaseURL = URL(string: "https://api.openshock.app")!

    /// API root, e.g. `https://api.openshock.app` or a self-hosted `https://host/api`.
    public var baseURL: URL
    /// App version for the `User-Agent` header (`SwiftShock-iOS/<version>`).
    public var appVersion: String

    public init(baseURL: URL = APIConfiguration.defaultBaseURL, appVersion: String) {
        self.baseURL = baseURL
        self.appVersion = appVersion
    }

    /// Shown in the website's session list.
    public var userAgent: String { "SwiftShock-iOS/\(appVersion)" }

    /// `wss://<api>/1/hubs/user`.
    public var userHubURL: URL {
        Self.webSocketURL(baseURL: baseURL, path: "1/hubs/user")
    }

    func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        Self.components(baseURL: baseURL, path: path, query: query).url!
    }

    /// `path` under `baseURL` with `ws`/`wss` instead of `http`/`https`.
    static func webSocketURL(baseURL: URL, path: String, query: [URLQueryItem] = []) -> URL {
        var components = components(baseURL: baseURL, path: path, query: query)
        components.scheme = baseURL.scheme == "http" ? "ws" : "wss"
        return components.url!
    }

    /// `URLComponents` for `path` under `baseURL`. The `.url!` of the callers and the unwrap here are safe:
    /// `baseURL` is an absolute URL (the app only accepts https URLs with a host) and the joined path
    /// always starts with `/`, which `URLComponents.url` requires.
    private static func components(baseURL: URL, path: String, query: [URLQueryItem]) -> URLComponents {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.path = joinedPath(components.path, path)
        if !query.isEmpty { components.queryItems = query }
        return components
    }
}

private func joinedPath(_ base: String, _ path: String) -> String {
    let trimmedBase = base.hasSuffix("/") ? String(base.dropLast()) : base
    let trimmedPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
    return "\(trimmedBase)/\(trimmedPath)"
}

/// REST client for the OpenShock API.
///
/// - Authenticates with the stored `Credential` as a header (never a cookie).
/// - On any 401 with an `Authentication.*` problem it clears the `SessionStore` and emits on
///   `sessionLost`, then throws `OpenShockError.sessionLost`.
/// - Never logs headers, bodies, tokens or passwords.
public final class APIClient: Sendable {
    public let configuration: APIConfiguration
    public let sessionStore: any SessionStore
    /// Emits once each time the server rejects the stored credential. Single consumer (the app model).
    public let sessionLost: AsyncStream<Void>

    private let sessionLostContinuation: AsyncStream<Void>.Continuation
    private let transport: any HTTPTransport
    private let logger: Logger

    public init(
        configuration: APIConfiguration,
        sessionStore: any SessionStore,
        transport: any HTTPTransport = URLSessionTransport(),
        logger: Logger = Logger(label: "SwiftShockKit.API")
    ) {
        self.configuration = configuration
        self.sessionStore = sessionStore
        self.transport = transport
        self.logger = logger
        (sessionLost, sessionLostContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        sessionLostContinuation.finish()
    }

    // MARK: - Request plumbing

    enum Auth {
        case none
        case required
        case optional
    }

    struct Request {
        var method: String
        var path: String
        var query: [URLQueryItem] = []
        var body: Data? = nil
        var auth: Auth = .required
    }

    /// Sends a request and returns the raw body and response for 2xx; throws `OpenShockError` otherwise.
    func send(_ request: Request) async throws -> (Data, HTTPURLResponse) {
        var urlRequest = URLRequest(url: configuration.url(request.path, query: request.query))
        urlRequest.httpMethod = request.method
        urlRequest.setValue(configuration.userAgent, forHTTPHeaderField: "User-Agent")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = request.body {
            urlRequest.httpBody = body
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        var sentCredential: Credential?
        if request.auth != .none {
            let credential = await sessionStore.load()
            if credential == nil, request.auth == .required { throw OpenShockError.notSignedIn }
            if let credential {
                for (name, value) in credential.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
                sentCredential = credential
            }
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(urlRequest)
        } catch let error as OpenShockError {
            throw error
        } catch is CancellationError {
            throw OpenShockError.cancelled
        } catch let error as URLError {
            if error.code == .cancelled { throw OpenShockError.cancelled }
            logger.notice("\(request.method) \(request.path) failed: \(error.code.rawValue)")
            throw OpenShockError.network(error.localizedDescription)
        } catch {
            throw OpenShockError.network(error.localizedDescription)
        }

        logger.debug("\(request.method) \(request.path) -> \(response.statusCode)")
        guard (200..<300).contains(response.statusCode) else {
            throw await failure(status: response.statusCode, data: data, response: response, sentCredential: sentCredential)
        }
        return (data, response)
    }

    private func failure(status: Int, data: Data, response: HTTPURLResponse, sentCredential: Credential?) async -> OpenShockError {
        let problem = try? JSONDecoder.openShock().decode(ProblemDetails.self, from: data)
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Self.parseRetryAfter)
        let error = OpenShockError.from(status: status, problem: problem, retryAfter: retryAfter)
        if error.isSessionLost, let sentCredential {
            // Only drop the credential we actually sent (a newer login may have replaced it meanwhile).
            if await sessionStore.load() == sentCredential {
                try? await sessionStore.clear()
            }
            sessionLostContinuation.yield()
        }
        if !error.isSessionLost { logger.info("Request failed: \(problem?.type ?? "HTTP \(status)")") }
        return error
    }

    /// `Retry-After` as seconds or an HTTP date.
    static func parseRetryAfter(_ value: String) -> TimeInterval? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let seconds = TimeInterval(trimmed) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: trimmed).map { max(0, $0.timeIntervalSinceNow) }
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder.openShock().decode(T.self, from: data)
        } catch {
            logger.error("Decoding \(T.self) failed: \(error)")
            throw OpenShockError.decoding(String(describing: T.self))
        }
    }

    func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder.openShock().encode(value)
    }

    /// GET a legacy (`{message, data}`) or bare payload.
    func get<T: Decodable & Sendable>(_ path: String, query: [URLQueryItem] = [], auth: Auth = .required) async throws -> T {
        let (data, _) = try await send(Request(method: "GET", path: path, query: query, auth: auth))
        return try decode(EnvelopeOrBare<T>.self, from: data).value
    }
}
