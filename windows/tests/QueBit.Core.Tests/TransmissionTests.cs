namespace QueBit.Core.Tests;

public class TransmissionTests
{
    private static readonly Uri Base = new("http://nas:9091/");

    /// <summary>Fake Transmission: demands the session header, then answers by method.</summary>
    private static StubTransport Server(Func<string, JObject, string> answer) => new(req =>
    {
        if (req.Header("X-Transmission-Session-Id") != "sid-1")
            return new(409, "", new() { ["X-Transmission-Session-Id"] = "sid-1" });
        var body = req.JsonBody();
        return new(200, answer(body.Get("method")?.AsString ?? "", body.Get("arguments")?.AsObject ?? []));
    });

    [Fact]
    public void RpcUrl()
    {
        Assert.Equal("http://nas:9091/transmission/rpc", TransmissionClient.RpcUrl(new Uri("http://nas:9091/")).AbsoluteUri);
        Assert.Equal("http://nas/custom/rpc", TransmissionClient.RpcUrl(new Uri("http://nas/custom/rpc")).AbsoluteUri);
    }

    [Fact]
    public async Task SessionHandshakeAndVersion()
    {
        var stub = Server((_, _) => """{"result":"success","arguments":{"version":"4.1.3 (838877323f)","rpc-version":19,"units":{"speed-bytes":1000}}}""");
        var client = new TransmissionClient(Base, "", "", stub);
        Assert.Equal("4.1.3", await client.ServerVersionAsync());
        Assert.Equal(2, stub.Requests.Count); // first request gets 409, second carries the session id
        Assert.Null(stub.Requests[0].Header("Authorization"));
        var caps = await client.CapabilitiesAsync();
        Assert.True(caps.HasFlag(BackendCapabilities.Tags));
        Assert.True(caps.HasFlag(BackendCapabilities.SequentialDownload));
        Assert.False(caps.HasFlag(BackendCapabilities.Categories));
        Assert.False(caps.HasFlag(BackendCapabilities.RemoteFolderBrowser));
    }

    [Fact]
    public async Task BasicAuth()
    {
        var stub = Server((_, _) => """{"result":"success","arguments":{}}""");
        var client = new TransmissionClient(Base, "u", "p", stub);
        await client.CallAsync("session-get");
        Assert.Equal("Basic dTpw", stub.Requests[^1].Header("Authorization"));
    }

    [Fact]
    public async Task RpcErrorIsReported()
    {
        var stub = Server((_, _) => """{"result":"invalid or corrupt torrent file","arguments":{}}""");
        var client = new TransmissionClient(Base, "", "", stub);
        await Assert2.ThrowsQBit(QBitErrorKind.BadRequest, () => client.CallAsync("torrent-add"), "invalid or corrupt torrent file");
    }

    [Fact]
    public async Task UnauthorizedIsInvalidCredentials()
    {
        var client = new TransmissionClient(Base, "u", "bad", new StubTransport(_ => new(401, "")));
        await Assert2.ThrowsQBit(QBitErrorKind.InvalidCredentials, () => client.LoginAsync());
    }

    private static Torrent Map(string json) => new("h", TransmissionClient.MapTorrent(Fixtures.Obj(json), 1000));

