import CustomDump
import Foundation
import Tagged
import Testing
@testable import SwiftShockKit

@Suite("Model decoding")
struct ModelDecodingTests {
    let decoder = JSONDecoder.openShock()

    @Test func backendInfo() throws {
        let info = try decoder.decode(LegacyEnvelope<BackendInfo>.self, from: Fixture.data("backend-info")).data
        #expect(info.version == "3.4.0")
        #expect(info.isTurnstileEnabled)
        #expect(info.oAuthProviders == ["discord", "twitter"])
        #expect(info.frontendUrl == URL(string: "https://openshock.app"))
        #expect(info.currentTime != nil)
    }

    @Test func backendInfoWithoutTurnstile() throws {
        let json = #"{"version":"1","turnstileSiteKey":"","oAuthProviders":[]}"#
        let info = try decoder.decode(BackendInfo.self, from: Data(json.utf8))
        #expect(!info.isTurnstileEnabled)
        #expect(info.isMailEnabled)
    }

    @Test func userSelf() throws {
        let user = try decoder.decode(LegacyEnvelope<User>.self, from: Fixture.data("users-self")).data
        #expect(user.id == UserID(rawValue: uuid("6a2b7c1e-0d5f-4a8e-9b3c-2f1e0d9c8b7a")))
        #expect(user.name == "Alice")
        #expect(user.hasPassword)
        #expect(user.roles.isEmpty)
    }

    @Test func loginResponse() throws {
        let login = try decoder.decode(LoginResponse.self, from: Fixture.data("login-ok"))
        #expect(login.accountRoles == [.admin])
        #expect(login.user.name == "Alice")
    }

    @Test func ownShockers() throws {
        let hubs = try decoder.decode(LegacyEnvelope<[Hub]>.self, from: Fixture.data("shockers-own")).data
        #expect(hubs.count == 2)
        #expect(hubs[0].shockers.map(\.model) == [.caiXianlin, .petrainer998DR])
        #expect(hubs[0].shockers[1].isPaused)
        #expect(hubs[0].shockers[0].rfId == 12345)
        #expect(hubs[1].shockers.isEmpty)
    }

    @Test func sharedShockers() throws {
        let owners = try decoder.decode(LegacyEnvelope<[SharedOwner]>.self, from: Fixture.data("shockers-shared")).data
        let shockers = owners[0].devices[0].shockers
        expectNoDifference(shockers[0].permissions, ShockerPermissions(vibrate: true, sound: true, shock: false, live: true))
        #expect(shockers[0].limits.maxIntensity == 40)
        #expect(shockers[0].limits.maxDurationMs == 5000)
        #expect(shockers[1].permissions.live == false) // missing "live" defaults to false
        #expect(shockers[1].limits == .none)
        #expect(shockers[1].limits.maxIntensity == 100)
        #expect(shockers[0].permissions.allows(.stop))
        #expect(!shockers[0].permissions.allows(.shock))
    }

    @Test func logsPage() throws {
        let page = try decoder.decode(PagedResult<LogEntry>.self, from: Fixture.data("logs-page"))
        #expect(page.items.count == 2)
        #expect(page.items[0].type == .vibrate)
        #expect(page.items[1].controlledBy.isGuest)
        #expect(page.items[1].controlledBy.displayName == "Charlie")
        #expect(!page.hasNextPage)
    }

    @Test func liveGatewayInfo() throws {
        let info = try decoder.decode(LiveGatewayInfo.self, from: Fixture.data("lcg-v2"))
        let hub = HubID(rawValue: uuid("0F6C1B2A-1111-4C3D-8E9F-000000000001"))
        #expect(info.liveURL(hub: hub)?.absoluteString
            == "wss://de1-gateway.openshock.app/1/ws/live/0f6c1b2a-1111-4c3d-8e9f-000000000001?tps=10")
        let custom = LiveGatewayInfo(host: "gw.example.net", port: 8443, pathPrefix: "/gateway/", country: "PL")
        #expect(custom.liveURL(hub: hub, tps: 50)?.absoluteString
            == "wss://gw.example.net:8443/gateway/1/ws/live/0f6c1b2a-1111-4c3d-8e9f-000000000001?tps=10")
    }

    @Test func problems() throws {
        let paused = try decoder.decode(ProblemDetails.self, from: Fixture.data("problem-control-paused"))
        #expect(OpenShockError.from(status: 412, problem: paused)
            == .shockerPaused(uuid("0F6C1B2A-2222-4C3D-8E9F-000000000002")))
        let validation = try decoder.decode(ProblemDetails.self, from: Fixture.data("problem-validation"))
        let error = OpenShockError.from(status: 400, problem: validation)
        #expect(error.errorDescription == "Invalid request: The field Duration must be between 300 and 65535.")
    }

    @Test func authenticationProblemsMeanSessionLost() {
        for type in ["Authentication.SessionInvalid", "Authentication.CookieMissingOrInvalid", "Authentication.TokenInvalid"] {
            #expect(OpenShockError.from(status: 401, problem: ProblemDetails(type: type)).isSessionLost)
        }
        // A login failure is a 401 too, but not a lost session.
        #expect(OpenShockError.from(status: 401, problem: ProblemDetails(type: "Login.InvalidCredentials")) == .invalidCredentials)
        #expect(OpenShockError.from(status: 401, problem: ProblemDetails(type: "Account.OAuthOnly")) == .accountOAuthOnly)
    }
}

