import Foundation
import Logging
import SignalRClient

/// Callbacks from a user-hub transport. All closures may be called from any task.
struct UserHubHandlers: Sendable {
    var welcome: @Sendable (String) async -> Void
    var deviceStatus: @Sendable ([DeviceOnlineStateWire]) async -> Void
    var deviceUpdate: @Sendable (String, Int?) async -> Void
    var log: @Sendable (ControlLogSenderWire, [ControlLogWire]) async -> Void
    /// The library is retrying after a drop.
    var reconnecting: @Sendable () async -> Void
    /// The library reconnected on its own.
    var reconnected: @Sendable () async -> Void
    /// The connection is gone for good (stopped, or library retries exhausted).
    var closed: @Sendable ((any Error)?) async -> Void
}

/// One SignalR connection to `/1/hubs/user`. Abstracted so `UserHubClient` can be tested without a server.
protocol UserHubTransport: Sendable {
    func start(handlers: UserHubHandlers) async throws
    func stop() async
    func controlV2(_ shocks: [HubControlWire], customName: String?) async throws
    func emergencyStop(hub: String) async throws
    func captivePortal(hub: String, enabled: Bool) async throws
}

/// `UserHubTransport` on dotnet/signalr-client-swift.
final class SignalRUserHubTransport: UserHubTransport {
    private let connection: HubConnection

    init(url: URL, headers: [String: String], retryDelays: [TimeInterval], logger: Logger) {
        var options = HttpConnectionOptions()
        options.transport = .webSockets
        options.skipNegotiation = true // the hub only allows WebSockets (API/Program.cs:153)
        options.headers = headers // OpenShockSession / OpenShockToken on the upgrade request
        options.logMessageContent = false
        options.logHandler = SignalRLogBridge(logger: logger)
        options.logLevel = .warning

        // The library converts http(s) to ws(s) itself.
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

    func start(handlers: UserHubHandlers) async throws {
        // Primitive arguments come through untouched (Any); containers are decoded with JSONDecoder().
        await connection.on("Welcome") { (id: Any) in
            await handlers.welcome(hubString(id) ?? "")
        }
        await connection.on("DeviceStatus") { (states: [DeviceOnlineStateWire]) in
            await handlers.deviceStatus(states)
        }
        await connection.on("DeviceUpdate") { (device: Any, kind: Any) in
            await handlers.deviceUpdate(hubString(device) ?? "", hubInt(kind))
        }
        await connection.on("Log") { (sender: ControlLogSenderWire, logs: [ControlLogWire]) in
            await handlers.log(sender, logs)
        }
        await connection.onReconnecting { _ in await handlers.reconnecting() }
        await connection.onReconnected { await handlers.reconnected() }
        await connection.onClosed { error in await handlers.closed(error) }
        try await connection.start()
    }

    func stop() async {
        await connection.stop()
    }

    func controlV2(_ shocks: [HubControlWire], customName: String?) async throws {
        try await connection.send(method: "ControlV2", arguments: shocks, customName as Any)
    }

    func emergencyStop(hub: String) async throws {
        try await connection.send(method: "EmergencyStop", arguments: hub)
    }

    func captivePortal(hub: String, enabled: Bool) async throws {
        try await connection.send(method: "CaptivePortal", arguments: hub, enabled)
    }
}

/// Routes the SignalR library's log lines to swift-log (never message contents).
struct SignalRLogBridge: SignalRClient.LogHandler {
    let logger: Logger

    func log(logLevel: SignalRClient.LogLevel, message: LogMessage, file: String, function: String, line: UInt) {
        let level: Logging.Logger.Level = switch logLevel {
        case .debug: .debug
        case .information: .info
        case .warning: .warning
        case .error: .error
        }
        logger.log(level: level, "SignalR: \(message.description)")
    }
}
