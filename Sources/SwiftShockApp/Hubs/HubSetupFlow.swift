import Foundation
import Observation
import SwiftShockKit

/// State of the Set Up Hub assistant: pick or create a hub, get a pair code while the phone is still
/// online, talk to the hub over its setup Wi-Fi (`LocalHubClient`), join a network, link the account,
/// then wait for the hub to come online in the cloud. No shocker commands are sent locally.
@MainActor
@Observable
final class HubSetupFlow: Identifiable {
    enum Step: Equatable {
        case chooseHub
        case pairCode
        case joinNetwork
        case wifi
        case link
        case waitOnline
        case done
    }

    struct Problem: Equatable {
        var title: String
        var message: String
        /// Offer to open the app's Settings page (Local Network access).
        var showsSettings = false
    }

    /// The hub answers pair codes for 15 minutes; refetch a little earlier.
    private static let pairCodeLifetime: TimeInterval = 14 * 60
    private static let joinTimeout: Duration = .seconds(45)
    private static let slowOnline: Duration = .seconds(120)

    private(set) var step: Step
    private(set) var hub: HubID?
    private(set) var hubName = ""
    private(set) var busy = false
    private(set) var problem: Problem?

    private(set) var pairCode: String?
    private(set) var pairCodeDate: Date?

    private(set) var generation: LocalHubGeneration?
    private(set) var networks = LocalWiFiNetworkList()
    private(set) var scanning = false
    /// Network the hub is connected to, and whether it has an IP address there.
    private(set) var connectedSSID: String?
    private(set) var hubHasIP = false
    /// Network the hub was just asked to join; cleared on `.wifiGotIP`, an error or the timeout.
    private(set) var joiningSSID: String?

    private(set) var waitingLong = false
    /// Shown on the last step when the setup portal could not be turned off.
    private(set) var portalNote: String?

    let model: AppModel
    @ObservationIgnored private let local = LocalHubClient()
    @ObservationIgnored private var portalAlwaysEnabled = false
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var joinTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var waitTask: Task<Void, Never>?

    init(model: AppModel, hub: Hub? = nil) {
        self.model = model
        self.hub = hub?.id
        hubName = hub?.name ?? ""
        step = hub == nil ? .chooseHub : .pairCode
    }

    var pairCodeIsFresh: Bool {
        guard pairCode != nil, let pairCodeDate else { return false }
        return Date.now.timeIntervalSince(pairCodeDate) < Self.pairCodeLifetime
    }

    var hubIsOnline: Bool { hub.map { model.isOnline($0) } ?? false }

    // MARK: Hub and pair code

    func choose(_ hub: Hub) async {
        self.hub = hub.id
        hubName = hub.name
        step = .pairCode
        await preparePairCode()
    }

    func createHub(named name: String) async {
        problem = nil
        busy = true
        defer { busy = false }
        do {
            let id = try await model.api.createHub(name: name)
            await model.refreshHubs()
            hub = id
            hubName = name
        } catch {
            problem = Problem(title: "Couldn't Create the Hub", message: model.describe(error))
            return
        }
        step = .pairCode
        await preparePairCode()
    }

    /// Fetches the pair code before the user leaves their normal network.
    func preparePairCode() async {
        if await fetchPairCode() { step = .joinNetwork }
    }

    private func fetchPairCode() async -> Bool {
        guard let hub else { return false }
        problem = nil
        busy = true
        defer { busy = false }
        do {
            pairCode = try await model.api.pairCode(for: hub)
            pairCodeDate = .now
            return true
        } catch {
            pairCode = nil
            pairCodeDate = nil
            problem = Problem(title: "Couldn't Get a Pair Code", message: model.describe(error))
            return false
        }
    }

