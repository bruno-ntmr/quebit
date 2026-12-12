using System.Text;

namespace QueBit.Core;

/// <summary>
/// Transmission JSON-RPC client (<c>/transmission/rpc</c>).
/// <list type="bullet">
/// <item>Session handshake: the first request gets 409 with <c>X-Transmission-Session-Id</c>; it is kept and the
/// request repeated. Basic auth when a username is set.</item>
/// <item>Transmission has no deltas: sync fetches the whole list and <see cref="MainDataStore.Replace(Dictionary{string,JObject},JObject,IEnumerable{string},IReadOnlyDictionary{string,HashSet{string}})"/>
/// computes what changed. Torrents are mapped into qBittorrent-style raw keys, so <see cref="Torrent"/> stays one model.</item>
/// <item>Ids: Transmission accepts info-hashes in <c>ids</c>, so the app keeps using hashes everywhere.</item>
/// </list>
/// </summary>
public sealed class TransmissionClient : ITorrentBackend
{
    private readonly Uri _rpcUrl;
    private readonly string? _authorization;
    private readonly IHttpTransport _transport;

    private volatile string? _sessionId;
    private int _rpcVersion;
    private string _version = "";

    /// <summary>
    /// Bytes per speed-limit unit. Transmission calls its unit "kB/s" (1000 B), while the app shows limits in
    /// KB/MB of 1024. Using 1024 makes the numbers match: "50" in Transmission is "50 KB/s" in QueBit.
    /// </summary>
    private const long SpeedBytes = 1024;

    public TransmissionClient(Uri baseUrl, string username, string password, IHttpTransport? transport = null, bool trustSelfSigned = false)
    {
        BaseUrl = baseUrl;
        _rpcUrl = RpcUrl(baseUrl);
        _authorization = username.Length == 0 ? null : "Basic " + Convert.ToBase64String(Encoding.UTF8.GetBytes($"{username}:{password}"));
        _transport = transport ?? new HttpClientTransport(baseUrl, trustSelfSigned);
    }

    public BackendKind Kind => BackendKind.Transmission;
    public Uri BaseUrl { get; }

    /// <summary><c>http://host:9091/</c> → <c>http://host:9091/transmission/rpc</c>; a URL already ending in <c>rpc</c> is kept.</summary>
    public static Uri RpcUrl(Uri url)
    {
        var path = url.AbsolutePath.TrimEnd('/');
        if (path.EndsWith("/rpc", StringComparison.Ordinal) || path == "rpc") return url;
        var b = url.GetLeftPart(UriPartial.Path);
        return new Uri((b.EndsWith('/') ? b : b + "/") + "transmission/rpc");
    }

    // MARK: RPC plumbing

    internal async Task<JObject> CallAsync(string method, JObject? arguments = null, CancellationToken ct = default)
    {
        var body = JsonValue.Of(new JObject { ["method"] = method, ["arguments"] = JsonValue.Of(arguments ?? []) }).ToUtf8();
        for (var attempt = 0; attempt < 2; attempt++)
        {
            var request = new HttpRequest(_rpcUrl, "POST") { Body = body };
            request.Headers["Content-Type"] = "application/json";
            if (_sessionId is { } sid) request.Headers["X-Transmission-Session-Id"] = sid;
            if (_authorization is { } auth) request.Headers["Authorization"] = auth;
            var response = await _transport.SendAsync(request, ct).ConfigureAwait(false);
            switch (response.Status)
            {
                case 409 when attempt == 0:
                    _sessionId = response.Header("X-Transmission-Session-Id");
                    continue;
                case 401: throw new QBitException(QBitErrorKind.InvalidCredentials);
                case 403: throw new QBitException(QBitErrorKind.Forbidden);
                case 200: break;
                default: throw QBitException.Http(response.Status, response.Text);
            }
            JObject root;
            try { root = JsonValue.Parse(response.Body).AsObject ?? throw new QBitException(QBitErrorKind.InvalidResponse); }
            catch (System.Text.Json.JsonException) { throw new QBitException(QBitErrorKind.InvalidResponse); }
            var result = root.Get("result")?.AsString ?? "";
            if (result != "success") throw new QBitException(QBitErrorKind.BadRequest, result);
            return root.Get("arguments")?.AsObject ?? [];
        }
        throw new QBitException(QBitErrorKind.InvalidResponse);
    }

    private static JsonValue Ids(IEnumerable<string> hashes) => JsonValue.Of(hashes);
    private static JsonValue Fields(params string[] names) => JsonValue.Of(names);

    // MARK: Session

    public async Task LoginAsync(CancellationToken ct = default)
    {
        var s = await CallAsync("session-get", new JObject { ["fields"] = Fields("version", "rpc-version", "units") }, ct).ConfigureAwait(false);
        _version = s.Get("version")?.AsString ?? "";
        _rpcVersion = s.Get("rpc-version")?.AsInt ?? 0;
    }

    public Task LogoutAsync() { _sessionId = null; return Task.CompletedTask; }

