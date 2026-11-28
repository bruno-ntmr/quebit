import Foundation
import CryptoKit
import QueBitCore

/// Demo mode for screenshots and trying the app without a server:
///   open QueBit.app --args -QueBitDemo YES
/// Two made-up servers answer the qBittorrent WebAPI from memory with freely licensed content
/// (Linux images, Blender open movies…). Nothing is saved: no server list, passwords or caches.
enum Demo {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "QueBitDemo") }

    static let servers: [ServerConfig] = [
        ServerConfig(id: UUID(uuidString: "D0000000-0000-0000-0000-000000000001")!, name: "Home NAS",
                     url: URL(string: "http://nas.local:8080")!, username: "admin"),
        ServerConfig(id: UUID(uuidString: "D0000000-0000-0000-0000-000000000002")!, name: "Seedbox",
                     url: URL(string: "https://seedbox.example:8080")!, username: "admin"),
    ]

    static func transport(for config: ServerConfig) -> HTTPTransport {
        DemoTransport(catalog: config.id == servers[0].id ? .nas : .seedbox)
    }
}

nonisolated private struct DemoTorrent {
    var name: String
    var size: Int64
    var progress: Double
    var state: String
    var category: String
    var tags: String
    var down: Int64 = 0
    var up: Int64 = 0
    var ratio: Double = 0
    var seeds: (Int, Int) = (0, 40)
    var peers: (Int, Int) = (0, 12)
    var daysAgo: Double = 3
    var files: [(String, Int64)] = []
    var tracker = "udp://tracker.opentrackr.org:1337/announce"
}

nonisolated private enum Catalog { case nas, seedbox }

