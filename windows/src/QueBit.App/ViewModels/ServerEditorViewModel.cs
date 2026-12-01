using System.Collections.ObjectModel;
using System.Globalization;
using QueBit.App.Support;
using QueBit.Core;

namespace QueBit.App.ViewModels;

public sealed record KindOption(BackendKind? Kind, string Title)
{
    public override string ToString() => Title;
}

/// <summary>Editable copy of one server (+ its password, which lives in Credential Manager).</summary>
/// <summary>One "folder on the server ↔ the same folder on this PC" row of the server editor.</summary>
public sealed class FolderMappingRow(Action changed) : Observable
{
    private string _remote = "";
    public string Remote { get => _remote; set { if (Set(ref _remote, value)) changed(); } }
    private string _local = "";
    public string Local { get => _local; set { if (Set(ref _local, value)) changed(); } }
    public bool IsEmpty => Remote.Trim().Length == 0 && Local.Trim().Length == 0;
}

public sealed class ServerEditorViewModel : Observable
{
    private readonly AppModel _app;
    private Guid? _id;
    private bool _loading;

    public ServerEditorViewModel(AppModel app)
    {
        _app = app;
        KindOptions =
        [
            new(null, L.T("Detect automatically")),
            new(BackendKind.QBittorrent, "qBittorrent"),
            new(BackendKind.Transmission, "Transmission"),
        ];
        _kind = KindOptions[0];
    }

    public IReadOnlyList<KindOption> KindOptions { get; }

    public bool IsNew => _id is null;
    public string Heading => IsNew ? L.T("New server") : Name.Length > 0 ? Name : Address;

    private bool _isDirty;
    public bool IsDirty { get => _isDirty; private set => Set(ref _isDirty, value); }

    private void Changed(string name)
    {
        Raise(name);
        if (_loading) return;
        IsDirty = true;
        TestResult = null;
        Raise(nameof(Validation));
        Raise(nameof(CanSave));
        Raise(nameof(Heading));
        Raise(nameof(HttpWarning));
    }

    private string _name = "";
    public string Name { get => _name; set { if (_name != value) { _name = value; Changed(nameof(Name)); } } }

    private string _address = "";
    public string Address { get => _address; set { if (_address != value) { _address = value; Changed(nameof(Address)); } } }

    private KindOption _kind;
    public KindOption Kind { get => _kind; set { if (_kind != value) { _kind = value; Changed(nameof(Kind)); } } }

    private string _username = "admin";
    public string Username { get => _username; set { if (_username != value) { _username = value; Changed(nameof(Username)); } } }

    /// <summary>null = unchanged (the stored one is kept). The PasswordBox sets it.</summary>
    private string? _password;
    public string? Password { get => _password; set { if (_password != value) { _password = value; Changed(nameof(Password)); } } }

    private bool _hasStoredPassword;
    public bool HasStoredPassword { get => _hasStoredPassword; private set => Set(ref _hasStoredPassword, value); }

    private bool _trustSelfSigned;
    public bool TrustSelfSigned { get => _trustSelfSigned; set { if (_trustSelfSigned != value) { _trustSelfSigned = value; Changed(nameof(TrustSelfSigned)); } } }

    private bool _connectOnLaunch = true;
    public bool ConnectOnLaunch { get => _connectOnLaunch; set { if (_connectOnLaunch != value) { _connectOnLaunch = value; Changed(nameof(ConnectOnLaunch)); } } }

    /// <summary>Seconds; empty = the server's own interval.</summary>
    private string _refresh = "";
    public string Refresh { get => _refresh; set { if (_refresh != value) { _refresh = value; Changed(nameof(Refresh)); } } }

    /// <summary>File access: several server folders can each map to a folder on this PC (/downloads, /media …).</summary>
    public ObservableCollection<FolderMappingRow> Folders { get; } = [];

    public FolderMappingRow AddFolder(string remote = "", string local = "")
    {
        var row = new FolderMappingRow(() => Changed(nameof(Folders))) { Remote = remote, Local = local };
        Folders.Add(row);
        Changed(nameof(Folders));
        return row;
    }

    /// <summary>The server's own download folder (the usual first mapping), when this server is connected.</summary>
    public async Task<string?> DefaultSavePathAsync()
    {
        if (_id is not { } id || _app.Servers.FirstOrDefault(s => s.Id == id)?.Session is not { } session) return null;
        try { return await session.Backend.DefaultSavePathAsync(); }
        catch (Exception) { return null; }
    }

    public void RemoveFolder(FolderMappingRow row)
    {
        Folders.Remove(row);
        Changed(nameof(Folders));
    }

    private string? _testResult;
    public string? TestResult { get => _testResult; private set { if (Set(ref _testResult, value)) Raise(nameof(HasTestResult)); } }
    public bool HasTestResult => TestResult is not null;
    private bool _testOk;
    public bool TestOk { get => _testOk; private set => Set(ref _testOk, value); }
    private bool _testing;
    public bool Testing { get => _testing; private set => Set(ref _testing, value); }

