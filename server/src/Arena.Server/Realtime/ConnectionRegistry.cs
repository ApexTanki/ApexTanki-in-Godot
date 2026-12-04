using System.Collections.Concurrent;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Microsoft.Extensions.Logging.Abstractions;

namespace Arena.Server.Realtime;

/// <summary>
/// Tracks live connections (one per player) and performs all outbound serialisation.
/// Broadcasts serialise the envelope once and fan out through each connection's send lock.
/// It is also the <see cref="IPingSource"/> of the server: the current connection of a player owns that player's
/// <see cref="PingTracker"/>, so a roster asks the registry and gets the live session's value or nothing.
/// </summary>
public sealed class ConnectionRegistry : IPingSource
{
    /// <summary>
    /// Upper bound for delivering one broadcast frame to a single peer. A peer that has not read the frame by then is
    /// dropped (its socket aborted) so a stalled client can never hold up every other player's updates.
    /// </summary>
    public static readonly TimeSpan BroadcastTimeout = TimeSpan.FromSeconds(10);

    private readonly ConcurrentDictionary<Guid, PlayerConnection> _connections = new();
    private readonly ConcurrentDictionary<string, PlayerConnection> _byPlayer = new(StringComparer.Ordinal);
    private readonly JsonSerializerOptions _json;
    private readonly ILogger<ConnectionRegistry> _logger;
    private readonly TimeSpan _sendTimeout;

    /// <param name="sendTimeout">
    /// The per-peer bound of every send this registry makes (<see cref="SendTimeout"/>). Null keeps
    /// <see cref="BroadcastTimeout"/>, which is what the server runs with; a test host passes a shorter one so the stall
    /// policy can be watched on real sockets without waiting ten seconds for it.
    /// </param>
    public ConnectionRegistry(
        ILogger<ConnectionRegistry>? logger = null,
        JsonSerializerOptions? jsonOptions = null,
        TimeSpan? sendTimeout = null)
    {
        _logger = logger ?? NullLogger<ConnectionRegistry>.Instance;
        _json = jsonOptions ?? ArenaJson.Options;
        _sendTimeout = sendTimeout is { } bound && bound > TimeSpan.Zero ? bound : BroadcastTimeout;
    }

    public int Count => _connections.Count;

    /// <summary>
    /// How long one peer may take to accept one frame before it is dropped: <see cref="BroadcastTimeout"/> unless the
    /// constructor was given another bound. Every fan-out applies it — <see cref="BroadcastAsync"/>,
    /// <see cref="SendToAllAsync"/>, <see cref="SendDetachedAsync"/> and <see cref="TrySendLatest"/>; a direct reply
    /// through <see cref="SendAsync"/> runs on its caller's token instead, as it always has.
    /// </summary>
    public TimeSpan SendTimeout => _sendTimeout;

    /// <summary>Point-in-time copy of the live connections.</summary>
    public IReadOnlyCollection<PlayerConnection> All => _connections.Values.ToArray();

    /// <summary>Registers a connection. Returns the previous connection of the same player (to be closed with 4409), or null.</summary>
    public PlayerConnection? Register(PlayerConnection connection)
    {
        ArgumentNullException.ThrowIfNull(connection);
        _connections[connection.Id] = connection;

        while (true)
        {
            if (_byPlayer.TryGetValue(connection.PlayerId, out var existing))
            {
                if (ReferenceEquals(existing, connection))
                {
                    return null;
                }

                if (_byPlayer.TryUpdate(connection.PlayerId, connection, existing))
                {
                    return existing;
                }
            }
            else if (_byPlayer.TryAdd(connection.PlayerId, connection))
            {
                return null;
            }
        }
    }

    /// <summary>
    /// Removes a connection. Returns true when the player is now fully offline (no newer connection replaced this one),
    /// which is the caller's cue to remove the player from their battle.
    /// </summary>
    public bool Unregister(PlayerConnection connection)
    {
        ArgumentNullException.ThrowIfNull(connection);
        _connections.TryRemove(new KeyValuePair<Guid, PlayerConnection>(connection.Id, connection));
        var wasCurrent = _byPlayer.TryRemove(new KeyValuePair<string, PlayerConnection>(connection.PlayerId, connection));
        return wasCurrent;
    }

