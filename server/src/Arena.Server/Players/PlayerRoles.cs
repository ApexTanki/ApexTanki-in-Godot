namespace Arena.Server.Players;

/// <summary>
/// The chat-command roles of <c>players.role</c> (docs/CHAT_COMMANDS_SPEC.md §2; owner request of 2026-09-24: admins are
/// marked by a role column set by a server command). ASSUMPTION A1: two roles. <see cref="Admin"/> stands for the reference
/// groups that hold <c>spawngold</c> (server-main groups/chief, communitymanager, eventsadministrator, headadministrator
/// .group) and <see cref="Player"/> for <c>default.group</c>; the reference's 14 <c>TypeUser</c> tiers are not ported.
/// The role never goes on the wire (ASSUMPTION A35): the server's check is the only authority. Since 0.2.1 the profile
/// carries the capability flag <c>canSpectate: true</c> for an admin (spectator mode, docs/BATTLE_SPEC.md §8.9) so the
/// map panel shows SPECTATE; the server re-checks the role on every <c>battle.spectate</c>, as it does per chat command.
/// <see cref="Admin"/> also stands for the reference's <c>TypeUser != DEFAULT</c>, the only users its lobby lets enter a
/// battle as a spectator (server-main/.../lobby/LobbyManager.java:279-284).
/// </summary>
public static class PlayerRoles
{
    /// <summary>Every player's role unless <c>set-role</c> made them an admin; also the column's default.</summary>
    public const string Player = "player";

    /// <summary>May use <c>/dropgold</c> as well (<see cref="Arena.Server.Chat.ChatCommandPolicy"/>).</summary>
    public const string Admin = "admin";

    /// <summary>The allowed values, lower-case ASCII.</summary>
    public static IReadOnlyList<string> All { get; } = [Player, Admin];

    /// <summary>
    /// Trims and lower-cases <paramref name="input"/> and matches it exactly against <see cref="All"/>, so
    /// <c>" Admin "</c> is <see cref="Admin"/>. False for null, empty or any other value (<paramref name="role"/> is then
    /// <see cref="Player"/>).
    /// </summary>
    public static bool TryParse(string? input, out string role)
    {
        role = Player;
        if (input is null)
        {
            return false;
        }

        var candidate = input.Trim().ToLowerInvariant();
        foreach (var known in All)
        {
            if (string.Equals(candidate, known, StringComparison.Ordinal))
            {
                role = known;
                return true;
            }
        }

        return false;
    }

    /// <summary>
    /// The role a stored value stands for: a known role in any case, and <see cref="Player"/> for NULL, empty or anything
    /// unknown (the column has no CHECK constraint, docs/CHAT_COMMANDS_SPEC.md §2.1: the code validates).
    /// </summary>
    public static string Normalize(string? stored) => TryParse(stored, out var role) ? role : Player;
}
