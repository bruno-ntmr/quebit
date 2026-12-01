using System.Text;

namespace QueBit.Core;

/// <summary>
/// qBittorrent WebAPI v2 client for one server.
/// <list type="bullet">
/// <item>Logs in lazily and keeps the <c>SID</c> cookie itself (no shared cookie storage).</item>
/// <item>On HTTP 403 re-logs in once and retries the request.</item>
/// <item>Sends <c>Referer</c>/<c>Origin</c> = server origin, required by qBittorrent's CSRF protection.</item>
/// </list>
/// Thread-safe: concurrent callers share one login.
/// </summary>
public sealed class QBitClient : ITorrentBackend
{
    private readonly string _username;
    private readonly string _password;
    private readonly IHttpTransport _transport;
    private readonly object _gate = new();

    private string? _sessionCookie;
    private Task? _loginTask;
    private ApiVersion? _cachedApiVersion;

    public QBitClient(Uri baseUrl, string username, string password, IHttpTransport? transport = null, bool trustSelfSigned = false)
    {
        BaseUrl = baseUrl;
        _username = username;
        _password = password;
        _transport = transport ?? new HttpClientTransport(baseUrl, trustSelfSigned);
    }

    public BackendKind Kind => BackendKind.QBittorrent;
    public Uri BaseUrl { get; }

    private string? SessionCookie
    {
        get { lock (_gate) return _sessionCookie; }
        set { lock (_gate) _sessionCookie = value; }
    }

    // MARK: Auth

    public async Task LoginAsync(CancellationToken ct = default)
    {
        TaskCompletionSource? mine = null;
        Task shared;
        lock (_gate)
        {
            if (_loginTask is null)
            {
                mine = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                _loginTask = mine.Task;
            }
            shared = _loginTask;
        }
        if (mine is null) { await shared.ConfigureAwait(false); return; }
        try
        {
            await PerformLoginAsync(ct).ConfigureAwait(false);
            mine.SetResult();
        }
        catch (Exception e)
        {
            mine.SetException(e);
            _ = mine.Task.Exception; // observed here; joiners get it from the task
            throw;
        }
        finally
        {
            lock (_gate) _loginTask = null;
        }
    }

    private async Task PerformLoginAsync(CancellationToken ct)
    {
        var request = MakeRequest("auth/login", "POST");
        request.Body = FormEncode([("username", _username), ("password", _password)]);
        request.Headers["Content-Type"] = "application/x-www-form-urlencoded";
        var response = await _transport.SendAsync(request, ct).ConfigureAwait(false);
        if (response.Status == 403) throw new QBitException(QBitErrorKind.Banned);
        if (response.Status != 200) throw QBitException.Http(response.Status, response.Text);
        if (response.Text.Trim().StartsWith("Fails", StringComparison.Ordinal)) throw new QBitException(QBitErrorKind.InvalidCredentials);
        // No cookie + "Ok." happens when auth is bypassed for the client's subnet: fine.
        SessionCookie = SessionCookieFrom(response);
    }

    public async Task LogoutAsync()
    {
        if (SessionCookie is null) return;
        try { await SendAsync("auth/logout", "POST", retryOnForbidden: false).ConfigureAwait(false); }
        catch (QBitException) { }
        SessionCookie = null;
    }

    /// <summary>qBittorrent may use a custom cookie name (e.g. <c>QBT_SID_8080</c>); take any <c>*SID*</c> cookie.</summary>
    internal static string? SessionCookieFrom(HttpReply response)
    {
        foreach (var header in response.HeaderValues("Set-Cookie"))
        {
            // A folded header may carry several cookies separated by ", " — split on commas that start a new name=value.
            foreach (var cookie in SplitCookies(header))
            {
                var pair = cookie.Split(';', 2)[0];
                var eq = pair.IndexOf('=');
                if (eq <= 0) continue;
                var name = pair[..eq].Trim();
                if (name.ToUpperInvariant().Contains("SID")) return $"{name}={pair[(eq + 1)..].Trim()}";
            }
        }
        return null;
    }

