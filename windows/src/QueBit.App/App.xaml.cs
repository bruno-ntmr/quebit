using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Media;
using QueBit.App.Perf;
using QueBit.App.Shell;
using QueBit.App.Support;
using QueBit.App.ViewModels;
using QueBit.Core;
using Wpf.Ui.Appearance;

namespace QueBit.App;

/// <summary>
/// Command line:
/// <code>
///   QueBit.exe [file.torrent | magnet:?…]…   add to the shown server (handed to the running instance if there is one)
///   --demo [N]                               two made-up servers, the first with N torrents (2000); nothing is saved
///   --static                                 demo without changes (baseline for measurements)
///   --perf                                   frame/sync timings to %LOCALAPPDATA%\QueBit\perf.log
///   --bench [--exit]                         scripted stress run (implies --demo and --perf)
///   --theme light|dark, --lang en|ru         instead of following Windows
///   --shaping live                           WPF live sorting/filtering instead of the manual re-sort (comparison)
/// </code>
/// </summary>
public partial class App : Application
{
    private AppModel? _app;
    private SingleInstance? _instance;
    private TrayIcon? _tray;
    private MainWindow? _window;

    public static Updater? Updates { get; private set; }

    protected override void OnStartup(StartupEventArgs e)
    {
        // Esc closes any dialog (Settings, Add, server preferences, message boxes), like the Cancel/× button. The main
        // window handles Esc itself (hides the details panel). Controls that use Esc first (open drop-downs, the save
        // path suggestions, filter fields) mark it handled, so this only runs when nothing else wanted it.
        EventManager.RegisterClassHandler(typeof(Window), UIElement.KeyDownEvent, new System.Windows.Input.KeyEventHandler((sender, args) =>
        {
            if (args.Handled || args.Key != System.Windows.Input.Key.Escape || sender is QueBit.App.MainWindow || sender is not Window w) return;
            args.Handled = true;
            w.Close();
        }));

        base.OnStartup(e);
        ShutdownMode = ShutdownMode.OnExplicitShutdown;
        var args = new Args(e.Args);
        var bench = args.Has("--bench");
        var demo = bench || args.Has("--demo");

        // Single instance (the demo runs beside a real QueBit without interfering).
        _instance = SingleInstance.TryStart(args.Payload, demo ? "-demo" : "");
        if (_instance is null) { Shutdown(); return; }

        // --no-notify: demo without notifications (clean screenshots).
        var settings = demo ? new AppSettings { CloseToTray = !bench, NotifyCompleted = !args.Has("--no-notify"), NotifyErrors = !args.Has("--no-notify") }
                            : AppSettings.Load();
        L.Load(args.Get("--lang") ?? settings.Language);
        Fmt.IsoDates = (args.Get("--dates") ?? settings.DateFormat) == "iso";
        if (demo)
        {
            AppModel.DemoCount = int.TryParse(args.Get("--demo"), NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : 2000;
            AppModel.DemoStatic = args.Has("--static");
        }

        var perf = new PerfMonitor(bench || args.Has("--perf"));
        perf.Log($"start args=[{string.Join(' ', e.Args)}] os={Environment.OSVersion} cpu={Environment.ProcessorCount} " +
                 $"arch={System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture} render tier={RenderCapability.Tier >> 16}");

        // Theme first: styles resolved while the window is built must already see the right palette.
        var theme = args.Get("--theme") ?? settings.Theme;
        ApplyTheme(theme);
        ApplicationThemeManager.Changed += (t, _) => ApplyPalette(t);

        IPasswordStore passwords = demo ? new InMemoryPasswordStore() : new CredentialManagerStore();
        _app = new AppModel(settings, passwords, demo ? null : new ServerConfigStore(), demo);
        var vm = new MainViewModel(_app, perf, liveShaping: args.Get("--shaping") == "live");
        _window = new MainWindow(vm);
        MainWindow = _window;
        if (theme is not ("light" or "dark")) SystemThemeWatcher.Watch(_window); // follow Windows light/dark while running

        Updates = new Updater(settings);
        if (Updates.IsInstalled)
        {
            // Keep the per-user registration pointing at this copy (cheap; also repairs it after a manual cleanup).
            try { FileAssociations.Register(Environment.ProcessPath!); } catch (Exception) { }
            if (!demo || Environment.GetEnvironmentVariable("QUEBIT_UPDATE_URL") is { Length: > 0 }) Updates.StartBackgroundChecks();
        }
        _window.AttachUpdater(Updates);

        _tray = new TrayIcon(_window, vm, Quit);
        _window.Show();
        _app.StartAutoConnect();

        _instance.Listen(more => Dispatcher.InvokeAsync(() => HandleArgs(more)));
        if (args.Payload.Length > 0) HandleArgs(args.Payload);
        if (!demo && _app.Servers.Count == 0) Dispatcher.InvokeAsync(() => _window.OpenSettings(addNew: true));

        if (bench) _ = new Bench(_window, vm, perf, exitWhenDone: args.Has("--exit"), Quit).RunAsync();
    }

    /// <summary>Files and links from the command line or a second start.</summary>
    private async void HandleArgs(string[] items)
    {
        if (_window is null || _tray is null) return;
        _tray.ShowWindow();
        var files = items.Where(a => a.EndsWith(".torrent", StringComparison.OrdinalIgnoreCase) && File.Exists(a)).ToList();
        var links = items.Where(a => a.StartsWith("magnet:", StringComparison.OrdinalIgnoreCase)).ToList();
        if (files.Count > 0) await _window.AddFilesAsync(files);
        if (links.Count > 0) await _window.AddLinksAsync(links);
    }

    private void Quit()
    {
        if (_window is not null)
        {
            _window.Exiting = true;
            _window.SaveLayout();
            _window.Close();
        }
        Shutdown();
    }

    protected override void OnSessionEnding(SessionEndingCancelEventArgs e)
    {
        Quit();
        base.OnSessionEnding(e);
    }

    protected override void OnExit(ExitEventArgs e)
    {
        Updates?.ApplyOnExit();
        _tray?.Dispose();
        _instance?.Dispose();
        // Log out politely, but never hang the exit on a dead server.
        if (_app is not null) Task.Run(() => _app.ShutdownAsync()).Wait(TimeSpan.FromSeconds(2));
        base.OnExit(e);
    }

    /// <summary>"light", "dark" or anything else for the Windows setting. Also used live from Settings.</summary>
    public static void ApplyTheme(string? theme)
    {
        switch (theme)
        {
            case "light": ApplicationThemeManager.Apply(ApplicationTheme.Light, WindowBackdropTypeFor()); break;
            case "dark": ApplicationThemeManager.Apply(ApplicationTheme.Dark, WindowBackdropTypeFor()); break;
            default: ApplicationThemeManager.ApplySystemTheme(true); break;
        }
        ((App)Current).ApplyPalette(ApplicationThemeManager.GetAppTheme());
    }

    private static Wpf.Ui.Controls.WindowBackdropType WindowBackdropTypeFor() => Wpf.Ui.Controls.WindowBackdropType.Mica;

    /// <summary>
    /// The Mac app's palette: amber accent instead of the Windows blue, status and icon colours (light / dark),
    /// and a faint warm-to-teal wash behind the window so the light theme isn't flat grey.
    /// </summary>
    private void ApplyPalette(ApplicationTheme theme)
    {
        var dark = theme == ApplicationTheme.Dark;
        var accent = (Color)ColorConverter.ConvertFromString(dark ? "#FFF5A524" : "#FFB45309");
        ApplicationAccentColorManager.Apply(accent, theme);
        void Set(string key, string light, string darkHex)
        {
            var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(dark ? darkHex : light));
            brush.Freeze();
            Resources[key] = brush;
        }
        Set("StatusDownloadingBrush", "#FFB45309", "#FFFBBF24");
        Set("StatusSeedingBrush", "#FF0F8A5F", "#FF34D399");
        Set("StatusStalledBrush", "#FF64748B", "#FF94A3B8");
        Set("StatusStoppedBrush", "#FF6E6E73", "#FF98989D");
        Set("StatusQueuedBrush", "#FF6E6E73", "#FFA1A1A6");
        Set("StatusCheckingBrush", "#FF7C3AED", "#FFA78BFA");
        Set("StatusMovingBrush", "#FF2563EB", "#FF60A5FA");
        Set("StatusErrorBrush", "#FFDC2626", "#FFF87171");
        Set("ProgressTrackBrush", "#14000000", "#22FFFFFF");
        // Icons (sidebar, toolbar, menus)
        Set("IconAllBrush", "#FFB45309", "#FFFBBF24");
        Set("IconCompletedBrush", "#FF0F8A5F", "#FF34D399");
        Set("IconActiveBrush", "#FFD97706", "#FFFBBF24");
        Set("IconInactiveBrush", "#FF8E8E93", "#FF8E8E93");
        Set("IconCategoryBrush", "#FFB45309", "#FFFCD34D");
        Set("IconTagBrush", "#FF7C3AED", "#FFC4B5FD");
        Set("IconTrackerBrush", "#FF5E5E63", "#FFA1A1A6");
        Set("IconAltSpeedBrush", "#FF2563EB", "#FF60A5FA");
        Set("IconDeleteBrush", "#FFDC2626", "#FFF87171");

        // Light: a faint warm-to-sky wash so the window isn't flat grey. Dark: none — tints over dark grey turn muddy.
        Resources["WindowWashBrush"] = dark
            ? Brushes.Transparent
            : Freeze(new LinearGradientBrush(
                [new GradientStop(Hex("#22F59E0B"), 0), new GradientStop(Hex("#00FFFFFF"), 0.45), new GradientStop(Hex("#1F38BDF8"), 1)],
                new System.Windows.Point(0, 0), new System.Windows.Point(1, 1)));
        // Server card in the sidebar: teal → sky in light (Mac look); clean sky → indigo in dark.
        Resources["CardWashBrush"] = Freeze(new LinearGradientBrush(
            dark ? [new GradientStop(Hex("#2E38BDF8"), 0), new GradientStop(Hex("#146366F1"), 1)]
                 : [new GradientStop(Hex("#332DD4BF"), 0), new GradientStop(Hex("#1A38BDF8"), 1)],
            new System.Windows.Point(0, 0), new System.Windows.Point(1, 1)));
        Resources["CardWashStrokeBrush"] = Freeze(new SolidColorBrush(Hex(dark ? "#3360A5FA" : "#475EEAD4")));
    }