    public async Task<string> ServerVersionAsync(CancellationToken ct = default)
    {
        if (_version.Length == 0) await LoginAsync(ct).ConfigureAwait(false);
        return _version.Split(' ').FirstOrDefault() ?? _version;
    }

    public async Task<BackendCapabilities> CapabilitiesAsync(CancellationToken ct = default)
    {
        if (_rpcVersion == 0)
        {
            try { await LoginAsync(ct).ConfigureAwait(false); } catch (QBitException) { }
        }
        var caps = BackendCapabilities.Queue | BackendCapabilities.Rename | BackendCapabilities.ForceStart
            | BackendCapabilities.AddTrackers | BackendCapabilities.ServerPreferences;
        if (_rpcVersion >= 16) caps |= BackendCapabilities.Tags;               // labels (Transmission 3.0+)
        if (_rpcVersion >= 18) caps |= BackendCapabilities.SequentialDownload; // Transmission 4.1+
        return caps;
    }

    // MARK: Sync

    internal static readonly string[] TorrentFields =
    [
        "hashString", "name", "status", "error", "errorString", "totalSize", "sizeWhenDone", "percentDone",
        "downloadedEver", "uploadedEver", "leftUntilDone", "rateDownload", "rateUpload", "eta", "uploadRatio",
        "peersSendingToUs", "peersGettingFromUs", "labels", "downloadDir", "addedDate", "doneDate", "activityDate",
        "isStalled", "queuePosition", "magnetLink", "comment", "isPrivate", "metadataPercentComplete",
        "downloadLimit", "downloadLimited", "uploadLimit", "uploadLimited", "trackerStats",
        "secondsDownloading", "secondsSeeding", "sequential_download",
    ];

    public async Task<MainDataChange> SyncAsync(MainDataStore store, CancellationToken ct = default)
    {
        if (_rpcVersion == 0) await LoginAsync(ct).ConfigureAwait(false);
        var got = await CallAsync("torrent-get", new JObject { ["fields"] = Fields(TorrentFields) }, ct).ConfigureAwait(false);
        var session = await CallAsync("session-get", new JObject
        {
            ["fields"] = Fields("alt-speed-enabled", "alt-speed-down", "alt-speed-up", "speed-limit-down", "speed-limit-down-enabled",
                                "speed-limit-up", "speed-limit-up-enabled", "download-dir", "download-queue-enabled", "seed-queue-enabled"),
        }, ct).ConfigureAwait(false);
        var stats = await CallAsync("session-stats", null, ct).ConfigureAwait(false);
        long freeSpace = 0;
        if (session.Get("download-dir")?.AsString is { } dir)
        {
            try
            {
                var free = await CallAsync("free-space", new JObject { ["path"] = dir }, ct).ConfigureAwait(false);
                freeSpace = free.Get("size-bytes")?.AsInt64 ?? 0;
            }
            catch (QBitException) { }
        }

        var torrents = new Dictionary<string, JObject>();
        var trackers = new Dictionary<string, HashSet<string>>();
        var tags = new HashSet<string>();
        foreach (var item in got.Get("torrents")?.AsArray ?? [])
        {
            if (item.AsObject is not { } t || t.Get("hashString")?.AsString is not { } hash) continue;
            torrents[hash] = MapTorrent(t, SpeedBytes);
            foreach (var tracker in t.Get("trackerStats")?.AsArray ?? [])
                if (tracker["announce"]?.AsString is { } url)
                {
                    if (!trackers.TryGetValue(url, out var set)) trackers[url] = set = [];
                    set.Add(hash);
                }
            foreach (var label in t.Get("labels")?.AsArray ?? [])
                if (label.AsString is { } l) tags.Add(l);
        }
        var state = MapServerState(session, stats, freeSpace, SpeedBytes);
        return store.Replace(torrents, state, tags, trackers);
    }

