using Arena.Server.Players;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/CHAT_COMMANDS_SPEC.md §3.4: the reference's rank-up reward (TanksServices.java:55-80, the payment at :73-76) and
/// its table <c>RankUtils.rankupRewards</c> (RankUtils.java:11-12), over the reference's rank numbering (Recruit 0 …
/// Generalissimo 29, Legend 30, RankUtils.java:15-58, :81-88) — the port's ladder ends at that single Legend (no Legend 2,
/// Legend 3, …). There is no XP multiplier to test: the owner removed it (A9).
/// </summary>
public sealed class ScoreRulesTests
{
    [Fact]
    public void RankUpRewards_AreTheReferenceTable()
    {
        int[] reference =
        [
            0, 10, 40, 120, 230, 420, 740, 950, 1400, 2000, 2500, 3100, 3900, 4600, 5600,
            6600, 7900, 8900, 10000, 12000, 14000, 16000, 17000, 20000, 22000, 24000, 28000, 31000, 34000, 37000, 40000,
        ];

        Assert.Equal(reference, ScoreRules.RankUpRewards);
        Assert.Equal(Progression.RankCount, ScoreRules.RankUpRewards.Count);
        Assert.Equal(40_000, ScoreRules.LegendRankUpReward);
    }

    [Theory]
    [InlineData(-1, 0)]
    [InlineData(0, 0)]
    [InlineData(1, 10)]
    [InlineData(29, 37000)]
    [InlineData(30, 40000)]
    [InlineData(31, 40000)]
    [InlineData(10759, 40000)]
    public void RewardForRankNumber_ReadsTheTable_AndEveryLegendIs40000(int number, int expected)
        => Assert.Equal(expected, ScoreRules.RewardForRankNumber(number));

    [Theory]
    [InlineData(0, 0)]              // Recruit
    [InlineData(99, 0)]
    [InlineData(100, 1)]            // Private
    [InlineData(1_399_999, 28)]     // Commander
    [InlineData(1_400_000, 29)]     // Generalissimo
    [InlineData(1_599_999, 29)]
    [InlineData(1_600_000, 30)]     // Legend, the top rank
    [InlineData(2_200_000, 30)]     // no Legend 2
    [InlineData(int.MaxValue, 30)]
    public void ReferenceRankNumber_FollowsTheReferenceLadder(int totalXp, int expected)
        => Assert.Equal(expected, ScoreRules.ReferenceRankNumber(totalXp));

    [Fact]
    public void RankUpReward_IsPaidOnARise_OnlyForTheFinalRank()
    {
        Assert.Equal(10, ScoreRules.RankUpReward(0, 100));              // Recruit → Private
        Assert.Equal(0, ScoreRules.RankUpReward(0, 50));                // no rank change
        Assert.Equal(40, ScoreRules.RankUpReward(100, 500));            // Private → Gefreiter
        Assert.Equal(120, ScoreRules.RankUpReward(0, 1_500));           // two ranks skipped: Corporal's reward only
        Assert.Equal(40_000, ScoreRules.RankUpReward(0, 1_600_000));    // straight to Legend: one reward
        Assert.Equal(40_000, ScoreRules.RankUpReward(1_599_999, 1_600_000)); // Generalissimo → Legend
        Assert.Equal(40_000, ScoreRules.RankUpReward(0, int.MaxValue));
    }

    [Theory]
    [InlineData(100, 0)]            // a fall
    [InlineData(2_200_000, 1_599_999)]
    [InlineData(100, 400)]          // the same rank
    [InlineData(1_600_000, 2_200_000)]  // already Legend: no higher rank to climb
    [InlineData(500, 500)]
    public void RankUpReward_IsZeroForAFallOrTheSameRank(int before, int after)
        => Assert.Equal(0, ScoreRules.RankUpReward(before, after));
}
