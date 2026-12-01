import Foundation

/// A binary WebSocket to the hub's setup portal. Abstracted so `LocalHubClient` can be tested without a hub.
protocol LocalHubSocket: Sendable {
    func send(_ data: Data) async throws
    /// Next binary message; `nil` when the socket closed.
    func receive() async throws -> Data?
    func close() async
}

/// `URLSessionWebSocketTask` implementation. Offers the `flatbuffers` subprotocol, which the firmware's
/// WebSocket servers require (`CaptivePortalInstance.cpp`: `supported_subprotocol = "flatbuffers"`).
final class URLSessionLocalHubSocket: LocalHubSocket, Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(url: URL) {
        session = URLSession(configuration: URLSessionTransport.makeConfiguration())
        task = session.webSocketTask(with: url, protocols: ["flatbuffers"])
        task.maximumMessageSize = 64 * 1024 // hub messages are a few hundred bytes
        task.resume()
    }

    func send(_ data: Data) async throws {
        try await task.send(.data(data))
    }

    func receive() async throws -> Data? {
        while true {
            do {
                switch try await task.receive() {
                case .data(let data): return data
                case .string: continue // the hub only sends binary FlatBuffers
                @unknown default: return nil
                }
            } catch {
                if task.closeCode != .invalid { return nil } // closed by the hub
                throw error
            }
        }
    }

    func close() async {
        task.cancel(with: .normalClosure, reason: nil)
        session.finishTasksAndInvalidate()
    }
}
