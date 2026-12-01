using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace QueBit.Core;

public enum BencodeKind { Integer, Bytes, List, Dictionary }

/// <summary>Bencode value (BEP 3). Dictionary keys are raw byte strings decoded as UTF-8.</summary>
public sealed class Bencode
{
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);

    public BencodeKind Kind { get; }
    public long? Integer { get; }
    public byte[]? Bytes { get; }
    public IReadOnlyList<Bencode>? List { get; }
    public IReadOnlyDictionary<string, Bencode>? Dictionary { get; }

    private Bencode(BencodeKind kind, long? i = null, byte[]? b = null, IReadOnlyList<Bencode>? l = null,
                    IReadOnlyDictionary<string, Bencode>? d = null)
    {
        Kind = kind; Integer = i; Bytes = b; List = l; Dictionary = d;
    }

    public static Bencode OfInteger(long i) => new(BencodeKind.Integer, i: i);
    public static Bencode OfBytes(byte[] b) => new(BencodeKind.Bytes, b: b);
    public static Bencode OfList(IReadOnlyList<Bencode> l) => new(BencodeKind.List, l: l);
    public static Bencode OfDictionary(IReadOnlyDictionary<string, Bencode> d) => new(BencodeKind.Dictionary, d: d);

    /// <summary>The bytes as UTF-8, or null when they are not valid UTF-8.</summary>
    public string? String
    {
        get
        {
            if (Bytes is null) return null;
            try { return StrictUtf8.GetString(Bytes); }
            catch (DecoderFallbackException) { return null; }
        }
    }

    public Bencode? this[string key] => Dictionary is not null && Dictionary.TryGetValue(key, out var v) ? v : null;
}

public enum BencodeError { UnexpectedEnd, InvalidToken, InvalidInteger, TrailingData, TooDeep }

public sealed class BencodeException(BencodeError error, int offset = 0) : Exception($"{error} at {offset}")
{
    public BencodeError Error { get; } = error;
    public int Offset { get; } = offset;
}

/// <summary>Decoder that also remembers the byte range of the top-level <c>info</c> dictionary, needed for the info-hash.</summary>
public sealed class BencodeParser
{
    private readonly byte[] _bytes;
    private int _pos;
    private int _depth;

    private BencodeParser(byte[] bytes) { _bytes = bytes; }

    public (int Start, int End)? InfoRange { get; private set; }

    public static (Bencode Value, (int Start, int End)? InfoRange) Parse(byte[] data)
    {
        var p = new BencodeParser(data);
        var v = p.ParseValue(isTopLevel: true);
        if (p._pos != data.Length) throw new BencodeException(BencodeError.TrailingData, p._pos);
        return (v, p.InfoRange);
    }

    private Bencode ParseValue(bool isTopLevel = false)
    {
        if (_pos >= _bytes.Length) throw new BencodeException(BencodeError.UnexpectedEnd, _pos);
        _depth++;
        try
        {
            if (_depth >= 64) throw new BencodeException(BencodeError.TooDeep, _pos);
            switch (_bytes[_pos])
            {
                case (byte)'i':
                    _pos++;
                    return Bencode.OfInteger(ReadInteger((byte)'e'));
                case (byte)'l':
                {
                    _pos++;
                    var items = new List<Bencode>();
                    while (Peek() != (byte)'e') items.Add(ParseValue());
                    _pos++;
                    return Bencode.OfList(items);
                }
                case (byte)'d':
                {
                    _pos++;
                    var dict = new Dictionary<string, Bencode>(StringComparer.Ordinal);
                    while (Peek() != (byte)'e')
                    {
                        var key = Encoding.UTF8.GetString(ReadBytes());
                        var start = _pos;
                        var value = ParseValue();
                        if (isTopLevel && key == "info") InfoRange = (start, _pos);
                        dict[key] = value;
                    }
                    _pos++;
                    return Bencode.OfDictionary(dict);
                }
                case >= (byte)'0' and <= (byte)'9':
                    return Bencode.OfBytes(ReadBytes());
                default:
                    throw new BencodeException(BencodeError.InvalidToken, _pos);
            }
        }
        finally { _depth--; }
    }

    private byte Peek() => _pos < _bytes.Length ? _bytes[_pos] : throw new BencodeException(BencodeError.UnexpectedEnd, _pos);

    private long ReadInteger(byte terminator)
    {
        var start = _pos;
        while (_pos < _bytes.Length && _bytes[_pos] != terminator) _pos++;
        if (_pos >= _bytes.Length) throw new BencodeException(BencodeError.UnexpectedEnd, _pos);
        var s = Encoding.ASCII.GetString(_bytes, start, _pos - start);
        _pos++;
        if (!long.TryParse(s, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var n))
            throw new BencodeException(BencodeError.InvalidInteger, start);
        return n;
    }

    private byte[] ReadBytes()
    {
        var length = ReadInteger((byte)':');
        if (length < 0 || _pos + length > _bytes.Length) throw new BencodeException(BencodeError.UnexpectedEnd, _pos);
        var d = _bytes.AsSpan(_pos, (int)length).ToArray();
        _pos += (int)length;
        return d;
    }
}

