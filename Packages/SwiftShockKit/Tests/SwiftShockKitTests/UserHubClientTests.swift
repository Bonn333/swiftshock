import Clocks
import ConcurrencyExtras
import Foundation
import Logging
import Tagged
import Testing
@testable import SwiftShockKit

/// In-memory `UserHubTransport`.
final class FakeHubTransport: UserHubTransport {
    let failuresBeforeSuccess: Int
    let starts = LockIsolated(0)
    let stops = LockIsolated(0)
    let handlers = LockIsolated<UserHubHandlers?>(nil)
    let sentControls = LockIsolated<[([HubControlWire], String?)]>([])
    let sentEmergencyStops = LockIsolated<[String]>([])

    init(failuresBeforeSuccess: Int = 0) {
        self.failuresBeforeSuccess = failuresBeforeSuccess
    }

    func start(handlers: UserHubHandlers) async throws {
        let attempt = starts.withValue { $0 += 1; return $0 }
        if attempt <= failuresBeforeSuccess { throw URLError(.cannotConnectToHost) }
        self.handlers.setValue(handlers)
    }

    func stop() async { stops.withValue { $0 += 1 } }

    func controlV2(_ shocks: [HubControlWire], customName: String?) async throws {
        sentControls.withValue { $0.append((shocks, customName)) }
    }

    func emergencyStop(hub: String) async throws {
        sentEmergencyStops.withValue { $0.append(hub) }
    }

    let sentCaptivePortals = LockIsolated<[String]>([])

    func captivePortal(hub: String, enabled: Bool) async throws {
        sentCaptivePortals.withValue { $0.append("\(hub)=\(enabled)") }
    }
}

/// Polls `condition` until true (real time, max ~2 s).
func eventually(_ condition: @Sendable () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<400 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("Condition not met in time", sourceLocation: sourceLocation)
}

@Suite("UserHubClient")
struct UserHubClientTests {
    let url = URL(string: "wss://api.example.test/1/hubs/user")!
    let hubA = "0f6c1b2a-1111-4c3d-8e9f-000000000001"

    func makeClient(transport: FakeHubTransport, clock: some Clock<Duration> = ImmediateClock()) -> UserHubClient {
        UserHubClient(url: url, clock: clock, logger: Logger(label: "test")) { _, _ in transport }
    }

    @Test func connectsAndPublishesEvents() async throws {
        let transport = FakeHubTransport()
        let client = makeClient(transport: transport)
        var states = client.connectionStates.makeAsyncIterator()
        await client.connect(credential: .session("s"))
        #expect(await states.next() == .connecting)
        #expect(await states.next() == .connected)

        let handlers = try #require(transport.handlers.value)
        await handlers.welcome("conn-1")
        #expect(await client.connectionID == "conn-1")

        await handlers.deviceStatus([DeviceOnlineStateWire(device: hubA, online: true, firmwareVersion: "1.4.0")])
        var statuses = client.deviceStatuses.makeAsyncIterator()
        let status = try #require(await statuses.next())
        #expect(status == [DeviceStatus(hub: HubID(wireString: hubA)!, isOnline: true, firmwareVersion: "1.4.0")])

        await handlers.deviceUpdate(hubA, 2)
        var updates = client.deviceUpdates.makeAsyncIterator()
        #expect(await updates.next() == DeviceUpdate(hub: HubID(wireString: hubA)!, kind: .shockerUpdated))
    }