    /// <summary>Transmission torrent → qBittorrent <c>sync/maindata</c> keys understood by <see cref="Torrent"/>.</summary>
    internal static JObject MapTorrent(JObject t, long speedBytes)
    {
        var progress = t.Get("percentDone")?.AsDouble ?? 0;
        var complete = progress >= 1;
        var status = t.Get("status")?.AsInt ?? 0;
        var error = t.Get("error")?.AsInt ?? 0;
        var metadata = t.Get("metadataPercentComplete")?.AsDouble ?? 1;
        var down = t.Get("rateDownload")?.AsInt64 ?? 0;
        var up = t.Get("rateUpload")?.AsInt64 ?? 0;

        string state;
        if (error == 3) state = "error"; // local error (disk, permissions)
        else
            state = status switch
            {
                0 => complete ? "stoppedUP" : "stoppedDL",
                1 or 2 => complete ? "checkingUP" : "checkingDL",
                3 => "queuedDL",
                4 => metadata < 1 ? "metaDL" : (down > 0 ? "downloading" : "stalledDL"),
                5 => "queuedUP",
                6 => up > 0 ? "uploading" : "stalledUP",
                _ => "unknown",
            };

        int seeds = 0, leechers = 0;
        var tracker = "";
        foreach (var sv in t.Get("trackerStats")?.AsArray ?? [])
        {
            if (sv.AsObject is not { } s) continue;
            seeds = Math.Max(seeds, s.Get("seederCount")?.AsInt ?? 0);
            leechers = Math.Max(leechers, s.Get("leecherCount")?.AsInt ?? 0);
            if (tracker.Length == 0 && s.Get("lastAnnounceSucceeded")?.AsBool == true) tracker = s.Get("announce")?.AsString ?? "";
        }
        var eta = t.Get("eta")?.AsInt ?? -1;
        var ratio = t.Get("uploadRatio")?.AsDouble ?? 0;
        var dir = t.Get("downloadDir")?.AsString ?? "";
        var name = t.Get("name")?.AsString ?? "";
        var labels = (t.Get("labels")?.AsArray ?? []).Select(l => l.AsString).OfType<string>();
        JsonValue Limit(string value, string enabled) =>
            t.Get(enabled)?.AsBool == true ? (t.Get(value)?.AsInt64 ?? 0) * speedBytes : 0;

        return new JObject
        {
            ["name"] = name,
            ["state"] = state,
            ["size"] = t.Get("sizeWhenDone") ?? 0,
            ["total_size"] = t.Get("totalSize") ?? 0,
            ["progress"] = progress,
            ["downloaded"] = t.Get("downloadedEver") ?? 0,
            ["uploaded"] = t.Get("uploadedEver") ?? 0,
            ["amount_left"] = t.Get("leftUntilDone") ?? 0,
            ["dlspeed"] = down,
            ["upspeed"] = up,
            ["eta"] = eta < 0 ? Torrent.InfiniteEta : eta,
            ["ratio"] = Math.Max(ratio, 0),
            ["num_seeds"] = t.Get("peersSendingToUs") ?? 0,
            ["num_leechs"] = t.Get("peersGettingFromUs") ?? 0,
            ["num_complete"] = seeds,
            ["num_incomplete"] = leechers,
            ["priority"] = (t.Get("queuePosition")?.AsInt ?? -1) + 1,
            ["tags"] = string.Join(",", labels),
            ["save_path"] = dir,
            ["content_path"] = dir.EndsWith('/') ? dir + name : dir + "/" + name,
            ["tracker"] = tracker,
            ["magnet_uri"] = t.Get("magnetLink") ?? "",
            ["comment"] = t.Get("comment") ?? "",
            ["added_on"] = t.Get("addedDate") ?? 0,
            ["completion_on"] = t.Get("doneDate") ?? 0,
            ["last_activity"] = t.Get("activityDate") ?? 0,
            ["time_active"] = (t.Get("secondsDownloading")?.AsDouble ?? 0) + (t.Get("secondsSeeding")?.AsDouble ?? 0),
            ["dl_limit"] = Limit("downloadLimit", "downloadLimited"),
            ["up_limit"] = Limit("uploadLimit", "uploadLimited"),
            ["seq_dl"] = t.Get("sequential_download")?.AsBool ?? false,
            ["private"] = t.Get("isPrivate")?.AsBool ?? false,
            ["has_metadata"] = metadata >= 1,
        };
    }

    internal static JObject MapServerState(JObject session, JObject stats, long freeSpace, long speedBytes)
    {
        var alt = session.Get("alt-speed-enabled")?.AsBool ?? false;
        double Rate(string altKey, string key, string enabled)
        {
            var kb = alt ? session.Get(altKey)?.AsInt64 : (session.Get(enabled)?.AsBool == true ? session.Get(key)?.AsInt64 : 0);
            return (kb ?? 0) * speedBytes;
        }
        var cumulative = stats.Get("cumulative-stats")?.AsObject ?? [];
        var current = stats.Get("current-stats")?.AsObject ?? [];
        var downloaded = cumulative.Get("downloadedBytes")?.AsDouble ?? 0;
        var uploaded = cumulative.Get("uploadedBytes")?.AsDouble ?? 0;
        return new JObject
        {
            ["connection_status"] = "connected",
            ["dl_info_speed"] = stats.Get("downloadSpeed") ?? 0,
            ["up_info_speed"] = stats.Get("uploadSpeed") ?? 0,
            ["dl_rate_limit"] = Rate("alt-speed-down", "speed-limit-down", "speed-limit-down-enabled"),
            ["up_rate_limit"] = Rate("alt-speed-up", "speed-limit-up", "speed-limit-up-enabled"),
            ["dl_info_data"] = current.Get("downloadedBytes") ?? 0,
            ["up_info_data"] = current.Get("uploadedBytes") ?? 0,
            ["alltime_dl"] = downloaded,
            ["alltime_ul"] = uploaded,
            ["global_ratio"] = downloaded > 0 ? uploaded / downloaded : 0,
            ["free_space_on_disk"] = freeSpace,
            ["use_alt_speed_limits"] = alt,
            ["queueing"] = session.Get("download-queue-enabled")?.AsBool == true || session.Get("seed-queue-enabled")?.AsBool == true,
            ["refresh_interval"] = 2000,
        };
    }

