using System.Windows;
using System.Windows.Controls;
using QueBit.App.Support;
using QueBit.App.ViewModels;
using Wpf.Ui.Controls;

namespace QueBit.App;

public partial class SettingsWindow : FluentWindow
{
    private readonly AppModel _app;
    private bool _switching;

    public SettingsWindow(AppModel app, ServerItem? select = null, bool addNew = false)
    {
        _app = app;
        Editor = new ServerEditorViewModel(app);
        DataContext = this;
        InitializeComponent();

        var languages = new (string? Code, string Title)[] { (null, L.T("Same as Windows")), ("en", "English"), ("ru", "Русский") };
        foreach (var (code, title) in languages) LanguageBox.Items.Add(new ComboBoxItem { Content = title, Tag = code });
        LanguageBox.SelectedIndex = Array.FindIndex(languages, x => x.Code == app.Settings.Language);

        var themes = new (string Code, string Title)[] { ("system", L.T("Same as Windows")), ("light", L.T("Light")), ("dark", L.T("Dark")) };
        foreach (var (code, title) in themes) ThemeBox.Items.Add(new ComboBoxItem { Content = title, Tag = code });
        ThemeBox.SelectedIndex = Math.Max(0, Array.FindIndex(themes, t => t.Code == app.Settings.Theme));

        var sample = DateTimeOffset.Now;
        var dateFormats = new (string Code, string Title)[]
        {
            ("system", L.F("Same as Windows ({0})", sample.ToString("g", System.Globalization.CultureInfo.CurrentCulture))),
            ("iso", sample.ToString("yyyy-MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture)),
        };
        foreach (var (code, title) in dateFormats) DateFormatBox.Items.Add(new ComboBoxItem { Content = title, Tag = code });
        DateFormatBox.SelectedIndex = app.Settings.DateFormat == "iso" ? 1 : 0;

        VersionText.Text = L.F("QueBit {0}", App.Updates?.CurrentVersion ?? "dev")
                           + (App.Updates?.IsInstalled == true ? "" : " · " + L.T("not installed (development build)"));

        if (addNew || app.Servers.Count == 0) StartNew();
        else ServerList.SelectedItem = select ?? app.Servers.FirstOrDefault();
        Closing += async (_, e) =>
        {
            // Like the Mac app: what is on screen is what is kept. Unsaved valid edits are saved on close.
            if (Editor.IsDirty && Editor.CanSave && !Editor.IsNew)
            {
                e.Cancel = true;
                await Editor.SaveAsync();
                Close();
            }
            _app.Settings.Save();
        };
    }

    public ServerEditorViewModel Editor { get; }
    public IEnumerable<ServerItem> Servers => _app.Servers;
    public AppSettings Settings => _app.Settings;

    private void StartNew()
    {
        _switching = true;
        ServerList.SelectedItem = null;
        _switching = false;
        Editor.Load(null);
        ResetPasswordField();
    }

    private bool _resettingPassword;

    /// <summary>Clears the field after a load or save. Not an edit: an empty field means "keep the stored password".</summary>
    private void ResetPasswordField()
    {
        _resettingPassword = true;
        PasswordField.Password = "";
        _resettingPassword = false;
        PasswordField.PlaceholderText = Editor.HasStoredPassword ? L.T("Saved — type to change") : "";
    }

    private async void OnServerSelected(object sender, SelectionChangedEventArgs e)
    {
        if (_switching) return;
        if (Editor.IsDirty && Editor.CanSave) await Editor.SaveAsync();
        if (ServerList.SelectedItem is ServerItem item)
        {
            Editor.Load(item.Config);
            ResetPasswordField();
        }
    }

    private void OnAddServer(object sender, RoutedEventArgs e) => StartNew();

    private async void OnRemoveServer(object sender, RoutedEventArgs e)
    {
        if (ServerList.SelectedItem is not ServerItem item) return;
        var box = new Wpf.Ui.Controls.MessageBox
        {
            Title = L.F("Remove server “{0}”?", item.Name),
            Content = L.T("Torrents on the server are not affected."),
            PrimaryButtonText = L.T("Remove"),
            CloseButtonText = L.T("Cancel"),
            Owner = this,
        };
        if (await box.ShowDialogAsync() != Wpf.Ui.Controls.MessageBoxResult.Primary) return;
        await _app.RemoveAsync(item);
        if (_app.Servers.FirstOrDefault() is { } next) ServerList.SelectedItem = next; else StartNew();
    }

    private void OnPasswordChanged(object sender, RoutedEventArgs e)
    {
        if (!_resettingPassword) Editor.Password = PasswordField.Password;
    }

    private async void OnTest(object sender, RoutedEventArgs e) => await Editor.TestAsync();

    private async void OnSave(object sender, RoutedEventArgs e)
    {
        var item = await Editor.SaveAsync();
        if (item is null) return;
        _switching = true;
        ServerList.SelectedItem = item;
        _switching = false;
        ResetPasswordField();
        Close(); // saved: the dialog is done, as with OK on Windows
    }

    private void OnBrowseLocal(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: FolderMappingRow row }) return;
        var dialog = new Microsoft.Win32.OpenFolderDialog { Title = L.T("Same folder on this PC") };
        if (row.Local.Trim().Length > 0 && System.IO.Directory.Exists(row.Local.Trim())) dialog.InitialDirectory = row.Local.Trim();
        if (dialog.ShowDialog(this) == true) row.Local = dialog.FolderName;
    }

    private async void OnAddFolder(object sender, RoutedEventArgs e)
    {
        // The first pair defaults to the server's download folder.
        var remote = Editor.Folders.Count == 0 ? await Editor.DefaultSavePathAsync() ?? "" : "";
        Editor.AddFolder(remote);
    }

    private void OnRemoveFolder(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: FolderMappingRow row }) Editor.RemoveFolder(row);
    }

    private void OnLanguageChanged(object sender, SelectionChangedEventArgs e)
    {
        if (LanguageBox.SelectedItem is ComboBoxItem item) _app.Settings.Language = item.Tag as string;
    }

    private void OnDateFormatChanged(object sender, SelectionChangedEventArgs e)
    {
        if (DateFormatBox.SelectedItem is not ComboBoxItem { Tag: string code }) return;
        _app.Settings.DateFormat = code;
        Fmt.IsoDates = code == "iso"; // live: the table re-renders its dates
    }

    private void OnThemeChanged(object sender, SelectionChangedEventArgs e)
    {
        if (ThemeBox.SelectedItem is not ComboBoxItem { Tag: string code } || code == _app.Settings.Theme) return;
        _app.Settings.Theme = code;
        App.ApplyTheme(code); // live, no restart
    }

    private void OnMakeDefault(object sender, RoutedEventArgs e)
    {
        try { QueBit.App.Shell.FileAssociations.Register(Environment.ProcessPath!); } catch (Exception) { }
        QueBit.App.Shell.FileAssociations.OpenDefaultAppsSettings();
    }

    private async void OnCheckUpdates(object sender, RoutedEventArgs e)
    {
        if (App.Updates is not { } u) return;
        u.PropertyChanged += (_, _) => Dispatcher.InvokeAsync(() => UpdateStatus.Text = u.Status);
        await u.CheckAsync();
        UpdateStatus.Text = u.Status;
    }

    public void ShowGeneral() => Tabs.SelectedIndex = 2;
}
