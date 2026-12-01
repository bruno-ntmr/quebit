using System.Diagnostics;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;

namespace QueBit.App.Support;

/// <summary>
/// <c>l:Linkify.Text="{Binding Comment}"</c> on a TextBlock: plain text with every http(s) URL turned into a link that
/// opens in the browser. Trailing punctuation (“see https://x.org.”) stays outside the link.
/// </summary>
public static partial class Linkify
{
    public static readonly DependencyProperty TextProperty = DependencyProperty.RegisterAttached(
        "Text", typeof(string), typeof(Linkify), new PropertyMetadata(null, OnTextChanged));

    public static string? GetText(DependencyObject o) => (string?)o.GetValue(TextProperty);
    public static void SetText(DependencyObject o, string? value) => o.SetValue(TextProperty, value);

    [GeneratedRegex(@"https?://[^\s<>""']+", RegexOptions.IgnoreCase)]
    private static partial Regex UrlRegex();

    /// <summary>Text pieces and URLs in order; public for tests and reuse.</summary>
    public static IEnumerable<(string Text, bool IsUrl)> Split(string text)
    {
        var at = 0;
        foreach (Match m in UrlRegex().Matches(text))
        {
            var url = m.Value.TrimEnd('.', ',', ';', ':', '!', '?', ')', ']', '»');
            // Keep a closing bracket that belongs to the URL, e.g. wikipedia/Foo_(bar).
            if (m.Value.Length > url.Length && m.Value[url.Length] == ')' && url.Count(c => c == '(') > url.Count(c => c == ')')) url += ")";
            if (m.Index > at) yield return (text[at..m.Index], false);
            yield return (url, true);
            at = m.Index + url.Length;
        }
        if (at < text.Length) yield return (text[at..], false);
    }

    private static void OnTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not TextBlock block) return;
        block.Inlines.Clear();
        if (e.NewValue is not string text) return;
        foreach (var (piece, isUrl) in Split(text))
        {
            if (!isUrl) { block.Inlines.Add(new Run(piece)); continue; }
            var link = new Hyperlink(new Run(piece)) { ToolTip = piece };
            if (Uri.TryCreate(piece, UriKind.Absolute, out var uri)) link.NavigateUri = uri;
            link.RequestNavigate += (_, a) =>
            {
                try { Process.Start(new ProcessStartInfo(a.Uri.AbsoluteUri) { UseShellExecute = true }); }
                catch (Exception) { /* no browser registered */ }
                a.Handled = true;
            };
            block.Inlines.Add(link);
        }
    }
}
