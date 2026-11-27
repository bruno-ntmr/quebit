import Foundation

/// Which kind of server a connection talks to.
public enum BackendKind: String, Codable, Sendable, CaseIterable, Hashable {
    case qBittorrent
    case transmission

    public var displayName: String {
        switch self {
        case .qBittorrent: "qBittorrent"
        case .transmission: "Transmission"
        }
    }
}

/// What a server supports beyond the basics (list, start/stop, delete, files, trackers, peers, limits).
/// The UI hides what the current server cannot do instead of failing later.
public struct BackendCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let categories = BackendCapabilities(rawValue: 1 << 0)
    public static let tags = BackendCapabilities(rawValue: 1 << 1)
    public static let queue = BackendCapabilities(rawValue: 1 << 2)
    public static let sequentialDownload = BackendCapabilities(rawValue: 1 << 3)
    public static let firstLastPiecePriority = BackendCapabilities(rawValue: 1 << 4)
    /// Browse folders on the server (qBittorrent `app/getDirectoryContent`).
    public static let remoteFolderBrowser = BackendCapabilities(rawValue: 1 << 5)
    /// Edit the server's own settings (qBittorrent preferences window).
    public static let serverPreferences = BackendCapabilities(rawValue: 1 << 6)
    public static let rename = BackendCapabilities(rawValue: 1 << 7)
    public static let forceStart = BackendCapabilities(rawValue: 1 << 8)
    public static let contentLayout = BackendCapabilities(rawValue: 1 << 9)
    public static let skipHashCheck = BackendCapabilities(rawValue: 1 << 10)
    public static let addTrackers = BackendCapabilities(rawValue: 1 << 11)
    /// Distinct "maximum" file priority (Transmission has low / normal / high only).
    public static let maximumFilePriority = BackendCapabilities(rawValue: 1 << 12)
}

/// Queue moves shared by all backends.
public enum QueueMove: String, Sendable { case top, up, down, bottom }

/// A torrent server connection. `QBitClient` and `TransmissionClient` implement it; the app only
/// talks to this protocol. Backends map their wire formats into the shared models (`Torrent`,
/// `TorrentFile`, …) so the UI does not care which server it shows.
public protocol TorrentBackend: AnyObject, Sendable {
    var kind: BackendKind { get }

    func login() async throws
    func logout() async
    /// Server version for display, e.g. "v5.0.0" or "4.1.3".
    func serverVersion() async throws -> String
    /// Known after the first successful request (may depend on the server version).
    func capabilities() async -> BackendCapabilities

    /// One polling step: returns the updated store and what changed.
    func sync(_ store: MainDataStore) async throws -> (MainDataStore, MainDataStore.Change)

    // Details
    func files(hash: String) async throws -> [TorrentFile]
    func trackers(hash: String) async throws -> [TorrentTracker]
    func properties(hash: String) async throws -> TorrentProperties
    func pieceStates(hash: String) async throws -> [PieceState]
    func torrentPeers(hash: String, rid: Int) async throws -> TorrentPeersResponse

    // Torrent commands
    func start(_ hashes: [String]) async throws
    func stop(_ hashes: [String]) async throws
    func setForceStart(_ hashes: [String], _ value: Bool) async throws
    func delete(_ hashes: [String], deleteFiles: Bool) async throws
    func recheck(_ hashes: [String]) async throws
    func reannounce(_ hashes: [String]) async throws
    func moveInQueue(_ hashes: [String], _ move: QueueMove) async throws
    func setLocation(_ hashes: [String], to location: String) async throws
    func rename(_ hash: String, to name: String) async throws
    func setCategory(_ hashes: [String], _ category: String) async throws
    func createCategory(_ name: String, savePath: String) async throws
    func addTags(_ hashes: [String], _ tags: [String]) async throws
    func removeTags(_ hashes: [String], _ tags: [String]) async throws
    func createTags(_ tags: [String]) async throws
    func setDownloadLimit(_ hashes: [String], bytesPerSecond: Int64) async throws
    func setUploadLimit(_ hashes: [String], bytesPerSecond: Int64) async throws
    func toggleSequentialDownload(_ hashes: [String]) async throws
    func toggleFirstLastPiecePriority(_ hashes: [String]) async throws
    func setFilePriority(hash: String, fileIndexes: [Int], _ priority: FilePriority) async throws
    func add(_ request: AddTorrentRequest) async throws

    // Server
    func setGlobalDownloadLimit(bytesPerSecond: Int64) async throws
    func setGlobalUploadLimit(bytesPerSecond: Int64) async throws
    func toggleAltSpeedLimits() async throws
    func defaultSavePath() async throws -> String
    func directoryContent(_ path: String) async throws -> [String]
    func preferences() async throws -> JSONObject
    func setPreferences(_ prefs: JSONObject) async throws
}

public enum BackendFactory {
    public static func make(_ config: ServerConfig, password: String, transport: HTTPTransport? = nil) -> any TorrentBackend {
        switch config.kind {
        case .qBittorrent:
            QBitClient(baseURL: config.url, username: config.username, password: password,
                       transport: transport, trustSelfSigned: config.trustSelfSigned)
        case .transmission:
            TransmissionClient(baseURL: config.url, username: config.username, password: password,
                               transport: transport, trustSelfSigned: config.trustSelfSigned)
        }
    }

    /// Guesses the server type from its HTTP answers, without credentials:
    /// Transmission answers `/transmission/rpc` with 409 + `X-Transmission-Session-Id`.
    public static func detect(url: URL, trustSelfSigned: Bool = false, transport: HTTPTransport? = nil) async -> BackendKind? {
        let transport = transport ?? URLSessionTransport(baseURL: url, trustSelfSigned: trustSelfSigned, timeout: 8)
        var rpc = URLRequest(url: TransmissionClient.rpcURL(for: url))
        rpc.httpMethod = "POST"
        rpc.httpBody = Data(#"{"method":"session-get","arguments":{"fields":["version"]}}"#.utf8)
        if let (_, response) = try? await transport.send(rpc),
           response.value(forHTTPHeaderField: "X-Transmission-Session-Id") != nil || response.statusCode == 401 && url.path().contains("transmission") {
            return .transmission
        }
        var qbit = URLRequest(url: url.appending(path: "api/v2/app/version"))
        qbit.setValue(QBitClient.origin(of: url), forHTTPHeaderField: "Referer")
        if let (_, response) = try? await transport.send(qbit), [200, 403].contains(response.statusCode) {
            return .qBittorrent
        }
        return nil
    }
}
