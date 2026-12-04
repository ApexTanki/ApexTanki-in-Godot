namespace Arena.Contracts.Players;

/// <summary>
/// PlayerRef (PROTOCOL.md) — the minimal identity shown in team lists.
/// <para>
/// <paramref name="PingMs"/> is the rolling round-trip time the server measured for that player's live session
/// (BATTLE_HUD_SPEC.md §3). It is <c>null</c> — and therefore absent from the JSON — while the player has answered no
/// heartbeat yet, stopped answering, or is not connected at all; the scoreboard shows a placeholder for those rows.
/// </para>
/// <para>
/// <paramref name="Kills"/>, <paramref name="Deaths"/> and <paramref name="Score"/> are that player's counters in the
/// battle this roster belongs to (WEAPONS_SPEC.md §5.4). They default to 0 rather than to null: a roster entry always
/// has a number, and <c>scoreboard_table.gd</c> already reads all three keys. They are 0 for every player in a battle
/// where nobody has fired yet, and 0 outside a battle.
/// </para>
/// <para>
/// <paramref name="Loadout"/> is the hull, turret and paint the player joined the battle with, so every other client
/// builds their tank from it instead of a default. It is stamped by <c>WebSocketHub.HandleBattleJoinAsync</c> — and
/// re-stamped in place by an equipment change from the in-battle garage (<c>BattleService.UpdateLoadout</c>, owner request
/// of 2026-09-24: TankiVerse parity) — and rides along on every roster frame because <c>Battle.SnapshotTeam</c> copies the
/// row with <c>with</c>. It is
/// <c>null</c> — and absent from the JSON, like <paramref name="PingMs"/> — when the garage could not be read at join
/// time; the receiving client then falls back to its own defaults, so a null loadout is legal, never an error.
/// </para>
/// <para>
/// <paramref name="Rank"/> (notifications port, owner request of 2026-09-24: TankiVerse parity) is the player's rank
/// index 1..31 (1 = Recruit) at join time, the number the reference's battle log draws its <c>SmallRankIcon</c> from
/// before every name (client-main UserActionOutputLine.as:28, UserActionImageLine.as:89). Stamped once by
/// <c>WebSocketHub.HandleBattleJoinAsync</c> and carried by the same <c>with</c> copy as <paramref name="Loadout"/>;
/// <c>null</c> — absent — where no join stamped it.
/// </para>
/// <para>
/// <paramref name="Premium"/> (owner request of 2026-10-25: the RSC premium account) is <c>true</c> while the player's Premium
/// runs — every client then draws the premium rank icon in the roster, scoreboard, battle log and name tag — and null, absent,
/// otherwise (the <c>canSpectate</c> pattern). Stamped next to <paramref name="Rank"/> by the join and re-stamped in place when
/// a grant or the expiry sweep changes it (<c>BattleService.UpdatePremium</c>).
/// </para>
/// </summary>
public sealed record PlayerRefDto(
    string Id,
    string Username,
    int? PingMs = null,
    int Kills = 0,
    int Deaths = 0,
    int Score = 0,
    TankLoadoutDto? Loadout = null,
    int? Rank = null,
    bool? Premium = null);
