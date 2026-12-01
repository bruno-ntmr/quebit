using System.Collections.ObjectModel;
using System.Diagnostics;
using QueBit.App.Support;
using QueBit.Core;

namespace QueBit.App.ViewModels;

public enum InfoKind { Text, Path, Links }

public sealed class InfoLine(string label, InfoKind kind = InfoKind.Text) : Observable
{
    public string Label { get; } = label;
    /// <summary>Path: the value is a server folder, clickable when it maps to this PC. Links: URLs in it are clickable.</summary>
    public InfoKind Kind { get; } = kind;
    private string? _localPath;
    /// <summary>For <see cref="InfoKind.Path"/>: the same folder on this PC, when the server has file access set up.</summary>
    public string? LocalPath { get => _localPath; set { if (Set(ref _localPath, value)) Raise(nameof(CanOpen)); } }
    public bool CanOpen => LocalPath is not null;
    private string _value = "";
    public string Value { get => _value; set { if (Set(ref _value, value)) Raise(nameof(IsVisible)); } }
    public bool IsVisible => Value.Length > 0;
}

/// <summary>One of the big numbers at the top of the General tab.</summary>
public sealed class Tile : Observable
{
    private string _label = "";
    public string Label { get => _label; set => Set(ref _label, value); }
    private string _value = "";
    public string Value { get => _value; set => Set(ref _value, value); }
    /// <summary>"Download", "Seed" or "" — picks the value colour.</summary>
    private string _tone = "";
    public string Tone { get => _tone; set => Set(ref _tone, value); }
}

/// <summary>A file or folder in the Files tree. Folders sum their children; the check box covers the whole subtree.</summary>
public sealed class FileNode : Observable
{
    private readonly DetailsViewModel _owner;

    public FileNode(DetailsViewModel owner, string name, string path, bool isFolder)
    {
        _owner = owner;
        Name = name;
        Path = path;
        IsFolder = isFolder;
    }

    public string Name { get; }
    public string Path { get; }
    public bool IsFolder { get; }
    public ObservableCollection<FileNode> Children { get; } = [];
    public int Index { get; set; } = -1;

    private long _size;
    public long Size { get => _size; set { if (Set(ref _size, value)) Raise(nameof(SizeText)); } }
    public string SizeText => Fmt.Bytes(Size);

    private double _progress;
    public double Progress { get => _progress; set { if (Set(ref _progress, value)) Raise(nameof(ProgressText)); } }
    public string ProgressText => Fmt.Percent(Progress);

    private FilePriority _priority = FilePriority.Normal;
    public FilePriority Priority
    {
        get => _priority;
        set { if (Set(ref _priority, value)) { Raise(nameof(PriorityText)); Raise(nameof(Wanted)); } }
    }
    public string PriorityText => IsFolder ? "" : Priority switch
    {
        FilePriority.DoNotDownload => L.T("Don’t download"),
        FilePriority.High => L.T("High"),
        FilePriority.Maximum => L.T("Maximum"),
        _ => L.T("Normal"),
    };

    private bool? _folderWanted = true;

    /// <summary>File: priority != don't download. Folder: true / false / null (mixed). Setting it changes the server.</summary>
    public bool? Wanted
    {
        get => IsFolder ? _folderWanted : Priority != FilePriority.DoNotDownload;
        set
        {
            if (value is null) return;
            _ = _owner.SetWantedAsync(this, value.Value);
        }
    }

    public IEnumerable<FileNode> Files => IsFolder ? Children.SelectMany(c => c.Files) : [this];

    /// <summary>Folder totals from the files below.</summary>
    public void Aggregate()
    {
        if (!IsFolder) return;
        foreach (var c in Children) c.Aggregate();
        var files = Files.ToList();
        Size = files.Sum(f => f.Size);
        Progress = Size > 0 ? files.Sum(f => f.Size * f.Progress) / Size : 0;
        var wanted = files.Count(f => f.Priority != FilePriority.DoNotDownload);
        bool? folderWanted = wanted == files.Count ? true : wanted == 0 ? false : null;
        if (folderWanted != _folderWanted) { _folderWanted = folderWanted; Raise(nameof(Wanted)); }
    }

