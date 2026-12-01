import Foundation
import SwiftShockKit
import Pulse
import Valet

/// Keychain-backed `SessionStore` (Valet). The secret never leaves the Keychain except to
/// build request headers inside SwiftShockKit; it is never logged.
///
/// Uses a fixed Valet identifier instead of the bundle ID, because SideStore/AltStore may sign the
/// app with a rewritten bundle ID; a fixed identifier keeps the Keychain entries stable across sideloads.
actor KeychainSessionStore: SessionStore {
    private enum Key {
        /// Kind and secret in one item, so they are written atomically.
        static let credential = "credential"
        /// Older two-item layout, read once and migrated.
        static let legacyKind = "credential.kind"
        static let legacySecret = "credential.secret"
    }

    private enum Kind: String, Codable {
        case session
        case apiToken
    }

    private struct Stored: Codable {
        var kind: Kind
        var secret: String
    }

    private let valet: Valet

    init(identifier: String = "SwiftShock") {
        let id = Identifier(nonEmpty: identifier) ?? Identifier(nonEmpty: "SwiftShock")!
        valet = Valet.valet(with: id, accessibility: .afterFirstUnlockThisDeviceOnly)
    }

    func load() -> Credential? {
        if let data = read(Key.credential, valet.object(forKey:)) {
            if let stored = try? JSONDecoder().decode(Stored.self, from: data) { return credential(from: stored) }
            logFailure("Stored credential could not be decoded")
        }
        // Migrate the old two-item layout.
        guard let kindValue = read(Key.legacyKind, valet.string(forKey:)),
              let kind = Kind(rawValue: kindValue),
              let secret = read(Key.legacySecret, valet.string(forKey:))
        else { return nil }
        let stored = Stored(kind: kind, secret: secret)
        if (try? write(stored)) != nil { removeLegacyItems() }
        return credential(from: stored)
    }

    func save(_ credential: Credential) throws {
        let stored: Stored = switch credential {
        case .session(let value): Stored(kind: .session, secret: value)
        case .apiToken(let value): Stored(kind: .apiToken, secret: value)
        }
        try write(stored)
        removeLegacyItems()
    }

    func clear() throws {
        try remove(Key.credential)
        try remove(Key.legacySecret)
        try remove(Key.legacyKind)
    }

    // MARK: Helpers

    private func credential(from stored: Stored) -> Credential? {
        guard !stored.secret.isEmpty else { return nil }
        switch stored.kind {
        case .session: return .session(stored.secret)
        case .apiToken: return .apiToken(stored.secret)
        }
    }

    /// `nil` when nothing is stored under `key`. Other Keychain errors also read as "no credential",
    /// but are logged to Diagnostics (the error only, never the stored value).
    private func read<T>(_ key: String, _ get: (String) throws -> T) -> T? {
        do {
            return try get(key)
        } catch KeychainError.itemNotFound {
            return nil
        } catch {
            logFailure("Keychain read of \(key) failed: \(error)")
            return nil
        }
    }

    private func logFailure(_ message: String) {
        LoggerStore.shared.storeMessage(label: "Keychain", level: .error, message: message)
    }

    private func write(_ stored: Stored) throws {
        try valet.setObject(JSONEncoder().encode(stored), forKey: Key.credential)
    }

    private func removeLegacyItems() {
        try? remove(Key.legacySecret)
        try? remove(Key.legacyKind)
    }

    private func remove(_ key: String) throws {
        do {
            try valet.removeObject(forKey: key)
        } catch KeychainError.itemNotFound {
            // Nothing stored under this key.
        }
    }
}
