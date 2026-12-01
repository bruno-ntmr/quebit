using System.Text;
using System.Web;
using QueBit.Core;

namespace QueBit.App.Demo;

/// <summary>
/// A made-up qBittorrent that answers the WebAPI from memory, so the whole client stack (QBitClient, MainDataStore,
/// deltas) runs as against a real server. <c>--demo N</c> generates N torrents with freely licensed names; every
/// tick a share of them changes speed and progress, finishes, stalls or starts seeding. Nothing is saved.
/// </summary>
public sealed class DemoTransport : IHttpTransport
{
    private sealed class Item
    {
        public required string Hash;
        public required string Name;
        public long Size;
        public double Progress;
        public required string State;
        public string Category = "";
        public string Tags = "";
        public long Down, Up;
        public double Ratio;
        public int Seeds, SeedsTotal, Peers, PeersTotal;
        public double AddedOn, CompletedOn;
        public required string Tracker;
        public int Priority;
        public JObject Last = [];
    }

    private readonly object _lock = new();
    private readonly Dictionary<string, Item> _items = [];
    private readonly Random _random;
    private readonly double _churn;
    private int _rid;
    private int _tick;
    private bool _alt;
    private readonly double _now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();

    private static readonly string[] Trackers =
    [
        "udp://tracker.opentrackr.org:1337/announce", "https://torrent.ubuntu.com/announce", "udp://tracker.torrent.eu.org:451/announce",
        "http://bt.archive.org:6969/announce", "udp://open.demonii.com:1337/announce", "https://tracker.debian.org/announce",
    ];

    private static readonly (string Name, string Category, string Tags, double Gb)[] Seeds =
    [
        ("ubuntu-{v}-desktop-amd64.iso", "Linux", "iso", 6.1), ("ubuntu-{v}-live-server-arm64.iso", "Linux", "iso,server", 2.6),
        ("debian-{v}-amd64-netinst.iso", "Linux", "iso", 0.7), ("Fedora-Workstation-Live-{v}.x86_64.iso", "Linux", "iso", 2.3),
        ("archlinux-{v}-x86_64.iso", "Linux", "iso", 1.2), ("linuxmint-{v}-cinnamon-64bit.iso", "Linux", "iso", 2.9),
        ("openSUSE-Tumbleweed-DVD-x86_64-{v}.iso", "Linux", "iso", 4.4), ("kali-linux-{v}-installer-amd64.iso", "Linux", "iso,security", 4.1),
        ("Big Buck Bunny ({v}) 4K", "Movies", "open-movie,4k", 3.6), ("Sintel ({v}) 1080p", "Movies", "open-movie", 1.2),
        ("Tears of Steel ({v}) 4K HDR", "Movies", "open-movie,4k", 6.3), ("Elephants Dream ({v})", "Movies", "open-movie", 0.8),
        ("Cosmos Laundromat ({v}) 2160p", "Movies", "open-movie,4k", 4.9), ("Spring ({v}) Blender Studio", "Movies", "open-movie", 1.6),
        ("Sprite Fright ({v}) 1080p", "Movies", "open-movie", 1.1), ("Charge ({v}) Blender Open Movie", "Movies", "open-movie", 2.2),
        ("enwiki-{v}-pages-articles-multistream.xml.bz2", "Datasets", "archive", 22.4), ("planet-{v}.osm.pbf", "Datasets", "maps", 78.1),
        ("Project Gutenberg Collection {v}", "Books", "archive,cc0", 9.5), ("Free Music Archive — Jazz Vol. {v}", "Music", "cc-by,flac", 0.9),
        ("Musopen Chopin Complete {v} FLAC", "Music", "cc0,flac", 3.2), ("NASA Apollo Archive Part {v}", "Datasets", "archive,nasa", 15.7),
        ("Blender Studio Assets Pack {v}", "", "", 7.4), ("LibreOffice_{v}_Win_x86-64.msi", "Software", "", 0.35),
        ("Godot_v{v}-stable_win64.zip", "Software", "gamedev", 0.08), ("Krita-{v}-x64-setup.exe", "Software", "", 0.15),
    ];

    private static readonly (string State, double Weight)[] StateMix =
    [
        ("downloading", 10), ("stalledDL", 4), ("metaDL", 1), ("stoppedDL", 5), ("queuedDL", 3),
        ("stalledUP", 52), ("uploading", 14), ("stoppedUP", 8), ("checkingUP", 1), ("queuedUP", 1), ("error", 0.5), ("missingFiles", 0.5),
    ];

