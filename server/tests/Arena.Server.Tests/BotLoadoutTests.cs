using Arena.Server.Bots;
using Arena.Server.Garage;
using Arena.Server.Players;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Equipment change between lives (bot plan phase 16, review gap G9): a dead bot whose gun fits the enemies it has seen
/// badly takes another its rank may buy — a gun that reaches them against long-range guns, a closer one against close
/// fighters — and nothing changes on a few sightings or a mixed field. (The hub's half — only while dead, only when the
/// battle allows equipment change, at most once a minute — is BotRulesParityTests'.)
/// </summary>
public sealed class BotLoadoutTests
{
    private static readonly GarageCatalog Catalog = new();
    private static readonly BotKnowledge Knowledge = BotKnowledge.Load(Catalog);

    private static BotRangeClass Range(string turret) => Knowledge.Turret(turret, 0).Range;

    private static void AssertRankLegal((string TurretId, int Modification) pick, int rank)
    {
        Assert.True(Catalog.TryGet(pick.TurretId, out var item));
        Assert.True(Progression.RankIndex(item.MinRankId(pick.Modification)) <= rank, $"{pick} is above rank {rank}");
        Assert.Equal(BotLoadoutPolicy.HighestModification(item, rank), pick.Modification);
    }

    [Fact]
    public void FacingLongRangeGuns_AMeleeBot_TakesAGunThatReachesThem()
    {
        var pick = BotLoadoutPolicy.Reconsider(Catalog, Knowledge, 30, "firebird", ["railgun", "shaft", "railgun", "smoky"], null, new Random(1));

        Assert.NotNull(pick);
        Assert.Contains(Range(pick.Value.TurretId), new[] { BotRangeClass.Medium, BotRangeClass.Long });
        AssertRankLegal(pick.Value, 30);
    }

    [Fact]
    public void FacingCloseFighters_ALongRangeBot_TakesACloserGun()
    {
        var pick = BotLoadoutPolicy.Reconsider(Catalog, Knowledge, 30, "railgun", ["firebird", "freeze", "isida", "twins"], null, new Random(2));

        Assert.NotNull(pick);
        Assert.Contains(Range(pick.Value.TurretId), new[] { BotRangeClass.Short, BotRangeClass.Medium });
        AssertRankLegal(pick.Value, 30);
    }

    [Fact]
    public void AFewSightings_OrAMixedField_ChangeNothing()
    {
        Assert.Null(BotLoadoutPolicy.Reconsider(Catalog, Knowledge, 30, "firebird", ["railgun", "shaft"], null, new Random(1)));
        Assert.Null(BotLoadoutPolicy.Reconsider(Catalog, Knowledge, 30, "firebird", ["railgun", "firebird", "smoky", "isida"], null, new Random(1)));
    }

    [Fact]
    public void TheServersTurretList_Bounds_TheChoice()
    {
        var pick = BotLoadoutPolicy.Reconsider(Catalog, Knowledge, 30, "firebird", ["railgun", "shaft", "railgun"], ["firebird", "smoky"], new Random(1));

        Assert.Equal("smoky", pick?.TurretId);
    }
}
