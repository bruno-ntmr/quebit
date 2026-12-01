using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using QueBit.App.ViewModels;
using QueBit.Core;

namespace QueBit.App.Perf;

/// <summary>
/// Scripted stress run (<c>--bench</c>): phases of live updates, live re-sorting, continuous scrolling, filtering and
/// select-all, each measured separately in perf.log. Ends with a SUMMARY line; <c>--exit</c> closes the app.
/// </summary>
public sealed class Bench(MainWindow window, MainViewModel vm, PerfMonitor perf, bool exitWhenDone, Action exit)
{
    private const double PhaseSeconds = 8;

    public async Task RunAsync()
    {
        perf.WindowSeconds = 1000; // phases flush explicitly
        while (vm.ActiveSession is null || vm.Loading) await Task.Delay(200);
        await Task.Delay(1500);
        perf.Phase = "warmup";
        perf.Flush();

        var results = new List<string>();
        async Task Phase(string name, Func<Task> body)
        {
            perf.Phase = name;
            perf.Flush(); // drop what came before
            perf.Phase = name;
            await body();
            results.Add(perf.Flush());
        }

        await Phase("live-updates sort=added", () => Task.Delay(TimeSpan.FromSeconds(PhaseSeconds)));

        await Phase("live-resort sort=down-speed", async () =>
        {
            window.SortBy("DownloadSpeed", ListSortDirection.Descending);
            await Task.Delay(TimeSpan.FromSeconds(PhaseSeconds));
        });

        await Phase("scroll sort=down-speed", () => Scroll(PhaseSeconds));

        await Phase("scroll sort=name", async () =>
        {
            window.SortBy("Name", ListSortDirection.Ascending);
            await Scroll(PhaseSeconds);
        });

        await Phase("sort-clicks", async () =>
        {
            foreach (var key in RowSort.Comparers.Keys)
            {
                var sw = System.Diagnostics.Stopwatch.StartNew();
                window.SortBy(key, ListSortDirection.Descending);
                await window.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                perf.Record("sort-click", sw.Elapsed.TotalMilliseconds);
            }
            window.SortBy("AddedSortKey", ListSortDirection.Descending);
        });

        await Phase("filter+search", async () =>
        {
            foreach (var item in vm.Sidebar.Where(i => !i.IsHeader).Take(12))
            {
                vm.SelectedSidebarItem = item;
                await Task.Delay(300);
            }
            vm.SelectedSidebarItem = vm.Sidebar.First(i => i.Filter == SidebarFilter.All);
            foreach (var q in new[] { "u", "ub", "ubu", "ubuntu", "ubuntu 26", "", "sintel", "" })
            {
                vm.Search = q;
                await Task.Delay(250);
            }
        });

        await Phase("select-all", async () =>
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            window.Grid.SelectAll();
            await window.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
            perf.Record("select-all", sw.Elapsed.TotalMilliseconds);
            await Task.Delay(TimeSpan.FromSeconds(4));
            window.Grid.UnselectAll();
        });

        await Phase("resize-window", async () =>
        {
            var w = window.Width;
            for (var i = 0; i < 20; i++)
            {
                window.Width = w - 200 + (i % 2) * 200;
                await Task.Delay(120);
            }
            window.Width = w;
        });

        perf.Log("SUMMARY");
        foreach (var r in results) perf.Log("  " + r);
        perf.Log("BENCH DONE");
        if (exitWhenDone) exit();
    }

    /// <summary>Scrolls through the list and back, one step per rendered frame, as a fast mouse-wheel user would.</summary>
    private async Task Scroll(double seconds)
    {
        var viewer = FindChild<ScrollViewer>(window.Grid);
        if (viewer is null) return;
        var end = DateTime.UtcNow.AddSeconds(seconds);
        var step = 3.0;
        var tcs = new TaskCompletionSource();
        void OnFrame(object? s, EventArgs e)
        {
            if (DateTime.UtcNow >= end) { CompositionTarget.Rendering -= OnFrame; tcs.TrySetResult(); return; }
            var next = viewer.VerticalOffset + step;
            if (next >= viewer.ScrollableHeight || next <= 0) step = -step;
            viewer.ScrollToVerticalOffset(Math.Clamp(next, 0, viewer.ScrollableHeight));
        }
        CompositionTarget.Rendering += OnFrame;
        await tcs.Task;
        viewer.ScrollToTop();
    }

    private static T? FindChild<T>(DependencyObject parent) where T : DependencyObject
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
        {
            var child = VisualTreeHelper.GetChild(parent, i);
            if (child is T t) return t;
            if (FindChild<T>(child) is { } found) return found;
        }
        return null;
    }
}
