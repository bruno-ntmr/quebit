using QueBit.App.Support;
using QueBit.App.ViewModels;
using Velopack;
using Velopack.Sources;

namespace QueBit.App.Shell;

/// <summary>
/// Updates through Velopack from the project's GitHub releases (the same releases as the Mac app). Checks shortly
/// after start and then twice a day, downloads in the background and offers "Restart to update". Does nothing in a
/// development build that was not installed. QUEBIT_UPDATE_URL points at another feed (a folder or URL) for testing.
/// </summary>
public sealed class Updater : Observable
{
    public const string RepoUrl = "https://github.com/bruno-ntmr/quebit";

    private readonly UpdateManager _manager;
    private readonly AppSettings _settings;
    private UpdateInfo? _pending;
    private Timer? _timer;

    public Updater(AppSettings settings)
    {
        _settings = settings;
        var feed = Environment.GetEnvironmentVariable("QUEBIT_UPDATE_URL");
        _manager = feed is { Length: > 0 } ? new UpdateManager(feed) : new UpdateManager(new GithubSource(RepoUrl, null, prerelease: false));
    }

    public bool IsInstalled => _manager.IsInstalled;
    public string CurrentVersion => _manager.CurrentVersion?.ToString()
        ?? typeof(Updater).Assembly.GetName().Version?.ToString(3) ?? "dev";

    private string _status = "";
    public string Status { get => _status; private set => Set(ref _status, value); }

    private string? _readyVersion;
    /// <summary>Set when an update is downloaded and waits for a restart.</summary>
    public string? ReadyVersion { get => _readyVersion; private set { if (Set(ref _readyVersion, value)) Raise(nameof(IsReady)); } }
    public bool IsReady => ReadyVersion is not null;

    private bool _checking;
    public bool Checking { get => _checking; private set => Set(ref _checking, value); }

    public void StartBackgroundChecks()
    {
        if (!IsInstalled || !_settings.AutoUpdate) return;
        _timer = new Timer(_ => _ = CheckAsync(quiet: true), null, TimeSpan.FromSeconds(20), TimeSpan.FromHours(12));
    }

    public async Task CheckAsync(bool quiet = false)
    {
        if (Checking) return;
        if (!IsInstalled)
        {
            if (!quiet) Status = L.T("Updates work in the installed app.");
            return;
        }
        Checking = true;
        if (!quiet) Status = L.T("Checking for updates…");
        try
        {
            var update = await _manager.CheckForUpdatesAsync();
            if (update is null)
            {
                if (!quiet) Status = L.F("QueBit {0} is the latest version.", CurrentVersion);
                return;
            }
            var version = update.TargetFullRelease.Version.ToString();
            Status = L.F("Downloading QueBit {0}…", version);
            await _manager.DownloadUpdatesAsync(update);
            _pending = update;
            ReadyVersion = version;
            Status = L.F("QueBit {0} is ready. Restart to update.", version);
        }
        catch (Exception e)
        {
            if (!quiet) Status = L.F("Couldn’t check for updates: {0}", e.Message);
        }
        finally { Checking = false; }
    }

    /// <summary>Applies the downloaded update and starts the new version.</summary>
    public void RestartToUpdate()
    {
        if (_pending is null) return;
        _manager.ApplyUpdatesAndRestart(_pending.TargetFullRelease);
    }

    /// <summary>On a normal exit a downloaded update is applied silently, so the next start is the new version.</summary>
    public void ApplyOnExit()
    {
        if (_pending is null) return;
        try { _manager.WaitExitThenApplyUpdates(_pending.TargetFullRelease, silent: true, restart: false); }
        catch (Exception) { /* next start offers it again */ }
    }
}
