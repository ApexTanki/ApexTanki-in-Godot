using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/CHAT_COMMANDS_SPEC.md §2.2: <c>Arena.Server set-role &lt;username&gt; &lt;player|admin&gt;</c> — its recognition,
/// its exit codes (0 success, 1 usage or an invalid role, 2 no such player, 3 no database file, 5 a database error), its
/// lines, the migration of a legacy file, and that a missing file is never created. Output goes to injected writers (A44).
/// </summary>
public sealed class RoleCommandTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-rolecmd-tests-{Guid.NewGuid():N}.db");
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly StringWriter _output = new();
    private readonly StringWriter _error = new();

    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        _output.Dispose();
        _error.Dispose();
        return Task.CompletedTask;
    }

    [Theory]
    [InlineData(new[] { "set-role" }, true)]
    [InlineData(new[] { "set-role", "name", "admin" }, true)]
    [InlineData(new[] { "--Database:Path=x.db", "--Jwt:Secret=abc" }, false)]
    [InlineData(new[] { "--set-role" }, false)]
    [InlineData(new[] { "Set-Role", "name", "admin" }, false)]
    [InlineData(new[] { "name", "set-role" }, false)]
    [InlineData(new string[0], false)]
    public void IsInvocation_IsTheExactFirstWord(string[] args, bool expected)
        => Assert.Equal(expected, RoleCommand.IsInvocation(args));

    [Theory]
    [InlineData("set-role")]
    [InlineData("set-role only_name")]
    [InlineData("set-role name admin extra")]
    public async Task WrongArgumentCount_IsUsage_ExitOne(string commandLine)
    {
        var code = await RunAsync(commandLine.Split(' '));

        Assert.Equal(1, code);
        Assert.Equal(RoleCommand.UsageLine, _error.ToString().Trim());
        Assert.Equal("", _output.ToString());
    }

    [Fact]
    public async Task AnInvalidRole_IsExitOne_BeforeTheDatabaseIsTouched()
    {
        var code = await RunAsync(["set-role", "someone", "root"]);

        Assert.Equal(1, code);
        Assert.Equal("set-role: role must be one of: player, admin", _error.ToString().Trim());
        Assert.False(File.Exists(_databasePath));
    }

    [Fact]
    public async Task APathWithNoFile_IsExitThree_AndCreatesNoFileOrDirectory()
    {
        var directory = Path.Combine(Path.GetTempPath(), $"arena-rolecmd-none-{Guid.NewGuid():N}");
        var path = Path.Combine(directory, "none.db");

        var code = await RoleCommand.RunAsync(["set-role", "nobody", "admin"], new DatabaseOptions { Path = path }, _output, _error, Ct);

        Assert.Equal(3, code);
        Assert.Equal($"set-role: no database at {Path.GetFullPath(path)}", _error.ToString().Trim());
        Assert.False(Directory.Exists(directory));
        Assert.False(File.Exists(path));
    }

    [Fact]
    public async Task AnUnknownUser_IsExitTwo()
    {
        await CreateDatabaseWithPlayerAsync("known_user");

        var code = await RunAsync(["set-role", "unknown_user", "admin"]);

        Assert.Equal(2, code);
        Assert.Equal($"set-role: no player named 'unknown_user' in {_databasePath}", _error.ToString().Trim());
    }

    [Fact]
    public async Task Success_IsExitZero_ChangesTheRow_AndIgnoresConfigurationArguments()
    {
        var players = await CreateDatabaseWithPlayerAsync("Promoted_User");

        var code = await RunAsync(["set-role", "promoted_user", " Admin ", "--Database:Path=" + _databasePath]);

        Assert.Equal(0, code);
        Assert.Equal($"set-role: Promoted_User is now admin (was player) in {_databasePath}", _output.ToString().Trim());
        Assert.Equal("", _error.ToString());
        Assert.Equal(PlayerRoles.Admin, (await players.GetByUsernameAsync("Promoted_User", Ct))!.Role);

        _output.GetStringBuilder().Clear();
        Assert.Equal(0, await RunAsync(["set-role", "PROMOTED_USER", "player"]));
        Assert.Equal($"set-role: Promoted_User is now player (was admin) in {_databasePath}", _output.ToString().Trim());
        Assert.Equal(PlayerRoles.Player, (await players.GetByUsernameAsync("promoted_user", Ct))!.Role);
    }

    [Fact]
    public async Task ALegacyFile_IsMigratedFirst()
    {
        await using (var connection = new SqliteConnection(ConnectionString()))
        {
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
                VALUES ('legacy-id', 'old_timer', 'hash', 2, 0, 5000, 0, '2026-09-12T12:00:00.000Z');
                """;
            await command.ExecuteNonQueryAsync(Ct);
        }

        var code = await RunAsync(["set-role", "old_timer", "admin"]);

        Assert.Equal(0, code);
        Assert.Equal($"set-role: old_timer is now admin (was player) in {_databasePath}", _output.ToString().Trim());
        var record = await new PlayerRepository(new SqliteDatabase(new DatabaseOptions { Path = _databasePath })).GetByIdAsync("legacy-id", Ct);
        Assert.Equal((PlayerRoles.Admin, 100), (record!.Role, record.TotalXp)); // both migrations ran
    }

    [Fact]
    public async Task AFileThatIsNotADatabase_IsExitFive_WithOneLine_AndIsLeftAsItWas()
    {
        const string content = "not a database, just text\n";
        await File.WriteAllTextAsync(_databasePath, content, Ct);

        var code = await RunAsync(["set-role", "anyone", "admin"]);

        // Not an unhandled exception: set_role.cmd would read its crash exit code as "this build does not know set-role".
        Assert.Equal(RoleCommand.ExitDatabaseError, code);
        Assert.Equal(5, code);
        var line = _error.ToString().Trim();
        Assert.StartsWith($"set-role: database error at {_databasePath}: ", line, StringComparison.Ordinal);
        Assert.DoesNotContain('\n', line);
        Assert.Equal("", _output.ToString());
        // The pooled connection may still hold the file open, so read it shared.
        await using var file = new FileStream(_databasePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var reader = new StreamReader(file);
        Assert.Equal(content, await reader.ReadToEndAsync(Ct));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private Task<int> RunAsync(string[] args)
        => RoleCommand.RunAsync(args, new DatabaseOptions { Path = _databasePath }, _output, _error, Ct);

    private async Task<PlayerRepository> CreateDatabaseWithPlayerAsync(string username)
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        var players = new PlayerRepository(database);
        Assert.NotNull(await players.CreateAsync(username, "hash", Ct));
        return players;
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
