using System.Globalization;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>What <see cref="Auth.TokenService"/> asks before it accepts an access token that names a session.</summary>
public interface IAuthSessionStore
{
    /// <summary>True when the session exists, has not been revoked and has not expired.</summary>
    ValueTask<bool> IsActiveAsync(string sessionId, CancellationToken cancellationToken);
}

/// <summary>Outcome of <see cref="AuthSessionRepository.RotateAsync"/>.</summary>
public enum RotateStatus
{
    Ok,

    /// <summary>No session holds this token as its current or its previous one.</summary>
    Invalid,

    /// <summary>The session was ended on purpose (a log out).</summary>
    Revoked,

    /// <summary>The session went unused for longer than the refresh lifetime.</summary>
    Expired,

    /// <summary>
    /// A token the session had already rotated away was presented again (reuse detection): the session has just been
    /// revoked (<see cref="AuthSessionRepository.ReuseDetectedReason"/>). Answered like <see cref="Revoked"/>.
    /// </summary>
    ReuseDetected,
}

/// <summary>
/// A rotation's result; the ids and the new end are set only for <see cref="RotateStatus.Ok"/> (the ids also for
/// <see cref="RotateStatus.ReuseDetected"/>, so the revocation can be logged).
/// </summary>
public sealed record RotateResult(RotateStatus Status, string? SessionId = null, string? PlayerId = null, DateTime ExpiresAtUtc = default);

/// <summary>
/// The <c>auth_sessions</c> table (docs/PROTOCOL.md "Sessions"): one row per launcher sign-in, identified by a GUID that
/// every access token of that sign-in carries as its <c>sid</c> claim. It stores refresh tokens only as SHA-256 hashes
/// (<see cref="Auth.RefreshTokens.Hash"/>) and never logs them.
/// <para>
/// Rotation: every refresh replaces the current hash and keeps the one it replaced as <c>previous_token_hash</c>. The
/// previous token is accepted <b>once</b> more — the retry of a refresh whose response never reached the launcher (a
/// dropped connection, a crash before the file was written) — and that use consumes it (<c>previous_token_hash</c> is
/// cleared). It also stops working as soon as the newer token has been used. So an interrupted refresh never signs a
/// player out, whenever it is retried, while a copy of an old token is accepted at most once and never after the
/// launcher moved on (and is then a retired token, below). ASSUMPTION: the reference has no sessions (AuthService.java checks the password on every socket),
/// so this policy — one use, no time window — is an engineering choice: a grace window would sign out a player whose
/// retry comes after it (the launcher closed until the next day), and the retry is what the tolerance is for.
/// </para>
/// <para>
/// Reuse detection (OAuth 2.0 Security BCP, refresh token rotation): every hash a rotation leaves behind — the previous
/// token once the newer one is used or the previous one has had its single use, and a current token that the previous
/// token's use replaced before anyone used it — is kept in <c>auth_session_retired_tokens</c> for the life of the session.
/// A retired token presented again means two parties hold tokens of one session, and the server cannot tell which is the
/// player: the whole session is revoked (<see cref="ReuseDetectedReason"/>) and both are cut off (<c>session_revoked</c>).
/// So a stolen old token cannot silently take a session over: at the latest the next refresh of the party it pushed out
/// ends it for both. The lost-response retry still works, because until the newer token is used the token replaced last is
/// the previous one, not a retired one.
/// </para>
/// </summary>
public sealed class AuthSessionRepository : IAuthSessionStore
{
    /// <summary>
    /// Rows that expired or were revoked this long ago are deleted when the same player signs in again: they can no longer
    /// answer anything but "invalid". ASSUMPTION: housekeeping only, no player-visible effect.
    /// </summary>
    private static readonly TimeSpan Retention = TimeSpan.FromDays(30);

    /// <summary>The <c>revoked_reason</c> of a session ended because one of its retired refresh tokens came back.</summary>
    public const string ReuseDetectedReason = "reuse_detected";

    /// <summary>
    /// Sign-ins that stay live per player. Every sign-in starts a session that slides for 30 days and nothing else ends the
    /// old ones, so without a cap a loop of logins grows the table without bound; the oldest beyond this are revoked.
    /// </summary>
    public const int MaxActiveSessions = 10;