nonisolated private final class DemoTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var torrents: [String: DemoTorrent]
    private var rid = 0
    private var altSpeed = false
    private let now = Date().timeIntervalSince1970

    init(catalog: Catalog) {
        var list: [DemoTorrent]
        let gb: Int64 = 1 << 30, mb: Int64 = 1 << 20
        switch catalog {
        case .nas:
            list = [
                DemoTorrent(name: "ubuntu-26.04-desktop-amd64.iso", size: 6 * gb + 310 * mb, progress: 0.62, state: "downloading",
                            category: "Linux", tags: "iso", down: 18_400_000, up: 1_200_000, ratio: 0.08, seeds: (48, 312), peers: (6, 40),
                            daysAgo: 0.02, tracker: "https://torrent.ubuntu.com/announce"),
                DemoTorrent(name: "Sintel (2010) 1080p", size: 1 * gb + 220 * mb, progress: 0.31, state: "downloading",
                            category: "Movies", tags: "open-movie", down: 6_800_000, up: 420_000, ratio: 0.02, seeds: (21, 140), peers: (4, 18),
                            daysAgo: 0.05, files: [("Sintel.2010.1080p.mkv", 1 * gb + 200 * mb), ("Sintel.2010.en.srt", 90_000), ("poster.jpg", 2 * mb)]),
                DemoTorrent(name: "Tears of Steel (2012) 4K", size: 6 * gb + 700 * mb, progress: 0.08, state: "stalledDL",
                            category: "Movies", tags: "open-movie, 4k", seeds: (0, 9), peers: (0, 3), daysAgo: 0.1,
                            files: [("Tears.of.Steel.2012.2160p.mkv", 6 * gb + 690 * mb), ("README.txt", 4_000)]),
                DemoTorrent(name: "Big Buck Bunny (2008) 4K 60fps", size: 2 * gb + 900 * mb, progress: 1, state: "uploading",
                            category: "Movies", tags: "open-movie, 4k", up: 2_300_000, ratio: 4.12, seeds: (0, 520), peers: (7, 31), daysAgo: 21,
                            files: [("Big.Buck.Bunny.2008.2160p60.mp4", 2 * gb + 890 * mb), ("bbb-poster.png", 6 * mb)]),
                DemoTorrent(name: "Cosmos Laundromat (2015) 1080p", size: 960 * mb, progress: 1, state: "stalledUP",
                            category: "Movies", tags: "open-movie", ratio: 2.48, seeds: (0, 88), peers: (0, 2), daysAgo: 40,
                            files: [("Cosmos.Laundromat.2015.1080p.mkv", 955 * mb), ("subs/en.srt", 60_000), ("subs/ru.srt", 64_000)]),
                DemoTorrent(name: "Spring (2019) Blender Open Movie", size: 1 * gb + 40 * mb, progress: 0.54, state: "stoppedDL",
                            category: "Movies", tags: "open-movie", ratio: 0.11, seeds: (0, 35), peers: (0, 4), daysAgo: 6,
                            files: [("Spring.2019.1080p.mkv", 1 * gb + 30 * mb), ("credits.txt", 3_000)]),
                DemoTorrent(name: "debian-13.2.0-amd64-DVD-1.iso", size: 3 * gb + 800 * mb, progress: 1, state: "uploading",
                            category: "Linux", tags: "iso", up: 860_000, ratio: 1.73, seeds: (0, 210), peers: (3, 14), daysAgo: 12,
                            tracker: "http://bttracker.debian.org:6969/announce"),
                DemoTorrent(name: "Fedora-Workstation-Live-43-1.6.x86_64.iso", size: 2 * gb + 300 * mb, progress: 1, state: "stalledUP",
                            category: "Linux", tags: "iso", ratio: 0.94, seeds: (0, 180), peers: (0, 6), daysAgo: 17,
                            tracker: "http://torrent.fedoraproject.org:6969/announce"),
                DemoTorrent(name: "archlinux-2026.11.01-x86_64.iso", size: 1 * gb + 290 * mb, progress: 1, state: "queuedUP",
                            category: "Linux", tags: "iso", ratio: 3.05, seeds: (0, 400), peers: (0, 20), daysAgo: 27),
                DemoTorrent(name: "openSUSE-Tumbleweed-DVD-x86_64-Current.iso", size: 4 * gb + 600 * mb, progress: 0.77, state: "missingFiles",
                            category: "Linux", tags: "iso", ratio: 0.2, seeds: (0, 60), peers: (0, 5), daysAgo: 30),
                DemoTorrent(name: "Apollo 11 — Mission Audio (NASA)", size: 7 * gb + 100 * mb, progress: 1, state: "stalledUP",
                            category: "Audio", tags: "archive", ratio: 1.12, seeds: (0, 44), peers: (0, 1), daysAgo: 55,
                            files: (1...8).map { ("Apollo 11/Day \($0).flac", 880 * mb) }),
                DemoTorrent(name: "enwiki-20261101-pages-articles.xml.bz2", size: 24 * gb + 500 * mb, progress: 0.12, state: "queuedDL",
                            category: "", tags: "archive", seeds: (0, 70), peers: (0, 9), daysAgo: 0.3),
            ]
        case .seedbox:
            list = [
                DemoTorrent(name: "Blender-5.0-macos-arm64.dmg", size: 420 * mb, progress: 1, state: "uploading",
                            category: "Software", tags: "", up: 3_400_000, ratio: 6.8, seeds: (0, 900), peers: (12, 60), daysAgo: 9),
                DemoTorrent(name: "LibreOffice_26.2.0_MacOS_aarch64.dmg", size: 380 * mb, progress: 1, state: "uploading",
                            category: "Software", tags: "", up: 1_100_000, ratio: 3.9, seeds: (0, 430), peers: (5, 22), daysAgo: 14),
                DemoTorrent(name: "Project Gutenberg — Top 100 (EPUB)", size: 310 * mb, progress: 1, state: "stalledUP",
                            category: "Books", tags: "archive", ratio: 1.4, seeds: (0, 30), peers: (0, 2), daysAgo: 60,
                            files: (1...6).map { ("Gutenberg Top 100/book-\($0).epub", 50 * mb) }),
                DemoTorrent(name: "Agent 327 — Operation Barbershop (2017)", size: 700 * mb, progress: 0.86, state: "downloading",
                            category: "Movies", tags: "open-movie", down: 9_600_000, up: 300_000, ratio: 0.04, seeds: (15, 90), peers: (3, 11), daysAgo: 0.01,
                            files: [("Agent.327.2017.1080p.mkv", 695 * mb), ("poster.jpg", 3 * mb)]),
            ]
        }
        torrents = Dictionary(uniqueKeysWithValues: list.enumerated().map { i, t in
            (Insecure.SHA1.hash(data: Data(t.name.utf8)).map { String(format: "%02x", $0) }.joined(), t)
        })
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: .milliseconds(60))
        let path = request.url!.path()
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let hash = query.first { $0.name == "hash" }?.value ?? ""
        let body: Any
        var headers = ["Content-Type": "application/json"]
        switch path {
        case "/api/v2/auth/login":
            headers["Set-Cookie"] = "SID=demo; path=/"
            return reply(request, "Ok.", headers)
        case "/api/v2/app/version": return reply(request, "v5.1.0")
        case "/api/v2/app/webapiVersion": return reply(request, "2.11.4")
        case "/api/v2/app/preferences": body = ["save_path": "/downloads", "dht": true, "max_active_downloads": 3]
        case "/api/v2/sync/maindata": body = lock.withLock { mainData() }
        case "/api/v2/torrents/files": body = lock.withLock { files(hash) }
        case "/api/v2/torrents/trackers": body = lock.withLock { trackers(hash) }
        case "/api/v2/torrents/properties": body = lock.withLock { properties(hash) }
        case "/api/v2/torrents/pieceStates": body = lock.withLock { pieces(hash) }
        case "/api/v2/sync/torrentPeers": body = lock.withLock { peers(hash) }
        case "/api/v2/app/getDirectoryContent": body = ["/downloads/Linux", "/downloads/Movies", "/downloads/Books"]
        case "/api/v2/transfer/toggleSpeedLimitsMode":
            lock.withLock { altSpeed.toggle() }
            return reply(request, "")
        default:
            return reply(request, "")   // commands: accepted, nothing changes
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
    }

    private func reply(_ request: URLRequest, _ text: String, _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
        (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
    }

    // MARK: Data

    private func jitter(_ v: Int64) -> Int64 { v == 0 ? 0 : Int64(Double(v) * Double.random(in: 0.75...1.2)) }

    private func mainData() -> [String: Any] {
        rid += 1
        var list: [String: Any] = [:]
        var down: Int64 = 0, up: Int64 = 0
        for (hash, var t) in torrents {
            let d = jitter(t.down), u = jitter(t.up)
            down += d; up += u
            if d > 0, t.progress < 0.995 { t.progress = min(0.995, t.progress + Double(d) * 1.5 / Double(t.size)) }
            torrents[hash] = t
            let left = Int64(Double(t.size) * (1 - t.progress))
            var categories: [String] = []
            if !t.category.isEmpty { categories.append(t.category) }
            list[hash] = [
                "name": t.name, "state": t.state, "size": t.size, "total_size": t.size, "progress": t.progress,
                "dlspeed": d, "upspeed": u, "eta": d > 0 ? Int(Double(left) / Double(d)) : 8_640_000,
                "ratio": t.ratio, "num_seeds": t.seeds.0, "num_complete": t.seeds.1,
                "num_leechs": t.peers.0, "num_incomplete": t.peers.1,
                "category": t.category, "tags": t.tags, "save_path": "/downloads/\(t.category.isEmpty ? "" : t.category)",
                "content_path": "/downloads/\(t.category)/\(t.name)", "tracker": t.tracker,
                "added_on": Int(now - t.daysAgo * 86_400),
                "completion_on": t.progress >= 1 ? Int(now - t.daysAgo * 86_400 + 1800) : -1,
                "downloaded": Int64(Double(t.size) * t.progress), "uploaded": Int64(Double(t.size) * t.ratio),
                "amount_left": left, "availability": t.seeds.0 > 0 ? 3.4 : 0.6, "has_metadata": true,
                "magnet_uri": "magnet:?xt=urn:btih:\(hash)", "priority": t.state.hasPrefix("queued") ? 1 : 0,
                "last_activity": Int(now - 120), "time_active": Int(t.daysAgo * 86_400),
            ]
        }
        let trackers = Dictionary(grouping: torrents, by: { $0.value.tracker }).mapValues { $0.map(\.key) }
        return [
            "rid": rid, "full_update": true, "torrents": list,
            "categories": ["Linux": ["name": "Linux", "savePath": "/downloads/Linux"],
                           "Movies": ["name": "Movies", "savePath": "/downloads/Movies"],
                           "Audio": ["name": "Audio", "savePath": "/downloads/Audio"],
                           "Books": ["name": "Books", "savePath": "/downloads/Books"],
                           "Software": ["name": "Software", "savePath": "/downloads/Software"]],
            "tags": ["iso", "open-movie", "4k", "archive"],
            "trackers": trackers,
            "server_state": [
                "connection_status": "connected", "dl_info_speed": altSpeed ? min(down, 2_000_000) : down,
                "up_info_speed": altSpeed ? min(up, 500_000) : up,
                "dl_rate_limit": altSpeed ? 2_097_152 : 0, "up_rate_limit": altSpeed ? 524_288 : 0,
                "alltime_dl": 1_843_000_000_000, "alltime_ul": 2_611_000_000_000, "global_ratio": "1.42",
                "free_space_on_disk": 3_870_000_000_000, "dht_nodes": 412, "total_peer_connections": 38,
                "use_alt_speed_limits": altSpeed, "queueing": true, "refresh_interval": 1500,
            ],
        ]
    }

    private func fileList(_ t: DemoTorrent) -> [(String, Int64)] {
        t.files.isEmpty ? [(t.name, t.size)] : t.files.map { ("\(t.name)/\($0.0)", $0.1) }
    }

    private func files(_ hash: String) -> [[String: Any]] {
        guard let t = torrents[hash] else { return [] }
        return fileList(t).enumerated().map { i, f in
            ["index": i, "name": f.0, "size": f.1, "progress": t.progress, "priority": f.0.hasSuffix(".txt") ? 0 : 1, "availability": 1.0]
        }
    }

    private func trackers(_ hash: String) -> [[String: Any]] {
        guard let t = torrents[hash] else { return [] }
        return [
            ["url": "** [DHT] **", "status": 2, "tier": -1, "num_peers": 22, "num_seeds": t.seeds.1 / 3, "num_leeches": 4, "msg": ""],
            ["url": "** [PeX] **", "status": 2, "tier": -1, "num_peers": 6, "num_seeds": 3, "num_leeches": 1, "msg": ""],
            ["url": t.tracker, "status": 2, "tier": 0, "num_peers": t.peers.1, "num_seeds": t.seeds.1, "num_leeches": t.peers.1,
             "num_downloaded": t.seeds.1 * 7, "msg": ""],
        ]
    }

    private func properties(_ hash: String) -> [String: Any] {
        guard let t = torrents[hash] else { return [:] }
        let piece: Int64 = 4 << 20
        let total = Int((t.size + piece - 1) / piece)
        return ["piece_size": piece, "pieces_num": total, "pieces_have": Int(Double(total) * t.progress),
                "created_by": "mktorrent 1.1", "creation_date": Int(now - t.daysAgo * 86_400 - 3600),
                "comment": "Freely licensed demo content", "nb_connections": t.seeds.0 + t.peers.0, "nb_connections_limit": 100,
                "dl_speed_avg": t.down, "up_speed_avg": t.up, "share_ratio": t.ratio, "reannounce": 1200, "total_wasted": 0]
    }

    private func pieces(_ hash: String) -> [Int] {
        guard let t = torrents[hash] else { return [] }
        let total = min(2000, Int((t.size + (4 << 20) - 1) / (4 << 20)))
        var rng = SystemRandomNumberGenerator()
        return (0..<total).map { i in
            let x = Double(i) / Double(total)
            if t.progress >= 1 { return 2 }
            if x < t.progress * 0.9 { return 2 }
            return Double.random(in: 0...1, using: &rng) < t.progress * 0.5 ? 2 : (Double.random(in: 0...1, using: &rng) < 0.04 ? 1 : 0)
        }
    }

    private func peers(_ hash: String) -> [String: Any] {
        guard let t = torrents[hash] else { return [:] }
        let clients = ["qBittorrent 5.1.0", "Transmission 4.1.3", "Deluge 2.2.0", "libtorrent 2.0.11", "BiglyBT 3.8"]
        let countries = ["de", "nl", "fr", "se", "us", "ca", "jp", "fi"]
        var out: [String: Any] = [:]
        for i in 0..<max(3, t.seeds.0 + t.peers.0) {
            let ip = "203.0.113.\(10 + i * 7 % 240)"
            out["\(ip):\(51_000 + i)"] = ["ip": ip, "port": 51_000 + i, "client": clients[i % clients.count],
                                          "country_code": countries[i % countries.count], "connection": i % 3 == 0 ? "μTP" : "BT",
                                          "flags": i % 2 == 0 ? "D U E" : "u I", "progress": Double((i * 37) % 100) / 100,
                                          "dl_speed": jitter(t.down / 8), "up_speed": jitter(t.up / 6)]
        }
        return ["rid": 1, "full_update": true, "peers": out]
    }
}
