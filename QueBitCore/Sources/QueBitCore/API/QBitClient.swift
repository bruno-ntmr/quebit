import Foundation

/// qBittorrent WebAPI v2 client for one server.
///
/// - Logs in lazily and keeps the `SID` cookie itself (no shared cookie storage).
/// - On HTTP 403 re-logs in once and retries the request.
/// - Sends `Referer`/`Origin` = server origin, required by qBittorrent's CSRF protection.
public actor QBitClient: TorrentBackend {
    public nonisolated let kind = BackendKind.qBittorrent
    public nonisolated let baseURL: URL
    private let username: String
    private let password: String
    private let transport: HTTPTransport

    private var sessionCookie: String?
    private var authenticated = false
    private var loginTask: Task<Void, Error>?
    private var cachedAPIVersion: APIVersion?

    public init(baseURL: URL, username: String, password: String, transport: HTTPTransport? = nil, trustSelfSigned: Bool = false) {
        self.baseURL = baseURL
        self.username = username
        self.password = password
        self.transport = transport ?? URLSessionTransport(baseURL: baseURL, trustSelfSigned: trustSelfSigned)
    }

    // MARK: - Auth

    public func login() async throws {
        if let loginTask { return try await loginTask.value }
        let task = Task { try await performLogin() }
        loginTask = task
        defer { loginTask = nil }
        try await task.value
    }

    private func performLogin() async throws {
        var request = try makeRequest("auth/login", method: "POST")
        request.httpBody = formEncode([("username", username), ("password", password)])
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await transport.send(request)
        if response.statusCode == 403 { throw QBitError.banned }
        guard response.statusCode == 200 else {
            throw QBitError.http(status: response.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        let body = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("Fails") { throw QBitError.invalidCredentials }
        sessionCookie = Self.sessionCookie(from: response)
        authenticated = true
        // No cookie + "Ok." happens when auth is bypassed for the client's subnet: fine.
    }

    public func logout() async {
        authenticated = false
        guard sessionCookie != nil else { return }
        _ = try? await send("auth/logout", method: "POST", retryOnForbidden: false)
        sessionCookie = nil
    }

    /// qBittorrent may use a custom cookie name (e.g. `QBT_SID_8080`); take any `*SID*` cookie.
    static func sessionCookie(from response: HTTPURLResponse) -> String? {
        guard let url = response.url else { return nil }
        let fields = response.allHeaderFields.reduce(into: [String: String]()) { dict, pair in
            if let k = pair.key as? String, let v = pair.value as? String { dict[k] = v }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        guard let sid = cookies.first(where: { $0.name.uppercased().contains("SID") }) else { return nil }
        return "\(sid.name)=\(sid.value)"
    }

    // MARK: - TorrentBackend

    public func serverVersion() async throws -> String { try await appVersion() }

    public func capabilities() async -> BackendCapabilities {
        var caps: BackendCapabilities = [.categories, .tags, .queue, .sequentialDownload, .firstLastPiecePriority,
                                         .serverPreferences, .rename, .forceStart, .contentLayout, .skipHashCheck,
                                         .addTrackers, .maximumFilePriority]
        if let v = try? await apiVersion(), v >= APIVersion(2, 11) { caps.insert(.remoteFolderBrowser) }
        return caps
    }

    public func sync(_ store: MainDataStore) async throws -> (MainDataStore, MainDataStore.Change) {
        let response = try await mainData(rid: store.rid)
        var next = store
        let change = next.apply(response)
        return (next, change)
    }

    public func defaultSavePath() async throws -> String {
        try await preferences()["save_path"]?.string ?? "/"
    }

    // MARK: - App

    public func appVersion() async throws -> String {
        try await text("app/version")
    }

    public func apiVersion() async throws -> APIVersion {
        if let cachedAPIVersion { return cachedAPIVersion }
        let s = try await text("app/webapiVersion")
        guard let v = APIVersion(string: s) else { throw QBitError.decoding("webapiVersion: \(s)") }
        cachedAPIVersion = v
        return v
    }

    public func preferences() async throws -> JSONObject {
        try await json("app/preferences")
    }

    public func setPreferences(_ prefs: JSONObject) async throws {
        let data = try JSONEncoder().encode(prefs)
        try await post("app/setPreferences", [("json", String(decoding: data, as: UTF8.self))])
    }

    /// Server-side folder listing (WebAPI ≥ 2.11). Returns absolute paths of sub-folders.
    public func directoryContent(_ path: String) async throws -> [String] {
        try await json("app/getDirectoryContent", query: [("dirPath", path), ("mode", "dirs")])
    }

    // MARK: - Sync

    public func mainData(rid: Int) async throws -> MainDataResponse {
        try await json("sync/maindata", query: [("rid", String(rid))])
    }

    public func torrentPeers(hash: String, rid: Int) async throws -> TorrentPeersResponse {
        try await json("sync/torrentPeers", query: [("hash", hash), ("rid", String(rid))])
    }

    // MARK: - Torrent details

    public func files(hash: String) async throws -> [TorrentFile] {
        try await json("torrents/files", query: [("hash", hash)])
    }

    public func trackers(hash: String) async throws -> [TorrentTracker] {
        try await json("torrents/trackers", query: [("hash", hash)])
    }

    public func properties(hash: String) async throws -> TorrentProperties {
        try await json("torrents/properties", query: [("hash", hash)])
    }

    public func pieceStates(hash: String) async throws -> [PieceState] {
        let raw: [Int] = try await json("torrents/pieceStates", query: [("hash", hash)])
        return raw.map { PieceState(rawValue: $0) ?? .missing }
    }

    public func webSeeds(hash: String) async throws -> [String] {
        struct Seed: Decodable { let url: String }
        let seeds: [Seed] = try await json("torrents/webseeds", query: [("hash", hash)])
        return seeds.map(\.url)
    }

    // MARK: - Torrent commands

    public func start(_ hashes: [String]) async throws {
        let path = try await apiVersion().usesStopStart ? "torrents/start" : "torrents/resume"
        try await post(path, [("hashes", joined(hashes))])
    }

    public func stop(_ hashes: [String]) async throws {
        let path = try await apiVersion().usesStopStart ? "torrents/stop" : "torrents/pause"
        try await post(path, [("hashes", joined(hashes))])
    }

    public func setForceStart(_ hashes: [String], _ value: Bool) async throws {
        try await post("torrents/setForceStart", [("hashes", joined(hashes)), ("value", value ? "true" : "false")])
    }

    public func delete(_ hashes: [String], deleteFiles: Bool) async throws {
        try await post("torrents/delete", [("hashes", joined(hashes)), ("deleteFiles", deleteFiles ? "true" : "false")])
    }

    public func recheck(_ hashes: [String]) async throws {
        try await post("torrents/recheck", [("hashes", joined(hashes))])
    }

    public func reannounce(_ hashes: [String]) async throws {
        try await post("torrents/reannounce", [("hashes", joined(hashes))])
    }

    /// Fails with `.conflict` when queueing is disabled on the server.
    public func moveInQueue(_ hashes: [String], _ move: QueueMove) async throws {
        let endpoint = switch move {
        case .top: "topPrio"
        case .up: "increasePrio"
        case .down: "decreasePrio"
        case .bottom: "bottomPrio"
        }
        try await post("torrents/\(endpoint)", [("hashes", joined(hashes))])
    }

    public func setLocation(_ hashes: [String], to location: String) async throws {
        try await post("torrents/setLocation", [("hashes", joined(hashes)), ("location", location)])
    }

    public func rename(_ hash: String, to name: String) async throws {
        try await post("torrents/rename", [("hash", hash), ("name", name)])
    }

    public func setCategory(_ hashes: [String], _ category: String) async throws {
        try await post("torrents/setCategory", [("hashes", joined(hashes)), ("category", category)])
    }

    public func createCategory(_ name: String, savePath: String = "") async throws {
        try await post("torrents/createCategory", [("category", name), ("savePath", savePath)])
    }

    public func addTags(_ hashes: [String], _ tags: [String]) async throws {
        try await post("torrents/addTags", [("hashes", joined(hashes)), ("tags", tags.joined(separator: ","))])
    }

    public func removeTags(_ hashes: [String], _ tags: [String]) async throws {
        try await post("torrents/removeTags", [("hashes", joined(hashes)), ("tags", tags.joined(separator: ","))])
    }

    public func createTags(_ tags: [String]) async throws {
        try await post("torrents/createTags", [("tags", tags.joined(separator: ","))])
    }

    /// Bytes per second; 0 = unlimited.
    public func setDownloadLimit(_ hashes: [String], bytesPerSecond: Int64) async throws {
        try await post("torrents/setDownloadLimit", [("hashes", joined(hashes)), ("limit", String(bytesPerSecond))])
    }

    public func setUploadLimit(_ hashes: [String], bytesPerSecond: Int64) async throws {
        try await post("torrents/setUploadLimit", [("hashes", joined(hashes)), ("limit", String(bytesPerSecond))])
    }

    public func toggleSequentialDownload(_ hashes: [String]) async throws {
        try await post("torrents/toggleSequentialDownload", [("hashes", joined(hashes))])
    }

    public func toggleFirstLastPiecePriority(_ hashes: [String]) async throws {
        try await post("torrents/toggleFirstLastPiecePrio", [("hashes", joined(hashes))])
    }

    public func setFilePriority(hash: String, fileIndexes: [Int], _ priority: FilePriority) async throws {
        guard !fileIndexes.isEmpty else { return }
        try await post("torrents/filePrio", [
            ("hash", hash),
            ("id", fileIndexes.map(String.init).joined(separator: "|")),
            ("priority", String(priority.rawValue))
        ])
    }

    public func addTrackers(hash: String, urls: [String]) async throws {
        try await post("torrents/addTrackers", [("hash", hash), ("urls", urls.joined(separator: "\n"))])
    }

    public func add(_ request: AddTorrentRequest) async throws {
        var body = MultipartBody()
        for (k, v) in request.formFields() { body.addField(k, v) }
        for f in request.files {
            body.addFile(field: "torrents", fileName: f.fileName, mimeType: "application/x-bittorrent", content: f.data)
        }
        let contentType = body.contentType
        let payload = body.finish()
        let data = try await send("torrents/add", method: "POST") { req in
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = payload
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("Fails") { throw QBitError.badRequest("") }
    }

    // MARK: - Transfer

    public func altSpeedLimitsEnabled() async throws -> Bool {
        try await text("transfer/speedLimitsMode") == "1"
    }

    /// Global limit in bytes/s; 0 = unlimited. Applies to the currently active mode (normal or alternative).
    public func setGlobalDownloadLimit(bytesPerSecond: Int64) async throws {
        try await post("transfer/setDownloadLimit", [("limit", String(max(0, bytesPerSecond)))])
    }

    public func setGlobalUploadLimit(bytesPerSecond: Int64) async throws {
        try await post("transfer/setUploadLimit", [("limit", String(max(0, bytesPerSecond)))])
    }

    public func toggleAltSpeedLimits() async throws {
        try await post("transfer/toggleSpeedLimitsMode", [])
    }

    // MARK: - Plumbing

    private func joined(_ hashes: [String]) -> String { hashes.isEmpty ? "" : hashes.joined(separator: "|") }

    private func text(_ path: String, query: [(String, String)] = []) async throws -> String {
        let data = try await send(path, method: "GET", query: query)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func json<T: Decodable>(_ path: String, query: [(String, String)] = []) async throws -> T {
        let data = try await send(path, method: "GET", query: query)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw QBitError.decoding("\(path): \(error)")
        }
    }

    private func post(_ path: String, _ form: [(String, String)]) async throws {
        let body = formEncode(form)
        _ = try await send(path, method: "POST") { req in
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
    }

    private func send(
        _ path: String,
        method: String,
        query: [(String, String)] = [],
        retryOnForbidden: Bool = true,
        configure: (inout URLRequest) -> Void = { _ in }
    ) async throws -> Data {
        if !authenticated, retryOnForbidden { try await login() }
        var request = try makeRequest(path, method: method, query: query)
        configure(&request)
        var (data, response) = try await transport.send(request)
        if response.statusCode == 403, retryOnForbidden {
            authenticated = false
            sessionCookie = nil
            try await login()
            request = try makeRequest(path, method: method, query: query)
            configure(&request)
            (data, response) = try await transport.send(request)
            if response.statusCode == 403 { throw QBitError.forbidden }
        }
        let body = String(decoding: data, as: UTF8.self)
        switch response.statusCode {
        case 200...299: return data
        case 400: throw QBitError.badRequest(body)
        case 403: throw QBitError.forbidden
        case 404: throw QBitError.notFound(body.isEmpty ? path : body)
        case 409: throw QBitError.conflict(body)
        case 415: throw QBitError.unsupportedMediaType(body)
        default: throw QBitError.http(status: response.statusCode, body: body)
        }
    }

    private func makeRequest(_ path: String, method: String, query: [(String, String)] = []) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL.appending(path: "api/v2/\(path)"), resolvingAgainstBaseURL: false)
        else { throw QBitError.invalidURL }
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard let url = components.url else { throw QBitError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        let origin = Self.origin(of: baseURL)
        request.setValue(origin, forHTTPHeaderField: "Referer")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        if let sessionCookie { request.setValue(sessionCookie, forHTTPHeaderField: "Cookie") }
        return request
    }

    static func origin(of url: URL) -> String {
        var c = URLComponents()
        c.scheme = url.scheme
        c.host = url.host()
        c.port = url.port
        return c.string ?? url.absoluteString
    }

    private func formEncode(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let s = fields.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
        return Data(s.utf8)
    }
}
