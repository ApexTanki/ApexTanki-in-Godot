namespace Arena.Server.Players;

/// <summary>What earned an experience award (logs and tests only; the amount is what counts).</summary>
public enum ExperienceReason
{
    Kill,
    SharedKill,
    FlagCarrierKill,
    Heal,
    FlagTake,
    FlagCarry,
    FlagDelivery,
    FlagReturn,
    PointCapture,
}

/// <summary>
/// One award waiting to be written: <see cref="Seq"/> is unique and increasing for the process, so the database watermark of
/// its (player, battle) can tell an award already applied from a new one (docs/EXPERIENCE_2015.md §6).
/// </summary>
public sealed record ExperienceEvent(long Seq, string BattleKey, int Points, ExperienceReason Reason, DateTime AtUtc);

/// <summary>A player's waiting awards, grouped by battle (the database keeps one watermark per player and battle).</summary>
public sealed record PendingExperience(string PlayerId, IReadOnlyList<PendingBattleExperience> Battles);

/// <summary>The waiting awards of one player in one battle, oldest first.</summary>
public sealed record PendingBattleExperience(string BattleKey, IReadOnlyList<ExperienceEvent> Events)
{
    public long MaxSeq => Events.Count == 0 ? 0 : Events[^1].Seq;
}

/// <summary>
/// The awards earned in battle and not yet written to the database (docs/EXPERIENCE_2015.md §6). Keyed by PLAYER, not by
/// connection: an award earned just before a disconnect, a leave or a team switch is still written. Thread-safe; its lock
/// is never held while anything else is called, so the combat layer may record under its own lock.
/// <para>
/// The write is at-least-once and the database makes it exactly-once: <see cref="Snapshot"/> copies what is waiting, the
/// repository applies only the events above the stored watermark, and <see cref="MarkApplied"/> then removes exactly what was
/// committed — never an award recorded while the write was running.
/// </para>
/// </summary>
public sealed class ExperienceLedger
{
    private readonly object _gate = new();
    private readonly Dictionary<string, Dictionary<string, List<ExperienceEvent>>> _pending = new(StringComparer.Ordinal);
    private long _seq;

    /// <param name="timeProvider">
    /// Seeds the sequence with the current UTC ticks, so a restarted server's sequence still rises above the old one's (battle
    /// keys are new after a restart anyway; this is a second guard).
    /// </param>
    public ExperienceLedger(TimeProvider? timeProvider = null)
    {
        _seq = (timeProvider ?? TimeProvider.System).GetUtcNow().UtcTicks;
    }

    /// <summary>Raised, outside the lock, after an award is recorded (the flusher's wake-up).</summary>
    public event Action? Recorded;

    /// <summary>Players with awards waiting.</summary>
    public int PendingPlayers
    {
        get
        {
            lock (_gate)
            {
                return _pending.Count;
            }
        }
    }

    /// <summary>Records <paramref name="points"/> (ignored when not positive) and returns the award's sequence, or 0.</summary>
    public long Record(string playerId, string battleKey, int points, ExperienceReason reason, DateTime atUtc)
    {
        if (points <= 0 || string.IsNullOrEmpty(playerId) || string.IsNullOrEmpty(battleKey))
        {
            return 0;
        }

        long seq;
        lock (_gate)
        {
            seq = ++_seq;
            if (!_pending.TryGetValue(playerId, out var battles))
            {
                battles = new Dictionary<string, List<ExperienceEvent>>(StringComparer.Ordinal);
                _pending[playerId] = battles;
            }

            if (!battles.TryGetValue(battleKey, out var events))
            {
                events = [];
                battles[battleKey] = events;
            }

            events.Add(new ExperienceEvent(seq, battleKey, points, reason, atUtc));
        }

        Recorded?.Invoke();
        return seq;
    }

    /// <summary>A copy of what is waiting, for every player or only <paramref name="playerIds"/>.</summary>
    public IReadOnlyList<PendingExperience> Snapshot(IReadOnlyCollection<string>? playerIds = null)
    {
        lock (_gate)
        {
            var result = new List<PendingExperience>();
            foreach (var (playerId, battles) in _pending)
            {
                if (playerIds is not null && !playerIds.Contains(playerId))
                {
                    continue;
                }

                result.Add(new PendingExperience(
                    playerId,
                    [.. battles.Select(b => new PendingBattleExperience(b.Key, [.. b.Value]))]));
            }

            return result;
        }
    }

    /// <summary>Removes the awards of (<paramref name="playerId"/>, <paramref name="battleKey"/>) up to <paramref name="maxSeq"/>.</summary>
    public void MarkApplied(string playerId, string battleKey, long maxSeq)
    {
        lock (_gate)
        {
            if (!_pending.TryGetValue(playerId, out var battles) || !battles.TryGetValue(battleKey, out var events))
            {
                return;
            }

            events.RemoveAll(e => e.Seq <= maxSeq);
            if (events.Count == 0)
            {
                battles.Remove(battleKey);
            }

            if (battles.Count == 0)
            {
                _pending.Remove(playerId);
            }
        }
    }
}
