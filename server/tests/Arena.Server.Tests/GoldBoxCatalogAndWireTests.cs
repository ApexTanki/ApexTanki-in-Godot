using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The gold box's data and wire (goldbox port, DECISIONS X1-X3): the embedded region catalog read from the map XML files
/// (server/maps, <see cref="MapRegistry"/>), the message names and payload shapes of docs/PROTOCOL.md, and the
/// battle fund's ordered steps the gold threshold reads (<see cref="BattleRoundService.TakeFundUpdates"/>).
/// </summary>
public sealed class GoldBoxCatalogAndWireTests
{
    // ── the embedded region catalog ────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void EmbeddedCatalog_GaradokiSummer_HasItsGoldRegionsInArrayOrder_PerMode()
    {
        var catalog = new BonusRegionCatalog();
        // Measured on server/maps/Garadoki/map_garadoki.xml: of its 29 <bonus-region>s, numbers 1 and 18 to 28 hold crystal_100
        // (the original server's gold regions: MapRegistry rule 12) and every region lists all four modes (dm, tdm, ctf, dom).
        int[] expected = [1, .. Enumerable.Range(18, 11)];
        Assert.Equal(12, expected.Length);
        Assert.Equal(expected, catalog.GoldRegions("garadoki_summer", BattleMode.DM).Select(r => r.Index).ToArray());
        Assert.Equal(expected, catalog.GoldRegions("garadoki_summer", BattleMode.TDM).Select(r => r.Index).ToArray());
        Assert.Equal(expected, catalog.GoldRegions("garadoki_summer", BattleMode.CTF).Select(r => r.Index).ToArray());
        var gold = catalog.GoldRegions("garadoki_summer", BattleMode.CP);
        Assert.Equal(expected, gold.Select(r => r.Index).ToArray());
        Assert.All(gold, r => Assert.Contains("gold", r.Types));
        // Region 1: min (1000, -4000, 1800) max (1500, -3500, 2100) cm → Godot (10, 18, 35)..(15, 21, 40) m, released from the
        // XY centre 20 m over its top.
        var first = gold[0];
        Assert.Equal(10, first.Min.X, 5);
        Assert.Equal(18, first.Min.Y, 5);
        Assert.Equal(35, first.Min.Z, 5);
        Assert.Equal(15, first.Max.X, 5);
        Assert.Equal(21, first.Max.Y, 5);
        Assert.Equal(40, first.Max.Z, 5);
        Assert.Equal(12.5, first.Release.X, 5);
        Assert.Equal(41, first.Release.Y, 5);
        Assert.Equal(37.5, first.Release.Z, 5);
        Assert.All(gold, r => Assert.Equal(r.Max.Y + 20.0, r.Release.Y, 5));
        Assert.All(gold, r => Assert.Equal((r.Min.X + r.Max.X) / 2.0, r.Release.X, 5));
        Assert.All(gold, r => Assert.Equal((r.Min.Z + r.Max.Z) / 2.0, r.Release.Z, 5));
    }

    [Fact]
    public void EmbeddedCatalog_CoversEveryCatalogMap_AndIgnoresUnknownOnes()
    {
        var catalog = new BonusRegionCatalog();
        foreach (var map in new MapCatalog().All)
        {
            Assert.Contains(map.Id, catalog.MapIds);
        }

        Assert.Empty(catalog.GoldRegions("no_such_map", BattleMode.DM));
        Assert.Empty(catalog.GoldRegions(null, BattleMode.DM));
    }

    [Theory]
    [InlineData("gold", true)]
    [InlineData("crystal", false)]      // the original crystal box: the game has none, so such a region has no consumer
    [InlineData("health", false)]
    [InlineData("nitro", false)]
    [InlineData("crystal_100", false)]  // the old Alternativa spelling is gone
    public void Region_IsGold_WhenItsTypesContainGold(string type, bool gold)
    {
        var region = new BonusRegionDefinition(0, [type], [], new Vector3Dto(0, 0, 0), new Vector3Dto(1, 1, 1), new Vector3Dto(0.5, 21, 0.5));
        Assert.Equal(gold, region.IsGold);
        Assert.True(new BonusRegionDefinition(0, ["crystal", "gold"], [], new Vector3Dto(0, 0, 0), new Vector3Dto(1, 1, 1), new Vector3Dto(0.5, 21, 0.5)).IsGold);
    }

