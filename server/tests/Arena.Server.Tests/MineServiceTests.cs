using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild (docs/SUPPLIES_SPEC.md §1.7, §3.4): <see cref="MineService"/> on a fake clock — mine.cfg's numbers, the
/// placement's distance from the bases, arming after 2 000 ms, every refusal of a touch in order, exactly one winner, the
/// owner's removal and the silent finish, and the joiner's snapshot with the arming state.
/// </summary>
public sealed class MineServiceTests
{
    private const string Battle = "battle";
    private const string Owner = "owner";
    private const string Victim = "victim";
    private static readonly Vector3Dto Anchor = new(10.0, 1.0, 20.0);
    private readonly FakeTimeProvider _clock = new();
    private readonly MineService _mines;

    public MineServiceTests()
    {
        _mines = new MineService(_clock);
    }

    /// <summary>server-main/configurations/runner/mine.cfg and the impulse the knockback carries (BattleMinesModel.as:277).</summary>
    [Fact]
    public void TheConstants_AreMineCfgs()
    {
        Assert.Equal(2_000, MineService.ArmingDelayMs);             // activationTimeMsec
        Assert.Equal(15.0, MineService.FarVisibilityMetres);        // farVisibilityRadius 1500 cm
        Assert.Equal(5.0, MineService.NearVisibilityMetres);        // nearVisibilityRadius 500 cm
        Assert.Equal(3.9, MineService.ImpactCoeff);                 // impactForce: the original client data's 300 + 30 % (owner, 2026-10-16; docs/MINES_SPEC.md "Mine physics")
        Assert.Equal(6.0, MineService.MinDistanceFromBaseMetres);   // minDistanceFromBase 600 cm
        Assert.Equal(1.0, MineService.TriggerRadiusMetres);         // radius 100 cm
        Assert.Equal(800.0, MineService.DamageMin);                 // minDamage
        Assert.Equal(1_800.0, MineService.DamageMax);               // maxDamage
        Assert.Equal(6_435.0, MineService.Impulse);                 // 3.9 × 1 650 N·s (BASE_IMPACT_FORCE × the 33 ms step)
        Assert.Equal("mine", MineService.KillTurretId);             // kill_tank;…;mine;… (TankKillModel.java:241-243)
    }

    /// <summary>
    /// Final fix pass (ASSUMPTION, <see cref="MineService.MaxMinesPerOwner"/>): one more mine past the limit takes the owner's
    /// oldest off the field with <c>battle.mine.removed</c> "limit"; another owner's mines are untouched.
    /// </summary>
    [Fact]
    public void AMinePastTheOwnersLimit_TakesTheirOldestOffTheField()
    {
        var first = _mines.CommitPlacement(Battle, Owner, null, Anchor);
        var others = _mines.CommitPlacement(Battle, Victim, null, Anchor);
        for (var i = 1; i < MineService.MaxMinesPerOwner; i++) _mines.CommitPlacement(Battle, Owner, null, Anchor);
        _mines.TakeEvents();

        _mines.CommitPlacement(Battle, Owner, null, Anchor);

        var events = _mines.TakeEvents();
        var removed = Assert.IsType<BattleMineRemovedPayload>(Assert.Single(events, e => e.MessageType == MessageTypes.BattleMineRemoved).Payload);
        Assert.Equal((Owner, MineRemovedReasons.Limit, first), (removed.OwnerId, removed.Reason, Assert.Single(removed.MineIds)));
        Assert.Equal(MineService.MaxMinesPerOwner + 1, _mines.CountOf(Battle)); // the owner's 100 and the other owner's one
        Assert.Contains(_mines.Snapshot(Battle)!.Mines, m => m.MineId == others);
    }