    private static IEnumerable<string> SplitCookies(string header)
    {
        var start = 0;
        for (var i = 0; i < header.Length; i++)
        {
            if (header[i] != ',') continue;
            // "Expires=Wed, 21 Oct" contains a comma that is not a separator: the next token has no '=' before ';'.
            var rest = header.AsSpan(i + 1).TrimStart();
            var semi = rest.IndexOf(';');
            var token = semi >= 0 ? rest[..semi] : rest;
            if (token.IndexOf('=') > 0 && token.IndexOf(' ') < 0)
            {
                yield return header[start..i];
                start = i + 1;
            }
        }
        yield return header[start..];
    }

    // MARK: ITorrentBackend

    public Task<string> ServerVersionAsync(CancellationToken ct = default) => AppVersionAsync(ct);

    public async Task<BackendCapabilities> CapabilitiesAsync(CancellationToken ct = default)
    {
        var caps = BackendCapabilities.Categories | BackendCapabilities.Tags | BackendCapabilities.Queue
            | BackendCapabilities.SequentialDownload | BackendCapabilities.FirstLastPiecePriority
            | BackendCapabilities.ServerPreferences | BackendCapabilities.Rename | BackendCapabilities.ForceStart
            | BackendCapabilities.ContentLayout | BackendCapabilities.SkipHashCheck | BackendCapabilities.AddTrackers
            | BackendCapabilities.MaximumFilePriority;
        try
        {
            if (await ApiVersionAsync(ct).ConfigureAwait(false) >= new ApiVersion(2, 11)) caps |= BackendCapabilities.RemoteFolderBrowser;
        }
        catch (QBitException) { }
        return caps;
    }

    public async Task<MainDataChange> SyncAsync(MainDataStore store, CancellationToken ct = default)
    {
        var response = await MainDataAsync(store.Rid, ct).ConfigureAwait(false);
        return store.Apply(response);
    }

    public async Task<string> DefaultSavePathAsync(CancellationToken ct = default) =>
        (await PreferencesAsync(ct).ConfigureAwait(false)).Get("save_path")?.AsString ?? "/";

    // MARK: App

    public Task<string> AppVersionAsync(CancellationToken ct = default) => TextAsync("app/version", [], ct);

    public async Task<ApiVersion> ApiVersionAsync(CancellationToken ct = default)
    {
        if (_cachedApiVersion is { } cached) return cached;
        var s = await TextAsync("app/webapiVersion", [], ct).ConfigureAwait(false);
        var v = ApiVersion.Parse(s) ?? throw QBitException.Decoding($"webapiVersion: {s}");
        _cachedApiVersion = v;
        return v;
    }

    public async Task<JObject> PreferencesAsync(CancellationToken ct = default) =>
        (await JsonAsync("app/preferences", [], ct).ConfigureAwait(false)).AsObject ?? throw QBitException.Decoding("app/preferences");

    public Task SetPreferencesAsync(JObject prefs, CancellationToken ct = default) =>
        PostAsync("app/setPreferences", [("json", JsonValue.Of(prefs).ToString())], ct);

    /// <summary>Server-side folder listing (WebAPI ≥ 2.11). Returns absolute paths of sub-folders.</summary>
    public async Task<IReadOnlyList<string>> DirectoryContentAsync(string path, CancellationToken ct = default) =>
        MainDataResponse.Strings(await JsonAsync("app/getDirectoryContent", [("dirPath", path), ("mode", "dirs")], ct).ConfigureAwait(false));

    // MARK: Sync

    public async Task<MainDataResponse> MainDataAsync(int rid, CancellationToken ct = default) =>
        Decode("sync/maindata", await JsonAsync("sync/maindata", [("rid", rid.ToString())], ct).ConfigureAwait(false), MainDataResponse.From);

    public async Task<TorrentPeersResponse> TorrentPeersAsync(string hash, int rid, CancellationToken ct = default) =>
        Decode("sync/torrentPeers", await JsonAsync("sync/torrentPeers", [("hash", hash), ("rid", rid.ToString())], ct).ConfigureAwait(false),
               TorrentPeersResponse.From);

    // MARK: Torrent details

    public async Task<IReadOnlyList<TorrentFile>> FilesAsync(string hash, CancellationToken ct = default) =>
        DecodeList("torrents/files", await JsonAsync("torrents/files", [("hash", hash)], ct).ConfigureAwait(false), TorrentFile.From);

