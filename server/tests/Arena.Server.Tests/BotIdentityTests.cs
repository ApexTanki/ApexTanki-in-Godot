using Arena.Contracts.Battles;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// A bot's identity (owner decisions of 2026-10-01): a visible [BOT] name, a rank, a believable ping, a paint no other
/// bot of the battle wears, a rank-legal hull and turret at the highest modification the rank allows, and a skill that
/// grows with the rank.
/// </summary>
public sealed class BotIdentityTests
{
    private static readonly GarageCatalog Catalog = new();

    [Fact]
    public void Names_CarryThePrefix_AndAreUniqueInABattle()
    {
        var rng = new Random(7);
        var taken = new HashSet<string>(StringComparer.Ordinal);
        for (var i = 0; i < 60; i++)
        {
            var name = BotNames.Pick("[BOT] ", taken, rng);
            Assert.StartsWith("[BOT] ", name);
            Assert.True(taken.Add(name), $"{name} was handed out twice");
        }
    }

    [Theory]
    [InlineData(new[] { 5, 9, 30 }, 1, 31, 6, 12)] // median 9, ±3
    [InlineData(new[] { 2 }, 1, 31, 1, 5)]         // never below the lowest rank
    [InlineData(new[] { 20 }, 1, 18, 17, 18)]      // clamped to the battle's range
    [InlineData(new int[0], 1, 31, 8, 16)]         // nobody inside: the idle band
    [InlineData(new int[0], 20, 31, 20, 20)]       // the idle band clamped into the battle's range
    public void Rank_FollowsTheHumansInside_ElseTheIdleBand(int[] humans, int min, int max, int low, int high)
    {
        var rng = new Random(3);
        for (var i = 0; i < 50; i++)
        {
            var rank = BotRankPolicy.Choose(humans, min, max, idleMin: 8, idleMax: 16, rng);
            Assert.InRange(rank, low, high);
        }
    }

    [Theory]
    [InlineData(1)]
    [InlineData(6)]
    [InlineData(12)]
    [InlineData(31)]
    public void Loadouts_AreLegalForTheRank_AtTheHighestModificationItAllows(int rank)
    {
        var rng = new Random(rank);
        var used = new HashSet<string>(StringComparer.Ordinal);
        // As many bots as the rank has paints to tell them apart (at most 10): once every paint the rank allows is worn, the policy
        // hands one out again by design. The count comes from the catalog, because paints come and go (purple, carbon and cobalt
        // retired on 2026-10-06; nordic retired and holiday added on 2026-10-15).
        var openPaints = Catalog.ByCategory(GarageCategories.Paint)
            .Count(paint => paint.Purchasable && Progression.RankIndex(paint.MinRankId(0)) <= rank);
        Assert.True(openPaints >= 2, $"only {openPaints} paint(s) open at rank {rank}");
        for (var i = 0; i < Math.Min(10, openPaints); i++)
        {
            var choice = BotLoadoutPolicy.Choose(Catalog, rank, used, turretPool: null, rng);
            AssertLegal(choice.TurretId, choice.TurretModification, rank);
            AssertLegal(choice.HullId, choice.HullModification, rank);
            Assert.True(Catalog.TryGet(choice.PaintId, out var paint), choice.PaintId);
            Assert.Equal(GarageCategories.Paint, paint.Category);
            Assert.True(paint.Purchasable, $"{choice.PaintId} is not sold (a paint the garage never sells is never handed out)");
            Assert.True(Progression.RankIndex(paint.MinRankId(0)) <= rank, $"{choice.PaintId} needs a higher rank");
            Assert.True(used.Add(choice.PaintId), $"{choice.PaintId} was handed out twice");
            Catalog.TryGet(choice.HullId, out var hull);
            Assert.Equal(hull.Modifications[choice.HullModification].Stats["armor"], choice.MaxHealth);
        }
    }

