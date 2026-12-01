import Foundation

/// The "legacy" response wrapper used by most v1 endpoints: `{ "message": "...", "data": ... }`.
public struct LegacyEnvelope<Payload: Decodable & Sendable>: Decodable, Sendable {
    public let message: String?
    public let data: Payload
}

/// A response body that is either wrapped in a `LegacyEnvelope` or sent bare (most v2 endpoints).
/// Decodes the envelope first and falls back to the bare payload.
struct EnvelopeOrBare<Payload: Decodable & Sendable>: Decodable, Sendable {
    let value: Payload

    private enum Keys: String, CodingKey { case data, message }

    init(from decoder: any Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: Keys.self),
           keyed.contains(.data),
           let wrapped = try? keyed.decode(Payload.self, forKey: .data) {
            value = wrapped
        } else {
            value = try Payload(from: decoder)
        }
    }
}

/// A JSON value of unknown shape (e.g. the `Data` of a Live Control Gateway response).
public enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}
