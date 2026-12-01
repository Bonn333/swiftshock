import Foundation
import Tagged

/// A shocker the user can control (own or shared), as cached for `stopAll`.
public struct ControlTarget: Codable, Hashable, Sendable, Identifiable {
    public var id: ShockerID
    public var name: String
    /// Owner name for shared shockers, `nil` for my own.
    public var ownerName: String?
    public var isPaused: Bool

    /// "Collar" for own shockers, "Collar (Bob)" for shared ones.
    public var displayName: String {
        ownerName.map { "\(name) (\($0))" } ?? name
    }

    public init(id: ShockerID, name: String, ownerName: String? = nil, isPaused: Bool = false) {
        self.id = id
        self.name = name
        self.ownerName = ownerName
        self.isPaused = isPaused
    }
}

/// Cached list of controllable shockers.
public struct ShockerSnapshot: Codable, Hashable, Sendable {
    public var targets: [ControlTarget]

    /// Own shockers first (server order), then shared ones grouped by owner.
    public init(own: [Hub], shared: [SharedOwner]) {
        var targets: [ControlTarget] = []
        for hub in own {
            for shocker in hub.shockers {
                targets.append(ControlTarget(id: shocker.id, name: shocker.name, isPaused: shocker.isPaused))
            }
        }
        for owner in shared {
            for hub in owner.devices {
                for shocker in hub.shockers {
                    targets.append(ControlTarget(
                        id: shocker.id, name: shocker.name, ownerName: owner.name, isPaused: shocker.isPaused))
                }
            }
        }
        self.targets = targets
    }
}

/// Facade outside SwiftUI views for the global STOP and the shocker cache.
///
/// Keeps a JSON snapshot of controllable shockers in `cacheDirectory` (use the App Group container
/// if an extension needs it), so `stopAll` still has a list when the server cannot be reached.
public final class ControlService: Sendable {
    public let api: APIClient
    public let cacheURL: URL

    public init(
        api: APIClient,
        cacheDirectory: URL,
        fileName: String = "shocker-snapshot.json"
    ) {
        self.api = api
        self.cacheURL = cacheDirectory.appendingPathComponent(fileName)
    }

    // MARK: Snapshot

    /// The cached snapshot, or `nil` if none was saved yet (or it is unreadable).
    public func cachedSnapshot() -> ShockerSnapshot? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder.openShock().decode(ShockerSnapshot.self, from: data)
    }

    public func save(_ snapshot: ShockerSnapshot) throws {
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.openShock().encode(snapshot).write(to: cacheURL, options: [.atomic])
    }

    /// Call whenever the app has fresh lists, so `stopAll` works offline.
    @discardableResult
    public func store(own: [Hub], shared: [SharedOwner]) throws -> ShockerSnapshot {
        let snapshot = ShockerSnapshot(own: own, shared: shared)
        try save(snapshot)
        return snapshot
    }

    /// Loads own and shared shockers from the server and saves the snapshot.
    @discardableResult
    public func refreshSnapshot() async throws -> ShockerSnapshot {
        async let own = api.ownHubs()
        async let shared = api.sharedOwners()
        return try store(own: try await own, shared: try await shared)
    }

    public func clearCache() {
        try? FileManager.default.removeItem(at: cacheURL)
    }
}

// MARK: - Stop all

/// Result of `ControlService.stopAll`.
public struct StopAllResult: Hashable, Sendable {
    /// Shockers that accepted Stop.
    public var stopped: [ControlTarget]
    /// Paused shockers (nothing to stop; the server would reject Stop for them).
    public var skippedPaused: [ControlTarget]
    /// Shockers whose Stop failed, with the error.
    public var failed: [ControlTarget]
    /// True when the list came from the cache because the server could not be reached.
    public var usedCachedList: Bool

    /// English sentence for a toast.
    public var summary: String {
        let total = stopped.count + failed.count
        var text: String
        if total == 0 {
            text = skippedPaused.isEmpty ? "There are no shockers to stop." : "All shockers are paused."
        } else if failed.isEmpty {
            text = total == 1 ? "Stopped 1 shocker." : "Stopped all \(total) shockers."
        } else {
            text = "Stopped \(stopped.count) of \(total) shockers. Not stopped: \(failed.map(\.displayName).joined(separator: ", "))."
        }
        if !skippedPaused.isEmpty, total > 0 { text += " \(skippedPaused.count) paused." }
        if usedCachedList { text += " (Offline list.)" }
        return text
    }
}

extension ControlService {
    /// Sends Stop to every controllable, non-paused shocker, one request each (so one bad shocker
    /// cannot block the rest). Loads the list from the server first and falls back to the cache.
    public func stopAll() async throws -> StopAllResult {
        var usedCache = false
        let snapshot: ShockerSnapshot
        do {
            snapshot = try await refreshSnapshot()
        } catch let error as OpenShockError where error.isSessionLost || error == .notSignedIn {
            throw error
        } catch {
            guard let cached = cachedSnapshot() else { throw error }
            snapshot = cached
            usedCache = true
        }
        let active = snapshot.targets.filter { !$0.isPaused }
        let paused = snapshot.targets.filter(\.isPaused)
        let failures = await api.stopAll(active.map(\.id))
        return StopAllResult(
            stopped: active.filter { failures[$0.id] == nil },
            skippedPaused: paused,
            failed: active.filter { failures[$0.id] != nil },
            usedCachedList: usedCache)
    }
}
