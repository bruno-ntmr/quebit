using System.Collections.ObjectModel;
using System.Globalization;
using System.IO;
using QueBit.App.Support;
using QueBit.Core;

namespace QueBit.App.ViewModels;

/// <summary>A .torrent file picked or dropped by the user.</summary>
public sealed class TorrentSource(string fileName, byte[] data, TorrentMetainfo? meta)
{
    public string FileName { get; } = fileName;
    public byte[] Data { get; } = data;
    public TorrentMetainfo? Meta { get; } = meta;
    public string Title => Meta?.Name ?? FileName;
    public string Subtitle => Meta is null
        ? L.T("Not a valid .torrent file")
        : L.F("{0} · {1} files", Fmt.Bytes(Meta.TotalSize), Meta.Files.Count.ToString("N0"));
    public bool IsValid => Meta is not null;
}

/// <summary>A file inside the torrent, with a "download it" check box.</summary>
public sealed class FileChoice(int index, string path, long size, Action changed) : Observable
{
    public int Index { get; } = index;
    public string Path { get; } = path;
    public long Size { get; } = size;
    public string SizeText { get; } = Fmt.Bytes(size);

    private bool _wanted = true;
    public bool Wanted { get => _wanted; set { if (Set(ref _wanted, value)) changed(); } }
}

public enum AddStage { Form, WaitingForMetadata, ChoosingFiles, MetadataTimeout }

public enum SeedingLimitMode { ServerDefault, Unlimited, Custom }

/// <summary>
/// "Add torrents": where to save, category, tags, options, and which files. For a single magnet link the torrent is
/// added first and the file list is offered once the server has fetched the metadata (as in the Mac app).
/// </summary>
public sealed class AddTorrentViewModel : Observable
{
    private readonly MainViewModel _main;
    private readonly ServerSession _session;
    private string? _pendingHash;
    private CancellationTokenSource? _waitCts;

    public AddTorrentViewModel(MainViewModel main, ServerSession session, IEnumerable<string> files, IEnumerable<string> links)
    {
        _main = main;
        _session = session;
        Caps = session.Capabilities;
        foreach (var f in files) AddFile(f);
        Links = string.Join(Environment.NewLine, links);
        Categories = ["", .. main.Categories];
        RecentPaths = [.. RecentFor(session.Id)];
        StartNow = !main.App.Settings.AddStopped;
        Rebuild();
    }

    public BackendCapabilities Caps { get; }
    public bool HasCategories => Caps.HasFlag(BackendCapabilities.Categories);
    public bool HasTags => Caps.HasFlag(BackendCapabilities.Tags);
    public bool HasLayout => Caps.HasFlag(BackendCapabilities.ContentLayout);
    public bool HasSequential => Caps.HasFlag(BackendCapabilities.SequentialDownload);
    public bool HasFirstLast => Caps.HasFlag(BackendCapabilities.FirstLastPiecePriority);
    public bool HasSkipCheck => Caps.HasFlag(BackendCapabilities.SkipHashCheck);
    public bool HasQueue => Caps.HasFlag(BackendCapabilities.Queue);
    public bool CanBrowseServer => Caps.HasFlag(BackendCapabilities.RemoteFolderBrowser);
    public bool IsQBittorrent => _session.Backend.Kind == BackendKind.QBittorrent;
    public string ServerName => _session.Name;

    public ObservableCollection<TorrentSource> Sources { get; } = [];
    public bool HasSources => Sources.Count > 0;

    private string _links = "";
    public string Links { get => _links; set { if (Set(ref _links, value)) { Raise(nameof(CanAdd)); Rebuild(); } } }
    public IReadOnlyList<string> LinkList => Links.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
        .Where(l => l.StartsWith("magnet:", StringComparison.OrdinalIgnoreCase) || l.StartsWith("http", StringComparison.OrdinalIgnoreCase)).ToList();

    public ObservableCollection<string> RecentPaths { get; }
    private string _savePath = "";
    public string SavePath { get => _savePath; set => Set(ref _savePath, value); }

    // MARK: Save path suggestions

