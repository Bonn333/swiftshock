internal import FlatBuffers
import Foundation
internal import SwiftShockLocalG2

/// Decodes `HubToLocalMessage` from firmware 1.6.0-rc.1 and newer (schema @ the `Schemas` submodule).
/// Commands for these hubs go over HTTP, so there is no encoder here.
enum LocalProtocolG2 {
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
        case .accountlinkstatusevent:
            guard let event = message.payload(type: OpenShock_Serialization_Local_AccountLinkStatusEvent.self) else { return nil }
            return .event(.accountLinkStatus(event.linked))
        case .none_:
            return .ignored
        }
    }

    private static func network(_ n: OpenShock_Serialization_Types_WifiNetwork) -> LocalWiFiNetwork {
        LocalWiFiNetwork(ssid: n.ssid ?? "", bssid: n.bssid ?? "", channel: Int(n.channel), rssi: Int(n.rssi),
                         security: LocalWiFiSecurity(wire: n.authMode.rawValue), isSaved: n.saved)
    }

    // Reads no secret fields (Wi-Fi passwords, backend auth_token, LAN api_key, AP password).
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

/// A decoded hub message, independent of the firmware generation.
enum LocalHubMessage: Sendable, Equatable {
    case event(LocalHubEvent)
    /// 1.5.x only: the answer to `AccountLinkCommand`; `nil` means success.
    case accountLinkResult(LocalHubRejection?)
    /// A valid message this client does not use.
    case ignored
}

extension Optional<String> {
    var nonEmpty: String? { self.flatMap { $0.isEmpty ? nil : $0 } }
}