    public async Task<IReadOnlyList<TorrentTracker>> TrackersAsync(string hash, CancellationToken ct = default) =>
        DecodeList("torrents/trackers", await JsonAsync("torrents/trackers", [("hash", hash)], ct).ConfigureAwait(false), TorrentTracker.From);

    public async Task<TorrentProperties> PropertiesAsync(string hash, CancellationToken ct = default) =>
        Decode("torrents/properties", await JsonAsync("torrents/properties", [("hash", hash)], ct).ConfigureAwait(false), TorrentProperties.From);

    public async Task<IReadOnlyList<PieceState>> PieceStatesAsync(string hash, CancellationToken ct = default) =>
        DecodeList("torrents/pieceStates", await JsonAsync("torrents/pieceStates", [("hash", hash)], ct).ConfigureAwait(false),
                   v => v.AsInt is { } i && Enum.IsDefined(typeof(PieceState), i) ? (PieceState)i : PieceState.Missing);

    public async Task<IReadOnlyList<string>> WebSeedsAsync(string hash, CancellationToken ct = default) =>
        DecodeList("torrents/webseeds", await JsonAsync("torrents/webseeds", [("hash", hash)], ct).ConfigureAwait(false),
                   v => v["url"]?.AsString ?? throw QBitException.Decoding("webseed without url"));

    // MARK: Torrent commands

    public async Task StartAsync(IReadOnlyList<string> hashes, CancellationToken ct = default)
    {
        var path = (await ApiVersionAsync(ct).ConfigureAwait(false)).UsesStopStart ? "torrents/start" : "torrents/resume";
        await PostAsync(path, [("hashes", Joined(hashes))], ct).ConfigureAwait(false);
    }

    public async Task StopAsync(IReadOnlyList<string> hashes, CancellationToken ct = default)
    {
        var path = (await ApiVersionAsync(ct).ConfigureAwait(false)).UsesStopStart ? "torrents/stop" : "torrents/pause";
        await PostAsync(path, [("hashes", Joined(hashes))], ct).ConfigureAwait(false);
    }

    public Task SetForceStartAsync(IReadOnlyList<string> hashes, bool value, CancellationToken ct = default) =>
        PostAsync("torrents/setForceStart", [("hashes", Joined(hashes)), ("value", value ? "true" : "false")], ct);

    public Task DeleteAsync(IReadOnlyList<string> hashes, bool deleteFiles, CancellationToken ct = default) =>
        PostAsync("torrents/delete", [("hashes", Joined(hashes)), ("deleteFiles", deleteFiles ? "true" : "false")], ct);

    public Task RecheckAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        PostAsync("torrents/recheck", [("hashes", Joined(hashes))], ct);

    public Task ReannounceAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        PostAsync("torrents/reannounce", [("hashes", Joined(hashes))], ct);

    /// <summary>Fails with Conflict when queueing is disabled on the server.</summary>
    public Task MoveInQueueAsync(IReadOnlyList<string> hashes, QueueMove move, CancellationToken ct = default)
    {
        var endpoint = move switch
        {
            QueueMove.Top => "topPrio",
            QueueMove.Up => "increasePrio",
            QueueMove.Down => "decreasePrio",
            _ => "bottomPrio",
        };
        return PostAsync($"torrents/{endpoint}", [("hashes", Joined(hashes))], ct);
    }

    public Task SetLocationAsync(IReadOnlyList<string> hashes, string location, CancellationToken ct = default) =>
        PostAsync("torrents/setLocation", [("hashes", Joined(hashes)), ("location", location)], ct);

    public Task RenameAsync(string hash, string name, CancellationToken ct = default) =>
        PostAsync("torrents/rename", [("hash", hash), ("name", name)], ct);

    public Task SetCategoryAsync(IReadOnlyList<string> hashes, string category, CancellationToken ct = default) =>
        PostAsync("torrents/setCategory", [("hashes", Joined(hashes)), ("category", category)], ct);

    public Task CreateCategoryAsync(string name, string savePath = "", CancellationToken ct = default) =>
        PostAsync("torrents/createCategory", [("category", name), ("savePath", savePath)], ct);

    public Task AddTagsAsync(IReadOnlyList<string> hashes, IReadOnlyList<string> tags, CancellationToken ct = default) =>
        PostAsync("torrents/addTags", [("hashes", Joined(hashes)), ("tags", string.Join(",", tags))], ct);

