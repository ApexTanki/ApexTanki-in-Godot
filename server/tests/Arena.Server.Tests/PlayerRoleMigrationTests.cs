using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/CHAT_COMMANDS_SPEC.md §2.1-§2.2: the guarded <c>players.role</c> migration of
/// <see cref="SqliteDatabase.InitializeAsync"/> (add the column with its default, no back-fill, never again), the fresh
/// schema's column, and <see cref="PlayerRepository.SetRoleAsync"/>. The temp-file pattern of SqliteDatabaseTests.
/// </summary>
public sealed class PlayerRoleMigrationTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-role-tests-{Guid.NewGuid():N}.db");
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
    public async Task InitializeAsync_OnAFreshFile_CreatesTheRoleColumn_AndANewPlayerIsAPlayer()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        Assert.Contains(SqliteDatabase.RoleColumn, await ColumnsAsync());
        var players = new PlayerRepository(database);
        var created = await players.CreateAsync("fresh_role", "hash", Ct);
        Assert.Equal(PlayerRoles.Player, created!.Role);
        Assert.Equal(PlayerRoles.Player, (await players.GetByIdAsync(created.Id, Ct))!.Role);
    }

    [Fact]
    public async Task InitializeAsync_OnALegacyFile_AddsTheColumn_AndExistingRowsReadPlayer_AndASecondRunIsANoOp()
    {
        var playerId = await CreateLegacyDatabaseAsync();
        Assert.DoesNotContain(SqliteDatabase.RoleColumn, await ColumnsAsync());
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        Assert.Contains(SqliteDatabase.RoleColumn, await ColumnsAsync());
        var players = new PlayerRepository(database);
        var record = await players.GetByIdAsync(playerId, Ct);
        Assert.Equal(PlayerRoles.Player, record!.Role);
        Assert.Equal("player", await ReadRawRoleAsync(playerId));

        // Made an admin, then initialised again: the migration does not run twice and keeps the value.
        Assert.NotNull(await players.SetRoleAsync("legacy_role", PlayerRoles.Admin, Ct));
        await database.InitializeAsync(Ct);
        Assert.Single(await ColumnsAsync(), c => c == SqliteDatabase.RoleColumn);
        Assert.Equal(PlayerRoles.Admin, (await players.GetByIdAsync(playerId, Ct))!.Role);
    }

    [Fact]
    public async Task SetRoleAsync_IsCaseInsensitiveOnTheName_NormalisesTheRole_AndIsNullForAnUnknownUser()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        var players = new PlayerRepository(database);
        var created = await players.CreateAsync("Role_User", "hash", Ct);

        var admin = await players.SetRoleAsync("role_user", " Admin ", Ct);

        Assert.NotNull(admin);
        Assert.Equal((created!.Id, "Role_User", PlayerRoles.Admin), (admin!.Id, admin.Username, admin.Role));
        Assert.Equal("admin", await ReadRawRoleAsync(created.Id));
        Assert.Equal(PlayerRoles.Player, (await players.SetRoleAsync("ROLE_USER", "player", Ct))!.Role);
        Assert.Null(await players.SetRoleAsync("nobody_here", PlayerRoles.Admin, Ct));
        await Assert.ThrowsAsync<ArgumentException>(() => players.SetRoleAsync("role_user", "root", Ct));
        Assert.Equal(PlayerRoles.Player, (await players.GetByIdAsync(created.Id, Ct))!.Role);
    }

    [Fact]
    public async Task AGarbageOrNullStoredRole_ReadsAsPlayer_AndAnUpperCaseAdminAsAdmin()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        var players = new PlayerRepository(database);
        var created = await players.CreateAsync("garbage_role", "hash", Ct);

        await WriteRawRoleAsync(created!.Id, "superuser");
        Assert.Equal(PlayerRoles.Player, (await players.GetByIdAsync(created.Id, Ct))!.Role);
        await WriteRawRoleAsync(created.Id, "ADMIN");
        Assert.Equal(PlayerRoles.Admin, (await players.GetByUsernameAsync("garbage_role", Ct))!.Role);
    }

    [Fact]
    public async Task InitializeAsync_WhileAnotherConnectionAddsTheRoleColumn_DoesNotAddItTwice()
    {
        // `set-role` and a starting server migrating one legacy file at once: the other side holds the write lock with
        // the column added but not yet committed, so this side's first check finds no column and waits for the lock.
        // The file is today's schema minus `role` (and already WAL), so every earlier step of InitializeAsync only reads
        // and the wait is exactly MigrateRoleAsync's BEGIN IMMEDIATE.
        var setup = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await setup.InitializeAsync(Ct);
        var playerId = (await new PlayerRepository(setup).CreateAsync("race_role", "hash", Ct))!.Id;
        await using var other = new SqliteConnection(ConnectionString());
        await other.OpenAsync(Ct);
        await using (var drop = other.CreateCommand())
        {
            drop.CommandText = "ALTER TABLE players DROP COLUMN role;";
            await drop.ExecuteNonQueryAsync(Ct);
        }

        Assert.DoesNotContain(SqliteDatabase.RoleColumn, await ColumnsAsync());
        var transaction = other.BeginTransaction(deferred: false);
        await using (var alter = other.CreateCommand())
        {
            alter.Transaction = transaction;
            alter.CommandText = "ALTER TABLE players ADD COLUMN role TEXT NOT NULL DEFAULT 'player';";
            await alter.ExecuteNonQueryAsync(Ct);
        }

        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        // Microsoft.Data.Sqlite's async calls run synchronously, and its busy wait blocks the caller: run it elsewhere.
        var initialize = Task.Run(() => database.InitializeAsync(Ct), Ct);
        for (var i = 0; i < 3 && !initialize.IsCompleted; i++)
        {
            await Task.Delay(50, Ct);
        }

        Assert.False(initialize.IsCompleted, "InitializeAsync should wait for the other connection's write lock");
        await transaction.CommitAsync(Ct);
        await transaction.DisposeAsync();

        await initialize; // before the fix: SqliteException "duplicate column name: role"
        Assert.Single(await ColumnsAsync(), c => c == SqliteDatabase.RoleColumn);
        Assert.Equal(PlayerRoles.Player, (await new PlayerRepository(database).GetByIdAsync(playerId, Ct))!.Role);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>The players table as it stood before the chat commands (total_xp, no role), with one row; returns its id.</summary>
    private async Task<string> CreateLegacyDatabaseAsync()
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
                total_xp INT NOT NULL DEFAULT 0,
                crystals INT NOT NULL DEFAULT 0,
                stars INT NOT NULL DEFAULT 0,
                created_at_utc TEXT NOT NULL
            );
            INSERT INTO players (id, username, password_hash, total_xp, crystals, stars, created_at_utc)
            VALUES (@id, 'legacy_role', 'hash', 250, 5000, 0, '2026-09-12T12:00:00.000Z');
            """;
        command.Parameters.AddWithValue("@id", playerId);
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

    private async Task<string?> ReadRawRoleAsync(string playerId)
    {
        await using var connection = new SqliteConnection(ConnectionString());
        await connection.OpenAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT role FROM players WHERE id = @id;";
        command.Parameters.AddWithValue("@id", playerId);
        return (string?)await command.ExecuteScalarAsync(Ct);
    }

    private async Task WriteRawRoleAsync(string playerId, string role)
    {
        await using var connection = new SqliteConnection(ConnectionString());
        await connection.OpenAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "UPDATE players SET role = @role WHERE id = @id;";
        command.Parameters.AddWithValue("@role", role);
        command.Parameters.AddWithValue("@id", playerId);
        Assert.Equal(1, await command.ExecuteNonQueryAsync(Ct));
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
