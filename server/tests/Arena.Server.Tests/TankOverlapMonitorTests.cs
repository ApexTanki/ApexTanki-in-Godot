using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The overlap monitor's rules (<see cref="TankOverlapMonitor"/>, docs/PROTOCOL.md "battle.tank.separate") on a fake clock:
/// only a pair of ACTIVE tanks with fresh poses, at least 0.25 m deep along a near-horizontal normal (RSC's 3D box test,
/// docs/RSC_PORT_SPEC.md §6.2 R5 — a stack is never hinted), for at least 1 000 ms, is hinted — both owners, with
/// opposite normals, at most every 250 ms, and not once they are apart. All of it ASSUMPTION (the reference server has no
/// such logic); these tests pin the numbers the protocol documents.
/// </summary>
public sealed class TankOverlapMonitorTests
{
    private const string Battle = "b-overlap";
    private static readonly HullGeometry.HullBox Hunter = HullGeometry.Of("hunter");

    private readonly FakeTimeProvider _clock = new();
    private readonly TankOverlapMonitor _monitor;

    public TankOverlapMonitorTests()
    {
        _monitor = new TankOverlapMonitor(_clock);
    }

    [Fact]
    public void APairShallowerThanTheMinimum_IsNeverHinted()
    {
        // Side by side 3.10 m apart: 0.20 m of overlap.
        var entries = Pair(3.10);
        for (var step = 0; step < 50; step++)
        {
            Assert.Empty(_monitor.Observe(Battle, entries).Hints);
            _clock.AdvanceMilliseconds(100);
        }

        Assert.Equal(0, _monitor.Count);
    }

    [Fact]
    public void ADeepPair_IsHintedOnlyOnceItHasLastedASecond_BothOwners_OppositeNormals()
    {
        // Side by side 2.80 m apart: 0.50 m of overlap, "p-a" at the origin, "p-b" on +X.
        var entries = Pair(2.80);
        Assert.Empty(_monitor.Observe(Battle, entries).Hints);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs - 100);
        Assert.Empty(_monitor.Observe(Battle, entries).Hints);

        _clock.AdvanceMilliseconds(100);
        var hints = _monitor.Observe(Battle, entries).Hints;

