using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Windows.Data;
using QueBit.App.Perf;
using QueBit.App.Support;
using QueBit.Core;

namespace QueBit.App.ViewModels;

public enum SidebarItemKind { Header, Filter, Search }

public sealed class SidebarItem : Observable
{
    public SidebarItemKind Kind { get; init; } = SidebarItemKind.Filter;
    public required string Title { get; init; }
    public string Icon { get; init; } = "Circle24";
    /// <summary>Icon colour family (Mac app's AppSymbol tints): All, Download, Seed, Completed, Stopped, Active, Inactive,
    /// Stalled, Checking, Moving, Error, Category, Tag, Tracker.</summary>
    public string Tone { get; init; } = "Inactive";
    public SidebarFilter? Filter { get; init; }
    public bool HideWhenEmpty { get; init; }

    private int _count;
    public int Count { get => _count; set { if (Set(ref _count, value)) { Raise(nameof(CountText)); Raise(nameof(IsVisible)); } } }
    public string CountText => Kind == SidebarItemKind.Header ? "" : Count.ToString("N0");
    public bool IsVisible => (!HideWhenEmpty || Count > 0) && !FilteredOut;
    public bool IsHeader => Kind == SidebarItemKind.Header;
    /// <summary>The filter field above a long tracker list.</summary>
    public bool IsSearch => Kind == SidebarItemKind.Search;
    private bool _filteredOut;
    /// <summary>Hidden by the tracker filter field.</summary>
    public bool FilteredOut { get => _filteredOut; set { if (Set(ref _filteredOut, value)) Raise(nameof(IsVisible)); } }
    /// <summary>What screen readers announce.</summary>
    public override string ToString() => IsHeader ? Title : $"{Title}, {CountText}";
}

/// <summary>Sort column ids are the DataGrid columns' SortMemberPath values.</summary>
public static class RowSort
{
    public static readonly Dictionary<string, Comparison<TorrentRow>> Comparers = new()
    {
        ["Name"] = (a, b) => NameCompare(a, b),
        ["Size"] = (a, b) => a.Size.CompareTo(b.Size),
        ["Progress"] = (a, b) => a.Progress.CompareTo(b.Progress),
        ["StatusSortKey"] = (a, b) => a.StatusSortKey.CompareTo(b.StatusSortKey),
        ["DownloadSpeed"] = (a, b) => a.DownloadSpeed.CompareTo(b.DownloadSpeed),
        ["UploadSpeed"] = (a, b) => a.UploadSpeed.CompareTo(b.UploadSpeed),
        ["EtaSortKey"] = (a, b) => a.EtaSortKey.CompareTo(b.EtaSortKey),
        ["SeedsSortKey"] = (a, b) => a.SeedsSortKey.CompareTo(b.SeedsSortKey),
        ["PeersSortKey"] = (a, b) => a.PeersSortKey.CompareTo(b.PeersSortKey),
        ["Ratio"] = (a, b) => a.Ratio.CompareTo(b.Ratio),
        ["Downloaded"] = (a, b) => a.Downloaded.CompareTo(b.Downloaded),
        ["Uploaded"] = (a, b) => a.Uploaded.CompareTo(b.Uploaded),
        ["Category"] = (a, b) => string.Compare(a.Category, b.Category, StringComparison.CurrentCultureIgnoreCase),
        ["TagsText"] = (a, b) => string.Compare(a.TagsText, b.TagsText, StringComparison.CurrentCultureIgnoreCase),
        ["AddedSortKey"] = (a, b) => a.AddedSortKey.CompareTo(b.AddedSortKey),
        ["CompletedSortKey"] = (a, b) => a.CompletedSortKey.CompareTo(b.CompletedSortKey),
        ["SavePath"] = (a, b) => string.Compare(a.SavePath, b.SavePath, StringComparison.CurrentCultureIgnoreCase),
        ["TrackerHost"] = (a, b) => string.Compare(a.TrackerHost, b.TrackerHost, StringComparison.OrdinalIgnoreCase),
        ["QueueSortKey"] = (a, b) => a.QueueSortKey.CompareTo(b.QueueSortKey),
    };

