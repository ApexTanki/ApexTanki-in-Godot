using Arena.Contracts.Battles;

namespace Arena.Server.Battles;

/// <summary>One player the prize calculation shares the fund between: their team (null in DM) and their battle score.</summary>
public sealed record PrizeEntrant(string PlayerId, Team? Team, int Score);

/// <summary>
/// The battle-fund split at the end of a round — a literal port of the reference's
/// <c>TankKillModel.calculatePrizes</c> (server-main/.../battles/TankKillModel.java:399-441) and
/// <c>BattlePrizeCalculate</c> (server-main/.../tanks/statistic/prizes/BattlePrizeCalculate.java). Pure: it neither reads
/// a clock nor writes an account; <c>WebSocketHub</c> credits what it returns (objectives port, owner request of
/// 2026-09-24: TankiVerse parity, DECISIONS O6).
/// <para>
/// Deathmatch: every player shares the whole fund, sorted by score, highest first (<c>Collections.sort(users)</c> with
/// <c>BattlefieldPlayerController.compareTo</c> :405-407, a stable sort). Team battles: the team with the higher score
/// shares <c>ceil(fund / 1.6f)</c> and the other <c>ceil(fund / 2.4f)</c>; a draw gives each team <c>ceil(fund / 2)</c>
/// (<c>calculateForTeam</c> :69-94). Both divisors are Java FLOATS widened to double, and that widening is kept: 1.6f is
/// 1.600000023841858 and moves a ceiling at the edges. Like the reference, the two team shares add up to slightly more than
/// the fund.
/// </para>
/// <para>
/// Within one group (<c>calc</c> :20-67): the first player with the top score is "first"; every player whose score differs
/// from the top gets <c>(int)(fund × s² / Σ)</c> where Σ is the sum of those players' s² plus top² × (number of players at the
/// top)²; the other players tied at the top get <c>(fund − given) / tied</c> each; "first" gets whatever is left. With
/// everybody on the same score the fund is shared equally, the remainder going to "first".
/// </para>
/// Not ported here: the reference's premium score doubling, which only feeds a log line (:407-421), and the daily-mission hooks.
/// The premium account's ×2 crystals (owner request of 2026-10-25, RSC <c>Battle.kt:576</c>) are applied AFTER this split, to the
/// premium player's own prize only (<c>WebSocketHub.PublishFinishAsync</c>, <c>Experience:PremiumCrystalMultiplier</c>), so the shares
/// computed here stay the reference's.
/// </summary>
public static class BattlePrizes
{
    /// <summary><c>double winDiv = 1.6f</c> (BattlePrizeCalculate.java:77): the float, widened.</summary>
    public const double WinDivisor = 1.6f;

    /// <summary><c>double looseDiv = 2.4f</c> (:78): the float, widened.</summary>
    public const double LoseDivisor = 2.4f;

    /// <summary>
    /// The crystals each entrant wins. <paramref name="entrants"/> are in the battle's own order (the reference iterates
    /// its players map; the port uses roster order). Every entrant is in the result, 0 included.
    /// </summary>
    public static IReadOnlyDictionary<string, int> Calculate(
        IReadOnlyList<PrizeEntrant> entrants, bool teamMode, int redScore, int blueScore, int fund)
    {
        ArgumentNullException.ThrowIfNull(entrants);
        var prizes = entrants.ToDictionary(e => e.PlayerId, _ => 0, StringComparer.Ordinal);
        if (entrants.Count == 0 || fund <= 0)
        {
            return prizes;
        }

        if (!teamMode)
        {
            // Stable, descending by score: List.Sort is not stable, OrderByDescending is.
            Share(entrants.OrderByDescending(e => e.Score).ToList(), fund, prizes);
            return prizes;
        }

        var red = entrants.Where(e => e.Team == Team.Red).ToList();
        var blue = entrants.Where(e => e.Team == Team.Blue).ToList();
        if (redScore != blueScore)
        {
            var win = (int)Math.Ceiling((float)fund / WinDivisor);
            var lose = (int)Math.Ceiling((float)fund / LoseDivisor);
            Share(redScore > blueScore ? red : blue, win, prizes);
            Share(redScore > blueScore ? blue : red, lose, prizes);
        }
        else
        {
            var half = (int)Math.Ceiling((float)fund / 2.0f);
            Share(red, half, prizes);
            Share(blue, half, prizes);
        }

        return prizes;
    }

    /// <summary><c>BattlePrizeCalculate.calc(users, fund)</c>, line for line.</summary>
    private static void Share(List<PrizeEntrant> users, int fund, Dictionary<string, int> prizes)
    {
        if (users.Count == 0)
        {
            return;
        }

        // Collections.max keeps the FIRST maximal element it meets.
        var first = users[0];
        foreach (var user in users)
        {
            if (user.Score > first.Score)
            {
                first = user;
            }
        }

        long top = first.Score;
        double sumSquare = 0.0;
        var countFirst = 0;
        foreach (var user in users)
        {
            long value = user.Score;
            if (value != top)
            {
                sumSquare += value * value;
                continue;
            }

            countFirst++;
        }

        sumSquare += top * top * countFirst * countFirst;
        var allSum = 0;
        foreach (var user in users)
        {
            if (user.Score == top)
            {
                continue;
            }

            var prize = (int)((double)(fund * (long)user.Score * user.Score) / sumSquare);
            prize = Math.Abs(prize);
            allSum += prize;
            prizes[user.PlayerId] = prize;
        }

        var delta = (fund - allSum) / countFirst;
        foreach (var user in users)
        {
            if (user.Score != top || ReferenceEquals(user, first))
            {
                continue;
            }

            prizes[user.PlayerId] = delta;
            allSum += delta;
        }

        prizes[first.PlayerId] = fund - allSum;
    }
}
