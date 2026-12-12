using System.Text;
using System.Text.Json;

namespace QueBit.Core.Tests;

public class ClientTests
{
    private static readonly Uri Base = new("http://nas.local:8888/");
    private static StubTransport.Reply Ok(string body = "Ok.", Dictionary<string, string>? headers = null) => new(200, body, headers);

    [Fact]
    public async Task LoginSendsCsrfHeadersAndKeepsCookie()
    {
        var stub = new StubTransport(req => req.Path() switch
        {
            "/api/v2/auth/login" => Ok("Ok.", new() { ["Set-Cookie"] = "SID=abc123; HttpOnly; path=/" }),
            "/api/v2/app/version" => new(req.Header("Cookie") == "SID=abc123" ? 200 : 403, "v5.0.0"),
            _ => new(404, ""),
        });
        var client = new QBitClient(Base, "admin", "p&ss word", stub);
        Assert.Equal("v5.0.0", await client.AppVersionAsync());

        var login = stub.Requests[0];
        Assert.Equal("POST", login.Method);
        Assert.Equal("http://nas.local:8888", login.Header("Referer"));
        Assert.Equal("http://nas.local:8888", login.Header("Origin"));
        Assert.Equal("p&ss word", login.FormBody()["password"]);
        Assert.Equal(["/api/v2/auth/login", "/api/v2/app/version"], stub.Paths);
    }

    [Fact]
    public async Task WrongPassword()
    {
        var client = new QBitClient(Base, "admin", "x", new StubTransport(_ => Ok("Fails.")));
        await Assert2.ThrowsQBit(QBitErrorKind.InvalidCredentials, () => client.LoginAsync());
    }

    [Fact]
    public async Task BannedIp()
    {
        var client = new QBitClient(Base, "admin", "x", new StubTransport(_ => new(403, "Your IP address has been banned")));
        await Assert2.ThrowsQBit(QBitErrorKind.Banned, () => client.LoginAsync());
    }

    [Fact]
    public async Task ExpiredSessionIsRestoredOnce()
    {
        var logins = 0;
        var stub = new StubTransport(req =>
        {
            if (req.Path() == "/api/v2/auth/login")
            {
                logins++;
                return Ok("Ok.", new() { ["Set-Cookie"] = $"SID=s{logins}; path=/" });
            }
            // first session is "expired"
            return req.Header("Cookie") == "SID=s2" ? Ok("2.11.2") : new(403, "Forbidden");
        });
        var client = new QBitClient(Base, "u", "p", stub);
        Assert.Equal(new ApiVersion(2, 11, 2), await client.ApiVersionAsync());
        Assert.Equal(2, logins);
    }

    [Fact]
    public async Task ConcurrentCallsShareOneLogin()
    {
        var logins = 0;
        var gate = new TaskCompletionSource();
        var stub = new SlowLoginTransport(gate.Task, () => Interlocked.Increment(ref logins));
        var client = new QBitClient(Base, "u", "p", stub);
        var calls = Enumerable.Range(0, 5).Select(_ => client.AppVersionAsync()).ToArray();
        gate.SetResult();
        var results = await Task.WhenAll(calls);
        Assert.All(results, r => Assert.Equal("v5.0.0", r));
        Assert.Equal(1, logins);
    }

    private sealed class SlowLoginTransport(Task gate, Action onLogin) : IHttpTransport
    {
        public async Task<HttpReply> SendAsync(HttpRequest request, CancellationToken ct = default)
        {
            if (request.Url.AbsolutePath == "/api/v2/auth/login")
            {
                onLogin();
                await gate;
                return new HttpReply(200, "Ok."u8.ToArray(), request.Url, [new("Set-Cookie", "SID=x; path=/")]);
            }
            return new HttpReply(request.Header("Cookie") == "SID=x" ? 200 : 403, "v5.0.0"u8.ToArray(), request.Url);
        }
    }

    [Fact]
    public async Task CustomCookieName()
    {
        var stub = new StubTransport(req => req.Path() == "/api/v2/auth/login"
            ? Ok("Ok.", new() { ["Set-Cookie"] = "QBT_SID_8888=zzz; HttpOnly; path=/" })
            : new(req.Header("Cookie") == "QBT_SID_8888=zzz" ? 200 : 403, "v5.1.0"));
        var client = new QBitClient(Base, "u", "p", stub);
        Assert.Equal("v5.1.0", await client.AppVersionAsync());
    }

