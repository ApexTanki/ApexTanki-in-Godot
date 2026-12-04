using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/RANKS.md §2 → Storage: the guarded <c>total_xp</c> migration of <see cref="SqliteDatabase.InitializeAsync"/>
/// (add the column, back-fill once from the legacy level / xp pair, never touch it again); and the tables of the removed
/// Bomb Defusal mode, which a new database no longer gets and an old one keeps.
/// </summary>
public sealed class SqliteDatabaseTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-db-tests-{Guid.NewGuid():N}.db");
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
    public async Task InitializeAsync_OnAFreshFile_CreatesThePlayersTableWithTotalXp()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        Assert.Contains("total_xp", await ColumnsAsync());
        var players = new PlayerRepository(database);
        var created = await players.CreateAsync("fresh_user", "hash", Ct);
        Assert.NotNull(created);
        Assert.Equal(0, created!.TotalXp);
        Assert.Equal(0, (await players.GetByIdAsync(created.Id, Ct))!.TotalXp);
    }

    [Theory]
    [InlineData(1, 0, 0)]
    [InlineData(1, 40, 40)]
    [InlineData(2, 0, 100)]
    [InlineData(3, 10, 260)]        // 100 + 150 + 10
    [InlineData(4, 200, 650)]       // 100 + 150 + 200 + 200
    [InlineData(10, 0, 2_700)]      // Σ_{l=1}^{9} (100 + (l−1)·50) = 900 + 50·36
    [InlineData(80, 0, 161_950)]    // 100·79 + 25·79·78
    [InlineData(0, 30, 30)]         // corrupted level below 1: no completed levels
    [InlineData(2, -7, 100)]        // corrupted negative xp ignored
    public async Task InitializeAsync_OnALegacyFile_AddsTotalXpAndBackfillsFromLevelAndXp(int level, int xp, int expectedTotalXp)
    {
        var playerId = await CreateLegacyDatabaseAsync(level, xp);
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        Assert.Contains("total_xp", await ColumnsAsync());
        var record = await new PlayerRepository(database).GetByIdAsync(playerId, Ct);
        Assert.NotNull(record);
        Assert.Equal(expectedTotalXp, record!.TotalXp);
        Assert.Equal(Progression.RankIdForTotalXp(expectedTotalXp), record.ToProfile().Rank.Id);
    }

    [Fact]
    public async Task InitializeAsync_RunTwice_DoesNotBackfillAgain_AndLeavesLegacyColumnsAlone()
    {
        var playerId = await CreateLegacyDatabaseAsync(level: 4, xp: 200); // → 650 once migrated
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        var players = new PlayerRepository(database);
        Assert.True(await players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("captain"), 7, 1, Ct));

        await database.InitializeAsync(Ct);

        var record = await players.GetByIdAsync(playerId, Ct);
        Assert.NotNull(record);
        Assert.Equal(Progression.ThresholdForRank("captain"), record!.TotalXp); // not reset to 650
        Assert.Equal(7, record.Crystals);
        Assert.Equal(1, record.Stars);
        Assert.Equal("captain", record.ToProfile().Rank.Id);

        // The legacy columns stay in the table, untouched by the repository.
        var columns = await ColumnsAsync();
        Assert.Contains("level", columns);
        Assert.Contains("xp", columns);
        Assert.Equal((4, 200), await ReadLegacyLevelAndXpAsync(playerId));
    }

    [Fact]
    public async Task UpdateProgressAsync_StoresTotalXp_AndClampsNegativeValuesToZero()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        var players = new PlayerRepository(database);
        var created = await players.CreateAsync("progress_user", "hash", Ct);
        Assert.NotNull(created);

        Assert.True(await players.UpdateProgressAsync(created!.Id, 2_250_000, 3, 4, Ct));
        var legend = await players.GetByIdAsync(created.Id, Ct);
        Assert.Equal(2_250_000, legend!.TotalXp);
        Assert.Equal("Legend", legend.ToProfile().Rank.Name);

        Assert.True(await players.UpdateProgressAsync(created.Id, -50, 3, 4, Ct));
        Assert.Equal(0, (await players.GetByIdAsync(created.Id, Ct))!.TotalXp);

        Assert.False(await players.UpdateProgressAsync(Guid.NewGuid().ToString("D"), 10, 0, 0, Ct));
    }

    /// <summary>The tables of the removed Bomb Defusal mode (2026-10-17): a new database no longer gets them.</summary>
    private static readonly string[] RemovedBombDefusalTables = ["bd_matches", "bd_match_players", "player_reports"];

    [Fact]
    public async Task InitializeAsync_OnAFreshFile_CreatesNoTableOfTheRemovedBombDefusalMode()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        var tables = await TableNamesAsync();
        Assert.Contains("players", tables);
        Assert.All(RemovedBombDefusalTables, table => Assert.DoesNotContain(table, tables));
    }

    [Fact]
    public async Task InitializeAsync_LeavesTheTablesOfTheRemovedBombDefusalMode_InAnExistingFile()
    {
        // No destructive migration: a database written by an older server keeps those tables and their rows, unread.
        await using (var connection = new SqliteConnection(ConnectionString()))
        {
            await connection.OpenAsync(Ct);
            await using var command = connection.CreateCommand();
            command.CommandText = """
                CREATE TABLE bd_matches (match_id TEXT PRIMARY KEY, variant_id TEXT NOT NULL);
                INSERT INTO bd_matches (match_id, variant_id) VALUES ('bdm_old', 'dust2_summer');
                """;
            await command.ExecuteNonQueryAsync(Ct);
        }

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        Assert.Contains("bd_matches", await TableNamesAsync());
        await using var check = new SqliteConnection(ConnectionString());
        await check.OpenAsync(Ct);
        await using var count = check.CreateCommand();
        count.CommandText = "SELECT COUNT(*) FROM bd_matches;";
        Assert.Equal(1L, (long)(await count.ExecuteScalarAsync(Ct))!);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private async Task<List<string>> TableNamesAsync()
    {
        var names = new List<string>();
        await using var connection = new SqliteConnection(ConnectionString());
        await connection.OpenAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT name FROM sqlite_master WHERE type = 'table';";
        await using var reader = await command.ExecuteReaderAsync(Ct);
        while (await reader.ReadAsync(Ct))
        {
            names.Add(reader.GetString(0));
        }

        return names;
    }

    /// <summary>Creates the pre-ranks players table (no total_xp) with one row; returns its id.</summary>
    private async Task<string> CreateLegacyDatabaseAsync(int level, int xp)
    {
        var playerId = Guid.NewGuid().ToString("D");
        await using var connection = new SqliteConnection(ConnectionString());
        await connection.OpenAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = """
            CREATE TABLE players (
                id TEXT PRIMARY KEY,
                username TEXT NOT NULL UNIQUE COLLATE NOCASE,
                password_hash TEXT NOT NULL,
                level INT NOT NULL DEFAULT 1,
                xp INT NOT NULL DEFAULT 0,
                crystals INT NOT NULL DEFAULT 0,
                stars INT NOT NULL DEFAULT 0,
                created_at_utc TEXT NOT NULL
            );
            INSERT INTO players (id, username, password_hash, level, xp, crystals, stars, created_at_utc)
            VALUES (@id, 'legacy_user', 'hash', @level, @xp, 5000, 0, '2026-09-12T12:00:00.000Z');
            """;
        command.Parameters.AddWithValue("@id", playerId);
        command.Parameters.AddWithValue("@level", level);
        command.Parameters.AddWithValue("@xp", xp);
        await command.ExecuteNonQueryAsync(Ct);
        return playerId;
    }

    private async Task<List<string>> ColumnsAsync()
    {
        var columns = new List<string>();
        await using var connection = new SqliteConnection(ConnectionString());
        await connection.OpenAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "PRAGMA table_info(players);";
        await using var reader = await command.ExecuteReaderAsync(Ct);
        var nameOrdinal = reader.GetOrdinal("name");
        while (await reader.ReadAsync(Ct))
        {
            columns.Add(reader.GetString(nameOrdinal));
        }

        return columns;
    }

    private async Task<(int Level, int Xp)> ReadLegacyLevelAndXpAsync(string playerId)
    {
        await using var connection = new SqliteConnection(ConnectionString());
        await connection.OpenAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT level, xp FROM players WHERE id = @id;";
        command.Parameters.AddWithValue("@id", playerId);
        await using var reader = await command.ExecuteReaderAsync(Ct);
        Assert.True(await reader.ReadAsync(Ct), "player row should exist");
        return (reader.GetInt32(0), reader.GetInt32(1));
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
