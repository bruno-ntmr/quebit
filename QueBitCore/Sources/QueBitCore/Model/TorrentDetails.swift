import Foundation

/// File priority values used by `torrents/filePrio`.
public enum FilePriority: Int, Sendable, Hashable, CaseIterable, Codable {
    case doNotDownload = 0
    case normal = 1
    case high = 6
    case maximum = 7

    /// qBittorrent may report intermediate values (2…5) set by other clients.
    public init(serverValue: Int) {
        switch serverValue {
        case ..<1: self = .doNotDownload
        case 1...5: self = .normal
        case 6: self = .high
        default: self = .maximum
        }
    }
}

/// Entry of `torrents/files`.
public struct TorrentFile: Sendable, Hashable, Identifiable, Decodable {
    public let index: Int
    public var id: Int { index }
    /// Path inside the torrent, `/`-separated.
    public let name: String
    public let size: Int64
    public let progress: Double
    public let priority: FilePriority
    public let availability: Double

    enum CodingKeys: String, CodingKey { case index, name, size, progress, priority, availability }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        name = try c.decode(String.self, forKey: .name)
        size = try c.decode(Int64.self, forKey: .size)
        progress = try c.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        priority = FilePriority(serverValue: try c.decodeIfPresent(Int.self, forKey: .priority) ?? 1)
        availability = try c.decodeIfPresent(Double.self, forKey: .availability) ?? -1
    }

    public init(index: Int, name: String, size: Int64, progress: Double = 0, priority: FilePriority = .normal, availability: Double = -1) {
        self.index = index; self.name = name; self.size = size
        self.progress = progress; self.priority = priority; self.availability = availability
    }
}

/// Entry of `torrents/trackers`.
public struct TorrentTracker: Sendable, Hashable, Identifiable, Decodable {
    public enum Status: Int, Sendable {
        case disabled = 0, notContacted = 1, working = 2, updating = 3, notWorking = 4
        case unknown = -1
    }

    public var id: String { url }
    public let url: String
    public let status: Status
    public let tier: Int
    public let peers: Int
    public let seeds: Int
    public let leeches: Int
    public let downloaded: Int
    public let message: String

    /// `** [DHT] **`, `** [PeX] **`, `** [LSD] **` pseudo-trackers.
    public var isPseudo: Bool { url.hasPrefix("** [") }
    public var displayURL: String {
        isPseudo ? url.replacingOccurrences(of: "** [", with: "").replacingOccurrences(of: "] **", with: "") : url
    }

    public init(url: String, status: Status, tier: Int, peers: Int, seeds: Int, leeches: Int, downloaded: Int, message: String) {
        self.url = url; self.status = status; self.tier = tier; self.peers = peers
        self.seeds = seeds; self.leeches = leeches; self.downloaded = downloaded; self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case url, status, tier, msg
        case peers = "num_peers", seeds = "num_seeds", leeches = "num_leeches", downloaded = "num_downloaded"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        status = Status(rawValue: try c.decodeIfPresent(Int.self, forKey: .status) ?? -1) ?? .unknown
        // tier is an int in 5.x but was "" for pseudo-trackers in older versions
        tier = (try? c.decode(Int.self, forKey: .tier)) ?? -1
        peers = (try? c.decode(Int.self, forKey: .peers)) ?? 0
        seeds = (try? c.decode(Int.self, forKey: .seeds)) ?? 0
        leeches = (try? c.decode(Int.self, forKey: .leeches)) ?? 0
        downloaded = (try? c.decode(Int.self, forKey: .downloaded)) ?? 0
        message = try c.decodeIfPresent(String.self, forKey: .msg) ?? ""
    }
}

/// `torrents/properties` — fields not present in maindata.
public struct TorrentProperties: Sendable, Hashable, Decodable {
    public let pieceSize: Int64
    public let piecesHave: Int
    public let piecesTotal: Int
    public let createdBy: String
    public let creationDate: Date?
    public let comment: String
    public let totalWasted: Int64
    public let connections: Int
    public let connectionsLimit: Int
    public let downloadSpeedAverage: Int64
    public let uploadSpeedAverage: Int64
    public let shareRatio: Double
    public let reannounceIn: Int

