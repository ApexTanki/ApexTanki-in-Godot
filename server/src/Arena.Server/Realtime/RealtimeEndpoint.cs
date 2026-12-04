using System.Net.WebSockets;
using Arena.Contracts.Clients;
using Arena.Contracts.Realtime;
using Arena.Server.Clients;
using Arena.Server.Options;

namespace Arena.Server.Realtime;

/// <summary>
/// GET /ws — authentication is performed by <see cref="WebSocketHub"/> itself (401 before upgrade). The client-version
/// gate runs first (docs/PROTOCOL.md "Client version"): a client older than <c>Client:MinimumVersion</c>, or one that
/// sends no <see cref="ClientVersionHeader.Name"/>, is upgraded and closed at once with <see cref="CloseClientOutdated"/>.
/// It never reaches the hub, so it is never registered and never replaces (4409) the player's live session.
/// </summary>
public static class RealtimeEndpoint
{
    public const string Path = "/ws";

    /// <summary>The client is older than the server accepts. ASSUMPTION: the code (4000-4999 is the application range).</summary>
    public const int CloseClientOutdated = 4426;

    /// <summary>
    /// How long the refused socket waits for the client's answering close frame before it is dropped. ASSUMPTION: 2 s,
    /// an engineering value (the reference has no version gate); long enough for a Godot client to echo the close on a
    /// normal line, short enough that a client that never answers does not hold the request open.
    /// </summary>
    private static readonly TimeSpan CloseGrace = TimeSpan.FromSeconds(2);

    public static IEndpointRouteBuilder MapRealtimeEndpoint(this IEndpointRouteBuilder app)
    {
        app.MapGet(Path, async (HttpContext context, WebSocketHub hub, ClientOptions client, ILoggerFactory loggers) =>
            {
                if (context.WebSockets.IsWebSocketRequest
                    && !ClientVersion.IsCompatible(context.Request.Headers[ClientVersionHeader.Name].ToString(), client.MinimumVersion))
                {
                    await RefuseOutdatedAsync(context, client.MinimumVersion, loggers).ConfigureAwait(false);
                    return;
                }

                await hub.HandleAsync(context).ConfigureAwait(false);
            })
            .AllowAnonymous()
            .ExcludeFromDescription();
        return app;
    }

    /// <summary>
    /// A close code needs an open socket, which is why the refusal upgrades first: an HTTP error before the upgrade reaches
    /// a Godot client only as close code -1, indistinguishable from a network failure.
    /// </summary>
    private static async Task RefuseOutdatedAsync(HttpContext context, string minimum, ILoggerFactory loggers)
    {
        var reported = context.Request.Headers[ClientVersionHeader.Name].ToString();
        loggers.CreateLogger(typeof(RealtimeEndpoint).FullName!).LogInformation(
            "Refused a game client of version {Version}; the minimum is {Minimum}",
            ClientVersion.IsValid(reported) ? reported : "(none)",
            minimum);

        using var socket = await context.WebSockets.AcceptWebSocketAsync().ConfigureAwait(false);
        using var grace = CancellationTokenSource.CreateLinkedTokenSource(context.RequestAborted);
        grace.CancelAfter(CloseGrace);
        try
        {
            await socket.CloseOutputAsync((WebSocketCloseStatus)CloseClientOutdated, ErrorCodes.ClientOutdated, grace.Token)
                .ConfigureAwait(false);
            var buffer = new byte[256];
            while (socket.State is WebSocketState.Open or WebSocketState.CloseSent)
            {
                var result = await socket.ReceiveAsync(new ArraySegment<byte>(buffer), grace.Token).ConfigureAwait(false);
                if (result.MessageType == WebSocketMessageType.Close)
                {
                    break;
                }
            }
        }
        catch (Exception ex) when (ex is WebSocketException or OperationCanceledException)
        {
            // The peer vanished or never answered the close: nothing is left to clean up.
        }
    }
}
