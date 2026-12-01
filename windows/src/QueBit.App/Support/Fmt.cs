using System.Globalization;
using QueBit.Core;

namespace QueBit.App.Support;

/// <summary>
/// Locale-aware formatting. Sizes follow Windows Explorer: binary multiples labelled KB / MB / GB.
/// </summary>
public static class Fmt
{
    private static readonly string[] UnitKeys = ["B", "KB", "MB", "GB", "TB", "PB"];
    private static string[]? _units;
    private static string[] Units => _units ??= UnitKeys.Select(L.T).ToArray();

    public static string Bytes(long value)
    {
        if (value < 1024) return value.ToString(CultureInfo.CurrentCulture) + " " + Units[0];
        double v = value;
        var unit = 0;
        while (v >= 1024 && unit < Units.Length - 1) { v /= 1024; unit++; }
        var format = v >= 100 ? "0" : v >= 10 ? "0.0" : "0.00";
        return v.ToString(format, CultureInfo.CurrentCulture) + " " + Units[unit];
    }

    /// <summary>Empty for 0 unless <paramref name="showZero"/> (table cells stay clean, totals always show a value).</summary>
    public static string Speed(long bytesPerSecond, bool showZero = false) =>
        bytesPerSecond > 0 || showZero ? L.F("{0}/s", Bytes(Math.Max(0, bytesPerSecond))) : "";

    public static string Limit(long bytesPerSecond) => bytesPerSecond > 0 ? Speed(bytesPerSecond) : "∞";

    public static string Eta(int? seconds) => seconds is { } s ? Duration(s) : "∞";

    public static string Duration(double seconds)
    {
        var t = TimeSpan.FromSeconds(Math.Max(0, seconds));
        if (t.TotalDays >= 1) return L.F("{0}d {1}h", (int)t.TotalDays, t.Hours);
        if (t.TotalHours >= 1) return L.F("{0}h {1}m", t.Hours, t.Minutes);
        if (t.TotalMinutes >= 1) return L.F("{0}m {1}s", t.Minutes, t.Seconds);
        return L.F("{0}s", t.Seconds);
    }

    public static string Percent(double fraction)
    {
        var c = Math.Clamp(fraction, 0, 1);
        return c >= 1 ? "100%" : (c * 100).ToString("0.0", CultureInfo.CurrentCulture) + "%";
    }

    public static string Ratio(double value) => value < 0 ? "∞" : value.ToString("0.00", CultureInfo.CurrentCulture);

    /// <summary>Table dates as 2026-11-30 14:05 (sorts as text, reads the same everywhere) instead of the system format.</summary>
    public static bool IsoDates
    {
        get => _isoDates;
        set { if (_isoDates != value) { _isoDates = value; DatesChanged?.Invoke(); } }
    }
    private static bool _isoDates;
    /// <summary>Raised when <see cref="IsoDates"/> changes, so cached date texts are rebuilt.</summary>
    public static event Action? DatesChanged;

    /// <summary>Compact date for table cells: the user's short date and time format, or ISO.</summary>
    public static string ShortDate(DateTimeOffset? date) =>
        date is not { } d ? ""
        : IsoDates ? d.ToLocalTime().ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)
        : d.ToLocalTime().ToString("g", CultureInfo.CurrentCulture);

    public static string LongDate(DateTimeOffset? date) =>
        date is not { } d ? ""
        : IsoDates ? d.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture)
        : d.ToLocalTime().ToString("f", CultureInfo.CurrentCulture);

    public static string Peers(int connected, int total) => $"{connected} ({total})";

    public static string StateTitle(TorrentState s) => L.T(StateTitleKey(s));

    private static string StateTitleKey(TorrentState s) => s switch
    {
        TorrentState.Downloading or TorrentState.ForcedDL => "Downloading",
        TorrentState.MetaDL or TorrentState.ForcedMetaDL => "Fetching metadata",
        TorrentState.Allocating => "Allocating",
        TorrentState.Uploading or TorrentState.ForcedUP or TorrentState.StalledUP => "Seeding",
        TorrentState.StalledDL => "Stalled",
        TorrentState.StoppedDL or TorrentState.StoppedUP => "Stopped",
        TorrentState.QueuedDL or TorrentState.QueuedUP => "Queued",
        TorrentState.CheckingDL or TorrentState.CheckingUP => "Checking",
        TorrentState.CheckingResumeData => "Checking resume data",
        TorrentState.Moving => "Moving",
        TorrentState.Error => "Error",
        TorrentState.MissingFiles => "Missing files",
        _ => "Unknown",
    };

    public static int StatusSortKey(TorrentStateKind k) => k switch
    {
        TorrentStateKind.Downloading => 0,
        TorrentStateKind.Stalled => 1,
        TorrentStateKind.Checking => 2,
        TorrentStateKind.Moving => 3,
        TorrentStateKind.Queued => 4,
        TorrentStateKind.Seeding => 5,
        TorrentStateKind.Stopped => 6,
        TorrentStateKind.Error => 7,
        _ => 8,
    };

    public static string ErrorMessage(Exception e) => e switch
    {
        QBitException { Kind: QBitErrorKind.InvalidCredentials } => L.T("Wrong user name or password."),
        QBitException { Kind: QBitErrorKind.Banned } => L.T("The server has temporarily banned this computer after too many failed logins."),
        QBitException { Kind: QBitErrorKind.Forbidden } => L.T("Access denied by the server."),
        QBitException { Kind: QBitErrorKind.Offline } => L.T("No network connection."),
        QBitException { Kind: QBitErrorKind.Unsupported } => L.T("This server does not support that."),
        QBitException { Kind: QBitErrorKind.Transport } q => q.Detail,
        QBitException { Kind: QBitErrorKind.Conflict } => L.T("Torrent queueing is turned off on the server."),
        QBitException q => q.Detail.Length > 0 ? q.Detail : q.Kind.ToString(),
        _ => e.Message,
    };
}
