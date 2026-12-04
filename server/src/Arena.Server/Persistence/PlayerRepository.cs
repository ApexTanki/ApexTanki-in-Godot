using System.Globalization;
using Arena.Server.Players;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>CRUD for the <c>players</c> table. Every method opens its own pooled connection.</summary>
public sealed class PlayerRepository
{
    private const int SqliteConstraintErrorCode = 19;

    // The legacy level / xp columns stay in the table but are never selected or written (docs/RANKS.md §2).
    // `role` (ordinal 7) is the chat-command role (docs/CHAT_COMMANDS_SPEC.md §2). `until_utc` / `welcome_pending` (8, 9) are the
    // premium row (owner request of 2026-10-25), LEFT JOINed so a player who never had premium reads them as NULL; player_premium
    // has no `id` or `username` column, so every WHERE clause below still names the players column unqualified.
    private const string SelectColumns =
        "SELECT id, username, password_hash, total_xp, crystals, stars, created_at_utc, role, until_utc, welcome_pending FROM players "
        + "LEFT JOIN player_premium ON player_premium.player_id = players.id ";

    private readonly SqliteDatabase _database;
    private readonly TimeProvider _timeProvider;

    public PlayerRepository(SqliteDatabase database, TimeProvider? timeProvider = null)
    {
        _database = database;
        _timeProvider = timeProvider ?? TimeProvider.System;
    }

    /// <summary>Inserts a new player with starting progression. Returns null when the username is already taken.</summary>
    public async Task<PlayerRecord?> CreateAsync(string username, string passwordHash, CancellationToken cancellationToken)
    {
        var record = new PlayerRecord(
            Guid.NewGuid().ToString("D"),
            username,
            passwordHash,
            Progression.StartingTotalXp,
            Progression.StartingCrystals,
            Progression.StartingStars,
            _timeProvider.GetUtcNow().UtcDateTime);

        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();
        command.CommandText = """
            INSERT INTO players (id, username, password_hash, total_xp, crystals, stars, created_at_utc)
            VALUES (@id, @username, @hash, @totalXp, @crystals, @stars, @created);
            """;
        command.Parameters.AddWithValue("@id", record.Id);
        command.Parameters.AddWithValue("@username", record.Username);
        command.Parameters.AddWithValue("@hash", record.PasswordHash);
        command.Parameters.AddWithValue("@totalXp", record.TotalXp);
        command.Parameters.AddWithValue("@crystals", record.Crystals);
        command.Parameters.AddWithValue("@stars", record.Stars);
        command.Parameters.AddWithValue("@created", FormatUtc(record.CreatedAtUtc));

        try
        {
            await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
            return record;
        }
        catch (SqliteException ex) when (ex.SqliteErrorCode == SqliteConstraintErrorCode)
        {
            return null;
        }
    }

    /// <summary>Case-insensitive lookup (the column is declared COLLATE NOCASE).</summary>
    public async Task<PlayerRecord?> GetByUsernameAsync(string username, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();
        command.CommandText = SelectColumns + "WHERE username = @username COLLATE NOCASE LIMIT 1;";
        command.Parameters.AddWithValue("@username", username);
        return await ReadSingleAsync(command, cancellationToken).ConfigureAwait(false);
    }

