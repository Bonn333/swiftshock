import Foundation

/// Which local setup protocol a hub speaks. The hub never reports its firmware version locally, so
/// `LocalHubClient` detects this from how the hub answers.
public enum LocalHubGeneration: Sendable, Hashable {
    /// Firmware 1.5.x and older: commands and events are FlatBuffers messages on `ws://<hub>:81/ws`.
    case g1
    /// Firmware 1.6.0-rc.1: commands over HTTP (`/api/*`), events on `ws://<hub>:81/ws`.
    case g2
    /// Newer firmware (after 1.6.0-rc.1): commands over HTTP (`/api/*`), events on `ws://<hub>/ws`.
    case g3
}

/// Wi-Fi security of a network seen by the hub. Raw values are the schema's `WifiAuthMode`.
public enum LocalWiFiSecurity: UInt8, Sendable, Hashable, CaseIterable {
    case open, wep, wpaPSK, wpa2PSK, wpaWPA2PSK, wpa2Enterprise, wpa3PSK, wpa2WPA3PSK, wapiPSK, unknown

    init(wire: UInt8) { self = Self(rawValue: wire) ?? .unknown }

    public var isOpen: Bool { self == .open }

    public var displayName: String {
        switch self {
        case .open: "Open"
        case .wep: "WEP"
        case .wpaPSK: "WPA"
        case .wpa2PSK: "WPA2"
        case .wpaWPA2PSK: "WPA/WPA2"
        case .wpa2Enterprise: "WPA2 Enterprise"
        case .wpa3PSK: "WPA3"
        case .wpa2WPA3PSK: "WPA2/WPA3"
        case .wapiPSK: "WAPI"
        case .unknown: "Unknown"
        }
    }
}

/// A Wi-Fi network the hub can see (or is connected to).
public struct LocalWiFiNetwork: Sendable, Hashable, Identifiable {
    /// Empty for hidden networks.
    public var ssid: String
    /// Access point MAC, as the hub formats it.
    public var bssid: String
    public var channel: Int
    /// Signal strength in dBm.
    public var rssi: Int
    public var security: LocalWiFiSecurity
    /// The hub has credentials for this SSID.
    public var isSaved: Bool

    public var id: String { bssid }

    public init(ssid: String, bssid: String, channel: Int, rssi: Int, security: LocalWiFiSecurity, isSaved: Bool) {
        self.ssid = ssid
        self.bssid = bssid
        self.channel = channel
        self.rssi = rssi
        self.security = security
        self.isSaved = isSaved
    }
}

/// Raw values are the schema's `WifiScanStatus`.
public enum LocalWiFiScanStatus: UInt8, Sendable, Hashable {
    case started, inProgress, completed, timedOut, aborted, error
}

/// What happened to the networks in a `LocalHubEvent.wifiNetworks` event. Raw values are the
/// schema's `WifiNetworkEventType`.
public enum LocalWiFiNetworkChange: UInt8, Sendable, Hashable {
    case discovered, updated, lost, saved, removed, connected, disconnected
}

/// Read-only summary of the hub's stored configuration. Secrets (Wi-Fi passwords, the backend
/// token, the LAN API key) are never part of it.
public struct LocalHubConfig: Sendable, Hashable {
    /// RF transmitter GPIO, `nil` when not set.
    public var rfTxPin: Int?
    public var eStopEnabled: Bool
    /// E-Stop button GPIO, `nil` when not set.
    public var eStopPin: Int?
    /// The setup portal stays open even when the hub is online.
    public var captivePortalAlwaysEnabled: Bool
    public var backendDomain: String?
    public var hostname: String?
    /// SSIDs the hub has credentials for.
    public var savedNetworks: [String]

    public init(
        rfTxPin: Int? = nil, eStopEnabled: Bool = false, eStopPin: Int? = nil, captivePortalAlwaysEnabled: Bool = false,
        backendDomain: String? = nil, hostname: String? = nil, savedNetworks: [String] = []
    ) {
        self.rfTxPin = rfTxPin
        self.eStopEnabled = eStopEnabled
        self.eStopPin = eStopPin
        self.captivePortalAlwaysEnabled = captivePortalAlwaysEnabled
        self.backendDomain = backendDomain
        self.hostname = hostname
        self.savedNetworks = savedNetworks
    }

    /// GPIO numbers below 0 mean "not set". Both firmware generations write "not set" as -1 and omit
    /// pin 0 (their schemas' default), so an absent field is GPIO 0.
    static func pin(_ value: Int8) -> Int? { value >= 0 ? Int(value) : nil }
}

/// The hub's greeting, sent right after the setup WebSocket opens.
public struct LocalHubReady: Sendable, Hashable {
    public var connectedNetwork: LocalWiFiNetwork?
    /// The hub has a backend token (it may not be verified yet).
    public var isAccountLinked: Bool
    public var config: LocalHubConfig?

    public init(connectedNetwork: LocalWiFiNetwork? = nil, isAccountLinked: Bool = false, config: LocalHubConfig? = nil) {
        self.connectedNetwork = connectedNetwork
        self.isAccountLinked = isAccountLinked
        self.config = config
    }
}

/// Messages from the hub's setup WebSocket.
public enum LocalHubEvent: Sendable, Hashable {
    case ready(LocalHubReady)
    /// Error text from the hub, e.g. `network_not_found` from 1.5.x firmware.
    case error(String)
    case wifiScanStatus(LocalWiFiScanStatus)
    /// Right after `.ready` the hub sends every known network as `.discovered`, then changes.
    case wifiNetworks(LocalWiFiNetworkChange, [LocalWiFiNetwork])
    /// The hub joined a Wi-Fi network and got this IP address.
    case wifiGotIP(String)
    case wifiLostIP(String)
    /// The hub verified its backend token against the server (newer firmware only; sent once
    /// linking worked and the hub can reach the server).
    case accountLinkStatus(Bool)
    /// The setup WebSocket closed (hub went away, portal closed, or the phone left the network).
    case disconnected
}

