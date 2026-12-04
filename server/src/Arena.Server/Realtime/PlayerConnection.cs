using System.Net.WebSockets;

namespace Arena.Server.Realtime;

/// <summary>How the write started by <see cref="PlayerConnection.TryBeginSend"/> ended.</summary>
public enum FrameSendOutcome
{
    /// <summary>The socket accepted the whole frame.</summary>
    Sent,

    /// <summary>The socket faulted or was closed under the write. The owning receive loop notices and cleans up.</summary>
    Failed,

    /// <summary>The peer had not accepted the frame within the timeout: it stopped reading.</summary>
    TimedOut,
}

/// <summary>One authenticated WebSocket. Sends are serialised through <see cref="SendAsync"/> so frames never interleave.</summary>
public sealed class PlayerConnection : IDisposable
{
    /// <summary>Close codes sent by the server (PROTOCOL.md).</summary>
    public const int CloseTokenExpired = 4401;
    public const int CloseReplaced = 4409;
    public const int CloseGoingAway = 1001;

    private static readonly TimeSpan CloseTimeout = TimeSpan.FromSeconds(5);

    private readonly SemaphoreSlim _sendLock = new(1, 1);
    private readonly CancellationTokenSource _lifetime = new();
    private int _disposed;

    public PlayerConnection(
        WebSocket socket,
        string playerId,
        string username,
        DateTime tokenExpiresAtUtc,
        TimeSpan? pingStaleAfter = null,
        TimeProvider? timeProvider = null)
    {
        ArgumentNullException.ThrowIfNull(socket);
        Socket = socket;
        PlayerId = playerId;
        Username = username;
        TokenExpiresAtUtc = tokenExpiresAtUtc;
        ConnectedAtUtc = DateTime.UtcNow;
        // The tracker reads its own clock (monotonic for every duration it measures), so it takes the provider
        // instead of an instant per call.
        Ping = new PingTracker(pingStaleAfter, timeProvider);
    }

    public Guid Id { get; } = Guid.NewGuid();
    public WebSocket Socket { get; }
    public string PlayerId { get; }
    public string Username { get; }
    public DateTime TokenExpiresAtUtc { get; }
    public DateTime ConnectedAtUtc { get; }

    /// <summary>
    /// Heartbeat / round-trip bookkeeping of this session. It lives and dies with the connection, so a reconnect
    /// measures from scratch and a replaced connection takes its samples with it (BATTLE_HUD_SPEC.md §3).
    /// </summary>
    public PingTracker Ping { get; }

    /// <summary>Cancelled when the server decides this connection must end (replaced, shutdown).</summary>
    public CancellationToken Lifetime => _lifetime.Token;

    public bool IsOpen => Socket.State == WebSocketState.Open;

