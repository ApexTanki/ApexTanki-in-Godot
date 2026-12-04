using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild (docs/SUPPLIES_SPEC.md §1.8, §3.5; docs/DROP_ZONES_SPEC.md §8): the server-driven supply crates of
/// <see cref="GoldBoxService"/> — the per-kind region lists of the map (MapsLoaderService.java:158-189), the spawner's
/// fixed-delay roll (BonusesSpawnService.java:68-99, :505-521) with a scripted RNG, the region hold per (kind, index), the ids
/// shared with the gold box, the expiry and the finish that free the regions (P3 R1), and the validated one-winner pickup
/// that gives the taker the crate's effect and no crystals.
/// </summary>
public sealed class SupplyCrateTests
{
    private const string MapId = "cratemap";
    private const string BattleId = "b-crates";
    private readonly ManualClock _clock = new();
    private readonly Queue<bool> _bools = new();
    private readonly Queue<int> _ints = new();
    private int _boolDraws;
    private readonly GoldBoxService _service;

    // Regions in document order: 0 health, 1 nitro, 2 nitro AND health, 3 gold, 4 double_armor, 5 double_damage. Every region
    // lists a single mode ("CTF"), the battle's: a region is only used in the modes it names.
    private static readonly BonusRegionDefinition[] Regions =
    [
        Region(0, "health"), Region(1, "nitro"), Region(2, "nitro", "health"), Region(3, "gold"), Region(4, "double_armor"),
        Region(5, "double_damage"),
    ];

    public SupplyCrateTests()
    {
        _service = new GoldBoxService(new BonusRegionCatalog([new MapBonusRegions(MapId, Regions)]), _clock,
            random: () => 0.0,
            nextInt: n => _ints.Count > 0 ? _ints.Dequeue() : 0,
            nextBool: () =>
            {
                _boolDraws++;
                return _bools.Count > 0 && _bools.Dequeue();
            });
    }

    // ── the region lists ──────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Catalog_ListsEachSupplyKindsRegions_InDocumentOrder_WithMultiKindRegionsInBoth()
    {
        var catalog = new BonusRegionCatalog([new MapBonusRegions(MapId, Regions)]);
        Assert.Equal([0, 2], Indices(catalog.SupplyRegions(MapId, BonusKinds.Health, BattleMode.CTF)));
        Assert.Equal([1, 2], Indices(catalog.SupplyRegions(MapId, BonusKinds.Nitro, BattleMode.CTF)));
        Assert.Equal([4], Indices(catalog.SupplyRegions(MapId, BonusKinds.DoubleArmor, BattleMode.CTF)));
        Assert.Equal([5], Indices(catalog.SupplyRegions(MapId, BonusKinds.DoubleDamage, BattleMode.CTF)));
        Assert.Empty(catalog.SupplyRegions(MapId, BonusKinds.Gold, BattleMode.CTF));
        Assert.Empty(catalog.SupplyRegions("unknown", BonusKinds.Nitro, BattleMode.CTF));
        Assert.Equal([3], Indices(catalog.GoldRegions(MapId, BattleMode.CTF)));
        // A region is only used in the modes it lists: nothing here is used in a deathmatch.
        Assert.Empty(catalog.GoldRegions(MapId, BattleMode.DM));
        Assert.Empty(catalog.SupplyRegions(MapId, BonusKinds.Health, BattleMode.DM));
    }