    // MARK: Details

    private async Task<JObject> TorrentAsync(string hash, string[] fields, CancellationToken ct)
    {
        var got = await CallAsync("torrent-get", new JObject { ["ids"] = Ids([hash]), ["fields"] = Fields(fields) }, ct).ConfigureAwait(false);
        return got.Get("torrents")?.AsArray?.FirstOrDefault()?.AsObject ?? throw new QBitException(QBitErrorKind.NotFound, hash);
    }

    public async Task<IReadOnlyList<TorrentFile>> FilesAsync(string hash, CancellationToken ct = default)
    {
        var t = await TorrentAsync(hash, ["files", "fileStats"], ct).ConfigureAwait(false);
        var files = t.Get("files")?.AsArray ?? [];
        var stats = t.Get("fileStats")?.AsArray ?? [];
        var result = new List<TorrentFile>();
        for (var index = 0; index < files.Count; index++)
        {
            if (files[index].AsObject is not { } f) continue;
            var st = index < stats.Count ? stats[index].AsObject ?? [] : [];
            var size = f.Get("length")?.AsInt64 ?? 0;
            var done = f.Get("bytesCompleted")?.AsDouble ?? 0;
            var priority = st.Get("wanted")?.AsBool == false ? FilePriority.DoNotDownload
                : (st.Get("priority")?.AsInt ?? 0) > 0 ? FilePriority.High : FilePriority.Normal;
            result.Add(new TorrentFile(index, f.Get("name")?.AsString ?? "", size, size > 0 ? done / size : 1, priority));
        }
        return result;
    }

    public async Task<IReadOnlyList<TorrentTracker>> TrackersAsync(string hash, CancellationToken ct = default)
    {
        var t = await TorrentAsync(hash, ["trackerStats"], ct).ConfigureAwait(false);
        var result = new List<TorrentTracker>();
        foreach (var v in t.Get("trackerStats")?.AsArray ?? [])
        {
            if (v.AsObject is not { } s) continue;
            var status = s.Get("lastAnnounceSucceeded")?.AsBool == true ? TrackerStatus.Working
                : s.Get("hasAnnounced")?.AsBool == true ? TrackerStatus.NotWorking
                : (s.Get("announceState")?.AsInt ?? 0) == 3 ? TrackerStatus.Updating
                : TrackerStatus.NotContacted;
            result.Add(new TorrentTracker(s.Get("announce")?.AsString ?? "", status, s.Get("tier")?.AsInt ?? 0,
                s.Get("lastAnnouncePeerCount")?.AsInt ?? 0, Math.Max(0, s.Get("seederCount")?.AsInt ?? 0),
                Math.Max(0, s.Get("leecherCount")?.AsInt ?? 0), Math.Max(0, s.Get("downloadCount")?.AsInt ?? 0),
                s.Get("lastAnnounceResult")?.AsString ?? ""));
        }
        return result;
    }

    public async Task<TorrentProperties> PropertiesAsync(string hash, CancellationToken ct = default)
    {
        var t = await TorrentAsync(hash, ["pieceSize", "pieceCount", "pieces", "creator", "dateCreated", "comment",
                                          "corruptEver", "peersConnected", "uploadRatio"], ct).ConfigureAwait(false);
        var total = t.Get("pieceCount")?.AsInt ?? 0;
        var have = DecodePieces(t.Get("pieces")?.AsString ?? "", total).Count(p => p == PieceState.Downloaded);
        var created = t.Get("dateCreated")?.AsDouble ?? 0;
        return new TorrentProperties(t.Get("pieceSize")?.AsInt64 ?? 0, have, total, t.Get("creator")?.AsString ?? "",
            created > 0 ? DateTimeOffset.FromUnixTimeSeconds((long)created) : null, t.Get("comment")?.AsString ?? "",
            t.Get("corruptEver")?.AsInt64 ?? 0, t.Get("peersConnected")?.AsInt ?? 0, 0, 0, 0,
            Math.Max(0, t.Get("uploadRatio")?.AsDouble ?? 0), 0);
    }

    public async Task<IReadOnlyList<PieceState>> PieceStatesAsync(string hash, CancellationToken ct = default)
    {
        var t = await TorrentAsync(hash, ["pieces", "pieceCount"], ct).ConfigureAwait(false);
        return DecodePieces(t.Get("pieces")?.AsString ?? "", t.Get("pieceCount")?.AsInt ?? 0);
    }

    /// <summary><c>pieces</c> is a base64 bitfield, most significant bit first.</summary>
    internal static List<PieceState> DecodePieces(string base64, int count)
    {
        if (count <= 0) return [];
        byte[] bytes;
        try { bytes = Convert.FromBase64String(base64); }
        catch (FormatException) { return []; }
        var result = new List<PieceState>(count);
        for (var i = 0; i < count; i++)
        {
            var b = i / 8;
            result.Add(b < bytes.Length && (bytes[b] & (0x80 >> (i % 8))) != 0 ? PieceState.Downloaded : PieceState.Missing);
        }
        return result;
    }

