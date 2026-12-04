namespace Arena.Server.Bots;

/// <summary>
/// Keeps a recurring bot fault from flooding the log at the worker's 20 Hz: per key (a bot id, or a part of the tick), the
/// first fault is reported, then at most one per <see cref="IntervalMs"/>, carrying how many were left out in between.
/// Used under the session gate only.
/// </summary>
public sealed class BotFaultLog
{
    public const long IntervalMs = 10_000;

    private readonly Dictionary<string, (long NextAtMs, int Suppressed)> _keys = new(StringComparer.Ordinal);

    /// <summary>
    /// Counts one fault of <paramref name="key"/> at <paramref name="nowMs"/>. Returns null when this one stays quiet, else
    /// the number of faults of that key not reported since its last report (0 for the first).
    /// </summary>
    public int? Record(string key, long nowMs)
    {
        if (_keys.TryGetValue(key, out var entry) && nowMs < entry.NextAtMs)
        {
            _keys[key] = (entry.NextAtMs, entry.Suppressed + 1);
            return null;
        }

        _keys[key] = (nowMs + IntervalMs, 0);
        return entry.Suppressed;
    }

    /// <summary>How many keys the log holds.</summary>
    public int Count => _keys.Count;

    /// <summary>Drops a key (a bot that left the battle), so a long-lived battle holds entries only for bots that exist.</summary>
    public void Forget(string key) => _keys.Remove(key);
}
