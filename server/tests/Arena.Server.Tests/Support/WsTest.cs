using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;

namespace Arena.Server.Tests.Support;

/// <summary>One decoded inbound envelope: <c>{ "type", "payload" }</c>.</summary>
internal sealed record WsFrame(string Type, JsonElement Payload)
{
    /// <summary>String property of the payload, or null when absent / not a string.</summary>
    public string? GetString(string property)
        => Payload.ValueKind == JsonValueKind.Object
           && Payload.TryGetProperty(property, out var value)
           && value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : null;
}

/// <summary>Framing helpers for the realtime smoke tests (send envelopes, receive/skip/await frames, close codes).</summary>
internal static class WsTest
{
    /// <summary>Upper bound for any single test; receives never hang forever.</summary>
    public static readonly TimeSpan Timeout = TimeSpan.FromSeconds(15);

    private const int BufferSize = 4 * 1024;

    public static Task SendAsync(WebSocket socket, string type, object payload, CancellationToken ct)
    {
        var bytes = JsonSerializer.SerializeToUtf8Bytes(new WsOutboundEnvelope(type, payload), ArenaJson.Options);
        return socket.SendAsync(new ArraySegment<byte>(bytes), WebSocketMessageType.Text, endOfMessage: true, ct);
    }

    public static Task SendRawTextAsync(WebSocket socket, string text, CancellationToken ct)
        => socket.SendAsync(new ArraySegment<byte>(Encoding.UTF8.GetBytes(text)), WebSocketMessageType.Text, endOfMessage: true, ct);

    /// <summary>Next text frame, decoded. Throws when the server closes the socket instead.</summary>
    public static async Task<WsFrame> ReceiveFrameAsync(WebSocket socket, CancellationToken ct)
    {
        var raw = await ReceiveRawAsync(socket, ct).ConfigureAwait(false);
        if (raw.IsClose)
        {
            throw new InvalidOperationException($"Expected a text frame but the server closed the socket with code {raw.CloseCode}.");
        }

        var envelope = JsonSerializer.Deserialize<WsEnvelope>(raw.Text, ArenaJson.Options)
                       ?? throw new InvalidOperationException("Frame is not a JSON envelope: " + raw.Text);
        if (string.IsNullOrWhiteSpace(envelope.Type))
        {
            throw new InvalidOperationException("Frame has no type: " + raw.Text);
        }

        return new WsFrame(envelope.Type, envelope.Payload);
    }

    /// <summary>Skips frames until <paramref name="predicate"/> matches and returns that frame.</summary>
    public static async Task<WsFrame> ReceiveUntilAsync(WebSocket socket, Func<WsFrame, bool> predicate, CancellationToken ct)
    {
        while (true)
        {
            var frame = await ReceiveFrameAsync(socket, ct).ConfigureAwait(false);
            if (predicate(frame))
            {
                return frame;
            }
        }
    }

    public static Task<WsFrame> ReceiveTypeAsync(WebSocket socket, string type, CancellationToken ct)
        => ReceiveUntilAsync(socket, frame => frame.Type == type, ct);

    /// <summary>Reads frames up to and including <c>battles.snapshot</c> — the server's post-connect sequence.</summary>
    public static async Task<List<WsFrame>> ReceiveWelcomeSequenceAsync(WebSocket socket, CancellationToken ct)
    {
        var frames = new List<WsFrame>();
        while (true)
        {
            var frame = await ReceiveFrameAsync(socket, ct).ConfigureAwait(false);
            frames.Add(frame);
            if (frame.Type == MessageTypes.BattlesSnapshot)
            {
                return frames;
            }
        }
    }

    /// <summary>Discards text frames until the server closes; returns the close code it sent.</summary>
    public static async Task<int> ReceiveCloseAsync(WebSocket socket, CancellationToken ct)
    {
        while (true)
        {
            var raw = await ReceiveRawAsync(socket, ct).ConfigureAwait(false);
            if (raw.IsClose)
            {
                return raw.CloseCode;
            }
        }
    }

    /// <summary>Best-effort close + dispose for test teardown; never throws.</summary>
    public static async Task CloseQuietlyAsync(WebSocket socket)
    {
        try
        {
            if (socket.State is WebSocketState.Open or WebSocketState.CloseReceived)
            {
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "test finished", cts.Token).ConfigureAwait(false);
            }
        }
        catch (Exception)
        {
            // teardown only
        }
        finally
        {
            socket.Dispose();
        }
    }

    private readonly record struct RawFrame(bool IsClose, int CloseCode, string Text);

    private static async Task<RawFrame> ReceiveRawAsync(WebSocket socket, CancellationToken ct)
    {
        var buffer = new byte[BufferSize];
        using var message = new MemoryStream();
        while (true)
        {
            var result = await socket.ReceiveAsync(new ArraySegment<byte>(buffer), ct).ConfigureAwait(false);
            if (result.MessageType == WebSocketMessageType.Close)
            {
                var status = result.CloseStatus ?? socket.CloseStatus ?? WebSocketCloseStatus.Empty;
                return new RawFrame(true, (int)status, "");
            }

            message.Write(buffer, 0, result.Count);
            if (result.EndOfMessage)
            {
                return new RawFrame(false, 0, Encoding.UTF8.GetString(message.GetBuffer(), 0, (int)message.Length));
            }
        }
    }
}