    /// <param name="count">How many torrents.</param>
    /// <param name="churn">Share of torrents that change each tick (0…1).</param>
    public DemoTransport(int count, double churn = 0.3, int seed = 42)
    {
        _random = new Random(seed);
        _churn = churn;
        for (var i = 0; i < count; i++) AddItem(i);
    }

    private void AddItem(int i, string? forcedState = null, string? name = null)
    {
        var (template, category, tags, gb) = Seeds[i % Seeds.Length];
        var version = $"{24 + i / Seeds.Length % 3}.{(i / (Seeds.Length * 3)) % 12 + 1:00}.{i % 7}";
        var state = forcedState ?? Pick();
        var size = (long)(gb * (0.6 + _random.NextDouble() * 0.8) * (1L << 30));
        var complete = state.EndsWith("UP", StringComparison.Ordinal) || state is "error" or "missingFiles" && _random.NextDouble() < 0.5;
        var hashBytes = new byte[20];
        _random.NextBytes(hashBytes);
        var item = new Item
        {
            Hash = Convert.ToHexStringLower(hashBytes),
            Name = name ?? template.Replace("{v}", version),
            Size = size,
            Progress = complete ? 1 : state == "metaDL" ? 0 : Math.Round(_random.NextDouble() * 0.97, 4),
            State = state,
            Category = category,
            Tags = tags,
            Tracker = Trackers[(i * 7 + (int)(gb * 10)) % Trackers.Length],
            SeedsTotal = _random.Next(0, 900),
            PeersTotal = _random.Next(0, 200),
            Ratio = complete ? Math.Round(_random.NextDouble() * 4, 3) : Math.Round(_random.NextDouble() * 0.2, 3),
            AddedOn = _now - _random.NextDouble() * 400 * 86400,
        };
        if (complete) item.CompletedOn = item.AddedOn + _random.NextDouble() * 3 * 86400;
        if (state is "queuedDL" or "queuedUP") item.Priority = _items.Count(x => x.Value.Priority > 0) + 1;
        Animate(item);
        _items[item.Hash] = item;
    }

    private string Pick()
    {
        var total = StateMix.Sum(s => s.Weight);
        var x = _random.NextDouble() * total;
        foreach (var (state, w) in StateMix)
        {
            if ((x -= w) <= 0) return state;
        }
        return "stalledUP";
    }

    /// <summary>One step of life for a torrent: speeds wobble, progress grows, finished ones start seeding.</summary>
    private void Animate(Item t)
    {
        switch (t.State)
        {
            case "downloading":
                t.Down = (long)Math.Max(10_000, (t.Down == 0 ? _random.Next(200_000, 25_000_000) : t.Down) * (0.7 + _random.NextDouble() * 0.6));
                t.Up = _random.Next(0, 800_000);
                t.Seeds = Math.Min(t.SeedsTotal, _random.Next(1, 60));
                t.Peers = Math.Min(t.PeersTotal, _random.Next(0, 20));
                t.Progress = Math.Min(1, t.Progress + t.Down / (double)Math.Max(t.Size, 1));
                if (t.Progress >= 1)
                {
                    t.State = "stalledUP";
                    t.CompletedOn = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                    t.Down = 0;
                }
                break;
            case "uploading":
                t.Down = 0;
                t.Up = (long)Math.Max(1_000, (t.Up == 0 ? _random.Next(50_000, 6_000_000) : t.Up) * (0.6 + _random.NextDouble() * 0.8));
                t.Peers = Math.Min(t.PeersTotal, _random.Next(1, 15));
                t.Ratio += t.Up / (double)Math.Max(t.Size, 1);
                if (_random.NextDouble() < 0.03) { t.State = "stalledUP"; t.Up = 0; t.Peers = 0; }
                break;
            case "stalledUP":
                if (_random.NextDouble() < 0.02) t.State = "uploading";
                break;
            case "stalledDL":
                if (_random.NextDouble() < 0.05) t.State = "downloading";
                break;
            case "metaDL":
                if (_random.NextDouble() < 0.1) t.State = "downloading";
                break;
            case "checkingUP":
                if (_random.NextDouble() < 0.1) t.State = "stalledUP";
                break;
            default:
                t.Down = 0; t.Up = 0; t.Seeds = 0; t.Peers = 0;
                break;
        }
        if (t.State == "downloading" && _random.NextDouble() < 0.02) { t.State = "stalledDL"; t.Down = 0; }
    }

