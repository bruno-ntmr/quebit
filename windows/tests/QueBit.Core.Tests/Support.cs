using System.Text;

namespace QueBit.Core.Tests;

/// <summary>Scripted fake server.</summary>
public sealed class StubTransport(Func<HttpRequest, StubTransport.Reply> handler) : IHttpTransport
{
    public sealed record Reply(int Status, string Body, Dictionary<string, string>? Headers = null);

    private readonly object _lock = new();
    private readonly List<HttpRequest> _requests = [];

    public Task<HttpReply> SendAsync(HttpRequest request, CancellationToken ct = default)
    {
        Reply reply;
        lock (_lock)
        {
            _requests.Add(request);
            reply = handler(request);
        }
        return Task.FromResult(new HttpReply(reply.Status, Encoding.UTF8.GetBytes(reply.Body), request.Url, reply.Headers));
    }

    public IReadOnlyList<HttpRequest> Requests { get { lock (_lock) return _requests.ToList(); } }
    public IReadOnlyList<string> Paths => Requests.Select(r => r.Url.AbsolutePath).ToList();
}

public static class TestExtensions
{
    public static string Path(this HttpRequest r) => r.Url.AbsolutePath;

    public static Dictionary<string, string> FormBody(this HttpRequest r)
    {
        var result = new Dictionary<string, string>();
        if (r.Body is null) return result;
        foreach (var pair in Encoding.UTF8.GetString(r.Body).Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var kv = pair.Split('=', 2).Select(Uri.UnescapeDataString).ToArray();
            result[kv[0]] = kv.Length > 1 ? kv[1] : "";
        }
        return result;
    }

    public static string BodyText(this HttpRequest r) => r.Body is null ? "" : Encoding.UTF8.GetString(r.Body);
    public static JObject JsonBody(this HttpRequest r) => JsonValue.Parse(r.Body!).AsObject!;
}

public static class Fixtures
{
    public static byte[] Load(string name) => File.ReadAllBytes(System.IO.Path.Combine(AppContext.BaseDirectory, "Fixtures", name + ".json"));
    public static MainDataResponse MainData(string name) => MainDataResponse.Parse(Load(name));
    public static MainDataResponse MainDataJson(string json) => MainDataResponse.Parse(Encoding.UTF8.GetBytes(json));
    public static JObject Obj(string json) => JsonValue.Parse(json).AsObject!;
}

public static class Assert2
{
    public static async Task<QBitException> ThrowsQBit(QBitErrorKind kind, Func<Task> action, string? detail = null)
    {
        var e = await Assert.ThrowsAsync<QBitException>(action);
        Assert.Equal(kind, e.Kind);
        if (detail is not null) Assert.Equal(detail, e.Detail);
        return e;
    }
}

/// <summary>A fact that runs only when the given environment variable is set (live-server checks).</summary>
public sealed class EnvFactAttribute : FactAttribute
{
    public EnvFactAttribute(string variable)
    {
        if (string.IsNullOrEmpty(Environment.GetEnvironmentVariable(variable))) Skip = $"{variable} is not set";
    }
}

public sealed class WindowsFactAttribute : FactAttribute
{
    public WindowsFactAttribute()
    {
        if (!OperatingSystem.IsWindows()) Skip = "Windows only";
    }
}