    public bool TryGetByPlayer(string playerId, out PlayerConnection connection)
    {
        if (_byPlayer.TryGetValue(playerId, out var found))
        {
            connection = found;
            return true;
        }

        connection = null!;
        return false;
    }

    /// <summary>
    /// True while <paramref name="connection"/> is its player's current connection: false once a newer one of the same
    /// player has replaced it (it is then being closed with 4409) and once it has been unregistered.
    /// </summary>
    public bool IsCurrent(PlayerConnection connection)
    {
        ArgumentNullException.ThrowIfNull(connection);
        return _byPlayer.TryGetValue(connection.PlayerId, out var current) && ReferenceEquals(current, connection);
    }

    /// <inheritdoc />
    /// <remarks>
    /// A player with no live connection (offline, or between two sockets of a reconnect) has no ping at all: the value
    /// belongs to the session, never to the account. Freshness is the tracker's own monotonic business.
    /// </remarks>
    public int? TryGetPingMs(string playerId)
        => playerId is not null && _byPlayer.TryGetValue(playerId, out var connection)
            ? connection.Ping.GetPingMs()
            : null;

    public byte[] Serialize(string type, object payload)
        => JsonSerializer.SerializeToUtf8Bytes(new WsOutboundEnvelope(type, payload), _json);

    public Task<bool> SendAsync(PlayerConnection connection, string type, object payload, CancellationToken cancellationToken)
        => connection.SendAsync(Serialize(type, payload), cancellationToken);

    /// <summary>
    /// Sends the envelope to every live connection. Failures on individual sockets are logged and ignored; a peer that
    /// does not accept the frame within <see cref="SendTimeout"/> is dropped. Pass <see cref="CancellationToken.None"/>
    /// for state-change broadcasts so the requester disconnecting mid-handler cannot suppress everyone else's update.
    /// </summary>
    public Task BroadcastAsync(string type, object payload, CancellationToken cancellationToken)
        => SendToAllAsync(_connections.Values.ToArray(), Serialize(type, payload), cancellationToken);

    /// <summary>
    /// <see cref="BroadcastAsync"/>'s delivery for a chosen audience and an already serialised frame — what every
    /// in-battle message (<c>battle.shot.fired</c>, <c>battle.damaged</c>, <c>battle.killed</c> …) goes out through.
    /// Every peer gets the frame concurrently and none is skipped, so a healthy peer receives every frame, in the order
    /// the caller sends them; one that has not accepted it within <see cref="SendTimeout"/> — lock wait and write
    /// together — is aborted, so it reconnects and resyncs. That bound is the point: a caller awaits this inside a
    /// sender's receive loop, and without it one client that stops reading would hold that loop (its pings, its poses,
    /// its next shot) for as long as it pleased. Never throws for a socket fault.
    /// </summary>
    public async Task SendToAllAsync(IReadOnlyList<PlayerConnection> targets, byte[] frame, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(targets);
        ArgumentNullException.ThrowIfNull(frame);
        if (targets.Count == 0)
        {
            return;
        }

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(_sendTimeout);

        var tasks = new Task[targets.Count];
        for (var i = 0; i < targets.Count; i++)
        {
            tasks[i] = SendSafeAsync(targets[i], frame, cancellationToken, timeout.Token);
        }

        await Task.WhenAll(tasks).ConfigureAwait(false);
    }

    /// <summary>
    /// Delivers a frame that must not be skipped — a tank's <c>snap</c> (a respawn or first spawn), where
    /// <see cref="TrySendLatest"/> would drop it for a busy peer and the receiver would hold the corpse until the next
    /// keepalive — without the caller waiting for the peer. The write queues behind whatever holds the peer's send lock
    /// (the lock hands itself to waiters in arrival order, so two of these to one peer keep their order, and a
    /// latest-wins frame offered meanwhile is skipped rather than slipped in front) and is bounded like every other send:
    /// a peer that has not accepted it within <see cref="SendTimeout"/> is aborted. The returned task never faults; a
    /// caller may discard it.
    /// </summary>
    public async Task SendDetachedAsync(PlayerConnection connection, byte[] frame)
    {
        ArgumentNullException.ThrowIfNull(connection);
        ArgumentNullException.ThrowIfNull(frame);

        using var timeout = new CancellationTokenSource(_sendTimeout);
        await SendSafeAsync(connection, frame, CancellationToken.None, timeout.Token).ConfigureAwait(false);
    }

