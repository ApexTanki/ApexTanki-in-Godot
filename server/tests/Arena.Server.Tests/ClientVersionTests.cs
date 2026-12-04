using System.Net;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Clients;
using Arena.Contracts.Realtime;
using Arena.Server.Clients;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The client version (docs/PROTOCOL.md "Client version"): how versions compare, what GET /api/client/version reports,
/// which packages the server offers and serves, and the WebSocket gate that closes an outdated client with 4426 without
/// touching the player's live session.
/// </summary>
public sealed class ClientVersionTests : IDisposable
{
    private readonly string _packages = Path.Combine(Path.GetTempPath(), $"arena-packages-{Guid.NewGuid():N}");

    public void Dispose()
    {
        try
        {
            Directory.Delete(_packages, recursive: true);
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    // ── comparison ───────────────────────────────────────────────────────────────

    [Theory]
    [InlineData("0.1.0", "0.1.0", 0)]
    [InlineData("0.1.0", "0.2.0", -1)]
    [InlineData("1.10.0", "1.9.9", 1)]
    [InlineData("0.2.0-beta", "0.2.0", 0)]
    [InlineData("0.2.0+build.7", "0.2.0", 0)]
    [InlineData("1.2", "1.2.0", 0)]
    [InlineData("2", "1.99.99", 1)]
    [InlineData(" 0.1.1 ", "0.1.0", 1)]
    // The channel (1.0.0b = the beta): after the three numbers; none (the stable release) is newer than any channel of the
    // same numbers, channels compare as ordinal strings, a higher x.y.z always wins.
    [InlineData("0.2.4", "1.0.0b", -1)]
    [InlineData("0.2.9", "1.0.0b", -1)]
    [InlineData("1.0.0b", "0.2.4", 1)]
    [InlineData("1.0.0b", "1.0.0b", 0)]
    [InlineData("1.0.0b", "1.0.1b", -1)]
    [InlineData("1.0.1b", "1.0.0b", 1)]
    [InlineData("1.0.0b", "1.0.0", -1)]
    [InlineData("1.0.0", "1.0.0b", 1)]
    [InlineData("1.0.0b", "1.0.1", -1)]
    [InlineData("1.1.0", "1.0.9b", 1)]
    [InlineData("1.0.0a", "1.0.0b", -1)]
    [InlineData("1.0.0b", "1.0.0rc", -1)]
    [InlineData("1.0.0rc", "1.0.0", -1)]
    [InlineData("1.0.0b", "1.0.0b-test", 0)]
    [InlineData("1.0.0b", "1.0.0b+build.7", 0)]
    [InlineData("1.0.0b-test", "1.0.0", -1)]
    [InlineData(" 1.0.0b ", "1.0.0b", 0)]
    public void Compare_OrdersVersionsAsThreeIntegersThenTheChannel(string a, string b, int expectedSign)
    {
        Assert.True(ClientVersion.TryParse(a, out var left));
        Assert.True(ClientVersion.TryParse(b, out var right));

        Assert.Equal(expectedSign, Math.Sign(ClientVersion.Compare(left, right)));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("abc")]
    [InlineData("1..2")]
    [InlineData("1.2.3.4")]
    [InlineData("-1.0.0")]
    [InlineData("1.0.x")]
    [InlineData("99999999999.0.0")]
    [InlineData("1.0b")]             // a channel only follows a full major.minor.patch
    [InlineData("1.0.0B")]           // lower-case letters only
    [InlineData("1.0.0b1")]          // letters, not digits, after the patch number
    [InlineData("1.0.0abcdefghi")]   // at most 8 letters
    [InlineData("b")]
    [InlineData("1.b.0")]
    public void TryParse_RefusesWhatIsNotAVersion(string? text)
    {
        Assert.False(ClientVersion.TryParse(text, out _));
    }

    [Theory]
    [InlineData("1.0.0b", 1, 0, 0, "b")]
    [InlineData("1.0.0", 1, 0, 0, "")]
    [InlineData("1.0.0rc", 1, 0, 0, "rc")]
    [InlineData("1.0.0b-test", 1, 0, 0, "b")]
    [InlineData("0.2.0-beta", 0, 2, 0, "")]    // a -pre suffix is not a channel: it is ignored
    [InlineData(" 12.3.45beta ", 12, 3, 45, "beta")]
    public void TryParse_ReadsTheChannelAfterThePatchNumber(string text, int major, int minor, int patch, string channel)
    {
        Assert.True(ClientVersion.TryParse(text, out var version));
        Assert.Equal(new ClientVersionNumber(major, minor, patch, channel), version);
    }

    [Theory]
    [InlineData("0.2.0")]
    [InlineData("0.2.0-beta")]
    [InlineData("0.2.0+build.7")]
    [InlineData("10.20.30-rc.1")]
    [InlineData("1.0.0b")]
    [InlineData("1.0.0rc")]
    [InlineData("1.0.0beta")]
    [InlineData("1.0.0b-test")]
    [InlineData("1.0.0b+7")]
    public void IsPackageVersion_AcceptsMajorMinorPatchWithAnOptionalChannelAndSuffix(string text)
    {
        Assert.True(ClientVersion.IsPackageVersion(text));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("0.2.0-x/../../../../outside")] // the security review's hostile manifest
    [InlineData("0.2.0-x\\..\\outside")]
    [InlineData("0.2.0-a..b")]
    [InlineData("0.2.0-C:x")]
    [InlineData("0.2.0:stream")]
    [InlineData("1.2")]
    [InlineData(" 0.2.0")]
    [InlineData("0.2.0\n")]
    [InlineData("0.2.0-")]
    [InlineData("0.2.0-beta+7")]
    [InlineData("99999999999.0.0")]
    [InlineData("1.0.0B")]
    [InlineData("1.0.0b1")]
    [InlineData("1.0b")]
    [InlineData("1.0.0abcdefghi")]
    [InlineData("1.0.0b/../x")]
    [InlineData("1.0.0b-x/../../../../outside")]
    [InlineData("1.0.0b..")]
    [InlineData("1.0.0 b")]
    [InlineData("1.0.0b\n")]
    public void IsPackageVersion_RefusesAnythingThatCouldBecomeAPathOutsideItsFolder(string? text)
    {
        Assert.False(ClientVersion.IsPackageVersion(text));
        Assert.False(ClientVersion.IsPackageVersion("0.2.0-" + new string('a', ClientVersion.MaxPackageVersionLength)));
    }

    [Theory]
    [InlineData("0.1.0", "", true)]      // no minimum: every client, even one that reports nothing
    [InlineData(null, "", true)]
    [InlineData("0.1.0", "0.1.0", true)]
    [InlineData("0.2.0", "0.1.0", true)]
    [InlineData("0.0.9", "0.1.0", false)]
    [InlineData(null, "0.1.0", false)]   // a client that predates the header is older than any minimum
    [InlineData("garbage", "0.1.0", false)]
    [InlineData("1.0.0b", "1.0.0b", true)]   // the beta against a beta minimum
    [InlineData("1.0.1b", "1.0.0b", true)]
    [InlineData("1.0.0", "1.0.0b", true)]    // the stable release is newer than its beta
    [InlineData("1.0.0b", "1.0.0", false)]   // a beta is older than the stable minimum
    [InlineData("0.2.4", "1.0.0b", false)]   // the released 0.2.x clients are below a 1.0.0b minimum
    [InlineData("1.0.0a", "1.0.0b", false)]
    [InlineData("1.0.0B", "1.0.0b", false)]  // not a version at all
    public void IsCompatible_AppliesTheMinimum(string? reported, string minimum, bool expected)
    {
        Assert.Equal(expected, ClientVersion.IsCompatible(reported, minimum));
    }

    // ── GET /api/client/version, manifest, files ─────────────────────────────────

    [Fact]
    public async Task Version_ReportsTheMinimum_AndNoPackageWhenNoneIsConfigured()
    {
        await using var host = new ArenaWebApplicationFactory { ClientMinimumVersion = "1.0.0" };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientVersionPath);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.Equal("1.0.0", document.RootElement.GetProperty("minimumVersion").GetString());
        Assert.False(document.RootElement.GetProperty("packageAvailable").GetBoolean());
        Assert.False(document.RootElement.TryGetProperty("latestVersion", out _));
        using var manifest = await client.GetAsync(TestApi.ClientManifestPath);
        await TestApi.AssertErrorAsync(manifest, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);
    }

    [Fact]
    public async Task Packages_TheNewestValidOneIsOffered_AndOnlyItsListedFilesAreServed()
    {
        var exe = WritePackage("0.2.0", ("Arena.exe", "new client"u8.ToArray()), ("data/pack.bin", new byte[] { 1, 2, 3 }));
        WritePackage("0.1.5", ("Arena.exe", "older"u8.ToArray()));
        // A newer folder with a broken manifest (an unsafe path) is skipped, never offered; so is one whose version is
        // not a strict package version.
        WritePackage("0.3.0", ("../escape.exe", "x"u8.ToArray()));
        WritePackage("0.4.0-a..b", ("Arena.exe", "x"u8.ToArray()));
        File.WriteAllBytes(Path.Combine(_packages, "0.2.0", "files", "unlisted.bin"), [9]);

        await using var host = new ArenaWebApplicationFactory { ClientMinimumVersion = "0.2.0", ClientPackageDirectory = _packages };
        using var client = host.CreateClient();

        var version = await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath, ArenaJson.Options);
        Assert.Equal(new ClientVersionDto("0.2.0", "0.2.0", true), version);

        var manifest = await client.GetFromJsonAsync<ClientManifestDto>(TestApi.ClientManifestPath, ArenaJson.Options);
        Assert.Equal("0.2.0", manifest!.Version);
        Assert.Equal(new[] { "Arena.exe", "data/pack.bin" }, manifest.Files.Select(f => f.Path).ToArray());
        Assert.Equal(Convert.ToHexStringLower(SHA256.HashData(exe)), manifest.Files[0].Sha256);
        Assert.Equal(exe.Length, manifest.Files[0].Size);

        Assert.Equal(exe, await client.GetByteArrayAsync(TestApi.ClientFilesPath + "0.2.0/Arena.exe"));
        Assert.Equal(new byte[] { 1, 2, 3 }, await client.GetByteArrayAsync(TestApi.ClientFilesPath + "0.2.0/data/pack.bin"));
        foreach (var refused in new[] { "0.2.0/unlisted.bin", "0.2.0/../0.1.5/files/Arena.exe", "0.2.0/..%2F..%2Fmanifest.json", "0.9.9/Arena.exe", "0.3.0/escape.exe" })
        {
            using var response = await client.GetAsync(TestApi.ClientFilesPath + refused);
            Assert.True(response.StatusCode == HttpStatusCode.NotFound, $"{refused} answered {(int)response.StatusCode}");
        }
    }

