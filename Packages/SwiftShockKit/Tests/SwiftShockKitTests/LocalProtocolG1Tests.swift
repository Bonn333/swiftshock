import FlatBuffers
import Foundation
import Testing
@testable import SwiftShockKit
import SwiftShockLocalG1

/// Hub → phone messages as firmware 1.5.x builds them, and readers for the commands it receives
/// (this file only imports the G1 module, whose type names clash with G2's).
enum G1Messages {
    typealias Payload = OpenShock_Serialization_Local_HubToLocalMessagePayload

    static func wrap(_ type: Payload, _ build: (inout FlatBufferBuilder) -> Offset) -> Data {
        var fbb = FlatBufferBuilder(initialSize: 256)
        let payload = build(&fbb)
        let root = OpenShock_Serialization_Local_HubToLocalMessage.createHubToLocalMessage(&fbb, payloadType: type, payloadOffset: payload)
        fbb.finish(offset: root)
        return fbb.data
    }

    static func network(_ fbb: inout FlatBufferBuilder, ssid: String, bssid: String) -> Offset {
        let ssid = fbb.create(string: ssid)
        let bssid = fbb.create(string: bssid)
        return OpenShock_Serialization_Types_WifiNetwork.createWifiNetwork(
            &fbb, ssidOffset: ssid, bssidOffset: bssid, channel: 11, rssi: -70, authMode: .wpa2Wpa3Psk, saved: false)
    }

    /// `txPin` 0 is a real pin for 1.5.x: its schema default is 0, so the field is simply absent.
    static func ready(txPin: Int8 = 0) -> Data {
        wrap(.readymessage) { fbb in
            let rf = OpenShock_Serialization_Configuration_RFConfig.createRFConfig(&fbb, txPin: txPin)
            let ssid = fbb.create(string: "Home")
            let password = fbb.create(string: "g1-wifi-secret")
            let credentials = OpenShock_Serialization_Configuration_WiFiCredentials.createWiFiCredentials(
                &fbb, id: 1, ssidOffset: ssid, passwordOffset: password)
            let vector = fbb.createVector(ofOffsets: [credentials])
            let wifi = OpenShock_Serialization_Configuration_WiFiConfig.createWiFiConfig(&fbb, credentialsVectorOffset: vector)
            let token = fbb.create(string: "g1-auth-secret")
            let backend = OpenShock_Serialization_Configuration_BackendConfig.createBackendConfig(&fbb, authTokenOffset: token)
            let estop = OpenShock_Serialization_Configuration_EStopConfig.createEStopConfig(&fbb, enabled: false, gpioPin: -1)
            let config = OpenShock_Serialization_Configuration_HubConfig.createHubConfig(
                &fbb, rfOffset: rf, wifiOffset: wifi, backendOffset: backend, estopOffset: estop)
            return OpenShock_Serialization_Local_ReadyMessage.createReadyMessage(&fbb, poggies: true, accountLinked: false, configOffset: config)
        }
    }

    static func networks(_ change: OpenShock_Serialization_Types_WifiNetworkEventType, _ list: [(String, String)]) -> Data {
        wrap(.wifinetworkevent) { fbb in
            let offsets = list.map { network(&fbb, ssid: $0.0, bssid: $0.1) }
            let vector = fbb.createVector(ofOffsets: offsets)
            return OpenShock_Serialization_Local_WifiNetworkEvent.createWifiNetworkEvent(&fbb, eventType: change, networksVectorOffset: vector)
        }
    }

    static func error(_ text: String) -> Data {
        wrap(.errormessage) { fbb in
            let text = fbb.create(string: text)
            return OpenShock_Serialization_Local_ErrorMessage.createErrorMessage(&fbb, messageOffset: text)
        }
    }

    static func scanStatus(_ status: OpenShock_Serialization_Types_WifiScanStatus) -> Data {
        wrap(.wifiscanstatusmessage) { OpenShock_Serialization_Local_WifiScanStatusMessage.createWifiScanStatusMessage(&$0, status: status) }
    }

    static func gotIP(_ ip: String) -> Data {
        wrap(.wifigotipevent) { fbb in
            let ip = fbb.create(string: ip)
            return OpenShock_Serialization_Local_WifiGotIpEvent.createWifiGotIpEvent(&fbb, ipOffset: ip)
        }
    }

    static func lostIP(_ ip: String) -> Data {
        wrap(.wifilostipevent) { fbb in
            let ip = fbb.create(string: ip)
            return OpenShock_Serialization_Local_WifiLostIpEvent.createWifiLostIpEvent(&fbb, ipOffset: ip)
        }
    }

    static func linkResult(_ code: OpenShock_Serialization_Local_AccountLinkResultCode) -> Data {
        wrap(.accountlinkcommandresult) { OpenShock_Serialization_Local_AccountLinkCommandResult.createAccountLinkCommandResult(&$0, result: code) }
    }

    /// For files that cannot name the G1 types (`AccountLinkResultCode` raw value).
    static func linkResult(raw: UInt8) -> Data {
        linkResult(OpenShock_Serialization_Local_AccountLinkResultCode(rawValue: raw)!)
    }

    static func rfPinResult() -> Data {
        wrap(.setrftxpincommandresult) { OpenShock_Serialization_Local_SetRfTxPinCommandResult.createSetRfTxPinCommandResult(&$0, pin: 4) }
    }

    /// A command as the hub would read it: payload type name and its fields.
    struct Command: Equatable {
        var type: String
        var fields: [String: String] = [:]
    }

