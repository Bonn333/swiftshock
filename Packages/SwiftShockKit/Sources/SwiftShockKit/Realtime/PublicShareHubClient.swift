import Foundation
import Logging
import SignalRClient
import Tagged

/// Callbacks from a public-share hub transport.
struct PublicShareHubHandlers: Sendable {
    /// `Welcome(AuthType)`: 0 = Authenticated, 1 = Guest.
    var welcome: @Sendable (Int?) async -> Void
    var reconnecting: @Sendable () async -> Void
    var reconnected: @Sendable () async -> Void
    var closed: @Sendable () async -> Void
}

/// One SignalR connection to `/1/hubs/share/link/{id}` (abstracted for tests).
protocol PublicShareHubTransport: Sendable {
    func start(handlers: PublicShareHubHandlers) async throws
    func stop() async
    func control(_ shocks: [HubControlWire]) async throws
}

final class SignalRPublicShareHubTransport: PublicShareHubTransport {
    private let connection: HubConnection

    init(url: URL, headers: [String: String], retryDelays: [TimeInterval], logger: Logger) {
        var options = HttpConnectionOptions()
        options.transport = .webSockets
        options.skipNegotiation = true // WebSockets only (API/Program.cs:154)
        options.headers = headers
        options.logMessageContent = false
        options.logHandler = SignalRLogBridge(logger: logger)
        options.logLevel = .warning
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if components.scheme == "wss" { components.scheme = "https" }
        if components.scheme == "ws" { components.scheme = "http" }
        connection = HubConnectionBuilder()
            .withUrl(url: components.url!.absoluteString, options: options)
            .withAutomaticReconnect(retryDelays: retryDelays)
            .withLogLevel(logLevel: .warning)
            .withLogHandler(logHandler: SignalRLogBridge(logger: logger))
            .build()
    }

    func start(handlers: PublicShareHubHandlers) async throws {
        await connection.on("Welcome") { (authType: Any) in await handlers.welcome(hubInt(authType)) }
        await connection.onReconnecting { _ in await handlers.reconnecting() }
        await connection.onReconnected { await handlers.reconnected() }
        await connection.onClosed { _ in await handlers.closed() }
        try await connection.start()
    }

    func stop() async { await connection.stop() }

    func control(_ shocks: [HubControlWire]) async throws {
        try await connection.send(method: "Control", arguments: shocks)
    }
}

/// Controls the shockers of a public share link (`wss://<api>/1/hubs/share/link/{id}?name=…`),
/// as a guest (custom name required) or signed in (session header; the name is optional).
///
/// The server reports no errors for `control`: commands outside the share's permissions, for paused
/// shockers or after expiry are dropped silently. Check `PublicShare` (permissions, limits, paused)
/// before sending. The library reconnects after drops; after `.disconnected` call `connect` again.
public actor PublicShareHubClient {
    public enum ConnectionState: Sendable, Equatable {
        case disconnected
        case connecting
        case connected
        case reconnecting
    }

    public enum Identity: Sendable, Equatable {
        case guest
        case authenticated
    }

    public nonisolated let share: PublicShareID
    public nonisolated let connectionStates: AsyncStream<ConnectionState>

    public private(set) var state: ConnectionState = .disconnected
    /// How the server sees us, from `Welcome`.
    public private(set) var identity: Identity?

    private let stateContinuation: AsyncStream<ConnectionState>.Continuation
    private let baseURL: URL
    private let logger: Logger
    private let makeTransport: @Sendable (URL, Credential?) -> any PublicShareHubTransport
    private var transport: (any PublicShareHubTransport)?
    private var generation = 0

    public init(share: PublicShareID, configuration: APIConfiguration, logger: Logger = Logger(label: "SwiftShockKit.PublicShareHub")) {
        self.init(share: share, baseURL: configuration.baseURL, logger: logger) { url, credential in
            SignalRPublicShareHubTransport(url: url, headers: credential?.headers ?? [:],
                                           retryDelays: UserHubClient.retryDelays, logger: logger)
        }
    }

    init(share: PublicShareID, baseURL: URL, logger: Logger,
         makeTransport: @escaping @Sendable (URL, Credential?) -> any PublicShareHubTransport) {
        self.share = share
        self.baseURL = baseURL
        self.logger = logger
        self.makeTransport = makeTransport
        (connectionStates, stateContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    deinit {
        stateContinuation.finish()
    }

    /// `wss://<api>/1/hubs/share/link/{id}[?name=…]`.
    public nonisolated func hubURL(guestName: String?) -> URL {
        var query: [URLQueryItem] = []
        if let guestName, !guestName.isEmpty { query = [URLQueryItem(name: "name", value: guestName)] }
        return APIConfiguration.webSocketURL(baseURL: baseURL, path: "1/hubs/share/link/\(share.wireString)", query: query)
    }

    /// Connects. Without a session `guestName` is required (the server drops guests without a name);
    /// an API token is not sent, because this hub only accepts sessions, so token users join as guests.
    /// Throws `OpenShockError.validation` for a missing name and `.network` if the server refuses
    /// (unknown or expired share).
    public func connect(guestName: String?, credential: Credential?) async throws {
        let trimmed = guestName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if credential?.isSession != true, (trimmed ?? "").isEmpty {
            throw OpenShockError.validation(["name": ["Enter a name so the owner can see who is controlling."]])
        }
        await disconnect()
        generation += 1
        let generation = generation
        let transport = makeTransport(hubURL(guestName: trimmed), credential?.isSession == true ? credential : nil)
        self.transport = transport
        setState(.connecting)
        let handlers = PublicShareHubHandlers(
            welcome: { [weak self] type in await self?.handleWelcome(type, generation: generation) },
            reconnecting: { [weak self] in await self?.handleState(.reconnecting, generation: generation) },
            reconnected: { [weak self] in await self?.handleState(.connected, generation: generation) },
            closed: { [weak self] in await self?.handleState(.disconnected, generation: generation) })
        do {
            try await transport.start(handlers: handlers)
        } catch {
            if generation == self.generation {
                self.transport = nil
                setState(.disconnected)
            }
            logger.notice("Public share hub connect failed: \(String(describing: type(of: error)))")
            throw OpenShockError.network("Could not join the public share.")
        }
        if generation == self.generation, state == .connecting { setState(.connected) }
    }

    public func disconnect() async {
        generation += 1
        let old = transport
        transport = nil
        identity = nil
        await old?.stop()
        setState(.disconnected)
    }

    /// Sends commands (values clamped to hard limits; clamp to the share limits before calling).
    public func control(_ commands: [ControlCommand]) async throws {
        guard !commands.isEmpty else { return }
        guard state == .connected, let transport else { throw OpenShockError.realtimeNotConnected }
        try await transport.control(commands.map(HubControlWire.init))
    }

    private func handleWelcome(_ type: Int?, generation: Int) {
        guard generation == self.generation else { return }
        identity = type == 0 ? .authenticated : .guest
        if state == .connecting { setState(.connected) }
    }

    private func handleState(_ newState: ConnectionState, generation: Int) {
        guard generation == self.generation else { return }
        if newState == .disconnected { transport = nil; identity = nil }
        setState(newState)
    }

    private func setState(_ newState: ConnectionState) {
        guard state != newState else { return }
        state = newState
        stateContinuation.yield(newState)
    }
}