    /// Re-opens the setup Wi-Fi of a hub that is online (it is off while the hub has Wi-Fi).
    func reopenPortal() async {
        guard let hub else { return }
        problem = nil
        busy = true
        defer { busy = false }
        do {
            try await model.setCaptivePortal(hub: hub, enabled: true)
        } catch {
            problem = Problem(title: "Couldn't Open the Setup Portal", message: model.describe(error))
        }
    }

    // MARK: Hub connection

    func connectToHub() async {
        problem = nil
        busy = true
        defer { busy = false }
        startEvents()
        do {
            let ready = try await local.connect()
            generation = await local.generation
            portalAlwaysEnabled = ready.config?.captivePortalAlwaysEnabled ?? false
            step = .wifi
        } catch is CancellationError {
            return
        } catch LocalHubError.notReachable {
            problem = Problem(
                title: "Can't Reach the Hub",
                message: "Make sure your phone is joined to the hub's \"OpenShock-…\" Wi-Fi network and that "
                    + "SwiftShock is allowed to use the Local Network (Settings › SwiftShock).",
                showsSettings: true
            )
            return
        } catch LocalHubError.unsupportedFirmware {
            problem = Problem(
                title: "Hub Not Recognized",
                message: "This network doesn't answer like an OpenShock hub in setup mode, or the hub's firmware "
                    + "is not supported. Check that you joined the \"OpenShock-…\" network."
            )
            return
        } catch {
            problem = Problem(title: "Can't Connect to the Hub", message: error.localizedDescription)
            return
        }
        await scan()
    }

    func scan() async {
        do {
            try await local.startWiFiScan()
            scanning = true
        } catch {
            problem = Problem(title: "Couldn't Scan for Networks", message: error.localizedDescription)
        }
    }