@Suite("TolerantEnum")
struct TolerantEnumTests {
    @Test func decodesStringsNumbersAndUnknown() throws {
        let decoded = try JSONDecoder().decode([ControlType].self, from: Data(#"["Shock","vibrate",3,0,"Zap",99,"2"]"#.utf8))
        #expect(decoded == [.shock, .vibrate, .sound, .stop, .unknown, .unknown, .vibrate])
    }

    @Test func encodesWireName() throws {
        let data = try JSONEncoder().encode([ControlType.stop, .sound])
        #expect(String(decoding: data, as: UTF8.self) == #"["Stop","Sound"]"#)
    }

    @Test func pauseReasonFromIntOrString() throws {
        let values = try JSONDecoder().decode([PauseReason].self, from: Data(#"[6, 0, "Shocker, Share"]"#.utf8))
        #expect(values == [[.userShare, .publicShare], [], [.shocker, .userShare]])
    }
}

@Suite("Dates")
struct DateTests {
    @Test(arguments: [
        ("2026-10-13T20:00:00Z", 1_791_921_600.0),
        ("2026-10-13T20:00:00.5Z", 1_791_921_600.5),
        ("2026-10-13T20:00:00.1234567Z", 1_791_921_600.1234567),
        ("2026-10-13T22:00:00+02:00", 1_791_921_600.0),
        ("2026-10-13T20:00:00.000+00:00", 1_791_921_600.0),
        ("2026-10-13T20:00:00", 1_791_921_600.0),
        ("1970-01-01T00:00:00Z", 0.0),
        ("2024-02-29T12:00:00-05:30", 1_709_227_800.0),
    ])
    func parses(_ input: String, _ expected: Double) throws {
        let date = try #require(OpenShockDate.parse(input))
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.000_001)
    }

    @Test(arguments: ["", "2026-10-13", "2026-13-01T00:00:00Z", "2026-10-13T20:00:00.Z", "garbage", "2026-10-13T20:00:00Zx"])
    func rejects(_ input: String) {
        #expect(OpenShockDate.parse(input) == nil)
    }
}

@Suite("Control encoding")
struct ControlEncodingTests {
    @Test func restBodyUsesStringsAndClamps() throws {
        let shocker = ShockerID(rawValue: uuid("0F6C1B2A-2222-4C3D-8E9F-000000000001"))
        let request = ControlRequest(shocks: [
            ControlCommand(shocker: shocker, type: .shock, intensity: 150, durationMs: 100),
            .stop(shocker),
        ])
        let json = String(decoding: try JSONEncoder.openShock().encode(request), as: UTF8.self)
        #expect(json == #"{"customName":null,"shocks":[{"duration":300,"exclusive":false,"id":"0f6c1b2a-2222-4c3d-8e9f-000000000001","intensity":100,"type":"Shock"},{"duration":300,"exclusive":false,"id":"0f6c1b2a-2222-4c3d-8e9f-000000000001","intensity":0,"type":"Stop"}]}"#)
    }

    @Test func clampsToShareLimits() {
        let shocker = ShockerID(rawValue: UUID())
        let command = ControlCommand(shocker: shocker, type: .vibrate, intensity: 90, durationMs: 30_000)
            .clamped(to: ShockerLimits(intensity: 40, duration: 5000))
        #expect(command.intensity == 40)
        #expect(command.durationMs == 5000)
    }
}
