import Foundation
import Testing
@testable import QueBitCore

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

func decodeMainData(_ name: String) throws -> MainDataResponse {
    try JSONDecoder().decode(MainDataResponse.self, from: fixture(name))
}

@Suite struct MainDataStoreTests {
    @Test func snapshotRoundTrip() throws {
        var store = MainDataStore()
        store.apply(try decodeMainData("maindata_full"))
        let data = try JSONEncoder().encode(store.snapshot)
        let restored = MainDataStore(snapshot: try JSONDecoder().decode(MainDataStore.Snapshot.self, from: data))
        #expect(restored.rid == 0, "first sync after restore must be a full update")
        #expect(restored.torrents.count == store.torrents.count)
        #expect(restored.torrents["aaaa"]?.name == store.torrents["aaaa"]?.name)
        #expect(restored.torrents["aaaa"]?.progress == 0.66)
        #expect(restored.torrents["aaaa"]?.downloadSpeed == 0, "live speeds are not restored")
        #expect(restored.serverState.downloadSpeed == 0)
        #expect(restored.categories.keys.sorted() == store.categories.keys.sorted())
        #expect(restored.tags == store.tags)
        #expect(restored.hashesByTrackerHost == store.hashesByTrackerHost)

        // A full update on top of the restored list doesn't report completions.
        var next = restored
        let change = next.apply(try decodeMainData("maindata_full"))
        #expect(change.isFullUpdate)
    }

    @Test func fullUpdateBuildsModels() throws {
        var store = MainDataStore()
        let change = store.apply(try decodeMainData("maindata_full"))

        #expect(change.isFullUpdate)
        #expect(store.rid == 1)
        #expect(store.torrents.count == 3)

        let u = try #require(store.torrents["aaaa"])
        #expect(u.name == "ubuntu-26.04-desktop-amd64.iso")
        #expect(u.state == .downloading)
        #expect(u.progress == 0.66)
        #expect(u.eta == 120)
        #expect(u.tags == ["iso", "test"])
        #expect(u.queuePosition == 1)
        #expect(u.completedOn == nil)
        #expect(u.trackerHost == "torrent.ubuntu.com")

        let b = try #require(store.torrents["bbbb"])
        #expect(b.eta == nil, "8640000 means infinity")
        #expect(b.queuePosition == nil)
        #expect(b.state == .stalledUP)

        #expect(store.torrents["cccc"]?.state == .stoppedDL, "4.x pausedDL maps to stoppedDL")

        #expect(store.serverState.globalRatio == 0.79)
        #expect(store.serverState.downloadSpeed == 1200)
        #expect(store.serverState.connectionStatus == .connected)
        #expect(store.categories["Linux"]?.savePath == "/downloads/linux")
        #expect(store.tags == ["iso"])
        #expect(store.hashesByTrackerHost["tracker.opentrackr.org"] == ["aaaa", "bbbb"])
    }

    @Test func deltaMergesPartialFields() throws {
        var store = MainDataStore()
        store.apply(try decodeMainData("maindata_full"))
        let change = store.apply(try decodeMainData("maindata_delta"))

        #expect(!change.isFullUpdate)
        #expect(store.rid == 2)

        let u = try #require(store.torrents["aaaa"])
        #expect(u.name == "ubuntu-26.04-desktop-amd64.iso", "unchanged fields are kept")
        #expect(u.category == "Linux")
        #expect(u.progress == 1)
        #expect(u.state == .stalledUP)
        #expect(u.completedOn != nil)

        #expect(change.completed.map(\.hash) == ["aaaa"])
        #expect(change.added == ["dddd"])
        #expect(change.removed == ["cccc"])
        #expect(store.torrents["cccc"] == nil)
        #expect(store.torrents["dddd"]?.state == .metaDL)
        #expect(store.torrents["dddd"]?.hasMetadata == false)

        #expect(store.serverState.downloadSpeed == 0)
        #expect(store.serverState.useAltSpeedLimits)
        #expect(store.serverState.dhtNodes == 297, "server_state is merged too")

        #expect(Set(store.categories.keys) == ["Linux", "Movies"])
        #expect(store.tags == ["4k"])
        #expect(store.trackers["https://torrent.ubuntu.com/announce"] == nil)
    }