    public async Task<TorrentPeersResponse> TorrentPeersAsync(string hash, int rid, CancellationToken ct = default)
    {
        var t = await TorrentAsync(hash, ["peers"], ct).ConfigureAwait(false);
        var peers = new Dictionary<string, JObject>();
        foreach (var v in t.Get("peers")?.AsArray ?? [])
        {
            if (v.AsObject is not { } p) continue;
            var ip = p.Get("address")?.AsString ?? "";
            var port = p.Get("port")?.AsInt ?? 0;
            peers[$"{ip}:{port}"] = new JObject
            {
                ["ip"] = ip, ["port"] = port,
                ["client"] = p.Get("clientName") ?? "",
                ["progress"] = p.Get("progress") ?? 0,
                ["dl_speed"] = p.Get("rateToClient") ?? 0,
                ["up_speed"] = p.Get("rateToPeer") ?? 0,
                ["flags"] = p.Get("flagStr") ?? "",
                ["connection"] = p.Get("isUTP")?.AsBool == true ? "μTP" : "BT",
            };
        }
        return new TorrentPeersResponse { Rid = rid + 1, FullUpdate = true, Peers = peers };
    }

    // MARK: Commands

    public Task StartAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        CallAsync("torrent-start", new JObject { ["ids"] = Ids(hashes) }, ct);

    public Task StopAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        CallAsync("torrent-stop", new JObject { ["ids"] = Ids(hashes) }, ct);

    public Task SetForceStartAsync(IReadOnlyList<string> hashes, bool value, CancellationToken ct = default) =>
        CallAsync(value ? "torrent-start-now" : "torrent-start", new JObject { ["ids"] = Ids(hashes) }, ct);

    public Task DeleteAsync(IReadOnlyList<string> hashes, bool deleteFiles, CancellationToken ct = default) =>
        CallAsync("torrent-remove", new JObject { ["ids"] = Ids(hashes), ["delete-local-data"] = deleteFiles }, ct);

    public Task RecheckAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        CallAsync("torrent-verify", new JObject { ["ids"] = Ids(hashes) }, ct);

    public Task ReannounceAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        CallAsync("torrent-reannounce", new JObject { ["ids"] = Ids(hashes) }, ct);

    public Task MoveInQueueAsync(IReadOnlyList<string> hashes, QueueMove move, CancellationToken ct = default) =>
        CallAsync($"queue-move-{move.ToString().ToLowerInvariant()}", new JObject { ["ids"] = Ids(hashes) }, ct);

    public Task SetLocationAsync(IReadOnlyList<string> hashes, string location, CancellationToken ct = default) =>
        CallAsync("torrent-set-location", new JObject { ["ids"] = Ids(hashes), ["location"] = location, ["move"] = true }, ct);

    public async Task RenameAsync(string hash, string name, CancellationToken ct = default)
    {
        var t = await TorrentAsync(hash, ["name"], ct).ConfigureAwait(false);
        await CallAsync("torrent-rename-path", new JObject { ["ids"] = Ids([hash]), ["path"] = t.Get("name") ?? "", ["name"] = name }, ct)
            .ConfigureAwait(false);
    }

    public Task SetCategoryAsync(IReadOnlyList<string> hashes, string category, CancellationToken ct = default) =>
        throw new QBitException(QBitErrorKind.Unsupported);

    public Task CreateCategoryAsync(string name, string savePath = "", CancellationToken ct = default) =>
        throw new QBitException(QBitErrorKind.Unsupported);

    /// <summary>Labels are set per torrent as a whole list, so read, modify, write.</summary>
    private async Task UpdateLabelsAsync(IReadOnlyList<string> hashes, Func<HashSet<string>, IEnumerable<string>> transform, CancellationToken ct)
    {
        var got = await CallAsync("torrent-get", new JObject { ["ids"] = Ids(hashes), ["fields"] = Fields("hashString", "labels") }, ct)
            .ConfigureAwait(false);
        foreach (var v in got.Get("torrents")?.AsArray ?? [])
        {
            if (v.AsObject is not { } t || t.Get("hashString")?.AsString is not { } hash) continue;
            var labels = (t.Get("labels")?.AsArray ?? []).Select(l => l.AsString).OfType<string>().ToHashSet();
            var next = transform(labels).Order(StringComparer.Ordinal);
            await CallAsync("torrent-set", new JObject { ["ids"] = Ids([hash]), ["labels"] = JsonValue.Of(next) }, ct).ConfigureAwait(false);
        }
    }

    public Task AddTagsAsync(IReadOnlyList<string> hashes, IReadOnlyList<string> tags, CancellationToken ct = default) =>
        UpdateLabelsAsync(hashes, l => l.Union(tags), ct);

