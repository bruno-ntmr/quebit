using System.Collections.ObjectModel;
using System.Windows.Threading;
using QueBit.App.Demo;
using QueBit.App.Support;
using QueBit.Core;

namespace QueBit.App.ViewModels;

/// <summary>A server in the list, with the live status of its session.</summary>
public sealed class ServerItem(ServerConfig config) : Observable
{
    private ServerConfig _config = config;
    public ServerConfig Config { get => _config; set { if (Set(ref _config, value)) { Raise(nameof(Name)); Raise(nameof(Subtitle)); } } }
    public Guid Id => Config.Id;
    public string Name => Config.Name;
    public string Subtitle => $"{Config.Kind.DisplayName()} · {Config.Url.Host}";

    private ServerSession? _session;
    public ServerSession? Session { get => _session; set => Set(ref _session, value); }

    public override string ToString() => Name;

    private SessionStatus _status;
    public SessionStatus Status { get => _status; set => Set(ref _status, value); }
}

/// <summary>
/// Servers, their passwords and one polling session per server. Sessions of all servers keep running (for
/// notifications and the tray); the main window shows one of them.
/// </summary>
public sealed class AppModel
{
    private readonly ServerConfigStore? _store;
    private readonly Dispatcher _dispatcher = Dispatcher.CurrentDispatcher;

    public AppModel(AppSettings settings, IPasswordStore passwords, ServerConfigStore? store, bool demo)
    {
        Settings = settings;
        Passwords = passwords;
        _store = store;
        IsDemo = demo;
        var configs = demo ? DemoServers : store?.Load() ?? [];
        foreach (var c in configs) Servers.Add(new ServerItem(c));
    }

    public AppSettings Settings { get; }
    public IPasswordStore Passwords { get; }
    public bool IsDemo { get; }
    public ObservableCollection<ServerItem> Servers { get; } = [];

    /// <summary>Raised on the UI thread for every finished sync of any server.</summary>
    public event Action<ServerSession, SyncResult>? Synced;
    public event Action<ServerItem>? SessionReplaced;

    public static readonly Guid DemoNas = new("d0000000-0000-0000-0000-000000000001");
    public static readonly Guid DemoSeedbox = new("d0000000-0000-0000-0000-000000000002");
    public static int DemoCount { get; set; } = 2000;
    public static bool DemoStatic { get; set; }

    private static List<ServerConfig> DemoServers =>
    [
        new() { Id = DemoNas, Name = "Home NAS", Url = new Uri("http://nas.local:8080/"), Username = "admin" },
        new() { Id = DemoSeedbox, Name = "Seedbox", Url = new Uri("https://seedbox.example:8080/"), Username = "admin" },
    ];

    private ITorrentBackend MakeBackend(ServerConfig config)
    {
        if (IsDemo && (config.Id == DemoNas || config.Id == DemoSeedbox))
        {
            var transport = config.Id == DemoNas
                ? new DemoTransport(DemoCount, churn: DemoStatic ? 0 : 0.3)
                : new DemoTransport(140, churn: DemoStatic ? 0 : 0.15, seed: 7);
            return new QBitClient(config.Url, config.Username, "demo", transport);
        }
        return BackendFactory.Make(config, Passwords.Password(config.Id) ?? "");
    }

    public ServerSession EnsureSession(ServerItem item)
    {
        if (item.Session is { } existing) return existing;
        var session = new ServerSession(item.Config, MakeBackend(item.Config));
        session.StatusChanged += s => _dispatcher.InvokeAsync(() => item.Status = s.Status);
        session.Synced += (s, r) => _dispatcher.InvokeAsync(() => Synced?.Invoke(s, r), DispatcherPriority.Background);
        item.Session = session;
        session.Start();
        return session;
    }

    public void StartAutoConnect()
    {
        foreach (var item in Servers)
            if (item.Config.ConnectOnLaunch || item.Id == Settings.SelectedServer) EnsureSession(item);
    }

    /// <summary>Adds or replaces a server; its session restarts with the new settings.</summary>
    public async Task<ServerItem> SaveAsync(ServerConfig config, string? password)
    {
        if (password is not null) Passwords.SetPassword(password, config.Id);
        var item = Servers.FirstOrDefault(s => s.Id == config.Id);
        if (item is null)
        {
            item = new ServerItem(config);
            Servers.Add(item);
        }
        else
        {
            item.Config = config;
            if (item.Session is { } old)
            {
                item.Session = null;
                await old.DisposeAsync();
            }
        }
        Persist();
        EnsureSession(item);
        SessionReplaced?.Invoke(item);
        return item;
    }

    public async Task RemoveAsync(ServerItem item)
    {
        Servers.Remove(item);
        if (item.Session is { } s) await s.DisposeAsync();
        Passwords.DeletePassword(item.Id);
        Persist();
    }

    public void Move(ServerItem item, int newIndex)
    {
        var old = Servers.IndexOf(item);
        if (old < 0 || newIndex < 0 || newIndex >= Servers.Count) return;
        Servers.Move(old, newIndex);
        Persist();
    }

    private void Persist()
    {
        if (!IsDemo) _store?.Save(Servers.Select(s => s.Config).ToList());
    }

    public async Task ShutdownAsync()
    {
        foreach (var s in Servers.Select(i => i.Session).OfType<ServerSession>().ToList()) await s.DisposeAsync();
    }
}