    public int Depth { get; init; }
    /// <summary>Left indent of the name column (tree level).</summary>
    public System.Windows.Thickness Indent => new(Depth * 18, 0, 0, 0);

    private bool _isExpanded;
    public bool IsExpanded
    {
        get => _isExpanded;
        set { if (Set(ref _isExpanded, value)) { Raise(nameof(Chevron)); _owner.RefreshVisibleFiles(); } }
    }
    public string Chevron => IsExpanded ? "ChevronDown16" : "ChevronRight16";
}

public sealed class TrackerRow(TorrentTracker t)
{
    public string Url { get; } = t.DisplayUrl;
    public string FullUrl { get; } = t.Url;
    public string StatusText { get; } = t.Status switch
    {
        TrackerStatus.Disabled => L.T("Disabled"),
        TrackerStatus.NotContacted => L.T("Not contacted"),
        TrackerStatus.Working => L.T("Working"),
        TrackerStatus.Updating => L.T("Updating"),
        TrackerStatus.NotWorking => L.T("Not working"),
        _ => L.T("Unknown"),
    };
    public TrackerStatus Status { get; } = t.Status;
    public string Seeds { get; } = t.IsPseudo ? "" : t.Seeds.ToString("N0");
    public string Peers { get; } = t.IsPseudo ? "" : t.Peers.ToString("N0");
    public string Downloaded { get; } = t.IsPseudo ? "" : t.Downloaded.ToString("N0");
    public string Message { get; } = t.Message;
}

public sealed class PeerRow(TorrentPeer p)
{
    public string Address { get; } = p.Port > 0 ? $"{p.Ip}:{p.Port}" : p.Ip;
    public string Client { get; } = p.Client;
    public string Country { get; } = p.CountryCode.ToUpperInvariant();
    public string Connection { get; } = p.Connection;
    public string Flags { get; } = p.Flags;
    public double Progress { get; } = p.Progress;
    public string ProgressText { get; } = Fmt.Percent(p.Progress);
    public long DownloadSpeed { get; } = p.DownloadSpeed;
    public string DownText { get; } = Fmt.Speed(p.DownloadSpeed);
    public string UpText { get; } = Fmt.Speed(p.UploadSpeed);
    public string Downloaded { get; } = p.Downloaded > 0 ? Fmt.Bytes(p.Downloaded) : "";
    public string Uploaded { get; } = p.Uploaded > 0 ? Fmt.Bytes(p.Uploaded) : "";
}

public enum DetailsTab { General, Files, Trackers, Peers }

/// <summary>
/// The bottom panel (Windows torrent-client tradition): details of the one selected torrent. Only the visible tab
/// is fetched, at most every two seconds, and a stale answer for a previous torrent is dropped.
/// </summary>
public sealed class DetailsViewModel : Observable
{
    private readonly MainViewModel _main;
    private readonly InfoLine[] _transfer, _speeds, _info;
    private TorrentProperties? _properties;
    private PeersStore? _peers;
    private CancellationTokenSource? _cts;
    private long _lastFetch;
    private bool _fetching;
    private string _filesShape = "";

    public DetailsViewModel(MainViewModel main)
    {
        _main = main;
        _transfer = [Line("Size"), Line("Downloaded"), Line("Uploaded"), Line("Ratio"), Line("Remaining"), Line("Availability"), Line("Time active")];
        _speeds = [Line("Download speed"), Line("Upload speed"), Line("Download limit"), Line("Upload limit"), Line("Seeds"), Line("Peers"),
                   Line("Connections"), Line("Wasted")];
        _info = [Line("Save path", InfoKind.Path), Line("Category"), Line("Tags"), Line("Added on"), Line("Completed on"), Line("Created on"),
                 Line("Created by"), Line("Comment", InfoKind.Links), Line("Hash")];
        Tiles = [new Tile(), new Tile(), new Tile(), new Tile()];
        main.ActiveChanged += () => Show(null);
    }

    private static InfoLine Line(string label, InfoKind kind = InfoKind.Text) => new(L.T(label), kind);

