import Foundation
import Logging
import Tagged

/// Realtime connection to the user hub (`wss://<api>/1/hubs/user`, SignalR, WebSockets only).
///
/// - Authenticates with the credential as a header on the upgrade request.
/// - Reconnects forever with the website's delays (0, 1, 2, 5, 10, 10, 15, 30, 60 s, then 60 s).
/// - Publishes events as `AsyncStream`s. Each stream is meant for ONE consumer (the app model).
///
/// Status of hubs (online/offline) only comes from here; REST has no online flag.
public actor UserHubClient {
    public enum ConnectionState: Sendable, Equatable {
        case disconnected
        case connecting
        case connected
        case reconnecting
    }

    /// Delays between reconnect attempts, in seconds (Frontend `src/lib/signalr/utils/connection-builder.ts`).
    public static let retryDelays: [TimeInterval] = [0, 1, 2, 5, 10, 10, 15, 30, 60]

    public nonisolated let connectionStates: AsyncStream<ConnectionState>
    /// Full list of online hubs right after (re)connecting, then single changes.
    public nonisolated let deviceStatuses: AsyncStream<[DeviceStatus]>
    public nonisolated let deviceUpdates: AsyncStream<DeviceUpdate>
    public nonisolated let controlLogs: AsyncStream<ControlLogEvent>

    public private(set) var state: ConnectionState = .disconnected
    /// Server-assigned SignalR connection id (`Welcome`). Compare with `ControlLogEvent.senderConnectionID`.
    public private(set) var connectionID: String?

    private let stateContinuation: AsyncStream<ConnectionState>.Continuation
    private let statusContinuation: AsyncStream<[DeviceStatus]>.Continuation
    private let updateContinuation: AsyncStream<DeviceUpdate>.Continuation
    private let logContinuation: AsyncStream<ControlLogEvent>.Continuation

    private let url: URL
    private let clock: any Clock<Duration>
    private let logger: Logger
    private let makeTransport: @Sendable (URL, Credential) -> any UserHubTransport

    private var credential: Credential?
    private var transport: (any UserHubTransport)?
    private var runTask: Task<Void, Never>?
    private var generation = 0

    public init(
        configuration: APIConfiguration,
        clock: any Clock<Duration> = ContinuousClock(),
        logger: Logger = Logger(label: "SwiftShockKit.UserHub")
    ) {
        let logger = logger
        self.init(url: configuration.userHubURL, clock: clock, logger: logger) { url, credential in
            SignalRUserHubTransport(url: url, headers: credential.headers, retryDelays: UserHubClient.retryDelays, logger: logger)
        }
    }

    init(
        url: URL,
        clock: any Clock<Duration>,
        logger: Logger,
        makeTransport: @escaping @Sendable (URL, Credential) -> any UserHubTransport
    ) {
        self.url = url
        self.clock = clock
        self.logger = logger
        self.makeTransport = makeTransport
        (connectionStates, stateContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
        (deviceStatuses, statusContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
        (deviceUpdates, updateContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
        (controlLogs, logContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(128))
    }

    deinit {
        runTask?.cancel()
        stateContinuation.finish()
        statusContinuation.finish()
        updateContinuation.finish()
        logContinuation.finish()
    }

    // MARK: - Lifecycle

    /// Connects (or reconnects with a new credential). Returns immediately; watch `connectionStates`.
    public func connect(credential: Credential) {
        if self.credential == credential, runTask != nil { return }
        stopCurrent()
        self.credential = credential
        generation += 1
        let generation = generation
        runTask = Task { await self.run(generation: generation) }
    }

    /// Disconnects and stops reconnecting (logout, app in background).
    public func disconnect() async {
        let transport = self.transport
        stopCurrent()
        credential = nil
        await transport?.stop()
        setState(.disconnected)
    }

    private func stopCurrent() {
        runTask?.cancel()
        runTask = nil
        generation += 1
        let old = transport
        transport = nil
        connectionID = nil
        if let old { Task { await old.stop() } }
    }

    private func run(generation: Int) async {
        var attempt = 0
        while !Task.isCancelled, generation == self.generation, let credential {
            setState(attempt == 0 ? .connecting : .reconnecting)
            let transport = makeTransport(url, credential)
            self.transport = transport
            let (closed, closedContinuation) = AsyncStream<Void>.makeStream()
            do {
                try await transport.start(handlers: handlers(generation: generation, closed: closedContinuation))
                guard generation == self.generation else { await transport.stop(); return }
                attempt = 0
                setState(.connected)
                logger.info("User hub connected")
                for await _ in closed { break } // wait until the library gives up
            } catch {
                logger.notice("User hub connect failed: \(String(describing: type(of: error)))")
            }
            guard generation == self.generation, !Task.isCancelled else { return }
            if self.transport != nil { self.transport = nil }
            connectionID = nil
            await transport.stop()

            let delay = Self.retryDelays[min(attempt, Self.retryDelays.count - 1)]
            attempt += 1
            setState(.reconnecting)
            if delay > 0 {
                do { try await clock.sleep(for: .milliseconds(Int(delay * 1000))) } catch { return }
            } else {
                await Task.yield()
            }
        }
    }

    private nonisolated func handlers(generation: Int, closed: AsyncStream<Void>.Continuation) -> UserHubHandlers {
        UserHubHandlers(
            welcome: { [weak self] id in await self?.handleWelcome(id, generation: generation) },
            deviceStatus: { [weak self] states in await self?.handleStatus(states, generation: generation) },
            deviceUpdate: { [weak self] device, kind in await self?.handleUpdate(device, kind, generation: generation) },
            log: { [weak self] sender, logs in await self?.handleLog(sender, logs, generation: generation) },
            reconnecting: { [weak self] in await self?.handleLibraryState(.reconnecting, generation: generation) },
            reconnected: { [weak self] in await self?.handleLibraryState(.connected, generation: generation) },
            closed: { _ in closed.yield(); closed.finish() }
        )
    }

    private func setState(_ newState: ConnectionState) {
        guard state != newState else { return }
        state = newState
        stateContinuation.yield(newState)
    }

    // MARK: - Incoming

    private func handleWelcome(_ id: String, generation: Int) {
        guard generation == self.generation else { return }
        connectionID = id.isEmpty ? nil : id
    }

    private func handleStatus(_ states: [DeviceOnlineStateWire], generation: Int) {
        guard generation == self.generation else { return }
        statusContinuation.yield(states.compactMap(\.model))
    }

    private func handleUpdate(_ device: String, _ kind: Int?, generation: Int) {
        guard generation == self.generation, let hub = HubID(wireString: device) else { return }
        updateContinuation.yield(DeviceUpdate(hub: hub, kind: kind.map(DeviceUpdateKind.init(wireNumber:)) ?? .unknown))
    }

    private func handleLog(_ sender: ControlLogSenderWire, _ logs: [ControlLogWire], generation: Int) {
        guard generation == self.generation else { return }
        logContinuation.yield(ControlLogEvent(
            sender: sender.model, senderConnectionID: sender.connectionId, logs: logs.compactMap(\.model)))
    }

    private func handleLibraryState(_ newState: ConnectionState, generation: Int) {
        guard generation == self.generation else { return }
        if newState == .reconnecting { connectionID = nil }
        setState(newState)
    }

    // MARK: - Outgoing

    /// `ControlV2(shocks, customName)`. Values are clamped. The server reports no errors here:
    /// a paused or forbidden shocker in the batch silently drops the WHOLE batch.
    public func control(_ commands: [ControlCommand], customName: String? = nil) async throws {
        guard !commands.isEmpty else { return }
        guard state == .connected, let transport else { throw OpenShockError.realtimeNotConnected }
        try await transport.controlV2(commands.map(HubControlWire.init), customName: customName)
    }

    /// `EmergencyStop(hubId)` — owner only, needs a session (ignored by the server for API tokens).
    public func emergencyStop(hub: HubID) async throws {
        guard credential?.isSession == true else { throw OpenShockError.sessionRequired }
        guard state == .connected, let transport else { throw OpenShockError.realtimeNotConnected }
        try await transport.emergencyStop(hub: hub.wireString)
    }

    /// `CaptivePortal(hubId, enabled)`: keeps the hub's open setup network on (`true`) or lets it close
    /// once the hub is online (`false`). The hub stores the setting, so turn it off again after setup.
    /// Owner only, needs a session (ignored by the server for API tokens, `UserHub.cs` `CaptivePortal`).
    public func captivePortal(hub: HubID, enabled: Bool) async throws {
        guard credential?.isSession == true else { throw OpenShockError.sessionRequired }
        guard state == .connected, let transport else { throw OpenShockError.realtimeNotConnected }
        try await transport.captivePortal(hub: hub.wireString, enabled: enabled)
    }
}