    /// <summary>Sends one text frame. Returns false when the socket is no longer writable; never throws for socket faults.</summary>
    public async Task<bool> SendAsync(ReadOnlyMemory<byte> utf8Json, CancellationToken cancellationToken)
    {
        if (Volatile.Read(ref _disposed) != 0 || !IsOpen)
        {
            return false;
        }

        try
        {
            await _sendLock.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (ObjectDisposedException)
        {
            return false;
        }

        try
        {
            if (!IsOpen)
            {
                return false;
            }

            await Socket.SendAsync(utf8Json, WebSocketMessageType.Text, endOfMessage: true, cancellationToken).ConfigureAwait(false);
            return true;
        }
        catch (WebSocketException)
        {
            return false;
        }
        catch (ObjectDisposedException)
        {
            return false;
        }
        catch (InvalidOperationException)
        {
            return false;
        }
        finally
        {
            ReleaseSendLock();
        }
    }

    /// <summary>
    /// The non-blocking send: takes the send lock only if it is free <em>right now</em> and starts writing the frame on
    /// the lock's behalf, so the caller never waits for this peer — not for another send to finish and not for the write
    /// itself. Returns null when the frame was not taken (the lock is held by another send, the connection is closed or
    /// disposed), which the caller treats as "skip this peer": that is the whole point, a superseded pose is not worth
    /// queueing behind. Otherwise returns the in-flight write. The lock stays held until that write ends, so later
    /// frames to a slow peer are skipped rather than piled up, and per-peer ordering is kept.
    /// <para>
    /// The write is bounded by <paramref name="timeout"/>: a peer that has not accepted the frame by then ends the write
    /// with <see cref="FrameSendOutcome.TimedOut"/> and the lock is released. What to do about such a peer is the
    /// caller's policy — <see cref="ConnectionRegistry.TrySendLatest"/> aborts it the way
    /// <see cref="ConnectionRegistry.BroadcastAsync"/> does. The returned task never faults. The existing
    /// <see cref="SendAsync"/> is untouched: it still waits for the lock.
    /// </para>
    /// </summary>
    public Task<FrameSendOutcome>? TryBeginSend(ReadOnlyMemory<byte> utf8Json, TimeSpan timeout)
    {
        if (Volatile.Read(ref _disposed) != 0 || !IsOpen)
        {
            return null;
        }

        try
        {
            if (!_sendLock.Wait(0))
            {
                return null;
            }
        }
        catch (ObjectDisposedException)
        {
            return null;
        }

        // The lock is ours from here, and WriteHeldAsync is the only thing that releases it.
        if (!IsOpen)
        {
            ReleaseSendLock();
            return null;
        }

        return WriteHeldAsync(utf8Json, timeout);
    }

    private async Task<FrameSendOutcome> WriteHeldAsync(ReadOnlyMemory<byte> utf8Json, TimeSpan timeout)
    {
        CancellationTokenSource? deadline = null;
        try
        {
            deadline = TakeLatestDeadline();
            deadline.CancelAfter(timeout);
            await Socket.SendAsync(utf8Json, WebSocketMessageType.Text, endOfMessage: true, deadline.Token).ConfigureAwait(false);
            return FrameSendOutcome.Sent;
        }
        catch (OperationCanceledException)
        {
            return FrameSendOutcome.TimedOut;
        }
        catch (Exception)
        {
            // Whatever the socket throws (a reset surfaces as WebSocketException, IOException or ObjectDisposedException
            // depending on the transport): the write is over, and nobody awaits this task to be told why.
            return FrameSendOutcome.Failed;
        }
        finally
        {
            KeepLatestDeadline(deadline);
            ReleaseSendLock();
        }
    }

    /// <summary>
    /// The deadline of the latest-wins write, kept from one write to the next (perf pass S4: it was a new
    /// <see cref="CancellationTokenSource"/> and timer per pose per peer — 16 players at 20 Hz is about 4 800 timers a
    /// second created and torn down). Only the holder of the send lock takes it and puts it back, so one write at a time
    /// uses it; the bound itself is unchanged, re-armed with the write's timeout every time.
    /// </summary>
    private CancellationTokenSource? _latestDeadline;

    private CancellationTokenSource TakeLatestDeadline()
        => Interlocked.Exchange(ref _latestDeadline, null) ?? new CancellationTokenSource();

    /// <summary>
    /// Puts the deadline of a finished write back for the next one: disarmed, and only when it never fired
    /// (<see cref="CancellationTokenSource.TryReset"/>) and the connection is still alive; any other is disposed. Never throws.
    /// </summary>
    private void KeepLatestDeadline(CancellationTokenSource? deadline)
    {
        if (deadline is null)
        {
            return;
        }

        try
        {
            if (Volatile.Read(ref _disposed) == 0 && deadline.TryReset())
            {
                Interlocked.Exchange(ref _latestDeadline, deadline)?.Dispose();
                return;
            }
        }
        catch (ObjectDisposedException)
        {
        }

        deadline.Dispose();
    }

    /// <summary>
    /// Runs <paramref name="produceFrames"/> and sends every returned frame while holding the send lock once, so nothing
    /// can be interleaved between producing the frames and writing them (used for the welcome sequence, whose snapshots
    /// must not be overtaken by a concurrent broadcast). Returns false when the socket is no longer writable; in that
    /// case <paramref name="produceFrames"/> may not have been invoked.
    /// </summary>
    public async Task<bool> SendBatchAsync(Func<IReadOnlyList<byte[]>> produceFrames, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(produceFrames);
        if (Volatile.Read(ref _disposed) != 0 || !IsOpen)
        {
            return false;
        }

        try
        {
            await _sendLock.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (ObjectDisposedException)
        {
            return false;
        }

        try
        {
            if (!IsOpen)
            {
                return false;
            }

            var frames = produceFrames();
            foreach (var frame in frames)
            {
                await Socket.SendAsync((ReadOnlyMemory<byte>)frame, WebSocketMessageType.Text, endOfMessage: true, cancellationToken)
                    .ConfigureAwait(false);
            }

            return true;
        }
        catch (WebSocketException)
        {
            return false;
        }
        catch (ObjectDisposedException)
        {
            return false;
        }
        catch (InvalidOperationException)
        {
            return false;
        }
        finally
        {
            ReleaseSendLock();
        }
    }

    /// <summary>
    /// Sends a close frame with the given code and description (bounded by a 5 s timeout). Does not wait for the peer's
    /// close frame; the receive loop observes it. Safe to call multiple times.
    /// </summary>
    public async Task CloseAsync(int closeCode, string description, CancellationToken cancellationToken)
    {
        if (Volatile.Read(ref _disposed) != 0 || Socket.State is not (WebSocketState.Open or WebSocketState.CloseReceived))
        {
            return;
        }

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(CloseTimeout);

        try
        {
            await _sendLock.WaitAsync(timeout.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            return;
        }
        catch (ObjectDisposedException)
        {
            return;
        }

        try
        {
            if (Socket.State is WebSocketState.Open or WebSocketState.CloseReceived)
            {
                await Socket.CloseOutputAsync((WebSocketCloseStatus)closeCode, description, timeout.Token).ConfigureAwait(false);
            }
        }
        catch (WebSocketException)
        {
        }
        catch (ObjectDisposedException)
        {
        }
        catch (InvalidOperationException)
        {
        }
        catch (OperationCanceledException)
        {
        }
        finally
        {
            ReleaseSendLock();
        }
    }

    private void ReleaseSendLock()
    {
        try
        {
            _sendLock.Release();
        }
        catch (ObjectDisposedException)
        {
        }
        catch (SemaphoreFullException)
        {
        }
    }

    /// <summary>
    /// Hard-drops the socket (a peer that stopped reading). The owning receive loop observes the failure and runs the
    /// normal disconnect cleanup, so the player is removed from their battle and can reconnect for a fresh snapshot.
    /// </summary>
    public void Abort()
    {
        if (Volatile.Read(ref _disposed) != 0)
        {
            return;
        }

        try
        {
            Socket.Abort();
        }
        catch (ObjectDisposedException)
        {
        }

        RequestStop(TimeSpan.Zero);
    }

    /// <summary>Requests the owning receive loop to stop (after an optional grace period).</summary>
    public void RequestStop(TimeSpan grace)
    {
        if (Volatile.Read(ref _disposed) != 0)
        {
            return;
        }

        try
        {
            if (grace <= TimeSpan.Zero)
            {
                _lifetime.Cancel();
            }
            else
            {
                _lifetime.CancelAfter(grace);
            }
        }
        catch (ObjectDisposedException)
        {
        }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0)
        {
            return;
        }

        try
        {
            _lifetime.Cancel();
        }
        catch (ObjectDisposedException)
        {
        }

        _lifetime.Dispose();
        _sendLock.Dispose();
        Interlocked.Exchange(ref _latestDeadline, null)?.Dispose();
        Socket.Dispose();
    }
}
