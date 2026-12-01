import Foundation

/// A text WebSocket. Abstracted so `LiveGatewayClient` can be tested without a gateway.
protocol LiveSocket: Sendable {
    func send(_ text: String) async throws
    /// Next text message; `nil` when the socket closed normally.
    func receive() async throws -> String?
    func close() async
}

/// `URLSessionWebSocketTask` implementation.
final class URLSessionLiveSocket: LiveSocket, Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(url: URL, headers: [String: String], userAgent: String) {
        let configuration = URLSessionTransport.makeConfiguration()
        session = URLSession(configuration: configuration)
        var request = URLRequest(url: url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 512_000 // gateway limit (JsonWebSocketUtils.cs:13)
        task.resume()
    }

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func receive() async throws -> String? {
        do {
            switch try await task.receive() {
            case .string(let text): return text
            case .data(let data): return String(decoding: data, as: UTF8.self)
            @unknown default: return nil
            }
        } catch {
            if task.closeCode != .invalid { return nil } // closed by the gateway
            throw error
        }
    }

    func close() async {
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }
}