    public Uri? NormalizedUrl => ServerConfig.NormalizedUrl(Address);

    public string? Validation =>
        Address.Trim().Length == 0 ? L.T("Enter the server address, e.g. nas.local:8080.")
        : NormalizedUrl is null ? L.T("This doesn’t look like a server address.")
        : Kind.Kind == BackendKind.QBittorrent && Username.Trim().Length == 0 ? L.T("qBittorrent needs a user name.")
        : Refresh.Trim().Length > 0 && !TryRefresh(out _) ? L.T("Refresh interval is a number of seconds (0.5–60).")
        : Folders.Any(f => f.Local.Trim().Length > 0 && f.Remote.Trim().Length == 0) ? L.T("Enter which folder on the server this is.")
        : Folders.Any(f => f.Remote.Trim().Length > 0 && f.Local.Trim().Length == 0) ? L.T("Choose the same folder on this PC.")
        : null;

    public bool CanSave => Validation is null;

    /// <summary>Plain HTTP outside the home network sends the password readable on the way.</summary>
    public bool HttpWarning
    {
        get
        {
            if (NormalizedUrl is not { Scheme: "http" } u) return false;
            var h = u.Host;
            var local = h == "localhost" || h.EndsWith(".local", StringComparison.OrdinalIgnoreCase) || h.EndsWith(".lan", StringComparison.OrdinalIgnoreCase)
                        || h.StartsWith("192.168.", StringComparison.Ordinal) || h.StartsWith("10.", StringComparison.Ordinal)
                        || h.StartsWith("127.", StringComparison.Ordinal) || !h.Contains('.');
            return !local;
        }
    }

    private bool TryRefresh(out double seconds) =>
        double.TryParse(Refresh.Trim().Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out seconds)
        && seconds is >= 0.5 and <= 60;

    public void Load(ServerConfig? c)
    {
        _loading = true;
        _id = c?.Id;
        Name = c?.Name ?? "";
        Address = c is null ? "" : c.Url.AbsoluteUri;
        Kind = KindOptions.First(k => k.Kind == (c?.Kind ?? (BackendKind?)null));
        Username = c?.Username ?? "admin";
        Password = null;
        HasStoredPassword = c is not null && !string.IsNullOrEmpty(_app.Passwords.Password(c.Id));
        TrustSelfSigned = c?.TrustSelfSigned ?? false;
        ConnectOnLaunch = c?.ConnectOnLaunch ?? true;
        Refresh = c?.RefreshInterval?.ToString(CultureInfo.CurrentCulture) ?? "";
        Folders.Clear();
        foreach (var f in c?.Folders ?? []) AddFolder(f.RemotePath, f.LocalPath);
        TestResult = null;
        _loading = false;
        IsDirty = false;
        foreach (var n in new[] { nameof(IsNew), nameof(Heading), nameof(Validation), nameof(CanSave), nameof(HttpWarning) }) Raise(n);
    }

    private ServerConfig Build(BackendKind kind)
    {
        var url = NormalizedUrl!;
        return new ServerConfig
        {
            Id = _id ?? Guid.NewGuid(),
            Name = Name.Trim().Length > 0 ? Name.Trim() : url.Host,
            Url = url,
            Username = Username.Trim(),
            TrustSelfSigned = TrustSelfSigned,
            ConnectOnLaunch = ConnectOnLaunch,
            RefreshInterval = TryRefresh(out var r) ? r : null,
            LocalFolders = Folders.Where(f => !f.IsEmpty).Select(f => new LocalAccess(f.Remote.Trim(), f.Local.Trim())).ToList(),
            Kind = kind,
        };
    }

    private string PasswordForUse => Password ?? (_id is { } id ? _app.Passwords.Password(id) ?? "" : "");

    private async Task<BackendKind> ResolveKindAsync()
    {
        if (Kind.Kind is { } k) return k;
        var detected = await BackendFactory.DetectAsync(NormalizedUrl!, TrustSelfSigned);
        if (detected is { } d) Kind = KindOptions.First(o => o.Kind == d);
        return detected ?? BackendKind.QBittorrent;
    }

    public async Task TestAsync()
    {
        if (!CanSave || Testing) return;
        Testing = true;
        TestResult = null;
        try
        {
            var config = Build(await ResolveKindAsync());
            var backend = BackendFactory.Make(config, PasswordForUse);
            await backend.LoginAsync();
            var version = await backend.ServerVersionAsync();
            TestOk = true;
            TestResult = L.F("Connected: {0} {1}", config.Kind.DisplayName(), version);
        }
        catch (Exception e)
        {
            TestOk = false;
            TestResult = Fmt.ErrorMessage(e);
        }
        finally { Testing = false; }
    }

    public async Task<ServerItem?> SaveAsync()
    {
        if (!CanSave) return null;
        var config = Build(await ResolveKindAsync());
        var item = await _app.SaveAsync(config, Password);
        Load(config);
        return item;
    }
}
