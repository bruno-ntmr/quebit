namespace QueBit.Core;

/// <summary>File priority values used by <c>torrents/filePrio</c>.</summary>
public enum FilePriority
{
    DoNotDownload = 0,
    Normal = 1,
    High = 6,
    Maximum = 7,
}

public static class FilePriorities
{
    /// <summary>qBittorrent may report intermediate values (2…5) set by other clients.</summary>
    public static FilePriority FromServer(int value) => value switch
    {
        < 1 => FilePriority.DoNotDownload,
        <= 5 => FilePriority.Normal,
        6 => FilePriority.High,
        _ => FilePriority.Maximum,
    };
}

/// <summary>Entry of <c>torrents/files</c>.</summary>
public sealed record TorrentFile(int Index, string Name, long Size, double Progress = 0,
                                 FilePriority Priority = FilePriority.Normal, double Availability = -1)
{
    /// <summary>Path inside the torrent, <c>/</c>-separated: <see cref="Name"/>.</summary>
    internal static TorrentFile From(JsonValue v)
    {
        var o = v.AsObject ?? throw QBitException.Decoding("file is not an object");
        return new TorrentFile(
            o.Get("index")?.AsInt ?? throw QBitException.Decoding("file without index"),
            o.Get("name")?.AsString ?? throw QBitException.Decoding("file without name"),
            o.Get("size")?.AsInt64 ?? throw QBitException.Decoding("file without size"),
            o.Get("progress")?.AsDouble ?? 0,
            FilePriorities.FromServer(o.Get("priority")?.AsInt ?? 1),
            o.Get("availability")?.AsDouble ?? -1);
    }
}

public enum TrackerStatus { Unknown = -1, Disabled = 0, NotContacted = 1, Working = 2, Updating = 3, NotWorking = 4 }

/// <summary>Entry of <c>torrents/trackers</c>.</summary>
public sealed record TorrentTracker(string Url, TrackerStatus Status, int Tier, int Peers, int Seeds, int Leeches,
                                    int Downloaded, string Message)
{
    /// <summary><c>** [DHT] **</c>, <c>** [PeX] **</c>, <c>** [LSD] **</c> pseudo-trackers.</summary>
    public bool IsPseudo => Url.StartsWith("** [", StringComparison.Ordinal);
    public string DisplayUrl => IsPseudo ? Url.Replace("** [", "").Replace("] **", "") : Url;

    internal static TorrentTracker From(JsonValue v)
    {
        var o = v.AsObject ?? throw QBitException.Decoding("tracker is not an object");
        var status = o.Get("status")?.AsInt ?? -1;
        return new TorrentTracker(
            o.Get("url")?.AsString ?? throw QBitException.Decoding("tracker without url"),
            Enum.IsDefined(typeof(TrackerStatus), status) ? (TrackerStatus)status : TrackerStatus.Unknown,
            // tier is an int in 5.x but was "" for pseudo-trackers in older versions
            o.Get("tier") is { Kind: JsonKind.Number } t ? t.AsInt ?? -1 : -1,
            Num(o, "num_peers"), Num(o, "num_seeds"), Num(o, "num_leeches"), Num(o, "num_downloaded"),
            o.Get("msg")?.AsString ?? "");
    }

    private static int Num(JObject o, string key) => o.Get(key) is { Kind: JsonKind.Number } n ? n.AsInt ?? 0 : 0;
}

/// <summary><c>torrents/properties</c> — fields not present in maindata.</summary>
public sealed record TorrentProperties(
    long PieceSize, int PiecesHave, int PiecesTotal, string CreatedBy, DateTimeOffset? CreationDate, string Comment,
    long TotalWasted, int Connections, int ConnectionsLimit, long DownloadSpeedAverage, long UploadSpeedAverage,
    double ShareRatio, int ReannounceIn)
{
    internal static TorrentProperties From(JsonValue v)
    {
        var o = v.AsObject ?? throw QBitException.Decoding("properties is not an object");
        var created = Number(o, "creation_date") ?? 0;
        return new TorrentProperties(
            (long)(Number(o, "piece_size") ?? 0), (int)(Number(o, "pieces_have") ?? 0), (int)(Number(o, "pieces_num") ?? 0),
            o.Get("created_by")?.AsString ?? "",
            created > 0 ? DateTimeOffset.FromUnixTimeSeconds((long)created) : null,
            o.Get("comment")?.AsString ?? "",
            (long)(Number(o, "total_wasted") ?? 0), (int)(Number(o, "nb_connections") ?? 0),
            (int)(Number(o, "nb_connections_limit") ?? 0), (long)(Number(o, "dl_speed_avg") ?? 0),
            (long)(Number(o, "up_speed_avg") ?? 0), Number(o, "share_ratio") ?? 0, (int)(Number(o, "reannounce") ?? 0));
    }

    private static double? Number(JObject o, string key) => o.Get(key) is { Kind: JsonKind.Number } n ? n.AsDouble : null;
}

/// <summary><c>torrents/pieceStates</c> value.</summary>
public enum PieceState { Missing = 0, Downloading = 1, Downloaded = 2 }

/// <summary>Peer from <c>sync/torrentPeers</c>.</summary>
public sealed class TorrentPeer
{
    /// <summary>"ip:port" key used by the server.</summary>
    public string Id { get; }
    public string Ip { get; }
    public int Port { get; }
    public string Client { get; }
    public string CountryCode { get; }
    public string Connection { get; }
    public string Flags { get; }
    public double Progress { get; }
    public long DownloadSpeed { get; }
    public long UploadSpeed { get; }
    public long Downloaded { get; }
    public long Uploaded { get; }
    public double Relevance { get; }

    public TorrentPeer(string id, JObject r)
    {
        Id = id;
        Ip = r.Get("ip")?.AsString ?? id;
        Port = r.Get("port")?.AsInt ?? 0;
        Client = r.Get("client")?.AsString ?? "";
        CountryCode = r.Get("country_code")?.AsString ?? "";
        Connection = r.Get("connection")?.AsString ?? "";
        Flags = r.Get("flags")?.AsString ?? "";
        Progress = r.Get("progress")?.AsDouble ?? 0;
        DownloadSpeed = r.Get("dl_speed")?.AsInt64 ?? 0;
        UploadSpeed = r.Get("up_speed")?.AsInt64 ?? 0;
        Downloaded = r.Get("downloaded")?.AsInt64 ?? 0;
        Uploaded = r.Get("uploaded")?.AsInt64 ?? 0;
        Relevance = r.Get("relevance")?.AsDouble ?? 0;
    }
}
