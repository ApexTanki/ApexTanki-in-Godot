using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Containers from the sky (owner request of 2026-10-14: "like the gold box: the siren first, then it drops — sometimes an
/// ordinary gold box, sometimes a container"; then "gold box drop chance 30 %, container 15 %"; docs/DROP_ZONES_SPEC.md §11),
/// <see cref="GoldBoxService"/> on a fake clock: a trigger of the battle FUND is rolled — gold, a container or nothing
/// (<see cref="GoldBoxService.FundDropRoll"/>) — and a container is announced with the gold box's whole flow — <c>container_soon</c> and its
/// siren, <c>battle.gold.announced</c> with <c>kind</c> container, 28 s, a gold region, the fall — and only a fund drop is rolled
/// (<c>/dropgold</c> and the Gold Box supply stay gold). Its take pays nothing, gives no effect, names the taker for the garage
/// grant and posts the "has taken the container" line; the finish, the expiry and the late-join snapshot treat it like a gold box;
/// a service built without containers behaves exactly as before.
/// </summary>
public sealed class ContainerDropTests
{
    private const string BattleId = "b-cont";

    private readonly FakeTimeProvider _clock = new();
    private double _random;
    private bool _pick = true;
    /// <summary>True: the fund's roll comes out as NOTHING (neither a gold box nor a container).</summary>
    private bool _nothing;
    private int _picks;
    private readonly GoldBoxService _gold;

    public ContainerDropTests()
    {
        // random 0 → the first gold threshold 700 (/5 = 140 fund in a team battle), and the first free gold region (index 1).
        _gold = new GoldBoxService(TestMaps.BonusRegions(), _clock, () => _random, fundDrop: () =>
        {
            _picks++;
            return _nothing ? null : _pick ? BonusKinds.Container : BonusKinds.Gold;
        });
    }

    // ── the roll ───────────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void AFundDrop_RolledAsAContainer_IsAnnouncedWithTheGoldBoxsSirenAndFlow()
    {
        _random = 0.0;
        _pick = true;
        _gold.ApplyFund(Battle(BattleMode.TDM), 140);
        var announced = Assert.Single(_gold.TakeEvents());
        Assert.Equal(MessageTypes.BattleGoldAnnounced, announced.MessageType);
        Assert.Equal(BattleNoticeKinds.ContainerSoon, announced.NoticeKind);
        Assert.Null(announced.NoticePlayerId);
        var payload = Assert.IsType<GoldAnnouncedPayload>(announced.Payload);
        Assert.Equal((BonusKinds.Container, "container_0", TestMaps.LowGoldRegionIndex, GoldBoxService.AnnounceToDropMs, GoldSources.Fund),
            (payload.Kind, payload.BonusId, payload.RegionIndex, payload.DropInMs, payload.Source));
    }

    [Fact]
    public void AFundDrop_NotRolledAsAContainer_IsTheOrdinaryGoldBox()
    {
        _random = 0.0;
        _pick = false;
        _gold.ApplyFund(Battle(BattleMode.TDM), 140);
        var announced = Assert.Single(_gold.TakeEvents());
        Assert.Equal(BattleNoticeKinds.GoldSoon, announced.NoticeKind);
        var payload = Assert.IsType<GoldAnnouncedPayload>(announced.Payload);
        Assert.Equal((BonusKinds.Gold, "gold_0"), (payload.Kind, payload.BonusId));
    }

    [Fact]
    public void OnlyAFundTrigger_IsRolled_TheCommandAndTheSupplyAreGoldByName()
    {
        _random = 0.0;
        _pick = true;
        var battle = Battle(BattleMode.TDM);

        Assert.Equal(1, _gold.SpawnGold(battle, 1));                      // /dropgold
        var command = Assert.IsType<GoldAnnouncedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal((BonusKinds.Gold, GoldSources.Command), (command.Kind, command.Source));

        Assert.Null(_gold.ReserveSupplyDrop(battle, "p1", out var reservation)); // the Gold Box supply
        Assert.True(_gold.CommitSupplyDrop(reservation!, "One"));
        var supply = Assert.Single(_gold.TakeEvents());
        Assert.Equal(BattleNoticeKinds.GoldDropped, supply.NoticeKind);
        Assert.Equal(BonusKinds.Gold, Assert.IsType<GoldAnnouncedPayload>(supply.Payload).Kind);
        Assert.Equal(0, _picks);

        // Both gold regions are now in use: the fund's trigger is rolled (once) and finds no region to put the box in.
        _gold.ApplyFund(battle, 140);
        Assert.Empty(_gold.TakeEvents());
        Assert.Equal(1, _picks);
    }

    // ── /dropcont (owner request of 2026-10-14) ────────────────────────────────────────────────────────────────────────

    [Fact]
    public void SpawnContainer_AnnouncesAContainerWithTheGoldBoxsFlow_SourceCommand_AndRollsNothing()
    {
        _random = 0.0;
        _pick = false; // the fund's roll would have made it gold: the command does not ask
        var battle = Battle(BattleMode.TDM);

        Assert.Equal(1, _gold.SpawnContainer(battle, 1));

        var announced = Assert.Single(_gold.TakeEvents());
        Assert.Equal(MessageTypes.BattleGoldAnnounced, announced.MessageType);
        Assert.Equal(BattleNoticeKinds.ContainerSoon, announced.NoticeKind);
        Assert.Null(announced.NoticePlayerId);
        var payload = Assert.IsType<GoldAnnouncedPayload>(announced.Payload);
        Assert.Equal(("container_0", BonusKinds.Container, TestMaps.LowGoldRegionIndex, GoldBoxService.AnnounceToDropMs, GoldSources.Command),
            (payload.BonusId, payload.Kind, payload.RegionIndex, payload.DropInMs, payload.Source));
        Assert.Null(payload.PlayerId);
        Assert.Equal(0, _picks);

        // ... and it falls 28 s later as a container.
        _clock.AdvanceMilliseconds(GoldBoxService.AnnounceToDropMs);
        _gold.Tick([battle]);
        var spawned = Assert.IsType<BonusSpawnedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal(("container_0", BonusKinds.Container), (spawned.BonusId, spawned.Kind));
    }

    [Fact]
    public void SpawnContainer_StopsAtTheFreeGoldRegions_SharedWithTheGoldBoxes_AndLeavesTheFundAlone()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.DM);

        Assert.Equal(1, _gold.SpawnGold(battle, 1));       // gold_0 holds the first region
        Assert.Equal(1, _gold.SpawnContainer(battle, 5));  // only one is left
        var kinds = _gold.TakeEvents().Select(e => Assert.IsType<GoldAnnouncedPayload>(e.Payload)).Select(p => (p.BonusId, p.Kind)).ToArray();
        Assert.Equal([("gold_0", BonusKinds.Gold), ("container_1", BonusKinds.Container)], kinds);
        Assert.Equal(0, _gold.SpawnContainer(battle, 1));
        Assert.Empty(_gold.TakeEvents());
        // The fund still counts from zero: a DM drop at 35 fund (700 / 20) has no region and announces nothing.
        _gold.ApplyFund(battle, 35);
        Assert.Empty(_gold.TakeEvents());
    }

    [Theory]
    [InlineData(0)]
    [InlineData(-3)]
    public void SpawnContainer_WithANonPositiveCount_AnnouncesNothing(int count)
        => Assert.Equal(0, _gold.SpawnContainer(Battle(BattleMode.TDM), count));

    [Fact]
    public void SpawnContainer_InABattleWithGoldboxesOff_OrOnAMapWithoutGoldRegions_AnnouncesNothing()
    {
        Assert.Equal(0, _gold.SpawnContainer(Battle(BattleMode.TDM) with { GoldDropZones = false }, 1));
        Assert.Equal(0, _gold.SpawnContainer(Battle(BattleMode.TDM, TestMaps.NoGoldMap), 1));
        Assert.Empty(_gold.TakeEvents());
    }

    [Fact]
    public void ABattleWithGoldboxesOff_DropsNoContainer_AndRollsNothing()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM) with { GoldDropZones = false };
        _gold.ApplyFund(battle, 100_000);
        Assert.Empty(_gold.TakeEvents());
        Assert.Equal(0, _picks);
    }

    [Fact]
    public void ANoGoldMap_HasNoContainer()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM, TestMaps.NoGoldMap);
        _gold.ApplyFund(battle, 100_000);
        Assert.Empty(_gold.TakeEvents());
    }

    // ── the chances (owner request of 2026-10-14: gold box 30 %, container 15 %) ────────────────────────────────────────

    [Fact]
    public void AFundTrigger_RolledAsNothing_DropsNothing_AndTheFundStartsAgain()
    {
        _random = 0.0;
        _nothing = true;
        var battle = Battle(BattleMode.TDM);
        _gold.ApplyFund(battle, 140);                   // the first threshold (700 / 5): rolled, nothing
        Assert.Empty(_gold.TakeEvents());
        Assert.Null(_gold.Snapshot(BattleId));
        Assert.Equal(1, _picks);

        // The accumulator and the threshold reset as for a drop with no region: the next one is the later 7000 / 5 = 1400.
        _nothing = false;
        _pick = false;
        _gold.ApplyFund(battle, 140 + 1_399);
        Assert.Empty(_gold.TakeEvents());
        _gold.ApplyFund(battle, 140 + 1_400);
        var announced = Assert.IsType<GoldAnnouncedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal(BonusKinds.Gold, announced.Kind);
        Assert.Equal(2, _picks);
    }

    [Theory]
    [InlineData(0.0, BonusKinds.Gold)]
    [InlineData(0.2999, BonusKinds.Gold)]
    [InlineData(0.30, BonusKinds.Container)]
    [InlineData(0.4499, BonusKinds.Container)]
    [InlineData(0.45, null)]
    [InlineData(0.9999, null)]
    public void FundDropRoll_Splits_ThirtyPercentGold_FifteenPercentContainer_TheRestNothing(double value, string? expected)
    {
        var roll = GoldBoxService.FundDropRoll(GoldBoxService.DefaultGoldBoxChance, GoldBoxService.DefaultContainerChance, () => value);
        Assert.Equal(expected, roll());
    }

    [Fact]
    public void TheDefaultChances_AreThirtyAndFifteenPercent_AndTheOptionsCarryThem()
    {
        Assert.Equal((0.30, 0.15), (GoldBoxService.DefaultGoldBoxChance, GoldBoxService.DefaultContainerChance));
        var options = new Arena.Server.Options.BattlesOptions();
        Assert.Equal((0.30, 0.15), (options.GoldBoxChance, options.ContainerChance));
    }

    [Theory]
    [InlineData(2.0, 0.5, 0.5, BonusKinds.Gold)]       // a gold chance above 1 is 1: always gold, no room for a container
    [InlineData(0.7, 0.7, 0.8, BonusKinds.Container)]  // the container's share is cut to what is left (0.3): 0.7..1.0
    [InlineData(0.0, 0.0, 0.0, null)]                  // both off: never a drop
    [InlineData(-1.0, 0.2, 0.1, BonusKinds.Container)] // a negative chance is 0
    [InlineData(double.NaN, 0.2, 0.1, BonusKinds.Container)]
    public void FundDropRoll_ClampsTheChancesToTheUnitInterval(double gold, double container, double value, string? expected)
        => Assert.Equal(expected, GoldBoxService.FundDropRoll(gold, container, () => value)());

    [Fact]
    public void ManyRolls_LandNearTheChances()
    {
        var roll = GoldBoxService.FundDropRoll(0.30, 0.15, new Random(12345).NextDouble);
        var gold = 0;
        var container = 0;
        var nothing = 0;
        for (var i = 0; i < 20_000; i++)
        {
            switch (roll())
            {
                case BonusKinds.Gold: gold++; break;
                case BonusKinds.Container: container++; break;
                default: nothing++; break;
            }
        }

        Assert.InRange(gold / 20_000.0, 0.28, 0.32);
        Assert.InRange(container / 20_000.0, 0.13, 0.17);
        Assert.InRange(nothing / 20_000.0, 0.53, 0.57);
    }

    [Fact]
    public void AServiceBuiltWithoutContainers_NeverRollsOne_AndDrawsTheRandomValuesItAlwaysDid()
    {
        var draws = 0;
        var plain = new GoldBoxService(TestMaps.BonusRegions(), _clock, () => { draws++; return 0.0; });
        plain.ApplyFund(Battle(BattleMode.TDM), 100_000);
        var announced = Assert.IsType<GoldAnnouncedPayload>(Assert.Single(plain.TakeEvents()).Payload);
        Assert.Equal(BonusKinds.Gold, announced.Kind);
        // The first gold threshold at the match, the pick of the gold's region, the next threshold at the gold — nothing for containers.
        Assert.Equal(3, draws);
    }

    // ── the drop and the take ──────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void After28Seconds_TheContainerFalls_LikeAGoldBox_FromTheRegionsReleasePoint()
    {
        AnnounceContainer();
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs - 1));
        _gold.Tick([Battle(BattleMode.TDM)]);
        Assert.Empty(_gold.TakeEvents());
        _clock.Advance(TimeSpan.FromMilliseconds(1));
        _gold.Tick([Battle(BattleMode.TDM)]);
        var spawned = Assert.IsType<BonusSpawnedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal((BonusKinds.Container, "container_0", TestMaps.LowGoldRegionIndex, GoldBoxService.LifetimeMs, 0),
            (spawned.Kind, spawned.BonusId, spawned.RegionIndex, spawned.LifetimeMs, spawned.AgeMs));
        Assert.Equal(new Vector3Dto(-12.5, 1, -37.5), spawned.Position);
    }

    [Fact]
    public void ATake_PaysNothing_GivesNoEffect_AndNamesTheTakerForTheGrant()
    {
        var id = DropContainer();
        Assert.Null(_gold.TryTake(BattleId, "p1", "One", id, Reaching(TestMaps.LowGoldPosition)));
        var taken = Assert.Single(_gold.TakeEvents());
        Assert.Equal(MessageTypes.BattleBonusTaken, taken.MessageType);
        Assert.Equal(BattleNoticeKinds.ContainerTaken, taken.NoticeKind);
        Assert.Equal(("p1", "One"), (taken.NoticePlayerId, taken.NoticePlayerName));
        Assert.Equal("p1", taken.GrantContainerPlayerId);
        Assert.Null(taken.CreditPlayerId);
        Assert.Equal(0, taken.CreditCrystals);
        Assert.Null(taken.DropEffectId);
        Assert.Null(taken.DropEffectPlayerId);
        var payload = Assert.IsType<BonusTakenPayload>(taken.Payload);
        Assert.Equal((id, BonusKinds.Container, "p1", 0), (payload.BonusId, payload.Kind, payload.PlayerId, payload.Crystals));
    }

    [Fact]
    public void OnlyTheFirstTake_Wins_AndTheRegionIsFreeAgain()
    {
        var id = DropContainer();
        var at = Reaching(TestMaps.LowGoldPosition);
        Assert.Null(_gold.TryTake(BattleId, "p1", "One", id, at));
        Assert.Equal(ErrorCodes.BonusNotFound, _gold.TryTake(BattleId, "p2", "Two", id, at));
        Assert.Single(_gold.TakeEvents());
        Assert.Null(_gold.Snapshot(BattleId)); // nothing out, nothing announced

        // The region is free again: the next fund drop (the later threshold 7000 / 5 = 1400) is announced into it.
        _pick = false;
        _gold.ApplyFund(Battle(BattleMode.TDM), 140 + 1_400);
        var next = Assert.IsType<GoldAnnouncedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal((BonusKinds.Gold, TestMaps.LowGoldRegionIndex), (next.Kind, next.RegionIndex));
    }

    [Fact]
    public void ATakeOfAContainerStillBeingAnnounced_FindsNothing()
    {
        AnnounceContainer();
        Assert.Equal(ErrorCodes.BonusNotFound, _gold.TryTake(BattleId, "p1", "One", "container_0", Reaching(TestMaps.LowGoldPosition)));
    }

    [Fact]
    public void ATakeFromAFarOrDeadTank_IsRefused_LikeAGoldBox()
    {
        var id = DropContainer();
        Assert.Equal(ErrorCodes.TooFar, _gold.TryTake(BattleId, "p1", "One", id, Reaching(new Vector3Dto(500, 0, 500))));
        Assert.Equal(ErrorCodes.NotAlive, _gold.TryTake(BattleId, "p1", "One", id, new GoldTakeContext(false, TestMaps.LowGoldPosition, 3.0, TimeSpan.Zero)));
        Assert.Empty(_gold.TakeEvents());
    }

    // ── the life of the box ────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void AContainerAndAGoldBox_CanBeOutTogether_EachInItsOwnRegion()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        _pick = true;
        _gold.ApplyFund(battle, 140);                    // container_0 into the first gold region
        _pick = false;
        _gold.ApplyFund(battle, 140 + 1_400);            // gold_1 into the other
        var announced = _gold.TakeEvents().Select(e => e.Payload).OfType<GoldAnnouncedPayload>().ToArray();
        Assert.Equal([("container_0", BonusKinds.Container, TestMaps.LowGoldRegionIndex), ("gold_1", BonusKinds.Gold, TestMaps.HighGoldRegionIndex)],
            announced.Select(e => (e.BonusId, e.Kind, e.RegionIndex)));

        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        _gold.Tick([battle]);
        var spawned = _gold.TakeEvents().Select(e => e.Payload).OfType<BonusSpawnedPayload>().ToArray();
        Assert.Equal([("container_0", BonusKinds.Container), ("gold_1", BonusKinds.Gold)], spawned.Select(e => (e.BonusId, e.Kind)));
    }

    [Fact]
    public void ALateJoiner_SeesTheAnnouncedContainer_ThenTheContainerWhereItIs()
    {
        AnnounceContainer();
        _clock.Advance(TimeSpan.FromSeconds(10));
        var announced = Assert.IsType<BonusStatePayload>(_gold.Snapshot(BattleId));
        var pending = Assert.Single(announced.Pending);
        Assert.Equal(("container_0", BonusKinds.Container, 18_000), (pending.BonusId, pending.Kind, pending.DropInMs));
        Assert.Empty(announced.Bonuses);

        _clock.Advance(TimeSpan.FromSeconds(25)); // 18 s to the drop, then 7 s of fall
        _gold.Tick([Battle(BattleMode.TDM)]);
        _gold.TakeEvents();
        var outNow = Assert.IsType<BonusStatePayload>(_gold.Snapshot(BattleId));
        Assert.Empty(outNow.Pending);
        var seen = Assert.Single(outNow.Bonuses);
        Assert.Equal(("container_0", BonusKinds.Container, 7_000), (seen.BonusId, seen.Kind, seen.AgeMs));
    }

    [Fact]
    public void TheContainerExpiresWithTheGoldBoxLifetime_AfterItsDrop_AndFreesItsRegion()
    {
        var id = DropContainer();
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.LifetimeMs - 1));
        _gold.Tick([Battle(BattleMode.TDM)]);
        Assert.Empty(_gold.TakeEvents());
        _clock.Advance(TimeSpan.FromMilliseconds(1));
        _gold.Tick([Battle(BattleMode.TDM)]);
        var removed = Assert.IsType<BonusRemovedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal((id, BonusRemovedReasons.Expired), (removed.BonusId, removed.Reason));
    }

    [Fact]
    public void TheFinish_RemovesAnAnnouncedGoldAndAContainerThatIsOut_AndNothingDropsAfterwards()
    {
        _random = 0.0;
        var battle = Battle(BattleMode.TDM);
        AnnounceContainer();                                   // container_0 announced ...
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        _gold.Tick([battle]);                                  // ... and now out
        _gold.TakeEvents();
        _pick = false;
        _gold.ApplyFund(battle, 140 + 1_400);                  // gold_1 announced into the other region
        _gold.TakeEvents();

        _gold.FinishRound(BattleId);
        var removals = _gold.TakeEvents().Select(e => e.Payload).OfType<BonusRemovedPayload>().ToArray();
        Assert.Equal(["gold_1", "container_0"], removals.Select(r => r.BonusId)); // the announced gold, then the box out
        Assert.All(removals, r => Assert.Equal(BonusRemovedReasons.Finish, r.Reason));
        _clock.Advance(TimeSpan.FromSeconds(60));
        _gold.Tick([battle]);
        Assert.Empty(_gold.TakeEvents()); // the cancelled announcement never drops
    }

    // ── helpers ────────────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>The first fund drop of a team battle (random 0 → 140 fund, region 1) rolled as a container; its events are drained.</summary>
    private void AnnounceContainer()
    {
        _random = 0.0;
        _pick = true;
        _gold.ApplyFund(Battle(BattleMode.TDM), 140);
        var events = _gold.TakeEvents();
        Assert.Equal(BonusKinds.Container, Assert.IsType<GoldAnnouncedPayload>(Assert.Single(events).Payload).Kind);
    }

    /// <summary>Announces a container, lets its 28 s pass and returns the id of the box that fell; its events are drained.</summary>
    private string DropContainer()
    {
        AnnounceContainer();
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        _gold.Tick([Battle(BattleMode.TDM)]);
        var spawned = Assert.IsType<BonusSpawnedPayload>(Assert.Single(_gold.TakeEvents()).Payload);
        Assert.Equal(BonusKinds.Container, spawned.Kind);
        return spawned.BonusId;
    }

    private static GoldTakeContext Reaching(Vector3Dto centre) => new(true, centre, 3.0, TimeSpan.FromMilliseconds(50));

    private static BattleDto Battle(BattleMode mode, string mapId = TestMaps.Default)
        => new(BattleId, mapId, "Test", mode, 8, "host", DateTime.UtcNow,
            [new PlayerRefDto("p1", "One")], [new PlayerRefDto("p2", "Two")]);
}
