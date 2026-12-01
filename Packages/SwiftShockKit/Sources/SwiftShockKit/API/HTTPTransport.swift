import Foundation

/// Sends one HTTP request. The default implementation wraps `URLSession`.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `URLSession`-based transport that never stores cookies or caches responses.
///
/// Authentication is sent explicitly as a header (`OpenShockSession`/`OpenShockToken`), so the
/// cookie jar is disabled to avoid sending a stale cookie next to the header.
///
/// An optional `NetworkObserver` receives a REDACTED copy of every exchange (for Pulse).
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession
    private let observer: (any NetworkObserver)?

    /// Default configuration: ephemeral, no cookies, no cache, 30 s timeout.
    public static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        return configuration
    }

    public init(configuration: URLSessionConfiguration = URLSessionTransport.makeConfiguration(), observer: (any NetworkObserver)? = nil) {
        session = URLSession(configuration: configuration)
        self.observer = observer
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let id = UUID()
        let start = Date()
        let metricsCollector = observer == nil ? nil : MetricsCollector()
        /// Sends a redacted record with the task metrics to the observer (built only when there is one).
        func report(_ makeRecord: () -> NetworkLogRecord) {
            guard let observer else { return }
            var record = makeRecord()
            record.metrics = metricsCollector?.metrics
            observer.record(record)
        }
        do {
            let (data, response) = try await session.data(for: request, delegate: metricsCollector)
            guard let http = response as? HTTPURLResponse else { throw OpenShockError.invalidResponse }
            report {
                NetworkLogRecord(
                    id: id,
                    request: NetworkRedactor.redact(request),
                    response: NetworkRedactor.redact(http),
                    responseBody: NetworkRedactor.redactResponseBody(data, url: request.url, method: request.httpMethod),
                    error: nil, errorDescription: nil,
                    startDate: start, duration: Date().timeIntervalSince(start))
            }
            return (data, http)
        } catch {
            report {
                NetworkLogRecord(
                    id: id,
                    request: NetworkRedactor.redact(request),
                    response: nil, responseBody: nil,
                    error: error as? URLError, errorDescription: error.localizedDescription,
                    startDate: start, duration: Date().timeIntervalSince(start))
            }
            throw error
        }
    }
}

/// Captures `URLSessionTaskMetrics` for one task.
private final class MetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var collected: URLSessionTaskMetrics?

    var metrics: URLSessionTaskMetrics? {
        lock.lock(); defer { lock.unlock() }
        return collected
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock(); defer { lock.unlock() }
        collected = metrics
    }
}