    public Task RemoveTagsAsync(IReadOnlyList<string> hashes, IReadOnlyList<string> tags, CancellationToken ct = default) =>
        UpdateLabelsAsync(hashes, l => l.Except(tags), ct);

    /// <summary>Labels exist only on torrents; nothing to create up front.</summary>
    public Task CreateTagsAsync(IReadOnlyList<string> tags, CancellationToken ct = default) => Task.CompletedTask;

    public Task SetDownloadLimitAsync(IReadOnlyList<string> hashes, long bytesPerSecond, CancellationToken ct = default) =>
        CallAsync("torrent-set", new JObject
        {
            ["ids"] = Ids(hashes), ["downloadLimited"] = bytesPerSecond > 0, ["downloadLimit"] = Math.Max(bytesPerSecond, 0) / SpeedBytes,
        }, ct);

    public Task SetUploadLimitAsync(IReadOnlyList<string> hashes, long bytesPerSecond, CancellationToken ct = default) =>
        CallAsync("torrent-set", new JObject
        {
            ["ids"] = Ids(hashes), ["uploadLimited"] = bytesPerSecond > 0, ["uploadLimit"] = Math.Max(bytesPerSecond, 0) / SpeedBytes,
        }, ct);

    public async Task ToggleSequentialDownloadAsync(IReadOnlyList<string> hashes, CancellationToken ct = default)
    {
        var got = await CallAsync("torrent-get", new JObject { ["ids"] = Ids(hashes), ["fields"] = Fields("hashString", "sequential_download") }, ct)
            .ConfigureAwait(false);
        var all = (got.Get("torrents")?.AsArray ?? []).All(t => t["sequential_download"]?.AsBool == true);
        await CallAsync("torrent-set", new JObject { ["ids"] = Ids(hashes), ["sequential_download"] = !all }, ct).ConfigureAwait(false);
    }

    public Task ToggleFirstLastPiecePriorityAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        throw new QBitException(QBitErrorKind.Unsupported);

    public Task SetFilePriorityAsync(string hash, IReadOnlyList<int> fileIndexes, FilePriority priority, CancellationToken ct = default)
    {
        if (fileIndexes.Count == 0) return Task.CompletedTask;
        var list = JsonValue.Of(fileIndexes.Select(i => JsonValue.Of(i)));
        if (priority == FilePriority.DoNotDownload)
            return CallAsync("torrent-set", new JObject { ["ids"] = Ids([hash]), ["files-unwanted"] = list }, ct);
        var key = priority == FilePriority.Normal ? "priority-normal" : "priority-high";
        return CallAsync("torrent-set", new JObject { ["ids"] = Ids([hash]), ["files-wanted"] = list, [key] = list }, ct);
    }

    public async Task AddAsync(AddTorrentRequest request, CancellationToken ct = default)
    {
        var common = new JObject { ["paused"] = request.StartStopped };
        if (!string.IsNullOrEmpty(request.SavePath)) common["download-dir"] = request.SavePath;
        if (request.Tags.Count > 0 && _rpcVersion >= 17) common["labels"] = JsonValue.Of(request.Tags);
        var shareArgs = new JObject();
        switch (request.RatioLimit.Kind)
        {
            case ShareLimitKind.Unlimited: shareArgs["seedRatioMode"] = 2; break;
            case ShareLimitKind.Custom:
                shareArgs["seedRatioMode"] = 1;
                shareArgs["seedRatioLimit"] = Math.Max(0, request.RatioLimit.Value);
                break;
        }
        switch (request.InactiveSeedingTimeLimit.Kind)
        {
            case ShareLimitKind.Unlimited: shareArgs["seedIdleMode"] = 2; break;
            case ShareLimitKind.Custom:
                shareArgs["seedIdleMode"] = 1;
                shareArgs["seedIdleLimit"] = Math.Max(0, request.InactiveSeedingTimeLimit.Value);
                break;
        }
        var addedHashes = new List<string>();
        foreach (var url in request.Urls)
        {
            var reply = await CallAsync("torrent-add", new JObject(common) { ["filename"] = url }, ct).ConfigureAwait(false);
            if ((reply.Get("torrent-added") ?? reply.Get("torrent-duplicate"))?["hashString"]?.AsString is { } hash)
                addedHashes.Add(hash);
        }
        foreach (var file in request.Files)
        {
            var reply = await CallAsync("torrent-add", new JObject(common) { ["metainfo"] = Convert.ToBase64String(file.Data) }, ct).ConfigureAwait(false);
            if ((reply.Get("torrent-added") ?? reply.Get("torrent-duplicate"))?["hashString"]?.AsString is { } hash)
                addedHashes.Add(hash);
        }
        if (shareArgs.Count > 0 && addedHashes.Count > 0)
        {
            shareArgs["ids"] = Ids(addedHashes);
            await CallAsync("torrent-set", shareArgs, ct).ConfigureAwait(false);
        }
    }

    // MARK: Server

