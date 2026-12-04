using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Logging;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Hull levels (owner rebalance of 2026-11-05, GarageCatalog.HullLevels.cs): every hull has the levels 0..30 in place of M0..M4,
/// published as its modifications. Level n is gated at rank n of the ladder (level 0, the purchase, at recruit; level 30 at
/// legend) and costs <see cref="GarageCatalog.HullLevelPrices"/>[n] (1 000 … 155 900, 1 000 000 in all, the same for every hull);
/// every stat and garage-table cell runs in a straight line from the hull's M0 row (level 0) to its M4 row (level 30). A stored
/// M_k becomes level round(7.5 k) once (<c>SqliteDatabase.MigrateHullLevelsAsync</c>), and a kit's hull at M_k is given at that
/// level and priced at every level up to it (<see cref="GarageCatalogItem.KitPrice"/>).
/// </summary>
public sealed class HullLevelsTests : IAsyncLifetime
{
    private static readonly string[] HullIds = ["wasp", "hornet", "hunter", "dictator", "viking", "titan", "mammoth"];

    /// <summary>The level prices, typed here (GarageCatalog.HullLevels.cs: geometric from 1 000, ratio 1.183254, rounded to 100).</summary>
    private static readonly int[] LevelPrices =
    [
        1_000, 1_200, 1_400, 1_700, 2_000, 2_300, 2_700, 3_200, 3_800, 4_500,
        5_400, 6_400, 7_500, 8_900, 10_500, 12_500, 14_800, 17_500, 20_700, 24_500,
        28_900, 34_200, 40_500, 48_000, 56_700, 67_100, 79_400, 94_000, 111_200, 131_600,
        155_900,
    ];

    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-hull-levels-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _catalog = new();

    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── (a) the catalog ──────────────────────────────────────────────────────────

    [Fact]
    public void TheLevelPrices_AreTheTable_StartAt1000_RiseEveryLevel_AndAddUpToOneMillion()
    {
        Assert.Equal(LevelPrices, GarageCatalog.HullLevelPrices.ToArray());
        Assert.Equal(31, GarageCatalog.HullLevelPrices.Length);
        Assert.Equal(30, GarageCatalog.HullMaxLevel);
        Assert.Equal(1_000_000, GarageCatalog.HullLevelPrices.Sum());
        for (var level = 1; level < LevelPrices.Length; level++)
        {
            Assert.True(LevelPrices[level] > LevelPrices[level - 1], $"level {level} must cost more than level {level - 1}");
        }
    }

    [Theory]
    [MemberData(nameof(Hulls))]
    public void EveryHull_Has31Levels_GatedAtTheLadderInOrder_AndPricedByTheTable(string id)
    {
        Assert.True(_catalog.TryGet(id, out var hull));
        Assert.Equal(GarageCategories.Hull, hull.Category);
        Assert.True(hull.IsUpgradable);
        Assert.Equal(31, hull.Modifications.Length);
        Assert.Equal(30, hull.MaxLevel);
        Assert.Equal(Enumerable.Range(0, 31), hull.Modifications.Select(m => m.Level));
        Assert.Equal(Progression.RankIds, hull.Modifications.Select(m => m.MinRankId).ToArray());
        Assert.Equal(("recruit", "private", "legend"), (hull.MinRankId(0), hull.MinRankId(1), hull.MinRankId(30)));
        Assert.Equal(LevelPrices, hull.Modifications.Select(m => m.Price).ToArray());
        Assert.All(Enumerable.Range(0, 31), level => Assert.Equal(LevelPrices[level], hull.ListedPrice(level)));
        Assert.All(hull.Modifications, m => Assert.Null(m.Mechanics));
    }

