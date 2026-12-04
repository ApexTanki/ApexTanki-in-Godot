using Arena.Contracts.Realtime;

namespace Arena.Server.Realtime;

public sealed partial class WebSocketHub
{
    private async Task HandleOverdriveAsync(PlayerConnection connection, CancellationToken ct)
    {
        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        // The create form's Overdrive (Features group, owner request of 2026-10-10): a battle that has it off never lets it fire.
        // Its clients show no overdrive button, so only a stale or hand-made client gets here.
        if (battleId is null || _battles.SettingsOf(battleId) is { Overdrive: false }
            || !_combat.TryActivateOverdrive(battleId, connection.PlayerId))
        {
            await SendErrorAsync(connection, ErrorCodes.TooSoon, "battle.overdrive", ct).ConfigureAwait(false);
            return;
        }
        RecordActivity(connection);
        var battle = _battles.TryGet(battleId);
        if (battle is not null) _supplies?.TryPlaceOverdriveMine(battle, connection.PlayerId);
        await BroadcastToBattleAsync(battleId, "battle.overdrive.activated", new { battleId, playerId = connection.PlayerId }).ConfigureAwait(false);
        await PublishEffectEventsAsync().ConfigureAwait(false);
        await PublishMineEventsAsync().ConfigureAwait(false);
    }
    private async Task PublishOverdriveAsync()
    {
        foreach (var update in _combat.TakeOverdriveUpdates())
            // No charge is announced in a battle whose Overdrive is off: there is no meter to fill.
            if (_battles.SettingsOf(update.BattleId) is not { Overdrive: false } && _registry.TryGetByPlayer(update.PlayerId, out var connection))
                // Queued on the peer's send lock and bounded like every other frame of a clock pass: awaiting a direct send
                // here would let one player who stopped reading hold the shared 50 ms combat clock of every battle.
                await FanOutAsync([connection], _registry.Serialize("battle.overdrive.charge", update)).ConfigureAwait(false);
    }
}