    public async Task<PlayerRecord?> GetByIdAsync(string id, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        return await ReadByIdAsync(connection, null, id, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Reads a player on an existing connection, inside the caller's transaction (used by the garage mutations).</summary>
    internal static async Task<PlayerRecord?> ReadByIdAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string id,
        CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = SelectColumns + "WHERE id = @id LIMIT 1;";
        command.Parameters.AddWithValue("@id", id);
        return await ReadSingleAsync(command, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Overwrites total xp / crystals / stars (never below zero). Returns false when the player does not exist.</summary>
    public async Task<bool> UpdateProgressAsync(
        string id,
        int totalXp,
        int crystals,
        int stars,
        CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();
        command.CommandText = """
            UPDATE players SET total_xp = @totalXp, crystals = @crystals, stars = @stars WHERE id = @id;
            """;
        command.Parameters.AddWithValue("@totalXp", Math.Max(0, totalXp));
        command.Parameters.AddWithValue("@crystals", crystals);
        command.Parameters.AddWithValue("@stars", stars);
        command.Parameters.AddWithValue("@id", id);
        var affected = await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        return affected > 0;
    }

    // ── objectives port: battle prizes (docs/OBJECTIVE_MODES.md "Battle fund and prizes"; owner request of 2026-09-24:
    // TankiVerse parity, DECISIONS O6) ──────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// Adds <paramref name="amount"/> crystals to the player's account — the reference's <c>addCrystall</c> for a battle
    /// prize (BattlePrizeCalculate.java:49, :58, :62) — in one <c>BEGIN IMMEDIATE</c> transaction, as a single relative
    /// <c>UPDATE</c> so a garage purchase running at the same moment can neither lose nor double it. The total saturates at
    /// <see cref="int.MaxValue"/>. Returns the updated row, or null when the player does not exist. A non-positive amount
    /// changes nothing and returns the current row.
    /// </summary>
    public async Task<PlayerRecord?> AddCrystalsAsync(string id, int amount, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        if (amount > 0)
        {
            await using var command = connection.CreateCommand();
            command.Transaction = transaction;
            command.CommandText = """
                UPDATE players SET crystals = MIN(crystals + @amount, 2147483647) WHERE id = @id;
                """;
            command.Parameters.AddWithValue("@amount", (long)amount);
            command.Parameters.AddWithValue("@id", id);
            await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        var record = await ReadByIdAsync(connection, transaction, id, cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return record;
    }

    // ── chat commands (docs/CHAT_COMMANDS_SPEC.md §2-§3; owner request of 2026-09-24) ─────────────────────────────────

    /// <summary>
    /// Sets the chat-command role of <paramref name="username"/> (matched case-insensitively, the column is
    /// <c>COLLATE NOCASE</c>) — what <c>Arena.Server set-role</c> runs (docs/CHAT_COMMANDS_SPEC.md §2.2). The role is trimmed
    /// and lower-cased (<see cref="PlayerRoles.TryParse"/>). Returns the updated row, or null when no such player exists.
    /// </summary>
    /// <exception cref="ArgumentException"><paramref name="role"/> is not one of <see cref="PlayerRoles.All"/>.</exception>
    public async Task<PlayerRecord?> SetRoleAsync(string username, string role, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(username);
        if (!PlayerRoles.TryParse(role, out var normalized))
        {
            throw new ArgumentException(
                $"Role must be one of: {string.Join(", ", PlayerRoles.All)}.", nameof(role));
        }

        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        await using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = "UPDATE players SET role = @role WHERE username = @username COLLATE NOCASE;";
            command.Parameters.AddWithValue("@role", normalized);
            command.Parameters.AddWithValue("@username", username);
            await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await using var read = connection.CreateCommand();
        read.Transaction = transaction;
        read.CommandText = SelectColumns + "WHERE username = @username COLLATE NOCASE LIMIT 1;";
        read.Parameters.AddWithValue("@username", username);
        var record = await ReadSingleAsync(read, cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return record;
    }

    /// <summary>
    /// <c>/addcry &lt;amount&gt;</c> (docs/CHAT_COMMANDS_SPEC.md §3.3): <c>crystals = clamp(crystals + delta, 0, int.MaxValue)</c>
    /// — the reference lobby's <c>addCrystall(getInt(n))</c> with <c>User.addCrystall</c> clamping the long sum
    /// (ChatLobby.java:528-532, User.java:181-190), so a negative amount removes crystals, floored at 0. One
    /// <c>BEGIN IMMEDIATE</c> transaction with a single relative <c>UPDATE</c>, like <see cref="AddCrystalsAsync"/>, so a
    /// concurrent purchase or gold credit can neither lose nor double it. Returns the updated row, or null when the player
    /// does not exist.
    /// </summary>
    public async Task<PlayerRecord?> AdjustCrystalsAsync(string id, int delta, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        await using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = """
                UPDATE players SET crystals = MAX(0, MIN(crystals + @delta, 2147483647)) WHERE id = @id;
                """;
            command.Parameters.AddWithValue("@delta", (long)delta);
            command.Parameters.AddWithValue("@id", id);
            await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        var record = await ReadByIdAsync(connection, transaction, id, cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return record;
    }

    /// <summary>
    /// <c>/addscore &lt;amount&gt;</c> (docs/CHAT_COMMANDS_SPEC.md §3.4): adds EXACTLY <paramref name="amount"/> XP — the owner
    /// overrode the reference's <c>xpMultiplier = 2</c> (TanksServices.java:25, :41-50) — summed in 64 bits. A sum below 0
    /// is refused and changes nothing (the reference's own guard on the raw amount, ChatLobby.java:519-523, whose
    /// <c>int</c> sum can wrap); otherwise the total saturates at <see cref="int.MaxValue"/>. A rise of the reference rank
    /// number credits <see cref="ScoreRules.RankUpReward"/> crystals in the same <c>BEGIN IMMEDIATE</c> transaction
    /// (TanksServices.java:73-76). This is the first production XP writer; <see cref="Progression.AddXp"/>, which clamps
    /// negatives, is not used. Returns null when the player does not exist.
    /// </summary>
    public async Task<XpChange?> AddXpAsync(string id, int amount, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        var before = await ReadByIdAsync(connection, transaction, id, cancellationToken).ConfigureAwait(false);
        if (before is null)
        {
            await transaction.RollbackAsync(cancellationToken).ConfigureAwait(false);
            return null;
        }

        var sum = (long)before.TotalXp + amount;
        if (sum < 0)
        {
            await transaction.RollbackAsync(cancellationToken).ConfigureAwait(false);
            return new XpChange(before, before, Refused: true, RewardCrystals: 0);
        }

        var newTotal = (int)Math.Min(sum, int.MaxValue);
        var reward = ScoreRules.RankUpReward(before.TotalXp, newTotal);
        await using (var command = connection.CreateCommand())
        {
            command.Transaction = transaction;
            command.CommandText = """
                UPDATE players SET total_xp = @total, crystals = MIN(crystals + @reward, 2147483647) WHERE id = @id;
                """;
            command.Parameters.AddWithValue("@total", newTotal);
            command.Parameters.AddWithValue("@reward", (long)reward);
            command.Parameters.AddWithValue("@id", id);
            await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        var after = await ReadByIdAsync(connection, transaction, id, cancellationToken).ConfigureAwait(false) ?? before;
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return new XpChange(before, after, Refused: false, RewardCrystals: reward);
    }

    // ── battle experience (docs/EXPERIENCE_2015.md §6; owner brief of 2026-10-15) ─────────────────────────────────────

    /// <summary>
    /// Adds the battle awards waiting in the ledger to the account, exactly once, in one <c>BEGIN IMMEDIATE</c> transaction:
    /// <list type="number">
    /// <item>per battle, only the events with a sequence above that battle's stored <c>applied_seq</c> count — a flush that is
    /// retried, or replayed after a crash between the commit and the ledger's acknowledgement, adds nothing;</item>
    /// <item>an event earned while the player's Premium was running (<c>player_premium.until_utc</c> after the event) earns
    /// <paramref name="premiumPercent"/> more, and <paramref name="extraPercent"/> applies to every event; the fraction of a
    /// bonus point is stored in the battle's row and carried to the next event;</item>
    /// <item><c>total_xp</c> saturates at <see cref="int.MaxValue"/>, and a rank-up credits <see cref="ScoreRules.RankUpReward"/>
    /// crystals in the same <c>UPDATE</c>, like <see cref="AddXpAsync"/>.</item>
    /// </list>
    /// Returns null when the player does not exist (the caller drops their awards).
    /// </summary>
    public async Task<BattleXpChange?> ApplyBattleXpAsync(
        string id,
        IReadOnlyList<PendingBattleExperience> battles,
        int premiumPercent,
        int extraPercent,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(battles);
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);
        var before = await ReadByIdAsync(connection, transaction, id, cancellationToken).ConfigureAwait(false);
        if (before is null)
        {
            await transaction.RollbackAsync(cancellationToken).ConfigureAwait(false);
            return null;
        }

        DateTime? premiumUntil = null;
        await using (var premium = connection.CreateCommand())
        {
            premium.Transaction = transaction;
            premium.CommandText = "SELECT until_utc FROM player_premium WHERE player_id = @id;";
            premium.Parameters.AddWithValue("@id", id);
            if (await premium.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false) is string until)
            {
                premiumUntil = ParseUtc(until);
            }
        }

        var now = FormatUtc(_timeProvider.GetUtcNow().UtcDateTime);
        long baseXp = 0;
        long bonusXp = 0;
        var applied = new Dictionary<string, long>(StringComparer.Ordinal);
        foreach (var battle in battles)
        {
            long appliedSeq = 0;
            var remainder = 0;
            await using (var read = connection.CreateCommand())
            {
                read.Transaction = transaction;
                read.CommandText = """
                    SELECT applied_seq, premium_remainder FROM player_xp_battles WHERE player_id = @id AND battle_key = @key;
                    """;
                read.Parameters.AddWithValue("@id", id);
                read.Parameters.AddWithValue("@key", battle.BattleKey);
                await using var reader = await read.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
                if (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
                {
                    appliedSeq = reader.GetInt64(0);
                    remainder = reader.GetInt32(1);
                }
            }

            long battleBase = 0;
            long battleBonus = 0;
            var maxSeq = appliedSeq;
            foreach (var award in battle.Events)
            {
                if (award.Seq <= appliedSeq || award.Points <= 0)
                {
                    continue;
                }

                var percent = Math.Max(0, extraPercent)
                              + (premiumUntil is { } until && award.AtUtc < until ? Math.Max(0, premiumPercent) : 0);
                var (bonus, rest) = ExperienceRules.PremiumBonus(award.Points, remainder, percent);
                battleBase += award.Points;
                battleBonus += bonus;
                remainder = rest;
                maxSeq = Math.Max(maxSeq, award.Seq);
            }

            applied[battle.BattleKey] = maxSeq;
            if (maxSeq == appliedSeq)
            {
                continue;
            }

            await using (var write = connection.CreateCommand())
            {
                write.Transaction = transaction;
                write.CommandText = """
                    INSERT INTO player_xp_battles
                        (player_id, battle_key, applied_seq, base_xp, premium_xp, premium_remainder, updated_at_utc)
                    VALUES (@id, @key, @seq, @base, @bonus, @rest, @now)
                    ON CONFLICT (player_id, battle_key) DO UPDATE SET
                        applied_seq = excluded.applied_seq,
                        base_xp = base_xp + excluded.base_xp,
                        premium_xp = premium_xp + excluded.premium_xp,
                        premium_remainder = excluded.premium_remainder,
                        updated_at_utc = excluded.updated_at_utc;
                    """;
                write.Parameters.AddWithValue("@id", id);
                write.Parameters.AddWithValue("@key", battle.BattleKey);
                write.Parameters.AddWithValue("@seq", maxSeq);
                write.Parameters.AddWithValue("@base", battleBase);
                write.Parameters.AddWithValue("@bonus", battleBonus);
                write.Parameters.AddWithValue("@rest", remainder);
                write.Parameters.AddWithValue("@now", now);
                await write.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
            }

            baseXp += battleBase;
            bonusXp += battleBonus;
        }

        var newTotal = (int)Math.Min((long)before.TotalXp + baseXp + bonusXp, int.MaxValue);
        var reward = ScoreRules.RankUpReward(before.TotalXp, newTotal);
        if (newTotal != before.TotalXp)
        {
            await using var command = connection.CreateCommand();
            command.Transaction = transaction;
            command.CommandText = """
                UPDATE players SET total_xp = @total, crystals = MIN(crystals + @reward, 2147483647) WHERE id = @id;
                """;
            command.Parameters.AddWithValue("@total", newTotal);
            command.Parameters.AddWithValue("@reward", (long)reward);
            command.Parameters.AddWithValue("@id", id);
            await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        var after = await ReadByIdAsync(connection, transaction, id, cancellationToken).ConfigureAwait(false) ?? before;
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return new BattleXpChange(
            before,
            after,
            (int)Math.Min(baseXp, int.MaxValue),
            (int)Math.Min(bonusXp, int.MaxValue),
            reward,
            applied);
    }

    private static async Task<PlayerRecord?> ReadSingleAsync(SqliteCommand command, CancellationToken cancellationToken)
    {
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            return null;
        }

        return new PlayerRecord(
            reader.GetString(0),
            reader.GetString(1),
            reader.GetString(2),
            ReadClampedInt32(reader, 3),
            reader.GetInt32(4),
            reader.GetInt32(5),
            ParseUtc(reader.GetString(6)),
            PlayerRoles.Normalize(reader.IsDBNull(7) ? null : reader.GetString(7)),
            reader.IsDBNull(8) ? null : ParseUtc(reader.GetString(8)),
            reader.IsDBNull(9) ? null : reader.GetString(9));
    }

    /// <summary>Reads an INT column defensively: NULL → 0, values outside <see cref="int"/> saturate.</summary>
    private static int ReadClampedInt32(SqliteDataReader reader, int ordinal)
    {
        if (reader.IsDBNull(ordinal))
        {
            return 0;
        }

        var value = reader.GetInt64(ordinal);
        return (int)Math.Clamp(value, 0, int.MaxValue);
    }

    private static string FormatUtc(DateTime value)
        => DateTime.SpecifyKind(value, DateTimeKind.Utc).ToString("O", CultureInfo.InvariantCulture);

    private static DateTime ParseUtc(string text)
    {
        if (DateTime.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var parsed))
        {
            return DateTime.SpecifyKind(parsed, DateTimeKind.Utc);
        }

        return DateTime.UnixEpoch;
    }
}
