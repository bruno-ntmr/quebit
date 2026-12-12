import Foundation

public enum ContentLayout: String, Sendable, Hashable, CaseIterable, Codable {
    case original = "Original"
    case subfolder = "Subfolder"
    case noSubfolder = "NoSubfolder"
}

/// Per-torrent seeding limit override when adding a torrent (share ratio, seeding time, or inactive seeding time).
public enum ShareLimit<Value: Sendable & Hashable>: Sendable, Hashable {
    /// Inherit the server's global setting.
    case serverDefault
    /// Never stop for this criterion (qBittorrent `-1`, Transmission mode `2`).
    case unlimited
    /// Stop once this value is reached (qBittorrent `>= 0`, Transmission mode `1`).
    case custom(Value)
}

/// Parameters for `torrents/add`.
public struct AddTorrentRequest: Sendable {
    public struct TorrentFileUpload: Sendable {
        public var fileName: String
        public var data: Data
        public init(fileName: String, data: Data) { self.fileName = fileName; self.data = data }
    }

    /// Magnet links or http(s) URLs to .torrent files.
    public var urls: [String] = []
    public var files: [TorrentFileUpload] = []

    public var savePath: String?
    public var category: String?
    public var tags: [String] = []
    public var startStopped = false
    public var skipChecking = false
    public var sequentialDownload = false
    public var firstLastPiecePriority = false
    public var contentLayout: ContentLayout?
    public var addToTopOfQueue = false
    public var rename: String?
    /// qBittorrent ≥ 4.6: "MetadataReceived" / "FilesChecked" — the torrent stops by itself then.
    public var stopCondition: String?
    /// Share ratio after which seeding stops.
    public var ratioLimit: ShareLimit<Double> = .serverDefault
    /// Total seeding time limit in minutes (qBittorrent).
    public var seedingTimeLimit: ShareLimit<Int> = .serverDefault
    /// Inactive seeding time limit in minutes.
    public var inactiveSeedingTimeLimit: ShareLimit<Int> = .serverDefault

    public init(urls: [String] = [], files: [TorrentFileUpload] = []) {
        self.urls = urls
        self.files = files
    }

    func formFields() -> [(String, String)] {
        var f: [(String, String)] = []
        if !urls.isEmpty { f.append(("urls", urls.joined(separator: "\n"))) }
        if let savePath, !savePath.isEmpty { f.append(("savepath", savePath)) }
        if let category { f.append(("category", category)) }
        if !tags.isEmpty { f.append(("tags", tags.joined(separator: ","))) }
        // "stopped" is the 5.x name, "paused" the 4.x one; unknown keys are ignored.
        f.append(("stopped", startStopped ? "true" : "false"))
        f.append(("paused", startStopped ? "true" : "false"))
        if skipChecking { f.append(("skip_checking", "true")) }
        if sequentialDownload { f.append(("sequentialDownload", "true")) }
        if firstLastPiecePriority { f.append(("firstLastPiecePrio", "true")) }
        if let contentLayout { f.append(("contentLayout", contentLayout.rawValue)) }
        if addToTopOfQueue { f.append(("addToTopOfQueue", "true")) }
        if let rename, !rename.isEmpty { f.append(("rename", rename)) }
        if let stopCondition { f.append(("stopCondition", stopCondition)) }
        switch ratioLimit {
        case .serverDefault: break
        case .unlimited: f.append(("ratioLimit", "-1"))
        case .custom(let v): f.append(("ratioLimit", String(max(0, v))))
        }
        switch seedingTimeLimit {
        case .serverDefault: break
        case .unlimited: f.append(("seedingTimeLimit", "-1"))
        case .custom(let m): f.append(("seedingTimeLimit", String(max(0, m))))
        }
        switch inactiveSeedingTimeLimit {
        case .serverDefault: break
        case .unlimited: f.append(("inactiveSeedingTimeLimit", "-1"))
        case .custom(let m): f.append(("inactiveSeedingTimeLimit", String(max(0, m))))
        }
        return f
    }
}

/// Minimal multipart/form-data encoder.
struct MultipartBody {
    let boundary = "QueBit-\(UUID().uuidString)"
    private(set) var data = Data()

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func addField(_ name: String, _ value: String) {
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
        append(value)
        append("\r\n")
    }

    mutating func addFile(field: String, fileName: String, mimeType: String, content: Data) {
        let safeName = fileName.replacingOccurrences(of: "\"", with: "_")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(safeName)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        data.append(content)
        append("\r\n")
    }

    mutating func finish() -> Data {
        append("--\(boundary)--\r\n")
        return data
    }

    private mutating func append(_ s: String) { data.append(Data(s.utf8)) }
}