        Assert.Equal(2, hints.Count);
        var toA = Assert.Single(hints, h => h.ReceiverId == "p-a");
        var toB = Assert.Single(hints, h => h.ReceiverId == "p-b");
        Assert.Equal("p-b", toA.OtherId);
        Assert.Equal("p-a", toB.OtherId);
        Assert.Equal(-1.0, toA.NormalX, 6);
        Assert.Equal(1.0, toB.NormalX, 6);
        Assert.Equal(0.50, toA.Depth, 4);
        Assert.Equal(toA.Depth, toB.Depth);
        Assert.Equal(3, toA.ReceiverIncarnation);
        Assert.Equal(5, toB.ReceiverIncarnation);
    }

    [Fact]
    public void AHintRepeats_AtMostEveryQuarterSecond_WhileTheOverlapLasts()
    {
        var entries = Pair(2.80);
        _monitor.Observe(Battle, entries);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);
        Assert.Equal(2, _monitor.Observe(Battle, entries).Hints.Count);

        _clock.AdvanceMilliseconds(100);
        Assert.Empty(_monitor.Observe(Battle, entries).Hints);
        _clock.AdvanceMilliseconds(100);
        Assert.Empty(_monitor.Observe(Battle, entries).Hints);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.HintIntervalMs - 200);
        Assert.Equal(2, _monitor.Observe(Battle, entries).Hints.Count);
    }

    [Fact]
    public void APairThatSeparates_IsForgotten_AndStartsItsSecondAgainIfItOverlapsOnceMore()
    {
        var embedded = Pair(2.80);
        _monitor.Observe(Battle, embedded);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);
        Assert.NotEmpty(_monitor.Observe(Battle, embedded).Hints);

        _clock.AdvanceMilliseconds(TankOverlapMonitor.HintIntervalMs);
        Assert.Empty(_monitor.Observe(Battle, Pair(10.0)).Hints);
        Assert.Equal(0, _monitor.Count);

        Assert.Empty(_monitor.Observe(Battle, embedded).Hints);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs - 1);
        Assert.Empty(_monitor.Observe(Battle, embedded).Hints);
    }

    [Fact]
    public void OnlyActiveTanksWithFreshPoses_AreJudged()
    {
        var phantom = new[]
        {
            Entry("p-a", 0.0, 3, active: true),
            Entry("p-b", 2.80, 5, active: false),
        };
        var stale = new[]
        {
            Entry("p-a", 0.0, 3, active: true),
            Entry("p-b", 2.80, 5, active: true, poseAgeMs: TankOverlapMonitor.MaxPoseAgeMs + 1),
        };
        foreach (var entries in new[] { phantom, stale })
        {
            _monitor.Observe(Battle, entries);
            _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs * 3);
            Assert.Empty(_monitor.Observe(Battle, entries).Hints);
            Assert.Equal(0, _monitor.Count);
        }

        // A pose exactly at the bound is still fresh.
        var fresh = new[]
        {
            Entry("p-a", 0.0, 3, active: true, poseAgeMs: TankOverlapMonitor.MaxPoseAgeMs),
            Entry("p-b", 2.80, 5, active: true),
        };
        _monitor.Observe(Battle, fresh);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);
        Assert.Equal(2, _monitor.Observe(Battle, fresh).Hints.Count);
    }

    [Fact]
    public void ARespawnOfEitherTank_StartsTheSecondAgain()
    {
        _monitor.Observe(Battle, Pair(2.80));
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs - 100);
        var respawned = new[] { Entry("p-a", 0.0, 4, active: true), Entry("p-b", 2.80, 5, active: true) };

        Assert.Empty(_monitor.Observe(Battle, respawned).Hints);
        _clock.AdvanceMilliseconds(200);
        Assert.Empty(_monitor.Observe(Battle, respawned).Hints);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);
        var hint = Assert.Single(_monitor.Observe(Battle, respawned).Hints, h => h.ReceiverId == "p-a");
        Assert.Equal(4, hint.ReceiverIncarnation);
    }

    [Fact]
    public void ThreeTanksPressedTogether_AreThreePairs_SixHints()
    {
        // Each pair overlaps 0.80-0.84 m sideways (two side by side 2.5 m apart, the third nose-to-tail across both) — less
        // than the 1.335 m box is tall, so every least overlap is horizontal.
        var entries = new[]
        {
            Entry("p-a", 0.0, 1, active: true),
            Entry("p-b", 2.5, 1, active: true),
            Entry("p-c", 1.25, 1, active: true, z: 4.4),
        };
        _monitor.Observe(Battle, entries);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);

        var hints = _monitor.Observe(Battle, entries).Hints;

        Assert.Equal(3, _monitor.Count);
        Assert.Equal(6, hints.Count);
        foreach (var player in new[] { "p-a", "p-b", "p-c" })
        {
            Assert.Equal(2, hints.Count(h => h.ReceiverId == player));
        }
    }

    [Fact]
    public void ARiderSunkIntoItsCarrier_IsNeverHinted_HoweverDeep()
    {
        // docs/RSC_PORT_SPEC.md §6.2 R5: a tank riding another whose stored box dips 0.30 m into the carrier's top (deeper
        // than the 0.25 m threshold — a hard landing, or two poses stored a latency apart on a bump) overlaps along the
        // vertical; the owners' own passes separate it upward, and a sideways hint would shove the rider off.
        var top = TankOverlap.BoxHeight(Hunter);
        var entries = new[]
        {
            new OverlapEntry("p-a", 3, TankOverlapTests.Tank(Hunter, 0.0, 0.0, 0.0, 0.0), TimeSpan.FromMilliseconds(50), true),
            new OverlapEntry("p-b", 5, TankOverlapTests.Tank(Hunter, 0.4, top - 0.30, -0.2, 15.0), TimeSpan.FromMilliseconds(50), true),
        };
        for (var step = 0; step < 30; step++)
        {
            Assert.Empty(_monitor.Observe(Battle, entries).Hints);
            _clock.AdvanceMilliseconds(100);
        }

        Assert.Equal(0, _monitor.Count);
    }

    [Fact]
    public void TwoTanksOnOneSpot_AtTheSameLevel_AreHintedSideways_HoweverDeep()
    {
        // Two hunters 1 m apart overlap 2.3 m sideways — more than the 1.335 m box is tall, so RSC's plain minimum would be
        // the up axis. They stand at the same level, not stacked, and the stack gate (TankOverlap.StackAxisMinUp, ASSUMPTION
        // A-23) keeps the sideways axis: exactly the stuck pair the monitor exists for.
        var entries = Pair(1.0);
        _monitor.Observe(Battle, entries);
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);

        var hints = _monitor.Observe(Battle, entries).Hints;

        Assert.Equal(2, hints.Count);
        Assert.All(hints, hint => Assert.Equal(2.3, hint.Depth, 3));
        Assert.All(hints, hint => Assert.Equal(1.0, Math.Abs(hint.NormalX), 6));
    }

    [Fact]
    public void ForgetAndForgetBattle_DropThePairs()
    {
        _monitor.Observe(Battle, Pair(2.80));
        _monitor.Observe("b-other", Pair(2.80));
        Assert.Equal(2, _monitor.Count);

        _monitor.Forget("p-a");
        Assert.Equal(0, _monitor.Count);

        _monitor.Observe(Battle, Pair(2.80));
        _monitor.Observe("b-other", Pair(2.80));
        _monitor.ForgetBattle("b-other");
        Assert.Equal(1, _monitor.CountOf(Battle));
        Assert.Equal(0, _monitor.CountOf("b-other"));

        // A forgotten pair starts its second from scratch.
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);
        _monitor.Forget("p-b");
        Assert.Empty(_monitor.Observe(Battle, Pair(2.80)).Hints);
    }

    [Fact]
    public void BattlesAreIndependent()
    {
        _monitor.Observe(Battle, Pair(2.80));
        _clock.AdvanceMilliseconds(TankOverlapMonitor.PersistMs);

        Assert.Empty(_monitor.Observe("b-other", Pair(2.80)).Hints);
        Assert.Equal(2, _monitor.Observe(Battle, Pair(2.80)).Hints.Count);
    }

    [Fact]
    public void APairEmbeddedFiveSeconds_IsReportedOnceForTheLog()
    {
        var entries = Pair(2.80);
        _monitor.Observe(Battle, entries);
        var reported = 0;
        for (var step = 0; step < 80; step++)
        {
            _clock.AdvanceMilliseconds(100);
            var observation = _monitor.Observe(Battle, entries);
            reported += observation.Persistent.Count;
            if (observation.Persistent.Count > 0)
            {
                var overlap = Assert.Single(observation.Persistent);
                Assert.True(overlap.Duration.TotalMilliseconds >= TankOverlapMonitor.LogPersistMs);
                Assert.Equal(("p-a", "p-b"), (overlap.FirstId, overlap.SecondId));
            }
        }

        Assert.Equal(1, reported);
    }

    /// <summary>"p-a" (incarnation 3) at the origin and "p-b" (incarnation 5) <paramref name="apart"/> metres along +X, both active and fresh.</summary>
    private static OverlapEntry[] Pair(double apart)
        => [Entry("p-a", 0.0, 3, active: true), Entry("p-b", apart, 5, active: true)];

    private static OverlapEntry Entry(string playerId, double x, int incarnation, bool active, int poseAgeMs = 50, double z = 0.0)
        => new(playerId, incarnation, TankOverlapTests.Tank(Hunter, x, 0.0, z, 0.0), TimeSpan.FromMilliseconds(poseAgeMs), active);
}