    [Theory]
    [MemberData(nameof(Hulls))]
    public void Level0_IsTheM0Row_AndLevel30_IsTheM4Row(string id)
    {
        Assert.True(_catalog.TryGet(id, out var hull));
        var rows = RscRows.GeneratedHullRows(id);
        Assert.Equal(5, rows.Count);
        foreach (var (level, row) in new[] { (0, rows[0]), (30, rows[4]) })
        {
            var stats = hull.Modifications[level].Stats;
            Assert.Equal(row.Stats.Keys.Order(), stats.Keys.Order());
            foreach (var (key, expected) in row.Stats)
            {
                // Armor is whole hit points (every RSC maxHealth is); the physics keep 4 decimals.
                Assert.Equal(key == "armor" ? expected : Math.Round(expected, 4), stats[key], 9);
            }

            Assert.Equal(row.Table, hull.Modifications[level].Properties!);
        }

        // The rows themselves are the RSC file (M0) and the derived M4 of rsc_items.json + m4_progression.json.
        var m0 = RscRows.Merged.Value.RootElement.GetProperty("hulls").GetProperty(id).GetProperty("modifications")[0];
        var m4 = RscRows.Merged.Value.RootElement.GetProperty("hulls").GetProperty(id).GetProperty("modifications")[4];
        Assert.Equal(m0.GetProperty("maxHealth").GetDouble(), hull.Modifications[0].Stats["armor"]);
        Assert.Equal(m4.GetProperty("maxHealth").GetDouble(), hull.Modifications[30].Stats["armor"]);
        Assert.Equal(m0.GetProperty("physics").GetProperty("speedMS").GetDouble(), hull.Modifications[0].Stats["speed"], 4);
        Assert.Equal(m4.GetProperty("physics").GetProperty("speedMS").GetDouble(), hull.Modifications[30].Stats["speed"], 4);
    }

    [Theory]
    [MemberData(nameof(Hulls))]
    public void EveryStat_RunsInAStraightLineFromM0ToM4_AndIsMonotoneBetween(string id)
    {
        Assert.True(_catalog.TryGet(id, out var hull));
        var first = hull.Modifications[0].Stats;
        var last = hull.Modifications[30].Stats;
        foreach (var key in first.Keys)
        {
            var (from, to) = (first[key], last[key]);
            var tolerance = key == "armor" ? 0.5 : 0.0001 + 1e-9; // each level and the two ends are rounded to 4 decimals
            for (var level = 0; level <= 30; level++)
            {
                var value = hull.Modifications[level].Stats[key];
                var line = from + ((to - from) * level / 30.0);
                Assert.True(Math.Abs(value - line) <= tolerance, $"{id} level {level} {key}: {value}, the line says {line}");
                if (level == 0)
                {
                    continue;
                }

                var before = hull.Modifications[level - 1].Stats[key];
                Assert.True(to >= from ? value >= before : value <= before, $"{id} {key}: level {level} ({value}) against {level - 1} ({before})");
            }
        }

        // The garage table follows the same line, cell for cell (DAMAGE-style ranges have none on a hull).
        var cells = hull.Modifications[0].Properties!.Select(p => p.Property).ToArray();
        Assert.Contains("HULL_ARMOR", cells);
        for (var level = 1; level <= 30; level++)
        {
            Assert.Equal(cells, hull.Modifications[level].Properties!.Select(p => p.Property).ToArray());
            for (var i = 0; i < cells.Length; i++)
            {
                var (a, b) = (hull.Modifications[0].Properties![i].Value, hull.Modifications[30].Properties![i].Value);
                var (now, before) = (hull.Modifications[level].Properties![i].Value, hull.Modifications[level - 1].Properties![i].Value);
                Assert.True(b >= a ? now >= before : now <= before, $"{id} {cells[i]}: level {level} ({now}) against {level - 1} ({before})");
                Assert.True(Math.Abs(now - (a + ((b - a) * level / 30.0))) <= 0.5, $"{id} {cells[i]} level {level}: {now}");
            }
        }
    }

    [Fact]
    public void AnOldModification_MapsToTheLevelAtTheSameFraction_RoundedHalfUp()
    {
        Assert.Equal(new[] { 0, 8, 15, 23, 30 }, Enumerable.Range(0, 5).Select(GarageCatalog.HullLevelOfOldModification).ToArray());
        Assert.Equal(0, GarageCatalog.HullLevelOfOldModification(-1));
        Assert.Equal(30, GarageCatalog.HullLevelOfOldModification(7));
    }

    [Fact]
    public void KitPrice_OfAHull_IsEveryLevelUpToIt_AndOfATurret_ItsListedPrice()
    {
        Assert.True(_catalog.TryGet("dictator", out var dictator));
        Assert.Equal(1_000, dictator.KitPrice(0));
        Assert.Equal(LevelPrices.Take(9).Sum(), dictator.KitPrice(8));    // the old M1
        Assert.Equal(19_300, dictator.KitPrice(8));
        Assert.Equal(1_000_000, dictator.KitPrice(30));
        Assert.Equal(1_000_000, dictator.KitPrice(99));                   // clamped to the top level

        Assert.True(_catalog.TryGet("railgun", out var railgun));
        Assert.All(Enumerable.Range(0, 5), k => Assert.Equal(railgun.ListedPrice(k), railgun.KitPrice(k)));
    }