    [Fact]
    public void CookieParsingSkipsOtherCookiesAndExpiresCommas()
    {
        var reply = new HttpReply(200, [], Base, [
            new("Set-Cookie", "lang=ru; Expires=Wed, 21 Oct 2026 07:28:00 GMT; path=/, SID=abc; HttpOnly"),
        ]);
        Assert.Equal("SID=abc", QBitClient.SessionCookieFrom(reply));
    }

    [Theory]
    [InlineData("2.11.2", "/api/v2/torrents/stop")]
    [InlineData("2.9.3", "/api/v2/torrents/pause")]
    public async Task StopUsesVersionSpecificEndpoint(string version, string expectedPath)
    {
        var stub = new StubTransport(req => req.Path() switch
        {
            "/api/v2/auth/login" => Ok("Ok.", new() { ["Set-Cookie"] = "SID=a; path=/" }),
            "/api/v2/app/webapiVersion" => Ok(version),
            _ => Ok(""),
        });
        var client = new QBitClient(Base, "u", "p", stub);
        await client.StopAsync(["h1", "h2"]);
        Assert.Equal(expectedPath, stub.Paths[^1]);
        Assert.Equal("h1|h2", stub.Requests[^1].FormBody()["hashes"]);
    }

    [Fact]
    public async Task ErrorsAreMapped()
    {
        var stub = new StubTransport(req => req.Path() switch
        {
            "/api/v2/auth/login" => Ok("Ok."),
            "/api/v2/torrents/topPrio" => new(409, "Torrent queueing must be enabled"),
            _ => new(404, ""),
        });
        var client = new QBitClient(Base, "u", "p", stub);
        await Assert2.ThrowsQBit(QBitErrorKind.Conflict, () => client.MoveInQueueAsync(["h"], QueueMove.Top),
                                 "Torrent queueing must be enabled");
    }

    [Fact]
    public async Task AddTorrentIsMultipart()
    {
        var stub = new StubTransport(_ => Ok("Ok."));
        var client = new QBitClient(Base, "u", "p", stub);
        var add = new AddTorrentRequest
        {
            Urls = ["magnet:?xt=urn:btih:abc"],
            Files = [new("a.torrent", "d4:infode"u8.ToArray())],
            SavePath = "/downloads/linux",
            StartStopped = true,
            Tags = ["iso", "4k"],
        };
        await client.AddAsync(add);

        var req = stub.Requests[^1];
        Assert.StartsWith("multipart/form-data; boundary=", req.Header("Content-Type"));
        var body = req.BodyText();
        Assert.Contains("name=\"urls\"\r\n\r\nmagnet:?xt=urn:btih:abc\r\n", body);
        Assert.Contains("name=\"savepath\"\r\n\r\n/downloads/linux\r\n", body);
        Assert.Contains("name=\"stopped\"\r\n\r\ntrue\r\n", body);
        Assert.Contains("name=\"tags\"\r\n\r\niso,4k\r\n", body);
        Assert.Contains("filename=\"a.torrent\"\r\nContent-Type: application/x-bittorrent", body);
        Assert.DoesNotContain("ratioLimit", body);
    }

    [Fact]
    public async Task AddTorrentWithShareLimits()
    {
        var stub = new StubTransport(_ => Ok("Ok."));
        var client = new QBitClient(Base, "u", "p", stub);
        var add = new AddTorrentRequest
        {
            Urls = ["magnet:?xt=urn:btih:abc"],
            RatioLimit = ShareLimit<double>.Custom(2.5),
            SeedingTimeLimit = ShareLimit<int>.Unlimited,
            InactiveSeedingTimeLimit = ShareLimit<int>.Custom(60),
        };
        await client.AddAsync(add);

        var body = stub.Requests[^1].BodyText();
        Assert.Contains("name=\"ratioLimit\"\r\n\r\n2.5\r\n", body);
        Assert.Contains("name=\"seedingTimeLimit\"\r\n\r\n-1\r\n", body);
        Assert.Contains("name=\"inactiveSeedingTimeLimit\"\r\n\r\n60\r\n", body);
    }

    [Fact]
    public async Task FilePriorityJoinsIndexes()
    {
        var stub = new StubTransport(_ => Ok("Ok."));
        var client = new QBitClient(Base, "u", "p", stub);
        await client.SetFilePriorityAsync("h", [0, 3, 4], FilePriority.DoNotDownload);
        Assert.Equal(new Dictionary<string, string> { ["hash"] = "h", ["id"] = "0|3|4", ["priority"] = "0" },
                     stub.Requests[^1].FormBody());
    }

