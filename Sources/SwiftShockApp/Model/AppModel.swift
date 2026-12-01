import Foundation
import Observation
import SwiftShockKit

/// Top-level authentication phase.
enum AuthPhase: Equatable {
    case booting
    case signedOut
    case signedIn
}

/// State of the realtime (SignalR user hub) connection, shown by `RealtimeIndicator`.
enum RealtimeStatus: Equatable {
    case connected
    case connecting
    case reconnecting
    case disconnected

    init(_ state: UserHubClient.ConnectionState) {
        switch state {
        case .connected: self = .connected
        case .connecting: self = .connecting
        case .reconnecting: self = .reconnecting
        case .disconnected: self = .disconnected
        }
    }

    var title: String {
        switch self {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .reconnecting: "Reconnecting"
        case .disconnected: "Not connected"
        }
    }
}

/// App-wide state. Owns the API client, the realtime client and the loaded data.
@MainActor
@Observable
final class AppModel {
    let api: APIClient
    let toasts: ToastCenter
    let live: LiveStore

    private(set) var phase: AuthPhase = .booting
    private(set) var backendInfo: BackendInfo?
    private(set) var user: User?
    private(set) var credentialIsSession = true

    private(set) var hubs: [Hub] = []
    private(set) var hubsLoaded = false
    private(set) var hubsFailed = false
    private(set) var sharedOwners: [SharedOwner] = []
    private(set) var sharedLoaded = false

    /// Hub online state from SignalR `DeviceStatus` (missing = offline, like the site).
    private(set) var onlineHubs: [HubID: Bool] = [:]
    private(set) var firmwareVersions: [HubID: String] = [:]
    /// Action currently reported as running per shocker (SignalR `Log`), used for button glow.
    private(set) var activity: [ShockerID: ControlAction] = [:]
    private(set) var realtimeStatus: RealtimeStatus = .disconnected
    /// Latest `Log` events, newest first (Logs screen live insert).
    private(set) var recentLogs: [ControlLogEvent] = []
    /// Hubs whose setup portal this app opened and has not closed again. The hub stores the setting.
    private(set) var reopenedPortals: Set<HubID> = []

    private var userHub: UserHubClient?
    private var hubTasks: [Task<Void, Never>] = []
    private var replaceStatusesOnNextBatch = true
    private var activityTasks: [ShockerID: Task<Void, Never>] = [:]
    private var sessionLostTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    /// Tail of the command delivery queue (see `serialized`).
    private var lastDelivery: Task<Void, Never>?
    private var wasBackgrounded = false

    /// STOP all and its offline shocker cache; the app keeps the cached snapshot fresh.
    let controlService: ControlService

    init(api: APIClient, toasts: ToastCenter, controlService: ControlService) {
        self.api = api
        self.toasts = toasts
        self.controlService = controlService
        self.live = LiveStore(api: api, toasts: toasts)
    }

    // MARK: Derived

    var siteURL: URL {
        backendInfo?.frontendUrl ?? URL(string: "https://openshock.app")!
    }

    var apiURL: URL { api.configuration.baseURL }

    var accountSummary: AccountSummary? {
        user.map {
            AccountSummary(
                name: $0.name,
                email: $0.email.isEmpty ? nil : $0.email,
                authModeDescription: credentialIsSession ? "a session" : "an API token"
            )
        }
    }

    var serverInfo: AboutServerInfo {
        AboutServerInfo(
            apiURL: apiURL,
            backendVersion: backendInfo?.version,
            backendCommit: backendInfo?.commit,
            realtimeStatus: realtimeStatus.title
        )
    }

    func isOnline(_ hub: HubID) -> Bool { onlineHubs[hub] ?? false }

    // MARK: Lifecycle

    /// `GET /1` → stored credential → `GET /1/users/self` → realtime + data.
    func bootstrap() async {
        observeSessionLoss()
        do {
            backendInfo = try await api.backendInfo()
        } catch {
            toasts.error("Can't reach OpenShock", message: describe(error))
        }
        guard let credential = await api.sessionStore.load() else {
            phase = .signedOut
            return
        }
        credentialIsSession = credential.isSession
        await finishSignIn()
    }

    /// Native username/password login with a Turnstile token. Throws so the login form can show
    /// field-level messages.
    func login(usernameOrEmail: String, password: String, turnstileToken: String) async throws {
        let response = try await api.login(
            usernameOrEmail: usernameOrEmail, password: password, turnstileResponse: turnstileToken)
        user = response.user
        credentialIsSession = true
        await finishSignIn()
    }

