import Foundation
import Testing
@testable import QueBitCore

@Suite struct TransmissionTests {
    let base = URL(string: "http://nas:9091/")!

    /// Fake Transmission: demands the session header, then answers by method.
    func server(_ answer: @escaping (String, JSONObject) -> String) -> StubTransport {
        StubTransport { req in
            guard req.value(forHTTPHeaderField: "X-Transmission-Session-Id") == "sid-1" else {
                return .init(status: 409, body: "", headers: ["X-Transmission-Session-Id": "sid-1"])
            }
            let body = (try? JSONDecoder().decode(JSONValue.self, from: req.httpBody ?? Data()))?.object ?? [:]
            let method = body["method"]?.string ?? ""
            let args = body["arguments"]?.object ?? [:]
            return .init(status: 200, body: answer(method, args))
        }
    }

    @Test func rpcURL() {
        #expect(TransmissionClient.rpcURL(for: URL(string: "http://nas:9091/")!).absoluteString == "http://nas:9091/transmission/rpc")
        #expect(TransmissionClient.rpcURL(for: URL(string: "http://nas/custom/rpc")!).absoluteString == "http://nas/custom/rpc")
    }

    @Test func sessionHandshakeAndVersion() async throws {
        let stub = server { method, _ in
            #"{"result":"success","arguments":{"version":"4.1.3 (838877323f)","rpc-version":19,"units":{"speed-bytes":1000}}}"#
        }
        let client = TransmissionClient(baseURL: base, username: "", password: "", transport: stub)
        #expect(try await client.serverVersion() == "4.1.3")
        #expect(stub.requests.count == 2, "first request gets 409, second carries the session id")
        #expect(stub.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
        let caps = await client.capabilities()
        #expect(caps.contains(.tags))
        #expect(caps.contains(.sequentialDownload))
        #expect(!caps.contains(.categories))
        #expect(!caps.contains(.remoteFolderBrowser))
    }

    @Test func basicAuth() async throws {
        let stub = server { _, _ in #"{"result":"success","arguments":{}}"# }
        let client = TransmissionClient(baseURL: base, username: "u", password: "p", transport: stub)
        _ = try await client.call("session-get")
        #expect(stub.requests.last?.value(forHTTPHeaderField: "Authorization") == "Basic dTpw")
    }

    @Test func rpcErrorIsReported() async {
        let stub = server { _, _ in #"{"result":"invalid or corrupt torrent file","arguments":{}}"# }
        let client = TransmissionClient(baseURL: base, username: "", password: "", transport: stub)
        await #expect(throws: QBitError.badRequest("invalid or corrupt torrent file")) {
            try await client.call("torrent-add")
        }
    }

    @Test func torrentMapping() {
        func map(_ json: String) -> Torrent {
            let raw = (try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))).object!
            return Torrent(hash: "h", raw: TransmissionClient.mapTorrent(raw, speedBytes: 1000))
        }
        let seeding = map(#"{"name":"A","status":6,"percentDone":1,"rateUpload":500,"uploadRatio":2.5,"eta":-1,"downloadDir":"/d","labels":["iso","4k"],"queuePosition":0,"trackerStats":[{"announce":"http://t/a","seederCount":40,"leecherCount":3,"lastAnnounceSucceeded":true}],"uploadLimited":true,"uploadLimit":100}"#)
        #expect(seeding.state == .uploading)
        #expect(seeding.eta == nil)
        #expect(seeding.tags == ["iso", "4k"])
        #expect(seeding.contentPath == "/d/A")
        #expect(seeding.totalSeeds == 40)
        #expect(seeding.trackerHost == "t")
        #expect(seeding.uploadLimit == 100_000)
        #expect(seeding.queuePosition == 1)

        #expect(map(#"{"status":6,"percentDone":1,"rateUpload":0}"#).state == .stalledUP)
        #expect(map(#"{"status":4,"percentDone":0.5,"rateDownload":10}"#).state == .downloading)
        #expect(map(#"{"status":4,"percentDone":0,"metadataPercentComplete":0.2}"#).state == .metaDL)
        #expect(map(#"{"status":0,"percentDone":0.3}"#).state == .stoppedDL)
        #expect(map(#"{"status":3}"#).state == .queuedDL)
        #expect(map(#"{"status":2,"percentDone":1}"#).state == .checkingUP)
        #expect(map(#"{"status":4,"error":3,"errorString":"No space"}"#).state == .error)
        #expect(map(#"{"status":6,"percentDone":1,"error":2}"#).state == .stalledUP, "tracker errors are not torrent errors")
    }

