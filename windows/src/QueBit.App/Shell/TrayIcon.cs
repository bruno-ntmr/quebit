using System.Diagnostics;
using System.Windows;
using QueBit.App.Support;
using QueBit.App.ViewModels;
using Forms = System.Windows.Forms;

namespace QueBit.App.Shell;

/// <summary>
/// Notification-area icon (torrent clients live there): double-click shows the window, the menu toggles
/// alternative speed limits and quits. Completion / error notifications are balloon tips, which Windows 11 shows
/// as regular toast notifications with the app's icon.
/// </summary>
public sealed class TrayIcon : IDisposable
{
    private readonly Forms.NotifyIcon _icon;
    private readonly MainWindow _window;
    private readonly AppModel _app;
    private readonly MainViewModel _vm;
    private Action? _balloonClick;

    public TrayIcon(MainWindow window, MainViewModel vm, Action exit)
    {
        _window = window;
        _vm = vm;
        _app = vm.App;
        _icon = new Forms.NotifyIcon
        {
            Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? System.Drawing.SystemIcons.Application,
            Text = "QueBit",
            Visible = true,
        };
        var menu = new Forms.ContextMenuStrip { ShowImageMargin = false };
        menu.Items.Add(L.T("Open QueBit"), null, (_, _) => ShowWindow()).Font = new System.Drawing.Font(menu.Font, System.Drawing.FontStyle.Bold);
        var alt = new Forms.ToolStripMenuItem(L.T("Alternative speed limits")) { CheckOnClick = false };
        alt.Click += async (_, _) => await vm.RunAsync(b => b.ToggleAltSpeedLimitsAsync());
        menu.Items.Add(alt);
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add(L.T("Exit"), null, (_, _) => exit());
        menu.Opening += (_, _) =>
        {
            alt.Enabled = vm.ActiveSession is not null;
            alt.Checked = vm.AltSpeed;
        };
        _icon.ContextMenuStrip = menu;
        _icon.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) ShowWindow(); };
        _icon.BalloonTipClicked += (_, _) => { ShowWindow(); _balloonClick?.Invoke(); };

        window.HideToTrayRequested += HideWindow;
        _app.Synced += OnSynced;
    }

    public void ShowWindow()
    {
        if (!_window.IsVisible) _window.Show();
        if (_window.WindowState == WindowState.Minimized) _window.WindowState = WindowState.Normal;
        _window.Activate();
        _window.Topmost = true; // bring to front even when another app has focus
        _window.Topmost = false;
        _window.Focus();
    }

    private bool _hintShown;

    private void HideWindow()
    {
        _window.Hide();
        if (_hintShown) return;
        _hintShown = true;
        _icon.ShowBalloonTip(4000, "QueBit", L.T("QueBit keeps running here. Right-click the icon to exit."), Forms.ToolTipIcon.None);
        _balloonClick = null;
    }

    private void OnSynced(ServerSession session, SyncResult r)
    {
        UpdateTooltip();
        if (r.IsFullUpdate) return; // first load / reconnect: nothing "just" happened
        var settings = _app.Settings;
        if (settings.NotifyCompleted && r.Completed.Count > 0)
        {
            var first = r.Completed[0];
            var text = r.Completed.Count == 1 ? first.Name : L.F("{0} and {1} more", first.Name, r.Completed.Count - 1);
            Notify(L.T("Download complete"), $"{text}\n{session.Name}", () => Reveal(session, first.Hash));
        }
        if (settings.NotifyErrors && r.Failed.Count > 0)
        {
            var first = r.Failed[0];
            Notify(L.T("Torrent error"), $"{first.Name}\n{session.Name}", () => Reveal(session, first.Hash), Forms.ToolTipIcon.Warning);
        }
    }

    private void Notify(string title, string text, Action onClick, Forms.ToolTipIcon icon = Forms.ToolTipIcon.None)
    {
        _balloonClick = onClick;
        _icon.ShowBalloonTip(5000, title, text, icon);
    }

    /// <summary>Shows the server and selects the torrent a notification was about.</summary>
    private void Reveal(ServerSession session, string hash)
    {
        if (_app.Servers.FirstOrDefault(s => s.Session == session) is { } item) _vm.SelectedServer = item;
        _vm.SelectedSidebarItem = _vm.Sidebar.FirstOrDefault(i => i.Filter == QueBit.Core.SidebarFilter.All);
        if (_vm.Row(hash) is { } row)
        {
            _window.Grid.SelectedItem = row;
            _window.Grid.ScrollIntoView(row);
        }
    }

    /// <summary>Totals of all connected servers, e.g. "QueBit ↓ 12.3 MB/s ↑ 1.1 MB/s".</summary>
    private void UpdateTooltip()
    {
        long down = 0, up = 0;
        foreach (var s in _app.Servers.Select(i => i.Session).OfType<ServerSession>())
        {
            if (s.Status != SessionStatus.Connected) continue;
            var st = s.ServerState;
            down += st.DownloadSpeed;
            up += st.UploadSpeed;
        }
        var text = $"QueBit\n↓ {Fmt.Speed(down, true)}  ↑ {Fmt.Speed(up, true)}";
        _icon.Text = text.Length > 127 ? text[..127] : text;
    }

    public void Dispose()
    {
        _app.Synced -= OnSynced;
        _icon.Visible = false;
        _icon.Dispose();
    }
}
