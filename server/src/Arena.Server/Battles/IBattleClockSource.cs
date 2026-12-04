namespace Arena.Server.Battles;

/// <summary>
/// Reads the round clock stamped on every battle record as <c>timeLeftMs</c>, so <see cref="Battle"/> can fill it without
/// knowing about rounds — the shape <see cref="ICombatScoreSource"/> has for the roster counters. <see cref="BattleRoundService"/>
/// is the real one, and it takes no dependency on <see cref="BattleService"/>, so there is no cycle (objectives fix pass,
/// owner request of 2026-09-24: TankiVerse parity; BATTLE_SPEC.md §8.6).
/// </summary>
public interface IBattleClockSource
{
    /// <summary>
    /// The milliseconds left on the round clock of <paramref name="battleId"/> now: 0 in the finish window, null when the
    /// battle has no time limit. A battle whose round has not been created yet reads the clock it will get — started at
    /// <paramref name="createdAtUtc"/> with <paramref name="timeLimitSeconds"/> (BattlefieldModel.java:97-99, :130-136).
    /// </summary>
    int? TimeLeftMs(string battleId, DateTime createdAtUtc, int timeLimitSeconds);
}
