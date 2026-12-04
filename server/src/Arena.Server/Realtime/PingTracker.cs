namespace Arena.Server.Realtime;

/// <summary>
/// Round-trip bookkeeping of <em>one session</em> (BATTLE_HUD_SPEC.md §3). <see cref="HeartbeatService"/> calls
/// <see cref="BeginHeartbeat"/> before each <c>heartbeat</c> frame, <see cref="WebSocketHub"/> calls
/// <see cref="TryCompleteHeartbeat"/> when the client answers, and the battle roster reads <see cref="GetPingMs"/>.
/// <para>
/// The published value is the mean of the last <see cref="SampleWindow"/> round trips, not the newest one, so a single
/// spiky sample cannot make the scoreboard jump. A session that stops answering reports <c>null</c> once its newest
/// sample is older than <see cref="StaleAfter"/> — a frozen number would be worse than none — and a reconnect starts
/// from scratch because the new connection carries a new tracker.
/// </para>
/// <para>
/// Every duration here is measured with <see cref="TimeProvider.GetTimestamp"/>, the monotonic clock, never with the
/// wall clock. A host clock step is routine on a long-running server, and with wall-clock arithmetic an NTP correction
/// of +4 s landing between a probe and its ack would be recorded as a 4 000 ms round trip and drag the mean for the
/// next five rounds, a −4 s one would publish a flattering 0 ms nobody measured, and a backward step larger than
/// <see cref="StaleAfter"/> would make a long-dead session look fresh. <see cref="LastSampleAtUtc"/> is the only
/// wall-clock value in this class and nothing is computed from it.
/// </para>
/// Every member is thread-safe: heartbeats are produced by the background sender while acks arrive on the receive loop.
/// </summary>
public sealed class PingTracker
{
    /// <summary>Round trips averaged into the published value.</summary>
    public const int SampleWindow = 5;

    /// <summary>
    /// Unanswered heartbeats remembered at once. An ack for an older one is ignored (the reply took longer than four
    /// intervals, so the sample would be meaningless anyway), and the queue can never grow for a silent client.
    /// </summary>
    public const int MaxOutstanding = 4;

    /// <summary>Fallback stale window when no <c>Realtime</c> configuration is passed in.</summary>
    public static readonly TimeSpan DefaultStaleAfter = TimeSpan.FromSeconds(15);

    private readonly object _gate = new();
    private readonly Queue<Outstanding> _outstanding = new();
    private readonly Queue<int> _samples = new();
    private readonly TimeProvider _timeProvider;

    private int _nextId;
    private long _lastSampleTimestamp;
    private DateTime _lastSampleAtUtc;

    public PingTracker(TimeSpan? staleAfter = null, TimeProvider? timeProvider = null)
    {
        var window = staleAfter ?? DefaultStaleAfter;
        StaleAfter = window > TimeSpan.Zero ? window : DefaultStaleAfter;
        _timeProvider = timeProvider ?? TimeProvider.System;
    }

    /// <summary>A session whose newest sample is at least this old publishes no ping.</summary>
    public TimeSpan StaleAfter { get; }

    /// <summary>Heartbeats sent and not yet answered (capped at <see cref="MaxOutstanding"/>).</summary>
    public int OutstandingCount
    {
        get
        {
            lock (_gate)
            {
                return _outstanding.Count;
            }
        }
    }

    /// <summary>Round trips currently in the rolling window (0..<see cref="SampleWindow"/>).</summary>
    public int SampleCount
    {
        get
        {
            lock (_gate)
            {
                return _samples.Count;
            }
        }
    }

    /// <summary>
    /// Wall-clock instant of the newest round trip, or null while none was ever completed. Diagnostics only: freshness
    /// and the samples themselves are measured monotonically, so a clock step moves this value and nothing else.
    /// </summary>
    public DateTime? LastSampleAtUtc
    {
        get
        {
            lock (_gate)
            {
                return _samples.Count == 0 ? null : _lastSampleAtUtc;
            }
        }
    }

