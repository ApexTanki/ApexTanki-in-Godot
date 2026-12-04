using Arena.Contracts.Garage;
using Arena.Server.Garage;

namespace Arena.Server.Battles;

/// <summary>
/// The RSC re-mount delay (docs/BATTLE_LIFECYCLE.md "Garage in battle", owner decision r12): after an in-battle mount of a
/// turret or a hull the category's counter is 900 (K/commands/handlers/GarageHandler.kt:98-106) and falls by one at once and
/// then every 1 200 ms (:107-150; one clock per category: RSC's extra timers per mount, which make a second mount count twice
/// as fast, are a defect, not ported). It is zeroed at the round finish (K/battles/Battle.kt:579-587) and on battle exit
/// (K/commands/handlers/BattleHandler.kt:178-186: here the combatant is forgotten, <see cref="Forget"/>); a mount inside the
/// finish window belongs to the next round. The counters are only the seeds of the client's countdown
/// (K/client/UserSocket.kt:722, AS/alternativa/tanks/service/delaymountcategory/Mylafisu.as:34-47); nothing refuses a mount
/// (RSC's lock is its client's Equip button, AS/alternativa/tanks/gui/ItemInfoPanel.as:988-1025).
/// </summary>
public sealed partial class CombatService
{
    /// <summary><c>15.minutes.inWholeSeconds</c> (GarageHandler.kt:99-100).</summary>
    public const int RemountDelayCount = 900;

    /// <summary><c>scheduleAtFixedRate(task, 0, 1200)</c> (GarageHandler.kt:120, :135).</summary>
    public const int RemountDelayTickMs = 1_200;

    /// <summary>
    /// An in-battle mount of <paramref name="playerId"/>'s <paramref name="category"/> in <paramref name="battleId"/>: a turret
    /// or hull restarts its category's counter at <see cref="RemountDelayCount"/> now; a paint sets none (GarageHandler.kt:98-105).
    /// <paramref name="round"/> and <paramref name="roundFinished"/> are the battle's round clock at the mount
    /// (<see cref="BattleRoundService.Clock"/>). A player with no combat state in that battle starts nothing.
    /// </summary>
    public void StartRemountDelay(string battleId, string playerId, string category, int round, bool roundFinished)
    {
        if (category is not (GarageCategories.Turret or GarageCategories.Hull))
        {
            return;
        }

        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId)
            {
                return;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            var key = RemountRound(round, roundFinished);
            if (tank.RemountRound != key)
            {
                // The counters of an earlier round were zeroed by its finish.
                tank.TurretRemountUtc = null;
                tank.HullRemountUtc = null;
                tank.RemountRound = key;
            }

            if (category == GarageCategories.Turret)
            {
                tank.TurretRemountUtc = now;
            }
            else
            {
                tank.HullRemountUtc = now;
            }
        }
    }

    /// <summary>
    /// The seconds left on <paramref name="playerId"/>'s two counters in <paramref name="battleId"/> at the round clock
    /// <paramref name="round"/> / <paramref name="roundFinished"/> — what <c>GET /api/garage/me</c> sends as
    /// <c>remountDelay</c>. (0, 0) for a player who mounted nothing this round, has no combat state there, or whose round
    /// has finished since.
    /// </summary>
    public RemountDelayDto RemountDelayOf(string battleId, string playerId, int round, bool roundFinished)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId
                || tank.RemountRound != RemountRound(round, roundFinished))
            {
                return new RemountDelayDto(0, 0);
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            return new RemountDelayDto(RemountSeconds(tank.TurretRemountUtc, now), RemountSeconds(tank.HullRemountUtc, now));
        }
    }

    /// <summary>The round a counter belongs to: the finish zeroes it, so a mount in the finish window counts for the next one.</summary>
    private static int RemountRound(int round, bool finished) => finished ? round + 1 : round;

    /// <summary><see cref="RemountDelayCount"/> − 1 at once, then −1 per <see cref="RemountDelayTickMs"/>, never below 0.</summary>
    private static int RemountSeconds(DateTime? startedUtc, DateTime now)
        => startedUtc is not { } started ? 0
            : Math.Max(0, RemountDelayCount - 1 - (int)Math.Floor(Math.Max(0.0, (now - started).TotalMilliseconds) / RemountDelayTickMs));

    /// <summary>The re-mount half of <see cref="Combatant"/>: when each counter was last restarted, and for which round.</summary>
    private sealed partial class Combatant
    {
        /// <summary>The round the two stamps belong to (<see cref="RemountRound"/>); 0 with both null for a tank never mounted.</summary>
        public int RemountRound { get; set; }

        /// <summary>The last in-battle turret mount of <see cref="RemountRound"/>, or null.</summary>
        public DateTime? TurretRemountUtc { get; set; }

        /// <summary>The last in-battle hull mount of <see cref="RemountRound"/>, or null.</summary>
        public DateTime? HullRemountUtc { get; set; }
    }
}
