using Arena.Server.Battles;
using Arena.Server.Options;
using Arena.Server.Players;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The arithmetic of the 2015 experience ruleset (docs/EXPERIENCE_2015.md §2-§5, <see cref="ExperienceRules"/>): the worked
/// examples of the document, every split adding up to its pot, deterministic ties, rounding, the Premium bonus and the
/// ranks crossed by one award.
/// </summary>
public sealed class ExperienceRulesTests
{
    private static readonly ExperienceOptions Rules = new();

    // ── worked examples (docs/EXPERIENCE_2015.md §5) ─────────────────────────────────────────────────────────────

    [Fact]
    public void Example1_ADeathmatchKillIsTenToTheKiller_WhoeverElseHit()
    {
        var shares = ExperienceRules.KillShares(false, "a", [new("a", 100), new("b", 900)], false, Rules);
        Same([new PointShare("a", 10)], shares);
    }

    [Fact]
    public void Example2_ALoneTeamKillIsTen()
        => Same([new PointShare("a", 10)], ExperienceRules.KillShares(true, "a", [new("a", 420)], false, Rules));

    [Fact]
    public void Example3_ASharedKillSplitsFifteenByDamage_WhoeverFiredLast()
    {
        var shares = ExperienceRules.KillShares(true, "b", [new("a", 600), new("b", 400)], false, Rules);
        Same([new PointShare("a", 9), new PointShare("b", 6)], shares);
    }

    [Fact]
    public void Example4_ALeftoverPointGoesToTheLargestFraction_TiesToTheMoreDamage()
    {
        // 7.5 / 4.5 / 3 → floors 7 / 4 / 3, one point left, a tie of .5 and .5: the 500 gets it.
        var shares = ExperienceRules.KillShares(true, "c", [new("c", 200), new("b", 300), new("a", 500)], false, Rules);
        Same([new PointShare("a", 8), new PointShare("b", 4), new PointShare("c", 3)], shares);
    }

    [Fact]
    public void Example5_DamageOutsideTheWindowIsNotPassedIn_SoTheKillIsALoneOne()
        => Same([new PointShare("b", 10)], ExperienceRules.KillShares(true, "b", [new("b", 50)], false, Rules));

    [Theory]
    [InlineData(5, 10, 15, 25)] // example 6: 5 v 5, W = 50, a solo run = W
    [InlineData(1, 2, 3, 5)]
    [InlineData(15, 30, 45, 75)]
    public void Example6_ASoloFlagRunIsTheFullWipe(int enemies, int take, int carry, int delivery)
    {
        Assert.Equal(10 * enemies, ExperienceRules.CtfFullWipe(enemies, Rules));
        Assert.Equal(take, ExperienceRules.CtfTakePoints(enemies, Rules));
        Same([carry], ExperienceRules.CtfCarryShares(enemies, 1, Rules));
        Assert.Equal(delivery, ExperienceRules.CtfDeliveryPoints(enemies, Rules));
        Assert.Equal(10 * enemies, take + carry + delivery);
    }

    [Fact]
    public void Example7_TwoCarriersSplitFifteen_TheFirstTakingTheLeftover()
        => Same([8, 7], ExperienceRules.CtfCarryShares(5, 2, Rules));

    [Theory]
    [InlineData(30.0, 13)] // example 8: halfway, 0.5 × 50 × 0.5 = 12.5 → 13
    [InlineData(0.0, 25)]  // at the stand the carrier ran for
    [InlineData(60.0, 0)]  // at its own stand
    [InlineData(90.0, 0)]  // beyond it: clamped
    public void Example8_AReturnIsHalfTheWipeScaledByHowCloseTheFlagWasToBeingCaptured(double distance, int points)
        => Assert.Equal(points, ExperienceRules.CtfReturnPoints(5, distance, 60.0, Rules));

    [Fact]
    public void Example8_AReturnPaysNothing_WhenReturnsAreSwitchedOff()
        => Assert.Equal(0, ExperienceRules.CtfReturnPoints(5, 0.0, 60.0, new ExperienceOptions { CtfReturn = CtfReturnScoring.None }));

