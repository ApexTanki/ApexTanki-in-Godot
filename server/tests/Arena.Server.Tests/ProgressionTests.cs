using Arena.Server.Players;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>docs/RANKS.md §1–§2: the 31-threshold ladder (Legend is the top rank), rank ids and profile building.</summary>
public sealed class ProgressionTests
{
    /// <summary>The ladder as written in RANKS.md §1 (literal, so the production tables are checked against the spec).</summary>
    private static readonly (int Index, string Id, string Name, int Threshold)[] Ladder =
    [
        (1, "recruit", "Recruit", 0),
        (2, "private", "Private", 100),
        (3, "gefreiter", "Gefreiter", 500),
        (4, "corporal", "Corporal", 1_500),
        (5, "master_corporal", "Master Corporal", 3_700),
        (6, "sergeant", "Sergeant", 7_100),
        (7, "staff_sergeant", "Staff Sergeant", 12_300),
        (8, "master_sergeant", "Master Sergeant", 20_000),
        (9, "first_sergeant", "First Sergeant", 29_000),
        (10, "sergeant_major", "Sergeant-Major", 41_000),
        (11, "warrant_officer_1", "Warrant Officer 1", 57_000),
        (12, "warrant_officer_2", "Warrant Officer 2", 76_000),
        (13, "warrant_officer_3", "Warrant Officer 3", 98_000),
        (14, "warrant_officer_4", "Warrant Officer 4", 125_000),
        (15, "warrant_officer_5", "Warrant Officer 5", 156_000),
        (16, "third_lieutenant", "Third Lieutenant", 192_000),
        (17, "second_lieutenant", "Second Lieutenant", 233_000),
        (18, "first_lieutenant", "First Lieutenant", 280_000),
        (19, "captain", "Captain", 332_000),
        (20, "major", "Major", 390_000),
        (21, "lieutenant_colonel", "Lieutenant Colonel", 455_000),
        (22, "colonel", "Colonel", 527_000),
        (23, "brigadier", "Brigadier", 606_000),
        (24, "major_general", "Major General", 692_000),
        (25, "lieutenant_general", "Lieutenant General", 787_000),
        (26, "general", "General", 889_000),
        (27, "marshal", "Marshal", 1_000_000),
        (28, "field_marshal", "Field Marshal", 1_122_000),
        (29, "commander", "Commander", 1_255_000),
        (30, "generalissimo", "Generalissimo", 1_400_000),
        (31, "legend", "Legend", 1_600_000),
    ];

    public static TheoryData<int, string, string, int> LadderRows
    {
        get
        {
            var data = new TheoryData<int, string, string, int>();
            foreach (var (index, id, name, threshold) in Ladder)
            {
                data.Add(index, id, name, threshold);
            }

            return data;
        }
    }

    // ── constants / tables ───────────────────────────────────────────────────────

    [Fact]
    public void Constants_MatchTheSpec()
    {
        Assert.Equal(31, Progression.RankCount);
        Assert.Equal(0, Progression.StartingTotalXp);
        Assert.Equal(5000, Progression.StartingCrystals);
        Assert.Equal(0, Progression.StartingStars);
        Assert.Equal(1_600_000, Progression.LegendThreshold);
    }

    [Fact]
    public void RankIdsAndThresholds_AreThe31LadderRowsInOrder()
    {
        Assert.Equal(Ladder.Select(r => r.Id).ToArray(), Progression.RankIds.ToArray());
        Assert.Equal(Ladder.Select(r => r.Threshold).ToArray(), Progression.Thresholds.ToArray());
        Assert.Equal(31, Progression.RankIds.Count);
        Assert.Equal(31, Progression.Thresholds.Count);
        Assert.DoesNotContain("lieutenant", Progression.RankIds);

        for (var i = 1; i < Progression.Thresholds.Count; i++)
        {
            Assert.True(Progression.Thresholds[i] > Progression.Thresholds[i - 1], $"threshold {i} must rise");
        }
    }

