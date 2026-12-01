import Clocks
import ConcurrencyExtras
import Foundation
import Logging
import Tagged
import Testing
@testable import SwiftShockKit

/// In-memory `LiveSocket`: the test pushes server messages and reads what the client sent.
final class FakeLiveSocket: LiveSocket {
    /// FIFO of server messages; `nil` entry = closed.
    actor Inbox {
        private var queue: [String?] = []
        private var waiter: CheckedContinuation<String?, Never>?
        private var finished = false

        func push(_ text: String?) {
            if finished { return }
            if text == nil { finished = true }
            if let waiter {
                self.waiter = nil
                waiter.resume(returning: text)
            } else {
                queue.append(text)
            }
        }

        func next() async -> String? {
            if !queue.isEmpty { return queue.removeFirst() }
            if finished { return nil }
            return await withCheckedContinuation { self.waiter = $0 }
        }
    }

    let sent = LockIsolated<[String]>([])
    let closed = LockIsolated(false)
    let inbox = Inbox()
    private let pending = LockIsolated<[Task<Void, Never>]>([])

    /// Enqueues in order (each push waits for the previous one).
    func push(_ text: String) { enqueue(text) }
    func finish() { enqueue(nil) }

    private func enqueue(_ text: String?) {
        pending.withValue { tasks in
            let previous = tasks.last
            let inbox = self.inbox
            tasks.append(Task {
                await previous?.value
                await inbox.push(text)
            })
        }
    }

    func send(_ text: String) async throws { sent.withValue { $0.append(text) } }

    func receive() async throws -> String? { await inbox.next() }

    func close() async {
        closed.setValue(true)
        await inbox.push(nil)
    }

    /// Sent messages parsed as JSON objects.
    var sentJSON: [[String: Any]] {
        sent.value.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
}

@Suite("LiveGatewayClient")
struct LiveGatewayClientTests {
    let hub = HubID(wireString: "0f6c1b2a-1111-4c3d-8e9f-000000000001")!
    let shockerA = ShockerID(wireString: "0f6c1b2a-2222-4c3d-8e9f-000000000001")!
    let shockerB = ShockerID(wireString: "0f6c1b2a-2222-4c3d-8e9f-000000000002")!
    let gateway = LiveGatewayInfo(host: "gw.test", country: "DE")

    func makeClient(socket: FakeLiveSocket, clock: some Clock<Duration>) -> LiveGatewayClient {
        LiveGatewayClient(hub: hub, gateway: gateway, requestedTPS: 10, clock: clock, logger: Logger(label: "test")) { socket }
    }

    /// Connects with the gateway's real greeting (TPS then DeviceConnected).
    func connected(_ socket: FakeLiveSocket, clock: TestClock<Duration>) async throws -> LiveGatewayClient {
        let client = makeClient(socket: socket, clock: clock)
        socket.push(#"{"ResponseType":"TPS","Data":{"Client":10}}"#)
        socket.push(#"{"ResponseType":"DeviceConnected","Data":null}"#)
        try await client.connect()
        await eventually { await client.state == .connected }
        return client
    }

    @Test func greetingConnects() async throws {
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: TestClock())
        #expect(await client.tps == 10)
        var events = client.events.makeAsyncIterator()
        #expect(await events.next() == .state(.connecting))
        #expect(await events.next() == .tps(10))
        #expect(await events.next() == .state(.connected))
    }

    @Test func framesOnlyWhileHeld() async throws {
        let clock = TestClock()
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: clock)

        await clock.advance(by: .milliseconds(100))
        #expect(socket.sent.value.isEmpty) // nothing held

        await client.hold(shockerA, intensity: 55, type: .vibrate)
        await clock.advance(by: .milliseconds(100))
        await eventually { socket.sent.value.count == 1 }
        #expect(socket.sent.value[0] ==
            #"{"Data":{"Intensity":55,"Shocker":"0f6c1b2a-2222-4c3d-8e9f-000000000001","Type":"Vibrate"},"RequestType":"Frame"}"#)

        await client.hold(shockerA, intensity: 80, type: .shock, maxIntensity: 40) // share limit
        await clock.advance(by: .milliseconds(100))
        await eventually { socket.sent.value.count == 2 }
        let second = try #require(socket.sentJSON.last?["Data"] as? [String: Any])
        #expect(second["Intensity"] as? Int == 40)
        #expect(second["Type"] as? String == "Shock")

        await client.release(shockerA) // immediate zero frame
        #expect(socket.sent.value.count == 3)
        let zero = try #require(socket.sentJSON.last?["Data"] as? [String: Any])
        #expect(zero["Intensity"] as? Int == 0)
        #expect(zero["Type"] as? String == "Shock")

        await clock.advance(by: .milliseconds(300))
        try await Task.sleep(for: .milliseconds(20))
        #expect(socket.sent.value.count == 3) // no frames after release
    }

    @Test func bulkFrameForSeveralShockers() async throws {
        let clock = TestClock()
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: clock)
        await client.hold(shockerA, intensity: 10, type: .vibrate)
        await client.hold(shockerB, intensity: 20, type: .sound)
        await clock.advance(by: .milliseconds(100))
        await eventually { socket.sent.value.count == 1 }
        let message = try #require(socket.sentJSON.first)
        #expect(message["RequestType"] as? String == "BulkFrame")
        let frames = try #require(message["Data"] as? [[String: Any]])
        #expect(frames.map { $0["Intensity"] as? Int } == [10, 20])

