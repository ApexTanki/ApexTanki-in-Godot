namespace Arena.Server.Realtime;

/// <summary>
/// The frames-per-second budget of one WebSocket connection: a token bucket, refilled at a steady rate up to a burst. The
/// hub meters only chat and tank poses by themselves; every other frame costs a handler (some of them a database read or a
/// rebuild of the whole battle list, or a broadcast to every member of a battle), so a client that sends them without end
/// is an amplifier. An honest client sends well under 60 frames a second, poses included.
/// <para>
/// A frame beyond the budget is dropped unanswered. A connection that keeps the bucket drained for the abuse window is
/// closed (<see cref="Verdict.Abusive"/>): a client that is merely bursty refills within a moment and never gets there.
/// One instance belongs to one connection's receive loop and is not thread-safe.
/// </para>
/// </summary>
internal sealed class InboundBudget
{
    public enum Verdict
    {
        /// <summary>Within the budget: handle the frame.</summary>
        Allowed,

        /// <summary>Over the budget: drop the frame.</summary>
        Dropped,

        /// <summary>Over the budget for the whole abuse window: drop the frame and close the connection.</summary>
        Abusive,
    }

    private readonly TimeProvider _time;
    private readonly double _refillPerSecond;
    private readonly double _capacity;
    private readonly TimeSpan _abuseAfter;
    private double _tokens;
    private long _lastRefill;
    private long? _drainedSince;

    public InboundBudget(int framesPerSecond, int burstFrames, int abuseSeconds, TimeProvider time)
    {
        ArgumentNullException.ThrowIfNull(time);
        _time = time;
        _refillPerSecond = Math.Max(1, framesPerSecond);
        _capacity = Math.Max(burstFrames, framesPerSecond);
        _abuseAfter = TimeSpan.FromSeconds(Math.Max(1, abuseSeconds));
        _tokens = _capacity;
        _lastRefill = time.GetTimestamp();
    }

    /// <summary>Spends one frame of the budget at this moment.</summary>
    public Verdict Take()
    {
        var now = _time.GetTimestamp();
        _tokens = Math.Min(_capacity, _tokens + (_time.GetElapsedTime(_lastRefill, now).TotalSeconds * _refillPerSecond));
        _lastRefill = now;

        if (_tokens >= 1.0)
        {
            _tokens -= 1.0;
            if (_tokens > _capacity / 2.0)
            {
                _drainedSince = null;
            }

            return Verdict.Allowed;
        }

        _drainedSince ??= now;
        return _time.GetElapsedTime(_drainedSince.Value, now) >= _abuseAfter ? Verdict.Abusive : Verdict.Dropped;
    }
}
