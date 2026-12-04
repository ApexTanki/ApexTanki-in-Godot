using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Microsoft.Extensions.Configuration;
using Xunit;

namespace Arena.Server.Tests;

public sealed class BotExpertTests
{
    [Fact] public void ConfigurationArraysReplaceDefaultsInsteadOfSilentlyAppending()
    {
        var config = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string,string?>
        { ["Bots:Turrets:0"] = "shaft", ["Bots:EnabledModes:0"] = "CTF" }).Build();
        var options = config.GetSection("Bots").Get<BotOptions>()!;
        Assert.Equal(new[] { "shaft" }, options.Loadouts());
        Assert.Equal(new[] { "CTF" }, options.Modes());
        // Unset, every turret of the game (owner decision of 2026-10-01: each bot draws one its rank allows).
        Assert.Equal(BotOptions.AllTurrets, new BotOptions().Loadouts());
    }
    [Theory]
    [InlineData("bot:0123456789abcdef", true)]
    [InlineData("bot:", true)]
    [InlineData("Bot:abc", false)]
    [InlineData("robot:abc", false)]
    [InlineData("player-1", false)]
    [InlineData("", false)]
    [InlineData(null, false)]
    public void ABotIsRecognisedByItsRosterIdPrefixAlone(string? id, bool expected)
        => Assert.Equal(expected, BotRuntime.IsBotId(id));

    [Fact] public void BotsAreOffUntilTheOperatorTurnsThemOn()
        => Assert.False(new BotOptions().Enabled);

    private static readonly Vector3Dto Zero = new(0, 0, 0);
    private static BotObservation View(string id = "bot:a", params BotVisible[] enemies) => new(id, Zero, 0, 10,
        true, false, true, true, 1, enemies, [new(20,0,0),new(-20,0,0),new(0,0,25)], null);
    private static BotVisible Enemy(string id = "enemy", double x = 0) => new(id, new(x,0,-35), 35, 0, true);
    private static BattleObjectivesPayload State(string mode, FlagStateDto[]? flags = null, ControlPointStateDto[]? points = null) =>
        new("battle", 1, mode, 1, "running", null, 0, 0, 0, 0, flags ?? [], points ?? [], []);

    [Fact] public void PredictionSolvesMovingProjectileInterceptAndCapsImpossibleChases()
    {
        var target = new Vector3Dto(0,0,-65);
        var velocity = new Vector3Dto(10,0,0);
        var predicted = BotMemory.Intercept(Zero, target, velocity, 65, 2);
        var time = predicted.X / 10;
        Assert.InRange(Math.Abs(BotBrain.Distance(Zero, predicted) / 65 - time), 0, .00001);
        Assert.InRange(time, 1, 1.1);
        Assert.InRange(BotMemory.Intercept(Zero, target, new(100,0,0), 10, .5).X, 0, 50);
    }

    [Fact] public void RepeatedSensorPacketsDoNotInventVelocityOrRefreshMemory()
    {
        var memory = new BotMemory();
        var view = View("a", Enemy()) with { SampleTime = 1 };
        memory.Observe(view, 10, 3);
        memory.Observe(view with { Visible = [Enemy(x: 50)] }, 11, 3);
        Assert.Equal(0, memory.Get("enemy")!.Position.X);
        Assert.Equal(10, memory.Get("enemy")!.SeenAt);
        memory.Observe(view with { SampleTime = 1.2, Visible = [Enemy(x: 2)] }, 10.2, 3);
        Assert.InRange(memory.Get("enemy")!.Velocity.X, 6, 7);
        memory.Observe(view with { SampleTime = 4.5, Visible = [] }, 14, 3);
        Assert.Null(memory.Get("enemy"));
    }

    [Fact] public void ConcealmentStopsFiringImmediatelyAndRespawnClearsKnowledge()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        brain.Decide(View("a", Enemy()), "red", null, 1);
        Assert.True(brain.Decide(View("a", Enemy()), "red", null, 1.3).Fire);
        Assert.False(brain.Decide(View("a"), "red", null, 1.31).Fire);
        Assert.Equal("Investigate", brain.Decide(View("a"), "red", null, 1.6).Intent);
        var respawn = brain.Decide(View("a") with { Incarnation = 2 }, "red", null, 1.7);
        Assert.NotEqual("Investigate", respawn.Intent);
        Assert.Null(respawn.Target);
    }

    [Fact] public void TargetCommitmentIgnoresSmallDistanceOscillationsButCarrierInterrupts()
    {
        var brain = new BotBrain(0);
        var a = Enemy("a"); var b = Enemy("b") with { Distance = 36 };
        Assert.Equal("a", brain.Decide(View("bot", a, b), "red", null, 1).Target);
        for (var t = 1.1; t < 2; t += .1)
            Assert.Equal("a", brain.Decide(View("bot", a with { Distance = 36 }, b with { Distance = 35 }), "red", null, t).Target);
        var flags = new[] { new FlagStateDto("red", "carried", Zero, b.Position, "b", 0) };
        Assert.Equal("b", brain.Decide(View("bot", a, b), "red", State("CTF", flags), 2.2).Target);
    }

    [Fact] public void OwnWeaponStatePreventsFireDuringReloadAndOutsideRange()
    {
        var brain = new BotBrain(0);
        var view = View("a", Enemy()) with { Weapon = new("freeze", "stream", 15, 10, 3) };
        brain.Decide(view, "red", null, 1);
        Assert.False(brain.Decide(view, "red", null, 2).Fire);
        view = view with { Weapon = new(), CanFire = false };
        Assert.False(brain.Decide(view, "red", null, 3).Fire);
    }

    [Fact] public void ProjectilePredictionChangesAimUsingOnlyObservedMotion()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var view = View("a", Enemy()) with { Weapon = new("twins", "projectile", 80, 30, 8, 65), SampleTime = 1 };
        brain.Decide(view, "red", null, 1);
        var command = brain.Decide(view with { SampleTime = 1.2, Visible = [Enemy(x: 2)] }, "red", null, 1.2);
        Assert.True(command.AimPoint!.X > 4);
        Assert.InRange(command.AimPoint.X, 4, 12);
    }

    [Fact] public void TrafficYieldAndIntentionalHoldNeverConsumeRecoveryBudget()
    {
        var brain = new BotBrain(0);
        for (double now = 1; now < 20; now += .25)
        {
            var result = brain.Decide(View() with { Yield = true, Blocked = true }, "red", null, now);
            Assert.Equal(0, result.Recovery);
            Assert.Equal(0, result.Throttle);
        }
    }

    [Fact] public void RepeatedFailureAbandonsGoalAndNeverReversesIntoBlockedRear()
    {
        var brain = new BotBrain(0, tuning: new() { RecoveryAttempts = 2, StuckSeconds = 1 });
        var initial = brain.Decide(View(), "red", null, 1).Goal;
        var changed = false;
        for (var now = 1.1; now < 9; now += .2)
        {
            var command = brain.Decide(View() with { RearClear = false, Blocked = true }, "red", null, now);
            Assert.True(command.Throttle >= 0);
            Assert.InRange(command.Recovery, 0, 2);
            changed |= command.Goal != initial;
        }
        Assert.True(changed);
    }

    [Fact] public void CornerSpeedIsBrakedWithoutWritingVelocity()
    {
        var command = new BotBrain(0).Decide(View() with { Speed = 8, WaypointDistance = 3, TurnAhead = 1.5 }, "red", null, 1);
        Assert.Equal(0, command.Throttle);
        // Godot's signed hull angle is positive to the left: a tank on our right requests positive avoidance.
        Assert.True(new BotBrain(0).Decide(View() with { Avoidance = .6 }, "red", null, 1).Steer > 0);
    }

    [Fact] public void TheTravelPace_BrakesForAWaypointTooCloseForItsSpeed()
    {
        // 6 m/s, the next waypoint 3.5 m ahead on a straight way: the travel rule's target is 3.5 x 1.6 = 5.6 m/s, so it brakes.
        var goal = new Vector3Dto(100, 0, 0);
        var view = View() with { Speed = 6, WaypointDistance = 3.5, TurnAhead = 0, PathAngle = 0 };
        var standard = new BotBrain(0).Decide(view, "red", null, 1, assignment: new BotAssignment("rush", goal, "x"));
        Assert.Equal(0, standard.Throttle);
    }

    [Fact] public void HumanCoverageAndNearestBotAffectControlPointAllocation()
    {
        var a = new ControlPointStateDto("A", new(30,0,0), 10, "red", 100, false, 1, 0);
        var b = new ControlPointStateDto("B", new(-30,0,0), 10, null, 0, false, 0, 0);
        var one = View("one") with { Position = new(-20,0,0), Allies = [new("human", a.Position)] };
        var two = View("two") with { Position = new(20,0,0), Allies = [new("human", a.Position)] };
        var roles = new BotTeamCoordinator().Update([new("red", one),new("red", two)], State("CP", points: [a,b]), 1, new());
        Assert.Equal(b.Position, roles["one"].Goal);
        Assert.Null(roles["two"].Goal);
    }

    [Fact] public void CtfCarrierReturnEscortAndInterceptAreDistinctAndUrgent()
    {
        var own = new FlagStateDto("red", "dropped", new(40,0,0), new(20,0,0), null, 10000);
        var other = new FlagStateDto("blue", "carried", new(-40,0,0), Zero, "carrier", 0);
        var members = new[] { new BotTeamMember("red", View("carrier")),new("red", View("returner") with { Position = new(19,0,0) }),new("red", View("escort") with { Position = new(-10,0,0) }) };
        var coordinator = new BotTeamCoordinator();
        var roles = coordinator.Update(members, State("CTF", [own,other]), 1, new());
        Assert.Equal("carry", roles["carrier"].Role);
        Assert.Equal("return", roles["returner"].Role);
        Assert.Equal("escort", roles["escort"].Role);
        Assert.True(roles["returner"].Urgent);
        roles = coordinator.Update(members, State("CTF", [own with { State = "carried", CarrierId = "enemy" },other]), 1.1, new());
        Assert.Contains(roles.Values, role => role.Role == "intercept" && role.Focus == "enemy");
        Assert.DoesNotContain(roles.Values, role => role.Role == "return");
    }

    [Fact] public void CarrierDoesNotDivertForCombatOrNearbyPickups()
    {
        var view = View("carrier", Enemy()) with { HealthRatio = .2, Cover = new(8,0,0), Pickups = [new("crate","health",new(2,0,0))] };
        var home = new Vector3Dto(50,0,0);
        var command = new BotBrain(0).Decide(view, "red", null, 1, assignment: new("carry",home,"capture",Urgent:true));
        Assert.Equal(home, command.Goal);
        Assert.Equal("carry", command.Intent);
    }

    [Fact] public void InjuredBotUsesObservedRepairCrateAndDmNeverSharesKnowledge()
    {
        var view = View() with { HealthRatio = .2, Pickups = [new("crate","health",new(15,0,0))] };
        Assert.Equal("Resupply", new BotBrain(0).Decide(view,"red",null,1).Intent);
        Assert.Empty(new BotTeamCoordinator().Update([new("red",view)],State("DM"),1,new()));
    }

    [Fact] public void IsidaSupportsOnlyExplicitVisibleRepairRequests()
    {
        var medic = new BotBrain(0, BotSkill.Find("expert"));
        var ally = Enemy("ally") with { Position = new(0,0,-10), Distance = 10, HealUrgency = .8 };
        var view = View("medic") with { Weapon = new("isida","heal",14.5,10,2), Support = [ally] };
        Assert.Equal("Heal teammate",medic.Decide(view,"red",null,1).Intent);
        Assert.True(medic.Decide(view,"red",null,1.3).Fire);
        Assert.False(medic.Decide(view with { Support = [] },"red",null,1.31).Fire);
    }

    [Fact] public void EnergyRecoveryUsesHysteresisInsteadOfTriggerChatter()
    {
        var brain = new BotBrain(0);
        var view = View("a",Enemy() with { Distance = 10, Position = new(0,0,-10) }) with { Weapon = new("freeze","stream",15,10,3,Energy:.1) };
        brain.Decide(view,"red",null,1);
        Assert.False(brain.Decide(view with { Weapon = view.Weapon! with { Energy = .3 } },"red",null,2).Fire);
        Assert.True(brain.Decide(view with { Weapon = view.Weapon! with { Energy = .7 } },"red",null,3).Fire);
    }
}