    private static int NameCompare(TorrentRow a, TorrentRow b)
    {
        var c = string.Compare(a.Name, b.Name, StringComparison.CurrentCultureIgnoreCase);
        return c != 0 ? c : string.CompareOrdinal(a.Hash, b.Hash);
    }

    /// <summary>Ties are broken by name and hash, so equal rows (100 %, "Seeding") never reshuffle on refresh.</summary>
    public sealed class Comparer(string key, ListSortDirection direction) : System.Collections.IComparer
    {
        private readonly Comparison<TorrentRow> _primary = Comparers.GetValueOrDefault(key) ?? Comparers["Name"];
        private readonly int _sign = direction == ListSortDirection.Ascending ? 1 : -1;

        public int Compare(object? x, object? y)
        {
            var a = (TorrentRow)x!;
            var b = (TorrentRow)y!;
            var c = _primary(a, b);
            return c != 0 ? _sign * c : NameCompare(a, b);
        }
    }
}

public sealed class MainViewModel : Observable
{
    private readonly Dictionary<string, TorrentRow> _rowsByHash = [];
    private IReadOnlyDictionary<string, HashSet<string>> _trackerIndex = new Dictionary<string, HashSet<string>>();
    private string[] _searchWords = [];
    private readonly bool _liveShaping;
    private string _sortKey;
    private ListSortDirection _sortDirection;

    /// <param name="liveShaping">true: WPF live sorting/filtering re-positions each changed row;
    /// false: the view is re-sorted / re-filtered once per sync, only when the order or a filter input changed.</param>
    public MainViewModel(AppModel app, PerfMonitor perf, bool liveShaping = false)
    {
        App = app;
        Perf = perf;
        _liveShaping = liveShaping;
        _sortKey = RowSort.Comparers.ContainsKey(app.Settings.SortKey) ? app.Settings.SortKey : "AddedSortKey";
        _sortDirection = app.Settings.SortDescending ? ListSortDirection.Descending : ListSortDirection.Ascending;
        Rows = [];
        View = MakeView(Rows);
        Fmt.DatesChanged += () => { foreach (var row in Rows) row.ReformatDates(); };
        BuildSidebar([], [], new Dictionary<string, HashSet<string>>());
        _selectedSidebarItem = Sidebar.First(i => i.Filter == SidebarFilter.All);
        Details = new DetailsViewModel(this);

        app.Synced += (session, r) =>
        {
            RecordSpeed(session, r.ServerState);
            if (session == ActiveSession) Apply(r);
        };
        app.SessionReplaced += item => { if (item == SelectedServer) ShowServer(item); };
        app.Servers.CollectionChanged += (_, _) =>
        {
            Raise(nameof(HasServers));
            if (SelectedServer is null || !app.Servers.Contains(SelectedServer)) SelectedServer = app.Servers.FirstOrDefault();
        };
        foreach (var item in app.Servers) item.PropertyChanged += OnServerItemChanged;
        app.Servers.CollectionChanged += (_, e) =>
        {
            foreach (ServerItem item in e.NewItems ?? Array.Empty<ServerItem>()) item.PropertyChanged += OnServerItemChanged;
        };
        SelectedServer = app.Servers.FirstOrDefault(s => s.Id == app.Settings.SelectedServer) ?? app.Servers.FirstOrDefault();
    }

    public AppModel App { get; }
    public PerfMonitor Perf { get; }
    public DetailsViewModel Details { get; }
    public ObservableCollection<TorrentRow> Rows { get; private set; }
    public ObservableCollection<ServerItem> Servers => App.Servers;
    public bool HasServers => App.Servers.Count > 0;
    public bool IsDemo => App.IsDemo;

    private ListCollectionView _view = null!;
    public ListCollectionView View { get => _view; private set => Set(ref _view, value); }

    public ObservableCollection<SidebarItem> Sidebar { get; } = [];

    /// <summary>Category names of the shown server (for the Add dialog and "Set category").</summary>
    public IReadOnlyList<string> Categories { get; private set; } = [];
    public IReadOnlyList<string> Tags { get; private set; } = [];

    // MARK: Servers

    private ServerItem? _selectedServer;
    public ServerItem? SelectedServer
    {
        get => _selectedServer;
        set
        {
            if (!Set(ref _selectedServer, value)) return;
            ShowServer(value);
        }
    }

    public ServerSession? ActiveSession { get; private set; }

