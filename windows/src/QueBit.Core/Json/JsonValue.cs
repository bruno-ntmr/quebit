using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace QueBit.Core;

public enum JsonKind { Null, Bool, Number, String, Array, Object }

/// <summary>
/// Untyped JSON value. qBittorrent's <c>sync/*</c> endpoints send partial objects (only changed keys),
/// so raw dictionaries are kept and merged before projecting into typed models.
/// Immutable: a merged object is always a new dictionary, so a <see cref="Torrent"/> never changes under you.
/// </summary>
[JsonConverter(typeof(JsonValueConverter))]
public sealed class JsonValue : IEquatable<JsonValue>
{
    private readonly bool _bool;
    private readonly double _number;
    private readonly string? _string;
    private readonly IReadOnlyList<JsonValue>? _array;
    private readonly JObject? _object;

    public JsonKind Kind { get; }

    private JsonValue(JsonKind kind, bool b = false, double n = 0, string? s = null,
                      IReadOnlyList<JsonValue>? a = null, JObject? o = null)
    {
        Kind = kind; _bool = b; _number = n; _string = s; _array = a; _object = o;
    }

    public static readonly JsonValue Null = new(JsonKind.Null);
    public static readonly JsonValue True = new(JsonKind.Bool, b: true);
    public static readonly JsonValue False = new(JsonKind.Bool, b: false);

    public static JsonValue Of(bool b) => b ? True : False;
    public static JsonValue Of(double n) => new(JsonKind.Number, n: n);
    public static JsonValue Of(string s) => new(JsonKind.String, s: s);
    public static JsonValue Of(IEnumerable<JsonValue> a) => new(JsonKind.Array, a: a.ToList());
    public static JsonValue Of(JObject o) => new(JsonKind.Object, o: o);
    public static JsonValue Of(IEnumerable<string> a) => Of(a.Select(Of));

    public static implicit operator JsonValue(bool b) => Of(b);
    public static implicit operator JsonValue(double n) => Of(n);
    public static implicit operator JsonValue(long n) => Of(n);
    public static implicit operator JsonValue(int n) => Of(n);
    public static implicit operator JsonValue(string s) => Of(s);

    public string? AsString => Kind == JsonKind.String ? _string : null;