    private JObject Raw(Item t)
    {
        var left = (long)(t.Size * (1 - t.Progress));
        return new JObject
        {
            ["name"] = t.Name, ["state"] = t.State, ["size"] = t.Size, ["total_size"] = t.Size, ["progress"] = Math.Round(t.Progress, 4),
            ["downloaded"] = (long)(t.Size * t.Progress), ["uploaded"] = (long)(t.Size * t.Ratio), ["amount_left"] = left,
            ["dlspeed"] = t.Down, ["upspeed"] = t.Up,
            ["eta"] = t.Down > 0 ? Math.Min(Torrent.InfiniteEta, left / t.Down) : Torrent.InfiniteEta,
            ["ratio"] = Math.Round(t.Ratio, 3), ["num_seeds"] = t.Seeds, ["num_complete"] = t.SeedsTotal,
            ["num_leechs"] = t.Peers, ["num_incomplete"] = t.PeersTotal, ["priority"] = t.Priority,
            ["category"] = t.Category, ["tags"] = t.Tags.Replace(",", ", "),
            ["save_path"] = t.Category.Length > 0 ? $"/downloads/{t.Category.ToLowerInvariant()}" : "/downloads",
            ["content_path"] = $"/downloads/{t.Name}", ["tracker"] = t.Tracker,
            ["added_on"] = Math.Floor(t.AddedOn), ["completion_on"] = t.CompletedOn > 0 ? Math.Floor(t.CompletedOn) : -1,
            ["has_metadata"] = t.State != "metaDL", ["time_active"] = Math.Floor(_now - t.AddedOn),
        };
    }

    private static JObject Diff(JObject last, JObject next)
    {
        var d = new JObject();
        foreach (var (k, v) in next)
            if (!last.TryGetValue(k, out var old) || !old.Equals(v)) d[k] = v;
        return d;
    }

    private string MainData(int rid)
    {
        _rid++;
        var full = rid == 0;
        var torrents = new JObject();
        var removed = new List<JsonValue>();
        if (!full)
        {
            _tick++;
            if (_churn > 0)
                foreach (var t in _items.Values)
                    if (t.State is "downloading" or "uploading" || _random.NextDouble() < _churn * 0.2) Animate(t);
            // Now and then a torrent arrives or goes away, like on a busy server.
            if (_churn > 0 && _tick % 15 == 0) AddItem(_random.Next(1000), "metaDL");
            if (_churn > 0 && _tick % 40 == 0 && _items.Values.FirstOrDefault(i => i.State == "stoppedUP") is { } gone)
            {
                _items.Remove(gone.Hash);
                removed.Add(gone.Hash);
            }
        }
        foreach (var t in _items.Values)
        {
            var raw = Raw(t);
            var delta = full ? raw : Diff(t.Last, raw);
            t.Last = raw;
            if (delta.Count > 0) torrents[t.Hash] = JsonValue.Of(delta);
        }

        long down = _items.Values.Sum(i => i.Down), up = _items.Values.Sum(i => i.Up);
        var root = new JObject
        {
            ["rid"] = _rid,
            ["torrents"] = JsonValue.Of(torrents),
            ["server_state"] = JsonValue.Of(new JObject
            {
                ["connection_status"] = "connected", ["dl_info_speed"] = down, ["up_info_speed"] = up,
                ["free_space_on_disk"] = 3_812_000_000_000L, ["use_alt_speed_limits"] = _alt, ["refresh_interval"] = 1000,
                ["queueing"] = true, ["dht_nodes"] = 341, ["global_ratio"] = "1.37",
                ["dl_rate_limit"] = _prefs.Get(_alt ? "alt_dl_limit" : "dl_limit") ?? 0, ["up_rate_limit"] = _prefs.Get(_alt ? "alt_up_limit" : "up_limit") ?? 0,
            }),
        };
        if (removed.Count > 0) root["torrents_removed"] = JsonValue.Of(removed);
        if (full)
        {
            root["full_update"] = true;
            var cats = new JObject();
            foreach (var c in _items.Values.Select(i => i.Category).Where(c => c.Length > 0).Distinct())
                cats[c] = JsonValue.Of(new JObject { ["name"] = c, ["savePath"] = $"/downloads/{c.ToLowerInvariant()}" });
            root["categories"] = JsonValue.Of(cats);
            root["tags"] = JsonValue.Of(_items.Values.SelectMany(i => i.Tags.Split(',', StringSplitOptions.RemoveEmptyEntries)).Distinct());
            var trackers = new JObject();
            foreach (var g in _items.Values.GroupBy(i => i.Tracker))
                trackers[g.Key] = JsonValue.Of(g.Select(i => i.Hash));
            root["trackers"] = JsonValue.Of(trackers);
        }
        else if (_tick % 15 == 0)
        {
            var trackers = new JObject();
            foreach (var g in _items.Values.GroupBy(i => i.Tracker)) trackers[g.Key] = JsonValue.Of(g.Select(i => i.Hash));
            root["trackers"] = JsonValue.Of(trackers);
        }
        return JsonValue.Of(root).ToString();
    }

