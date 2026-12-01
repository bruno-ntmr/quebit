using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Windows.Media;
using QueBit.Core;

namespace QueBit.App.Perf;

/// <summary>
/// Measures UI responsiveness: the interval between rendered frames (CompositionTarget.Rendering) shows how long the
/// UI thread was blocked; named timers record sync / apply / filter costs. Every few seconds a line goes to
/// <c>%LOCALAPPDATA%\QueBit\perf.log</c>.
/// </summary>
public sealed class PerfMonitor
{
    private readonly object _lock = new();
    private readonly List<double> _frames = [];
    private readonly Dictionary<string, List<double>> _timers = [];
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private double _lastFrame = -1;
    private double _windowStart;
    private readonly StreamWriter? _log;

    public PerfMonitor(bool enabled)
    {
        Enabled = enabled;
        if (!enabled) return;
        Directory.CreateDirectory(AppPaths.Local);
        LogPath = Path.Combine(AppPaths.Local, "perf.log");
        _log = new StreamWriter(LogPath, append: false, Encoding.UTF8) { AutoFlush = true };
        CompositionTarget.Rendering += OnRendering;
        var dispatcher = System.Windows.Threading.Dispatcher.CurrentDispatcher;
        // Input lag: how long a click would wait for the UI thread. A probe is posted at Input priority every 25 ms.
        new Thread(() =>
        {
            while (true)
            {
                var posted = Stopwatch.GetTimestamp();
                var op = dispatcher.InvokeAsync(() => Record("input-lag", Stopwatch.GetElapsedTime(posted).TotalMilliseconds),
                                                System.Windows.Threading.DispatcherPriority.Input);
                op.Wait();
                Thread.Sleep(25);
            }
        }) { IsBackground = true, Name = "input-lag probe" }.Start();
    }

    public bool Enabled { get; }
    public string? LogPath { get; }
    public string Phase { get; set; } = "idle";
    public int RowCount { get; set; }
    public int ChangedPerTick { get; set; }
    public double WindowSeconds { get; set; } = 5;

    /// <summary>Called with each finished window's summary (for the on-screen overlay).</summary>
    public event Action<string>? Reported;

    public void Record(string name, double ms)
    {
        if (!Enabled) return;
        lock (_lock)
        {
            if (!_timers.TryGetValue(name, out var list)) _timers[name] = list = [];
            list.Add(ms);
        }
    }

    public void Log(string line)
    {
        if (_log is null) return;
        lock (_lock) _log.WriteLine($"{DateTime.Now:HH:mm:ss.fff} {line}");
    }

    private void OnRendering(object? sender, EventArgs e)
    {
        var now = _clock.Elapsed.TotalMilliseconds;
        if (_lastFrame >= 0) lock (_lock) _frames.Add(now - _lastFrame);
        _lastFrame = now;
        if (now - _windowStart >= WindowSeconds * 1000) Flush(now);
    }

    /// <summary>Ends the current window now (phase switches call this so phases don't mix).</summary>
    public string Flush() => Flush(_clock.Elapsed.TotalMilliseconds);

    private string Flush(double now)
    {
        string line;
        lock (_lock)
        {
            var seconds = (now - _windowStart) / 1000;
            var f = _frames.Order().ToArray();
            var sb = new StringBuilder();
            sb.Append(CultureInfo.InvariantCulture, $"[{Phase}] rows={RowCount} changed/tick={ChangedPerTick} ");
            if (f.Length > 0)
                sb.Append(CultureInfo.InvariantCulture,
                    $"fps={f.Length / seconds:0} frame p50={P(f, .5):0.0} p95={P(f, .95):0.0} p99={P(f, .99):0.0} max={f[^1]:0.0}ms jank>50ms={f.Count(x => x > 50)} ");
            foreach (var (name, list) in _timers.OrderBy(k => k.Key))
            {
                if (list.Count == 0) continue;
                var s = list.Order().ToArray();
                sb.Append(CultureInfo.InvariantCulture, $"{name}: n={s.Length} avg={s.Average():0.0} p95={P(s, .95):0.0} max={s[^1]:0.0}ms ");
            }
            using var p = Process.GetCurrentProcess();
            sb.Append(CultureInfo.InvariantCulture, $"ws={p.WorkingSet64 / 1048576}MB gc={GC.GetTotalMemory(false) / 1048576}MB");
            line = sb.ToString();
            _frames.Clear();
            foreach (var list in _timers.Values) list.Clear();
            _windowStart = now;
        }
        Log(line);
        Reported?.Invoke(line);
        return line;
    }

    private static double P(double[] sorted, double q) => sorted[Math.Min(sorted.Length - 1, (int)(q * sorted.Length))];
}