    [Fact]
    public void TorrentMapping()
    {
        var seeding = Map("""{"name":"A","status":6,"percentDone":1,"rateUpload":500,"uploadRatio":2.5,"eta":-1,"downloadDir":"/d","labels":["iso","4k"],"queuePosition":0,"trackerStats":[{"announce":"http://t/a","seederCount":40,"leecherCount":3,"lastAnnounceSucceeded":true}],"uploadLimited":true,"uploadLimit":100}""");
        Assert.Equal(TorrentState.Uploading, seeding.State);
        Assert.Null(seeding.Eta);
        Assert.Equal(["iso", "4k"], seeding.Tags);
        Assert.Equal("/d/A", seeding.ContentPath);
        Assert.Equal(40, seeding.TotalSeeds);
        Assert.Equal("t", seeding.TrackerHost);
        Assert.Equal(100_000, seeding.UploadLimit);
        Assert.Equal(1, seeding.QueuePosition);

        Assert.Equal(TorrentState.StalledUP, Map("""{"status":6,"percentDone":1,"rateUpload":0}""").State);
        Assert.Equal(TorrentState.Downloading, Map("""{"status":4,"percentDone":0.5,"rateDownload":10}""").State);
        Assert.Equal(TorrentState.MetaDL, Map("""{"status":4,"percentDone":0,"metadataPercentComplete":0.2}""").State);
        Assert.Equal(TorrentState.StoppedDL, Map("""{"status":0,"percentDone":0.3}""").State);
        Assert.Equal(TorrentState.QueuedDL, Map("""{"status":3}""").State);
        Assert.Equal(TorrentState.CheckingUP, Map("""{"status":2,"percentDone":1}""").State);
        Assert.Equal(TorrentState.Error, Map("""{"status":4,"error":3,"errorString":"No space"}""").State);
        // tracker errors are not torrent errors
        Assert.Equal(TorrentState.StalledUP, Map("""{"status":6,"percentDone":1,"error":2}""").State);
    }

    [Fact]
    public void PieceBitfield()
    {
        // 0b1010_0000, 0b1000_0000 → pieces 0, 2, 8 downloaded
        var b64 = Convert.ToBase64String([0b1010_0000, 0b1000_0000]);
        var pieces = TransmissionClient.DecodePieces(b64, 10);
        Assert.Equal([0, 2, 8], pieces.Select((p, i) => (p, i)).Where(x => x.p == PieceState.Downloaded).Select(x => x.i));
        Assert.Empty(TransmissionClient.DecodePieces("not base64!", 10));
    }

    [Fact]
    public async Task FilePrioritiesAndLabels()
    {
        var stub = Server((method, _) => method == "torrent-get"
            ? """{"result":"success","arguments":{"torrents":[{"hashString":"h","labels":["old"]}]}}"""
            : """{"result":"success","arguments":{}}""");
        var client = new TransmissionClient(Base, "", "", stub);

        await client.SetFilePriorityAsync("h", [1, 2], FilePriority.DoNotDownload);
        var args = stub.Requests[^1].JsonBody().Get("arguments")!.AsObject!;
        Assert.Equal(JsonValue.Of([JsonValue.Of(1), JsonValue.Of(2)]), args["files-unwanted"]);

        await client.SetFilePriorityAsync("h", [0], FilePriority.Maximum);
        args = stub.Requests[^1].JsonBody().Get("arguments")!.AsObject!;
        Assert.Equal(JsonValue.Of([JsonValue.Of(0)]), args["priority-high"]);
        Assert.Equal(JsonValue.Of([JsonValue.Of(0)]), args["files-wanted"]);

        await client.AddTagsAsync(["h"], ["new"]);
        var body = stub.Requests[^1].JsonBody();
        Assert.Equal("torrent-set", body.Get("method")?.AsString);
        Assert.Equal(JsonValue.Of(["new", "old"]), body.Get("arguments")!.AsObject!["labels"]);
    }

    [Fact]
    public async Task AddTorrentAppliesShareLimits()
    {
        var stub = Server((method, _) => method == "torrent-add"
            ? """{"result":"success","arguments":{"torrent-added":{"id":1,"hashString":"abc123","name":"t"}}}"""
            : """{"result":"success","arguments":{}}""");
        var client = new TransmissionClient(Base, "", "", stub);
        var add = new AddTorrentRequest
        {
            Urls = ["magnet:?xt=urn:btih:abc123"],
            RatioLimit = ShareLimit<double>.Custom(3.0),
            InactiveSeedingTimeLimit = ShareLimit<int>.Unlimited,
        };
        await client.AddAsync(add);

        var body = stub.Requests[^1].JsonBody();
        Assert.Equal("torrent-set", body.Get("method")?.AsString);
        var args = body.Get("arguments")!.AsObject!;
        Assert.Equal(JsonValue.Of(["abc123"]), args["ids"]);
        Assert.Equal(1, args["seedRatioMode"].AsInt);
        Assert.Equal(3.0, args["seedRatioLimit"].AsDouble);
        Assert.Equal(2, args["seedIdleMode"].AsInt);
    }