    @Test func logEventFromRecordedFrame() async throws {
        // Arguments of a recorded `Log` invocation, decoded the way the SignalR library does it.
        let frame = #"""
        {"type":1,"target":"Log","arguments":[
          {"id":"6a2b7c1e-0d5f-4a8e-9b3c-2f1e0d9c8b7a","name":"Alice","image":"https://www.gravatar.com/avatar/abc","customName":null,"connectionId":"conn-9","additionalItems":{}},
          [{"shocker":{"id":"0f6c1b2a-2222-4c3d-8e9f-000000000001","name":"Collar"},"type":2,"intensity":25,"duration":1000,"executedAt":"2026-10-13T20:00:00.1234567Z"}]
        ]}
        """#
        let object = try #require(try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
        let arguments = try #require(object["arguments"] as? [Any])
        let decoder = JSONDecoder() // the library uses a plain decoder
        let sender = try decoder.decode(ControlLogSenderWire.self, from: JSONSerialization.data(withJSONObject: arguments[0]))
        let logs = try decoder.decode([ControlLogWire].self, from: JSONSerialization.data(withJSONObject: arguments[1]))

        let transport = FakeHubTransport()
        let client = makeClient(transport: transport)
        await client.connect(credential: .session("s"))
        await eventually { transport.handlers.value != nil }
        await transport.handlers.value?.log(sender, logs)

        var events = client.controlLogs.makeAsyncIterator()
        let event = try #require(await events.next())
        #expect(event.sender.name == "Alice")
        #expect(event.senderConnectionID == "conn-9")
        let log = try #require(event.logs.first)
        #expect(log.type == .vibrate)
        #expect(log.intensity == 25)
        #expect(log.duration == 1000)
        #expect(abs(log.executedAt.timeIntervalSince1970 - 1_791_921_600.1234567) < 0.000_001)
    }

    @Test func primitiveArgumentsAreParsedDefensively() {
        #expect(hubInt(NSNumber(value: 3)) == 3)
        #expect(hubInt(3) == 3)
        #expect(hubInt("4") == 4)
        #expect(hubInt(2.0) == 2)
        #expect(hubInt([1]) == nil)
        #expect(hubString("x") == "x")
    }

    @Test func controlSendsIntegerTypesAndClampedValues() async throws {
        let transport = FakeHubTransport()
        let client = makeClient(transport: transport)
        await client.connect(credential: .session("s"))
        await eventually { await client.state == .connected }

        let shocker = ShockerID(wireString: "0f6c1b2a-2222-4c3d-8e9f-000000000001")!
        try await client.control([
            ControlCommand(shocker: shocker, type: .shock, intensity: 120, durationMs: 50),
            .stop(shocker),
        ], customName: "Remote")
        let (shocks, name) = try #require(transport.sentControls.value.first)
        #expect(name == "Remote")
        #expect(shocks == [
            HubControlWire(ControlCommand(shocker: shocker, type: .shock, intensity: 100, durationMs: 300)),
            HubControlWire(.stop(shocker)),
        ])
        #expect(shocks.map(\.type) == [1, 0])

        // Encoded JSON is what the hub expects (camelCase, numeric type).
        let json = String(decoding: try JSONEncoder.openShock().encode(shocks[0]), as: UTF8.self)
        #expect(json == #"{"duration":300,"exclusive":false,"id":"0f6c1b2a-2222-4c3d-8e9f-000000000001","intensity":100,"type":1}"#)
    }

    @Test func controlWhileDisconnectedThrows() async {
        let client = makeClient(transport: FakeHubTransport())
        await #expect(throws: OpenShockError.realtimeNotConnected) {
            try await client.control([.stop(ShockerID(rawValue: UUID()))])
        }
    }

    @Test func emergencyStopNeedsSession() async throws {
        let transport = FakeHubTransport()
        let client = makeClient(transport: transport)
        await client.connect(credential: .apiToken("t"))
        await eventually { await client.state == .connected }
        await #expect(throws: OpenShockError.sessionRequired) {
            try await client.emergencyStop(hub: HubID(wireString: self.hubA)!)
        }

        await client.connect(credential: .session("s"))
        await eventually { await client.state == .connected && transport.starts.value == 2 }
        try await client.emergencyStop(hub: HubID(wireString: hubA)!)
        #expect(transport.sentEmergencyStops.value == [hubA])
    }

    @Test func captivePortalNeedsSession() async throws {
        let transport = FakeHubTransport()
        let client = makeClient(transport: transport)
        let hub = HubID(wireString: hubA)!
        await #expect(throws: OpenShockError.sessionRequired) { try await client.captivePortal(hub: hub, enabled: true) }

        await client.connect(credential: .apiToken("t"))
        await eventually { await client.state == .connected }
        await #expect(throws: OpenShockError.sessionRequired) { try await client.captivePortal(hub: hub, enabled: true) }

        await client.connect(credential: .session("s"))
        await eventually { await client.state == .connected && transport.starts.value == 2 }
        try await client.captivePortal(hub: hub, enabled: true)
        try await client.captivePortal(hub: hub, enabled: false)
        #expect(transport.sentCaptivePortals.value == ["\(hubA)=true", "\(hubA)=false"])
    }

    @Test func retriesWithBackoffUntilConnected() async throws {
        let clock = TestClock()
        let transport = FakeHubTransport(failuresBeforeSuccess: 3)
        let client = makeClient(transport: transport, clock: clock)
        await client.connect(credential: .session("s"))

        // Attempt 1 fails; delay 0 → attempt 2 fails; then 1 s → attempt 3 fails; then 2 s → attempt 4 succeeds.
        await eventually { transport.starts.value == 2 }
        #expect(await client.state == .reconnecting)
        await clock.advance(by: .milliseconds(999))
        #expect(transport.starts.value == 2)
        await clock.advance(by: .milliseconds(1))
        await eventually { transport.starts.value == 3 }
        await clock.advance(by: .seconds(2))
        await eventually { await client.state == .connected }
        #expect(transport.starts.value == 4)
    }

    @Test func reconnectsAfterLibraryGivesUp() async throws {
        let transport = FakeHubTransport()
        let client = makeClient(transport: transport)
        await client.connect(credential: .session("s"))
        await eventually { await client.state == .connected }
        await transport.handlers.value?.welcome("c1")

        await transport.handlers.value?.reconnecting()
        #expect(await client.state == .reconnecting)
        #expect(await client.connectionID == nil)
        await transport.handlers.value?.reconnected()
        #expect(await client.state == .connected)

        await transport.handlers.value?.closed(nil)
        await eventually { transport.starts.value == 2 }
        await eventually { await client.state == .connected }
    }

    @Test func disconnectStops() async {
        let transport = FakeHubTransport()
        let client = makeClient(transport: transport)
        await client.connect(credential: .session("s"))
        await eventually { await client.state == .connected }
        await client.disconnect()
        #expect(await client.state == .disconnected)
        await eventually { transport.stops.value >= 1 }
    }

    @Test func productionURL() {
        #expect(APIConfiguration(appVersion: "1").userHubURL.absoluteString == "wss://api.openshock.app/1/hubs/user")
    }
}