    [Theory]
    [MemberData(nameof(LadderRows))]
    public void RankIds_AreLowercaseAsciiKeys(int index, string id, string name, int threshold)
    {
        // The client builds "RANK_" + id.to_upper() and "rank_<id>.svg" from this value.
        _ = index;
        _ = name;
        _ = threshold;
        Assert.Matches("^[a-z][a-z0-9_]*$", id);
    }

    // ── total xp → rank ──────────────────────────────────────────────────────────

    [Theory]
    [MemberData(nameof(LadderRows))]
    public void RankIndexForTotalXp_SwitchesExactlyAtEveryThreshold(int index, string id, string name, int threshold)
    {
        _ = name;
        Assert.Equal(index, Progression.RankIndexForTotalXp(threshold));
        Assert.Equal(id, Progression.RankIdForTotalXp(threshold));
        Assert.Equal(threshold, Progression.ThresholdForRank(id));

        if (index > 1)
        {
            Assert.Equal(index - 1, Progression.RankIndexForTotalXp(threshold - 1));
            Assert.Equal(Ladder[index - 2].Id, Progression.RankIdForTotalXp(threshold - 1));
        }
    }

    [Theory]
    [InlineData(0, 1)]
    [InlineData(-1, 1)]
    [InlineData(int.MinValue, 1)]
    [InlineData(99, 1)]
    [InlineData(100, 2)]
    [InlineData(2_750, 4)]
    [InlineData(1_399_999, 29)]
    [InlineData(1_400_000, 30)]
    [InlineData(1_599_999, 30)]
    [InlineData(1_600_000, 31)]
    [InlineData(2_600_000, 31)]
    [InlineData(int.MaxValue, 31)]
    public void RankIndexForTotalXp_IsBetween1And31(int totalXp, int expectedIndex)
    {
        Assert.Equal(expectedIndex, Progression.RankIndexForTotalXp(totalXp));
    }

    [Theory]
    [InlineData(0, "recruit", "Recruit", 0)]
    [InlineData(1_599_999, "generalissimo", "Generalissimo", 0)]
    [InlineData(1_600_000, "legend", "Legend", 1)]
    [InlineData(2_200_000, "legend", "Legend", 1)]    // Legend is the top rank: no Legend 2, Legend 3, …
    [InlineData(4_000_000, "legend", "Legend", 1)]
    [InlineData(int.MaxValue, "legend", "Legend", 1)]
    public void RankForTotalXp_LegendIsTheTopRank_NeverNumbered(int totalXp, string expectedId, string expectedName, int expectedLegendLevel)
    {
        var rank = Progression.RankForTotalXp(totalXp);

        Assert.Equal(expectedId, rank.Id);
        Assert.Equal(expectedName, rank.Name);
        Assert.Equal(expectedLegendLevel, rank.LegendLevel);
    }

    // ── rank ids ─────────────────────────────────────────────────────────────────

    [Theory]
    [MemberData(nameof(LadderRows))]
    public void RankIndexAndRankNameForId_FollowTheLadder(int index, string id, string name, int threshold)
    {
        _ = threshold;
        Assert.Equal(index, Progression.RankIndex(id));
        Assert.Equal(name, Progression.RankNameForId(id));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("lieutenant")]
    [InlineData("admiral")]
    public void RankIndex_UnknownOrMissingId_IsRecruit(string? id)
    {
        Assert.Equal(1, Progression.RankIndex(id));
        Assert.Equal("Recruit", Progression.RankNameForId(id));
        Assert.Equal(0, Progression.ThresholdForRank(id));
    }

    [Fact]
    public void RankIndex_IsCaseInsensitive()
    {
        Assert.Equal(19, Progression.RankIndex("Captain"));
        Assert.Equal(31, Progression.RankIndex("LEGEND"));
    }

    // ── MeetsRank ────────────────────────────────────────────────────────────────

    [Fact]
    public void MeetsRank_IsTrueAtTheThresholdAndFalseOneXpBelow_ForEveryRank()
    {
        foreach (var (index, id, _, threshold) in Ladder)
        {
            Assert.True(Progression.MeetsRank(threshold, id), $"{id} must be met at {threshold}");
            Assert.True(Progression.MeetsRank(int.MaxValue, id), $"{id} must be met by a top Legend");
            if (index > 1)
            {
                Assert.False(Progression.MeetsRank(threshold - 1, id), $"{id} must not be met at {threshold - 1}");
            }
        }
    }