    public Task RemoveTagsAsync(IReadOnlyList<string> hashes, IReadOnlyList<string> tags, CancellationToken ct = default) =>
        PostAsync("torrents/removeTags", [("hashes", Joined(hashes)), ("tags", string.Join(",", tags))], ct);

    public Task CreateTagsAsync(IReadOnlyList<string> tags, CancellationToken ct = default) =>
        PostAsync("torrents/createTags", [("tags", string.Join(",", tags))], ct);

    /// <summary>Bytes per second; 0 = unlimited.</summary>
    public Task SetDownloadLimitAsync(IReadOnlyList<string> hashes, long bytesPerSecond, CancellationToken ct = default) =>
        PostAsync("torrents/setDownloadLimit", [("hashes", Joined(hashes)), ("limit", bytesPerSecond.ToString())], ct);

    public Task SetUploadLimitAsync(IReadOnlyList<string> hashes, long bytesPerSecond, CancellationToken ct = default) =>
        PostAsync("torrents/setUploadLimit", [("hashes", Joined(hashes)), ("limit", bytesPerSecond.ToString())], ct);

    public Task ToggleSequentialDownloadAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        PostAsync("torrents/toggleSequentialDownload", [("hashes", Joined(hashes))], ct);

    public Task ToggleFirstLastPiecePriorityAsync(IReadOnlyList<string> hashes, CancellationToken ct = default) =>
        PostAsync("torrents/toggleFirstLastPiecePrio", [("hashes", Joined(hashes))], ct);

    public Task SetFilePriorityAsync(string hash, IReadOnlyList<int> fileIndexes, FilePriority priority, CancellationToken ct = default)
    {
        if (fileIndexes.Count == 0) return Task.CompletedTask;
        return PostAsync("torrents/filePrio",
            [("hash", hash), ("id", string.Join("|", fileIndexes)), ("priority", ((int)priority).ToString())], ct);
    }

    public Task AddTrackersAsync(string hash, IReadOnlyList<string> urls, CancellationToken ct = default) =>
        PostAsync("torrents/addTrackers", [("hash", hash), ("urls", string.Join("\n", urls))], ct);

    public async Task AddAsync(AddTorrentRequest request, CancellationToken ct = default)
    {
        var body = new MultipartBody();
        foreach (var (k, v) in request.FormFields()) body.AddField(k, v);
        foreach (var f in request.Files) body.AddFile("torrents", f.FileName, "application/x-bittorrent", f.Data);
        var contentType = body.ContentType;
        var payload = body.Finish();
        var data = await SendAsync("torrents/add", "POST", configure: req =>
        {
            req.Headers["Content-Type"] = contentType;
            req.Body = payload;
        }, ct: ct).ConfigureAwait(false);
        if (Encoding.UTF8.GetString(data).Trim().StartsWith("Fails", StringComparison.Ordinal))
            throw new QBitException(QBitErrorKind.BadRequest);
    }

    // MARK: Transfer

    public async Task<bool> AltSpeedLimitsEnabledAsync(CancellationToken ct = default) =>
        await TextAsync("transfer/speedLimitsMode", [], ct).ConfigureAwait(false) == "1";

    /// <summary>Global limit in bytes/s; 0 = unlimited. Applies to the currently active mode (normal or alternative).</summary>
    public Task SetGlobalDownloadLimitAsync(long bytesPerSecond, CancellationToken ct = default) =>
        PostAsync("transfer/setDownloadLimit", [("limit", Math.Max(0, bytesPerSecond).ToString())], ct);

    public Task SetGlobalUploadLimitAsync(long bytesPerSecond, CancellationToken ct = default) =>
        PostAsync("transfer/setUploadLimit", [("limit", Math.Max(0, bytesPerSecond).ToString())], ct);

    public Task ToggleAltSpeedLimitsAsync(CancellationToken ct = default) => PostAsync("transfer/toggleSpeedLimitsMode", [], ct);

    // MARK: Plumbing

    private static string Joined(IReadOnlyList<string> hashes) => string.Join("|", hashes);

