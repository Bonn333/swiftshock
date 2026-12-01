import Foundation
import Tagged

/// Who sent a control command.
public struct ControlLogSender: Codable, Hashable, Sendable {
    /// `guestUserID` (all zeros) for guests of a public share.
    public var id: UserID
    public var name: String
    public var image: URL?
    /// Free-text name supplied by the sender (e.g. `"Remote"`, a guest nickname).
    public var customName: String?

    public init(id: UserID, name: String, image: URL? = nil, customName: String? = nil) {
        self.id = id
        self.name = name
        self.image = image
        self.customName = customName
    }

    public var isGuest: Bool { id == guestUserID }
    /// Name to show in the UI.
    public var displayName: String { customName.flatMap { $0.isEmpty ? nil : $0 } ?? name }

    private enum CodingKeys: String, CodingKey { case id, name, image, customName }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UserID.self, forKey: .id) ?? guestUserID
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Guest"
        image = try? c.decodeIfPresent(URL.self, forKey: .image)
        customName = try c.decodeIfPresent(String.self, forKey: .customName)
    }
}

/// A stored control log entry (`GET /1/shockers/logs`, `GET /1/shockers/{id}/logs`).
/// Hub and shocker fields are only present in the cross-shocker endpoint.
public struct LogEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: LogEntryID
    public var hubId: HubID?
    public var hubName: String?
    public var shockerId: ShockerID?
    public var shockerName: String?
    public var createdOn: Date
    public var type: ControlType
    public var controlledBy: ControlLogSender
    public var intensity: Int
    /// Milliseconds.
    public var duration: Int

    public init(
        id: LogEntryID, hubId: HubID? = nil, hubName: String? = nil, shockerId: ShockerID? = nil, shockerName: String? = nil,
        createdOn: Date, type: ControlType, controlledBy: ControlLogSender, intensity: Int, duration: Int
    ) {
        self.id = id
        self.hubId = hubId
        self.hubName = hubName
        self.shockerId = shockerId
        self.shockerName = shockerName
        self.createdOn = createdOn
        self.type = type
        self.controlledBy = controlledBy
        self.intensity = intensity
        self.duration = duration
    }
}

/// A page of results (`PagedResult<T>`).
public struct PagedResult<Item: Decodable & Sendable>: Decodable, Sendable {
    public var items: [Item]
    /// 1-based.
    public var page: Int
    public var pageSize: Int
    public var totalCount: Int
    public var totalPages: Int

    private enum CodingKeys: String, CodingKey { case items, page, pageSize, totalCount, totalPages }

    public init(items: [Item], page: Int, pageSize: Int, totalCount: Int, totalPages: Int) {
        self.items = items
        self.page = page
        self.pageSize = pageSize
        self.totalCount = totalCount
        self.totalPages = totalPages
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([Item].self, forKey: .items)
        page = try c.decodeIfPresent(Int.self, forKey: .page) ?? 1
        pageSize = try c.decodeIfPresent(Int.self, forKey: .pageSize) ?? items.count
        totalCount = try c.decodeIfPresent(Int.self, forKey: .totalCount) ?? items.count
        let computed = pageSize > 0 ? max(1, (totalCount + pageSize - 1) / pageSize) : 1
        totalPages = try c.decodeIfPresent(Int.self, forKey: .totalPages) ?? computed
    }

    public var hasNextPage: Bool { page < totalPages }
}

/// Query for `GET /1/shockers/logs`.
public struct LogQuery: Hashable, Sendable {
    public enum Sort: String, Sendable, CaseIterable {
        case createdOn, intensity, duration, type, hubName, shockerName
    }

    public var page: Int
    /// Server caps this at 200 (default 25).
    public var pageSize: Int
    public var sort: Sort
    public var descending: Bool
    public var search: String?
    /// Empty = all of my shockers.
    public var shockerIds: [ShockerID]

    public init(page: Int = 1, pageSize: Int = 25, sort: Sort = .createdOn, descending: Bool = true, search: String? = nil, shockerIds: [ShockerID] = []) {
        self.page = page
        self.pageSize = pageSize
        self.sort = sort
        self.descending = descending
        self.search = search
        self.shockerIds = shockerIds
    }

    var queryItems: [URLQueryItem] {
        var items = [
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "pageSize", value: String(min(max(1, pageSize), 200))),
            URLQueryItem(name: "sort", value: sort.rawValue),
            URLQueryItem(name: "sortDir", value: descending ? "Desc" : "Asc"),
        ]
        if let search, !search.isEmpty { items.append(URLQueryItem(name: "search", value: search)) }
        items += shockerIds.map { URLQueryItem(name: "shockerIds", value: $0.wireString) }
        return items
    }
}
