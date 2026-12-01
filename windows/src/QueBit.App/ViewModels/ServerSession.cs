using System.Diagnostics;
using QueBit.Core;

namespace QueBit.App.ViewModels;

/// <summary>Everything one sync produced, computed off the UI thread so the dispatcher only copies values into rows.</summary>
public sealed class SyncResult
{
    public required bool IsFullUpdate { get; init; }
    /// <summary>Full update: every torrent. Delta: changed and added ones.</summary>
    public required IReadOnlyList<Torrent> Torrents { get; init; }
    public required IReadOnlyCollection<string> Removed { get; init; }
    public required ServerState ServerState { get; init; }
    public required IReadOnlyList<string> Categories { get; init; }
    public required IReadOnlyList<string> Tags { get; init; }
    public required IReadOnlyDictionary<string, HashSet<string>> TrackerIndex { get; init; }
    public required IReadOnlyDictionary<SidebarFilter, int> Counts { get; init; }
    public required int TotalTorrents { get; init; }
    public required double SyncMilliseconds { get; init; }
    public IReadOnlyList<Torrent> Completed { get; init; } = [];
    public IReadOnlyList<Torrent> Failed { get; init; } = [];
}

public enum SessionStatus { Idle, Connecting, Connected, Failed }

/// <summary>
/// Polls one server. The store is touched only under <c>_lock</c> (the polling loop applies, the UI may take a
/// snapshot when switching servers); the UI gets immutable <see cref="Torrent"/> objects.
/// </summary>
public sealed class ServerSession(ServerConfig config, ITorrentBackend backend) : IAsyncDisposable
{
    private readonly MainDataStore _store = new();
    private object _lock => _store.Gate;
    private readonly CancellationTokenSource _cts = new();
    private TaskCompletionSource _kick = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private Task? _loop;

    public ServerConfig Config { get; } = config;
    public Guid Id => Config.Id;
    public string Name => Config.Name;
    public ITorrentBackend Backend { get; } = backend;
    public string Version { get; private set; } = "";
    public BackendCapabilities Capabilities { get; private set; }
    public SessionStatus Status { get; private set; } = SessionStatus.Idle;
    public Exception? LastError { get; private set; }
    public bool HasData { get; private set; }
    public ServerState ServerState { get { lock (_lock) return _store.ServerState; } }

    /// <summary>Raised on a pool thread; subscribers marshal to the UI themselves.</summary>
    public event Action<ServerSession, SyncResult>? Synced;
    public event Action<ServerSession>? StatusChanged;

    public bool IsRunning => _loop is { IsCompleted: false };

    public void Start()
    {
        if (IsRunning) return;
        SetStatus(SessionStatus.Connecting, null);
        _loop = Task.Run(() => RunAsync(_cts.Token));
    }

    /// <summary>Sync now instead of waiting for the next tick (after a command).</summary>
    public void Kick() => _kick.TrySetResult();

    private void SetStatus(SessionStatus status, Exception? error)
    {
        if (Status == status && ReferenceEquals(LastError, error)) return;
        Status = status;
        LastError = error;
        StatusChanged?.Invoke(this);
    }

    private async Task RunAsync(CancellationToken ct)
    {
        var failures = 0;
        while (!ct.IsCancellationRequested)
        {
            var started = Stopwatch.GetTimestamp();
            var stopRetrying = false;
            try
            {
                if (Version.Length == 0)
                {
                    await Backend.LoginAsync(ct);
                    Version = await Backend.ServerVersionAsync(ct);
                    Capabilities = await Backend.CapabilitiesAsync(ct);
                }
                SyncResult result;
                // The backend fetches without holding anything; MainDataStore applies under its own Gate.
                var change = await Backend.SyncAsync(_store, ct);
                var syncMs = Stopwatch.GetElapsedTime(started).TotalMilliseconds;
                lock (_lock) result = BuildResult(change, syncMs);
                HasData = true;
                if (Status != SessionStatus.Connected) SetStatus(SessionStatus.Connected, null);
                failures = 0;
                Synced?.Invoke(this, result);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { return; }
            catch (Exception e)
            {
                failures++;
                SetStatus(SessionStatus.Failed, e);
                // Every failed login counts towards qBittorrent's IP ban, so a wrong password is never retried on its
                // own: the next try comes from Save in Settings (a new session) or Kick(). A ban is waited out.
                if (e is QBitException { Kind: QBitErrorKind.InvalidCredentials }) stopRetrying = true;
                else if (e is QBitException { Kind: QBitErrorKind.Banned }) failures = Math.Max(failures, 4);
            }

            double interval;
            lock (_lock) interval = Config.RefreshInterval ?? Math.Clamp(_store.ServerState.RefreshInterval / 1000.0, 0.5, 10);
            if (failures > 0) interval = Math.Min(60, 2 * Math.Pow(2, Math.Min(failures, 5)));
            var wait = stopRetrying ? Timeout.InfiniteTimeSpan : TimeSpan.FromSeconds(interval) - Stopwatch.GetElapsedTime(started);
            if (wait > TimeSpan.Zero || stopRetrying)
            {
                var kick = _kick.Task;
                try { await Task.WhenAny(Task.Delay(wait, ct), kick).ConfigureAwait(false); }
                catch (OperationCanceledException) { return; }
                if (kick.IsCompleted) _kick = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            }
        }
    }

    /// <summary>Full list for showing this server after switching to it.</summary>
    public SyncResult? Snapshot()
    {
        lock (_lock)
        {
            if (!HasData) return null;
            return BuildResult(new MainDataChange { IsFullUpdate = true }, 0);
        }
    }

    private SyncResult BuildResult(MainDataChange change, double syncMs)
    {
        var all = _store.Torrents.Values;
        var trackerIndex = _store.HashesByTrackerHost;
        var counts = new Dictionary<SidebarFilter, int>();
        void Count(SidebarFilter f) => counts[f] = counts.GetValueOrDefault(f) + 1;
        foreach (var t in all)
        {
            foreach (var s in Enum.GetValues<StatusFilter>())
                if (s.Matches(t)) Count(SidebarFilter.OfStatus(s));
            Count(SidebarFilter.OfCategory(t.Category));
            if (t.Tags.Count == 0) Count(SidebarFilter.OfTag(""));
            foreach (var tag in t.Tags) Count(SidebarFilter.OfTag(tag));
        }
        foreach (var (host, hashes) in trackerIndex) counts[SidebarFilter.OfTracker(host)] = hashes.Count;

        IReadOnlyList<Torrent> torrents = change.IsFullUpdate
            ? all.ToList()
            : change.Updated.Select(h => _store.Torrents.GetValueOrDefault(h)).OfType<Torrent>().ToList();
        return new SyncResult
        {
            IsFullUpdate = change.IsFullUpdate,
            Torrents = torrents,
            Removed = change.Removed,
            ServerState = _store.ServerState,
            Categories = _store.Categories.Keys.Order(StringComparer.CurrentCultureIgnoreCase).ToList(),
            Tags = _store.Tags.Order(StringComparer.CurrentCultureIgnoreCase).ToList(),
            TrackerIndex = trackerIndex,
            Counts = counts,
            TotalTorrents = _store.Torrents.Count,
            SyncMilliseconds = syncMs,
            Completed = change.Completed,
            Failed = change.Failed,
        };
    }

    public async ValueTask DisposeAsync()
    {
        await _cts.CancelAsync();
        if (_loop is not null) { try { await _loop; } catch { /* shutting down */ } }
        try { await Backend.LogoutAsync(); } catch { /* best effort */ }
        _cts.Dispose();
        (Backend as IDisposable)?.Dispose();
    }
}
