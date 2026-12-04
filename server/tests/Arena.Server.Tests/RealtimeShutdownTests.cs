using System.Diagnostics;
using System.Net.WebSockets;
using Arena.Server.Realtime;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The shutdown of the realtime sockets on a real Kestrel (<see cref="RealtimeLifetimeService"/>). The game server is a
/// <c>WebApplication</c>, whose Kestrel service is added last and therefore stopped first, waiting for every open
/// WebSocket until <see cref="HostOptions.ShutdownTimeout"/>. The in-memory test server never waits, so only a real
/// listener shows whether the sockets are closed BEFORE that wait: in production a restart with one player connected took
/// the whole 30 s of <c>TimeoutStopSec</c> and ended in SIGKILL (journal of 2026-09-27 and 2026-10-01).
/// </summary>
public sealed class RealtimeShutdownTests
{
    // Long enough to tell "closed at once" from "waited for the timeout", short enough that a regression fails in seconds.
    private static readonly TimeSpan ShutdownTimeout = TimeSpan.FromSeconds(12);

    [Fact]
    public async Task StoppingTheHost_ClosesAnOpenSocketWithGoingAway_WithoutWaitingForTheShutdownTimeout()
    {
        var builder = WebApplication.CreateBuilder();
        builder.WebHost.UseUrls("http://127.0.0.1:0");
        builder.Logging.ClearProviders();
        builder.Services.Configure<HostOptions>(options => options.ShutdownTimeout = ShutdownTimeout);
        builder.Services.AddSingleton<ConnectionRegistry>();
        // Registered the way Program.cs does it: a plain AddHostedService, before the server's own service exists.
        builder.Services.AddHostedService<RealtimeLifetimeService>();
        await using var app = builder.Build();
        var registry = app.Services.GetRequiredService<ConnectionRegistry>();
        app.UseWebSockets();
        app.Map("/ws", context => ServeAsync(context, registry));
        await app.StartAsync();

        using var client = new ClientWebSocket();
        await client.ConnectAsync(new Uri(app.Urls.First().Replace("http://", "ws://") + "/ws"), CancellationToken.None);
        await WaitUntilAsync(() => registry.Count == 1);

        var stopwatch = Stopwatch.StartNew();
        var stopping = app.StopAsync();

        var buffer = new byte[256];
        var received = await client.ReceiveAsync(new ArraySegment<byte>(buffer), CancellationToken.None)
            .WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(WebSocketMessageType.Close, received.MessageType);
        Assert.Equal(WebSocketCloseStatus.EndpointUnavailable, received.CloseStatus);
        Assert.Equal("server shutting down", received.CloseStatusDescription);

        // The game client answers a close frame with its own, which completes the handshake.
        await client.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None);
        await stopping.WaitAsync(TimeSpan.FromSeconds(6));

        Assert.True(stopwatch.Elapsed < ShutdownTimeout - TimeSpan.FromSeconds(4),
            $"the host stopped after {stopwatch.Elapsed.TotalSeconds:0.0} s: it waited for the shutdown timeout");
        Assert.Equal(0, registry.Count);
    }

    /// <summary>The part of the hub this test needs: register the connection, read until the peer closes, unregister.</summary>
    private static async Task ServeAsync(HttpContext context, ConnectionRegistry registry)
    {
        using var socket = await context.WebSockets.AcceptWebSocketAsync();
        var connection = new PlayerConnection(socket, "p1", "p1", DateTime.UtcNow.AddHours(1));
        registry.Register(connection);
        var buffer = new byte[256];
        try
        {
            while (socket.State is WebSocketState.Open or WebSocketState.CloseSent)
            {
                var received = await socket.ReceiveAsync(new ArraySegment<byte>(buffer), connection.Lifetime);
                if (received.MessageType == WebSocketMessageType.Close)
                {
                    break;
                }
            }
        }
        catch (Exception ex) when (ex is OperationCanceledException or WebSocketException)
        {
        }
        finally
        {
            registry.Unregister(connection);
        }
    }

    private static async Task WaitUntilAsync(Func<bool> condition)
    {
        var deadline = Stopwatch.StartNew();
        while (!condition())
        {
            Assert.True(deadline.Elapsed < TimeSpan.FromSeconds(5), "the condition never became true");
            await Task.Delay(10);
        }
    }
}