    [Fact]
    public async Task BaseUrlWithPathPrefix()
    {
        var stub = new StubTransport(_ => Ok("v5.0.0"));
        var client = new QBitClient(new Uri("https://example.org/qbt/"), "u", "p", stub);
        await client.AppVersionAsync();
        Assert.Equal("/qbt/api/v2/app/version", stub.Paths[^1]);
        Assert.Equal("https://example.org", stub.Requests[^1].Header("Referer"));
    }

    [Fact]
    public async Task MainDataUsesRidAndAppliesToStore()
    {
        var stub = new StubTransport(req => req.Path() == "/api/v2/sync/maindata"
            ? Ok(Encoding.UTF8.GetString(Fixtures.Load("maindata_full")))
            : Ok("Ok."));
        var client = new QBitClient(Base, "u", "p", stub);
        var store = new MainDataStore();
        var change = await client.SyncAsync(store);
        Assert.True(change.IsFullUpdate);
        Assert.Equal(3, store.Torrents.Count);
        Assert.Equal("rid=0", stub.Requests[^1].Url.Query.TrimStart('?'));
    }
}

public class MiscTests
{
    [Fact]
    public void ApiVersionParsing()
    {
        Assert.Equal(new ApiVersion(2, 11, 2), ApiVersion.Parse("2.11.2"));
        Assert.Equal(new ApiVersion(2, 8, 0), ApiVersion.Parse("v2.8"));
        Assert.Null(ApiVersion.Parse("garbage"));
        Assert.True(new ApiVersion(2, 11, 0).UsesStopStart);
        Assert.False(new ApiVersion(2, 10, 4).UsesStopStart);
    }

    [Fact]
    public void ServerUrlNormalization()
    {
        Assert.Equal("http://nas.local:8888/", ServerConfig.NormalizedUrl("nas.local:8888")?.AbsoluteUri);
        Assert.Equal("https://example.org/qbt/", ServerConfig.NormalizedUrl(" HTTPS://example.org/qbt ")?.AbsoluteUri);
        Assert.Null(ServerConfig.NormalizedUrl("ftp://x"));
        Assert.Null(ServerConfig.NormalizedUrl(""));
    }

