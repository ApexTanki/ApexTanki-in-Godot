namespace Arena.Server.Players;

/// <summary>
/// The rank-up reward of <c>/addscore</c> (docs/CHAT_COMMANDS_SPEC.md §3.4): a port of the reference's
/// <c>TanksServices.addScore</c> reward (server-main TanksServices.java:55-80, the payment at :73-76) and its table
/// <c>RankUtils.rankupRewards</c> (RankUtils.java:11-12). Pure and side-effect free.
/// <para>
/// The reference multiplies every score by <c>TanksServices.xpMultiplier</c> = 2 (TanksServices.java:25, :41-50). The owner
/// overrode it on 2026-09-24: <c>/addscore N</c> adds exactly N XP (docs/CHAT_COMMANDS_SPEC.md §3.4). There is therefore
/// no multiplier here — deliberately removed, not set to 1 (ASSUMPTION A9 records the decision).
/// </para>
/// <para>
/// The reference numbers its ranks 0.. in <c>RankUtils.rankEntities</c> order (<c>getNumberRank</c>, RankUtils.java:81-88):
/// Recruit 0 … Generalissimo 29, then one entry per Legend step, Legend N at 30 + (N − 1) (RankUtils.java:47-57). The
/// port's ladder is the owner's own (docs/RANKS.md, re-laid on 2026-10-15) and ends at a single Legend, so its rank
/// index 1..31 maps to 0..30 (<see cref="ReferenceRankNumber"/>) and there is no Legend above that.
/// </para>
/// </summary>
public static class ScoreRules
{
    /// <summary>
    /// <c>RankUtils.rankupRewards[0..30]</c> (RankUtils.java:11-12): the crystals paid on reaching reference rank number n.
    /// Every later entry of the reference array is <see cref="LegendRankUpReward"/>.
    /// </summary>
    public static IReadOnlyList<int> RankUpRewards { get; } =
    [
        0, 10, 40, 120, 230, 420, 740, 950, 1400, 2000, 2500, 3100, 3900, 4600, 5600,
        6600, 7900, 8900, 10000, 12000, 14000, 16000, 17000, 20000, 22000, 24000, 28000, 31000, 34000, 37000, 40000,
    ];

    /// <summary>
    /// The reward of every reference rank number from 30 (Legend 1) on: the array's tail is all 40000, and
    /// <c>Math.min(newRank, rankupRewards.length - 1)</c> keeps any higher number on its last entry (TanksServices.java:74).
    /// </summary>
    public const int LegendRankUpReward = 40_000;

    /// <summary>
    /// The reference rank number (<c>getNumberRank(getRankByScore(x))</c>, RankUtils.java:81-105) of total XP
    /// <paramref name="totalXp"/>: rank index − 1, so 0 (Recruit) … 30 (Legend, the top rank).
    /// </summary>
    public static int ReferenceRankNumber(int totalXp)
        => Progression.RankIndexForTotalXp(totalXp) - 1;

    /// <summary><c>rankupRewards[Math.min(n, length - 1)]</c> (TanksServices.java:74-75); 0 for a negative number.</summary>
    public static int RewardForRankNumber(int n)
    {
        if (n < 0)
        {
            return 0;
        }

        return n < RankUpRewards.Count ? RankUpRewards[n] : LegendRankUpReward;
    }

    /// <summary>
    /// The crystals a change of total XP from <paramref name="oldTotalXp"/> to <paramref name="newTotalXp"/> pays: the
    /// FINAL rank's reward when the reference rank number rose (<c>if (newRank &gt; oldRank)</c>, TanksServices.java:73-76 —
    /// only one reward even when several ranks are skipped), else 0. A fall pays nothing and takes nothing back.
    /// </summary>
    public static int RankUpReward(int oldTotalXp, int newTotalXp)
    {
        var before = ReferenceRankNumber(oldTotalXp);
        var after = ReferenceRankNumber(newTotalXp);
        return after > before ? RewardForRankNumber(after) : 0;
    }
}
