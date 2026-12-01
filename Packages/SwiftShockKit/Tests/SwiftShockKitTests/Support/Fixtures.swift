import Foundation
import Testing

enum Fixture {
    /// Raw bytes of `Fixtures/<name>.json`.
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }
}

/// Builds a UUID from a fixed string literal.
func uuid(_ string: String) -> UUID {
    UUID(uuidString: string)!
}