        await client.stopAll()
        let stop = try #require(socket.sentJSON.last)
        #expect(stop["RequestType"] as? String == "BulkFrame")
        #expect((stop["Data"] as? [[String: Any]])?.allSatisfy { $0["Intensity"] as? Int == 0 } == true)
        #expect(await client.heldShockers.isEmpty)
    }

    @Test func answersPingWithNonNullData() async throws {
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: TestClock())
        socket.push(#"{"ResponseType":"Ping","Data":{"Timestamp":1791921600123}}"#)
        await eventually { !socket.sent.value.isEmpty }
        #expect(socket.sent.value[0] == #"{"Data":{"Timestamp":1791921600123},"RequestType":"Pong"}"#)

        socket.push(#"{"ResponseType":"LatencyAnnounce","Data":{"DeviceLatency":0,"OwnLatency":42}}"#)
        await eventually { await client.latencyMs == 42 }
    }

    @Test func pongWithoutTimestampStillHasData() throws {
        #expect(try LiveRequest.pong(timestamp: nil) == #"{"Data":{"Timestamp":0},"RequestType":"Pong"}"#)
    }

    @Test func rejectionsBecomeEvents() async throws {
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: TestClock())
        var events = client.events.makeAsyncIterator()
        _ = await events.next(); _ = await events.next(); _ = await events.next() // connecting, tps, connected
        socket.push(#"{"ResponseType":"ShockerPaused","Data":null}"#)
        socket.push(#"{"ResponseType":"ShockerExclusive","Data":"2026-10-13T20:00:05.5+00:00"}"#)
        socket.push(#"{"ResponseType":"TokenPaused"}"#)
        #expect(await events.next() == .rejected(.shockerPaused))
        let exclusive = await events.next()
        guard case .rejected(.shockerExclusive(let until))? = exclusive else {
            Issue.record("expected shockerExclusive, got \(String(describing: exclusive))")
            return
        }
        #expect(until?.timeIntervalSince1970 == 1_791_921_605.5)
        #expect(await events.next() == .rejected(.tokenPaused))
    }

    @Test func tpsFromServerChangesTickInterval() async throws {
        let clock = TestClock()
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: clock)
        socket.push(#"{"ResponseType":"TPS","Data":{"Client":5}}"#)
        await eventually { await client.tps == 5 }
        await client.hold(shockerA, intensity: 30, type: .vibrate)
        await clock.advance(by: .milliseconds(100))
        try await Task.sleep(for: .milliseconds(20))
        #expect(socket.sent.value.isEmpty)
        await clock.advance(by: .milliseconds(100))
        await eventually { socket.sent.value.count == 1 }
    }

    @Test func hubDisconnectClosesAndStopsFrames() async throws {
        let clock = TestClock()
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: clock)
        await client.hold(shockerA, intensity: 30, type: .vibrate)
        socket.push(#"{"ResponseType":"DeviceNotConnected","Data":null}"#)
        socket.finish() // the gateway then closes the socket
        await eventually {
            if case .closed = await client.state { return true }
            return false
        }
        #expect(await client.state == .closed(reason: "The hub disconnected."))
        #expect(await client.heldShockers.isEmpty)
        #expect(socket.closed.value)
    }

    @Test func connectFailsWhenGatewayRejectsUpgrade() async {
        let socket = FakeLiveSocket()
        socket.finish() // upgrade rejected: socket closes without a message
        let client = makeClient(socket: socket, clock: TestClock())
        await #expect(throws: OpenShockError.self) { try await client.connect() }
        if case .closed = await client.state {} else { Issue.record("expected closed") }
    }

    @Test func connectTimesOut() async throws {
        let clock = TestClock()
        let socket = FakeLiveSocket()
        let client = makeClient(socket: socket, clock: clock)
        let task = Task { try await client.connect(timeout: .seconds(10)) }
        await eventually { await client.state == .connecting }
        await clock.advance(by: .seconds(10))
        await #expect(throws: OpenShockError.self) { try await task.value }
        #expect(socket.closed.value)
    }

    @Test func disconnectReleasesHeldShockers() async throws {
        let socket = FakeLiveSocket()
        let client = try await connected(socket, clock: TestClock())
        await client.hold(shockerA, intensity: 70, type: .shock)
        await client.disconnect()
        let last = try #require(socket.sentJSON.last?["Data"] as? [String: Any])
        #expect(last["Intensity"] as? Int == 0)
        #expect(socket.closed.value)
        #expect(await client.state == .closed(reason: nil))
    }

    @Test func serverMessageCasingIsTolerated() async throws {
        let response = try JSONDecoder().decode(LiveResponse.self, from: Data(#"{"responseType":"Ping","data":{"timestamp":5}}"#.utf8))
        #expect(response.type == .ping)
        #expect(response.field("Timestamp") == .number(5))
        let numeric = try JSONDecoder().decode(LiveResponse.self, from: Data(#"{"ResponseType":1001,"Data":{}}"#.utf8))
        #expect(numeric.type == .latencyAnnounce)
    }
}