    [Fact]
    public async Task Packages_TheNewestIsChosenByTheChannelRule_ABetaIsOlderThanItsStableRelease()
    {
        WritePackage("0.2.4", ("Arena.exe", "old"u8.ToArray()));
        var beta = WritePackage("1.0.0b", ("Arena.exe", "beta"u8.ToArray()));
        await using var host = new ArenaWebApplicationFactory { ClientMinimumVersion = "1.0.0b", ClientPackageDirectory = _packages };
        using var client = host.CreateClient();

        // 0.2.4 < 1.0.0b: the beta is what is offered, and its folder and files are served by the version text "1.0.0b".
        Assert.Equal(new ClientVersionDto("1.0.0b", "1.0.0b", true),
            await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath, ArenaJson.Options));
        Assert.Equal(beta, await client.GetByteArrayAsync(TestApi.ClientFilesPath + "1.0.0b/Arena.exe"));

        // 1.0.0b < 1.0.0 (the folders are read on every call: a package published now is offered at once).
        WritePackage("1.0.0", ("Arena.exe", "stable"u8.ToArray()));
        Assert.Equal(new ClientVersionDto("1.0.0b", "1.0.0", true),
            await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath, ArenaJson.Options));

        // 1.0.0 < 1.0.1b: a higher patch wins whatever the channel; and a package of an unknown shape (a digit after
        // the channel) is never offered, however high it is.
        WritePackage("1.0.1b", ("Arena.exe", "next beta"u8.ToArray()));
        WritePackage("9.9.9b1", ("Arena.exe", "x"u8.ToArray()));
        var manifest = await client.GetFromJsonAsync<ClientManifestDto>(TestApi.ClientManifestPath, ArenaJson.Options);
        Assert.Equal("1.0.1b", manifest!.Version);
    }

    [Fact]
    public async Task Packages_AManifestWithoutLauncherOrSignature_ReadsAsBefore_AndTheJsonOmitsBoth()
    {
        // A manifest written by the 0.1.0 publish_client.ps1: no "launcher", no "signature".
        var folder = Path.Combine(_packages, "0.2.0");
        Directory.CreateDirectory(Path.Combine(folder, "files"));
        File.WriteAllBytes(Path.Combine(folder, "files", "Arena.exe"), "old format"u8.ToArray());
        var sha = Convert.ToHexStringLower(SHA256.HashData("old format"u8.ToArray()));
        File.WriteAllText(Path.Combine(folder, ClientPackageStore.ManifestFileName),
            $$"""{ "version": "0.2.0", "files": [ { "path": "Arena.exe", "sha256": "{{sha}}", "size": 10 } ] }""");

        await using var host = new ArenaWebApplicationFactory { ClientPackageDirectory = _packages };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientManifestPath);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.Equal("0.2.0", document.RootElement.GetProperty("version").GetString());
        Assert.Equal(1, document.RootElement.GetProperty("files").GetArrayLength());
        Assert.False(document.RootElement.TryGetProperty("launcher", out _));
        Assert.False(document.RootElement.TryGetProperty("signature", out _));
    }

    [Fact]
    public async Task Packages_TheLauncherEntryAndTheSignatureAreServed_AndTheLauncherResumesWithRange()
    {
        var launcher = Enumerable.Range(0, 64).Select(i => (byte)i).ToArray();
        var exe = "client"u8.ToArray();
        var signature = Convert.ToBase64String(new byte[384]);
        WriteManifest("0.2.0", [("Arena.exe", exe)], ("launcher/ArenaLauncher.exe", launcher), signature);
        File.WriteAllBytes(Path.Combine(_packages, "0.2.0", "files", "launcher", "Other.exe"), [7]);

        await using var host = new ArenaWebApplicationFactory { ClientPackageDirectory = _packages };
        using var client = host.CreateClient();

        var manifest = await client.GetFromJsonAsync<ClientManifestDto>(TestApi.ClientManifestPath, ArenaJson.Options);
        Assert.Equal(new ClientFileDto("launcher/ArenaLauncher.exe", Convert.ToHexStringLower(SHA256.HashData(launcher)), launcher.Length), manifest!.Launcher);
        Assert.Equal(signature, manifest.Signature);
        Assert.Equal(new[] { "Arena.exe" }, manifest.Files.Select(f => f.Path).ToArray());

        Assert.Equal(launcher, await client.GetByteArrayAsync(TestApi.ClientFilesPath + "0.2.0/launcher/ArenaLauncher.exe"));
        using var range = new HttpRequestMessage(HttpMethod.Get, TestApi.ClientFilesPath + "0.2.0/launcher/ArenaLauncher.exe");
        range.Headers.Range = new System.Net.Http.Headers.RangeHeaderValue(16, null);
        using var partial = await client.SendAsync(range);
        Assert.Equal(HttpStatusCode.PartialContent, partial.StatusCode);
        Assert.Equal($"bytes 16-63/{launcher.Length}", partial.Content.Headers.ContentRange!.ToString());
        Assert.Equal(launcher[16..], await partial.Content.ReadAsByteArrayAsync());

        // Only the path the launcher entry names is served beside the files, nothing else in its folder.
        using var unlisted = await client.GetAsync(TestApi.ClientFilesPath + "0.2.0/launcher/Other.exe");
        await TestApi.AssertErrorAsync(unlisted, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);
    }

    [Fact]
    public async Task Packages_ALauncherFileIsNotServed_WhenTheManifestHasNoLauncherEntry()
    {
        WritePackage("0.2.0", ("Arena.exe", "new client"u8.ToArray()));
        var stray = Path.Combine(_packages, "0.2.0", "files", "launcher", "ArenaLauncher.exe");
        Directory.CreateDirectory(Path.GetDirectoryName(stray)!);
        File.WriteAllBytes(stray, [1, 2, 3]);
        await using var host = new ArenaWebApplicationFactory { ClientPackageDirectory = _packages };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientFilesPath + "0.2.0/launcher/ArenaLauncher.exe");

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);
    }

    [Fact]
    public void Validate_ChecksTheLauncherEntryAndTheSignature()
    {
        var file = new ClientFileDto("Arena.exe", new string('a', 64), 1);
        var launcher = new ClientFileDto("launcher/ArenaLauncher.exe", new string('b', 64), 2);
        var signature = Convert.ToBase64String(new byte[384]);

        Assert.Null(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], launcher, signature), "1.0.0"));
        // The launcher entry may not collide with a game file (case-insensitively), and obeys the file rules.
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], launcher with { Path = "ARENA.EXE" }), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], launcher with { Path = "../ArenaLauncher.exe" }), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], launcher with { Path = ".update/launcher.exe" }), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], launcher with { Sha256 = new string('B', 64) }), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], launcher with { Size = -1 }), "1.0.0"));
        // A signature is base64 of at most MaxSignatureLength characters.
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], Signature: ""), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], Signature: "not base64!"), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file],
            Signature: Convert.ToBase64String(new byte[ClientPackageStore.MaxSignatureLength])), "1.0.0"));
        Assert.Null(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [file], Signature: signature), "1.0.0"));
    }

    [Fact]
    public async Task Files_WithNoPath_Are404_NeverA500()
    {
        WritePackage("0.2.0", ("Arena.exe", "new client"u8.ToArray()));
        await using var host = new ArenaWebApplicationFactory { ClientPackageDirectory = _packages };
        using var client = host.CreateClient();

        // "0.2.0/../secret.txt" is normalised by the client to "files/secret.txt": a version and no path either.
        foreach (var empty in new[] { "0.2.0/", "0.2.0", "anything/", "0.2.0/../secret.txt" })
        {
            using var response = await client.GetAsync(TestApi.ClientFilesPath + empty);
            await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);
        }
    }

    [Theory]
    [InlineData("client_version.json")]
    [InlineData("CLIENT_VERSION.JSON")]
    [InlineData("client_version.json.tmp")]
    [InlineData("client_version.json.")]    // Windows drops a trailing dot or space: the same file
    [InlineData("client_version.json ")]
    [InlineData("client_version.json::$DATA")] // an alternate data stream of it
    [InlineData("CLIENT~1.JSO")]            // its 8.3 short name
    [InlineData(".update/journal.json")]
    [InlineData(".UPDATE/journal.json")]
    [InlineData(".update./journal.json")]
    [InlineData(".update /journal.json")]
    [InlineData("/abs/Arena.exe")]
    [InlineData("C:/Arena.exe")]
    [InlineData("a\\b.exe")]
    [InlineData("a//b.exe")]
    [InlineData("./a.exe")]
    [InlineData("data/../Arena.exe")]
    [InlineData("data./pack.bin")]
    [InlineData("NUL")]                     // reserved device names, with or without an extension, in any folder
    [InlineData("con.txt")]
    [InlineData("data/Aux.pck")]
    [InlineData("prn")]
    [InlineData("COM1")]
    [InlineData("lpt9.log")]
    [InlineData("com\u00B9.bin")]
    [InlineData("nul .txt")]
    public void Validate_RefusesPathsThatCouldTouchTheLaunchersFiles(string path)
    {
        var manifest = new ClientManifestDto("1.0.0", [new ClientFileDto(path, new string('a', 64), 1)]);

        Assert.False(ClientPackageStore.IsSafeRelativePath(path));
        Assert.NotNull(ClientPackageStore.Validate(manifest, "1.0.0"));
    }

    [Theory]
    [InlineData("Arena.exe")]
    [InlineData("data/pack.bin")]
    [InlineData("data/client_version.json")] // only the install folder's own one is the launcher's
    [InlineData("console.log")]
    [InlineData("nullable.dll")]
    [InlineData("com10.txt")]
    [InlineData("a~b.txt")]
    [InlineData(".hidden/file")]
    public void Validate_AcceptsOrdinaryPackagePaths(string path)
    {
        Assert.True(ClientPackageStore.IsSafeRelativePath(path));
    }

    [Fact]
    public void Validate_RefusesAManifestWhoseVersionIsNotAPackageVersion()
    {
        var good = new ClientFileDto("Arena.exe", new string('a', 64), 1);
        const string hostile = "0.2.0-x/../../../../outside";

        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto(hostile, [good]), hostile));
    }

    [Fact]
    public void Validate_RefusesAWrongVersionABadHashADuplicateAndAnEmptyList()
    {
        var good = new ClientFileDto("Arena.exe", new string('a', 64), 1);

        Assert.Null(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [good]), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.1", [good]), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [good with { Sha256 = new string('A', 64) }]), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [good with { Sha256 = "abc" }]), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [good, good with { Path = "ARENA.EXE" }]), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", [good with { Size = -1 }]), "1.0.0"));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("1.0.0", []), "1.0.0"));
    }

    [Fact]
    public async Task Startup_RefusesAMinimumThatIsNotAVersion()
    {
        await using var host = new ArenaWebApplicationFactory { ClientMinimumVersion = "latest" };

        var error = Assert.ThrowsAny<Exception>(() => host.CreateClient());

        Assert.Contains("Client:MinimumVersion", error.ToString());
    }

    // ── the WebSocket gate ───────────────────────────────────────────────────────

    [Fact]
    public async Task WebSocket_AnOutdatedClientIsClosedWith4426_AndTheLiveSessionIsNotReplaced()
    {
        await using var host = new ArenaWebApplicationFactory { ClientMinimumVersion = "1.0.0" };
        using var client = host.CreateClient();
        using var timeout = new CancellationTokenSource(WsTest.Timeout);
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername("gv"));

        var live = await ConnectAsync(host, auth.AccessToken, "1.0.0", timeout.Token);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(live, timeout.Token);
        Assert.Equal(MessageTypes.Welcome, welcome[0].Type);

        foreach (var outdated in new string?[] { null, "0.9.9", "garbage" })
        {
            var refused = await ConnectAsync(host, auth.AccessToken, outdated, timeout.Token);
            Assert.Equal(RealtimeEndpoint.CloseClientOutdated, await WsTest.ReceiveCloseAsync(refused, timeout.Token));
            Assert.Equal(ErrorCodes.ClientOutdated, refused.CloseStatusDescription);
            await WsTest.CloseQuietlyAsync(refused);
        }

        // The first socket was never replaced (no 4409): it still answers a ping.
        Assert.Equal(WebSocketState.Open, live.State);
        await WsTest.SendAsync(live, MessageTypes.Ping, new { }, timeout.Token);
        var pong = await WsTest.ReceiveUntilAsync(live, frame => frame.Type == MessageTypes.Pong, timeout.Token);
        Assert.Equal(MessageTypes.Pong, pong.Type);
        await WsTest.CloseQuietlyAsync(live);
    }

    [Fact]
    public async Task WebSocket_ANewerClientIsAccepted_AndNoMinimumAcceptsAClientWithoutTheHeader()
    {
        await using var gated = new ArenaWebApplicationFactory { ClientMinimumVersion = "1.0.0" };
        await using var open = new ArenaWebApplicationFactory();
        using var timeout = new CancellationTokenSource(WsTest.Timeout);

        foreach (var (host, header) in new[] { (gated, (string?)"1.2.0-beta"), (open, (string?)null) })
        {
            using var client = host.CreateClient();
            var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername("gn"));
            var socket = await ConnectAsync(host, auth.AccessToken, header, timeout.Token);
            Assert.Equal(MessageTypes.Welcome, (await WsTest.ReceiveWelcomeSequenceAsync(socket, timeout.Token))[0].Type);
            await WsTest.CloseQuietlyAsync(socket);
        }
    }

    [Fact]
    public async Task WebSocket_TheBetaMinimum_AdmitsTheBetaAndNewerAndClosesTheReleased0_2_xClients()
    {
        await using var host = new ArenaWebApplicationFactory { ClientMinimumVersion = "1.0.0b" };
        using var client = host.CreateClient();
        using var timeout = new CancellationTokenSource(WsTest.Timeout);
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername("gb"));

        foreach (var admitted in new[] { "1.0.0b", "1.0.1b", "1.0.0", "1.0.0b-test" })
        {
            var socket = await ConnectAsync(host, auth.AccessToken, admitted, timeout.Token);
            Assert.Equal(MessageTypes.Welcome, (await WsTest.ReceiveWelcomeSequenceAsync(socket, timeout.Token))[0].Type);
            await WsTest.CloseQuietlyAsync(socket);
        }

        foreach (var refused in new[] { "0.2.4", "0.9.9", "1.0.0a", "1.0.0B", "1.0.0b1" })
        {
            var socket = await ConnectAsync(host, auth.AccessToken, refused, timeout.Token);
            Assert.Equal(RealtimeEndpoint.CloseClientOutdated, await WsTest.ReceiveCloseAsync(socket, timeout.Token));
            await WsTest.CloseQuietlyAsync(socket);
        }
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private static async Task<WebSocket> ConnectAsync(ArenaWebApplicationFactory host, string token, string? version, CancellationToken ct)
    {
        var wsClient = host.Server.CreateWebSocketClient();
        wsClient.ConfigureRequest = request =>
        {
            request.Headers.Authorization = "Bearer " + token;
            if (version is not null)
            {
                request.Headers[ClientVersionHeader.Name] = version;
            }
        };
        return await wsClient.ConnectAsync(new Uri(host.Server.BaseAddress, "/ws"), ct);
    }

    /// <summary>Writes a package the way client/deploy/windows/publish_client.ps1 does; returns the first file's bytes.</summary>
    private byte[] WritePackage(string version, params (string Path, byte[] Bytes)[] files)
    {
        var folder = Path.Combine(_packages, version);
        foreach (var (path, bytes) in files)
        {
            var target = Path.GetFullPath(Path.Combine(folder, "files", path));
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            File.WriteAllBytes(target, bytes);
        }

        var manifest = new ClientManifestDto(
            version,
            files.Select(f => new ClientFileDto(f.Path, Convert.ToHexStringLower(SHA256.HashData(f.Bytes)), f.Bytes.Length)).ToList());
        File.WriteAllText(Path.Combine(folder, ClientPackageStore.ManifestFileName), JsonSerializer.Serialize(manifest, ArenaJson.Options));
        return files[0].Bytes;
    }

    /// <summary>A package with a launcher entry and a signature, as client/deploy/windows/build_release.ps1 publishes one.</summary>
    private void WriteManifest(string version, (string Path, byte[] Bytes)[] files, (string Path, byte[] Bytes) launcher, string signature)
    {
        var folder = Path.Combine(_packages, version);
        foreach (var (path, bytes) in files.Append(launcher))
        {
            var target = Path.GetFullPath(Path.Combine(folder, "files", path));
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            File.WriteAllBytes(target, bytes);
        }

        static ClientFileDto Entry((string Path, byte[] Bytes) file) =>
            new(file.Path, Convert.ToHexStringLower(SHA256.HashData(file.Bytes)), file.Bytes.Length);
        var manifest = new ClientManifestDto(version, files.Select(Entry).ToList(), Entry(launcher), signature);
        File.WriteAllText(Path.Combine(folder, ClientPackageStore.ManifestFileName), JsonSerializer.Serialize(manifest, ArenaJson.Options));
    }
}
