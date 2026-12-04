using System.Collections.Concurrent;
using Arena.Server.Options;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// BATTLE_HUD_SPEC.md §3 → ping bookkeeping of one session: ids, the rolling window, acks that arrive late, out of
/// order, twice or for an id that was never sent, a session that never answers and one that goes stale. The tracker
/// reads its clock from the <see cref="FakeTimeProvider"/> below — which drives the monotonic reading as well as the
/// wall clock — so every case here is deterministic.
/// </summary>
public sealed class PingTrackerTests
{
    private static readonly DateTime Start = FakeTimeProvider.DefaultStart.UtcDateTime;

    private static readonly TimeSpan Stale = TimeSpan.FromSeconds(15);

    private readonly FakeTimeProvider _clock = new();

    [Fact]
    public void NewTracker_HasNoPing()
    {
        var tracker = NewTracker();

        Assert.Null(tracker.GetPingMs());
        Assert.True(tracker.IsStale());
        Assert.Equal(0, tracker.SampleCount);
        Assert.Equal(0, tracker.OutstandingCount);
        Assert.Null(tracker.LastSampleAtUtc);
    }

    [Fact]
    public void BeginHeartbeat_NumbersEveryProbeAndCountsItAsOutstanding()
    {
        var tracker = NewTracker();

        Assert.Equal(1, tracker.BeginHeartbeat());
        _clock.AdvanceSeconds(3);
        Assert.Equal(2, tracker.BeginHeartbeat());
        _clock.AdvanceSeconds(3);
        Assert.Equal(3, tracker.BeginHeartbeat());

        Assert.Equal(3, tracker.OutstandingCount);
        Assert.Null(tracker.GetPingMs()); // sent is not measured
    }

    [Fact]
    public void Ack_MeasuresTheRoundTripAndClearsTheOutstandingProbe()
    {
        var tracker = NewTracker();
        var id = tracker.BeginHeartbeat();
        _clock.AdvanceMilliseconds(42);

        Assert.True(tracker.TryCompleteHeartbeat(id));

        Assert.Equal(42, tracker.GetPingMs());
        Assert.Equal(1, tracker.SampleCount);
        Assert.Equal(0, tracker.OutstandingCount);
        Assert.Equal(Start.AddMilliseconds(42), tracker.LastSampleAtUtc);
    }

    [Fact]
    public void Ping_IsTheMeanOfTheWindow_NotTheNewestSample()
    {
        var tracker = NewTracker();

        // 20, 20, 20, 20 ms, then one 500 ms spike: a single bad round trip must not double the published value.
        foreach (var rtt in new[] { 20, 20, 20, 20 })
        {
            Measure(tracker, rtt);
        }

        Assert.Equal(20, tracker.GetPingMs());

        Measure(tracker, 500);

        Assert.Equal(116, tracker.GetPingMs()); // (20 + 20 + 20 + 20 + 500) / 5
    }

    [Fact]
    public void Window_KeepsOnlyTheNewestFiveSamples()
    {
        var tracker = NewTracker();

        foreach (var rtt in new[] { 900, 900, 900, 10, 10, 10, 10, 10 })
        {
            Measure(tracker, rtt);
        }

        Assert.Equal(PingTracker.SampleWindow, tracker.SampleCount);
        Assert.Equal(10, tracker.GetPingMs()); // the three 900 ms samples have rolled out
    }

    [Fact]
    public void Ack_OfAnOlderProbe_IsMatchedAndDropsTheProbesItOvertook()
    {
        var tracker = NewTracker();
        var first = tracker.BeginHeartbeat();
        _clock.AdvanceSeconds(3);
        var second = tracker.BeginHeartbeat();
        _clock.AdvanceMilliseconds(50);

        // The client answers the second probe; the first can never be matched afterwards.
        Assert.True(tracker.TryCompleteHeartbeat(second));
        Assert.False(tracker.TryCompleteHeartbeat(first));

        Assert.Equal(50, tracker.GetPingMs());
        Assert.Equal(0, tracker.OutstandingCount);

        // The next probe is measured normally: dropping the overtaken ones cost nothing.
        _clock.AdvanceSeconds(3);
        var third = tracker.BeginHeartbeat();
        Assert.Equal(1, tracker.OutstandingCount);
        _clock.AdvanceMilliseconds(10);
        Assert.True(tracker.TryCompleteHeartbeat(third));
    }