    /// <summary>Plausible details, stable per torrent (seeded by its hash).</summary>
    private string Details(string path, Item t, int rid)
    {
        var rnd = new Random(t.Hash.GetHashCode());
        const long piece = 4L << 20;
        var pieces = (int)Math.Max(1, t.Size / piece);
        switch (path)
        {
            case "torrents/properties":
                return JsonValue.Of(new JObject
                {
                    ["piece_size"] = piece, ["pieces_num"] = pieces, ["pieces_have"] = (int)(pieces * t.Progress),
                    ["created_by"] = "mktorrent 1.1", ["creation_date"] = Math.Floor(t.AddedOn - 86400 * 3), ["comment"] = "Release notes: https://archive.org/details/demo",
                    ["total_wasted"] = rnd.Next(0, 3) * piece, ["nb_connections"] = t.Seeds + t.Peers, ["nb_connections_limit"] = 100,
                    ["dl_speed_avg"] = t.Down / 2, ["up_speed_avg"] = t.Up / 2, ["share_ratio"] = Math.Round(t.Ratio, 3), ["reannounce"] = 1200,
                }).ToString();
            case "torrents/files":
            {
                var count = t.Name.EndsWith(".iso", StringComparison.Ordinal) || t.Name.Contains('.') && t.Name.Length - t.Name.LastIndexOf('.') <= 5 ? 1 : rnd.Next(2, 14);
                var files = new List<JsonValue>();
                var left = t.Size;
                for (var i = 0; i < count; i++)
                {
                    var size = i == count - 1 ? left : (long)(left * (0.2 + rnd.NextDouble() * 0.5));
                    left -= size;
                    var name = count == 1 ? t.Name : $"{t.Name}/{(i == 0 ? "README.txt" : i % 4 == 0 ? $"Extras/clip-{i:00}.mkv" : $"part-{i:00}.bin")}";
                    files.Add(JsonValue.Of(new JObject
                    {
                        ["index"] = i, ["name"] = name, ["size"] = size, ["progress"] = Math.Min(1, t.Progress * (0.8 + rnd.NextDouble() * 0.4)),
                        ["priority"] = i == count - 1 && count > 3 ? 0 : 1, ["availability"] = Math.Round(rnd.NextDouble() * 5, 3),
                    }));
                }
                return JsonValue.Of(files).ToString();
            }
            case "torrents/trackers":
            {
                var list = new List<JsonValue>();
                foreach (var pseudo in new[] { "** [DHT] **", "** [PeX] **", "** [LSD] **" })
                    list.Add(JsonValue.Of(new JObject { ["url"] = pseudo, ["status"] = 2, ["tier"] = -1, ["num_peers"] = rnd.Next(0, 40), ["msg"] = "" }));
                list.Add(JsonValue.Of(new JObject
                {
                    ["url"] = t.Tracker, ["status"] = t.State == "error" ? 4 : 2, ["tier"] = 0, ["num_peers"] = t.PeersTotal,
                    ["num_seeds"] = t.SeedsTotal, ["num_leeches"] = t.PeersTotal, ["num_downloaded"] = rnd.Next(100, 90000),
                    ["msg"] = t.State == "error" ? "Connection timed out" : "",
                }));
                return JsonValue.Of(list).ToString();
            }
            case "torrents/pieceStates":
                return JsonValue.Of(Enumerable.Range(0, pieces).Select(i => JsonValue.Of(i < pieces * t.Progress ? 2 : 0))).ToString();
            default: // sync/torrentPeers: a stable swarm with live speeds
            {
                var peers = new JObject();
                var clients = new[] { "qBittorrent/5.1.2", "Transmission 4.0.6", "Deluge 2.1.1", "libtorrent/2.0.11", "µTorrent 3.6" };
                var n = Math.Min(40, t.Seeds + t.Peers);
                for (var i = 0; i < n; i++)
                {
                    var ip = $"{rnd.Next(11, 220)}.{rnd.Next(0, 255)}.{rnd.Next(0, 255)}.{rnd.Next(1, 254)}";
                    var port = rnd.Next(1025, 65000);
                    peers[$"{ip}:{port}"] = JsonValue.Of(new JObject
                    {
                        ["ip"] = ip, ["port"] = port, ["client"] = clients[rnd.Next(clients.Length)],
                        ["country_code"] = new[] { "de", "nl", "fr", "us", "ru", "jp", "se", "pl" }[rnd.Next(8)],
                        ["connection"] = rnd.Next(2) == 0 ? "BT" : "μTP", ["flags"] = new[] { "D U", "d U", "D u E", "U X", "D H" }[rnd.Next(5)],
                        ["progress"] = Math.Round(rnd.NextDouble(), 3),
                        ["dl_speed"] = t.Down > 0 ? _random.Next(0, (int)Math.Max(1, t.Down / Math.Max(1, n) * 2)) : 0,
                        ["up_speed"] = t.Up > 0 ? _random.Next(0, (int)Math.Max(1, t.Up / Math.Max(1, n) * 2)) : 0,
                        ["downloaded"] = (long)(rnd.NextDouble() * t.Size), ["uploaded"] = (long)(rnd.NextDouble() * t.Size / 4),
                    });
                }
                return JsonValue.Of(new JObject { ["rid"] = rid + 1, ["full_update"] = true, ["peers"] = JsonValue.Of(peers) }).ToString();
            }
        }
    }

