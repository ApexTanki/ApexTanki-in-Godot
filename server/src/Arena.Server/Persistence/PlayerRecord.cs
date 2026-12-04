using Arena.Contracts.Players;
using Arena.Server.Players;

namespace Arena.Server.Persistence;

/// <summary>
/// One row of the <c>players</c> table (the legacy <c>level</c> / <c>xp</c> columns are never read).
/// <paramref name="Role"/> is the chat-command role (<see cref="PlayerRoles"/>, docs/CHAT_COMMANDS_SPEC.md §2); it is
/// server-only — <see cref="ToProfile"/> leaves it out, so it never reaches the wire (ASSUMPTION A35). Since 0.2.1 the
/// profile carries the one capability flag <c>canSpectate: true</c> for an admin (spectator mode, docs/BATTLE_SPEC.md
/// §8.9), so the map panel can show SPECTATE; the server still re-reads the role on every <c>battle.spectate</c>.
/// <para>
/// Premium account (owner request of 2026-10-25): <paramref name="PremiumUntilUtc"/> and <paramref name="PremiumWelcome"/> are the
/// player's <c>player_premium</c> row (LEFT JOINed by <see cref="PlayerRepository"/>; both null for a player who never had
/// premium). Whether the premium is running depends on the moment, so <see cref="ToProfile"/> takes the server's now.
/// </para>
/// </summary>
public sealed record PlayerRecord(
    string Id,
    string Username,
    string PasswordHash,
    int TotalXp,
    int Crystals,
    int Stars,
    DateTime CreatedAtUtc,
    string Role = PlayerRoles.Player,
    DateTime? PremiumUntilUtc = null,
    string? PremiumWelcome = null)
{
    /// <summary>True while the player's premium runs at <paramref name="nowUtc"/> (its end lies strictly later).</summary>
    public bool IsPremiumActive(DateTime nowUtc) => PremiumService.IsActive(PremiumUntilUtc, nowUtc);

    /// <summary>
    /// The wire profile at <paramref name="nowUtc"/> (null: the system clock — the auth routes, whose tokens run on it too). The
    /// premium end and the pending greeting are put on the wire only while the premium runs, so an expired one reads as none.
    /// </summary>
    public PlayerProfileDto ToProfile(DateTime? nowUtc = null)
    {
        var premium = IsPremiumActive(nowUtc ?? DateTime.UtcNow);
        return Progression.BuildProfile(Id, Username, TotalXp, Crystals, Stars, CreatedAtUtc,
            canSpectate: string.Equals(Role, PlayerRoles.Admin, StringComparison.Ordinal),
            premiumUntilUtc: premium ? PremiumUntilUtc : null,
            premiumWelcome: premium && PremiumWelcomeKinds.IsKnown(PremiumWelcome) ? PremiumWelcome : null);
    }

    public PlayerRefDto ToRef() => new(Id, Username);
}