    static func command(_ data: Data) throws -> Command {
        var buffer = ByteBuffer(data: data)
        let message: OpenShock_Serialization_Local_LocalToHubMessage = try getCheckedRoot(byteBuffer: &buffer)
        switch message.payloadType {
        case .wifiscancommand:
            let c = try #require(message.payload(type: OpenShock_Serialization_Local_WifiScanCommand.self))
            return Command(type: "WifiScanCommand", fields: ["run": "\(c.run)"])
        case .wifinetworksavecommand:
            let c = try #require(message.payload(type: OpenShock_Serialization_Local_WifiNetworkSaveCommand.self))
            return Command(type: "WifiNetworkSaveCommand",
                           fields: ["ssid": c.ssid ?? "-", "password": c.password ?? "-", "connect": "\(c.connect)"])
        case .wifinetworkconnectcommand:
            let c = try #require(message.payload(type: OpenShock_Serialization_Local_WifiNetworkConnectCommand.self))
            return Command(type: "WifiNetworkConnectCommand", fields: ["ssid": c.ssid ?? "-"])
        case .wifinetworkforgetcommand:
            let c = try #require(message.payload(type: OpenShock_Serialization_Local_WifiNetworkForgetCommand.self))
            return Command(type: "WifiNetworkForgetCommand", fields: ["ssid": c.ssid ?? "-"])
        case .accountlinkcommand:
            let c = try #require(message.payload(type: OpenShock_Serialization_Local_AccountLinkCommand.self))
            return Command(type: "AccountLinkCommand", fields: ["code": c.code ?? "-"])
        default:
            return Command(type: "other(\(message.payloadType.rawValue))")
        }
    }
}

@Suite("LocalProtocolG1")
struct LocalProtocolG1Tests {
    @Test func readyMessage() throws {
        let message = try #require(LocalProtocolG1.decode(G1Messages.ready()))
        let expected = LocalHubReady(
            connectedNetwork: nil, isAccountLinked: false,
            config: LocalHubConfig(rfTxPin: 0, eStopEnabled: false, eStopPin: nil, savedNetworks: ["Home"]))
        #expect(message == .event(.ready(expected)))
        let text = String(describing: message) + String(reflecting: message)
        #expect(!text.contains("g1-wifi-secret"))
        #expect(!text.contains("g1-auth-secret"))
    }

    @Test func otherPayloads() {
        #expect(LocalProtocolG1.decode(G1Messages.error("network_not_found")) == .event(.error("network_not_found")))
        #expect(LocalProtocolG1.decode(G1Messages.scanStatus(.completed)) == .event(.wifiScanStatus(.completed)))
        #expect(LocalProtocolG1.decode(G1Messages.gotIP("10.0.0.7")) == .event(.wifiGotIP("10.0.0.7")))
        #expect(LocalProtocolG1.decode(G1Messages.lostIP("10.0.0.7")) == .event(.wifiLostIP("10.0.0.7")))
        let event = LocalProtocolG1.decode(G1Messages.networks(.discovered, [("Cafe", "AA:BB:CC:DD:EE:02")]))
        let cafe = LocalWiFiNetwork(ssid: "Cafe", bssid: "AA:BB:CC:DD:EE:02", channel: 11, rssi: -70, security: .wpa2WPA3PSK, isSaved: false)
        #expect(event == .event(.wifiNetworks(.discovered, [cafe])))
        #expect(LocalProtocolG1.decode(G1Messages.rfPinResult()) == .ignored)
        #expect(LocalProtocolG1.decode(Data([0xFF, 0x00])) == nil)
    }

    /// Raw `AccountLinkResultCode` values (schema @ aaceae1) and what they map to.
    @Test(arguments: [
        (UInt8(0), LocalHubRejection?.none),
        (1, .codeRequired),
        (2, .invalidCodeLength),
        (3, .noInternetConnection),
        (4, .invalidCode),
        (5, .rateLimited),
        (6, .internalError),
    ])
    func accountLinkResults(raw: UInt8, expected: LocalHubRejection?) throws {
        let code = try #require(OpenShock_Serialization_Local_AccountLinkResultCode(rawValue: raw))
        #expect(LocalProtocolG1.decode(G1Messages.linkResult(code)) == .accountLinkResult(expected))
    }

    @Test func commands() throws {
        #expect(try G1Messages.command(LocalProtocolG1.wifiScan(run: true)) == .init(type: "WifiScanCommand", fields: ["run": "true"]))
        #expect(try G1Messages.command(LocalProtocolG1.wifiScan(run: false)) == .init(type: "WifiScanCommand", fields: ["run": "false"]))
        #expect(try G1Messages.command(LocalProtocolG1.wifiSave(ssid: "Dom Łódź", password: "hunter22")) == .init(
            type: "WifiNetworkSaveCommand", fields: ["ssid": "Dom Łódź", "password": "hunter22", "connect": "true"]))
        #expect(try G1Messages.command(LocalProtocolG1.wifiConnect(ssid: "Home")) == .init(type: "WifiNetworkConnectCommand", fields: ["ssid": "Home"]))
        #expect(try G1Messages.command(LocalProtocolG1.wifiForget(ssid: "Home")) == .init(type: "WifiNetworkForgetCommand", fields: ["ssid": "Home"]))
        #expect(try G1Messages.command(LocalProtocolG1.accountLink(code: "123456")) == .init(type: "AccountLinkCommand", fields: ["code": "123456"]))
    }

    /// Golden bytes: union index 1 (`WifiScanCommand`) with `run = true`, as 1.5.x firmware expects.
    @Test func scanCommandBytes() {
        let hex = LocalProtocolG1.wifiScan(run: true).map { String(format: "%02x", $0) }.joined()
        #expect(hex == Self.scanRunTrueHex)
    }

    /// Root table at 12; `payload_type` byte 21 = 0x01; payload table at 28 (vtable at 22); `run` byte 35 = 0x01.
    static let scanRunTrueHex = "0c00000008000a0009000400080000000c00000000010600080007000600000000000001"
}
