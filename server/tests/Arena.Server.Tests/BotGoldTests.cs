using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The gold box (bot plan phase 13, review gap G1; owner decisions of 2026-10-01: a truce in the drop zone only, about
/// 40 m; a bot that takes the box consumes it): one collector (two at most, Bots:Expert GoldCollectors) chosen by distance
/// with a seeded jitter, never a flag carrier; while the box is announced the collectors wait at staging spots at least
/// 6 m apart, and once it has dropped the first drives in — the second only when the first is dead or late; the other
/// bots keep their own jobs. From the announcement until the box is gone no bot fires into or out of the zone, except at a
/// human who hurt it since the announcement. A box nobody can reach is given up, and the truce still ends with the box.
/// </summary>
public sealed class BotGoldTests
{
    private static readonly BotTuning Tuning = new();
    private static readonly Vector3Dto Min = new(-5, 10, -5), Max = new(5, 13, 5), Release = new(0, 33, 0);

    private static GoldAnnouncedPayload Announced(string id = "gold_1", int dropInMs = 28_000)
        => new("battle", id, 1, Release, Min, Max, dropInMs, "fund");

    private static BonusSpawnedPayload Dropped(string id = "gold_1", int ageMs = 0)
        => new("battle", id, "gold", 1, Release, Min, Max, 99_000, ageMs);

    private static BotGoldCandidate Bot(string id, double x, double z, bool free = true, bool active = true)
        => new(id, new Vector3Dto(x, 10, z), free, active);

    private static BotGoldCandidate[] Six() =>
        [Bot("a", 20, 0), Bot("b", -60, 0), Bot("c", 0, 90), Bot("d", 0, -45), Bot("e", 70, 70), Bot("f", -30, -30)];

    [Theory]
    [InlineData(1)]
    [InlineData(2)]
    public void AsManyCollectorsAsSet_AreChosen_TheSameWayForTheSameSeed(int collectors)
    {
        var tuning = new BotTuning { GoldCollectors = collectors };
        var first = new BotGoldCoordinator();
        var second = new BotGoldCoordinator();

        first.Update([Announced()], [], Six(), 1, tuning, new Random(5));
        second.Update([Announced()], [], Six(), 1, tuning, new Random(5));

        Assert.Equal(collectors, first.Collectors.Count);
        Assert.Equal(first.Collectors, second.Collectors);
        Assert.All(Six().Where(b => !first.Collectors.Contains(b.Id)), other => Assert.Null(first.OrderFor(other.Id)));
    }

    [Fact]
    public void AFlagCarrier_IsNeverACollector_AndTheNearestFreeBotUsuallyIs()
    {
        var coordinator = new BotGoldCoordinator();
        BotGoldCandidate[] bots = [Bot("carrier", 2, 2, free: false), .. Six()];

        coordinator.Update([Announced()], [], bots, 1, Tuning, new Random(1));

        Assert.DoesNotContain("carrier", coordinator.Collectors);
        Assert.Equal("a", coordinator.Collectors.Single()); // 20 m away; the next free bot, at 42 m, is beyond the ±20 % jitter
    }

    [Fact]
    public void Collectors_WaitAtStagingSpotsSixMetresApart_UntilTheBoxDrops()
    {
        var coordinator = new BotGoldCoordinator();
        var tuning = new BotTuning { GoldCollectors = 2 };
        coordinator.Update([Announced()], [], Six(), 1, tuning, new Random(3));

        var orders = coordinator.Collectors.Select(id => coordinator.OrderFor(id)!).ToArray();

        Assert.All(orders, order => Assert.False(order.Collect));
        Assert.True(BotBrain.Distance(orders[0].Goal, orders[1].Goal) >= 6, "staging spots closer than 6 m");
        Assert.All(orders, order => Assert.True(Flat(order.Goal) > 5, "a staging spot inside the footprint"));
    }

    [Fact]
    public void OnceTheBoxDrops_TheFirstCollectorGoesIn_TheSecondOnlyWhenTheFirstIsLate()
    {
        var coordinator = new BotGoldCoordinator();
        var tuning = new BotTuning { GoldCollectors = 2 };
        coordinator.Update([Announced()], [], Six(), 1, tuning, new Random(3));
        var (first, second) = (coordinator.Collectors[0], coordinator.Collectors[1]);

        // Dropped long ago: low enough to take now (its 23 m fall takes about 15 s).
        coordinator.Update([], [Dropped(ageMs: 20_000)], Six(), 30, tuning, new Random(3));
        Assert.True(coordinator.OrderFor(first)!.Collect);
        Assert.False(coordinator.OrderFor(second)!.Collect);

        coordinator.Update([], [Dropped(ageMs: 24_000)], Six(), 34, tuning, new Random(3)); // still not taken 3 s later
        Assert.True(coordinator.OrderFor(second)!.Collect);
    }

    [Fact]
    public void TheCollector_DrivesToTheFloorItsWorkerSeesUnderTheCrate_AndTheBoxIsWithinReachOnceItLandsThere()
    {
        // Sandbox's regions float: this one's box is 12 m above the floor the crate lands on (y 0, 3 m off the centre).
        var high = new BonusSpawnedPayload("battle", "gold_1", "gold", 1, new(0, 35, 0), new(-2.5, 12, -2.5), new(2.5, 15, 2.5), 99_000, 0);
        var floor = new Vector3Dto(3, 0, 0);
        BotGoldCandidate[] bots = [.. Six().Select(b => b with { Gold = new BotPickup("gold_1", "gold", floor) })];
        var coordinator = new BotGoldCoordinator();
        var tuning = new BotTuning { GoldCollectors = 2 };
        coordinator.Update([], [high], bots, 30, tuning, new Random(4));
        var (first, second) = (coordinator.Collectors[0], coordinator.Collectors[1]);

        Assert.Equal(floor, coordinator.OrderFor(first)!.Goal);
        coordinator.Update([], [high with { AgeMs = 18_000 }], bots, 48, tuning, new Random(4)); // landed at the region's bottom by now
        Assert.False(coordinator.OrderFor(second)!.Collect);
        coordinator.Update([], [high with { AgeMs = 26_100 }], bots, 56.1, tuning, new Random(4)); // landed on the floor at 52.8
        Assert.True(coordinator.OrderFor(second)!.Collect);
    }

    [Fact]
    public void TheTruce_LastsFromTheAnnouncementUntilTheBoxIsGone_AndThenTheZoneIsLeft()
    {
        var coordinator = new BotGoldCoordinator();
        coordinator.Update([Announced()], [], Six(), 1, Tuning, new Random(1));
        Assert.Equal((0.0, 40.0), (Flat(coordinator.Truce!.Centre), coordinator.Truce.Radius));

        coordinator.Update([], [Dropped()], Six(), 30, Tuning, new Random(1));
        Assert.NotNull(coordinator.Truce);

        BotGoldCandidate[] inside = [Bot("a", 10, 0), Bot("b", 90, 0)];
        coordinator.Update([], [], inside, 35, Tuning, new Random(1)); // taken (or gone)
        Assert.Null(coordinator.Truce);
        Assert.True(Flat(coordinator.OrderFor("a")!.Goal) > 40, "a bot in the old zone is not sent out of it");
        Assert.Null(coordinator.OrderFor("b"));
        coordinator.Update([], [], inside, 35 + Tuning.LeaveZoneSeconds + .1, Tuning, new Random(1));
        Assert.Null(coordinator.OrderFor("a"));
    }

    [Fact]
    public void ABoxNobodyCanReach_IsGivenUp_ButTheTruceStillEndsWithTheBox()
    {
        var coordinator = new BotGoldCoordinator();
        coordinator.Update([Announced()], [], Six(), 1, Tuning, new Random(2));
        var collector = coordinator.Collectors.Single();
        coordinator.Update([], [Dropped()], Six(), 29, Tuning, new Random(2));
        Assert.True(coordinator.OrderFor(collector)!.Collect);

        coordinator.Update([], [Dropped(ageMs: 61_000)], Six(), 90, Tuning, new Random(2)); // within reach for 46 s, never taken

        Assert.Null(coordinator.OrderFor(collector));
        Assert.NotNull(coordinator.Truce);
        coordinator.Update([], [], Six(), 95, Tuning, new Random(2));
        Assert.Null(coordinator.Truce);
    }

    [Fact]
    public void OnlyAHumanWhoHurtABotDuringTheTruce_IsItsAggressor()
    {
        var coordinator = new BotGoldCoordinator();
        coordinator.Hurt("a", "human-1"); // before any truce: no grudge
        coordinator.Update([Announced()], [], Six(), 1, Tuning, new Random(1));
        coordinator.Hurt("a", "human-2");

        Assert.Equal(["human-2"], coordinator.AggressorsOf("a"));
        Assert.Empty(coordinator.AggressorsOf("b"));
    }

    // ── the truce in the brain ────────────────────────────────────────────────────────────────────────────────────────

    private static readonly BotWeapon Smoky = new("smoky", "hitscan", 80, 35, 10);

    private static bool FiresAt(Vector3Dto bot, Vector3Dto enemy, IReadOnlyList<string>? aggressors = null)
    {
        var target = new BotVisible("enemy", enemy, BotBrain.Distance(bot, enemy), 0, true);
        var view = new BotObservation("bot:truce", bot, 0, 10, true, false, true, true, 1, [target], [new(30, 0, 0)], null,
            Weapon: Smoky, Truce: new BotTruceZone(new Vector3Dto(0, 10, 0), 40), Aggressors: aggressors);
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        brain.Decide(view, "red", null, 1);
        return brain.Decide(view, "red", null, 1.3).Fire;
    }

    [Fact]
    public void NoBotFiresIntoOrOutOfTheZone_ExceptAtItsAggressor()
    {
        Assert.False(FiresAt(new Vector3Dto(70, 10, 0), new Vector3Dto(20, 10, 0)));  // into the zone
        Assert.False(FiresAt(new Vector3Dto(20, 10, 0), new Vector3Dto(70, 10, 0)));  // out of it
        Assert.True(FiresAt(new Vector3Dto(70, 10, 0), new Vector3Dto(100, 10, 0)));  // well outside: a normal fight
        Assert.True(FiresAt(new Vector3Dto(20, 10, 0), new Vector3Dto(50, 10, 0), ["enemy"])); // the human who broke the truce
    }

    private static double Flat(Vector3Dto point) => Math.Sqrt((point.X * point.X) + (point.Z * point.Z));
}
