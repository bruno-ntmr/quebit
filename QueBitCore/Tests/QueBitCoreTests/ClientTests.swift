import Foundation
import Testing
@testable import QueBitCore

/// Scripted fake server.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    struct Reply { var status: Int; var body: String; var headers: [String: String] = [:] }

    private let lock = NSLock()
    private var handler: (URLRequest) -> Reply
    private(set) var requests: [URLRequest] = []

    init(_ handler: @escaping (URLRequest) -> Reply) { self.handler = handler }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply = lock.withLock {
            requests.append(request)
            return handler(request)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        return (Data(reply.body.utf8), response)
    }

    var paths: [String] { lock.withLock { requests.map { $0.url!.path() } } }
}

extension URLRequest {
    var formBody: [String: String] {
        guard let body = httpBody, let s = String(data: body, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for pair in s.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            out[kv[0]] = kv.count > 1 ? kv[1] : ""
        }
        return out
    }
}

@Suite struct ClientTests {
    let base = URL(string: "http://nas.local:8888/")!

    @Test func loginSendsCSRFHeadersAndKeepsCookie() async throws {
        let stub = StubTransport { req in
            switch req.url!.path() {
            case "/api/v2/auth/login":
                return .init(status: 200, body: "Ok.", headers: ["Set-Cookie": "SID=abc123; HttpOnly; path=/"])
            case "/api/v2/app/version":
                return .init(status: req.value(forHTTPHeaderField: "Cookie") == "SID=abc123" ? 200 : 403, body: "v5.0.0")
            default:
                return .init(status: 404, body: "")
            }
        }
        let client = QBitClient(baseURL: base, username: "admin", password: "p&ss word", transport: stub)
        #expect(try await client.appVersion() == "v5.0.0")

        let login = stub.requests[0]
        #expect(login.httpMethod == "POST")
        #expect(login.value(forHTTPHeaderField: "Referer") == "http://nas.local:8888")
        #expect(login.value(forHTTPHeaderField: "Origin") == "http://nas.local:8888")
        #expect(login.formBody["password"] == "p&ss word")
        #expect(stub.paths == ["/api/v2/auth/login", "/api/v2/app/version"])
    }

    @Test func wrongPassword() async {
        let stub = StubTransport { _ in .init(status: 200, body: "Fails.") }
        let client = QBitClient(baseURL: base, username: "admin", password: "x", transport: stub)
        await #expect(throws: QBitError.invalidCredentials) { try await client.login() }
    }

    @Test func bannedIP() async {
        let stub = StubTransport { _ in .init(status: 403, body: "Your IP address has been banned") }
        let client = QBitClient(baseURL: base, username: "admin", password: "x", transport: stub)
        await #expect(throws: QBitError.banned) { try await client.login() }
    }

    @Test func expiredSessionIsRestoredOnce() async throws {
        var logins = 0
        let stub = StubTransport { req in
            if req.url!.path() == "/api/v2/auth/login" {
                logins += 1
                return .init(status: 200, body: "Ok.", headers: ["Set-Cookie": "SID=s\(logins); path=/"])
            }
            // first session is "expired"
            return req.value(forHTTPHeaderField: "Cookie") == "SID=s2" ? .init(status: 200, body: "2.11.2") : .init(status: 403, body: "Forbidden")
        }
        let client = QBitClient(baseURL: base, username: "u", password: "p", transport: stub)
        #expect(try await client.apiVersion() == APIVersion(2, 11, 2))
        #expect(logins == 2)
    }

    @Test func customCookieName() async throws {
        let stub = StubTransport { req in
            if req.url!.path() == "/api/v2/auth/login" {
                return .init(status: 200, body: "Ok.", headers: ["Set-Cookie": "QBT_SID_8888=zzz; HttpOnly; path=/"])
            }
            return .init(status: req.value(forHTTPHeaderField: "Cookie") == "QBT_SID_8888=zzz" ? 200 : 403, body: "v5.1.0")
        }
        let client = QBitClient(baseURL: base, username: "u", password: "p", transport: stub)
        #expect(try await client.appVersion() == "v5.1.0")
    }

    @Test(arguments: [("2.11.2", "/api/v2/torrents/stop"), ("2.9.3", "/api/v2/torrents/pause")])
    func stopUsesVersionSpecificEndpoint(version: String, expectedPath: String) async throws {
        let stub = StubTransport { req in
            switch req.url!.path() {
            case "/api/v2/auth/login": .init(status: 200, body: "Ok.", headers: ["Set-Cookie": "SID=a; path=/"])
            case "/api/v2/app/webapiVersion": .init(status: 200, body: version)
            default: .init(status: 200, body: "")
            }
        }
        let client = QBitClient(baseURL: base, username: "u", password: "p", transport: stub)
        try await client.stop(["h1", "h2"])
        #expect(stub.paths.last == expectedPath)
        #expect(stub.requests.last?.formBody["hashes"] == "h1|h2")
    }

