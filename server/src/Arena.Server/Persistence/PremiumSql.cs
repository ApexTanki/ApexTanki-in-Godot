using System.Globalization;
using Arena.Contracts.Players;
using Arena.Server.Players;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>What one premium grant did: the new end, the greeting now pending (null: none), and whether it started a premium.</summary>
public sealed record PremiumGrant(DateTime UntilUtc, string? Welcome, bool Started);

/// <summary>
/// SQL of the premium account (owner request of 2026-10-25, the RSC premium port): <c>player_premium</c> (an absolute end, never
/// a countdown — RSC stores seconds left and drains them only while online, which this does not copy), the greeting flag and the
/// premium paint <see cref="PremiumService.PaintId"/>. The mutations are <see cref="GarageTransaction"/> extensions, so every grant
/// path — containers (<see cref="GarageContainerSql.AddPremiumDaysAsync"/>), promo codes and <c>/addprem</c> — writes the days, the
/// paint and the greeting in the one <c>BEGIN IMMEDIATE</c> transaction of <see cref="GarageRepository.ExecuteAsync"/>, and the
/// expiry sweep takes the paint back in one too.
/// </summary>
public static class PremiumSql
{
    /// <summary>
    /// Adds <paramref name="days"/> days of premium: from <paramref name="nowUtc"/>, or from the end of the premium the player
    /// already has when that is later. A grant that STARTS a premium (none running at <paramref name="nowUtc"/>) sets the greeting
    /// — <see cref="PremiumWelcomeKinds.Welcome"/> when the player never had premium (no row yet), <see cref="PremiumWelcomeKinds.Return"/>
    /// after one that ran out — and an extension keeps whatever greeting is still pending. The premium paint is given at M0
    /// (no rank, like <c>/addpaint</c>) and not mounted; one the player already owns stays as it is.
    /// </summary>
    public static async Task<PremiumGrant> GrantPremiumDaysAsync(
        this GarageTransaction tx, int days, DateTime nowUtc, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        var row = await ReadRowAsync(tx, cancellationToken).ConfigureAwait(false);
        var running = row is { } current && PremiumService.IsActive(current.UntilUtc, nowUtc);
        var start = running ? row!.Value.UntilUtc : nowUtc;
        var until = start.AddDays(Math.Max(0, days));
        var welcome = running
            ? row!.Value.Welcome
            : row is null ? PremiumWelcomeKinds.Welcome : PremiumWelcomeKinds.Return;

        await using (var write = tx.CreateCommand("""
            INSERT INTO player_premium (player_id, until_utc, welcome_pending) VALUES (@player, @until, @welcome)
            ON CONFLICT (player_id) DO UPDATE SET until_utc = excluded.until_utc, welcome_pending = excluded.welcome_pending;
            """))
        {
            write.Parameters.AddWithValue("@player", tx.PlayerId);
            write.Parameters.AddWithValue("@until", FormatUtc(until));
            write.Parameters.AddWithValue("@welcome", (object?)welcome ?? DBNull.Value);
            await write.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await using (var paint = tx.CreateCommand(
            "INSERT OR IGNORE INTO garage_items (player_id, item_id, modification) VALUES (@player, @paint, 0);"))
        {
            paint.Parameters.AddWithValue("@player", tx.PlayerId);
            paint.Parameters.AddWithValue("@paint", PremiumService.PaintId);
            await paint.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        return new PremiumGrant(until, welcome, Started: !running);
    }

    /// <summary>
    /// The expiry of one player's premium (<see cref="PremiumService.ExpireDueAsync"/>): when it has run out at
    /// <paramref name="nowUtc"/>, the premium paint is taken back — with the default paint (<see cref="GarageRepository.DefaultPaintId"/>,
    /// which every garage owns) mounted in its place when it was mounted — and a greeting still pending is dropped. The row itself
    /// stays: it is what makes the next premium a "welcome back". Returns false, and changes nothing, while the premium still runs
    /// (a grant raced the sweep) or when there was nothing left to take back.
    /// </summary>
    public static async Task<bool> ExpirePremiumAsync(this GarageTransaction tx, DateTime nowUtc, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        var row = await ReadRowAsync(tx, cancellationToken).ConfigureAwait(false);
        if (row is not { } current || PremiumService.IsActive(current.UntilUtc, nowUtc))
        {
            return false;
        }

        var changed = false;
        var equipped = await tx.GetEquippedAsync(cancellationToken).ConfigureAwait(false);
        if (string.Equals(equipped.PaintId, PremiumService.PaintId, StringComparison.Ordinal))
        {
            await using (var owned = tx.CreateCommand(
                "INSERT OR IGNORE INTO garage_items (player_id, item_id, modification) VALUES (@player, @paint, 0);"))
            {
                owned.Parameters.AddWithValue("@player", tx.PlayerId);
                owned.Parameters.AddWithValue("@paint", GarageRepository.DefaultPaintId);
                await owned.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
            }

            await tx.SetEquippedAsync(equipped with { PaintId = GarageRepository.DefaultPaintId }, cancellationToken).ConfigureAwait(false);
            changed = true;
        }

        await using (var remove = tx.CreateCommand("DELETE FROM garage_items WHERE player_id = @player AND item_id = @paint;"))
        {
            remove.Parameters.AddWithValue("@player", tx.PlayerId);
            remove.Parameters.AddWithValue("@paint", PremiumService.PaintId);
            changed |= await remove.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false) > 0;
        }

        if (current.Welcome is not null)
        {
            await SetWelcomeAsync(tx.CreateCommand, tx.PlayerId, null, cancellationToken).ConfigureAwait(false);
            changed = true;
        }

        return changed;
    }

    /// <summary>
    /// The players the expiry sweep has to look at: every <c>player_premium</c> row that still owns the premium paint or still has a
    /// greeting pending, with its end. Whether it has run out is the caller's comparison (on its clock).
    /// </summary>
    internal static async Task<List<(string PlayerId, DateTime UntilUtc)>> ReadSweepCandidatesAsync(
        SqliteConnection connection, CancellationToken cancellationToken)
    {
        var rows = new List<(string, DateTime)>();
        await using var command = connection.CreateCommand();
        command.CommandText = """
            SELECT pp.player_id, pp.until_utc FROM player_premium pp
            WHERE pp.welcome_pending IS NOT NULL
               OR EXISTS (SELECT 1 FROM garage_items g WHERE g.player_id = pp.player_id AND g.item_id = @paint);
            """;
        command.Parameters.AddWithValue("@paint", PremiumService.PaintId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            rows.Add((reader.GetString(0), ParseUtc(reader.GetString(1))));
        }

        return rows;
    }

    /// <summary>The premium ends of <paramref name="playerIds"/> that have a row (one query; ids without one are left out).</summary>
    internal static async Task<Dictionary<string, DateTime>> ReadUntilAsync(
        SqliteConnection connection, IReadOnlyList<string> playerIds, CancellationToken cancellationToken)
    {
        var ends = new Dictionary<string, DateTime>(StringComparer.Ordinal);
        if (playerIds.Count == 0)
        {
            return ends;
        }

        await using var command = connection.CreateCommand();
        var names = new string[playerIds.Count];
        for (var i = 0; i < playerIds.Count; i++)
        {
            names[i] = "@p" + i.ToString(CultureInfo.InvariantCulture);
            command.Parameters.AddWithValue(names[i], playerIds[i]);
        }

        command.CommandText = $"SELECT player_id, until_utc FROM player_premium WHERE player_id IN ({string.Join(", ", names)});";
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            ends[reader.GetString(0)] = ParseUtc(reader.GetString(1));
        }

        return ends;
    }

