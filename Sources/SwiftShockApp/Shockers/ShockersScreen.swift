import SwiftShockKit
import SwiftUI

/// "Shockers" tab (`src/routes/(app)/shockers/own/+page.svelte`).
struct ShockersScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @AppStorage(PreferenceKey.controlMode) private var modeRaw = ControlMode.classic.rawValue
    @State private var simpleValues = SimpleControlValues()
    @State private var refreshing = false
    @State private var logsFilter: LogsFilter?
    @State private var editor: ShockerEditorMode?

    private var mode: ControlMode { ControlMode(rawValue: modeRaw) ?? .classic }
    private var anyDragging: Bool { model.live.anyDragging }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.cardSpacing) {
                HStack {
                    Text("Every shocker paired to your hubs.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.mutedForeground)
                    Spacer(minLength: 8)
                    RealtimeIndicator()
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDisabled(anyDragging)
        .refreshable { await model.refreshHubs() }
        .navigationTitle("Shockers")
        .toolbar { toolbar }
        .navigationDestination(item: $logsFilter) { filter in
            LogsScreen(initialShockers: filter.shockers)
        }
        .sheet(item: $editor) { mode in
            ShockerEditorSheet(mode: mode)
        }
        .background(Theme.background)
    }

    @ViewBuilder
    private var content: some View {
        if !model.hubsLoaded && model.hubsFailed {
            ContentUnavailableView {
                Label("Couldn't Load Shockers", systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Try Again") { Task { await model.refreshHubs() } }
                    .buttonStyle(.glassProminent)
            }
        } else if !model.hubsLoaded {
            HStack(spacing: 12) {
                ProgressView()
                Text("Loading shockers...")
                    .foregroundStyle(Theme.mutedForeground)
            }
            .frame(maxWidth: .infinity)
            .padding(48)
        } else if model.hubs.allSatisfy({ $0.shockers.isEmpty }) {
            ContentUnavailableView(
                "No shockers yet",
                systemImage: "bolt.slash",
                description: Text(model.hubs.isEmpty
                    ? "Create a hub first, then add shockers to it."
                    : "Add a shocker to one of your hubs to get started.")
            )
            .padding(.top, 40)
        } else {
            if mode == .simple {
                SimpleControlHeader(values: $simpleValues)
            }
            ForEach(model.hubs.filter { !$0.shockers.isEmpty }) { hub in
                HubSection(
                    name: hub.name, shockerCount: hub.shockers.count, online: model.isOnline(hub.id)
                ) {
                    await model.eStop(hub: hub.id)
                } content: {
                    cardGrid(hub.shockers.map { ShockerCardData(own: $0, hub: hub) })
                }
            }
        }
    }

    private func cardGrid(_ cards: [ShockerCardData]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Theme.cardMinWidth), spacing: Theme.cardSpacing)],
            spacing: Theme.cardSpacing
        ) {
            ForEach(cards) { card in
                ShockerCard(
                    data: card, showHubBadge: false, mode: mode, simpleValues: simpleValues,
                    onViewLogs: { logsFilter = LogsFilter(shockers: [card.id]) },
                    onEdit: { editor = .edit(card.id) }
                )
            }
        }
    }


    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                if model.hubs.isEmpty {
                    toasts.error("You need to create a hub before adding shockers.")
                } else {
                    editor = .add
                }
            } label: {
                Label("Add Shocker", systemImage: "plus")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Picker("Control Mode", selection: $modeRaw) {
                    ForEach(ControlMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                Section {
                    Button("Stop All Shockers", systemImage: "stop.circle", role: .destructive) {
                        Task { await model.stopAll() }
                    }
                    .tint(Theme.destructive)
                }
            } label: {
                Label("View", systemImage: "square.3.layers.3d")
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                logsFilter = LogsFilter(shockers: [])
            } label: {
                Label("Logs", systemImage: "list.bullet.rectangle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task {
                    refreshing = true
                    await model.refreshHubs()
                    refreshing = false
                    toasts.success("Shockers refreshed")
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .symbolEffect(.rotate, isActive: refreshing)
            }
            .disabled(refreshing)
        }
    }
}

/// Hub section: header with status dot, name, shocker count and, for your own hubs, the E-Stop button;
/// then the content.
struct HubSection<Content: View>: View {
    let name: String
    let shockerCount: Int
    let online: Bool
    var nameFont: Font = .title3.weight(.semibold)
    /// `nil` hides the E-Stop button (shared hubs).
    var eStop: (() async -> Void)?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    StatusDot(isOnline: online)
                    Text(name)
                        .font(nameFont)
                        .lineLimit(1)
                    Text("\(shockerCount) shocker\(shockerCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(Theme.mutedForeground)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if let eStop {
                    EStopButton(hubName: name, action: eStop)
                }
            }
            content()
        }
    }
}

/// Red E-Stop button for one hub. No confirmation, like the site's emergency stop.
struct EStopButton: View {
    let hubName: String
    let action: () async -> Void
    @State private var stopping = false
    @State private var trigger = 0

    var body: some View {
        Button {
            trigger += 1
            Task {
                stopping = true
                await action()
                stopping = false
            }
        } label: {
            HStack(spacing: 6) {
                if stopping {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "stop.fill")
                }
                Text("E-Stop")
            }
            .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.stopTint)
        .disabled(stopping)
        .accessibilityLabel("E-Stop \(hubName)")
        .sensoryFeedback(.warning, trigger: trigger)
    }
}

/// Navigation value for the logs screen.
struct LogsFilter: Hashable, Identifiable {
    var shockers: Set<ShockerID>
    var id: Self { self }
}
