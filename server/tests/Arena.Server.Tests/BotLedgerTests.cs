using System.Diagnostics;
using System.Text.Json;
using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The bots' damage ledger (bot plan phase 10, moved from 9): a bot knows only the damage it dealt itself, and with the
/// armour of the hull it sees, how hurt that makes an enemy — never the enemy's real health. It finishes what it started,
/// and forgets an enemy that died or that it stopped hurting.
/// </summary>
public sealed class BotLedgerTests
{
    private static readonly Vector3Dto Zero = new(0, 0, 0);
    private static readonly BotKnowledge Knowledge = BotKnowledge.Load(new GarageCatalog());
    private static readonly BotWeapon Smoky = new("smoky", "hitscan", 80, 40, 10);

    private static BotVisible Enemy(string id, double distance)
        => new(id, new(0, 1, -distance), distance, 0, true, HullId: "hunter", HullModification: 0);

    private static BotObservation View(params BotVisible[] visible) => new("bot:ledger", Zero, 0, 10, true, false, true, true, 1,
        visible, [new(20, 0, 0)], null, Weapon: Smoky);

    [Fact]
    public void AnEnemyTheBotHasHurt_IsTheOneItFinishes()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"), knowledge: Knowledge);
        var near = Enemy("near", 30);
        var hurt = Enemy("hurt", 40);
        Assert.Equal("near", brain.Decide(View(near, hurt), "red", null, 1).Target);

        brain.RecordDamage("hurt", Knowledge.Hull("hunter", 0).Armor * .9, 1.1);