    private void Command(string path, Dictionary<string, string> form)
    {
        var hashes = (form.GetValueOrDefault("hashes") ?? form.GetValueOrDefault("hash") ?? "")
            .Split('|', StringSplitOptions.RemoveEmptyEntries);
        IEnumerable<Item> Targets() => hashes is ["all"] ? _items.Values : hashes.Select(h => _items.GetValueOrDefault(h)).OfType<Item>();
        switch (path)
        {
            case "torrents/stop":
                foreach (var t in Targets()) t.State = t.Progress >= 1 ? "stoppedUP" : "stoppedDL";
                break;
            case "torrents/start":
                foreach (var t in Targets()) t.State = t.Progress >= 1 ? "stalledUP" : "downloading";
                break;
            case "torrents/delete":
                foreach (var h in hashes) _items.Remove(h);
                _pendingRemovals.AddRange(hashes);
                break;
            case "torrents/recheck":
                foreach (var t in Targets()) t.State = t.Progress >= 1 ? "checkingUP" : "checkingDL";
                break;
            case "app/setPreferences":
                if (form.GetValueOrDefault("json") is { } json && JsonValue.Parse(json).AsObject is { } changed)
                    _prefs = _prefs.Merged(changed);
                break;
            case "transfer/setDownloadLimit":
                _prefs = _prefs.Merged(new JObject { [_alt ? "alt_dl_limit" : "dl_limit"] = long.Parse(form.GetValueOrDefault("limit") ?? "0") });
                break;
            case "transfer/setUploadLimit":
                _prefs = _prefs.Merged(new JObject { [_alt ? "alt_up_limit" : "up_limit"] = long.Parse(form.GetValueOrDefault("limit") ?? "0") });
                break;
            case "transfer/toggleSpeedLimitsMode":
                _alt = !_alt;
                break;
            case "torrents/add":
                AddItem(_random.Next(1000), "metaDL");
                break;
        }
    }

    private readonly List<string> _pendingRemovals = [];

    /// <summary>A qBittorrent 5.1 preference set (the keys the settings window knows), editable in memory.</summary>
    private JObject _prefs = JsonValue.Parse("""
        {"save_path":"/downloads","temp_path_enabled":false,"temp_path":"/downloads/incomplete","incomplete_files_ext":false,
         "preallocate_all":false,"add_stopped_enabled":false,"add_to_top_of_queue":false,"torrent_content_layout":"Original",
         "torrent_stop_condition":"None","dl_limit":0,"up_limit":5242880,"alt_dl_limit":10485760,"alt_up_limit":1048576,
         "scheduler_enabled":true,"schedule_from_hour":9,"schedule_from_min":0,"schedule_to_hour":18,"schedule_to_min":0,
         "scheduler_days":1,"limit_utp_rate":true,"limit_tcp_overhead":false,"limit_lan_peers":true,"queueing_enabled":true,
         "max_active_downloads":5,"max_active_uploads":20,"max_active_torrents":25,"dont_count_slow_torrents":true,
         "max_ratio_enabled":false,"max_ratio":2,"max_seeding_time_enabled":false,"max_seeding_time":1440,
         "max_inactive_seeding_time_enabled":false,"max_inactive_seeding_time":1440,"max_ratio_act":0,"listen_port":51413,
         "random_port":false,"upnp":true,"max_connec":500,"max_connec_per_torrent":100,"max_uploads":20,"max_uploads_per_torrent":4,
         "dht":true,"pex":true,"lsd":true,"encryption":0,"anonymous_mode":false}
        """).AsObject!;

