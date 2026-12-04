using System.Net;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Battles;
using Arena.Contracts.Maps;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>PROTOCOL.md → REST, exercised end-to-end through <c>WebApplicationFactory&lt;Program&gt;</c>.</summary>
[Collection(ServerCollection.Name)]
public sealed class AuthEndpointsTests : IDisposable
{
    private readonly ArenaWebApplicationFactory _factory;
    private readonly HttpClient _client;

    public AuthEndpointsTests(ArenaWebApplicationFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
    }

    public void Dispose() => _client.Dispose();

    public static TheoryData<string> InvalidUsernames => new()
    {
        "",
        "ab",
        new string('a', 21),
        "bad name",
        "bad-name",
        "näme",
        "user!",
    };

    public static TheoryData<string> InvalidPasswords => new()
    {
        "",
        "short",
        "1234567",
        new string('x', 65),
    };

    public static TheoryData<string, string> MalformedLoginCredentials => new()
    {
        { "ab", TestApi.Password },
        { "good_user_1", "short" },
        { "", TestApi.Password },
        { "good_user_1", "" },
        { "bad name", TestApi.Password },
    };

    // ── register ─────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Register_WithValidCredentials_ReturnsTokenAndNewPlayerProfile()
    {
        var username = TestApi.NewUsername();

        using var response = await _client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest(username, TestApi.Password), ArenaJson.Options);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var auth = await response.Content.ReadFromJsonAsync<AuthResponse>(ArenaJson.Options);
        Assert.NotNull(auth);
        Assert.False(string.IsNullOrWhiteSpace(auth!.AccessToken));
        Assert.Equal(3, auth.AccessToken.Split('.').Length); // compact JWT: header.payload.signature
        Assert.True(auth.ExpiresAtUtc > DateTime.UtcNow.AddHours(1), "token should live for hours");

