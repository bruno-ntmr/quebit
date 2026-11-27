import Foundation

/// Global transfer info from `sync/maindata` → `server_state`.
public struct ServerState: Sendable, Hashable {
    public enum ConnectionStatus: String, Sendable { case connected, firewalled, disconnected }

    public var connectionStatus: ConnectionStatus
    public var downloadSpeed: Int64
    public var uploadSpeed: Int64
    public var downloadRateLimit: Int64
    public var uploadRateLimit: Int64
    public var sessionDownloaded: Int64
    public var sessionUploaded: Int64
    public var allTimeDownloaded: Int64
    public var allTimeUploaded: Int64
    public var globalRatio: Double
    public var freeSpaceOnDisk: Int64
    public var dhtNodes: Int
    public var totalPeerConnections: Int
    public var useAltSpeedLimits: Bool
    public var queueing: Bool
    /// Milliseconds suggested by the server for polling.
    public var refreshInterval: Int
    public var useSubcategories: Bool

    public init(raw r: JSONObject) {
        connectionStatus = ConnectionStatus(rawValue: r["connection_status"]?.string ?? "") ?? .disconnected
        downloadSpeed = r["dl_info_speed"]?.int64 ?? 0
        uploadSpeed = r["up_info_speed"]?.int64 ?? 0
        downloadRateLimit = r["dl_rate_limit"]?.int64 ?? 0
        uploadRateLimit = r["up_rate_limit"]?.int64 ?? 0
        sessionDownloaded = r["dl_info_data"]?.int64 ?? 0
        sessionUploaded = r["up_info_data"]?.int64 ?? 0
        allTimeDownloaded = r["alltime_dl"]?.int64 ?? 0
        allTimeUploaded = r["alltime_ul"]?.int64 ?? 0
        globalRatio = r["global_ratio"]?.double ?? 0
        freeSpaceOnDisk = r["free_space_on_disk"]?.int64 ?? 0
        dhtNodes = r["dht_nodes"]?.int ?? 0
        totalPeerConnections = r["total_peer_connections"]?.int ?? 0
        useAltSpeedLimits = r["use_alt_speed_limits"]?.bool ?? false
        queueing = r["queueing"]?.bool ?? false
        refreshInterval = r["refresh_interval"]?.int ?? 1500
        useSubcategories = r["use_subcategories"]?.bool ?? false
    }

    public static let empty = ServerState(raw: [:])
}

public struct TorrentCategory: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var savePath: String

    public init(name: String, raw r: JSONObject) {
        self.name = r["name"]?.string ?? name
        savePath = r["savePath"]?.string ?? ""
    }
}
