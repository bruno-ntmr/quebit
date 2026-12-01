using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using QueBit.App.Support;
using QueBit.App.ViewModels;
using QueBit.Core;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace QueBit.App;

/// <summary>
/// The torrent server's own settings (qBittorrent preferences; Transmission maps its session settings to the same
/// keys). Built from a schema: only keys the server reported are shown, and only changed keys are sent back.
/// </summary>
public sealed class ServerPreferencesWindow : FluentWindow
{
    private enum Kind { Bool, Int, Double, Text, Speed, Choice }

    private sealed record Field(string Key, string Label, Kind Kind, (int Value, string Title)[]? Choices = null, string? StringChoice = null);

    private sealed record Section(string Title, Field[] Fields);

    private static (int, string)[] Days =>
    [
        (0, L.T("Every day")), (1, L.T("Weekdays")), (2, L.T("Weekends")), (3, L.T("Monday")), (4, L.T("Tuesday")),
        (5, L.T("Wednesday")), (6, L.T("Thursday")), (7, L.T("Friday")), (8, L.T("Saturday")), (9, L.T("Sunday")),
    ];

    private static (string Tab, Section[] Sections)[] Schema =>
    [
        (L.T("Downloads"),
        [
            new(L.T("Saving"),
            [
                new("save_path", L.T("Default save path"), Kind.Text),
                new("temp_path_enabled", L.T("Keep incomplete torrents in"), Kind.Bool),
                new("temp_path", L.T("Folder"), Kind.Text),
                new("incomplete_files_ext", L.T("Append an extension to incomplete files"), Kind.Bool),
                new("preallocate_all", L.T("Pre-allocate disk space for all files"), Kind.Bool),
            ]),
            new(L.T("Adding Torrents"),
            [
                new("add_stopped_enabled", L.T("Do not start the download automatically"), Kind.Bool),
                new("start_paused_enabled", L.T("Do not start the download automatically"), Kind.Bool),
                new("add_to_top_of_queue", L.T("Add to top of queue"), Kind.Bool),
                new("torrent_content_layout", L.T("Content layout"), Kind.Choice, StringChoice: "Original|Subfolder|NoSubfolder"),
                new("torrent_stop_condition", L.T("Stop condition"), Kind.Choice, StringChoice: "None|MetadataReceived|FilesChecked"),
            ]),
        ]),
        (L.T("Speed"),
        [
            new(L.T("Global Limits"),
            [
                new("dl_limit", L.T("Download, KB/s"), Kind.Speed),
                new("up_limit", L.T("Upload, KB/s"), Kind.Speed),
            ]),
            new(L.T("Alternative Limits"),
            [
                new("alt_dl_limit", L.T("Download, KB/s"), Kind.Speed),
                new("alt_up_limit", L.T("Upload, KB/s"), Kind.Speed),
                new("scheduler_enabled", L.T("Use alternative limits on schedule"), Kind.Bool),
                new("schedule_from_hour", L.T("From, hour"), Kind.Int),
                new("schedule_from_min", L.T("From, minute"), Kind.Int),
                new("schedule_to_hour", L.T("To, hour"), Kind.Int),
                new("schedule_to_min", L.T("To, minute"), Kind.Int),
                new("scheduler_days", L.T("Days"), Kind.Choice, Days),
            ]),
            new(L.T("Rate Limit Settings"),
            [
                new("limit_utp_rate", L.T("Apply limits to µTP"), Kind.Bool),
                new("limit_tcp_overhead", L.T("Apply limits to transport overhead"), Kind.Bool),
                new("limit_lan_peers", L.T("Apply limits to peers on LAN"), Kind.Bool),
            ]),
        ]),
        (L.T("BitTorrent"),
        [
            new(L.T("Queue"),
            [
                new("queueing_enabled", L.T("Torrent queueing"), Kind.Bool),
                new("max_active_downloads", L.T("Maximum active downloads"), Kind.Int),
                new("max_active_uploads", L.T("Maximum active uploads"), Kind.Int),
                new("max_active_torrents", L.T("Maximum active torrents"), Kind.Int),
                new("dont_count_slow_torrents", L.T("Do not count slow torrents in these limits"), Kind.Bool),
            ]),
            new(L.T("Seeding Limits"),
            [
                new("max_ratio_enabled", L.T("Stop at ratio"), Kind.Bool),
                new("max_ratio", L.T("Ratio"), Kind.Double),
                new("max_seeding_time_enabled", L.T("Stop after seeding for"), Kind.Bool),
                new("max_seeding_time", L.T("Minutes"), Kind.Int),
                new("max_inactive_seeding_time_enabled", L.T("Stop after inactive seeding for"), Kind.Bool),
                new("max_inactive_seeding_time", L.T("Minutes"), Kind.Int),
                new("max_ratio_act", L.T("Then"), Kind.Choice,
                    [(0, L.T("Stop torrent")), (1, L.T("Remove torrent")), (3, L.T("Remove torrent and its files")), (2, L.T("Enable super seeding"))]),
            ]),
        ]),
        (L.T("Connection"),
        [
            new(L.T("Listening Port"),
            [
                new("listen_port", L.T("Port for incoming connections"), Kind.Int),
                new("random_port", L.T("Use a random port on each start"), Kind.Bool),
                new("upnp", L.T("Use UPnP / NAT-PMP port forwarding"), Kind.Bool),
            ]),
            new(L.T("Connections Limits"),
            [
                new("max_connec", L.T("Global maximum connections"), Kind.Int),
                new("max_connec_per_torrent", L.T("Maximum connections per torrent"), Kind.Int),
                new("max_uploads", L.T("Global maximum upload slots"), Kind.Int),
                new("max_uploads_per_torrent", L.T("Maximum upload slots per torrent"), Kind.Int),
            ]),
            new(L.T("Privacy"),
            [
                new("dht", L.T("DHT (decentralized network)"), Kind.Bool),
                new("pex", L.T("Peer Exchange (PeX)"), Kind.Bool),
                new("lsd", L.T("Local Peer Discovery"), Kind.Bool),
                new("encryption", L.T("Encryption"), Kind.Choice,
                    [(0, L.T("Prefer encryption")), (1, L.T("Require encryption")), (2, L.T("Allow encryption"))]),
                new("anonymous_mode", L.T("Anonymous mode"), Kind.Bool),
            ]),
        ]),
    ];

