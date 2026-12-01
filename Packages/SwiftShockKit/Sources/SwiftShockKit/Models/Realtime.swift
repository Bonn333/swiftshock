import Foundation
import Tagged

/// Online state of a hub (SignalR `DeviceStatus`).
public struct DeviceStatus: Hashable, Sendable {
    public var hub: HubID
    public var isOnline: Bool
    public var firmwareVersion: String?

    public init(hub: HubID, isOnline: Bool, firmwareVersion: String? = nil) {
        self.hub = hub
        self.isOnline = isOnline
        self.firmwareVersion = firmwareVersion
    }
}

/// A hub's data changed; reload `GET /1/shockers/own` (SignalR `DeviceUpdate`).
public struct DeviceUpdate: Hashable, Sendable {
    public var hub: HubID
    public var kind: DeviceUpdateKind

    public init(hub: HubID, kind: DeviceUpdateKind) {
        self.hub = hub
        self.kind = kind
    }
}

/// A command that was just executed on one shocker (element of SignalR `Log`).
public struct ControlLog: Hashable, Sendable {
    public var shocker: ShockerID
    public var shockerName: String
    public var type: ControlType
    public var intensity: Int
    /// Milliseconds.
    public var duration: Int
    public var executedAt: Date

    public init(shocker: ShockerID, shockerName: String, type: ControlType, intensity: Int, duration: Int, executedAt: Date) {
        self.shocker = shocker
        self.shockerName = shockerName
        self.type = type
        self.intensity = intensity
        self.duration = duration
        self.executedAt = executedAt
    }
}

/// SignalR `Log(sender, logs)`: someone (maybe me) controlled my shockers.
public struct ControlLogEvent: Hashable, Sendable {
    public var sender: ControlLogSender
    /// SignalR connection id of the sender; equals `UserHubClient.connectionID` for my own commands.
    public var senderConnectionID: String?
    public var logs: [ControlLog]

    public init(sender: ControlLogSender, senderConnectionID: String?, logs: [ControlLog]) {
        self.sender = sender
        self.senderConnectionID = senderConnectionID
        self.logs = logs
    }
}

/// `GET /2/devices/{hubId}/lcg`: the Live Control Gateway a hub is connected to.
public struct LiveGatewayInfo: Codable, Hashable, Sendable {
    public var host: String
    public var port: Int
    /// Base path prefix, e.g. `"/gateway"`, or empty.
    public var pathPrefix: String
    /// ISO 3166-1 alpha-2, e.g. `"DE"`.
    public var country: String

    public init(host: String, port: Int = 443, pathPrefix: String = "", country: String = "XX") {
        self.host = host
        self.port = port
        self.pathPrefix = pathPrefix
        self.country = country
    }

    private enum CodingKeys: String, CodingKey { case host, port, pathPrefix, country }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 443
        pathPrefix = try c.decodeIfPresent(String.self, forKey: .pathPrefix) ?? ""
        country = try c.decodeIfPresent(String.self, forKey: .country) ?? "XX"
    }

    /// `wss://{host}[:{port}]{pathPrefix}/1/ws/live/{hubId}?tps={tps}`.
    public func liveURL(hub: HubID, tps: Int = 10) -> URL? {
        var components = URLComponents()
        components.scheme = "wss"
        components.host = host
        if port != 443 { components.port = port }
        var prefix = pathPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !prefix.isEmpty { prefix = "/" + prefix }
        components.path = "\(prefix)/1/ws/live/\(hub.wireString)"
        components.queryItems = [URLQueryItem(name: "tps", value: String(min(max(tps, 1), 10)))]
        return components.url
    }
}
