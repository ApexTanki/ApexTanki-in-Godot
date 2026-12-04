using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// <see cref="GoldBoxService"/> on a fake clock (goldbox port, owner request of 2026-09-24: TankiVerse parity, DECISIONS
/// X2-X3): the reference's fund threshold (BonusesSpawnService.java:39, :452-467), the region order (:130-154), the
/// 28 000 ms drop (GoldSchedule.java:7), the lifetime (BonusesScheduler.java:21), one winner per box
/// (BattlefieldModel.java:256-271), the pickup validation this port adds, the finish, the supply and the late-join snapshot.
/// </summary>
public sealed class GoldBoxServiceTests
{
    private const string BattleId = "b-gold";
    private static readonly Vector3Dto Low = TestMaps.LowGoldPosition;

    private readonly FakeTimeProvider _clock = new();
    private double _random;
    private readonly GoldBoxService _gold;

    public GoldBoxServiceTests()
    {
        _gold = new GoldBoxService(TestMaps.BonusRegions(), _clock, () => _random);
    }

    // ── the fund threshold ─────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Fund_FirstGoldOfATeamBattle_AtTheFifthOfA700To730Threshold()
    {
        // Math.random() = 0 → nextGoldFund = (int)(700 + 0 * 31) = 700 → 700 / 5 = 140 fund.
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 139);
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, 140);
        var announced = Assert.Single(_gold.TakeEvents());
        Assert.Equal(MessageTypes.BattleGoldAnnounced, announced.MessageType);
        Assert.Equal(BattleNoticeKinds.GoldSoon, announced.NoticeKind);
        Assert.Null(announced.NoticePlayerId);
        var payload = Assert.IsType<GoldAnnouncedPayload>(announced.Payload);
        Assert.Equal(("gold_0", TestMaps.LowGoldRegionIndex, GoldBoxService.AnnounceToDropMs, GoldSources.Fund),
            (payload.BonusId, payload.RegionIndex, payload.DropInMs, payload.Source));
    }

    /// <summary>
    /// Supplies rebuild (goldbox review finding 1): the clock makes every bonus battle's match, so a round that finishes
    /// before any fund step still redraws the next threshold from 7000..7300 (<c>battleFinished</c>, BonusesSpawnService.java:429-434).
    /// </summary>
    [Fact]
    public void AFinishBeforeAnyFundStep_RedrawsTheThresholdFrom7000To7300()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.Tick([battle]);             // the clock's pass makes the match (the first threshold 700 → 140 fund)
        Assert.True(_gold.HasMatch(BattleId));
        _gold.FinishRound(BattleId);
        _gold.ApplyFund(battle, 140);    // below 7000 / 5 = 1400: nothing
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, 1_400);
        Assert.Single(_gold.TakeEvents());
    }

    /// <summary>
    /// Final fix pass (the residual case of the same finding): a round that finishes before the clock's first pass has made
    /// the battle's match still moves the threshold to 7000..7300 — the match made afterwards starts on it.
    /// </summary>
    [Fact]
    public void AFinishBeforeTheMatchExists_StartsTheMatchOnThe7000To7300Threshold()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.FinishRound(BattleId);      // the hub handles the finish before TickLive, in the pass that would make the match
        Assert.False(_gold.HasMatch(BattleId));
        _gold.Tick([battle]);
        _gold.ApplyFund(battle, 140);    // the first threshold would have announced here
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, 1_400);
        Assert.Single(_gold.TakeEvents());
    }

    [Fact]
    public void Fund_DeathmatchDividesByTwenty_AndTheTopOfTheRandomRangeIs730()
    {
        // Math.random() → 1⁻: (int)(700 + 0.9999 * 31) = 730 → 730 / 20 = 36 (integer division, :460).
        _random = 0.9999;
        var battle = Battle(BattleMode.DM);
        _gold.ApplyFund(battle, 35);
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, 36);
        Assert.Single(_gold.TakeEvents());
    }

    [Fact]
    public void Fund_AccumulatesTheWholeCrystalDifferencesOfEveryStep_AndLaterThresholdsAre7000To7300()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.CTF);
        // Kills of rank-0 killers: 1.974 fund each (TankKillModel.java:354 × 42); the wire's (int) steps are 1, 3, 5, …
        var fund = 0.0;
        var steps = 0;
        while (_gold.TakeEvents().Length == 0)
        {
            fund += (0.037 + 0.01) * BattleRoundService.FundScale;
            _gold.ApplyFund(battle, (int)fund);
            steps++;
        }

        Assert.Equal(71, steps); // (int)(71 × 1.974) = 140 ≥ 700 / 5
        // The next threshold is 7000 / 5 = 1400 more whole crystals, counted from the gold's step.
        var atGold = (int)fund;
        _gold.ApplyFund(battle, atGold + 1399);
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, atGold + 1400);
        Assert.Single(_gold.TakeEvents());
    }

    [Fact]
    public void Fund_TheThresholdResets_EvenWhenNoGoldRegionIsFree()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM, TestMaps.NoGoldMap);
        _gold.ApplyFund(battle, 140);
        Assert.Empty(_gold.TakeEvents()); // "Regions for gold do not exist" (:200-203) — nothing announced
        _gold.ApplyFund(battle, 140 + 1399);
        Assert.Empty(_gold.TakeEvents());
        Assert.Null(_gold.Snapshot(BattleId));
    }

    [Fact]
    public void Fund_WithoutSupplyBoxes_StillAnnouncesGold()
    {
        var battle = Battle(BattleMode.TDM) with { ProBattle = true, Bonuses = false };
        _gold.ApplyFund(battle, 140);
        Assert.Single(_gold.TakeEvents());
        Assert.Null(_gold.ReserveSupplyDrop(battle, "p1", out _));
        Assert.False(GoldBoxService.BonusesEnabled(battle));
    }

    // ── regions, drop, lifetime ────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Regions_TheFirstFreeInMapOrder_UsedUntilTaken_ThenFreeAgain()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 140);
        _gold.ApplyFund(battle, 140 + 1400);
        _gold.ApplyFund(battle, 140 + 2800); // a third: both gold regions are in use → nothing
        var announced = _gold.TakeEvents().Select(e => (GoldAnnouncedPayload)e.Payload).ToArray();
        Assert.Equal([TestMaps.LowGoldRegionIndex, TestMaps.HighGoldRegionIndex], announced.Select(a => a.RegionIndex).ToArray());
        Assert.Equal(["gold_0", "gold_1"], announced.Select(a => a.BonusId).ToArray());

        Drop(battle);
        Assert.Null(_gold.TryTake(BattleId, "p1", "One", "gold_0", Reaching(Low)));
        _gold.TakeEvents();
        _gold.ApplyFund(battle, 140 + 4200);
        var next = (GoldAnnouncedPayload)Assert.Single(_gold.TakeEvents()).Payload;
        Assert.Equal((TestMaps.LowGoldRegionIndex, "gold_2"), (next.RegionIndex, next.BonusId));
    }

    [Fact]
    public void Drop_ExactlyAfter28000Ms_WithTheReferenceLifetime()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 140);
        _gold.TakeEvents();
        _clock.AdvanceMilliseconds(GoldBoxService.AnnounceToDropMs - 1);
        _gold.Tick([battle]);
        Assert.Empty(_gold.TakeEvents());
        Assert.Equal(1, Assert.Single(_gold.Snapshot(BattleId)!.Pending).DropInMs);

        _clock.AdvanceMilliseconds(1);
        _gold.Tick([battle]);
        var spawned = Assert.Single(_gold.TakeEvents());
        Assert.Equal(MessageTypes.BattleBonusSpawned, spawned.MessageType);
        Assert.Null(spawned.NoticeKind);
        var payload = Assert.IsType<BonusSpawnedPayload>(spawned.Payload);
        Assert.Equal((BonusKinds.Gold, 9_997_750, 0), (payload.Kind, payload.LifetimeMs, payload.AgeMs));
        Assert.Equal(new Vector3Dto(-12.5, 1, -37.5), payload.Position);
    }

    [Fact]
    public void Expiry_RemovesTheBoxAtTheEndOfItsLifetime_AndFreesItsRegion()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 140);
        Drop(battle);
        _gold.TakeEvents();
        _clock.AdvanceMilliseconds(GoldBoxService.LifetimeMs - 1);
        _gold.Tick([battle]);
        Assert.Empty(_gold.TakeEvents());
        _clock.AdvanceMilliseconds(1);
        _gold.Tick([battle]);
        var removed = Assert.IsType<BonusRemovedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal(("gold_0", BonusRemovedReasons.Expired), (removed.BonusId, removed.Reason));
        Assert.Null(_gold.Snapshot(BattleId));
        // The region is free again (the reference keeps it locked, BonusesScheduler.java:33-43 — not copied).
        _gold.ApplyFund(battle, 140 + 1400);
        Assert.Equal(TestMaps.LowGoldRegionIndex, ((GoldAnnouncedPayload)Assert.Single(_gold.TakeEvents()).Payload).RegionIndex);
    }

    // ── pickup ─────────────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Take_TheWinnerIsPaidOnceWithItsLine_ASecondTakeFindsNothing()
    {
        var battle = DroppedGold();
        Assert.Null(_gold.TryTake(BattleId, "p1", "One", "gold_0", Reaching(Low)));
        var taken = Assert.Single(_gold.TakeEvents());
        Assert.Equal(MessageTypes.BattleBonusTaken, taken.MessageType);
        Assert.Equal((BattleNoticeKinds.GoldTaken, "p1", "One"), (taken.NoticeKind, taken.NoticePlayerId, taken.NoticePlayerName));
        Assert.Equal(("p1", 1000), (taken.CreditPlayerId, taken.CreditCrystals));
        var payload = Assert.IsType<BonusTakenPayload>(taken.Payload);
        Assert.Equal(("gold_0", "p1", 1000), (payload.BonusId, payload.PlayerId, payload.Crystals));

        Assert.Equal(ErrorCodes.BonusNotFound, _gold.TryTake(BattleId, "p2", "Two", "gold_0", Reaching(Low)));
        Assert.Empty(_gold.TakeEvents());
        Assert.Null(_gold.Snapshot(battle.Id));
    }

    [Fact]
    public void Take_UnderConcurrency_ExactlyOneWinner()
    {
        DroppedGold();
        var results = new string?[64];
        Parallel.For(0, results.Length, i => results[i] = _gold.TryTake(BattleId, "p" + i, "P" + i, "gold_0", Reaching(Low)));
        Assert.Single(results, r => r is null);
        Assert.Equal(63, results.Count(r => r == ErrorCodes.BonusNotFound));
        Assert.Single(_gold.TakeEvents(), e => e.MessageType == MessageTypes.BattleBonusTaken);
    }

    [Fact]
    public void Take_IsRefused_ForATankThatIsNotActive_WithoutAFreshPose_OrOutOfReach()
    {
        DroppedGold();
        // Decision R6: dead, joining or phantom tanks pick up nothing.
        Assert.Equal(ErrorCodes.NotAlive, _gold.TryTake(BattleId, "p1", null, "gold_0", Reaching(Low) with { Active = false }));
        Assert.Equal(ErrorCodes.StalePose, _gold.TryTake(BattleId, "p1", null, "gold_0", new GoldTakeContext(true, null, 3.0, null)));
        Assert.Equal(ErrorCodes.StalePose, _gold.TryTake(BattleId, "p1", null, "gold_0",
            Reaching(Low) with { PoseAge = GoldBoxService.PoseMaxAge + TimeSpan.FromMilliseconds(1) }));
        // 3 m bounding radius + 1.06 + 0.45 + 1.5 = 6.01 m from the 5 m footprint's edge is the limit.
        Assert.Equal(ErrorCodes.TooFar, _gold.TryTake(BattleId, "p1", null, "gold_0", Reaching(new Vector3Dto(-12.5, 0.74, -37.5 - 2.5 - 6.1))));
        Assert.Equal(ErrorCodes.BonusNotFound, _gold.TryTake(BattleId, "p1", null, "gold_9", Reaching(Low)));
        Assert.Equal(ErrorCodes.BonusNotFound, _gold.TryTake("other-battle", "p1", null, "gold_0", Reaching(Low)));
        // None of those took it.
        Assert.Null(_gold.TryTake(BattleId, "p1", null, "gold_0", Reaching(new Vector3Dto(-12.5, 0.74, -37.5 - 2.5 - 5.9))));
    }

    [Fact]
    public void Take_OfABoxStillHighInTheAir_IsRefusedUntilItHasComeDownFarEnough()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 140);
        _gold.ApplyFund(battle, 140 + 1400); // the second gold: the high region, released at y = 41
        Drop(battle);
        var underIt = new Vector3Dto(12.5, 18.74, 37.5); // a tank on a floor at the region's bottom (18 m)
        // Released at 41: bottom 40.25; the tank reaches 18.74 + 3 + 1.5 = 23.24 → 17.01 m to fall at 1.5 m/s = 11.34 s.
        Assert.Equal(ErrorCodes.TooFar, _gold.TryTake(BattleId, "p1", null, "gold_1", Reaching(underIt)));
        _clock.AdvanceMilliseconds(11_300);
        Assert.Equal(ErrorCodes.TooFar, _gold.TryTake(BattleId, "p1", null, "gold_1", Reaching(underIt)));
        _clock.AdvanceMilliseconds(100);
        Assert.Null(_gold.TryTake(BattleId, "p1", null, "gold_1", Reaching(underIt)));
        // A tank far above the release point is never in reach.
        Assert.Equal(ErrorCodes.TooFar, _gold.TryTake(BattleId, "p1", null, "gold_0", Reaching(Low with { Y = 10 })));
    }

    // ── finish, sweep, snapshot ────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Finish_RemovesAnnouncedAndDroppedGolds_AndResetsTheFund()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 140);
        Drop(battle);
        _gold.ApplyFund(battle, 140 + 1400); // announced, not dropped
        _gold.TakeEvents();

        _gold.FinishRound(BattleId);
        var removed = _gold.TakeEvents().Select(e => (BonusRemovedPayload)e.Payload).ToArray();
        Assert.Equal([("gold_1", BonusRemovedReasons.Finish), ("gold_0", BonusRemovedReasons.Finish)],
            removed.Select(r => (r.BonusId, r.Reason)).ToArray());
        Assert.Null(_gold.Snapshot(BattleId));
        // The cancelled gold never drops (the reference's GoldSchedule thread would still drop it — fixed).
        _clock.AdvanceSeconds(30);
        _gold.Tick([battle]);
        Assert.Empty(_gold.TakeEvents());
        // battleFinished: prevFund = 0, goldFund = 0, next threshold 7000..7300 → the new round's fund counts from 0.
        _gold.ApplyFund(battle, 1399);
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, 1400);
        Assert.Equal(TestMaps.LowGoldRegionIndex, ((GoldAnnouncedPayload)Assert.Single(_gold.TakeEvents()).Payload).RegionIndex);
    }

    [Fact]
    public void ForgetBattle_AndTickOverTheLiveBattles_DropEverythingOfAGoneBattle()
    {
        var battle = DroppedGold();
        _gold.ForgetBattle(battle.Id);
        Assert.Null(_gold.Snapshot(battle.Id));

        var again = DroppedGold();
        _gold.Tick([]);
        Assert.Null(_gold.Snapshot(again.Id));
        Assert.Empty(_gold.TakeEvents()); // nobody is left to tell
    }

    [Fact]
    public void Snapshot_CarriesTheTimeLeftOfAnAnnouncement_AndTheAgeOfABox()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 140);
        Drop(battle);
        _clock.AdvanceMilliseconds(1_500);
        _gold.ApplyFund(battle, 140 + 1400);
        _clock.AdvanceMilliseconds(10_000);
        var snapshot = _gold.Snapshot(BattleId)!;
        var pending = Assert.Single(snapshot.Pending);
        Assert.Equal(("gold_1", 18_000, TestMaps.HighGoldRegionIndex), (pending.BonusId, pending.DropInMs, pending.RegionIndex));
        var box = Assert.Single(snapshot.Bonuses);
        Assert.Equal(("gold_0", 11_500), (box.BonusId, box.AgeMs));
        Assert.Equal(new Vector3Dto(-15, -22, -40), box.RegionMin);
        Assert.Equal(new Vector3Dto(-10, -19, -35), box.RegionMax);
    }

    // ── the Gold Box supply ────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Supply_ReservesTheRegionWhileSpending_AnnouncesWithTheDroppedLineAndNoSoonLine()
    {
        var battle = Battle(BattleMode.TDM);
        Assert.Null(_gold.ReserveSupplyDrop(battle, "p1", out var reservation));
        Assert.Equal(TestMaps.LowGoldRegionIndex, reservation!.RegionIndex);
        Assert.Empty(_gold.TakeEvents());
        // Held: a fund gold announced meanwhile takes the next region.
        Assert.Null(_gold.ReserveSupplyDrop(battle, "p2", out var second));
        Assert.Equal(TestMaps.HighGoldRegionIndex, second!.RegionIndex);
        Assert.Equal(ErrorCodes.NoGoldRegion, _gold.ReserveSupplyDrop(battle, "p3", out _));
        _gold.ReleaseSupplyDrop(second);

        Assert.True(_gold.CommitSupplyDrop(reservation, "One"));
        var announced = Assert.Single(_gold.TakeEvents());
        Assert.Equal((BattleNoticeKinds.GoldDropped, "p1", "One"), (announced.NoticeKind, announced.NoticePlayerId, announced.NoticePlayerName));
        var payload = Assert.IsType<GoldAnnouncedPayload>(announced.Payload);
        Assert.Equal((GoldSources.Supply, "p1", "One", 28_000), (payload.Source, payload.PlayerId, payload.PlayerName, payload.DropInMs));
        Assert.False(_gold.CommitSupplyDrop(reservation, "One")); // one reservation, one gold
    }

    [Fact]
    public void Supply_OnAMapWithoutGoldRegions_IsRefused_AndACommitAfterTheFinishAnnouncesNothing()
    {
        Assert.Equal(ErrorCodes.NoGoldRegion, _gold.ReserveSupplyDrop(Battle(BattleMode.DM, TestMaps.NoGoldMap, "b-nogold"), "p1", out var none));
        Assert.Null(none);

        var battle = Battle(BattleMode.TDM);
        Assert.Null(_gold.ReserveSupplyDrop(battle, "p1", out var reservation));
        _gold.FinishRound(BattleId);
        Assert.False(_gold.CommitSupplyDrop(reservation!, "One"));
        Assert.Empty(_gold.TakeEvents());
        // …and the region is not left held.
        Assert.Null(_gold.ReserveSupplyDrop(battle, "p1", out var again));
        Assert.Equal(TestMaps.LowGoldRegionIndex, again!.RegionIndex);
    }

    // ── map settings: Goldboxes Off, once "Dropzones Off" (owner request of 2026-09-24; no gold box at all since 2026-09-30) ────────

    [Fact]
    public void GoldOff_DisablesFundAndCommandDrops()
    {
        var battle = Battle(BattleMode.TDM) with { GoldDropZones = false };
        _gold.ApplyFund(battle, 10000);
        Assert.Empty(_gold.TakeEvents());
        Assert.Equal(0, _gold.SpawnGold(battle, 2));
        Assert.Null(_gold.Snapshot(BattleId));
    }

    [Fact]
    public void GoldOff_DoesNotLeavePendingGoldAcrossRoundFinish()
    {
        var battle = Battle(BattleMode.TDM) with { GoldDropZones = false, Bonuses = false };
        _gold.ApplyFund(battle, 10000);
        Drop(battle);
        _gold.FinishRound(BattleId);
        Assert.Empty(_gold.TakeEvents());
        Assert.Null(_gold.Snapshot(BattleId));
    }

    [Fact]
    public void GoldOff_RefusesSupplyWithoutAReservation()
    {
        var battle = Battle(BattleMode.TDM) with { GoldDropZones = false };
        Assert.Equal(ErrorCodes.NoGoldRegion, _gold.ReserveSupplyDrop(battle, "p1", out var reservation));
        Assert.Null(reservation);
        Assert.Empty(_gold.TakeEvents());
    }

    [Fact]
    public void DropZonesOn_TheAnnouncementIsBroadcast_AsBefore()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        Assert.True(battle.GoldDropZones);
        _gold.ApplyFund(battle, 140);
        Assert.True(Assert.Single(_gold.TakeEvents()).Broadcast);
        Assert.Single(_gold.Snapshot(BattleId)!.Pending);
    }

    [Fact]
    public void BonusBoxesOff_DoesNotDisableGoldInNonProBattles()
    {
        var battle = Battle(BattleMode.TDM) with { ProBattle = false, Bonuses = false };
        Assert.False(GoldBoxService.BonusesEnabled(battle));
        Assert.Equal(2, _gold.SpawnGold(battle, 2));
        Assert.Equal(2, _gold.TakeEvents().Length);
    }

    [Fact]
    public void RandomRegion_CanSelectEitherFreeZone_AndNeverDuplicatesAnOccupiedZone()
    {
        var battle = Battle(BattleMode.TDM);
        _random = 0.99;
        Assert.Equal(1, _gold.SpawnGold(battle, 1));
        Assert.Equal(TestMaps.HighGoldRegionIndex, ((GoldAnnouncedPayload)Assert.Single(_gold.TakeEvents()).Payload).RegionIndex);
        Assert.Equal(1, _gold.SpawnGold(battle, 1));
        Assert.Equal(TestMaps.LowGoldRegionIndex, ((GoldAnnouncedPayload)Assert.Single(_gold.TakeEvents()).Payload).RegionIndex);
        Assert.Equal(0, _gold.SpawnGold(battle, 1));
    }

    // ── helpers ────────────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>A battle on <paramref name="mapId"/> with gold announced from the fund and dropped: box "gold_0" on the low region.</summary>
    private BattleDto DroppedGold(string mapId = TestMaps.Default)
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM, mapId);
        _gold.ApplyFund(battle, 140);
        Drop(battle);
        _gold.TakeEvents();
        return battle;
    }

    private void Drop(BattleDto battle)
    {
        _clock.AdvanceMilliseconds(GoldBoxService.AnnounceToDropMs);
        _gold.Tick([battle]);
    }

    /// <summary>An active tank whose body centre is <paramref name="centre"/>, 3 m bounding radius, a pose 50 ms old.</summary>
    private static GoldTakeContext Reaching(Vector3Dto centre) => new(true, centre, 3.0, TimeSpan.FromMilliseconds(50));

    private static BattleDto Battle(BattleMode mode, string mapId = TestMaps.Default, string id = BattleId)
        => new(id, mapId, "Test", mode, 8, "host", DateTime.UtcNow,
            [new PlayerRefDto("p1", "One")], [new PlayerRefDto("p2", "Two")]);
}
