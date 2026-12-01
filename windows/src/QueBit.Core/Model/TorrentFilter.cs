using System.Globalization;

namespace QueBit.Core;

/// <summary>Status groups shown in the sidebar (same semantics as the qBittorrent WebUI).</summary>
public enum StatusFilter { All, Downloading, Seeding, Completed, Stopped, Active, Inactive, Stalled, Checking, Moving, Errored }

public static class StatusFilters
{
    public static bool Matches(this StatusFilter f, Torrent t) => f switch
    {
        StatusFilter.All => true,
        StatusFilter.Downloading => t.State.IsDownloading,
        StatusFilter.Seeding => t.State.IsSeeding,
        StatusFilter.Completed => t.State.IsCompleted,
        StatusFilter.Stopped => t.State.IsStopped,
        StatusFilter.Active => t.IsActive,
        StatusFilter.Inactive => !t.IsActive,
        StatusFilter.Stalled => t.State.IsStalled,
        StatusFilter.Checking => t.State.IsChecking,
        StatusFilter.Moving => t.State.IsMoving,
        StatusFilter.Errored => t.State.IsErrored,
        _ => false,
    };
}

public enum SidebarFilterKind { Status, Category, Tag, Tracker }

/// <summary>
/// What the sidebar has selected. <c>Category("")</c> = uncategorized, <c>Tag("")</c> = untagged,
/// <c>Tracker("")</c> = torrents without a working tracker.
/// </summary>
public sealed record SidebarFilter(SidebarFilterKind Kind, StatusFilter Status = StatusFilter.All, string Name = "")
{
    public static SidebarFilter OfStatus(StatusFilter s) => new(SidebarFilterKind.Status, s);
    public static SidebarFilter OfCategory(string c) => new(SidebarFilterKind.Category, Name: c);
    public static SidebarFilter OfTag(string t) => new(SidebarFilterKind.Tag, Name: t);
    public static SidebarFilter OfTracker(string host) => new(SidebarFilterKind.Tracker, Name: host);
    public static readonly SidebarFilter All = OfStatus(StatusFilter.All);

    /// <param name="trackerIndex">host → hashes (<see cref="MainDataStore.HashesByTrackerHost"/>).
    /// Without it the torrent's current tracker is used.</param>
    public bool Matches(Torrent t, IReadOnlyDictionary<string, HashSet<string>>? trackerIndex = null) => Kind switch
    {
        SidebarFilterKind.Status => Status.Matches(t),
        SidebarFilterKind.Category => t.Category == Name,
        SidebarFilterKind.Tag => Name.Length == 0 ? t.Tags.Count == 0 : t.Tags.Contains(Name),
        SidebarFilterKind.Tracker => trackerIndex is not null
            ? trackerIndex.TryGetValue(Name, out var hashes) && hashes.Contains(t.Hash)
            : (t.TrackerHost ?? "") == Name,
        _ => false,
    };
}

public static class TorrentSearch
{
    private static readonly CompareInfo Compare = CultureInfo.InvariantCulture.CompareInfo;

    public static string[] Words(string search) => search.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);

    /// <summary>Case- and diacritic-insensitive name search; every word must match.</summary>
    public static bool NameMatches(string name, string[] words)
    {
        foreach (var w in words)
            if (Compare.IndexOf(name, w, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) < 0) return false;
        return true;
    }

    public static List<Torrent> Filtered(this IEnumerable<Torrent> torrents, SidebarFilter filter, string search,
                                         IReadOnlyDictionary<string, HashSet<string>>? trackerIndex = null)
    {
        var words = Words(search);
        return torrents.Where(t => filter.Matches(t, trackerIndex) && NameMatches(t.Name, words)).ToList();
    }
}
