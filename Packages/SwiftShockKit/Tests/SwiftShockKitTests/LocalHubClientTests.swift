import Clocks
import ConcurrencyExtras
import Foundation
import Logging
import Testing
@testable import SwiftShockKit

/// In-memory `LocalHubSocket`: the test pushes hub messages and reads what the client sent.
final class FakeLocalSocket: LocalHubSocket {
    actor Inbox {
        private var queue: [Data?] = []
        private var waiter: CheckedContinuation<Data?, Never>?
        private var finished = false

        func push(_ data: Data?) {
            if finished { return }
            if data == nil { finished = true }
            if let waiter {
                self.waiter = nil
                waiter.resume(returning: data)
            } else {
                queue.append(data)
            }
        }

        func next() async -> Data? {
            if !queue.isEmpty { return queue.removeFirst() }
            if finished { return nil }
            return await withCheckedContinuation { self.waiter = $0 }
        }
    }

    let sent = LockIsolated<[Data]>([])
    let closed = LockIsolated(false)
    let inbox = Inbox()

    func push(_ data: Data) async { await inbox.push(data) }
    func finish() async { await inbox.push(nil) }

    func send(_ data: Data) async throws { sent.withValue { $0.append(data) } }
    func receive() async throws -> Data? { await inbox.next() }
    func close() async {
        closed.setValue(true)
        await inbox.push(nil)
    }
}

/// Collects every log message (any level) so tests can check that secrets never reach a logger.
struct CapturingLogHandler: LogHandler {
    let messages: LockIsolated<[String]>
    var metadata: Logger.Metadata = [:]
    var logLevel: Logger.Level = .trace

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        messages.withValue { $0.append(event.message.description) }
    }
}

/// A `LocalHubClient` on a unique stub host. Sockets are handed out per port (`nil` = 80).
final class LocalHubHarness: Sendable {
    let host = "\(UUID().uuidString.lowercased()).stub.test"
    let requests = LockIsolated<[RecordedRequest]>([])
    let sockets: [Int?: FakeLocalSocket]
    let socketURLs = LockIsolated<[String]>([])
    let logs = LockIsolated<[String]>([])
    let clock = TestClock()
    let client: LocalHubClient

    init(
        sockets: [Int?: FakeLocalSocket],
        handler: @escaping @Sendable (RecordedRequest) throws -> StubResponse
    ) {
        self.sockets = sockets
        let configuration = URLSessionTransport.makeConfiguration()
        configuration.protocolClasses = [StubURLProtocol.self]
        let logs = self.logs
        let socketURLs = self.socketURLs
        client = LocalHubClient(
            host: host,
            transport: URLSessionTransport(configuration: configuration),
            clock: clock,
            timeouts: .init(),
            logger: Logger(label: "test") { _ in CapturingLogHandler(messages: logs) }
        ) { url in
            socketURLs.withValue { $0.append(url.absoluteString) }
            return sockets[url.port] ?? FakeLocalSocket()
        }
        let requests = self.requests
        StubURLProtocol.register(host: host) { request in
            requests.withValue { $0.append(request) }
            return try handler(request)
        }
    }

    deinit {
        StubURLProtocol.unregister(host: host)
    }

    /// Requests after the `/api/board` probe.
    var commands: [RecordedRequest] { requests.value.filter { $0.url.path != "/api/board" } }
}

