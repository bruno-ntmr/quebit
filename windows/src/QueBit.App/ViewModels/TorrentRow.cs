using QueBit.App.Support;
using QueBit.Core;

namespace QueBit.App.ViewModels;

/// <summary>
/// One grid row. Long-lived: a sync only pushes new values into it, and PropertyChanged fires only for the
/// fields that changed, so WPF re-renders just those cells. Display strings are computed here once per change,
/// not in converters on every layout pass.
/// </summary>
public sealed class TorrentRow : Observable
{
    public TorrentRow(Torrent t)
    {
        Hash = t.Hash;
        _torrent = t;
        Update(t);
    }

    public string Hash { get; }

    /// <summary>Passed the filter at the last view refresh (manual shaping).</summary>
    public bool InView { get; set; }

    private Torrent _torrent;
    public Torrent Torrent => _torrent;

    private string _name = "";
    public string Name { get => _name; private set => Set(ref _name, value); }

    private long _size = -1;
    public long Size { get => _size; private set { if (Set(ref _size, value)) SizeText = Fmt.Bytes(value); } }
    private string _sizeText = "";
    public string SizeText { get => _sizeText; private set => Set(ref _sizeText, value); }

    private double _progress = -1;
    public double Progress { get => _progress; private set { if (Set(ref _progress, value)) ProgressText = Fmt.Percent(value); } }
    private string _progressText = "";
    public string ProgressText { get => _progressText; private set => Set(ref _progressText, value); }

    private TorrentStateKind _stateKind = TorrentStateKind.Unknown;
    public TorrentStateKind StateKind { get => _stateKind; private set { if (Set(ref _stateKind, value)) StatusSortKey = Fmt.StatusSortKey(value); } }
    private int _statusSortKey;
    public int StatusSortKey { get => _statusSortKey; private set => Set(ref _statusSortKey, value); }
    private string _statusText = "";
    public string StatusText { get => _statusText; private set => Set(ref _statusText, value); }

    private long _downloadSpeed = -1;
    public long DownloadSpeed { get => _downloadSpeed; private set { if (Set(ref _downloadSpeed, value)) DownText = Fmt.Speed(value); } }
    private string _downText = "";
    public string DownText { get => _downText; private set => Set(ref _downText, value); }

    private long _uploadSpeed = -1;
    public long UploadSpeed { get => _uploadSpeed; private set { if (Set(ref _uploadSpeed, value)) UpText = Fmt.Speed(value); } }
    private string _upText = "";
    public string UpText { get => _upText; private set => Set(ref _upText, value); }

    private long _etaSortKey;
    public long EtaSortKey { get => _etaSortKey; private set => Set(ref _etaSortKey, value); }
    private string _etaText = "";
    public string EtaText { get => _etaText; private set => Set(ref _etaText, value); }

    private long _seedsSortKey = -1;
    public long SeedsSortKey { get => _seedsSortKey; private set => Set(ref _seedsSortKey, value); }
    private string _seedsText = "";
    public string SeedsText { get => _seedsText; private set => Set(ref _seedsText, value); }

    private long _peersSortKey = -1;
    public long PeersSortKey { get => _peersSortKey; private set => Set(ref _peersSortKey, value); }
    private string _peersText = "";
    public string PeersText { get => _peersText; private set => Set(ref _peersText, value); }

    private double _ratio = -2;
    public double Ratio { get => _ratio; private set { if (Set(ref _ratio, value)) RatioText = Fmt.Ratio(value); } }
    private string _ratioText = "";
    public string RatioText { get => _ratioText; private set => Set(ref _ratioText, value); }

    private string _category = "";
    public string Category { get => _category; private set => Set(ref _category, value); }

    private string _tagsText = "";
    public string TagsText { get => _tagsText; private set => Set(ref _tagsText, value); }

    private long _addedSortKey = -1;
    public long AddedSortKey { get => _addedSortKey; private set => Set(ref _addedSortKey, value); }
    private string _addedText = "";
    public string AddedText { get => _addedText; private set => Set(ref _addedText, value); }

    private long _completedSortKey = -1;
    public long CompletedSortKey { get => _completedSortKey; private set => Set(ref _completedSortKey, value); }
    private string _completedText = "";
    public string CompletedText { get => _completedText; private set => Set(ref _completedText, value); }

