namespace Arena.Server.Tests.Support;

/// <summary>
/// Deterministic clock for the services that accept a <see cref="TimeProvider"/>
/// (<c>BattleService</c>, <c>ChatService</c>, <c>TokenService</c>, <c>PingTracker</c>). Time only moves when a test
/// calls <see cref="Advance"/>.
/// <para>
/// It drives the monotonic clock too (<see cref="GetTimestamp"/> counts the same ticks as <see cref="GetUtcNow"/>), so
/// code that measures durations the way <c>PingTracker</c> does is just as deterministic here. <see cref="StepWallClock"/>
/// is the one thing that separates them: it moves the wall clock alone, which is what an NTP correction does to a real
/// host and what nothing measuring a duration may notice.
/// </para>
/// </summary>
internal sealed class FakeTimeProvider : TimeProvider
{
    public static readonly DateTimeOffset DefaultStart = new(2026, 9, 12, 12, 0, 0, TimeSpan.Zero);

    private DateTimeOffset _utcNow;
    private TimeSpan _wallClockStep;

    public FakeTimeProvider()
        : this(DefaultStart)
    {
    }

    public FakeTimeProvider(DateTimeOffset start)
    {
        _utcNow = start.ToUniversalTime();
    }

    /// <summary>Current fake instant as a UTC <see cref="DateTime"/> (what the services store in DTOs).</summary>
    public DateTime UtcNow => GetUtcNow().UtcDateTime;

    public override DateTimeOffset GetUtcNow() => _utcNow + _wallClockStep;

    public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;

    /// <summary>One tick per <see cref="TimeSpan"/> tick, so <c>GetElapsedTime</c> returns exactly what was advanced.</summary>
    public override long TimestampFrequency => TimeSpan.TicksPerSecond;

    /// <summary>
    /// The monotonic reading. It follows <see cref="Advance"/> and ignores <see cref="StepWallClock"/>, exactly as a
    /// real host's <see cref="System.Diagnostics.Stopwatch"/> ignores a clock correction.
    /// </summary>
    public override long GetTimestamp() => _utcNow.UtcTicks;

    public void Advance(TimeSpan by)
    {
        if (by < TimeSpan.Zero)
        {
            throw new ArgumentOutOfRangeException(nameof(by), "The fake clock only moves forward.");
        }

        _utcNow = _utcNow.Add(by);
    }

    public void AdvanceMilliseconds(int milliseconds) => Advance(TimeSpan.FromMilliseconds(milliseconds));

    public void AdvanceSeconds(int seconds) => Advance(TimeSpan.FromSeconds(seconds));

    /// <summary>
    /// Jumps the wall clock by <paramref name="by"/> (either direction) without moving the monotonic clock — an NTP
    /// correction, a manual clock change, a DST-style step applied to UTC.
    /// </summary>
    public void StepWallClock(TimeSpan by) => _wallClockStep += by;
}
