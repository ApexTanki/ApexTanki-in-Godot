using Arena.Contracts.Realtime;
using Arena.Server.Battles;

namespace Arena.Server.Realtime;

public sealed partial class WebSocketHub
{
    private readonly BattleActivity _activity;
    private long _lastActivitySweep;

    private void RecordActivity(PlayerConnection connection)
    {
        if (_registry.IsCurrent(connection) && _battles.GetBattleIdOf(connection.PlayerId) is { } battleId)
            _activity.Touch(connection.PlayerId, battleId);
    }

    private Task KickInactiveAsync()
    {
        var now = _timeProvider.GetTimestamp();
        if (_timeProvider.GetElapsedTime(_lastActivitySweep, now) < TimeSpan.FromSeconds(1)) return Task.CompletedTask;
        _lastActivitySweep = now;
        // TakeExpired has already taken every expired seat out of the tracker, so each one is kicked on its own: a kick
        // that throws must not cost the others theirs, and one that waits on a peer which stopped reading must not hold
        // the shared 50 ms combat clock (the clocks never wait on a peer).
        foreach (var seat in _activity.TakeExpired())
            _ = KickSeatAsync(seat);
        return Task.CompletedTask;
    }

    /// <summary>Gives up the seat of a player who sent no input for <see cref="BattleActivity.Timeout"/>; never throws.</summary>
    private async Task KickSeatAsync((string PlayerId, string BattleId) seat)
    {
        try
        {
            if (_battles.GetBattleIdOf(seat.PlayerId) != seat.BattleId) return;
            if (_registry.TryGetByPlayer(seat.PlayerId, out var connection))
            {
                await HandleBattleLeaveAsync(connection, CancellationToken.None, "afk").ConfigureAwait(false);
                return;
            }

            // Offline: nobody to tell, but the others still have to see the roster without them (and their mines go).
            var left = DropSeat(seat.PlayerId);
            await PublishMineEventsAsync().ConfigureAwait(false);
            if (left is not null)
                await PublishBattleUpsertedAsync(left.Battle).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Kicking the inactive player {PlayerId} out of battle {BattleId} failed", seat.PlayerId, seat.BattleId);
        }
    }
}
