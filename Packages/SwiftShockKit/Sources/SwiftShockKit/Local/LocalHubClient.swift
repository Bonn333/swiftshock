import Foundation
import Logging

/// Talks to a hub's setup portal while the phone is joined to the hub's own Wi-Fi
/// (`OpenShock-XX:XX:XX:XX:XX:XX`, the hub is at `4.3.2.1`). Used to set up Wi-Fi and link the hub to
/// the account with a pair code from `APIClient.pairCode(for:)`.
///
/// - One API for every firmware generation (`LocalHubGeneration`): 1.5.x takes FlatBuffers commands
///   on the WebSocket, newer firmware takes HTTP requests and only pushes events on the WebSocket.
/// - The portal is unauthenticated plain HTTP on an open network. Wi-Fi passwords and pair codes are
///   never logged or stored here, and requests never go through a `NetworkObserver`.
/// - Local shocker commands are deliberately not supported.
public actor LocalHubClient {
    /// The fixed address of a hub's setup network (firmware `CAPTIVE_PORTAL_AP_IP`).
    public static let defaultHost = "4.3.2.1"

    /// Every hub message, including `.ready`. Single consumer.
    public nonisolated let events: AsyncStream<LocalHubEvent>
    /// Set while connected.
    public private(set) var generation: LocalHubGeneration?

    struct Timeouts: Sendable {
        var probe: TimeInterval = 5
        var ready: Duration = .seconds(5)
        var command: TimeInterval = 15
        /// Linking makes the hub call the OpenShock server (DNS, TLS, HTTPS), which takes seconds.
        var link: TimeInterval = 30
    }

    private let host: String
    private let transport: any HTTPTransport
    private let clock: any Clock<Duration>
    private let timeouts: Timeouts
    private let logger: Logger
    private let makeSocket: @Sendable (URL) -> any LocalHubSocket
    private let eventContinuation: AsyncStream<LocalHubEvent>.Continuation

    private var socket: (any LocalHubSocket)?
    private var receiveTask: Task<Void, Never>?
    /// Incremented per socket, so messages and closes from an old socket are ignored.
    private var connectionID = 0
    /// Incremented per `connect()`/`disconnect()`, so a superseded `connect()` stops.
    private var connectAttempt = 0
    private var isReady = false
    private var readyWaiter: CheckedContinuation<LocalHubReady?, Never>?
    private var linkWaiter: CheckedContinuation<LocalHubRejection?, any Error>?

    /// - Parameter host: the hub's address; only change it for a hub reachable elsewhere.
    public init(host: String = LocalHubClient.defaultHost, logger: Logger = Logger(label: "SwiftShockKit.LocalHub")) {
        // A plain transport without observer: requests carry Wi-Fi passwords and pair codes.
        self.init(host: host, transport: URLSessionTransport(), clock: ContinuousClock(), timeouts: Timeouts(), logger: logger) {
            URLSessionLocalHubSocket(url: $0)
        }
    }

    init(
        host: String,
        transport: any HTTPTransport,
        clock: any Clock<Duration>,
        timeouts: Timeouts,
        logger: Logger,
        makeSocket: @escaping @Sendable (URL) -> any LocalHubSocket
    ) {
        self.host = host
        self.transport = transport
        self.clock = clock
        self.timeouts = timeouts
        self.logger = logger
        self.makeSocket = makeSocket
        (events, eventContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
    }

    deinit {
        receiveTask?.cancel()
        eventContinuation.finish()
    }

    // MARK: - Connection

    /// Detects the firmware generation, opens the setup WebSocket and waits for the hub's greeting.
    ///
    /// Newer firmware answers `GET /api/board` with JSON; its WebSocket is tried on port 80, then 81.
    /// Anything else is treated as 1.5.x (WebSocket on port 81). Throws `.notReachable` when nothing
    /// answers and `.unsupportedFirmware` when no greeting arrives.
    @discardableResult
    public func connect() async throws -> LocalHubReady {
        await disconnect()
        connectAttempt += 1
        let attempt = connectAttempt
        let usesHTTP: Bool
        do {
            usesHTTP = try await hasHTTPAPI()
        } catch LocalHubError.timedOut {
            throw LocalHubError.notReachable
        }
        let attempts: [(LocalHubGeneration, Int?)] = usesHTTP ? [(.g3, nil), (.g2, 81)] : [(.g1, 81)]
        for (generation, port) in attempts {
            // A newer connect() or a disconnect() supersedes this one.
            guard attempt == connectAttempt else { throw CancellationError() }
            if let ready = await openSocket(port: port, generation: generation) {
                logger.info("Connected to local hub (\(generation))")
                return ready
            }
        }
        throw LocalHubError.unsupportedFirmware
    }

    /// Closes the WebSocket. Does not emit `.disconnected`.
    public func disconnect() async {
        connectAttempt += 1
        connectionID += 1
        receiveTask?.cancel()
        receiveTask = nil
        let socket = self.socket
        self.socket = nil
        generation = nil
        isReady = false
        resumeReady(nil)
        failLink(LocalHubError.notConnected)
        await socket?.close()
    }

    private func hasHTTPAPI() async throws -> Bool {
        let (data, response) = try await http("GET", "/api/board", timeout: timeouts.probe, checkStatus: false)
        guard response.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["has_predefined_pins"] != nil
    }

    private func openSocket(port: Int?, generation: LocalHubGeneration) async -> LocalHubReady? {
        var components = URLComponents()
        components.scheme = "ws"
        components.host = host
        components.port = port
        components.path = "/ws"
        guard let url = components.url else { return nil }

        connectionID += 1
        let id = connectionID
        let socket = makeSocket(url)
        self.socket = socket
        self.generation = generation
        receiveTask = Task { await self.receiveLoop(socket, id: id, generation: generation) }

        let clock = clock
        let timeout = timeouts.ready
        let timeoutTask = Task {
            do { try await clock.sleep(for: timeout) } catch { return }
            self.resumeReady(nil)
        }
        let ready = await withCheckedContinuation { readyWaiter = $0 }
        timeoutTask.cancel()

        if ready == nil, id == connectionID {
            connectionID += 1
            receiveTask?.cancel()
            receiveTask = nil
            self.socket = nil
            self.generation = nil
            await socket.close()
        }
        return ready
    }

    private func receiveLoop(_ socket: any LocalHubSocket, id: Int, generation: LocalHubGeneration) async {
        while !Task.isCancelled {
            guard let data = try? await socket.receive() else { break }
            handle(data, id: id, generation: generation)
        }
        socketClosed(id: id)
    }

    func handle(_ data: Data, id: Int, generation: LocalHubGeneration) {
        guard id == connectionID else { return }
        let message = generation == .g1 ? LocalProtocolG1.decode(data) : LocalProtocolG2.decode(data)
        switch message {
        case .event(let event):
            if case .ready(let ready) = event {
                isReady = true
                resumeReady(ready)
            }
            eventContinuation.yield(event)
        case .accountLinkResult(let rejection):
            linkWaiter?.resume(returning: rejection)
            linkWaiter = nil
        case .ignored:
            break
        case nil:
            logger.debug("Ignoring an invalid local hub message (\(data.count) bytes)")
        }
    }

    private func socketClosed(id: Int) {
        guard id == connectionID else { return }
        let wasReady = isReady
        isReady = false
        socket = nil
        generation = nil
        resumeReady(nil)
        failLink(LocalHubError.notConnected)
        if wasReady { eventContinuation.yield(.disconnected) }
    }

    private func resumeReady(_ ready: LocalHubReady?) {
        readyWaiter?.resume(returning: ready)
        readyWaiter = nil
    }

    private func failLink(_ error: any Error) {
        linkWaiter?.resume(throwing: error)
        linkWaiter = nil
    }

    // MARK: - Wi-Fi

    /// Starts a scan; results arrive as `.wifiScanStatus` and `.wifiNetworks` events.
    public func startWiFiScan() async throws {
        try await perform(g1: LocalProtocolG1.wifiScan(run: true), "POST", "/api/wifi/scan", query: [("run", "1")])
    }

    public func stopWiFiScan() async throws {
        try await perform(g1: LocalProtocolG1.wifiScan(run: false), "POST", "/api/wifi/scan", query: [("run", "0")])
    }

    /// Saves the network's credentials on the hub and connects to it. Pass `nil` or an empty password
    /// for an open network. Progress arrives as `.wifiNetworks(.saved / .connected, …)` and `.wifiGotIP`.
    /// 1.5.x hubs only accept networks from their last scan and report failures as `.error` events.
    public func joinWiFiNetwork(ssid: String, password: String?) async throws {
        let generation = try requireGeneration()
        try validate(ssid: ssid, generation: generation)
        let password = password ?? ""
        if !password.isEmpty {
            guard password.utf8.count >= 8 else { throw LocalHubError.rejected(.passwordTooShort) }
            guard password.utf8.count <= 63 else { throw LocalHubError.rejected(.passwordTooLong) }
        }
        var form = [("ssid", ssid), ("connect", "1")]
        if !password.isEmpty { form.append(("password", password)) }
        try await perform(g1: LocalProtocolG1.wifiSave(ssid: ssid, password: password), "POST", "/api/wifi/networks", form: form)
    }

    /// Connects to a network the hub already has credentials for.
    public func connectWiFiNetwork(ssid: String) async throws {
        try validate(ssid: ssid, generation: requireGeneration())
        try await perform(g1: LocalProtocolG1.wifiConnect(ssid: ssid), "POST", "/api/wifi/connect", form: [("ssid", ssid)])
    }

    /// Deletes the hub's saved credentials for the network.
    public func forgetWiFiNetwork(ssid: String) async throws {
        try validate(ssid: ssid, generation: requireGeneration())
        try await perform(g1: LocalProtocolG1.wifiForget(ssid: ssid), "DELETE", "/api/wifi/networks", query: [("ssid", ssid)])
    }

    private func validate(ssid: String, generation: LocalHubGeneration) throws {
        guard !ssid.isEmpty else { throw LocalHubError.rejected(.missingSsid) }
        // Newer firmware accepts the full 32 bytes; 1.5.x and 1.6.0-rc.1 stop at 31.
        guard ssid.utf8.count <= (generation == .g3 ? 32 : 31) else { throw LocalHubError.rejected(.invalidSsid) }
    }

    // MARK: - Account and portal

    /// Links the hub to the account with a pair code from `APIClient.pairCode(for:)`. The hub needs
    /// internet access (join Wi-Fi first), so this throws `.rejected(.noInternetConnection)` before that.
    /// Other failures: `.invalidCode` (wrong or expired code), `.rateLimited`, `.requestFailed`, …
    public func linkAccount(pairCode code: String) async throws {
        let generation = try requireGeneration()
        guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw LocalHubError.rejected(.invalidCodeLength)
        }
        guard generation == .g1 else {
            _ = try await http("POST", "/api/account/link", query: [("code", code)], timeout: timeouts.link)
            return
        }
        // 1.5.x answers on the WebSocket with AccountLinkCommandResult. The waiter is set before sending
        // so an answer can never arrive unobserved.
        guard linkWaiter == nil else { throw LocalHubError.rejected(.rateLimited) }
        guard let socket else { throw LocalHubError.notConnected }
        let command = LocalProtocolG1.accountLink(code: code)
        let clock = clock
        let timeout = Duration.seconds(timeouts.link)
        let timeoutTask = Task {
            do { try await clock.sleep(for: timeout) } catch { return }
            self.failLink(LocalHubError.timedOut)
        }
        defer { timeoutTask.cancel() }
        let rejection = try await withCheckedThrowingContinuation { continuation in
            linkWaiter = continuation
            Task {
                do { try await socket.send(command) } catch { self.failLink(LocalHubError.notConnected) }
            }
        }
        if let rejection { throw LocalHubError.rejected(rejection) }
    }

    /// Tells the hub that setup is finished: it closes its setup network once it is online.
    /// 1.5.x hubs have no such command and close it by themselves once connected to the server.
    public func closePortal() async throws {
        guard try requireGeneration() != .g1 else { return }
        _ = try await http("POST", "/api/portal/close", timeout: timeouts.command)
    }

    // MARK: - Transport

    private func requireGeneration() throws -> LocalHubGeneration {
        guard isReady, let generation else { throw LocalHubError.notConnected }
        return generation
    }

    /// Sends a 1.5.x command on the WebSocket, or the HTTP request for newer firmware.
    private func perform(
        g1 command: @autoclosure () -> Data, _ method: String, _ path: String,
        query: [(String, String)] = [], form: [(String, String)]? = nil
    ) async throws {
        if try requireGeneration() == .g1 {
            try await send(command())
        } else {
            _ = try await http(method, path, query: query, form: form, timeout: timeouts.command)
        }
    }

    private func send(_ data: Data) async throws {
        guard let socket else { throw LocalHubError.notConnected }
        do {
            try await socket.send(data)
        } catch {
            throw LocalHubError.notConnected
        }
    }

    /// Never logs the query or body: they can contain a pair code or a Wi-Fi password.
    private func http(
        _ method: String, _ path: String, query: [(String, String)] = [], form: [(String, String)]? = nil,
        timeout: TimeInterval, checkStatus: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.path = path
        if !query.isEmpty { components.percentEncodedQuery = Self.formEncoded(query) }
        guard let url = components.url else { throw LocalHubError.notReachable }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let form {
            request.httpBody = Data(Self.formEncoded(form).utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as URLError where error.code == .timedOut {
            throw LocalHubError.timedOut
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw LocalHubError.notReachable
        }
        logger.debug("Local hub \(method) \(path) -> \(response.statusCode)")
        guard checkStatus, !(200..<300).contains(response.statusCode) else { return (data, response) }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let code = object["error"] as? String {
            throw LocalHubError.rejected(LocalHubRejection(rawValue: code))
        }
        throw LocalHubError.invalidResponse(status: response.statusCode)
    }

    /// `application/x-www-form-urlencoded` with everything but unreserved characters percent-encoded
    /// (the firmware decodes `+` as a space, so a literal `+` must be encoded).
    static func formEncoded(_ pairs: [(String, String)]) -> String {
        // ASCII only: `CharacterSet.alphanumerics` would also let non-ASCII letters through unencoded.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ string: String) -> String {
            string.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        return pairs.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
}