    public init(pieceSize: Int64, piecesHave: Int, piecesTotal: Int, createdBy: String, creationDate: Date?, comment: String,
                totalWasted: Int64, connections: Int, connectionsLimit: Int, downloadSpeedAverage: Int64,
                uploadSpeedAverage: Int64, shareRatio: Double, reannounceIn: Int) {
        self.pieceSize = pieceSize; self.piecesHave = piecesHave; self.piecesTotal = piecesTotal
        self.createdBy = createdBy; self.creationDate = creationDate; self.comment = comment
        self.totalWasted = totalWasted; self.connections = connections; self.connectionsLimit = connectionsLimit
        self.downloadSpeedAverage = downloadSpeedAverage; self.uploadSpeedAverage = uploadSpeedAverage
        self.shareRatio = shareRatio; self.reannounceIn = reannounceIn
    }

    enum CodingKeys: String, CodingKey {
        case pieceSize = "piece_size", piecesHave = "pieces_have", piecesTotal = "pieces_num"
        case createdBy = "created_by", creationDate = "creation_date", comment
        case totalWasted = "total_wasted", connections = "nb_connections", connectionsLimit = "nb_connections_limit"
        case downloadSpeedAverage = "dl_speed_avg", uploadSpeedAverage = "up_speed_avg"
        case shareRatio = "share_ratio", reannounceIn = "reannounce"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pieceSize = (try? c.decode(Int64.self, forKey: .pieceSize)) ?? 0
        piecesHave = (try? c.decode(Int.self, forKey: .piecesHave)) ?? 0
        piecesTotal = (try? c.decode(Int.self, forKey: .piecesTotal)) ?? 0
        createdBy = (try? c.decode(String.self, forKey: .createdBy)) ?? ""
        let created = (try? c.decode(Double.self, forKey: .creationDate)) ?? 0
        creationDate = created > 0 ? Date(timeIntervalSince1970: created) : nil
        comment = (try? c.decode(String.self, forKey: .comment)) ?? ""
        totalWasted = (try? c.decode(Int64.self, forKey: .totalWasted)) ?? 0
        connections = (try? c.decode(Int.self, forKey: .connections)) ?? 0
        connectionsLimit = (try? c.decode(Int.self, forKey: .connectionsLimit)) ?? 0
        downloadSpeedAverage = (try? c.decode(Int64.self, forKey: .downloadSpeedAverage)) ?? 0
        uploadSpeedAverage = (try? c.decode(Int64.self, forKey: .uploadSpeedAverage)) ?? 0
        shareRatio = (try? c.decode(Double.self, forKey: .shareRatio)) ?? 0
        reannounceIn = (try? c.decode(Int.self, forKey: .reannounceIn)) ?? 0
    }
}

/// `torrents/pieceStates` value.
public enum PieceState: Int, Sendable, Hashable {
    case missing = 0, downloading = 1, downloaded = 2
}

/// Peer from `sync/torrentPeers`.
public struct TorrentPeer: Sendable, Hashable, Identifiable {
    /// "ip:port" key used by the server.
    public let id: String
    public var ip: String
    public var port: Int
    public var client: String
    public var countryCode: String
    public var connection: String
    public var flags: String
    public var progress: Double
    public var downloadSpeed: Int64
    public var uploadSpeed: Int64
    public var downloaded: Int64
    public var uploaded: Int64
    public var relevance: Double

    public init(id: String, raw r: JSONObject) {
        self.id = id
        ip = r["ip"]?.string ?? id
        port = r["port"]?.int ?? 0
        client = r["client"]?.string ?? ""
        countryCode = r["country_code"]?.string ?? ""
        connection = r["connection"]?.string ?? ""
        flags = r["flags"]?.string ?? ""
        progress = r["progress"]?.double ?? 0
        downloadSpeed = r["dl_speed"]?.int64 ?? 0
        uploadSpeed = r["up_speed"]?.int64 ?? 0
        downloaded = r["downloaded"]?.int64 ?? 0
        uploaded = r["uploaded"]?.int64 ?? 0
        relevance = r["relevance"]?.double ?? 0
    }
}
