using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Tests.Support;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.Logging;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The launcher's logouts came from the server forgetting its signing key on every restart (docs/PROTOCOL.md "Sessions").
/// Two factories started one after the other on one database file, with no configured <c>Jwt:Secret</c> — exactly how
/// run_server.cmd runs — are a server update: everything the first one issued must still work on the second, and no log
/// line may carry the key or a token.
/// </summary>
public sealed class SessionPersistenceTests
{
    [Fact]
    public async Task ARestartedServer_AcceptsTheTokensAndSessionsOfThePreviousRun()
    {
        var path = Path.Combine(Path.GetTempPath(), $"arena-restart-{Guid.NewGuid():N}.db");
        var keyPath = SigningKeyStore.KeyPathFor(path);
        var logs = new CapturingLoggerProvider();
        AuthResponse auth;
        string key;

        await using (var before = new ArenaWebApplicationFactory { DatabasePath = path, JwtSecretSetting = null, KeepDatabaseOnDispose = true })
        {
            using var client = WithLogs(before, logs).CreateClient();
            auth = await TestApi.RegisterAsync(client, TestApi.NewUsername("rs"));
            Assert.True(File.Exists(keyPath), "the first start writes the key file beside the database");
            key = File.ReadAllText(keyPath);
        }

        await using (var after = new ArenaWebApplicationFactory { DatabasePath = path, JwtSecretSetting = null })
        {
            using var client = WithLogs(after, logs).CreateClient();

            using (var me = await client.SendAsync(TestApi.Get(TestApi.MePath, auth.AccessToken)))
            {
                Assert.Equal(HttpStatusCode.OK, me.StatusCode);
            }

            using (var refresh = await client.PostAsJsonAsync(TestApi.RefreshPath, new RefreshRequest(auth.RefreshToken), ArenaJson.Options))
            {
                Assert.Equal(HttpStatusCode.OK, refresh.StatusCode);
            }

            using var timeout = new CancellationTokenSource(WsTest.Timeout);
            var wsClient = after.Server.CreateWebSocketClient();
            wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
            var socket = await wsClient.ConnectAsync(new Uri(after.Server.BaseAddress, "/ws"), timeout.Token);
            var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, timeout.Token);
            Assert.Equal(MessageTypes.Welcome, welcome[0].Type);
            await WsTest.CloseQuietlyAsync(socket);
            Assert.Equal(key, File.ReadAllText(keyPath)); // loaded, not replaced
        }

        var lines = logs.Lines.ToArray();
        Assert.Contains(lines, line => line.Contains("generated a signing key at", StringComparison.Ordinal) && line.Contains(keyPath));
        Assert.Contains(lines, line => line.Contains("using the signing key at", StringComparison.Ordinal) && line.Contains(keyPath));
        Assert.DoesNotContain(lines, line => line.Contains(key, StringComparison.Ordinal));
        Assert.DoesNotContain(lines, line => line.Contains("eyJ", StringComparison.Ordinal));
        Assert.DoesNotContain(lines, line => line.Contains(RefreshTokens.Prefix, StringComparison.Ordinal));
        Assert.False(File.Exists(keyPath), "the second factory cleans the key file up with the database");
    }

    [Fact]
    public async Task AConfiguredSecret_Wins_AndNoKeyFileIsWritten()
    {
        await using var host = new ArenaWebApplicationFactory();
        using var client = host.CreateClient();

        await TestApi.RegisterAsync(client, TestApi.NewUsername("cs"));

        Assert.False(File.Exists(SigningKeyStore.KeyPathFor(host.DatabasePath)));
    }

    private static WebApplicationFactory<Program> WithLogs(ArenaWebApplicationFactory factory, CapturingLoggerProvider logs)
        => factory.WithWebHostBuilder(builder => builder.ConfigureLogging(logging => logging.AddProvider(logs)));

    /// <summary>Every formatted log line (with its exception) of every category, from both runs.</summary>
    private sealed class CapturingLoggerProvider : ILoggerProvider
    {
        public ConcurrentQueue<string> Lines { get; } = new();

        public ILogger CreateLogger(string categoryName) => new Capturing(Lines, categoryName);

        public void Dispose()
        {
        }

        private sealed class Capturing(ConcurrentQueue<string> lines, string category) : ILogger
        {
            public IDisposable? BeginScope<TState>(TState state)
                where TState : notnull => null;

            public bool IsEnabled(LogLevel logLevel) => true;

            public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
                => lines.Enqueue($"{category}: {formatter(state, exception)} {exception}");
        }
    }
}
