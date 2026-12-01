import Foundation
import Tagged
import Testing
@testable import SwiftShockKit

@Suite("ControlService")
struct ControlServiceTests {
    /// Serves the own/shared fixtures.
    func makeService() -> (ControlService, StubbedAPI, URL) {
        let api = StubbedAPI { request in
            switch request.url.path {
            case "/1/shockers/own": return try .fixture("shockers-own")
            case "/1/shockers/shared": return try .fixture("shockers-shared")
            default: return StubResponse(status: 404)
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cs-\(UUID().uuidString)")
        let service = ControlService(api: api.client, cacheDirectory: directory)
        return (service, api, directory)
    }

    @Test func refreshBuildsAndCachesSnapshot() async throws {
        let (service, api, directory) = makeService()
        defer { try? FileManager.default.removeItem(at: directory); withExtendedLifetime(api) {} }
        #expect(service.cachedSnapshot() == nil)
        let snapshot = try await service.refreshSnapshot()
        #expect(snapshot.targets.map(\.displayName) == ["Collar", "Spare", "Bob collar (Bob)", "Bob spare (Bob)"])
        #expect(snapshot.targets.map(\.isPaused) == [false, true, false, true])
        #expect(service.cachedSnapshot() == snapshot)
    }

    /// Cache files written by older builds have extra fields (`savedAt`, hub, permissions, limits).
    @Test func readsOlderCacheFormat() throws {
        let (service, api, directory) = makeService()
        defer { try? FileManager.default.removeItem(at: directory); withExtendedLifetime(api) {} }
        let old = #"{"savedAt":"2026-10-14T12:00:00Z","targets":[{"id":"0F6C1B2A-2222-4C3D-8E9F-000000000002","name":"Spare","hubID":"0F6C1B2A-1111-4C3D-8E9F-000000000001","hubName":"Bedroom hub","ownerName":"Bob","isPaused":true,"permissions":{"shock":true},"limits":{"intensity":40}}]}"#
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(old.utf8).write(to: service.cacheURL)
        let snapshot = try #require(service.cachedSnapshot())
        #expect(snapshot.targets.map(\.displayName) == ["Spare (Bob)"])
        #expect(snapshot.targets.first?.isPaused == true)
    }
}
