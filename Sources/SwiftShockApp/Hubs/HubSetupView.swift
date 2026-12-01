import SwiftShockKit
import SwiftUI
import UIKit

/// Set Up Hub assistant (sheet). The steps live in `HubSetupFlow`; this view only shows them.
struct HubSetupView: View {
    let flow: HubSetupFlow

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var newHubName = ""
    @State private var passwordNetwork: LocalWiFiNetwork?
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                content
                if let problem = flow.problem {
                    problemSection(problem)
                }
            }
            .navigationTitle(flow.step == .chooseHub ? "Set Up Hub" : flow.hubName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: flow.step == .done ? .confirmationAction : .cancellationAction) {
                    if flow.step == .done {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    } else {
                        Button("Cancel", systemImage: "xmark") { dismiss() }
                    }
                }
            }
            .alert(passwordTitle, isPresented: passwordShown) {
                SecureField("Password", text: $password)
                Button("Cancel", role: .cancel) { password = "" }
                Button("Join") {
                    guard let network = passwordNetwork else { return }
                    let entered = password
                    password = ""
                    Task { await flow.join(network, password: entered) }
                }
                .disabled(password.isEmpty)
            } message: {
                Text("The hub saves this password and uses it to connect.")
            }
        }
        .interactiveDismissDisabled()
        .task {
            if flow.step == .pairCode { await flow.preparePairCode() }
        }
        .onDisappear { flow.close() }
    }

    @ViewBuilder
    private var content: some View {
        switch flow.step {
        case .chooseHub: chooseHub
        case .pairCode: pairCode
        case .joinNetwork: joinNetwork
        case .wifi: wifi
        case .link: link
        case .waitOnline: waitOnline
        case .done: done
        }
    }

    // MARK: Steps

    @ViewBuilder
    private var chooseHub: some View {
        if !model.hubs.isEmpty {
            Section {
                ForEach(model.hubs) { hub in
                    Button {
                        Task { await flow.choose(hub) }
                    } label: {
                        HStack {
                            Text(hub.name)
                            Spacer()
                            StatusDot(isOnline: model.isOnline(hub.id), size: 8)
                        }
                    }
                    .disabled(flow.busy)
                }
            } header: {
                Text("Your Hubs")
            } footer: {
                Text("Pick a hub to connect it to Wi-Fi or link it to your account again.")
            }
        }
        Section {
            TextField("Hub Name", text: $newHubName)
                .textInputAutocapitalization(.words)
            Button {
                Task { await flow.createHub(named: trimmedHubName) }
            } label: {
                FullWidthButtonLabel("Create Hub", systemImage: "plus")
            }
            .disabled(trimmedHubName.isEmpty || flow.busy)
        } header: {
            Text("New Hub")
        } footer: {
            Text("Creates the hub in your account. You set up the hardware in the next steps.")
        }
    }

    @ViewBuilder
    private var pairCode: some View {
        Section {
            if flow.busy {
                progressRow("Getting a pair code…")
            } else {
                retryButton("Get Pair Code") { await flow.preparePairCode() }
            }
        } footer: {
            Text("The pair code links the hub to your account. The app gets it now, while your phone is still online.")
        }
    }

    @ViewBuilder
    private var joinNetwork: some View {
        Section {
            instruction(1, "Power the hub. A hub without Wi-Fi opens its own network, \"OpenShock-\" followed by its address.")
            instruction(2, "Open the Settings app, tap Wi-Fi and join that network.")
            instruction(3, "If iOS shows the hub's setup page, tap Cancel, then Use Without Internet.")
            instruction(4, "Come back here and tap Connect to Hub.")
        } header: {
            Text("Join the Hub's Wi-Fi")
        }
        if flow.hubIsOnline {
            Section {
                Button {
                    Task { await flow.reopenPortal() }
                } label: {
                    FullWidthButtonLabel("Re-open Setup Portal", systemImage: "wifi")
                }
                .disabled(!model.credentialIsSession || flow.busy || portalReopened)
            } header: {
                Text("Hub Is Online")
            } footer: {
                Text(reopenFooter)
            }
        }
        Section {
            Button {
                Task { await flow.connectToHub() }
            } label: {
                if flow.busy {
                    progressRow("Connecting…")
                } else {
                    FullWidthButtonLabel("Connect to Hub", systemImage: "wifi.router")
                }
            }
            .buttonStyle(.glassProminent)
            .disabled(flow.busy)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("If iOS asks to find devices on your local network, tap Allow.")
                if let code = flow.pairCode, let date = flow.pairCodeDate {
                    Text("Pair code \(code), valid until \(date.addingTimeInterval(15 * 60).formatted(date: .omitted, time: .shortened)). The app enters it for you.")
                }
            }
        }
    }

    @ViewBuilder
    private var wifi: some View {
        Section("Hub") {
            if let generation = flow.generation {
                LabeledContent("Firmware", value: generation.title)
            }
            LabeledContent("Wi-Fi", value: flow.connectedSSID ?? "Not connected")
        }
        if flow.hubHasIP, let ssid = flow.connectedSSID, flow.joiningSSID == nil {
            Section {
                Button {
                    Task { await flow.link() }
                } label: {
                    FullWidthButtonLabel("Continue with \(ssid)", systemImage: "arrow.right")
                }
                .disabled(flow.busy)
            } footer: {
                Text("The hub is already on this network. Continue, or pick another network below.")
            }
        }
        if let ssid = flow.joiningSSID {
            Section {
                progressRow("Connecting the hub to \(ssid)…")
            }
        }
        Section {
            let networks = flow.networks.sorted
            if networks.isEmpty {
                Text(flow.scanning ? "Scanning…" : "No networks found.")
                    .foregroundStyle(Theme.mutedForeground)
            }
            ForEach(networks) { network in
                networkRow(network)
            }
        } header: {
            HStack {
                Text("Networks")
                Spacer()
                if flow.scanning {
                    ProgressView()
                } else {
                    Button("Scan") { Task { await flow.scan() } }
                        .font(.footnote)
                }
            }
        } footer: {
            Text("Networks the hub can see. Pick the one it should use.")
        }
    }

    private func networkRow(_ network: LocalWiFiNetwork) -> some View {
        Button {
            if network.isSaved || network.security.isOpen {
                Task { await flow.join(network, password: nil) }
            } else {
                password = ""
                passwordNetwork = network
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(network.ssid)
                        .foregroundStyle(.primary)
                    Text(network.isSaved ? "\(network.security.displayName) · Saved" : network.security.displayName)
                        .font(.caption)
                        .foregroundStyle(Theme.mutedForeground)
                }
                Spacer()
                if !network.security.isOpen {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.mutedForeground)
                }
                Image(systemName: "wifi", variableValue: signal(network.rssi))
                    .accessibilityLabel("Signal \(network.rssi) dBm")
            }
        }
        .disabled(flow.busy || flow.joiningSSID != nil)
        .swipeActions {
            if network.isSaved {
                Button("Forget", role: .destructive) { Task { await flow.forget(network) } }
            }
        }
    }

    @ViewBuilder
    private var link: some View {
        Section {
            if flow.busy {
                progressRow("Linking the hub to your account…")
            } else {
                retryButton("Try Again") { await flow.link() }
                Button("Choose Another Network") { flow.chooseAnotherNetwork() }
            }
        } footer: {
            Text("The hub contacts the OpenShock server with the pair code. This can take a few seconds.")
        }
    }

    @ViewBuilder
    private var waitOnline: some View {
        Section {
            progressRow("Waiting for the hub to come online…")
        } footer: {
            Text("The hub closes its setup network. If your phone doesn't switch back to your usual Wi-Fi by itself, switch it in Settings.")
        }
        if flow.waitingLong {
            Section("Still Offline") {
                Text("Check that the Wi-Fi network has internet access and that the hub is in range. "
                    + "You can close this: the hub shows as online in the Hubs list once it connects.")
                    .font(.footnote)
            }
        }
    }

    @ViewBuilder
    private var done: some View {
        Section {
            Label("\(flow.hubName) is online.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
        } footer: {
            Text("Add shockers to it on the Shockers tab.")
        }
        if let note = flow.portalNote {
            Section("Setup Network") {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    // MARK: Parts

    private func problemSection(_ problem: HubSetupFlow.Problem) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(problem.title)
                    .font(.headline)
                Text(problem.message)
                    .font(.footnote)
            }
            .foregroundStyle(Theme.destructive)
            if problem.showsSettings {
                Button("Open SwiftShock Settings", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
    }

    private func retryButton(_ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            FullWidthButtonLabel(title, systemImage: "arrow.clockwise")
        }
    }

    private func progressRow(_ title: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(title)
                .foregroundStyle(Theme.mutedForeground)
        }
        .frame(maxWidth: .infinity)
    }

    private func instruction(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .monospacedDigit()
            Text(text)
        }
    }

    private var portalReopened: Bool {
        flow.hub.map { model.reopenedPortals.contains($0) } ?? false
    }

    private var trimmedHubName: String { newHubName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var reopenFooter: String {
        if !model.credentialIsSession {
            return "This hub is online, so its setup network is off. Re-opening it needs a sign-in with your account, not an API token."
        }
        if portalReopened {
            return "The setup network is open. It is open to anyone in range until setup turns it off again."
        }
        return "This hub is online, so its setup network is off. Re-open it to change the hub's Wi-Fi. "
            + "It is open to anyone in range until setup turns it off again."
    }

    private var passwordTitle: String { "Password for \"\(passwordNetwork?.ssid ?? "")\"" }

    private var passwordShown: Binding<Bool> {
        Binding(isPresent: $passwordNetwork)
    }

    /// Maps -90…-50 dBm to the Wi-Fi symbol's 0…1 fill.
    private func signal(_ rssi: Int) -> Double {
        min(max(Double(rssi + 90) / 40, 0), 1)
    }
}

private extension LocalHubGeneration {
    var title: String {
        switch self {
        case .g1: "1.5 or older"
        case .g2: "1.6.0-rc.1"
        case .g3: "Newer than 1.6.0-rc.1"
        }
    }
}