    // ── wire ───────────────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void MessageTypes_AreTheDocumentedNames()
    {
        Assert.Equal("battle.gold.announced", MessageTypes.BattleGoldAnnounced);
        Assert.Equal("battle.bonus.spawned", MessageTypes.BattleBonusSpawned);
        Assert.Equal("battle.bonus.take", MessageTypes.BattleBonusTake);
        Assert.Equal("battle.bonus.taken", MessageTypes.BattleBonusTaken);
        Assert.Equal("battle.bonus.removed", MessageTypes.BattleBonusRemoved);
        Assert.Equal("battle.bonus.refused", MessageTypes.BattleBonusRefused);
        Assert.Equal("battle.bonus.state", MessageTypes.BattleBonusState);
        Assert.Equal(("no_gold_region", "bonus_not_found", "stale_pose", "too_far"),
            (ErrorCodes.NoGoldRegion, ErrorCodes.BonusNotFound, ErrorCodes.StalePose, ErrorCodes.TooFar));
    }

    [Fact]
    public void Payloads_SerialiseCamelCase_AndLeaveOutAnAbsentPlayer()
    {
        var announced = new GoldAnnouncedPayload("b1", "gold_3", 18, new Vector3Dto(1, 2, 3), new Vector3Dto(0, 0, 0),
            new Vector3Dto(5, 3, 5), 28000, GoldSources.Fund);
        using var json = JsonDocument.Parse(JsonSerializer.Serialize(announced, ArenaJson.Options));
        var root = json.RootElement;
        Assert.Equal("gold_3", root.GetProperty("bonusId").GetString());
        Assert.Equal(18, root.GetProperty("regionIndex").GetInt32());
        Assert.Equal(28000, root.GetProperty("dropInMs").GetInt32());
        Assert.Equal("fund", root.GetProperty("source").GetString());
        Assert.Equal(5, root.GetProperty("regionMax").GetProperty("x").GetDouble());
        Assert.False(root.TryGetProperty("playerId", out _));
        Assert.False(root.TryGetProperty("playerName", out _));

        var taken = JsonSerializer.Serialize(new BonusTakenPayload("b1", "gold_3", BonusKinds.Gold, "p1", "One", 1000), ArenaJson.Options);
        Assert.Contains("\"crystals\":1000", taken);
        Assert.Contains("\"kind\":\"gold\"", taken);
    }

    [Fact]
    public void TakeRequest_ReadsTheBonusId_AndAMissingOneIsNull()
    {
        Assert.Equal("gold_7", JsonSerializer.Deserialize<BonusTakeRequest>("{\"bonusId\":\"gold_7\"}", ArenaJson.Options)!.BonusId);
        Assert.Null(JsonSerializer.Deserialize<BonusTakeRequest>("{}", ArenaJson.Options)!.BonusId);
    }

    // ── the fund's ordered steps ──────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Rounds_QueueEveryFundStepInOrder_AndTheFinish()
    {
        var clock = new FakeTimeProvider();
        var rounds = new BattleRoundService(clock);
        var battle = new BattleDto("b1", TestMaps.Default, "Polygon", BattleMode.TDM, 8, "host", clock.UtcNow,
            [new PlayerRefDto("red", "Red", Rank: 1)], [new PlayerRefDto("blue", "Blue", Rank: 3)], TimeLimitSeconds: 900);
        rounds.Ensure(battle);

        rounds.RecordKill(battle, "red", "blue", 1, 1);   // 0.047 × 42 = 1.974 → 1
        rounds.AddFund(battle.Id, 1.0);                     // + 42 → 43.974 → 43
        rounds.RecordKill(battle, "blue", "blue", 3, 0);    // a self-kill adds nothing (TankKillModel.java:354) — no step
        Assert.True(rounds.RequestFinish(battle.Id));
        rounds.AddFund(battle.Id, 1.0);                     // ignored while finished — no step

        Assert.Equal(
            [new BattleFundUpdate("b1", 1, false), new BattleFundUpdate("b1", 43, false), new BattleFundUpdate("b1", 0, true)],
            rounds.TakeFundUpdates());
        Assert.Empty(rounds.TakeFundUpdates());
    }
}
