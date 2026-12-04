using System.Net.WebSockets;
using System.Text;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The latest-wins send the pose stream fans out with (<see cref="PlayerConnection.TryBeginSend"/> and
/// <see cref="ConnectionRegistry.TrySendLatest"/>), driven against a socket the test can stall: a busy peer is skipped
/// without waiting, a healthy one is written to, a stalled one is aborted after the timeout — and the pre-existing
/// <see cref="PlayerConnection.SendAsync"/> still waits for the send lock exactly as before.
/// </summary>
public sealed class NonBlockingSendTests
{
    private static readonly TimeSpan Generous = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan Wait = TimeSpan.FromSeconds(10);

    private static byte[] Frame(string text) => Encoding.UTF8.GetBytes(text);

    private static PlayerConnection Connect(ControllableWebSocket socket)
        => new(socket, "p-1", "Nika", DateTime.UtcNow.AddHours(1));

    // ── PlayerConnection.TryBeginSend ────────────────────────────────────────────

    [Fact]
    public async Task TryBeginSend_OnAnIdleConnection_WritesTheFrame()
    {
        var socket = new ControllableWebSocket();
        using var connection = Connect(socket);

        var write = connection.TryBeginSend(Frame("one"), Generous);

        Assert.NotNull(write);
        Assert.Equal(FrameSendOutcome.Sent, await write.WaitAsync(Wait));
        Assert.Equal(["one"], socket.SentText());
    }

    [Fact]
    public async Task TryBeginSend_WhileAnotherSendHoldsTheLock_ReturnsNullAtOnce_ThenWorksAgainWhenItEnds()
    {
        var socket = new ControllableWebSocket { Stalled = true };
        using var connection = Connect(socket);
        var slow = connection.SendAsync(Frame("slow"), CancellationToken.None); // takes the lock and hangs in the socket

        // The offer is refused on the spot instead of queueing behind the slow write.
        Assert.Null(connection.TryBeginSend(Frame("skipped"), Generous));

        socket.Stalled = false;
        socket.ReleaseStalled();
        Assert.True(await slow.WaitAsync(Wait));

        var after = connection.TryBeginSend(Frame("after"), Generous);
        Assert.NotNull(after);
        Assert.Equal(FrameSendOutcome.Sent, await after.WaitAsync(Wait));
        Assert.Equal(["slow", "after"], socket.SentText()); // "skipped" was never written
    }

    [Fact]
    public async Task TryBeginSend_KeepsTheLockForTheWholeWrite_SoAFrameOfTheSamePeerIsSkippedNotQueued()
    {
        var socket = new ControllableWebSocket { Stalled = true };
        using var connection = Connect(socket);

        var first = connection.TryBeginSend(Frame("first"), Generous);
        Assert.NotNull(first);
        Assert.False(first.IsCompleted);

        Assert.Null(connection.TryBeginSend(Frame("second"), Generous));

        socket.Stalled = false;
        socket.ReleaseStalled();
        Assert.Equal(FrameSendOutcome.Sent, await first.WaitAsync(Wait));
        Assert.NotNull(connection.TryBeginSend(Frame("third"), Generous));
    }

    [Fact]
    public async Task TryBeginSend_WhenThePeerNeverAcceptsTheFrame_EndsWithTimedOut_AndReleasesTheLock()
    {
        var socket = new ControllableWebSocket { Stalled = true };
        using var connection = Connect(socket);

        var write = connection.TryBeginSend(Frame("stuck"), TimeSpan.FromMilliseconds(50));

        Assert.NotNull(write);
        Assert.Equal(FrameSendOutcome.TimedOut, await write.WaitAsync(Wait));

        // A cancelled write aborts a real socket (ManagedWebSocket does), so nothing is ever written to this one again…
        Assert.Equal(WebSocketState.Aborted, socket.State);
        Assert.Null(connection.TryBeginSend(Frame("next"), Generous));

        // …but the lock is not left held by a write that is over.
        Assert.Equal(1, SendLockOf(connection).CurrentCount);
    }

    [Fact]
    public async Task TryBeginSend_WhenTheSocketFaults_ReportsFailed_AndReleasesTheLock()
    {
        var socket = new ControllableWebSocket { FailWith = new WebSocketException("gone") };
        using var connection = Connect(socket);

        var write = connection.TryBeginSend(Frame("x"), Generous);

        Assert.NotNull(write);
        Assert.Equal(FrameSendOutcome.Failed, await write.WaitAsync(Wait));

        socket.FailWith = null;
        Assert.NotNull(connection.TryBeginSend(Frame("y"), Generous));
    }

    [Theory]
    [InlineData(WebSocketState.CloseSent)]
    [InlineData(WebSocketState.CloseReceived)]
    [InlineData(WebSocketState.Closed)]
    [InlineData(WebSocketState.Aborted)]
    public void TryBeginSend_OnAConnectionThatIsNotOpen_ReturnsNull(WebSocketState state)
    {
        var socket = new ControllableWebSocket(state);
        using var connection = Connect(socket);

        Assert.Null(connection.TryBeginSend(Frame("x"), Generous));
        Assert.Empty(socket.SentText());
    }

    [Fact]
    public void TryBeginSend_OnADisposedConnection_ReturnsNull()
    {
        var connection = Connect(new ControllableWebSocket());
        connection.Dispose();

        Assert.Null(connection.TryBeginSend(Frame("x"), Generous));
    }

    [Fact]
    public async Task SendAsync_StillWaitsForTheLockAndKeepsOrder()
    {
        // The existing send is unchanged: it queues behind the writer that holds the lock instead of skipping.
        var socket = new ControllableWebSocket { Stalled = true };
        using var connection = Connect(socket);

        var first = connection.SendAsync(Frame("first"), CancellationToken.None);
        var second = connection.SendAsync(Frame("second"), CancellationToken.None);
        await Task.Delay(50);
        Assert.False(second.IsCompleted);

        socket.Stalled = false; // the first write is already parked in the socket; the second must go through
        socket.ReleaseStalled();
        Assert.True(await first.WaitAsync(Wait));
        Assert.True(await second.WaitAsync(Wait));

        Assert.Equal(["first", "second"], socket.SentText());
    }

    // ── ConnectionRegistry.TrySendLatest ─────────────────────────────────────────

    [Fact]
    public async Task TrySendLatest_DeliversToAnIdlePeer_AndSkipsABusyOne()
    {
        var registry = new ConnectionRegistry();
        var idle = new ControllableWebSocket();
        var busy = new ControllableWebSocket { Stalled = true };
        using var idleConnection = Connect(idle);
        using var busyConnection = Connect(busy);
        var holdsTheLock = busyConnection.SendAsync(Frame("earlier"), CancellationToken.None);

        Assert.True(registry.TrySendLatest(idleConnection, Frame("pose")));
        Assert.False(registry.TrySendLatest(busyConnection, Frame("pose")));

        await idle.WaitForFramesAsync(1, Wait);
        Assert.Equal(["pose"], idle.SentText());

        busy.Stalled = false;
        busy.ReleaseStalled();
        await holdsTheLock.WaitAsync(Wait);
        Assert.Equal(["earlier"], busy.SentText()); // the skipped pose never queued behind it
    }

    [Fact]
    public async Task TrySendLatest_AbortsAPeerThatStopsReading()
    {
        var registry = new ConnectionRegistry();
        var socket = new ControllableWebSocket { Stalled = true };
        using var connection = Connect(socket);

        Assert.True(registry.TrySendLatest(connection, Frame("pose"), TimeSpan.FromMilliseconds(50)));

        // The same policy as BroadcastAsync: a peer that has not accepted the frame in time is dropped.
        await socket.AbortedSignal.WaitAsync(Wait);
        Assert.Equal(WebSocketState.Aborted, socket.State);
        Assert.True(SpinWait.SpinUntil(() => connection.Lifetime.IsCancellationRequested, Wait), "the owning receive loop is told to stop");
    }

    [Fact]
    public async Task TrySendLatest_DoesNotAbortAHealthyPeer()
    {
        var registry = new ConnectionRegistry();
        var socket = new ControllableWebSocket();
        using var connection = Connect(socket);

        Assert.True(registry.TrySendLatest(connection, Frame("pose"), TimeSpan.FromMilliseconds(50)));
        await socket.WaitForFramesAsync(1, Wait);
        await Task.Delay(120); // past the timeout

        Assert.Equal(WebSocketState.Open, socket.State);
        Assert.False(connection.Lifetime.IsCancellationRequested);
    }

    [Fact]
    public void TrySendLatest_ForAClosedPeer_ReturnsFalse()
    {
        var registry = new ConnectionRegistry();
        using var connection = Connect(new ControllableWebSocket(WebSocketState.Closed));

        Assert.False(registry.TrySendLatest(connection, Frame("pose")));
    }

    // ── ConnectionRegistry.SendToAllAsync (every in-battle broadcast) ────────────

    [Fact]
    public async Task SendToAllAsync_DeliversToEveryHealthyPeer_AndAbortsOnlyTheOneThatStopsReading()
    {
        var registry = new ConnectionRegistry(sendTimeout: TimeSpan.FromMilliseconds(100));
        var healthy = new ControllableWebSocket();
        var alsoHealthy = new ControllableWebSocket();
        var stalled = new ControllableWebSocket { Stalled = true };
        using var a = Connect(healthy);
        using var b = Connect(alsoHealthy);
        using var c = Connect(stalled);

        // Bounded: the caller — a sender's receive loop — is held for the timeout at most, never for as long as the
        // stalled peer pleases (the combat broadcast used to await it with no deadline at all).
        var broadcast = registry.SendToAllAsync([a, b, c], Frame("shot.fired"), CancellationToken.None);
        await broadcast.WaitAsync(Wait);

        Assert.Equal(["shot.fired"], healthy.SentText());
        Assert.Equal(["shot.fired"], alsoHealthy.SentText());
        Assert.Equal(WebSocketState.Aborted, stalled.State);
        Assert.True(c.Lifetime.IsCancellationRequested, "the stalled peer's receive loop is told to stop");
        Assert.False(a.Lifetime.IsCancellationRequested);
    }

    [Fact]
    public async Task SendToAllAsync_BoundsTheWaitForAPeerWhoseLockIsHeldByAStalledWrite()
    {
        // The other way a peer that stops reading used to freeze the sender: a pose write already stuck in its socket
        // holds its send lock, and the combat frame waited behind it. The bound covers the lock wait as well.
        var registry = new ConnectionRegistry(sendTimeout: TimeSpan.FromMilliseconds(100));
        var stalled = new ControllableWebSocket { Stalled = true };
        using var peer = Connect(stalled);
        Assert.NotNull(peer.TryBeginSend(Frame("pose"), Generous)); // holds the lock for as long as the socket hangs

        await registry.SendToAllAsync([peer], Frame("shot.fired"), CancellationToken.None).WaitAsync(Wait);

        Assert.True(peer.Lifetime.IsCancellationRequested);
        Assert.Equal(WebSocketState.Aborted, stalled.State);
    }

    [Fact]
    public async Task SendToAllAsync_KeepsEachPeersFramesInTheOrderTheyWereSent()
    {
        var registry = new ConnectionRegistry();
        var socket = new ControllableWebSocket();
        using var peer = Connect(socket);

        foreach (var frame in new[] { "damaged", "healed", "killed" })
        {
            await registry.SendToAllAsync([peer], Frame(frame), CancellationToken.None);
        }

        Assert.Equal(["damaged", "healed", "killed"], socket.SentText());
    }

    // ── ConnectionRegistry.SendDetachedAsync (a snap) ────────────────────────────

    [Fact]
    public async Task SendDetachedAsync_WaitsForABusyPeerInsteadOfSkippingIt_AndKeepsItsPlace()
    {
        var registry = new ConnectionRegistry();
        var socket = new ControllableWebSocket { Stalled = true };
        using var peer = Connect(socket);
        var earlier = peer.SendAsync(Frame("earlier"), CancellationToken.None); // holds the lock

        var snap = registry.SendDetachedAsync(peer, Frame("snap"));
        Assert.False(snap.IsCompleted); // queued behind the lock, the caller not held up by it

        // An ordinary pose offered meanwhile is skipped, not slipped in front of the snap.
        Assert.False(registry.TrySendLatest(peer, Frame("pose")));

        socket.Stalled = false;
        socket.ReleaseStalled();
        await earlier.WaitAsync(Wait);
        await snap.WaitAsync(Wait);

        Assert.Equal(["earlier", "snap"], socket.SentText());
    }

    [Fact]
    public async Task SendDetachedAsync_AbortsAPeerThatStopsReading_AndNeverFaults()
    {
        var registry = new ConnectionRegistry(sendTimeout: TimeSpan.FromMilliseconds(50));
        var socket = new ControllableWebSocket { Stalled = true };
        using var peer = Connect(socket);

        await registry.SendDetachedAsync(peer, Frame("snap")).WaitAsync(Wait);

        Assert.Equal(WebSocketState.Aborted, socket.State);
        Assert.True(peer.Lifetime.IsCancellationRequested);
    }

    // ── ConnectionRegistry: the timeout and the current connection ──────────────

    [Fact]
    public void SendTimeout_IsTheBroadcastTimeoutUnlessTheHostSetsOne()
    {
        Assert.Equal(ConnectionRegistry.BroadcastTimeout, new ConnectionRegistry().SendTimeout);
        Assert.Equal(TimeSpan.FromSeconds(1), new ConnectionRegistry(sendTimeout: TimeSpan.FromSeconds(1)).SendTimeout);
        Assert.Equal(ConnectionRegistry.BroadcastTimeout, new ConnectionRegistry(sendTimeout: TimeSpan.Zero).SendTimeout);
    }

    [Fact]
    public void IsCurrent_IsFalseForAConnectionANewerOneOfTheSamePlayerReplaced()
    {
        var registry = new ConnectionRegistry();
        using var first = Connect(new ControllableWebSocket());
        using var second = Connect(new ControllableWebSocket());

        Assert.Null(registry.Register(first));
        Assert.True(registry.IsCurrent(first));

        Assert.Same(first, registry.Register(second));
        Assert.False(registry.IsCurrent(first));
        Assert.True(registry.IsCurrent(second));

        Assert.True(registry.Unregister(second));
        Assert.False(registry.IsCurrent(second));
    }

    private static SemaphoreSlim SendLockOf(PlayerConnection connection)
        => (SemaphoreSlim)typeof(PlayerConnection)
            .GetField("_sendLock", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
            .GetValue(connection)!;

    /// <summary>
    /// A <see cref="WebSocket"/> whose writes the test controls: <see cref="Stalled"/> makes every send hang (until
    /// <see cref="ReleaseStalled"/>, cancellation, or <see cref="Abort"/>), <see cref="FailWith"/> makes it throw.
    /// A write cancelled while it hangs aborts the socket and throws <see cref="OperationCanceledException"/>, exactly
    /// as <c>ManagedWebSocket</c> does — a real socket is never usable again after a cancelled send. Receiving is never
    /// used by these tests.
    /// </summary>
    private sealed class ControllableWebSocket : WebSocket
    {
        private readonly object _lock = new();
        private readonly List<byte[]> _sent = [];
        private readonly List<TaskCompletionSource> _gates = [];
        private readonly TaskCompletionSource _aborted = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private WebSocketState _state;

        public ControllableWebSocket(WebSocketState state = WebSocketState.Open) => _state = state;

        public bool Stalled { get; set; }

        public Exception? FailWith { get; set; }

        public Task AbortedSignal => _aborted.Task;

        public override WebSocketState State => _state;

        public override WebSocketCloseStatus? CloseStatus => null;

        public override string? CloseStatusDescription => null;

        public override string? SubProtocol => null;

        public string[] SentText()
        {
            lock (_lock)
            {
                return _sent.Select(Encoding.UTF8.GetString).ToArray();
            }
        }

        public async Task WaitForFramesAsync(int count, TimeSpan timeout)
        {
            var deadline = DateTime.UtcNow + timeout;
            while (SentText().Length < count)
            {
                Assert.True(DateTime.UtcNow < deadline, $"expected {count} frame(s) within {timeout}");
                await Task.Delay(5);
            }
        }

        public void ReleaseStalled()
        {
            lock (_lock)
            {
                foreach (var gate in _gates)
                {
                    gate.TrySetResult();
                }

                _gates.Clear();
            }
        }

        public override Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType messageType, bool endOfMessage, CancellationToken cancellationToken)
        {
            if (FailWith is { } failure)
            {
                return Task.FromException(failure);
            }

            var frame = buffer.ToArray();
            if (!Stalled)
            {
                lock (_lock)
                {
                    _sent.Add(frame);
                }

                return Task.CompletedTask;
            }

            return StalledSendAsync(frame, cancellationToken);
        }

        private async Task StalledSendAsync(byte[] frame, CancellationToken cancellationToken)
        {
            var gate = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            lock (_lock)
            {
                _gates.Add(gate);
            }

            using (cancellationToken.Register(() =>
                   {
                       // ManagedWebSocket aborts the whole socket when a pending send is cancelled.
                       _state = WebSocketState.Aborted;
                       gate.TrySetCanceled(cancellationToken);
                   }))
            {
                await gate.Task.ConfigureAwait(false);
            }

            lock (_lock)
            {
                _sent.Add(frame);
            }
        }

        public override void Abort()
        {
            _state = WebSocketState.Aborted;
            lock (_lock)
            {
                foreach (var gate in _gates)
                {
                    gate.TrySetException(new WebSocketException("aborted"));
                }

                _gates.Clear();
            }

            _aborted.TrySetResult();
        }

        public override Task CloseAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
        {
            _state = WebSocketState.Closed;
            return Task.CompletedTask;
        }

        public override Task CloseOutputAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
        {
            _state = WebSocketState.CloseSent;
            return Task.CompletedTask;
        }

        public override Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken cancellationToken)
            => throw new NotSupportedException("These tests only write.");

        public override void Dispose()
        {
        }
    }
}