    [Fact]
    public void Ack_Repeated_OrUnknown_ChangesNothing()
    {
        var tracker = NewTracker();
        var id = tracker.BeginHeartbeat();
        _clock.AdvanceMilliseconds(30);
        Assert.True(tracker.TryCompleteHeartbeat(id));

        _clock.AdvanceMilliseconds(10);
        Assert.False(tracker.TryCompleteHeartbeat(id));    // duplicate
        Assert.False(tracker.TryCompleteHeartbeat(4242));  // never sent
        Assert.False(tracker.TryCompleteHeartbeat(0));     // nonsense id

        Assert.Equal(1, tracker.SampleCount);
        Assert.Equal(30, tracker.GetPingMs());
    }

    [Fact]
    public void Ack_OfAnIdTheServerNeverSent_LeavesEveryOutstandingProbeInPlace()
    {
        // The wire is untrusted: a buggy (or hostile) client can ack any integer. An id above the newest probe matches
        // nothing, so it must change nothing — draining the queue for it would silence a healthy player's ping, because
        // the genuine acks that follow would find no probe left to match.
        var tracker = NewTracker();
        var first = tracker.BeginHeartbeat();
        var second = tracker.BeginHeartbeat();

        Assert.False(tracker.TryCompleteHeartbeat(int.MaxValue));
        Assert.False(tracker.TryCompleteHeartbeat(second + 1));

        Assert.Equal(2, tracker.OutstandingCount);
        Assert.Null(tracker.GetPingMs());

        // Both real acks still land, and both are measured.
        _clock.AdvanceMilliseconds(20);
        Assert.True(tracker.TryCompleteHeartbeat(first));
        Assert.True(tracker.TryCompleteHeartbeat(second));

        Assert.Equal(2, tracker.SampleCount);
        Assert.Equal(0, tracker.OutstandingCount);
        Assert.Equal(20, tracker.GetPingMs());
    }

    [Fact]
    public void ClockStep_BetweenProbeAndAck_ChangesNeitherTheSampleNorTheFreshness()
    {
        // Host clock steps are routine on a long-running server. Every duration here is monotonic, so an NTP correction
        // moves nothing but LastSampleAtUtc.
        var tracker = NewTracker();
        var id = tracker.BeginHeartbeat();
        _clock.AdvanceMilliseconds(20);
        _clock.StepWallClock(TimeSpan.FromSeconds(4));

        Assert.True(tracker.TryCompleteHeartbeat(id));
        Assert.Equal(20, tracker.GetPingMs()); // not 4 020
        Assert.False(tracker.IsStale());

        // The step really did happen — LastSampleAtUtc is the one wall-clock value here and it carries it.
        Assert.Equal(Start.AddMilliseconds(20).AddSeconds(4), tracker.LastSampleAtUtc);

        // A backward step of more than the stale window cannot revive a session that really did go silent…
        _clock.AdvanceSeconds(20);
        _clock.StepWallClock(TimeSpan.FromSeconds(-40));
        Assert.Null(tracker.GetPingMs());
        Assert.True(tracker.IsStale());

        // …and it cannot forge a 0 ms round trip either.
        var revived = tracker.BeginHeartbeat();
        _clock.AdvanceMilliseconds(35);
        _clock.StepWallClock(TimeSpan.FromSeconds(-4));
        Assert.True(tracker.TryCompleteHeartbeat(revived));
        Assert.Equal(35, tracker.GetPingMs());
        Assert.Equal(1, tracker.SampleCount); // the window started over after the silence
    }

    [Fact]
    public void Outstanding_NeverGrowsBeyondTheCap_ForAClientThatNeverAnswers()
    {
        var tracker = NewTracker();
        var ids = new List<int>();

        for (var i = 0; i < 50; i++)
        {
            if (i > 0)
            {
                _clock.AdvanceSeconds(3);
            }

            ids.Add(tracker.BeginHeartbeat());
        }

        Assert.Equal(PingTracker.MaxOutstanding, tracker.OutstandingCount);
        Assert.Null(tracker.GetPingMs());                       // never answered: no ping at all
        Assert.False(tracker.TryCompleteHeartbeat(ids[0]));     // the first probe is long gone

        _clock.AdvanceMilliseconds(25);
        Assert.True(tracker.TryCompleteHeartbeat(ids[^1]));
        Assert.Equal(25, tracker.GetPingMs());
    }

