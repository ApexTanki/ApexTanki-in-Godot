using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The owner's M0..M4 progression of 2026-10-25 (server/tools/progression/m4_progression.json, derive_m4.js), as the owner's
/// decisions of 2026-11-05 left it: every turret has five modifications gated on the owner's typed table (derive_m4.js
/// OWNER_TURRET_RANKS, M4 = legend for every turret; prices and stats unchanged); every hull has levels 0..30 instead
/// (GarageCatalog.HullLevels.cs), built from its generated M0 and M4 rows, the M4 row still gated in the file on the documented
/// ladder (RSC tier t = M1's ladder number; M2 = t + 6, M3 = t + 12, M4 = t + 17). M4 is priced from the 2017-2018 M3+
/// economy and built per item from the 2018 wiki's M3 -> M3+ step. Micro-upgrades stay removed, so the fully upgraded turret
/// is M4 itself.
/// </summary>
public sealed class ModificationProgressionTests : IAsyncLifetime
{
    private static readonly string[] TurretIds =
        ["smoky", "firebird", "twins", "railgun", "isida", "thunder", "hammer", "freeze", "ricochet", "shaft", "vulcan", "striker"];

    private static readonly string[] HullIds = ["wasp", "hornet", "hunter", "dictator", "viking", "titan", "mammoth"];

    private static readonly string[] HandTunedIds = ["hammer", "vulcan", "striker"];