    [Fact]
    public async Task UpgradingAHull_GoesOneLevelAtATime_EachUnlockingExactlyAtItsRank_AndCostingItsLevelPrice()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        var players = new PlayerRepository(database, _clock);
        var service = new GarageService(_catalog, new GarageRepository(database),
            new GarageOptions { SaleDiscountPercent = 0, SaleEndsAtUtc = _clock.UtcNow.AddDays(1) }, _clock);
        var record = await players.CreateAsync(TestApi.NewUsername("hl"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        var playerId = record!.Id;
        var crystals = 2_000_000;
        Assert.True(await players.UpdateProgressAsync(playerId, 0, crystals, Progression.StartingStars, Ct));

        // A recruit buys any hull (level 0) and cannot take level 1.
        AssertOk(await service.BuyAsync(playerId, "titan", Ct));
        crystals -= 1_000;
        AssertRefused(await service.UpgradeAsync(playerId, "titan", Ct), ErrorCodes.RankTooLow);

        foreach (var level in new[] { 1, 2, 3 })
        {
            var rank = Progression.RankIds[level];
            Assert.True(await players.UpdateProgressAsync(playerId, Progression.ThresholdForRank(rank) - 1, crystals, Progression.StartingStars, Ct));
            AssertRefused(await service.UpgradeAsync(playerId, "titan", Ct), ErrorCodes.RankTooLow);

            Assert.True(await players.UpdateProgressAsync(playerId, Progression.ThresholdForRank(rank), crystals, Progression.StartingStars, Ct));
            var response = AssertOk(await service.UpgradeAsync(playerId, "titan", Ct));
            crystals -= LevelPrices[level];
            Assert.Equal(crystals, response.Player.Crystals);
            Assert.Contains(response.Garage.Items, i => i.ItemId == "titan" && i.Modification == level);
            AssertRefused(await service.UpgradeAsync(playerId, "titan", Ct), ErrorCodes.RankTooLow);
        }

        // A legend climbs the rest, and level 30 is the top.
        Assert.True(await players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("legend"), crystals, Progression.StartingStars, Ct));
        for (var level = 4; level <= 30; level++)
        {
            AssertOk(await service.UpgradeAsync(playerId, "titan", Ct));
        }

        AssertRefused(await service.UpgradeAsync(playerId, "titan", Ct), ErrorCodes.MaxModification);
        Assert.Equal(2_000_000 - 1_000_000, (await players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    // ── (b) the one-time migration ───────────────────────────────────────────────

    [Fact]
    public async Task InitializeAsync_MovesEveryOwnedHullFromM1ToM4ToItsLevel_LeavesTurretsAlone_AndRunsOnce()
    {
        await CreatePreLevelsDatabaseAsync();
        var logs = new CapturedLogs();
        using var loggerFactory = LoggerFactory.Create(builder => builder.AddProvider(logs));
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath }, loggerFactory.CreateLogger<SqliteDatabase>());

        await database.InitializeAsync(Ct);

        var expected = new Dictionary<(string, string), long>
        {
            // M0 → 0, M1 → 8, M2 → 15, M3 → 23, M4 → 30, on every hull id.
            [("one", "hunter")] = 0,
            [("one", "wasp")] = 8,
            [("one", "hornet")] = 15,
            [("one", "titan")] = 23,
            [("one", "mammoth")] = 30,
            [("two", "viking")] = 8,
            [("two", "dictator")] = 30,
            // Turrets, paints and supplies keep their modification.
            [("one", "smoky")] = 3,
            [("one", "railgun")] = 1,
            [("one", "hammer")] = 4,
            [("two", "vulcan")] = 2,
            [("two", "green")] = 0,
        };
        Assert.Equal(expected, await ItemsAsync());
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM schema_markers WHERE name = 'hull_levels_2026_11_05';"));
        Assert.Single(logs.Lines, line => line.Contains("Hull levels", StringComparison.Ordinal));
        // Nothing is charged or refunded.
        Assert.Equal(1_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'one';"));
        Assert.Equal(7, await ScalarAsync("SELECT crystals FROM players WHERE id = 'two';"));

        // A second start (and a third, on a fresh instance) leaves the levels where they are: level 8 is not read as an M_k again.
        await database.InitializeAsync(Ct);
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        Assert.Equal(expected, await ItemsAsync());
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM schema_markers WHERE name = 'hull_levels_2026_11_05';"));
        Assert.Single(logs.Lines, line => line.Contains("Hull levels", StringComparison.Ordinal));
    }

    [Fact]
    public async Task ANewDatabase_IsMarkedAtOnce_SoAHullBoughtAtALevelLaterIsNeverMoved()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM schema_markers WHERE name = 'hull_levels_2026_11_05';"));
        await ExecAsync("""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('late', 'late', 'h', 0, '2026-11-06T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES ('late', 'wasp', 3), ('late', 'hornet', 1);
            """);

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        Assert.Equal(3, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'late' AND item_id = 'wasp';"));
        Assert.Equal(1, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'late' AND item_id = 'hornet';"));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    public static TheoryData<string> Hulls()
    {
        var data = new TheoryData<string>();
        foreach (var id in HullIds)
        {
            data.Add(id);
        }

        return data;
    }

    private static GarageActionResponse AssertOk(GarageActionResult result)
    {
        Assert.True(result.IsSuccess, result.ErrorCode);
        return result.Response!;
    }

    private static void AssertRefused(GarageActionResult result, string code)
    {
        Assert.False(result.IsSuccess, "expected a refusal");
        Assert.Equal(code, result.ErrorCode);
    }

    /// <summary>
    /// Today's schema with the marker table dropped (a file from before 2026-11-05 has none) and two players owning hulls at
    /// M0..M4 beside turrets and a paint.
    /// </summary>
    private async Task CreatePreLevelsDatabaseAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync("""
            DROP TABLE schema_markers;
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('one', 'one', 'h', 1000, '2026-11-01T00:00:00.0000000Z'),
                ('two', 'two', 'h', 7, '2026-11-01T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('one', 'hunter', 0), ('one', 'wasp', 1), ('one', 'hornet', 2), ('one', 'titan', 3), ('one', 'mammoth', 4),
                ('one', 'smoky', 3), ('one', 'railgun', 1), ('one', 'hammer', 4),
                ('two', 'viking', 1), ('two', 'dictator', 4), ('two', 'vulcan', 2), ('two', 'green', 0);
            """);
    }

    private async Task<Dictionary<(string, string), long>> ItemsAsync()
    {
        await using var connection = await OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT player_id, item_id, modification FROM garage_items WHERE player_id IN ('one', 'two');";
        var items = new Dictionary<(string, string), long>();
        await using var reader = await command.ExecuteReaderAsync(Ct);
        while (await reader.ReadAsync(Ct))
        {
            items[(reader.GetString(0), reader.GetString(1))] = reader.GetInt64(2);
        }

        return items;
    }

    private async Task<SqliteConnection> OpenAsync()
    {
        var connection = new SqliteConnection(ConnectionString());
        await connection.OpenAsync(Ct);
        return connection;
    }

    private async Task ExecAsync(string sql)
    {
        await using var connection = await OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = sql;
        await command.ExecuteNonQueryAsync(Ct);
    }

    private async Task<long> ScalarAsync(string sql)
    {
        await using var connection = await OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = sql;
        return Convert.ToInt64(await command.ExecuteScalarAsync(Ct), System.Globalization.CultureInfo.InvariantCulture);
    }

    private string ConnectionString()
        => new SqliteConnectionStringBuilder
        {
            DataSource = _databasePath,
            Mode = SqliteOpenMode.ReadWriteCreate,
            Pooling = true,
        }.ToString();

    private void CleanupDatabaseFiles()
    {
        try
        {
            using var probe = new SqliteConnection(ConnectionString());
            SqliteConnection.ClearPool(probe);
        }
        catch (Exception)
        {
            // best effort
        }

        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
        {
            try
            {
                File.Delete(_databasePath + suffix);
            }
            catch (IOException)
            {
                // still open by a straggling connection; the temp folder is cleaned by the OS eventually
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }
}
