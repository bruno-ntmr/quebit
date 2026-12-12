using System.Globalization;
using System.Text;

namespace QueBit.Core;

/// <summary>WebAPI version, e.g. "2.11.2" (qBittorrent 5.0.0).</summary>
public readonly record struct ApiVersion(int Major, int Minor, int Patch = 0) : IComparable<ApiVersion>
{
    public static ApiVersion? Parse(string s)
    {
        var parts = s.Trim().Trim('v').Split('.');
        if (parts.Length < 2) return null;
        if (!int.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out var ma)) return null;
        if (!int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out var mi)) return null;
        var pa = parts.Length > 2 && int.TryParse(parts[2], NumberStyles.None, CultureInfo.InvariantCulture, out var p) ? p : 0;
        return new ApiVersion(ma, mi, pa);
    }

    public int CompareTo(ApiVersion o) =>
        Major != o.Major ? Major.CompareTo(o.Major) : Minor != o.Minor ? Minor.CompareTo(o.Minor) : Patch.CompareTo(o.Patch);

    public static bool operator <(ApiVersion a, ApiVersion b) => a.CompareTo(b) < 0;
    public static bool operator >(ApiVersion a, ApiVersion b) => a.CompareTo(b) > 0;
    public static bool operator <=(ApiVersion a, ApiVersion b) => a.CompareTo(b) <= 0;
    public static bool operator >=(ApiVersion a, ApiVersion b) => a.CompareTo(b) >= 0;

    public override string ToString() => $"{Major}.{Minor}.{Patch}";

    /// <summary>qBittorrent 5.0 renamed pause/resume to stop/start.</summary>
    public bool UsesStopStart => this >= new ApiVersion(2, 11, 0);
}

public enum ContentLayout { Original, Subfolder, NoSubfolder }

public enum ShareLimitKind { ServerDefault, Unlimited, Custom }

/// <summary>Per-torrent seeding limit override when adding a torrent (share ratio, seeding time, or inactive time).</summary>
public readonly record struct ShareLimit<T>(ShareLimitKind Kind, T Value = default!) where T : struct
{
    public static ShareLimit<T> ServerDefault => new(ShareLimitKind.ServerDefault);
    public static ShareLimit<T> Unlimited => new(ShareLimitKind.Unlimited);
    public static ShareLimit<T> Custom(T value) => new(ShareLimitKind.Custom, value);
}

/// <summary>Parameters for <c>torrents/add</c>.</summary>
public sealed class AddTorrentRequest
{
    public sealed record TorrentFileUpload(string FileName, byte[] Data);

    /// <summary>Magnet links or http(s) URLs to .torrent files.</summary>
    public List<string> Urls { get; set; } = [];
    public List<TorrentFileUpload> Files { get; set; } = [];

    public string? SavePath { get; set; }
    public string? Category { get; set; }
    public List<string> Tags { get; set; } = [];
    public bool StartStopped { get; set; }
    public bool SkipChecking { get; set; }
    public bool SequentialDownload { get; set; }
    public bool FirstLastPiecePriority { get; set; }
    public ContentLayout? ContentLayout { get; set; }
    public bool AddToTopOfQueue { get; set; }
    public string? Rename { get; set; }
    /// <summary>qBittorrent ≥ 4.6: "MetadataReceived" / "FilesChecked" — the torrent stops by itself then.</summary>
    public string? StopCondition { get; set; }
    /// <summary>Share ratio after which seeding stops.</summary>
    public ShareLimit<double> RatioLimit { get; set; } = ShareLimit<double>.ServerDefault;
    /// <summary>Total seeding time limit in minutes (qBittorrent).</summary>
    public ShareLimit<int> SeedingTimeLimit { get; set; } = ShareLimit<int>.ServerDefault;
    /// <summary>Inactive seeding time limit in minutes.</summary>
    public ShareLimit<int> InactiveSeedingTimeLimit { get; set; } = ShareLimit<int>.ServerDefault;

    internal List<(string, string)> FormFields()
    {
        var f = new List<(string, string)>();
        if (Urls.Count > 0) f.Add(("urls", string.Join("\n", Urls)));
        if (!string.IsNullOrEmpty(SavePath)) f.Add(("savepath", SavePath));
        if (Category is not null) f.Add(("category", Category));
        if (Tags.Count > 0) f.Add(("tags", string.Join(",", Tags)));
        // "stopped" is the 5.x name, "paused" the 4.x one; unknown keys are ignored.
        f.Add(("stopped", StartStopped ? "true" : "false"));
        f.Add(("paused", StartStopped ? "true" : "false"));
        if (SkipChecking) f.Add(("skip_checking", "true"));
        if (SequentialDownload) f.Add(("sequentialDownload", "true"));
        if (FirstLastPiecePriority) f.Add(("firstLastPiecePrio", "true"));
        if (ContentLayout is { } layout) f.Add(("contentLayout", layout.ToString()));
        if (AddToTopOfQueue) f.Add(("addToTopOfQueue", "true"));
        if (!string.IsNullOrEmpty(Rename)) f.Add(("rename", Rename));
        if (StopCondition is not null) f.Add(("stopCondition", StopCondition));
        switch (RatioLimit.Kind)
        {
            case ShareLimitKind.Unlimited: f.Add(("ratioLimit", "-1")); break;
            case ShareLimitKind.Custom: f.Add(("ratioLimit", Math.Max(0, RatioLimit.Value).ToString(CultureInfo.InvariantCulture))); break;
        }
        switch (SeedingTimeLimit.Kind)
        {
            case ShareLimitKind.Unlimited: f.Add(("seedingTimeLimit", "-1")); break;
            case ShareLimitKind.Custom: f.Add(("seedingTimeLimit", Math.Max(0, SeedingTimeLimit.Value).ToString(CultureInfo.InvariantCulture))); break;
        }
        switch (InactiveSeedingTimeLimit.Kind)
        {
            case ShareLimitKind.Unlimited: f.Add(("inactiveSeedingTimeLimit", "-1")); break;
            case ShareLimitKind.Custom: f.Add(("inactiveSeedingTimeLimit", Math.Max(0, InactiveSeedingTimeLimit.Value).ToString(CultureInfo.InvariantCulture))); break;
        }
        return f;
    }
}

/// <summary>Minimal multipart/form-data encoder.</summary>
internal sealed class MultipartBody
{
    private readonly MemoryStream _data = new();
    public string Boundary { get; } = $"QueBit-{Guid.NewGuid().ToString().ToUpperInvariant()}";
    public string ContentType => $"multipart/form-data; boundary={Boundary}";

    public void AddField(string name, string value)
    {
        Append($"--{Boundary}\r\n");
        Append($"Content-Disposition: form-data; name=\"{name}\"\r\n\r\n");
        Append(value);
        Append("\r\n");
    }

    public void AddFile(string field, string fileName, string mimeType, byte[] content)
    {
        var safeName = fileName.Replace("\"", "_");
        Append($"--{Boundary}\r\n");
        Append($"Content-Disposition: form-data; name=\"{field}\"; filename=\"{safeName}\"\r\n");
        Append($"Content-Type: {mimeType}\r\n\r\n");
        _data.Write(content);
        Append("\r\n");
    }

    public byte[] Finish()
    {
        Append($"--{Boundary}--\r\n");
        return _data.ToArray();
    }

    private void Append(string s) => _data.Write(Encoding.UTF8.GetBytes(s));
}
