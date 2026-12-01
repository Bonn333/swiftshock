import Foundation
import Observation
import SwiftShockKit

/// UI state of one hub's live session (the site's `LiveConnectionState`).
/// Named differently from SwiftShockKit's `LiveConnectionState` (the gateway client's state).
enum LiveSessionState: Equatable {
    case disconnected
    case connecting
    case connected
}

/// Per-shocker live state (`LiveShockerState` in live-control-state.svelte.ts).
@MainActor
@Observable
final class LiveShockerState {
    var isDragging = false
    var intensity: Double = 0
    /// Default type is Vibrate, like the site.
    var type: ControlAction = .vibrate
    var isLive = false
    var isPaused = false
    /// Live max from share limits (the site does not pass it to the slider; we do).
    var maxIntensity: Double = 100

    func reset() {
        isLive = false
        isDragging = false
        intensity = 0
    }
}

/// One live session per hub (`LiveDeviceConnection`), backed by SwiftShockKit's `LiveGatewayClient`.
/// The client owns the frame ticker (1000/TPS ms); the UI only reports hold/release.
@MainActor
@Observable
final class LiveHubSession {
    let hub: HubID
    var state: LiveSessionState = .disconnected
    var gateway: String?
    var country: String?
    var latency = 0
    var tps = 10
    var shockers: [ShockerID: LiveShockerState] = [:]
    /// Shockers that were live when the hub dropped; restored when the hub comes back online.
    var pendingReconnect: Set<ShockerID> = []

    fileprivate var client: LiveGatewayClient?
    fileprivate var eventsTask: Task<Void, Never>?
    /// One serial channel per session, so hold/release reach the client in the order they happened.
    fileprivate var channel: AsyncStream<LiveIntent>.Continuation?
    fileprivate var channelTask: Task<Void, Never>?
    fileprivate var connectAttempt = 0
    fileprivate var reconnectTask: Task<Void, Never>?

    init(hub: HubID) {
        self.hub = hub
    }

    var anyLive: Bool { shockers.values.contains { $0.isLive } }
}

/// Finger state sent to the gateway client through a session's serial channel.
fileprivate enum LiveIntent: Sendable {
    case hold(ShockerID, intensity: Int, type: ControlType, maxIntensity: Int)
    case release(ShockerID)
}

/// Owns all live sessions; mirrors `live-control-state.svelte.ts`, and additionally reconnects
/// when a hub comes back online (the site does not).
@MainActor
@Observable
final class LiveStore {
    private let api: APIClient
    private let toasts: ToastCenter
    private(set) var sessions: [HubID: LiveHubSession] = [:]

