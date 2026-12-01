using System.Net;
using System.Net.Http.Headers;
using System.Net.Security;
using System.Net.Sockets;

namespace QueBit.Core;

/// <summary>Transport-neutral request, so tests can stub the server without HttpClient.</summary>
public sealed class HttpRequest
{
    public HttpRequest(Uri url, string method = "GET") { Url = url; Method = method; }

    public Uri Url { get; }
    public string Method { get; set; }
    public Dictionary<string, string> Headers { get; } = new(StringComparer.OrdinalIgnoreCase);
    public byte[]? Body { get; set; }

    public string? Header(string name) => Headers.TryGetValue(name, out var v) ? v : null;
}

public sealed class HttpReply
{
    public HttpReply(int status, byte[] body, Uri url, IEnumerable<KeyValuePair<string, string>>? headers = null)
    {
        Status = status; Body = body; Url = url;
        if (headers is not null)
            foreach (var (k, v) in headers)
            {
                if (!_headers.TryGetValue(k, out var list)) _headers[k] = list = [];
                list.Add(v);
            }
    }

    private readonly Dictionary<string, List<string>> _headers = new(StringComparer.OrdinalIgnoreCase);

    public int Status { get; }
    public byte[] Body { get; }
    public Uri Url { get; }

    public string? Header(string name) => _headers.TryGetValue(name, out var v) && v.Count > 0 ? v[0] : null;
    public IReadOnlyList<string> HeaderValues(string name) => _headers.TryGetValue(name, out var v) ? v : [];
    public string Text => System.Text.Encoding.UTF8.GetString(Body);
}

/// <summary>Sends a request and returns body + response. Abstracted so tests can stub the server.</summary>
public interface IHttpTransport
{
    Task<HttpReply> SendAsync(HttpRequest request, CancellationToken ct = default);
}

/// <summary>
/// HttpClient-based transport. One per server connection; cookies are handled manually by the
/// clients, so sessions of different servers never mix.
/// </summary>
public sealed class HttpClientTransport : IHttpTransport, IDisposable
{
    private readonly HttpClient _client;

    public HttpClientTransport(Uri baseUrl, bool trustSelfSigned = false, TimeSpan? timeout = null)
    {
        var host = baseUrl.IdnHost;
        var handler = new SocketsHttpHandler
        {
            UseCookies = false,
            AllowAutoRedirect = true,
            ConnectTimeout = timeout ?? TimeSpan.FromSeconds(15),
            PooledConnectionIdleTimeout = TimeSpan.FromSeconds(60),
            AutomaticDecompression = DecompressionMethods.All,
        };
        if (trustSelfSigned)
        {
            handler.SslOptions.RemoteCertificateValidationCallback = (sender, _, _, errors) =>
                errors == SslPolicyErrors.None
                || (sender is SslStream s && string.Equals(s.TargetHostName, host, StringComparison.OrdinalIgnoreCase));
        }
        _client = new HttpClient(handler) { Timeout = timeout ?? TimeSpan.FromSeconds(15) };
        _client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("QueBit", AppVersion));
    }

    private static string AppVersion => typeof(HttpClientTransport).Assembly.GetName().Version?.ToString(3) ?? "0.1";

    public async Task<HttpReply> SendAsync(HttpRequest request, CancellationToken ct = default)
    {
        using var message = new HttpRequestMessage(new HttpMethod(request.Method), request.Url);
        string? contentType = null;
        foreach (var (k, v) in request.Headers)
        {
            if (k.Equals("Content-Type", StringComparison.OrdinalIgnoreCase)) { contentType = v; continue; }
            message.Headers.TryAddWithoutValidation(k, v);
        }
        if (request.Body is not null)
        {
            message.Content = new ByteArrayContent(request.Body);
            if (contentType is not null) message.Content.Headers.TryAddWithoutValidation("Content-Type", contentType);
        }

        try
        {
            using var response = await _client.SendAsync(message, HttpCompletionOption.ResponseContentRead, ct).ConfigureAwait(false);
            var body = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
            var headers = response.Headers.Concat(response.Content.Headers)
                .SelectMany(h => h.Value.Select(v => new KeyValuePair<string, string>(h.Key, v)));
            return new HttpReply((int)response.StatusCode, body, response.RequestMessage?.RequestUri ?? request.Url, headers);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (TaskCanceledException)
        {
            throw QBitException.Transport("The request timed out.");
        }
        catch (HttpRequestException e) when (e.InnerException is SocketException { SocketErrorCode: SocketError.NetworkUnreachable or SocketError.NetworkDown })
        {
            throw new QBitException(QBitErrorKind.Offline);
        }
        catch (HttpRequestException e)
        {
            throw QBitException.Transport(e.InnerException?.Message ?? e.Message);
        }
    }

    public void Dispose() => _client.Dispose();
}

/// <summary>Errors from the servers. User-facing texts live in the app so the core stays resource-free.</summary>
public enum QBitErrorKind
{
    /// <summary>Login rejected ("Fails.") or HTTP 401.</summary>
    InvalidCredentials,
    /// <summary>HTTP 403 on login: too many failed attempts, the IP is banned for a while.</summary>
    Banned,
    /// <summary>HTTP 403 after re-login: the session could not be restored.</summary>
    Forbidden,
    NotFound,
    BadRequest,
    Conflict,
    UnsupportedMediaType,
    Http,
    InvalidResponse,
    Decoding,
    Transport,
    /// <summary>The network is unreachable.</summary>
    Offline,
    InvalidUrl,
    /// <summary>The server type does not support this operation.</summary>
    Unsupported,
}

public sealed class QBitException : Exception
{
    public QBitException(QBitErrorKind kind, string detail = "", int status = 0)
        : base(detail.Length > 0 ? $"{kind}: {detail}" : kind.ToString())
    {
        Kind = kind; Detail = detail; Status = status;
    }

    public QBitErrorKind Kind { get; }
    public string Detail { get; }
    public int Status { get; }

    public static QBitException Transport(string message) => new(QBitErrorKind.Transport, message);
    public static QBitException Decoding(string message) => new(QBitErrorKind.Decoding, message);
    public static QBitException Http(int status, string body) => new(QBitErrorKind.Http, body, status);
}
