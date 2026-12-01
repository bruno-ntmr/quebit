namespace QueBit.Core;

public enum ConnectionStatus { Connected, Firewalled, Disconnected }

/// <summary>Global transfer info from <c>sync/maindata</c> → <c>server_state</c>.</summary>
public sealed class ServerState
{
    public ConnectionStatus ConnectionStatus { get; }
    public long DownloadSpeed { get; }
    public long UploadSpeed { get; }
    public long DownloadRateLimit { get; }
    public long UploadRateLimit { get; }
    public long SessionDownloaded { get; }
    public long SessionUploaded { get; }
    public long AllTimeDownloaded { get; }
    public long AllTimeUploaded { get; }
    public double GlobalRatio { get; }
    public long FreeSpaceOnDisk { get; }
    public int DhtNodes { get; }
    public int TotalPeerConnections { get; }
    public bool UseAltSpeedLimits { get; }
    public bool Queueing { get; }
    /// <summary>Milliseconds suggested by the server for polling.</summary>
    public int RefreshInterval { get; }
    public bool UseSubcategories { get; }

    public ServerState(JObject r)
    {
        ConnectionStatus = (r.Get("connection_status")?.AsString ?? "") switch
        {
            "connected" => ConnectionStatus.Connected,
            "firewalled" => ConnectionStatus.Firewalled,
            _ => ConnectionStatus.Disconnected,
        };
        DownloadSpeed = r.Get("dl_info_speed")?.AsInt64 ?? 0;
        UploadSpeed = r.Get("up_info_speed")?.AsInt64 ?? 0;
        DownloadRateLimit = r.Get("dl_rate_limit")?.AsInt64 ?? 0;
        UploadRateLimit = r.Get("up_rate_limit")?.AsInt64 ?? 0;
        SessionDownloaded = r.Get("dl_info_data")?.AsInt64 ?? 0;
        SessionUploaded = r.Get("up_info_data")?.AsInt64 ?? 0;
        AllTimeDownloaded = r.Get("alltime_dl")?.AsInt64 ?? 0;
        AllTimeUploaded = r.Get("alltime_ul")?.AsInt64 ?? 0;
        GlobalRatio = r.Get("global_ratio")?.AsDouble ?? 0;
        FreeSpaceOnDisk = r.Get("free_space_on_disk")?.AsInt64 ?? 0;
        DhtNodes = r.Get("dht_nodes")?.AsInt ?? 0;
        TotalPeerConnections = r.Get("total_peer_connections")?.AsInt ?? 0;
        UseAltSpeedLimits = r.Get("use_alt_speed_limits")?.AsBool ?? false;
        Queueing = r.Get("queueing")?.AsBool ?? false;
        RefreshInterval = r.Get("refresh_interval")?.AsInt ?? 1500;
        UseSubcategories = r.Get("use_subcategories")?.AsBool ?? false;
    }

    public static readonly ServerState Empty = new([]);
}

public sealed record TorrentCategory(string Name, string SavePath)
{
    public TorrentCategory(string name, JObject r)
        : this(r.Get("name")?.AsString ?? name, r.Get("savePath")?.AsString ?? "") { }
}
