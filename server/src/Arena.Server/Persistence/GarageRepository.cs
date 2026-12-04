using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>
/// Outcome of <see cref="GarageRepository.ExecuteAsync"/>: either <see cref="Player"/> + <see cref="State"/> (committed) or
/// <see cref="ErrorCode"/> (rolled back). <c>ErrorCodes.Unauthorized</c> means the player row does not exist.
/// </summary>
public sealed record GarageMutationOutcome(string? ErrorCode, PlayerRecord? Player, GarageStateDto? State)
{
    public bool IsSuccess => ErrorCode is null && Player is not null && State is not null;

    public static GarageMutationOutcome Ok(PlayerRecord player, GarageStateDto state) => new(null, player, state);

    public static GarageMutationOutcome Fail(string errorCode) => new(errorCode, null, null);
}

/// <summary>
/// Handle passed to the body of <see cref="GarageRepository.ExecuteAsync"/>: every read and write goes through the one
/// <c>BEGIN IMMEDIATE</c> transaction, so the crystals seen in <see cref="Player"/> cannot change underneath the body.
/// </summary>
public sealed class GarageTransaction
{
    /// <summary>Largest stack of one supply a player can hold; <see cref="AddSupplyAsync"/> never writes more than this.</summary>
    public const int MaxSupplyStack = 99_999;

    private readonly SqliteConnection _connection;
    private readonly SqliteTransaction _transaction;

    internal GarageTransaction(
        SqliteConnection connection,
        SqliteTransaction transaction,
        PlayerRecord player)
    {
        _connection = connection;
        _transaction = transaction;
        Player = player;
    }

    /// <summary>The player row as read at the start of the transaction (total xp and crystals are authoritative).</summary>
    public PlayerRecord Player { get; }

    public string PlayerId => Player.Id;

    /// <summary>Modification level of an owned turret / hull / paint, or null when not owned.</summary>
    public async Task<int?> GetOwnedModificationAsync(string itemId, CancellationToken cancellationToken)
    {
        await using var command = CreateCommand("SELECT modification FROM garage_items WHERE player_id = @player AND item_id = @item LIMIT 1;");
        command.Parameters.AddWithValue("@player", PlayerId);
        command.Parameters.AddWithValue("@item", itemId);
        var value = await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return value is null or DBNull ? null : Convert.ToInt32(value);
    }

    public Task<EquippedDto> GetEquippedAsync(CancellationToken cancellationToken)
        => GarageRepository.ReadEquippedAsync(_connection, _transaction, PlayerId, cancellationToken);

    public async Task<int> GetSupplyQuantityAsync(string itemId, CancellationToken cancellationToken)
    {
        await using var command = CreateCommand("SELECT quantity FROM garage_supplies WHERE player_id = @player AND item_id = @item LIMIT 1;");
        command.Parameters.AddWithValue("@player", PlayerId);
        command.Parameters.AddWithValue("@item", itemId);
        var value = await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return value is null or DBNull ? 0 : Math.Max(0, Convert.ToInt32(value));
    }