    /// Backoff for reconnect-on-online.
    static let reconnectDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(10)]

    init(api: APIClient, toasts: ToastCenter) {
        self.api = api
        self.toasts = toasts
    }

    var anyOpen: Bool { sessions.values.contains { $0.state != .disconnected } }
    var anyDragging: Bool { sessions.values.contains { $0.shockers.values.contains(where: \.isDragging) } }

    // MARK: Registration

    func register(hubs: [Hub]) {
        for hub in hubs {
            register(hub: hub.id, shockers: hub.shockers.map { ($0.id, $0.isPaused, ShockerLimits.none) })
        }
    }

    func register(shared owners: [SharedOwner]) {
        for owner in owners {
            for device in owner.devices {
                let live = device.shockers.filter(\.permissions.live)
                register(hub: device.id, shockers: live.map { ($0.id, $0.isPaused, $0.limits) })
            }
        }
    }

    /// Public share shockers with the live permission (signed-in users only; guests have no gateway access).
    func register(publicShare share: PublicShare) {
        for device in share.devices {
            let live = device.shockers.filter(\.permissions.live)
            register(hub: device.id, shockers: live.map { ($0.id, $0.isPaused, $0.limits) })
        }
    }

    private func register(hub: HubID, shockers: [(ShockerID, Bool, ShockerLimits)]) {
        let session = session(for: hub)
        for (id, paused, limits) in shockers {
            let state = session.shockers[id] ?? LiveShockerState()
            state.isPaused = paused
            state.maxIntensity = Double(limits.maxIntensity)
            session.shockers[id] = state
            // Paused by the owner (seen on refresh): end live for it.
            if paused { endLive(session, shocker: id) }
        }
    }

    func session(for hub: HubID) -> LiveHubSession {
        if let existing = sessions[hub] { return existing }
        let created = LiveHubSession(hub: hub)
        sessions[hub] = created
        return created
    }

    func state(hub: HubID, shocker: ShockerID) -> LiveShockerState? {
        sessions[hub]?.shockers[shocker]
    }

    func buttonState(hub: HubID, shocker: ShockerID) -> LiveButtonState {
        guard let session = sessions[hub], let state = session.shockers[shocker] else { return .off }
        if state.isPaused && !state.isLive { return .disabled }
        guard state.isLive else { return .off }
        switch session.state {
        case .connected: return .live
        case .connecting: return .connecting
        case .disconnected: return .off
        }
    }

    func setPaused(_ paused: Bool, shocker: ShockerID) {
        for session in sessions.values {
            session.shockers[shocker]?.isPaused = paused
            // Pausing a live shocker ends live for it (its frames would only be rejected).
            if paused { endLive(session, shocker: shocker) }
        }
    }

    /// Releases and resets one shocker's live state; closes the session if nothing else is live.
    private func endLive(_ session: LiveHubSession, shocker: ShockerID) {
        session.pendingReconnect.remove(shocker)
        guard let state = session.shockers[shocker], state.isLive else { return }
        if state.isDragging { release(hub: session.hub, shocker: shocker) }
        state.reset()
        if !session.anyLive { close(session) }
    }

    // MARK: Toggling

    func toggle(hub: HubID, shocker: ShockerID) {
        let session = session(for: hub)
        let state = session.shockers[shocker] ?? LiveShockerState()
        session.shockers[shocker] = state
        session.pendingReconnect.remove(shocker)
        if state.isLive {
            if state.isDragging { release(hub: hub, shocker: shocker) }
            state.reset()
            if !session.anyLive { close(session) }
        } else {
            state.isLive = true
            if session.state == .disconnected {
                Task { await connect(session) }
            }
        }
    }

    /// Start or stop live for every shocker of a hub; paused shockers are skipped when starting.
    func setHubLive(hub: HubID, _ live: Bool) {
        let session = session(for: hub)
        session.pendingReconnect.removeAll()
        if live {
            for state in session.shockers.values where !state.isPaused { state.isLive = true }
            if session.anyLive && session.state == .disconnected {
                Task { await connect(session) }
            }
        } else {
            session.shockers.values.forEach { $0.reset() }
            close(session)
        }
    }

    // MARK: Frames (the gateway client's ticker sends them)

    /// Called whenever drag state, intensity or type changes for a live shocker.
    func update(hub: HubID, shocker: ShockerID) {
        guard let session = sessions[hub], session.state == .connected,
              let channel = session.channel, let state = session.shockers[shocker],
              state.isLive, state.isDragging else { return }
        // Through the session's serial channel, never an unordered Task.
        channel.yield(.hold(
            shocker, intensity: Int(state.intensity.rounded()), type: state.type.controlType,
            maxIntensity: Int(state.maxIntensity)))
    }

    /// Finger lifted: the client sends one zero frame immediately (the site's `onRelease`).
    func release(hub: HubID, shocker: ShockerID) {
        // Queued after any pending hold of the same session.
        sessions[hub]?.channel?.yield(.release(shocker))
    }

    /// Global STOP / background: zero frames for everything held, then close every socket.
    /// Awaitable so the background path can finish before suspension.
    func stopAll() async {
        var closing: [Task<Void, Never>] = []
        for session in sessions.values {
            session.reconnectTask?.cancel()
            session.pendingReconnect.removeAll()
            session.shockers.values.forEach { $0.reset() }
            if let task = closeClient(of: session) { closing.append(task) }
        }
        for task in closing {
            await task.value
        }
    }

    /// Starts the serial channel that feeds `client`'s hold/release in order.
    private func openChannel(_ session: LiveHubSession, client: LiveGatewayClient) {
        let (stream, continuation) = AsyncStream.makeStream(of: LiveIntent.self)
        session.channel = continuation
        session.channelTask = Task {
            for await intent in stream {
                switch intent {
                case .hold(let shocker, let intensity, let type, let maxIntensity):
                    await client.hold(shocker, intensity: intensity, type: type, maxIntensity: maxIntensity)
                case .release(let shocker):
                    await client.release(shocker)
                }
            }
        }
    }

    /// Detaches the session's client and disconnects it once its queued hold/release ran, so a
    /// release is never lost and nothing reaches the client after `disconnect` (which sends zero frames).
    @discardableResult
    private func closeClient(of session: LiveHubSession) -> Task<Void, Never>? {
        let client = session.client
        let drained = session.channelTask
        detach(session)
        guard let client else { return nil }
        return Task {
            await drained?.value
            await client.disconnect()
        }
    }

    // MARK: Hub online/offline (from UserHubClient DeviceStatus)

    /// Not on the site: when a hub that dropped out of live is online again,
    /// fetch its gateway again (it may have moved) and reconnect with backoff.
    func hubCameOnline(_ hub: HubID) {
        guard let session = sessions[hub], !session.pendingReconnect.isEmpty,
              session.state == .disconnected, session.reconnectTask == nil else { return }
        session.reconnectTask = Task { [weak self, weak session] in
            for delay in LiveStore.reconnectDelays {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, let session else { return }
                let restore = session.pendingReconnect
                guard !restore.isEmpty else { break }
                for id in restore { session.shockers[id]?.isLive = !(session.shockers[id]?.isPaused ?? true) }
                if await self.connect(session, quiet: true) {
                    session.pendingReconnect.removeAll()
                    self.toasts.info("Live reconnected")
                    break
                }
            }
            session?.reconnectTask = nil
        }
    }

    // MARK: Connection

    /// Returns true when connected.
    @discardableResult
    private func connect(_ session: LiveHubSession, quiet: Bool = false) async -> Bool {
        await closeClient(of: session)?.value
        session.state = .connecting
        session.connectAttempt += 1
        let attempt = session.connectAttempt
        do {
            guard let credential = await api.sessionStore.load() else { throw OpenShockError.notSignedIn }
            let info = try await api.liveGateway(for: session.hub)
            guard attempt == session.connectAttempt else { return false }
            session.gateway = info.host
            session.country = info.country
            let client = LiveGatewayClient(
                hub: session.hub, gateway: info, credential: credential, configuration: api.configuration)
            session.client = client
            openChannel(session, client: client)
            let events = client.events
            session.eventsTask = Task { [weak self, weak session] in
                for await event in events {
                    guard let self, let session, attempt == session.connectAttempt else { return }
                    self.handle(event, session: session)
                }
            }
            try await client.connect()
            guard attempt == session.connectAttempt else {
                await client.disconnect()
                return false
            }
            session.state = .connected
            session.tps = await client.tps
            // A finger may already be down from before the connection finished.
            for id in session.shockers.keys { update(hub: session.hub, shocker: id) }
            return true
        } catch {
            guard attempt == session.connectAttempt else { return false }
            if !quiet {
                let message = (error as? OpenShockError)?.errorDescription ?? error.localizedDescription
                toasts.error("Failed to connect to live control gateway", message: message)
            }
            dropLive(session, rememberForReconnect: false)
            return false
        }
    }

    private func handle(_ event: LiveEvent, session: LiveHubSession) {
        switch event {
        case .state(let state):
            switch state {
            case .connected:
                session.state = .connected
            case .connecting, .idle:
                break
            case .hubDisconnected:
                toasts.warning("Hub went offline", message: "Live control stopped. It reconnects when the hub is back.")
                dropLive(session, rememberForReconnect: true)
            case .closed(let reason):
                guard session.state != .disconnected else { return }
                if let reason { toasts.warning("Live connection closed", message: reason) }
                dropLive(session, rememberForReconnect: true)
            }
        case .tps(let value):
            session.tps = value
        case .latency(let ownMs, _):
            session.latency = ownMs
        case .rejected(let rejection):
            toasts.warning("Live control", message: rejection.message)
            switch rejection {
            case .shockerPaused, .missingPermission, .missingLivePermission, .tokenPaused:
                // Every further frame would be rejected too, and the gateway does not say which
                // shocker it was, so live ends for the whole hub.
                dropLive(session, rememberForReconnect: false)
            case .shockerNotFound, .shockerExclusive, .invalidData, .unknownRequest:
                break
            }
        }
    }

    /// Every shocker of the hub drops out of live (site parity); optionally remember them so
    /// `hubCameOnline` can restore the session.
    private func dropLive(_ session: LiveHubSession, rememberForReconnect: Bool) {
        if rememberForReconnect {
            session.pendingReconnect = Set(session.shockers.filter { $0.value.isLive }.map(\.key))
        }
        session.shockers.values.forEach { $0.reset() }
        closeClient(of: session)
    }

    /// User turned live off: close quietly.
    private func close(_ session: LiveHubSession) {
        session.reconnectTask?.cancel()
        session.reconnectTask = nil
        closeClient(of: session)
    }

    private func detach(_ session: LiveHubSession) {
        session.connectAttempt += 1
        session.eventsTask?.cancel()
        session.eventsTask = nil
        // No new intents; the drain task finishes what is already queued (see `closeClient`).
        session.channel?.finish()
        session.channel = nil
        session.channelTask = nil
        session.client = nil
        session.state = .disconnected
        session.latency = 0
    }
}
