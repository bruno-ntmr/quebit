using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using QueBit.App.Support;
using QueBit.App.ViewModels;
using QueBit.Core;
using Wpf.Ui.Controls;
using DataGrid = System.Windows.Controls.DataGrid;
using MenuItem = System.Windows.Controls.MenuItem;

namespace QueBit.App;

public partial class MainWindow : FluentWindow
{
    private readonly MainViewModel _vm;
    private readonly AppSettings _settings;
    private readonly ContextMenu _columnsMenu;

    public MainWindow(MainViewModel vm)
    {
        _vm = vm;
        _settings = vm.App.Settings;
        DataContext = vm;
        FocusSearchCommand = new RelayCommand(() => { SearchBox.Focus(); SearchBox.SelectAll(); });
        AddFileCommand = new RelayCommand(() => OnAddFile(this, new RoutedEventArgs()));
        PasteLinkCommand = new RelayCommand(() => OnPasteLink(this, new RoutedEventArgs()));
        RefreshCommand = new RelayCommand(() => vm.ActiveSession?.Kick());
        SettingsCommand = new RelayCommand(() => OpenSettings());
        ToggleDetailsCommand = new RelayCommand(() => SetDetailsVisible(!_settings.DetailsVisible));
        InitializeComponent();

        RestoreLayout();
        MarkSortColumn();
        _columnsMenu = BuildColumnsMenu();
        vm.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(MainViewModel.View)) MarkSortColumn(); };
        vm.ActiveChanged += () => HasSelection = false;
        if (vm.Perf.Enabled) vm.Perf.Reported += line => Dispatcher.InvokeAsync(() => PerfText.Text = Shorten(line));
        Closing += OnClosing;
    }

    public ICommand FocusSearchCommand { get; }
    public ICommand AddFileCommand { get; }
    public ICommand PasteLinkCommand { get; }
    public ICommand RefreshCommand { get; }
    public ICommand SettingsCommand { get; }
    public ICommand ToggleDetailsCommand { get; }

    public static readonly DependencyProperty HasSelectionProperty =
        DependencyProperty.Register(nameof(HasSelection), typeof(bool), typeof(MainWindow));
    public bool HasSelection { get => (bool)GetValue(HasSelectionProperty); set => SetValue(HasSelectionProperty, value); }

    public DataGrid Grid => TorrentGrid;

    /// <summary>Set by the app when it really quits (tray menu "Exit", Windows shutdown).</summary>
    public bool Exiting { get; set; }

    /// <summary>Raised when closing should hide the window into the notification area instead.</summary>
    public event Action? HideToTrayRequested;

    private static string Shorten(string line)
    {
        var i = line.IndexOf("fps=", StringComparison.Ordinal);
        var j = line.IndexOf("jank", StringComparison.Ordinal);
        return i >= 0 && j > i ? line[i..j].Trim() : "";
    }

    // MARK: Layout persistence (columns, window, panels)

    private void RestoreLayout()
    {
        if (_settings.WindowWidth is { } w && _settings.WindowHeight is { } h && w > 400 && h > 300)
        {
            Width = w;
            Height = h;
            if (_settings.WindowLeft is { } left && _settings.WindowTop is { } top && IsOnScreen(left, top, w))
            {
                WindowStartupLocation = WindowStartupLocation.Manual;
                Left = left;
                Top = top;
            }
        }
        if (_settings.WindowMaximized) WindowState = WindowState.Maximized;
        SidebarColumn.Width = new GridLength(Math.Clamp(_settings.SidebarWidth, 170, 420));

        var byKey = TorrentGrid.Columns.ToDictionary(ColumnKey);
        foreach (var state in _settings.Columns.OrderBy(c => c.DisplayIndex))
        {
            if (!byKey.TryGetValue(state.Key, out var column)) continue;
            column.Visibility = state.Visible || state.Key == "Name" ? Visibility.Visible : Visibility.Collapsed;
            if (state.Key != "Name" && state.Width > 20) column.Width = new DataGridLength(state.Width);
            if (state.DisplayIndex >= 0 && state.DisplayIndex < TorrentGrid.Columns.Count) column.DisplayIndex = state.DisplayIndex;
        }

        SetDetailsVisible(_settings.DetailsVisible, save: false);
        if (Enum.TryParse<DetailsTab>(_settings.DetailsTab, out var tab)) DetailsTabs.SelectedIndex = (int)tab;
    }

    private static bool IsOnScreen(double left, double top, double width) =>
        left + width > SystemParameters.VirtualScreenLeft + 80 && left < SystemParameters.VirtualScreenLeft + SystemParameters.VirtualScreenWidth - 80
        && top >= SystemParameters.VirtualScreenTop - 10 && top < SystemParameters.VirtualScreenTop + SystemParameters.VirtualScreenHeight - 80;

    private static string ColumnKey(DataGridColumn c) => c.SortMemberPath;

    public void SaveLayout()
    {
        var bounds = WindowState == WindowState.Normal ? new Rect(Left, Top, Width, Height) : RestoreBounds;
        if (!bounds.IsEmpty)
        {
            _settings.WindowLeft = bounds.Left;
            _settings.WindowTop = bounds.Top;
            _settings.WindowWidth = bounds.Width;
            _settings.WindowHeight = bounds.Height;
        }
        _settings.WindowMaximized = WindowState == WindowState.Maximized;
        _settings.SidebarWidth = SidebarColumn.ActualWidth;
        _settings.Columns = TorrentGrid.Columns.Select(c => new ColumnState
        {
            Key = ColumnKey(c),
            Width = c.ActualWidth,
            Visible = c.Visibility == Visibility.Visible,
            DisplayIndex = c.DisplayIndex,
        }).ToList();
        if (!_vm.IsDemo) _settings.Save();
    }

    private void OnClosing(object? sender, CancelEventArgs e)
    {
        SaveLayout();
        if (!Exiting && _settings.CloseToTray && HideToTrayRequested is not null)
        {
            e.Cancel = true;
            HideToTrayRequested.Invoke();
        }
    }

    private void OnSidebarResized(object sender, DragCompletedEventArgs e) => _settings.SidebarWidth = SidebarColumn.ActualWidth;

    private void OnDetailsResized(object sender, DragCompletedEventArgs e)
    {
        if (DetailsRow.ActualHeight > 60) _settings.DetailsHeight = DetailsRow.ActualHeight;
    }

    private void SetDetailsVisible(bool visible, bool save = true)
    {
        if (save) _settings.DetailsVisible = visible;
        DetailsPanel.Visibility = DetailsSplitter.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        DetailsRow.Height = visible ? new GridLength(Math.Clamp(_settings.DetailsHeight, 120, 700)) : new GridLength(0);
        DetailsToggleIcon.Filled = visible;
        DetailsToggleIcon.SetResourceReference(ForegroundProperty, visible ? "SystemAccentColorPrimaryBrush" : "TextFillColorPrimaryBrush");
        DetailsToggle.Appearance = visible ? Wpf.Ui.Controls.ControlAppearance.Secondary : Wpf.Ui.Controls.ControlAppearance.Transparent;
        if (visible) DetailsToggle.SetResourceReference(BorderBrushProperty, "SystemAccentColorPrimaryBrush");
        else DetailsToggle.BorderBrush = Brushes.Transparent;
    }

    private void OnToggleDetails(object sender, RoutedEventArgs e) => SetDetailsVisible(!_settings.DetailsVisible);
    /// <summary>Esc clears the tracker filter.</summary>
    private void OnTrackerFilterKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape && sender is System.Windows.Controls.TextBox { Text.Length: > 0 } box) { box.Clear(); e.Handled = true; }
    }

    private void OnClearTrackerFilter(object sender, RoutedEventArgs e) => _vm.TrackerQuery = "";

    private void OnHideDetails(object sender, RoutedEventArgs e) => SetDetailsVisible(false);

    /// <summary>Esc: clears the search box when it has text and focus, otherwise hides the details panel.</summary>
    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.Handled || e.Key != Key.Escape) return;
        if (SearchBox.IsKeyboardFocusWithin && SearchBox.Text.Length > 0) { SearchBox.Text = ""; e.Handled = true; }
        else if (_settings.DetailsVisible) { SetDetailsVisible(false); e.Handled = true; }
    }

    private void OnDetailsTabChanged(object sender, SelectionChangedEventArgs e)
    {
        if (e.OriginalSource == DetailsTabs && DetailsTabs.SelectedIndex >= 0) _vm.Details.Tab = (DetailsTab)DetailsTabs.SelectedIndex;
    }

    // MARK: Column chooser (right-click a header, like Explorer's details view)

    private void OnGridRightClick(object sender, MouseButtonEventArgs e)
    {
        for (var d = e.OriginalSource as DependencyObject; d is not null; d = VisualTreeHelper.GetParent(d))
        {
            if (d is DataGridColumnHeader)
            {
                foreach (MenuItem item in _columnsMenu.Items)
                    item.IsChecked = ((DataGridColumn)item.Tag).Visibility == Visibility.Visible;
                _columnsMenu.PlacementTarget = TorrentGrid;
                _columnsMenu.IsOpen = true;
                e.Handled = true;
                return;
            }
            if (d is DataGridRow) return;
        }
    }

    private ContextMenu BuildColumnsMenu()
    {
        var menu = new ContextMenu();
        foreach (var column in TorrentGrid.Columns)
        {
            var item = new MenuItem
            {
                Header = column.Header is "#" ? L.T("Queue position") : column.Header,
                IsCheckable = true, StaysOpenOnClick = true, Tag = column,
                IsEnabled = ColumnKey(column) != "Name",
            };
            item.Click += (_, _) => column.Visibility = item.IsChecked ? Visibility.Visible : Visibility.Collapsed;
            menu.Items.Add(item);
        }
        return menu;
    }

    // MARK: Sorting — a typed comparer; WPF's reflection sort is bypassed.

    private void OnSorting(object sender, DataGridSortingEventArgs e)
    {
        e.Handled = true;
        var key = e.Column.SortMemberPath;
        var direction = e.Column.SortDirection == ListSortDirection.Ascending ? ListSortDirection.Descending : ListSortDirection.Ascending;
        if (e.Column.SortDirection is null && key is not ("Name" or "Category" or "TagsText" or "SavePath" or "TrackerHost" or "QueueSortKey"))
            direction = ListSortDirection.Descending; // numbers: biggest first on the first click
        SortBy(key, direction);
    }

    private void MarkSortColumn()
    {
        foreach (var c in TorrentGrid.Columns)
            c.SortDirection = c.SortMemberPath == _vm.SortKey ? _vm.SortDirection : null;
    }

    public void SortBy(string key, ListSortDirection direction)
    {
        _vm.SetSort(key, direction);
        MarkSortColumn();
    }

    // MARK: Selection & commands

    private List<string> SelectedHashes() => TorrentGrid.SelectedItems.OfType<TorrentRow>().Select(r => r.Hash).ToList();
    private List<TorrentRow> SelectedRows() => TorrentGrid.SelectedItems.OfType<TorrentRow>().ToList();

    private void OnSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        var n = TorrentGrid.SelectedItems.Count;
        _vm.SelectedCount = n;
        HasSelection = n > 0;
        _vm.Details.Show(n == 1 ? TorrentGrid.SelectedItem as TorrentRow : null, n);
    }

    private async void OnStart(object sender, RoutedEventArgs e)
    {
        var h = SelectedHashes();
        if (h.Count > 0) await _vm.RunAsync(b => b.StartAsync(h));
    }

    private async void OnStop(object sender, RoutedEventArgs e)
    {
        var h = SelectedHashes();
        if (h.Count > 0) await _vm.RunAsync(b => b.StopAsync(h));
    }

    private async void OnForceStart(object sender, RoutedEventArgs e)
    {
        var h = SelectedHashes();
        if (h.Count > 0) await _vm.RunAsync(b => b.SetForceStartAsync(h, true));
    }

    private async void OnRecheck(object sender, RoutedEventArgs e)
    {
        var h = SelectedHashes();
        if (h.Count > 0) await _vm.RunAsync(b => b.RecheckAsync(h));
    }

    private async void OnReannounce(object sender, RoutedEventArgs e)
    {
        var h = SelectedHashes();
        if (h.Count > 0) await _vm.RunAsync(b => b.ReannounceAsync(h));
    }

    private void OnCopyName(object sender, RoutedEventArgs e)
    {
        var rows = SelectedRows();
        if (rows.Count > 0) Clipboard.SetText(string.Join(Environment.NewLine, rows.Select(r => r.Name)));
    }

    private void OnCopyMagnet(object sender, RoutedEventArgs e)
    {
        var links = SelectedRows().Select(r => r.Torrent.MagnetUri).Where(m => m.Length > 0).ToList();
        if (links.Count > 0) Clipboard.SetText(string.Join(Environment.NewLine, links));
    }

    private async void OnDelete(object sender, RoutedEventArgs e)
    {
        var rows = SelectedRows();
        if (rows.Count == 0) return;
        var what = rows.Count == 1 ? $"«{rows[0].Name}»" : L.Torrents(rows.Count);
        var box = new Wpf.Ui.Controls.MessageBox
        {
            Title = L.T("Remove torrents"),
            Content = L.F("Remove {0} from the server?", what) + "\n" + L.T("Removing with files also deletes the downloaded data on the server."),
            PrimaryButtonText = L.T("Remove"),
            SecondaryButtonText = L.T("Remove with files"),
            CloseButtonText = L.T("Cancel"),
            Owner = this,
        };
        var result = await box.ShowDialogAsync();
        if (result == Wpf.Ui.Controls.MessageBoxResult.None) return;
        var hashes = rows.Select(r => r.Hash).ToList();
        await _vm.RunAsync(b => b.DeleteAsync(hashes, deleteFiles: result == Wpf.Ui.Controls.MessageBoxResult.Secondary));
    }

    private void OnGridKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Delete) { OnDelete(sender, e); e.Handled = true; }
        else if (e.Key == Key.Enter) { OnOpen(sender, e); e.Handled = true; }
        else if (e.Key == Key.F2) { OnRename(sender, e); e.Handled = true; }
        else if (e.Key == Key.Space && Keyboard.Modifiers == ModifierKeys.None)
        {
            // Space toggles start/stop, quick for a single torrent.
            var rows = SelectedRows();
            if (rows.Count == 0) return;
            if (rows.All(r => r.Torrent.State.IsStopped)) OnStart(sender, e); else OnStop(sender, e);
            e.Handled = true;
        }
    }

    /// <summary>
    /// Windows habit: clicking a torrent always shows its details, even after the panel was closed (× or Esc hide it
    /// only until the next click).
    /// </summary>
    private void OnGridLeftClick(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is FrameworkElement { DataContext: TorrentRow } && !_settings.DetailsVisible) SetDetailsVisible(true);
    }

    /// <summary>
    /// Double-click opens the download on this PC (needs the server's folder mapped in Settings): a finished file with
    /// its app, a folder in Explorer, even unfinished; an unfinished single file is only shown selected in its folder,
    /// since apps choke on half a file. Not reachable → the details panel.
    /// </summary>
    private void OnRowDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is not FrameworkElement { DataContext: TorrentRow row }) return;
        var path = LocalPath(row);
        if (path is not null && Directory.Exists(path)) OpenPath(path);
        else if (path is not null && File.Exists(path))
        {
            if (row.Progress >= 1) OpenPath(path);
            else Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
        }
        else if (!_settings.DetailsVisible) SetDetailsVisible(true);
    }

    private async void OnToggleAltSpeed(object sender, RoutedEventArgs e) => await _vm.RunAsync(b => b.ToggleAltSpeedLimitsAsync());

    // MARK: Local files (server folder mapped to a share or drive in the server's settings)

    private string? LocalPath(TorrentRow row) =>
        _vm.SelectedServer?.Config.LocalPathFor(row.Torrent.ContentPath.Length > 0 ? row.Torrent.ContentPath : row.Torrent.SavePath);

    private void OnRowMenuOpened(object sender, RoutedEventArgs e)
    {
        var mapped = _vm.SelectedServer?.Config.HasLocalFolders == true && SelectedRows().Count == 1;
        OpenMenuItem.Visibility = ShowInFolderMenuItem.Visibility = mapped ? Visibility.Visible : Visibility.Collapsed;
        FillCategoryMenu();
    }

    private void OnOpen(object sender, RoutedEventArgs e)
    {
        if (SelectedRows() is [var row] && LocalPath(row) is { } path) OpenPath(path);
    }

    private void OnShowInFolder(object sender, RoutedEventArgs e)
    {
        if (SelectedRows() is not [var row] || LocalPath(row) is not { } path) return;
        if (File.Exists(path) || Directory.Exists(path))
            Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
        else if (Path.GetDirectoryName(path) is { } dir && Directory.Exists(dir)) OpenPath(dir);
        else ShowNotFound(path);
    }

    private void OnOpenInfoPath(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkContentElement { DataContext: InfoLine { LocalPath: { } path } }) OpenPath(path);
    }

    private void OpenPath(string path)
    {
        if (!File.Exists(path) && !Directory.Exists(path)) { ShowNotFound(path); return; }
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
        catch (Win32Exception ex) { _ = ShowMessage(L.T("Can’t open"), ex.Message); }
    }

    private void ShowNotFound(string path) =>
        _ = ShowMessage(L.T("Not found on this PC"), L.F("{0} is not reachable. Check the server’s file access settings.", path));

    private Task ShowMessage(string title, string text) =>
        new Wpf.Ui.Controls.MessageBox { Title = title, Content = text, CloseButtonText = L.T("OK"), Owner = this }.ShowDialogAsync();

    private async void OnFilePriority(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuItem { Tag: string tag } || !Enum.TryParse<FilePriority>(tag, out var priority)) return;
        var files = FilesTree.SelectedItems.OfType<FileNode>().SelectMany(n => n.Files).Distinct().ToList();
        await _vm.Details.SetPriorityAsync(files, priority);
    }

    // MARK: Adding torrents

    private void OnAddFile(object sender, RoutedEventArgs e)
    {
        if (_vm.ActiveSession is null) return;
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Filter = L.T("Torrent files") + " (*.torrent)|*.torrent|" + L.T("All files") + " (*.*)|*.*",
            Multiselect = true,
            Title = L.T("Add torrents"),
        };
        if (dialog.ShowDialog(this) == true) OpenAddDialog(dialog.FileNames, []);
    }

    /// <summary>Every way of adding (button, drop, paste, command line, second start) ends in the Add dialog.</summary>
    public void OpenAddDialog(IEnumerable<string> files, IEnumerable<string> links)
    {
        if (_vm.ActiveSession is not { } session)
        {
            _ = ShowMessage(L.T("Add torrents"), L.T("Add a server first."));
            return;
        }
        var window = new AddTorrentWindow(new AddTorrentViewModel(_vm, session, files, links)) { Owner = this };
        window.ShowDialog();
        if (!_vm.IsDemo) _settings.Save();
    }

    public Task AddFilesAsync(IEnumerable<string> paths) { OpenAddDialog(paths, []); return Task.CompletedTask; }
    public Task AddLinksAsync(IReadOnlyList<string> links) { OpenAddDialog([], links); return Task.CompletedTask; }

    private void OnPasteLink(object sender, RoutedEventArgs e)
    {
        if (_vm.ActiveSession is null) return;
        var text = Clipboard.ContainsText() ? Clipboard.GetText().Trim() : "";
        var links = text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Where(l => l.StartsWith("magnet:", StringComparison.OrdinalIgnoreCase)
                        || l.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
                        || l.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            .ToList();
        OpenAddDialog([], links); // empty clipboard: the dialog opens with an empty links field
    }

    private void OnDragOver(object sender, DragEventArgs e)
    {
        e.Effects = _vm.ActiveSession is not null && (e.Data.GetDataPresent(DataFormats.FileDrop) || e.Data.GetDataPresent(DataFormats.Text))
            ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private async void OnDrop(object sender, DragEventArgs e)
    {
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files)
            await AddFilesAsync(files.Where(f => f.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase)));
        else if (e.Data.GetData(DataFormats.Text) is string text && text.Trim().StartsWith("magnet:", StringComparison.OrdinalIgnoreCase))
            await AddLinksAsync([text.Trim()]);
    }

    // MARK: Queue, limits, category, rename, location

    private async void OnQueue(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: string tag } || !Enum.TryParse<QueueMove>(tag, out var move)) return;
        var h = SelectedHashes();
        if (h.Count > 0) await _vm.RunAsync(b => b.MoveInQueueAsync(h, move));
    }

    private static readonly long[] LimitPresets = [0, 256 << 10, 512 << 10, 1 << 20, 2 << 20, 5 << 20, 10 << 20, 20 << 20, 50 << 20];

    /// <summary>Global download / upload limits of the active mode (normal or alternative), like the Mac app's menus.</summary>
    private void OnLimitsMenu(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu { PlacementTarget = (UIElement)sender, Placement = PlacementMode.Bottom };
        void Section(string title, long current, Func<long, Func<ITorrentBackend, Task>> apply)
        {
            menu.Items.Add(new MenuItem { Header = title, IsEnabled = false, FontWeight = FontWeights.SemiBold });
            foreach (var v in LimitPresets)
            {
                var item = new MenuItem { Header = v == 0 ? L.T("Unlimited") : Fmt.Speed(v), IsCheckable = true, IsChecked = current == v };
                item.Click += async (_, _) => await _vm.RunAsync(apply(v));
                menu.Items.Add(item);
            }
        }
        Section(L.T("Download limit"), _vm.DownloadLimit, v => b => b.SetGlobalDownloadLimitAsync(v));
        menu.Items.Add(new Separator());
        Section(L.T("Upload limit"), _vm.UploadLimit, v => b => b.SetGlobalUploadLimitAsync(v));
        menu.Items.Add(new Separator());
        var alt = new MenuItem { Header = L.T("Alternative speed limits"), IsCheckable = true, IsChecked = _vm.AltSpeed };
        alt.Click += async (_, _) => await _vm.RunAsync(b => b.ToggleAltSpeedLimitsAsync());
        menu.Items.Add(alt);
        menu.IsOpen = true;
    }

    private void OnServerPreferences(object sender, RoutedEventArgs e)
    {
        if (_vm.ActiveSession is not { } session) return;
        new ServerPreferencesWindow(session) { Owner = this }.ShowDialog();
    }

    private void FillCategoryMenu()
    {
        CategoryMenu.Items.Clear();
        var caps = _vm.ActiveSession?.Capabilities ?? BackendCapabilities.None;
        CategoryMenu.Visibility = caps.HasFlag(BackendCapabilities.Categories) ? Visibility.Visible : Visibility.Collapsed;
        var current = SelectedRows().Select(r => r.Category).Distinct().ToList();
        foreach (var name in new[] { "" }.Concat(_vm.Categories))
        {
            var item = new MenuItem
            {
                Header = name.Length == 0 ? L.T("Uncategorized") : name,
                IsCheckable = true, IsChecked = current is [var only] && only == name,
            };
            item.Click += async (_, _) =>
            {
                var h = SelectedHashes();
                await _vm.RunAsync(b => b.SetCategoryAsync(h, name));
            };
            CategoryMenu.Items.Add(item);
        }
        CategoryMenu.Items.Add(new Separator());
        var create = new MenuItem { Header = L.T("New category…") };
        create.Click += async (_, _) =>
        {
            if (await Prompt(L.T("New category"), L.T("Name"), "") is not { Length: > 0 } name) return;
            var h = SelectedHashes();
            await _vm.RunAsync(async b => { await b.CreateCategoryAsync(name); await b.SetCategoryAsync(h, name); });
        };
        CategoryMenu.Items.Add(create);
    }

    private async void OnRename(object sender, RoutedEventArgs e)
    {
        if (SelectedRows() is not [var row]) return;
        if (await Prompt(L.T("Rename torrent"), L.T("Name"), row.Name) is { Length: > 0 } name && name != row.Name)
            await _vm.RunAsync(b => b.RenameAsync(row.Hash, name));
    }

    private async void OnSetLocation(object sender, RoutedEventArgs e)
    {
        var rows = SelectedRows();
        if (rows.Count == 0) return;
        var initial = rows.Select(r => r.SavePath).Distinct().Count() == 1 ? rows[0].SavePath : "";
        if (await Prompt(L.T("Move to"), L.T("Folder on the server"), initial) is { Length: > 0 } path && path != initial)
        {
            var h = rows.Select(r => r.Hash).ToList();
            await _vm.RunAsync(b => b.SetLocationAsync(h, path));
        }
    }

    /// <summary>One-line text input in a Fluent message box; null when cancelled.</summary>
    private async Task<string?> Prompt(string title, string label, string initial)
    {
        var box = new Wpf.Ui.Controls.TextBox { Text = initial, MinWidth = 420 };
        var panel = new StackPanel();
        panel.Children.Add(new System.Windows.Controls.TextBlock { Text = label, Margin = new Thickness(0, 0, 0, 6) });
        panel.Children.Add(box);
        var dialog = new Wpf.Ui.Controls.MessageBox
        {
            Title = title, Content = panel, PrimaryButtonText = L.T("OK"), CloseButtonText = L.T("Cancel"), Owner = this,
        };
        dialog.Loaded += (_, _) => { box.Focus(); box.SelectAll(); };
        return await dialog.ShowDialogAsync() == Wpf.Ui.Controls.MessageBoxResult.Primary ? box.Text.Trim() : null;
    }

    // MARK: Updates

    private QueBit.App.Shell.Updater? _updater;

    public void AttachUpdater(QueBit.App.Shell.Updater updater)
    {
        _updater = updater;
        updater.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName != nameof(updater.ReadyVersion)) return;
            Dispatcher.InvokeAsync(() =>
            {
                UpdateButton.Visibility = updater.IsReady ? Visibility.Visible : Visibility.Collapsed;
                UpdateButton.Content = L.F("Restart to update to {0}", updater.ReadyVersion ?? "");
            });
        };
    }

    private void OnRestartToUpdate(object sender, RoutedEventArgs e)
    {
        Exiting = true;
        SaveLayout();
        _updater?.RestartToUpdate();
    }

        // MARK: Settings

    private void OnSettings(object sender, RoutedEventArgs e) => OpenSettings();
    private void OnServerSettings(object sender, RoutedEventArgs e) => OpenSettings(_vm.SelectedServer);
    private void OnAddServer(object sender, RoutedEventArgs e) => OpenSettings(addNew: true);

    public void OpenSettings(ServerItem? select = null, bool addNew = false)
    {
        var window = new SettingsWindow(_vm.App, select ?? _vm.SelectedServer, addNew) { Owner = this };
        window.ShowDialog();
        if (_vm.SelectedServer is null && _vm.Servers.FirstOrDefault() is { } first) _vm.SelectedServer = first;
    }
}
