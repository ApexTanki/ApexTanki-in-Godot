using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The removed Loadout screen (owner request of 2026-10-03, docs/GARAGE_2017_2019_SPEC.md §6.5):
/// <see cref="SqliteDatabase.InitializeAsync"/> refunds the crystals spent on the old, invented 50-step micro-upgrades —
/// from the frozen pre-RSC price table and the stored step — and drops <c>garage_micro_upgrades</c> and
/// <c>garage_weapon_configurations</c>, once: a second start changes nothing. A fresh file never gets either table. The
/// mirror of <see cref="WarLeftoverCleanupTests"/>.
/// </summary>
public sealed class RetiredLoadoutRefundTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-loadout-refund-tests-{Guid.NewGuid():N}.db");
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));

    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── the rule ─────────────────────────────────────────────────────────────────

    [Theory]
    // The worked values of the spec (§6.5). B is the listed price of the NEXT modification (M3's own at M3).
    [InlineData("smoky", 0, 10, 540)]        // B = 12 400
    [InlineData("smoky", 0, 11, 647)]        // step 10 with the eleventh still running: it was charged at its start
    [InlineData("railgun", 1, 25, 20_200)]   // B = 79 200
    [InlineData("thunder", 3, 50, 186_225)]  // B = 186 200, every step: the sum of the ceilings
    [InlineData("vulcan", 2, 1, 173)]        // B = 219 600
    [InlineData("smoky", 0, 0, 0)]
    [InlineData("thunder", 3, 51, 186_225)]  // never more than the 50 steps the old table allowed
    public void RetiredMicroRefund_IsTheSumOfTheOldStepPrices(string itemId, int modification, int paidSteps, long expected)
        => Assert.Equal(expected, SqliteDatabase.RetiredMicroRefund(itemId, modification, paidSteps));

    [Theory]
    [InlineData("hunter")]   // hulls never had micro-upgrade rows
    [InlineData("no_such_turret")]
    public void RetiredMicroRefund_OfAnItemTheOldFeatureNeverPriced_IsNull(string itemId)
        => Assert.Null(SqliteDatabase.RetiredMicroRefund(itemId, 0, 10));

    [Fact]
    public void RetiredMicroPrices_AreTheElevenTurretsOfTheReleasedCatalog()
    {
        // git baseline 1388e92, GarageCatalog.cs — the prices the released servers charged, not today's RSC prices.
        Assert.Equal(11, SqliteDatabase.RetiredMicroPrices.Count);
        Assert.All(SqliteDatabase.RetiredMicroPrices.Values, prices => Assert.Equal(4, prices.Length));
        Assert.Equal(new[] { 450, 12_400, 61_800, 152_500 }, SqliteDatabase.RetiredMicroPrices["smoky"].AsEnumerable());
        Assert.Equal(new[] { 800, 17_600, 79_200, 199_300 }, SqliteDatabase.RetiredMicroPrices["railgun"].AsEnumerable());
        Assert.Equal(new[] { 2_000, 24_900, 89_500, 219_600 }, SqliteDatabase.RetiredMicroPrices["vulcan"].AsEnumerable());
    }

    // ── the migration ────────────────────────────────────────────────────────────

    [Fact]
    public async Task InitializeAsync_OnAFreshFile_CreatesNeitherTable()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        var tables = await NamesAsync("table");
        Assert.All(SqliteDatabase.RetiredLoadoutTables, table => Assert.DoesNotContain(table, tables));
    }

    [Fact]
    public async Task InitializeAsync_OnAFileThatRanTheLoadout_RefundsAndDrops_AndASecondRunChangesNothing()
    {
        await CreateLoadoutDatabaseAsync();
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        // one: smoky M0 at step 10 (540) + railgun M1 at step 25 (20 200) + vulcan M2 at step 1 (173).
        Assert.Equal(1_000 + 540 + 20_200 + 173, await ScalarAsync("SELECT crystals FROM players WHERE id = 'one';"));
        // running: smoky M0 at step 10 with the eleventh step installing — charged when it started.
        Assert.Equal(200 + 647, await ScalarAsync("SELECT crystals FROM players WHERE id = 'running';"));
        // elite: thunder M3, all 50 steps.
        Assert.Equal(186_225, await ScalarAsync("SELECT crystals FROM players WHERE id = 'elite';"));
        // rich: the credit is capped at int.MaxValue like every crystal credit.
        Assert.Equal(int.MaxValue, await ScalarAsync("SELECT crystals FROM players WHERE id = 'rich';"));
        // unknown: a row naming an item the old feature never priced refunds 0; its smoky row at step 0 refunds 0 too.
        Assert.Equal(75, await ScalarAsync("SELECT crystals FROM players WHERE id = 'unknown';"));
        // bystander: no row; a configuration alone cost nothing.
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));

        var tables = await NamesAsync("table");
        Assert.All(SqliteDatabase.RetiredLoadoutTables, table => Assert.DoesNotContain(table, tables));
        // What the players own is untouched: a free modification already taken is kept.
        Assert.Equal(1, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'one' AND item_id = 'railgun';"));

        // The second start finds neither table: no refund twice.
        await database.InitializeAsync(Ct);
        Assert.Equal(1_000 + 540 + 20_200 + 173, await ScalarAsync("SELECT crystals FROM players WHERE id = 'one';"));
        Assert.Equal(200 + 647, await ScalarAsync("SELECT crystals FROM players WHERE id = 'running';"));
        Assert.Equal(186_225, await ScalarAsync("SELECT crystals FROM players WHERE id = 'elite';"));
    }

    [Fact]
    public async Task InitializeAsync_WithOnlyTheConfigurationTable_DropsItAndRefundsNothing()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync(OldConfigurationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('solo', 'solo', 'h', 50, '2026-09-26T00:00:00.0000000Z');
            INSERT INTO garage_weapon_configurations (player_id, item_id, alteration_id) VALUES ('solo', 'thunder', 'triple_strike');
            """);

        await database.InitializeAsync(Ct);

        Assert.DoesNotContain("garage_weapon_configurations", await NamesAsync("table"));
        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'solo';"));
    }

    [Fact]
    public async Task InitializeAsync_ARowOfADeletedPlayer_IsNotRefundedToAnybody()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync(OldMicroUpgradeTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('kept', 'kept', 'h', 10, '2026-09-26T00:00:00.0000000Z');
            INSERT INTO garage_micro_upgrades (player_id, item_id, modification, step) VALUES ('gone', 'smoky', 0, 10);
            """);

        await database.InitializeAsync(Ct);

        Assert.Equal(10, await ScalarAsync("SELECT crystals FROM players WHERE id = 'kept';"));
        Assert.Equal(10, await ScalarAsync("SELECT COALESCE(SUM(crystals), 0) FROM players;"));
        Assert.DoesNotContain("garage_micro_upgrades", await NamesAsync("table"));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>The removed table, as <c>SchemaSql</c> created it (git baseline 1388e92 … b47d2e7, SqliteDatabase.cs).</summary>
    private const string OldMicroUpgradeTableSql = """
        CREATE TABLE garage_micro_upgrades (
            player_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            modification INT NOT NULL CHECK(modification BETWEEN 0 AND 3),
            step INT NOT NULL DEFAULT 0 CHECK(step BETWEEN 0 AND 50),
            ready_at_ms INTEGER NULL,
            speed_up_price INT NOT NULL DEFAULT 0 CHECK(speed_up_price >= 0),
            PRIMARY KEY (player_id, item_id)
        );

        """;

    /// <summary>The other removed table, as <c>SchemaSql</c> created it.</summary>
    private const string OldConfigurationTableSql = """
        CREATE TABLE garage_weapon_configurations (
            player_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            skin_id TEXT NOT NULL DEFAULT 'default',
            alteration_id TEXT NOT NULL DEFAULT 'standard',
            camo_id TEXT NOT NULL DEFAULT '',
            shot_effect_id TEXT NOT NULL DEFAULT 'default',
            PRIMARY KEY (player_id, item_id)
        );

        """;

    /// <summary>
    /// Today's schema plus the two removed tables, and six players: "one" has three turrets with finished steps, "running"
    /// a step still installing, "elite" a fully upgraded M3, "rich" nearly <see cref="int.MaxValue"/> crystals, "unknown" a
    /// row for an item the old feature never priced, "bystander" only a weapon configuration.
    /// </summary>
    private async Task CreateLoadoutDatabaseAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync(OldMicroUpgradeTableSql + OldConfigurationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('one', 'one', 'h', 1000, '2026-09-26T00:00:00.0000000Z'),
                ('running', 'running', 'h', 200, '2026-09-26T00:00:00.0000000Z'),
                ('elite', 'elite', 'h', 0, '2026-09-26T00:00:00.0000000Z'),
                ('rich', 'rich', 'h', 2147483000, '2026-09-26T00:00:00.0000000Z'),
                ('unknown', 'unknown', 'h', 75, '2026-09-26T00:00:00.0000000Z'),
                ('bystander', 'bystander', 'h', 300, '2026-09-26T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('one', 'smoky', 0), ('one', 'railgun', 1), ('one', 'vulcan', 2),
                ('running', 'smoky', 0), ('elite', 'thunder', 3), ('rich', 'thunder', 3);
            INSERT INTO garage_micro_upgrades (player_id, item_id, modification, step, ready_at_ms, speed_up_price) VALUES
                ('one', 'smoky', 0, 10, NULL, 0),
                ('one', 'railgun', 1, 25, NULL, 0),
                ('one', 'vulcan', 2, 1, NULL, 0),
                ('running', 'smoky', 0, 10, 1790000000000, 54),
                ('elite', 'thunder', 3, 50, NULL, 0),
                ('rich', 'thunder', 3, 50, NULL, 0),
                ('unknown', 'plasma_cutter', 0, 20, NULL, 0),
                ('unknown', 'smoky', 0, 0, NULL, 0);
            INSERT INTO garage_weapon_configurations (player_id, item_id, alteration_id) VALUES
                ('one', 'thunder', 'triple_strike'), ('bystander', 'thunder', 'concussive_rounds');
            """);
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

    private async Task<List<string>> NamesAsync(string type)
    {
        await using var connection = await OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT name FROM sqlite_master WHERE type = $type;";
        command.Parameters.AddWithValue("$type", type);
        var names = new List<string>();
        await using var reader = await command.ExecuteReaderAsync(Ct);
        while (await reader.ReadAsync(Ct))
        {
            names.Add(reader.GetString(0));
        }

        return names;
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