    [Fact]
    public void MeetsRank_FollowsTheLadderOrdering_ForEveryPair()
    {
        foreach (var player in Ladder)
        {
            foreach (var required in Ladder)
            {
                var expected = player.Index >= required.Index;
                Assert.Equal(expected, Progression.MeetsRank(player.Threshold, required.Id));
            }
        }
    }

    [Theory]
    [InlineData(0, null)]
    [InlineData(0, "")]
    [InlineData(0, "lieutenant")]
    [InlineData(-10, "recruit")]
    public void MeetsRank_UnknownOrMissingRequirement_IsRecruit_AndAlwaysMet(int totalXp, string? requiredRankId)
    {
        Assert.True(Progression.MeetsRank(totalXp, requiredRankId));
    }

    // ── AddXp ────────────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(0, 1, 1)]
    [InlineData(0, 100, 100)]
    [InlineData(50, 60, 110)]
    [InlineData(1_599_999, 1, 1_600_000)]
    [InlineData(10, 0, 10)]
    [InlineData(10, -50, 10)]
    [InlineData(-20, 5, 5)]
    [InlineData(-20, -5, 0)]
    public void AddXp_AddsPositiveAmountsOnly_AndNeverGoesBelowZero(int totalXp, int amount, int expected)
    {
        Assert.Equal(expected, Progression.AddXp(totalXp, amount));
    }

    [Fact]
    public void AddXp_SaturatesInsteadOfOverflowing()
    {
        Assert.Equal(int.MaxValue, Progression.AddXp(int.MaxValue, 1));
        Assert.Equal(int.MaxValue, Progression.AddXp(int.MaxValue - 5, int.MaxValue));
    }

    // ── BuildProfile ─────────────────────────────────────────────────────────────

    [Fact]
    public void BuildProfile_ForANewPlayer_MatchesTheStartingDefaults()
    {
        var created = new DateTime(2026, 9, 12, 16, 48, 50, DateTimeKind.Utc);

        var profile = Progression.BuildProfile(
            "6f1c0000-0000-0000-0000-000000000001",
            "Nika",
            Progression.StartingTotalXp,
            Progression.StartingCrystals,
            Progression.StartingStars,
            created);

        Assert.Equal("6f1c0000-0000-0000-0000-000000000001", profile.Id);
        Assert.Equal("Nika", profile.Username);
        Assert.Equal(1, profile.Level);
        Assert.Equal(0, profile.Xp);
        Assert.Equal(100, profile.XpForNextLevel);
        Assert.Equal(0, profile.TotalXp);
        Assert.Equal("recruit", profile.Rank.Id);
        Assert.Equal("Recruit", profile.Rank.Name);
        Assert.Equal(0, profile.Rank.LegendLevel);
        Assert.Equal(Progression.StartingCrystals, profile.Crystals); // 5000 since the garage (GARAGE_SPEC.md)
        Assert.Equal(0, profile.Stars);
        Assert.Equal(created, profile.CreatedAtUtc);
        Assert.Equal(DateTimeKind.Utc, profile.CreatedAtUtc.Kind);
    }

    [Theory]
    [MemberData(nameof(LadderRows))]
    public void BuildProfile_AtEveryThreshold_StartsTheRankWithZeroXp(int index, string id, string name, int threshold)
    {
        var profile = Progression.BuildProfile("id", "user", threshold, 1, 2, DateTime.UnixEpoch);

        Assert.Equal(index, profile.Level);
        Assert.Equal(0, profile.Xp);
        Assert.Equal(threshold, profile.TotalXp);
        Assert.Equal(id, profile.Rank.Id);
        Assert.Equal(name, profile.Rank.Name);
        Assert.Equal(index == 31 ? 1 : 0, profile.Rank.LegendLevel);

        // Legend is the top rank: there is no next rank, so the width is 0.
        var expectedWidth = index < 31 ? Ladder[index].Threshold - threshold : 0;
        Assert.Equal(expectedWidth, profile.XpForNextLevel);

        if (index > 1)
        {
            // One xp below: the previous rank, one short of its full width.
            var below = Progression.BuildProfile("id", "user", threshold - 1, 1, 2, DateTime.UnixEpoch);
            Assert.Equal(index - 1, below.Level);
            Assert.Equal(Ladder[index - 2].Id, below.Rank.Id);
            Assert.Equal(below.XpForNextLevel - 1, below.Xp);
            Assert.Equal(threshold - 1, below.TotalXp);
        }
    }

