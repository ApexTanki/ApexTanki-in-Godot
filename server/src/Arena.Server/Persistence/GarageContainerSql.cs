using System.Globalization;
using Arena.Server.Garage.Containers;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>An opening as stored in <c>container_openings</c> (the rewards stay the JSON the service wrote).</summary>
public sealed record StoredContainerOpening(
    string RequestId,
    string ContainerId,
    int Count,
    string RewardsJson,
    DateTime CreatedAtUtc,
    bool Acknowledged);

/// <summary>
/// SQL of the container tables (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10):
/// <c>garage_containers</c> (the reference's <c>user_container</c>, gtanks.sql:561-573), <c>container_openings</c> and
/// <c>player_grants</c>. The mutations are <see cref="GarageTransaction"/> extensions, so an opening runs inside the one
/// <c>BEGIN IMMEDIATE</c> transaction of <see cref="GarageRepository.ExecuteAsync"/> together with the crystals, items and
/// supplies it grants.
/// </summary>
public static class GarageContainerSql
{
    // ── one-time grants ─────────────────────────────────────────────────────────

    /// <summary>
    /// The reference gives every new garage 5 × <c>container_0</c> (DatabaseManagerImpl.java:70) and so does a login whose
    /// garage row is missing (AuthService.java:165). Here the grant is keyed by <c>player_grants('starter_containers')</c>:
    /// the first garage access of any account — new or created before containers existed (ASSUMPTION, research Q4) — gets
    /// the five exactly once, whatever happens afterwards. Returns true when this call made the grant.
    /// </summary>
    public static async Task<bool> EnsureStarterContainersAsync(
        SqliteConnection connection,
        SqliteTransaction transaction,
        string playerId,
        DateTime nowUtc,
        CancellationToken cancellationToken)
    {
        int inserted;
        await using (var grant = connection.CreateCommand())
        {
            grant.Transaction = transaction;
            grant.CommandText = "INSERT OR IGNORE INTO player_grants (player_id, grant_id, granted_at_utc) VALUES (@player, @grant, @at);";
            grant.Parameters.AddWithValue("@player", playerId);
            grant.Parameters.AddWithValue("@grant", ContainerCatalog.StarterGrantId);
            grant.Parameters.AddWithValue("@at", FormatUtc(nowUtc));
            inserted = await grant.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        if (inserted != 1)
        {
            return false;
        }

        await AddContainersCoreAsync(connection, transaction, playerId, ContainerCatalog.DefaultContainerId,
            ContainerCatalog.StarterGrantCount, cancellationToken).ConfigureAwait(false);
        return true;
    }

    // ── counts ──────────────────────────────────────────────────────────────────

    /// <summary>Container id → quantity, only rows with a quantity above zero (GarageState.containers).</summary>
    public static async Task<Dictionary<string, int>> ReadContainerCountsAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string playerId,
        CancellationToken cancellationToken)
    {
        var counts = new Dictionary<string, int>(StringComparer.Ordinal);
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT container_id, quantity FROM garage_containers WHERE player_id = @player AND quantity > 0 ORDER BY rowid;";
        command.Parameters.AddWithValue("@player", playerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            counts[reader.GetString(0)] = reader.GetInt32(1);
        }

        return counts;
    }

    public static async Task<int> GetContainerQuantityAsync(this GarageTransaction tx, string containerId, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        await using var command = tx.CreateCommand("SELECT quantity FROM garage_containers WHERE player_id = @player AND container_id = @container LIMIT 1;");
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        command.Parameters.AddWithValue("@container", containerId);
        var value = await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return value is null or DBNull ? 0 : Math.Max(0, Convert.ToInt32(value, CultureInfo.InvariantCulture));
    }

