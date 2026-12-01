using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Windows.Markup;

namespace QueBit.App.Support;

/// <summary>
/// Localization: English text is the key (like the Mac app's string catalog). Russian comes from
/// <c>Strings/ru.mac.json</c> (imported from the Mac catalog by scripts/import-strings.py) and <c>Strings/ru.json</c>
/// (Windows-only strings, wins on conflicts). Missing keys fall back to English.
/// </summary>
public static class L
{
    private static Dictionary<string, string> _table = [];

    public static string Language { get; private set; } = "en";

    /// <param name="language">"ru", "en" or null for the Windows display language.</param>
    public static void Load(string? language)
    {
        var lang = language ?? CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
        Language = lang == "ru" ? "ru" : "en";
        _table = [];
        if (Language != "ru") return;
        foreach (var file in new[] { "ru.mac.json", "ru.json" })
        {
            using var stream = typeof(L).Assembly.GetManifestResourceStream($"QueBit.App.Strings.{file}");
            if (stream is null) continue;
            foreach (var (k, v) in JsonSerializer.Deserialize<Dictionary<string, string>>(stream) ?? []) _table[k] = v;
        }
        var culture = CultureInfo.GetCultureInfo("ru-RU");
        CultureInfo.DefaultThreadCurrentUICulture = culture;
        Thread.CurrentThread.CurrentUICulture = culture;
    }

    public static string T(string english) => _table.TryGetValue(english, out var s) ? s : english;

    public static string F(string english, params object?[] args) => string.Format(CultureInfo.CurrentCulture, T(english), args);

    /// <summary>Russian plural forms: 1 торрент, 2 торрента, 5 торрентов. English: one / other.</summary>
    public static string Plural(long n, string one, string few, string many, string englishOne, string englishOther)
    {
        if (Language != "ru") return string.Format(CultureInfo.CurrentCulture, n == 1 ? englishOne : englishOther, n);
        var mod10 = n % 10;
        var mod100 = n % 100;
        var form = mod10 == 1 && mod100 != 11 ? one : mod10 is >= 2 and <= 4 && mod100 is < 12 or > 14 ? few : many;
        return string.Format(CultureInfo.CurrentCulture, form, n);
    }

    public static string Torrents(long n) =>
        Plural(n, "{0:N0} торрент", "{0:N0} торрента", "{0:N0} торрентов", "{0:N0} torrent", "{0:N0} torrents");
}

/// <summary><c>Header="{l:T 'Force start'}"</c> in XAML.</summary>
[MarkupExtensionReturnType(typeof(string))]
public sealed class TExtension(string text) : MarkupExtension
{
    public string Text { get; set; } = text;
    public override object ProvideValue(IServiceProvider serviceProvider) => L.T(Text);
}