    /// <summary>Numbers, numeric strings (e.g. <c>"global_ratio": "0.79"</c>) and bools (1/0).</summary>
    public double? AsDouble => Kind switch
    {
        JsonKind.Number => _number,
        JsonKind.String => double.TryParse(_string, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : null,
        JsonKind.Bool => _bool ? 1 : 0,
        _ => null
    };

    public long? AsInt64 => AsDouble is { } d && double.IsFinite(d) ? (long)Math.Clamp(d, long.MinValue, long.MaxValue) : null;
    public int? AsInt => AsDouble is { } d && double.IsFinite(d) ? (int)Math.Clamp(d, int.MinValue, int.MaxValue) : null;

    public bool? AsBool => Kind switch
    {
        JsonKind.Bool => _bool,
        JsonKind.Number => _number != 0,
        _ => null
    };

    public IReadOnlyList<JsonValue>? AsArray => Kind == JsonKind.Array ? _array : null;
    public JObject? AsObject => Kind == JsonKind.Object ? _object : null;

    public JsonValue? this[string key] => _object is not null && _object.TryGetValue(key, out var v) ? v : null;

    // MARK: Parsing / writing

    public static JsonValue Parse(ReadOnlySpan<byte> utf8)
    {
        var reader = new Utf8JsonReader(utf8, new JsonReaderOptions { AllowTrailingCommas = true });
        if (!reader.Read()) throw new JsonException("Empty JSON");
        var value = Read(ref reader);
        if (reader.Read()) throw new JsonException("Trailing data after JSON value");
        return value;
    }

    public static JsonValue Parse(string json) => Parse(Encoding.UTF8.GetBytes(json));

    internal static JsonValue Read(ref Utf8JsonReader reader)
    {
        switch (reader.TokenType)
        {
            case JsonTokenType.Null: return Null;
            case JsonTokenType.True: return True;
            case JsonTokenType.False: return False;
            case JsonTokenType.Number: return Of(reader.GetDouble());
            case JsonTokenType.String: return Of(reader.GetString()!);
            case JsonTokenType.StartArray:
            {
                var list = new List<JsonValue>();
                while (reader.Read() && reader.TokenType != JsonTokenType.EndArray) list.Add(Read(ref reader));
                return new JsonValue(JsonKind.Array, a: list);
            }
            case JsonTokenType.StartObject:
            {
                var obj = new JObject(StringComparer.Ordinal);
                while (reader.Read() && reader.TokenType != JsonTokenType.EndObject)
                {
                    var key = reader.GetString()!;
                    reader.Read();
                    obj[key] = Read(ref reader);
                }
                return new JsonValue(JsonKind.Object, o: obj);
            }
            default: throw new JsonException($"Unexpected token {reader.TokenType}");
        }
    }

    internal void Write(Utf8JsonWriter w)
    {
        switch (Kind)
        {
            case JsonKind.Null: w.WriteNullValue(); break;
            case JsonKind.Bool: w.WriteBooleanValue(_bool); break;
            case JsonKind.Number:
                if (_number == Math.Floor(_number) && Math.Abs(_number) < 9e15) w.WriteNumberValue((long)_number);
                else w.WriteNumberValue(_number);
                break;
            case JsonKind.String: w.WriteStringValue(_string); break;
            case JsonKind.Array:
                w.WriteStartArray();
                foreach (var v in _array!) v.Write(w);
                w.WriteEndArray();
                break;
            case JsonKind.Object:
                w.WriteStartObject();
                foreach (var (k, v) in _object!) { w.WritePropertyName(k); v.Write(w); }
                w.WriteEndObject();
                break;
        }
    }

    public byte[] ToUtf8()
    {
        using var ms = new MemoryStream();
        using (var w = new Utf8JsonWriter(ms)) Write(w);
        return ms.ToArray();
    }

    public override string ToString() => Encoding.UTF8.GetString(ToUtf8());

    // MARK: Equality (deep)

    public bool Equals(JsonValue? other)
    {
        if (other is null) return false;
        if (ReferenceEquals(this, other)) return true;
        if (Kind != other.Kind) return false;
        return Kind switch
        {
            JsonKind.Null => true,
            JsonKind.Bool => _bool == other._bool,
            JsonKind.Number => _number.Equals(other._number),
            JsonKind.String => _string == other._string,
            JsonKind.Array => _array!.SequenceEqual(other._array!),
            JsonKind.Object => ObjectEquals(_object!, other._object!),
            _ => false
        };
    }

    public static bool ObjectEquals(JObject a, JObject b)
    {
        if (ReferenceEquals(a, b)) return true;
        if (a.Count != b.Count) return false;
        foreach (var (k, v) in a)
            if (!b.TryGetValue(k, out var w) || !v.Equals(w)) return false;
        return true;
    }

    public override bool Equals(object? obj) => obj is JsonValue v && Equals(v);

    public override int GetHashCode() => Kind switch
    {
        JsonKind.Bool => _bool.GetHashCode(),
        JsonKind.Number => _number.GetHashCode(),
        JsonKind.String => _string!.GetHashCode(),
        JsonKind.Array => _array!.Count,
        JsonKind.Object => _object!.Count,
        _ => 0
    };

    public static bool operator ==(JsonValue? a, JsonValue? b) => a is null ? b is null : a.Equals(b);
    public static bool operator !=(JsonValue? a, JsonValue? b) => !(a == b);
}

public sealed class JsonValueConverter : JsonConverter<JsonValue>
{
    public override bool HandleNull => true;
    public override JsonValue Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) => JsonValue.Read(ref reader);
    public override void Write(Utf8JsonWriter writer, JsonValue value, JsonSerializerOptions options) => value.Write(writer);
}

public static class JObjectExtensions
{
    /// <summary>Shallow merge into a <b>new</b> dictionary: keys from <paramref name="patch"/> win.</summary>
    public static JObject Merged(this JObject? self, JObject patch)
    {
        var result = self is null ? new JObject(patch.Count, StringComparer.Ordinal) : new JObject(self, StringComparer.Ordinal);
        foreach (var (k, v) in patch) result[k] = v;
        return result;
    }

    public static JsonValue? Get(this JObject o, string key) => o.TryGetValue(key, out var v) ? v : null;
}