    [Fact]
    public void BuildProfile_InsideARank_ReportsXpFromTheRankThreshold()
    {
        // The RANKS.md §3 sample profile: corporal at 2 750 total.
        var profile = Progression.BuildProfile("id", "user", 2_750, 5, 2, DateTime.UnixEpoch);

        Assert.Equal(4, profile.Level);
        Assert.Equal(1_250, profile.Xp);
        Assert.Equal(2_200, profile.XpForNextLevel);
        Assert.Equal(2_750, profile.TotalXp);
        Assert.Equal("corporal", profile.Rank.Id);
        Assert.Equal("Corporal", profile.Rank.Name);
        Assert.Equal(0, profile.Rank.LegendLevel);
        Assert.Equal(5, profile.Crystals);
        Assert.Equal(2, profile.Stars);
    }

    [Fact]
    public void BuildProfile_AtGeneralissimo_CountsTowardsLegend()
    {
        var profile = Progression.BuildProfile("id", "user", 1_450_000, 0, 0, DateTime.UnixEpoch);

        Assert.Equal(30, profile.Level);
        Assert.Equal(50_000, profile.Xp);
        Assert.Equal(200_000, profile.XpForNextLevel);
        Assert.Equal("generalissimo", profile.Rank.Id);
        Assert.Equal(0, profile.Rank.LegendLevel);
    }

    [Theory]
    [InlineData(1_600_000)]
    [InlineData(1_600_001)]
    [InlineData(2_250_000)]
    [InlineData(5_000_000)]
    [InlineData(int.MaxValue)]
    public void BuildProfile_AtLegend_IsTheTopRank_WithNoNextRankAndNoNumberedLegends(int totalXp)
    {
        var profile = Progression.BuildProfile("id", "user", totalXp, 0, 0, DateTime.UnixEpoch);

        Assert.Equal(31, profile.Level);
        Assert.Equal(0, profile.Xp);
        Assert.Equal(0, profile.XpForNextLevel);
        Assert.Equal(totalXp, profile.TotalXp);
        Assert.Equal("legend", profile.Rank.Id);
        Assert.Equal("Legend", profile.Rank.Name);
        Assert.Equal(1, profile.Rank.LegendLevel);
    }

    [Fact]
    public void BuildProfile_GuardsCorruptedStoredValues()
    {
        var unspecifiedKind = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Unspecified);

        var profile = Progression.BuildProfile("id", "user", totalXp: -999, crystals: -4, stars: -1, unspecifiedKind);

        Assert.Equal(1, profile.Level);
        Assert.Equal(0, profile.Xp);
        Assert.Equal(100, profile.XpForNextLevel);
        Assert.Equal(0, profile.TotalXp);
        Assert.Equal("recruit", profile.Rank.Id);
        Assert.Equal(0, profile.Rank.LegendLevel);
        Assert.Equal(0, profile.Crystals);
        Assert.Equal(0, profile.Stars);
        Assert.Equal(DateTimeKind.Utc, profile.CreatedAtUtc.Kind);
    }

    [Fact]
    public void BuildProfile_XpNeverReachesXpForNextLevel_BelowTheTopRank()
    {
        foreach (var total in new[] { 0, 99, 100, 2_750, 1_399_999, 1_400_000, 1_599_999 })
        {
            var profile = Progression.BuildProfile("id", "user", total, 0, 0, DateTime.UnixEpoch);
            Assert.InRange(profile.Xp, 0, profile.XpForNextLevel - 1);
            Assert.InRange(profile.Level, 1, 30);
        }
    }
}
