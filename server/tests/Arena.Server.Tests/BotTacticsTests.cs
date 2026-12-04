using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Mode tactics (bot plan phase 15, review gaps G6/G7; docs/BOT_TACTICS_RESEARCH.md): in TDM the squad shares a focus target
/// and approaches it from spread spots; in CTF the clock and the score decide who stays home, the defenders hold the choke
/// before their base, and a carrier with nobody in sight keeps off the busiest routes; with nothing in sight a bot hunts
/// along the map's busy routes instead of patrolling at random.
/// </summary>
public sealed class BotTacticsTests
{
    private static readonly Vector3Dto Zero = new(0, 0, 0);

    private static BotObservation View(string id, Vector3Dto at, IReadOnlyList<BotVisible>? visible = null,
        IReadOnlyList<Vector3Dto>? search = null) =>
        new(id, at, 0, 10, true, false, true, true, 1, visible ?? [], search ?? [new(30, 0, 0)], null);

    private static BattleObjectivesPayload Ctf(int remainingMs = 0, int red = 0, int blue = 0) =>
        new("battle", 1, "CTF", 1, "running", null, remainingMs, 3, red, blue,
            [new("red", "base", new(50, 0, 0), new(50, 0, 0), null, 0), new("blue", "base", new(-50, 0, 0), new(-50, 0, 0), null, 0)], [], []);

    private static BotTeamMember[] RedSquad(int count) =>
        [.. Enumerable.Range(0, count).Select(i => new BotTeamMember("red", View($"r{i}", new(40, 0, i * 6))))];

    [Fact]
    public void InTdm_TheSquadSharesAFocusTarget_AndApproachesItFromSpreadSpots()
    {
        var enemy = new BotVisible("enemy", new(0, 0, -40), 40, 0, true);
        Vector3Dto[] around = [.. Enumerable.Range(0, 12).Select(i =>
            new Vector3Dto(30 * Math.Cos(i * Math.PI / 6), 0, -40 + (30 * Math.Sin(i * Math.PI / 6))))];
        BotTeamMember[] squad = [new("red", View("a", new(-5, 0, 0), [enemy], around)), new("red", View("b", new(5, 0, 0), [enemy], around)),
            new("red", View("c", Zero, [enemy], around))];

        var roles = new BotTeamCoordinator().Update(squad, null, 1, new(), mode: "TDM");

        Assert.Equal(3, roles.Count);
        Assert.All(roles.Values, role => Assert.Equal("enemy", role.Focus));
        var goals = roles.Values.Select(r => r.Goal!).ToArray();
        for (var i = 0; i < goals.Length; i++)
            for (var j = i + 1; j < goals.Length; j++)
                Assert.True(BotBrain.Distance(goals[i], goals[j]) >= 8, "two of the squad sent to the same spot");
    }

    /// <summary>
    /// Live BOT_STATS (TDM): a supporting bot kept driving to its spread spot with its focus target in range and the gun far
    /// off. The spot is where to come from; with the target in range and a clear line, the bot fights.
    /// </summary>
    [Fact]
    public void InTdm_ASupporterWithItsTargetInRange_Fights_AndOtherwiseMakesForItsSpot()
    {
        var spot = new Vector3Dto(30, 0, 0);
        var support = new BotAssignment("support", spot, "spread", Focus: "enemy", Key: "support:0");
        var smoky = new BotWeapon("smoky", "hitscan", 80, 35, 10);
        var inRange = View("s", Zero, [new BotVisible("enemy", new(0, 1, -35), 35, 0, true)]) with { Weapon = smoky, HullYaw = Math.PI / 2 };

        Assert.Equal("Engage", new BotBrain(0, BotSkill.Find("expert")).Decide(inRange, "red", null, 1, assignment: support).Intent);
        var far = inRange with { Visible = [new BotVisible("enemy", new(0, 1, -75), 75, 0, true)] };
        var making = new BotBrain(0, BotSkill.Find("expert")).Decide(far, "red", null, 1, assignment: support);
        Assert.Equal(("Support", spot), (making.Intent, making.Goal));
    }


