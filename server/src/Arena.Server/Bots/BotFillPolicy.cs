using Arena.Contracts.Battles;
using Arena.Server.Battles;

namespace Arena.Server.Bots;

/// <summary>How many bots a battle wants on each side (Deathmatch puts them all in its one bucket, <see cref="Red"/>).</summary>
public readonly record struct BotFill(int Red, int Blue);

/// <summary>
/// Fill to target (owner decision of 2026-10-01): a permanent battle keeps about <c>targetTanks</c> tanks, the bots make up
/// what the humans leave, and when humans arrive bots leave so the humans always find a seat. Pure arithmetic over the
/// headcount; which bot leaves is the hub's business.
/// </summary>
public static class BotFillPolicy
{
    /// <summary>
    /// The bots wanted per side. Team modes: both sides are made as large as half the target or the larger human side,
    /// whichever is more, and never past a team's last seat (capacity − 1), so one seat per team is always open for a
    /// player; an odd target rounds up to even sides. Deathmatch: <c>targetTanks</c> minus the humans, never past the
    /// battle's last seat.
    /// </summary>
    public static BotFill Plan(BattleMode mode, int maxPlayers, int targetTanks, int humansRed, int humansBlue)
    {
        if (targetTanks <= 0) return new BotFill(0, 0);
        if (!BattleService.IsTeamMode(mode))
            return new BotFill(Math.Max(0, Math.Min(targetTanks, maxPlayers - 1) - humansRed - humansBlue), 0);
        var capacity = maxPlayers / 2;
        var side = Math.Min(Math.Max((targetTanks + 1) / 2, Math.Max(humansRed, humansBlue)), capacity);
        var botSide = Math.Min(side, capacity - 1);
        return new BotFill(Math.Max(0, botSide - humansRed), Math.Max(0, botSide - humansBlue));
    }
}