    private readonly ServerSession _session;
    private readonly Dictionary<string, Func<JsonValue?>> _readers = [];
    private JObject _original = [];
    private readonly Grid _content = new();
    private readonly System.Windows.Controls.TextBlock _status = new() { VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
    private readonly Wpf.Ui.Controls.Button _save;

    public ServerPreferencesWindow(ServerSession session)
    {
        _session = session;
        Title = L.F("Server settings — {0}", session.Name);
        Width = 720;
        Height = 680;
        MinWidth = 600;
        MinHeight = 480;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;
        ExtendsContentIntoTitleBar = true;
        WindowBackdropType = WindowBackdropType.Mica;

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition());
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.Children.Add(new TitleBar { Title = Title, ShowMinimize = false, ShowMaximize = false });

        Grid.SetRow(_content, 1);
        _content.Children.Add(new ProgressRing { IsIndeterminate = true, Width = 36, Height = 36 });
        root.Children.Add(_content);

        _save = new Wpf.Ui.Controls.Button { Content = L.T("Save"), Appearance = ControlAppearance.Primary, MinWidth = 96, Margin = new Thickness(8, 0, 0, 0), IsEnabled = false, IsDefault = true };
        _save.Click += async (_, _) => await SaveAsync();
        var cancel = new Wpf.Ui.Controls.Button { Content = L.T("Cancel"), MinWidth = 96, Margin = new Thickness(8, 0, 0, 0), IsCancel = true };
        cancel.Click += (_, _) => Close();
        var buttons = new StackPanel { Orientation = Orientation.Horizontal };
        buttons.Children.Add(cancel);
        buttons.Children.Add(_save);
        var bar = new DockPanel { LastChildFill = true };
        DockPanel.SetDock(buttons, Dock.Right);
        bar.Children.Add(buttons);
        bar.Children.Add(_status);
        var footer = new Border
        {
            Child = bar, Padding = new Thickness(20, 12, 20, 12), BorderThickness = new Thickness(0, 1, 0, 0),
        };
        footer.SetResourceReference(Border.BorderBrushProperty, "DividerStrokeColorDefaultBrush");
        Grid.SetRow(footer, 2);
        root.Children.Add(footer);
        Content = root;

        Loaded += async (_, _) => await LoadAsync();
    }

    private async Task LoadAsync()
    {
        try
        {
            _original = await _session.Backend.PreferencesAsync();
            Build();
            _save.IsEnabled = true;
        }
        catch (Exception e)
        {
            _content.Children.Clear();
            _content.Children.Add(new TextBlock { Text = Fmt.ErrorMessage(e), Margin = new Thickness(24), TextWrapping = TextWrapping.Wrap });
        }
    }