/// `/api/board` as newer firmware answers it; everything else 200 with an empty body.
@Sendable func httpHub(_ request: RecordedRequest) -> StubResponse {
    request.url.path == "/api/board" ? .json(#"{"has_predefined_pins":false}"#) : StubResponse(status: 200, headers: [:])
}

/// 1.5.x serves its setup page for unknown paths.
@Sendable func legacyHub(_ request: RecordedRequest) -> StubResponse {
    StubResponse(status: 200, headers: ["Content-Type": "text/html"], body: Data("<html></html>".utf8))
}

@Suite("LocalHubClient")
struct LocalHubClientTests {
    // MARK: Detection

    @Test func detectsG3OnPort80() async throws {
        let socket = FakeLocalSocket()
        await socket.push(G2Messages.ready(linked: true))
        let harness = LocalHubHarness(sockets: [nil: socket], handler: httpHub)
        let ready = try await harness.client.connect()
        #expect(ready.isAccountLinked)
        #expect(await harness.client.generation == .g3)
        #expect(harness.socketURLs.value == ["ws://\(harness.host)/ws"])
    }

    @Test func fallsBackToPort81ForG2() async throws {
        let port80 = FakeLocalSocket()
        await port80.finish() // 1.6.0-rc.1 has no WebSocket on port 80
        let port81 = FakeLocalSocket()
        await port81.push(G2Messages.ready())
        let harness = LocalHubHarness(sockets: [nil: port80, 81: port81], handler: httpHub)
        try await harness.client.connect()
        #expect(await harness.client.generation == .g2)
        #expect(harness.socketURLs.value == ["ws://\(harness.host)/ws", "ws://\(harness.host):81/ws"])
        #expect(port80.closed.value)
    }

    @Test func detectsG1WithoutHTTPAPI() async throws {
        let socket = FakeLocalSocket()
        await socket.push(G1Messages.ready())
        let harness = LocalHubHarness(sockets: [81: socket], handler: legacyHub)
        let ready = try await harness.client.connect()
        #expect(ready.config?.savedNetworks == ["Home"])
        #expect(await harness.client.generation == .g1)
        #expect(harness.socketURLs.value == ["ws://\(harness.host):81/ws"])
    }

    @Test func nothingAnswering() async {
        let harness = LocalHubHarness(sockets: [:]) { _ in throw URLError(.cannotConnectToHost) }
        await #expect(throws: LocalHubError.notReachable) { try await harness.client.connect() }
    }

    @Test func noGreetingIsUnsupported() async {
        let socket = FakeLocalSocket()
        await socket.finish()
        let harness = LocalHubHarness(sockets: [81: socket], handler: legacyHub)
        await #expect(throws: LocalHubError.unsupportedFirmware) { try await harness.client.connect() }
        #expect(await harness.client.generation == nil)
    }

    @Test func silentSocketTimesOut() async throws {
        let socket = FakeLocalSocket() // open, never greets
        let harness = LocalHubHarness(sockets: [81: socket], handler: legacyHub)
        let connect = Task { try await harness.client.connect() }
        await eventually { harness.socketURLs.value.count == 1 }
        await harness.clock.advance(by: .seconds(5))
        await #expect(throws: LocalHubError.unsupportedFirmware) { try await connect.value }
        #expect(socket.closed.value)
    }

    @Test func commandsNeedAConnection() async {
        let harness = LocalHubHarness(sockets: [:], handler: httpHub)
        await #expect(throws: LocalHubError.notConnected) { try await harness.client.startWiFiScan() }
        await #expect(throws: LocalHubError.notConnected) { try await harness.client.linkAccount(pairCode: "123456") }
    }

    // MARK: HTTP firmware (1.6.0-rc.1+)

    func connectedHTTPHub(
        handler: @escaping @Sendable (RecordedRequest) throws -> StubResponse = httpHub
    ) async throws -> (LocalHubHarness, FakeLocalSocket) {
        let socket = FakeLocalSocket()
        await socket.push(G2Messages.ready())
        let harness = LocalHubHarness(sockets: [nil: socket], handler: handler)
        try await harness.client.connect()
        return (harness, socket)
    }

    @Test func httpCommands() async throws {
        let (harness, socket) = try await connectedHTTPHub()
        let client = harness.client
        try await client.startWiFiScan()
        try await client.stopWiFiScan()
        try await client.joinWiFiNetwork(ssid: "Dom + Łódź", password: "hunter22")
        try await client.joinWiFiNetwork(ssid: "Cafe", password: nil)
        try await client.connectWiFiNetwork(ssid: "Home")
        try await client.forgetWiFiNetwork(ssid: "Home")
        try await client.linkAccount(pairCode: "123456")
        try await client.closePortal()

        let calls = harness.commands.map { "\($0.method) \($0.url.path)?\($0.url.query ?? "") \($0.body.map { String(decoding: $0, as: UTF8.self) } ?? "")" }
        #expect(calls == [
            "POST /api/wifi/scan?run=1 ",
            "POST /api/wifi/scan?run=0 ",
            "POST /api/wifi/networks? ssid=Dom%20%2B%20%C5%81%C3%B3d%C5%BA&connect=1&password=hunter22",
            "POST /api/wifi/networks? ssid=Cafe&connect=1",
            "POST /api/wifi/connect? ssid=Home",
            "DELETE /api/wifi/networks?ssid=Home ",
            "POST /api/account/link?code=123456 ",
            "POST /api/portal/close? ",
        ])
        #expect(harness.commands[2].header("Content-Type") == "application/x-www-form-urlencoded")
        #expect(socket.sent.value.isEmpty) // newer firmware takes no WebSocket commands
    }

    @Test func hubErrorCodes() async throws {
        let (harness, _) = try await connectedHTTPHub { request in
            switch request.url.path {
            case "/api/board": return httpHub(request)
            case "/api/account/link": return .json(#"{"error":"InvalidCode"}"#, status: 400)
            case "/api/wifi/scan": return .json(#"{"error":"RateLimited"}"#, status: 429)
            default: return StubResponse(status: 500, headers: [:])
            }
        }
        let client = harness.client
        await #expect(throws: LocalHubError.rejected(.invalidCode)) { try await client.linkAccount(pairCode: "654321") }
        await #expect(throws: LocalHubError.rejected(.rateLimited)) { try await client.startWiFiScan() }
        await #expect(throws: LocalHubError.invalidResponse(status: 500)) { try await client.closePortal() }
        #expect(LocalHubError.rejected(.invalidCode).errorDescription == "The pair code is invalid or expired.")
        #expect(LocalHubRejection(rawValue: "SomethingNew").message == "The hub rejected the request (SomethingNew).")
    }

    @Test func validatesBeforeSending() async throws {
        let (harness, _) = try await connectedHTTPHub()
        let client = harness.client
        await #expect(throws: LocalHubError.rejected(.passwordTooShort)) { try await client.joinWiFiNetwork(ssid: "Home", password: "short") }
        await #expect(throws: LocalHubError.rejected(.passwordTooLong)) {
            try await client.joinWiFiNetwork(ssid: "Home", password: String(repeating: "x", count: 64))
        }
        await #expect(throws: LocalHubError.rejected(.missingSsid)) { try await client.joinWiFiNetwork(ssid: "", password: nil) }
        await #expect(throws: LocalHubError.rejected(.invalidSsid)) { try await client.connectWiFiNetwork(ssid: String(repeating: "s", count: 33)) }
        await #expect(throws: LocalHubError.rejected(.invalidCodeLength)) { try await client.linkAccount(pairCode: "12345") }
        await #expect(throws: LocalHubError.rejected(.invalidCodeLength)) { try await client.linkAccount(pairCode: "12a456") }
        #expect(harness.commands.isEmpty)
        try await client.connectWiFiNetwork(ssid: String(repeating: "s", count: 32)) // 32 bytes is fine on newer firmware
    }

    // MARK: 1.5.x firmware

    func connectedG1Hub() async throws -> (LocalHubHarness, FakeLocalSocket) {
        let socket = FakeLocalSocket()
        await socket.push(G1Messages.ready())
        let harness = LocalHubHarness(sockets: [81: socket], handler: legacyHub)
        try await harness.client.connect()
        return (harness, socket)
    }

    @Test func g1CommandsGoOverTheWebSocket() async throws {
        let (harness, socket) = try await connectedG1Hub()
        let client = harness.client
        try await client.startWiFiScan()
        try await client.joinWiFiNetwork(ssid: "Home", password: "hunter22")
        try await client.connectWiFiNetwork(ssid: "Home")
        try await client.forgetWiFiNetwork(ssid: "Home")
        try await client.closePortal() // no such command on 1.5.x

        let commands = try socket.sent.value.map(G1Messages.command)
        #expect(commands == [
            .init(type: "WifiScanCommand", fields: ["run": "true"]),
            .init(type: "WifiNetworkSaveCommand", fields: ["ssid": "Home", "password": "hunter22", "connect": "true"]),
            .init(type: "WifiNetworkConnectCommand", fields: ["ssid": "Home"]),
            .init(type: "WifiNetworkForgetCommand", fields: ["ssid": "Home"]),
        ])
        #expect(harness.commands.isEmpty)
        await #expect(throws: LocalHubError.rejected(.invalidSsid)) { try await client.connectWiFiNetwork(ssid: String(repeating: "s", count: 32)) }
    }

    @Test func g1LinkWaitsForTheResult() async throws {
        let (harness, socket) = try await connectedG1Hub()
        let link = Task { try await harness.client.linkAccount(pairCode: "123456") }
        await eventually { socket.sent.value.count == 1 }
        #expect(try G1Messages.command(socket.sent.value[0]) == .init(type: "AccountLinkCommand", fields: ["code": "123456"]))
        await socket.push(G1Messages.linkResult(raw: 0))
        try await link.value

        let failing = Task { try await harness.client.linkAccount(pairCode: "000000") }
        await eventually { socket.sent.value.count == 2 }
        await socket.push(G1Messages.linkResult(raw: 4))
        await #expect(throws: LocalHubError.rejected(.invalidCode)) { try await failing.value }
    }

    @Test func g1LinkTimesOutAndFailsOnClose() async throws {
        let (harness, socket) = try await connectedG1Hub()
        let link = Task { try await harness.client.linkAccount(pairCode: "123456") }
        await eventually { socket.sent.value.count == 1 }
        await harness.clock.advance(by: .seconds(30))
        await #expect(throws: LocalHubError.timedOut) { try await link.value }

        let closing = Task { try await harness.client.linkAccount(pairCode: "123456") }
        await eventually { socket.sent.value.count == 2 }
        await socket.finish()
        await #expect(throws: LocalHubError.notConnected) { try await closing.value }
    }

    // MARK: Events and safety

    @Test func eventsThenDisconnect() async throws {
        let (harness, socket) = try await connectedHTTPHub()
        var events = harness.client.events.makeAsyncIterator()
        guard case .ready? = await events.next() else {
            Issue.record("expected ready first")
            return
        }
        await socket.push(G2Messages.gotIP("192.168.1.20"))
        await socket.push(G2Messages.linkStatus(true))
        #expect(await events.next() == .wifiGotIP("192.168.1.20"))
        #expect(await events.next() == .accountLinkStatus(true))
        await socket.finish()
        #expect(await events.next() == .disconnected)
        await #expect(throws: LocalHubError.notConnected) { try await harness.client.startWiFiScan() }
    }

    @Test func secretsNeverReachTheLog() async throws {
        let (http, _) = try await connectedHTTPHub()
        try await http.client.joinWiFiNetwork(ssid: "Home", password: "hunter22-http")
        try await http.client.linkAccount(pairCode: "135791")

        let (g1, socket) = try await connectedG1Hub()
        try await g1.client.joinWiFiNetwork(ssid: "Home", password: "hunter22-g1")
        let link = Task { try await g1.client.linkAccount(pairCode: "246802") }
        await eventually { socket.sent.value.count == 2 }
        await socket.push(G1Messages.linkResult(raw: 0))
        try await link.value

        let logs = (http.logs.value + g1.logs.value).joined(separator: "\n")
        #expect(!logs.isEmpty)
        for secret in ["hunter22-http", "135791", "hunter22-g1", "246802"] {
            #expect(!logs.contains(secret), "\(secret) leaked into the log")
        }
    }

    @Test func networkListMirrorsThePortal() {
        func net(_ ssid: String, _ bssid: String, rssi: Int = -60, saved: Bool = false) -> LocalWiFiNetwork {
            LocalWiFiNetwork(ssid: ssid, bssid: bssid, channel: 1, rssi: rssi, security: .wpa2PSK, isSaved: saved)
        }
        var list = LocalWiFiNetworkList()
        list.apply(.discovered, [net("Home", "A", rssi: -40), net("Home", "B", rssi: -80), net("", "H"), net("Cafe", "C", rssi: -60)])
        #expect(list.sorted.map(\.bssid) == ["A", "C", "B"]) // hidden network skipped
        list.apply(.saved, [net("Home", "00:00:00:00:00:00")])
        #expect(list.sorted.filter(\.isSaved).map(\.bssid) == ["A", "B"])
        list.apply(.lost, [net("Cafe", "C")])
        list.apply(.removed, [net("Home", "A")])
        #expect(list.sorted.map(\.bssid) == ["A", "B"])
        #expect(list.sorted.allSatisfy { !$0.isSaved })
        list.removeAll()
        #expect(list.sorted.isEmpty)
    }
}
