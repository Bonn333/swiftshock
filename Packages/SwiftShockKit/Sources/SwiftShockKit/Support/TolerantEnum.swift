import Foundation

/// An enum that decodes leniently from the OpenShock backend.
///
/// REST endpoints send enums as PascalCase strings (`"Shock"`), while the SignalR hub sends the
/// same enums as integers (`1`). Unknown values decode to `unknownCase` instead of failing, so a
/// new backend value never breaks a whole response.
///
/// Encoding always writes `wireName` (the REST string form).
public protocol TolerantEnum: Codable, Hashable, Sendable, CaseIterable {
    /// Case used for any value this client does not know.
    static var unknownCase: Self { get }
    /// The backend's string name (PascalCase, as in the C# enum).
    var wireName: String { get }
    /// The backend's integer value, if the C# enum has a stable one.
    var wireNumber: Int? { get }
}

extension TolerantEnum {
    /// Resolves a backend string (case-insensitive) or a numeric string.
    public init(wireValue string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        if let match = Self.allCases.first(where: {
            $0 != Self.unknownCase && $0.wireName.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            self = match
        } else if let number = Int(trimmed) {
            self.init(wireNumber: number)
        } else {
            self = Self.unknownCase
        }
    }

    /// Resolves a backend integer.
    public init(wireNumber number: Int) {
        self = Self.allCases.first(where: { $0 != Self.unknownCase && $0.wireNumber == number }) ?? Self.unknownCase
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            self.init(wireValue: string)
        } else if let number = try? container.decode(Int.self) {
            self.init(wireNumber: number)
        } else if container.decodeNil() {
            self = Self.unknownCase
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Expected a string or integer enum value.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wireName)
    }
}
