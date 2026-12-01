internal import FlatBuffers
import Foundation
internal import SwiftShockLocalG1

/// Encodes commands for and decodes messages from firmware 1.5.x and older (schema @ the `SchemasG1`
/// submodule, `aaceae1`). These hubs take every command as a `LocalToHubMessage` on the WebSocket.
/// Only the setup commands are encoded; OTA, RF pin and E-Stop commands are left out on purpose.
enum LocalProtocolG1 {
    // MARK: Commands

    static func wifiScan(run: Bool) -> Data {
        message(.wifiscancommand) { OpenShock_Serialization_Local_WifiScanCommand.createWifiScanCommand(&$0, run: run) }
    }

    /// The firmware saves and connects in one step (`connect` is ignored by 1.5.x, sent for clarity).
    static func wifiSave(ssid: String, password: String) -> Data {
        message(.wifinetworksavecommand) { fbb in
            let ssid = fbb.create(string: ssid)
            let password = fbb.create(string: password)
            return OpenShock_Serialization_Local_WifiNetworkSaveCommand.createWifiNetworkSaveCommand(
                &fbb, ssidOffset: ssid, passwordOffset: password, connect: true)
        }
    }

    static func wifiConnect(ssid: String) -> Data {
        message(.wifinetworkconnectcommand) { fbb in
            let ssid = fbb.create(string: ssid)
            return OpenShock_Serialization_Local_WifiNetworkConnectCommand.createWifiNetworkConnectCommand(&fbb, ssidOffset: ssid)
        }
    }

    static func wifiForget(ssid: String) -> Data {
        message(.wifinetworkforgetcommand) { fbb in
            let ssid = fbb.create(string: ssid)
            return OpenShock_Serialization_Local_WifiNetworkForgetCommand.createWifiNetworkForgetCommand(&fbb, ssidOffset: ssid)
        }
    }

    static func accountLink(code: String) -> Data {
        message(.accountlinkcommand) { fbb in
            let code = fbb.create(string: code)
            return OpenShock_Serialization_Local_AccountLinkCommand.createAccountLinkCommand(&fbb, codeOffset: code)
        }
    }

    private static func message(
        _ type: OpenShock_Serialization_Local_LocalToHubMessagePayload, _ payload: (inout FlatBufferBuilder) -> Offset
    ) -> Data {
        var fbb = FlatBufferBuilder(initialSize: 128)
        let payloadOffset = payload(&fbb)
        let root = OpenShock_Serialization_Local_LocalToHubMessage.createLocalToHubMessage(
            &fbb, payloadType: type, payloadOffset: payloadOffset)
        fbb.finish(offset: root)
        return fbb.data
    }

    // MARK: Messages

    /// `nil` for a buffer that fails FlatBuffers verification.
    static func decode(_ data: Data) -> LocalHubMessage? {
        var buffer = ByteBuffer(data: data)
        guard let message: OpenShock_Serialization_Local_HubToLocalMessage = try? getCheckedRoot(byteBuffer: &buffer) else {
            return nil
        }
        switch message.payloadType {
        case .readymessage:
            guard let ready = message.payload(type: OpenShock_Serialization_Local_ReadyMessage.self) else { return nil }
            return .event(.ready(LocalHubReady(
                connectedNetwork: ready.connectedWifi.map(network),
                isAccountLinked: ready.accountLinked,
                config: ready.config.map(config))))
        case .errormessage:
            guard let error = message.payload(type: OpenShock_Serialization_Local_ErrorMessage.self) else { return nil }
            return .event(.error(error.message ?? ""))
        case .wifiscanstatusmessage:
            guard let scan = message.payload(type: OpenShock_Serialization_Local_WifiScanStatusMessage.self),
                  let status = LocalWiFiScanStatus(rawValue: scan.status.rawValue) else { return nil }
            return .event(.wifiScanStatus(status))
        case .wifinetworkevent:
            guard let event = message.payload(type: OpenShock_Serialization_Local_WifiNetworkEvent.self),
                  let change = LocalWiFiNetworkChange(rawValue: event.eventType.rawValue) else { return nil }
            return .event(.wifiNetworks(change, event.networks.map(network)))
        case .wifigotipevent:
            guard let event = message.payload(type: OpenShock_Serialization_Local_WifiGotIpEvent.self) else { return nil }
            return .event(.wifiGotIP(event.ip ?? ""))
        case .wifilostipevent:
            guard let event = message.payload(type: OpenShock_Serialization_Local_WifiLostIpEvent.self) else { return nil }
            return .event(.wifiLostIP(event.ip ?? ""))
        case .accountlinkcommandresult:
            guard let result = message.payload(type: OpenShock_Serialization_Local_AccountLinkCommandResult.self) else { return nil }
            return .accountLinkResult(rejection(result.result))
        case .setrftxpincommandresult, .setestopenabledcommandresult, .setestoppincommandresult, .none_:
            return .ignored
        }
    }

    private static func rejection(_ code: OpenShock_Serialization_Local_AccountLinkResultCode) -> LocalHubRejection? {
        switch code {
        case .success: nil
        case .coderequired: .codeRequired
        case .invalidcodelength: .invalidCodeLength
        case .nointernetconnection: .noInternetConnection
        case .invalidcode: .invalidCode
        case .ratelimited: .rateLimited
        case .internalerror: .internalError
        }
    }

    private static func network(_ n: OpenShock_Serialization_Types_WifiNetwork) -> LocalWiFiNetwork {
        LocalWiFiNetwork(ssid: n.ssid ?? "", bssid: n.bssid ?? "", channel: Int(n.channel), rssi: Int(n.rssi),
                         security: LocalWiFiSecurity(wire: n.authMode.rawValue), isSaved: n.saved)
    }

    // Reads no secret fields (Wi-Fi passwords, backend auth_token).
    private static func config(_ c: OpenShock_Serialization_Configuration_HubConfig) -> LocalHubConfig {
        LocalHubConfig(
            rfTxPin: c.rf.flatMap { LocalHubConfig.pin($0.txPin) },
            eStopEnabled: c.estop?.enabled ?? false,
            eStopPin: c.estop.flatMap { LocalHubConfig.pin($0.gpioPin) },
            captivePortalAlwaysEnabled: c.captivePortal?.alwaysEnabled ?? false,
            backendDomain: c.backend?.domain.nonEmpty,
            hostname: c.wifi?.hostname.nonEmpty,
            savedNetworks: c.wifi.map { $0.credentials.compactMap(\.ssid) } ?? [])
    }
}