    [Fact]
    public void Placement_KeepsItsDistanceFromTheCtfBasesAndEveryCpPoint_ButNotInDmOrTdm()
    {
        var map = new ObjectiveMapDefinition("m", new Vector3Dto(0, 0, 0), new Vector3Dto(100, 0, 0),
            [new ObjectivePointDefinition("A", new Vector3Dto(50, 0, 50))]);
        var limit = MineService.MinDistanceFromBaseMetres - MineService.BaseSlackMetres; // 4.5 m

        Assert.Equal(ErrorCodes.MineNearBase, MineService.CheckPlacement(Dto(BattleMode.CTF), new(limit - 0.01, 0, 0), map));
        Assert.Null(MineService.CheckPlacement(Dto(BattleMode.CTF), new(limit + 0.01, 0, 0), map));
        Assert.Equal(ErrorCodes.MineNearBase, MineService.CheckPlacement(Dto(BattleMode.CTF), new(100, 3, 3), map)); // 3-D
        Assert.Null(MineService.CheckPlacement(Dto(BattleMode.CTF), new(50, 0, 50), map));  // a point is not a CTF base
        Assert.Equal(ErrorCodes.MineNearBase, MineService.CheckPlacement(Dto(BattleMode.CP), new(52, 1, 52), map));
        Assert.Null(MineService.CheckPlacement(Dto(BattleMode.CP), new(0, 0, 0), map));     // a base is not a CP point
        Assert.Null(MineService.CheckPlacement(Dto(BattleMode.DM), new(0, 0, 0), map));
        Assert.Null(MineService.CheckPlacement(Dto(BattleMode.TDM), new(0, 0, 0), map));
        Assert.Null(MineService.CheckPlacement(Dto(BattleMode.CTF), new(0, 0, 0), null));
    }