    [Fact]
    public void AConfiguredTurretList_RestrictsTheChoice()
    {
        var rng = new Random(1);
        for (var i = 0; i < 20; i++)
            Assert.Equal("railgun", BotLoadoutPolicy.Choose(Catalog, 31, new HashSet<string>(), ["railgun"], rng).TurretId);
    }

    [Fact]
    public void Skill_GrowsWithRank_AndTheServerScaleCapsIt()
    {
        var tuning = new BotTuning();
        var recruit = BotRankProfile.SkillFor(1, 1.0, tuning);
        var marshal = BotRankProfile.SkillFor(31, 1.0, tuning);
        var capped = BotRankProfile.SkillFor(31, 0.5, tuning);

        Assert.True(recruit.ReactionSeconds > marshal.ReactionSeconds);
        Assert.True(recruit.AimErrorRadians > marshal.AimErrorRadians);
        Assert.Equal(tuning.Skill(), marshal);
        Assert.Equal(BotSkill.Find("easy"), recruit);
        Assert.True(capped.ReactionSeconds > marshal.ReactionSeconds && capped.ReactionSeconds < recruit.ReactionSeconds);
    }

    [Fact]
    public async Task SeatedBots_LookLikePlayers_WithAMarkedName()
    {
        var launcher = new FakeBotWorkerLauncher();
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = launcher };
        await using var kit = new BattleTestKit(factory);
        var runtime = kit.Service<BotRuntime>();
        runtime.Options.Enabled = true;
        runtime.Options.FillAddIntervalMs = 0;
        var service = kit.Service<BattleService>();
        var battle = service.CreatePinned("system", new CreateBattleRequest("garadoki_summer", "DM", 8, "SUMMER", false)).Battle!.Id;
        Assert.True(kit.Service<MapCatalog>().TryGet("garadoki_summer", out var map));
        runtime.EnsurePinned(battle, map.MapFile, 6);
        var link = await launcher.NextLinkAsync(kit.Ct);
        await link.TickAsync(kit.Ct);

        var bots = service.TryGet(battle)!.Red.Concat(service.TryGet(battle)!.Blue).Where(p => BotRuntime.IsBotId(p.Id)).ToArray();
        Assert.Equal(6, bots.Length);
        Assert.Equal(6, bots.Select(b => b.Username).Distinct().Count());
        Assert.Equal(6, bots.Select(b => b.Loadout!.PaintId).Distinct().Count());
        foreach (var bot in bots)
        {
            Assert.StartsWith("[BOT] ", bot.Username);
            Assert.InRange(bot.Rank ?? 0, 8, 16);
            AssertLegal(bot.Loadout!.TurretId, bot.Loadout.TurretModification, bot.Rank!.Value);
            AssertLegal(bot.Loadout.HullId, bot.Loadout.HullModification, bot.Rank.Value);
            // docs/GARAGE_2017_2019_SPEC.md §6.7.5: a bot drives the stock items — no skin.
            Assert.Null(bot.Loadout.TurretSkinId);
            Assert.Null(bot.Loadout.HullSkinId);
            Assert.InRange(bot.PingMs ?? 0, 40, 105);
            // Its brain knows the turret it was given (bot plan phase 9: the catalog's turn speed leads the aim).
            Assert.True(runtime.TryGet(battle, out var seats));
            var model = seats.Seats[bot.Id].Brain.Weapon;
            Assert.NotNull(model);
            Assert.Equal((bot.Loadout.TurretId, bot.Loadout.TurretModification), (model.TurretId, model.Modification));
        }
    }

    private static void AssertLegal(string itemId, int modification, int rank)
    {
        Assert.True(Catalog.TryGet(itemId, out var item), itemId);
        Assert.True(Progression.RankIndex(item.MinRankId(modification)) <= rank, $"{itemId} M{modification} needs a higher rank than {rank}");
        if (modification < item.MaxLevel)
            Assert.True(Progression.RankIndex(item.MinRankId(modification + 1)) > rank, $"{itemId}: rank {rank} allows M{modification + 1}");
    }
}
