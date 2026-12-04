namespace Arena.Server.Realtime;

public sealed partial class WebSocketHub
{
    /// <summary>
    /// A permanent battle was (re)created (<see cref="Battles.PermanentBattleService"/>): every connected player hears of
    /// it as of any new battle (<c>battle.upserted</c>), queued per peer so a stalled one cannot hold the service up.
    /// </summary>
    internal async Task PublishBattleChangedAsync(string battleId)
    {
        BeginClockPass();
        if (_battles.TryGet(battleId) is { } battle) await PublishBattleUpsertedAsync(battle);
    }
}