    /// <summary>Overwrites the player's crystals (never below zero).</summary>
    public async Task SetCrystalsAsync(int crystals, CancellationToken cancellationToken)
    {
        await using var command = CreateCommand("UPDATE players SET crystals = @crystals WHERE id = @player;");
        command.Parameters.AddWithValue("@crystals", Math.Max(0, crystals));
        command.Parameters.AddWithValue("@player", PlayerId);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Inserts or updates an owned item's modification level.</summary>
    public async Task UpsertItemAsync(string itemId, int modification, CancellationToken cancellationToken)
    {
        await using var command = CreateCommand("""
            INSERT INTO garage_items (player_id, item_id, modification) VALUES (@player, @item, @modification)
            ON CONFLICT (player_id, item_id) DO UPDATE SET modification = excluded.modification;
            """);
        command.Parameters.AddWithValue("@player", PlayerId);
        command.Parameters.AddWithValue("@item", itemId);
        command.Parameters.AddWithValue("@modification", Math.Max(0, modification));
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    public async Task SetEquippedAsync(EquippedDto equipped, CancellationToken cancellationToken)
    {
        await using var command = CreateCommand("""
            INSERT INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES (@player, @turret, @hull, @paint)
            ON CONFLICT (player_id) DO UPDATE SET turret_id = excluded.turret_id, hull_id = excluded.hull_id, paint_id = excluded.paint_id;
            """);
        command.Parameters.AddWithValue("@player", PlayerId);
        command.Parameters.AddWithValue("@turret", equipped.TurretId);
        command.Parameters.AddWithValue("@hull", equipped.HullId);
        command.Parameters.AddWithValue("@paint", equipped.PaintId);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// Sets a supply stack to an exact quantity (clamped to 0..<see cref="MaxSupplyStack"/>). A stack that reaches zero
    /// is deleted, so <c>GarageState.supplies</c> lists only what the player actually holds — that is what the HUD's
    /// supply slots count (BATTLE_HUD_SPEC.md §2). Used by the "use one supply" path; purchases still go through
    /// <see cref="AddSupplyAsync"/>.
    /// </summary>
    public async Task SetSupplyAsync(string itemId, int quantity, CancellationToken cancellationToken)
    {
        var clamped = Math.Clamp(quantity, 0, MaxSupplyStack);
        if (clamped == 0)
        {
            await using var delete = CreateCommand("DELETE FROM garage_supplies WHERE player_id = @player AND item_id = @item;");
            delete.Parameters.AddWithValue("@player", PlayerId);
            delete.Parameters.AddWithValue("@item", itemId);
            await delete.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
            return;
        }

        await using var command = CreateCommand("""
            INSERT INTO garage_supplies (player_id, item_id, quantity) VALUES (@player, @item, @quantity)
            ON CONFLICT (player_id, item_id) DO UPDATE SET quantity = excluded.quantity;
            """);
        command.Parameters.AddWithValue("@player", PlayerId);
        command.Parameters.AddWithValue("@item", itemId);
        command.Parameters.AddWithValue("@quantity", clamped);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Adds <paramref name="quantity"/> units of a supply (stack capped at 99 999).</summary>
    public async Task AddSupplyAsync(string itemId, int quantity, CancellationToken cancellationToken)
    {
        await using var command = CreateCommand("""
            INSERT INTO garage_supplies (player_id, item_id, quantity) VALUES (@player, @item, @quantity)
            ON CONFLICT (player_id, item_id) DO UPDATE SET quantity = MIN(garage_supplies.quantity + excluded.quantity, @cap);
            """);
        command.Parameters.AddWithValue("@player", PlayerId);
        command.Parameters.AddWithValue("@item", itemId);
        command.Parameters.AddWithValue("@quantity", Math.Clamp(quantity, 0, MaxSupplyStack));
        command.Parameters.AddWithValue("@cap", MaxSupplyStack);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>The three protection-module slots, null where empty (<see cref="GarageResistanceSql"/>).</summary>
    public Task<string?[]> GetResistanceSlotsAsync(CancellationToken cancellationToken)
        => GarageResistanceSql.ReadAsync(_connection, _transaction, PlayerId, cancellationToken);

    /// <summary>Puts a module into a slot (0..2), or empties the slot when <paramref name="itemId"/> is null.</summary>
    public Task SetResistanceSlotAsync(int slot, string? itemId, CancellationToken cancellationToken)
        => GarageResistanceSql.SetAsync(_connection, _transaction, PlayerId, slot, itemId, cancellationToken);

    /// <summary>A command bound to this transaction (internal: the container SQL in GarageContainerSql.cs uses it too).</summary>
    internal SqliteCommand CreateCommand(string sql)
    {
        var command = _connection.CreateCommand();
        command.Transaction = _transaction;
        command.CommandText = sql;
        return command;
    }
}

/// <summary>
/// Persistence for the <c>garage_items</c> / <c>garage_equipped</c> / <c>garage_supplies</c> tables (GARAGE_SPEC.md → §1)
/// and, through <see cref="GarageSkinSql"/>, <c>garage_skins</c> (docs/GARAGE_2017_2019_SPEC.md §6.4).
/// Every mutation runs through <see cref="ExecuteAsync"/>: one <c>BEGIN IMMEDIATE</c> transaction that re-reads the player
/// row (crystals, total xp) before the body runs, so two parallel requests cannot overspend.
/// </summary>
public sealed class GarageRepository
{
    public const string DefaultTurretId = "smoky";

    /// <summary>
    /// The hull a new account owns and has equipped: <b>hunter</b>, as RSC seeds it with smoky and the green paint
    /// (<c>K/client/User.kt:149-157</c>; <c>K/Server.kt:658-664</c>). With the RSC garage rows (docs/RSC_PORT_SPEC.md D5) hunter
    /// M0 is the rank-1, 0-crystal hull (<c>H/hunter.json:17-18</c>) and wasp M0 a rank-2 hull for 200 (<c>H/wasp.json:17-18</c>),
    /// so the wasp this constant named before the port was a starter the garage would not sell to a recruit. Accounts made
    /// before the change keep what they own.
    /// </summary>
    public const string DefaultHullId = "hunter";
    public const string DefaultPaintId = "green";

    /// <summary>
    /// Items that are in every garage for good, never bought and never taken away (owner request of 2026-10-15: "the Holiday
    /// paint does not need buying, it is permanently in the garage"): the classic garage began every tanker with Green and
    /// Holiday. They are granted in <see cref="EnsureDefaultLoadoutCoreAsync"/> on every read and mutation, so accounts made
    /// before the rule get them at their next garage call and nobody has to find them in the shop.
    /// </summary>
    public static readonly IReadOnlyList<string> PermanentItemIds = ["holiday"];

    private readonly SqliteDatabase _database;
    private readonly TimeProvider _timeProvider;

    public GarageRepository(SqliteDatabase database, TimeProvider? timeProvider = null)
    {
        ArgumentNullException.ThrowIfNull(database);
        _database = database;
        _timeProvider = timeProvider ?? TimeProvider.System;
    }

    /// <summary>
    /// Creates the default loadout (smoky M0, wasp M0, green — all equipped) unless the player already has an equipped row,
    /// and makes the one-time starter container grant (GarageContainerSql.EnsureStarterContainersAsync).
    /// Safe to call repeatedly; called at registration and before every garage read / mutation.
    /// </summary>
    public async Task EnsureDefaultLoadoutAsync(string playerId, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        await EnsureDefaultLoadoutCoreAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        await GarageContainerSql.EnsureStarterContainersAsync(connection, transaction, playerId, UtcNow, cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Reads the player's garage state, creating the default loadout (and the starter containers) first when missing.</summary>
    public async Task<GarageStateDto> GetStateAsync(string playerId, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        await EnsureDefaultLoadoutCoreAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        await GarageContainerSql.EnsureStarterContainersAsync(connection, transaction, playerId, UtcNow, cancellationToken).ConfigureAwait(false);
        var state = await ReadStateAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return state;
    }

    /// <summary>
    /// Runs <paramref name="body"/> inside one <c>BEGIN IMMEDIATE</c> transaction. The body returns an error code to abort
    /// (rolled back, nothing written) or null to commit; on commit the fresh player row and garage state are returned.
    /// A missing player row yields <c>ErrorCodes.Unauthorized</c> without running the body.
    /// </summary>
    public async Task<GarageMutationOutcome> ExecuteAsync(
        string playerId,
        Func<GarageTransaction, CancellationToken, Task<string?>> body,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(body);

        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);

        var player = await PlayerRepository.ReadByIdAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        if (player is null)
        {
            await transaction.RollbackAsync(cancellationToken).ConfigureAwait(false);
            return GarageMutationOutcome.Fail(ErrorCodes.Unauthorized);
        }

        await EnsureDefaultLoadoutCoreAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        await GarageContainerSql.EnsureStarterContainersAsync(connection, transaction, playerId, UtcNow, cancellationToken).ConfigureAwait(false);

        var error = await body(new GarageTransaction(connection, transaction, player), cancellationToken).ConfigureAwait(false);
        if (error is not null)
        {
            await transaction.RollbackAsync(cancellationToken).ConfigureAwait(false);
            return GarageMutationOutcome.Fail(error);
        }

        var updated = await PlayerRepository.ReadByIdAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false) ?? player;
        var state = await ReadStateAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return GarageMutationOutcome.Ok(updated, state);
    }

    /// <summary>Now on the injected clock (the starter grant's timestamp).</summary>
    public DateTime UtcNow => _timeProvider.GetUtcNow().UtcDateTime;

    /// <summary>
    /// Runs a read-only or self-contained body inside one <c>BEGIN IMMEDIATE</c> transaction on a fresh connection and commits
    /// it (containers: the pending list and the acknowledgement, GarageContainerSql.cs). Unlike <see cref="ExecuteAsync"/> it
    /// reads no player row and returns the body's own value.
    /// </summary>
    internal async Task<T> RunAsync<T>(
        Func<SqliteConnection, SqliteTransaction, CancellationToken, Task<T>> body,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(body);
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        var result = await body(connection, transaction, cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return result;
    }

    // ── shared SQL ───────────────────────────────────────────────────────────────

    private static async Task EnsureDefaultLoadoutCoreAsync(
        SqliteConnection connection,
        SqliteTransaction transaction,
        string playerId,
        CancellationToken cancellationToken)
    {
        var seeded = false;
        await using (var exists = connection.CreateCommand())
        {
            exists.Transaction = transaction;
            exists.CommandText = "SELECT 1 FROM garage_equipped WHERE player_id = @player LIMIT 1;";
            exists.Parameters.AddWithValue("@player", playerId);
            var found = await exists.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
            seeded = found is not null and not DBNull;
        }

        if (!seeded)
        {
            await using var seed = connection.CreateCommand();
            seed.Transaction = transaction;
            seed.CommandText = """
                INSERT OR IGNORE INTO garage_items (player_id, item_id, modification) VALUES (@player, @turret, 0);
                INSERT OR IGNORE INTO garage_items (player_id, item_id, modification) VALUES (@player, @hull, 0);
                INSERT OR IGNORE INTO garage_items (player_id, item_id, modification) VALUES (@player, @paint, 0);
                INSERT OR IGNORE INTO garage_equipped (player_id, turret_id, hull_id, paint_id) VALUES (@player, @turret, @hull, @paint);
                """;
            seed.Parameters.AddWithValue("@player", playerId);
            seed.Parameters.AddWithValue("@turret", DefaultTurretId);
            seed.Parameters.AddWithValue("@hull", DefaultHullId);
            seed.Parameters.AddWithValue("@paint", DefaultPaintId);
            await seed.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        // The permanent items, every time (a garage that already has its equipped row gets them here too, after the
        // default ones): INSERT OR IGNORE, so a row the player already has is not touched.
        foreach (var permanentId in PermanentItemIds)
        {
            await using var grant = connection.CreateCommand();
            grant.Transaction = transaction;
            grant.CommandText = "INSERT OR IGNORE INTO garage_items (player_id, item_id, modification) VALUES (@player, @item, 0);";
            grant.Parameters.AddWithValue("@player", playerId);
            grant.Parameters.AddWithValue("@item", permanentId);
            await grant.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }
    }

    internal static async Task<GarageStateDto> ReadStateAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string playerId,
        CancellationToken cancellationToken)
    {
        var items = new List<OwnedItemDto>();
        await using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = "SELECT item_id, modification FROM garage_items WHERE player_id = @player ORDER BY rowid;";
            command.Parameters.AddWithValue("@player", playerId);
            await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                items.Add(new OwnedItemDto(reader.GetString(0), Math.Max(0, reader.GetInt32(1))));
            }
        }

        var equipped = await ReadEquippedAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);

        var supplies = new Dictionary<string, int>(StringComparer.Ordinal);
        await using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = "SELECT item_id, quantity FROM garage_supplies WHERE player_id = @player AND quantity > 0 ORDER BY rowid;";
            command.Parameters.AddWithValue("@player", playerId);
            await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                supplies[reader.GetString(0)] = reader.GetInt32(1);
            }
        }

        // containers (docs/GARAGE_SPEC.md §10): only kinds the player holds any of, like the supplies.
        var containers = await GarageContainerSql.ReadContainerCountsAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);

        // docs/GARAGE_2017_2019_SPEC.md §6.2: the owned and mounted skins.
        var skins = await GarageSkinSql.ReadAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        var shotEffects = await GarageShotEffectSql.ReadAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        var resistances = await GarageResistanceSql.ReadAsync(connection, transaction, playerId, cancellationToken).ConfigureAwait(false);
        return new GarageStateDto(items, equipped, supplies, containers, skins) { ShotEffects = shotEffects, Resistances = resistances };
    }

    internal static async Task<EquippedDto> ReadEquippedAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string playerId,
        CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT turret_id, hull_id, paint_id FROM garage_equipped WHERE player_id = @player LIMIT 1;";
        command.Parameters.AddWithValue("@player", playerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            return new EquippedDto(DefaultTurretId, DefaultHullId, DefaultPaintId);
        }

        return new EquippedDto(reader.GetString(0), reader.GetString(1), reader.GetString(2));
    }
}
