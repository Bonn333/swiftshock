import Foundation
@_exported import Tagged

// Type-safe identifiers. A `HubID` can never be passed where a `ShockerID` is expected,
// which matters when sending control commands. All are GUIDs on the wire.

public typealias HubID = Tagged<Hub, UUID>
public typealias ShockerID = Tagged<Shocker, UUID>
public typealias UserID = Tagged<User, UUID>
public typealias LogEntryID = Tagged<LogEntry, UUID>

extension Tagged where RawValue == UUID {
    /// Lowercase GUID string, as the backend writes it.
    public var wireString: String { rawValue.uuidString.lowercased() }

    /// Parses a GUID string from the backend (case-insensitive).
    public init?(wireString: String) {
        guard let uuid = UUID(uuidString: wireString) else { return nil }
        self.init(rawValue: uuid)
    }
}

/// The all-zero GUID the backend uses for guests (e.g. public-share controls).
public let guestUserID = UserID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
