using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using Arena.Contracts;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The stall policy on real sockets. <c>TestServer</c>'s in-memory WebSockets never push back — a write to a peer that
/// stops reading simply completes — so no other test in this suite can show what one such peer does to everybody else.
/// This class hosts the real <c>Program</c> on Kestrel, on a loopback port the OS picks (never the dev server's 5000),
/// with a 1 s per-peer send bound instead of <see cref="ConnectionRegistry.BroadcastTimeout"/>'s 10 s so the policy can be
/// watched quickly, and drives it with one client that completes the WebSocket handshake over a TCP socket with a tiny
/// receive buffer and then never reads again.
/// <para>
/// Before the fix, every in-battle broadcast awaited each peer with no deadline inside the sender's receive loop, so
/// the first combat frame that met the stalled peer's full buffer held the shooter's loop — its pings, its poses, its
/// next shot — and that peer's send lock indefinitely (measured: a ping answered after 118 s).
/// </para>
/// </summary>
[Collection(ServerCollection.Name)] // sequential with the other hosts: this one moves a few megabytes over loopback
public sealed class StalledPeerTests
{
    private static readonly TimeSpan SendTimeout = TimeSpan.FromSeconds(1);

    [Fact]
    public async Task APeerThatStopsReading_IsDroppedWithinTheBound_WhileTheShooterAndEveryHealthyPeerCarryOn()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(90));
        var ct = deadline.Token;

        await using var host = new KestrelHost();
        host.StartServer();
        var baseUri = host.ServerAddress();
        Assert.NotEqual(5000, baseUri.Port); // never the owner's dev server
        using var http = new HttpClient { BaseAddress = baseUri };

        await using var shooter = await Player.ConnectAsync(http, baseUri, "stallA", ct);
        await using var watcher = await Player.ConnectAsync(http, baseUri, "stallC", ct);
        var stalledAuth = await TestApi.RegisterAsync(http, TestApi.NewUsername("stallB"), ct: ct);
        using var stalled = await ConnectWithTinyReceiveBufferAsync(baseUri, stalledAuth.AccessToken, ct);
        await WsTest.ReceiveWelcomeSequenceAsync(stalled, ct);

        // Autobalance off: shooter and watcher both sit on red (BATTLE_SPEC.md §8.3).
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleCreate,
            new { mapId = "polygon_summer", mode = "TDM", maxPlayers = 8, autoBalance = false }, ct);
        var battleId = BattleOf(await shooter.NextAsync(f => f.Type == MessageTypes.BattleCreated, ct)).Id;
        await shooter.JoinAsync(battleId, "red", ct);
        await watcher.JoinAsync(battleId, "red", ct);
        await WsTest.SendAsync(stalled, MessageTypes.BattleJoin, new { battleId, team = "blue" }, ct);
        await WsTest.ReceiveTypeAsync(stalled, MessageTypes.BattleJoined, ct);

        // From here on the stalled client never reads again. The shooter releases a held-fire trigger over and over —
        // battle.shot.stop is accepted and broadcast to the whole battle for any player with a combat state — and tens of
        // thousands of frames are megabytes: far past every buffer between the server and the stalled client, and so
        // certain to meet a write that cannot complete. (The turret id is as long as the server allows, 32 characters:
        // this test once made each frame 15 KB with a long id, which the server relayed verbatim and now refuses.)
        const int frames = 60_000;
        var turretId = new string('x', 32);
        var clock = Stopwatch.StartNew();
        var flood = Task.Run(
            async () =>
            {
                for (var i = 0; i < frames; i++)
                {
                    await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShotStop, new { turretId }, ct);
                }
            },
            ct);

        // Every healthy member gets every combat frame — none is skipped the way a pose may be — …
        var seenByWatcher = new List<WsFrame>();
        var stoppedAtWatcher = 0;
        while (stoppedAtWatcher < frames)
        {
            var frame = await watcher.NextAsync(_ => true, ct);
            seenByWatcher.Add(frame);
            if (frame.Type == MessageTypes.BattleShotStopped && frame.GetString("playerId") == shooter.Id)
            {
                stoppedAtWatcher++;
            }
        }

        var elapsed = clock.Elapsed;
        await flood.WaitAsync(ct);
        for (var i = 0; i < frames; i++)
        {
            await shooter.NextAsync(f => f.Type == MessageTypes.BattleShotStopped, ct); // the shooter's own echo too
        }

        // …within the bound, not within the stalled client's pleasure: one send timeout for the frame that met the full
        // buffer, and the rest is moving a few megabytes over loopback. Ten seconds would mean the in-battle broadcast
        // is not using the registry's bound at all.
        Assert.True(elapsed < TimeSpan.FromSeconds(8), $"the healthy peers waited {elapsed} for the combat frames");

        // The stalled client was dropped, so its seat is given up and everyone is told.
        if (!seenByWatcher.Any(f => IsRosterWithoutBlue(f, battleId)))
        {
            await watcher.NextAsync(f => IsRosterWithoutBlue(f, battleId), ct);
        }

        // And the shooter's own loop is free: its ping is answered at once.
        var ping = Stopwatch.StartNew();
        await WsTest.SendAsync(shooter.Socket, MessageTypes.Ping, new { }, ct);
        await shooter.NextAsync(f => f.Type == MessageTypes.Pong, ct);
        Assert.True(ping.Elapsed < TimeSpan.FromSeconds(2), $"the shooter's ping took {ping.Elapsed}");

        stalled.Abort();
    }

    private static bool IsRosterWithoutBlue(WsFrame frame, string battleId)
        => frame.Type == MessageTypes.BattleUpserted && BattleOf(frame) is { } battle && battle.Id == battleId && battle.Blue.Count == 0;

    private static BattleDto BattleOf(WsFrame frame)
        => frame.Payload.GetProperty("battle").Deserialize<BattleDto>(ArenaJson.Options)!;

    /// <summary>
    /// A WebSocket over a TCP socket whose receive buffer is as small as the OS allows, opened with a hand-written
    /// upgrade request (read back one byte at a time, so not a byte of the first WebSocket frame is consumed with it).
    /// Once the caller stops calling <c>ReceiveAsync</c>, the server's writes to it back up within a few kilobytes.
    /// </summary>
    private static async Task<WebSocket> ConnectWithTinyReceiveBufferAsync(Uri baseUri, string token, CancellationToken ct)
    {
        var tcp = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp) { ReceiveBufferSize = 1024, NoDelay = true };
        await tcp.ConnectAsync(new IPEndPoint(IPAddress.Loopback, baseUri.Port), ct);
        var stream = new NetworkStream(tcp, ownsSocket: true);

        var key = Convert.ToBase64String(RandomNumberGenerator.GetBytes(16));
        var upgrade = "GET /ws HTTP/1.1\r\n"
                      + $"Host: 127.0.0.1:{baseUri.Port}\r\n"
                      + "Upgrade: websocket\r\n"
                      + "Connection: Upgrade\r\n"
                      + $"Sec-WebSocket-Key: {key}\r\n"
                      + "Sec-WebSocket-Version: 13\r\n"
                      + $"Authorization: Bearer {token}\r\n\r\n";
        await stream.WriteAsync(Encoding.ASCII.GetBytes(upgrade), ct);

        var head = new StringBuilder();
        var one = new byte[1];
        while (!head.ToString().EndsWith("\r\n\r\n", StringComparison.Ordinal))
        {
            if (await stream.ReadAsync(one, ct) == 0)
            {
                throw new InvalidOperationException("The server closed the connection during the upgrade: " + head);
            }

            head.Append((char)one[0]);
        }

        Assert.StartsWith("HTTP/1.1 101", head.ToString(), StringComparison.Ordinal);
        return WebSocket.CreateFromStream(stream, new WebSocketCreationOptions { IsServer = false, KeepAliveInterval = TimeSpan.Zero });
    }

    /// <summary>A well-behaved client: a <see cref="ClientWebSocket"/> whose every frame a background pump reads at once.</summary>
    private sealed class Player : IAsyncDisposable
    {
        private readonly Channel<WsFrame> _inbox = Channel.CreateUnbounded<WsFrame>();
        private readonly CancellationTokenSource _stop = new();
        private readonly Task _pump;

        private Player(ClientWebSocket socket, string id)
        {
            Socket = socket;
            Id = id;
            _pump = PumpAsync();
        }

        public ClientWebSocket Socket { get; }

        public string Id { get; }

        public static async Task<Player> ConnectAsync(HttpClient http, Uri baseUri, string prefix, CancellationToken ct)
        {
            var auth = await TestApi.RegisterAsync(http, TestApi.NewUsername(prefix), ct: ct);
            var socket = new ClientWebSocket();
            socket.Options.SetRequestHeader("Authorization", "Bearer " + auth.AccessToken);
            await socket.ConnectAsync(new Uri($"ws://127.0.0.1:{baseUri.Port}/ws"), ct);
            await WsTest.ReceiveWelcomeSequenceAsync(socket, ct);
            return new Player(socket, auth.Player.Id);
        }

        /// <summary>The next frame that satisfies <paramref name="predicate"/>; every frame before it is discarded.</summary>
        public async Task<WsFrame> NextAsync(Func<WsFrame, bool> predicate, CancellationToken ct)
        {
            while (true)
            {
                var frame = await _inbox.Reader.ReadAsync(ct);
                if (predicate(frame))
                {
                    return frame;
                }
            }
        }

        public async Task JoinAsync(string battleId, string team, CancellationToken ct)
        {
            await WsTest.SendAsync(Socket, MessageTypes.BattleJoin, new { battleId, team }, ct);
            await NextAsync(f => f.Type == MessageTypes.BattleJoined, ct);
        }

        public async ValueTask DisposeAsync()
        {
            _stop.Cancel();
            try
            {
                await _pump;
            }
            catch (Exception)
            {
                // teardown only
            }

            await WsTest.CloseQuietlyAsync(Socket);
            _stop.Dispose();
        }

        private async Task PumpAsync()
        {
            try
            {
                while (true)
                {
                    _inbox.Writer.TryWrite(await WsTest.ReceiveFrameAsync(Socket, _stop.Token));
                }
            }
            catch (Exception)
            {
                // closed, aborted or stopped: the test reads what arrived before that
            }
            finally
            {
                _inbox.Writer.TryComplete();
            }
        }
    }

    /// <summary>
    /// The real composition root on Kestrel, bound to <c>127.0.0.1:0</c>, with a private SQLite file, the test map
    /// catalog and a <see cref="ConnectionRegistry"/> built with <see cref="SendTimeout"/> — the same settings
    /// <see cref="ArenaWebApplicationFactory"/> uses, on a real socket instead of an in-memory one.
    /// </summary>
    private sealed class KestrelHost : WebApplicationFactory<Program>
    {
        private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-stall-{Guid.NewGuid():N}.db");

        public KestrelHost()
        {
            UseKestrel(options => options.Listen(IPAddress.Loopback, 0));
        }

        public Uri ServerAddress()
        {
            var addresses = Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>();
            Assert.NotNull(addresses);
            return new Uri(Assert.Single(addresses.Addresses));
        }

        protected override void ConfigureWebHost(IWebHostBuilder builder)
        {
            builder.UseSetting("environment", "Development");
            builder.UseSetting("Logging:EventLog:LogLevel:Default", "None");
            builder.UseSetting("urls", "http://127.0.0.1:0");
            builder.UseSetting("Database:Path", _databasePath);
            builder.UseSetting("Jwt:Secret", ArenaWebApplicationFactory.JwtSecret);
            // Fresh accounts are Recruits: lift the reference's Recruit ban, as the shared factory does (BATTLE_SPEC.md §8.2).
            builder.UseSetting("Battles:AllowRecruitCreate", "true");
            // No client-version gate: these sockets send no X-Arena-Client-Version, as in the shared factory.
            builder.UseSetting("Client:MinimumVersion", "");
            builder.ConfigureTestServices(services =>
            {
                services.RemoveAll<MapCatalog>();
                services.AddSingleton(TestMaps.Catalog());
                services.RemoveAll<ConnectionRegistry>();
                services.AddSingleton(provider => new ConnectionRegistry(
                    provider.GetService<ILogger<ConnectionRegistry>>(), sendTimeout: SendTimeout));
            });
        }

        public override async ValueTask DisposeAsync()
        {
            await base.DisposeAsync();
            try
            {
                SqliteConnection.ClearAllPools();
            }
            catch (Exception)
            {
                // best effort
            }

            foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
            {
                try
                {
                    File.Delete(_databasePath + suffix);
                }
                catch (IOException)
                {
                }
                catch (UnauthorizedAccessException)
                {
                }
            }
        }
    }
}
