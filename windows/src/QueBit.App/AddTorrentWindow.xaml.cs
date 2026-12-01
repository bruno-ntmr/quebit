using System.Collections.ObjectModel;
using System.Windows;
using System.Windows.Controls;
using QueBit.App.Support;
using QueBit.App.ViewModels;
using Wpf.Ui.Controls;

namespace QueBit.App;

public partial class AddTorrentWindow : FluentWindow
{
    private readonly AddTorrentViewModel _vm;

    public AddTorrentWindow(AddTorrentViewModel vm)
    {
        _vm = vm;
        DataContext = vm;
        InitializeComponent();
        vm.Done += () => { DialogResult = true; };
        BrowseButton.Visibility = vm.CanBrowseServer || vm.Config.HasLocalFolders ? Visibility.Visible : Visibility.Collapsed;
        LocationChanged += (_, _) => vm.CloseSuggestions(); // a popup doesn't follow its window
        Loaded += async (_, _) => await vm.LoadDefaultsAsync();
    }

    private void OnChooseFiles(object sender, RoutedEventArgs e)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Filter = L.T("Torrent files") + " (*.torrent)|*.torrent|" + L.T("All files") + " (*.*)|*.*",
            Multiselect = true,
        };
        if (dialog.ShowDialog(this) == true) foreach (var f in dialog.FileNames) _vm.AddFile(f);
    }

    private void OnDrop(object sender, DragEventArgs e)
    {
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files)
            foreach (var f in files.Where(f => f.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase))) _vm.AddFile(f);
        else if (e.Data.GetData(DataFormats.Text) is string text)
            _vm.Links = (_vm.Links.Length > 0 ? _vm.Links + Environment.NewLine : "") + text.Trim();
    }

    private void OnRemoveSource(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: TorrentSource s }) _vm.RemoveSource(s);
    }

    private void OnSelectAll(object sender, RoutedEventArgs e) => _vm.SetAllFiles(true);
    private void OnSelectNone(object sender, RoutedEventArgs e) => _vm.SetAllFiles(false);
    private async void OnAdd(object sender, RoutedEventArgs e) => await _vm.AddAsync();
    private async void OnFinishMagnet(object sender, RoutedEventArgs e) => await _vm.FinishMagnetAsync(allFiles: false);
    private async void OnDownloadAll(object sender, RoutedEventArgs e) => await _vm.FinishMagnetAsync(allFiles: true);
    private async void OnRemovePending(object sender, RoutedEventArgs e) => await _vm.RemovePendingAsync();
    private void OnCancel(object sender, RoutedEventArgs e) => DialogResult = false;

    // MARK: Save path suggestions

    private bool _accepting;

    private async void OnSavePathTyped(object sender, TextChangedEventArgs e)
    {
        if (_accepting || !SavePathBox.IsKeyboardFocusWithin) return;
        await _vm.SuggestAsync(SavePathBox.Text);
    }

    private async void OnShowRecent(object sender, RoutedEventArgs e)
    {
        if (_vm.SuggestionsOpen) { _vm.CloseSuggestions(); return; }
        SavePathBox.Focus();
        await _vm.SuggestAsync(SavePathBox.Text.Contains('/') ? SavePathBox.Text : "");
    }

    private void OnSavePathKey(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (!_vm.SuggestionsOpen) return;
        switch (e.Key)
        {
            case System.Windows.Input.Key.Down:
                SuggestList.SelectedIndex = Math.Min(SuggestList.SelectedIndex + 1, SuggestList.Items.Count - 1);
                SuggestList.ScrollIntoView(SuggestList.SelectedItem);
                e.Handled = true;
                break;
            case System.Windows.Input.Key.Up:
                SuggestList.SelectedIndex = Math.Max(SuggestList.SelectedIndex - 1, 0);
                SuggestList.ScrollIntoView(SuggestList.SelectedItem);
                e.Handled = true;
                break;
            case System.Windows.Input.Key.Enter or System.Windows.Input.Key.Tab when SuggestList.SelectedItem is string chosen:
                Accept(chosen, keepOpen: e.Key == System.Windows.Input.Key.Tab);
                e.Handled = true;
                break;
            case System.Windows.Input.Key.Escape:
                _vm.CloseSuggestions();
                e.Handled = true;
                break;
        }
    }

    private void OnSuggestionClicked(object sender, System.Windows.Input.MouseButtonEventArgs e)
    {
        if ((e.OriginalSource as FrameworkElement)?.DataContext is string chosen) Accept(chosen, keepOpen: false);
    }

    /// <summary>Puts the folder in the box. Tab goes on into it: "/data/movies/" and its subfolders are listed.</summary>
    private async void Accept(string path, bool keepOpen)
    {
        _accepting = true;
        _vm.SavePath = keepOpen ? path.TrimEnd('/') + "/" : path;
        _accepting = false;
        SavePathBox.Focus();
        SavePathBox.CaretIndex = SavePathBox.Text.Length;
        if (keepOpen) await _vm.SuggestAsync(_vm.SavePath);
        else _vm.CloseSuggestions();
    }

    private void OnSavePathLostFocus(object sender, System.Windows.Input.KeyboardFocusChangedEventArgs e)
    {
        if (!SuggestPopup.IsMouseOver) _vm.CloseSuggestions();
    }

    /// <summary>
    /// With the server's folder mapped to this PC (Settings › Servers › file access): the standard Explorer folder
    /// dialog, and the picked folder is translated back to the server path. Otherwise the list of server folders.
    /// </summary>
    private async void OnBrowse(object sender, RoutedEventArgs e)
    {
        _vm.CloseSuggestions();
        if (_vm.Config is { HasLocalFolders: true } config)
        {
            var serverPath = _vm.SavePath.Trim().Length > 0 ? _vm.SavePath.Trim() : _vm.DefaultSavePath;
            var start = config.LocalPathFor(serverPath) is { } p && System.IO.Directory.Exists(p) ? p : config.Folders[0].LocalPath;
            var roots = string.Join(", ", config.Folders.Select(f => f.LocalPath));
            var dialog = new Microsoft.Win32.OpenFolderDialog { Title = L.F("Choose a folder inside {0}", roots), InitialDirectory = start };
            if (dialog.ShowDialog(this) != true) return;
            if (config.ServerPathFor(dialog.FolderName) is { } chosen) { _vm.SavePath = chosen; return; }
            await new Wpf.Ui.Controls.MessageBox
            {
                Title = L.T("Choose Folder on Server"), Content = L.F("{0} is outside the folders shared with the server: {1}.", dialog.FolderName, roots),
                CloseButtonText = L.T("OK"), Owner = this,
            }.ShowDialogAsync();
            return;
        }
        await BrowseServerAsync();
    }

    /// <summary>Server folder picker (qBittorrent WebAPI ≥ 2.11): a simple list you walk down and up.</summary>
    private async Task BrowseServerAsync()
    {
        var current = _vm.SavePath.Trim().Length > 0 ? _vm.SavePath.Trim() : _vm.DefaultSavePath;
        var list = new ObservableCollection<string>();
        var pathText = new System.Windows.Controls.TextBlock { FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 8), TextTrimming = TextTrimming.CharacterEllipsis };
        var listBox = new ListBox { ItemsSource = list, Height = 300, Width = 460 };
        async Task Load(string path)
        {
            try
            {
                var dirs = await _vm.BrowseAsync(path);
                current = path;
                pathText.Text = path;
                list.Clear();
                foreach (var d in dirs.Order(StringComparer.CurrentCultureIgnoreCase)) list.Add(d);
            }
            catch (Exception ex) { pathText.Text = Fmt.ErrorMessage(ex); }
        }
        listBox.MouseDoubleClick += async (_, _) => { if (listBox.SelectedItem is string d) await Load(d); };
        var up = new Wpf.Ui.Controls.Button { Content = L.T("Parent folder"), Icon = new SymbolIcon(SymbolRegular.ArrowUp24), Margin = new Thickness(0, 0, 0, 8) };
        up.Click += async (_, _) =>
        {
            var trimmed = current.TrimEnd('/');
            var i = trimmed.LastIndexOf('/');
            await Load(i <= 0 ? "/" : trimmed[..i]);
        };
        var panel = new StackPanel();
        panel.Children.Add(up);
        panel.Children.Add(pathText);
        panel.Children.Add(listBox);
        await Load(current.Length > 0 ? current : "/");
        var box = new Wpf.Ui.Controls.MessageBox
        {
            Title = L.T("Choose Folder on Server"), Content = panel, PrimaryButtonText = L.T("Choose"), CloseButtonText = L.T("Cancel"), Owner = this,
        };
        if (await box.ShowDialogAsync() == Wpf.Ui.Controls.MessageBoxResult.Primary)
            _vm.SavePath = listBox.SelectedItem as string ?? current;
    }
}
