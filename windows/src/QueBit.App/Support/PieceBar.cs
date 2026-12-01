using System.Windows;
using System.Windows.Media;
using QueBit.Core;

namespace QueBit.App.Support;

/// <summary>
/// Map of downloaded pieces, downsampled to one column per device pixel: the more pieces of a column are done, the
/// stronger the colour; pieces being downloaded show faintly. Without piece data it falls back to a plain progress
/// bar. Same look as the Mac app's PieceBar.
/// </summary>
public sealed class PieceBar : FrameworkElement
{
    public static readonly DependencyProperty PiecesProperty = DependencyProperty.Register(
        nameof(Pieces), typeof(IReadOnlyList<PieceState>), typeof(PieceBar),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty ProgressProperty = DependencyProperty.Register(
        nameof(Progress), typeof(double), typeof(PieceBar), new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender));

    public IReadOnlyList<PieceState>? Pieces { get => (IReadOnlyList<PieceState>?)GetValue(PiecesProperty); set => SetValue(PiecesProperty, value); }
    public double Progress { get => (double)GetValue(ProgressProperty); set => SetValue(ProgressProperty, value); }

    protected override void OnRender(DrawingContext dc)
    {
        var w = ActualWidth;
        var h = ActualHeight;
        if (w <= 0 || h <= 0) return;
        var bounds = new Rect(0, 0, w, h);
        dc.PushClip(new RectangleGeometry(bounds, 3, 3));
        dc.DrawRectangle(TryFindResource("ProgressTrackBrush") as Brush ?? Brushes.LightGray, null, bounds);
        var color = (TryFindResource("StatusDownloadingBrush") as SolidColorBrush)?.Color ?? Colors.Orange;
        var pieces = Pieces;
        if (pieces is null || pieces.Count == 0)
        {
            dc.DrawRectangle(new SolidColorBrush(color), null, new Rect(0, 0, w * Math.Clamp(Progress, 0, 1), h));
            dc.Pop();
            return;
        }

        // One column per device pixel, merged into runs of equal colour to keep the drawing small.
        var dpi = VisualTreeHelper.GetDpi(this).DpiScaleX;
        var columns = Math.Max(1, (int)(w * dpi));
        var perColumn = pieces.Count / (double)columns;
        var colWidth = w / columns;
        byte? runAlpha = null;
        var runStart = 0;
        void Flush(int end)
        {
            if (runAlpha is { } a && a > 0)
                dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(a, color.R, color.G, color.B)), null,
                                 new Rect(runStart * colWidth, 0, (end - runStart) * colWidth + 0.5, h));
        }
        for (var x = 0; x < columns; x++)
        {
            var start = (int)(x * perColumn);
            var end = Math.Max(start + 1, (int)((x + 1) * perColumn));
            int have = 0, partial = 0, n = 0;
            for (var i = start; i < Math.Min(end, pieces.Count); i++, n++)
            {
                if (pieces[i] == PieceState.Downloaded) have++;
                else if (pieces[i] == PieceState.Downloading) partial++;
            }
            byte alpha = n == 0 ? (byte)0 : have > 0 ? (byte)(255 * (0.35 + 0.65 * have / n)) : partial > 0 ? (byte)56 : (byte)0;
            alpha = (byte)(alpha / 16 * 16); // quantise so neighbouring columns merge into runs
            if (alpha != runAlpha)
            {
                Flush(x);
                runAlpha = alpha;
                runStart = x;
            }
        }
        Flush(columns);
        dc.Pop();
    }
}
