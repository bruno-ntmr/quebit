import Foundation

/// Transmission JSON-RPC client (`/transmission/rpc`).
///
/// - Session handshake: the first request gets 409 with `X-Transmission-Session-Id`; it is kept and
///   the request repeated. Basic auth when a username is set.
/// - Transmission has no deltas: `sync` fetches the whole list and `MainDataStore.replace` computes
///   what changed. Torrents are mapped into qBittorrent-style raw keys, so `Torrent` stays one model.
/// - Ids: Transmission accepts info-hashes in `ids`, so the app keeps using hashes everywhere.
public actor TransmissionClient: TorrentBackend {
    public nonisolated let kind = BackendKind.transmission
    public nonisolated let baseURL: URL
    private let rpcURL: URL
    private let authorization: String?
    private let transport: HTTPTransport

    private var sessionID: String?
    private var rpcVersion = 0
    private var version = ""
    /// Bytes per speed-limit unit. Transmission calls its unit "kB/s" (1000 B), while the app shows
    /// limits in KB/MB of 1024. Using 1024 here makes the numbers match: "50" in Transmission is
    /// "50 KB/s" in QueBit (the 2.4 % difference in real bandwidth does not matter for a limit).
    private let speedBytes: Int64 = 1024

    public init(baseURL: URL, username: String, password: String, transport: HTTPTransport? = nil, trustSelfSigned: Bool = false) {
        self.baseURL = baseURL
        self.rpcURL = Self.rpcURL(for: baseURL)
        if username.isEmpty {
            authorization = nil
        } else {
            authorization = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        }
        self.transport = transport ?? URLSessionTransport(baseURL: baseURL, trustSelfSigned: trustSelfSigned)
    }

    /// `http://host:9091/` → `http://host:9091/transmission/rpc`; a URL already ending in `rpc` is kept.
    public static func rpcURL(for url: URL) -> URL {
        url.lastPathComponent == "rpc" ? url : url.appending(path: "transmission/rpc")
    }

    // MARK: - RPC plumbing

    @discardableResult
    func call(_ method: String, _ arguments: JSONObject = [:]) async throws -> JSONObject {
        let body = try JSONEncoder().encode(JSONValue.object(["method": .string(method), "arguments": .object(arguments)]))
        for attempt in 0..<2 {
            var request = URLRequest(url: rpcURL)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "X-Transmission-Session-Id") }
            if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
            let (data, response) = try await transport.send(request)
            switch response.statusCode {
            case 409 where attempt == 0:
                sessionID = response.value(forHTTPHeaderField: "X-Transmission-Session-Id")
                continue
            case 401: throw QBitError.invalidCredentials
            case 403: throw QBitError.forbidden
            case 200: break
            default: throw QBitError.http(status: response.statusCode, body: String(decoding: data, as: UTF8.self))
            }
            guard case .object(let root)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
                throw QBitError.invalidResponse
            }
            let result = root["result"]?.string ?? ""
            guard result == "success" else { throw QBitError.badRequest(result) }
            return root["arguments"]?.object ?? [:]
        }
        throw QBitError.invalidResponse
    }

    private func ids(_ hashes: [String]) -> JSONValue { .array(hashes.map { .string($0) }) }

    // MARK: - Session

    public func login() async throws {
        let s = try await call("session-get", ["fields": .array(["version", "rpc-version", "units"].map { .string($0) })])
        version = s["version"]?.string ?? ""
        rpcVersion = s["rpc-version"]?.int ?? 0
    }

    public func logout() async { sessionID = nil }

    public func serverVersion() async throws -> String {
        if version.isEmpty { try await login() }
        return version.split(separator: " ").first.map(String.init) ?? version
    }

    public func capabilities() async -> BackendCapabilities {
        if rpcVersion == 0 { try? await login() }
        var caps: BackendCapabilities = [.queue, .rename, .forceStart, .addTrackers, .serverPreferences]
        if rpcVersion >= 16 { caps.insert(.tags) }               // labels (Transmission 3.0+)
        if rpcVersion >= 18 { caps.insert(.sequentialDownload) } // Transmission 4.1+
        return caps
    }

    // MARK: - Sync

    static let torrentFields = [
        "hashString", "name", "status", "error", "errorString", "totalSize", "sizeWhenDone", "percentDone",
        "downloadedEver", "uploadedEver", "leftUntilDone", "rateDownload", "rateUpload", "eta", "uploadRatio",
        "peersSendingToUs", "peersGettingFromUs", "labels", "downloadDir", "addedDate", "doneDate", "activityDate",
        "isStalled", "queuePosition", "magnetLink", "comment", "isPrivate", "metadataPercentComplete",
        "downloadLimit", "downloadLimited", "uploadLimit", "uploadLimited", "trackerStats",
        "secondsDownloading", "secondsSeeding", "sequential_download",
    ]

    public func sync(_ store: MainDataStore) async throws -> (MainDataStore, MainDataStore.Change) {
        if rpcVersion == 0 { try await login() }
        let got = try await call("torrent-get", ["fields": .array(Self.torrentFields.map { .string($0) })])
        let session = try await call("session-get", ["fields": .array([
            "alt-speed-enabled", "alt-speed-down", "alt-speed-up", "speed-limit-down", "speed-limit-down-enabled",
            "speed-limit-up", "speed-limit-up-enabled", "download-dir", "download-queue-enabled", "seed-queue-enabled",
        ].map { .string($0) })])
        let stats = try await call("session-stats")
        var freeSpace: Int64 = 0
        if let dir = session["download-dir"]?.string,
           let free = try? await call("free-space", ["path": .string(dir)]) {
            freeSpace = free["size-bytes"]?.int64 ?? 0
        }

        var torrents: [String: JSONObject] = [:]
        var trackers: [String: Set<String>] = [:]
        var tags = Set<String>()
        for case .object(let t) in got["torrents"]?.array ?? [] {
            guard let hash = t["hashString"]?.string else { continue }
            torrents[hash] = Self.mapTorrent(t, speedBytes: speedBytes)
            for case .object(let tracker) in t["trackerStats"]?.array ?? [] {
                if let url = tracker["announce"]?.string { trackers[url, default: []].insert(hash) }
            }
            for case .string(let label) in t["labels"]?.array ?? [] { tags.insert(label) }
        }
        let state = Self.mapServerState(session: session, stats: stats, freeSpace: freeSpace, speedBytes: speedBytes)
        var next = store
        let change = next.replace(raw: torrents, rawServerState: state, tags: tags, trackers: trackers)
        return (next, change)
    }

    /// Transmission torrent → qBittorrent `sync/maindata` keys understood by `Torrent(hash:raw:)`.
    static func mapTorrent(_ t: JSONObject, speedBytes: Int64) -> JSONObject {
        let progress = t["percentDone"]?.double ?? 0
        let complete = progress >= 1
        let status = t["status"]?.int ?? 0
        let error = t["error"]?.int ?? 0
        let metadata = t["metadataPercentComplete"]?.double ?? 1
        let down = t["rateDownload"]?.int64 ?? 0
        let up = t["rateUpload"]?.int64 ?? 0

        let state: String
        if error == 3 { state = "error" }                       // local error (disk, permissions)
        else {
            switch status {
            case 0: state = complete ? "stoppedUP" : "stoppedDL"
            case 1, 2: state = complete ? "checkingUP" : "checkingDL"
            case 3: state = "queuedDL"
            case 4: state = metadata < 1 ? "metaDL" : (down > 0 ? "downloading" : "stalledDL")
            case 5: state = "queuedUP"
            case 6: state = up > 0 ? "uploading" : "stalledUP"
            default: state = "unknown"
            }
        }

        var seeds = 0, leechers = 0
        var tracker = ""
        for case .object(let s) in t["trackerStats"]?.array ?? [] {
            seeds = max(seeds, s["seederCount"]?.int ?? 0)
            leechers = max(leechers, s["leecherCount"]?.int ?? 0)
            if tracker.isEmpty, s["lastAnnounceSucceeded"]?.bool == true { tracker = s["announce"]?.string ?? "" }
        }
        let eta = t["eta"]?.int ?? -1
        let ratio = t["uploadRatio"]?.double ?? 0
        let dir = t["downloadDir"]?.string ?? ""
        let name = t["name"]?.string ?? ""
        let labels = (t["labels"]?.array ?? []).compactMap(\.string)
        func limit(_ value: String, _ enabled: String) -> JSONValue {
            t[enabled]?.bool == true ? .number(Double((t[value]?.int64 ?? 0) * speedBytes)) : .number(0)
        }

        return [
            "name": .string(name),
            "state": .string(state),
            "size": t["sizeWhenDone"] ?? .number(0),
            "total_size": t["totalSize"] ?? .number(0),
            "progress": .number(progress),
            "downloaded": t["downloadedEver"] ?? .number(0),
            "uploaded": t["uploadedEver"] ?? .number(0),
            "amount_left": t["leftUntilDone"] ?? .number(0),
            "dlspeed": .number(Double(down)),
            "upspeed": .number(Double(up)),
            "eta": .number(Double(eta < 0 ? Torrent.infiniteETA : eta)),
            "ratio": .number(max(ratio, 0)),
            "num_seeds": t["peersSendingToUs"] ?? .number(0),
            "num_leechs": t["peersGettingFromUs"] ?? .number(0),
            "num_complete": .number(Double(seeds)),
            "num_incomplete": .number(Double(leechers)),
            "priority": .number(Double((t["queuePosition"]?.int ?? -1) + 1)),
            "tags": .string(labels.joined(separator: ",")),
            "save_path": .string(dir),
            "content_path": .string(dir.hasSuffix("/") ? dir + name : dir + "/" + name),
            "tracker": .string(tracker),
            "magnet_uri": t["magnetLink"] ?? .string(""),
            "comment": t["comment"] ?? .string(""),
            "added_on": t["addedDate"] ?? .number(0),
            "completion_on": t["doneDate"] ?? .number(0),
            "last_activity": t["activityDate"] ?? .number(0),
            "time_active": .number((t["secondsDownloading"]?.double ?? 0) + (t["secondsSeeding"]?.double ?? 0)),
            "dl_limit": limit("downloadLimit", "downloadLimited"),
            "up_limit": limit("uploadLimit", "uploadLimited"),
            "seq_dl": .bool(t["sequential_download"]?.bool ?? false),
            "private": .bool(t["isPrivate"]?.bool ?? false),
            "has_metadata": .bool(metadata >= 1),
        ]
    }

    static func mapServerState(session: JSONObject, stats: JSONObject, freeSpace: Int64, speedBytes: Int64) -> JSONObject {
        let alt = session["alt-speed-enabled"]?.bool ?? false
        func rate(_ altKey: String, _ key: String, _ enabled: String) -> Double {
            let kb = alt ? session[altKey]?.int64 : (session[enabled]?.bool == true ? session[key]?.int64 : 0)
            return Double((kb ?? 0) * speedBytes)
        }
        let cumulative = stats["cumulative-stats"]?.object ?? [:]
        let current = stats["current-stats"]?.object ?? [:]
        let downloaded = cumulative["downloadedBytes"]?.double ?? 0
        let uploaded = cumulative["uploadedBytes"]?.double ?? 0
        return [
            "connection_status": .string("connected"),
            "dl_info_speed": stats["downloadSpeed"] ?? .number(0),
            "up_info_speed": stats["uploadSpeed"] ?? .number(0),
            "dl_rate_limit": .number(rate("alt-speed-down", "speed-limit-down", "speed-limit-down-enabled")),
            "up_rate_limit": .number(rate("alt-speed-up", "speed-limit-up", "speed-limit-up-enabled")),
            "dl_info_data": current["downloadedBytes"] ?? .number(0),
            "up_info_data": current["uploadedBytes"] ?? .number(0),
            "alltime_dl": .number(downloaded),
            "alltime_ul": .number(uploaded),
            "global_ratio": .number(downloaded > 0 ? uploaded / downloaded : 0),
            "free_space_on_disk": .number(Double(freeSpace)),
            "use_alt_speed_limits": .bool(alt),
            "queueing": .bool(session["download-queue-enabled"]?.bool == true || session["seed-queue-enabled"]?.bool == true),
            "refresh_interval": .number(2000),
        ]
    }

    // MARK: - Details

    private func torrent(_ hash: String, _ fields: [String]) async throws -> JSONObject {
        let got = try await call("torrent-get", ["ids": ids([hash]), "fields": .array(fields.map { .string($0) })])
        guard case .object(let t)? = got["torrents"]?.array?.first else { throw QBitError.notFound(hash) }
        return t
    }

    public func files(hash: String) async throws -> [TorrentFile] {
        let t = try await torrent(hash, ["files", "fileStats"])
        let files = t["files"]?.array ?? []
        let stats = t["fileStats"]?.array ?? []
        return files.enumerated().compactMap { index, value in
            guard let f = value.object else { return nil }
            let st = index < stats.count ? stats[index].object ?? [:] : [:]
            let size = f["length"]?.int64 ?? 0
            let done = f["bytesCompleted"]?.double ?? 0
            let priority: FilePriority = st["wanted"]?.bool == false ? .doNotDownload
                : ((st["priority"]?.int ?? 0) > 0 ? .high : .normal)
            return TorrentFile(index: index, name: f["name"]?.string ?? "", size: size,
                               progress: size > 0 ? done / Double(size) : 1, priority: priority)
        }
    }

    public func trackers(hash: String) async throws -> [TorrentTracker] {
        let t = try await torrent(hash, ["trackerStats"])
        return (t["trackerStats"]?.array ?? []).compactMap { value in
            guard let s = value.object else { return nil }
            let status: TorrentTracker.Status
            if s["lastAnnounceSucceeded"]?.bool == true { status = .working }
            else if s["hasAnnounced"]?.bool == true { status = .notWorking }
            else if (s["announceState"]?.int ?? 0) == 3 { status = .updating }
            else { status = .notContacted }
            return TorrentTracker(url: s["announce"]?.string ?? "", status: status, tier: s["tier"]?.int ?? 0,
                                  peers: s["lastAnnouncePeerCount"]?.int ?? 0, seeds: max(0, s["seederCount"]?.int ?? 0),
                                  leeches: max(0, s["leecherCount"]?.int ?? 0), downloaded: max(0, s["downloadCount"]?.int ?? 0),
                                  message: s["lastAnnounceResult"]?.string ?? "")
        }
    }

    public func properties(hash: String) async throws -> TorrentProperties {
        let t = try await torrent(hash, ["pieceSize", "pieceCount", "pieces", "creator", "dateCreated", "comment",
                                         "corruptEver", "peersConnected", "uploadRatio"])
        let total = t["pieceCount"]?.int ?? 0
        let have = Self.decodePieces(t["pieces"]?.string ?? "", count: total).filter { $0 == .downloaded }.count
        let created = t["dateCreated"]?.double ?? 0
        return TorrentProperties(pieceSize: t["pieceSize"]?.int64 ?? 0, piecesHave: have, piecesTotal: total,
                                 createdBy: t["creator"]?.string ?? "", creationDate: created > 0 ? Date(timeIntervalSince1970: created) : nil,
                                 comment: t["comment"]?.string ?? "", totalWasted: t["corruptEver"]?.int64 ?? 0,
                                 connections: t["peersConnected"]?.int ?? 0, connectionsLimit: 0,
                                 downloadSpeedAverage: 0, uploadSpeedAverage: 0,
                                 shareRatio: max(0, t["uploadRatio"]?.double ?? 0), reannounceIn: 0)
    }

    public func pieceStates(hash: String) async throws -> [PieceState] {
        let t = try await torrent(hash, ["pieces", "pieceCount"])
        return Self.decodePieces(t["pieces"]?.string ?? "", count: t["pieceCount"]?.int ?? 0)
    }

    /// `pieces` is a base64 bitfield, most significant bit first.
    static func decodePieces(_ base64: String, count: Int) -> [PieceState] {
        guard let data = Data(base64Encoded: base64), count > 0 else { return [] }
        let bytes = [UInt8](data)
        return (0..<count).map { i in
            let byte = i / 8
            guard byte < bytes.count else { return .missing }
            return bytes[byte] & (0x80 >> UInt8(i % 8)) != 0 ? .downloaded : .missing
        }
    }

    public func torrentPeers(hash: String, rid: Int) async throws -> TorrentPeersResponse {
        let t = try await torrent(hash, ["peers"])
        var peers: [String: JSONObject] = [:]
        for case .object(let p) in t["peers"]?.array ?? [] {
            let ip = p["address"]?.string ?? ""
            let port = p["port"]?.int ?? 0
            peers["\(ip):\(port)"] = [
                "ip": .string(ip), "port": .number(Double(port)),
                "client": p["clientName"] ?? .string(""),
                "progress": p["progress"] ?? .number(0),
                "dl_speed": p["rateToClient"] ?? .number(0),
                "up_speed": p["rateToPeer"] ?? .number(0),
                "flags": p["flagStr"] ?? .string(""),
                "connection": .string(p["isUTP"]?.bool == true ? "μTP" : "BT"),
            ]
        }
        return TorrentPeersResponse(rid: rid + 1, fullUpdate: true, peers: peers)
    }

    // MARK: - Commands

    public func start(_ hashes: [String]) async throws { try await call("torrent-start", ["ids": ids(hashes)]) }
    public func stop(_ hashes: [String]) async throws { try await call("torrent-stop", ["ids": ids(hashes)]) }

    public func setForceStart(_ hashes: [String], _ value: Bool) async throws {
        try await call(value ? "torrent-start-now" : "torrent-start", ["ids": ids(hashes)])
    }

    public func delete(_ hashes: [String], deleteFiles: Bool) async throws {
        try await call("torrent-remove", ["ids": ids(hashes), "delete-local-data": .bool(deleteFiles)])
    }

    public func recheck(_ hashes: [String]) async throws { try await call("torrent-verify", ["ids": ids(hashes)]) }
    public func reannounce(_ hashes: [String]) async throws { try await call("torrent-reannounce", ["ids": ids(hashes)]) }

    public func moveInQueue(_ hashes: [String], _ move: QueueMove) async throws {
        try await call("queue-move-\(move.rawValue)", ["ids": ids(hashes)])
    }

    public func setLocation(_ hashes: [String], to location: String) async throws {
        try await call("torrent-set-location", ["ids": ids(hashes), "location": .string(location), "move": .bool(true)])
    }

    public func rename(_ hash: String, to name: String) async throws {
        let t = try await torrent(hash, ["name"])
        try await call("torrent-rename-path", ["ids": ids([hash]), "path": t["name"] ?? .string(""), "name": .string(name)])
    }

    public func setCategory(_ hashes: [String], _ category: String) async throws { throw QBitError.unsupported }
    public func createCategory(_ name: String, savePath: String) async throws { throw QBitError.unsupported }

    /// Labels are set per torrent as a whole list, so read, modify, write.
    private func updateLabels(_ hashes: [String], _ transform: (Set<String>) -> Set<String>) async throws {
        let got = try await call("torrent-get", ["ids": ids(hashes), "fields": .array([.string("hashString"), .string("labels")])])
        for case .object(let t) in got["torrents"]?.array ?? [] {
            guard let hash = t["hashString"]?.string else { continue }
            let labels = Set((t["labels"]?.array ?? []).compactMap(\.string))
            let next = transform(labels).sorted()
            try await call("torrent-set", ["ids": ids([hash]), "labels": .array(next.map { .string($0) })])
        }
    }

    public func addTags(_ hashes: [String], _ tags: [String]) async throws {
        try await updateLabels(hashes) { $0.union(tags) }
    }

    public func removeTags(_ hashes: [String], _ tags: [String]) async throws {
        try await updateLabels(hashes) { $0.subtracting(tags) }
    }

    /// Labels exist only on torrents; nothing to create up front.
    public func createTags(_ tags: [String]) async throws {}

    public func setDownloadLimit(_ hashes: [String], bytesPerSecond: Int64) async throws {
        try await call("torrent-set", ["ids": ids(hashes), "downloadLimited": .bool(bytesPerSecond > 0),
                                       "downloadLimit": .number(Double(max(bytesPerSecond, 0) / speedBytes))])
    }

    public func setUploadLimit(_ hashes: [String], bytesPerSecond: Int64) async throws {
        try await call("torrent-set", ["ids": ids(hashes), "uploadLimited": .bool(bytesPerSecond > 0),
                                       "uploadLimit": .number(Double(max(bytesPerSecond, 0) / speedBytes))])
    }

    public func toggleSequentialDownload(_ hashes: [String]) async throws {
        let got = try await call("torrent-get", ["ids": ids(hashes), "fields": .array([.string("hashString"), .string("sequential_download")])])
        let all = (got["torrents"]?.array ?? []).allSatisfy { $0.object?["sequential_download"]?.bool == true }
        try await call("torrent-set", ["ids": ids(hashes), "sequential_download": .bool(!all)])
    }

    public func toggleFirstLastPiecePriority(_ hashes: [String]) async throws { throw QBitError.unsupported }

    public func setFilePriority(hash: String, fileIndexes: [Int], _ priority: FilePriority) async throws {
        guard !fileIndexes.isEmpty else { return }
        let list = JSONValue.array(fileIndexes.map { .number(Double($0)) })
        if priority == .doNotDownload {
            try await call("torrent-set", ["ids": ids([hash]), "files-unwanted": list])
        } else {
            let key = priority == .normal ? "priority-normal" : "priority-high"
            try await call("torrent-set", ["ids": ids([hash]), "files-wanted": list, key: list])
        }
    }

    public func add(_ request: AddTorrentRequest) async throws {
        var common: JSONObject = ["paused": .bool(request.startStopped)]
        if let path = request.savePath, !path.isEmpty { common["download-dir"] = .string(path) }
        if !request.tags.isEmpty, rpcVersion >= 17 { common["labels"] = .array(request.tags.map { .string($0) }) }
        var shareArgs: JSONObject = [:]
        switch request.ratioLimit {
        case .serverDefault: break
        case .unlimited: shareArgs["seedRatioMode"] = .number(2)
        case .custom(let v):
            shareArgs["seedRatioMode"] = .number(1)
            shareArgs["seedRatioLimit"] = .number(max(0, v))
        }
        switch request.inactiveSeedingTimeLimit {
        case .serverDefault: break
        case .unlimited: shareArgs["seedIdleMode"] = .number(2)
        case .custom(let m):
            shareArgs["seedIdleMode"] = .number(1)
            shareArgs["seedIdleLimit"] = .number(Double(max(0, m)))
        }
        var addedHashes: [String] = []
        for url in request.urls {
            var args = common
            args["filename"] = .string(url)
            let reply = try await call("torrent-add", args)
            if let hash = (reply["torrent-added"] ?? reply["torrent-duplicate"])?.object?["hashString"]?.string {
                addedHashes.append(hash)
            }
        }
        for file in request.files {
            var args = common
            args["metainfo"] = .string(file.data.base64EncodedString())
            let reply = try await call("torrent-add", args)
            if let hash = (reply["torrent-added"] ?? reply["torrent-duplicate"])?.object?["hashString"]?.string {
                addedHashes.append(hash)
            }
        }
        if !shareArgs.isEmpty, !addedHashes.isEmpty {
            shareArgs["ids"] = ids(addedHashes)
            try await call("torrent-set", shareArgs)
        }
    }

    // MARK: - Server

    public func setGlobalDownloadLimit(bytesPerSecond: Int64) async throws {
        try await setGlobalLimit(down: true, bytesPerSecond: bytesPerSecond)
    }

    public func setGlobalUploadLimit(bytesPerSecond: Int64) async throws {
        try await setGlobalLimit(down: false, bytesPerSecond: bytesPerSecond)
    }

    /// Like qBittorrent: changes the limit of the mode that is currently active (normal or alternative).
    private func setGlobalLimit(down: Bool, bytesPerSecond: Int64) async throws {
        let s = try await call("session-get", ["fields": .array([.string("alt-speed-enabled")])])
        let kb = JSONValue.number(Double(max(bytesPerSecond, 0) / speedBytes))
        if s["alt-speed-enabled"]?.bool == true {
            try await call("session-set", [down ? "alt-speed-down" : "alt-speed-up": kb])
        } else {
            try await call("session-set", [down ? "speed-limit-down" : "speed-limit-up": kb,
                                           down ? "speed-limit-down-enabled" : "speed-limit-up-enabled": .bool(bytesPerSecond > 0)])
        }
    }

    public func toggleAltSpeedLimits() async throws {
        let s = try await call("session-get", ["fields": .array([.string("alt-speed-enabled")])])
        try await call("session-set", ["alt-speed-enabled": .bool(!(s["alt-speed-enabled"]?.bool ?? false))])
    }

    public func defaultSavePath() async throws -> String {
        let s = try await call("session-get", ["fields": .array([.string("download-dir")])])
        return s["download-dir"]?.string ?? "/"
    }

    public func directoryContent(_ path: String) async throws -> [String] { throw QBitError.unsupported }

    // MARK: - Server settings (mapped to qBittorrent preference keys, so one settings window serves both)

    public func preferences() async throws -> JSONObject {
        if rpcVersion == 0 { try await login() }
        return Self.mapPreferences(try await call("session-get"), speedBytes: speedBytes)
    }

    public func setPreferences(_ prefs: JSONObject) async throws {
        if rpcVersion == 0 { try await login() }
        let args = Self.unmapPreferences(prefs, speedBytes: speedBytes)
        guard !args.isEmpty else { return }
        try await call("session-set", args)
    }

    /// Weekday bitmask (Sun = 1 … Sat = 64) ↔ qBittorrent scheduler_days
    /// (0 every day, 1 weekdays, 2 weekends, 3…9 Monday…Sunday).
    static func schedulerDays(fromMask mask: Int) -> Int {
        switch mask {
        case 127: 0
        case 62: 1
        case 65: 2
        case 2: 3
        case 4: 4
        case 8: 5
        case 16: 6
        case 32: 7
        case 64: 8
        case 1: 9
        default: 0
        }
    }

    static func mask(fromSchedulerDays days: Int) -> Int {
        switch days {
        case 1: 62
        case 2: 65
        case 3...8: 1 << (days - 2)   // Monday = 2 … Saturday = 64
        case 9: 1                     // Sunday
        default: 127
        }
    }

    static func mapPreferences(_ s: JSONObject, speedBytes: Int64) -> JSONObject {
        func limit(_ value: String, _ enabled: String) -> JSONValue {
            .number(s[enabled]?.bool == true ? Double((s[value]?.int64 ?? 0) * speedBytes) : 0)
        }
        func bytes(_ key: String) -> JSONValue { .number(Double((s[key]?.int64 ?? 0) * speedBytes)) }
        var p: JSONObject = [:]
        p["save_path"] = s["download-dir"]
        p["temp_path_enabled"] = s["incomplete-dir-enabled"]
        p["temp_path"] = s["incomplete-dir"]
        p["incomplete_files_ext"] = s["rename-partial-files"]
        if let start = s["start-added-torrents"]?.bool { p["add_stopped_enabled"] = .bool(!start) }
        p["dl_limit"] = limit("speed-limit-down", "speed-limit-down-enabled")
        p["up_limit"] = limit("speed-limit-up", "speed-limit-up-enabled")
        p["alt_dl_limit"] = bytes("alt-speed-down")
        p["alt_up_limit"] = bytes("alt-speed-up")
        p["scheduler_enabled"] = s["alt-speed-time-enabled"]
        if let begin = s["alt-speed-time-begin"]?.int, let end = s["alt-speed-time-end"]?.int {
            p["schedule_from_hour"] = .number(Double(begin / 60)); p["schedule_from_min"] = .number(Double(begin % 60))
            p["schedule_to_hour"] = .number(Double(end / 60)); p["schedule_to_min"] = .number(Double(end % 60))
        }
        if let day = s["alt-speed-time-day"]?.int { p["scheduler_days"] = .number(Double(schedulerDays(fromMask: day))) }
        p["queueing_enabled"] = .bool(s["download-queue-enabled"]?.bool == true || s["seed-queue-enabled"]?.bool == true)
        p["max_active_downloads"] = s["download-queue-size"]
        p["max_active_uploads"] = s["seed-queue-size"]
        p["dont_count_slow_torrents"] = s["queue-stalled-enabled"]
        p["max_ratio_enabled"] = s["seedRatioLimited"]
        p["max_ratio"] = s["seedRatioLimit"]
        p["max_inactive_seeding_time_enabled"] = s["idle-seeding-limit-enabled"]
        p["max_inactive_seeding_time"] = s["idle-seeding-limit"]
        p["listen_port"] = s["peer-port"]
        p["random_port"] = s["peer-port-random-on-start"]
        p["upnp"] = s["port-forwarding-enabled"]
        p["max_connec"] = s["peer-limit-global"]
        p["max_connec_per_torrent"] = s["peer-limit-per-torrent"]
        p["dht"] = s["dht-enabled"]
        p["pex"] = s["pex-enabled"]
        p["lsd"] = s["lpd-enabled"]
        if let enc = s["encryption"]?.string {
            p["encryption"] = .number(enc == "required" ? 1 : enc == "tolerated" ? 2 : 0)
        }
        return p.compactMapValues { $0 }
    }

    /// Changed qBittorrent-style keys → `session-set` arguments. A key the UI did not change is not sent.
    static func unmapPreferences(_ p: JSONObject, speedBytes: Int64) -> JSONObject {
        var s: JSONObject = [:]
        func copy(_ from: String, _ to: String) { if let v = p[from] { s[to] = v } }
        func kb(_ v: JSONValue) -> JSONValue { .number(Double(max(v.int64 ?? 0, 0) / speedBytes)) }
        copy("save_path", "download-dir")
        copy("temp_path_enabled", "incomplete-dir-enabled")
        copy("temp_path", "incomplete-dir")
        copy("incomplete_files_ext", "rename-partial-files")
        if let stopped = p["add_stopped_enabled"]?.bool { s["start-added-torrents"] = .bool(!stopped) }
        for (key, value, enabled) in [("dl_limit", "speed-limit-down", "speed-limit-down-enabled"),
                                      ("up_limit", "speed-limit-up", "speed-limit-up-enabled")] {
            guard let v = p[key] else { continue }
            let on = (v.int64 ?? 0) > 0
            s[enabled] = .bool(on)
            if on { s[value] = kb(v) }
        }
        if let v = p["alt_dl_limit"] { s["alt-speed-down"] = kb(v) }
        if let v = p["alt_up_limit"] { s["alt-speed-up"] = kb(v) }
        copy("scheduler_enabled", "alt-speed-time-enabled")
        if p["schedule_from_hour"] != nil || p["schedule_from_min"] != nil {
            s["alt-speed-time-begin"] = .number(Double((p["schedule_from_hour"]?.int ?? 0) * 60 + (p["schedule_from_min"]?.int ?? 0)))
        }
        if p["schedule_to_hour"] != nil || p["schedule_to_min"] != nil {
            s["alt-speed-time-end"] = .number(Double((p["schedule_to_hour"]?.int ?? 0) * 60 + (p["schedule_to_min"]?.int ?? 0)))
        }
        if let days = p["scheduler_days"]?.int { s["alt-speed-time-day"] = .number(Double(mask(fromSchedulerDays: days))) }
        if let q = p["queueing_enabled"] { s["download-queue-enabled"] = q; s["seed-queue-enabled"] = q }
        copy("max_active_downloads", "download-queue-size")
        copy("max_active_uploads", "seed-queue-size")
        copy("dont_count_slow_torrents", "queue-stalled-enabled")
        copy("max_ratio_enabled", "seedRatioLimited")
        copy("max_ratio", "seedRatioLimit")
        copy("max_inactive_seeding_time_enabled", "idle-seeding-limit-enabled")
        copy("max_inactive_seeding_time", "idle-seeding-limit")
        copy("listen_port", "peer-port")
        copy("random_port", "peer-port-random-on-start")
        copy("upnp", "port-forwarding-enabled")
        copy("max_connec", "peer-limit-global")
        copy("max_connec_per_torrent", "peer-limit-per-torrent")
        copy("dht", "dht-enabled")
        copy("pex", "pex-enabled")
        copy("lsd", "lpd-enabled")
        if let e = p["encryption"]?.int { s["encryption"] = .string(e == 1 ? "required" : e == 2 ? "tolerated" : "preferred") }
        return s
    }
}
