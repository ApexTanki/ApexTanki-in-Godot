using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Xunit;

namespace Arena.Server.Tests.Support;

/// <summary>REST helpers shared by the integration tests. All JSON goes through <see cref="ArenaJson.Options"/>.</summary>
internal static class TestApi
{
    public const string Password = "Sup3r-secret-pass";

    public const string RegisterPath = "/api/auth/register";
    public const string LoginPath = "/api/auth/login";
    public const string RefreshPath = "/api/auth/refresh";
    public const string LogoutPath = "/api/auth/logout";
    public const string UpgradePath = "/api/auth/upgrade";
    public const string ClientVersionPath = "/api/client/version";
    public const string ClientManifestPath = "/api/client/manifest";
    public const string ClientFilesPath = "/api/client/files/";
    public const string ClientNotesPath = "/api/client/notes";
    public const string MePath = "/api/players/me";
    public const string MapsPath = "/api/maps";
    public const string HealthPath = "/health";

    /// <summary>
    /// Unique username that satisfies <c>^[A-Za-z0-9_]{3,20}$</c>, so tests can share one database without colliding.
    /// </summary>
    public static string NewUsername(string prefix = "t")
    {
        var name = prefix + Guid.NewGuid().ToString("N");
        return name.Length <= 20 ? name : name[..20];
    }

    public static async Task<AuthResponse> RegisterAsync(
        HttpClient client,
        string username,
        string password = Password,
        CancellationToken ct = default)
    {
        using var response = await client.PostAsJsonAsync(RegisterPath, new RegisterRequest(username, password), ArenaJson.Options, ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var body = await response.Content.ReadFromJsonAsync<AuthResponse>(ArenaJson.Options, ct);
        Assert.NotNull(body);
        return body!;
    }

    public static async Task<AuthResponse> LoginAsync(
        HttpClient client,
        string username,
        string password = Password,
        CancellationToken ct = default)
    {
        using var response = await client.PostAsJsonAsync(LoginPath, new LoginRequest(username, password), ArenaJson.Options, ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var body = await response.Content.ReadFromJsonAsync<AuthResponse>(ArenaJson.Options, ct);
        Assert.NotNull(body);
        return body!;
    }

    public static async Task<ApiError> ReadErrorAsync(HttpResponseMessage response, CancellationToken ct = default)
    {
        var error = await response.Content.ReadFromJsonAsync<ApiError>(ArenaJson.Options, ct);
        Assert.NotNull(error);
        Assert.NotNull(error!.Error);
        return error;
    }

    /// <summary>Asserts the PROTOCOL.md error shape: status code plus <c>{ "error": { "code", "message" } }</c>.</summary>
    public static async Task AssertErrorAsync(HttpResponseMessage response, HttpStatusCode status, string code, CancellationToken ct = default)
    {
        Assert.Equal(status, response.StatusCode);
        Assert.Equal("application/json", response.Content.Headers.ContentType?.MediaType);
        var error = await ReadErrorAsync(response, ct);
        Assert.Equal(code, error.Error.Code);
        Assert.False(string.IsNullOrWhiteSpace(error.Error.Message));
    }

    public static HttpRequestMessage Get(string path, string? bearerToken = null)
    {
        var request = new HttpRequestMessage(HttpMethod.Get, path);
        if (bearerToken is not null)
        {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearerToken);
        }

        return request;
    }
}
