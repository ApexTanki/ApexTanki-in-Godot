using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// A fault in one bot's report, observation or decision costs that bot one tick, never the battle's whole bot session
/// (before: any exception in a tick removed every bot of the battle and nothing brought them back).
/// </summary>
public sealed class BotStabilityTests
{
    private static readonly TimeSpan ReplyBound = TimeSpan.FromSeconds(5);

    [Fact]
    public async Task AnObservationWithNoId_IsSkipped_AndTheOtherBotIsStillCommanded()
    {
        await using var bots = await TwoBotsAsync();
        bots.Link.Send(new
        {
            reports = Array.Empty<object>(),
            observations = new[] { Observation(null!), Observation(bots.B) },
        });

        var reply = await bots.Link.NextReplyAsync(bots.Kit.Ct).WaitAsync(ReplyBound);

        Assert.Contains(Commands(reply), c => c.GetProperty("id").GetString() == bots.B);
        Assert.Equal(2, bots.SeatedBots());
    }

    [Fact]
    public async Task AReportWithNoId_IsSkipped_AndTheOtherBotsPoseStillReachesTheHuman()
    {
        await using var bots = await TwoBotsAsync();
        bots.Link.Send(new
        {
            reports = new object[]
            {
                new { type = "pose", payload = TankStateTestData.Wire(snap: true) },
                new { id = bots.B, type = "pose", payload = TankStateTestData.Wire(snap: true) },
            },
            observations = Array.Empty<object>(),
        });

        await WsTest.ReceiveUntilAsync(bots.Host.Socket,
            f => f.Type == MessageTypes.BattleTankState && f.GetString("playerId") == bots.B, bots.Kit.Ct);
        await bots.Link.NextReplyAsync(bots.Kit.Ct).WaitAsync(ReplyBound);
        Assert.Equal(2, bots.SeatedBots());
    }

    [Fact]
    public async Task ABotWhoseDecisionThrows_GetsAnIdleCommand_AndTheOtherBotIsStillCommanded()
    {
        await using var bots = await TwoBotsAsync();
        await bots.Kit.Service<CombatService>().SpawnActiveForTestsAsync(bots.Battle, bots.A, bots.Kit.Ct);
        var broken = JsonSerializer.SerializeToNode(Observation(bots.A, active: true), ArenaJson.Options)!.AsObject();
        broken["visible"] = null; // a worker that omits its sensor list: the brain cannot decide on it
        bots.Link.Send(new { reports = Array.Empty<object>(), observations = new object[] { broken, Observation(bots.B) } });

        var reply = await bots.Link.NextReplyAsync(bots.Kit.Ct).WaitAsync(ReplyBound);

        var commands = Commands(reply);
        var idle = Assert.Single(commands, c => c.GetProperty("id").GetString() == bots.A);
        Assert.Equal(0, idle.GetProperty("throttle").GetDouble());
        Assert.False(idle.GetProperty("fire").GetBoolean());
        Assert.Contains(commands, c => c.GetProperty("id").GetString() == bots.B);
        Assert.Equal(2, bots.SeatedBots());
    }

    [Fact]
    public async Task ACommandWithNoGoal_SaysSo_SoTheWorkerDropsItsOldGoal()
    {
        await using var bots = await TwoBotsAsync();
        bots.Link.Send(new { reports = Array.Empty<object>(), observations = new[] { Observation(bots.B) } });

        var reply = await bots.Link.NextReplyAsync(bots.Kit.Ct).WaitAsync(ReplyBound);

        var command = Assert.Single(Commands(reply));
        Assert.True(command.TryGetProperty("goal", out var goal), "the goal key is missing");
        Assert.Equal(JsonValueKind.Null, goal.ValueKind);
    }

    [Theory]
    [InlineData("pose", false)]
    [InlineData("stop", false)]
    [InlineData("shot", true)]
    [InlineData("hit", true)]
    [InlineData("charge", true)]
    [InlineData("heat", true)]
    [InlineData("pickup", true)]
    [InlineData("self_destruct", true)]
    public void ABotReportInTheFinishWindow_IsDroppedExactlyWhenAHumansMessageWouldBe(string report, bool dropped)
        => Assert.Equal(dropped, WebSocketHub.IsBotReportDroppedInFinishWindow(report));

