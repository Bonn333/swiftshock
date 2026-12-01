import FlatBuffers
import Foundation
import Testing
@testable import SwiftShockKit
import SwiftShockLocalG2

/// Hub → phone messages as firmware 1.6.0-rc.1+ builds them (this file only imports the G2 module,
/// whose type names clash with G1's).
enum G2Messages {
    typealias Payload = OpenShock_Serialization_Local_HubToLocalMessagePayload

    static func wrap(_ type: Payload, _ build: (inout FlatBufferBuilder) -> Offset) -> Data {
        var fbb = FlatBufferBuilder(initialSize: 256)
        let payload = build(&fbb)
        let root = OpenShock_Serialization_Local_HubToLocalMessage.createHubToLocalMessage(&fbb, payloadType: type, payloadOffset: payload)
        fbb.finish(offset: root)
        return fbb.data
    }

    static func network(_ fbb: inout FlatBufferBuilder, ssid: String, bssid: String, rssi: Int8 = -50, saved: Bool = false) -> Offset {
        let ssid = fbb.create(string: ssid)
        let bssid = fbb.create(string: bssid)
        return OpenShock_Serialization_Types_WifiNetwork.createWifiNetwork(
            &fbb, ssidOffset: ssid, bssidOffset: bssid, channel: 6, rssi: rssi, authMode: .wpa2Psk, saved: saved)
    }

    /// A Ready message whose config also carries every secret field the schema has.
    static func ready(linked: Bool = false, txPin: Int8? = 4) -> Data {
        wrap(.readymessage) { fbb in
            let connected = network(&fbb, ssid: "Home", bssid: "AA:BB:CC:DD:EE:01", saved: true)
            let rf: Offset
            if let txPin {
                rf = OpenShock_Serialization_Configuration_RFConfig.createRFConfig(&fbb, txPin: txPin)
            } else {
                let start = OpenShock_Serialization_Configuration_RFConfig.startRFConfig(&fbb) // tx_pin absent
                rf = OpenShock_Serialization_Configuration_RFConfig.endRFConfig(&fbb, start: start)
            }
            let ssid = fbb.create(string: "Home")
            let password = fbb.create(string: "wifi-secret-1")
            let credentials = OpenShock_Serialization_Configuration_WiFiCredentials.createWiFiCredentials(
                &fbb, id: 1, ssidOffset: ssid, passwordOffset: password)
            let credentialsVector = fbb.createVector(ofOffsets: [credentials])
            let hostname = fbb.create(string: "OpenShock")
            let apPassword = fbb.create(string: "ap-secret-2")
            let wifi = OpenShock_Serialization_Configuration_WiFiConfig.createWiFiConfig(
                &fbb, hostnameOffset: hostname, credentialsVectorOffset: credentialsVector, apPasswordOffset: apPassword)
            let portal = OpenShock_Serialization_Configuration_CaptivePortalConfig.createCaptivePortalConfig(&fbb, alwaysEnabled: true)
            let domain = fbb.create(string: "api.openshock.app")
            let token = fbb.create(string: "auth-secret-3")
            let backend = OpenShock_Serialization_Configuration_BackendConfig.createBackendConfig(
                &fbb, domainOffset: domain, authTokenOffset: token)
            let estop = OpenShock_Serialization_Configuration_EStopConfig.createEStopConfig(&fbb, enabled: true, gpioPin: -1)
            let apiKey = fbb.create(string: "lan-secret-4")
            let lan = OpenShock_Serialization_Configuration_LanConfig.createLanConfig(&fbb, apiKeyEnabled: true, apiKeyOffset: apiKey)
            let config = OpenShock_Serialization_Configuration_HubConfig.createHubConfig(
                &fbb, rfOffset: rf, wifiOffset: wifi, captivePortalOffset: portal, backendOffset: backend,
                estopOffset: estop, lanOffset: lan)
            return OpenShock_Serialization_Local_ReadyMessage.createReadyMessage(
                &fbb, poggies: true, connectedWifiOffset: connected, accountLinked: linked, configOffset: config)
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

    static func linkStatus(_ linked: Bool) -> Data {
        wrap(.accountlinkstatusevent) { OpenShock_Serialization_Local_AccountLinkStatusEvent.createAccountLinkStatusEvent(&$0, linked: linked) }
    }
}

@Suite("LocalProtocolG2")
struct LocalProtocolG2Tests {
    let home = LocalWiFiNetwork(ssid: "Home", bssid: "AA:BB:CC:DD:EE:01", channel: 6, rssi: -50, security: .wpa2PSK, isSaved: true)

    @Test func readyMessage() throws {
        let message = try #require(LocalProtocolG2.decode(G2Messages.ready(linked: true)))
        let expected = LocalHubReady(
            connectedNetwork: home, isAccountLinked: true,
            config: LocalHubConfig(rfTxPin: 4, eStopEnabled: true, eStopPin: nil, captivePortalAlwaysEnabled: true,
                                   backendDomain: "api.openshock.app", hostname: "OpenShock", savedNetworks: ["Home"]))
        #expect(message == .event(.ready(expected)))
    }

    @Test func readyNeverExposesSecrets() throws {
        let message = try #require(LocalProtocolG2.decode(G2Messages.ready()))
        let text = String(describing: message) + String(reflecting: message)
        for secret in ["wifi-secret-1", "ap-secret-2", "auth-secret-3", "lan-secret-4"] {
            #expect(!text.contains(secret), "\(secret) leaked")
        }
    }

    /// Firmware 1.6.0 omits pin 0, its schema's default.
    @Test func absentPinIsGPIO0() throws {
        guard case .event(.ready(let ready))? = LocalProtocolG2.decode(G2Messages.ready(txPin: nil)) else {
            Issue.record("expected ready")
            return
        }
        #expect(ready.config?.rfTxPin == 0)
    }

    /// Firmware 1.6.0 writes an unset pin (GPIO_NUM_NC) as -1.
    @Test func negativePinIsNotSet() throws {
        guard case .event(.ready(let ready))? = LocalProtocolG2.decode(G2Messages.ready(txPin: -1)) else {
            Issue.record("expected ready")
            return
        }
        #expect(ready.config?.rfTxPin == nil)
    }

    @Test func otherPayloads() {
        #expect(LocalProtocolG2.decode(G2Messages.error("boom")) == .event(.error("boom")))
        #expect(LocalProtocolG2.decode(G2Messages.scanStatus(.inprogress)) == .event(.wifiScanStatus(.inProgress)))
        #expect(LocalProtocolG2.decode(G2Messages.gotIP("192.168.1.20")) == .event(.wifiGotIP("192.168.1.20")))
        #expect(LocalProtocolG2.decode(G2Messages.lostIP("192.168.1.20")) == .event(.wifiLostIP("192.168.1.20")))
        #expect(LocalProtocolG2.decode(G2Messages.linkStatus(true)) == .event(.accountLinkStatus(true)))
        let event = LocalProtocolG2.decode(G2Messages.networks(.lost, [("Cafe", "AA:BB:CC:DD:EE:02")]))
        let cafe = LocalWiFiNetwork(ssid: "Cafe", bssid: "AA:BB:CC:DD:EE:02", channel: 6, rssi: -50, security: .wpa2PSK, isSaved: false)
        #expect(event == .event(.wifiNetworks(.lost, [cafe])))
    }

    @Test func invalidBytesAreRejected() {
        #expect(LocalProtocolG2.decode(Data([0x01, 0x02, 0x03])) == nil)
        #expect(LocalProtocolG2.decode(Data()) == nil)
    }
}
