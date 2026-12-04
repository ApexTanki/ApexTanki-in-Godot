using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// <see cref="TankStateService"/> on its own, on a <see cref="FakeTimeProvider"/>: the validation the hub runs before it
/// stores anything, the token bucket, the sequence rule with its <c>snap</c> re-baseline, and what the late-join
/// snapshot and the forget hooks hand back. No sockets: <see cref="MultiplayerRelayTests"/> covers the wire.
/// </summary>
public sealed class TankStateServiceTests
{
    private const string Battle = "battle-1";

    private readonly FakeTimeProvider _clock = new();
    private readonly TankStateService _service;

    public TankStateServiceTests()
    {
        _service = new TankStateService(_clock);
    }

    // ── TryCreate: contract step 1 ───────────────────────────────────────────────

    [Fact]
    public void TryCreate_WithAWellFormedRequest_KeepsEveryValueAndTakesThePlayerIdFromTheCaller()
    {
        var request = TankStateTestData.Request(seq: 9, incarnation: 4, snap: true, sentMs: 5_000);

        Assert.True(TankStateService.TryCreate("p-real", request, out var state));

        Assert.Equal(new BattleTankStatePayload(
            "p-real", 9, 4, true, 5_000,
            request.Position!, request.Rotation!, request.LinearVelocity!, request.AngularVelocity!,
            request.TurretYaw!.Value, request.TurretRate!.Value, request.Throttle!.Value, request.Steer!.Value), state);
    }

    [Fact]
    public void TryCreate_WithANullRequest_IsRefused() => Assert.False(TankStateService.TryCreate("p-1", null, out _));

    public static TheoryData<string> Members => new()
    {
        "seq", "incarnation", "snap", "sentMs", "position", "rotation", "linearVelocity", "angularVelocity",
        "turretYaw", "turretRate", "throttle", "steer",
    };

    [Theory]
    [MemberData(nameof(Members))]
    public void TryCreate_WithAnyMemberMissing_IsRefused(string member)
    {
        var request = TankStateTestData.Request();
        var without = member switch
        {
            "seq" => request with { Seq = null },
            "incarnation" => request with { Incarnation = null },
            "snap" => request with { Snap = null },
            "sentMs" => request with { SentMs = null },
            "position" => request with { Position = null },
            "rotation" => request with { Rotation = null },
            "linearVelocity" => request with { LinearVelocity = null },
            "angularVelocity" => request with { AngularVelocity = null },
            "turretYaw" => request with { TurretYaw = null },
            "turretRate" => request with { TurretRate = null },
            "throttle" => request with { Throttle = null },
            "steer" => request with { Steer = null },
            _ => throw new ArgumentOutOfRangeException(nameof(member)),
        };

        Assert.False(TankStateService.TryCreate("p-1", without, out _));
    }

    [Theory]
    [InlineData(double.NaN)]
    [InlineData(double.PositiveInfinity)]
    [InlineData(double.NegativeInfinity)]
    public void TryCreate_WithANonFiniteNumberAnywhere_IsRefused(double bad)
    {
        var request = TankStateTestData.Request();

        Assert.False(TankStateService.TryCreate("p-1", request with { Position = new Vector3Dto(bad, 0, 0) }, out _));
        Assert.False(TankStateService.TryCreate("p-1", request with { Position = new Vector3Dto(0, 0, bad) }, out _));
        Assert.False(TankStateService.TryCreate("p-1", request with { LinearVelocity = new Vector3Dto(0, bad, 0) }, out _));
        Assert.False(TankStateService.TryCreate("p-1", request with { AngularVelocity = new Vector3Dto(0, 0, bad) }, out _));
        Assert.False(TankStateService.TryCreate("p-1", request with { Rotation = new QuaternionDto(0, 0, 0, bad) }, out _));
        Assert.False(TankStateService.TryCreate("p-1", request with { TurretYaw = bad }, out _));
        Assert.False(TankStateService.TryCreate("p-1", request with { TurretRate = bad }, out _));
    }

