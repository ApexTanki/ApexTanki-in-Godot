using Arena.Contracts;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using System.Text.Json;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The CTF and CP rules of <see cref="ObjectiveService"/> against the reference (objectives port, owner request of
/// 2026-09-24: TankiVerse parity, DECISIONS O2-O4; server-main CTFModel.java, CaptureTheFlagAnticheatModel.java,
/// DominationModel.java; client-main CTFModel.as, Point.as).
/// </summary>
public sealed class ObjectiveServiceTests
{
    private static readonly Vector3Dto RedBase = new(-30, 0, 0);
    private static readonly Vector3Dto BlueBase = new(30, 0, 0);
    private static readonly Vector3Dto Center = new(0, 0, 0);
    private static readonly HullGeometry.HullBox Hunter = HullGeometry.Of("hunter");
    private readonly FakeTimeProvider _time = new();
    private readonly ObjectiveService _service;

    public ObjectiveServiceTests()
    {
        // "small": the same point with FlashTanki's smaller reach (the shipped maps have radii of 5 to 10 m).
        _service = new(new ObjectiveMapCatalog([new("test", RedBase, BlueBase, [new("A", Center)]),
            new("small", RedBase, BlueBase, [new("A", Center, 5)])]), _time);
    }

    [Fact]
    public void Map_IsTheGeometryOfTheCatalogTheServiceWasGiven()
    {
        // The hub asks the service, not a catalog of its own, for the geometry the bots steer by.
        Assert.Equal(RedBase, _service.Map("test")!.RedBase);
        Assert.Equal(5, _service.Map("small")!.Points.Single().Radius);
        Assert.Null(_service.Map("elsewhere"));
    }

    // ── CTF ─────────────────────────────────────────────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(1, 2, 3, 5)]
    [InlineData(3, 6, 9, 15)]
    [InlineData(5, 10, 15, 25)] // worked example 6 of docs/EXPERIENCE_2015.md: 5 v 5, W = 50
    [InlineData(7, 14, 21, 35)] // no five-opponent cap any more (the reference's 15 × min(opponents, 5) is gone)
    public void ASoloRunPaysTheFullWipe_TakeCarryAndDelivery(int opponents, int take, int carry, int delivery)
    {
        // 2015 (ru wiki «Захват флага»): W = 10 × enemy team size; take 0.2 W, carry 0.3 W, delivery 0.5 W.
        var battle = Battle("ctf", BattleMode.CTF, reds: 1, blues: opponents);
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r0", Team.Red, BlueBase, "blue"));
        _time.AdvanceSeconds(5);
        Tick(battle, Tank("r0", Team.Red, RedBase));
        Assert.Equal(FlagTouchOutcome.Captured, Touch(battle, "r0", Team.Red, RedBase, "red"));
        var state = Tick(battle);
        Assert.Equal(1, state.RedScore);
        Assert.All(state.Flags, f => Assert.Equal("base", f.State));
        Assert.Contains(state.Events, e => e.Kind == "flag_captured" && e.PlayerId == "r0" && e.Team == "red");
        var awards = _service.TakeAwards().Where(a => a.PlayerId == "r0").ToArray();
        Assert.Equal(take, awards.Single(a => a.Reason == ExperienceReason.FlagTake).Score);
        Assert.Equal(carry, awards.Single(a => a.Reason == ExperienceReason.FlagCarry).Score);
        Assert.Equal(delivery, awards.Single(a => a.Reason == ExperienceReason.FlagDelivery).Score);
        Assert.Equal(10 * opponents, awards.Sum(a => a.Score));
    }

    [Fact]
    public void DeliveryFundIsTheSquareRootSumOverTheOtherTeamsRanks()
    {
        // fund += Σ sqrt(getRang() × 0.125) over the other team (CTFModel.java:83-92); getRang() is 0-based.
        var battle = new BattleDto("ctf", "test", "Test", BattleMode.CTF, 8, "r", _time.UtcNow,
            [new PlayerRefDto("r", "Red", Rank: 3)],
            [new PlayerRefDto("b1", "B1", Rank: 9), new PlayerRefDto("b2", "B2", Rank: 1)]);
        Touch(battle, "r", Team.Red, BlueBase, "blue");
        _time.AdvanceSeconds(5);
        Touch(battle, "r", Team.Red, RedBase, "red");
        var fund = _service.TakeFunds().Single();
        Assert.Equal(Math.Sqrt(8 * 0.125) + Math.Sqrt(0 * 0.125), fund.Value, 9);
    }

    [Fact]
    public void ATouchMustBeWithinReachOfTheStoredPose_AndOnlyAnActiveTankTakes()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        // Hunter's bounding radius (≈3.28 m) + the 1.5 m tolerance from the box's side: 30 − 0.5 − 4.78 ≈ 24.7.
        Assert.Equal(FlagTouchOutcome.OutOfReach, Touch(battle, "r0", Team.Red, new(22, 0, 0), "blue"));
        Assert.Equal(FlagTouchOutcome.OutOfReach, Touch(battle, "r0", Team.Red, new(30, 12, 0), "blue"));
        Assert.Equal(FlagTouchOutcome.Ignored, Touch(battle, "r0", Team.Red, BlueBase, "blue", active: false));
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r0", Team.Red, new(26, 0, 0), "blue"));
        // A carried flag cannot be taken again (`flag.owner != null`).
        Assert.Equal(FlagTouchOutcome.Ignored, Touch(battle, "r1", Team.Red, BlueBase, "blue"));
    }

    [Fact]
    public void QuickDeliveryFromBaseIsRefused_AndTheFlagGoesHome_ButNotAfterATakeFromTheGround()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        _time.AdvanceSeconds(4); // ≤ MIN_TIME_DELIVERED 4000 ms after a take from BASE (CaptureTheFlagAnticheatModel.java:36)
        Assert.Equal(FlagTouchOutcome.CaptureRejected, Touch(battle, "r0", Team.Red, RedBase, "red"));
        var state = Tick(battle);
        Assert.Equal(0, state.RedScore);
        Assert.Equal("base", Flag(state, "blue").State);
        // The take from the stand was paid when it happened; the refused capture pays nothing more.
        Assert.All(_service.TakeAwards(), a => Assert.Equal(ExperienceReason.FlagTake, a.Reason));

        // Taken from the ground, a fast delivery is legal.
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        Assert.True(_service.DropFlag(battle.Id, "r0", overGround: true, at: new(-20, 0, 0)));
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r1", Team.Red, new(-20, 0, 0), "blue"));
        _time.AdvanceSeconds(1);
        Assert.Equal(FlagTouchOutcome.Captured, Touch(battle, "r1", Team.Red, RedBase, "red"));
    }

    [Fact]
    public void OwnDropLocksTheDropperOutForFiveSeconds_ButNotATeammate_AndADeathDropLocksNobody()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        Assert.True(_service.DropFlag(battle.Id, "r0", overGround: true, at: Center));
        Assert.False(_service.DropFlag(battle.Id, "r0"));
        Assert.Equal("dropped", Flag(Tick(battle), "blue").State);
        Assert.Equal(FlagTouchOutcome.Locked, Touch(battle, "r0", Team.Red, Center, "blue"));
        _time.AdvanceMilliseconds(4_900);
        Assert.Equal(FlagTouchOutcome.Locked, Touch(battle, "r0", Team.Red, Center, "blue"));
        _time.AdvanceMilliseconds(100);
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r0", Team.Red, Center, "blue"));

        // A death drop sets no lock.
        _service.RemovePlayer("r0", deadIncarnation: 1);
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r0", Team.Red, Center, "blue"));
        // And a teammate is never locked out by somebody else's drop.
        _service.DropFlag(battle.Id, "r0", overGround: true, at: Center);
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r1", Team.Red, Center, "blue"));
    }

    [Fact]
    public void ReturningAFlagThatLiesAtItsOwnStandPaysNothing_AndNamesTheReturner()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        Assert.True(_service.RemovePlayer("r0", deadIncarnation: 1)); // the carrier died with the flag
        Assert.Equal(FlagTouchOutcome.Returned, Touch(battle, "b0", Team.Blue, Flag(Tick(battle), "blue").Position, "blue"));
        var state = Tick(battle);
        Assert.Equal("base", Flag(state, "blue").State);
        Assert.Contains(state.Events, e => e.Kind == "flag_returned" && e.PlayerId == "b0");
        // ASSUMPTION (docs/EXPERIENCE_2015.md rule C5): 0.5 W × (1 − d / D), and here d = D — the flag never left its stand.
        Assert.DoesNotContain(_service.TakeAwards(), a => a.PlayerId == "b0");
    }

    [Theory]
    [InlineData(0, 5)]    // halfway: 0.5 × 20 × 0.5 (worked example 8 with W = 20)
    [InlineData(-20, 8)]  // 10 m from the stand the carrier ran for: 0.5 × 20 × 5/6 = 8.3
    [InlineData(-30, 10)] // at that stand: the whole half
    public void ReturningADroppedFlagPaysByHowCloseItWasToBeingCaptured(double x, int award)
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        Assert.True(_service.DropFlag(battle.Id, "r0", overGround: true, at: new(x, 0, 0)));
        _service.TakeAwards();
        Assert.Equal(FlagTouchOutcome.Returned, Touch(battle, "b0", Team.Blue, new(x, 0, 0), "blue"));
        var returned = _service.TakeAwards().Single();
        Assert.Equal("b0", returned.PlayerId);
        Assert.Equal(ExperienceReason.FlagReturn, returned.Reason);
        Assert.Equal(award, returned.Score);
    }

    [Fact]
    public void AFlagThatGoesHomeOnItsTimerPaysNobody()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        _service.DropFlag(battle.Id, "r0", overGround: true, at: Center);
        _service.TakeAwards();
        _time.AdvanceMilliseconds(ObjectiveService.ReturnDelayMs);
        Assert.Equal("base", Flag(Tick(battle), "blue").State);
        Assert.Empty(_service.TakeAwards());
    }

    [Fact]
    public void TheStandTakeIsPaidOncePerCooldown_SoASuicideFlagCannotFarmIt()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        Assert.Equal(4, _service.TakeAwards().Single().Score); // 0.2 × W, W = 10 × 2
        Assert.True(_service.DropFlag(battle.Id, "r0", overGround: false)); // suicide_flag: home at once
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r0", Team.Red, BlueBase, "blue"));
        Assert.Empty(_service.TakeAwards()); // inside the 30 s cooldown (ASSUMPTION, Experience:CtfTakeCooldownSeconds)
        // A teammate is not held back by somebody else's cooldown.
        Assert.True(_service.DropFlag(battle.Id, "r0", overGround: false));
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r1", Team.Red, BlueBase, "blue"));
        Assert.Equal("r1", _service.TakeAwards().Single().PlayerId);
        Assert.True(_service.DropFlag(battle.Id, "r1", overGround: false));
        _time.AdvanceSeconds(30);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        Assert.Equal(4, _service.TakeAwards().Single(a => a.PlayerId == "r0").Score);
    }

    [Fact]
    public void RemovePlayer_SaysWhetherTheDeadTankCarriedAFlag_EvenWhenTheTickDroppedItFirst()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        // The 100 ms tick sees the corpse before the kill site runs: it drops the flag itself...
        Tick(battle, Tank("r0", Team.Red, BlueBase, alive: false));
        Assert.Equal("dropped", Flag(Tick(battle), "blue").State);
        // ...and the kill site still learns the victim was a carrier (the 2015 flag-carrier kill, 20 points), once.
        Assert.True(_service.RemovePlayer("r0", deadIncarnation: 1));
        Assert.False(_service.RemovePlayer("r0", deadIncarnation: 1));
        // A tank that carried nothing, and a leave, say false.
        Assert.False(_service.RemovePlayer("r1", deadIncarnation: 1));
        Assert.Equal(FlagTouchOutcome.Taken, Touch(battle, "r1", Team.Red, BlueBase, "blue"));
        Assert.False(_service.RemovePlayer("r1"));
        Assert.Equal("dropped", Flag(Tick(battle), "blue").State);
    }

    [Fact]
    public void CarriersOfTheRunStillInTheBattleShareTheCarry_AndOnesWhoLeftDoNot()
    {
        var battle = Battle("ctf", BattleMode.CTF, reds: 3);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        _service.RemovePlayer("r0", deadIncarnation: 1);
        Touch(battle, "r1", Team.Red, BlueBase, "blue");
        _service.RemovePlayer("r1", deadIncarnation: 1);
        Touch(battle, "r2", Team.Red, BlueBase, "blue");
        _time.AdvanceSeconds(10);
        // r1 has left the battle: the roster no longer lists them.
        var smaller = battle with { Red = battle.Red.Where(p => p.Id != "r1").ToArray() };
        Assert.Equal(FlagTouchOutcome.Captured, Touch(smaller, "r2", Team.Red, RedBase, "red"));
        var awards = _service.TakeAwards();
        // W = 10 × 2 opponents: r0 took it from the stand (4); the carry pot 6 is shared by r0 and r2 (r1 left), and r2
        // delivered (10). r1 and r2 took it from the ground, which pays no take.
        Assert.Contains(awards, a => a.PlayerId == "r0" && a.Reason == ExperienceReason.FlagTake && a.Score == 4);
        Assert.Contains(awards, a => a.PlayerId == "r0" && a.Reason == ExperienceReason.FlagCarry && a.Score == 3);
        Assert.DoesNotContain(awards, a => a.PlayerId == "r1");
        Assert.Contains(awards, a => a.PlayerId == "r2" && a.Reason == ExperienceReason.FlagCarry && a.Score == 3);
        Assert.Contains(awards, a => a.PlayerId == "r2" && a.Reason == ExperienceReason.FlagDelivery && a.Score == 10);
        Assert.DoesNotContain(awards, a => a.PlayerId == "r2" && a.Reason == ExperienceReason.FlagTake);
    }

    [Fact]
    public void TwoCarriersSplitTheCarryPot_TheFirstTakingTheLeftoverPoint()
    {
        // Worked example 7 of docs/EXPERIENCE_2015.md: 5 v 5, A takes and dies, B picks up and delivers.
        var battle = Battle("ctf", BattleMode.CTF, reds: 5, blues: 5);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        _service.RemovePlayer("r0", deadIncarnation: 1);
        Touch(battle, "r1", Team.Red, BlueBase, "blue");
        _time.AdvanceSeconds(10);
        Touch(battle, "r1", Team.Red, RedBase, "red");
        var awards = _service.TakeAwards();
        Assert.Equal(18, awards.Where(a => a.PlayerId == "r0").Sum(a => a.Score)); // take 10 + carry 8
        Assert.Equal(32, awards.Where(a => a.PlayerId == "r1").Sum(a => a.Score)); // delivery 25 + carry 7
    }

    [Fact]
    public void SuicideFlagDropsAndReturnsAtOnce_AndADroppedFlagReturnsAfterTwentySeconds()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        Assert.True(_service.DropFlag(battle.Id, "r0", overGround: false));
        var state = Tick(battle);
        Assert.Equal("base", Flag(state, "blue").State);
        Assert.Contains(state.Events, e => e.Kind == "flag_dropped");
        Assert.Contains(state.Events, e => e.Kind == "flag_returned" && e.PlayerId is null);

        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        _service.RemovePlayer("r0");
        _time.AdvanceMilliseconds(ObjectiveService.ReturnDelayMs - 100);
        var waiting = Tick(battle);
        Assert.Equal("dropped", Flag(waiting, "blue").State);
        Assert.InRange(Flag(waiting, "blue").ReturnInMs, 1, 100);
        _time.AdvanceMilliseconds(100);
        Assert.Equal("base", Flag(Tick(battle), "blue").State);
    }

    [Fact]
    public void ACarrierWithoutAFreshPoseKeepsTheFlag_AndACorpseOrATeamSwitchDropsIt()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        // No stale-pose drop (decision O3: the reference has none).
        Assert.Equal("carried", Flag(Tick(battle), "blue").State);
        Assert.Equal(new Vector3Dto(5, 0, 0), Flag(Tick(battle, Tank("r0", Team.Red, new(5, 0, 0))), "blue").Position);
        Assert.Equal("dropped", Flag(Tick(battle, Tank("r0", Team.Red, new(5, 0, 0), alive: false)), "blue").State);
        Touch(battle, "r1", Team.Red, new(5, 0, 0), "blue");
        Assert.Equal("dropped", Flag(Tick(battle, Tank("r1", Team.Blue, new(5, 0, 0))), "blue").State);
    }

    [Fact]
    public void TheCaptureLimitIsTheBattlesOwn_AndZeroMeansNone()
    {
        var limited = Battle("ctf1", BattleMode.CTF) with { ScoreLimit = 1 };
        Touch(limited, "r0", Team.Red, BlueBase, "blue");
        _time.AdvanceSeconds(5);
        Touch(limited, "r0", Team.Red, RedBase, "red");
        Assert.Equal(new[] { "ctf1" }, _service.TakeLimitReached());

        var open = Battle("ctf0", BattleMode.CTF);
        Touch(open, "r0", Team.Red, BlueBase, "blue");
        _time.AdvanceSeconds(5);
        Touch(open, "r0", Team.Red, RedBase, "red");
        Assert.Empty(_service.TakeLimitReached());
    }

    [Fact]
    public void FinishFreezesTheFlags_AndRestartSendsBothHomeAndClearsTheScore()
    {
        var battle = Battle("ctf", BattleMode.CTF);
        Touch(battle, "r0", Team.Red, BlueBase, "blue");
        _time.AdvanceSeconds(5);
        Touch(battle, "r0", Team.Red, RedBase, "red");
        Touch(battle, "b0", Team.Blue, RedBase, "red");
        _service.Finish(battle.Id);
        var frozen = Tick(battle, Tank("b0", Team.Blue, new(0, 0, 9)));
        Assert.Equal("finished", frozen.Phase);
        Assert.Equal(RedBase, Flag(frozen, "red").Position); // no carrier movement while finished
        Assert.Equal(FlagTouchOutcome.Ignored, Touch(battle, "r0", Team.Red, BlueBase, "blue"));
        Assert.Equal(1, frozen.RedScore);

        _service.Restart(battle.Id); // reference defect D3 fixed: the finished flag state does not survive the restart
        var next = Tick(battle);
        Assert.Equal("running", next.Phase);
        Assert.Equal(0, next.RedScore);
        Assert.All(next.Flags, f => { Assert.Equal("base", f.State); Assert.Null(f.CarrierId); });
    }

    // ── CP ─────────────────────────────────────────────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(9.7, true)]
    [InlineData(9.8, false)] // sqrt(10² − (3 − hunter half height 0.7425)²) ≈ 9.74 m on flat ground (Point.as:45-64)
    public void PresenceIsTheTenMetreSphereThreeMetresAboveThePoint_MeasuredFromTheBodyCentre(double x, bool inside)
    {
        var battle = Battle("cp", BattleMode.CP);
        var state = Tick(battle, Tank("r0", Team.Red, new(x, 0, 0)));
        Assert.Equal(inside ? 1 : 0, state.Points[0].RedCount);
        Assert.Equal(inside, state.Points[0].Occupants!.Contains("r0"));
    }

    [Theory]
    [InlineData(4.4, true)]
    [InlineData(4.5, false)] // sqrt(5² − (3 − hunter half height 0.7425)²) ≈ 4.46 m: the reach is the point's own radius, not a constant 10
    public void PresenceUsesThePointsOwnRadius(double x, bool inside)
    {
        var battle = Battle("cp-small", BattleMode.CP, map: "small");
        var state = Tick(battle, Tank("r0", Team.Red, new(x, 0, 0)));
        Assert.Equal(inside ? 1 : 0, state.Points[0].RedCount);
        Assert.Equal(5, state.Points[0].Radius);
        // The same distance is well inside a 10 m point.
        Assert.Equal(1, Tick(Battle("cp-big", BattleMode.CP), Tank("r0", Team.Red, new(x, 0, 0))).Points[0].RedCount);
    }

    [Fact]
    public void ATankAboveThePointButOutsideTheKeypointsRangeCannotEnter()
    {
        // The sphere around point + 3 m reaches 13 m up; the server's entry check also needs 10 m from the keypoint
        // (DominationModel.java:101). 10.5 m straight up is inside the sphere and outside the keypoint's range.
        var battle = Battle("cp", BattleMode.CP);
        Assert.Equal(0, Tick(battle, Tank("r0", Team.Red, new(0, 9.8, 0))).Points[0].RedCount);
    }

    [Fact]
    public void OneTankCapturesANeutralPointInTenSeconds_AndTheCapturePaysTheEnemyTeamSize()
    {
        var battle = Battle("cp", BattleMode.CP, reds: 1, blues: 3);
        var state = Steps(battle, 100, Tank("r0", Team.Red, Center));
        Assert.Equal(-100, state.Points[0].Progress);
        Assert.Null(state.Points[0].Owner);
        state = Steps(battle, 1, Tank("r0", Team.Red, Center));
        Assert.Equal("red", state.Points[0].Owner);
        Assert.Contains(state.Events, e => e.Kind == "point_captured" && e.Team == "red" && e.PointId == "A");
        Assert.Equal(3, _service.TakeAwards().Single(a => a.PlayerId == "r0").Score); // 2015: n / m = 3 / 1
        Assert.Single(_service.TakeFunds());
    }

    [Fact]
    public void PartialNeutralProgressDoesNotDecay()
    {
        var battle = Battle("cp", BattleMode.CP);
        Steps(battle, 30, Tank("r0", Team.Red, Center));
        var state = Steps(battle, 50);
        Assert.Equal(-30, state.Points[0].Progress); // the reference's decay assigns to an unused local (DominationModel.java:290)
    }

    [Fact]
    public void AnOwnedPointScoresEveryStep_EvenWhileContested()
    {
        var battle = Battle("cp", BattleMode.CP);
        Steps(battle, 101, Tank("b0", Team.Blue, Center));
        var before = _service.Scores(battle.Id)!.Value.Blue;
        // 50 steps × 0.02 = 1 point while one of each team stands on it.
        var state = Steps(battle, 50, Tank("b0", Team.Blue, Center), Tank("r0", Team.Red, Center));
        Assert.True(state.Points[0].Contested);
        Assert.Equal(100, state.Points[0].Progress);
        Assert.Equal(before + 1, _service.Scores(battle.Id)!.Value.Blue);
    }

    [Fact]
    public void NeutralisingPaysTheNeutralisersAndTheirTeam()
    {
        var battle = Battle("cp", BattleMode.CP, reds: 1, blues: 2);
        Steps(battle, 101, Tank("b0", Team.Blue, Center));
        _service.TakeAwards();
        _service.TakeFunds();
        var state = Steps(battle, 101, Tank("r0", Team.Red, Center));
        Assert.Contains(state.Events, e => e.Kind == "point_lost" && e.Team == "blue");
        Assert.Contains(_service.TakeAwards(), a => a.PlayerId == "r0" && a.Score == 2); // 2015: n / m = 2 / 1
        Assert.NotEmpty(_service.TakeFunds());
    }

    [Fact]
    public void ACaptureSharesTheEnemyTeamSizeAmongTheCapturers_TheEarlierArrivalsTakingTheLeftover()
    {
        // Worked example 9 of docs/EXPERIENCE_2015.md: enemy team 6, four capturers → 1.5 each → 2 / 2 / 1 / 1.
        var battle = Battle("cp", BattleMode.CP, reds: 4, blues: 6);
        var capturers = new[]
        {
            Tank("r0", Team.Red, Center), Tank("r1", Team.Red, Center), Tank("r2", Team.Red, Center), Tank("r3", Team.Red, Center),
        };
        var state = Steps(battle, 26, capturers);
        Assert.Equal("red", state.Points[0].Owner);
        var awards = _service.TakeAwards();
        Assert.Equal(6, awards.Sum(a => a.Score));
        Assert.Equal(2, awards.Single(a => a.PlayerId == "r0").Score);
        Assert.Equal(2, awards.Single(a => a.PlayerId == "r1").Score);
        Assert.Equal(1, awards.Single(a => a.PlayerId == "r2").Score);
        Assert.Equal(1, awards.Single(a => a.PlayerId == "r3").Score);
        Assert.All(awards, a => Assert.Equal(ExperienceReason.PointCapture, a.Reason));
    }

    [Fact]
    public void AScoreThatJumpsOverZeroStillNeutralises()
    {
        // Reference defect D4 (decision O4): 100 − 3 × 34 = −2 never equals 0, so the reference never says "lost".
        var battle = Battle("cp", BattleMode.CP, reds: 3, blues: 1);
        Steps(battle, 101, Tank("b0", Team.Blue, Center));
        var attackers = new[] { Tank("r0", Team.Red, Center), Tank("r1", Team.Red, Center), Tank("r2", Team.Red, Center) };
        var state = Steps(battle, 36, attackers);
        Assert.True(state.Points[0].Progress < 0);
        Assert.Null(state.Points[0].Owner);
        Assert.Contains(state.Events, e => e.Kind == "point_lost" && e.Team == "blue");
    }

    [Fact]
    public void EnterAndLeaveAreEvents_AndADeathLeavesThePoint()
    {
        var battle = Battle("cp", BattleMode.CP);
        var entered = Tick(battle, Tank("r0", Team.Red, Center));
        Assert.Contains(entered.Events, e => e.Kind == "point_entered" && e.PlayerId == "r0" && e.PointId == "A");
        Assert.Equal(new[] { "r0" }, entered.Points[0].Occupants);
        _service.RemovePlayer("r0", deadIncarnation: 1);
        var left = _service.Snapshot(battle)!;
        Assert.Contains(left.Events, e => e.Kind == "point_left" && e.PlayerId == "r0");
        Assert.Empty(left.Points[0].Occupants!);
        // A corpse the tick still reports is not on the point either.
        Tick(battle, Tank("r1", Team.Red, Center));
        Assert.Empty(Tick(battle, Tank("r1", Team.Red, Center, alive: false)).Points[0].Occupants!);
    }

    [Fact]
    public void ThePointLimitEndsTheRound_AndTheFinishClearsEveryPoint()
    {
        var battle = Battle("cp", BattleMode.CP) with { ScoreLimit = 1 };
        Steps(battle, 101 + 49, Tank("r0", Team.Red, Center));
        Assert.Empty(_service.TakeLimitReached());
        Steps(battle, 2, Tank("r0", Team.Red, Center));
        Assert.Equal(new[] { "cp" }, _service.TakeLimitReached());

        _service.Finish(battle.Id);
        var cleared = _service.Snapshot(battle)!;
        Assert.Equal(0, cleared.Points[0].Progress);
        Assert.Null(cleared.Points[0].Owner);
        Assert.Empty(cleared.Points[0].Occupants!);
        Assert.Contains(cleared.Events, e => e.Kind == "points_cleared");
        Assert.Equal(1, cleared.RedScore); // the final score stays for the results window
    }

    // ── CP progress rate (CP visuals, owner request of 2026-09-24: the client draws the fill between snapshots) ──

    [Fact]
    public void TheRateIsTheSurplusTimesTenPerSecond_TowardsTheBiggerSide()
    {
        var battle = Battle("cp", BattleMode.CP, reds: 3, blues: 1);
        Assert.Equal(-10, Steps(battle, 1, Tank("r0", Team.Red, Center)).Points[0].ProgressRate);
        Steps(battle, 101, Tank("b0", Team.Blue, Center));
        var attacked = Steps(battle, 1, Tank("r0", Team.Red, Center), Tank("r1", Team.Red, Center),
            Tank("r2", Team.Red, Center), Tank("b0", Team.Blue, Center));
        Assert.Equal("blue", attacked.Points[0].Owner);
        Assert.Equal(98, attacked.Points[0].Progress);
        Assert.Equal(-20, attacked.Points[0].ProgressRate);
    }

    [Fact]
    public void TheRateFollowsTheSpeedRule_RecoveryNoDecayHeldContestedAndFinished()
    {
        var battle = Battle("cp", BattleMode.CP);
        var held = Steps(battle, 101, Tank("b0", Team.Blue, Center));
        Assert.Equal((100.0, "blue", 0.0), (held.Points[0].Progress, held.Points[0].Owner, held.Points[0].ProgressRate));
        Steps(battle, 10, Tank("r0", Team.Red, Center));
        var recovering = Steps(battle, 1);
        Assert.Equal((91.0, "blue", 10.0), (recovering.Points[0].Progress, recovering.Points[0].Owner, recovering.Points[0].ProgressRate));

        var neutral = Battle("cp2", BattleMode.CP);
        Steps(neutral, 30, Tank("r0", Team.Red, Center));
        Assert.Equal(0, Steps(neutral, 1).Points[0].ProgressRate); // no decay (DominationModel.java:290)
        Assert.Equal(0, Steps(neutral, 1, Tank("r0", Team.Red, Center), Tank("b0", Team.Blue, Center)).Points[0].ProgressRate);
        Steps(neutral, 1, Tank("r0", Team.Red, Center));
        _service.Finish(neutral.Id);
        Assert.All(_service.Snapshot(neutral)!.Points, p => Assert.Equal((0.0, 0), (p.ProgressRate, p.ProgressAgeMs)));
    }

    [Fact]
    public void TheRatePredictsTheNextStepExactly_WhilePresenceDoesNotChange()
    {
        // Random presence runs over captures, neutralisations, zero crossings and ±100 holds: whenever the tanks on the point
        // are the same at two consecutive ticks, the second step moved the score by exactly the first tick's rate / 10.
        var battle = Battle("cp", BattleMode.CP, reds: 3, blues: 3);
        var pool = new[]
        {
            Tank("r0", Team.Red, Center), Tank("r1", Team.Red, Center), Tank("r2", Team.Red, Center),
            Tank("b0", Team.Blue, Center), Tank("b1", Team.Blue, Center), Tank("b2", Team.Blue, Center),
        };
        var random = new Random(20260924);
        var previous = Steps(battle, 1);
        ObjectiveTank[] previousTanks = [];
        int checkedSteps = 0, captures = 0, neutralised = 0;
        for (var run = 0; run < 120; run++)
        {
            var tanks = pool.Where(_ => random.Next(3) == 0).ToArray();
            var length = random.Next(1, 60);
            for (var i = 0; i < length; i++)
            {
                var state = Steps(battle, 1, tanks);
                if (tanks.SequenceEqual(previousTanks))
                {
                    Assert.Equal(previous.Points[0].Progress + previous.Points[0].ProgressRate / ObjectiveService.StepsPerSecond,
                        state.Points[0].Progress, 9);
                    checkedSteps++;
                }

                captures += state.Points[0].Owner is not null && previous.Points[0].Owner is null ? 1 : 0;
                neutralised += state.Points[0].Owner is null && previous.Points[0].Owner is not null ? 1 : 0;
                Assert.InRange(state.Points[0].ProgressAgeMs, 0, ObjectiveService.PointStepMs);
                previous = state;
                previousTanks = tanks;
            }
        }

        Assert.True(checkedSteps > 1000 && captures > 2 && neutralised > 2, $"{checkedSteps} steps, {captures} captures, {neutralised} neutralisations");
    }

    [Theory]
    [InlineData(90)]
    [InlineData(110)]
    [InlineData(150)]
    public void TheAgeIsTheTimeSinceTheLastStepWasDue_WhateverTheTickCarried(int tickMs)
    {
        // The step clock runs apart from the tick: a 90 or 110 ms tick carries 0 or 2 steps now and then. The age places
        // the published score on the step clock: the step that produced it was due (now − age), a whole number of steps
        // after the match started.
        var battle = Battle("cp", BattleMode.CP);
        _service.Snapshot(battle);
        var started = _time.GetUtcNow();
        for (var i = 0; i < 40; i++)
        {
            _time.AdvanceMilliseconds(tickMs);
            var point = Tick(battle, Tank("r0", Team.Red, Center)).Points[0];
            var elapsed = (int)(_time.GetUtcNow() - started).TotalMilliseconds;
            Assert.Equal(-(elapsed / ObjectiveService.PointStepMs), point.Progress);
            Assert.Equal(elapsed % ObjectiveService.PointStepMs, point.ProgressAgeMs);
        }
    }

    // ── shared ─────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void BattlesAreIsolated_ForgettingDropsTheirState_AndTheSnapshotSerializes()
    {
        var ctf = Battle("ctf", BattleMode.CTF);
        Touch(ctf, "r0", Team.Red, BlueBase, "blue");
        Assert.Empty(Tick(Battle("cp", BattleMode.CP)).Flags);
        var json = JsonSerializer.Serialize(Tick(ctf), ArenaJson.Options);
        Assert.Contains("\"carrierId\":\"r0\"", json);
        _service.ForgetBattle(ctf.Id);
        Assert.All(_service.Snapshot(ctf)!.Flags, f => Assert.Equal("base", f.State));
        Assert.Null(_service.Snapshot(Battle("dm", BattleMode.DM)));
    }

    /// <summary>
    /// Every embedded map has the flag bases and control points its XML has (server/maps/&lt;folder&gt;/&lt;file&gt;.xml,
    /// <c>&lt;ctf-flags&gt;</c> and <c>&lt;dom-keypoints&gt;</c>), in Godot metres, and CTF and CP are supported exactly where the
    /// data allows them. A point's radius is 10 m: the XML names none (MapRegistry rule 10).
    /// </summary>
    [Fact]
    public void ProductionMapsHaveTheFlagsAndPointsTheirXmlHas()
    {
        var catalog = new ObjectiveMapCatalog();
        var service = new ObjectiveService(catalog, _time);
        var maps = new MapCatalog().All;
        Assert.NotEmpty(maps);
        foreach (var map in maps)
        {
            var definition = catalog.Find(map.Id);
            Assert.NotNull(definition);
            var root = MapXmlDisk.Document(map.MapFile).Root!;

            var flags = root.Element("ctf-flags");
            foreach (var (team, actual) in new[] { ("flag-red", definition.RedBase), ("flag-blue", definition.BlueBase) })
            {
                if (flags?.Element(team) is { } flag) AssertAt(MapXmlDisk.Godot(flag), actual, $"{map.Id} {team}");
                else Assert.Null(actual);
            }

            Assert.Equal(definition.RedBase is not null && definition.BlueBase is not null, service.Supports(map.Id, BattleMode.CTF));

            var points = root.Element("dom-keypoints")?.Elements("dom-keypoint").ToArray() ?? [];
            Assert.Equal(points.Length, definition.Points.Count);
            Assert.Equal(points.Length > 0, service.Supports(map.Id, BattleMode.CP));
            for (var i = 0; i < points.Length; i++)
            {
                AssertAt(MapXmlDisk.Godot(points[i].Element("position")!), definition.Points[i].Position, $"{map.Id} point {definition.Points[i].Id}");
                Assert.Equal(10.0, definition.Points[i].Radius);
            }
        }

        Assert.True(BattleService.IsTeamMode(BattleMode.CP));
    }

    [Fact]
    public void GaradokiSummerAndWinter_HaveTheMeasuredBasesAndPoints()
    {
        var catalog = new ObjectiveMapCatalog();
        foreach (var id in new[] { "garadoki_summer", "garadoki_winter" })
        {
            // <flag-red> (1250, 250, 600) cm and <flag-blue> (-17750, 750, 0) cm, raw positions; three <dom-keypoint>s all named
            // "A" in the file, so A, B, C by document order, 10 m reach each; the lowest collision point is -700 cm.
            var map = catalog.Find(id)!;
            Assert.Equal(new Vector3Dto(12.5, 6, -2.5), map.RedBase);
            Assert.Equal(new Vector3Dto(-177.5, 0, -7.5), map.BlueBase);
            Assert.Equal(
                [new ObjectivePointDefinition("A", new Vector3Dto(-72.5, 0, -2.5), 10),
                    new ObjectivePointDefinition("B", new Vector3Dto(-72.5, 0, 37.5), 10),
                    new ObjectivePointDefinition("C", new Vector3Dto(-92.5, 0, -57.5), 10)],
                map.Points);
            Assert.Equal(-13.0, map.KillHeight);
        }
    }

    private static void AssertAt((double X, double Y, double Z) expected, Vector3Dto? actual, string what)
    {
        Assert.NotNull(actual);
        Assert.True(Math.Abs(actual.X - expected.X) < 1e-5 && Math.Abs(actual.Y - expected.Y) < 1e-5 && Math.Abs(actual.Z - expected.Z) < 1e-5,
            $"{what}: {actual} is not {expected}");
    }

    [Fact]
    public void WireNamesAndPayloadsMatchTheProtocol()
    {
        Assert.Equal("battle.flag.touch", MessageTypes.BattleFlagTouch);
        Assert.Equal("battle.flag.drop", MessageTypes.BattleFlagDrop);
        Assert.Equal("battle.objectives", MessageTypes.BattleObjectives);
        Assert.Equal("battle.round.state", MessageTypes.BattleRoundState);
        Assert.Equal("battle.finished", MessageTypes.BattleFinished);
        Assert.Null(JsonSerializer.Deserialize<BattleFlagDropRequest>("{}", ArenaJson.Options)!.OverGround);
        Assert.False(JsonSerializer.Deserialize<BattleFlagDropRequest>("""{"overGround":false}""", ArenaJson.Options)!.OverGround);
        Assert.Equal("blue", JsonSerializer.Deserialize<BattleFlagTouchRequest>("""{"team":"blue"}""", ArenaJson.Options)!.Team);
        var point = JsonSerializer.Serialize(new ControlPointStateDto("A", Center, 10, null, -5, false, 1, 0, ["p1"], -10, 40), ArenaJson.Options);
        Assert.Contains("\"occupants\":[\"p1\"]", point);
        Assert.Contains("\"progressRate\":-10", point);
        Assert.Contains("\"progressAgeMs\":40", point);
        var round = JsonSerializer.Serialize(new BattleRoundStatePayload("b", 2, BattleRoundPhases.Finished, 900, 0, 10, 42, 3, 1), ArenaJson.Options);
        Assert.Equal("""{"battleId":"b","round":2,"phase":"finished","timeLimitSec":900,"remainingMs":0,"scoreLimit":10,"fund":42,"redScore":3,"blueScore":1}""", round);
    }

    private FlagTouchOutcome Touch(BattleDto battle, string id, Team team, Vector3Dto position, string flagTeam, bool active = true)
        => _service.TouchFlag(battle, new ObjectiveToucher(id, team, HullGeometry.Centre(position, null, Hunter), Hunter.BoundingRadius, active), flagTeam);

    private BattleObjectivesPayload Tick(BattleDto battle, params ObjectiveTank[] tanks) => _service.Tick(battle, tanks)!;

    /// <summary>Runs <paramref name="steps"/> point steps of 100 ms each with the same tanks.</summary>
    private BattleObjectivesPayload Steps(BattleDto battle, int steps, params ObjectiveTank[] tanks)
    {
        _service.Snapshot(battle);
        BattleObjectivesPayload? state = null;
        for (var i = 0; i < steps; i++)
        {
            _time.AdvanceMilliseconds(ObjectiveService.PointStepMs);
            state = Tick(battle, tanks);
        }

        return state ?? Tick(battle, tanks);
    }

    private static ObjectiveTank Tank(string id, Team team, Vector3Dto position, bool alive = true)
        => new(id, team, position, alive, 1, HullGeometry.Centre(position, null, Hunter));

    private static FlagStateDto Flag(BattleObjectivesPayload state, string team) => state.Flags.Single(f => f.Team == team);

    /// <summary>Every player is rank 2 (0-based getRang() 1), so a capture's fund is not the zero of an all-Recruit team.</summary>
    private BattleDto Battle(string id, BattleMode mode, int reds = 2, int blues = 2, string map = "test") => new(id, map, "Test", mode, 16, "r0",
        _time.UtcNow,
        Enumerable.Range(0, reds).Select(i => new PlayerRefDto("r" + i, "Red" + i, Rank: 2)).ToArray(),
        Enumerable.Range(0, blues).Select(i => new PlayerRefDto("b" + i, "Blue" + i, Rank: 2)).ToArray());
}
