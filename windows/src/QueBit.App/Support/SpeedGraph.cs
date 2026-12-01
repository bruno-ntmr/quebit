using System.Windows;
using System.Windows.Media;

namespace QueBit.App.Support;

/// <summary>
/// Mirrored bars around a centre line (as in the Mac app's server card): upload grows up in green, download grows
/// down in amber, both on one scale so the two directions compare. Newest bar on the right. Drawn directly in
/// OnRender — one element, no per-bar visuals.
/// </summary>
public sealed class SpeedGraph : FrameworkElement
{
    public static readonly DependencyProperty SamplesProperty = DependencyProperty.Register(
        nameof(Samples), typeof(IReadOnlyList<(long Down, long Up)>), typeof(SpeedGraph),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    public IReadOnlyList<(long Down, long Up)>? Samples
    {
        get => (IReadOnlyList<(long Down, long Up)>?)GetValue(SamplesProperty);
        set => SetValue(SamplesProperty, value);
    }

    public int BarCount { get; set; } = 36;

    protected override void OnRender(DrawingContext dc)
    {
        var w = ActualWidth;
        var h = ActualHeight;
        if (w <= 0 || h <= 0) return;
        var mid = Math.Round(h / 2) + 0.5;
        var track = TryFindResource("ProgressTrackBrush") as Brush ?? Brushes.Gray;
        dc.DrawRectangle(track, null, new Rect(0, mid - 0.5, w, 1));

        var samples = Samples ?? [];
        var count = Math.Min(BarCount, samples.Count);
        if (count == 0) return;
        var max = Math.Max(1, samples.Skip(samples.Count - count).Max(s => Math.Max(s.Down, s.Up)));
        var down = TryFindResource("StatusDownloadingBrush") as Brush ?? Brushes.Orange;
        var up = TryFindResource("StatusSeedingBrush") as Brush ?? Brushes.Green;
        var step = w / BarCount;
        var barWidth = Math.Max(1.5, step * 0.62);
        var half = h / 2 - 1;
        for (var i = 0; i < count; i++)
        {
            var s = samples[samples.Count - count + i];
            var x = w - (count - i) * step + (step - barWidth) / 2;
            var upH = s.Up <= 0 ? 0 : Math.Max(1.5, half * Math.Sqrt(s.Up / (double)max));
            var downH = s.Down <= 0 ? 0 : Math.Max(1.5, half * Math.Sqrt(s.Down / (double)max));
            if (upH > 0) dc.DrawRoundedRectangle(up, null, new Rect(x, mid - 1 - upH, barWidth, upH), 1, 1);
            if (downH > 0) dc.DrawRoundedRectangle(down, null, new Rect(x, mid + 1, barWidth, downH), 1, 1);
        }
    }
}