    [Fact]
    public void LocalAccessPathMapping()
    {
        var access = new LocalAccess("/downloads/", @"\\nas\downloads");
        Assert.Equal(["linux", "a.iso"], access.RelativeComponents("/downloads/linux/a.iso"));
        Assert.Equal([], access.RelativeComponents("/downloads"));
        Assert.Null(access.RelativeComponents("/downloadsX/a")); // prefix must match whole components
        Assert.Null(access.RelativeComponents("/srv/a"));
        Assert.Equal(["a", "b"], LocalAccess.RelativeComponents("/a/b", "/"));

        // Back from a folder picked in Explorer.
        Assert.Equal("/downloads/movies/2026", access.ServerPathFor(@"\\NAS\downloads\movies\2026\"));
        Assert.Equal("/downloads", access.ServerPathFor(@"\\nas\downloads"));
        Assert.Null(access.ServerPathFor(@"\\nas\downloadsX\a"));
        Assert.Null(access.ServerPathFor(@"C:\Users"));
        Assert.Equal("/srv/a", new LocalAccess("/srv", @"Z:\").ServerPathFor(@"Z:\a"));
        Assert.Equal("/", LocalAccess.ServerPath("/", []));
    }

    [Fact]
    public void SeveralFolderMappings()
    {
        // An old config with one mapping still loads, as a list of one.
        var old = JsonSerializer.Deserialize<ServerConfig>(
            """{"name":"N","url":"http://nas:8080/","localAccess":{"remotePath":"/downloads","localPath":"Z:\\"}}""", ServerConfigStore.Json)!;
        Assert.Equal([new LocalAccess("/downloads", @"Z:\")], old.Folders);

        var config = new ServerConfig
        {
            Name = "N", Url = new Uri("http://nas:8080/"),
            LocalFolders = [new LocalAccess("/data", @"Z:\"), new LocalAccess("/data/movies", @"\\nas\movies"), new LocalAccess("/media", @"M:\")],
        };
        Assert.Equal(@"\\nas\movies\2026", Win(config.LocalPathFor("/data/movies/2026"))); // the most specific mapping wins
        Assert.Equal(@"Z:\linux", Win(config.LocalPathFor("/data/linux")));
        Assert.Equal(@"M:\tv", Win(config.LocalPathFor("/media/tv")));
        Assert.Null(config.LocalPathFor("/srv/x"));
        Assert.Equal("/data/movies/2026", config.ServerPathFor(@"\\nas\movies\2026"));
        Assert.Equal("/media/tv", config.ServerPathFor(@"M:\tv"));
        Assert.Null(config.ServerPathFor(@"C:\Users"));
        Assert.False(new ServerConfig { Name = "x", Url = new Uri("http://x/") }.HasLocalFolders);
    }

    /// <summary>Path.Combine joins with '/' when the tests run on a Mac.</summary>
    private static string? Win(string? path) => path?.Replace('/', '\\').Replace(@":\\", @":\");

    [Fact]
    public void ServerConfigRoundTrip()
    {
        var path = Path.Combine(Path.GetTempPath(), $"quebit-{Guid.NewGuid()}.json");
        try
        {
            var store = new ServerConfigStore(path);
            var config = new ServerConfig
            {
                Name = "NAS", Url = new Uri("http://nas:8080/"), Username = "admin", Kind = BackendKind.Transmission,
                LocalFolders = [new LocalAccess("/downloads", @"Z:\"), new LocalAccess("/media", @"\\nas\media")], RefreshInterval = 2,
            };
            store.Save([config]);
            var loaded = Assert.Single(store.Load());
            Assert.Equal(config with { LocalFolders = null }, loaded with { LocalFolders = null }); // lists compare by reference
            Assert.Equal(config.Folders, loaded.Folders);
            Assert.Contains("\"kind\": \"transmission\"", File.ReadAllText(path));
            Assert.DoesNotContain("\"localAccess\"", File.ReadAllText(path));
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void MissingOrBrokenConfigFileLoadsEmpty()
    {
        var path = Path.Combine(Path.GetTempPath(), $"quebit-{Guid.NewGuid()}.json");
        Assert.Empty(new ServerConfigStore(path).Load());
        File.WriteAllText(path, "{ not json");
        try { Assert.Empty(new ServerConfigStore(path).Load()); }
        finally { File.Delete(path); }
    }

    [Fact]
    public void MagnetParsing()
    {
        var m = MagnetLink.Parse("magnet:?xt=urn:btih:ABCDEF&dn=Ubuntu%2026.04&tr=udp://t1&tr=udp://t2");
        Assert.NotNull(m);
        Assert.Equal("abcdef", m.InfoHash);
        Assert.Equal("Ubuntu 26.04", m.DisplayName);
        Assert.Equal(["udp://t1", "udp://t2"], m.Trackers);
        Assert.Null(MagnetLink.Parse("https://example.org"));
        // base32 info-hash (32 chars) → hex
        var b32 = MagnetLink.Parse("magnet:?xt=urn:btih:AGYMLZHBNYLJNS5JWWX2O6EKUAHGNFMA");
        Assert.Equal("01b0c5e4e16e1696cba9b5afa7788aa00e669580", b32?.InfoHash);
    }

    [Fact]
    public void FilePriorityFromServer()
    {
        Assert.Equal(FilePriority.DoNotDownload, FilePriorities.FromServer(0));
        Assert.Equal(FilePriority.Normal, FilePriorities.FromServer(4));
        Assert.Equal(FilePriority.High, FilePriorities.FromServer(6));
        Assert.Equal(FilePriority.Maximum, FilePriorities.FromServer(7));
    }

    [Fact]
    public void JsonValueRoundTripAndCoercions()
    {
        var v = JsonValue.Parse("""{"a":1,"b":"0.79","c":true,"d":[1,"x",null],"e":{"f":2.5}}""");
        Assert.Equal(1, v["a"]?.AsInt);
        Assert.Equal(0.79, v["b"]?.AsDouble);
        Assert.Equal(1, v["c"]?.AsInt);
        Assert.Null(v["d"]?.AsObject);
        Assert.Equal(3, v["d"]?.AsArray?.Count);
        Assert.Equal(v, JsonValue.Parse(v.ToString()));
        Assert.Equal("""{"n":2000}""", JsonValue.Of(new JObject { ["n"] = 2000.0 }).ToString());
    }

    [WindowsFact]
    public void CredentialManagerRoundTrip()
    {
        if (!OperatingSystem.IsWindows()) return;
        var store = new CredentialManagerStore("QueBit-test/");
        var id = Guid.NewGuid();
        try
        {
            Assert.Null(store.Password(id));
            store.SetPassword("pä$$ wörd", id);
            Assert.Equal("pä$$ wörd", store.Password(id));
            store.SetPassword("second", id);
            Assert.Equal("second", store.Password(id));
        }
        finally { store.DeletePassword(id); }
        Assert.Null(store.Password(id));
    }
}