    private static readonly Dictionary<string, string[]> DemoFolders = new()
    {
        ["/"] = ["downloads", "media", "srv"],
        ["/downloads"] = ["books", "datasets", "incomplete", "linux", "movies", "music", "software"],
        ["/media"] = ["movies", "music", "tv"],
        ["/media/movies"] = ["2023", "2024", "2025", "2026", "Classics", "Documentaries"],
        ["/media/tv"] = ["Anime", "Drama", "Kids"],
        ["/media/music"] = ["Jazz", "Lossless", "Soundtracks"],
        ["/srv"] = ["backups", "iso"],
        ["/downloads/books"] = [], ["/downloads/datasets"] = [], ["/downloads/incomplete"] = [], ["/downloads/linux"] = ["debian", "fedora", "ubuntu"],
        ["/downloads/movies"] = [], ["/downloads/music"] = [], ["/downloads/software"] = [],
    };

    public Task<HttpReply> SendAsync(HttpRequest request, CancellationToken ct = default)
    {
        var path = request.Url.AbsolutePath.Split("/api/v2/", 2) is [_, var p] ? p : "";
        var query = HttpUtility.ParseQueryString(request.Url.Query);
        string body;
        var status = 200;
        lock (_lock)
        {
            switch (path)
            {
                case "auth/login":
                    return Task.FromResult(new HttpReply(200, "Ok."u8.ToArray(), request.Url, [new("Set-Cookie", "SID=demo; HttpOnly; path=/")]));
                case "app/version": body = "v5.1.2"; break;
                case "app/webapiVersion": body = "2.11.4"; break;
                case "app/preferences": body = JsonValue.Of(_prefs).ToString(); break;
                case "sync/maindata":
                {
                    body = MainData(int.TryParse(query["rid"], out var rid) ? rid : 0);
                    if (_pendingRemovals.Count > 0)
                    {
                        var root = JsonValue.Parse(body).AsObject!;
                        root["torrents_removed"] = JsonValue.Of(_pendingRemovals.Concat(root.Get("torrents_removed")?.AsArray?.Select(v => v.AsString!) ?? []));
                        _pendingRemovals.Clear();
                        body = JsonValue.Of(root).ToString();
                    }
                    break;
                }
                case "transfer/speedLimitsMode": body = _alt ? "1" : "0"; break;
                case "app/getDirectoryContent":
                {
                    var dirForm = HttpUtility.ParseQueryString(Encoding.UTF8.GetString(request.Body ?? []));
                    var dir = (query["dirPath"] ?? dirForm["dirPath"] ?? "/").TrimEnd('/');
                    if (!DemoFolders.TryGetValue(dir.Length == 0 ? "/" : dir, out var names)) { status = 404; body = "Directory does not exist"; break; }
                    body = JsonValue.Of(names.Select(n => (dir.Length == 0 ? "" : dir) + "/" + n)).ToString();
                    break;
                }
                case "torrents/properties" or "torrents/files" or "torrents/trackers" or "torrents/pieceStates" or "sync/torrentPeers":
                    if (_items.GetValueOrDefault(query["hash"] ?? "") is not { } item) { status = 404; body = "Torrent hash was not found"; break; }
                    body = Details(path, item, int.TryParse(query["rid"], out var prid) ? prid : 0);
                    break;
                default:
                    var form = request.Header("Content-Type")?.StartsWith("application/x-www-form-urlencoded", StringComparison.Ordinal) == true
                        ? HttpUtility.ParseQueryString(Encoding.UTF8.GetString(request.Body ?? []))
                        : new System.Collections.Specialized.NameValueCollection();
                    Command(path, form.AllKeys.OfType<string>().ToDictionary(k => k, k => form[k] ?? ""));
                    body = "";
                    break;
            }
        }
        return Task.FromResult(new HttpReply(status, Encoding.UTF8.GetBytes(body), request.Url));
    }
}
