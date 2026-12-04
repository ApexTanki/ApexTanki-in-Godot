using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The paints retired on 2026-10-06 (owner request): purple, carbon and cobalt, and the TLVK paints of 1.0.3b that the paints folder did
/// not keep; and on 2026-10-15 (owner: "keep only the official Tanki Online garage paints") nordic and the paints of the paints folder.
/// <see cref="SqliteDatabase.InitializeAsync"/> credits every owner the paint's frozen price (1 200 / 4 000 / 5 000 / 3 200 for the
/// four, the old tier price 400 / 1 500 / 5 000 / 25 000 for a TLVK paint, nothing for a folder paint; no price paid is stored), turns
/// an equipped one into green, deletes the rows — once: a second start changes nothing. Same temp-file pattern as
/// <see cref="WarLeftoverCleanupTests"/>.
/// </summary>
public sealed class RetiredPaintRefundTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-retired-paint-tests-{Guid.NewGuid():N}.db");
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
    public void RetiredPaintRefunds_AreTheFrozenListPrices()
    {
        Assert.Equal(1_200, SqliteDatabase.RetiredPaintRefunds["purple"]);
        Assert.Equal(4_000, SqliteDatabase.RetiredPaintRefunds["carbon"]);
        Assert.Equal(5_000, SqliteDatabase.RetiredPaintRefunds["cobalt"]);
        Assert.Equal(3_200, SqliteDatabase.RetiredPaintRefunds["nordic"]); // 2026-10-15: this project's own flat colour, no Tanki paint
        // Plus the TLVK paints of 1.0.3b that the paints folder did not keep, at the old tier prices, and the removed paints of the
        // folder (2026-10-15) at 0: none was ever sold for crystals, and /unlockgarage gave all of them to anyone who asked.
        Assert.Equal(
            4 + GarageCatalog.RetiredTlvkPaintRefunds.Count + GarageCatalog.RemovedFolderPaintIds.Length,
            SqliteDatabase.RetiredPaintRefunds.Count);
        Assert.NotEmpty(GarageCatalog.RetiredTlvkPaintRefunds);
        Assert.NotEmpty(GarageCatalog.RemovedFolderPaintIds);
        Assert.All(GarageCatalog.RemovedFolderPaintIds, id => Assert.Equal(0, SqliteDatabase.RetiredPaintRefunds[id]));
    }

    [Fact]
    public async Task InitializeAsync_RetiresTheOldTlvkPaints_RefundsTheTierPrice_AndTheOnesTheFolderKeptLeaveForNothing()
    {
        var (retiredId, refund) = GarageCatalog.RetiredTlvkPaintRefunds.First();
        // A TLVK paint of 1.0.3b that the paints folder had too: its owners kept it until the folder left on 2026-10-15, unrefunded.
        const string KeptId = "aero";
        Assert.False(GarageCatalog.RetiredTlvkPaintRefunds.ContainsKey(KeptId));
        Assert.Contains(KeptId, GarageCatalog.RemovedFolderPaintIds);
        Assert.False(new GarageCatalog().TryGet(KeptId, out _));
        Assert.False(new GarageCatalog().TryGet(retiredId, out _));
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync($"""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('tl', 'tl', 'h', 100, '2026-10-06T00:00:00.0000000Z'),
                ('keep', 'keep', 'h', 50, '2026-10-06T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('tl', 'smoky', 0), ('tl', 'wasp', 0), ('tl', 'green', 0), ('tl', '{retiredId}', 0), ('tl', '{KeptId}', 0),
                ('keep', 'green', 0), ('keep', '{KeptId}', 0);
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES
                ('tl', 'smoky', 'wasp', '{retiredId}'),
                ('keep', 'smoky', 'wasp', '{KeptId}');
            """);

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        // tl is credited the gone TLVK paint's tier price and nothing for aero; keep is credited nothing at all.
        Assert.Equal(100 + refund, await ScalarAsync("SELECT crystals FROM players WHERE id = 'tl';"));
        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'keep';"));
        Assert.Equal(0, await ScalarAsync($"SELECT COUNT(*) FROM garage_items WHERE item_id IN ('{retiredId}', '{KeptId}');"));
        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'tl';"));
        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'keep';"));
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'keep' AND item_id = 'green';"));

        // No refund twice.
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        Assert.Equal(100 + refund, await ScalarAsync("SELECT crystals FROM players WHERE id = 'tl';"));
        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'keep';"));
    }

    [Fact]
    public async Task InitializeAsync_RemovesTheFolderPaintsForNothing_AndRefundsNordicAtItsListPrice()
    {
        // 2026-10-15: the paints folder and nordic left the game. acid is a folder paint the owner's list of 2026-10-25 did not bring back.
        const string FolderId = "acid";
        Assert.Contains(FolderId, GarageCatalog.RemovedFolderPaintIds);
        Assert.False(new GarageCatalog().TryGet(FolderId, out _));
        Assert.False(new GarageCatalog().TryGet("nordic", out _));
        var first = GarageCatalog.RemovedFolderPaintIds[0];
        var last = GarageCatalog.RemovedFolderPaintIds[^1];
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync($"""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('fan', 'fan', 'h', 700, '2026-10-15T00:00:00.0000000Z'),
                ('nor', 'nor', 'h', 100, '2026-10-15T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('fan', 'smoky', 0), ('fan', 'wasp', 0), ('fan', 'green', 0), ('fan', '{FolderId}', 0), ('fan', '{first}', 0), ('fan', '{last}', 0),
                ('nor', 'smoky', 0), ('nor', 'wasp', 0), ('nor', 'green', 0), ('nor', 'red', 0), ('nor', 'nordic', 0), ('nor', 'aero', 0);
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES
                ('fan', 'smoky', 'wasp', '{FolderId}'),
                ('nor', 'smoky', 'wasp', 'red');
            """);

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        // fan owned three folder paints and wore one: all gone, green on, not one crystal credited.
        Assert.Equal(700, await ScalarAsync("SELECT crystals FROM players WHERE id = 'fan';"));
        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'fan';"));
        Assert.Equal(0, await ScalarAsync($"SELECT COUNT(*) FROM garage_items WHERE item_id IN ('{FolderId}', '{first}', '{last}');"));
        Assert.Equal(3, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'fan';")); // smoky, wasp, green

        // nor owned nordic (3 200) and the folder paint aero (0) and wore red, which stays.
        Assert.Equal(100 + 3_200, await ScalarAsync("SELECT crystals FROM players WHERE id = 'nor';"));
        Assert.Equal("red", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'nor';"));
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE item_id IN ('nordic', 'aero');"));
        Assert.Equal(4, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'nor';")); // smoky, wasp, green, red

        // The second start finds nothing left: no refund twice.
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        Assert.Equal(700, await ScalarAsync("SELECT crystals FROM players WHERE id = 'fan';"));
        Assert.Equal(100 + 3_200, await ScalarAsync("SELECT crystals FROM players WHERE id = 'nor';"));
    }

    [Fact]
    public async Task InitializeAsync_OnAFreshFile_ChangesNothing()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM players;"));
    }

    [Fact]
    public async Task InitializeAsync_RefundsDeletesAndResets_AndASecondRunChangesNothing()
    {
        await CreateDatabaseWithRetiredPaintsAsync();
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        // ann owned purple and carbon: 1 200 + 4 000. bob owned cobalt: 5 000. cy owned none. max is clamped like every credit.
        Assert.Equal(1_000 + 1_200 + 4_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'ann';"));
        Assert.Equal(200 + 5_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bob';"));
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'cy';"));
        Assert.Equal(int.MaxValue, await ScalarAsync("SELECT crystals FROM players WHERE id = 'max';"));

        // An equipped retired paint becomes green (granted again where the row is missing); any other equipped paint stays.
        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'ann';"));
        Assert.Equal("red", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'bob';"));
        Assert.Equal("green", await TextAsync("SELECT paint_id FROM garage_equipped WHERE player_id = 'max';"));
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'max' AND item_id = 'green';"));

        // Nobody owns or wears one any more; everything else they owned is still there.
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE item_id IN ('purple', 'carbon', 'cobalt');"));
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_equipped WHERE paint_id IN ('purple', 'carbon', 'cobalt');"));
        Assert.Equal(3, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'ann';")); // smoky, wasp, green
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_items WHERE player_id = 'bob' AND item_id = 'red';"));

        // The second start finds nothing left: no refund twice.
        await database.InitializeAsync(Ct);
        Assert.Equal(1_000 + 1_200 + 4_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'ann';"));
        Assert.Equal(200 + 5_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bob';"));
    }

    /// <summary>
    /// Today's schema and four players: "ann" owns purple and carbon and wears purple, "bob" owns cobalt and red and wears red,
    /// "cy" owns neither, "max" owns carbon, wears it, has lost its green row and holds nearly int.MaxValue crystals.
    /// </summary>
    private async Task CreateDatabaseWithRetiredPaintsAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync("""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('ann', 'ann', 'h', 1000, '2026-09-26T00:00:00.0000000Z'),
                ('bob', 'bob', 'h', 200, '2026-09-26T00:00:00.0000000Z'),
                ('cy', 'cy', 'h', 300, '2026-09-26T00:00:00.0000000Z'),
                ('max', 'max', 'h', 2147483000, '2026-09-26T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('ann', 'smoky', 0), ('ann', 'wasp', 0), ('ann', 'green', 0), ('ann', 'purple', 0), ('ann', 'carbon', 0),
                ('bob', 'green', 0), ('bob', 'cobalt', 0), ('bob', 'red', 0),
                ('cy', 'green', 0),
                ('max', 'smoky', 0), ('max', 'wasp', 0), ('max', 'carbon', 0);
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES
                ('ann', 'smoky', 'wasp', 'purple'),
                ('bob', 'smoky', 'wasp', 'red'),
                ('cy', 'smoky', 'wasp', 'green'),
                ('max', 'smoky', 'wasp', 'carbon');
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
