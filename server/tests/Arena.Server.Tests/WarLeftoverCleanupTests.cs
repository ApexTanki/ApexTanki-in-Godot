using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The removed War: Domination event (owner request of 2026-10-03): <see cref="SqliteDatabase.InitializeAsync"/>
/// refunds a database's war memberships, takes the four war paints out of the garage (an equipped one becomes green)
/// and drops the fifteen <c>war_*</c> tables with their indexes — once: a second start changes nothing. A fresh file
/// never gets a war table. The temp-file pattern of PlayerRoleMigrationTests.
/// </summary>
public sealed class WarLeftoverCleanupTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-war-cleanup-tests-{Guid.NewGuid():N}.db");
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));

    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    [Fact]
    public async Task InitializeAsync_OnAFreshFile_CreatesNoWarTable()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        Assert.DoesNotContain(await NamesAsync("table"), n => n.StartsWith("war_", StringComparison.Ordinal));
    }

    [Fact]
    public async Task InitializeAsync_OnAFileThatRanTheEvent_RefundsResetsAndDrops_AndASecondRunChangesNothing()
    {
        await CreateWarDatabaseAsync();
        var warTables = (await NamesAsync("table")).Count(n => n.StartsWith("war_", StringComparison.Ordinal));
        Assert.Equal(SqliteDatabase.RemovedWarTables.Length, warTables);
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        // bears: two seasons, 500 + 700; lions: one, capped at int.MaxValue like every crystal credit; bystander: none.
        Assert.Equal(1_000 + 500 + 700, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bears';"));
        Assert.Equal(int.MaxValue, await ScalarAsync("SELECT crystals FROM players WHERE id = 'lions';"));
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));

        // A war paint still equipped becomes green, which the player owns (granted again where the row is missing);
        // every other equipped paint stays, and no war paint is owned any more.
        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'bears';"));
        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'lions';"));
        Assert.Equal("red", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'bystander';"));
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'lions' AND item_id = 'green';"));
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE item_id LIKE 'war\\_%' ESCAPE '\\';"));
        Assert.Equal(3, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'bears';")); // smoky, wasp, green

        Assert.DoesNotContain(await NamesAsync("table"), n => n.StartsWith("war_", StringComparison.Ordinal));
        Assert.DoesNotContain(await NamesAsync("index"), n => n.StartsWith("ix_war_", StringComparison.Ordinal));

        // The second start finds nothing left: no refund twice.
        await database.InitializeAsync(Ct);
        Assert.Equal(1_000 + 500 + 700, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bears';"));
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));
    }

    [Fact]
    public async Task InitializeAsync_WithAWarPaintButNoWarTables_StillResetsIt()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync("""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('wolves', 'wolves', 'h', 50, '2026-09-26T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES ('wolves', 'green', 0), ('wolves', 'war_wolves', 0);
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES ('wolves', 'smoky', 'wasp', 'war_wolves');
            """);

        await database.InitializeAsync(Ct);

        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'wolves';"));
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE item_id = 'war_wolves';"));
        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'wolves';"));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>
    /// Today's schema plus the event's fifteen tables (war_memberships and its index as the event shipped them), and
    /// three players: "bears" paid two seasons and wears war_bears, "lions" paid one with nearly int.MaxValue crystals,
    /// wears war_lions and has lost its green row, "bystander" never joined.
    /// </summary>
    private async Task CreateWarDatabaseAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        // The other fourteen only have to exist (with a row) to be dropped; their columns do not matter here.
        var tables = string.Concat(SqliteDatabase.RemovedWarTables
            .Where(t => t != "war_memberships")
            .Select(t => $"CREATE TABLE {t} (season_id TEXT, note TEXT);\nINSERT INTO {t} VALUES ('s1', 'a row');\n"));
        await ExecAsync(tables + """
            CREATE TABLE war_memberships (
                season_id TEXT NOT NULL,
                player_id TEXT NOT NULL,
                faction TEXT,
                status TEXT NOT NULL,
                request_id TEXT NOT NULL,
                paid_crystals INT NOT NULL,
                purchased_at_utc TEXT NOT NULL,
                assigned_at_utc TEXT,
                PRIMARY KEY (season_id, player_id)
            );
            CREATE INDEX ix_war_memberships_faction ON war_memberships (season_id, faction, status);
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('bears', 'bears', 'h', 1000, '2026-09-26T00:00:00.0000000Z'),
                ('lions', 'lions', 'h', 2147483000, '2026-09-26T00:00:00.0000000Z'),
                ('bystander', 'bystander', 'h', 300, '2026-09-26T00:00:00.0000000Z');
            INSERT INTO war_memberships VALUES
                ('s1', 'bears', 'bears', 'assigned', 'r1', 500, '2026-09-26T00:00:00.0000000Z', '2026-09-27T00:00:00.0000000Z'),
                ('s2', 'bears', 'bears', 'assigned', 'r2', 700, '2026-09-28T00:00:00.0000000Z', '2026-09-29T00:00:00.0000000Z'),
                ('s2', 'lions', NULL, 'pending', 'r3', 1000, '2026-09-28T00:00:00.0000000Z', NULL);
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('bears', 'smoky', 0), ('bears', 'wasp', 0), ('bears', 'green', 0), ('bears', 'war_bears', 0),
                ('lions', 'smoky', 0), ('lions', 'wasp', 0), ('lions', 'war_distributor', 0), ('lions', 'war_lions', 0),
                ('bystander', 'green', 0), ('bystander', 'red', 0);
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES
                ('bears', 'smoky', 'wasp', 'war_bears'),
                ('lions', 'smoky', 'wasp', 'war_lions'),
                ('bystander', 'smoky', 'wasp', 'red');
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

    private async Task<string?> TextAsync(string sql)
    {
        await using var connection = await OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = sql;
        return (string?)await command.ExecuteScalarAsync(Ct);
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