    /// <summary>
    /// The latest-wins send of a stream whose every sample is superseded by the next (the tank pose): offers the frame to
    /// one peer without waiting for it. Returns false when the peer was skipped — its send lock is held by another
    /// write, or its connection is closed — and true when the write was started, which is then observed in the
    /// background. The caller never awaits a peer, so a slow one cannot stall the sender's receive loop; a frame dropped
    /// for a busy peer is correct, the next state replaces it. The stall policy is <see cref="BroadcastAsync"/>'s: a
    /// peer that has not accepted the frame within <paramref name="timeout"/> (default <see cref="SendTimeout"/>)
    /// is aborted, so it reconnects and resyncs instead of holding its own connection hostage.
    /// </summary>
    public bool TrySendLatest(PlayerConnection connection, byte[] frame, TimeSpan? timeout = null)
    {
        ArgumentNullException.ThrowIfNull(connection);
        ArgumentNullException.ThrowIfNull(frame);

        var limit = timeout ?? _sendTimeout;
        var write = connection.TryBeginSend(frame, limit);
        if (write is null)
        {
            return false;
        }

        // Perf pass S4: most writes are over before TryBeginSend returns (the socket took the frame at once); those are
        // judged here, without an observer per peer per pose. The rest are observed in the background, as before.
        if (write.IsCompletedSuccessfully)
        {
            try
            {
                OnLatestSendEnded(connection, write.Result, limit);
            }
            catch (Exception ex)
            {
                _logger.LogDebug(ex, "Latest-wins send to {PlayerId} failed", connection.PlayerId);
            }
        }
        else
        {
            _ = ObserveLatestSendAsync(connection, write, limit);
        }

        return true;
    }

    private async Task ObserveLatestSendAsync(PlayerConnection connection, Task<FrameSendOutcome> write, TimeSpan timeout)
    {
        try
        {
            OnLatestSendEnded(connection, await write.ConfigureAwait(false), timeout);
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Latest-wins send to {PlayerId} failed", connection.PlayerId);
        }
    }

    /// <summary>The stall policy of the latest-wins send: a peer that did not take the frame within the bound is dropped.</summary>
    private void OnLatestSendEnded(PlayerConnection connection, FrameSendOutcome outcome, TimeSpan timeout)
    {
        if (outcome == FrameSendOutcome.TimedOut)
        {
            _logger.LogWarning(
                "Latest-wins send to {PlayerId} [{ConnectionId}] timed out after {Timeout}; dropping the connection",
                connection.PlayerId, connection.Id, timeout);
            connection.Abort();
        }
    }

    /// <summary>Graceful shutdown: close every socket with the given code and stop their loops.</summary>
    public async Task CloseAllAsync(int closeCode, string description, CancellationToken cancellationToken)
    {
        var targets = _connections.Values.ToArray();
        var tasks = new Task[targets.Length];
        for (var i = 0; i < targets.Length; i++)
        {
            tasks[i] = CloseSafeAsync(targets[i], closeCode, description, cancellationToken);
        }

        await Task.WhenAll(tasks).ConfigureAwait(false);
    }

    private async Task SendSafeAsync(
        PlayerConnection connection,
        byte[] bytes,
        CancellationToken callerToken,
        CancellationToken sendToken)
    {
        try
        {
            await connection.SendAsync(bytes, sendToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!callerToken.IsCancellationRequested)
        {
            // Only the per-broadcast timeout can have fired: this peer stopped reading. Drop it so it reconnects and resyncs.
            _logger.LogWarning(
                "Broadcast to {PlayerId} [{ConnectionId}] timed out after {Timeout}; dropping the connection",
                connection.PlayerId, connection.Id, _sendTimeout);
            connection.Abort();
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Send to {PlayerId} failed", connection.PlayerId);
        }
    }

    private async Task CloseSafeAsync(PlayerConnection connection, int closeCode, string description, CancellationToken cancellationToken)
    {
        try
        {
            await connection.CloseAsync(closeCode, description, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Close of {PlayerId} failed", connection.PlayerId);
        }
        finally
        {
            connection.RequestStop(TimeSpan.FromSeconds(2));
        }
    }
}