    @Test func errorsAreMapped() async {
        let stub = StubTransport { req in
            switch req.url!.path() {
            case "/api/v2/auth/login": .init(status: 200, body: "Ok.")
            case "/api/v2/torrents/topPrio": .init(status: 409, body: "Torrent queueing must be enabled")
            default: .init(status: 404, body: "")
            }
        }
        let client = QBitClient(baseURL: base, username: "u", password: "p", transport: stub)
        await #expect(throws: QBitError.conflict("Torrent queueing must be enabled")) {
            try await client.moveInQueue(["h"], .top)
        }
    }

    @Test func addTorrentIsMultipart() async throws {
        let stub = StubTransport { req in
            req.url!.path() == "/api/v2/auth/login" ? .init(status: 200, body: "Ok.") : .init(status: 200, body: "Ok.")
        }
        let client = QBitClient(baseURL: base, username: "u", password: "p", transport: stub)
        var add = AddTorrentRequest(urls: ["magnet:?xt=urn:btih:abc"], files: [.init(fileName: "a.torrent", data: Data("d4:infode".utf8))])
        add.savePath = "/downloads/linux"
        add.startStopped = true
        add.tags = ["iso", "4k"]
        try await client.add(add)

        let req = try #require(stub.requests.last)
        #expect(req.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("name=\"urls\"\r\n\r\nmagnet:?xt=urn:btih:abc\r\n"))
        #expect(body.contains("name=\"savepath\"\r\n\r\n/downloads/linux\r\n"))
        #expect(body.contains("name=\"stopped\"\r\n\r\ntrue\r\n"))
        #expect(body.contains("name=\"tags\"\r\n\r\niso,4k\r\n"))
        #expect(body.contains("filename=\"a.torrent\"\r\nContent-Type: application/x-bittorrent"))
        #expect(!body.contains("ratioLimit"), "serverDefault omits share limit fields")
    }

    @Test func addTorrentWithShareLimits() async throws {
        let stub = StubTransport { _ in .init(status: 200, body: "Ok.") }
        let client = QBitClient(baseURL: base, username: "u", password: "p", transport: stub)
        var add = AddTorrentRequest(urls: ["magnet:?xt=urn:btih:abc"])
        add.ratioLimit = .custom(2.5)
        add.seedingTimeLimit = .unlimited
        add.inactiveSeedingTimeLimit = .custom(60)
        try await client.add(add)

        let body = String(decoding: stub.requests.last?.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains("name=\"ratioLimit\"\r\n\r\n2.5\r\n"))
        #expect(body.contains("name=\"seedingTimeLimit\"\r\n\r\n-1\r\n"))
        #expect(body.contains("name=\"inactiveSeedingTimeLimit\"\r\n\r\n60\r\n"))
    }

    @Test func filePriorityJoinsIndexes() async throws {
        let stub = StubTransport { _ in .init(status: 200, body: "Ok.") }
        let client = QBitClient(baseURL: base, username: "u", password: "p", transport: stub)
        try await client.setFilePriority(hash: "h", fileIndexes: [0, 3, 4], .doNotDownload)
        let form = try #require(stub.requests.last?.formBody)
        #expect(form == ["hash": "h", "id": "0|3|4", "priority": "0"])
    }

    @Test func baseURLWithPathPrefix() async throws {
        let stub = StubTransport { _ in .init(status: 200, body: "v5.0.0") }
        let client = QBitClient(baseURL: URL(string: "https://example.org/qbt/")!, username: "u", password: "p", transport: stub)
        _ = try await client.appVersion()
        #expect(stub.paths.last == "/qbt/api/v2/app/version")
        #expect(stub.requests.last?.value(forHTTPHeaderField: "Referer") == "https://example.org")
    }

    @Test func bypassAuthWithoutCookieLogsInOnce() async throws {
        let stub = StubTransport { req in
            switch req.url!.path() {
            case "/api/v2/auth/login": .init(status: 200, body: "Ok.")
            case "/api/v2/app/version": .init(status: 200, body: "v5.0.0")
            default: .init(status: 404, body: "")
            }
        }
        let client = QBitClient(baseURL: base, username: "", password: "", transport: stub)
        #expect(try await client.appVersion() == "v5.0.0")
        #expect(try await client.appVersion() == "v5.0.0")
        #expect(stub.paths == ["/api/v2/auth/login", "/api/v2/app/version", "/api/v2/app/version"])
    }

    @Test func urlSessionTransportDeallocatesWithoutRetainCycle() {
        weak var weakTransport: URLSessionTransport?
        do {
            let transport = URLSessionTransport(baseURL: base, trustSelfSigned: true)
            weakTransport = transport
            #expect(weakTransport != nil)
        }
        #expect(weakTransport == nil)
    }
}