        var player = auth.Player;
        Assert.True(Guid.TryParse(player.Id, out _), "player id should be a GUID");
        Assert.Equal(username, player.Username);
        Assert.Equal(1, player.Level);
        Assert.Equal(0, player.Xp);
        Assert.Equal(100, player.XpForNextLevel);
        Assert.Equal(0, player.TotalXp);
        Assert.Equal("recruit", player.Rank.Id);
        Assert.Equal("Recruit", player.Rank.Name);
        Assert.Equal(0, player.Rank.LegendLevel);
        Assert.Equal(Progression.StartingCrystals, player.Crystals); // 5000 since the garage (GARAGE_SPEC.md)
        Assert.Equal(0, player.Stars);
        Assert.InRange(player.CreatedAtUtc, DateTime.UtcNow.AddMinutes(-5), DateTime.UtcNow.AddMinutes(1));
    }

    [Fact]
    public async Task Register_ResponseUsesCamelCasePropertyNamesAndUtcTimestamps()
    {
        using var response = await _client.PostAsJsonAsync(
            TestApi.RegisterPath,
            new RegisterRequest(TestApi.NewUsername(), TestApi.Password),
            ArenaJson.Options);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("application/json", response.Content.Headers.ContentType?.MediaType);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        var root = document.RootElement;

        Assert.True(root.TryGetProperty("accessToken", out _), "accessToken missing");
        Assert.True(root.TryGetProperty("expiresAtUtc", out var expires), "expiresAtUtc missing");
        Assert.EndsWith("Z", expires.GetString());
        Assert.False(root.TryGetProperty("AccessToken", out _), "properties must be camelCase");

        Assert.True(root.TryGetProperty("player", out var player), "player missing");
        foreach (var name in new[] { "id", "username", "level", "xp", "xpForNextLevel", "totalXp", "rank", "crystals", "stars", "createdAtUtc" })
        {
            Assert.True(player.TryGetProperty(name, out _), $"player.{name} missing");
        }

        Assert.False(player.TryGetProperty("TotalXp", out _), "player properties must be camelCase");
        Assert.EndsWith("Z", player.GetProperty("createdAtUtc").GetString());
        Assert.Equal(1, player.GetProperty("level").GetInt32());
        Assert.Equal(0, player.GetProperty("xp").GetInt32());
        Assert.Equal(100, player.GetProperty("xpForNextLevel").GetInt32());
        Assert.Equal(0, player.GetProperty("totalXp").GetInt32());
        var rank = player.GetProperty("rank");
        Assert.Equal("recruit", rank.GetProperty("id").GetString());
        Assert.Equal("Recruit", rank.GetProperty("name").GetString());
        Assert.Equal(0, rank.GetProperty("legendLevel").GetInt32());
        Assert.False(rank.TryGetProperty("LegendLevel", out _), "rank properties must be camelCase");
    }

    [Fact]
    public async Task Register_DuplicateUsername_Returns409UsernameTaken_CaseInsensitively()
    {
        var username = TestApi.NewUsername("Dup");
        await TestApi.RegisterAsync(_client, username);

        using var same = await _client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest(username, TestApi.Password), ArenaJson.Options);
        await TestApi.AssertErrorAsync(same, HttpStatusCode.Conflict, ErrorCodes.UsernameTaken);

        using var upper = await _client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest(username.ToUpperInvariant(), TestApi.Password), ArenaJson.Options);
        await TestApi.AssertErrorAsync(upper, HttpStatusCode.Conflict, ErrorCodes.UsernameTaken);
    }

    [Theory]
    [MemberData(nameof(InvalidUsernames))]
    public async Task Register_WithInvalidUsername_Returns400InvalidUsername(string username)
    {
        using var response = await _client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest(username, TestApi.Password), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidUsername);
    }

    [Fact]
    public async Task Register_WithMissingUsernameField_Returns400InvalidUsername()
    {
        using var response = await _client.PostAsJsonAsync(TestApi.RegisterPath, new { password = TestApi.Password }, ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidUsername);
    }

    [Theory]
    [MemberData(nameof(InvalidPasswords))]
    public async Task Register_WithInvalidPassword_Returns400WeakPassword(string password)
    {
        using var response = await _client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest(TestApi.NewUsername(), password), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.WeakPassword);
    }

    [Fact]
    public async Task Register_WithMissingPasswordField_Returns400WeakPassword()
    {
        using var response = await _client.PostAsJsonAsync(TestApi.RegisterPath, new { username = TestApi.NewUsername() }, ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.WeakPassword);
    }

    [Fact]
    public async Task Register_ChecksUsernameBeforePassword()
    {
        using var response = await _client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest("ab", "short"), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidUsername);
    }

    [Theory]
    [InlineData("{ definitely not json")]
    [InlineData("")]
    [InlineData("[]")]
    [InlineData("null")]
    [InlineData("\"a string\"")]
    public async Task Register_WithMalformedBody_Returns400ValidationFailed(string body)
    {
        using var content = new StringContent(body, Encoding.UTF8, "application/json");

        using var response = await _client.PostAsync(TestApi.RegisterPath, content);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    [Fact]
    public async Task Register_WithBodyAndNoContentType_IsStillAccepted()
    {
        using var content = new StringContent(
            JsonSerializer.Serialize(new RegisterRequest(TestApi.NewUsername(), TestApi.Password), ArenaJson.Options),
            Encoding.UTF8);
        content.Headers.ContentType = null;

        using var response = await _client.PostAsync(TestApi.RegisterPath, content);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    // ── login ────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Login_WithCorrectCredentials_ReturnsTokenAndTheSameProfile()
    {
        var username = TestApi.NewUsername();
        var registered = await TestApi.RegisterAsync(_client, username);

        using var response = await _client.PostAsJsonAsync(TestApi.LoginPath, new LoginRequest(username, TestApi.Password), ArenaJson.Options);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var auth = await response.Content.ReadFromJsonAsync<AuthResponse>(ArenaJson.Options);
        Assert.NotNull(auth);
        Assert.False(string.IsNullOrWhiteSpace(auth!.AccessToken));
        Assert.Equal(registered.Player.Id, auth.Player.Id);
        Assert.Equal(username, auth.Player.Username);
        Assert.Equal(registered.Player.CreatedAtUtc, auth.Player.CreatedAtUtc);
        Assert.Equal(1, auth.Player.Level);
        Assert.Equal(0, auth.Player.TotalXp);
        Assert.Equal("recruit", auth.Player.Rank.Id);
        Assert.Equal(0, auth.Player.Rank.LegendLevel);
    }

    [Fact]
    public async Task Login_UsernameLookupIsCaseInsensitive_AndReturnsTheStoredCasing()
    {
        var username = TestApi.NewUsername("Case");
        Assert.NotEqual(username, username.ToLowerInvariant());
        var registered = await TestApi.RegisterAsync(_client, username);

        var auth = await TestApi.LoginAsync(_client, username.ToLowerInvariant());

        Assert.Equal(registered.Player.Id, auth.Player.Id);
        Assert.Equal(username, auth.Player.Username);
    }

    [Fact]
    public async Task Login_WithWrongPassword_Returns401InvalidCredentials()
    {
        var username = TestApi.NewUsername();
        await TestApi.RegisterAsync(_client, username);

        using var response = await _client.PostAsJsonAsync(TestApi.LoginPath, new LoginRequest(username, TestApi.Password + "x"), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, ErrorCodes.InvalidCredentials);
    }

    [Fact]
    public async Task Login_WithUnknownUser_Returns401InvalidCredentials()
    {
        using var response = await _client.PostAsJsonAsync(TestApi.LoginPath, new LoginRequest(TestApi.NewUsername("ghost"), TestApi.Password), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, ErrorCodes.InvalidCredentials);
    }

    [Theory]
    [MemberData(nameof(MalformedLoginCredentials))]
    public async Task Login_WithMalformedCredentials_Returns400ValidationFailed(string username, string password)
    {
        using var response = await _client.PostAsJsonAsync(TestApi.LoginPath, new LoginRequest(username, password), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    [Theory]
    [InlineData("{ not json")]
    [InlineData("{}")]
    [InlineData("")]
    public async Task Login_WithMalformedOrEmptyBody_Returns400ValidationFailed(string body)
    {
        using var content = new StringContent(body, Encoding.UTF8, "application/json");

        using var response = await _client.PostAsync(TestApi.LoginPath, content);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    // ── players/me ───────────────────────────────────────────────────────────────

    [Fact]
    public async Task GetMe_WithBearerToken_ReturnsTheProfile()
    {
        var username = TestApi.NewUsername();
        var auth = await TestApi.RegisterAsync(_client, username);

        using var response = await _client.SendAsync(TestApi.Get(TestApi.MePath, auth.AccessToken));

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var profile = await response.Content.ReadFromJsonAsync<PlayerProfileDto>(ArenaJson.Options);
        Assert.NotNull(profile);
        Assert.Equal(auth.Player.Id, profile!.Id);
        Assert.Equal(username, profile.Username);
        Assert.Equal(1, profile.Level);
        Assert.Equal(0, profile.Xp);
        Assert.Equal(100, profile.XpForNextLevel);
        Assert.Equal(0, profile.TotalXp);
        Assert.Equal("recruit", profile.Rank.Id);
        Assert.Equal(0, profile.Rank.LegendLevel);
        Assert.Equal(auth.Player.CreatedAtUtc, profile.CreatedAtUtc);
    }

    [Fact]
    public async Task GetMe_AfterTotalXpChanges_DerivesLevelXpAndRankFromTheStoredTotal()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername());
        var players = _factory.Services.GetRequiredService<PlayerRepository>();

        Assert.True(await players.UpdateProgressAsync(auth.Player.Id, 2_750, Progression.StartingCrystals, 0, CancellationToken.None));
        using var corporal = await _client.SendAsync(TestApi.Get(TestApi.MePath, auth.AccessToken));
        var corporalProfile = await corporal.Content.ReadFromJsonAsync<PlayerProfileDto>(ArenaJson.Options);
        Assert.NotNull(corporalProfile);
        Assert.Equal(4, corporalProfile!.Level);
        Assert.Equal(1_250, corporalProfile.Xp);
        Assert.Equal(2_200, corporalProfile.XpForNextLevel);
        Assert.Equal(2_750, corporalProfile.TotalXp);
        Assert.Equal(new RankDto("corporal", "Corporal", 0), corporalProfile.Rank);

        // Legend is the top rank: no next rank (xp / xpForNextLevel 0) and no numbered Legends however much xp is held.
        Assert.True(await players.UpdateProgressAsync(auth.Player.Id, 2_250_000, Progression.StartingCrystals, 0, CancellationToken.None));
        using var legend = await _client.SendAsync(TestApi.Get(TestApi.MePath, auth.AccessToken));
        using var document = JsonDocument.Parse(await legend.Content.ReadAsStringAsync());
        var root = document.RootElement;
        Assert.Equal(31, root.GetProperty("level").GetInt32());
        Assert.Equal(0, root.GetProperty("xp").GetInt32());
        Assert.Equal(0, root.GetProperty("xpForNextLevel").GetInt32());
        Assert.Equal(2_250_000, root.GetProperty("totalXp").GetInt32());
        Assert.Equal("legend", root.GetProperty("rank").GetProperty("id").GetString());
        Assert.Equal("Legend", root.GetProperty("rank").GetProperty("name").GetString());
        Assert.Equal(1, root.GetProperty("rank").GetProperty("legendLevel").GetInt32());
    }

    [Fact]
    public async Task GetMe_WithLoginToken_ReturnsTheProfile()
    {
        var username = TestApi.NewUsername();
        await TestApi.RegisterAsync(_client, username);
        var login = await TestApi.LoginAsync(_client, username);

        using var response = await _client.SendAsync(TestApi.Get(TestApi.MePath, login.AccessToken));

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    [Fact]
    public async Task GetMe_WithoutToken_Returns401()
    {
        using var response = await _client.SendAsync(TestApi.Get(TestApi.MePath));

        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Theory]
    [InlineData("not.a.jwt")]
    [InlineData("")]
    [InlineData("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJ4In0.invalidsignature")]
    public async Task GetMe_WithGarbageToken_Returns401(string token)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, TestApi.MePath);
        request.Headers.TryAddWithoutValidation("Authorization", "Bearer " + token);

        using var response = await _client.SendAsync(request);

        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task GetMe_WithTokenSignedByAnotherSecret_Returns401()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername());
        var foreignIssuer = new TokenService(new JwtOptions { Secret = new string('k', 48) }); // same issuer/audience defaults, different key
        var forged = foreignIssuer.CreateToken(auth.Player.Id, auth.Player.Username);

        using var response = await _client.SendAsync(TestApi.Get(TestApi.MePath, forged.Token));

        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task GetMe_WithTokenForUnknownPlayer_Returns401()
    {
        var sameSecretIssuer = new TokenService(new JwtOptions { Secret = ArenaWebApplicationFactory.JwtSecret });
        var orphan = sameSecretIssuer.CreateToken(Guid.NewGuid().ToString("D"), "deleted_user");

        using var response = await _client.SendAsync(TestApi.Get(TestApi.MePath, orphan.Token));

        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    // ── maps / health ────────────────────────────────────────────────────────────

    [Fact]
    public async Task GetMaps_ReturnsTheWholeCatalog_InWireFormat()
    {
        using var response = await _client.GetAsync(TestApi.MapsPath);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("application/json", response.Content.Headers.ContentType?.MediaType);
        var json = await response.Content.ReadAsStringAsync();

        var maps = JsonSerializer.Deserialize<List<MapInfoDto>>(json, ArenaJson.Options);
        Assert.NotNull(maps);
        // The factory serves TestMaps, so this checks the endpoint's shape and ordering rather than the shipped count.
        Assert.Equal(TestMaps.Count, maps!.Count);
        var catalog = _factory.Services.GetRequiredService<MapCatalog>();
        Assert.Equal(catalog.All.Select(m => m.Id).ToArray(), maps.Select(m => m.Id).ToArray());

        var zone = maps.Single(m => m.Id == "zone_winter");
        Assert.Equal("Zone", zone.Name);
        Assert.Equal("Зона", zone.Names.Ru);
        Assert.Equal(12, zone.MaxPlayers);
        Assert.Equal(new[] { BattleMode.DM, BattleMode.TDM, BattleMode.CTF, BattleMode.CP }, zone.Modes.ToArray());

        foreach (var map in maps)
        {
            Assert.NotEmpty(map.Modes);
            Assert.True(map.MaxPlayers >= 2 && map.MaxPlayers % 2 == 0, $"{map.Id}: maxPlayers must be even and >= 2");
        }

        // Literal wire shape: camelCase keys, modes as upper-case strings, names as { en, ru }, "" (not null) when missing.
        using var document = JsonDocument.Parse(json);
        Assert.Equal(JsonValueKind.Array, document.RootElement.ValueKind);
        var entry = document.RootElement.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "zone_winter");
        Assert.Equal("map_zone", entry.GetProperty("mapKey").GetString());
        Assert.Equal("WINTER", entry.GetProperty("theme").GetString());
        Assert.Equal("Zone", entry.GetProperty("name").GetString());
        Assert.Equal("Zone", entry.GetProperty("names").GetProperty("en").GetString());
        Assert.Equal("Зона", entry.GetProperty("names").GetProperty("ru").GetString());
        Assert.Equal(12, entry.GetProperty("maxPlayers").GetInt32());
        Assert.Equal(11, entry.GetProperty("minRank").GetInt32());
        Assert.Equal(30, entry.GetProperty("maxRank").GetInt32());
        Assert.Equal("Zone/map_zone_winter.xml", entry.GetProperty("mapFile").GetString());
        Assert.Equal("Zone/map_zone_winter.jpg", entry.GetProperty("preview").GetString());
        Assert.False(entry.TryGetProperty("previewFallback", out _), "previewFallback left the wire contract");
        Assert.Equal(
            new[] { "DM", "TDM", "CTF", "CP" },
            entry.GetProperty("modes").EnumerateArray().Select(e => e.GetString()).ToArray());

        var camp = document.RootElement.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "camp_winter");
        Assert.Equal(JsonValueKind.String, camp.GetProperty("preview").ValueKind);
        Assert.Equal("", camp.GetProperty("preview").GetString());
    }

    [Fact]
    public async Task GetMaps_DoesNotRequireAuthentication()
    {
        using var response = await _client.SendAsync(TestApi.Get(TestApi.MapsPath));

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    [Fact]
    public async Task Health_ReturnsOk()
    {
        using var response = await _client.GetAsync(TestApi.HealthPath);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("ok", await response.Content.ReadFromJsonAsync<string>(ArenaJson.Options));
    }
}
