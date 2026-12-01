namespace QueBit.Core;

/// <summary>Which kind of server a connection talks to.</summary>
public enum BackendKind { QBittorrent, Transmission }

public static class BackendKinds
{
    public static string DisplayName(this BackendKind k) => k switch
    {
        BackendKind.QBittorrent => "qBittorrent",
        BackendKind.Transmission => "Transmission",
        _ => k.ToString(),
    };
}

/// <summary>
/// What a server supports beyond the basics (list, start/stop, delete, files, trackers, peers, limits).
/// The UI hides what the current server cannot do instead of failing later.
/// </summary>
[Flags]
public enum BackendCapabilities
{
    None = 0,
    Categories = 1 << 0,
    Tags = 1 << 1,
    Queue = 1 << 2,
    SequentialDownload = 1 << 3,
    FirstLastPiecePriority = 1 << 4,
    /// <summary>Browse folders on the server (qBittorrent <c>app/getDirectoryContent</c>).</summary>
    RemoteFolderBrowser = 1 << 5,
    /// <summary>Edit the server's own settings.</summary>
    ServerPreferences = 1 << 6,
    Rename = 1 << 7,
    ForceStart = 1 << 8,
    ContentLayout = 1 << 9,
    SkipHashCheck = 1 << 10,
    AddTrackers = 1 << 11,
    /// <summary>Distinct "maximum" file priority (Transmission has low / normal / high only).</summary>
    MaximumFilePriority = 1 << 12,
}

/// <summary>Queue moves shared by all backends.</summary>
public enum QueueMove { Top, Up, Down, Bottom }

/// <summary>
/// A torrent server connection. <see cref="QBitClient"/> and <see cref="TransmissionClient"/> implement it;
/// the app only talks to this interface. Backends map their wire formats into the shared models.
/// </summary>
public interface ITorrentBackend
{
    BackendKind Kind { get; }

    Task LoginAsync(CancellationToken ct = default);
    Task LogoutAsync();
    /// <summary>Server version for display, e.g. "v5.0.0" or "4.1.3".</summary>
    Task<string> ServerVersionAsync(CancellationToken ct = default);
    /// <summary>Known after the first successful request (may depend on the server version).</summary>
    Task<BackendCapabilities> CapabilitiesAsync(CancellationToken ct = default);

    /// <summary>One polling step: fetches, then updates <paramref name="store"/> in place. On failure the store is untouched.</summary>
    Task<MainDataChange> SyncAsync(MainDataStore store, CancellationToken ct = default);

    // Details
    Task<IReadOnlyList<TorrentFile>> FilesAsync(string hash, CancellationToken ct = default);
    Task<IReadOnlyList<TorrentTracker>> TrackersAsync(string hash, CancellationToken ct = default);
    Task<TorrentProperties> PropertiesAsync(string hash, CancellationToken ct = default);
    Task<IReadOnlyList<PieceState>> PieceStatesAsync(string hash, CancellationToken ct = default);
    Task<TorrentPeersResponse> TorrentPeersAsync(string hash, int rid, CancellationToken ct = default);

