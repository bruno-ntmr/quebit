using System.IO;
using System.Text.Json;
using QueBit.Core;

namespace QueBit.App.Support;

/// <summary>Window and table layout per column.</summary>
public sealed class ColumnState
{
    public string Key { get; set; } = "";
    public double Width { get; set; }
    public bool Visible { get; set; } = true;
    public int DisplayIndex { get; set; }
}

/// <summary>UI preferences in <c>%APPDATA%\QueBit\settings.json</c>. Not used in demo mode (nothing is saved there).</summary>
public sealed class AppSettings
{
    public Guid? SelectedServer { get; set; }
    public string SortKey { get; set; } = "AddedSortKey";
    public bool SortDescending { get; set; } = true;
    public List<ColumnState> Columns { get; set; } = [];
    public double? WindowLeft { get; set; }
    public double? WindowTop { get; set; }
    public double? WindowWidth { get; set; }
    public double? WindowHeight { get; set; }
    public bool WindowMaximized { get; set; }
    public double SidebarWidth { get; set; } = 232;
    public bool DetailsVisible { get; set; } = true;
    public double DetailsHeight { get; set; } = 260;
    public string DetailsTab { get; set; } = "General";

    /// <summary>Closing the window keeps QueBit in the notification area (torrent-client tradition).</summary>
    public bool CloseToTray { get; set; } = true;
    public bool NotifyCompleted { get; set; } = true;
    public bool NotifyErrors { get; set; } = true;
    /// <summary>New torrents start stopped (default in the Add dialog).</summary>
    public bool AddStopped { get; set; }
    /// <summary>Server id → recently used save paths, newest first.</summary>
    public Dictionary<string, List<string>> RecentSavePaths { get; set; } = [];
    /// <summary>Check for and download updates in the background (installed app only).</summary>
    public bool AutoUpdate { get; set; } = true;
    /// <summary>"system" (follow Windows), "light" or "dark".</summary>
    public string Theme { get; set; } = "system";
    /// <summary>"system" (Windows short date and time) or "iso" (2026-11-30 14:05).</summary>
    public string DateFormat { get; set; } = "system";
    /// <summary>null = Windows display language; "en" / "ru".</summary>
    public string? Language { get; set; }

    private static string FilePath => Path.Combine(AppPaths.Roaming, "settings.json");

    public static AppSettings Load()
    {
        try { return JsonSerializer.Deserialize<AppSettings>(File.ReadAllBytes(FilePath), ServerConfigStore.Json) ?? new(); }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return new(); }
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(AppPaths.Roaming);
            var tmp = FilePath + ".tmp";
            File.WriteAllBytes(tmp, JsonSerializer.SerializeToUtf8Bytes(this, ServerConfigStore.Json));
            File.Move(tmp, FilePath, overwrite: true);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