    /// <summary>The owner's turret gates of 2026-11-05 (M0..M4), typed here from the owner's message, not read from derive_m4.js.</summary>
    public static TheoryData<string, string[]> OwnerTurretRanks => new()
    {
        { "firebird", ["private", "master_sergeant", "third_lieutenant", "general", "legend"] },
        { "freeze", ["private", "master_sergeant", "third_lieutenant", "general", "legend"] },
        { "isida", ["sergeant", "warrant_officer_1", "captain", "marshal", "legend"] },
        { "twins", ["recruit", "master_sergeant", "warrant_officer_5", "brigadier", "legend"] },
        { "smoky", ["recruit", "master_sergeant", "warrant_officer_5", "brigadier", "legend"] },
        { "ricochet", ["master_corporal", "sergeant_major", "first_lieutenant", "marshal", "legend"] },
        { "hammer", ["master_corporal", "sergeant_major", "first_lieutenant", "marshal", "legend"] },
        { "vulcan", ["master_corporal", "sergeant_major", "first_lieutenant", "marshal", "legend"] },
        { "thunder", ["sergeant", "warrant_officer_4", "colonel", "marshal", "legend"] },
        { "railgun", ["sergeant", "warrant_officer_4", "colonel", "marshal", "legend"] },
        { "striker", ["sergeant", "warrant_officer_3", "major", "marshal", "legend"] },
        { "shaft", ["sergeant", "warrant_officer_3", "major", "marshal", "legend"] },
    };

    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-m4-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _catalog = new();
    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageService _service = null!;

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        _service = new GarageService(_catalog, new GarageRepository(_database),
            new GarageOptions { SaleDiscountPercent = 0, SaleEndsAtUtc = _clock.UtcNow.AddDays(1) }, _clock);
    }

    public Task DisposeAsync()
    {
        SqliteConnection.ClearAllPools();
        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
        {
            try
            {
                File.Delete(_databasePath + suffix);
            }
            catch (IOException)
            {
                // a straggling connection; the temp folder is cleaned by the OS eventually
            }
        }

        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── the inventory ────────────────────────────────────────────────────────────

    [Fact]
    public void EveryTurret_HasExactlyFiveModifications_M0ToM4_EveryHull31Levels_AndTheProgressionCoversThemAll()
    {
        Assert.Equal(TurretIds, _catalog.ByCategory(GarageCategories.Turret).Select(i => i.Id).ToArray());
        Assert.Equal(HullIds, _catalog.ByCategory(GarageCategories.Hull).Select(i => i.Id).ToArray());
        Assert.Equal(TurretIds.Concat(HullIds).Order(),
            RscRows.Progression.Value.RootElement.GetProperty("items").EnumerateObject().Select(p => p.Name).Order());

        foreach (var item in _catalog.All.Where(i => i.IsUpgradable))
        {
            if (item.Category == GarageCategories.Hull)
            {
                Assert.Equal(Enumerable.Range(0, GarageCatalog.HullMaxLevel + 1), item.Modifications.Select(m => m.Level));
                Assert.Equal(30, item.MaxLevel);
            }
            else
            {
                // Turrets (and the protection modules, when shipped) keep M0..M4.
                Assert.Equal([0, 1, 2, 3, 4], item.Modifications.Select(m => m.Level).ToArray());
                Assert.Equal(4, item.MaxLevel);
            }
        }

        // Paints and supplies keep their single level.
        Assert.All(_catalog.All.Where(i => !i.IsUpgradable), i => Assert.Equal(0, i.MaxLevel));
    }

    // ── the rank ladder ──────────────────────────────────────────────────────────

    [Fact]
    public void EveryGate_IsALadderRank_AndM0ToM4UnlockStrictlyInOrder()
    {
        foreach (var item in _catalog.All.Where(i => i.IsUpgradable))
        {
            var numbers = item.Modifications.Select(m => Progression.RankIndex(m.MinRankId)).ToArray();
            Assert.All(item.Modifications, m => Assert.Contains(m.MinRankId, Progression.RankIds));
            for (var level = 1; level < numbers.Length; level++)
            {
                Assert.True(numbers[level] > numbers[level - 1], $"{item.Id}: M{level} ({item.MinRankId(level)}) must unlock after M{level - 1}");
            }
        }
    }

    [Fact]
    public void TheCatalogGates_AreTheProgressionFile_AndTheFileFollowsTheLadderRule()
    {
        // Turrets: the catalog is the file, whose ranks are the owner's table (TheTurretGates_AreTheOwnersTable) and whose
        // prices are RSC's / the hand-tuned table's M0..M3 plus the derived M4. The file keeps the gates before 2026-11-05 as
        // oldRanks, in RSC's own pattern.
        foreach (var id in TurretIds)
        {
            Assert.True(_catalog.TryGet(id, out var item));
            Assert.Equal(RscRows.Ranks(id), item.Modifications.Select(m => m.MinRankId).ToArray());
            Assert.Equal(RscRows.Prices(id), item.Modifications.Select(m => m.Price).ToArray());
            Assert.Equal("legend", item.MinRankId(4));

            var entry = RscRows.Of(id);
            var tier = entry.GetProperty("tier").GetInt32();
            var old = entry.GetProperty("oldRanks").EnumerateArray().Select(r => Progression.RankIndex(r.GetString()!)).ToArray();
            Assert.Equal(HandTunedIds.Contains(id) ? tier + 15 : tier, HandTunedIds.Contains(id) ? old[3] : old[1]);
            if (!HandTunedIds.Contains(id))
            {
                Assert.Equal((tier, tier + 7, tier + 15), (old[1], old[2], old[3])); // RSC's own pattern
            }
        }

        // Hulls: the file's ranks still follow the ladder rule, and they gate only the generated rows (the catalog publishes
        // levels 0..30, HullLevels): M0, M1 kept, M2 = t + 6, M3 = t + 12, M4 = t + 17, no gate later than RSC's.
        foreach (var id in HullIds)
        {
            var rows = RscRows.GeneratedHullRows(id);
            Assert.Equal(RscRows.Ranks(id), rows.Select(r => r.RankId).ToArray());
            Assert.Equal(RscRows.Prices(id), rows.Select(r => r.Price).ToArray());

            var entry = RscRows.Of(id);
            var tier = entry.GetProperty("tier").GetInt32();
            var old = entry.GetProperty("oldRanks").EnumerateArray().Select(r => Progression.RankIndex(r.GetString()!)).ToArray();
            var now = RscRows.Ranks(id).Select(Progression.RankIndex).ToArray();
            Assert.Equal(old[0], now[0]);
            Assert.Equal((tier, tier + 7, tier + 15), (old[1], old[2], old[3])); // RSC's own pattern, before
            Assert.Equal((tier, tier + 6, tier + 12, tier + 17), (now[1], now[2], now[3], now[4]));
            for (var level = 0; level < 4; level++)
            {
                Assert.True(now[level] <= old[level], $"{id} M{level}: gated later than before");
            }

            Assert.True(_catalog.TryGet(id, out var hull));
            Assert.Equal(Progression.RankIds, hull.Modifications.Select(m => m.MinRankId).ToArray());
        }

        Assert.Equal("legend", MinRank("shaft", 4));
        Assert.Equal("legend", MinRank("hammer", 4));
        Assert.Equal("generalissimo", RscRows.Ranks("mammoth")[4]);         // the file's M4 row gate (tier 13 + 17)
        Assert.Equal("legend", MinRank("mammoth", GarageCatalog.HullMaxLevel));
    }

    /// <summary>(c) The owner's turret gates of 2026-11-05: M0..M4 of all twelve turrets as typed in <see cref="OwnerTurretRanks"/>.</summary>
    [Theory]
    [MemberData(nameof(OwnerTurretRanks))]
    public void TheTurretGates_AreTheOwnersTable(string id, string[] ranks)
    {
        Assert.True(_catalog.TryGet(id, out var turret));
        Assert.Equal(GarageCategories.Turret, turret.Category);
        Assert.Equal(ranks, turret.Modifications.Select(m => m.MinRankId).ToArray());
        Assert.Equal(ranks, RscRows.Ranks(id));
    }

    [Fact]
    public void TheOwnersTurretTable_CoversAllTwelveTurrets()
        => Assert.Equal(TurretIds.Order(), OwnerTurretRanks.Select(row => (string)row[0]).Order());

    // ── M4 numbers ───────────────────────────────────────────────────────────────

    [Fact]
    public void EveryM4_IsItsOwnCompleteRow_FiniteNonNegative_AndAtLeastAsGoodAsM3OnEveryStat()
    {
        // Turrets on the catalog, hulls on their generated M3 and M4 rows (the catalog's hull levels are built from M0 and M4,
        // HullLevelsTests); a protection module has one stat (its per cent), pinned by ResistanceCatalogTests.
        var rows = new List<(string Id, M3M4Row M3, M3M4Row M4)>();
        foreach (var turret in _catalog.ByCategory(GarageCategories.Turret))
        {
            var (a, b) = (turret.Modifications[3], turret.Modifications[4]);
            Assert.Equal(a.Mechanics is null, b.Mechanics is null);
            rows.Add((turret.Id, new(a.Stats, a.Price, a.Properties is not null), new(b.Stats, b.Price, b.Properties is not null)));
        }

        foreach (var id in HullIds)
        {
            var generated = RscRows.GeneratedHullRows(id);
            var (a, b) = (generated[3], generated[4]);
            rows.Add((id, new(a.Stats, a.Price, a.Table is not null), new(b.Stats, b.Price, b.Table is not null)));
        }

        Assert.Equal(TurretIds.Length + HullIds.Length, rows.Count);
        foreach (var (id, m3, m4) in rows)
        {
            Assert.Equal(m3.Stats.Keys.Order(), m4.Stats.Keys.Order());
            Assert.True(m4.Price > m3.Price, $"{id}: M4 price {m4.Price} must exceed M3's {m3.Price}");
            Assert.Equal(m3.HasTable, m4.HasTable);

            var improved = 0;
            foreach (var (key, after) in m4.Stats)
            {
                var before = m3.Stats[key];
                Assert.True(double.IsFinite(after) && after >= 0.0, $"{id} M4 {key} = {after}");
                // A shorter reload is the better one; every other published stat grows (the vulcan's reloadDisplay is its
                // overheat time, which grows too).
                Assert.True(key == "reloadSeconds" ? after <= before : after >= before,
                    $"{id} M4 {key}: {after} is worse than M3's {before}");
                improved += after != before ? 1 : 0;
            }

            // M4 is a real step, not a copy of M3 (the brief's generic-template guard).
            Assert.True(improved >= 3, $"{id}: M4 differs from M3 on only {improved} stats");
        }
    }

    private sealed record M3M4Row(IReadOnlyDictionary<string, double> Stats, int Price, bool HasTable);

    [Fact]
    public void TheM4Rows_AreItemSpecific_NotOneFlatPercentage()
    {
        var damageSteps = TurretIds.Select(id => Math.Round(Stat(id, 4, "damageMax") / Stat(id, 3, "damageMax"), 4)).Distinct().Count();
        Assert.True(damageSteps >= 4, $"only {damageSteps} distinct M3 -> M4 damage steps across twelve turrets");
        // A hull's M3 row is no longer on the catalog (levels, HullLevels): its generated rows are compared.
        var speedSteps = HullIds.Select(RscRows.GeneratedHullRows)
            .Select(rows => Math.Round(rows[4].Stats["speed"] / rows[3].Stats["speed"], 4)).Distinct().Count();
        Assert.True(speedSteps >= 4, $"only {speedSteps} distinct M3 -> M4 speed steps across seven hulls");

        // Spot checks of the derived rows (m4_progression.json; M3 x the 2018 M3+/M3 ratio, guarded). A hull's M4 row is its
        // level 30.
        Assert.Equal((419.0, 649.0, 1.218), (Stat("smoky", 4, "damageMin"), Stat("smoky", 4, "damageMax"), Stat("smoky", 4, "reloadSeconds")));
        Assert.Equal((855.0, 1600.0, 3.984), (Stat("railgun", 4, "damageMin"), Stat("railgun", 4, "damageMax"), Stat("railgun", 4, "reloadSeconds")));
        Assert.Equal(2000.0, Stat("wasp", GarageCatalog.HullMaxLevel, "armor"));
        Assert.Equal(4000.0, Stat("mammoth", GarageCatalog.HullMaxLevel, "armor"));
        Assert.Equal(2000.0, RscRows.GeneratedHullRows("wasp")[4].Stats["armor"]);
        Assert.Equal(0.25, Stat("twins", 4, "reloadSeconds"));          // constant over M0..M3, so constant at M4
        Assert.Equal((1080.0, 1.8), (Stat("hammer", 4, "damageMin"), Stat("hammer", 4, "reloadSeconds")));
        Assert.Equal(172.5, Stat("vulcan", 4, "damageMin"));            // the page's M3+ 690 HP/s x 0.25 s
        Assert.Equal((790.0, 970.0), (Stat("striker", 4, "damageMin"), Stat("striker", 4, "damageMax")));

        // Railgun's pierce coefficient stays at 1: a shot never hits the second tank harder than the first.
        Assert.True(_catalog.TryGet("railgun", out var railgun));
        Assert.Equal(1.0, railgun.Modifications[4].Mechanics!.PierceCoeff);
    }

    [Fact]
    public void TheM4Prices_FollowTheM3PlusEconomy()
    {
        var rule = RscRows.Progression.Value.RootElement.GetProperty("priceRule");
        // Hulls on their generated rows' prices (the file's; the catalog sells hull levels at HullLevelPrices).
        int HullPrice(string id, int k) => RscRows.GeneratedHullRows(id)[k].Price;
        var turretMean = TurretIds.Average(id => (double)Price(id, 3));
        var hullMean = HullIds.Average(id => (double)HullPrice(id, 3));
        Assert.Equal(455_900 / turretMean, rule.GetProperty("turretFactor").GetDouble(), 5);
        Assert.Equal(388_300 / hullMean, rule.GetProperty("hullFactor").GetDouble(), 5);

        foreach (var id in TurretIds)
        {
            Assert.Equal(Math.Round(Price(id, 3) * (455_900 / turretMean) / 100.0, MidpointRounding.AwayFromZero) * 100.0, Price(id, 4));
        }

        foreach (var id in HullIds)
        {
            Assert.Equal(Math.Round(HullPrice(id, 3) * (388_300 / hullMean) / 100.0, MidpointRounding.AwayFromZero) * 100.0, HullPrice(id, 4));
        }
    }

    // ── the game uses M4 ─────────────────────────────────────────────────────────

    [Fact]
    public async Task ALevel30Hull_FightsOnItsM4RowArmour_NotOnLevel29s()
    {
        var playerId = await CreatePlayerAsync("legend", 10_000_000);
        AssertOk(await _service.BuyAsync(playerId, "titan", Ct));
        for (var level = 1; level <= GarageCatalog.HullMaxLevel; level++)
        {
            AssertOk(await _service.UpgradeAsync(playerId, "titan", Ct));
        }

        AssertOk(await _service.EquipAsync(playerId, "titan", Ct));
        var loadout = await new GarageLoadoutSource(_service, _catalog).GetLoadoutAsync(playerId, Ct);
        Assert.Equal(("titan", 30), (loadout.HullId, loadout.HullModification));
        Assert.Equal(Stat("titan", 30, "armor"), loadout.MaxHealth);
        Assert.Equal(RscRows.GeneratedHullRows("titan")[4].Stats["armor"], loadout.MaxHealth);
        Assert.NotEqual(Stat("titan", 29, "armor"), loadout.MaxHealth);
    }

    [Fact]
    public async Task AnM3Owner_KeepsM3_EquipsIt_AndWaitsForM4sOwnRank()
    {
        // Nothing migrates garage_items: an owned M3 stays M3, and the upgrade to M4 waits for M4's own rank.
        var playerId = await CreatePlayerAsync(MinRank("railgun", 3), 10_000_000);
        AssertOk(await _service.BuyAsync(playerId, "railgun", Ct));
        for (var level = 1; level <= 3; level++)
        {
            AssertOk(await _service.UpgradeAsync(playerId, "railgun", Ct));
        }

        AssertOk(await _service.EquipAsync(playerId, "railgun", Ct));
        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Contains(state.Items, i => i.ItemId == "railgun" && i.Modification == 3);
        Assert.Equal("railgun", state.Equipped.TurretId);

        var refused = await _service.UpgradeAsync(playerId, "railgun", Ct);
        Assert.False(refused.IsSuccess);
        Assert.Equal(Arena.Contracts.Realtime.ErrorCodes.RankTooLow, refused.ErrorCode);
    }

    [Fact]
    public void Bots_PickM4_AtM4sRank_AndM3OneRankBelow()
    {
        Assert.True(_catalog.TryGet("shaft", out var shaft));
        Assert.Equal(4, BotLoadoutPolicy.HighestModification(shaft, Progression.RankIndex("legend")));
        Assert.Equal(3, BotLoadoutPolicy.HighestModification(shaft, Progression.RankIndex("generalissimo")));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private string MinRank(string id, int level)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        return item.MinRankId(level);
    }

    private int Price(string id, int level)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        return item.ListedPrice(level);
    }

    private double Stat(string id, int level, string key)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        return item.Modifications[level].Stats[key];
    }

    private static void AssertOk(GarageActionResult result) => Assert.True(result.IsSuccess, result.ErrorCode);

    private async Task<string> CreatePlayerAsync(string rankId, int crystals)
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("m4"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        Assert.True(await _players.UpdateProgressAsync(record!.Id, Progression.ThresholdForRank(rankId), crystals, Progression.StartingStars, Ct));
        return record.Id;
    }
}
