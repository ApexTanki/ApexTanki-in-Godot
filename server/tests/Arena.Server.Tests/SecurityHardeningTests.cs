using System.Net;
using System.Net.Http.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Chat;
using Arena.Server.Persistence;
using Arena.Server.Tests.Support;
using Microsoft.AspNetCore.Hosting;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The 2026-10-01 audit's server hardening: look-alike usernames, invisible chat characters, throttling of the sign-in
/// routes and the cap on live sessions per player.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class SecurityHardeningTests(ArenaWebApplicationFactory factory)
{
    private const string RefreshPath = "/api/auth/refresh";

    // The special characters are built from their code points: written out in the source, U+2028 would end the line.
    private const int LineSeparator = 0x2028;
    private const int ParagraphSeparator = 0x2029;
    private const int ZeroWidthSpace = 0x200B;
    private const int LeftToRightMark = 0x200E;
    private const int ZeroWidthJoiner = 0x200D;
    private const int RightToLeftOverride = 0x202E;

    private static string Ch(int codePoint) => char.ConvertFromUtf32(codePoint);

    public static TheoryData<string, string> SanitizeCases => new()
    {
        { "a" + Ch(LineSeparator) + "b", "ab" }, // a hard line break to the client's text engine
        { "a" + Ch(ParagraphSeparator) + "b", "ab" },
        { "a" + Ch(ZeroWidthSpace) + "b", "ab" },
        { Ch(RightToLeftOverride) + "abc", "abc" }, // would reorder the rest of the line
        { Ch(ZeroWidthSpace) + Ch(LeftToRightMark), "" }, // nothing visible at all: the message is empty
        { "a" + Ch(ZeroWidthJoiner) + "b", "a" + Ch(ZeroWidthJoiner) + "b" }, // the joiner stays, emoji sequences need it
        { "  hi  ", "hi" },
        { "a\r\nb\tc", "abc" },
    };

    [Theory]
    [InlineData("good_user\n")]
    [InlineData("\ngood_user")]
    [InlineData("good_user\r\n")]
    public void Username_WithALineBreak_IsInvalid(string username) => Assert.False(Validation.IsValidUsername(username));

    [Fact]
    public void Username_WithoutOne_IsStillValid() => Assert.True(Validation.IsValidUsername("good_user"));

    [Fact]
    public async Task Register_WithATrailingLineFeed_IsRefused()
    {
        using var client = factory.CreateClient();
        var name = TestApi.NewUsername("lf")[..10] + "\n";

        using var response = await client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest(name, TestApi.Password), ArenaJson.Options);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidUsername);
    }

    [Theory]
    [MemberData(nameof(SanitizeCases))]
    public void ChatSanitize_RemovesInvisibleAndLineBreakingCharacters(string raw, string expected) =>
        Assert.Equal(expected, ChatService.Sanitize(raw));

    [Fact]
    public async Task SignInRoutes_AreThrottledPerAddress_WhenTheLimitIsOn()
    {
        await using var limited = factory.WithWebHostBuilder(builder =>
        {
            builder.UseSetting("Auth:RateLimit:Enabled", "true");
            builder.UseSetting("Auth:RateLimit:CredentialPermitLimit", "3");
        });
        using var client = limited.CreateClient();
        var username = TestApi.NewUsername("rl");

        for (var attempt = 0; attempt < 3; attempt++)
        {
            using var within = await client.PostAsJsonAsync(TestApi.LoginPath, new LoginRequest(username, TestApi.Password), ArenaJson.Options);
            Assert.Equal(HttpStatusCode.Unauthorized, within.StatusCode); // an unknown name, inside the budget
        }

        using var refused = await client.PostAsJsonAsync(TestApi.LoginPath, new LoginRequest(username, TestApi.Password), ArenaJson.Options);
        await TestApi.AssertErrorAsync(refused, HttpStatusCode.TooManyRequests, ErrorCodes.RateLimited);
        Assert.NotNull(refused.Headers.RetryAfter);

        // Registration shares the credentials bucket, so it is refused too.
        using var register = await client.PostAsJsonAsync(TestApi.RegisterPath, new RegisterRequest(TestApi.NewUsername("rg"), TestApi.Password), ArenaJson.Options);
        Assert.Equal(HttpStatusCode.TooManyRequests, register.StatusCode);
    }

    [Fact]
    public async Task SignInThrottle_FollowsTheForwardedClientAddress_BehindALoopbackProxy()
    {
        // Production is Caddy -> 127.0.0.1:5000: every connection reaches Kestrel from the loopback proxy, so the throttle
        // is per player only if UseForwardedHeaders hands the bucket the client address Caddy put in X-Forwarded-For.
        // The in-memory TestServer has no remote address and cannot show it; a real listener on loopback does.
        await using var limited = factory.WithWebHostBuilder(builder =>
        {
            builder.UseSetting("Auth:RateLimit:Enabled", "true");
            builder.UseSetting("Auth:RateLimit:CredentialPermitLimit", "3");
            // appsettings.json's Urls (127.0.0.1:5000) would win over UseKestrel's port and collide with a dev server.
            builder.UseSetting("urls", "http://127.0.0.1:0");
        });
        limited.UseKestrel(0);
        using var client = limited.CreateClient();
        Assert.Equal("127.0.0.1", client.BaseAddress!.Host);
        var username = TestApi.NewUsername("fw");

        async Task<HttpStatusCode> LoginFromAsync(string? forwardedFor)
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, TestApi.LoginPath)
            {
                Content = JsonContent.Create(new LoginRequest(username, TestApi.Password), options: ArenaJson.Options),
            };
            if (forwardedFor is not null)
            {
                request.Headers.Add("X-Forwarded-For", forwardedFor);
            }

            using var response = await client.SendAsync(request);
            return response.StatusCode;
        }

        // 203.0.113.0/24 is documentation space (RFC 5737). The first address spends its whole budget of 3 ...
        for (var attempt = 0; attempt < 3; attempt++)
        {
            Assert.Equal(HttpStatusCode.Unauthorized, await LoginFromAsync("203.0.113.10"));
        }

        Assert.Equal(HttpStatusCode.TooManyRequests, await LoginFromAsync("203.0.113.10"));

        // ... and that must not touch anybody else: another client behind the same proxy, and the proxy's own address.
        Assert.Equal(HttpStatusCode.Unauthorized, await LoginFromAsync("203.0.113.11"));
        Assert.Equal(HttpStatusCode.Unauthorized, await LoginFromAsync(null));
    }

    [Fact]
    public async Task SignInRoutes_AreNotThrottled_WhenTheLimitIsLeftUnset()
    {
        // The suite signs many accounts in from one address; outside Production the limiter is off unless asked for.
        using var client = factory.CreateClient();
        var username = TestApi.NewUsername("nl");

        for (var attempt = 0; attempt < 20; attempt++)
        {
            using var response = await client.PostAsJsonAsync(TestApi.LoginPath, new LoginRequest(username, TestApi.Password), ArenaJson.Options);
            Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
        }
    }

    [Fact]
    public async Task Sessions_BeyondTheCap_AreRevoked_OldestFirst_AndTheNewestSurvives()
    {
        using var client = factory.CreateClient();
        var username = TestApi.NewUsername("sc");
        var refreshTokens = new List<string> { (await TestApi.RegisterAsync(client, username)).RefreshToken! };
        for (var login = 0; login < AuthSessionRepository.MaxActiveSessions + 1; login++)
        {
            refreshTokens.Add((await TestApi.LoginAsync(client, username)).RefreshToken!);
        }

        // 12 sessions were started; the 10 newest stay.
        using var oldest = await client.PostAsJsonAsync(RefreshPath, new RefreshRequest(refreshTokens[0]), ArenaJson.Options);
        await TestApi.AssertErrorAsync(oldest, HttpStatusCode.Unauthorized, ErrorCodes.SessionRevoked);
        using var second = await client.PostAsJsonAsync(RefreshPath, new RefreshRequest(refreshTokens[1]), ArenaJson.Options);
        await TestApi.AssertErrorAsync(second, HttpStatusCode.Unauthorized, ErrorCodes.SessionRevoked);
        using var third = await client.PostAsJsonAsync(RefreshPath, new RefreshRequest(refreshTokens[2]), ArenaJson.Options);
        Assert.Equal(HttpStatusCode.OK, third.StatusCode);
        using var newest = await client.PostAsJsonAsync(RefreshPath, new RefreshRequest(refreshTokens[^1]), ArenaJson.Options);
        Assert.Equal(HttpStatusCode.OK, newest.StatusCode);
    }
}