    [Theory]
    [InlineData(-1, 0, true)]
    [InlineData(0, 0, true)]
    [InlineData(1, 1, true)]
    [InlineData(2, 0, false)]
    [InlineData(-2, 0, false)]
    [InlineData(0, 2, false)]
    [InlineData(0, -2, false)]
    public void TryCreate_AcceptsThrottleAndSteerOnlyOfMinusOneZeroOrOne(int throttle, int steer, bool accepted)
        => Assert.Equal(accepted, TankStateService.TryCreate(
            "p-1", TankStateTestData.Request() with { Throttle = throttle, Steer = steer }, out _));

    [Theory]
    [InlineData(0.0, 0.0, 0.0, 1.0, true)] // unit
    [InlineData(0.0, 0.0, 0.0, 0.0, false)] // zero
    [InlineData(0.0, 0.0, 0.0, 0.70711, true)] // length² 0.50000 (just inside the lower edge)
    [InlineData(0.0, 0.0, 0.0, 0.7, false)] // length² 0.49
    [InlineData(0.0, 0.0, 0.0, 1.41421356, true)] // length² ~2.0
    [InlineData(0.0, 0.0, 0.0, 1.42, false)] // length² 2.0164
    [InlineData(1.0, 1.0, 1.0, 1.0, false)] // length² 4
    public void TryCreate_RequiresTheQuaternionToBeRoughlyUnitLength(double x, double y, double z, double w, bool accepted)
        => Assert.Equal(accepted, TankStateService.TryCreate(
            "p-1", TankStateTestData.Request() with { Rotation = new QuaternionDto(x, y, z, w) }, out _));

    // ── the optional carrier (docs/RSC_PORT_SPEC.md §6.2 R6) ─────────────────────

    [Fact]
    public void TryCreate_WithACarrier_PassesItOnUntouched_BesideTheAbsolutePose()
    {
        var carrier = TankStateTestData.Carrier("p-other");
        var request = TankStateTestData.Request(seq: 3) with { Carrier = carrier };

        Assert.True(TankStateService.TryCreate("p-real", request, out var state));

        Assert.Same(carrier, state.Carrier);
        Assert.Equal(request.Position, state.Position);
        Assert.Equal(request.Rotation, state.Rotation);
        Assert.Equal(request.LinearVelocity, state.LinearVelocity);
    }

    [Fact]
    public void TryCreate_WithoutACarrier_GivesAStateWithNone()
    {
        Assert.True(TankStateService.TryCreate("p-real", TankStateTestData.Request(), out var state));

        Assert.Null(state.Carrier);
    }

    public static TheoryData<string> BadCarriers => new()
    {
        "blankId", "nullId", "nullPosition", "nullRotation", "nullLinearVelocity", "nullAngularVelocity",
        "nanPosition", "infiniteLinearVelocity", "nanAngularVelocity", "nanRotation", "zeroRotation", "hugeRotation",
    };

    [Theory]
    [MemberData(nameof(BadCarriers))]
    public void TryCreate_WithAMalformedCarrier_IsRefused(string what)
    {
        var good = TankStateTestData.Carrier();
        var bad = what switch
        {
            "blankId" => good with { PlayerId = "  " },
            "nullId" => good with { PlayerId = null! },
            "nullPosition" => good with { Position = null! },
            "nullRotation" => good with { Rotation = null! },
            "nullLinearVelocity" => good with { LinearVelocity = null! },
            "nullAngularVelocity" => good with { AngularVelocity = null! },
            "nanPosition" => good with { Position = new Vector3Dto(0, double.NaN, 0) },
            "infiniteLinearVelocity" => good with { LinearVelocity = new Vector3Dto(double.PositiveInfinity, 0, 0) },
            "nanAngularVelocity" => good with { AngularVelocity = new Vector3Dto(0, 0, double.NaN) },
            "nanRotation" => good with { Rotation = new QuaternionDto(0, 0, 0, double.NaN) },
            "zeroRotation" => good with { Rotation = new QuaternionDto(0, 0, 0, 0) },
            "hugeRotation" => good with { Rotation = new QuaternionDto(1, 1, 1, 1) },
            _ => throw new ArgumentOutOfRangeException(nameof(what)),
        };

        Assert.False(TankStateService.TryCreate("p-1", TankStateTestData.Request() with { Carrier = bad }, out _));
    }

