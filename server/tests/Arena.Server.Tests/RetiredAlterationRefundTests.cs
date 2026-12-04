using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The removed turret alterations (owner request of 2026-10-09): <see cref="SqliteDatabase.InitializeAsync"/> credits every
/// owner the list price of each alteration they bought — from the frozen price table, because the catalog that listed them is
/// gone — and drops <c>garage_alterations</c>, once: a second start changes nothing. A fresh file never gets the table. The
/// mirror of <see cref="RetiredLoadoutRefundTests"/>.
/// </summary>
public sealed class RetiredAlterationRefundTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-alteration-refund-tests-{Guid.NewGuid():N}.db");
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
    public void RetiredAlterationRefunds_AreTheFortyFourListPrices_OfTheRanksThatUnlockedThem()
    {
        var refunds = SqliteDatabase.RetiredAlterationRefunds;

        Assert.Equal(44, refunds.Count);
        Assert.Equal(3_405_000, refunds.Values.Sum(price => (long)price));
        // The price was the rank's alone: 20 000 at master sergeant … 200 000 at general (17 of the 18 prices are used).
        Assert.Equal(17, refunds.Values.Distinct().Count());
        Assert.Equal(20_000, refunds["smoky_assault_rounds"]);
        Assert.Equal(100_000, refunds["smoky_cryo_rounds"]);
        Assert.Equal(180_000, refunds["railgun_hyperspace_rounds"]);
        Assert.Equal(200_000, refunds["ricochet_berserk"]);
        // Every id starts with the turret it belonged to.
        Assert.All(refunds.Keys, id => Assert.Contains(id[..id.IndexOf('_')],
            new[] { "smoky", "firebird", "twins", "railgun", "isida", "thunder", "hammer", "freeze", "ricochet", "shaft", "vulcan" }));
    }

    // ── the migration ────────────────────────────────────────────────────────────

    [Fact]
    public async Task InitializeAsync_OnAFreshFile_NeverCreatesTheTable()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        Assert.DoesNotContain(SqliteDatabase.RetiredAlterationsTable, await NamesAsync("table"));
    }

    [Fact]
    public async Task InitializeAsync_OnAFileThatRanTheAlterations_RefundsEveryOwner_AndDropsTheTable_AndASecondRunChangesNothing()
    {
        await CreateAlterationDatabaseAsync();
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        // one: two alterations, one of them mounted — 20 000 + 180 000.
        Assert.Equal(1_000 + 20_000 + 180_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'one';"));
        // two: one alteration on each of two turrets, neither mounted — 50 000 + 120 000.
        Assert.Equal(7 + 50_000 + 120_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'two';"));
        // rich: the credit is capped at int.MaxValue like every crystal credit.
        Assert.Equal(int.MaxValue, await ScalarAsync("SELECT crystals FROM players WHERE id = 'rich';"));
        // unknown: an id the price table does not have refunds 0; the priced row beside it refunds its price.
        Assert.Equal(75 + 65_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'unknown';"));
        // bystander: no row, nothing.
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));
        // The row of "gone", a player who no longer exists, is refunded to nobody: the five balances add up to the refunds above.
        Assert.Equal(201_000L + 170_007 + int.MaxValue + 65_075 + 300,
            await ScalarAsync("SELECT COALESCE(SUM(crystals), 0) FROM players;"));

        Assert.DoesNotContain(SqliteDatabase.RetiredAlterationsTable, await NamesAsync("table"));
        // What the players own is untouched: turrets, and the skins that live in another table.
        Assert.Equal(1, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'one' AND item_id = 'railgun';"));
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'one';"));

        // The second start finds no table: no refund twice.
        await database.InitializeAsync(Ct);
        Assert.Equal(1_000 + 20_000 + 180_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'one';"));
        Assert.Equal(7 + 50_000 + 120_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'two';"));
        Assert.Equal(75 + 65_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'unknown';"));
    }

    [Fact]
    public async Task InitializeAsync_AnEmptyTable_IsDroppedAndRefundsNothing()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync(OldAlterationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('solo', 'solo', 'h', 50, '2026-10-08T00:00:00.0000000Z');
            """);

        await database.InitializeAsync(Ct);

        Assert.DoesNotContain(SqliteDatabase.RetiredAlterationsTable, await NamesAsync("table"));
        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'solo';"));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>The removed table, as <c>SchemaSql</c> created it (git baseline 8468f9d, SqliteDatabase.cs).</summary>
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
    /// Today's schema plus the removed table, and six players: "one" owns two alterations (one mounted), "two" owns two on
    /// different turrets, "rich" nearly <see cref="int.MaxValue"/> crystals and a 200 000 alteration, "unknown" a row whose
    /// id the price table does not have beside a priced one, "bystander" none; a row of the deleted player "gone".
    /// </summary>
    private async Task CreateAlterationDatabaseAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync(OldAlterationTableSql + """
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('one', 'one', 'h', 1000, '2026-10-08T00:00:00.0000000Z'),
                ('two', 'two', 'h', 7, '2026-10-08T00:00:00.0000000Z'),
                ('rich', 'rich', 'h', 2147483000, '2026-10-08T00:00:00.0000000Z'),
                ('unknown', 'unknown', 'h', 75, '2026-10-08T00:00:00.0000000Z'),
                ('bystander', 'bystander', 'h', 300, '2026-10-08T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('one', 'smoky', 0), ('one', 'railgun', 1), ('two', 'smoky', 0), ('two', 'thunder', 0), ('rich', 'ricochet', 0);
            INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES ('one', 'smoky_xt', 'smoky', 1);
            INSERT INTO garage_alterations (player_id, alteration_id, item_id, mounted) VALUES
                ('one', 'smoky_assault_rounds', 'smoky', 1),
                ('one', 'railgun_hyperspace_rounds', 'railgun', 0),
                ('two', 'smoky_high_precision_aiming_system', 'smoky', 0),
                ('two', 'thunder_sledgehammer_rounds', 'thunder', 0),
                ('rich', 'ricochet_berserk', 'ricochet', 1),
                ('unknown', 'no_such_alteration', 'smoky', 0),
                ('unknown', 'thunder_small_caliber_charging_machine', 'thunder', 0),
                ('gone', 'smoky_autocannon', 'smoky', 0);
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
