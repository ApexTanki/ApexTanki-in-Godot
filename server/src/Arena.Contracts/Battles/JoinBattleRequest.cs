namespace Arena.Contracts.Battles;

/// <summary>Payload of the <c>battle.join</c> message. <c>Team</c> is "red" or "blue".</summary>
public sealed record JoinBattleRequest(string? BattleId, string? Team);
