import Foundation

/// Client-side mirror of the server state, kept up to date by applying `sync/maindata`
/// deltas. Value type: the app owns one per server and swaps it on the main actor.
public struct MainDataStore: Sendable {
    public private(set) var rid = 0
    public private(set) var torrents: [String: Torrent] = [:]
    public private(set) var serverState = ServerState.empty
    public private(set) var categories: [String: TorrentCategory] = [:]
    public private(set) var tags: Set<String> = []
    /// tracker URL → hashes
    public private(set) var trackers: [String: Set<String>] = [:]
    /// Host (e.g. "tracker.opentrackr.org") → hashes; cached and rebuilt only when `trackers` changes.
    public private(set) var hashesByTrackerHost: [String: Set<String>] = [:]

    private var rawTorrents: [String: JSONObject] = [:]
    private var rawServerState: JSONObject = [:]
    private var rawCategories: [String: JSONObject] = [:]

    public init() {}

    public struct Change: Sendable {
        public var isFullUpdate = false
        public var updated: Set<String> = []
        public var added: Set<String> = []
        public var removed: Set<String> = []
        /// Torrents that crossed from incomplete to complete in this update.
        public var completed: [Torrent] = []
        /// Torrents that entered an error state in this update.
        public var failed: [Torrent] = []
    }

    @discardableResult
    public mutating func apply(_ r: MainDataResponse) -> Change {
        var change = Change()
        change.isFullUpdate = r.fullUpdate
        let previous = torrents

        if r.fullUpdate {
            rawTorrents = [:]
            torrents = [:]
            rawServerState = [:]
            rawCategories = [:]
            categories = [:]
            tags = []
            trackers = [:]
        }

        for (hash, patch) in r.torrents {
            var raw = rawTorrents[hash] ?? [:]
            raw.merge(patch: patch)
            rawTorrents[hash] = raw
            let t = Torrent(hash: hash, raw: raw)
            torrents[hash] = t
            change.updated.insert(hash)
            if let old = previous[hash] {
                if old.progress < 1, t.progress >= 1, t.hasMetadata { change.completed.append(t) }
                if !old.state.isErrored, t.state.isErrored { change.failed.append(t) }
            } else if !r.fullUpdate {
                change.added.insert(hash)
            }
        }
        for hash in r.torrentsRemoved {
            rawTorrents[hash] = nil
            torrents[hash] = nil
            change.removed.insert(hash)
        }
        if r.fullUpdate {
            change.removed.formUnion(Set(previous.keys).subtracting(torrents.keys))
        }

        if let s = r.serverState {
            rawServerState.merge(patch: s)
            serverState = ServerState(raw: rawServerState)
        }

        for (name, patch) in r.categories {
            var raw = rawCategories[name] ?? [:]
            raw.merge(patch: patch)
            rawCategories[name] = raw
            categories[name] = TorrentCategory(name: name, raw: raw)
        }
        for name in r.categoriesRemoved {
            rawCategories[name] = nil
            categories[name] = nil
        }

        tags.formUnion(r.tags)
        tags.subtract(r.tagsRemoved)

        for (url, hashes) in r.trackers { trackers[url] = Set(hashes) }
        for url in r.trackersRemoved { trackers[url] = nil }
        if !r.torrentsRemoved.isEmpty {
            let removed = Set(r.torrentsRemoved)
            for (url, hashes) in trackers { trackers[url] = hashes.subtracting(removed) }
        }
        if r.fullUpdate || !r.trackers.isEmpty || !r.trackersRemoved.isEmpty || !r.torrentsRemoved.isEmpty {
            rebuildTrackerHosts()
        }

        rid = r.rid
        return change
    }

