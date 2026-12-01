using System.Text.Json;

namespace QueBit.Core.Tests;

public class MainDataStoreTests
{
    [Fact]
    public void SnapshotRoundTrip()
    {
        var store = new MainDataStore();
        store.Apply(Fixtures.MainData("maindata_full"));
        var json = JsonSerializer.Serialize(store.ToSnapshot());
        var restored = new MainDataStore(JsonSerializer.Deserialize<MainDataStore.Snapshot>(json)!);
        Assert.Equal(0, restored.Rid); // first sync after restore must be a full update
        Assert.Equal(store.Torrents.Count, restored.Torrents.Count);
        Assert.Equal(store.Torrents["aaaa"].Name, restored.Torrents["aaaa"].Name);
        Assert.Equal(0.66, restored.Torrents["aaaa"].Progress);
        Assert.Equal(0, restored.Torrents["aaaa"].DownloadSpeed); // live speeds are not restored
        Assert.Equal(0, restored.ServerState.DownloadSpeed);
        Assert.Equal(store.Categories.Keys.Order(), restored.Categories.Keys.Order());
        Assert.Equal(store.Tags.Order(), restored.Tags.Order());

        // A full update on top of the restored list doesn't report completions.
        var change = restored.Apply(Fixtures.MainData("maindata_full"));
        Assert.True(change.IsFullUpdate);
        Assert.Empty(change.Completed);
    }

    [Fact]
    public void FullUpdateBuildsModels()
    {
        var store = new MainDataStore();
        var change = store.Apply(Fixtures.MainData("maindata_full"));

        Assert.True(change.IsFullUpdate);
        Assert.Equal(1, store.Rid);
        Assert.Equal(3, store.Torrents.Count);

        var u = store.Torrents["aaaa"];
        Assert.Equal("ubuntu-26.04-desktop-amd64.iso", u.Name);
        Assert.Equal(TorrentState.Downloading, u.State);
        Assert.Equal(0.66, u.Progress);
        Assert.Equal(120, u.Eta);
        Assert.Equal(["iso", "test"], u.Tags);
        Assert.Equal(1, u.QueuePosition);
        Assert.Null(u.CompletedOn);
        Assert.Equal("torrent.ubuntu.com", u.TrackerHost);

        var b = store.Torrents["bbbb"];
        Assert.Null(b.Eta); // 8640000 means infinity
        Assert.Null(b.QueuePosition);
        Assert.Equal(TorrentState.StalledUP, b.State);

        Assert.Equal(TorrentState.StoppedDL, store.Torrents["cccc"].State); // 4.x pausedDL maps to stoppedDL

        Assert.Equal(0.79, store.ServerState.GlobalRatio);
        Assert.Equal(1200, store.ServerState.DownloadSpeed);
        Assert.Equal(ConnectionStatus.Connected, store.ServerState.ConnectionStatus);
        Assert.Equal("/downloads/linux", store.Categories["Linux"].SavePath);
        Assert.Equal(["iso"], store.Tags);
        Assert.Equal(["aaaa", "bbbb"], store.HashesByTrackerHost["tracker.opentrackr.org"].Order());
    }

    [Fact]
    public void DeltaMergesPartialFields()
    {
        var store = new MainDataStore();
        store.Apply(Fixtures.MainData("maindata_full"));
        var before = store.Torrents["aaaa"];
        var change = store.Apply(Fixtures.MainData("maindata_delta"));

        Assert.False(change.IsFullUpdate);
        Assert.Equal(2, store.Rid);

        var u = store.Torrents["aaaa"];
        Assert.Equal("ubuntu-26.04-desktop-amd64.iso", u.Name); // unchanged fields are kept
        Assert.Equal("Linux", u.Category);
        Assert.Equal(1, u.Progress);
        Assert.Equal(TorrentState.StalledUP, u.State);
        Assert.NotNull(u.CompletedOn);
        Assert.Equal(0.66, before.Progress); // earlier snapshots never change

        Assert.Equal(["aaaa"], change.Completed.Select(t => t.Hash));
        Assert.Equal(["dddd"], change.Added);
        Assert.Equal(["cccc"], change.Removed);
        Assert.False(store.Torrents.ContainsKey("cccc"));
        Assert.Equal(TorrentState.MetaDL, store.Torrents["dddd"].State);
        Assert.False(store.Torrents["dddd"].HasMetadata);

        Assert.Equal(0, store.ServerState.DownloadSpeed);
        Assert.True(store.ServerState.UseAltSpeedLimits);
        Assert.Equal(297, store.ServerState.DhtNodes); // server_state is merged too

        Assert.Equal(["Linux", "Movies"], store.Categories.Keys.Order());
        Assert.Equal(["4k"], store.Tags);
        Assert.False(store.Trackers.ContainsKey("https://torrent.ubuntu.com/announce"));
    }

    [Fact]
    public void SecondFullUpdateDropsStaleTorrents()
    {
        var store = new MainDataStore();
        store.Apply(Fixtures.MainData("maindata_full"));
        var change = store.Apply(Fixtures.MainDataJson("""{"rid":9,"full_update":true,"torrents":{"bbbb":{"name":"B","state":"uploading","progress":1}}}"""));
        Assert.Equal(["bbbb"], store.Torrents.Keys);
        Assert.Equal(["aaaa", "cccc"], change.Removed.Order());
        Assert.Empty(change.Completed);
    }

