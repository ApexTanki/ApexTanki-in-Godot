using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Logging;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The removed micro-upgrades (owner request of 2026-10-19): <see cref="SqliteDatabase.InitializeAsync"/> drops the table
/// <c>garage_item_upgrades</c> with every player's progress and installing steps, once, and refunds <b>nothing</b> — the owner
/// chose to drop the crystals spent rather than credit them (unlike <see cref="RetiredAlterationRefundTests"/> and its
/// siblings). A second start finds no table and changes nothing.
/// </summary>
public sealed class RemovedMicroUpgradesTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-micro-upgrades-tests-{Guid.NewGuid():N}.db");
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
    public async Task InitializeAsync_OnAFileThatRanTheMicroUpgrades_DropsTheTable_RefundsNothing_AndASecondRunChangesNothing()
    {
        await CreateMicroUpgradeDatabaseAsync();
        Assert.Contains("garage_item_upgrades", await TableNamesAsync());
        var logs = new CapturedLogs();
        using var loggerFactory = LoggerFactory.Create(builder => builder.AddProvider(logs));
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath }, loggerFactory.CreateLogger<SqliteDatabase>());

        await database.InitializeAsync(Ct);

        Assert.DoesNotContain("garage_item_upgrades", await TableNamesAsync());
        // Nobody is refunded: every balance is what it was, the owners of the steps (one, two) and the bystander alike.
        Assert.Equal(1_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'one';"));
        Assert.Equal(7, await ScalarAsync("SELECT crystals FROM players WHERE id = 'two';"));
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));
        Assert.Equal(1_307, await ScalarAsync("SELECT COALESCE(SUM(crystals), 0) FROM players;"));
        // What the players own is untouched: the items stay as they were.
        Assert.Equal(1, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'one' AND item_id = 'hammer';"));
        Assert.Equal(0, await ScalarAsync("SELECT modification FROM garage_items WHERE player_id = 'two' AND item_id = 'vulcan';"));
        // The cleanup is logged once, naming the table.
        Assert.Single(logs.Lines, line => line.Contains("garage_item_upgrades", StringComparison.Ordinal));

        // The second start finds no table: nothing changes and nothing is logged again.
        var tablesAfterFirst = await TableNamesAsync();
        await database.InitializeAsync(Ct);
        Assert.Equal(tablesAfterFirst, await TableNamesAsync());
        Assert.Equal(1_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'one';"));
        Assert.Equal(7, await ScalarAsync("SELECT crystals FROM players WHERE id = 'two';"));
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));
        Assert.Single(logs.Lines, line => line.Contains("garage_item_upgrades", StringComparison.Ordinal));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>
    /// Today's schema plus the removed table (<c>garage_item_upgrades</c> as the schema created it), and three players: "one" has
    /// a finished ladder of hammer M0 and a step of M1 still installing, "two" seven steps of the vulcan, and "bystander" none.
    /// </summary>
    private async Task CreateMicroUpgradeDatabaseAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync("""
            CREATE TABLE garage_item_upgrades (
                player_id TEXT NOT NULL,
                item_id TEXT NOT NULL,
                modification INT NOT NULL,
                level INT NOT NULL DEFAULT 0,
                ready_at_ms INTEGER NULL,
                PRIMARY KEY (player_id, item_id, modification)
            );
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('one', 'one', 'h', 1000, '2026-10-18T00:00:00.0000000Z'),
                ('two', 'two', 'h', 7, '2026-10-18T00:00:00.0000000Z'),
                ('bystander', 'bystander', 'h', 300, '2026-10-18T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('one', 'hammer', 1), ('two', 'vulcan', 0), ('bystander', 'smoky', 0);
            INSERT INTO garage_item_upgrades (player_id, item_id, modification, level, ready_at_ms) VALUES
                ('one', 'hammer', 0, 20, NULL),
                ('one', 'hammer', 1, 3, 1760000000000),
                ('two', 'vulcan', 0, 7, NULL);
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

    private async Task<List<string>> TableNamesAsync()
    {
        await using var connection = await OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name;";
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