    [Fact]
    public void IsWithinBounds_AcceptsACarrier_InclusiveAtItsLimits()
    {
        var state = TankStateTestData.Payload("p-1");
        var carrier = TankStateTestData.Carrier("p-2");
        var edge = TankStateService.MaxCarrierOffsetMetres;

        Assert.True(TankStateService.IsWithinBounds(state with { Carrier = carrier }));
        Assert.True(TankStateService.IsWithinBounds(state with { Carrier = carrier with { Position = new Vector3Dto(edge, -edge, edge) } }));
        Assert.True(TankStateService.IsWithinBounds(state with { Carrier = carrier with { LinearVelocity = new Vector3Dto(TankStateService.MaxVelocityComponent, 0, 0) } }));
        Assert.True(TankStateService.IsWithinBounds(state with { Carrier = carrier with { AngularVelocity = new Vector3Dto(0, -TankStateService.MaxVelocityComponent, 0) } }));
        Assert.True(TankStateService.IsWithinBounds(state with { Carrier = carrier with { PlayerId = new string('x', TankStateService.MaxCarrierIdLength) } }));
    }

    [Fact]
    public void IsWithinBounds_RefusesACarrierPastItsLimits_OrNamingTheSenderItself()
    {
        var state = TankStateTestData.Payload("p-1");
        var carrier = TankStateTestData.Carrier("p-2");
        var past = TankStateService.MaxCarrierOffsetMetres + 0.001;

        Assert.False(TankStateService.IsWithinBounds(state with { Carrier = carrier with { Position = new Vector3Dto(0, past, 0) } }));
        Assert.False(TankStateService.IsWithinBounds(state with { Carrier = carrier with { Position = new Vector3Dto(-past, 0, 0) } }));
        Assert.False(TankStateService.IsWithinBounds(state with { Carrier = carrier with { LinearVelocity = new Vector3Dto(0, 0, TankStateService.MaxVelocityComponent + 0.001) } }));
        Assert.False(TankStateService.IsWithinBounds(state with { Carrier = carrier with { AngularVelocity = new Vector3Dto(TankStateService.MaxVelocityComponent + 0.001, 0, 0) } }));
        Assert.False(TankStateService.IsWithinBounds(state with { Carrier = carrier with { PlayerId = new string('x', TankStateService.MaxCarrierIdLength + 1) } }));
        // A tank cannot ride itself.
        Assert.False(TankStateService.IsWithinBounds(state with { Carrier = carrier with { PlayerId = "p-1" } }));
    }

    // ── the carrier frame is checked against the carrier's own pose (A-24; review of 2026-10-03) ──────────────────────

