using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace QueBit.Core;

/// <summary>
/// Maps a folder on the server to a folder on this PC, e.g. <c>/downloads</c> → <c>\\nas\downloads</c> or <c>Z:\</c>.
/// </summary>
public sealed record LocalAccess(string RemotePath, string LocalPath)
{
    /// <summary>Path components below <see cref="RemotePath"/> for a server path, or null if it lies elsewhere.</summary>
    public IReadOnlyList<string>? RelativeComponents(string serverPath) => RelativeComponents(serverPath, RemotePath);

    public static IReadOnlyList<string>? RelativeComponents(string path, string root)
    {
        var rootParts = root.Split('/', StringSplitOptions.RemoveEmptyEntries);
        var parts = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length < rootParts.Length || !parts.Take(rootParts.Length).SequenceEqual(rootParts)) return null;
        return parts.Skip(rootParts.Length).ToList();
    }

    /// <summary>The local path for a server path, or null when it is outside the mapped folder.</summary>
    public string? LocalPathFor(string serverPath) =>
        RelativeComponents(serverPath) is { } parts ? Path.Combine([LocalPath, .. parts]) : null;

    /// <summary>
    /// The server path for a folder picked on this PC (<c>\\nas\downloads\movies</c> → <c>/downloads/movies</c>), or null
    /// when it is outside <see cref="LocalPath"/>. Compared as text, case-insensitively, either slash.
    /// </summary>
    public string? ServerPathFor(string localPath)
    {
        static string Norm(string p) => p.Replace('/', '\\').TrimEnd('\\');
        var root = Norm(LocalPath);
        var full = Norm(localPath);
        string[] rest;
        if (full.Equals(root, StringComparison.OrdinalIgnoreCase)) rest = [];
        else if (full.StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase))
            rest = full[(root.Length + 1)..].Split('\\', StringSplitOptions.RemoveEmptyEntries);
        else return null;
        return ServerPath(RemotePath, rest);
    }

    /// <summary><c>/downloads</c> + [movies, 2026] → <c>/downloads/movies/2026</c>.</summary>
    public static string ServerPath(string remoteRoot, IEnumerable<string> components)
    {
        var path = remoteRoot.TrimEnd('/');
        foreach (var c in components) path += "/" + c;
        return path.Length == 0 ? "/" : path;
    }
}

/// <summary>A saved connection. The password is <i>not</i> part of it — it lives in the Credential Manager.</summary>
public sealed record ServerConfig
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public required string Name { get; init; }
    /// <summary>e.g. <c>http://nas.local:8888/</c> (a path prefix behind a reverse proxy is allowed).</summary>
    public required Uri Url { get; init; }
    public string Username { get; init; } = "";
    public bool TrustSelfSigned { get; init; }
    public bool ConnectOnLaunch { get; init; } = true;
    /// <summary>Polling interval in seconds; null = use the server's <c>refresh_interval</c>.</summary>
    public double? RefreshInterval { get; init; }
    /// <summary>Server folders reachable from this PC, e.g. /downloads → \\nas\downloads and /media → M:\.</summary>
    public IReadOnlyList<LocalAccess>? LocalFolders { get; init; }
    /// <summary>The single mapping of configs saved before several were supported; read, never written.</summary>
    [JsonPropertyName("localAccess"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public LocalAccess? LegacyLocalAccess { get; init; }
    public BackendKind Kind { get; init; } = BackendKind.QBittorrent;

    /// <summary>All folder mappings (old configs: their single one).</summary>
    [JsonIgnore] public IReadOnlyList<LocalAccess> Folders => LocalFolders ?? (LegacyLocalAccess is { } a ? [a] : []);
    [JsonIgnore] public bool HasLocalFolders => Folders.Count > 0;

    /// <summary>The mapping that covers a server path: the most specific one when they nest (/data and /data/movies).</summary>
    public LocalAccess? FolderFor(string serverPath) =>
        Folders.Where(a => a.RelativeComponents(serverPath) is not null)
               .MaxBy(a => a.RemotePath.Split('/', StringSplitOptions.RemoveEmptyEntries).Length);

    /// <summary>The path on this PC for a server path, or null when no mapping covers it.</summary>
    public string? LocalPathFor(string serverPath) => FolderFor(serverPath)?.LocalPathFor(serverPath);

    /// <summary>The server path for a folder on this PC, through the most specific mapping that contains it.</summary>
    public string? ServerPathFor(string localPath) =>
        Folders.Where(a => a.ServerPathFor(localPath) is not null)
               .MaxBy(a => a.LocalPath.TrimEnd('\\', '/').Length)?.ServerPathFor(localPath);

    [JsonIgnore] public bool IsPlainHttp => Url.Scheme.Equals("http", StringComparison.OrdinalIgnoreCase);

    /// <summary>Parses user input like <c>nas.local:8888</c> or <c>http://nas:8888/qbt/</c>.</summary>
    public static Uri? NormalizedUrl(string input)
    {
        var s = input.Trim();
        if (s.Length == 0) return null;
        if (!s.Contains("://", StringComparison.Ordinal)) s = "http://" + s;
        if (!Uri.TryCreate(s, UriKind.Absolute, out var u)) return null;
        var scheme = u.Scheme.ToLowerInvariant();
        if (scheme is not ("http" or "https") || u.Host.Length == 0) return null;
        var b = new UriBuilder(u) { Scheme = scheme, Query = "", Fragment = "" };
        if (!b.Path.EndsWith('/')) b.Path += "/";
        if (u.IsDefaultPort) b.Port = -1;
        return b.Uri;
    }
}

/// <summary>Persists the server list as JSON in <c>%APPDATA%\QueBit\servers.json</c>.</summary>
public sealed class ServerConfigStore(string? filePath = null)
{
    public static readonly JsonSerializerOptions Json = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Converters = { new JsonStringEnumConverter(JsonNamingPolicy.CamelCase) },
    };

    public string FilePath { get; } = filePath ?? Path.Combine(AppPaths.Roaming, "servers.json");

    public List<ServerConfig> Load()
    {
        try { return JsonSerializer.Deserialize<List<ServerConfig>>(File.ReadAllBytes(FilePath), Json) ?? []; }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return []; }
    }

    public void Save(IReadOnlyList<ServerConfig> servers)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        var tmp = FilePath + ".tmp";
        File.WriteAllBytes(tmp, JsonSerializer.SerializeToUtf8Bytes(servers, Json));
        File.Move(tmp, FilePath, overwrite: true);
    }
}