    /// Joins a network: saved networks reconnect without a password.
    func join(_ network: LocalWiFiNetwork, password: String?) async {
        problem = nil
        busy = true
        defer { busy = false }
        do {
            if network.isSaved && password == nil {
                try await local.connectWiFiNetwork(ssid: network.ssid)
            } else {
                try await local.joinWiFiNetwork(ssid: network.ssid, password: password)
            }
        } catch {
            problem = Problem(title: "Couldn't Join \"\(network.ssid)\"", message: error.localizedDescription)
            return
        }
        joiningSSID = network.ssid
        joinTimeoutTask?.cancel()
        joinTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.joinTimeout)
            guard !Task.isCancelled, let self, self.joiningSSID == network.ssid else { return }
            self.joiningSSID = nil
            self.problem = Problem(
                title: "Couldn't Join \"\(network.ssid)\"",
                message: "The hub did not connect. Check the password and try again. "
                    + "If the saved password is wrong, swipe left on the network to forget it."
            )
        }
    }

    func forget(_ network: LocalWiFiNetwork) async {
        problem = nil
        do {
            try await local.forgetWiFiNetwork(ssid: network.ssid)
        } catch {
            problem = Problem(title: "Couldn't Forget \"\(network.ssid)\"", message: error.localizedDescription)
        }
    }

    // MARK: Account link

    func link() async {
        step = .link
        problem = nil
        if !pairCodeIsFresh {
            // The code expired while on the hub's network: this needs internet (e.g. mobile data).
            guard await fetchPairCode() else {
                problem = Problem(
                    title: "Pair Code Expired",
                    message: "Couldn't get a new pair code. Your phone needs internet for this, for example "
                        + "mobile data. Then try again."
                )
                return
            }
        }
        guard let pairCode else { return }
        busy = true
        defer { busy = false }
        do {
            try await local.linkAccount(pairCode: pairCode)
        } catch LocalHubError.rejected(.invalidCode) {
            // Wrong or expired: the next try fetches a new code.
            pairCodeDate = nil
            problem = Problem(title: "Couldn't Link the Hub", message: LocalHubRejection.invalidCode.message)
            return
        } catch {
            problem = Problem(title: "Couldn't Link the Hub", message: error.localizedDescription)
            return
        }
        self.pairCode = nil
        pairCodeDate = nil
        // Ask the hub to close its setup network (1.5.x does that by itself once online).
        try? await local.closePortal()
        await local.disconnect()
        eventsTask?.cancel()
        step = .waitOnline
        waitForHub()
    }

    func chooseAnotherNetwork() {
        problem = nil
        step = .wifi
    }

    // MARK: Online

    private func waitForHub() {
        guard let hub else { return }
        waitingLong = false
        waitTask?.cancel()
        waitTask = Task { [weak self] in
            let start = ContinuousClock.now
            while !Task.isCancelled {
                guard let self else { return }
                if self.model.realtimeStatus == .connected && self.model.isOnline(hub) {
                    await self.hubCameOnline()
                    return
                }
                if start.duration(to: .now) > Self.slowOnline { self.waitingLong = true }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func hubCameOnline() async {
        guard let hub else { return }
        if portalAlwaysEnabled || model.reopenedPortals.contains(hub) {
            if model.credentialIsSession {
                do {
                    try await model.setCaptivePortal(hub: hub, enabled: false)
                } catch {
                    portalNote = "Couldn't turn off the hub's setup network: \(model.describe(error)) "
                        + "Use Close Setup Portal in the hub's menu."
                }
            } else {
                portalNote = "The hub's setup network stays open. Turn it off on the website, "
                    + "or sign in with your account instead of an API token."
            }
        }
        await model.refreshHubs()
        step = .done
    }

    // MARK: Events

    private func startEvents() {
        guard eventsTask == nil else { return }
        let events = local.events
        eventsTask = Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    private func handle(_ event: LocalHubEvent) {
        switch event {
        case .ready(let ready):
            networks.removeAll()
            connectedSSID = ready.connectedNetwork?.ssid
            hubHasIP = ready.connectedNetwork != nil
        case .error(let text):
            guard joiningSSID != nil else { return }
            joiningSSID = nil
            joinTimeoutTask?.cancel()
            problem = Problem(
                title: "The Hub Couldn't Join the Network",
                message: text == "network_not_found"
                    ? "The hub can't see that network any more. Scan again and pick it from the list."
                    : "The hub reported: \(text)"
            )
        case .wifiScanStatus(let status):
            scanning = status == .started || status == .inProgress
        case .wifiNetworks(let change, let list):
            networks.apply(change, list)
            if change == .connected, let ssid = list.first?.ssid {
                connectedSSID = ssid
            } else if change == .disconnected, list.contains(where: { $0.ssid == connectedSSID }) {
                connectedSSID = nil
                hubHasIP = false
            }
        case .wifiGotIP:
            hubHasIP = true
            if joiningSSID != nil {
                joiningSSID = nil
                joinTimeoutTask?.cancel()
                Task { await link() }
            }
        case .wifiLostIP:
            hubHasIP = false
        case .accountLinkStatus:
            // The HTTP answer (newer firmware) or the WebSocket result (1.5.x) already decides the link.
            break
        case .disconnected:
            guard step == .wifi || step == .link else { return }
            joiningSSID = nil
            joinTimeoutTask?.cancel()
            step = .joinNetwork
            problem = Problem(
                title: "Lost the Connection to the Hub",
                message: "Make sure your phone is still joined to the hub's \"OpenShock-…\" network, then connect again."
            )
        }
    }

    // MARK: Closing

    /// Stops everything. A setup portal this app opened is closed again unless setup finished.
    func close() {
        eventsTask?.cancel()
        joinTimeoutTask?.cancel()
        waitTask?.cancel()
        let local = local
        Task { await local.disconnect() }
        guard step != .done, let hub, model.reopenedPortals.contains(hub) else { return }
        let model = model
        Task {
            do {
                try await model.setCaptivePortal(hub: hub, enabled: false)
            } catch {
                model.toasts.warning(
                    "The hub's setup network is still open",
                    message: "Use Close Setup Portal in the hub's menu. \(model.describe(error))"
                )
            }
        }
    }
}
