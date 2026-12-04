namespace Arena.Server.Battles;

/// <summary>Input activity only: physics drift, keepalives and respawns never renew a seat.</summary>
public sealed class BattleActivity(TimeProvider time)
{
    public static readonly TimeSpan Timeout = TimeSpan.FromMinutes(2);
    private readonly object _gate = new();
    private readonly Dictionary<string, Seat> _seats = new(StringComparer.Ordinal);

    public void Join(string playerId, string battleId)
    {
        lock (_gate)
        {
            if (_seats.TryGetValue(playerId, out var current) && current.BattleId == battleId) return;
            _seats[playerId] = new(battleId, time.GetTimestamp());
        }
    }

    public void Touch(string playerId, string battleId)
    {
        lock (_gate)
        {
            if (_seats.TryGetValue(playerId, out var seat) && seat.BattleId == battleId)
                _seats[playerId] = seat with { LastInput = time.GetTimestamp() };
        }
    }

    public void Forget(string playerId)
    {
        lock (_gate) _seats.Remove(playerId);
    }

    public (string PlayerId, string BattleId)[] TakeExpired()
    {
        lock (_gate)
        {
            var now = time.GetTimestamp();
            var expired = _seats.Where(p => time.GetElapsedTime(p.Value.LastInput, now) >= Timeout)
                .Select(p => (PlayerId: p.Key, p.Value.BattleId)).ToArray();
            foreach (var seat in expired) _seats.Remove(seat.PlayerId);
            return expired;
        }
    }

    private sealed record Seat(string BattleId, long LastInput);
}
