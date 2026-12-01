namespace QueBit.Core;

/// <summary>Raw <c>sync/maindata</c> payload. Every field except <c>rid</c> may be missing in a delta.</summary>
public sealed class MainDataResponse
{
    public int Rid { get; init; }
    public bool FullUpdate { get; init; }
    public Dictionary<string, JObject> Torrents { get; init; } = [];
    public List<string> TorrentsRemoved { get; init; } = [];
    public Dictionary<string, JObject> Categories { get; init; } = [];
    public List<string> CategoriesRemoved { get; init; } = [];
    public List<string> Tags { get; init; } = [];
    public List<string> TagsRemoved { get; init; } = [];
    /// <summary>tracker URL → torrent hashes</summary>
    public Dictionary<string, List<string>> Trackers { get; init; } = [];
    public List<string> TrackersRemoved { get; init; } = [];
    public JObject? ServerState { get; init; }

    public static MainDataResponse Parse(ReadOnlySpan<byte> utf8) => From(JsonValue.Parse(utf8));

    public static MainDataResponse From(JsonValue v)
    {
        var o = v.AsObject ?? throw QBitException.Decoding("maindata is not an object");
        return new MainDataResponse
        {
            Rid = o.Get("rid")?.AsInt ?? throw QBitException.Decoding("maindata without rid"),
            FullUpdate = o.Get("full_update")?.AsBool ?? false,
            Torrents = Objects(o.Get("torrents")),
            TorrentsRemoved = Strings(o.Get("torrents_removed")),
            Categories = Objects(o.Get("categories")),
            CategoriesRemoved = Strings(o.Get("categories_removed")),
            Tags = Strings(o.Get("tags")),
            TagsRemoved = Strings(o.Get("tags_removed")),
            Trackers = (o.Get("trackers")?.AsObject ?? []).ToDictionary(kv => kv.Key, kv => Strings(kv.Value)),
            TrackersRemoved = Strings(o.Get("trackers_removed")),
            ServerState = o.Get("server_state")?.AsObject,
        };
    }

    internal static Dictionary<string, JObject> Objects(JsonValue? v) =>
        (v?.AsObject ?? []).Where(kv => kv.Value.AsObject is not null).ToDictionary(kv => kv.Key, kv => kv.Value.AsObject!);

    internal static List<string> Strings(JsonValue? v) =>
        (v?.AsArray ?? []).Select(x => x.AsString).OfType<string>().ToList();
}

/// <summary>Raw <c>sync/torrentPeers</c> payload.</summary>
public sealed class TorrentPeersResponse
{
    public int Rid { get; init; }
    public bool FullUpdate { get; init; }
    public Dictionary<string, JObject> Peers { get; init; } = [];
    public List<string> PeersRemoved { get; init; } = [];

    public static TorrentPeersResponse From(JsonValue v)
    {
        var o = v.AsObject ?? throw QBitException.Decoding("torrentPeers is not an object");
        return new TorrentPeersResponse
        {
            Rid = o.Get("rid")?.AsInt ?? throw QBitException.Decoding("torrentPeers without rid"),
            FullUpdate = o.Get("full_update")?.AsBool ?? false,
            Peers = MainDataResponse.Objects(o.Get("peers")),
            PeersRemoved = MainDataResponse.Strings(o.Get("peers_removed")),
        };
    }
}

/// <summary>What one sync step changed.</summary>
public sealed class MainDataChange
{
    public bool IsFullUpdate { get; set; }
    public HashSet<string> Updated { get; } = [];
    public HashSet<string> Added { get; } = [];
    public HashSet<string> Removed { get; } = [];
    /// <summary>Torrents that crossed from incomplete to complete in this update.</summary>
    public List<Torrent> Completed { get; } = [];
    /// <summary>Torrents that entered an error state in this update.</summary>
    public List<Torrent> Failed { get; } = [];
}

/// <summary>
/// Client-side mirror of the server state, kept up to date by applying <c>sync/maindata</c> deltas.
/// Not thread-safe: the app owns one per server and touches it from one thread.
/// </summary>
public sealed class MainDataStore
{
    private Dictionary<string, Torrent> _torrents = [];
    private Dictionary<string, JObject> _rawTorrents = [];
    private JObject _rawServerState = [];
    private Dictionary<string, JObject> _rawCategories = [];
    private Dictionary<string, TorrentCategory> _categories = [];
    private HashSet<string> _tags = [];
    private Dictionary<string, HashSet<string>> _trackers = [];

    /// <summary>Apply and Replace run under this lock; take it to read a consistent state from another thread.</summary>
    public object Gate { get; } = new();