    [Fact]
    public void WithCheckedCarrier_KeepsAFrameThatAgreesWithTheCarriersStoredPose()
    {
        // The carrier at the origin, facing −Z, standing still; the rider reports itself 1.485 m over it and names that offset.
        var carrierPose = TankStateTestData.Payload("p-2") with
        {
            Position = new Vector3Dto(0, 0, 0), Rotation = new QuaternionDto(0, 0, 0, 1), LinearVelocity = new Vector3Dto(0, 0, 0),
        };
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, carrierPose));
        var frame = TankStateTestData.Carrier("p-2") with { Position = new Vector3Dto(0.25, 1.485, -0.5), Rotation = new QuaternionDto(0, 0, 0, 1) };
        var rider = TankStateTestData.Payload("p-1") with { Position = new Vector3Dto(0.25, 1.485, -0.5), Carrier = frame };

        Assert.Same(rider, _service.WithCheckedCarrier(Battle, rider));
        // Exactly CarrierAgreementMetres off (the carrier stands still, so its speed adds nothing): still inside.
        var edge = rider with { Position = new Vector3Dto(0.25 + TankStateService.CarrierAgreementMetres, 1.485, -0.5) };
        Assert.Same(edge, _service.WithCheckedCarrier(Battle, edge));
    }

    [Fact]
    public void WithCheckedCarrier_TurnsTheOffsetByTheCarriersRotation()
    {
        // The carrier yawed 90° (the sample rotation): its local −Z points along world −X, so an offset of 4 m along local
        // −Z puts the rider 4 m along world −X — and NOT 4 m along world −Z, where an unrotated reading would look for it.
        var carrierPose = TankStateTestData.Payload("p-2") with
        {
            Position = new Vector3Dto(0, 0, 0), Rotation = TankStateTestData.SampleRotation, LinearVelocity = new Vector3Dto(0, 0, 0),
        };
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, carrierPose));
        var frame = TankStateTestData.Carrier("p-2") with { Position = new Vector3Dto(0, 0, -4) };
        var turned = TankStateTestData.Payload("p-1") with { Position = new Vector3Dto(-4, 0, 0), Carrier = frame };
        var unturned = TankStateTestData.Payload("p-1") with { Position = new Vector3Dto(0, 0, -4 - TankStateService.CarrierAgreementMetres), Carrier = frame };

        Assert.Same(turned, _service.WithCheckedCarrier(Battle, turned));
        Assert.Null(_service.WithCheckedCarrier(Battle, unturned).Carrier);
    }

    [Fact]
    public void WithCheckedCarrier_DropsAFrameTheServerCannotConfirm_AndKeepsTheWorldPose()
    {
        var carrierPose = TankStateTestData.Payload("p-2") with
        {
            Position = new Vector3Dto(0, 0, 0), Rotation = new QuaternionDto(0, 0, 0, 1), LinearVelocity = new Vector3Dto(0, 0, -10),
        };
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, carrierPose));
        var frame = TankStateTestData.Carrier("p-2") with { Position = new Vector3Dto(0, 1.485, 0) };
        // 5 m + 0.5 s × 10 m/s = 10 m is allowed; the rider reports itself 10.5 m from where the frame puts it.
        var inside = TankStateTestData.Payload("p-1") with { Position = new Vector3Dto(9.9, 1.485, 0), Carrier = frame };
        var outside = TankStateTestData.Payload("p-1") with { Position = new Vector3Dto(10.5, 1.485, 0), Carrier = frame };
        var stranger = TankStateTestData.Payload("p-1") with { Carrier = TankStateTestData.Carrier("p-nobody") };
        var elsewhere = TankStateTestData.Payload("p-1") with { Position = new Vector3Dto(0, 1.485, 0), Carrier = frame };

        Assert.Same(inside, _service.WithCheckedCarrier(Battle, inside));
        var stripped = _service.WithCheckedCarrier(Battle, outside);
        Assert.Null(stripped.Carrier);
        Assert.Equal(outside with { Carrier = null }, stripped); // nothing but the carrier changes
        Assert.Null(_service.WithCheckedCarrier(Battle, stranger).Carrier);       // no pose for that player
        Assert.Null(_service.WithCheckedCarrier("battle-2", elsewhere).Carrier);  // the carrier is in another battle
    }

    [Fact]
    public void TryStore_KeepsTheCarrier_ForTheJoinersSnapshot_AndForThePoseTheChecksRead()
    {
        var riding = TankStateTestData.Payload("a", seq: 1) with { Carrier = TankStateTestData.Carrier("b") };

        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, riding));

        Assert.Equal(riding.Carrier, Assert.Single(_service.Snapshot(Battle, "c")).Carrier);
        // The checks' pose keeps it too (the bot worker is handed this one), with the ABSOLUTE position they judge.
        var latest = _service.Latest(Battle, "a");
        Assert.NotNull(latest);
        Assert.Equal(riding.Carrier, latest.Carrier);
        Assert.Equal(riding.Position, latest.Position);

        // The next state without one clears it: the tank has left its carrier.
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 2)));
        Assert.Null(Assert.Single(_service.Snapshot(Battle, "c")).Carrier);
    }

    // ── IsWithinBounds: contract step 2 ──────────────────────────────────────────

    [Fact]
    public void IsWithinBounds_AcceptsARealisticState() => Assert.True(TankStateService.IsWithinBounds(TankStateTestData.Payload()));

    [Fact]
    public void IsWithinBounds_IsInclusiveAtEveryLimit()
    {
        var state = TankStateTestData.Payload();

        Assert.True(TankStateService.IsWithinBounds(state with { Position = new Vector3Dto(TankStateService.MaxPositionMetres, -TankStateService.MaxPositionMetres, 0) }));
        Assert.True(TankStateService.IsWithinBounds(state with { LinearVelocity = new Vector3Dto(TankStateService.MaxVelocityComponent, 0, 0) }));
        Assert.True(TankStateService.IsWithinBounds(state with { AngularVelocity = new Vector3Dto(0, -TankStateService.MaxVelocityComponent, 0) }));
        Assert.True(TankStateService.IsWithinBounds(state with { TurretYaw = TankStateService.MaxTurretYawRadians }));
        Assert.True(TankStateService.IsWithinBounds(state with { TurretRate = -TankStateService.MaxTurretRate }));
        Assert.True(TankStateService.IsWithinBounds(state with { Seq = 0, Incarnation = 0 }));
    }

    [Fact]
    public void IsWithinBounds_RefusesEachValueJustPastItsLimit()
    {
        var state = TankStateTestData.Payload();

        Assert.False(TankStateService.IsWithinBounds(state with { Position = new Vector3Dto(0, 0, TankStateService.MaxPositionMetres + 0.001) }));
        Assert.False(TankStateService.IsWithinBounds(state with { Position = new Vector3Dto(-TankStateService.MaxPositionMetres - 0.001, 0, 0) }));
        Assert.False(TankStateService.IsWithinBounds(state with { LinearVelocity = new Vector3Dto(0, TankStateService.MaxVelocityComponent + 0.001, 0) }));
        Assert.False(TankStateService.IsWithinBounds(state with { AngularVelocity = new Vector3Dto(0, 0, -TankStateService.MaxVelocityComponent - 0.001) }));
        Assert.False(TankStateService.IsWithinBounds(state with { TurretYaw = TankStateService.MaxTurretYawRadians + 0.001 }));
        Assert.False(TankStateService.IsWithinBounds(state with { TurretRate = TankStateService.MaxTurretRate + 0.001 }));
        Assert.False(TankStateService.IsWithinBounds(state with { Seq = -1 }));
        Assert.False(TankStateService.IsWithinBounds(state with { Incarnation = -1 }));
    }

    [Fact]
    public void IsWithinBounds_DoesNotCheckSentMs()
    {
        // "never trusted or validated beyond 'is an integer'": receivers only align clocks with it.
        Assert.True(TankStateService.IsWithinBounds(TankStateTestData.Payload() with { SentMs = -5 }));
        Assert.True(TankStateService.IsWithinBounds(TankStateTestData.Payload() with { SentMs = int.MaxValue }));
    }

    // ── TryStore: sequence rule ──────────────────────────────────────────────────

    [Fact]
    public void TryStore_AcceptsTheFirstStateOfAPlayer_AndSnapshotReturnsItToEveryoneElse()
    {
        var first = TankStateTestData.Payload("a", seq: 1);

        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, first));

        Assert.Equal(new[] { first }, _service.Snapshot(Battle, "b").ToArray());
        Assert.Empty(_service.Snapshot(Battle, "a")); // never one's own
    }

    [Fact]
    public void TryStore_AcceptsOnlyAStrictlyGreaterSeq()
    {
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 5)));

        Assert.Equal(TankStateVerdict.Stale, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 5))); // duplicate
        Assert.Equal(TankStateVerdict.Stale, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 4))); // reordered
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 6)));

        Assert.Equal(6, Assert.Single(_service.Snapshot(Battle, "b")).Seq);
    }

    [Fact]
    public void TryStore_KeepsTheNewestStateWhenAStaleOneArrivesLate()
    {
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 8, sentMs: 800));
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 3, sentMs: 300));

        var stored = Assert.Single(_service.Snapshot(Battle, "b"));
        Assert.Equal(8, stored.Seq);
        Assert.Equal(800, stored.SentMs);
    }

    [Fact]
    public void TryStore_ASnapIsAcceptedWhateverItsSeq_AndReBaselinesTheStoredSeq()
    {
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 50));

        // A respawn restarts the counter: the snap is taken although 3 < 50…
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 3, snap: true)));

        // …and from then on 3 is the baseline, not 50.
        Assert.Equal(TankStateVerdict.Stale, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 3)));
        Assert.Equal(TankStateVerdict.Stale, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 2)));
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 4)));
    }

    [Fact]
    public void TryStore_KeepsEveryPlayersSeqSeparate()
    {
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 10));

        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("b", seq: 1)));
    }

    [Fact]
    public void TryStore_AStateStoredForAnotherBattleCountsAsNothingStored()
    {
        _service.TryStore("battle-old", TankStateTestData.Payload("a", seq: 50));

        // Same player, other battle, lower seq: a fresh baseline, not "stale".
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1)));

        Assert.Empty(_service.Snapshot("battle-old", "b"));
        Assert.Single(_service.Snapshot(Battle, "b"));
    }

    // ── TryStore: token bucket ───────────────────────────────────────────────────

    [Fact]
    public void TryStore_AllowsABurstOfTheBucketCapacity_ThenDefersTheRelayOfTheRest()
    {
        for (var seq = 1; seq <= TankStateService.BucketCapacity; seq++)
        {
            Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: seq)));
        }

        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 11)));
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 12)));

        // Not relayed now, but stored: the newest one is what a late joiner is handed, not the last one the bucket let by.
        Assert.Equal(12, Assert.Single(_service.Snapshot(Battle, "b")).Seq);
    }

    [Fact]
    public void TryStore_OnAnEmptyBucket_DropsWhatIsNotNewer()
    {
        Drain("a"); // stored seq 10

        Assert.Equal(TankStateVerdict.RateLimited, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 10)));
        Assert.Equal(TankStateVerdict.RateLimited, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 7)));

        Assert.Equal(10, Assert.Single(_service.Snapshot(Battle, "b")).Seq);
    }

    [Fact]
    public void TryStore_RefillsAtTheConfiguredRate()
    {
        Drain("a");

        // 50 tokens per second: 20 ms buys exactly one.
        _clock.AdvanceMilliseconds(20);
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 100)));
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 101)));

        // Half a token is not enough.
        _clock.AdvanceMilliseconds(10);
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 102)));
        _clock.AdvanceMilliseconds(10);
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 103)));
    }

    [Fact]
    public void TryStore_NeverRefillsAboveTheCapacity()
    {
        Drain("a");

        _clock.AdvanceSeconds(3_600); // an hour of silence buys the capacity, not 180 000 tokens

        for (var i = 0; i < TankStateService.BucketCapacity; i++)
        {
            Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 200 + i)));
        }

        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 300)));
    }

    [Fact]
    public void TryStore_SustainsTheConfiguredRateIndefinitely()
    {
        // 20 Hz is the client's cadence; 50 Hz is the bucket's rate. Both must pass for as long as they are kept up.
        var seq = 0;
        for (var i = 0; i < 400; i++)
        {
            _clock.AdvanceMilliseconds(20);
            Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: ++seq)));
        }
    }

    [Fact]
    public void TryStore_ASnapOnAnEmptyBucket_IsStoredAndDeferred_NeverLost()
    {
        Drain("a");
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 11)));

        // A respawn must never be lost, however hard the player has been flooding: a snap is always newer, so it is
        // stored — re-baselining the seq — and waits for the next token to be relayed.
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1, incarnation: 1, snap: true)));
        var stored = Assert.Single(_service.Snapshot(Battle, "b"));
        Assert.True(stored.Snap);
        Assert.Equal(1, stored.Incarnation);

        _clock.AdvanceMilliseconds(20);
        var relayed = _service.TakeDeferred(Battle, "a", out _);
        Assert.NotNull(relayed);
        Assert.True(relayed.Snap);
        Assert.Equal(1, relayed.Seq);
    }

    [Fact]
    public void TryStore_ASnapSpendsATokenLikeAnyOtherMessage()
    {
        // A client marking every frame a teleport does not buy an unlimited relay with it.
        for (var i = 0; i < TankStateService.BucketCapacity; i++)
        {
            Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1, snap: true)));
        }

        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1, snap: true)));
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 2)));
    }

    [Fact]
    public void TryStore_ARefusedStaleMessageStillSpendsAToken()
    {
        // The bucket sits before the sequence rule in the contract, so a client replaying old seqs drains itself.
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 100));
        for (var i = 0; i < TankStateService.BucketCapacity - 1; i++)
        {
            Assert.Equal(TankStateVerdict.Stale, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1)));
        }

        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 101)));
    }

    // ── the deferred relay (TryStore's flushAfter / TakeDeferred) ────────────────

    [Fact]
    public void TryStore_AsksForOneFlushAtATime_AfterTheTimeOneTokenTakesToRefill()
    {
        Drain("a");

        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 11), out var first));
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 12), out var second));

        // An empty bucket at 50 tokens per second: one token is 20 ms away. The second deferral rides on the first flush.
        Assert.NotNull(first);
        Assert.InRange(first.Value.TotalMilliseconds, 19.9, 20.1);
        Assert.Null(second);

        _clock.AdvanceMilliseconds(20);
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 13), out var accepted));
        Assert.Null(accepted); // only a deferral asks for a flush
    }

    [Fact]
    public void TakeDeferred_HandsBackTheNewestWaitingState_OnceATokenIsBack_AndSpendsIt()
    {
        Drain("a");
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 11, sentMs: 1_100));
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 12, sentMs: 1_200));

        // Too early: a state is waiting, but no whole token yet.
        _clock.AdvanceMilliseconds(10);
        Assert.Null(_service.TakeDeferred(Battle, "a", out var retryAfter));
        Assert.NotNull(retryAfter);
        Assert.InRange(retryAfter.Value.TotalMilliseconds, 9.9, 10.1);

        _clock.AdvanceMilliseconds(10);
        var flushed = _service.TakeDeferred(Battle, "a", out retryAfter);
        Assert.NotNull(flushed);
        Assert.Equal(12, flushed.Seq);
        Assert.Equal(1_200, flushed.SentMs);
        Assert.Null(retryAfter);

        // The token went to the flush, and nothing is waiting any more.
        Assert.Null(_service.TakeDeferred(Battle, "a", out retryAfter));
        Assert.Null(retryAfter);
        Assert.Equal(TankStateVerdict.Deferred, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 13), out var nextFlush));
        Assert.NotNull(nextFlush); // the earlier flush is over, so this deferral asks for a new one
    }

    [Fact]
    public void TakeDeferred_HasNothingToRelay_OnceANewerStateWasAcceptedMeanwhile()
    {
        Drain("a");
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 11));

        _clock.AdvanceMilliseconds(20);
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 12)));

        Assert.Null(_service.TakeDeferred(Battle, "a", out var retryAfter));
        Assert.Null(retryAfter);
    }

    [Fact]
    public void TakeDeferred_HasNothingToRelay_ForAPlayerWhoLeftOrMovedToAnotherBattle()
    {
        Drain("a");
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 11));
        _service.Forget("a");
        _clock.AdvanceMilliseconds(20);

        Assert.Null(_service.TakeDeferred(Battle, "a", out var retryAfter));
        Assert.Null(retryAfter);

        Drain("b");
        _service.TryStore(Battle, TankStateTestData.Payload("b", seq: 11));
        _clock.AdvanceMilliseconds(20);
        Assert.Null(_service.TakeDeferred("battle-other", "b", out retryAfter)); // scheduled in another battle
        Assert.Null(retryAfter);
    }

    [Fact]
    public void TryStore_KeepsEveryPlayersBucketSeparate()
    {
        Drain("a");

        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("b", seq: 1)));
    }

    // ── Snapshot / Forget / ForgetBattle ─────────────────────────────────────────

    [Fact]
    public void Snapshot_ListsEveryOtherPlayerOfThatBattleOnly_OrderedByPlayerId()
    {
        _service.TryStore(Battle, TankStateTestData.Payload("c", seq: 1));
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1));
        _service.TryStore(Battle, TankStateTestData.Payload("b", seq: 1));
        _service.TryStore("battle-2", TankStateTestData.Payload("z", seq: 1));

        var snapshot = _service.Snapshot(Battle, "b");

        Assert.Equal(["a", "c"], snapshot.Select(s => s.PlayerId).ToArray());
    }

    [Fact]
    public void Snapshot_WithTheRoster_LeavesOutAStateWhoseOwnerTheRosterNoLongerLists()
    {
        // "b" left while one of its states was still being handled, and that state landed after the Forget that ran
        // for the leaving: without the roster it would be handed to the next joiner as a tank nobody drives.
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1));
        _service.TryStore(Battle, TankStateTestData.Payload("b", seq: 1));

        Assert.Equal(["a"], _service.Snapshot(Battle, "joiner", ["a", "joiner"]).Select(s => s.PlayerId).ToArray());
        Assert.Equal(["a", "b"], _service.Snapshot(Battle, "joiner").Select(s => s.PlayerId).ToArray());
    }

    [Fact]
    public void Snapshot_OfABattleNobodyHasSentInIsEmpty()
    {
        Assert.Empty(_service.Snapshot(Battle, "a"));
        Assert.False(_service.Snapshot(Battle, "a").IsDefault);
    }

    [Fact]
    public void Forget_DropsOnePlayersStateAndBucket_AndReportsWhetherThereWasOne()
    {
        Drain("a");
        _service.TryStore(Battle, TankStateTestData.Payload("b", seq: 1));

        Assert.True(_service.Forget("a"));
        Assert.False(_service.Forget("a"));

        Assert.Equal(["b"], _service.Snapshot(Battle, "c").Select(s => s.PlayerId).ToArray());
        // A fresh baseline: full bucket and no stored seq to be stale against.
        Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1)));
    }

    [Fact]
    public void ForgetBattle_DropsOnlyThatBattlesPlayers()
    {
        _service.TryStore(Battle, TankStateTestData.Payload("a", seq: 1));
        _service.TryStore(Battle, TankStateTestData.Payload("b", seq: 1));
        _service.TryStore("battle-2", TankStateTestData.Payload("c", seq: 1));

        Assert.Equal(2, _service.ForgetBattle(Battle));
        Assert.Equal(0, _service.ForgetBattle(Battle));

        Assert.Empty(_service.Snapshot(Battle, "x"));
        Assert.Equal(["c"], _service.Snapshot("battle-2", "x").Select(s => s.PlayerId).ToArray());
        Assert.Equal(1, _service.Count);
    }

    [Fact]
    public async Task ConcurrentPlayers_DoNotCorruptEachOther()
    {
        // The hub calls the service from every receive loop at once. 16 players, 200 states each, on real threads.
        var service = new TankStateService();
        var players = Enumerable.Range(0, 16).Select(i => "p" + i).ToArray();

        await Task.WhenAll(players.Select(id => Task.Run(() =>
        {
            for (var seq = 1; seq <= 200; seq++)
            {
                service.TryStore(Battle, TankStateTestData.Payload(id, seq: seq, snap: true));
                service.Snapshot(Battle, id);
            }
        })));

        var snapshot = service.Snapshot(Battle, "nobody");
        Assert.Equal(players.Length, snapshot.Length);
        Assert.All(snapshot, state => Assert.Equal(200, state.Seq));
    }

    /// <summary>Spends the whole bucket of one player with ascending seqs 1..capacity, with no time passing.</summary>
    private void Drain(string playerId)
    {
        for (var seq = 1; seq <= TankStateService.BucketCapacity; seq++)
        {
            Assert.Equal(TankStateVerdict.Accepted, _service.TryStore(Battle, TankStateTestData.Payload(playerId, seq: seq)));
        }
    }
}
