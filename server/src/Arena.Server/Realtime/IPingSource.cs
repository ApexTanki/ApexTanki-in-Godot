namespace Arena.Server.Realtime;

/// <summary>
/// Reads the round-trip time the server measured for a player's live session, so anything that publishes a roster
/// (BattleService → <c>PlayerRef.pingMs</c>, BATTLE_HUD_SPEC.md §3) can stamp it without knowing about sockets.
/// </summary>
public interface IPingSource
{
    /// <summary>
    /// Rolling ping in milliseconds of the player's current session, or null when they are offline, have never answered
    /// a heartbeat, or stopped answering (<see cref="PingTracker.StaleAfter"/>).
    /// </summary>
    int? TryGetPingMs(string playerId);
}