    /// <summary>
    /// Live CTF of 2026-10-02 (12 bots, 10 min, no capture): with a teammate carrying the flag, every other bot drove to its own
    /// flag stand and parked on it, in the carrier's way. Escorts ride with the carrier, spread around it, and keep off the stand.
    /// </summary>
    [Theory]
    [InlineData(30, 0)] // on the way home
    [InlineData(48, 2)] // at the stand, waiting for its own flag
    public void InCtf_EscortsRideWithTheCarrier_AndKeepOffTheStand(double x, double z)
    {
        var carrier = new Vector3Dto(x, 0, z);
        var stand = new Vector3Dto(50, 0, 0);
        var state = Ctf() with { Flags = [new("red", "base", stand, stand, null, 0), new("blue", "carried", new(-50, 0, 0), carrier, "r0", 0)] };
        BotTeamMember[] squad = [new("red", View("r0", carrier)),
            .. Enumerable.Range(1, 5).Select(i => new BotTeamMember("red", View($"r{i}", new(10 - (i * 5), 0, i * 4))))];

        var roles = new BotTeamCoordinator().Update(squad, state, 1, new());

        var escorts = roles.Values.Where(r => r.Role == "escort").Select(r => r.Goal!).ToArray();
        Assert.True(escorts.Length >= 3, $"{escorts.Length} escorts");
        foreach (var goal in escorts)
        {
            Assert.True(Math.Sqrt(Math.Pow(goal.X - stand.X, 2) + Math.Pow(goal.Z - stand.Z, 2)) >= 9.99, $"an escort sent onto the stand: {goal}");
            Assert.True(BotBrain.Distance(goal, carrier) <= 16, $"an escort sent away from the carrier: {goal}");
        }
        for (var i = 0; i < escorts.Length; i++)
            for (var j = i + 1; j < escorts.Length; j++)
                Assert.True(BotBrain.Distance(escorts[i], escorts[j]) >= 5, $"two escorts sent to one spot: {escorts[i]}, {escorts[j]}");
    }

    /// <summary>
    /// Live CTF (Garadoki, 12 bots, three 10-minute runs, no capture): attackers reached the enemy base one at a time and each
    /// died alone in front of its spawn. The Tanki wiki's CTF advice is to go in with several tanks: attackers gather at a
    /// staging point short of the enemy base and go in together.
    /// </summary>
    [Fact]
    public void InCtf_AttackersGatherShortOfTheEnemyBase_ThenGoInTogether()
    {
        var coordinator = new BotTeamCoordinator();
        BotTeamMember[] alone = [Red("r0", new(-15, 0, 0)), Red("r1", new(95, 0, 5)), Red("r2", new(90, 0, -5)), Red("r3", new(96, 0, 0))];

        var waiting = coordinator.Update(alone, Siege(), 1, new()).Values.Where(r => r.Role == "attack").ToArray();
        Assert.NotEmpty(waiting);
        Assert.All(waiting, r => Assert.True(Flat(r.Goal!, EnemyStand) >= 60, $"an attacker sent in alone: {r.Goal}"));

        BotTeamMember[] pair = [Red("r0", new(-15, 0, 0)), Red("r1", new(-18, 0, 6)), Red("r2", new(90, 0, -5)), Red("r3", new(96, 0, 0))];
        var going = coordinator.Update(pair, Siege(), 3, new()).Values.Where(r => r.Role == "attack").ToArray();
        Assert.All(going, r => Assert.Equal(EnemyStand, r.Goal));
    }

    [Fact]
    public void InCtf_AnAttackerWaitsForTheOthersOnlySoLong()
    {
        var coordinator = new BotTeamCoordinator();
        BotTeamMember[] alone = [Red("r0", new(-15, 0, 0)), Red("r1", new(95, 0, 5)), Red("r2", new(90, 0, -5)), Red("r3", new(96, 0, 0))];

        Assert.All(coordinator.Update(alone, Siege(), 1, new()).Values.Where(r => r.Role == "attack"), r => Assert.NotEqual(EnemyStand, r.Goal));
        Assert.Contains(coordinator.Update(alone, Siege(), 30, new()).Values, r => r.Role == "attack" && r.Goal == EnemyStand);
    }

