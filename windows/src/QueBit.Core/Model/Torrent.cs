namespace QueBit.Core;

/// <summary>
/// One torrent as seen in <c>sync/maindata</c>, projected from the merged raw dictionary.
/// Immutable; two torrents are equal when hash and raw data are equal.
/// </summary>
public sealed class Torrent : IEquatable<Torrent>
{
    public const int InfiniteEta = 8_640_000;

    public string Hash { get; }
    /// <summary>The merged raw dictionary this torrent was built from (never mutated).</summary>
    public JObject Raw { get; }

    public string Name { get; }
    public TorrentState State { get; }
    public string RawState { get; }
    /// <summary>Size of the <i>selected</i> files, in bytes.</summary>
    public long Size { get; }
    public long TotalSize { get; }
    /// <summary>0…1</summary>
    public double Progress { get; }
    public long Downloaded { get; }
    public long Uploaded { get; }
    public long AmountLeft { get; }
    public long DownloadSpeed { get; }
    public long UploadSpeed { get; }
    /// <summary>Seconds; null when qBittorrent reports infinity (8640000).</summary>
    public int? Eta { get; }
    public double Ratio { get; }
    public int ConnectedSeeds { get; }
    public int TotalSeeds { get; }
    public int ConnectedLeechers { get; }
    public int TotalLeechers { get; }
    public double Availability { get; }
    /// <summary>Queue position; null when queueing is off or the torrent is not queued.</summary>
    public int? QueuePosition { get; }
    public string Category { get; }
    public IReadOnlyList<string> Tags { get; }
    public string SavePath { get; }
    public string ContentPath { get; }
    public string DownloadPath { get; }
    public string Tracker { get; }
    public string MagnetUri { get; }
    public string Comment { get; }
    public DateTimeOffset? AddedOn { get; }
    public DateTimeOffset? CompletedOn { get; }
    public DateTimeOffset? LastActivity { get; }
    public DateTimeOffset? SeenComplete { get; }
    public double TimeActive { get; }
    public long DownloadLimit { get; }
    public long UploadLimit { get; }
    public bool SequentialDownload { get; }
    public bool FirstLastPiecePriority { get; }
    public bool ForceStart { get; }
    public bool SuperSeeding { get; }
    public bool AutoManaged { get; }
    public bool IsPrivate { get; }
    public bool HasMetadata { get; }

    public Torrent(string hash, JObject raw)
    {
        Hash = hash;
        Raw = raw;
        Name = raw.Get("name")?.AsString ?? hash;
        RawState = raw.Get("state")?.AsString ?? "";
        State = TorrentStates.Parse(RawState);
        Size = raw.Get("size")?.AsInt64 ?? 0;
        TotalSize = raw.Get("total_size")?.AsInt64 ?? Size;
        Progress = raw.Get("progress")?.AsDouble ?? 0;
        Downloaded = raw.Get("downloaded")?.AsInt64 ?? 0;
        Uploaded = raw.Get("uploaded")?.AsInt64 ?? 0;
        AmountLeft = raw.Get("amount_left")?.AsInt64 ?? 0;
        DownloadSpeed = raw.Get("dlspeed")?.AsInt64 ?? 0;
        UploadSpeed = raw.Get("upspeed")?.AsInt64 ?? 0;
        var rawEta = raw.Get("eta")?.AsInt ?? InfiniteEta;
        Eta = rawEta >= InfiniteEta || rawEta < 0 ? null : rawEta;
        Ratio = raw.Get("ratio")?.AsDouble ?? 0;
        ConnectedSeeds = raw.Get("num_seeds")?.AsInt ?? 0;
        TotalSeeds = raw.Get("num_complete")?.AsInt ?? 0;
        ConnectedLeechers = raw.Get("num_leechs")?.AsInt ?? 0;
        TotalLeechers = raw.Get("num_incomplete")?.AsInt ?? 0;
        Availability = raw.Get("availability")?.AsDouble ?? -1;
        var prio = raw.Get("priority")?.AsInt ?? 0;
        QueuePosition = prio > 0 ? prio : null;
        Category = raw.Get("category")?.AsString ?? "";
        Tags = (raw.Get("tags")?.AsString ?? "")
            .Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        SavePath = raw.Get("save_path")?.AsString ?? "";
        ContentPath = raw.Get("content_path")?.AsString ?? "";
        DownloadPath = raw.Get("download_path")?.AsString ?? "";
        Tracker = raw.Get("tracker")?.AsString ?? "";
        MagnetUri = raw.Get("magnet_uri")?.AsString ?? "";
        Comment = raw.Get("comment")?.AsString ?? "";
        AddedOn = Date(raw.Get("added_on"));
        CompletedOn = Date(raw.Get("completion_on"));
        LastActivity = Date(raw.Get("last_activity"));
        SeenComplete = Date(raw.Get("seen_complete"));
        TimeActive = raw.Get("time_active")?.AsDouble ?? 0;
        DownloadLimit = raw.Get("dl_limit")?.AsInt64 ?? 0;
        UploadLimit = raw.Get("up_limit")?.AsInt64 ?? 0;
        SequentialDownload = raw.Get("seq_dl")?.AsBool ?? false;
        FirstLastPiecePriority = raw.Get("f_l_piece_prio")?.AsBool ?? false;
        ForceStart = raw.Get("force_start")?.AsBool ?? false;
        SuperSeeding = raw.Get("super_seeding")?.AsBool ?? false;
        AutoManaged = raw.Get("auto_tmm")?.AsBool ?? false;
        IsPrivate = raw.Get("private")?.AsBool ?? false;
        HasMetadata = raw.Get("has_metadata")?.AsBool ?? true;
    }

    /// <summary>qBittorrent uses 0 or negative values for "never".</summary>
    private static DateTimeOffset? Date(JsonValue? v) =>
        v?.AsDouble is { } t && t > 0 && t < 253402300799 ? DateTimeOffset.FromUnixTimeMilliseconds((long)(t * 1000)) : null;

    /// <summary>Mirrors the WebUI "Active" filter.</summary>
    public bool IsActive => State == TorrentState.StalledDL
        ? UploadSpeed > 0
        : State is TorrentState.MetaDL or TorrentState.ForcedMetaDL or TorrentState.Downloading
            or TorrentState.ForcedDL or TorrentState.Uploading or TorrentState.ForcedUP;

    private string? _trackerHost;
    private bool _trackerHostResolved;

    public string? TrackerHost
    {
        get
        {
            if (!_trackerHostResolved)
            {
                _trackerHost = UrlHost(Tracker);
                _trackerHostResolved = true;
            }
            return _trackerHost;
        }
    }

    internal static string? UrlHost(string url) =>
        url.Length > 0 && Uri.TryCreate(url, UriKind.Absolute, out var u) && u.Host.Length > 0 ? u.Host : null;

    public bool Equals(Torrent? other) =>
        other is not null && (ReferenceEquals(this, other) || (Hash == other.Hash && JsonValue.ObjectEquals(Raw, other.Raw)));

    public override bool Equals(object? obj) => obj is Torrent t && Equals(t);
    public override int GetHashCode() => Hash.GetHashCode();
    public override string ToString() => $"{Name} ({Hash})";
}