    @Test func pieceBitfield() {
        // 0b1010_0000, 0b1000_0000 → pieces 0, 2, 8 downloaded
        let b64 = Data([0b1010_0000, 0b1000_0000]).base64EncodedString()
        let pieces = TransmissionClient.decodePieces(b64, count: 10)
        #expect(pieces.enumerated().filter { $0.element == .downloaded }.map(\.offset) == [0, 2, 8])
    }

    @Test func filePrioritiesAndLabels() async throws {
        let stub = server { method, args in
            if method == "torrent-get" {
                return #"{"result":"success","arguments":{"torrents":[{"hashString":"h","labels":["old"]}]}}"#
            }
            return #"{"result":"success","arguments":{}}"#
        }
        let client = TransmissionClient(baseURL: base, username: "", password: "", transport: stub)

        try await client.setFilePriority(hash: "h", fileIndexes: [1, 2], .doNotDownload)
        var body = try JSONDecoder().decode(JSONValue.self, from: stub.requests.last!.httpBody!).object!
        #expect(body["arguments"]?.object?["files-unwanted"] == .array([.number(1), .number(2)]))

        try await client.setFilePriority(hash: "h", fileIndexes: [0], .maximum)
        body = try JSONDecoder().decode(JSONValue.self, from: stub.requests.last!.httpBody!).object!
        #expect(body["arguments"]?.object?["priority-high"] == .array([.number(0)]))
        #expect(body["arguments"]?.object?["files-wanted"] == .array([.number(0)]))

        try await client.addTags(["h"], ["new"])
        body = try JSONDecoder().decode(JSONValue.self, from: stub.requests.last!.httpBody!).object!
        #expect(body["method"]?.string == "torrent-set")
        #expect(body["arguments"]?.object?["labels"] == .array([.string("new"), .string("old")]))
    }

    @Test func addTorrentAppliesShareLimits() async throws {
        let stub = server { method, _ in
            if method == "torrent-add" {
                return #"{"result":"success","arguments":{"torrent-added":{"id":1,"hashString":"abc123","name":"t"}}}"#
            }
            return #"{"result":"success","arguments":{}}"#
        }
        let client = TransmissionClient(baseURL: base, username: "", password: "", transport: stub)
        var add = AddTorrentRequest(urls: ["magnet:?xt=urn:btih:abc123"])
        add.ratioLimit = .custom(3.0)
        add.inactiveSeedingTimeLimit = .unlimited
        try await client.add(add)

        let body = try JSONDecoder().decode(JSONValue.self, from: stub.requests.last!.httpBody!).object!
        #expect(body["method"]?.string == "torrent-set")
        let args = try #require(body["arguments"]?.object)
        #expect(args["ids"] == .array([.string("abc123")]))
        #expect(args["seedRatioMode"] == .number(1))
        #expect(args["seedRatioLimit"] == .number(3.0))
        #expect(args["seedIdleMode"] == .number(2))
    }

