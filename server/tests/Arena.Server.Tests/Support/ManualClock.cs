namespace Arena.Server.Tests.Support;

/// <summary>
/// A thread-safe clock that only moves when a test calls <see cref="Advance"/> — for a service the shared test server
/// reads from its own background thread (the gold box, whose <c>GoldTicker</c> runs every 100 ms of real time while the
/// test moves the gold clock). Unlike <see cref="FakeTimeProvider"/> it starts at the real "now", so records it stamps
/// read naturally, and its reads never tear.
/// </summary>
public sealed class ManualClock : TimeProvider
{
    private long _utcTicks = DateTimeOffset.UtcNow.UtcTicks;

    public override DateTimeOffset GetUtcNow() => new(Interlocked.Read(ref _utcTicks), TimeSpan.Zero);

    public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;

    public override long TimestampFrequency => TimeSpan.TicksPerSecond;

    public override long GetTimestamp() => Interlocked.Read(ref _utcTicks);

    public void Advance(TimeSpan by)
    {
        if (by < TimeSpan.Zero) throw new ArgumentOutOfRangeException(nameof(by), "The clock only moves forward.");
        Interlocked.Add(ref _utcTicks, by.Ticks);
    }
}
