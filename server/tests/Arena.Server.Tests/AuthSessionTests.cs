using System.Net;
using System.Net.Http.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.IdentityModel.JsonWebTokens;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Sign-in sessions (docs/PROTOCOL.md "Sessions"): every sign-in returns a refresh token; refresh rotates it and accepts
/// the previous one once more, never after the newer one is used; a retired token presented again revokes the whole session
/// (reuse detection); log out ends the session and every access token naming it; the three definitive codes; a token minted
/// before sessions existed still works and can be upgraded; only hashes are stored.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class AuthSessionTests : IDisposable
{
    private readonly ArenaWebApplicationFactory _factory;
    private readonly HttpClient _client;

    public AuthSessionTests(ArenaWebApplicationFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
    }

    public void Dispose() => _client.Dispose();

    // ── sign-in ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Register_ReturnsARefreshToken_AndAnAccessTokenThatNamesItsSession()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("rs"));

        Assert.StartsWith(RefreshTokens.Prefix, auth.RefreshToken);
        Assert.NotNull(auth.RefreshExpiresAtUtc);
        Assert.InRange(auth.RefreshExpiresAtUtc!.Value, DateTime.UtcNow.AddDays(29), DateTime.UtcNow.AddDays(31));
        Assert.False(string.IsNullOrEmpty(SessionOf(auth.AccessToken)));
    }

    [Fact]
    public async Task Login_StartsASessionOfItsOwn()
    {
        var username = TestApi.NewUsername("rl");
        var registered = await TestApi.RegisterAsync(_client, username);
        var login = await TestApi.LoginAsync(_client, username);

        Assert.StartsWith(RefreshTokens.Prefix, login.RefreshToken);
        Assert.NotEqual(registered.RefreshToken, login.RefreshToken);
        Assert.NotEqual(SessionOf(registered.AccessToken), SessionOf(login.AccessToken));
    }

    // ── refresh ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Refresh_RotatesTheToken_AndIssuesAWorkingAccessTokenOfTheSameSession()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("rr"));

        var renewed = await RefreshOkAsync(auth.RefreshToken!);

        Assert.StartsWith(RefreshTokens.Prefix, renewed.RefreshToken);
        Assert.NotEqual(auth.RefreshToken, renewed.RefreshToken);
        Assert.Equal(SessionOf(auth.AccessToken), SessionOf(renewed.AccessToken));
        Assert.Equal(auth.Player.Id, renewed.Player.Id);
        Assert.True(renewed.RefreshExpiresAtUtc >= auth.RefreshExpiresAtUtc, "every refresh slides the end forward");
        using var me = await _client.SendAsync(TestApi.Get(TestApi.MePath, renewed.AccessToken));
        Assert.Equal(HttpStatusCode.OK, me.StatusCode);
    }

    [Fact]
    public async Task Refresh_ThePreviousTokenAfterALostResponse_IsAcceptedOnce_AndTheSessionCarriesOn()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("rp"));
        var first = auth.RefreshToken!;

        // The launcher sent `first`, the server rotated, and the answer never arrived: `lost` was never seen. The retry
        // of `first` is the one tolerated use of the previous token.
        var lost = (await RefreshOkAsync(first)).RefreshToken!;
        var retried = (await RefreshOkAsync(first)).RefreshToken!;
        Assert.NotEqual(lost, retried);

        // The session carries on from the retry, and every later refresh has the same tolerance: `retried` is used, that
        // answer is lost too, and `retried` - the previous token now - is accepted once more.
        var next = (await RefreshOkAsync(retried)).RefreshToken!;
        Assert.NotEqual(retried, next);
        var again = await RefreshOkAsync(retried);
        var onward = await RefreshOkAsync(again.RefreshToken!);
        Assert.Equal(SessionOf(auth.AccessToken), SessionOf(onward.AccessToken));
        using var me = await _client.SendAsync(TestApi.Get(TestApi.MePath, onward.AccessToken));
        Assert.Equal(HttpStatusCode.OK, me.StatusCode);
    }

    [Fact]
    public async Task Refresh_ThePreviousTokenPresentedASecondTime_RevokesTheSession()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("rt"));
        var first = auth.RefreshToken!;
        var lost = (await RefreshOkAsync(first)).RefreshToken!;
        var retried = await RefreshOkAsync(first);

        // Its one use is spent: a second copy of `first` is a retired token, and so would be the never-received `lost`.
        await AssertRefreshRefusedAsync(first, ErrorCodes.SessionRevoked);

        await AssertRefreshRefusedAsync(retried.RefreshToken!, ErrorCodes.SessionRevoked);
        await AssertRefreshRefusedAsync(lost, ErrorCodes.SessionRevoked);
        Assert.Equal(AuthSessionRepository.ReuseDetectedReason, await RevokedReasonAsync(SessionOf(auth.AccessToken)!));
    }

    [Fact]
    public async Task Refresh_AnAttackerReplayingAnOldToken_AfterTheLauncherMovedOn_RevokesTheSessionForBoth()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("rc"));
        var stolen = auth.RefreshToken!;

        // The launcher renews twice in the ordinary way; the stolen copy of its first token is neither current nor
        // previous any more - a retired token.
        var second = (await RefreshOkAsync(stolen)).RefreshToken!;
        var third = await RefreshOkAsync(second);
        await AssertRefreshRefusedAsync(stolen, ErrorCodes.SessionRevoked);

        // The whole session ended with it: the launcher's own token and every access token of the session are refused.
        await AssertRefreshRefusedAsync(third.RefreshToken!, ErrorCodes.SessionRevoked);
        foreach (var access in new[] { auth.AccessToken, third.AccessToken })
        {
            using var me = await _client.SendAsync(TestApi.Get(TestApi.MePath, access));
            Assert.Equal(HttpStatusCode.Unauthorized, me.StatusCode);
        }

        Assert.Equal(AuthSessionRepository.ReuseDetectedReason, await RevokedReasonAsync(SessionOf(auth.AccessToken)!));
    }

    [Fact]
    public async Task Refresh_AStolenPreviousToken_UsedBeforeTheLauncher_IsCutOffWithTheLaunchersNextRefresh()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("rs"));
        var stolen = auth.RefreshToken!;

        // The launcher renews and keeps the answer; the attacker replays the stolen token before the launcher uses its
        // newer one. It is still the previous token, so it is accepted once - the server cannot tell this from a lost answer.
        var launcher = await RefreshOkAsync(stolen);
        var attacker = await RefreshOkAsync(stolen);

        // The launcher's next refresh presents a token the attacker's use retired: reuse. Both are cut off, the attacker
        // included - no silent takeover.
        await AssertRefreshRefusedAsync(launcher.RefreshToken!, ErrorCodes.SessionRevoked);
        await AssertRefreshRefusedAsync(attacker.RefreshToken!, ErrorCodes.SessionRevoked);
        using (var me = await _client.SendAsync(TestApi.Get(TestApi.MePath, attacker.AccessToken)))
        {
            Assert.Equal(HttpStatusCode.Unauthorized, me.StatusCode);
        }

        // The player's own password sign-in starts a fresh session the old tokens cannot touch.
        var fresh = await TestApi.LoginAsync(_client, auth.Player.Username);
        await AssertRefreshRefusedAsync(stolen, ErrorCodes.SessionRevoked);
        Assert.NotNull((await RefreshOkAsync(fresh.RefreshToken!)).RefreshToken);
    }

    [Theory]
    [InlineData("arena_rt_neverIssued")]
    [InlineData("not-even-a-refresh-token")]
    public async Task Refresh_WithATokenNoSessionHolds_Is401SessionInvalid(string token)
    {
        await AssertRefreshRefusedAsync(token, ErrorCodes.SessionInvalid);
    }

    [Theory]
    [InlineData("{}")]
    [InlineData("{\"refreshToken\":\"\"}")]
    [InlineData("not json")]
    public async Task Refresh_WithoutAToken_Is400ValidationFailed(string body)
    {
        using var content = new StringContent(body, System.Text.Encoding.UTF8, "application/json");
        using var response = await _client.PostAsync(TestApi.RefreshPath, content);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    [Fact]
    public async Task Refresh_OfAnExpiredSession_Is401SessionExpired()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("rx"));
        var token = RefreshTokens.Generate();
        await Sessions.CreateAsync(auth.Player.Id, RefreshTokens.Hash(token), TimeSpan.FromMinutes(-1), CancellationToken.None);

        await AssertRefreshRefusedAsync(token, ErrorCodes.SessionExpired);
    }

    [Fact]
    public async Task Refresh_ForAPlayerWhoIsGone_Is401SessionInvalid_AndEndsTheSession()
    {
        var token = RefreshTokens.Generate();
        var (sessionId, _) = await Sessions.CreateAsync(
            Guid.NewGuid().ToString("D"), RefreshTokens.Hash(token), TimeSpan.FromDays(1), CancellationToken.None);

        await AssertRefreshRefusedAsync(token, ErrorCodes.SessionInvalid);
        Assert.False(await Sessions.IsActiveAsync(sessionId, CancellationToken.None));
        await AssertRefreshRefusedAsync(token, ErrorCodes.SessionRevoked);
    }

    // ── log out ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Logout_EndsTheSession_ItsRefreshToken_AndEveryAccessTokenNamingIt()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("lo"));
        var renewed = await RefreshOkAsync(auth.RefreshToken!);

        using (var logout = await PostLogoutAsync(renewed.RefreshToken!))
        {
            Assert.Equal(HttpStatusCode.NoContent, logout.StatusCode);
        }

        await AssertRefreshRefusedAsync(renewed.RefreshToken!, ErrorCodes.SessionRevoked);
        // The previous token belongs to the same (now ended) session.
        await AssertRefreshRefusedAsync(auth.RefreshToken!, ErrorCodes.SessionRevoked);
        foreach (var access in new[] { auth.AccessToken, renewed.AccessToken })
        {
            using var me = await _client.SendAsync(TestApi.Get(TestApi.MePath, access));
            Assert.Equal(HttpStatusCode.Unauthorized, me.StatusCode);
        }

        var handshake = await Assert.ThrowsAsync<InvalidOperationException>(() => ConnectAsync(renewed.AccessToken));
        Assert.Contains("401", handshake.Message);

        // Idempotent: a second log out, and one with a token nobody holds, still answer 204.
        using (var again = await PostLogoutAsync(renewed.RefreshToken!))
        {
            Assert.Equal(HttpStatusCode.NoContent, again.StatusCode);
        }

        using (var unknown = await PostLogoutAsync("arena_rt_unknown"))
        {
            Assert.Equal(HttpStatusCode.NoContent, unknown.StatusCode);
        }
    }

    [Fact]
    public async Task Logout_EndsOnlyItsOwnSession()
    {
        var username = TestApi.NewUsername("lb");
        var here = await TestApi.RegisterAsync(_client, username);
        var there = await TestApi.LoginAsync(_client, username);

        using (var logout = await PostLogoutAsync(here.RefreshToken!))
        {
            Assert.Equal(HttpStatusCode.NoContent, logout.StatusCode);
        }

        using var me = await _client.SendAsync(TestApi.Get(TestApi.MePath, there.AccessToken));
        Assert.Equal(HttpStatusCode.OK, me.StatusCode);
        Assert.NotNull((await RefreshOkAsync(there.RefreshToken!)).RefreshToken);
    }

    [Fact]
    public async Task Logout_WithoutAToken_Is400ValidationFailed()
    {
        using var response = await _client.PostAsJsonAsync(TestApi.LogoutPath, new LogoutRequest(null), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    // ── tokens from before sessions ──────────────────────────────────────────────

    [Fact]
    public async Task LegacyTokenWithoutSid_IsStillAccepted_AndUpgradeMovesItOntoASession()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("up"));
        var legacy = LegacyTokenFor(auth);
        Assert.Null(SessionOf(legacy));

        using (var me = await _client.SendAsync(TestApi.Get(TestApi.MePath, legacy)))
        {
            Assert.Equal(HttpStatusCode.OK, me.StatusCode);
        }

        using var upgrade = await PostUpgradeAsync(legacy);
        Assert.Equal(HttpStatusCode.OK, upgrade.StatusCode);
        var upgraded = (await upgrade.Content.ReadFromJsonAsync<AuthResponse>(ArenaJson.Options))!;
        Assert.Equal(auth.Player.Id, upgraded.Player.Id);
        Assert.StartsWith(RefreshTokens.Prefix, upgraded.RefreshToken);
        Assert.False(string.IsNullOrEmpty(SessionOf(upgraded.AccessToken)));
        Assert.NotNull((await RefreshOkAsync(upgraded.RefreshToken!)).RefreshToken);
    }

    [Fact]
    public async Task Upgrade_OfATokenThatAlreadyHasASession_Is400()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("uq"));

        using var response = await PostUpgradeAsync(auth.AccessToken);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    [Fact]
    public async Task Upgrade_WithoutAToken_Is401()
    {
        using var response = await PostUpgradeAsync(null);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, ErrorCodes.Unauthorized);
    }

    // ── storage ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task TheDatabase_HoldsOnlyHashesOfRefreshTokens()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("hs"));
        var renewed = await RefreshOkAsync(auth.RefreshToken!);
        var sessionId = SessionOf(auth.AccessToken)!;

        await using var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = _factory.DatabasePath }.ToString());
        await connection.OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT * FROM auth_sessions WHERE id = @id;";
        command.Parameters.AddWithValue("@id", sessionId);
        await using var reader = await command.ExecuteReaderAsync();
        Assert.True(await reader.ReadAsync());
        var values = Enumerable.Range(0, reader.FieldCount)
            .Select(i => reader.IsDBNull(i) ? "" : reader.GetValue(i).ToString() ?? "")
            .ToArray();

        Assert.Equal(RefreshTokens.Hash(renewed.RefreshToken!), reader["token_hash"]);
        Assert.Equal(RefreshTokens.Hash(auth.RefreshToken!), reader["previous_token_hash"]);
        Assert.DoesNotContain(values, value => value.Contains(RefreshTokens.Prefix, StringComparison.Ordinal));

        // A second refresh retires the first token: its hash, and nothing else, is what the reuse check keeps.
        await RefreshOkAsync(renewed.RefreshToken!);
        // A connection of its own: the open reader above still holds the snapshot from before this refresh.
        await using var after = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = _factory.DatabasePath }.ToString());
        await after.OpenAsync();
        await using var retired = after.CreateCommand();
        retired.CommandText = "SELECT token_hash FROM auth_session_retired_tokens WHERE session_id = @id;";
        retired.Parameters.AddWithValue("@id", sessionId);
        var hashes = new List<string>();
        await using (var rows = await retired.ExecuteReaderAsync())
        {
            while (await rows.ReadAsync())
            {
                hashes.Add(rows.GetString(0));
            }
        }

        Assert.Equal(new[] { RefreshTokens.Hash(auth.RefreshToken!) }, hashes);
    }

    // ── repository (own database, fake clock) ────────────────────────────────────

    [Fact]
    public async Task Repository_SlidesTheEndOnEveryRefresh_AndExpiresAnUnusedSession()
    {
        var clock = new FakeTimeProvider();
        var path = Path.Combine(Path.GetTempPath(), $"arena-sessions-{Guid.NewGuid():N}.db");
        try
        {
            var database = new SqliteDatabase(new DatabaseOptions { Path = path });
            await database.InitializeAsync(CancellationToken.None);
            var sessions = new AuthSessionRepository(database, clock);
            var lifetime = TimeSpan.FromDays(30);

            var (id, firstEnd) = await sessions.CreateAsync("p-1", "h0", lifetime, CancellationToken.None);
            clock.Advance(TimeSpan.FromDays(20));
            var rotated = await sessions.RotateAsync("h0", "h1", lifetime, CancellationToken.None);
            Assert.Equal(RotateStatus.Ok, rotated.Status);
            Assert.Equal(firstEnd.AddDays(20), rotated.ExpiresAtUtc);

            clock.Advance(TimeSpan.FromDays(29));
            Assert.True(await sessions.IsActiveAsync(id, CancellationToken.None)); // day 49: alive thanks to the slide

            clock.Advance(TimeSpan.FromDays(2));
            Assert.False(await sessions.IsActiveAsync(id, CancellationToken.None));
            Assert.Equal(RotateStatus.Expired, (await sessions.RotateAsync("h1", "h2", lifetime, CancellationToken.None)).Status);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            foreach (var suffix in new[] { "", "-wal", "-shm" })
            {
                File.Delete(path + suffix);
            }
        }
    }

    [Fact]
    public async Task Repository_DetectsReuseOfARetiredToken_AndPrunesTheRetiredHashesWithTheSession()
    {
        var clock = new FakeTimeProvider();
        var path = Path.Combine(Path.GetTempPath(), $"arena-sessions-{Guid.NewGuid():N}.db");
        try
        {
            var database = new SqliteDatabase(new DatabaseOptions { Path = path });
            await database.InitializeAsync(CancellationToken.None);
            var sessions = new AuthSessionRepository(database, clock);
            var lifetime = TimeSpan.FromDays(30);

            var (id, _) = await sessions.CreateAsync("p-2", "h0", lifetime, CancellationToken.None);
            Assert.Equal(RotateStatus.Ok, (await sessions.RotateAsync("h0", "h1", lifetime, CancellationToken.None)).Status);
            Assert.Equal(RotateStatus.Ok, (await sessions.RotateAsync("h1", "h2", lifetime, CancellationToken.None)).Status);
            Assert.Equal(RotateStatus.Invalid, (await sessions.RotateAsync("never", "hx", lifetime, CancellationToken.None)).Status);
            Assert.True(await sessions.IsActiveAsync(id, CancellationToken.None)); // an unknown token changes nothing

            var reuse = await sessions.RotateAsync("h0", "hx", lifetime, CancellationToken.None);
            Assert.Equal(new RotateResult(RotateStatus.ReuseDetected, id, "p-2"), reuse);
            Assert.False(await sessions.IsActiveAsync(id, CancellationToken.None));
            Assert.Equal(RotateStatus.Revoked, (await sessions.RotateAsync("h2", "hy", lifetime, CancellationToken.None)).Status);
            Assert.Equal(RotateStatus.Revoked, (await sessions.RotateAsync("h0", "hz", lifetime, CancellationToken.None)).Status);
            Assert.Equal(1, await CountRetiredAsync(path, id));

            // Revoked more than the 30-day retention ago: the player's next sign-in prunes the session and its hashes.
            clock.Advance(TimeSpan.FromDays(31));
            await sessions.CreateAsync("p-2", "k0", lifetime, CancellationToken.None);
            Assert.Equal(0, await CountRetiredAsync(path, id));
            Assert.Equal(RotateStatus.Invalid, (await sessions.RotateAsync("h0", "hw", lifetime, CancellationToken.None)).Status);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            foreach (var suffix in new[] { "", "-wal", "-shm" })
            {
                File.Delete(path + suffix);
            }
        }
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private AuthSessionRepository Sessions => _factory.Services.GetRequiredService<AuthSessionRepository>();

    private async Task<string?> RevokedReasonAsync(string sessionId)
    {
        await using var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = _factory.DatabasePath }.ToString());
        await connection.OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT revoked_reason FROM auth_sessions WHERE id = @id;";
        command.Parameters.AddWithValue("@id", sessionId);
        return await command.ExecuteScalarAsync() as string;
    }

    private static async Task<long> CountRetiredAsync(string databasePath, string sessionId)
    {
        await using var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = databasePath }.ToString());
        await connection.OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT COUNT(*) FROM auth_session_retired_tokens WHERE session_id = @id;";
        command.Parameters.AddWithValue("@id", sessionId);
        return (long)(await command.ExecuteScalarAsync())!;
    }

    private static string? SessionOf(string accessToken)
        => new JsonWebToken(accessToken).TryGetPayloadValue<string>(TokenService.SessionClaim, out var sid) ? sid : null;

    /// <summary>What a server signed with the same secret issued before sessions existed: no <c>sid</c>.</summary>
    private static string LegacyTokenFor(AuthResponse auth)
        => new TokenService(new JwtOptions { Secret = ArenaWebApplicationFactory.JwtSecret })
            .CreateToken(auth.Player.Id, auth.Player.Username).Token;

    private async Task<AuthResponse> RefreshOkAsync(string refreshToken)
    {
        using var response = await _client.PostAsJsonAsync(TestApi.RefreshPath, new RefreshRequest(refreshToken), ArenaJson.Options);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var body = await response.Content.ReadFromJsonAsync<AuthResponse>(ArenaJson.Options);
        Assert.NotNull(body);
        return body!;
    }

    private async Task AssertRefreshRefusedAsync(string refreshToken, string code)
    {
        using var response = await _client.PostAsJsonAsync(TestApi.RefreshPath, new RefreshRequest(refreshToken), ArenaJson.Options);
        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, code);
    }

    private Task<HttpResponseMessage> PostLogoutAsync(string refreshToken)
        => _client.PostAsJsonAsync(TestApi.LogoutPath, new LogoutRequest(refreshToken), ArenaJson.Options);

    private Task<HttpResponseMessage> PostUpgradeAsync(string? accessToken)
    {
        var request = new HttpRequestMessage(HttpMethod.Post, TestApi.UpgradePath);
        if (accessToken is not null)
        {
            request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", accessToken);
        }

        return _client.SendAsync(request);
    }

    private async Task ConnectAsync(string accessToken)
    {
        using var timeout = new CancellationTokenSource(WsTest.Timeout);
        var wsClient = _factory.Server.CreateWebSocketClient();
        wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + accessToken;
        var socket = await wsClient.ConnectAsync(new Uri(_factory.Server.BaseAddress, "/ws"), timeout.Token);
        await WsTest.CloseQuietlyAsync(socket);
    }
}
