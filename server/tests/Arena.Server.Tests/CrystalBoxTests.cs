using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Crystal boxes (owner request of 2026-11-04, the Christmas map: "crystal boxes must fall every 15 seconds in the zones outlined
/// in blue … 10 crystals each, not 1000; do not touch the gold boxes") — the crystal clock of <see cref="GoldBoxService"/>: one box per
/// zone every 15 s while a player is in the battle, at most three per zone, at a random point inside the zone's rectangles, worth 10
/// crystals and no line, with the gold box and the crates left exactly as they were.
/// </summary>
public sealed class CrystalBoxTests
{
    private const string MapId = "crystalmap";
    private const string BattleId = "b-crystals";
    private readonly ManualClock _clock = new();
    private readonly Queue<double> _randoms = new();
    private readonly GoldBoxService _service;

    // Zone A is two rectangles (regions 1 and 2, the same name), zone B one (region 3); region 0 is gold, region 4 a crystal region of
    // another mode. Every crystal rectangle is 20 m x 10 m or 10 m x 10 m, floor at 0 m, 3 m tall.
    private static readonly BonusRegionDefinition[] Regions =
    [
        Box(0, ["gold"], ["DM"], 0, 0, 5, 5, null),
        Box(1, ["crystal"], ["DM", "TDM"], 100, 0, 120, 10, "crystal-zone-1"),
        Box(2, ["crystal"], ["DM", "TDM"], 100, 10, 110, 20, "crystal-zone-1"),
        Box(3, ["crystal"], ["DM", "TDM"], 200, 0, 210, 10, "crystal-zone-2"),
        Box(4, ["crystal"], ["CTF"], 300, 0, 310, 10, "crystal-zone-3"),
    ];

    public CrystalBoxTests()
    {
        _service = new GoldBoxService(new BonusRegionCatalog([new MapBonusRegions(MapId, Regions)]), _clock,
            random: () => _randoms.Count > 0 ? _randoms.Dequeue() : 0.5,
            nextBool: () => false);
    }

    [Fact]
    public void TheFirstDrop_ComesFifteenSecondsAfterTheMatch_OneBoxPerZoneOfTheBattlesMode()
    {
        Tick(members: 1);
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.CrystalDropIntervalMs - 1));
        Tick(members: 1);
        Assert.Empty(Crystals(_service.TakeEvents()));

        _clock.Advance(TimeSpan.FromMilliseconds(1));
        Tick(members: 1);
        var dropped = Crystals(_service.TakeEvents());
        Assert.Equal(2, dropped.Length);                          // zone 1 and zone 2; zone 3 is a CTF zone
        Assert.All(dropped, d => Assert.Equal(BonusKinds.Crystal, d.Kind));
        Assert.Equal(["crystal_0", "crystal_1"], dropped.Select(d => d.BonusId));
        Assert.All(dropped, d => Assert.Equal(GoldBoxService.CrystalLifetimeMs, d.LifetimeMs));
    }

    [Fact]
    public void TheClock_IsAFixedDelay_AndAZoneHoldsThreeBoxesAtMost()
    {
        Tick(members: 1);
        var total = 0;
        for (var i = 0; i < 5; i++)
        {
            _clock.Advance(TimeSpan.FromSeconds(15));
            Tick(members: 1);
            total += Crystals(_service.TakeEvents()).Length;
        }

        Assert.Equal(2 * GoldBoxService.MaxCrystalBoxesPerZone, total);
    }

    [Fact]
    public void NobodyInTheBattle_DropsNothing_AndABattleWithoutBonusesNeither()
    {
        Tick(members: 0);
        _clock.Advance(TimeSpan.FromSeconds(15));
        Tick(members: 0);
        Assert.Empty(Crystals(_service.TakeEvents()));

        var off = new GoldBoxService(new BonusRegionCatalog([new MapBonusRegions(MapId, Regions)]), _clock);
        off.TickLive([BattleClockInfo.Of(Dto(1) with { Bonuses = false })], _ => 1);
        _clock.Advance(TimeSpan.FromSeconds(15));
        off.TickLive([BattleClockInfo.Of(Dto(1) with { Bonuses = false })], _ => 1);
        Assert.Empty(Crystals(off.TakeEvents()));
    }

    [Fact]
    public void ABox_LandsInsideItsZone_InsetFromTheEdges_PickedByArea()
    {
        Tick(members: 1);
        _clock.Advance(TimeSpan.FromSeconds(15));
        // Zone 1: area pick 0.9 → the second rectangle (region 2 has a third of the area), then x 0.0, z 1.0; zone 2: centre.
        _randoms.Enqueue(0.9);
        _randoms.Enqueue(0.0);
        _randoms.Enqueue(1.0);
        Tick(members: 1);
        var dropped = Crystals(_service.TakeEvents());
        var first = dropped[0];
        Assert.Equal(2, first.RegionIndex);
        Assert.Equal(new Vector3Dto(101.5, 23, 18.5), first.Position);
        Assert.Equal(new Vector3Dto(100.75, 0, 17.75), first.RegionMin);
        Assert.Equal(new Vector3Dto(102.25, 3, 19.25), first.RegionMax);
        Assert.Equal(3, dropped[1].RegionIndex);
        Assert.Equal(new Vector3Dto(205, 23, 5), dropped[1].Position);
    }

    [Fact]
    public void TheTake_PaysTenCrystals_WithNoLine_AndFreesItsPlaceInTheZone()
    {
        Tick(members: 1);
        for (var i = 0; i < 3; i++)
        {
            _clock.Advance(TimeSpan.FromSeconds(15));
            Tick(members: 1);
        }

        var box = Crystals(_service.TakeEvents()).First(d => d.RegionIndex == 3);
        Assert.Null(_service.TryTake(BattleId, "p0", "P0", box.BonusId, Near(box)));
        var taken = Assert.Single(_service.TakeEvents());
        Assert.Equal(MessageTypes.BattleBonusTaken, taken.MessageType);
        Assert.Null(taken.NoticeKind);
        Assert.Null(taken.DropEffectId);
        Assert.Equal("p0", taken.CreditPlayerId);
        Assert.Equal(GoldBoxService.CrystalBoxCrystals, taken.CreditCrystals);
        var payload = (BonusTakenPayload)taken.Payload;
        Assert.Equal((BonusKinds.Crystal, 10), (payload.Kind, payload.Crystals));
        Assert.Equal(ErrorCodes.BonusNotFound, _service.TryTake(BattleId, "p1", "P1", box.BonusId, Near(box)));

        // Zone 2 was full (3); the take freed one place, zone 1 is still full.
        _clock.Advance(TimeSpan.FromSeconds(15));
        Tick(members: 1);
        Assert.Equal([3], Crystals(_service.TakeEvents()).Select(d => d.RegionIndex));
    }

    [Fact]
    public void ABox_ExpiresAfterFifteenMinutes_AndTheFinishTakesEveryBoxAway()
    {
        Tick(members: 1);
        _clock.Advance(TimeSpan.FromSeconds(15));
        Tick(members: 1);
        Assert.Equal(2, Crystals(_service.TakeEvents()).Length);
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.CrystalLifetimeMs - 15_000));
        Tick(members: 0);
        _ = _service.TakeEvents();
        _clock.Advance(TimeSpan.FromMilliseconds(15_000));
        Tick(members: 0);
        var removed = _service.TakeEvents().Where(e => e.MessageType == MessageTypes.BattleBonusRemoved)
            .Select(e => (BonusRemovedPayload)e.Payload).ToArray();
        Assert.Equal(["crystal_0", "crystal_1"], removed.Select(r => r.BonusId));
        Assert.All(removed, r => Assert.Equal(BonusRemovedReasons.Expired, r.Reason));

        _clock.Advance(TimeSpan.FromSeconds(15));
        Tick(members: 1);
        Assert.Equal(2, Crystals(_service.TakeEvents()).Length);
        _service.FinishRound(BattleId);
        Assert.Equal(2, _service.TakeEvents().Count(e => e.MessageType == MessageTypes.BattleBonusRemoved));
    }

    [Fact]
    public void TheGoldBox_IsUntouched_ItsRegionsAndItsThousandCrystals()
    {
        Tick(members: 1);
        _clock.Advance(TimeSpan.FromSeconds(15));
        Tick(members: 1);
        _ = _service.TakeEvents();
        Assert.Equal(1, _service.SpawnGold(Dto(1), 5));            // only region 0 is gold: crystal regions never take a gold box
        var announced = (GoldAnnouncedPayload)_service.TakeEvents().Single(e => e.MessageType == MessageTypes.BattleGoldAnnounced).Payload;
        Assert.Equal(0, announced.RegionIndex);
        _clock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        Tick(members: 0);
        var gold = _service.TakeEvents().Select(e => e.Payload).OfType<BonusSpawnedPayload>().Single(p => p.Kind == BonusKinds.Gold);
        Assert.Equal(GoldBoxService.LifetimeMs, gold.LifetimeMs);
        Assert.Null(_service.TryTake(BattleId, "p0", "P0", gold.BonusId, Near(gold)));
        var taken = _service.TakeEvents().Single(e => e.MessageType == MessageTypes.BattleBonusTaken);
        Assert.Equal(GoldBoxService.GoldCrystals, taken.CreditCrystals);
        Assert.Equal(BattleNoticeKinds.GoldTaken, taken.NoticeKind);
    }

    [Fact]
    public void TheShippedChristmasMap_IfItHasCrystalZones_HasThemInDmAndTdm()
    {
        var catalog = new BonusRegionCatalog();
        var dm = catalog.CrystalRegions("christmas_winter", BattleMode.DM);
        Assert.Equal(dm.Select(r => r.Index), catalog.CrystalRegions("christmas_winter", BattleMode.TDM).Select(r => r.Index));
        Assert.All(dm, r => Assert.False(r.IsGold));
    }

    private void Tick(int members) => _service.TickLive([BattleClockInfo.Of(Dto(members))], _ => members);

    private static BonusSpawnedPayload[] Crystals(IEnumerable<GoldBoxEvent> events)
        => [.. events.Select(e => e.Payload).OfType<BonusSpawnedPayload>().Where(p => p.Kind == BonusKinds.Crystal)];

    private static BattleDto Dto(int members) => new(BattleId, MapId, "Crystals", BattleMode.DM, 8, "host", DateTime.UtcNow,
        [.. Enumerable.Range(0, members).Select(i => new PlayerRefDto("p" + i, "P" + i))], []);

    /// <summary>An active tank standing on the floor under the box, with a fresh pose (the box falls from 20 m, so the time since its drop decides).</summary>
    private GoldTakeContext Near(BonusSpawnedPayload box)
    {
        // Let the box come down first: 20 m at 1.5 m/s.
        _clock.Advance(TimeSpan.FromSeconds(15));
        return new(true, new Vector3Dto(box.Position.X, box.RegionMin.Y + 0.75, box.Position.Z), 2.0, TimeSpan.FromMilliseconds(100));
    }

    private static BonusRegionDefinition Box(int index, string[] types, string[] modes, double x0, double z0, double x1, double z1, string? name)
        => new(index, types, modes, new Vector3Dto(x0, 0, z0), new Vector3Dto(x1, 3, z1), new Vector3Dto((x0 + x1) / 2, 23, (z0 + z1) / 2), name);
}