    /// <summary>The <c>revoked_reason</c> of a session ended because its player has more than <see cref="MaxActiveSessions"/>.</summary>
    public const string SessionLimitReason = "session_limit";

    private readonly SqliteDatabase _database;
    private readonly TimeProvider _timeProvider;

    public AuthSessionRepository(SqliteDatabase database, TimeProvider? timeProvider = null)
    {
        _database = database;
        _timeProvider = timeProvider ?? TimeProvider.System;
    }

    /// <summary>Starts a session for a new sign-in. Returns its id and when it ends unless it is refreshed.</summary>
    public async Task<(string SessionId, DateTime ExpiresAtUtc)> CreateAsync(
        string playerId,
        string tokenHash,
        TimeSpan lifetime,
        CancellationToken cancellationToken)
    {
        var now = UtcNow();
        var expires = now.Add(lifetime);
        var id = Guid.NewGuid().ToString("D");

        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);

        await using (var prune = connection.CreateCommand())
        {
            prune.Transaction = transaction;
            // The retired hashes go with their session.
            prune.CommandText = """
                DELETE FROM auth_session_retired_tokens WHERE session_id IN (
                    SELECT id FROM auth_sessions
                    WHERE player_id = @player AND (expires_at_utc < @cutoff OR (revoked_at_utc IS NOT NULL AND revoked_at_utc < @cutoff)));
                DELETE FROM auth_sessions
                WHERE player_id = @player AND (expires_at_utc < @cutoff OR (revoked_at_utc IS NOT NULL AND revoked_at_utc < @cutoff));
                """;
            prune.Parameters.AddWithValue("@player", playerId);
            prune.Parameters.AddWithValue("@cutoff", FormatUtc(now - Retention));
            await prune.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await using (var insert = connection.CreateCommand())
        {
            insert.Transaction = transaction;
            insert.CommandText = """
                INSERT INTO auth_sessions (id, player_id, token_hash, previous_token_hash, created_at_utc, last_used_at_utc, expires_at_utc)
                VALUES (@id, @player, @hash, NULL, @now, @now, @expires);
                """;
            insert.Parameters.AddWithValue("@id", id);
            insert.Parameters.AddWithValue("@player", playerId);
            insert.Parameters.AddWithValue("@hash", tokenHash);
            insert.Parameters.AddWithValue("@now", FormatUtc(now));
            insert.Parameters.AddWithValue("@expires", FormatUtc(expires));
            await insert.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await using (var cap = connection.CreateCommand())
        {
            cap.Transaction = transaction;
            // The newest MaxActiveSessions live sessions stay (the one just inserted is the newest); the rest are revoked.
            cap.CommandText = """
                UPDATE auth_sessions SET revoked_at_utc = @now, revoked_reason = @reason
                WHERE player_id = @player AND revoked_at_utc IS NULL AND id <> @id AND id NOT IN (
                    SELECT id FROM auth_sessions WHERE player_id = @player AND revoked_at_utc IS NULL
                    ORDER BY created_at_utc DESC, id DESC LIMIT @limit);
                """;
            cap.Parameters.AddWithValue("@id", id);
            cap.Parameters.AddWithValue("@now", FormatUtc(now));
            cap.Parameters.AddWithValue("@reason", SessionLimitReason);
            cap.Parameters.AddWithValue("@player", playerId);
            cap.Parameters.AddWithValue("@limit", MaxActiveSessions);
            await cap.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return (id, expires);
    }

    /// <summary>
    /// Trades the token whose hash is <paramref name="presentedHash"/> for the one hashed as <paramref name="newHash"/>
    /// and slides the session's end to now + <paramref name="lifetime"/>, all in one <c>BEGIN IMMEDIATE</c> transaction,
    /// so two refreshes of one token can never both rotate from the same row state. A token the session has retired
    /// revokes it instead (<see cref="RotateStatus.ReuseDetected"/>).
    /// </summary>
    public async Task<RotateResult> RotateAsync(
        string presentedHash,
        string newHash,
        TimeSpan lifetime,
        CancellationToken cancellationToken)
    {
        var now = UtcNow();
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var transaction = connection.BeginTransaction(deferred: false);

        string? id = null;
        var playerId = "";
        var currentHash = "";
        string? previousHash = null;
        await using (var select = connection.CreateCommand())
        {
            select.Transaction = transaction;
            select.CommandText = """
                SELECT id, player_id, token_hash, previous_token_hash, expires_at_utc, revoked_at_utc FROM auth_sessions
                WHERE token_hash = @hash OR previous_token_hash = @hash LIMIT 1;
                """;
            select.Parameters.AddWithValue("@hash", presentedHash);
            await using var reader = await select.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
            if (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                if (!reader.IsDBNull(5))
                {
                    return new RotateResult(RotateStatus.Revoked);
                }

                if (ParseUtc(reader.GetString(4)) <= now)
                {
                    return new RotateResult(RotateStatus.Expired);
                }

                id = reader.GetString(0);
                playerId = reader.GetString(1);
                currentHash = reader.GetString(2);
                previousHash = reader.IsDBNull(3) ? null : reader.GetString(3);
            }
        }

        if (id is null)
        {
            return await RevokeOnReuseAsync(connection, transaction, presentedHash, now, cancellationToken).ConfigureAwait(false);
        }

        var matchedCurrent = string.Equals(currentHash, presentedHash, StringComparison.Ordinal);

        var expires = now.Add(lifetime);
        await using (var update = connection.CreateCommand())
        {
            update.Transaction = transaction;
            // The current token: it becomes the previous one. The previous token (its successor was never received): its
            // one tolerated use is spent here, so from now on the same copy is a retired token (reuse revokes the session).
            update.CommandText = matchedCurrent
                ? """
                  UPDATE auth_sessions SET previous_token_hash = token_hash, token_hash = @new, last_used_at_utc = @now, expires_at_utc = @expires
                  WHERE id = @id;
                  """
                : """
                  UPDATE auth_sessions SET previous_token_hash = NULL, token_hash = @new, last_used_at_utc = @now, expires_at_utc = @expires
                  WHERE id = @id;
                  """;
            update.Parameters.AddWithValue("@new", newHash);
            update.Parameters.AddWithValue("@now", FormatUtc(now));
            update.Parameters.AddWithValue("@expires", FormatUtc(expires));
            update.Parameters.AddWithValue("@id", id);
            await update.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        // What this rotation leaves behind: from the current token, the previous one it pushes out; from the previous
        // token, that token itself (its one use is spent) and the current one it replaced before anyone used it.
        var retired = matchedCurrent ? new[] { previousHash } : new string?[] { presentedHash, currentHash };
        foreach (var hash in retired)
        {
            if (hash is null)
            {
                continue;
            }

            await using var retire = connection.CreateCommand();
            retire.Transaction = transaction;
            retire.CommandText = """
                INSERT OR IGNORE INTO auth_session_retired_tokens (token_hash, session_id, retired_at_utc) VALUES (@hash, @id, @now);
                """;
            retire.Parameters.AddWithValue("@hash", hash);
            retire.Parameters.AddWithValue("@id", id);
            retire.Parameters.AddWithValue("@now", FormatUtc(now));
            await retire.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return new RotateResult(RotateStatus.Ok, id, playerId, expires);
    }

    /// <summary>
    /// The presented token is neither a session's current nor its previous one. When a session retired it, that session
    /// is revoked in the rotation's transaction (<see cref="RotateStatus.ReuseDetected"/>) — unless it has already ended,
    /// which is then the answer. Otherwise no session ever held it: <see cref="RotateStatus.Invalid"/>.
    /// </summary>
    private static async Task<RotateResult> RevokeOnReuseAsync(
        SqliteConnection connection,
        SqliteTransaction transaction,
        string presentedHash,
        DateTime now,
        CancellationToken cancellationToken)
    {
        string id;
        string playerId;
        await using (var select = connection.CreateCommand())
        {
            select.Transaction = transaction;
            select.CommandText = """
                SELECT s.id, s.player_id, s.expires_at_utc, s.revoked_at_utc
                FROM auth_session_retired_tokens r JOIN auth_sessions s ON s.id = r.session_id
                WHERE r.token_hash = @hash LIMIT 1;
                """;
            select.Parameters.AddWithValue("@hash", presentedHash);
            await using var reader = await select.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
            if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                return new RotateResult(RotateStatus.Invalid);
            }

            if (!reader.IsDBNull(3))
            {
                return new RotateResult(RotateStatus.Revoked);
            }

            if (ParseUtc(reader.GetString(2)) <= now)
            {
                return new RotateResult(RotateStatus.Expired);
            }

            id = reader.GetString(0);
            playerId = reader.GetString(1);
        }

        await using (var revoke = connection.CreateCommand())
        {
            revoke.Transaction = transaction;
            revoke.CommandText = """
                UPDATE auth_sessions SET revoked_at_utc = @now, revoked_reason = @reason WHERE id = @id AND revoked_at_utc IS NULL;
                """;
            revoke.Parameters.AddWithValue("@now", FormatUtc(now));
            revoke.Parameters.AddWithValue("@reason", ReuseDetectedReason);
            revoke.Parameters.AddWithValue("@id", id);
            await revoke.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        return new RotateResult(RotateStatus.ReuseDetected, id, playerId);
    }

    /// <summary>Ends the session that holds this token (current or previous). Idempotent; false when none did.</summary>
    public async Task<bool> RevokeByTokenAsync(string tokenHash, string reason, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();
        command.CommandText = """
            UPDATE auth_sessions SET revoked_at_utc = @now, revoked_reason = @reason
            WHERE (token_hash = @hash OR previous_token_hash = @hash) AND revoked_at_utc IS NULL;
            """;
        command.Parameters.AddWithValue("@now", FormatUtc(UtcNow()));
        command.Parameters.AddWithValue("@reason", reason);
        command.Parameters.AddWithValue("@hash", tokenHash);
        return await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false) > 0;
    }

    /// <summary>Ends one session by id. Idempotent; false when it was not active.</summary>
    public async Task<bool> RevokeAsync(string sessionId, string reason, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();
        command.CommandText = """
            UPDATE auth_sessions SET revoked_at_utc = @now, revoked_reason = @reason WHERE id = @id AND revoked_at_utc IS NULL;
            """;
        command.Parameters.AddWithValue("@now", FormatUtc(UtcNow()));
        command.Parameters.AddWithValue("@reason", reason);
        command.Parameters.AddWithValue("@id", sessionId);
        return await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false) > 0;
    }

    /// <summary>Ends every session of a player (a future password change or account ban). Returns how many were active.</summary>
    public async Task<int> RevokeAllForPlayerAsync(string playerId, string reason, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();
        command.CommandText = """
            UPDATE auth_sessions SET revoked_at_utc = @now, revoked_reason = @reason WHERE player_id = @player AND revoked_at_utc IS NULL;
            """;
        command.Parameters.AddWithValue("@now", FormatUtc(UtcNow()));
        command.Parameters.AddWithValue("@reason", reason);
        command.Parameters.AddWithValue("@player", playerId);
        return await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    public async ValueTask<bool> IsActiveAsync(string sessionId, CancellationToken cancellationToken)
    {
        await using var connection = await _database.OpenConnectionAsync(cancellationToken).ConfigureAwait(false);
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT expires_at_utc, revoked_at_utc FROM auth_sessions WHERE id = @id LIMIT 1;";
        command.Parameters.AddWithValue("@id", sessionId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            return false;
        }

        return reader.IsDBNull(1) && ParseUtc(reader.GetString(0)) > UtcNow();
    }

    private DateTime UtcNow() => _timeProvider.GetUtcNow().UtcDateTime;

    // The same round-trip ("O") format as PlayerRepository: fixed width in UTC, so text order is time order (the prune).
    private static string FormatUtc(DateTime value)
        => DateTime.SpecifyKind(value, DateTimeKind.Utc).ToString("O", CultureInfo.InvariantCulture);

    private static DateTime ParseUtc(string text)
        => DateTime.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var parsed)
            ? DateTime.SpecifyKind(parsed, DateTimeKind.Utc)
            : DateTime.MinValue;
}
