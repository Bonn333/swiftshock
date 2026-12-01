import NukeUI
import SwiftShockKit
import SwiftUI

/// "Shared" tab (`src/routes/(app)/shockers/shared/+page.svelte`).
struct SharedShockersScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage(PreferenceKey.controlMode) private var modeRaw = ControlMode.classic.rawValue

    private var anyDragging: Bool { model.live.anyDragging }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Shockers other users have shared with you.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.mutedForeground)
                    Spacer(minLength: 8)
                    RealtimeIndicator()
                }
                if !model.sharedLoaded {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(48)
                } else if model.sharedOwners.isEmpty {
                    ContentUnavailableView(
                        "No shockers have been shared with you yet.",
                        systemImage: "person.2.slash",
                        description: Text("When someone shares their shockers with you, they'll appear here.")
                    )
                    .padding(.top, 40)
                } else {
                    ForEach(model.sharedOwners) { owner in
                        ownerSection(owner)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDisabled(anyDragging)
        .refreshable { await model.refreshShared() }
        .navigationTitle("Shared")
        .background(Theme.background)
    }

    private func ownerSection(_ owner: SharedOwner) -> some View {
        let total = owner.devices.reduce(0) { $0 + $1.shockers.count }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                OwnerAvatar(url: owner.image)
                VStack(alignment: .leading, spacing: 2) {
                    Text(owner.name)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    Text("\(total) shocker\(total == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(Theme.mutedForeground)
                }
            }
            .accessibilityElement(children: .combine)
            ForEach(owner.devices.filter { !$0.shockers.isEmpty }) { hub in
                HubSection(
                    name: hub.name, shockerCount: hub.shockers.count, online: model.isOnline(hub.id),
                    nameFont: .headline
                ) {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: Theme.cardMinWidth), spacing: 12)],
                        spacing: 12
                    ) {
                        ForEach(hub.shockers.map { ShockerCardData(shared: $0, hub: hub) }) { card in
                            // Shared shockers always use the Classic module with limits, like the site.
                            ShockerCard(data: card, showHubBadge: false, mode: .classic, simpleValues: SimpleControlValues())
                        }
                    }
                }
            }
        }
    }
}

/// 36 pt avatar with a person fallback (NukeUI `LazyImage`, memory + disk cache).
struct OwnerAvatar: View {
    let url: URL?

    var body: some View {
        LazyImage(url: url) { state in
            if let image = state.image {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: "person.fill")
                    .foregroundStyle(Theme.mutedForeground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.muted)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}