    @Test func preferencesMapping() {
        let session: JSONObject = [
            "download-dir": .string("/downloads/complete"), "start-added-torrents": .bool(true),
            "speed-limit-down": .number(100), "speed-limit-down-enabled": .bool(false),
            "speed-limit-up": .number(250), "speed-limit-up-enabled": .bool(true),
            "alt-speed-down": .number(50), "alt-speed-time-begin": .number(540), "alt-speed-time-end": .number(1020),
            "alt-speed-time-day": .number(62), "download-queue-enabled": .bool(true), "seed-queue-enabled": .bool(false),
            "seedRatioLimit": .number(2), "encryption": .string("required"),
        ]
        let p = TransmissionClient.mapPreferences(session, speedBytes: 1000)
        #expect(p["save_path"] == .string("/downloads/complete"))
        #expect(p["add_stopped_enabled"] == .bool(false))
        #expect(p["dl_limit"]?.int64 == 0, "disabled limit reads as unlimited")
        #expect(p["up_limit"]?.int64 == 250_000)
        #expect(p["alt_dl_limit"]?.int64 == 50_000)
        #expect(p["schedule_from_hour"]?.int == 9)
        #expect(p["schedule_to_hour"]?.int == 17)
        #expect(p["scheduler_days"]?.int == 1, "weekdays")
        #expect(p["queueing_enabled"] == .bool(true))
        #expect(p["encryption"]?.int == 1)
        #expect(p["max_active_torrents"] == nil, "keys Transmission lacks are absent, so the UI hides them")

        let back = TransmissionClient.unmapPreferences(["dl_limit": .number(2_000_000), "up_limit": .number(0),
                                                       "scheduler_days": .number(9), "schedule_from_min": .number(30),
                                                       "schedule_from_hour": .number(8), "add_stopped_enabled": .bool(true)],
                                                      speedBytes: 1000)
        #expect(back["speed-limit-down"]?.int == 2000)
        #expect(back["speed-limit-down-enabled"] == .bool(true))
        #expect(back["speed-limit-up-enabled"] == .bool(false))
        #expect(back["speed-limit-up"] == nil, "keep the stored value when switching the limit off")
        #expect(back["alt-speed-time-day"]?.int == 1, "Sunday")
        #expect(back["alt-speed-time-begin"]?.int == 510)
        #expect(back["start-added-torrents"] == .bool(false))
        #expect(back["download-queue-enabled"] == nil, "queue flags are untouched unless the queue switch changed")
        for days in 0...9 {
            #expect(TransmissionClient.schedulerDays(fromMask: TransmissionClient.mask(fromSchedulerDays: days)) == days)
        }
    }

    @Test func replaceReportsChanges() {
        var store = MainDataStore()
        let a = Torrent(hash: "a", raw: ["name": .string("A"), "progress": .number(0.5), "state": .string("downloading")])
        store.replace(torrents: [a], serverState: .empty, tags: [], trackers: [:])
        let doneA = Torrent(hash: "a", raw: ["name": .string("A"), "progress": .number(1), "state": .string("uploading")])
        let b = Torrent(hash: "b", raw: ["name": .string("B")])
        let change = store.replace(torrents: [doneA, b], serverState: .empty, tags: [], trackers: [:])
        #expect(change.completed.map(\.hash) == ["a"])
        #expect(change.added == ["b"])
        let gone = store.replace(torrents: [b], serverState: .empty, tags: [], trackers: [:])
        #expect(gone.removed == ["a"])
    }
}

/// Read-only checks against a real Transmission (`TR_URL`, optional `TR_USER` / `TR_PASS`).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TR_URL"] != nil))
struct LiveTransmissionTests {
    @Test func syncAndDetails() async throws {
        let env = ProcessInfo.processInfo.environment
        let url = try #require(ServerConfig.normalizedURL(from: env["TR_URL"] ?? ""))
        #expect(await BackendFactory.detect(url: url) == .transmission)
        let client = TransmissionClient(baseURL: url, username: env["TR_USER"] ?? "", password: env["TR_PASS"] ?? "")
        let (store, change) = try await client.sync(MainDataStore())
        #expect(change.isFullUpdate)
        let t = try #require(store.torrents.values.first)
        let files = try await client.files(hash: t.hash)
        #expect(!files.isEmpty)
        let trackers = try await client.trackers(hash: t.hash)
        let pieces = try await client.pieceStates(hash: t.hash)
        let props = try await client.properties(hash: t.hash)
        #expect(pieces.count == props.piecesTotal)
        _ = try await client.torrentPeers(hash: t.hash, rid: 0)
        print("Transmission:", try await client.serverVersion(), store.torrents.count, "torrents,",
              trackers.count, "trackers on first, states:",
              Dictionary(grouping: store.torrents.values, by: { "\($0.state)" }).mapValues(\.count),
              "free", store.serverState.freeSpaceOnDisk)
    }

    @Test func detectsQBittorrentToo() async throws {
        guard let q = ProcessInfo.processInfo.environment["QBIT_URL"], let url = ServerConfig.normalizedURL(from: q) else { return }
        #expect(await BackendFactory.detect(url: url) == .qBittorrent)
    }
}
