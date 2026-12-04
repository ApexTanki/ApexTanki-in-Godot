namespace Arena.Contracts.Players;

/// <summary>
/// PlayerProfile (PROTOCOL.md, docs/RANKS.md). <c>Level</c> is the rank index (1..31), <c>Xp</c> the xp accumulated inside
/// the current rank, <c>XpForNextLevel</c> the width of the current rank (both 0 at Legend, the top rank, which has no next
/// rank), <c>TotalXp</c> the stored total the rank is derived from.
/// <para>
/// <c>CanSpectate</c> (spectator mode, 0.2.1, docs/BATTLE_SPEC.md §8.9) is <c>true</c> for an admin — the map panel then
/// shows its SPECTATE button — and null, so absent from the JSON, for everyone else. The role itself still never goes on
/// the wire (docs/CHAT_COMMANDS_SPEC.md A35): this is one capability flag, and the server re-reads the role on every
/// <c>battle.spectate</c>. The reference gates the same button on <c>TypeUser != DEFAULT</c> (LobbyManager.java:279-284).
/// </para>
/// <para>
/// Premium account (owner request of 2026-10-25, docs/PROTOCOL.md "Premium account"): <c>PremiumUntilUtc</c> is the UTC moment
/// the player's Premium runs out, present ONLY while it is running (later than the server's now) and null — absent — otherwise,
/// so a profile without Premium reads exactly as before. <c>PremiumWelcome</c> is the greeting the client still owes the player:
/// <see cref="PremiumWelcomeKinds.Welcome"/> after a first Premium ever, <see cref="PremiumWelcomeKinds.Return"/> after one that
/// lapsed; null — absent — when nothing is pending. <c>POST /api/premium/welcome-seen</c> clears it.
/// </para>
/// </summary>
public sealed record PlayerProfileDto(
    string Id,
    string Username,
    int Level,
    int Xp,
    int XpForNextLevel,
    int TotalXp,
    RankDto Rank,
    int Crystals,
    int Stars,
    DateTime CreatedAtUtc,
    bool? CanSpectate = null,
    DateTime? PremiumUntilUtc = null,
    string? PremiumWelcome = null);

/// <summary>The values of <see cref="PlayerProfileDto.PremiumWelcome"/> (owner request of 2026-10-25).</summary>
public static class PremiumWelcomeKinds
{
    /// <summary>The player's first Premium ever: "Welcome to the ranks of Premium tankers!".</summary>
    public const string Welcome = "welcome";

    /// <summary>Premium again after one that ran out: "Welcome back to the ranks of Premium tankers!".</summary>
    public const string Return = "return";

    public static bool IsKnown(string? value) => value is Welcome or Return;
}

/// <summary>Success body of <c>POST /api/premium/welcome-seen</c>: the profile, now without <c>premiumWelcome</c>.</summary>
public sealed record PremiumWelcomeSeenResponse(PlayerProfileDto Player);