    /// <summary>Clears the pending greeting of <paramref name="playerId"/> (<c>POST /api/premium/welcome-seen</c>). Idempotent.</summary>
    internal static async Task ClearWelcomeAsync(
        SqliteConnection connection, SqliteTransaction transaction, string playerId, CancellationToken cancellationToken)
    {
        SqliteCommand Create(string sql)
        {
            var command = connection.CreateCommand();
            command.Transaction = transaction;
            command.CommandText = sql;
            return command;
        }

        await SetWelcomeAsync(Create, playerId, null, cancellationToken).ConfigureAwait(false);
    }

    private static async Task SetWelcomeAsync(
        Func<string, SqliteCommand> create, string playerId, string? welcome, CancellationToken cancellationToken)
    {
        await using var command = create("UPDATE player_premium SET welcome_pending = @welcome WHERE player_id = @player;");
        command.Parameters.AddWithValue("@welcome", (object?)welcome ?? DBNull.Value);
        command.Parameters.AddWithValue("@player", playerId);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    private static async Task<(DateTime UntilUtc, string? Welcome)?> ReadRowAsync(GarageTransaction tx, CancellationToken cancellationToken)
    {
        await using var read = tx.CreateCommand("SELECT until_utc, welcome_pending FROM player_premium WHERE player_id = @player;");
        read.Parameters.AddWithValue("@player", tx.PlayerId);
        await using var reader = await read.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            return null;
        }

        return (ParseUtc(reader.GetString(0)), reader.IsDBNull(1) ? null : reader.GetString(1));
    }

    private static string FormatUtc(DateTime value)
        => DateTime.SpecifyKind(value, DateTimeKind.Utc).ToString("O", CultureInfo.InvariantCulture);

    private static DateTime ParseUtc(string text)
        => DateTime.SpecifyKind(
            DateTime.Parse(text, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal),
            DateTimeKind.Utc);
}