    /// Session cookie captured by the web login sheet.
    func adoptWebSession(_ token: String) async {
        do {
            try await api.adoptSession(token)
            credentialIsSession = true
            await finishSignIn()
        } catch {
            toasts.error("Sign-in failed", message: describe(error))
        }
    }

    /// API token returned by the website's token flow.
    func adoptAPIToken(_ token: String) async {
        do {
            try await api.adoptAPIToken(token)
            credentialIsSession = false
            await finishSignIn()
        } catch {
            toasts.error("Sign-in failed", message: describe(error))
        }
    }

    /// Native "paste an API token" sign-in. Stores the token, checks it with `GET /1/users/self` and
    /// throws (for inline errors in the sheet); a rejected token is removed from the Keychain again.
    func signIn(apiToken token: String) async throws {
        try await api.adoptAPIToken(token)
        do {
            user = try await api.currentUser()
        } catch {
            try? await api.sessionStore.clear()
            throw error
        }
        credentialIsSession = false
        await finishSignIn()
    }

    func signOut() async {
        await live.stopAll()
        await stopRealtime()
        await api.logout()
        resetSignedInState()
        controlService.clearCache()
        phase = .signedOut
    }

    /// App left the foreground: stop live control and close the realtime socket (iOS suspends it anyway).
    func enterBackground() async {
        wasBackgrounded = true
        await live.stopAll()
        await stopRealtime()
    }

    /// App is active again: reconnect realtime and reload lists.
    func becomeActive() async {
        guard phase == .signedIn, wasBackgrounded else { return }
        wasBackgrounded = false
        await startRealtime()
        await refreshAll()
    }

    private func finishSignIn() async {
        do {
            user = try await api.currentUser()
        } catch let error as OpenShockError where error.isSessionLost || error == .notSignedIn {
            resetSignedInState()
            phase = .signedOut
            return
        } catch {
            // Keep the credential; the server may be temporarily unreachable.
            toasts.error("Couldn't load your account", message: describe(error))
        }
        phase = .signedIn
        await startRealtime()
        await refreshAll()
    }

    func refreshAll() async {
        async let own: Void = refreshHubs()
        async let shared: Void = refreshShared()
        _ = await (own, shared)
    }

