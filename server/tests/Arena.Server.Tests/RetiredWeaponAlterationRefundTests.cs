using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The removed weapon alterations of 2026-10-14, Zenith and Cinder on the striker (owner request of 2026-10-15):
/// <see cref="SqliteDatabase.InitializeAsync"/> credits every owner the list price of each one they bought — from the frozen
/// price table, because the table that listed them is gone — and drops <c>garage_weapon_alterations</c>, once: a second start
/// changes nothing. A fresh file never gets the table. The mirror of <see cref="RetiredAlterationRefundTests"/> (the 44
/// alterations of 2026-10-09, table <c>garage_alterations</c>), which this migration follows and does not touch.
/// </summary>
public sealed class RetiredWeaponAlterationRefundTests : IAsyncLifetime
{
    private readonly string _databasePath =
        Path.Combine(Path.GetTempPath(), $"arena-weapon-alteration-refund-tests-{Guid.NewGuid():N}.db");
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));

    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── the price table ──────────────────────────────────────────────────────────

    [Fact]
    public void RetiredWeaponAlterationRefunds_AreTheTwoFlatListPrices_OfZenithAndCinder()
    {
        var refunds = SqliteDatabase.RetiredWeaponAlterationRefunds;

        Assert.Equal(2, refunds.Count);
        Assert.Equal(85_000, refunds["striker_zenith"]);
        Assert.Equal(55_000, refunds["striker_cinder"]);
        Assert.Equal("garage_weapon_alterations", SqliteDatabase.RetiredWeaponAlterationsTable);
        // The table of the 44 alterations of 2026-10-09 is another one, and its ids are not in this table.
        Assert.NotEqual(SqliteDatabase.RetiredAlterationsTable, SqliteDatabase.RetiredWeaponAlterationsTable);
        Assert.DoesNotContain(SqliteDatabase.RetiredAlterationRefunds.Keys, id => refunds.ContainsKey(id));
    }

    // ── the migration ────────────────────────────────────────────────────────────

    [Fact]
    public async Task InitializeAsync_OnAFreshFile_NeverCreatesTheTable()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        Assert.DoesNotContain(SqliteDatabase.RetiredWeaponAlterationsTable, await NamesAsync("table"));
        Assert.DoesNotContain(SqliteDatabase.RetiredAlterationsTable, await NamesAsync("table"));
    }

    [Fact]
    public async Task InitializeAsync_OnAFileThatNeverHadTheTable_ChangesNothing_NowAndOnEveryLaterStart()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync("""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('solo', 'solo', 'h', 50, '2026-10-14T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES ('solo', 'striker', 2);
            """);

        await database.InitializeAsync(Ct);
        await database.InitializeAsync(Ct);

        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'solo';"));
        Assert.Equal(2, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'solo' AND item_id = 'striker';"));
        Assert.DoesNotContain(SqliteDatabase.RetiredWeaponAlterationsTable, await NamesAsync("table"));
    }

    [Fact]
    public async Task InitializeAsync_OnAFileThatRanTheAlterations_RefundsEveryOwner_AndDropsTheTable_AndASecondRunChangesNothing()
    {
        await CreateAlterationDatabaseAsync();
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        // zen: Zenith, mounted — 85 000.
        Assert.Equal(1_000 + 85_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'zen';"));
        // cin: Cinder, not mounted — 55 000.
        Assert.Equal(7 + 55_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'cin';"));
        // both: Zenith and Cinder (Cinder mounted) — 85 000 + 55 000, summed per player.
        Assert.Equal(20 + 85_000 + 55_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'both';"));
        // dormant: Zenith held without the striker (a dormant alteration) — still paid for, still refunded.
        Assert.Equal(85_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'dormant';"));
        // rich: the credit is capped at int.MaxValue like every crystal credit.
        Assert.Equal(int.MaxValue, await ScalarAsync("SELECT crystals FROM players WHERE id = 'rich';"));
        // unknown: an id the price table does not have refunds 0; the priced row beside it refunds its price.
        Assert.Equal(75 + 55_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'unknown';"));
        // bystander: no row, nothing.
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));
        // The row of "gone", a player who no longer exists, is refunded to nobody: the balances add up to the refunds above.
        Assert.Equal(86_000L + 55_007 + 140_020 + 85_000 + int.MaxValue + 55_075 + 300,
            await ScalarAsync("SELECT COALESCE(SUM(crystals), 0) FROM players;"));

        Assert.DoesNotContain(SqliteDatabase.RetiredWeaponAlterationsTable, await NamesAsync("table"));

        // The second start finds no table: no refund twice.
        await database.InitializeAsync(Ct);
        Assert.Equal(1_000 + 85_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'zen';"));
        Assert.Equal(7 + 55_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'cin';"));
        Assert.Equal(20 + 85_000 + 55_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'both';"));
        Assert.Equal(85_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'dormant';"));
        Assert.Equal(75 + 55_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'unknown';"));
        Assert.DoesNotContain(SqliteDatabase.RetiredWeaponAlterationsTable, await NamesAsync("table"));
    }

    [Fact]
    public async Task InitializeAsync_AMountedAlteration_IsRefunded_AndTheStrikerStaysEquippedAndOwned()
    {
        await CreateAlterationDatabaseAsync();

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        // zen had Zenith mounted on the striker: the refund is paid, the mounted state goes with the table, and the turret
        // itself — owned, equipped, at its modification — is exactly what it was: it simply plays as the stock striker.
        Assert.Equal(1_000 + 85_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'zen';"));
        Assert.Equal(1, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'zen' AND item_id = 'striker';"));
        Assert.Equal(1, await ScalarAsync(
            "SELECT COUNT(*) FROM garage_equipped WHERE player_id = 'zen' AND turret_id = 'striker' AND hull_id = 'hunter';"));
    }

    [Fact]
    public async Task InitializeAsync_TheOtherTablesAreUntouched()
    {
        await CreateAlterationDatabaseAsync();
        var before = await SnapshotAsync();

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        // Only the crystals of the owners and the dropped table differ: every row of every other table is what it was.
        Assert.Equal(before, await SnapshotAsync());
        Assert.Equal(2, await ScalarAsync("SELECT COUNT(*) FROM garage_skins;"));
        Assert.Equal(3, await ScalarAsync("SELECT quantity FROM garage_supplies WHERE player_id = 'zen' AND item_id = 'health';"));
        Assert.Equal(2, await ScalarAsync("SELECT quantity FROM garage_containers WHERE player_id = 'both' AND container_id = 'container_0';"));
        Assert.Equal(8, await ScalarAsync("SELECT COUNT(*) FROM players;"));
    }

    [Fact]
    public async Task InitializeAsync_AnEmptyTable_IsDroppedAndRefundsNothing()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync(WeaponAlterationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('solo', 'solo', 'h', 50, '2026-10-14T00:00:00.0000000Z');
            """);

        await database.InitializeAsync(Ct);

        Assert.DoesNotContain(SqliteDatabase.RetiredWeaponAlterationsTable, await NamesAsync("table"));
        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'solo';"));
    }

    [Fact]
    public async Task InitializeAsync_TheTwoRemovals_AreIndependent_AndAddUp()
    {
        // A file that ran both generations: the 44 of 2026-10-09 (garage_alterations, paid by the rank) and Zenith / Cinder of
        // 2026-10-14 (garage_weapon_alterations, flat). Each migration pays its own table at its own prices and drops it.
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync(OldAlterationTableSql + WeaponAlterationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('both', 'both', 'h', 10, '2026-10-14T00:00:00.0000000Z');
            INSERT INTO garage_alterations (player_id, alteration_id, item_id, mounted) VALUES
                ('both', 'smoky_assault_rounds', 'smoky', 0), ('both', 'railgun_hyperspace_rounds', 'railgun', 1);
            INSERT INTO garage_weapon_alterations (player_id, alteration_id, turret_id, mounted) VALUES
                ('both', 'striker_zenith', 'striker', 1);
            """);

        await database.InitializeAsync(Ct);

        Assert.Equal(10 + 20_000 + 180_000 + 85_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'both';"));
        Assert.DoesNotContain(SqliteDatabase.RetiredAlterationsTable, await NamesAsync("table"));
        Assert.DoesNotContain(SqliteDatabase.RetiredWeaponAlterationsTable, await NamesAsync("table"));

        await database.InitializeAsync(Ct);
        Assert.Equal(10 + 20_000 + 180_000 + 85_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'both';"));
    }

    [Fact]
    public async Task InitializeAsync_TheOldTableAlone_IsStillRefundedAtItsOwnPrices_AndTheWeaponTableIsNotCreated()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync(OldAlterationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('old', 'old', 'h', 1, '2026-10-08T00:00:00.0000000Z');
            INSERT INTO garage_alterations (player_id, alteration_id, item_id, mounted) VALUES ('old', 'smoky_cryo_rounds', 'smoky', 1);
            """);

        await database.InitializeAsync(Ct);

        Assert.Equal(1 + 100_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'old';"));
        Assert.DoesNotContain(SqliteDatabase.RetiredAlterationsTable, await NamesAsync("table"));
        Assert.DoesNotContain(SqliteDatabase.RetiredWeaponAlterationsTable, await NamesAsync("table"));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>The removed table of 2026-10-14, as <c>SchemaSql</c> created it before this removal.</summary>
    private const string WeaponAlterationTableSql = """
        CREATE TABLE garage_weapon_alterations (
            player_id TEXT NOT NULL,
            alteration_id TEXT NOT NULL,
            turret_id TEXT NOT NULL,
            mounted INT NOT NULL DEFAULT 0,
            PRIMARY KEY (player_id, alteration_id)
        );

        """;

    /// <summary>The table of the 44 alterations of 2026-10-09 (the one <see cref="RetiredAlterationRefundTests"/> covers).</summary>
    private const string OldAlterationTableSql = """
        CREATE TABLE garage_alterations (
            player_id TEXT NOT NULL,
            alteration_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            mounted INT NOT NULL DEFAULT 0,
            PRIMARY KEY (player_id, alteration_id)
        );

        """;

    /// <summary>
    /// Today's schema plus the removed table, and seven players: "zen" owns Zenith (mounted) on a striker it has equipped,
    /// "cin" Cinder, "both" both (Cinder mounted), "dormant" Zenith without the striker, "rich" nearly
    /// <see cref="int.MaxValue"/> crystals and Cinder, "unknown" a row whose id the price table does not have beside a priced
    /// one, "bystander" none; a row of the deleted player "gone". Rows in the other garage tables must survive.
    /// </summary>
    private async Task CreateAlterationDatabaseAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync(WeaponAlterationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('zen', 'zen', 'h', 1000, '2026-10-14T00:00:00.0000000Z'),
                ('cin', 'cin', 'h', 7, '2026-10-14T00:00:00.0000000Z'),
                ('both', 'both', 'h', 20, '2026-10-14T00:00:00.0000000Z'),
                ('dormant', 'dormant', 'h', 0, '2026-10-14T00:00:00.0000000Z'),
                ('rich', 'rich', 'h', 2147483000, '2026-10-14T00:00:00.0000000Z'),
                ('unknown', 'unknown', 'h', 75, '2026-10-14T00:00:00.0000000Z'),
                ('bystander', 'bystander', 'h', 300, '2026-10-14T00:00:00.0000000Z'),
                ('empty', 'empty', 'h', 0, '2026-10-14T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('zen', 'smoky', 0), ('zen', 'striker', 1), ('cin', 'striker', 0), ('both', 'striker', 3), ('both', 'hunter', 0),
                ('rich', 'striker', 0), ('unknown', 'striker', 0);
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES ('zen', 'striker', 'hunter', 'green');
            INSERT INTO garage_supplies (player_id, item_id, quantity) VALUES ('zen', 'health', 3);
            INSERT INTO garage_containers (player_id, container_id, quantity) VALUES ('both', 'container_0', 2);
            INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES
                ('zen', 'smoky_xt', 'smoky', 1), ('both', 'hunter_xt', 'hunter', 0);
            INSERT INTO garage_weapon_alterations (player_id, alteration_id, turret_id, mounted) VALUES
                ('zen', 'striker_zenith', 'striker', 1),
                ('cin', 'striker_cinder', 'striker', 0),
                ('both', 'striker_zenith', 'striker', 0),
                ('both', 'striker_cinder', 'striker', 1),
                ('dormant', 'striker_zenith', 'striker', 0),
                ('rich', 'striker_cinder', 'striker', 1),
                ('unknown', 'no_such_alteration', 'striker', 0),
                ('unknown', 'striker_cinder', 'striker', 0),
                ('gone', 'striker_zenith', 'striker', 0);
            """);
    }

    /// <summary>Every row of the garage tables other than the dropped one, as text: what a migration must leave alone.</summary>
    private async Task<string> SnapshotAsync()
    {
        var parts = new List<string>();
        foreach (var (table, columns) in new[]
                 {
                     ("garage_items", "player_id || '|' || item_id || '|' || modification"),
                     ("garage_equipped", "player_id || '|' || turret_id || '|' || hull_id || '|' || paint_id"),
                     ("garage_supplies", "player_id || '|' || item_id || '|' || quantity"),
                     ("garage_containers", "player_id || '|' || container_id || '|' || quantity"),
                     ("garage_skins", "player_id || '|' || skin_id || '|' || item_id || '|' || mounted"),
                     ("players", "id || '|' || username"),
                 })
        {
            await using var connection = await OpenAsync();
            await using var command = connection.CreateCommand();
            command.CommandText = $"SELECT {columns} FROM {table} ORDER BY 1;";
            await using var reader = await command.ExecuteReaderAsync(Ct);
            while (await reader.ReadAsync(Ct))
            {
                parts.Add($"{table}:{reader.GetString(0)}");
            }
        }

        return string.Join("\n", parts);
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
