import SwiftShockKit
import SwiftUI
import UIKit

/// "Hubs" tab (`src/routes/(app)/hubs/+page.svelte`, mobile layout): status, firmware, actions.
/// Actions: set up (Wi-Fi + account link), setup portal, live for the whole hub, pair code, rename,
/// copy ID, E-Stop, delete.
struct HubsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var setup: HubSetupFlow?

    var body: some View {
        List {
            if !model.hubsLoaded && model.hubsFailed {
                ContentUnavailableView {
                    Label("Failed to load hubs.", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Try Again") { Task { await model.refreshHubs() } }
                        .buttonStyle(.glassProminent)
                }
            } else if !model.hubsLoaded {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            } else if model.hubs.isEmpty {
                ContentUnavailableView {
                    Label("No hubs yet", systemImage: "wifi.router")
                } description: {
                    Text("A hub is the device that relays commands to your shockers.")
                } actions: {
                    Button("Set Up Hub") { setup = HubSetupFlow(model: model) }
                        .buttonStyle(.glassProminent)
                }
            } else {
                Section {
                    ForEach(model.hubs) { hub in
                        HubRow(hub: hub) { setup = HubSetupFlow(model: model, hub: $0) }
                    }
                } footer: {
                    Text("Firmware updates are available on the website for now.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await model.refreshHubs() }
        .navigationTitle("Hubs")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    setup = HubSetupFlow(model: model)
                } label: {
                    Label("Set Up Hub", systemImage: "plus")
                }
            }
        }
        .sheet(item: $setup) { flow in
            HubSetupView(flow: flow)
        }
    }
}

private struct HubRow: View {
    let hub: Hub
    let setUp: (Hub) -> Void

    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var pairCode: String?
    @State private var loadingPair = false
    /// Setup portal change waiting for confirmation: `true` opens, `false` closes.
    @State private var portalChange: Bool?

    private var online: Bool { model.isOnline(hub.id) }
    private var firmware: String? { model.firmwareVersions[hub.id] }
    private var hubIsLive: Bool { model.live.sessions[hub.id]?.anyLive ?? false }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.router")
                .font(.title2)
                .frame(width: 36)
                .foregroundStyle(online ? .primary : Theme.mutedForeground)
            VStack(alignment: .leading, spacing: 2) {
                Text(hub.name)
                    .font(.body.weight(.semibold))
                HStack(spacing: 6) {
                    StatusDot(isOnline: online, size: 8)
                    if online {
                        Text(firmware.map { "Online · \($0)" } ?? "Online")
                    } else {
                        Text("Offline").foregroundStyle(Theme.destructive)
                    }
                }
                .font(.caption)
                Text("\(hub.shockers.count) shocker\(hub.shockers.count == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(Theme.mutedForeground)
            }
            Spacer()
            if loadingPair {
                ProgressView()
            }
            menu
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .alert("Rename Hub", isPresented: $renaming) {
            TextField("Hub Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Apply") { Task { await rename() } }
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .alert("Delete \(hub.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
        .alert("Pair Code", isPresented: pairCodeShown) {
            Button("Copy Code") { UIPasteboard.general.string = pairCode }
            Button("Done", role: .cancel) {}
        } message: {
            Text(pairMessage)
        }
        .alert(portalChange == true ? "Re-open Setup Portal?" : "Close Setup Portal?", isPresented: portalChangeShown) {
            Button(portalChange == true ? "Re-open" : "Close") {
                guard let enabled = portalChange else { return }
                Task { await setPortal(enabled) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(portalChange == true ? reopenMessage : closeMessage)
        }
    }

    private var menu: some View {
        Menu {
            Section("Setup") {
                Button("Set Up Wi-Fi / Re-link", systemImage: "wifi") { setUp(hub) }
                Button("Re-open Setup Portal", systemImage: "antenna.radiowaves.left.and.right") {
                    portalChange = true
                }
                .disabled(!model.credentialIsSession || !online)
                Button("Close Setup Portal", systemImage: "wifi.slash") {
                    portalChange = false
                }
                .disabled(!model.credentialIsSession || !online)
            }
            Section("Hub") {
                if !hub.shockers.isEmpty {
                    Button(hubIsLive ? "Stop Live for Whole Hub" : "Start Live for Whole Hub",
                           systemImage: hubIsLive ? "stop.circle" : "dot.radiowaves.left.and.right") {
                        model.live.setHubLive(hub: hub.id, !hubIsLive)
                    }
                }
                Button("Pair", systemImage: "link") {
                    Task { await fetchPairCode() }
                }
                Button("Rename", systemImage: "pencil") {
                    newName = hub.name
                    renaming = true
                }
                Button("Copy ID", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = hub.id.wireString
                    toasts.success("ID copied to clipboard")
                }
            }
            Section {
                Button("E-Stop", systemImage: "stop.fill", role: .destructive) {
                    // Same as the site: no confirmation for the emergency stop itself.
                    Task { await model.eStop(hub: hub.id) }
                }
                .tint(Theme.destructive)
                Button("Delete", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
                .tint(Theme.destructive)
            }
        } label: {
            HeaderGlassIcon(systemImage: "ellipsis")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hub actions for \(hub.name)")
    }

    private var pairCodeShown: Binding<Bool> {
        Binding(isPresent: $pairCode)
    }

    private var pairMessage: String {
        let code = pairCode ?? ""
        return "\(code)\n\nEnter this code on \(hub.name). It is valid for 15 minutes and replaces any older code."
    }

    private var portalChangeShown: Binding<Bool> {
        Binding(isPresent: $portalChange)
    }

    private var reopenMessage: String {
        "\(hub.name) opens its setup Wi-Fi network again while staying online. The network is open to anyone "
            + "in range until it is closed. Set Up Wi-Fi / Re-link closes it when it finishes."
    }

    private var closeMessage: String {
        "The setup network shuts down. If the hub is not on your Wi-Fi, you need physical access to set it up again."
    }

    private func setPortal(_ enabled: Bool) async {
        do {
            try await model.setCaptivePortal(hub: hub.id, enabled: enabled)
        } catch {
            toasts.error(enabled ? "Couldn't open the setup portal" : "Couldn't close the setup portal",
                         message: model.describe(error))
            return
        }
        if enabled {
            setUp(hub)
        } else {
            toasts.success("Setup portal closed")
        }
    }

    private var deleteMessage: String {
        if hub.shockers.isEmpty { return "This cannot be undone." }
        let names = hub.shockers.map(\.name).joined(separator: ", ")
        return "This also deletes its shockers: \(names)."
    }

    private func fetchPairCode() async {
        loadingPair = true
        defer { loadingPair = false }
        do {
            pairCode = try await model.api.pairCode(for: hub.id)
        } catch {
            toasts.error("Couldn't get a pair code", message: model.describe(error))
        }
    }

    private func rename() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        do {
            try await model.api.renameHub(hub.id, name: name)
            await model.refreshHubs()
            toasts.success("Hub renamed")
        } catch {
            toasts.error("Couldn't rename the hub", message: model.describe(error))
        }
    }

    private func delete() async {
        do {
            try await model.api.deleteHub(hub.id)
            await model.refreshHubs()
            toasts.success("Hub deleted")
        } catch {
            toasts.error("Couldn't delete the hub", message: model.describe(error))
        }
    }
}
