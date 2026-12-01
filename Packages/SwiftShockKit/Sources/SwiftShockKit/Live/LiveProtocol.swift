import Foundation
import Tagged

// Live Control Gateway (LCG) wire protocol, `wss://<gateway>/1/ws/live/{hubId}?tps=N`.
// Source: OpenShock/API LiveControlGateway/Controllers/LiveControlController.cs @ 5a36a5f.
//
// Client → server: `{"RequestType": "Frame"|"BulkFrame"|"Pong", "Data": ...}`. `Data` must never be
// null: the gateway closes the socket on a null `Data` (LiveControlController.cs:337-343).
// Server → client: PascalCase `{"ResponseType": "<name>", "Data": ...}` (serialized without options;
// LiveResponseType has JsonStringEnumConverter).

/// Server message types (`LiveResponseType.cs`).
public enum LiveResponseType: TolerantEnum {
    case frame, tps, deviceNotConnected, deviceConnected
    case shockerNotFound, shockerMissingLivePermission, shockerMissingPermission, shockerPaused, shockerExclusive, tokenPaused
    case invalidData, requestTypeNotFound, ping, latencyAnnounce, unknown

    public static var unknownCase: LiveResponseType { .unknown }

    public var wireName: String {
        switch self {
        case .frame: "Frame"
        case .tps: "TPS"
        case .deviceNotConnected: "DeviceNotConnected"
        case .deviceConnected: "DeviceConnected"
        case .shockerNotFound: "ShockerNotFound"
        case .shockerMissingLivePermission: "ShockerMissingLivePermission"
        case .shockerMissingPermission: "ShockerMissingPermission"
        case .shockerPaused: "ShockerPaused"
        case .shockerExclusive: "ShockerExclusive"
        case .tokenPaused: "TokenPaused"
        case .invalidData: "InvalidData"
        case .requestTypeNotFound: "RequestTypeNotFound"
        case .ping: "Ping"
        case .latencyAnnounce: "LatencyAnnounce"
        case .unknown: "Unknown"
        }
    }

    public var wireNumber: Int? {
        switch self {
        case .frame: 0
        case .tps: 50
        case .deviceNotConnected: 100
        case .deviceConnected: 101
        case .shockerNotFound: 150
        case .shockerMissingLivePermission: 151
        case .shockerMissingPermission: 152
        case .shockerPaused: 153
        case .shockerExclusive: 154
        case .tokenPaused: 155
        case .invalidData: 200
        case .requestTypeNotFound: 201
        case .ping: 1000
        case .latencyAnnounce: 1001
        case .unknown: nil
        }
    }
}

/// A decoded server message.
struct LiveResponse: Decodable, Sendable {
    var type: LiveResponseType
    var data: JSONValue?

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(type: LiveResponseType, data: JSONValue?) {
        self.type = type
        self.data = data
    }

    /// Accepts PascalCase (actual server) and camelCase keys.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func key(_ name: String) -> Key? {
            c.allKeys.first { $0.stringValue.caseInsensitiveCompare(name) == .orderedSame }
        }
        guard let typeKey = key("ResponseType") else {
            throw DecodingError.keyNotFound(Key(stringValue: "ResponseType"), .init(codingPath: [], debugDescription: "missing"))
        }
        type = try c.decode(LiveResponseType.self, forKey: typeKey)
        data = try key("Data").flatMap { try c.decodeIfPresent(JSONValue.self, forKey: $0) }
    }

    /// Case-insensitive member of an object `Data`.
    func field(_ name: String) -> JSONValue? {
        guard case .object(let object)? = data else { return nil }
        return object.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

/// One live frame: keep this shocker at `Intensity` with `Type` until the next frame.
struct LiveFrameWire: Encodable, Hashable, Sendable {
    var shocker: String
    var intensity: Int
    var type: String

    init(shocker: ShockerID, intensity: Int, type: ControlType) {
        self.shocker = shocker.wireString
        self.intensity = min(max(intensity, ControlLimits.intensity.lowerBound), ControlLimits.intensity.upperBound)
        self.type = type.wireName
    }

    private enum CodingKeys: String, CodingKey {
        case shocker = "Shocker"
        case intensity = "Intensity"
        case type = "Type"
    }
}

/// Client request envelope.
struct LiveRequestWire<Payload: Encodable & Sendable>: Encodable, Sendable {
    var requestType: String
    var data: Payload

    private enum CodingKeys: String, CodingKey {
        case requestType = "RequestType"
        case data = "Data"
    }
}

enum LiveRequest {
    static func encode<Payload: Encodable & Sendable>(_ type: String, _ data: Payload) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(LiveRequestWire(requestType: type, data: data)), as: UTF8.self)
    }

    static func frame(_ frame: LiveFrameWire) throws -> String { try encode("Frame", frame) }
    static func bulkFrame(_ frames: [LiveFrameWire]) throws -> String { try encode("BulkFrame", frames) }

    /// Echoes the ping's timestamp; `Data` is never null.
    static func pong(timestamp: JSONValue?) throws -> String {
        try encode("Pong", ["Timestamp": timestamp ?? .number(0)])
    }
}

/// Why the gateway rejected a frame. The gateway does not say which shocker.
public enum LiveRejection: Sendable, Hashable {
    case shockerNotFound
    case missingLivePermission
    case missingPermission
    case shockerPaused
    /// A normal command with `exclusive: true` is running until this time.
    case shockerExclusive(until: Date?)
    case tokenPaused
    case invalidData
    case unknownRequest

    public var message: String {
        switch self {
        case .shockerNotFound: "Shocker not found on this hub."
        case .missingLivePermission: "Live Mode is not allowed for this shocker."
        case .missingPermission: "You don't have permission for this action in Live Mode."
        case .shockerPaused: "This shocker is paused."
        case .shockerExclusive(let until):
            if let until { "Locked by another command until \(until.formatted(date: .omitted, time: .standard))." }
            else { "Locked by another command." }
        case .tokenPaused: "This API token is paused."
        case .invalidData: "The gateway rejected a live frame."
        case .unknownRequest: "The gateway did not understand a request."
        }
    }
}