/// <summary>What the "Add torrent" dialog needs from a local .torrent file.</summary>
public sealed class TorrentMetainfo
{
    /// <param name="Index">Index as qBittorrent will number it (order of appearance).</param>
    /// <param name="Path"><c>/</c>-separated path relative to the torrent root.</param>
    public sealed record File(int Index, string Path, long Size);

    public string Name { get; }
    public IReadOnlyList<File> Files { get; }
    public long TotalSize { get; }
    public long PieceLength { get; }
    public bool IsPrivate { get; }
    public string? Comment { get; }
    public string? CreatedBy { get; }
    public DateTimeOffset? CreationDate { get; }
    public IReadOnlyList<string> Trackers { get; }
    /// <summary>v1 info-hash (SHA-1 of the bencoded <c>info</c> dictionary), lowercase hex.</summary>
    public string InfoHashV1 { get; }

    public TorrentMetainfo(byte[] data)
    {
        var (root, infoRange) = BencodeParser.Parse(data);
        if (root["info"]?.Dictionary is null || infoRange is not { } range) throw new BencodeException(BencodeError.InvalidToken);
        var info = root["info"]!;

        var rootName = info["name.utf-8"]?.String ?? info["name"]?.String ?? "torrent";
        Name = rootName;
        PieceLength = info["piece length"]?.Integer ?? 0;
        IsPrivate = info["private"]?.Integer == 1;
        Comment = root["comment.utf-8"]?.String ?? root["comment"]?.String;
        CreatedBy = root["created by"]?.String;
        CreationDate = root["creation date"]?.Integer is { } created ? DateTimeOffset.FromUnixTimeSeconds(created) : null;

        var trackers = new List<string>();
        foreach (var tier in root["announce-list"]?.List ?? [])
            trackers.AddRange((tier.List ?? []).Select(t => t.String).OfType<string>());
        if (trackers.Count == 0 && root["announce"]?.String is { } announce) trackers.Add(announce);
        Trackers = trackers;

        var files = new List<File>();
        if (info["files"]?.List is { } list)
        {
            // multi-file v1; BEP 47 padding files are skipped by qBittorrent's numbering too
            var index = 0;
            foreach (var entry in list)
            {
                var attr = entry["attr"]?.String ?? "";
                if (attr.Contains('p')) continue;
                var parts = ((entry["path.utf-8"] ?? entry["path"])?.List ?? []).Select(p => p.String).OfType<string>();
                files.Add(new File(index, string.Join("/", parts), entry["length"]?.Integer ?? 0));
                index++;
            }
        }
        else if (info["length"]?.Integer is { } length)
        {
            files.Add(new File(0, rootName, length));
        }
        Files = files;
        TotalSize = files.Sum(f => f.Size);

        InfoHashV1 = Convert.ToHexStringLower(SHA1.HashData(data.AsSpan(range.Start, range.End - range.Start)));
    }

    /// <summary>Multi-file torrents prefix every file with the root folder in qBittorrent.</summary>
    public bool IsMultiFile => Files.Count > 1 || Files.FirstOrDefault()?.Path != Name;
}

/// <summary>Minimal magnet link parser.</summary>
public sealed class MagnetLink
{
    public string? InfoHash { get; }
    public string? DisplayName { get; }
    public IReadOnlyList<string> Trackers { get; }

    private MagnetLink(string? infoHash, string? displayName, IReadOnlyList<string> trackers)
    {
        InfoHash = infoHash; DisplayName = displayName; Trackers = trackers;
    }

    public static MagnetLink? Parse(string input)
    {
        var s = input.Trim();
        if (!s.StartsWith("magnet:", StringComparison.OrdinalIgnoreCase)) return null;
        var q = s.IndexOf('?');
        var items = new List<(string Name, string Value)>();
        if (q >= 0)
            foreach (var part in s[(q + 1)..].Split('&', StringSplitOptions.RemoveEmptyEntries))
            {
                var eq = part.IndexOf('=');
                var name = Uri.UnescapeDataString(eq >= 0 ? part[..eq] : part);
                var value = eq >= 0 ? Uri.UnescapeDataString(part[(eq + 1)..]) : "";
                items.Add((name, value));
            }
        var xt = items.FirstOrDefault(i => i.Name == "xt" && i.Value.StartsWith("urn:btih:", StringComparison.Ordinal)).Value;
        var hash = xt is null ? null : NormalizeHash(xt["urn:btih:".Length..]);
        if (hash is null && !items.Any(i => i.Name == "xt")) return null;
        return new MagnetLink(hash,
            items.Where(i => i.Name == "dn").Select(i => i.Value).FirstOrDefault(),
            items.Where(i => i.Name == "tr").Select(i => i.Value).ToList());
    }

    /// <summary>Hex (40 chars) stays as is; base32 (32 chars, RFC 4648) is converted to hex.</summary>
    internal static string NormalizeHash(string value)
    {
        if (value.Length != 32) return value.ToLowerInvariant();
        const string alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        int bits = 0, buffer = 0;
        var bytes = new List<byte>();
        foreach (var ch in value.ToUpperInvariant())
        {
            var v = alphabet.IndexOf(ch);
            if (v < 0) return value.ToLowerInvariant();
            buffer = (buffer << 5) | v;
            bits += 5;
            if (bits >= 8)
            {
                bits -= 8;
                bytes.Add((byte)((buffer >> bits) & 0xFF));
            }
        }
        return Convert.ToHexStringLower(bytes.ToArray());
    }
}