    private long _downloaded = -1;
    public long Downloaded { get => _downloaded; private set { if (Set(ref _downloaded, value)) DownloadedText = Fmt.Bytes(value); } }
    private string _downloadedText = "";
    public string DownloadedText { get => _downloadedText; private set => Set(ref _downloadedText, value); }

    private long _uploaded = -1;
    public long Uploaded { get => _uploaded; private set { if (Set(ref _uploaded, value)) UploadedText = Fmt.Bytes(value); } }
    private string _uploadedText = "";
    public string UploadedText { get => _uploadedText; private set => Set(ref _uploadedText, value); }

    /// <summary>Re-renders the date cells after the date format setting changes.</summary>
    public void ReformatDates()
    {
        AddedText = Fmt.ShortDate(_torrent.AddedOn);
        CompletedText = Fmt.ShortDate(_torrent.CompletedOn);
    }

    private string _savePath = "";
    public string SavePath { get => _savePath; private set => Set(ref _savePath, value); }

    private string _trackerHost = "";
    public string TrackerHost { get => _trackerHost; private set => Set(ref _trackerHost, value); }

    private long _queueSortKey;
    public long QueueSortKey { get => _queueSortKey; private set { if (Set(ref _queueSortKey, value)) QueueText = value == long.MaxValue ? "" : value.ToString(); } }
    private string _queueText = "";
    public string QueueText { get => _queueText; private set => Set(ref _queueText, value); }

    /// <summary>Bumped when anything the sidebar filter or search looks at changes; the view re-filters only those rows.</summary>
    private int _filterStamp;
    public int FilterStamp { get => _filterStamp; private set => Set(ref _filterStamp, value); }

    /// <summary>What screen readers announce for the row.</summary>
    public override string ToString() => $"{Name}, {StatusText}, {ProgressText}";

    /// <returns>true when something the sidebar filter or search looks at changed.</returns>
    public bool Update(Torrent t)
    {
        var old = _torrent;
        _torrent = t;
        Name = t.Name;
        Size = t.Size;
        Progress = t.Progress;
        StateKind = t.State.Kind;
        StatusText = Fmt.StateTitle(t.State);
        DownloadSpeed = t.DownloadSpeed;
        UploadSpeed = t.UploadSpeed;
        var showEta = t.State.IsDownloading && !t.State.IsStopped;
        EtaSortKey = showEta ? t.Eta ?? int.MaxValue : long.MaxValue;
        EtaText = showEta ? Fmt.Eta(t.Eta) : "";
        var seeds = ((long)t.ConnectedSeeds << 32) | (uint)Math.Max(t.TotalSeeds, 0);
        if (seeds != _seedsSortKey) { SeedsSortKey = seeds; SeedsText = Fmt.Peers(t.ConnectedSeeds, t.TotalSeeds); }
        var peers = ((long)t.ConnectedLeechers << 32) | (uint)Math.Max(t.TotalLeechers, 0);
        if (peers != _peersSortKey) { PeersSortKey = peers; PeersText = Fmt.Peers(t.ConnectedLeechers, t.TotalLeechers); }
        Ratio = t.Ratio;
        Category = t.Category;
        TagsText = string.Join(", ", t.Tags);
        var added = t.AddedOn?.ToUnixTimeSeconds() ?? long.MinValue;
        if (added != _addedSortKey) { AddedSortKey = added; AddedText = Fmt.ShortDate(t.AddedOn); }
        var completed = t.CompletedOn?.ToUnixTimeSeconds() ?? long.MinValue;
        if (completed != _completedSortKey) { CompletedSortKey = completed; CompletedText = Fmt.ShortDate(t.CompletedOn); }
        Downloaded = t.Downloaded;
        Uploaded = t.Uploaded;
        SavePath = t.SavePath;
        TrackerHost = t.TrackerHost ?? "";
        QueueSortKey = t.QueuePosition ?? long.MaxValue;

        if (!ReferenceEquals(old, t) && (old.State != t.State || old.Name != t.Name || old.Category != t.Category
                                         || !old.Tags.SequenceEqual(t.Tags) || old.IsActive != t.IsActive || old.Tracker != t.Tracker))
        {
            FilterStamp++;
            return true;
        }
        return false;
    }
}