    [Fact]
    public void InCtf_AnEnemyFlagOffItsStand_IsRushedWithoutGathering()
    {
        var dropped = Siege() with { Flags = [new("red", "base", OwnStand, OwnStand, null, 0), new("blue", "dropped", EnemyStand, new(-60, 0, 0), null, 20_000)] };
        BotTeamMember[] alone = [Red("r0", new(-15, 0, 0)), Red("r1", new(95, 0, 5)), Red("r2", new(90, 0, -5)), Red("r3", new(96, 0, 0))];

        Assert.Contains(new BotTeamCoordinator().Update(alone, dropped, 1, new()).Values, r => r.Goal == new Vector3Dto(-60, 0, 0));
    }


    /// <summary>Milestone 4 review (Important 1a): a push that has reached the enemy base is not called back to the staging
    /// point when its time runs out.</summary>
    [Fact]
    public void InCtf_APushInsideTheEnemyBase_IsNotRecalledWhenItsTimeRunsOut()
    {
        var coordinator = new BotTeamCoordinator();
        BotTeamMember[] pair = [Red("r0", new(-15, 0, 0)), Red("r1", new(-18, 0, 6)), Red("r2", new(90, 0, -5)), Red("r3", new(96, 0, 0))];
        Assert.Contains(coordinator.Update(pair, Siege(), 1, new()).Values, r => r.Role == "attack" && r.Goal == EnemyStand);

        BotTeamMember[] inside = [Red("r0", new(-94, 0, 0)), Red("r1", new(-92, 0, 6)), Red("r2", new(90, 0, -5)), Red("r3", new(96, 0, 0))];
        var late = coordinator.Update(inside, Siege(), 40, new()).Values.Where(r => r.Role == "attack").ToArray();
        Assert.All(late, r => Assert.Equal(EnemyStand, r.Goal));
    }

    /// <summary>Milestone 4 review (Important 1b): a staging point nobody reaches (inside a building, over a void) does not hold
    /// the attack for ever.</summary>
    [Fact]
    public void InCtf_AStagingPointNobodyReaches_DoesNotHoldTheAttackForever()
    {
        var coordinator = new BotTeamCoordinator();
        BotTeamMember[] behind = [Red("r0", new(40, 0, 0)), Red("r1", new(45, 0, 6)), Red("r2", new(90, 0, -5)), Red("r3", new(96, 0, 0))];

        Assert.DoesNotContain(coordinator.Update(behind, Siege(), 1, new()).Values, r => r.Goal == EnemyStand);
        Assert.Contains(coordinator.Update(behind, Siege(), 120, new()).Values, r => r.Role == "attack" && r.Goal == EnemyStand);
    }

    /// <summary>Milestone 4 review (Important 1b): the staging point is a place the bots can reach — the nearest of their
    /// search points (grid nodes of their navigation component) to the line between the stands.</summary>
    [Fact]
    public void InCtf_TheStagingPoint_IsOneTheBotsCanReach()
    {
        var reachable = new Vector3Dto(-26, 0, 9);
        Vector3Dto[] search = [reachable, new(60, 0, 0), new(-90, 0, 30)];
        BotTeamMember[] alone = [new("red", View("r0", new(40, 0, 0), search: search)), new("red", View("r1", new(95, 0, 5), search: search)),
            new("red", View("r2", new(90, 0, -5), search: search)), new("red", View("r3", new(96, 0, 0), search: search))];

        Assert.Contains(new BotTeamCoordinator().Update(alone, Siege(), 1, new()).Values, r => r.Role == "attack" && r.Goal == reachable);
    }
    private static readonly Vector3Dto OwnStand = new(100, 0, 0), EnemyStand = new(-100, 0, 0);

    private static BattleObjectivesPayload Siege() =>
        Ctf() with { Flags = [new("red", "base", OwnStand, OwnStand, null, 0), new("blue", "base", EnemyStand, EnemyStand, null, 0)] };

    private static BotTeamMember Red(string id, Vector3Dto at) => new("red", View(id, at));

    private static double Flat(Vector3Dto a, Vector3Dto b) => Math.Sqrt(Math.Pow(a.X - b.X, 2) + Math.Pow(a.Z - b.Z, 2));
    /// <summary>
    /// DM third party (plan row 15; milestone 3 review, finding 4 — characterisation of the rule that covers it): a bot
    /// fighting one enemy that sees a second come within reach breaks off into the cover its worker found.
    /// </summary>
    [Fact]
    public void InDm_ASecondEnemyArriving_SendsTheDuellistIntoCover()
    {
        var smoky = new BotWeapon("smoky", "hitscan", 80, 35, 10);
        var duel = View("d", Zero, [new BotVisible("a", new(0, 1, -30), 30, 0, true)]) with { Weapon = smoky, HullYaw = Math.PI / 2, Cover = new(-12, 0, 6) };
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        Assert.Equal("Engage", brain.Decide(duel, "none", null, 1).Intent);

        var third = duel with { Visible = [.. duel.Visible, new BotVisible("b", new(20, 1, -25), 32, .6, true)] };

        Assert.Equal("Take cover", brain.Decide(third, "none", null, 1.3).Intent);
    }