    public int Rid { get; private set; }
    public IReadOnlyDictionary<string, Torrent> Torrents => _torrents;
    public ServerState ServerState { get; private set; } = ServerState.Empty;
    public IReadOnlyDictionary<string, TorrentCategory> Categories => _categories;
    public IReadOnlySet<string> Tags => _tags;
    /// <summary>tracker URL → hashes</summary>
    public IReadOnlyDictionary<string, HashSet<string>> Trackers => _trackers;

    public MainDataStore() { }

    public MainDataChange Apply(MainDataResponse r)
    {
        lock (Gate) return ApplyLocked(r);
    }

    private MainDataChange ApplyLocked(MainDataResponse r)
    {
        var change = new MainDataChange { IsFullUpdate = r.FullUpdate };
        var previous = _torrents;

        if (r.FullUpdate)
        {
            _rawTorrents = [];
            _torrents = [];
            _rawServerState = [];
            _rawCategories = [];
            _categories = [];
            _tags = [];
            _trackers = [];
        }
        else
        {
            _torrents = new Dictionary<string, Torrent>(_torrents);
        }

        foreach (var (hash, patch) in r.Torrents)
        {
            var raw = (_rawTorrents.TryGetValue(hash, out var old) ? old : null).Merged(patch);
            _rawTorrents[hash] = raw;
            var t = new Torrent(hash, raw);
            _torrents[hash] = t;
            change.Updated.Add(hash);
            if (previous.TryGetValue(hash, out var before))
            {
                if (before.Progress < 1 && t.Progress >= 1 && t.HasMetadata) change.Completed.Add(t);
                if (!before.State.IsErrored && t.State.IsErrored) change.Failed.Add(t);
            }
            else if (!r.FullUpdate)
            {
                change.Added.Add(hash);
            }
        }
        foreach (var hash in r.TorrentsRemoved)
        {
            _rawTorrents.Remove(hash);
            _torrents.Remove(hash);
            change.Removed.Add(hash);
        }
        if (r.FullUpdate)
            foreach (var hash in previous.Keys)
                if (!_torrents.ContainsKey(hash)) change.Removed.Add(hash);

        if (r.ServerState is { } s)
        {
            _rawServerState = _rawServerState.Merged(s);
            ServerState = new ServerState(_rawServerState);
        }

        foreach (var (name, patch) in r.Categories)
        {
            var raw = (_rawCategories.TryGetValue(name, out var old) ? old : null).Merged(patch);
            _rawCategories[name] = raw;
            _categories[name] = new TorrentCategory(name, raw);
        }
        foreach (var name in r.CategoriesRemoved)
        {
            _rawCategories.Remove(name);
            _categories.Remove(name);
        }

        _tags.UnionWith(r.Tags);
        _tags.ExceptWith(r.TagsRemoved);

        foreach (var (url, hashes) in r.Trackers) _trackers[url] = [.. hashes];
        foreach (var url in r.TrackersRemoved) _trackers.Remove(url);
        if (r.TorrentsRemoved.Count > 0)
            foreach (var hashes in _trackers.Values) hashes.ExceptWith(r.TorrentsRemoved);

        Rid = r.Rid;
        return change;
    }

    /// <summary>
    /// For backends that fetch the full list every time (Transmission): replaces everything and
    /// reports the same kind of change as a delta would.
    /// </summary>
    public MainDataChange Replace(IEnumerable<Torrent> torrents, ServerState serverState,
                                  IReadOnlyDictionary<string, TorrentCategory>? categories, IEnumerable<string> tags,
                                  IReadOnlyDictionary<string, HashSet<string>> trackers)
    {
        lock (Gate) return ReplaceLocked(torrents, serverState, categories, tags, trackers);
    }

    private MainDataChange ReplaceLocked(IEnumerable<Torrent> torrents, ServerState serverState,
                                         IReadOnlyDictionary<string, TorrentCategory>? categories, IEnumerable<string> tags,
                                         IReadOnlyDictionary<string, HashSet<string>> trackers)
    {
        var firstLoad = Rid == 0;
        var change = new MainDataChange { IsFullUpdate = firstLoad };
        var previous = _torrents;
        var next = new Dictionary<string, Torrent>();
        foreach (var t in torrents)
        {
            next[t.Hash] = t;
            if (previous.TryGetValue(t.Hash, out var old))
            {
                if (!old.Equals(t)) change.Updated.Add(t.Hash);
                if (old.Progress < 1 && t.Progress >= 1 && t.HasMetadata) change.Completed.Add(t);
                if (!old.State.IsErrored && t.State.IsErrored) change.Failed.Add(t);
            }
            else
            {
                change.Updated.Add(t.Hash);
                if (!firstLoad) change.Added.Add(t.Hash);
            }
        }
        foreach (var hash in previous.Keys)
            if (!next.ContainsKey(hash)) change.Removed.Add(hash);
        _torrents = next;
        ServerState = serverState;
        _categories = categories?.ToDictionary() ?? [];
        _tags = [.. tags];
        _trackers = trackers.ToDictionary(kv => kv.Key, kv => new HashSet<string>(kv.Value));
        Rid += 1;
        return change;
    }