    private async Task<string> TextAsync(string path, (string, string)[] query, CancellationToken ct)
    {
        var data = await SendAsync(path, "GET", query, ct: ct).ConfigureAwait(false);
        return Encoding.UTF8.GetString(data).Trim();
    }

    private async Task<JsonValue> JsonAsync(string path, (string, string)[] query, CancellationToken ct)
    {
        var data = await SendAsync(path, "GET", query, ct: ct).ConfigureAwait(false);
        try { return JsonValue.Parse(data); }
        catch (System.Text.Json.JsonException e) { throw QBitException.Decoding($"{path}: {e.Message}"); }
    }

    private static T Decode<T>(string path, JsonValue v, Func<JsonValue, T> map)
    {
        try { return map(v); }
        catch (QBitException e) when (e.Kind == QBitErrorKind.Decoding) { throw QBitException.Decoding($"{path}: {e.Detail}"); }
    }

    private static IReadOnlyList<T> DecodeList<T>(string path, JsonValue v, Func<JsonValue, T> map) =>
        Decode(path, v, x => (x.AsArray ?? throw QBitException.Decoding("not an array")).Select(map).ToList());

    private Task PostAsync(string path, (string, string)[] form, CancellationToken ct)
    {
        var body = FormEncode(form);
        return SendAsync(path, "POST", configure: req =>
        {
            req.Headers["Content-Type"] = "application/x-www-form-urlencoded";
            req.Body = body;
        }, ct: ct);
    }

    private async Task<byte[]> SendAsync(string path, string method, (string, string)[]? query = null, bool retryOnForbidden = true,
                                         Action<HttpRequest>? configure = null, CancellationToken ct = default)
    {
        query ??= [];
        if (SessionCookie is null && retryOnForbidden) await LoginAsync(ct).ConfigureAwait(false);
        var request = MakeRequest(path, method, query);
        configure?.Invoke(request);
        var response = await _transport.SendAsync(request, ct).ConfigureAwait(false);
        if (response.Status == 403 && retryOnForbidden)
        {
            SessionCookie = null;
            await LoginAsync(ct).ConfigureAwait(false);
            request = MakeRequest(path, method, query);
            configure?.Invoke(request);
            response = await _transport.SendAsync(request, ct).ConfigureAwait(false);
            if (response.Status == 403) throw new QBitException(QBitErrorKind.Forbidden);
        }
        var body = response.Text;
        return response.Status switch
        {
            >= 200 and <= 299 => response.Body,
            400 => throw new QBitException(QBitErrorKind.BadRequest, body),
            403 => throw new QBitException(QBitErrorKind.Forbidden),
            404 => throw new QBitException(QBitErrorKind.NotFound, body.Length == 0 ? path : body),
            409 => throw new QBitException(QBitErrorKind.Conflict, body),
            415 => throw new QBitException(QBitErrorKind.UnsupportedMediaType, body),
            _ => throw QBitException.Http(response.Status, body),
        };
    }

    private HttpRequest MakeRequest(string path, string method, (string, string)[]? query = null)
    {
        var request = new HttpRequest(ApiUrl(BaseUrl, path, query ?? []), method);
        var origin = Origin(BaseUrl);
        request.Headers["Referer"] = origin;
        request.Headers["Origin"] = origin;
        if (SessionCookie is { } cookie) request.Headers["Cookie"] = cookie;
        return request;
    }

    internal static Uri ApiUrl(Uri baseUrl, string path, (string, string)[] query)
    {
        var b = baseUrl.GetLeftPart(UriPartial.Path);
        var url = (b.EndsWith('/') ? b : b + "/") + "api/v2/" + path;
        if (query.Length > 0)
            url += "?" + string.Join("&", query.Select(q => $"{Uri.EscapeDataString(q.Item1)}={Uri.EscapeDataString(q.Item2)}"));
        return Uri.TryCreate(url, UriKind.Absolute, out var u) ? u : throw new QBitException(QBitErrorKind.InvalidUrl);
    }

    internal static string Origin(Uri url) => $"{url.Scheme}://{url.Authority}";

    internal static byte[] FormEncode(IEnumerable<(string, string)> fields) =>
        Encoding.UTF8.GetBytes(string.Join("&", fields.Select(f => $"{Uri.EscapeDataString(f.Item1)}={Uri.EscapeDataString(f.Item2)}")));
}