    /// <summary>
    /// The embedded lists of the two Garadoki maps, read off the raw XML (server/maps/Garadoki/map_garadoki.xml and
    /// map_garadoki_winter.xml): the document-order numbers of the <c>&lt;bonus-region&gt;</c>s whose types contain the kind (the original
    /// spellings medkit, armorup, damageup, nitro) and whose modes contain the battle's mode (every region lists dm, tdm, ctf and dom).
    /// </summary>
    [Fact]
    public void Catalog_Shipped_MatchesTheXmlLists()
    {
        var catalog = new BonusRegionCatalog();
        Assert.Equal([3, 8, 12, 16, 17], Indices(catalog.SupplyRegions("garadoki_summer", BonusKinds.Health, BattleMode.DM)));
        Assert.Equal([4, 10, 15], Indices(catalog.SupplyRegions("garadoki_summer", BonusKinds.DoubleArmor, BattleMode.DM)));
        Assert.Equal([0, 5, 6, 11, 14], Indices(catalog.SupplyRegions("garadoki_summer", BonusKinds.DoubleDamage, BattleMode.DM)));
        Assert.Equal([2, 7, 9, 13], Indices(catalog.SupplyRegions("garadoki_summer", BonusKinds.Nitro, BattleMode.DM)));
        Assert.Equal([3, 8, 12, 16, 17], Indices(catalog.SupplyRegions("garadoki_summer", BonusKinds.Health, BattleMode.CP)));
        Assert.Equal([0, 14, 18, 24, 25], Indices(catalog.SupplyRegions("garadoki_winter", BonusKinds.Health, BattleMode.CP)));
        Assert.Equal([12, 13, 20, 23, 27, 28], Indices(catalog.SupplyRegions("garadoki_winter", BonusKinds.DoubleArmor, BattleMode.CP)));
        Assert.Equal([11, 15, 16, 22, 29], Indices(catalog.SupplyRegions("garadoki_winter", BonusKinds.DoubleDamage, BattleMode.CP)));
        Assert.Equal([8, 17, 19, 21], Indices(catalog.SupplyRegions("garadoki_winter", BonusKinds.Nitro, BattleMode.CP)));
        Assert.Equal([8, 17, 19, 21], Indices(catalog.SupplyRegions("garadoki_winter", BonusKinds.Nitro, BattleMode.CTF)));
        // Gold is not a supply kind; the supply lists never hold a crystal_100 region.
        Assert.Empty(catalog.SupplyRegions("garadoki_summer", BonusKinds.Gold, BattleMode.DM));
    }