    /// <summary>Same as <see cref="Replace(IEnumerable{Torrent},ServerState,IReadOnlyDictionary{string,TorrentCategory}?,IEnumerable{string},IReadOnlyDictionary{string,HashSet{string}})"/>
    /// but keeps the raw dictionaries, so the store can be cached.</summary>
    public MainDataChange Replace(Dictionary<string, JObject> raw, JObject rawServerState, IEnumerable<string> tags,
                                  IReadOnlyDictionary<string, HashSet<string>> trackers)
    {
        lock (Gate)
        {
            _rawTorrents = raw;
            _rawServerState = rawServerState;
            _rawCategories = [];
            return ReplaceLocked(raw.Select(kv => new Torrent(kv.Key, kv.Value)), new ServerState(rawServerState), null, tags, trackers);
        }
    }

    // MARK: Cache

    /// <summary>What is saved on disk so the list appears instantly on the next launch.</summary>
    public sealed class Snapshot
    {
        public Dictionary<string, JObject> Torrents { get; set; } = [];
        public JObject ServerState { get; set; } = [];
        public Dictionary<string, JObject> Categories { get; set; } = [];
        public List<string> Tags { get; set; } = [];
        public Dictionary<string, List<string>> Trackers { get; set; } = [];
    }

    public Snapshot ToSnapshot() => new()
    {
        Torrents = new(_rawTorrents),
        ServerState = new(_rawServerState),
        Categories = new(_rawCategories),
        Tags = _tags.Order(StringComparer.Ordinal).ToList(),
        Trackers = _trackers.ToDictionary(kv => kv.Key, kv => kv.Value.Order(StringComparer.Ordinal).ToList()),
    };

    /// <summary>
    /// Restores a cached list. Live values (speeds, ETA) are zeroed; Rid stays 0, so the first sync is
    /// a full update that replaces everything without firing "completed" notifications.
    /// </summary>
    public MainDataStore(Snapshot s)
    {
        JObject stale = new() { ["dlspeed"] = 0, ["upspeed"] = 0, ["eta"] = Torrent.InfiniteEta };
        foreach (var (hash, raw) in s.Torrents)
        {
            var merged = raw.Merged(stale);
            _rawTorrents[hash] = merged;
            _torrents[hash] = new Torrent(hash, merged);
        }
        _rawServerState = s.ServerState.Merged(new JObject { ["dl_info_speed"] = 0, ["up_info_speed"] = 0 });
        ServerState = new ServerState(_rawServerState);
        _rawCategories = new(s.Categories);
        _categories = s.Categories.ToDictionary(kv => kv.Key, kv => new TorrentCategory(kv.Key, kv.Value));
        _tags = [.. s.Tags];
        _trackers = s.Trackers.ToDictionary(kv => kv.Key, kv => new HashSet<string>(kv.Value));
    }

    /// <summary>Host (e.g. "tracker.opentrackr.org") → hashes; built from all trackers of every torrent.</summary>
    public Dictionary<string, HashSet<string>> HashesByTrackerHost
    {
        get
        {
            var result = new Dictionary<string, HashSet<string>>();
            foreach (var (url, hashes) in _trackers)
            {
                var host = Torrent.UrlHost(url) ?? url;
                if (!result.TryGetValue(host, out var set)) result[host] = set = [];
                set.UnionWith(hashes);
            }
            return result;
        }
    }
}

/// <summary>Mirror of <c>sync/torrentPeers</c> for one torrent.</summary>
public sealed class PeersStore(string hash)
{
    private Dictionary<string, JObject> _raw = [];
    private readonly Dictionary<string, TorrentPeer> _peers = [];

    public string Hash { get; } = hash;
    public int Rid { get; private set; }
    public IReadOnlyDictionary<string, TorrentPeer> Peers => _peers;

    public void Apply(TorrentPeersResponse r)
    {
        if (r.FullUpdate) { _raw = []; _peers.Clear(); }
        foreach (var (id, patch) in r.Peers)
        {
            var p = (_raw.TryGetValue(id, out var old) ? old : null).Merged(patch);
            _raw[id] = p;
            _peers[id] = new TorrentPeer(id, p);
        }
        foreach (var id in r.PeersRemoved)
        {
            _raw.Remove(id);
            _peers.Remove(id);
        }
        Rid = r.Rid;
    }
}