    /// For backends that fetch the full list every time (Transmission): replaces everything and
    /// reports the same kind of `Change` as a delta would.
    @discardableResult
    public mutating func replace(torrents newTorrents: [Torrent], serverState: ServerState,
                                 categories: [String: TorrentCategory] = [:], tags: Set<String>,
                                 trackers: [String: Set<String>]) -> Change {
        var change = Change()
        let previous = torrents
        let firstLoad = rid == 0
        change.isFullUpdate = firstLoad
        var next: [String: Torrent] = [:]
        for t in newTorrents {
            next[t.hash] = t
            if let old = previous[t.hash] {
                if old != t { change.updated.insert(t.hash) }
                if old.progress < 1, t.progress >= 1, t.hasMetadata { change.completed.append(t) }
                if !old.state.isErrored, t.state.isErrored { change.failed.append(t) }
            } else {
                change.updated.insert(t.hash)
                if !firstLoad { change.added.insert(t.hash) }
            }
        }
        change.removed = Set(previous.keys).subtracting(next.keys)
        torrents = next
        self.serverState = serverState
        self.categories = categories
        self.tags = tags
        self.trackers = trackers
        rebuildTrackerHosts()
        rid += 1
        return change
    }

    /// Same as `replace(torrents:…)` but keeps the raw dictionaries, so the store can be cached.
    @discardableResult
    public mutating func replace(raw: [String: JSONObject], rawServerState: JSONObject, tags: Set<String>,
                                 trackers: [String: Set<String>]) -> Change {
        rawTorrents = raw
        self.rawServerState = rawServerState
        rawCategories = [:]
        return replace(torrents: raw.map { Torrent(hash: $0.key, raw: $0.value) }, serverState: ServerState(raw: rawServerState),
                       tags: tags, trackers: trackers)
    }

    // MARK: Cache

    /// What is saved on disk so the list appears instantly on the next launch.
    public struct Snapshot: Codable, Sendable {
        public var torrents: [String: JSONObject]
        public var serverState: JSONObject
        public var categories: [String: JSONObject]
        public var tags: [String]
        public var trackers: [String: [String]]
    }

    public var snapshot: Snapshot {
        Snapshot(torrents: rawTorrents, serverState: rawServerState, categories: rawCategories,
                 tags: tags.sorted(), trackers: trackers.mapValues { $0.sorted() })
    }

    /// Restores a cached list. Live values (speeds, ETA) are zeroed; `rid` stays 0, so the first
    /// sync is a full update that replaces everything without firing "completed" notifications.
    public init(snapshot s: Snapshot) {
        let stale: JSONObject = ["dlspeed": .number(0), "upspeed": .number(0), "eta": .number(8_640_000)]
        for (hash, var raw) in s.torrents {
            raw.merge(patch: stale)
            rawTorrents[hash] = raw
            torrents[hash] = Torrent(hash: hash, raw: raw)
        }
        rawServerState = s.serverState
        rawServerState.merge(patch: ["dl_info_speed": .number(0), "up_info_speed": .number(0)])
        serverState = ServerState(raw: rawServerState)
        rawCategories = s.categories
        categories = Dictionary(uniqueKeysWithValues: s.categories.map { ($0.key, TorrentCategory(name: $0.key, raw: $0.value)) })
        tags = Set(s.tags)
        trackers = s.trackers.mapValues(Set.init)
        rebuildTrackerHosts()
    }

    private mutating func rebuildTrackerHosts() {
        var result: [String: Set<String>] = [:]
        for (url, hashes) in trackers where !hashes.isEmpty {
            let host = URL(string: url)?.host() ?? url
            result[host, default: []].formUnion(hashes)
        }
        hashesByTrackerHost = result
    }
}

/// Mirror of `sync/torrentPeers` for one torrent.
public struct PeersStore: Sendable {
    public let hash: String
    public private(set) var rid = 0
    public private(set) var peers: [String: TorrentPeer] = [:]
    private var raw: [String: JSONObject] = [:]

    public init(hash: String) { self.hash = hash }

    public mutating func apply(_ r: TorrentPeersResponse) {
        if r.fullUpdate { raw = [:]; peers = [:] }
        for (id, patch) in r.peers {
            var p = raw[id] ?? [:]
            p.merge(patch: patch)
            raw[id] = p
            peers[id] = TorrentPeer(id: id, raw: p)
        }
        for id in r.peersRemoved {
            raw[id] = nil
            peers[id] = nil
        }
        rid = r.rid
    }
}
