import SwiftShockKit
import SwiftUI

/// One row in the logs list, built from REST `LogEntry` or a live SignalR `ControlLog`.
struct LogRow: Identifiable, Equatable {
    let id: String
    let shockerID: ShockerID?
    let shockerName: String
    let hubName: String?
    let action: ControlAction?
    let sender: String
    let intensity: Int
    let durationMs: Int
    let date: Date

    init(_ entry: LogEntry) {
        id = entry.id.rawValue.uuidString
        shockerID = entry.shockerId
        shockerName = entry.shockerName ?? "Unknown shocker"
        hubName = entry.hubName
        action = ControlAction(entry.type)
        sender = entry.controlledBy.displayName
        intensity = entry.intensity
        durationMs = entry.duration
        date = entry.createdOn
    }

    init(live log: ControlLog, sender: ControlLogSender, hubName: String?, index: Int) {
        id = "live-\(log.shocker.wireString)-\(log.executedAt.timeIntervalSince1970)-\(index)"
        shockerID = log.shocker
        shockerName = log.shockerName
        self.hubName = hubName
        action = ControlAction(log.type)
        self.sender = sender.displayName
        intensity = log.intensity
        durationMs = log.duration
        date = log.executedAt
    }
}

/// Shocker logs (`src/routes/(app)/shockers/logs/+page.svelte`): newest first, shocker filter,
/// paging, and live inserts from SignalR `Log` events.
struct LogsScreen: View {
    /// Initial filter (e.g. from a card's "View Logs").
    var initialShockers: Set<ShockerID> = []

    @Environment(AppModel.self) private var model
    @State private var rows: [LogRow] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var loading = false
    @State private var failed = false
    @State private var filter: Set<ShockerID> = []
    @State private var didApplyInitialFilter = false
    @State private var fetchToken = 0

    private static let pageSize = 50

    var body: some View {
        List {
            if rows.isEmpty && !loading {
                ContentUnavailableView(
                    failed ? "Couldn't Load Logs" : "No Logs",
                    systemImage: failed ? "exclamationmark.triangle" : "list.bullet.rectangle",
                    description: Text(failed ? "Pull to try again." : "Commands sent to your shockers appear here.")
                )
            }
            ForEach(rows) { row in
                LogRowView(row: row)
                    .onAppear {
                        if row.id == rows.last?.id { Task { await loadNextPage() } }
                    }
            }
            if loading {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        }
        .listStyle(.plain)
        .refreshable { await reload() }
        .navigationTitle("Shocker Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                liveBadge
            }
            ToolbarItem(placement: .topBarTrailing) {
                filterMenu
            }
        }
        .task {
            if !didApplyInitialFilter {
                didApplyInitialFilter = true
                filter = initialShockers
            }
            await reload()
        }
        .onChange(of: filter) { _, _ in Task { await reload() } }
        .onChange(of: model.recentLogs.first) { _, event in
            if let event { insertLive(event) }
        }
    }

    private var liveBadge: some View {
        Label("Live", systemImage: "circle.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(model.realtimeStatus == .connected ? Theme.success : Theme.mutedForeground)
            .symbolEffect(.pulse, isActive: model.realtimeStatus == .connected)
            .accessibilityLabel(model.realtimeStatus == .connected ? "New logs appear in real time" : "Live updates paused")
    }

    private var filterMenu: some View {
        Menu {
            Button { filter = [] } label: { CheckLabel(title: "All Shockers", checked: filter.isEmpty) }
            Divider()
            ForEach(model.hubs) { hub in
                Section(hub.name) {
                    ForEach(hub.shockers) { shocker in
                        Button {
                            if filter.contains(shocker.id) { filter.remove(shocker.id) } else { filter.insert(shocker.id) }
                        } label: {
                            CheckLabel(title: shocker.name, checked: filter.contains(shocker.id))
                        }
                    }
                }
            }
        } label: {
            Label("Filter", systemImage: filter.isEmpty
                  ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
    }

    // MARK: Loading

    private func reload() async {
        rows = []
        page = 0
        totalPages = 1
        await loadNextPage()
    }

    private func loadNextPage() async {
        guard !loading, page < totalPages else { return }
        loading = true
        fetchToken += 1
        let token = fetchToken
        defer { if token == fetchToken { loading = false } }
        do {
            let query = LogQuery(page: page + 1, pageSize: Self.pageSize, shockerIds: Array(filter))
            let result = try await model.api.logs(query)
            guard token == fetchToken else { return }
            let existing = Set(rows.map(\.id))
            rows += result.items.map(LogRow.init).filter { !existing.contains($0.id) }
            page = result.page
            totalPages = result.totalPages
            failed = false
        } catch {
            guard token == fetchToken else { return }
            failed = true
        }
    }

    /// Live inserts only for own shockers and the active filter (the endpoint covers own shockers).
    private func insertLive(_ event: ControlLogEvent) {
        let own = Dictionary(uniqueKeysWithValues: model.hubs.flatMap { hub in hub.shockers.map { ($0.id, hub.name) } })
        let fresh = event.logs.enumerated().compactMap { index, log -> LogRow? in
            guard let hubName = own[log.shocker] else { return nil }
            guard filter.isEmpty || filter.contains(log.shocker) else { return nil }
            return LogRow(live: log, sender: event.sender, hubName: hubName, index: index)
        }
        rows.insert(contentsOf: fresh, at: 0)
    }
}

private struct LogRowView: View {
    let row: LogRow

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.action?.systemImage ?? "questionmark")
                .foregroundStyle(row.action?.tint ?? Theme.mutedForeground)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(row.shockerName).font(.subheadline.weight(.semibold))
                    if let hub = row.hubName {
                        Text("· \(hub)").font(.caption).foregroundStyle(Theme.mutedForeground)
                    }
                }
                Text("\(row.action?.title ?? "Unknown") by \(row.sender)")
                    .font(.caption)
                    .foregroundStyle(Theme.mutedForeground)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if row.action != .stop {
                    Text("\(row.intensity)% · \(formatDurationSeconds(Double(row.durationMs) / 1000))")
                        .font(.caption.monospacedDigit())
                }
                Text(row.date, format: .relative(presentation: .named))
                    .font(.caption2)
                    .foregroundStyle(Theme.mutedForeground)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Menu item text with an optional checkmark.
private struct CheckLabel: View {
    let title: String
    let checked: Bool

    var body: some View {
        if checked {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }
}