public static class AppPaths
{
    public static string Roaming => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "QueBit");
    public static string Local => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "QueBit");
}

/// <summary>Where server passwords live.</summary>
public interface IPasswordStore
{
    string? Password(Guid id);
    void SetPassword(string password, Guid id);
    void DeletePassword(Guid id);
}

/// <summary>For demo mode and tests: nothing touches the disk.</summary>
public sealed class InMemoryPasswordStore : IPasswordStore
{
    private readonly Dictionary<Guid, string> _all = [];
    public string? Password(Guid id) { lock (_all) return _all.GetValueOrDefault(id); }
    public void SetPassword(string password, Guid id) { lock (_all) _all[id] = password; }
    public void DeletePassword(Guid id) { lock (_all) _all.Remove(id); }
}

/// <summary>Windows Credential Manager (generic credentials, per user), keyed by server id.</summary>
[SupportedOSPlatform("windows")]
public sealed class CredentialManagerStore(string prefix = "QueBit/server/") : IPasswordStore
{
    private string Target(Guid id) => prefix + id.ToString("D");

    public string? Password(Guid id)
    {
        if (!Native.CredRead(Target(id), Native.CRED_TYPE_GENERIC, 0, out var ptr)) return null;
        try
        {
            var cred = Marshal.PtrToStructure<Native.CREDENTIAL>(ptr);
            if (cred.CredentialBlob == IntPtr.Zero || cred.CredentialBlobSize == 0) return "";
            var bytes = new byte[cred.CredentialBlobSize];
            Marshal.Copy(cred.CredentialBlob, bytes, 0, bytes.Length);
            return Encoding.Unicode.GetString(bytes);
        }
        finally { Native.CredFree(ptr); }
    }

    public void SetPassword(string password, Guid id)
    {
        var blob = Encoding.Unicode.GetBytes(password);
        var handle = GCHandle.Alloc(blob, GCHandleType.Pinned);
        try
        {
            var cred = new Native.CREDENTIAL
            {
                Type = Native.CRED_TYPE_GENERIC,
                TargetName = Target(id),
                CredentialBlob = handle.AddrOfPinnedObject(),
                CredentialBlobSize = (uint)blob.Length,
                Persist = Native.CRED_PERSIST_LOCAL_MACHINE,
                UserName = "QueBit",
            };
            if (!Native.CredWrite(ref cred, 0)) throw new InvalidOperationException($"CredWrite failed: {Marshal.GetLastPInvokeError()}");
        }
        finally { handle.Free(); }
    }

    public void DeletePassword(Guid id) => Native.CredDelete(Target(id), Native.CRED_TYPE_GENERIC, 0);

    private static class Native
    {
        public const uint CRED_TYPE_GENERIC = 1;
        public const uint CRED_PERSIST_LOCAL_MACHINE = 2;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct CREDENTIAL
        {
            public uint Flags;
            public uint Type;
            public string TargetName;
            public string? Comment;
            public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
            public uint CredentialBlobSize;
            public IntPtr CredentialBlob;
            public uint Persist;
            public uint AttributeCount;
            public IntPtr Attributes;
            public string? TargetAlias;
            public string? UserName;
        }

        [DllImport("advapi32.dll", EntryPoint = "CredReadW", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern bool CredRead(string target, uint type, uint flags, out IntPtr credential);

        [DllImport("advapi32.dll", EntryPoint = "CredWriteW", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern bool CredWrite(ref CREDENTIAL credential, uint flags);

        [DllImport("advapi32.dll", EntryPoint = "CredDeleteW", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern bool CredDelete(string target, uint type, uint flags);

        [DllImport("advapi32.dll")]
        public static extern void CredFree(IntPtr buffer);
    }
}