    [Fact]
    public async Task SyncMapsWholeListIntoStore()
    {
        var stub = Server((method, _) => method switch
        {
            "session-get" => """{"result":"success","arguments":{"version":"4.0.6","rpc-version":17,"download-dir":"/dl","alt-speed-enabled":false,"speed-limit-down":100,"speed-limit-down-enabled":true}}""",
            "torrent-get" => """{"result":"success","arguments":{"torrents":[{"hashString":"h1","name":"A","status":4,"percentDone":0.5,"rateDownload":10,"labels":["x"],"trackerStats":[{"announce":"udp://t:1/a","lastAnnounceSucceeded":true}]}]}}""",
            "session-stats" => """{"result":"success","arguments":{"downloadSpeed":10,"uploadSpeed":0,"cumulative-stats":{"downloadedBytes":100,"uploadedBytes":50}}}""",
            "free-space" => """{"result":"success","arguments":{"size-bytes":12345}}""",
            _ => """{"result":"success","arguments":{}}""",
        });
        var client = new TransmissionClient(Base, "", "", stub);
        var store = new MainDataStore();
        var change = await client.SyncAsync(store);
        Assert.True(change.IsFullUpdate);
        Assert.Equal(TorrentState.Downloading, store.Torrents["h1"].State);
        Assert.Equal(["x"], store.Tags);
        Assert.Equal(["h1"], store.HashesByTrackerHost["t"]);
        Assert.Equal(12345, store.ServerState.FreeSpaceOnDisk);
        Assert.Equal(100 * 1024, store.ServerState.DownloadRateLimit);
        Assert.Equal(0.5, store.ServerState.GlobalRatio);

        var again = await client.SyncAsync(store);
        Assert.False(again.IsFullUpdate);
        Assert.Empty(again.Updated); // nothing changed between two identical answers
    }

    [Fact]
    public void PreferencesMapping()
    {
        var session = new JObject
        {
            ["download-dir"] = "/downloads/complete", ["start-added-torrents"] = true,
            ["speed-limit-down"] = 100, ["speed-limit-down-enabled"] = false,
            ["speed-limit-up"] = 250, ["speed-limit-up-enabled"] = true,
            ["alt-speed-down"] = 50, ["alt-speed-time-begin"] = 540, ["alt-speed-time-end"] = 1020,
            ["alt-speed-time-day"] = 62, ["download-queue-enabled"] = true, ["seed-queue-enabled"] = false,
            ["seedRatioLimit"] = 2, ["encryption"] = "required",
        };
        var p = TransmissionClient.MapPreferences(session, 1000);
        Assert.Equal(JsonValue.Of("/downloads/complete"), p["save_path"]);
        Assert.Equal(JsonValue.False, p["add_stopped_enabled"]);
        Assert.Equal(0, p["dl_limit"].AsInt64); // disabled limit reads as unlimited
        Assert.Equal(250_000, p["up_limit"].AsInt64);
        Assert.Equal(50_000, p["alt_dl_limit"].AsInt64);
        Assert.Equal(9, p["schedule_from_hour"].AsInt);
        Assert.Equal(17, p["schedule_to_hour"].AsInt);
        Assert.Equal(1, p["scheduler_days"].AsInt); // weekdays
        Assert.Equal(JsonValue.True, p["queueing_enabled"]);
        Assert.Equal(1, p["encryption"].AsInt);
        Assert.False(p.ContainsKey("max_active_torrents")); // keys Transmission lacks are absent, so the UI hides them

        var back = TransmissionClient.UnmapPreferences(new JObject
        {
            ["dl_limit"] = 2_000_000, ["up_limit"] = 0, ["scheduler_days"] = 9, ["schedule_from_min"] = 30,
            ["schedule_from_hour"] = 8, ["add_stopped_enabled"] = true,
        }, 1000);
        Assert.Equal(2000, back["speed-limit-down"].AsInt);
        Assert.Equal(JsonValue.True, back["speed-limit-down-enabled"]);
        Assert.Equal(JsonValue.False, back["speed-limit-up-enabled"]);
        Assert.False(back.ContainsKey("speed-limit-up")); // keep the stored value when switching the limit off
        Assert.Equal(1, back["alt-speed-time-day"].AsInt); // Sunday
        Assert.Equal(510, back["alt-speed-time-begin"].AsInt);
        Assert.Equal(JsonValue.False, back["start-added-torrents"]);
        Assert.False(back.ContainsKey("download-queue-enabled")); // queue flags are untouched unless the queue switch changed
        for (var days = 0; days <= 9; days++)
            Assert.Equal(days, TransmissionClient.SchedulerDays(TransmissionClient.Mask(days)));
    }