    // Torrent commands
    Task StartAsync(IReadOnlyList<string> hashes, CancellationToken ct = default);
    Task StopAsync(IReadOnlyList<string> hashes, CancellationToken ct = default);
    Task SetForceStartAsync(IReadOnlyList<string> hashes, bool value, CancellationToken ct = default);
    Task DeleteAsync(IReadOnlyList<string> hashes, bool deleteFiles, CancellationToken ct = default);
    Task RecheckAsync(IReadOnlyList<string> hashes, CancellationToken ct = default);
    Task ReannounceAsync(IReadOnlyList<string> hashes, CancellationToken ct = default);
    Task MoveInQueueAsync(IReadOnlyList<string> hashes, QueueMove move, CancellationToken ct = default);
    Task SetLocationAsync(IReadOnlyList<string> hashes, string location, CancellationToken ct = default);
    Task RenameAsync(string hash, string name, CancellationToken ct = default);
    Task SetCategoryAsync(IReadOnlyList<string> hashes, string category, CancellationToken ct = default);
    Task CreateCategoryAsync(string name, string savePath = "", CancellationToken ct = default);
    Task AddTagsAsync(IReadOnlyList<string> hashes, IReadOnlyList<string> tags, CancellationToken ct = default);
    Task RemoveTagsAsync(IReadOnlyList<string> hashes, IReadOnlyList<string> tags, CancellationToken ct = default);
    Task CreateTagsAsync(IReadOnlyList<string> tags, CancellationToken ct = default);
    Task SetDownloadLimitAsync(IReadOnlyList<string> hashes, long bytesPerSecond, CancellationToken ct = default);
    Task SetUploadLimitAsync(IReadOnlyList<string> hashes, long bytesPerSecond, CancellationToken ct = default);
    Task ToggleSequentialDownloadAsync(IReadOnlyList<string> hashes, CancellationToken ct = default);
    Task ToggleFirstLastPiecePriorityAsync(IReadOnlyList<string> hashes, CancellationToken ct = default);
    Task SetFilePriorityAsync(string hash, IReadOnlyList<int> fileIndexes, FilePriority priority, CancellationToken ct = default);
    Task AddAsync(AddTorrentRequest request, CancellationToken ct = default);

    // Server
    Task SetGlobalDownloadLimitAsync(long bytesPerSecond, CancellationToken ct = default);
    Task SetGlobalUploadLimitAsync(long bytesPerSecond, CancellationToken ct = default);
    Task ToggleAltSpeedLimitsAsync(CancellationToken ct = default);
    Task<string> DefaultSavePathAsync(CancellationToken ct = default);
    Task<IReadOnlyList<string>> DirectoryContentAsync(string path, CancellationToken ct = default);
    Task<JObject> PreferencesAsync(CancellationToken ct = default);
    Task SetPreferencesAsync(JObject prefs, CancellationToken ct = default);
}

public static class BackendFactory
{
    public static ITorrentBackend Make(ServerConfig config, string password, IHttpTransport? transport = null) => config.Kind switch
    {
        BackendKind.Transmission => new TransmissionClient(config.Url, config.Username, password, transport, config.TrustSelfSigned),
        _ => new QBitClient(config.Url, config.Username, password, transport, config.TrustSelfSigned),
    };

    /// <summary>
    /// Guesses the server type from its HTTP answers, without credentials:
    /// Transmission answers <c>/transmission/rpc</c> with 409 + <c>X-Transmission-Session-Id</c>.
    /// </summary>
    public static async Task<BackendKind?> DetectAsync(Uri url, bool trustSelfSigned = false, IHttpTransport? transport = null,
                                                       CancellationToken ct = default)
    {
        using var owned = transport is null ? new HttpClientTransport(url, trustSelfSigned, TimeSpan.FromSeconds(8)) : null;
        var t = transport ?? owned!;
        var rpc = new HttpRequest(TransmissionClient.RpcUrl(url), "POST")
        {
            Body = """{"method":"session-get","arguments":{"fields":["version"]}}"""u8.ToArray(),
        };
        try
        {
            var r = await t.SendAsync(rpc, ct).ConfigureAwait(false);
            if (r.Header("X-Transmission-Session-Id") is not null
                || (r.Status == 401 && url.AbsolutePath.Contains("transmission", StringComparison.Ordinal)))
                return BackendKind.Transmission;
        }
        catch (QBitException) { }

        var qbit = new HttpRequest(QBitClient.ApiUrl(url, "app/version", []));
        qbit.Headers["Referer"] = QBitClient.Origin(url);
        try
        {
            var r = await t.SendAsync(qbit, ct).ConfigureAwait(false);
            if (r.Status is 200 or 403) return BackendKind.QBittorrent;
        }
        catch (QBitException) { }
        return null;
    }
}