@Suite struct MiscTests {
    @Test func apiVersionParsing() {
        #expect(APIVersion(string: "2.11.2") == APIVersion(2, 11, 2))
        #expect(APIVersion(string: "v2.8") == APIVersion(2, 8, 0))
        #expect(APIVersion(string: "garbage") == nil)
        #expect(APIVersion(2, 11, 0).usesStopStart)
        #expect(!APIVersion(2, 10, 4).usesStopStart)
    }

    @Test func serverURLNormalization() {
        #expect(ServerConfig.normalizedURL(from: "nas.local:8888")?.absoluteString == "http://nas.local:8888/")
        #expect(ServerConfig.normalizedURL(from: " HTTPS://example.org/qbt ")?.absoluteString == "https://example.org/qbt/")
        #expect(ServerConfig.normalizedURL(from: "ftp://x") == nil)
        #expect(ServerConfig.normalizedURL(from: "") == nil)
    }

    @Test func localAccessPathMapping() {
        let access = LocalAccess(remotePath: "/downloads/", bookmark: Data(), displayPath: "/Volumes/downloads")
        #expect(access.relativeComponents(of: "/downloads/linux/a.iso") == ["linux", "a.iso"])
        #expect(access.relativeComponents(of: "/downloads") == [])
        #expect(access.relativeComponents(of: "/downloadsX/a") == nil, "prefix must match whole components")
        #expect(access.relativeComponents(of: "/srv/a") == nil)
        #expect(LocalAccess.relativeComponents(of: "/a/b", under: "/") == ["a", "b"])
        #expect(access.serverPath(components: ["movies", "2026"]) == "/downloads/movies/2026")
        #expect(access.serverPath(components: []) == "/downloads")
        #expect(LocalAccess.serverPath(root: "/", components: []) == "/")
    }

    @Test func severalFolderMappings() throws {
        // A config with the single mapping of older versions loads as a list of one.
        let old = #"{"id":"6B1B3E2C-7A4A-4E0B-9C1D-2F1D7A0B3C4D","name":"N","url":"http://nas:8080/","username":"admin","trustSelfSigned":false,"connectOnLaunch":true,"localAccess":{"remotePath":"/downloads","bookmark":"","displayPath":"/Volumes/downloads"}}"#
        let decoded = try JSONDecoder().decode(ServerConfig.self, from: Data(old.utf8))
        #expect(decoded.localFolders.map(\.remotePath) == ["/downloads"])

        var config = decoded
        config.localFolders = [
            LocalAccess(remotePath: "/data", bookmark: Data(), displayPath: "/Volumes/data"),
            LocalAccess(remotePath: "/data/movies", bookmark: Data(), displayPath: "/Volumes/movies"),
            LocalAccess(remotePath: "/media", bookmark: Data(), displayPath: "/Volumes/media"),
        ]
        #expect(config.localFolder(for: "/data/movies/2026")?.remotePath == "/data/movies")
        #expect(config.localFolder(for: "/data/linux")?.remotePath == "/data")
        #expect(config.localFolder(for: "/srv/x") == nil)
        let json = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        #expect(json.contains("localFolders") && !json.contains("localAccess"))
        #expect(try JSONDecoder().decode(ServerConfig.self, from: Data(json.utf8)).localFolders.count == 3)
    }

    @Test func oldConfigsStillDecode() throws {
        let json = #"[{"id":"6B1B3E2C-7A4A-4E0B-9C1D-2F1D7A0B3C4D","name":"N","url":"http://nas:8080/","username":"admin","trustSelfSigned":false,"connectOnLaunch":true}]"#
        let configs = try JSONDecoder().decode([ServerConfig].self, from: Data(json.utf8))
        #expect(configs.first?.hasLocalFolders == false)
    }

    @Test func magnetParsing() throws {
        let m = try #require(MagnetLink("magnet:?xt=urn:btih:ABCDEF&dn=Ubuntu%2026.04&tr=udp://t1&tr=udp://t2"))
        #expect(m.infoHash == "abcdef")
        #expect(m.displayName == "Ubuntu 26.04")
        #expect(m.trackers == ["udp://t1", "udp://t2"])
        #expect(MagnetLink("https://example.org") == nil)
        // base32 info-hash (32 chars) → hex
        let b32 = try #require(MagnetLink("magnet:?xt=urn:btih:AGYMLZHBNYLJNS5JWWX2O6EKUAHGNFMA"))
        #expect(b32.infoHash?.count == 40)
        #expect(b32.infoHash == "01b0c5e4e16e1696cba9b5afa7788aa00e669580")
    }

    @Test func filePriorityFromServer() {
        #expect(FilePriority(serverValue: 0) == .doNotDownload)
        #expect(FilePriority(serverValue: 4) == .normal)
        #expect(FilePriority(serverValue: 6) == .high)
        #expect(FilePriority(serverValue: 7) == .maximum)
    }
}
