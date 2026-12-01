import AsyncAlgorithms
import Foundation
import Logging
import Tagged

/// Connection state of one live session.
public enum LiveConnectionState: Sendable, Hashable {
    case idle
    case connecting
    /// Socket open and the hub is connected to the gateway.
    case connected
    /// The gateway reported the hub went away (`DeviceNotConnected`); the socket closes.
    case hubDisconnected
    /// Socket closed (by us, the gateway, or an error). Create a new client to reconnect.
    case closed(reason: String?)
}

/// Things a live session reports to the UI.
public enum LiveEvent: Sendable, Hashable {
    case state(LiveConnectionState)
    /// Frames per second the gateway expects from us.
    case tps(Int)
    /// Latency in milliseconds: `ownMs` is the app-to-gateway round trip (Ping/Pong); `deviceMs` is
    /// gateway-to-hub and is always 0 for now (not implemented upstream, LiveControlController.cs:392).
    case latency(ownMs: Int, deviceMs: Int)
    case rejected(LiveRejection)
}

/// Live Mode for ONE hub over the Live Control Gateway WebSocket.
///
/// While a shocker is "held" (finger on the slider) a frame is sent for it on every tick
/// (100 ms at 10 TPS). The gateway keeps a shocker active for ~250 ms after its last frame
/// (`HubLifetime.CalculateActiveUntil`), and commands already sent to the hub can run up to ~500 ms
/// more (hubs run at 5 TPS, each command lasts 2.5 ticks), so `release` sends an explicit
/// intensity-0 frame right away instead of just stopping the frames.
///
/// The client does not reconnect by itself: after `.hubDisconnected`/`.closed`, wait for the hub to be
/// online again (`UserHubClient.deviceStatuses`), fetch `APIClient.liveGateway(for:)` (the hub may be on
/// another gateway) and create a new client.
public actor LiveGatewayClient {
    public nonisolated let hub: HubID
    public nonisolated let gateway: LiveGatewayInfo
    /// Single consumer.
    public nonisolated let events: AsyncStream<LiveEvent>

    public private(set) var state: LiveConnectionState = .idle
    public private(set) var tps: Int
    public private(set) var latencyMs: Int?

    private struct Held: Sendable {
        var intensity: Int
        var type: ControlType
    }

    private let eventContinuation: AsyncStream<LiveEvent>.Continuation
    private let clock: any Clock<Duration>
    private let logger: Logger
    private let makeSocket: @Sendable () throws -> any LiveSocket

    private var socket: (any LiveSocket)?
    private var held: [ShockerID: Held] = [:]
    private var receiveTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var readyContinuation: CheckedContinuation<Void, any Error>?
    /// Last rejection reported; identical repeats (one per frame while holding) are suppressed.
    private var lastRejection: LiveRejection?

    /// - Parameters:
    ///   - requestedTPS: frames per second to ask for (gateway clamps to 1...10).
    public init(
        hub: HubID,
        gateway: LiveGatewayInfo,
        credential: Credential,
        configuration: APIConfiguration,
        requestedTPS: Int = 10,
        clock: any Clock<Duration> = ContinuousClock(),
        logger: Logger = Logger(label: "SwiftShockKit.Live")
    ) {
        let tps = min(max(requestedTPS, 1), 10)
        let url = gateway.liveURL(hub: hub, tps: tps)
        let headers = credential.headers
        let userAgent = configuration.userAgent
        self.init(hub: hub, gateway: gateway, requestedTPS: tps, clock: clock, logger: logger) {
            guard let url else { throw OpenShockError.invalidResponse }
            return URLSessionLiveSocket(url: url, headers: headers, userAgent: userAgent)
        }
    }

    init(
        hub: HubID,
        gateway: LiveGatewayInfo,
        requestedTPS: Int,
        clock: any Clock<Duration>,
        logger: Logger,
        makeSocket: @escaping @Sendable () throws -> any LiveSocket
    ) {
        self.hub = hub
        self.gateway = gateway
        self.tps = requestedTPS
        self.clock = clock
        self.logger = logger
        self.makeSocket = makeSocket
        (events, eventContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
    }

    deinit {
        receiveTask?.cancel()
        tickTask?.cancel()
        eventContinuation.finish()
    }

    // MARK: - Lifecycle

    /// Opens the socket and waits for the gateway's first message (max `timeout`).
    /// Throws `OpenShockError.network` if the gateway rejects the upgrade or does not answer.
    public func connect(timeout: Duration = .seconds(10)) async throws {
        guard state == .idle else { return }
        setState(.connecting)
        let socket: any LiveSocket
        do {
            socket = try makeSocket()
        } catch {
            setState(.closed(reason: "Invalid gateway address"))
            throw error
        }
        self.socket = socket
        receiveTask = Task { await self.receiveLoop(socket) }

        let clock = clock
        let timeoutTask = Task {
            do { try await clock.sleep(for: timeout) } catch { return }
            await self.connectTimedOut()
        }
        defer { timeoutTask.cancel() }
        // The receive loop may already have handled the greeting (or a close) by now.
        await Task.yield()
        if state == .connecting {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                self.readyContinuation = continuation
            }
        }
        if case .closed(let reason) = state {
            throw OpenShockError.network(reason ?? "The live gateway closed the connection.")
        }
        startTicker()
    }

    private func connectTimedOut() async {
        guard readyContinuation != nil else { return }
        await shutdown(reason: "The live gateway did not respond.")
    }

    /// Sends intensity 0 for everything held, then closes the socket.
    public func disconnect() async {
        await stopAll()
        await shutdown(reason: nil)
    }

    private func shutdown(reason: String?) async {
        tickTask?.cancel()
        tickTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        held.removeAll()
        let socket = self.socket
        self.socket = nil
        await socket?.close()
        if case .closed = state {} else { setState(.closed(reason: reason)) }
        failReady(OpenShockError.network(reason ?? "The live connection was closed."))
    }

    // MARK: - Control

    /// Finger down / moved: hold `shocker` at `intensity` (0...100, clamped to `maxIntensity`).
    /// The next tick sends it; repeated calls only update the values.
    public func hold(_ shocker: ShockerID, intensity: Int, type: ControlType, maxIntensity: Int = 100) {
        guard type != .unknown else { return }
        let limit = min(max(maxIntensity, 0), 100)
        if held[shocker]?.type != type { lastRejection = nil } // new shocker or type: report rejections again
        held[shocker] = Held(intensity: min(max(intensity, 0), limit), type: type)
    }

    /// Finger up: stop sending frames for `shocker` and send an intensity-0 frame immediately.
    /// Sends the zero frame even if the shocker is not (or no longer) held, so a release can never
    /// be lost to ordering between UI tasks. Unknown last type → `Stop` (allowed by any permission).
    public func release(_ shocker: ShockerID) async {
        let last = held.removeValue(forKey: shocker)
        lastRejection = nil
        await send([LiveFrameWire(shocker: shocker, intensity: 0, type: last?.type ?? .stop)])
    }

    /// Releases every held shocker at once (app to background, global STOP, disconnect).
    public func stopAll() async {
        let frames = held.map { LiveFrameWire(shocker: $0.key, intensity: 0, type: $0.value.type) }
        held.removeAll()
        lastRejection = nil
        await send(frames)
    }

    /// Shockers currently held.
    public var heldShockers: Set<ShockerID> { Set(held.keys) }

    // MARK: - Ticker

    private func startTicker() {
        tickTask?.cancel()
        let interval = Duration.milliseconds(1000 / max(tps, 1))
        tickTask = Task { await self.runTicker(clock: self.clock, interval: interval) }
    }

    private func runTicker(clock: some Clock<Duration>, interval: Duration) async {
        for await _ in AsyncTimerSequence(interval: interval, clock: clock) {
            if Task.isCancelled { return }
            await tick()
        }
    }

    private func tick() async {
        guard state == .connected, !held.isEmpty else { return }
        let frames = held
            .sorted { $0.key.wireString < $1.key.wireString }
            .map { LiveFrameWire(shocker: $0.key, intensity: $0.value.intensity, type: $0.value.type) }
        await send(frames)
    }

    private func send(_ frames: [LiveFrameWire]) async {
        guard !frames.isEmpty, let socket else { return }
        do {
            let text = frames.count == 1 ? try LiveRequest.frame(frames[0]) : try LiveRequest.bulkFrame(frames)
            try await socket.send(text)
        } catch {
            logger.notice("Live frame send failed: \(String(describing: type(of: error)))")
        }
    }

    // MARK: - Receive

    private func receiveLoop(_ socket: any LiveSocket) async {
        while !Task.isCancelled {
            let text: String?
            do {
                text = try await socket.receive()
            } catch {
                guard !Task.isCancelled else { return }
                logger.notice("Live socket error: \(String(describing: type(of: error)))")
                await shutdown(reason: "Connection to the live gateway was lost.")
                return
            }
            guard let text else {
                if state != .hubDisconnected {
                    await shutdown(reason: "The live gateway closed the connection.")
                } else {
                    await shutdown(reason: "The hub disconnected.")
                }
                return
            }
            await handle(text)
        }
    }

    func handle(_ text: String) async {
        guard let response = try? JSONDecoder().decode(LiveResponse.self, from: Data(text.utf8)) else {
            logger.debug("Unparseable live message")
            return
        }
        switch response.type {
        case .tps:
            if case .number(let value)? = response.field("Client") {
                let newTPS = min(max(Int(value), 1), 10)
                if newTPS != tps {
                    tps = newTPS
                    if tickTask != nil { startTicker() }
                }
                eventContinuation.yield(.tps(newTPS))
            }
            markReady()
        case .deviceConnected:
            setState(.connected)
            markReady()
        case .deviceNotConnected:
            held.removeAll()
            setState(.hubDisconnected)
            markReady()
        case .ping:
            if let socket, let pong = try? LiveRequest.pong(timestamp: response.field("Timestamp")) {
                try? await socket.send(pong)
            }
        case .latencyAnnounce:
            let own = response.field("OwnLatency").flatMap(Self.int) ?? 0
            let device = response.field("DeviceLatency").flatMap(Self.int) ?? 0
            latencyMs = own
            eventContinuation.yield(.latency(ownMs: own, deviceMs: device))
        case .shockerNotFound: reject(.shockerNotFound)
        case .shockerMissingLivePermission: reject(.missingLivePermission)
        case .shockerMissingPermission: reject(.missingPermission)
        case .shockerPaused: reject(.shockerPaused)
        case .shockerExclusive:
            var until: Date?
            if case .string(let string)? = response.data { until = OpenShockDate.parse(string) }
            reject(.shockerExclusive(until: until))
        case .tokenPaused: reject(.tokenPaused)
        case .invalidData: reject(.invalidData)
        case .requestTypeNotFound: reject(.unknownRequest)
        case .frame, .unknown: break
        }
    }

    private static func int(_ value: JSONValue) -> Int? {
        if case .number(let number) = value { return Int(number) }
        if case .string(let string) = value { return Int(string) }
        return nil
    }

    /// The gateway answers EVERY rejected frame (10 per second while holding). Report a rejection
    /// once until it changes or the held set/type changes.
    private func reject(_ rejection: LiveRejection) {
        guard rejection != lastRejection else { return }
        lastRejection = rejection
        eventContinuation.yield(.rejected(rejection))
    }

    private func setState(_ newState: LiveConnectionState) {
        guard state != newState else { return }
        state = newState
        eventContinuation.yield(.state(newState))
    }

    private func markReady() {
        if state == .connecting { setState(.connected) }
        readyContinuation?.resume()
        readyContinuation = nil
    }

    private func failReady(_ error: any Error) {
        guard let continuation = readyContinuation else { return }
        readyContinuation = nil
        if state == .connecting { setState(.closed(reason: (error as? OpenShockError)?.errorDescription)) }
        continuation.resume(throwing: error)
    }
}
