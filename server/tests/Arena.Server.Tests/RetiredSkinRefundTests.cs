using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The skins removed on the owner's request of 2026-10-15 ("on weapons and tanks, in the skin selection leave only Legacy, XT
/// and Tanki X XT skins"): the 26 Prime, Demonic, Ultra and Dark skins of 2026-10-06 — and, since 2026-10-25, the 9 Tanki X XT
/// skins of 2026-10-15 too (owner: "remove tanki x skins for hulls / weapons"), 35 ids. <see cref="SqliteDatabase.InitializeAsync"/>
/// credits every owner the frozen list price of each one they bought (<see cref="SqliteDatabase.RetiredSkinRefunds"/>) and
/// deletes the rows of <c>garage_skins</c> — the mounted flag is on the same row, so a worn removed skin is cleared and the item
/// is back on its standard look — once: a second start changes nothing. XT and Legacy rows, and any id the table does not
/// list, are not touched. The mirror of <see cref="RetiredWeaponAlterationRefundTests"/>, for rows of a living table.
/// </summary>
public sealed class RetiredSkinRefundTests : IAsyncLifetime
{
    private readonly string _databasePath =
        Path.Combine(Path.GetTempPath(), $"arena-skin-refund-tests-{Guid.NewGuid():N}.db");
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(60));
    private readonly FakeTimeProvider _clock = new();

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
    public void RetiredSkinRefunds_AreTheListPricesOfTheFiveRemovedTypes_PerSkin()
    {
        var refunds = SqliteDatabase.RetiredSkinRefunds;

        Assert.Equal(35, refunds.Count);
        // Prime 5 500 (7), Demonic 2 500 (8), Ultra 7 500 (7), Dark 7 500 (4): the prices of the skins window, never discounted;
        // since 2026-10-25 Tanki X XT 5 000 (9: the hulls wasp, hornet, hunter, viking, titan and the turrets smoky, twins,
        // railgun, thunder; owner: "remove tanki x skins for hulls / weapons").
        foreach (var (suffix, price, count) in new[]
                 {
                     ("_pr", 5_500, 7), ("_dc", 2_500, 8), ("_ut", 7_500, 7), ("_dk", 7_500, 4), ("_tx", 5_000, 9),
                 })
        {
            var ids = refunds.Keys.Where(id => id.EndsWith(suffix, StringComparison.Ordinal)).ToArray();
            Assert.Equal(count, ids.Length);
            Assert.All(ids, id => Assert.Equal(price, refunds[id]));
        }

        Assert.Equal((7 * 5_500) + (8 * 2_500) + (7 * 7_500) + (4 * 7_500) + (9 * 5_000), refunds.Values.Sum());
        Assert.Equal(
            new[] { "hornet_tx", "hunter_tx", "railgun_tx", "smoky_tx", "thunder_tx", "titan_tx", "twins_tx", "viking_tx", "wasp_tx" },
            refunds.Keys.Where(id => id.EndsWith("_tx", StringComparison.Ordinal)).Order(StringComparer.Ordinal));
        // Spot checks against the table of 2026-10-06 (spec §4.2): the 2018 Demonic, a hull and a turret of each type.
        Assert.Equal(2_500, refunds["firebird_dc"]);
        Assert.Equal(5_500, refunds["thunder_pr"]);
        Assert.Equal(7_500, refunds["mammoth_ut"]);
        Assert.Equal(7_500, refunds["freeze_dk"]);
        Assert.Equal(2_500, refunds["wasp_dc"]);
        Assert.Equal(5_000, refunds["hunter_tx"]);
        Assert.Equal(5_000, refunds["railgun_tx"]);

        // Each id is <item>_<type> of an item of the game, and none of them is a skin of the catalog any more (an id that came
        // back would be refunded and deleted at every start).
        var catalog = new GarageCatalog();
        foreach (var id in refunds.Keys)
        {
            var itemId = id[..id.LastIndexOf('_')];
            Assert.True(catalog.TryGet(itemId, out var item), id);
            Assert.True(item.IsUpgradable, id);
            Assert.False(GarageCatalog.TryGetSkin(id, out _), id);
        }

        // The two types that stay are not in it.
        Assert.DoesNotContain(refunds.Keys, id => id.EndsWith("_xt", StringComparison.Ordinal)
            || id.EndsWith("_lc", StringComparison.Ordinal));
    }

    // ── the migration ────────────────────────────────────────────────────────────

    [Fact]
    public async Task InitializeAsync_OnAFreshFile_ChangesNothing_NowAndOnEveryLaterStart()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync("""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('solo', 'solo', 'h', 50, '2026-10-14T00:00:00.0000000Z');
            INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES ('solo', 'smoky_xt', 'smoky', 1);
            """);

        await database.InitializeAsync(Ct);
        await database.InitializeAsync(Ct);

        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'solo';"));
        Assert.Equal(1, await ScalarAsync("SELECT mounted FROM garage_skins WHERE player_id = 'solo' AND skin_id = 'smoky_xt';"));
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_skins;"));
    }

    [Fact]
    public async Task InitializeAsync_OnAFileWithNoSkinRow_AtAll_ChangesNothing()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        await ExecAsync("""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc)
                VALUES ('solo', 'solo', 'h', 50, '2026-10-14T00:00:00.0000000Z');
            """);

        await database.InitializeAsync(Ct);

        Assert.Equal(50, await ScalarAsync("SELECT crystals FROM players WHERE id = 'solo';"));
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_skins;"));
    }

    [Fact]
    public async Task InitializeAsync_RefundsEveryOwner_AtTheListPrice_AndDeletesTheRows_AndASecondRunChangesNothing()
    {
        await CreateSkinDatabaseAsync();
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });

        await database.InitializeAsync(Ct);

        // pr1: a Prime hull skin, worn — 5 500; the XT beside it stays.
        Assert.Equal(100 + 5_500, await ScalarAsync("SELECT crystals FROM players WHERE id = 'pr1';"));
        // multi: one of each of the four types — 5 500 + 2 500 + 7 500 + 7 500, summed per player.
        Assert.Equal(20 + 5_500 + 2_500 + 7_500 + 7_500, await ScalarAsync("SELECT crystals FROM players WHERE id = 'multi';"));
        // two: two Ultra skins — 2 x 7 500.
        Assert.Equal(5 + 15_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'two';"));
        // xtonly: nothing to refund.
        Assert.Equal(0, await ScalarAsync("SELECT crystals FROM players WHERE id = 'xtonly';"));
        // tankix: two Tanki X XT skins (removed on 2026-10-25) — 2 x 5 000; the Legacy one beside them stays.
        Assert.Equal(10 + 10_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'tankix';"));
        // rich: the credit is capped at int.MaxValue like every crystal credit.
        Assert.Equal(int.MaxValue, await ScalarAsync("SELECT crystals FROM players WHERE id = 'rich';"));
        // unknown: an id the table does not list refunds nothing; the priced row beside it refunds its price.
        Assert.Equal(75 + 5_500, await ScalarAsync("SELECT crystals FROM players WHERE id = 'unknown';"));
        // bystander: no skin row, nothing.
        Assert.Equal(300, await ScalarAsync("SELECT crystals FROM players WHERE id = 'bystander';"));
        // The row of "gone", a player who no longer exists, is refunded to nobody: the balances add up to the refunds above.
        Assert.Equal(5_600L + 23_020 + 15_005 + 0 + 10_010 + int.MaxValue + 5_575 + 300,
            await ScalarAsync("SELECT COALESCE(SUM(crystals), 0) FROM players;"));

        // Not one retired id is left in the table, whoever held it (the deleted player's included).
        Assert.Equal(0, await ScalarAsync($"SELECT COUNT(*) FROM garage_skins WHERE skin_id IN ({RetiredIds()});"));
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE skin_id LIKE '%\\_tx' ESCAPE '\\';"));
        // 12 rows of 19 went; the 7 that stay are XT, Legacy and the unknown id.
        Assert.Equal(7, await ScalarAsync("SELECT COUNT(*) FROM garage_skins;"));

        // The second start finds no retired row: no refund twice.
        await database.InitializeAsync(Ct);
        Assert.Equal(100 + 5_500, await ScalarAsync("SELECT crystals FROM players WHERE id = 'pr1';"));
        Assert.Equal(20 + 5_500 + 2_500 + 7_500 + 7_500, await ScalarAsync("SELECT crystals FROM players WHERE id = 'multi';"));
        Assert.Equal(5 + 15_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'two';"));
        Assert.Equal(10 + 10_000, await ScalarAsync("SELECT crystals FROM players WHERE id = 'tankix';"));
        Assert.Equal(int.MaxValue, await ScalarAsync("SELECT crystals FROM players WHERE id = 'rich';"));
        Assert.Equal(75 + 5_500, await ScalarAsync("SELECT crystals FROM players WHERE id = 'unknown';"));
        Assert.Equal(7, await ScalarAsync("SELECT COUNT(*) FROM garage_skins;"));
    }

    [Fact]
    public async Task InitializeAsync_AWornRemovedSkin_IsCleared_AndAWornXtOrLegacySkinIsKept()
    {
        await CreateSkinDatabaseAsync();

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        // pr1 wore hornet_pr on the hornet: the row is gone, the hornet has no mounted skin — and the hornet_xt it also owns is
        // not mounted in its place (the standard look is what a removed skin falls back to).
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'pr1' AND skin_id = 'hornet_pr';"));
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'pr1' AND mounted <> 0;"));
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'pr1' AND skin_id = 'hornet_xt' AND mounted = 0;"));
        // multi wore vulcan_dc and smoky_xt: only the first goes.
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'multi' AND skin_id = 'vulcan_dc';"));
        Assert.Equal(1, await ScalarAsync("SELECT mounted FROM garage_skins WHERE player_id = 'multi' AND skin_id = 'smoky_xt';"));
        // xtonly wore smoky_xt and hunter_xt: both still worn, railgun_lc still owned and not worn. (Until 2026-10-25 its worn
        // hull skin was hunter_tx, then a kept type; the Tanki X XT skins are retired now, owner: "remove tanki x skins for hulls /
        // weapons".)
        Assert.Equal(1, await ScalarAsync("SELECT mounted FROM garage_skins WHERE player_id = 'xtonly' AND skin_id = 'smoky_xt';"));
        Assert.Equal(1, await ScalarAsync("SELECT mounted FROM garage_skins WHERE player_id = 'xtonly' AND skin_id = 'hunter_xt';"));
        Assert.Equal(0, await ScalarAsync("SELECT mounted FROM garage_skins WHERE player_id = 'xtonly' AND skin_id = 'railgun_lc';"));
        // tankix wore hunter_tx (Tanki X XT) and titan_lc and owned smoky_tx: both Tanki X XT rows are gone, so the hunter is back
        // on its standard look; the worn Legacy skin stays worn.
        Assert.Equal(0, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'tankix' AND skin_id IN ('hunter_tx', 'smoky_tx');"));
        Assert.Equal(1, await ScalarAsync("SELECT mounted FROM garage_skins WHERE player_id = 'tankix' AND skin_id = 'titan_lc';"));
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'tankix';"));
    }

    [Fact]
    public async Task InitializeAsync_AnIdTheTableDoesNotKnow_IsLeftAlone()
    {
        await CreateSkinDatabaseAsync();

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        // smoky_zz is no skin of the catalog and no id of the refund table: neither refunded nor deleted (the garage state
        // already hides such a row, see TheGarageStateAndTheLoadout_...).
        Assert.Equal(1, await ScalarAsync("SELECT COUNT(*) FROM garage_skins WHERE player_id = 'unknown' AND skin_id = 'smoky_zz';"));
        Assert.Equal(1, await ScalarAsync("SELECT mounted FROM garage_skins WHERE player_id = 'unknown' AND skin_id = 'smoky_zz';"));
        Assert.False(SqliteDatabase.RetiredSkinRefunds.ContainsKey("smoky_zz"));
        Assert.False(GarageCatalog.TryGetSkin("smoky_zz", out _));
    }

    [Fact]
    public async Task InitializeAsync_TheOtherTablesAndTheOtherSkinRows_AreUntouched()
    {
        await CreateSkinDatabaseAsync();
        var before = await SnapshotAsync();
        var keptSkins = await SkinRowsAsync("skin_id NOT IN (" + RetiredIds() + ")");

        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);

        // Only the crystals of the owners and the retired skin rows differ: every row of every other garage table is what it
        // was, and the rows of the skins that stay are exactly what they were.
        Assert.Equal(before, await SnapshotAsync());
        Assert.Equal(keptSkins, await SkinRowsAsync("1 = 1"));
        Assert.Equal(3, await ScalarAsync("SELECT quantity FROM garage_supplies WHERE player_id = 'pr1' AND item_id = 'health';"));
        Assert.Equal(2, await ScalarAsync("SELECT quantity FROM garage_containers WHERE player_id = 'multi' AND container_id = 'container_0';"));
        Assert.Equal(8, await ScalarAsync("SELECT COUNT(*) FROM players;"));
        Assert.Equal(1, await ScalarAsync(
            "SELECT COUNT(*) FROM garage_equipped WHERE player_id = 'pr1' AND turret_id = 'smoky' AND hull_id = 'hornet';"));
    }

    [Fact]
    public async Task TheGarageStateAndTheLoadout_NeverNameARemovedSkin_AfterTheMigration()
    {
        // The real flow: real players, a database written by the 1.0.6b server (a worn Prime hull skin on the default hunter, a worn
        // Ultra turret skin on the owned railgun), the new server starts.
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        var players = new PlayerRepository(database, _clock);
        var repository = new GarageRepository(database, _clock);
        var service = new GarageService(new GarageCatalog(), repository, new GarageOptions(), _clock);
        var worn = await players.CreateAsync(TestApi.NewUsername("w"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        var tankiX = await players.CreateAsync(TestApi.NewUsername("x"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(worn);
        Assert.NotNull(tankiX);
        var wornId = worn!.Id;
        var tankiXId = tankiX!.Id;
        Assert.NotNull(await service.GetStateAsync(wornId, Ct)); // the default loadout: smoky on the hunter
        Assert.NotNull(await service.GetStateAsync(tankiXId, Ct));
        await ExecAsync($$"""
            INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES
                ('{{wornId}}', 'hunter_pr', 'hunter', 1),
                ('{{wornId}}', 'smoky_xt', 'smoky', 0),
                ('{{wornId}}', 'railgun_ut', 'railgun', 1),
                ('{{tankiXId}}', 'hunter_tx', 'hunter', 1),
                ('{{tankiXId}}', 'smoky_tx', 'smoky', 1),
                ('{{tankiXId}}', 'hunter_xt', 'hunter', 0),
                ('{{tankiXId}}', 'thunder_dk', 'thunder', 0);
            """);
        var crystalsBefore = (await players.GetByIdAsync(wornId, Ct))!.Crystals;

        // Before the migration the stored ids are already invisible: the state and the loadout name no removed skin — the
        // Tanki X XT ones worn by the default tank (removed on 2026-10-25) included.
        var source = new GarageLoadoutSource(service, new GarageCatalog());
        Assert.Equal(new[] { "smoky_xt" }, (await service.GetStateAsync(wornId, Ct)).Skins.Owned);
        Assert.Null((await source.GetLoadoutAsync(wornId, Ct)).HullSkinId);
        Assert.Equal(new[] { "hunter_xt" }, (await service.GetStateAsync(tankiXId, Ct)).Skins.Owned);
        var xBefore = await source.GetLoadoutAsync(tankiXId, Ct);
        Assert.Equal(((string?)null, (string?)null), (xBefore.TurretSkinId, xBefore.HullSkinId));

        // The new server starts.
        await database.InitializeAsync(Ct);

        var state = await service.GetStateAsync(wornId, Ct);
        Assert.Equal(new[] { "smoky_xt" }, state.Skins.Owned);
        Assert.Empty(state.Skins.Mounted);
        Assert.Equal(crystalsBefore + 5_500 + 7_500, (await players.GetByIdAsync(wornId, Ct))!.Crystals);
        var loadout = await source.GetLoadoutAsync(wornId, Ct);
        Assert.Equal(("smoky", (string?)null, (string?)null), (loadout.TurretId, loadout.TurretSkinId, loadout.HullSkinId));

        // The Tanki X XT player (owner, 2026-10-25: "remove tanki x skins for hulls / weapons"): the two worn Tanki X XT skins are
        // refunded at 5 000 each and gone, like the Dark one they held (7 500); the tank is back on its standard look — the
        // hunter_xt it also owns is kept but not mounted in their place.
        var xState = await service.GetStateAsync(tankiXId, Ct);
        Assert.Equal(new[] { "hunter_xt" }, xState.Skins.Owned);
        Assert.Empty(xState.Skins.Mounted);
        var xLoadout = await source.GetLoadoutAsync(tankiXId, Ct);
        Assert.Equal(("smoky", (string?)null, (string?)null), (xLoadout.TurretId, xLoadout.TurretSkinId, xLoadout.HullSkinId));
        Assert.Null(xLoadout.ToWire().HullSkinId);
        Assert.Equal(Progression.StartingCrystals + 5_000 + 5_000 + 7_500, (await players.GetByIdAsync(tankiXId, Ct))!.Crystals);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>The retired ids as a SQL list: constants of the server, never input.</summary>
    private static string RetiredIds()
        => string.Join(", ", SqliteDatabase.RetiredSkinRefunds.Keys.Select(id => $"'{id}'"));

    /// <summary>
    /// Today's schema and eight players with skin rows as the 1.0.6b and later servers wrote them: "pr1" wears hornet_pr on the
    /// hornet it has equipped (hornet_xt beside it, not worn); "multi" owns a skin of each type removed on 2026-10-15 (vulcan_dc
    /// worn) and smoky_xt (worn); "xtonly" wears smoky_xt and hunter_xt and owns railgun_lc; "tankix" wears hunter_tx and
    /// titan_lc and owns smoky_tx (Tanki X XT, removed on 2026-10-25); "two" two Ultra skins (viking_ut worn); "rich" nearly
    /// <see cref="int.MaxValue"/> crystals and wasp_dc; "unknown" an id the table does not list (worn) and hunter_pr; "bystander"
    /// none; a row of the deleted player "gone". Rows in the other garage tables must survive.
    /// </summary>
    private async Task CreateSkinDatabaseAsync()
    {
        await new SqliteDatabase(new DatabaseOptions { Path = _databasePath }).InitializeAsync(Ct);
        await ExecAsync("""
            INSERT INTO players (id, username, password_hash, crystals, created_at_utc) VALUES
                ('pr1', 'pr1', 'h', 100, '2026-10-14T00:00:00.0000000Z'),
                ('multi', 'multi', 'h', 20, '2026-10-14T00:00:00.0000000Z'),
                ('xtonly', 'xtonly', 'h', 0, '2026-10-14T00:00:00.0000000Z'),
                ('tankix', 'tankix', 'h', 10, '2026-10-14T00:00:00.0000000Z'),
                ('two', 'two', 'h', 5, '2026-10-14T00:00:00.0000000Z'),
                ('rich', 'rich', 'h', 2147483000, '2026-10-14T00:00:00.0000000Z'),
                ('unknown', 'unknown', 'h', 75, '2026-10-14T00:00:00.0000000Z'),
                ('bystander', 'bystander', 'h', 300, '2026-10-14T00:00:00.0000000Z');
            INSERT INTO garage_items (player_id, item_id, modification) VALUES
                ('pr1', 'smoky', 0), ('pr1', 'hornet', 2), ('multi', 'railgun', 1), ('xtonly', 'hunter', 0), ('two', 'viking', 3);
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES ('pr1', 'smoky', 'hornet', 'green');
            INSERT INTO garage_supplies (player_id, item_id, quantity) VALUES ('pr1', 'health', 3);
            INSERT INTO garage_containers (player_id, container_id, quantity) VALUES ('multi', 'container_0', 2);
            INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES
                ('pr1', 'hornet_pr', 'hornet', 1),
                ('pr1', 'hornet_xt', 'hornet', 0),
                ('multi', 'railgun_pr', 'railgun', 0),
                ('multi', 'vulcan_dc', 'vulcan', 1),
                ('multi', 'thunder_ut', 'thunder', 0),
                ('multi', 'freeze_dk', 'freeze', 0),
                ('multi', 'smoky_xt', 'smoky', 1),
                ('xtonly', 'smoky_xt', 'smoky', 1),
                ('xtonly', 'hunter_xt', 'hunter', 1),
                ('xtonly', 'railgun_lc', 'railgun', 0),
                ('tankix', 'hunter_tx', 'hunter', 1),
                ('tankix', 'smoky_tx', 'smoky', 0),
                ('tankix', 'titan_lc', 'titan', 1),
                ('two', 'hornet_ut', 'hornet', 0),
                ('two', 'viking_ut', 'viking', 1),
                ('rich', 'wasp_dc', 'wasp', 0),
                ('unknown', 'smoky_zz', 'smoky', 1),
                ('unknown', 'hunter_pr', 'hunter', 0),
                ('gone', 'titan_pr', 'titan', 0);
            """);
    }

    /// <summary>Every row of the garage tables other than <c>garage_skins</c>, as text: what the migration must leave alone.</summary>
    private async Task<string> SnapshotAsync()
    {
        var parts = new List<string>();
        foreach (var (table, columns) in new[]
                 {
                     ("garage_items", "player_id || '|' || item_id || '|' || modification"),
                     ("garage_equipped", "player_id || '|' || turret_id || '|' || hull_id || '|' || paint_id"),
                     ("garage_supplies", "player_id || '|' || item_id || '|' || quantity"),
                     ("garage_containers", "player_id || '|' || container_id || '|' || quantity"),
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

    private async Task<string> SkinRowsAsync(string where)
    {
        var rows = new List<string>();
        await using var connection = await OpenAsync();
        await using var command = connection.CreateCommand();
        command.CommandText = $"SELECT player_id || '|' || skin_id || '|' || item_id || '|' || mounted FROM garage_skins WHERE {where} ORDER BY 1;";
        await using var reader = await command.ExecuteReaderAsync(Ct);
        while (await reader.ReadAsync(Ct))
        {
            rows.Add(reader.GetString(0));
        }

        return string.Join("\n", rows);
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
