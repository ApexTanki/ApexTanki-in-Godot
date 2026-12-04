using System.Diagnostics;
using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Xunit;
using Xunit.Abstractions;

namespace Arena.Server.Tests;

/// <summary>
/// Bot plan phase 17: what deciding for a battle's bots costs the server per 50 ms tick — twelve bots in two TDM squads,
/// each seeing three moving enemies and two allies, with the coordinator, for 1000 ticks after a warm-up — must stay
/// within the budget set from the first measurement (2026-10-02, this machine), so a change that makes the per-tick
/// decision dearer shows here before it shows on the VDS.
/// </summary>
[Trait("Category", "Perf")]
public sealed class BotBudgetTests(ITestOutputHelper output)
{
    private const int Bots = 12, Warmup = 100, Ticks = 1000;

    [Fact]
    public void TwelveBots_AThousandTicks_StayWithinTheBudget()
    {
        var knowledge = BotKnowledge.Load(new GarageCatalog());
        var tuning = new BotTuning();
        var brains = Enumerable.Range(0, Bots).Select(i =>
        {
            var brain = new BotBrain(i, BotSkill.Find("expert"), tuning, knowledge);
            brain.Equip(knowledge.Turret(BotOptions.AllTurrets[i % BotOptions.AllTurrets.Length], 0));
            return brain;
        }).ToArray();
        BotAnnotation[] map = [new("route", new(60, 0, 0), .25, 9, 0), new("choke", new(-40, 0, 10), .3, 6, 0), new("high", new(0, 4, 60), 5, 6, 5)];
        var frames = Enumerable.Range(0, Warmup + Ticks).Select(Frame).ToArray();
        var coordinator = new BotTeamCoordinator();

        double Run(int from, int to, out long bytes)
        {
            var allocated = GC.GetAllocatedBytesForCurrentThread();
            var clock = Stopwatch.StartNew();
            for (var tick = from; tick < to; tick++)
            {
                var now = 1 + (tick * .05);
                var jobs = coordinator.Update(frames[tick], null, now, tuning, "TDM", map);
                for (var i = 0; i < Bots; i++)
                    brains[i].Decide(frames[tick][i].View, frames[tick][i].Team, null, now, null, jobs.GetValueOrDefault(frames[tick][i].View.Id));
            }
            bytes = GC.GetAllocatedBytesForCurrentThread() - allocated;
            return clock.Elapsed.TotalMilliseconds;
        }

        Run(0, Warmup, out _);
        var ms = Run(Warmup, Warmup + Ticks, out var bytes);
        var perTickMs = ms / Ticks;
        var perTickKb = bytes / 1024.0 / Ticks;
        output.WriteLine($"12 bots: {perTickMs:F3} ms and {perTickKb:F1} KB per tick");

        Assert.True(perTickMs < BudgetMs, $"{perTickMs:F3} ms per tick (budget {BudgetMs} ms)");
        Assert.True(perTickKb < BudgetKb, $"{perTickKb:F1} KB per tick (budget {BudgetKb} KB)");
    }

    /// <summary>
    /// The budget from the first measurement (2026-10-02, Debug build): 0.096 ms and 35.4 KB per tick. Allocation is
    /// deterministic, so its bound is close (+40 %); time varies with the machine and its load, so its bound is loose (~5x).
    /// </summary>
    private const double BudgetMs = .5, BudgetKb = 50;

    /// <summary>Tick <paramref name="tick"/>'s observations: the two squads face each other 40 m apart, everyone strafing.</summary>
    private static BotTeamMember[] Frame(int tick)
    {
        var t = tick * .05;
        var members = new BotTeamMember[Bots];
        for (var i = 0; i < Bots; i++)
        {
            var red = i < Bots / 2;
            var lane = (i % (Bots / 2)) * 8.0;
            var me = new Vector3Dto(lane + (3 * Math.Sin(t + i)), 0, red ? 20 : -20);
            var enemies = Enumerable.Range(0, 3).Select(k =>
            {
                var at = new Vector3Dto((k * 8.0) + (3 * Math.Sin(t + k)), 1, red ? -20 : 20);
                var distance = BotBrain.Distance(me, at);
                return new BotVisible($"{(red ? "b" : "r")}{k}", at, distance, .1, true, TurretId: "smoky", HullId: "hunter",
                    GunYaw: red ? 0 : Math.PI, Centre: at);
            }).ToArray();
            BotAlly[] allies = [new($"{(red ? "r" : "b")}{(i + 1) % 6}", new(lane + 8, 0, me.Z)), new($"{(red ? "r" : "b")}{(i + 2) % 6}", new(lane - 8, 0, me.Z))];
            var view = new BotObservation($"{(red ? "r" : "b")}{i % 6}", me, .2, 10, true, false, true, true, 1, enemies,
                [new(0, 0, 0), new(30, 0, 30), new(-30, 0, -30)], null, SampleTime: 1 + t, Weapon: new BotWeapon("smoky", "hitscan", 80, 35, 10),
                Allies: allies, Muzzle: new(me.X, 1.5, me.Z), GunYaw: red ? Math.PI : 0, Velocity: new(3 * Math.Cos(t + i), 0, 0),
                ObservedAt: 1 + t, HullYaw: Math.PI / 2);
            members[i] = new(red ? "red" : "blue", view);
        }
        return members;
    }
}