    private void Build()
    {
        _content.Children.Clear();
        var tabs = new TabControl { Margin = new Thickness(12, 0, 12, 0) };
        foreach (var (tabTitle, sections) in Schema)
        {
            var panel = new StackPanel { Margin = new Thickness(8, 4, 22, 16) };
            foreach (var section in sections)
            {
                var present = section.Fields.Where(f => _original.ContainsKey(f.Key)).ToList();
                if (present.Count == 0) continue;
                var header = new TextBlock { Text = section.Title, FontWeight = FontWeights.SemiBold, FontSize = 15, Margin = new Thickness(0, 16, 0, 6) };
                panel.Children.Add(header);
                foreach (var field in present) panel.Children.Add(Control(field));
            }
            if (panel.Children.Count == 0) continue;
            tabs.Items.Add(new TabItem { Header = tabTitle, Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto } });
        }
        tabs.SelectedIndex = 0;
        _content.Children.Add(tabs);
    }

    private FrameworkElement Control(Field f)
    {
        var value = _original[f.Key];
        switch (f.Kind)
        {
            case Kind.Bool:
            {
                var box = new CheckBox { Content = f.Label, IsChecked = value.AsBool == true, Margin = new Thickness(0, 4, 0, 4) };
                _readers[f.Key] = () => JsonValue.Of(box.IsChecked == true);
                return box;
            }
            case Kind.Choice:
            {
                var combo = new ComboBox { MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left };
                if (f.StringChoice is { } options)
                {
                    foreach (var o in options.Split('|')) combo.Items.Add(new ComboBoxItem { Content = L.T(Humanize(o)), Tag = o });
                    combo.SelectedItem = combo.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == value.AsString);
                    _readers[f.Key] = () => combo.SelectedItem is ComboBoxItem { Tag: string t } ? JsonValue.Of(t) : null;
                }
                else
                {
                    foreach (var (v, title) in f.Choices!) combo.Items.Add(new ComboBoxItem { Content = title, Tag = v });
                    combo.SelectedItem = combo.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (int)i.Tag == value.AsInt);
                    _readers[f.Key] = () => combo.SelectedItem is ComboBoxItem { Tag: int t } ? JsonValue.Of(t) : null;
                }
                return Labeled(f.Label, combo);
            }
            default:
            {
                var text = f.Kind switch
                {
                    Kind.Speed => ((value.AsInt64 ?? 0) <= 0 ? 0 : value.AsInt64!.Value / 1024).ToString(CultureInfo.CurrentCulture),
                    Kind.Double => (value.AsDouble ?? 0).ToString(CultureInfo.CurrentCulture),
                    Kind.Int => (value.AsInt64 ?? 0).ToString(CultureInfo.CurrentCulture),
                    _ => value.AsString ?? "",
                };
                var box = new TextBox { Text = text, MinWidth = f.Kind == Kind.Text ? 420 : 140, HorizontalAlignment = HorizontalAlignment.Left };
                if (f.Kind == Kind.Speed) box.PlaceholderText = L.T("0 means unlimited.");
                _readers[f.Key] = () => Parse(f.Kind, box.Text);
                return Labeled(f.Label, box);
            }
        }
    }

    private static string Humanize(string option) => option switch
    {
        "NoSubfolder" => "Don't create subfolder",
        "Subfolder" => "Create subfolder",
        "MetadataReceived" => "Metadata received",
        "FilesChecked" => "Files checked",
        _ => option,
    };

    private static JsonValue? Parse(Kind kind, string text)
    {
        var t = text.Trim().Replace(',', '.');
        switch (kind)
        {
            case Kind.Text: return JsonValue.Of(text.Trim());
            case Kind.Double: return double.TryParse(t, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? JsonValue.Of(d) : null;
            case Kind.Speed: return long.TryParse(t, NumberStyles.Integer, CultureInfo.InvariantCulture, out var kb) ? JsonValue.Of(Math.Max(0, kb) * 1024) : null;
            default: return long.TryParse(t, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) ? JsonValue.Of(n) : null;
        }
    }

    private static FrameworkElement Labeled(string label, FrameworkElement control)
    {
        var panel = new StackPanel { Margin = new Thickness(0, 6, 0, 4) };
        panel.Children.Add(new TextBlock { Text = label, Margin = new Thickness(0, 0, 0, 4) });
        panel.Children.Add(control);
        return panel;
    }

    private async Task SaveAsync()
    {
        var changed = new JObject();
        foreach (var (key, read) in _readers)
        {
            if (read() is not { } v) { _status.Text = L.T("Check the highlighted numbers."); return; }
            var old = _original[key];
            var same = v.Kind == JsonKind.Number && old.AsDouble is { } o ? Math.Abs(o - (v.AsDouble ?? 0)) < 1e-9 : v.Equals(old);
            if (!same) changed[key] = v;
        }
        if (changed.Count == 0) { Close(); return; }
        _save.IsEnabled = false;
        try
        {
            await _session.Backend.SetPreferencesAsync(changed);
            _session.Kick();
            Close();
        }
        catch (Exception e)
        {
            _status.Text = Fmt.ErrorMessage(e);
            _status.SetResourceReference(TextBlock.ForegroundProperty, "StatusErrorBrush");
            _save.IsEnabled = true;
        }
    }
}