    private void ShowServer(ServerItem? item)
    {
        ActiveSession = item is null ? null : App.EnsureSession(item);
        if (item is not null && !App.IsDemo)
        {
            App.Settings.SelectedServer = item.Id;
        }
        ClearRows();
        if (ActiveSession?.Snapshot() is { } snapshot) Apply(snapshot);
        UpdateConnectionState();
        Raise(nameof(Title));
        Raise(nameof(ActiveSession));
        Raise(nameof(ServerVersionText));
        SpeedHistory = ActiveSession is { } a && _history.TryGetValue(a.Id, out var h) ? h.ToArray() : [];
        ActiveChanged?.Invoke();
    }

    /// <summary>The shown server changed (the details panel drops its torrent).</summary>
    public event Action? ActiveChanged;

    private void OnServerItemChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (sender == SelectedServer && e.PropertyName is nameof(ServerItem.Status) or nameof(ServerItem.Config)) UpdateConnectionState();
    }

    private void UpdateConnectionState()
    {
        var session = ActiveSession;
        ConnectionError = session?.Status == SessionStatus.Failed && session.LastError is { } e ? Fmt.ErrorMessage(e) : null;
        Loading = session is not null && !session.HasData;
        LoadingText = session?.Status == SessionStatus.Failed ? L.T("Can’t connect") : L.T("Connecting…");
        Raise(nameof(Title));
    }

    private void ClearRows()
    {
        _rowsByHash.Clear();
        Rows = [];
        View = MakeView(Rows);
        Raise(nameof(Rows));
        _sidebarShape = ([], [], []);
        BuildSidebar([], [], new Dictionary<string, HashSet<string>>());
        _selectedSidebarItem = Sidebar.First(i => i.Filter == SidebarFilter.All);
        Raise(nameof(SelectedSidebarItem));
        DownSpeed = UpSpeed = FreeSpace = "";
        AltSpeed = false;
        UpdateCountText();
    }

    // MARK: Server card (sidebar)

    private readonly Dictionary<Guid, List<(long Down, long Up)>> _history = [];

    private void RecordSpeed(ServerSession session, ServerState s)
    {
        if (!_history.TryGetValue(session.Id, out var list)) _history[session.Id] = list = [];
        list.Add((s.DownloadSpeed, s.UploadSpeed));
        if (list.Count > 120) list.RemoveRange(0, list.Count - 120);
        if (session == ActiveSession) SpeedHistory = list.ToArray();
    }

    private IReadOnlyList<(long Down, long Up)> _speedHistory = [];
    public IReadOnlyList<(long Down, long Up)> SpeedHistory { get => _speedHistory; private set => Set(ref _speedHistory, value); }

    public string ServerVersionText => ActiveSession is { Version.Length: > 0 } s ? $"{s.Backend.Kind.DisplayName()} {s.Version}" : "";

    private string _cardFooter = "";
    /// <summary>"3.4 TB free · ratio 0.79"</summary>
    public string CardFooter { get => _cardFooter; private set => Set(ref _cardFooter, value); }

    // MARK: Filter & search

    private SidebarItem? _selectedSidebarItem;
    public SidebarItem? SelectedSidebarItem
    {
        get => _selectedSidebarItem;
        set
        {
            if (value is { IsHeader: true } or { IsSearch: true }) return;
            if (Set(ref _selectedSidebarItem, value)) RefreshFilter();
        }
    }

    /// <summary>Tracker list filter: shows only trackers whose host contains it. The selected one always stays.</summary>
    public string TrackerQuery
    {
        get => _trackerQuery;
        set { if (Set(ref _trackerQuery, value)) { Raise(nameof(HasTrackerQuery)); ApplyTrackerQuery(); } }
    }
    public bool HasTrackerQuery => TrackerQuery.Length > 0;
    private string _trackerQuery = "";

    /// <summary>The filter field appears from this many trackers on.</summary>
    public const int TrackerSearchThreshold = 6;

    private void ApplyTrackerQuery()
    {
        var q = TrackerQuery.Trim();
        foreach (var item in Sidebar)
            if (item.Filter?.Kind == SidebarFilterKind.Tracker)
                item.FilteredOut = q.Length > 0 && item != SelectedSidebarItem && !item.Title.Contains(q, StringComparison.OrdinalIgnoreCase);
    }

    private string _search = "";
    public string Search
    {
        get => _search;
        set
        {
            if (!Set(ref _search, value)) return;
            _searchWords = TorrentSearch.Words(value);
            RefreshFilter();
        }
    }

    // Status bar
    private string _downSpeed = "";
    public string DownSpeed { get => _downSpeed; private set => Set(ref _downSpeed, value); }
    private string _upSpeed = "";
    public string UpSpeed { get => _upSpeed; private set => Set(ref _upSpeed, value); }
    private string _freeSpace = "";
    public string FreeSpace { get => _freeSpace; private set => Set(ref _freeSpace, value); }
    private string _countText = "";
    public string CountText { get => _countText; private set => Set(ref _countText, value); }
    /// <summary>Current global limits in bytes/s (0 = none), for the Limits menu.</summary>
    public long DownloadLimit { get; private set; }
    public long UploadLimit { get; private set; }
    private bool _altSpeed;
    public bool AltSpeed { get => _altSpeed; private set => Set(ref _altSpeed, value); }
    private string? _connectionError;
    public string? ConnectionError { get => _connectionError; private set { if (Set(ref _connectionError, value)) Raise(nameof(HasError)); } }
    public bool HasError => ConnectionError is not null;
    private bool _loading;
    public bool Loading { get => _loading; private set => Set(ref _loading, value); }
    private string _loadingText = "";
    public string LoadingText { get => _loadingText; private set => Set(ref _loadingText, value); }

    public string Title
    {
        get
        {
            var demo = App.IsDemo ? " · " + L.T("Demo") : "";
            if (ActiveSession is not { } s) return "QueBit" + demo;
            return s.Version.Length > 0 ? $"{s.Name} · {s.Backend.Kind.DisplayName()} {s.Version}{demo}" : s.Name + demo;
        }
    }

    private int _selectedCount;
    public int SelectedCount { get => _selectedCount; set { if (Set(ref _selectedCount, value)) UpdateCountText(); } }

    public string SortKey => _sortKey;
    public ListSortDirection SortDirection => _sortDirection;

    // MARK: View

    private ListCollectionView MakeView(ObservableCollection<TorrentRow> rows)
    {
        var view = new ListCollectionView(rows)
        {
            Filter = o => Matches((TorrentRow)o),
            CustomSort = new RowSort.Comparer(_sortKey, _sortDirection),
        };
        if (!_liveShaping) return view;
        view.IsLiveSorting = true;
        view.IsLiveFiltering = true;
        view.LiveSortingProperties.Add(_sortKey);
        view.LiveFilteringProperties.Add(nameof(TorrentRow.FilterStamp));
        return view;
    }

    public void SetSort(string key, ListSortDirection direction)
    {
        _sortKey = key;
        _sortDirection = direction;
        App.Settings.SortKey = key;
        App.Settings.SortDescending = direction == ListSortDirection.Descending;
        var sw = Stopwatch.StartNew();
        using (View.DeferRefresh())
        {
            if (_liveShaping)
            {
                View.LiveSortingProperties.Clear();
                View.LiveSortingProperties.Add(key);
            }
            View.CustomSort = new RowSort.Comparer(key, direction);
        }
        Perf.Record("sort", sw.Elapsed.TotalMilliseconds);
    }

    /// <summary>One pass over the visible rows: is the order still right after values changed?</summary>
    private bool IsViewSorted()
    {
        if (View.CustomSort is not System.Collections.IComparer comparer) return true;
        for (var i = 1; i < View.Count; i++)
            if (comparer.Compare(View.GetItemAt(i - 1), View.GetItemAt(i)) > 0) return false;
        return true;
    }

    /// <summary>Remembers which rows passed the filter at the last refresh.</summary>
    private void MarkInView()
    {
        foreach (var row in Rows) row.InView = false;
        foreach (TorrentRow row in View) row.InView = true;
    }

    private bool Matches(TorrentRow row)
    {
        var filter = SelectedSidebarItem?.Filter ?? SidebarFilter.All;
        return filter.Matches(row.Torrent, _trackerIndex) && TorrentSearch.NameMatches(row.Name, _searchWords);
    }

    private void RefreshFilter()
    {
        if (_view is null) return;
        var sw = Stopwatch.StartNew();
        View.Refresh();
        MarkInView();
        Perf.Record("filter", sw.Elapsed.TotalMilliseconds);
        UpdateCountText();
    }

    private void UpdateCountText()
    {
        var visible = View?.Count ?? 0;
        var total = Rows.Count;
        var text = visible == total ? L.Torrents(total) : L.F("{0} of {1}", visible.ToString("N0"), L.Torrents(total));
        if (SelectedCount > 1) text += " · " + L.F("{0} selected", SelectedCount.ToString("N0"));
        CountText = text;
    }

    public TorrentRow? Row(string hash) => _rowsByHash.GetValueOrDefault(hash);

    // MARK: Sync

    private void Apply(SyncResult r)
    {
        var sw = Stopwatch.StartNew();
        _trackerIndex = r.TrackerIndex;
        if (r.IsFullUpdate)
        {
            _rowsByHash.Clear();
            var rows = new List<TorrentRow>(r.Torrents.Count);
            foreach (var t in r.Torrents)
            {
                var row = new TorrentRow(t);
                _rowsByHash[t.Hash] = row;
                rows.Add(row);
            }
            Rows = new ObservableCollection<TorrentRow>(rows);
            View = MakeView(Rows);
            MarkInView();
            Raise(nameof(Rows));
            Raise(nameof(Title));
            Loading = false;
        }
        else
        {
            if (r.Removed.Count > 0)
            {
                foreach (var hash in r.Removed)
                    if (_rowsByHash.Remove(hash, out var row)) Rows.Remove(row);
            }
            var filterChanged = false;
            foreach (var t in r.Torrents)
            {
                // Re-filter only when a row actually enters or leaves the current filter, not on every state change.
                if (_rowsByHash.TryGetValue(t.Hash, out var row))
                {
                    if (row.Update(t) && !_liveShaping && row.InView != Matches(row)) filterChanged = true;
                }
                else
                {
                    row = new TorrentRow(t);
                    _rowsByHash[t.Hash] = row;
                    Rows.Add(row);
                }
            }
            if (!_liveShaping && (filterChanged || !IsViewSorted()))
            {
                var refresh = Stopwatch.StartNew();
                View.Refresh();
                MarkInView();
                Perf.Record("resort", refresh.Elapsed.TotalMilliseconds);
            }
        }

        var s = r.ServerState;
        DownSpeed = Fmt.Speed(s.DownloadSpeed, showZero: true);
        UpSpeed = Fmt.Speed(s.UploadSpeed, showZero: true);
        FreeSpace = s.FreeSpaceOnDisk > 0 ? L.F("{0} free", Fmt.Bytes(s.FreeSpaceOnDisk)) : "";
        AltSpeed = s.UseAltSpeedLimits;
        DownloadLimit = s.DownloadRateLimit;
        UploadLimit = s.UploadRateLimit;
        CardFooter = string.Join(" · ", new[]
        {
            s.FreeSpaceOnDisk > 0 ? L.F("{0} free", Fmt.Bytes(s.FreeSpaceOnDisk)) : "",
            L.F("ratio {0}", Fmt.Ratio(s.GlobalRatio)),
        }.Where(x => x.Length > 0));
        if (r.IsFullUpdate) Raise(nameof(ServerVersionText));
        UpdateSidebar(r);
        UpdateCountText();
        Details.OnSynced();
        Perf.Record(r.IsFullUpdate ? "apply-full" : "apply", sw.Elapsed.TotalMilliseconds);
        Perf.Record("sync", r.SyncMilliseconds);
        Perf.RowCount = Rows.Count;
        Perf.ChangedPerTick = r.Torrents.Count;
    }

    // MARK: Sidebar

    private (string[] Categories, string[] Tags, string[] Trackers) _sidebarShape = ([], [], []);

    private void UpdateSidebar(SyncResult r)
    {
        Categories = r.Categories;
        Tags = r.Tags;
        var trackers = r.TrackerIndex.Keys.Order(StringComparer.OrdinalIgnoreCase).ToArray();
        var shape = (r.Categories.ToArray(), r.Tags.ToArray(), trackers);
        if (!shape.Item1.SequenceEqual(_sidebarShape.Categories) || !shape.Item2.SequenceEqual(_sidebarShape.Tags)
            || !shape.trackers.SequenceEqual(_sidebarShape.Trackers))
        {
            var selected = SelectedSidebarItem?.Filter;
            BuildSidebar(shape.Item1, shape.Item2, r.TrackerIndex);
            _sidebarShape = shape;
            var again = Sidebar.FirstOrDefault(i => i.Filter == selected) ?? Sidebar.First(i => i.Filter == SidebarFilter.All);
            _selectedSidebarItem = again;
            Raise(nameof(SelectedSidebarItem));
        }
        foreach (var item in Sidebar)
            if (item.Filter is { } f) item.Count = r.Counts.GetValueOrDefault(f);
        if (SelectedSidebarItem?.Filter?.Kind == SidebarFilterKind.Tracker) View.Refresh();
    }

    private void BuildSidebar(string[] categories, string[] tags, IReadOnlyDictionary<string, HashSet<string>> trackers)
    {
        Sidebar.Clear();
        void Header(string title) => Sidebar.Add(new SidebarItem { Kind = SidebarItemKind.Header, Title = L.T(title) });
        void Add(string title, string icon, string tone, SidebarFilter f, bool hide = false) =>
            Sidebar.Add(new SidebarItem { Title = title, Icon = icon, Tone = tone, Filter = f, HideWhenEmpty = hide });

        Header("Status");
        Add(L.T("All"), "Grid24", "All", SidebarFilter.All);
        Add(L.T("Downloading"), "ArrowCircleDown24", "Download", SidebarFilter.OfStatus(StatusFilter.Downloading));
        Add(L.T("Seeding"), "ArrowCircleUp24", "Seed", SidebarFilter.OfStatus(StatusFilter.Seeding));
        Add(L.T("Completed"), "CheckmarkCircle24", "Completed", SidebarFilter.OfStatus(StatusFilter.Completed));
        Add(L.T("Stopped"), "RecordStop24", "Stopped", SidebarFilter.OfStatus(StatusFilter.Stopped));
        Add(L.T("Active"), "Flash24", "Active", SidebarFilter.OfStatus(StatusFilter.Active));
        Add(L.T("Inactive"), "WeatherMoon24", "Inactive", SidebarFilter.OfStatus(StatusFilter.Inactive));
        Add(L.T("Stalled"), "Hourglass24", "Stalled", SidebarFilter.OfStatus(StatusFilter.Stalled), hide: true);
        Add(L.T("Checking"), "ArrowSync24", "Checking", SidebarFilter.OfStatus(StatusFilter.Checking), hide: true);
        Add(L.T("Moving"), "ArrowForward24", "Moving", SidebarFilter.OfStatus(StatusFilter.Moving), hide: true);
        Add(L.T("Errored"), "Warning24", "Error", SidebarFilter.OfStatus(StatusFilter.Errored), hide: true);

        if (categories.Length > 0)
        {
            Header("Categories");
            Add(L.T("Uncategorized"), "Folder24", "Category", SidebarFilter.OfCategory(""), hide: true);
            foreach (var c in categories) Add(c, "Folder24", "Category", SidebarFilter.OfCategory(c));
        }
        if (tags.Length > 0)
        {
            Header("Tags");
            Add(L.T("Untagged"), "Tag24", "Tag", SidebarFilter.OfTag(""), hide: true);
            foreach (var t in tags) Add(t, "Tag24", "Tag", SidebarFilter.OfTag(t));
        }
        if (trackers.Count > 0)
        {
            Header("Trackers");
            if (trackers.Count >= TrackerSearchThreshold) Sidebar.Add(new SidebarItem { Kind = SidebarItemKind.Search, Title = L.T("Filter trackers") });
            foreach (var host in trackers.Keys.Order(StringComparer.OrdinalIgnoreCase)) Add(host, "Globe24", "Tracker", SidebarFilter.OfTracker(host));
        }
        ApplyTrackerQuery();
    }

    // MARK: Commands

    public async Task RunAsync(Func<ITorrentBackend, Task> action)
    {
        if (ActiveSession is not { } session) return;
        try
        {
            await action(session.Backend);
            session.Kick();
        }
        catch (Exception e)
        {
            ConnectionError = Fmt.ErrorMessage(e);
        }
    }
}