    [Fact]
    public void AMine_IsPlacedUnarmed_AndArms2000msLater()
    {
        var id = _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        Assert.Equal("mine_0", id);
        var placed = Assert.Single(_mines.TakeEvents());
        Assert.Equal(MessageTypes.BattleMinePlaced, placed.MessageType);
        Assert.Equal(new BattleMinePlacedPayload(Battle, id, Owner, Anchor, 2_000), placed.Payload);

        _clock.AdvanceMilliseconds(1_999);
        _mines.Tick();
        Assert.False(_mines.HasEvents);
        _clock.AdvanceMilliseconds(1);
        _mines.Tick();
        Assert.Equal(new BattleMineArmedPayload(Battle, id), Assert.Single(_mines.TakeEvents()).Payload);
        _mines.Tick();
        Assert.False(_mines.HasEvents); // armed once
        Assert.Equal("mine_1", _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor)); // the battle's own counter
    }

    [Fact]
    public void ATouch_IsRefusedInTheDesignsOrder()
    {
        var id = _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        var ok = Enemy(Anchor);

        Assert.Equal(ErrorCodes.MineNotFound, _mines.Touch(Battle, Victim, "mine_99", ok).Refusal);
        Assert.Equal(ErrorCodes.MineNotFound, _mines.Touch("elsewhere", Victim, id, ok).Refusal);
        Assert.Equal(ErrorCodes.TooSoon, _mines.Touch(Battle, Victim, id, ok).Refusal);          // not armed
        _clock.AdvanceMilliseconds(MineService.ArmingDelayMs - MineService.ArmingToleranceMs); // the 50 ms tolerance
        Assert.Equal(ErrorCodes.UnknownTarget, _mines.Touch(Battle, Owner, id, ok).Refusal);     // its own owner
        Assert.Equal(ErrorCodes.UnknownTarget, _mines.Touch(Battle, Victim, id, ok with { Team = Team.Red }).Refusal); // a teammate
        Assert.Equal(ErrorCodes.NotAlive, _mines.Touch(Battle, Victim, id, ok with { Active = false }).Refusal);
        Assert.Equal(ErrorCodes.StalePose, _mines.Touch(Battle, Victim, id, ok with { BodyCentre = null }).Refusal);
        Assert.Equal(ErrorCodes.StalePose, _mines.Touch(Battle, Victim, id, ok with { PoseAge = TimeSpan.FromMilliseconds(2_501) }).Refusal);

        // Reach: 1 m trigger + the hull's bounding radius (2 m here) + 1.5 m, horizontally; and no higher above the anchor.
        var reach = MineService.TriggerRadiusMetres + 2.0 + MineService.ReachToleranceMetres;
        Assert.Equal(ErrorCodes.TooFar, _mines.Touch(Battle, Victim, id, Enemy(new(Anchor.X + reach + 0.01, Anchor.Y, Anchor.Z))).Refusal);
        Assert.Equal(ErrorCodes.TooFar, _mines.Touch(Battle, Victim, id, Enemy(new(Anchor.X, Anchor.Y + reach + 0.01, Anchor.Z))).Refusal);
        Assert.Equal(1, _mines.CountOf(Battle));

        _mines.TakeEvents();
        var won = _mines.Touch(Battle, Victim, id, Enemy(new(Anchor.X + reach - 0.01, Anchor.Y - 10, Anchor.Z)));
        Assert.True(won.Exploded);
        Assert.Equal((Owner, Anchor), (won.OwnerId, won.Anchor));
        Assert.Equal(new BattleMineExplodedPayload(Battle, id, Owner, Victim, Anchor, MineService.Impulse), Assert.Single(_mines.TakeEvents()).Payload);
        Assert.Equal(ErrorCodes.MineNotFound, _mines.Touch(Battle, Victim, id, ok).Refusal); // gone: exactly one explosion
    }

    [Fact]
    public void InADeathmatch_AnyoneButTheOwnerTriggersIt()
    {
        var id = _mines.CommitPlacement(Battle, Owner, null, Anchor);
        _clock.AdvanceMilliseconds(MineService.ArmingDelayMs);
        Assert.True(_mines.Touch(Battle, Victim, id, Enemy(Anchor) with { Team = Team.Red, TeamMode = false }).Exploded);
    }

    [Fact]
    public async Task SixtyFourParallelTouches_HaveExactlyOneWinner()
    {
        var id = _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        _clock.AdvanceMilliseconds(MineService.ArmingDelayMs);
        var verdicts = await Task.WhenAll(Enumerable.Range(0, 64).Select(i =>
            Task.Run(() => _mines.Touch(Battle, "victim" + i, id, Enemy(Anchor)))));
        Assert.Single(verdicts, v => v.Exploded);
        Assert.Equal(63, verdicts.Count(v => v.Refusal == ErrorCodes.MineNotFound));
    }

    [Fact]
    public void RemoveOwner_TakesOnlyThatOwnersMines_AndAnnouncesOnlyWhenOneWent()
    {
        var first = _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        _mines.CommitPlacement(Battle, Victim, Team.Blue, Anchor);
        var third = _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        _mines.TakeEvents();

        Assert.Equal([first, third], _mines.RemoveOwner(Battle, Owner, MineRemovedReasons.Death).ToArray());
        Assert.Equal(new BattleMineRemovedPayload(Battle, Owner, [first, third], MineRemovedReasons.Death),
            Assert.Single(_mines.TakeEvents()).Payload, new RemovedComparer());
        Assert.Empty(_mines.RemoveOwner(Battle, Owner, MineRemovedReasons.Death)); // none left: nothing sent (P3 D10)
        Assert.False(_mines.HasEvents);
        Assert.Empty(_mines.RemoveOwner(null, Owner, MineRemovedReasons.Leave));
        Assert.Equal(1, _mines.CountOf(Battle));
    }

    [Fact]
    public void ClearBattle_IsSilent_AndDropsItsUnpublishedEventsToo()
    {
        _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        _mines.CommitPlacement("other", Owner, Team.Red, Anchor);
        _mines.ClearBattle(Battle);
        Assert.Equal(0, _mines.CountOf(Battle));
        Assert.Equal("other", Assert.Single(_mines.TakeEvents()).BattleId);
        _clock.AdvanceSeconds(3);
        _mines.Tick();
        Assert.Equal("other", Assert.Single(_mines.TakeEvents()).BattleId); // only the other battle's mine arms
        _mines.ForgetBattle("other");
        Assert.False(_mines.HasMines);
    }

    [Fact]
    public void TheSnapshot_CarriesEachMinesArmingState_InTheOrderTheyWereLaid()
    {
        Assert.Null(_mines.Snapshot(Battle));
        var armed = _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        _clock.AdvanceMilliseconds(2_000);
        _mines.Tick();
        var fresh = _mines.CommitPlacement(Battle, Victim, Team.Blue, new(1, 2, 3));
        _clock.AdvanceMilliseconds(500);

        var snapshot = _mines.Snapshot(Battle)!;
        Assert.Equal(
            [new MineDto(armed, Owner, Anchor, true, 0), new MineDto(fresh, Victim, new(1, 2, 3), false, 1_500)],
            snapshot.Mines);
    }

    // ── fix pass (supplies_fix_srv): the owner's life, the placement guard, the held placed line ──────────────────────

    /// <summary>
    /// Review finding 3: a touch on the mine of an owner who is no longer an active tank is <c>mine_not_found</c> (the
    /// reference removed it at the death, BattleMinesModel.java:84-90) and leaves the mine for the death's own removal.
    /// </summary>
    [Fact]
    public void ATouchOnADeadOwnersMine_IsMineNotFound_AndTheMineIsLeftForItsRemoval()
    {
        var id = _mines.CommitPlacement(Battle, Owner, Team.Red, Anchor);
        _clock.AdvanceMilliseconds(MineService.ArmingDelayMs);
        _mines.Tick();
        _mines.TakeEvents();

        var asked = new List<string>();
        var dead = Enemy(Anchor) with { OwnerOnField = owner => { asked.Add(owner); return false; } };
        Assert.Equal(ErrorCodes.MineNotFound, _mines.Touch(Battle, Victim, id, dead).Refusal);
        Assert.Equal([Owner], asked);
        Assert.Equal(1, _mines.CountOf(Battle));
        Assert.Empty(_mines.TakeEvents());

        var alive = Enemy(Anchor) with { OwnerOnField = _ => true };
        Assert.True(_mines.Touch(Battle, Victim, id, alive).Exploded);
    }

    /// <summary>
    /// Review findings 3 and 5: a placement whose owner left the field or whose round finished since the commit lays nothing
    /// — no mine, no event — and the guard is asked under the mines' lock.
    /// </summary>
    [Fact]
    public void APlacementWhoseOwnerLeftTheFieldSinceTheCommit_LaysNothing()
    {
        Assert.Null(_mines.TryCommitPlacement(Battle, Owner, Team.Red, Anchor, ownerOnField: () => false, holdForAnswer: false));
        Assert.Equal(0, _mines.CountOf(Battle));
        Assert.False(_mines.HasEvents);
        Assert.False(_mines.HasMines);

        Assert.Equal("mine_0", _mines.TryCommitPlacement(Battle, Owner, Team.Red, Anchor, ownerOnField: () => true, holdForAnswer: false));
        Assert.Equal(1, _mines.CountOf(Battle));
    }

    /// <summary>
    /// Review finding 4 (docs/SUPPLIES_SPEC.md §2.4 rule 1): a WebSocket use's <c>battle.mine.placed</c> waits for its owner's
    /// answer — a clock's drain leaves it and every later event of that battle queued in order, another battle's events pass —
    /// and after <see cref="CombatService.HeldForAnswerMaxMs"/> any drain releases it.
    /// </summary>
    [Fact]
    public void AUsesPlacedLine_IsHeldForItsAnswer_WithItsBattlesLaterEventsBehindIt()
    {
        var held = _mines.TryCommitPlacement(Battle, Owner, Team.Red, Anchor, ownerOnField: null, holdForAnswer: true)!;
        _mines.CommitPlacement("other", Victim, Team.Blue, Anchor);
        _mines.RemoveOwner(Battle, Owner, MineRemovedReasons.Death);

        var clock = _mines.TakeEvents();
        Assert.Equal("other", Assert.Single(clock).BattleId);
        Assert.True(_mines.HasEvents);
        Assert.Empty(_mines.TakeEvents(Victim));

        var answer = _mines.TakeEvents(Owner);
        Assert.Equal([MessageTypes.BattleMinePlaced, MessageTypes.BattleMineRemoved], answer.Select(e => e.MessageType));
        Assert.Equal(held, ((BattleMinePlacedPayload)answer[0].Payload).MineId);
        Assert.False(_mines.HasEvents);

        _mines.TryCommitPlacement(Battle, Owner, Team.Red, Anchor, ownerOnField: null, holdForAnswer: true);
        _clock.AdvanceMilliseconds(CombatService.HeldForAnswerMaxMs - 1);
        Assert.Empty(_mines.TakeEvents());
        _clock.AdvanceMilliseconds(1);
        Assert.Single(_mines.TakeEvents()); // never stranded
    }

    private static MineTouchContext Enemy(Vector3Dto centre)
        => new(Active: true, Team: Team.Blue, BodyCentre: centre, PoseAge: TimeSpan.FromMilliseconds(100), BoundingRadius: 2.0, TeamMode: true);

    private static BattleDto Dto(BattleMode mode) => new("b", "m", "Map", mode, 8, "host", DateTime.UtcNow, [], []);

    /// <summary>Records compare their list by reference; this compares the ids.</summary>
    private sealed class RemovedComparer : IEqualityComparer<object>
    {
        public new bool Equals(object? x, object? y)
            => x is BattleMineRemovedPayload a && y is BattleMineRemovedPayload b
               && (a.BattleId, a.OwnerId, a.Reason) == (b.BattleId, b.OwnerId, b.Reason) && a.MineIds.SequenceEqual(b.MineIds);

        public int GetHashCode(object obj) => 0;
    }
}