    [Fact]
    public void StaleSession_StopsPublishingTheLastKnownValue()
    {
        var tracker = NewTracker();
        Measure(tracker, 40);

        _clock.AdvanceSeconds(14);
        Assert.Equal(40, tracker.GetPingMs());   // still fresh
        Assert.False(tracker.IsStale());

        _clock.AdvanceSeconds(1);
        Assert.Null(tracker.GetPingMs());        // exactly at the window: gone
        _clock.AdvanceSeconds(45);
        Assert.True(tracker.IsStale());

        // One answer makes the session current again, and the window starts over: the 40 ms from before the silence
        // describes a different situation and must not be averaged into the value shown after it.
        Measure(tracker, 60);
        Assert.Equal(60, tracker.GetPingMs());
        Assert.Equal(1, tracker.SampleCount);
    }

    [Fact]
    public void StaleWindow_DefaultsAndClamps_FromRealtimeOptions()
    {
        Assert.Equal(TimeSpan.FromSeconds(3), new RealtimeOptions().HeartbeatInterval);
        Assert.Equal(TimeSpan.FromSeconds(15), new RealtimeOptions().PingStaleWindow);

        // Out-of-range configuration degrades instead of breaking the heartbeat.
        Assert.Equal(TimeSpan.FromSeconds(1), new RealtimeOptions { HeartbeatSeconds = 0 }.HeartbeatInterval);
        Assert.Equal(TimeSpan.FromSeconds(60), new RealtimeOptions { HeartbeatSeconds = 999 }.HeartbeatInterval);

        // A stale window shorter than two intervals would blank a healthy player's ping after one missed beat.
        Assert.Equal(TimeSpan.FromSeconds(6), new RealtimeOptions { PingStaleSeconds = 1 }.PingStaleWindow);
        Assert.Equal(TimeSpan.FromSeconds(20), new RealtimeOptions { HeartbeatSeconds = 10, PingStaleSeconds = 5 }.PingStaleWindow);

        // A tracker built without a window falls back to the documented default.
        Assert.Equal(PingTracker.DefaultStaleAfter, new PingTracker().StaleAfter);
        Assert.Equal(PingTracker.DefaultStaleAfter, new PingTracker(TimeSpan.Zero).StaleAfter);
    }

    [Fact]
    public async Task ConcurrentProbesAndAcks_StayWithinTheDocumentedBounds()
    {
        // The background sender produces probes while the receive loop consumes acks: both paths hit the same tracker.
        // How many acks find their probe depends on the interleaving; what must hold is that no id is ever handed out
        // twice and that neither queue grows past its cap. The real clock is used here on purpose — the fake one is not
        // thread-safe, and this test measures locking, not durations.
        const int workers = 8;
        const int probesPerWorker = 200;
        var tracker = new PingTracker(TimeSpan.FromHours(1));
        var uniqueIds = new ConcurrentDictionary<int, byte>();
        var acked = 0;

        await Task.WhenAll(Enumerable.Range(0, workers).Select(_ => Task.Run(() =>
        {
            for (var i = 0; i < probesPerWorker; i++)
            {
                var id = tracker.BeginHeartbeat();
                Assert.True(uniqueIds.TryAdd(id, 0), "every probe must get its own id");
                if (tracker.TryCompleteHeartbeat(id))
                {
                    Interlocked.Increment(ref acked);
                }
            }
        })));

        Assert.Equal(workers * probesPerWorker, uniqueIds.Count);
        Assert.InRange(acked, 0, workers * probesPerWorker);
        Assert.InRange(tracker.OutstandingCount, 0, PingTracker.MaxOutstanding);
        Assert.InRange(tracker.SampleCount, 0, PingTracker.SampleWindow);
        Assert.InRange(tracker.GetPingMs() ?? 0, 0, 5_000);
    }

    private PingTracker NewTracker() => new(Stale, _clock);

    /// <summary>Sends a probe now, answers it <paramref name="rttMs"/> later and leaves the clock at that instant.</summary>
    private void Measure(PingTracker tracker, int rttMs)
    {
        var id = tracker.BeginHeartbeat();
        _clock.AdvanceMilliseconds(rttMs);
        Assert.True(tracker.TryCompleteHeartbeat(id));
    }
}