    private static Color Hex(string s) => (Color)ColorConverter.ConvertFromString(s);
    private static T Freeze<T>(T f) where T : Freezable { f.Freeze(); return f; }

    private sealed class Args(string[] args)
    {
        private static readonly HashSet<string> Valued = new(StringComparer.OrdinalIgnoreCase) { "--demo", "--theme", "--lang", "--shaping" };

        public bool Has(string flag) => args.Contains(flag, StringComparer.OrdinalIgnoreCase);

        public string? Get(string flag)
        {
            var i = Array.FindIndex(args, a => string.Equals(a, flag, StringComparison.OrdinalIgnoreCase));
            return i >= 0 && i + 1 < args.Length && IsValueFor(flag, args[i + 1]) ? args[i + 1] : null;
        }

        /// <summary>"--demo" takes an optional count: a file or link after it is payload, not its value.</summary>
        private static bool IsValueFor(string flag, string next) =>
            !next.StartsWith("--", StringComparison.Ordinal)
            && (!flag.Equals("--demo", StringComparison.OrdinalIgnoreCase) || next.All(char.IsAsciiDigit));

        /// <summary>Everything that is not a flag or a flag's value: files and links.</summary>
        public string[] Payload
        {
            get
            {
                var result = new List<string>();
                for (var i = 0; i < args.Length; i++)
                {
                    if (args[i].StartsWith("--", StringComparison.Ordinal))
                    {
                        if (Valued.Contains(args[i]) && i + 1 < args.Length && IsValueFor(args[i], args[i + 1])) i++;
                        continue;
                    }
                    result.Add(args[i]);
                }
                return [.. result];
            }
        }
    }
}