/// Why the hub refused a request. Compare against the static members, e.g.
/// `catch LocalHubError.rejected(.invalidCode)`.
public struct LocalHubRejection: RawRepresentable, Sendable, Hashable {
    /// The firmware's error code, e.g. `"InvalidCode"`.
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let codeRequired = Self(rawValue: "CodeRequired")
    public static let invalidCodeLength = Self(rawValue: "InvalidCodeLength")
    public static let noInternetConnection = Self(rawValue: "NoInternetConnection")
    public static let invalidCode = Self(rawValue: "InvalidCode")
    public static let requestFailed = Self(rawValue: "RequestFailed")
    public static let requestTimedOut = Self(rawValue: "RequestTimedOut")
    public static let serverError = Self(rawValue: "ServerError")
    public static let invalidResponse = Self(rawValue: "InvalidResponse")
    public static let configSaveFailed = Self(rawValue: "ConfigSaveFailed")
    public static let rateLimited = Self(rawValue: "RateLimited")
    public static let internalError = Self(rawValue: "InternalError")
    public static let missingSsid = Self(rawValue: "MissingSsid")
    public static let invalidSsid = Self(rawValue: "InvalidSsid")
    public static let passwordTooShort = Self(rawValue: "PasswordTooShort")
    public static let passwordTooLong = Self(rawValue: "PasswordTooLong")
    public static let missingParam = Self(rawValue: "MissingParam")
    public static let invalidParam = Self(rawValue: "InvalidParam")

    /// English text, based on the hub's own setup page (`frontend/src/lib/api.ts`).
    public var message: String {
        switch self {
        case .codeRequired: "Enter the pair code."
        case .invalidCodeLength: "The pair code must have 6 digits."
        case .noInternetConnection: "The hub is not connected to the internet yet."
        case .invalidCode: "The pair code is invalid or expired."
        case .requestFailed: "The hub could not reach the OpenShock server."
        case .requestTimedOut: "The hub's request to the OpenShock server timed out."
        case .serverError: "The OpenShock server returned an unexpected response."
        case .invalidResponse: "The OpenShock server sent an invalid response."
        case .configSaveFailed: "The hub could not save its settings."
        case .rateLimited: "Too many attempts. Wait a minute and try again."
        case .internalError: "The hub reported an internal error."
        case .missingSsid: "Enter the network name."
        case .invalidSsid: "The network name is too long."
        case .passwordTooShort: "The Wi-Fi password must have at least 8 characters."
        case .passwordTooLong: "The Wi-Fi password can have at most 63 characters."
        case .missingParam, .invalidParam: "The hub rejected the request."
        default: "The hub rejected the request (\(rawValue))."
        }
    }
}

/// Errors from `LocalHubClient`, with English messages.
public enum LocalHubError: Error, Sendable, Hashable, LocalizedError {
    /// Nothing answered at the hub's address: the phone is not on the hub's network, or Local
    /// Network access is denied.
    case notReachable
    /// Something answered, but not with a supported setup protocol.
    case unsupportedFirmware
    /// `connect()` has not succeeded, or the connection closed.
    case notConnected
    case timedOut
    case rejected(LocalHubRejection)
    /// The hub answered with an unexpected HTTP status and no error code.
    case invalidResponse(status: Int)

    public var errorDescription: String? {
        switch self {
        case .notReachable:
            "Can't reach the hub. Join the hub's \"OpenShock-…\" Wi-Fi network and allow Local Network access for SwiftShock in Settings."
        case .unsupportedFirmware:
            "This network doesn't look like an OpenShock hub in setup mode, or its firmware is not supported."
        case .notConnected: "Not connected to the hub."
        case .timedOut: "The hub did not answer in time."
        case .rejected(let rejection): rejection.message
        case .invalidResponse(let status): "The hub sent an unexpected response (HTTP \(status))."
        }
    }
}

/// The hub's Wi-Fi list, kept up to date from `LocalHubEvent.wifiNetworks` the same way the hub's own
/// setup page does it (keyed by BSSID; saved state is per SSID; hidden networks are skipped).
public struct LocalWiFiNetworkList: Sendable, Hashable {
    public private(set) var networks: [String: LocalWiFiNetwork] = [:]

    public init() {}

    /// Networks with a name, strongest signal first.
    public var sorted: [LocalWiFiNetwork] {
        networks.values.sorted { $0.rssi != $1.rssi ? $0.rssi > $1.rssi : $0.ssid < $1.ssid }
    }

    public mutating func apply(_ change: LocalWiFiNetworkChange, _ list: [LocalWiFiNetwork]) {
        for network in list {
            switch change {
            case .discovered, .updated, .connected, .disconnected:
                guard !network.ssid.isEmpty, !network.bssid.isEmpty else { continue }
                networks[network.bssid] = network
            case .lost:
                networks[network.bssid] = nil
            case .saved, .removed:
                // Credentials are per SSID; the event's BSSID may be zeroed for unscanned networks.
                for (bssid, known) in networks where known.ssid == network.ssid {
                    networks[bssid]?.isSaved = change == .saved
                }
            }
        }
    }

    /// Call on `.ready`: the hub re-sends its whole list afterwards.
    public mutating func removeAll() { networks.removeAll() }
}