    public Task SetGlobalDownloadLimitAsync(long bytesPerSecond, CancellationToken ct = default) => SetGlobalLimitAsync(true, bytesPerSecond, ct);
    public Task SetGlobalUploadLimitAsync(long bytesPerSecond, CancellationToken ct = default) => SetGlobalLimitAsync(false, bytesPerSecond, ct);

    /// <summary>Like qBittorrent: changes the limit of the mode that is currently active (normal or alternative).</summary>
    private async Task SetGlobalLimitAsync(bool down, long bytesPerSecond, CancellationToken ct)
    {
        var s = await CallAsync("session-get", new JObject { ["fields"] = Fields("alt-speed-enabled") }, ct).ConfigureAwait(false);
        JsonValue kb = Math.Max(bytesPerSecond, 0) / SpeedBytes;
        if (s.Get("alt-speed-enabled")?.AsBool == true)
            await CallAsync("session-set", new JObject { [down ? "alt-speed-down" : "alt-speed-up"] = kb }, ct).ConfigureAwait(false);
        else
            await CallAsync("session-set", new JObject
            {
                [down ? "speed-limit-down" : "speed-limit-up"] = kb,
                [down ? "speed-limit-down-enabled" : "speed-limit-up-enabled"] = bytesPerSecond > 0,
            }, ct).ConfigureAwait(false);
    }

    public async Task ToggleAltSpeedLimitsAsync(CancellationToken ct = default)
    {
        var s = await CallAsync("session-get", new JObject { ["fields"] = Fields("alt-speed-enabled") }, ct).ConfigureAwait(false);
        await CallAsync("session-set", new JObject { ["alt-speed-enabled"] = !(s.Get("alt-speed-enabled")?.AsBool ?? false) }, ct).ConfigureAwait(false);
    }

    public async Task<string> DefaultSavePathAsync(CancellationToken ct = default)
    {
        var s = await CallAsync("session-get", new JObject { ["fields"] = Fields("download-dir") }, ct).ConfigureAwait(false);
        return s.Get("download-dir")?.AsString ?? "/";
    }

    public Task<IReadOnlyList<string>> DirectoryContentAsync(string path, CancellationToken ct = default) =>
        throw new QBitException(QBitErrorKind.Unsupported);

    // MARK: Server settings (mapped to qBittorrent preference keys, so one settings window serves both)

    public async Task<JObject> PreferencesAsync(CancellationToken ct = default)
    {
        if (_rpcVersion == 0) await LoginAsync(ct).ConfigureAwait(false);
        return MapPreferences(await CallAsync("session-get", null, ct).ConfigureAwait(false), SpeedBytes);
    }

    public async Task SetPreferencesAsync(JObject prefs, CancellationToken ct = default)
    {
        if (_rpcVersion == 0) await LoginAsync(ct).ConfigureAwait(false);
        var args = UnmapPreferences(prefs, SpeedBytes);
        if (args.Count == 0) return;
        await CallAsync("session-set", args, ct).ConfigureAwait(false);
    }

    /// <summary>Weekday bitmask (Sun = 1 … Sat = 64) ↔ qBittorrent scheduler_days (0 every day, 1 weekdays, 2 weekends, 3…9 Monday…Sunday).</summary>
    internal static int SchedulerDays(int mask) => mask switch
    {
        127 => 0, 62 => 1, 65 => 2, 2 => 3, 4 => 4, 8 => 5, 16 => 6, 32 => 7, 64 => 8, 1 => 9, _ => 0,
    };

    internal static int Mask(int schedulerDays) => schedulerDays switch
    {
        1 => 62,
        2 => 65,
        >= 3 and <= 8 => 1 << (schedulerDays - 2), // Monday = 2 … Saturday = 64
        9 => 1,                                     // Sunday
        _ => 127,
    };

