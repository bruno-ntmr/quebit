import Foundation
import Testing
@testable import QueBitCore

/// Read-only checks against a real qBittorrent. Enabled only when the environment provides
/// `QBIT_URL`, `QBIT_USER` and `QBIT_PASS`; nothing is modified on the server.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["QBIT_URL"] != nil))
struct LiveServerTests {
    let client: QBitClient

    init() throws {
        let env = ProcessInfo.processInfo.environment
        let url = try #require(ServerConfig.normalizedURL(from: env["QBIT_URL"] ?? ""))
        client = QBitClient(baseURL: url, username: env["QBIT_USER"] ?? "admin", password: env["QBIT_PASS"] ?? "")
    }

    @Test func versionsAndSync() async throws {
        let version = try await client.appVersion()
        let api = try await client.apiVersion()
        #expect(version.hasPrefix("v"))
        #expect(api >= APIVersion(2, 0))

        var store = MainDataStore()
        store.apply(try await client.mainData(rid: 0))
        #expect(store.rid > 0)
        #expect(store.serverState.refreshInterval > 0)

        let delta = try await client.mainData(rid: store.rid)
        let change = store.apply(delta)
        #expect(!change.isFullUpdate)

        if let t = store.torrents.values.first {
            let files = try await client.files(hash: t.hash)
            #expect(!files.isEmpty)
            _ = try await client.trackers(hash: t.hash)
            let props = try await client.properties(hash: t.hash)
            #expect(props.piecesTotal > 0)
            let pieces = try await client.pieceStates(hash: t.hash)
            #expect(pieces.count == props.piecesTotal)
            var peers = PeersStore(hash: t.hash)
            peers.apply(try await client.torrentPeers(hash: t.hash, rid: 0))
            #expect(peers.rid > 0)
        }
        print("Live: \(version), API \(api), \(store.torrents.count) torrents, states:",
              Dictionary(grouping: store.torrents.values, by: { "\($0.state)" }).mapValues(\.count))
    }

    @Test func directoryListing() async throws {
        guard try await client.apiVersion() >= APIVersion(2, 11) else { return }
        let prefs = try await client.preferences()
        let savePath = prefs["save_path"]?.string ?? "/"
        let dirs = try await client.directoryContent(savePath)
        #expect(dirs.allSatisfy { $0.hasPrefix(savePath) })
    }
}