    /// <summary>Records a heartbeat as sent now and returns the id the client must echo.</summary>
    public int BeginHeartbeat()
    {
        lock (_gate)
        {
            _nextId = _nextId == int.MaxValue ? 1 : _nextId + 1;
            _outstanding.Enqueue(new Outstanding(_nextId, _timeProvider.GetTimestamp()));
            while (_outstanding.Count > MaxOutstanding)
            {
                _outstanding.Dequeue();
            }

            return _nextId;
        }
    }

    /// <summary>
    /// Closes the round trip of <paramref name="id"/>. Returns false for an ack that matches no outstanding heartbeat
    /// (a duplicate, one already overtaken, or an id the server never sent); nothing is recorded in that case.
    /// </summary>
    public bool TryCompleteHeartbeat(int id)
    {
        lock (_gate)
        {
            if (id <= 0 || id > _nextId)
            {
                // An id this session never handed out — this is untrusted wire input, so a client can send any
                // integer. It matches nothing, and it must leave the queue exactly as it is: walking the queue for it
                // would dequeue every outstanding probe on the way out, and the genuine acks that follow would then
                // find nothing to match. The session would answer every heartbeat and still publish no ping at all.
                return false;
            }

            var nowTimestamp = _timeProvider.GetTimestamp();
            while (_outstanding.Count > 0)
            {
                var head = _outstanding.Peek();
                if (head.Id > id)
                {
                    return false; // ack for something already consumed
                }

                _outstanding.Dequeue();
                if (head.Id != id)
                {
                    continue; // an older heartbeat this ack overtakes: drop it, it can never be matched again
                }

                AddSample(Elapsed(head.SentTimestamp, nowTimestamp), nowTimestamp);
                return true;
            }

            return false;
        }
    }

    /// <summary>
    /// Rolling round-trip time in milliseconds, or null when this session has no fresh measurement (never answered,
    /// or silent for at least <see cref="StaleAfter"/>).
    /// </summary>
    public int? GetPingMs()
    {
        lock (_gate)
        {
            if (_samples.Count == 0 || _timeProvider.GetElapsedTime(_lastSampleTimestamp) >= StaleAfter)
            {
                return null;
            }

            long total = 0;
            foreach (var sample in _samples)
            {
                total += sample;
            }

            return (int)Math.Round((double)total / _samples.Count, MidpointRounding.AwayFromZero);
        }
    }

    /// <summary>True when <see cref="GetPingMs"/> would publish nothing right now.</summary>
    public bool IsStale() => GetPingMs() is null;

    private void AddSample(int milliseconds, long nowTimestamp)
    {
        // A session that went silent long enough to be reported as unknown starts a fresh window: averaging the first
        // answer after the gap with round trips from before it would publish a number that describes neither.
        if (_samples.Count > 0 && _timeProvider.GetElapsedTime(_lastSampleTimestamp, nowTimestamp) >= StaleAfter)
        {
            _samples.Clear();
        }

        _samples.Enqueue(milliseconds);
        while (_samples.Count > SampleWindow)
        {
            _samples.Dequeue();
        }

        _lastSampleTimestamp = nowTimestamp;
        _lastSampleAtUtc = _timeProvider.GetUtcNow().UtcDateTime;
    }

    /// <summary>Elapsed milliseconds between two monotonic readings, floored at 0 and capped so nothing overflows.</summary>
    private int Elapsed(long sentTimestamp, long nowTimestamp)
    {
        var elapsed = _timeProvider.GetElapsedTime(sentTimestamp, nowTimestamp).TotalMilliseconds;
        if (double.IsNaN(elapsed) || elapsed <= 0)
        {
            return 0;
        }

        return elapsed >= int.MaxValue ? int.MaxValue : (int)elapsed;
    }

    private readonly record struct Outstanding(int Id, long SentTimestamp);
}