    @Test func secondFullUpdateDropsStaleTorrents() throws {
        var store = MainDataStore()
        store.apply(try decodeMainData("maindata_full"))
        let json = #"{"rid":9,"full_update":true,"torrents":{"bbbb":{"name":"B","state":"uploading","progress":1}}}"#
        let change = store.apply(try JSONDecoder().decode(MainDataResponse.self, from: Data(json.utf8)))
        #expect(Set(store.torrents.keys) == ["bbbb"])
        #expect(change.removed == ["aaaa", "cccc"])
        #expect(change.completed.isEmpty)
    }

    @Test func peersMerge() throws {
        var peers = PeersStore(hash: "aaaa")
        let full = #"{"rid":1,"full_update":true,"peers":{"1.2.3.4:5000":{"ip":"1.2.3.4","port":5000,"client":"qBittorrent/5.1","progress":1,"dl_speed":100}}}"#
        peers.apply(try JSONDecoder().decode(TorrentPeersResponse.self, from: Data(full.utf8)))
        let delta = #"{"rid":2,"peers":{"1.2.3.4:5000":{"dl_speed":50}},"peers_removed":[]}"#
        peers.apply(try JSONDecoder().decode(TorrentPeersResponse.self, from: Data(delta.utf8)))
        let p = try #require(peers.peers["1.2.3.4:5000"])
        #expect(p.client == "qBittorrent/5.1")
        #expect(p.downloadSpeed == 50)
        let removal = #"{"rid":3,"peers_removed":["1.2.3.4:5000"]}"#
        peers.apply(try JSONDecoder().decode(TorrentPeersResponse.self, from: Data(removal.utf8)))
        #expect(peers.peers.isEmpty)
    }
}

@Suite struct FilterTests {
    let torrents: [Torrent]
    let index: [String: Set<String>]

    init() throws {
        var store = MainDataStore()
        store.apply(try decodeMainData("maindata_full"))
        torrents = Array(store.torrents.values)
        index = store.hashesByTrackerHost
    }

    func hashes(_ f: SidebarFilter, search: String = "") -> Set<String> {
        Set(torrents.filtered(by: f, search: search, trackerIndex: index).map(\.hash))
    }

    @Test func statusGroups() {
        #expect(hashes(.status(.all)) == ["aaaa", "bbbb", "cccc"])
        #expect(hashes(.status(.downloading)) == ["aaaa", "cccc"], "stopped downloads count as downloading, like qBittorrent")
        #expect(hashes(.status(.seeding)) == ["bbbb"])
        #expect(hashes(.status(.completed)) == ["bbbb"])
        #expect(hashes(.status(.stopped)) == ["cccc"])
        #expect(hashes(.status(.active)) == ["aaaa"])
        #expect(hashes(.status(.inactive)) == ["bbbb", "cccc"])
        #expect(hashes(.status(.stalled)) == ["bbbb"])
        #expect(hashes(.status(.errored)).isEmpty)
    }

    @Test func categoriesTagsTrackers() {
        #expect(hashes(.category("Linux")) == ["aaaa"])
        #expect(hashes(.category("")) == ["bbbb", "cccc"])
        #expect(hashes(.tag("test")) == ["aaaa"])
        #expect(hashes(.tag("")) == ["bbbb", "cccc"])
        #expect(hashes(.tracker("tracker.opentrackr.org")) == ["aaaa", "bbbb"])
    }

    @Test func searchIsCaseAndWordInsensitive() {
        #expect(hashes(.status(.all), search: "UBUNTU iso") == ["aaaa"])
        #expect(hashes(.status(.all), search: "bunny big") == ["bbbb"])
        #expect(hashes(.status(.all), search: "nothing").isEmpty)
    }
}
