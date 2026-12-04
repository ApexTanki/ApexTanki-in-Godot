using System.Collections.Concurrent;
using System.Text.Json;
using System.Threading.Channels;
using Arena.Contracts;
using Arena.Server.Bots;

namespace Arena.Server.Tests.Support;

/// <summary>
/// Starts <see cref="FakeBotWorkerLink"/>s instead of Godot processes, so the bot plumbing (the supervisor, the session
/// loop, the hub's tick, the replies) can be tested without the physics worker. Every link it handed out stays in
/// <see cref="Links"/>; <see cref="NextLinkAsync"/> waits for the next one.
/// </summary>
internal sealed class FakeBotWorkerLauncher : IBotWorkerLauncher
{
    private readonly Channel<FakeBotWorkerLink> _started = Channel.CreateUnbounded<FakeBotWorkerLink>();
    private TaskCompletionSource _held = CompletedGate();
    private int _failNext;

    public ConcurrentQueue<FakeBotWorkerLink> Links { get; } = new();

    /// <summary>How many starts were attempted, failed ones included.</summary>
    public int Attempts;

    /// <summary>From now on a start waits (as a slow Godot startup does) until <see cref="ReleaseStarts"/>.</summary>
    public void HoldStarts() => _held = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

    public void ReleaseStarts() => _held.TrySetResult();

    /// <summary>The next <paramref name="count"/> starts fail, as a worker that cannot load its map does.</summary>
    public void FailNextStarts(int count) => Interlocked.Exchange(ref _failNext, count);

    public async Task<IBotWorkerLink> StartAsync(BotWorkerStart start, CancellationToken ct)
    {
        Interlocked.Increment(ref Attempts);
        await _held.Task.WaitAsync(ct);
        if (Interlocked.Decrement(ref _failNext) >= 0) throw new InvalidOperationException("fake worker start failed");
        Interlocked.Exchange(ref _failNext, 0);
        var link = new FakeBotWorkerLink(start);
        Links.Enqueue(link);
        _started.Writer.TryWrite(link);
        return link;
    }

    /// <summary>The next link this launcher starts (one not yet handed to an earlier call).</summary>
    public async Task<FakeBotWorkerLink> NextLinkAsync(CancellationToken ct) => await _started.Reader.ReadAsync(ct);

    private static TaskCompletionSource CompletedGate()
    {
        var gate = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        gate.SetResult();
        return gate;
    }
}

/// <summary>
/// One fake worker: the test plays the worker's side (<see cref="Send"/> a frame, read the server's
/// <see cref="NextReplyAsync"/>), the server reads and writes lines exactly as it does over the real TCP link.
/// </summary>
internal sealed class FakeBotWorkerLink(BotWorkerStart start) : IBotWorkerLink
{
    private readonly Channel<string> _toServer = Channel.CreateUnbounded<string>();
    private readonly Channel<string> _toWorker = Channel.CreateUnbounded<string>();

    public BotWorkerStart Start { get; } = start;

    public bool Disposed { get; private set; }

    /// <summary>What <see cref="IBotWorkerLink.MemoryBytes"/> reports; a test raises it to trip the memory watchdog.</summary>
    public long? Memory { get; set; }

    public long? MemoryBytes => Memory;

    /// <summary>Sends one worker frame (<c>{reports, observations}</c>) to the server.</summary>
    public void Send(object frame) => SendRaw(JsonSerializer.Serialize(frame, ArenaJson.Options));

    /// <summary>Sends one line as is: a test of a worker that writes something that is not a frame.</summary>
    public void SendRaw(string line) => _toServer.Writer.TryWrite(line);

    /// <summary>One empty frame and the server's answer to it: what the real worker does 20 times a second.</summary>
    public async Task<string> TickAsync(CancellationToken ct)
    {
        Send(new { reports = Array.Empty<object>(), observations = Array.Empty<object>() });
        return await NextReplyAsync(ct);
    }

    /// <summary>The next line the server wrote to the worker.</summary>
    public async Task<string> NextReplyAsync(CancellationToken ct) => await _toWorker.Reader.ReadAsync(ct);

    /// <summary>The worker goes away: the server's next read sees the end of the stream.</summary>
    public void Crash() => _toServer.Writer.TryComplete();

    public async Task<string?> ReadLineAsync(CancellationToken ct)
    {
        try
        {
            return await _toServer.Reader.ReadAsync(ct);
        }
        catch (ChannelClosedException)
        {
            return null;
        }
    }

    public async Task WriteLineAsync(string line, CancellationToken ct) => await _toWorker.Writer.WriteAsync(line, ct);

    public void Dispose()
    {
        Disposed = true;
        _toServer.Writer.TryComplete();
        _toWorker.Writer.TryComplete();
    }
}