    [Fact]
    public void ErroredTorrentIsReportedOnce()
    {
        var store = new MainDataStore();
        store.Apply(Fixtures.MainData("maindata_full"));
        var change = store.Apply(Fixtures.MainDataJson("""{"rid":2,"torrents":{"aaaa":{"state":"missingFiles"}}}"""));
        Assert.Equal(["aaaa"], change.Failed.Select(t => t.Hash));
        Assert.Empty(store.Apply(Fixtures.MainDataJson("""{"rid":3,"torrents":{"aaaa":{"dlspeed":0}}}""")).Failed);
    }

    [Fact]
    public void MissingRidIsADecodingError()
    {
        var e = Assert.Throws<QBitException>(() => Fixtures.MainDataJson("""{"torrents":{}}"""));
        Assert.Equal(QBitErrorKind.Decoding, e.Kind);
    }

    [Fact]
    public void PeersMerge()
    {
        var peers = new PeersStore("aaaa");
        peers.Apply(TorrentPeersResponse.From(JsonValue.Parse(
            """{"rid":1,"full_update":true,"peers":{"1.2.3.4:5000":{"ip":"1.2.3.4","port":5000,"client":"qBittorrent/5.1","progress":1,"dl_speed":100}}}""")));
        peers.Apply(TorrentPeersResponse.From(JsonValue.Parse("""{"rid":2,"peers":{"1.2.3.4:5000":{"dl_speed":50}},"peers_removed":[]}""")));
        var p = peers.Peers["1.2.3.4:5000"];
        Assert.Equal("qBittorrent/5.1", p.Client);
        Assert.Equal(50, p.DownloadSpeed);
        peers.Apply(TorrentPeersResponse.From(JsonValue.Parse("""{"rid":3,"peers_removed":["1.2.3.4:5000"]}""")));
        Assert.Empty(peers.Peers);
    }
}

public class FilterTests
{
    private readonly List<Torrent> _torrents;
    private readonly Dictionary<string, HashSet<string>> _index;

    public FilterTests()
    {
        var store = new MainDataStore();
        store.Apply(Fixtures.MainData("maindata_full"));
        _torrents = store.Torrents.Values.ToList();
        _index = store.HashesByTrackerHost;
    }

    private IEnumerable<string> Hashes(SidebarFilter f, string search = "") =>
        _torrents.Filtered(f, search, _index).Select(t => t.Hash).Order();

    [Fact]
    public void StatusGroups()
    {
        Assert.Equal(["aaaa", "bbbb", "cccc"], Hashes(SidebarFilter.OfStatus(StatusFilter.All)));
        // stopped downloads count as downloading, like qBittorrent
        Assert.Equal(["aaaa", "cccc"], Hashes(SidebarFilter.OfStatus(StatusFilter.Downloading)));
        Assert.Equal(["bbbb"], Hashes(SidebarFilter.OfStatus(StatusFilter.Seeding)));
        Assert.Equal(["bbbb"], Hashes(SidebarFilter.OfStatus(StatusFilter.Completed)));
        Assert.Equal(["cccc"], Hashes(SidebarFilter.OfStatus(StatusFilter.Stopped)));
        Assert.Equal(["aaaa"], Hashes(SidebarFilter.OfStatus(StatusFilter.Active)));
        Assert.Equal(["bbbb", "cccc"], Hashes(SidebarFilter.OfStatus(StatusFilter.Inactive)));
        Assert.Equal(["bbbb"], Hashes(SidebarFilter.OfStatus(StatusFilter.Stalled)));
        Assert.Empty(Hashes(SidebarFilter.OfStatus(StatusFilter.Errored)));
    }

    [Fact]
    public void CategoriesTagsTrackers()
    {
        Assert.Equal(["aaaa"], Hashes(SidebarFilter.OfCategory("Linux")));
        Assert.Equal(["bbbb", "cccc"], Hashes(SidebarFilter.OfCategory("")));
        Assert.Equal(["aaaa"], Hashes(SidebarFilter.OfTag("test")));
        Assert.Equal(["bbbb", "cccc"], Hashes(SidebarFilter.OfTag("")));
        Assert.Equal(["aaaa", "bbbb"], Hashes(SidebarFilter.OfTracker("tracker.opentrackr.org")));
    }

    [Fact]
    public void SearchIsCaseAndWordInsensitive()
    {
        Assert.Equal(["aaaa"], Hashes(SidebarFilter.All, "UBUNTU iso"));
        Assert.Equal(["bbbb"], Hashes(SidebarFilter.All, "bunny big"));
        Assert.Empty(Hashes(SidebarFilter.All, "nothing"));
    }

    [Fact]
    public void SearchIgnoresDiacritics()
    {
        Assert.True(TorrentSearch.NameMatches("Amélie (2001) 1080p", TorrentSearch.Words("amelie")));
        Assert.True(TorrentSearch.NameMatches("Ёлки", TorrentSearch.Words("ёлки")));
    }
}
