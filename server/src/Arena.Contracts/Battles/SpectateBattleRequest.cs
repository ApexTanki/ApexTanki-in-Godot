namespace Arena.Contracts.Battles;

/// <summary>
/// Payload of the <c>battle.spectate</c> message (spectator mode, 0.2.1, docs/BATTLE_SPEC.md §8.9): the battle to watch —
/// the reference's <c>enter_battle_spectator;&lt;battleId&gt;</c> (server-main/.../lobby/LobbyManager.java:279-284). No team:
/// a spectator is never on a roster.
/// </summary>
public sealed record SpectateBattleRequest(string? BattleId);