        Assert.Equal("hurt", brain.Decide(View(near, hurt), "red", null, 2.7).Target);
    }

    [Fact]
    public void TheLedger_ForgetsAnEnemyThatDied_OrThatTheBotStoppedHurting()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"), knowledge: Knowledge);
        brain.RecordDamage("a", 300, 1);
        brain.RecordDamage("a", 200, 2);
        brain.RecordDamage("b", 100, 2);
        Assert.Equal(500, brain.DamageDealt("a", 2.5));

        brain.ForgetTarget("a");
        Assert.Equal(0, brain.DamageDealt("a", 2.5));
        Assert.Equal(100, brain.DamageDealt("b", 2.5));
        Assert.Equal(0, brain.DamageDealt("b", 2 + BotSkill.Find("expert")!.MemorySeconds + .1)); // stopped hurting it
    }

    /// <summary>Plan row 10: a frame from the sensors-v2 worker and one from before it both parse; the old one reads as defaults.</summary>
    [Fact]
    public void OldAndNewWorkerFrames_BothParse()
    {
        const string old = """
            {"reports":[],"observations":[{"id":"bot:a","position":{"x":0,"y":0,"z":0},"pathAngle":0,"waypointDistance":0,
            "hasPath":false,"blocked":false,"active":true,"canFire":true,"healthRatio":1,"searchPoints":[],"cover":null,
            "visible":[{"id":"x","position":{"x":0,"y":1,"z":-30},"distance":30,"aimError":0,"fireClear":true,"aimYaw":0}],
            "allies":[{"id":"y","position":{"x":5,"y":1,"z":0}}]}]}
            """;
        const string current = """
            {"reports":[],"observations":[{"id":"bot:a","position":{"x":0,"y":0,"z":0},"pathAngle":0,"waypointDistance":0,
            "hasPath":false,"blocked":false,"active":true,"canFire":true,"healthRatio":1,"searchPoints":[],"cover":null,
            "velocity":{"x":1,"y":0,"z":0},"observedAt":12.5,
            "incoming":[{"from":"x","kind":"shell","time":0.3,"miss":0.5,"ahead":1.2,"side":-0.4}],
            "visible":[{"id":"x","position":{"x":0,"y":1,"z":-30},"distance":30,"aimError":0,"fireClear":true,"aimYaw":0,
            "turretId":"railgun","turretModification":2,"hullId":"titan","hullModification":1,"effects":["double_damage"],
            "gunYaw":1.5,"exposure":0.25}],
            "allies":[{"id":"y","position":{"x":5,"y":1,"z":0},"health":0.5}]}]}
            """;

        var before = System.Text.Json.JsonSerializer.Deserialize<BotFrame>(old, Arena.Contracts.ArenaJson.Options)!.Observations[0];
        var after = System.Text.Json.JsonSerializer.Deserialize<BotFrame>(current, Arena.Contracts.ArenaJson.Options)!.Observations[0];

        Assert.Equal((null, 1.0, 1.0), (before.Visible[0].HullId, before.Visible[0].Exposure, before.Allies![0].Health));
        var seen = after.Visible[0];
        Assert.Equal(("railgun", 2, "titan", 1, 1.5, .25), (seen.TurretId, seen.TurretModification, seen.HullId, seen.HullModification, seen.GunYaw, seen.Exposure));
        Assert.Equal(["double_damage"], seen.Effects);
        Assert.Equal((.5, 12.5, 1.0), (after.Allies![0].Health, after.ObservedAt, after.Velocity!.X));
        Assert.Equal(new BotThreat("x", "shell", .3, .5, 1.2, -.4), Assert.Single(after.Incoming!));
        Assert.Null(before.Incoming);
    }

    [Fact]
    public async Task DamageABotDeals_ReachesItsBrain_AndADeathClearsIt()
    {
        var launcher = new FakeBotWorkerLauncher();
        await using var factory = new ArenaWebApplicationFactory { BotWorkerLauncher = launcher };
        await using var kit = new BattleTestKit(factory);
        var runtime = kit.Service<BotRuntime>();
        runtime.Options.Enabled = true;
        var host = await kit.ConnectAsync("ledger_host");
        var battle = await kit.CreateAsync(host, "DM");
        await kit.JoinAsync(host, battle, "red");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        var link = await launcher.NextLinkAsync(kit.Ct);
        await link.TickAsync(kit.Ct);
        Assert.True(runtime.TryGet(battle, out var bots));
        var (botId, seat) = bots.Seats.Single();

        runtime.ObserveDamage(battle, new BattleDamagedPayload(host.Id, 700, 940, botId, 240, 0, null, null));
        await link.TickAsync(kit.Ct);
        Assert.Equal(240, seat.Brain.DamageDealt(host.Id), 6);

        runtime.ObserveKill(battle, host.Id);
        await link.TickAsync(kit.Ct);
        Assert.Equal(0, seat.Brain.DamageDealt(host.Id));
    }

    [Fact]
    public async Task AZeroDamagePush_ReachesTheBotAsAnImpact_ButIsNoDamageDealtAndNoGrudge()
    {
        // WC-3: with friendly fire off a teammate struck by the nine RSC turrets gets a battle.damaged with damage 0 and the push
        // (RSC drops only the damage, K/battles/DamageProcessor.kt:70-75). A bot so pushed plays the push, but a push is no hurt:
        // no grudge against the pusher (the hub's impacts loop), and a bot's own push is no damage dealt (BotRuntime.ObserveDamage).
        // The same player's real hit afterwards IS a grudge, which shows the brain's choice is what the first half reads.
        var launcher = new FakeBotWorkerLauncher();
        await using var factory = new ArenaWebApplicationFactory { BotWorkerLauncher = launcher };
        await using var kit = new BattleTestKit(factory);
        var runtime = kit.Service<BotRuntime>();
        runtime.Options.Enabled = true;
        var host = await kit.ConnectAsync("push_host");
        var battle = await kit.CreateAsync(host, "DM");
        await kit.JoinAsync(host, battle, "red");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        var link = await launcher.NextLinkAsync(kit.Ct);
        await link.TickAsync(kit.Ct);
        Assert.True(runtime.TryGet(battle, out var bots));
        var (botId, seat) = bots.Seats.Single();
        var fighting = new BotVisible("a", new(0, 1, -30), 30, 0, true);
        var pusher = new BotVisible(host.Id, new(20, 1, -25), 32, .6, true);
        BotObservation Sight() => new("bot:push", Zero, 0, 10, true, false, true, true, 1, [fighting, pusher], [new(30, 0, 0)], null,
            Weapon: Smoky);
        static double Seconds() => (double)Stopwatch.GetTimestamp() / Stopwatch.Frequency; // the hub's bot clock
        Assert.Equal("a", seat.Brain.Decide(Sight(), "red", null, Seconds()).Target);

        runtime.ObserveDamage(battle, new BattleDamagedPayload(botId, 940, 940, host.Id, 0, 2887.5, new(0, 1, -5), new(0, 0, 1)));
        var reply = await link.TickAsync(kit.Ct);
        var pushedAt = Seconds();
        var afterPush = seat.Brain.Decide(Sight(), "red", null, pushedAt + 1.6).Target; // past the 1.5 s commitment to "a"
        runtime.ObserveDamage(battle, new BattleDamagedPayload(host.Id, 940, 940, botId, 0, 2887.5, new(0, 1, -5), new(0, 0, 1)));
        var dealtQueued = bots.Dealt.Count;
        await link.TickAsync(kit.Ct);
        runtime.ObserveDamage(battle, new BattleDamagedPayload(botId, 700, 940, host.Id, 240, 2887.5, new(0, 1, -5), new(0, 0, 1)));
        await link.TickAsync(kit.Ct);
        var afterHit = seat.Brain.Decide(Sight(), "red", null, pushedAt + 2.6).Target; // the next decision, inside the 3 s memory

        using var frame = JsonDocument.Parse(reply);
        var impact = Assert.Single(frame.RootElement.GetProperty("impacts").EnumerateArray());
        Assert.Equal(botId, impact.GetProperty("playerId").GetString());
        Assert.Equal(0.0, impact.GetProperty("damage").GetDouble());
        Assert.Equal(2887.5, impact.GetProperty("impulse").GetDouble(), 6);
        Assert.Equal("a", afterPush);
        Assert.Equal(0, dealtQueued);
        Assert.Equal(0, seat.Brain.DamageDealt(host.Id));
        Assert.Equal(host.Id, afterHit);
    }
}
