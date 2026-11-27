import Foundation

/// Raw `sync/maindata` payload. Every field except `rid` may be missing in a delta.
public struct MainDataResponse: Sendable, Decodable {
    public var rid: Int
    public var fullUpdate: Bool
    public var torrents: [String: JSONObject]
    public var torrentsRemoved: [String]
    public var categories: [String: JSONObject]
    public var categoriesRemoved: [String]
    public var tags: [String]
    public var tagsRemoved: [String]
    /// tracker URL → torrent hashes
    public var trackers: [String: [String]]
    public var trackersRemoved: [String]
    public var serverState: JSONObject?

    enum CodingKeys: String, CodingKey {
        case rid, torrents, categories, tags, trackers
        case fullUpdate = "full_update"
        case torrentsRemoved = "torrents_removed"
        case categoriesRemoved = "categories_removed"
        case tagsRemoved = "tags_removed"
        case trackersRemoved = "trackers_removed"
        case serverState = "server_state"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rid = try c.decode(Int.self, forKey: .rid)
        fullUpdate = try c.decodeIfPresent(Bool.self, forKey: .fullUpdate) ?? false
        torrents = try c.decodeIfPresent([String: JSONObject].self, forKey: .torrents) ?? [:]
        torrentsRemoved = try c.decodeIfPresent([String].self, forKey: .torrentsRemoved) ?? []
        categories = try c.decodeIfPresent([String: JSONObject].self, forKey: .categories) ?? [:]
        categoriesRemoved = try c.decodeIfPresent([String].self, forKey: .categoriesRemoved) ?? []
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        tagsRemoved = try c.decodeIfPresent([String].self, forKey: .tagsRemoved) ?? []
        trackers = try c.decodeIfPresent([String: [String]].self, forKey: .trackers) ?? [:]
        trackersRemoved = try c.decodeIfPresent([String].self, forKey: .trackersRemoved) ?? []
        serverState = try c.decodeIfPresent(JSONObject.self, forKey: .serverState)
    }
}

/// Raw `sync/torrentPeers` payload.
public struct TorrentPeersResponse: Sendable, Decodable {
    public var rid: Int
    public var fullUpdate: Bool
    public var peers: [String: JSONObject]
    public var peersRemoved: [String]

    public init(rid: Int, fullUpdate: Bool, peers: [String: JSONObject], peersRemoved: [String] = []) {
        self.rid = rid; self.fullUpdate = fullUpdate; self.peers = peers; self.peersRemoved = peersRemoved
    }

    enum CodingKeys: String, CodingKey {
        case rid, peers
        case fullUpdate = "full_update"
        case peersRemoved = "peers_removed"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rid = try c.decode(Int.self, forKey: .rid)
        fullUpdate = try c.decodeIfPresent(Bool.self, forKey: .fullUpdate) ?? false
        peers = try c.decodeIfPresent([String: JSONObject].self, forKey: .peers) ?? [:]
        peersRemoved = try c.decodeIfPresent([String].self, forKey: .peersRemoved) ?? []
    }
}