    [Theory]
    [InlineData(30_000, 0, 2, false)] // half a minute left and behind: everyone goes for the flag
    [InlineData(30_000, 2, 0, true)]  // ahead: someone stays home
    [InlineData(0, 0, 2, true)]       // no clock: the base is kept
    public void InCtf_TheClockAndTheScore_DecideWhetherAnyoneStaysHome(int remainingMs, int red, int blue, bool defends)
    {
        var roles = new BotTeamCoordinator().Update(RedSquad(3), Ctf(remainingMs, red, blue), 1, new());

        Assert.Equal(defends, roles.Values.Any(r => r.Role == "defend"));
    }

    [Fact]
    public void InCtf_WithTheGameWon_TwoStayHome()
    {
        var roles = new BotTeamCoordinator().Update(RedSquad(4), Ctf(30_000, 2, 0), 1, new());

        Assert.Equal(2, roles.Values.Count(r => r.Role == "defend"));
    }

    [Fact]
    public void InCtf_TheDefenderHoldsTheChokeBeforeItsBase()
    {
        BotAnnotation[] map = [new("choke", new(38, 0, 6), .3, 6, 0), new("choke", new(-10, 0, 0), .5, 6, 0)];

        var roles = new BotTeamCoordinator().Update(RedSquad(3), Ctf(), 1, new(), annotations: map);

        Assert.Equal(new Vector3Dto(38, 0, 6), roles.Values.Single(r => r.Role == "defend").Goal);
    }

    [Fact]
    public void InCtf_ACarrierWithNobodyInSight_KeepsOffTheBusiestRoutes()
    {
        var carried = Ctf() with { Flags = [new("red", "base", new(50, 0, 0), new(50, 0, 0), null, 0), new("blue", "carried", new(-50, 0, 0), new(0, 0, 0), "r0", 0)] };
        BotAnnotation[] map = [new("route", new(10, 0, 0), .25, 9, 0), new("route", new(25, 0, 5), .22, 9, 0)];

        var roles = new BotTeamCoordinator().Update(RedSquad(2), carried, 1, new(), annotations: map);
        var carry = roles["r0"];
        Assert.Equal("carry", carry.Role);
        Assert.Contains(new Vector3Dto(10, 0, 0), carry.Avoid ?? []);

        var command = new BotBrain(0).Decide(View("r0", Zero), "red", carried, 1, assignment: carry);
        Assert.Contains(new Vector3Dto(10, 0, 0), command.Avoid ?? []);
    }

    [Fact]
    public void WithNothingInSight_ABotHuntsAlongTheBusyRoutes_AndFightsWhatItFinds()
    {
        BotAnnotation[] map = [new("route", new(60, 0, 0), .25, 9, 0), new("high", new(0, 4, 60), 5, 6, 5)];
        var idle = View("idle", Zero);
        var busy = View("busy", new(5, 0, 0), [new BotVisible("enemy", new(5, 0, -30), 30, 0, true)]);

        var roles = new BotTeamCoordinator().Update([new("none", idle), new("none", busy)], null, 1, new(), mode: "DM", annotations: map);

        Assert.Equal("hunt", roles["idle"].Role);
        Assert.False(roles.ContainsKey("busy"));
        var hunting = new BotBrain(0).Decide(idle, "none", null, 1, assignment: roles["idle"]);
        Assert.Equal(("Hunt", roles["idle"].Goal), (hunting.Intent, hunting.Goal));
        var found = new BotBrain(0, BotSkill.Find("expert")).Decide(busy with { Weapon = new("smoky", "hitscan", 80, 35, 10), HullYaw = Math.PI / 2 },
            "none", null, 1, assignment: roles["idle"]);
        Assert.Equal("Engage", found.Intent);
    }
}