    private func resetSignedInState() {
        user = nil
        hubs = []
        hubsLoaded = false
        hubsFailed = false
        sharedOwners = []
        sharedLoaded = false
        onlineHubs = [:]
        firmwareVersions = [:]
        activity = [:]
        recentLogs = []
        reopenedPortals = []
        activityTasks.values.forEach { $0.cancel() }
        activityTasks = [:]
        // A debounced DeviceUpdate refresh must not run (and toast) after sign-out.
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func observeSessionLoss() {
        guard sessionLostTask == nil else { return }
        let stream = api.sessionLost
        sessionLostTask = Task { [weak self] in
            for await _ in stream {
                guard let self else { return }
                await self.live.stopAll()
                await self.stopRealtime()
                self.resetSignedInState()
                if self.phase == .signedIn {
                    self.phase = .signedOut
                    self.toasts.warning("Signed out", message: "Your session expired. Please sign in again.")
                }
            }
        }
    }

    // MARK: Realtime (UserHubClient)

    private func startRealtime() async {
        await stopRealtime()
        guard let credential = await api.sessionStore.load() else { return }
        let hub = UserHubClient(configuration: api.configuration)
        userHub = hub
        replaceStatusesOnNextBatch = true

        let states = hub.connectionStates
        let statuses = hub.deviceStatuses
        let updates = hub.deviceUpdates
        let logs = hub.controlLogs
        hubTasks = [
            Task { [weak self] in
                for await state in states {
                    guard let self else { return }
                    let status = RealtimeStatus(state)
                    if status == .connected && self.realtimeStatus != .connected {
                        self.replaceStatusesOnNextBatch = true
                    }
                    self.realtimeStatus = status
                }
            },
            Task { [weak self] in
                for await batch in statuses { self?.apply(batch) }
            },
            Task { [weak self] in
                for await update in updates { self?.apply(update) }
            },
            Task { [weak self] in
                for await event in logs { self?.apply(event) }
            },
        ]
        await hub.connect(credential: credential)
    }

    private func stopRealtime() async {
        hubTasks.forEach { $0.cancel() }
        hubTasks = []
        let hub = userHub
        userHub = nil
        realtimeStatus = .disconnected
        await hub?.disconnect()
    }

    /// First batch after (re)connecting is the full list of online hubs; later batches are changes.
    private func apply(_ batch: [DeviceStatus]) {
        if replaceStatusesOnNextBatch {
            replaceStatusesOnNextBatch = false
            var fresh: [HubID: Bool] = [:]
            for status in batch { fresh[status.hub] = status.isOnline }
            let cameOnline = fresh.filter { $0.value && !(onlineHubs[$0.key] ?? false) }.map(\.key)
            onlineHubs = fresh
            cameOnline.forEach(live.hubCameOnline)
        } else {
            for status in batch {
                let wasOnline = onlineHubs[status.hub] ?? false
                onlineHubs[status.hub] = status.isOnline
                if status.isOnline && !wasOnline { live.hubCameOnline(status.hub) }
            }
        }
        for status in batch {
            if let firmware = status.firmwareVersion { firmwareVersions[status.hub] = firmware }
        }
    }

    /// `DeviceUpdate` → reload own and shared lists (debounced, several updates often arrive together).
    /// The server also sends it to share users when the owner pauses a shocker or edits limits.
    private func apply(_ update: DeviceUpdate) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.refreshAll()
        }
    }

    /// `Log` → glow the matching buttons for `log.duration` ms, keep it for the Logs screen.
    func apply(_ event: ControlLogEvent) {
        recentLogs.insert(event, at: 0)
        if recentLogs.count > 50 { recentLogs.removeLast(recentLogs.count - 50) }
        for log in event.logs {
            guard let action = ControlAction(log.type) else { continue }
            let shocker = log.shocker
            activityTasks[shocker]?.cancel()
            guard action != .stop else {
                activity[shocker] = nil
                continue
            }
            activity[shocker] = action
            let duration = max(log.duration, 0)
            activityTasks[shocker] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(duration))
                guard !Task.isCancelled else { return }
                self?.activity[shocker] = nil
            }
        }
    }

    // MARK: Data

    func refreshHubs() async {
        do {
            hubs = try await api.ownHubs()
            hubsLoaded = true
            hubsFailed = false
            live.register(hubs: hubs)
            saveSnapshot()
        } catch {
            hubsFailed = true
            if !isSessionLoss(error) { toasts.error("Couldn't load shockers", message: describe(error)) }
        }
    }

    func refreshShared() async {
        do {
            sharedOwners = try await api.sharedOwners()
            sharedLoaded = true
            live.register(shared: sharedOwners)
            saveSnapshot()
        } catch {
            if !isSessionLoss(error) { toasts.error("Couldn't load shared shockers", message: describe(error)) }
        }
    }

    // MARK: Commands

    /// Sends one control command: SignalR `ControlV2` when connected (like the site),
    /// otherwise REST `POST /2/shockers/control`.
    func send(_ input: ControlInput, to shocker: ShockerID, limits: ShockerLimits = .none) {
        let command = ControlCommand(
            shocker: shocker,
            type: input.action.controlType,
            intensity: input.intensity,
            durationMs: input.durationMilliseconds
        )
        .clamped(to: limits)
        // Queued now (tap order), delivered after the previous command finished.
        let delivery = serialized { try await self.deliver([command]) }
        Task {
            do {
                try await delivery.value
            } catch {
                if !isSessionLoss(error) { toasts.error("Command failed", message: describe(error)) }
            }
        }
    }

    /// Runs `operation` only after every earlier delivery has *finished* (not just started), so a
    /// Stop can never overtake the command it should stop. The position in the queue is fixed when
    /// this is called, so callers must call it synchronously at tap time.
    func serialized<T: Sendable>(_ operation: @escaping @MainActor @Sendable () async throws -> T) -> Task<T, Error> {
        let previous = lastDelivery
        let task = Task { @MainActor in
            await previous?.value
            return try await operation()
        }
        lastDelivery = Task { _ = await task.result }
        return task
    }

    private func deliver(_ commands: [ControlCommand]) async throws {
        if let hub = userHub, realtimeStatus == .connected {
            do {
                try await hub.control(commands, customName: nil)
                return
            } catch let error as OpenShockError where error == .realtimeNotConnected {
                // Fall through to REST.
            }
        }
        try await api.control(commands, customName: nil)
    }

    /// Pause or resume an own shocker; updates the local copy with the server's answer.
    func setPaused(_ paused: Bool, shocker: ShockerID) async {
        do {
            let result = try await api.setPaused(paused, shocker: shocker)
            updateShocker(shocker) { $0.isPaused = result }
            live.setPaused(result, shocker: shocker)
            toasts.success(result ? "Shocker paused" : "Shocker resumed")
        } catch {
            if !isSessionLoss(error) { toasts.error("Couldn't change pause state", message: describe(error)) }
        }
    }

    /// Global STOP: ends every live session, then sends Stop to every shocker.
    /// `ControlService.stopAll` loads a fresh list (cache when offline), skips paused shockers
    /// (the server rejects Stop for them) and sends one request per shocker, because one bad
    /// shocker would abort a whole batch. Queued behind earlier commands.
    func stopAll() async {
        await live.stopAll()
        let service = controlService
        do {
            let result = try await serialized { try await service.stopAll() }.value
            if result.failed.isEmpty {
                toasts.success(result.summary)
            } else {
                toasts.warning("Stopped with errors", message: result.summary)
            }
        } catch {
            if !isSessionLoss(error) { toasts.error("Stop all failed", message: describe(error)) }
        }
    }

    /// E-Stop for one of your own hubs. Ends our own live session on the hub first, so no live frames
    /// follow it. With a session and a connected user hub it is the hub's emergency stop over SignalR;
    /// otherwise (API token, realtime down or failing) every non-paused shocker of the hub gets Stop over REST.
    func eStop(hub id: HubID) async {
        live.setHubLive(hub: id, false)
        guard let own = hubs.first(where: { $0.id == id }) else { return }
        if credentialIsSession, let hub = userHub, realtimeStatus == .connected {
            do {
                try await hub.emergencyStop(hub: id)
                toasts.success("E-Stop sent")
                return
            } catch {
                // Fall back to Stop for each shocker below.
            }
        }
        await stopEach(own.shockers.filter { !$0.isPaused }.map(\.id))
    }

    /// Stop to each shocker over REST (one request per shocker, so one bad shocker cannot block the rest).
    private func stopEach(_ ids: [ShockerID]) async {
        guard !ids.isEmpty else {
            toasts.warning("Nothing to stop", message: "This hub has no active shockers.")
            return
        }
        let api = self.api
        // `stopAll` does not throw; should the queued task fail anyway, report every shocker as not stopped.
        let failures = (try? await serialized { await api.stopAll(ids, customName: nil) }.value)
            ?? Dictionary(ids.map { ($0, OpenShockError.cancelled) }, uniquingKeysWith: { first, _ in first })
        if failures.isEmpty {
            toasts.success("E-Stop sent", message: "Stop was sent to each shocker on this hub.")
        } else {
            toasts.warning("E-Stop sent with errors", message: "\(failures.count) of \(ids.count) shockers did not accept Stop.")
        }
    }

    /// Opens or closes the hub's setup Wi-Fi from the cloud (SignalR `CaptivePortal`, owner + session).
    /// The hub keeps an opened portal open until it is closed again.
    func setCaptivePortal(hub id: HubID, enabled: Bool) async throws {
        guard let hub = userHub, realtimeStatus == .connected else { throw OpenShockError.realtimeNotConnected }
        try await hub.captivePortal(hub: id, enabled: enabled)
        if enabled {
            reopenedPortals.insert(id)
        } else {
            reopenedPortals.remove(id)
        }
    }

    // MARK: Helpers

    /// Keeps the offline shocker cache used by STOP all in sync once both lists are loaded.
    private func saveSnapshot() {
        guard hubsLoaded, sharedLoaded else { return }
        _ = try? controlService.store(own: hubs, shared: sharedOwners)
    }

    private func updateShocker(_ id: ShockerID, _ change: (inout Shocker) -> Void) {
        for hubIndex in hubs.indices {
            if let index = hubs[hubIndex].shockers.firstIndex(where: { $0.id == id }) {
                change(&hubs[hubIndex].shockers[index])
                return
            }
        }
    }

    /// `.notSignedIn` (a request after sign-out) is treated like a lost session: no error toast.
    private func isSessionLoss(_ error: Error) -> Bool {
        guard let error = error as? OpenShockError else { return false }
        return error.isSessionLost || error == .notSignedIn
    }

    func describe(_ error: Error) -> String {
        if let error = error as? OpenShockError {
            return error.errorDescription ?? "Something went wrong."
        }
        return error.localizedDescription
    }
}

extension ControlAction {
    var controlType: ControlType {
        switch self {
        case .stop: .stop
        case .shock: .shock
        case .vibrate: .vibrate
        case .sound: .sound
        }
    }

    init?(_ type: ControlType) {
        switch type {
        case .stop: self = .stop
        case .shock: self = .shock
        case .vibrate: self = .vibrate
        case .sound: self = .sound
        case .unknown: return nil
        }
    }
}
