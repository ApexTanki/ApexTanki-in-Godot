using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Players;

/// <summary>
/// <c>Arena.Server set-role &lt;username&gt; &lt;player|admin&gt;</c> (docs/CHAT_COMMANDS_SPEC.md §2.2; owner request of
/// 2026-09-24: admins are marked by a <c>players.role</c> column set by a server command, ASSUMPTION A36). Program.cs runs
/// it before the web host is built, so it needs no JWT secret and binds no port. <c>set_role.cmd</c> at the repo root
/// wraps it for the dev server's own database. The reference counterpart is the lobby's
/// <c>/permission &lt;nick&gt; &lt;ordinal&gt;</c> (ChatLobby.java:291-306), not ported.
/// <para>
/// Convention exception (ASSUMPTION A44): CONVENTIONS.md says "Logging through <c>ILogger&lt;T&gt;</c>; no
/// <c>Console.WriteLine</c>". This command-line tool's answer IS its console output, so Program.cs hands in
/// <c>Console.Out</c> and <c>Console.Error</c> as <see cref="TextWriter"/>s; this class never names <c>Console</c>, so
/// the tests capture both.
/// </para>
/// Exit codes: <see cref="ExitSuccess"/> 0, <see cref="ExitUsage"/> 1 (usage or an invalid role),
/// <see cref="ExitNoPlayer"/> 2, <see cref="ExitNoDatabase"/> 3, <see cref="ExitDatabaseError"/> 5 (the file exists but
/// SQLite or the file system refused it: not a database, locked past the busy timeout, read-only). 4 is
/// <c>set_role.cmd</c>'s own "this build does not know set-role".
/// </summary>
public static class RoleCommand
{
    public const string Verb = "set-role";

    public const int ExitSuccess = 0;
    public const int ExitUsage = 1;
    public const int ExitNoPlayer = 2;
    public const int ExitNoDatabase = 3;
    public const int ExitDatabaseError = 5;

    public const string UsageLine = "usage: Arena.Server set-role <username> <player|admin> [--Database:Path=<file>]";

    /// <summary>True iff the first argument is exactly <c>set-role</c> (ordinal): the tests' factory passes only <c>--key=value</c> arguments.</summary>
    public static bool IsInvocation(string[] args)
        => args is { Length: > 0 } && string.Equals(args[0], Verb, StringComparison.Ordinal);

    /// <summary>
    /// Runs the command. Positional arguments are those that do not start with <c>--</c> (the rest are ordinary
    /// configuration, e.g. <c>--Database:Path=&lt;file&gt;</c>, already folded into <paramref name="options"/>); exactly
    /// three are required. A database path with no file is refused WITHOUT <see cref="SqliteDatabase.InitializeAsync"/>,
    /// which would create the directory and an empty file and answer "no player" for a typo in the path. Otherwise the
    /// database is initialised (which also migrates, so a legacy file gets its role column) and the role is written.
    /// </summary>
    public static async Task<int> RunAsync(
        string[] args,
        DatabaseOptions options,
        TextWriter output,
        TextWriter error,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(args);
        ArgumentNullException.ThrowIfNull(options);
        ArgumentNullException.ThrowIfNull(output);
        ArgumentNullException.ThrowIfNull(error);

        var positional = args.Where(a => !a.StartsWith("--", StringComparison.Ordinal)).ToArray();
        if (positional.Length != 3 || !string.Equals(positional[0], Verb, StringComparison.Ordinal))
        {
            await error.WriteLineAsync(UsageLine).ConfigureAwait(false);
            return ExitUsage;
        }

        var username = positional[1];
        if (!PlayerRoles.TryParse(positional[2], out var role))
        {
            await error.WriteLineAsync($"set-role: role must be one of: {string.Join(", ", PlayerRoles.All)}").ConfigureAwait(false);
            return ExitUsage;
        }

        var database = new SqliteDatabase(options);
        if (!File.Exists(database.FilePath))
        {
            await error.WriteLineAsync($"set-role: no database at {database.FilePath}").ConfigureAwait(false);
            return ExitNoDatabase;
        }

        PlayerRecord? existing;
        PlayerRecord? updated;
        try
        {
            await database.InitializeAsync(cancellationToken).ConfigureAwait(false);
            var players = new PlayerRepository(database);
            existing = await players.GetByUsernameAsync(username, cancellationToken).ConfigureAwait(false);
            updated = existing is null
                ? null
                : await players.SetRoleAsync(username, role, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception failure) when (failure is SqliteException or IOException or UnauthorizedAccessException)
        {
            // An expected failure of a command-line tool: one line, no stack trace, and an exit code of its own, so
            // set_role.cmd does not mistake the crash exit of an unhandled exception for a build without set-role.
            await error.WriteLineAsync($"set-role: database error at {database.FilePath}: {failure.Message}").ConfigureAwait(false);
            return ExitDatabaseError;
        }

        if (existing is null || updated is null)
        {
            await error.WriteLineAsync($"set-role: no player named '{username}' in {database.FilePath}").ConfigureAwait(false);
            return ExitNoPlayer;
        }

        await output.WriteLineAsync(
            $"set-role: {updated.Username} is now {updated.Role} (was {existing.Role}) in {database.FilePath}").ConfigureAwait(false);
        return ExitSuccess;
    }
}