    [Fact]
    public void Example9_ACaptureSharesTheEnemyTeamSize_EarlierArrivalsFirst()
    {
        Same([2, 2, 1, 1], ExperienceRules.CpShares(6, 4));
        Same([3], ExperienceRules.CpShares(3, 1));
        Same([0, 0], ExperienceRules.CpShares(0, 2));
        Assert.Empty(ExperienceRules.CpShares(5, 0));
    }

    [Fact]
    public void Example10_HealingPaysWholePoints_TheRestDropped()
    {
        // 7.5 s of healing = 15 ticks of 0.34 = 5.1 → 5.
        Assert.Equal(5, ExperienceRules.HealPoints(15 * 34));
        Assert.Equal(0, ExperienceRules.HealPoints(99));
        Assert.Equal(0, ExperienceRules.HealPoints(0));
    }

    [Fact]
    public void Example11_ThePremiumBonusCarriesItsFraction()
    {
        var (first, rest) = ExperienceRules.PremiumBonus(15, 0, 50);
        Assert.Equal((7, 50), (first, rest));
        var (second, after) = ExperienceRules.PremiumBonus(5, rest, 50);
        Assert.Equal((3, 0), (second, after));
        Assert.Equal(10, first + second); // 50 % of 20
        Assert.Equal((0, 40), ExperienceRules.PremiumBonus(10, 40, 0)); // no Premium: nothing, the fraction kept
    }

    [Fact]
    public void Example13_ARankBoundaryIsCrossedExactlyAtTheThreshold()
    {
        Same([4], ExperienceRules.RanksCrossed(1_490, 1_505)); // Gefreiter → Corporal
        Assert.Equal(120, ScoreRules.RankUpReward(1_490, 1_505));
        Assert.Empty(ExperienceRules.RanksCrossed(1_400, 1_499));
        Same([4], ExperienceRules.RanksCrossed(1_499, 1_500));
    }

    [Fact]
    public void Example14_OneAwardCanCrossSeveralRanks_TheRewardIsTheFinalRanks()
    {
        Same([2, 3, 4], ExperienceRules.RanksCrossed(0, 1_600));
        Assert.Equal(120, ScoreRules.RankUpReward(0, 1_600));
    }

    [Fact]
    public void Example15_LegendIsReachedAt1600000_WithItsReward()
    {
        Same([31], ExperienceRules.RanksCrossed(1_599_990, 1_600_005));
        Assert.Equal(40_000, ScoreRules.RankUpReward(1_599_990, 1_600_005));
        Assert.Empty(ExperienceRules.RanksCrossed(1_600_000, int.MaxValue)); // no Legend 2
    }

    // ── kill shares ──────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void AFlagCarrierIsTwenty_AloneOrShared()
    {
        Same([new PointShare("a", 20)], ExperienceRules.KillShares(true, "a", [new("a", 300)], true, Rules));
        var shared = ExperienceRules.KillShares(true, "a", [new("a", 300), new("b", 100)], true, Rules);
        Same([new PointShare("a", 15), new PointShare("b", 5)], shared);
    }

    [Fact]
    public void AKillWithNoRecordedDamageStillPaysTheKiller_AndNoKillerPaysNobody()
    {
        Same([new PointShare("a", 10)], ExperienceRules.KillShares(true, "a", [], false, Rules));
        Assert.Empty(ExperienceRules.KillShares(true, null, [new("a", 10)], false, Rules));
        Assert.Empty(ExperienceRules.KillShares(false, "", [], false, Rules));
    }

    [Fact]
    public void ATiedSharedKillFavoursTheKiller_ThenThePlayerId()
    {
        // 7.5 / 7.5: one point left, equal damage: the killer takes it.
        Same([new PointShare("z", 8), new PointShare("a", 7)],
            ExperienceRules.KillShares(true, "z", [new("a", 100), new("z", 100)], false, Rules));
        // Three equal shares, killer "m": 5 each, nothing left over.
        Assert.Equal(15, ExperienceRules.KillShares(true, "m", [new("a", 1), new("m", 1), new("z", 1)], false, Rules)
            .Sum(s => s.Points));
    }