    [Fact]
    public void ReplaceReportsChanges()
    {
        var store = new MainDataStore();
        var empty = new Dictionary<string, HashSet<string>>();
        var a = new Torrent("a", new JObject { ["name"] = "A", ["progress"] = 0.5, ["state"] = "downloading" });
        store.Replace([a], ServerState.Empty, null, [], empty);
        var doneA = new Torrent("a", new JObject { ["name"] = "A", ["progress"] = 1, ["state"] = "uploading" });
        var b = new Torrent("b", new JObject { ["name"] = "B" });
        var change = store.Replace([doneA, b], ServerState.Empty, null, [], empty);
        Assert.Equal(["a"], change.Completed.Select(t => t.Hash));
        Assert.Equal(["b"], change.Added);
        var gone = store.Replace([b], ServerState.Empty, null, [], empty);
        Assert.Equal(["a"], gone.Removed);
    }
}

/// <summary>Read-only checks against real servers: QBIT_URL / QBIT_USER / QBIT_PASS and TR_URL / TR_USER / TR_PASS.</summary>
public class LiveServerTests
{
    private static string Env(string name, string fallback = "") => Environment.GetEnvironmentVariable(name) ?? fallback;

    [EnvFact("QBIT_URL")]
    public async Task QBittorrentVersionsAndSync()
    {
        var url = ServerConfig.NormalizedUrl(Env("QBIT_URL"))!;
        var client = new QBitClient(url, Env("QBIT_USER", "admin"), Env("QBIT_PASS"));
        Assert.StartsWith("v", await client.AppVersionAsync());
        Assert.True(await client.ApiVersionAsync() >= new ApiVersion(2, 0));

        var store = new MainDataStore();
        await client.SyncAsync(store);
        Assert.True(store.Rid > 0);
        Assert.False((await client.SyncAsync(store)).IsFullUpdate);

        if (store.Torrents.Values.FirstOrDefault() is { } t)
        {
            Assert.NotEmpty(await client.FilesAsync(t.Hash));
            await client.TrackersAsync(t.Hash);
            var props = await client.PropertiesAsync(t.Hash);
            Assert.Equal(props.PiecesTotal, (await client.PieceStatesAsync(t.Hash)).Count);
            var peers = new PeersStore(t.Hash);
            peers.Apply(await client.TorrentPeersAsync(t.Hash, 0));
            Assert.True(peers.Rid > 0);
        }
        Assert.Equal(BackendKind.QBittorrent, await BackendFactory.DetectAsync(url));
    }

    [EnvFact("TR_URL")]
    public async Task TransmissionSyncAndDetails()
    {
        var url = ServerConfig.NormalizedUrl(Env("TR_URL"))!;
        Assert.Equal(BackendKind.Transmission, await BackendFactory.DetectAsync(url));
        var client = new TransmissionClient(url, Env("TR_USER"), Env("TR_PASS"));
        var store = new MainDataStore();
        Assert.True((await client.SyncAsync(store)).IsFullUpdate);
        var t = store.Torrents.Values.First();
        Assert.NotEmpty(await client.FilesAsync(t.Hash));
        var props = await client.PropertiesAsync(t.Hash);
        Assert.Equal(props.PiecesTotal, (await client.PieceStatesAsync(t.Hash)).Count);
    }
}
