using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace QueBit.App.Shell;

/// <summary>
/// Per-user registration (HKCU, no admin): QueBit appears in "Open with" for .torrent files and as a handler for
/// magnet links, and in Settings › Default apps. Windows decides the default itself — an app may not take it — so the
/// app only offers to open that page. Registered by the installer hooks and refreshed on start (the path stays valid
/// across updates: Velopack keeps the app in …\QueBit\current).
/// </summary>
public static class FileAssociations
{
    private const string AppKey = @"Software\QueBit";
    private const string TorrentProgId = "QueBit.Torrent";
    private const string MagnetProgId = "QueBit.Magnet";

    public static void Register(string exePath)
    {
        var command = $"\"{exePath}\" \"%1\"";
        var icon = $"\"{exePath}\",0";
        using var classes = Registry.CurrentUser.CreateSubKey(@"Software\Classes");

        using (var progId = classes.CreateSubKey(TorrentProgId))
        {
            progId.SetValue("", "Torrent file");
            progId.SetValue("FriendlyTypeName", "Torrent file");
            using (var di = progId.CreateSubKey("DefaultIcon")) di.SetValue("", icon);
            using (var cmd = progId.CreateSubKey(@"shell\open\command")) cmd.SetValue("", command);
        }
        using (var ext = classes.CreateSubKey(@".torrent\OpenWithProgids")) ext.SetValue(TorrentProgId, Array.Empty<byte>(), RegistryValueKind.None);
        using (var ext = classes.CreateSubKey(".torrent"))
        {
            // Claim the extension only when nobody else has; otherwise we just appear in "Open with".
            if (ext.GetValue("") is not string current || current.Length == 0) ext.SetValue("", TorrentProgId);
            ext.SetValue("Content Type", "application/x-bittorrent");
        }

        using (var progId = classes.CreateSubKey(MagnetProgId))
        {
            progId.SetValue("", "URL:Magnet link");
            progId.SetValue("URL Protocol", "");
            using (var di = progId.CreateSubKey("DefaultIcon")) di.SetValue("", icon);
            using (var cmd = progId.CreateSubKey(@"shell\open\command")) cmd.SetValue("", command);
        }
        // The magnet: scheme itself, only if no other app registered it for this user or machine.
        using (var existing = Registry.ClassesRoot.OpenSubKey(@"magnet\shell\open\command"))
        {
            var ours = existing?.GetValue("") is string c && c.Contains(exePath, StringComparison.OrdinalIgnoreCase);
            if (existing is null || ours)
            {
                using var magnet = classes.CreateSubKey("magnet");
                magnet.SetValue("", "URL:Magnet link");
                magnet.SetValue("URL Protocol", "");
                using (var di = magnet.CreateSubKey("DefaultIcon")) di.SetValue("", icon);
                using (var cmd = magnet.CreateSubKey(@"shell\open\command")) cmd.SetValue("", command);
            }
        }

        // Capabilities: makes QueBit selectable in Settings › Apps › Default apps.
        using (var caps = Registry.CurrentUser.CreateSubKey(AppKey + @"\Capabilities"))
        {
            caps.SetValue("ApplicationName", "QueBit");
            caps.SetValue("ApplicationDescription", "Remote for qBittorrent and Transmission");
            caps.SetValue("ApplicationIcon", icon);
            using (var fa = caps.CreateSubKey("FileAssociations")) fa.SetValue(".torrent", TorrentProgId);
            using (var ua = caps.CreateSubKey("UrlAssociations")) ua.SetValue("magnet", MagnetProgId);
        }
        using (var reg = Registry.CurrentUser.CreateSubKey(@"Software\RegisteredApplications")) reg.SetValue("QueBit", AppKey + @"\Capabilities");

        NotifyShell();
    }

    public static void Unregister()
    {
        using var classes = Registry.CurrentUser.OpenSubKey(@"Software\Classes", writable: true);
        if (classes is not null)
        {
            classes.DeleteSubKeyTree(TorrentProgId, false);
            classes.DeleteSubKeyTree(MagnetProgId, false);
            using (var ext = classes.OpenSubKey(@".torrent\OpenWithProgids", writable: true)) ext?.DeleteValue(TorrentProgId, false);
            using (var ext = classes.OpenSubKey(".torrent", writable: true))
                if (ext?.GetValue("") as string == TorrentProgId) ext.DeleteValue("", false);
            using (var cmd = classes.OpenSubKey(@"magnet\shell\open\command"))
                if (cmd?.GetValue("") is string c && c.Contains("QueBit", StringComparison.OrdinalIgnoreCase))
                {
                    cmd.Dispose();
                    classes.DeleteSubKeyTree("magnet", false);
                }
        }
        Registry.CurrentUser.DeleteSubKeyTree(AppKey, false);
        using (var reg = Registry.CurrentUser.OpenSubKey(@"Software\RegisteredApplications", writable: true)) reg?.DeleteValue("QueBit", false);
        NotifyShell();
    }

    /// <summary>Opens Settings › Default apps at QueBit's page, where the user can make it the default.</summary>
    public static void OpenDefaultAppsSettings()
    {
        try { Process.Start(new ProcessStartInfo("ms-settings:defaultapps?registeredAppUser=QueBit") { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { Process.Start(new ProcessStartInfo("ms-settings:defaultapps") { UseShellExecute = true }); }
    }

    private static void NotifyShell() => SHChangeNotify(0x08000000 /* SHCNE_ASSOCCHANGED */, 0, IntPtr.Zero, IntPtr.Zero);

    [DllImport("shell32.dll")]
    private static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
}