    [Fact]
    public void TheSoloTeamKillValueIsConfigurable_TheEnglishWikisReadingIsFifteen()
    {
        var english = new ExperienceOptions { TeamSoloKillPoints = 15 };
        Same([new PointShare("a", 15)], ExperienceRules.KillShares(true, "a", [new("a", 100)], false, english));
    }

    [Fact]
    public void ManySmallContributorsStillShareExactlyTheFifteen_AndAZeroShareIsLeftOut()
    {
        var contributors = Enumerable.Range(0, 20).Select(i => new KillContribution("p" + i, 1.0 + i)).ToList();
        var shares = ExperienceRules.KillShares(true, "p0", contributors, false, Rules);
        Assert.Equal(15, shares.Sum(s => s.Points));
        Assert.All(shares, s => Assert.True(s.Points > 0));
    }

    // ── largest remainder ───────────────────────────────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(15, new[] { 1.0, 1.0, 1.0, 1.0 }, new[] { 4, 4, 4, 3 })]
    [InlineData(10, new[] { 0.0, 0.0 }, new[] { 5, 5 })]
    [InlineData(7, new[] { 3.0 }, new[] { 7 })]
    [InlineData(0, new[] { 1.0, 2.0 }, new[] { 0, 0 })]
    [InlineData(5, new[] { -1.0, double.NaN, 1.0 }, new[] { 0, 0, 5 })]
    public void LargestRemainder_AlwaysAddsUpToThePot(int total, double[] weights, int[] expected)
    {
        var parts = ExperienceRules.LargestRemainder(total, weights);
        Assert.Equal(expected, parts);
        Assert.Equal(Math.Max(0, total), parts.Sum());
    }

    [Fact]
    public void LargestRemainder_AddsUpForEveryPotAndRandomWeights()
    {
        var random = new Random(2015);
        for (var run = 0; run < 500; run++)
        {
            var count = random.Next(1, 12);
            var weights = Enumerable.Range(0, count).Select(_ => random.NextDouble() * 1000).ToArray();
            var total = random.Next(0, 200);
            Assert.Equal(total, ExperienceRules.LargestRemainder(total, weights).Sum());
        }
    }

    [Theory]
    [InlineData(12.5, 13)]
    [InlineData(12.49, 12)]
    [InlineData(-3.0, 0)]
    [InlineData(double.NaN, 0)]
    [InlineData(double.PositiveInfinity, 0)]
    public void RoundPoints_IsHalfUp_NeverNegative(double value, int expected)
        => Assert.Equal(expected, ExperienceRules.RoundPoints(value));

    [Fact]
    public void ThePremiumBonusIsNothingWithoutPoints_AndSaturates()
    {
        Assert.Equal((0, 30), ExperienceRules.PremiumBonus(0, 30, 50));
        Assert.Equal((int.MaxValue / 2, 50), ExperienceRules.PremiumBonus(int.MaxValue, 0, 50));
        Assert.Equal((15, 0), ExperienceRules.PremiumBonus(10, 0, 150)); // Premium 50 % + a 100 % pass
    }

    /// <summary>Element-wise: an <see cref="System.Collections.Immutable.ImmutableArray{T}"/> compares by reference.</summary>
    private static void Same<T>(T[] expected, IEnumerable<T> actual) => Assert.Equal(expected, actual.ToArray());

    [Fact]
    public void TheDefaultsAreThe2015Ruleset()
    {
        Assert.Equal("TO-2015-12-31", ExperienceOptions.Ruleset);
        Assert.Equal(10, Rules.DmKillPoints);
        Assert.Equal(10, Rules.TeamSoloKillPoints);
        Assert.Equal(15, Rules.SharedKillPoints);
        Assert.Equal(20, Rules.FlagCarrierKillPoints);
        Assert.Equal(10_000, Rules.SharedKillWindowMs);
        Assert.Equal(34, Rules.HealCentiPointsPerTick);
        Assert.Equal(5, Rules.SelfDestructScorePenalty);
        Assert.Equal(50, Rules.PremiumXpPercent);
        Assert.True(Rules.BotsGiveXp);
    }
}