    [Fact]
    public async Task AddBot_UsesTheServersMapCatalog()
    {
        var launcher = new FakeBotWorkerLauncher();
        await using var factory = new ArenaWebApplicationFactory { BotWorkerLauncher = launcher };
        await using var kit = new BattleTestKit(factory);
        kit.Service<BotRuntime>().Options.Enabled = true;
        var host = await kit.ConnectAsync("cat_host");
        var battle = await kit.CreateAsync(host, "DM"); // polygon_summer: only the test catalog has it
        await kit.JoinAsync(host, battle, "red");

        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        var reply = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        var link = await launcher.NextLinkAsync(kit.Ct);

        Assert.Equal("bot_requested", reply.Payload.GetProperty("code").GetString());
        Assert.Equal("Polygon/map_polygon.xml", link.Start.MapFile);
    }

    [Fact]
    public void TheFaultLog_ReportsTheFirstFault_ThenOncePerInterval_WithTheCountInBetween()
    {
        var log = new BotFaultLog();
        Assert.Equal(0, log.Record("bot:a", 1_000));
        Assert.Null(log.Record("bot:a", 2_000));
        Assert.Null(log.Record("bot:a", 9_000));
        Assert.Equal(0, log.Record("bot:b", 9_500)); // another bot has its own budget
        Assert.Equal(2, log.Record("bot:a", 11_000));
        Assert.Null(log.Record("bot:a", 11_500));
    }

    [Fact]
    public void AForgottenKey_StartsAfresh_SoTheLogHoldsOnlyBotsThatExist()
    {
        var log = new BotFaultLog();
        Assert.Equal(0, log.Record("bot:gone", 1_000));
        Assert.Null(log.Record("bot:gone", 2_000));

        log.Forget("bot:gone");

        Assert.Equal(0, log.Count);
        Assert.Equal(0, log.Record("bot:gone", 2_500));
    }

    private static BotObservation Observation(string id, bool active = false)
        => new(id, new Vector3Dto(0, 0, 0), 0, 0, false, false, active, false, 1, [], [], null);

    private static JsonElement[] Commands(string reply)
        => JsonDocument.Parse(reply).RootElement.GetProperty("commands").EnumerateArray().ToArray();

    private static async Task<TwoBots> TwoBotsAsync()
    {
        var launcher = new FakeBotWorkerLauncher();
        var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = launcher };
        var kit = new BattleTestKit(factory);
        kit.Service<BotRuntime>().Options.Enabled = true;
        var host = await kit.ConnectAsync("stab_host");
        var battle = await kit.CreateAsync(host, "DM", "garadoki_summer");
        await kit.JoinAsync(host, battle, "red");
        for (var i = 0; i < 2; i++)
        {
            if (i > 0) await Task.Delay(550, kit.Ct); // the chat's flood limit, as BotPhysicsIntegrationTests waits
            await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
            var requested = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
            Assert.Equal("bot_requested", requested.Payload.GetProperty("code").GetString());
        }

        var link = await launcher.NextLinkAsync(kit.Ct);
        await link.TickAsync(kit.Ct); // the worker's first frame: both bots are seated
        for (var i = 0; i < 2; i++)
        {
            var added = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
            Assert.Equal("bot_added", added.Payload.GetProperty("code").GetString());
        }

        var roster = kit.Service<BattleService>().TryGet(battle)!;
        var ids = roster.Red.Concat(roster.Blue).Where(p => BotRuntime.IsBotId(p.Id)).Select(p => p.Id).ToArray();
        return new TwoBots(factory, kit, host, battle, link, ids[0], ids[1]);
    }

    private sealed record TwoBots(ArenaWebApplicationFactory Factory, BattleTestKit Kit, TestPlayer Host, string Battle,
        FakeBotWorkerLink Link, string A, string B) : IAsyncDisposable
    {
        public int SeatedBots()
        {
            var roster = Kit.Service<BattleService>().TryGet(Battle)!;
            return roster.Red.Concat(roster.Blue).Count(p => BotRuntime.IsBotId(p.Id));
        }

        public async ValueTask DisposeAsync()
        {
            await Kit.DisposeAsync();
            await Factory.DisposeAsync();
        }
    }
}