    /// <summary>What the drop-down under the save path shows: matching recent paths, then the server's folders.</summary>
    public ObservableCollection<string> Suggestions { get; } = [];
    private bool _suggestionsOpen;
    public bool SuggestionsOpen { get => _suggestionsOpen; set => Set(ref _suggestionsOpen, value); }
    private readonly Dictionary<string, IReadOnlyList<string>> _folderCache = [];
    private CancellationTokenSource? _suggestCts;

    /// <summary>
    /// Updates <see cref="Suggestions"/> for what is typed: "/data/mo" lists the folders in /data starting with "mo"
    /// (one server request per folder, cached), "/data/" lists all of them. Recent paths that match come first.
    /// </summary>
    public async Task SuggestAsync(string text)
    {
        _suggestCts?.Cancel();
        var cts = _suggestCts = new CancellationTokenSource();
        var items = RecentPaths.Where(r => !r.Equals(text, StringComparison.OrdinalIgnoreCase)
                                           && r.StartsWith(text, StringComparison.OrdinalIgnoreCase)).ToList();
        var slash = text.LastIndexOf('/');
        if (CanBrowseServer && slash >= 0)
        {
            var parent = slash == 0 ? "/" : text[..slash];
            var prefix = text[(slash + 1)..];
            try
            {
                if (!_folderCache.TryGetValue(parent, out var folders))
                {
                    await Task.Delay(150, cts.Token); // typing fast: ask once, for the folder the user stops at
                    folders = await BrowseAsync(parent);
                    _folderCache[parent] = folders;
                }
                if (cts.IsCancellationRequested) return;
                foreach (var f in folders.Order(StringComparer.CurrentCultureIgnoreCase))
                {
                    var name = f.TrimEnd('/')[(f.TrimEnd('/').LastIndexOf('/') + 1)..];
                    if (name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) && !items.Contains(f)) items.Add(f);
                }
            }
            catch (OperationCanceledException) { return; }
            catch (Exception) { /* not a folder on the server (yet): only recent paths */ }
        }
        if (cts.IsCancellationRequested) return;
        Suggestions.Clear();
        foreach (var i in items.Take(200)) Suggestions.Add(i);
        SuggestionsOpen = Suggestions.Count > 0;
    }

    public void CloseSuggestions()
    {
        _suggestCts?.Cancel();
        SuggestionsOpen = false;
    }

    /// <summary>The server's folder ↔ folder on this PC mappings, when set up: Browse then uses Explorer.</summary>
    public ServerConfig Config => _session.Config;
    private string _defaultSavePath = "";
    public string DefaultSavePath { get => _defaultSavePath; private set => Set(ref _defaultSavePath, value); }

    public IReadOnlyList<string> Categories { get; }
    private string _category = "";
    public string Category { get => _category; set => Set(ref _category, value); }
    private string _tags = "";
    public string Tags { get => _tags; set => Set(ref _tags, value); }

    public IReadOnlyList<KeyValuePair<ContentLayout, string>> Layouts { get; } =
    [
        new(ContentLayout.Original, L.T("Original")),
        new(ContentLayout.Subfolder, L.T("Create subfolder")),
        new(ContentLayout.NoSubfolder, L.T("Don't create subfolder")),
    ];
    private ContentLayout _layout = ContentLayout.Original;
    public ContentLayout Layout { get => _layout; set => Set(ref _layout, value); }

    private bool _startNow = true;
    public bool StartNow { get => _startNow; set => Set(ref _startNow, value); }
    public bool Sequential { get; set; }
    public bool FirstLast { get; set; }
    public bool SkipChecking { get; set; }
    public bool TopOfQueue { get; set; }

    public IReadOnlyList<KeyValuePair<SeedingLimitMode, string>> SeedingModes { get; } =
    [
        new(SeedingLimitMode.ServerDefault, L.T("Server default")),
        new(SeedingLimitMode.Unlimited, L.T("Unlimited")),
        new(SeedingLimitMode.Custom, L.T("Custom")),
    ];
    private SeedingLimitMode _seedingMode = SeedingLimitMode.ServerDefault;
    public SeedingLimitMode SeedingMode
    {
        get => _seedingMode;
        set { if (Set(ref _seedingMode, value)) Raise(nameof(IsCustomSeeding)); }
    }
    public bool IsCustomSeeding => SeedingMode == SeedingLimitMode.Custom;

    private bool _limitRatio = true;
    public bool LimitRatio { get => _limitRatio; set => Set(ref _limitRatio, value); }
    private string _ratioText = "2";
    public string RatioText { get => _ratioText; set => Set(ref _ratioText, value); }

    private bool _limitSeedingTime;
    public bool LimitSeedingTime { get => _limitSeedingTime; set => Set(ref _limitSeedingTime, value); }
    private string _seedingTimeText = "1440";
    public string SeedingTimeText { get => _seedingTimeText; set => Set(ref _seedingTimeText, value); }

    private bool _limitInactiveTime;
    public bool LimitInactiveTime { get => _limitInactiveTime; set => Set(ref _limitInactiveTime, value); }
    private string _inactiveTimeText = "60";
    public string InactiveTimeText { get => _inactiveTimeText; set => Set(ref _inactiveTimeText, value); }

    private bool _chooseMagnetFiles = true;
    public bool ChooseMagnetFiles { get => _chooseMagnetFiles; set => Set(ref _chooseMagnetFiles, value); }

    // Files of a single .torrent (or of a magnet after its metadata arrived).
    public ObservableCollection<FileChoice> Files { get; } = [];
    public bool ShowFiles => Files.Count > 1;
    private string _filesSummary = "";
    public string FilesSummary { get => _filesSummary; private set => Set(ref _filesSummary, value); }

    /// <summary>The only source, when exactly one .torrent and no links: its files can be chosen before adding.</summary>
    private TorrentSource? Single => Sources.Count == 1 && LinkList.Count == 0 && Sources[0].IsValid ? Sources[0] : null;
    private string? SingleMagnetHash => Sources.Count == 0 && LinkList is [var link] ? MagnetLink.Parse(link)?.InfoHash : null;
    public bool IsSingleMagnet => SingleMagnetHash is not null;

    private AddStage _stage = AddStage.Form;
    public AddStage Stage
    {
        get => _stage;
        private set { if (Set(ref _stage, value)) { Raise(nameof(IsForm)); Raise(nameof(IsWaiting)); Raise(nameof(IsChoosing)); Raise(nameof(IsTimeout)); } }
    }
    public bool IsForm => Stage == AddStage.Form;
    public bool IsWaiting => Stage == AddStage.WaitingForMetadata;
    public bool IsChoosing => Stage == AddStage.ChoosingFiles;
    public bool IsTimeout => Stage == AddStage.MetadataTimeout;

    private bool _busy;
    public bool Busy { get => _busy; private set { if (Set(ref _busy, value)) Raise(nameof(CanAdd)); } }
    private string? _error;
    public string? Error { get => _error; private set => Set(ref _error, value); }

    public bool CanAdd => !Busy && (Sources.Any(s => s.IsValid) || LinkList.Count > 0);

    /// <summary>The window closes when this fires.</summary>
    public event Action? Done;

    public void AddFile(string path)
    {
        try
        {
            var data = File.ReadAllBytes(path);
            TorrentMetainfo? meta = null;
            try { meta = new TorrentMetainfo(data); } catch (BencodeException) { }
            if (Sources.Any(s => s.Meta?.InfoHashV1 is { } h && h == meta?.InfoHashV1)) return;
            Sources.Add(new TorrentSource(Path.GetFileName(path), data, meta));
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        Raise(nameof(HasSources));
        Raise(nameof(CanAdd));
        Rebuild();
    }

    public void RemoveSource(TorrentSource source)
    {
        Sources.Remove(source);
        Raise(nameof(HasSources));
        Raise(nameof(CanAdd));
        Rebuild();
    }

    /// <summary>Re-fills the file list when the set of sources changes.</summary>
    private void Rebuild()
    {
        Files.Clear();
        if (Single?.Meta is { } meta)
            foreach (var f in meta.Files) Files.Add(new FileChoice(f.Index, f.Path, f.Size, UpdateSummary));
        Raise(nameof(ShowFiles));
        Raise(nameof(IsSingleMagnet));
        UpdateSummary();
    }

    private void UpdateSummary()
    {
        var wanted = Files.Where(f => f.Wanted).ToList();
        FilesSummary = Files.Count == 0 ? "" : L.F("Will download {0} of {1} · {2} of {3} files",
            Fmt.Bytes(wanted.Sum(f => f.Size)), Fmt.Bytes(Files.Sum(f => f.Size)), wanted.Count.ToString("N0"), Files.Count.ToString("N0"));
    }

    public void SetAllFiles(bool wanted)
    {
        foreach (var f in Files) f.Wanted = wanted;
    }

    public async Task LoadDefaultsAsync()
    {
        try { DefaultSavePath = await _session.Backend.DefaultSavePathAsync(); }
        catch (Exception) { /* the field just stays empty */ }
    }

    public async Task<IReadOnlyList<string>> BrowseAsync(string path) => await _session.Backend.DirectoryContentAsync(path);

    // MARK: Adding

    public async Task AddAsync()
    {
        if (!CanAdd) return;
        Busy = true;
        Error = null;
        try
        {
            var backend = _session.Backend;
            var request = new AddTorrentRequest
            {
                Urls = [.. LinkList],
                Files = Sources.Where(s => s.IsValid).Select(s => new AddTorrentRequest.TorrentFileUpload(s.FileName, s.Data)).ToList(),
                SavePath = SavePath.Trim().Length > 0 ? SavePath.Trim() : null,
                Category = HasCategories && Category.Length > 0 ? Category : null,
                Tags = HasTags ? Tags.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList() : [],
                SequentialDownload = Sequential,
                FirstLastPiecePriority = FirstLast,
                SkipChecking = SkipChecking,
                AddToTopOfQueue = TopOfQueue,
                ContentLayout = HasLayout ? Layout : null,
            };
            ApplySeedingLimits(request);
            // Deselecting files needs the torrent to exist first: add stopped, set priorities, then start.
            var unwanted = Files.Where(f => !f.Wanted).Select(f => f.Index).ToList();
            var selectFiles = Single is not null && unwanted.Count > 0;
            request.StartStopped = !StartNow || selectFiles;
            var magnetHash = ChooseMagnetFiles ? SingleMagnetHash : null;
            if (magnetHash is not null)
            {
                // qBittorrent stops by itself once metadata arrives; Transmission only fetches it while running.
                request.StartStopped = false;
                if (backend.Kind == BackendKind.QBittorrent) request.StopCondition = "MetadataReceived";
            }

            await backend.AddAsync(request);
            if (request.SavePath is { } path) Remember(path);
            if (selectFiles && Single?.Meta is { } meta) await ApplyFileSelectionAsync(meta.InfoHashV1, unwanted, StartNow);
            _session.Kick();
            if (magnetHash is not null)
            {
                await WaitForMetadataAsync(magnetHash);
                return;
            }
            Done?.Invoke();
        }
        catch (Exception e) { Error = Fmt.ErrorMessage(e); }
        finally { Busy = false; }
    }

    private async Task ApplyFileSelectionAsync(string hash, IReadOnlyList<int> unwanted, bool start)
    {
        var backend = _session.Backend;
        for (var i = 0; i < 20; i++) // the server usually knows the torrent at once
        {
            try { if ((await backend.FilesAsync(hash)).Count > 0) break; } catch (QBitException) { }
            await Task.Delay(250);
        }
        await backend.SetFilePriorityAsync(hash, unwanted, FilePriority.DoNotDownload);
        if (start) await backend.StartAsync([hash]);
    }

    private async Task WaitForMetadataAsync(string hash)
    {
        _pendingHash = hash;
        Stage = AddStage.WaitingForMetadata;
        _waitCts = new CancellationTokenSource(TimeSpan.FromMinutes(3));
        var backend = _session.Backend;
        try
        {
            while (!_waitCts.IsCancellationRequested)
            {
                IReadOnlyList<TorrentFile> list = [];
                try { list = await backend.FilesAsync(hash, _waitCts.Token); } catch (QBitException) { }
                if (list.Count > 0)
                {
                    // Transmission starts downloading right away: hold it while the user decides.
                    if (backend.Kind != BackendKind.QBittorrent) await backend.StopAsync([hash]);
                    Files.Clear();
                    foreach (var f in list) Files.Add(new FileChoice(f.Index, f.Name, f.Size, UpdateSummary));
                    Raise(nameof(ShowFiles));
                    UpdateSummary();
                    Stage = AddStage.ChoosingFiles;
                    return;
                }
                await Task.Delay(1000, _waitCts.Token);
            }
        }
        catch (OperationCanceledException) { }
        if (Stage == AddStage.WaitingForMetadata)
        {
            if (backend.Kind == BackendKind.QBittorrent && StartNow) { try { await backend.StartAsync([hash]); } catch (QBitException) { } }
            Stage = AddStage.MetadataTimeout;
        }
    }

    /// <summary>"Download all" while still waiting, or "Add" after choosing files of a magnet.</summary>
    public async Task FinishMagnetAsync(bool allFiles)
    {
        if (_pendingHash is not { } hash) { Done?.Invoke(); return; }
        _waitCts?.Cancel();
        Busy = true;
        try
        {
            var backend = _session.Backend;
            var unwanted = allFiles ? [] : Files.Where(f => !f.Wanted).Select(f => f.Index).ToList();
            if (unwanted.Count > 0) await backend.SetFilePriorityAsync(hash, unwanted, FilePriority.DoNotDownload);
            // qBittorrent: the stop condition may not have fired yet — start clears it.
            if (StartNow) await backend.StartAsync([hash]); else await backend.StopAsync([hash]);
            _session.Kick();
            Done?.Invoke();
        }
        catch (Exception e) { Error = Fmt.ErrorMessage(e); }
        finally { Busy = false; }
    }

    public async Task RemovePendingAsync()
    {
        _waitCts?.Cancel();
        if (_pendingHash is { } hash)
        {
            try { await _session.Backend.DeleteAsync([hash], deleteFiles: true); } catch (QBitException) { }
            _session.Kick();
        }
        Done?.Invoke();
    }

    private void ApplySeedingLimits(AddTorrentRequest request)
    {
        switch (SeedingMode)
        {
            case SeedingLimitMode.ServerDefault:
                return;
            case SeedingLimitMode.Unlimited:
                request.RatioLimit = ShareLimit<double>.Unlimited;
                request.SeedingTimeLimit = ShareLimit<int>.Unlimited;
                request.InactiveSeedingTimeLimit = ShareLimit<int>.Unlimited;
                return;
            case SeedingLimitMode.Custom:
                request.RatioLimit = LimitRatio && TryParseDouble(RatioText, out var ratio)
                    ? ShareLimit<double>.Custom(Math.Max(0, ratio))
                    : ShareLimit<double>.Unlimited;
                request.SeedingTimeLimit = LimitSeedingTime && int.TryParse(SeedingTimeText.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var mins)
                    ? ShareLimit<int>.Custom(Math.Max(0, mins))
                    : ShareLimit<int>.Unlimited;
                request.InactiveSeedingTimeLimit = LimitInactiveTime && int.TryParse(InactiveTimeText.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var idle)
                    ? ShareLimit<int>.Custom(Math.Max(0, idle))
                    : ShareLimit<int>.Unlimited;
                return;
        }
    }

    private static bool TryParseDouble(string text, out double value)
    {
        var s = text.Trim();
        return double.TryParse(s, NumberStyles.Float, CultureInfo.CurrentCulture, out value)
            || double.TryParse(s.Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out value);
    }

    // MARK: Recent save paths (per server)

    private List<string> RecentFor(Guid server) => _main.App.Settings.RecentSavePaths.GetValueOrDefault(server.ToString()) ?? [];

    private void Remember(string path)
    {
        var list = RecentFor(_session.Id);
        list.Remove(path);
        list.Insert(0, path);
        if (list.Count > 8) list.RemoveRange(8, list.Count - 8);
        _main.App.Settings.RecentSavePaths[_session.Id.ToString()] = list;
    }
}
