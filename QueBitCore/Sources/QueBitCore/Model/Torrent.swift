import Foundation

/// One torrent as seen in `sync/maindata`. Built from the merged raw dictionary.
public struct Torrent: Sendable, Hashable, Identifiable {
    public var id: String { hash }
    public let hash: String

    public var name: String
    public var state: TorrentState
    /// Size of the *selected* files, in bytes.
    public var size: Int64
    public var totalSize: Int64
    /// 0...1
    public var progress: Double
    public var downloaded: Int64
    public var uploaded: Int64
    public var amountLeft: Int64
    public var downloadSpeed: Int64
    public var uploadSpeed: Int64
    /// Seconds; `nil` when qBittorrent reports infinity (8640000).
    public var eta: Int?
    public var ratio: Double
    public var connectedSeeds: Int
    public var totalSeeds: Int
    public var connectedLeechers: Int
    public var totalLeechers: Int
    public var availability: Double
    /// Queue position; `nil` when queueing is off or the torrent is not queued.
    public var queuePosition: Int?
    public var category: String
    public var tags: [String]
    public var savePath: String
    public var contentPath: String
    public var downloadPath: String
    public var tracker: String
    public var magnetURI: String
    public var comment: String
    public var addedOn: Date?
    public var completedOn: Date?
    public var lastActivity: Date?
    public var seenComplete: Date?
    public var timeActive: TimeInterval
    public var downloadLimit: Int64
    public var uploadLimit: Int64
    public var sequentialDownload: Bool
    public var firstLastPiecePriority: Bool
    public var forceStart: Bool
    public var superSeeding: Bool
    public var autoManaged: Bool
    public var isPrivate: Bool
    public var hasMetadata: Bool

    public static let infiniteETA = 8_640_000

    public init(hash: String, raw r: JSONObject) {
        self.hash = hash
        name = r["name"]?.string ?? hash
        state = TorrentState(rawValue: r["state"]?.string ?? "")
        size = r["size"]?.int64 ?? 0
        totalSize = r["total_size"]?.int64 ?? size
        progress = r["progress"]?.double ?? 0
        downloaded = r["downloaded"]?.int64 ?? 0
        uploaded = r["uploaded"]?.int64 ?? 0
        amountLeft = r["amount_left"]?.int64 ?? 0
        downloadSpeed = r["dlspeed"]?.int64 ?? 0
        uploadSpeed = r["upspeed"]?.int64 ?? 0
        let rawETA = r["eta"]?.int ?? Self.infiniteETA
        eta = rawETA >= Self.infiniteETA || rawETA < 0 ? nil : rawETA
        ratio = r["ratio"]?.double ?? 0
        connectedSeeds = r["num_seeds"]?.int ?? 0
        totalSeeds = r["num_complete"]?.int ?? 0
        connectedLeechers = r["num_leechs"]?.int ?? 0
        totalLeechers = r["num_incomplete"]?.int ?? 0
        availability = r["availability"]?.double ?? -1
        let prio = r["priority"]?.int ?? 0
        queuePosition = prio > 0 ? prio : nil
        category = r["category"]?.string ?? ""
        tags = (r["tags"]?.string ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        savePath = r["save_path"]?.string ?? ""
        contentPath = r["content_path"]?.string ?? ""
        downloadPath = r["download_path"]?.string ?? ""
        tracker = r["tracker"]?.string ?? ""
        magnetURI = r["magnet_uri"]?.string ?? ""
        comment = r["comment"]?.string ?? ""
        addedOn = Self.date(r["added_on"])
        completedOn = Self.date(r["completion_on"])
        lastActivity = Self.date(r["last_activity"])
        seenComplete = Self.date(r["seen_complete"])
        timeActive = r["time_active"]?.double ?? 0
        downloadLimit = r["dl_limit"]?.int64 ?? 0
        uploadLimit = r["up_limit"]?.int64 ?? 0
        sequentialDownload = r["seq_dl"]?.bool ?? false
        firstLastPiecePriority = r["f_l_piece_prio"]?.bool ?? false
        forceStart = r["force_start"]?.bool ?? false
        superSeeding = r["super_seeding"]?.bool ?? false
        autoManaged = r["auto_tmm"]?.bool ?? false
        isPrivate = r["private"]?.bool ?? false
        hasMetadata = r["has_metadata"]?.bool ?? true
    }

    /// qBittorrent uses 0 or negative values for "never".
    private static func date(_ v: JSONValue?) -> Date? {
        guard let t = v?.double, t > 0 else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    public var isActive: Bool {
        // Mirrors the WebUI "Active" filter.
        if state == .stalledDL { return uploadSpeed > 0 }
        switch state {
        case .metaDL, .forcedMetaDL, .downloading, .forcedDL, .uploading, .forcedUP: return true
        default: return false
        }
    }

    public var trackerHost: String? {
        guard !tracker.isEmpty, let host = URL(string: tracker)?.host() else { return nil }
        return host
    }
}