    /// <summary>Sets a stack to an exact quantity (clamped to 0..MaxContainerStack); a stack that reaches zero is deleted.</summary>
    public static async Task SetContainerQuantityAsync(this GarageTransaction tx, string containerId, int quantity, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        var clamped = Math.Clamp(quantity, 0, ContainerCatalog.MaxContainerStack);
        if (clamped == 0)
        {
            await using var delete = tx.CreateCommand("DELETE FROM garage_containers WHERE player_id = @player AND container_id = @container;");
            delete.Parameters.AddWithValue("@player", tx.PlayerId);
            delete.Parameters.AddWithValue("@container", containerId);
            await delete.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
            return;
        }

        await using var command = tx.CreateCommand("""
            INSERT INTO garage_containers (player_id, container_id, quantity) VALUES (@player, @container, @quantity)
            ON CONFLICT (player_id, container_id) DO UPDATE SET quantity = excluded.quantity;
            """);
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        command.Parameters.AddWithValue("@container", containerId);
        command.Parameters.AddWithValue("@quantity", clamped);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Adds containers (the reference's <c>giveContainer</c>, ContainerSystem.java:92-105), stack capped.</summary>
    public static Task AddContainersAsync(this GarageTransaction tx, string containerId, int count, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        return AddContainersWithCommandAsync(tx.CreateCommand(AddContainersSql), tx.PlayerId, containerId, count, cancellationToken);
    }

    /// <summary>Ids of every turret, hull and paint the player owns (the reference's <c>garage.containsItem</c>).</summary>
    public static async Task<HashSet<string>> GetOwnedItemIdsAsync(this GarageTransaction tx, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        var owned = new HashSet<string>(StringComparer.Ordinal);
        await using var command = tx.CreateCommand("SELECT item_id FROM garage_items WHERE player_id = @player;");
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            owned.Add(reader.GetString(0));
        }

        return owned;
    }

    // ── openings ────────────────────────────────────────────────────────────────

    public static async Task<StoredContainerOpening?> GetOpeningAsync(this GarageTransaction tx, string requestId, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        await using var command = tx.CreateCommand(
            SelectOpeningColumns + " WHERE player_id = @player AND request_id = @request LIMIT 1;");
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        command.Parameters.AddWithValue("@request", requestId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        return await reader.ReadAsync(cancellationToken).ConfigureAwait(false) ? ReadOpening(reader) : null;
    }

    public static async Task InsertOpeningAsync(this GarageTransaction tx, StoredContainerOpening opening, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        ArgumentNullException.ThrowIfNull(opening);
        await using var command = tx.CreateCommand("""
            INSERT INTO container_openings (player_id, request_id, container_id, count, rewards_json, created_at_utc, acknowledged)
            VALUES (@player, @request, @container, @count, @rewards, @at, @ack);
            """);
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        command.Parameters.AddWithValue("@request", opening.RequestId);
        command.Parameters.AddWithValue("@container", opening.ContainerId);
        command.Parameters.AddWithValue("@count", opening.Count);
        command.Parameters.AddWithValue("@rewards", opening.RewardsJson);
        command.Parameters.AddWithValue("@at", FormatUtc(opening.CreatedAtUtc));
        command.Parameters.AddWithValue("@ack", opening.Acknowledged ? 1 : 0);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Openings whose reveal was never acknowledged, oldest first.</summary>
    public static async Task<List<StoredContainerOpening>> ReadPendingOpeningsAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string playerId,
        CancellationToken cancellationToken)
    {
        var openings = new List<StoredContainerOpening>();
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = SelectOpeningColumns + " WHERE player_id = @player AND acknowledged = 0 ORDER BY created_at_utc, rowid;";
        command.Parameters.AddWithValue("@player", playerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            openings.Add(ReadOpening(reader));
        }

        return openings;
    }

    /// <summary>Marks one opening as seen. Idempotent; returns the number of rows that changed (0 for an unknown id).</summary>
    public static async Task<int> AcknowledgeOpeningAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string playerId,
        string requestId,
        CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "UPDATE container_openings SET acknowledged = 1 WHERE player_id = @player AND request_id = @request AND acknowledged = 0;";
        command.Parameters.AddWithValue("@player", playerId);
        command.Parameters.AddWithValue("@request", requestId);
        return await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    // ── helpers ─────────────────────────────────────────────────────────────────

    private const string AddContainersSql = """
        INSERT INTO garage_containers (player_id, container_id, quantity) VALUES (@player, @container, @quantity)
        ON CONFLICT (player_id, container_id) DO UPDATE SET quantity = MIN(garage_containers.quantity + excluded.quantity, @cap);
        """;

    private const string SelectOpeningColumns =
        "SELECT request_id, container_id, count, rewards_json, created_at_utc, acknowledged FROM container_openings";

    private static async Task AddContainersCoreAsync(
        SqliteConnection connection,
        SqliteTransaction transaction,
        string playerId,
        string containerId,
        int count,
        CancellationToken cancellationToken)
    {
        var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = AddContainersSql;
        await AddContainersWithCommandAsync(command, playerId, containerId, count, cancellationToken).ConfigureAwait(false);
    }

    private static async Task AddContainersWithCommandAsync(
        SqliteCommand command,
        string playerId,
        string containerId,
        int count,
        CancellationToken cancellationToken)
    {
        await using (command)
        {
            command.Parameters.AddWithValue("@player", playerId);
            command.Parameters.AddWithValue("@container", containerId);
            command.Parameters.AddWithValue("@quantity", Math.Clamp(count, 0, ContainerCatalog.MaxContainerStack));
            command.Parameters.AddWithValue("@cap", ContainerCatalog.MaxContainerStack);
            await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }
    }

    // ── Premium days (a container prize) ─────────────────────────────────────────

    /// <summary>
    /// Adds <paramref name="days"/> days of Premium: from <paramref name="nowUtc"/>, or from the end of the premium the player already has
    /// when that is later. Since the premium port (owner request of 2026-10-25) the game reads it — ×2 battle crystals, +50 % experience,
    /// the premium rank icons — and the grant is <see cref="PremiumSql.GrantPremiumDaysAsync"/>, so the container's days bring the premium
    /// paint and the welcome greeting with them in this same transaction. Returns the new end of the premium.
    /// </summary>
    public static async Task<DateTime> AddPremiumDaysAsync(this GarageTransaction tx, int days, DateTime nowUtc, CancellationToken cancellationToken)
        => (await tx.GrantPremiumDaysAsync(days, nowUtc, cancellationToken).ConfigureAwait(false)).UntilUtc;

    /// <summary>The end of the player's premium, or null when it never had any.</summary>
    public static async Task<DateTime?> GetPremiumUntilAsync(this GarageTransaction tx, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        await using var command = tx.CreateCommand("SELECT until_utc FROM player_premium WHERE player_id = @player;");
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        var value = await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return value is string text ? ParseUtc(text) : null;
    }

    private static StoredContainerOpening ReadOpening(SqliteDataReader reader)
        => new(
            reader.GetString(0),
            reader.GetString(1),
            reader.GetInt32(2),
            reader.GetString(3),
            ParseUtc(reader.GetString(4)),
            reader.GetInt32(5) != 0);

    private static string FormatUtc(DateTime value)
        => DateTime.SpecifyKind(value, DateTimeKind.Utc).ToString("O", CultureInfo.InvariantCulture);

    private static DateTime ParseUtc(string text)
        => DateTime.Parse(text, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal);
}