    internal static JObject MapPreferences(JObject s, long speedBytes)
    {
        JsonValue Limit(string value, string enabled) => s.Get(enabled)?.AsBool == true ? (s.Get(value)?.AsInt64 ?? 0) * speedBytes : 0;
        JsonValue Bytes(string key) => (s.Get(key)?.AsInt64 ?? 0) * speedBytes;
        var p = new JObject();
        void Copy(string from, string to) { if (s.Get(from) is { } v) p[to] = v; }
        Copy("download-dir", "save_path");
        Copy("incomplete-dir-enabled", "temp_path_enabled");
        Copy("incomplete-dir", "temp_path");
        Copy("rename-partial-files", "incomplete_files_ext");
        if (s.Get("start-added-torrents")?.AsBool is { } start) p["add_stopped_enabled"] = !start;
        p["dl_limit"] = Limit("speed-limit-down", "speed-limit-down-enabled");
        p["up_limit"] = Limit("speed-limit-up", "speed-limit-up-enabled");
        p["alt_dl_limit"] = Bytes("alt-speed-down");
        p["alt_up_limit"] = Bytes("alt-speed-up");
        Copy("alt-speed-time-enabled", "scheduler_enabled");
        if (s.Get("alt-speed-time-begin")?.AsInt is { } begin && s.Get("alt-speed-time-end")?.AsInt is { } end)
        {
            p["schedule_from_hour"] = begin / 60; p["schedule_from_min"] = begin % 60;
            p["schedule_to_hour"] = end / 60; p["schedule_to_min"] = end % 60;
        }
        if (s.Get("alt-speed-time-day")?.AsInt is { } day) p["scheduler_days"] = SchedulerDays(day);
        p["queueing_enabled"] = s.Get("download-queue-enabled")?.AsBool == true || s.Get("seed-queue-enabled")?.AsBool == true;
        Copy("download-queue-size", "max_active_downloads");
        Copy("seed-queue-size", "max_active_uploads");
        Copy("queue-stalled-enabled", "dont_count_slow_torrents");
        Copy("seedRatioLimited", "max_ratio_enabled");
        Copy("seedRatioLimit", "max_ratio");
        Copy("idle-seeding-limit-enabled", "max_inactive_seeding_time_enabled");
        Copy("idle-seeding-limit", "max_inactive_seeding_time");
        Copy("peer-port", "listen_port");
        Copy("peer-port-random-on-start", "random_port");
        Copy("port-forwarding-enabled", "upnp");
        Copy("peer-limit-global", "max_connec");
        Copy("peer-limit-per-torrent", "max_connec_per_torrent");
        Copy("dht-enabled", "dht");
        Copy("pex-enabled", "pex");
        Copy("lpd-enabled", "lsd");
        if (s.Get("encryption")?.AsString is { } enc) p["encryption"] = enc == "required" ? 1 : enc == "tolerated" ? 2 : 0;
        return p;
    }

    /// <summary>Changed qBittorrent-style keys → <c>session-set</c> arguments. A key the UI did not change is not sent.</summary>
    internal static JObject UnmapPreferences(JObject p, long speedBytes)
    {
        var s = new JObject();
        void Copy(string from, string to) { if (p.Get(from) is { } v) s[to] = v; }
        JsonValue Kb(JsonValue v) => Math.Max(v.AsInt64 ?? 0, 0) / speedBytes;
        Copy("save_path", "download-dir");
        Copy("temp_path_enabled", "incomplete-dir-enabled");
        Copy("temp_path", "incomplete-dir");
        Copy("incomplete_files_ext", "rename-partial-files");
        if (p.Get("add_stopped_enabled")?.AsBool is { } stopped) s["start-added-torrents"] = !stopped;
        foreach (var (key, value, enabled) in new[] { ("dl_limit", "speed-limit-down", "speed-limit-down-enabled"),
                                                      ("up_limit", "speed-limit-up", "speed-limit-up-enabled") })
        {
            if (p.Get(key) is not { } v) continue;
            var on = (v.AsInt64 ?? 0) > 0;
            s[enabled] = on;
            if (on) s[value] = Kb(v);
        }
        if (p.Get("alt_dl_limit") is { } altDown) s["alt-speed-down"] = Kb(altDown);
        if (p.Get("alt_up_limit") is { } altUp) s["alt-speed-up"] = Kb(altUp);
        Copy("scheduler_enabled", "alt-speed-time-enabled");
        if (p.ContainsKey("schedule_from_hour") || p.ContainsKey("schedule_from_min"))
            s["alt-speed-time-begin"] = (p.Get("schedule_from_hour")?.AsInt ?? 0) * 60 + (p.Get("schedule_from_min")?.AsInt ?? 0);
        if (p.ContainsKey("schedule_to_hour") || p.ContainsKey("schedule_to_min"))
            s["alt-speed-time-end"] = (p.Get("schedule_to_hour")?.AsInt ?? 0) * 60 + (p.Get("schedule_to_min")?.AsInt ?? 0);
        if (p.Get("scheduler_days")?.AsInt is { } days) s["alt-speed-time-day"] = Mask(days);
        if (p.Get("queueing_enabled") is { } q) { s["download-queue-enabled"] = q; s["seed-queue-enabled"] = q; }
        Copy("max_active_downloads", "download-queue-size");
        Copy("max_active_uploads", "seed-queue-size");
        Copy("dont_count_slow_torrents", "queue-stalled-enabled");
        Copy("max_ratio_enabled", "seedRatioLimited");
        Copy("max_ratio", "seedRatioLimit");
        Copy("max_inactive_seeding_time_enabled", "idle-seeding-limit-enabled");
        Copy("max_inactive_seeding_time", "idle-seeding-limit");
        Copy("listen_port", "peer-port");
        Copy("random_port", "peer-port-random-on-start");
        Copy("upnp", "port-forwarding-enabled");
        Copy("max_connec", "peer-limit-global");
        Copy("max_connec_per_torrent", "peer-limit-per-torrent");
        Copy("dht", "dht-enabled");
        Copy("pex", "pex-enabled");
        Copy("lsd", "lpd-enabled");
        if (p.Get("encryption")?.AsInt is { } e) s["encryption"] = e == 1 ? "required" : e == 2 ? "tolerated" : "preferred";
        return s;
    }
}