    // ── the spawner ───────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void ABattleWithBonuses_GetsAMatch_AndItsFirstRollComesFiveSecondsLater_NotBefore()
    {
        Tick(members: 1);
        Assert.True(_service.HasMatches);
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.SupplyRollIntervalMs - 1));
        Tick(members: 1);
        Assert.Equal(0, _boolDraws);
        _clock.Advance(TimeSpan.FromMilliseconds(1));
        Tick(members: 1);
        Assert.Equal(1, _boolDraws);
    }

    [Fact]
    public void TheRollTimer_IsAFixedDelay_FromTheRollThatRan()
    {
        Tick(members: 1);
        _clock.Advance(TimeSpan.FromSeconds(5));
        Tick(members: 1);                                // roll 1 at +5 s, next at +10 s
        _clock.Advance(TimeSpan.FromSeconds(7));
        Tick(members: 1);                                // roll 2 at +12 s (late), next at +17 s — no catch-up burst
        Assert.Equal(2, _boolDraws);
        _clock.Advance(TimeSpan.FromSeconds(4));
        Tick(members: 1);                                // +16 s
        Assert.Equal(2, _boolDraws);
        _clock.Advance(TimeSpan.FromSeconds(1));
        Tick(members: 1);                                // +17 s
        Assert.Equal(3, _boolDraws);
    }

    [Fact]
    public void ARollThatComesUpFalse_OrFindsNobody_DropsNothing_ButTheTimerRunsOn()
    {
        Tick(members: 1);
        _bools.Enqueue(false);
        RollNow(members: 1);
        Assert.False(_service.HasEvents);
        _bools.Enqueue(true);
        RollNow(members: 0);                             // nextBoolean first, then players.size() > 0 (:69-70)
        Assert.False(_service.HasEvents);
        Assert.Equal(2, _boolDraws);
    }

    [Theory]
    [InlineData(0, BonusKinds.Nitro)]
    [InlineData(1, BonusKinds.DoubleArmor)]
    [InlineData(2, BonusKinds.Health)]
    [InlineData(3, BonusKinds.DoubleDamage)]
    [InlineData(4, BonusKinds.Nitro)]
    public void TheKind_IsTheReferencesNextInt5Map(int draw, string kind)
    {
        Tick(members: 2);
        Drop(draw, count: 1);
        var spawned = Spawned(Assert.Single(_service.TakeEvents()));
        Assert.Equal(kind, spawned.Kind);
        Assert.Equal(GoldBoxService.SupplyLifetimeMs, spawned.LifetimeMs);
        Assert.Equal(0, spawned.AgeMs);
        Assert.Equal(Regions[spawned.RegionIndex].Release, spawned.Position); // the region's XY centre, 20 m above its top
    }

    [Fact]
    public void TheCount_TakesTheFirstFreeRegionsOfTheKind_InDocumentOrder_AndAFullKindDropsNoMore()
    {
        Tick(members: 1);
        Drop(draw: 0, count: 3);                         // nitro × 3: only two nitro regions
        var ids = _service.TakeEvents().Select(Spawned).ToArray();
        Assert.Equal([1, 2], ids.Select(s => s.RegionIndex).ToArray());
        Assert.Equal(["nitro_0", "nitro_1"], ids.Select(s => s.BonusId).ToArray());

        Drop(draw: 4, count: 1);                         // nitro again: none free
        Assert.False(_service.HasEvents);
        Drop(draw: 2, count: 3);                         // health: region 0, then region 2 (it holds a nitro crate: another kind)
        Assert.Equal([0, 2], _service.TakeEvents().Select(Spawned).Select(s => s.RegionIndex).ToArray());
        Assert.Equal(4, _service.Snapshot(BattleId)!.Bonuses.Count);
    }

    [Fact]
    public void CrateIds_ShareTheBattlesCounterWithTheGoldBox()
    {
        Tick(members: 1);
        Assert.Equal(1, _service.SpawnGold(Dto(members: 1), 1));        // gold_0 (announced)
        Drop(draw: 1, count: 1);                                         // armor_1
        Drop(draw: 3, count: 1);                                         // damage_2
        var ids = _service.TakeEvents().Where(e => e.MessageType == MessageTypes.BattleBonusSpawned).Select(Spawned).Select(s => s.BonusId);
        Assert.Equal(["armor_1", "damage_2"], ids.ToArray());
    }

    [Fact]
    public void ACrate_ExpiresAfterItsLifetime_AndFreesItsRegion()
    {
        Tick(members: 1);
        Drop(draw: 1, count: 1);
        var crate = Spawned(Assert.Single(_service.TakeEvents()));
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.SupplyLifetimeMs - 1));
        Tick(members: 1);
        Assert.DoesNotContain(_service.TakeEvents(), e => e.MessageType == MessageTypes.BattleBonusRemoved);
        _clock.Advance(TimeSpan.FromMilliseconds(1));
        Tick(members: 1);
        var removed = Assert.Single(_service.TakeEvents(), e => e.MessageType == MessageTypes.BattleBonusRemoved);
        Assert.Equal(new BonusRemovedPayload(BattleId, crate.BonusId, BonusRemovedReasons.Expired), removed.Payload);
        Drop(draw: 1, count: 1);                                         // the region is free again
        Assert.Equal(4, Spawned(Assert.Single(_service.TakeEvents())).RegionIndex);
    }

    [Fact]
    public void TheFinish_RemovesEveryCrate_FreesEveryRegion_AndTheRollsGoOn()
    {
        Tick(members: 1);
        Drop(draw: 0, count: 2);
        var crates = _service.TakeEvents().Select(Spawned).Select(s => s.BonusId).ToArray();
        _service.FinishRound(BattleId);
        var removed = _service.TakeEvents().Select(e => (BonusRemovedPayload)e.Payload).ToArray();
        Assert.Equal(crates, removed.Select(r => r.BonusId).ToArray());
        Assert.All(removed, r => Assert.Equal(BonusRemovedReasons.Finish, r.Reason));
        Assert.Null(_service.Snapshot(BattleId));

        _clock.Advance(TimeSpan.FromSeconds(5));
        _bools.Enqueue(true);
        _ints.Enqueue(0);
        _ints.Enqueue(2);
        Tick(members: 1);                                                // design D5: the finish window still rolls
        Assert.Equal([1, 2], _service.TakeEvents().Select(Spawned).Select(s => s.RegionIndex).ToArray());
    }

    [Fact]
    public void ABattleWithoutBonuses_GetsNoMatch_AndAMapWithoutSupplyRegionsRollsHarmlessly()
    {
        _service.Tick([Dto(members: 1) with { ProBattle = true, Bonuses = false }]);
        Assert.False(_service.HasMatches);
        // Map settings (2026-09-24): "Bonus boxes: Off" is independent of PRO — a normal battle without them gets no crates.
        _service.Tick([Dto(members: 1) with { ProBattle = false, Bonuses = false }]);
        Assert.False(_service.HasMatches);

        var empty = new GoldBoxService(new BonusRegionCatalog([new MapBonusRegions(MapId, [Region(0, "gold")])]), _clock,
            nextInt: _ => 0, nextBool: () => true);
        empty.TickLive([BattleClockInfo.Of(Dto(members: 1))], _ => 1);
        _clock.Advance(TimeSpan.FromSeconds(5));
        empty.TickLive([BattleClockInfo.Of(Dto(members: 1))], _ => 1);
        Assert.False(empty.HasEvents);
    }

    [Fact]
    public void TheBattlesMode_ChoosesTheRegions()
    {
        // Every region says "CTF": a deathmatch on the same map has nowhere to drop a crate, a capture-the-flag battle has.
        _service.Tick([Dto(members: 1) with { Mode = BattleMode.DM }]);
        Drop(draw: 1, count: 1);
        Assert.Empty(_service.TakeEvents());
        _service.ForgetBattle(BattleId);
        _service.Tick([Dto(members: 1)]);
        Drop(draw: 1, count: 1);
        Assert.Equal(BonusKinds.DoubleArmor, Spawned(Assert.Single(_service.TakeEvents())).Kind);
    }

    // ── the pickup ────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void ATake_HasOneWinner_WhoGetsTheEffectAndNoCrystals()
    {
        Tick(members: 2);
        Drop(draw: 2, count: 1);                                        // health on region 0
        var crate = Spawned(Assert.Single(_service.TakeEvents()));
        var near = Near(Regions[0]);

        Assert.Null(_service.TryTake(BattleId, "p1", "One", crate.BonusId, near));
        var taken = Assert.Single(_service.TakeEvents());
        Assert.Equal(new BonusTakenPayload(BattleId, crate.BonusId, BonusKinds.Health, "p1", "One", 0), taken.Payload);
        Assert.Equal(("p1", EffectIds.RepairKit), (taken.DropEffectPlayerId, taken.DropEffectId));
        Assert.Null(taken.CreditPlayerId);
        Assert.Equal(0, taken.CreditCrystals);
        Assert.Null(taken.NoticeKind);                                  // no line for a crate (BonusTakeModel.java:49-58)

        Assert.Equal(ErrorCodes.BonusNotFound, _service.TryTake(BattleId, "p2", "Two", crate.BonusId, near));
        Drop(draw: 2, count: 1);                                        // region 0 is free again (BonusTakeModel.java:40)
        Assert.Equal(0, Spawned(Assert.Single(_service.TakeEvents())).RegionIndex);
    }

    [Theory]
    [InlineData(BonusKinds.Nitro, 0, EffectIds.Nitro)]
    [InlineData(BonusKinds.DoubleArmor, 1, EffectIds.DoubleArmor)]
    [InlineData(BonusKinds.DoubleDamage, 3, EffectIds.DoubleDamage)]
    public void EachCrateKind_GivesItsEffect(string kind, int draw, string effect)
    {
        Tick(members: 1);
        Drop(draw, count: 1);
        var crate = Spawned(Assert.Single(_service.TakeEvents()));
        Assert.Equal(kind, crate.Kind);
        Assert.Null(_service.TryTake(BattleId, "p", null, crate.BonusId, Near(Regions[crate.RegionIndex])));
        Assert.Equal(effect, Assert.Single(_service.TakeEvents()).DropEffectId);
    }

    [Fact]
    public void ATake_IsRefused_ForAnInactiveTank_AStalePose_OrATankOutOfReach()
    {
        Tick(members: 1);
        Drop(draw: 1, count: 1);
        var crate = Spawned(Assert.Single(_service.TakeEvents()));
        var near = Near(Regions[4]);
        Assert.Equal(ErrorCodes.NotAlive, _service.TryTake(BattleId, "p", null, crate.BonusId, near with { Active = false }));
        Assert.Equal(ErrorCodes.StalePose, _service.TryTake(BattleId, "p", null, crate.BonusId, near with { BodyCentre = null }));
        Assert.Equal(ErrorCodes.StalePose, _service.TryTake(BattleId, "p", null, crate.BonusId, near with { PoseAge = TimeSpan.FromSeconds(3) }));
        Assert.Equal(ErrorCodes.TooFar, _service.TryTake(BattleId, "p", null, crate.BonusId, near with { BodyCentre = new(500, 0, 500) }));
        Assert.Single(_service.Snapshot(BattleId)!.Bonuses);
    }

    [Fact]
    public void AJoiner_SeesEveryCrate_WithItsAge()
    {
        Tick(members: 1);
        Drop(draw: 3, count: 1);
        _service.TakeEvents();
        _clock.Advance(TimeSpan.FromMilliseconds(60_000));
        var crate = Assert.Single(_service.Snapshot(BattleId)!.Bonuses);
        Assert.Equal((BonusKinds.DoubleDamage, 60_000), (crate.Kind, crate.AgeMs));
    }

    // ── helpers ─────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>One pass of the gold clock as the hub runs it: the battle's clock view and its member count.</summary>
    private void Tick(int members) => _service.TickLive([BattleClockInfo.Of(Dto(members))], _ => members);

    /// <summary>One roll that drops: nextBoolean true, the kind <paramref name="draw"/>, <paramref name="count"/> crates.</summary>
    private void Drop(int draw, int count)
    {
        _bools.Enqueue(true);
        _ints.Enqueue(draw);
        _ints.Enqueue(count);
        _service.RollSupplies(BattleId, memberCount: 1);
    }

    private void RollNow(int members) => _service.RollSupplies(BattleId, members);

    private static BattleDto Dto(int members) => new(BattleId, MapId, "Crates", BattleMode.CTF, 8, "host", DateTime.UtcNow,
        [.. Enumerable.Range(0, members).Select(i => new PlayerRefDto("p" + i, "P" + i))], []);

    private static BonusSpawnedPayload Spawned(GoldBoxEvent e)
    {
        Assert.Equal(MessageTypes.BattleBonusSpawned, e.MessageType);
        return (BonusSpawnedPayload)e.Payload;
    }

    private static int[] Indices(IEnumerable<BonusRegionDefinition> regions) => [.. regions.Select(r => r.Index)];

    /// <summary>An active tank standing in the middle of <paramref name="region"/>'s footprint, on its floor, with a fresh pose.</summary>
    private static GoldTakeContext Near(BonusRegionDefinition region)
        => new(true, new Vector3Dto((region.Min.X + region.Max.X) / 2, region.Min.Y + 0.75, (region.Min.Z + region.Max.Z) / 2), 2.0,
            TimeSpan.FromMilliseconds(100));

    /// <summary>A 5 m region at <paramref name="index"/> × 10 m whose crate falls from 3 m above its floor (reachable at once).</summary>
    private static BonusRegionDefinition Region(int index, params string[] types)
        => new(index, types, ["CTF"], new Vector3Dto(index * 10, 0, 0), new Vector3Dto((index * 10) + 5, 1, 5),
            new Vector3Dto((index * 10) + 2.5, 3, 2.5));
}
