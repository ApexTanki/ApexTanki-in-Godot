using System.Diagnostics;
using System.Text.Json;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

// Requires the configured Godot 4.x executable and imported project assets.
[Trait("Category", "BotPhysics")]
public sealed class BotPhysicsIntegrationTests
{
    [Fact]
    public async Task ChatCommandCreatesReplicatedPhysicsBotsAndCleansUpWhenHumansLeave()
    {
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        await using var kit = new BattleTestKit(factory);
        kit.Service<BotRuntime>().Options.Enabled = true; // off unless configured
        var host = await kit.ConnectAsync("bot_host");
        var viewer = await kit.ConnectAsync("bot_view");
        var battle = await kit.CreateAsync(host, "TDM", "garadoki_summer", proBattle: true, bonuses: false);
        await kit.JoinAsync(host, battle, "red");
        await kit.JoinAsync(viewer, battle, "blue");
        var firstId = "";
        for (var i = 0; i < 2; i++)
        {
            await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
            var reply = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
            Assert.Equal("bot_requested", reply.Payload.GetProperty("code").GetString());
            var added = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct); // once the worker runs
            Assert.Equal("bot_added", added.Payload.GetProperty("code").GetString());
            await Task.Delay(550, kit.Ct);
        }
        var roster = kit.Service<BattleService>().TryGet(battle)!;
        var botIds = roster.Red.Concat(roster.Blue).Where(p => p.Id.StartsWith("bot:")).Select(p => p.Id).ToHashSet();
        Assert.Equal(2, botIds.Count);
        Assert.All(roster.Red.Concat(roster.Blue).Where(p => botIds.Contains(p.Id)), p => Assert.StartsWith("[BOT] ", p.Username));
        firstId = botIds.First();
        var start = Stopwatch.StartNew();
        var poses = new Dictionary<string, List<Vector3Dto>>();
        var arrivalsMs = new Dictionary<string, List<(double At, double Speed)>>();
        var shots = 0;
        while (start.Elapsed < TimeSpan.FromSeconds(20))
        {
            var frame = await WsTest.ReceiveFrameAsync(viewer.Socket, kit.Ct);
            if (frame.Type == MessageTypes.BattleShotFired && botIds.Contains(frame.Payload.GetProperty("playerId").GetString()!)) shots++;
            if (frame.Type != MessageTypes.BattleTankState) continue;
            var id = frame.Payload.GetProperty("playerId").GetString()!;
            if (!botIds.Contains(id)) continue;
            if (!poses.TryGetValue(id, out var list)) poses[id] = list = [];
            var p = frame.Payload.GetProperty("position");
            list.Add(new(p.GetProperty("x").GetDouble(), p.GetProperty("y").GetDouble(), p.GetProperty("z").GetDouble()));
            var v = frame.Payload.GetProperty("linearVelocity");
            var speed = Math.Sqrt(Math.Pow(v.GetProperty("x").GetDouble(), 2) + Math.Pow(v.GetProperty("z").GetDouble(), 2));
            if (!arrivalsMs.TryGetValue(id, out var arrivals)) arrivalsMs[id] = arrivals = [];
            arrivals.Add((start.Elapsed.TotalMilliseconds, speed));
        }
        Assert.Equal(2, poses.Count);
        Assert.All(poses.Values, p => Assert.True(p.Count > 20, $"Only {p.Count} replicated poses"));
        Assert.Contains(poses.Values, p => p.Any(q => BotBrain.Distance(p[0], q) > 2));
        // While a bot drives, its poses reach the players at the player's own cadence (~20 Hz), not only when its controls
        // change: before the worker polled its senders every physics tick, a driving bot could go silent for seconds.
        var drove = 0;
        foreach (var (id, arrivals) in arrivalsMs)
        {
            var gaps = new List<double>();
            for (var i = 1; i < arrivals.Count; i++)
                if (arrivals[i].Speed > 1 && arrivals[i - 1].Speed > 1) gaps.Add(arrivals[i].At - arrivals[i - 1].At);
            if (gaps.Count < 20) continue;
            drove++;
            var prompt = gaps.Count(g => g <= 150);
            Assert.True(prompt >= gaps.Count * 0.8, $"{id}: only {prompt} of {gaps.Count} driving pose gaps were <= 150 ms");
        }
        Assert.True(drove > 0, "no bot drove long enough to measure its pose cadence");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleLeave, new { }, kit.Ct);
        await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleLeft, kit.Ct);
        await WsTest.SendAsync(viewer.Socket, MessageTypes.BattleLeave, new { }, kit.Ct);
        await WsTest.ReceiveTypeAsync(viewer.Socket, MessageTypes.BattleLeft, kit.Ct);
        for (var i = 0; i < 60 && kit.Service<BotRuntime>().ActiveSimulations > 0; i++) await Task.Delay(50, kit.Ct);
        Assert.Equal(0, kit.Service<BotRuntime>().ActiveSimulations);
        Assert.Null(kit.Service<CombatService>().TryGetCombatant(firstId));
    }
}