    public IReadOnlyList<InfoLine> TransferLines => _transfer;
    public IReadOnlyList<InfoLine> SpeedLines => _speeds;
    public IReadOnlyList<InfoLine> InfoLines => _info;
    public IReadOnlyList<Tile> Tiles { get; }

    private IReadOnlyList<PieceState>? _pieces;
    public IReadOnlyList<PieceState>? Pieces { get => _pieces; private set => Set(ref _pieces, value); }
    private string _piecesText = "";
    public string PiecesText { get => _piecesText; private set => Set(ref _piecesText, value); }
    private double _progress;
    public double Progress { get => _progress; private set => Set(ref _progress, value); }

    public ObservableCollection<FileNode> FileTree { get; } = [];
    /// <summary>The tree flattened to the rows on screen (expanded folders show their children).</summary>
    public ObservableCollection<FileNode> VisibleFiles { get; } = [];

    public void RefreshVisibleFiles()
    {
        var list = new List<FileNode>();
        void Walk(IEnumerable<FileNode> nodes)
        {
            foreach (var n in nodes.OrderBy(n => !n.IsFolder).ThenBy(n => n.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                list.Add(n);
                if (n.IsFolder && n.IsExpanded) Walk(n.Children);
            }
        }
        Walk(FileTree);
        if (list.SequenceEqual(VisibleFiles)) return;
        VisibleFiles.Clear();
        foreach (var n in list) VisibleFiles.Add(n);
    }
    public ObservableCollection<TrackerRow> Trackers { get; } = [];
    public ObservableCollection<PeerRow> Peers { get; } = [];

    private TorrentRow? _row;
    public TorrentRow? Row { get => _row; private set { if (Set(ref _row, value)) { Raise(nameof(HasTorrent)); Raise(nameof(Placeholder)); } } }
    public bool HasTorrent => Row is not null;

    private int _selectionCount;
    public string Placeholder => _selectionCount > 1
        ? L.F("{0} selected", _selectionCount.ToString("N0"))
        : L.T("Select a torrent to see its details.");

    private DetailsTab _tab = DetailsTab.General;
    public DetailsTab Tab
    {
        get => _tab;
        set
        {
            if (!Set(ref _tab, value)) return;
            _main.App.Settings.DetailsTab = value.ToString();
            _ = FetchAsync(force: true);
        }
    }

    private string _filesSummary = "";
    public string FilesSummary { get => _filesSummary; private set => Set(ref _filesSummary, value); }

    private string? _error;
    public string? Error { get => _error; private set => Set(ref _error, value); }

    /// <summary>Called by the window when the grid selection changes.</summary>
    public void Show(TorrentRow? row, int selectionCount = 1)
    {
        _selectionCount = selectionCount;
        Raise(nameof(Placeholder));
        if (row == Row) return;
        _cts?.Cancel();
        Row = row;
        _properties = null;
        _peers = row is null ? null : new PeersStore(row.Hash);
        Pieces = null;
        PiecesText = "";
        FileTree.Clear();
        VisibleFiles.Clear();
        _filesShape = "";
        Trackers.Clear();
        Peers.Clear();
        FilesSummary = "";
        Error = null;
        UpdateLines();
        if (row is not null) _ = FetchAsync(force: true);
    }

    /// <summary>After every sync of the shown server: numbers from the list, details from the server every 2 s.</summary>
    public void OnSynced()
    {
        if (Row is null) return;
        if (_main.Row(Row.Hash) is not { } current) { Show(null); return; }
        if (!ReferenceEquals(current, Row)) Row = current;
        UpdateLines();
        _ = FetchAsync(force: false);
    }

    private async Task FetchAsync(bool force)
    {
        if (Row is not { } row || _main.ActiveSession is not { } session) return;
        if (!force && (_fetching || Stopwatch.GetElapsedTime(_lastFetch).TotalSeconds < 2)) return;
        _fetching = true;
        _lastFetch = Stopwatch.GetTimestamp();
        _cts?.Cancel();
        var cts = _cts = new CancellationTokenSource();
        var backend = session.Backend;
        try
        {
            switch (Tab)
            {
                case DetailsTab.General:
                    var props = await backend.PropertiesAsync(row.Hash, cts.Token);
                    var pieces = await backend.PieceStatesAsync(row.Hash, cts.Token);
                    if (cts.IsCancellationRequested || row != Row) return;
                    _properties = props;
                    Pieces = pieces;
                    UpdateLines();
                    break;
                case DetailsTab.Files:
                    var files = await backend.FilesAsync(row.Hash, cts.Token);
                    if (cts.IsCancellationRequested || row != Row) return;
                    ApplyFiles(files);
                    break;
                case DetailsTab.Trackers:
                    var trackers = await backend.TrackersAsync(row.Hash, cts.Token);
                    if (cts.IsCancellationRequested || row != Row) return;
                    Replace(Trackers, trackers.Select(t => new TrackerRow(t)));
                    break;
                case DetailsTab.Peers:
                    var store = _peers ??= new PeersStore(row.Hash);
                    store.Apply(await backend.TorrentPeersAsync(row.Hash, store.Rid, cts.Token));
                    if (cts.IsCancellationRequested || row != Row) return;
                    Replace(Peers, store.Peers.Values.OrderByDescending(p => p.DownloadSpeed + p.UploadSpeed)
                                                     .ThenBy(p => p.Ip, StringComparer.Ordinal).Select(p => new PeerRow(p)));
                    break;
            }
            Error = null;
        }
        catch (OperationCanceledException) { }
        catch (Exception e) when (row == Row) { Error = Fmt.ErrorMessage(e); }
        finally { _fetching = false; }
    }

    /// <summary>Replaces the items in place when the count is unchanged, so a grid keeps its scroll position.</summary>
    private static void Replace<T>(ObservableCollection<T> target, IEnumerable<T> items)
    {
        var list = items.ToList();
        if (list.Count == target.Count)
        {
            for (var i = 0; i < list.Count; i++) target[i] = list[i];
            return;
        }
        target.Clear();
        foreach (var item in list) target.Add(item);
    }

    // MARK: Files tree

    /// <summary>Same files as before: update values in place (keeps expanded folders); otherwise rebuild the tree.</summary>
    private void ApplyFiles(IReadOnlyList<TorrentFile> files)
    {
        var shape = string.Join("\n", files.Select(f => f.Name));
        if (shape != _filesShape)
        {
            _filesShape = shape;
            FileTree.Clear();
            var folders = new Dictionary<string, FileNode>();
            FileNode? Folder(string path)
            {
                if (path.Length == 0) return null;
                if (folders.TryGetValue(path, out var existing)) return existing;
                var slash = path.LastIndexOf('/');
                var node = new FileNode(this, path[(slash + 1)..], path, isFolder: true) { Depth = path.Count(c => c == '/') };
                var parent = Folder(slash < 0 ? "" : path[..slash]);
                (parent?.Children ?? FileTree).Add(node);
                folders[path] = node;
                return node;
            }
            foreach (var f in files)
            {
                var slash = f.Name.LastIndexOf('/');
                var parent = Folder(slash < 0 ? "" : f.Name[..slash]);
                (parent?.Children ?? FileTree).Add(new FileNode(this, f.Name[(slash + 1)..], f.Name, isFolder: false)
                {
                    Index = f.Index, Depth = f.Name.Count(c => c == '/'),
                });
            }
            // A single top folder (multi-file torrents) starts expanded.
            if (FileTree is [{ IsFolder: true } top]) top.IsExpanded = true;
            RefreshVisibleFiles();
        }
        var byIndex = FileTree.SelectMany(n => n.Files).ToDictionary(n => n.Index);
        foreach (var f in files)
            if (byIndex.TryGetValue(f.Index, out var node))
            {
                node.Size = f.Size;
                node.Progress = f.Progress;
                node.Priority = f.Priority;
            }
        foreach (var n in FileTree) n.Aggregate();
        var wanted = files.Where(f => f.Priority != FilePriority.DoNotDownload).ToList();
        FilesSummary = L.F("{0} of {1} files · {2}", wanted.Count.ToString("N0"), files.Count.ToString("N0"), Fmt.Bytes(wanted.Sum(f => f.Size)));
    }

    public async Task SetWantedAsync(FileNode node, bool wanted)
    {
        var files = node.Files.ToList();
        await SetPriorityAsync(files, wanted ? FilePriority.Normal : FilePriority.DoNotDownload);
    }

    public async Task SetPriorityAsync(IReadOnlyList<FileNode> files, FilePriority priority)
    {
        if (Row is not { } row || files.Count == 0) return;
        foreach (var f in files) f.Priority = priority; // optimistic; the next fetch confirms
        foreach (var n in FileTree) n.Aggregate();
        await _main.RunAsync(b => b.SetFilePriorityAsync(row.Hash, files.Select(f => f.Index).ToList(), priority));
        await FetchAsync(force: true);
    }

    // MARK: General

    private void UpdateLines()
    {
        if (Row?.Torrent is not { } t)
        {
            foreach (var l in _transfer.Concat(_speeds).Concat(_info)) l.Value = "";
            foreach (var tile in Tiles) tile.Value = "";
            return;
        }
        var p = _properties;
        Progress = t.Progress;

        // Tiles: the four numbers people look for first (as on the Mac).
        var downloading = t.Progress < 1 && !t.State.IsStopped;
        SetTile(0, "Size", Fmt.Bytes(t.Size));
        if (downloading)
        {
            SetTile(1, "Remaining", Fmt.Eta(t.Eta));
            SetTile(2, "Download speed", Fmt.Speed(t.DownloadSpeed, showZero: true), "Download");
        }
        else
        {
            SetTile(1, "Uploaded", Fmt.Bytes(t.Uploaded));
            SetTile(2, "Upload speed", Fmt.Speed(t.UploadSpeed, showZero: true), "Seed");
        }
        SetTile(3, "Ratio", Fmt.Ratio(t.Ratio), t.Ratio >= 1 ? "Seed" : "");

        PiecesText = p is null || p.PiecesTotal == 0 ? Fmt.Percent(t.Progress)
            : L.F("{0} × {1} (have {2})", p.PiecesTotal.ToString("N0"), Fmt.Bytes(p.PieceSize), p.PiecesHave.ToString("N0"));

        Fill(_transfer,
            t.TotalSize != t.Size ? L.F("{0} (of {1})", Fmt.Bytes(t.Size), Fmt.Bytes(t.TotalSize)) : Fmt.Bytes(t.Size),
            Fmt.Bytes(t.Downloaded), Fmt.Bytes(t.Uploaded), Fmt.Ratio(t.Ratio),
            t.State.IsDownloading && !t.State.IsStopped ? Fmt.Eta(t.Eta) : "—",
            t.Availability >= 0 ? t.Availability.ToString("0.000") : "—",
            Fmt.Duration(t.TimeActive));
        Fill(_speeds,
            Fmt.Speed(t.DownloadSpeed, showZero: true), Fmt.Speed(t.UploadSpeed, showZero: true),
            Fmt.Limit(t.DownloadLimit), Fmt.Limit(t.UploadLimit),
            Fmt.Peers(t.ConnectedSeeds, t.TotalSeeds), Fmt.Peers(t.ConnectedLeechers, t.TotalLeechers),
            p is null ? "" : p.ConnectionsLimit > 0 ? $"{p.Connections} ({p.ConnectionsLimit})" : p.Connections.ToString(),
            p is null ? "" : Fmt.Bytes(p.TotalWasted));
        Fill(_info,
            t.SavePath, t.Category.Length > 0 ? t.Category : "—", t.Tags.Count > 0 ? string.Join(", ", t.Tags) : "—",
            Fmt.LongDate(t.AddedOn), Fmt.LongDate(t.CompletedOn), Fmt.LongDate(p?.CreationDate), p?.CreatedBy ?? "",
            p?.Comment is { Length: > 0 } c ? c : t.Comment, t.Hash);
        _info[0].LocalPath = _main.SelectedServer?.Config.LocalPathFor(t.SavePath);
    }

    private void SetTile(int i, string label, string value, string tone = "")
    {
        Tiles[i].Label = L.T(label);
        Tiles[i].Value = value;
        Tiles[i].Tone = tone;
    }

    private static void Fill(InfoLine[] lines, params string[] values)
    {
        for (var i = 0; i < lines.Length; i++) lines[i].Value = i < values.Length ? values[i] : "";
    }
}
