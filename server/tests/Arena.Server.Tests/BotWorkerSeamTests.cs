using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The physics worker behind <see cref="IBotWorkerLauncher"/>: with a fake worker in its place the whole bot path — the
/// <c>/addbot</c> command, the session loop and the hub's tick — runs in the ordinary test host, with no Godot process.
/// </summary>
public sealed class BotWorkerSeamTests
{
    [Fact]
    public async Task AddBot_StartsAWorkerForTheBattlesMap_AndSeatsTheBot()
    {
        var launcher = new FakeBotWorkerLauncher();
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = launcher };
        await using var kit = new BattleTestKit(factory);
        kit.Service<BotRuntime>().Options.Enabled = true;
        var host = await kit.ConnectAsync("seam_host");
        var battle = await kit.CreateAsync(host, "DM", "garadoki_summer");
        await kit.JoinAsync(host, battle, "red");

        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        var requested = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        var link = await launcher.NextLinkAsync(kit.Ct);
        await link.TickAsync(kit.Ct);
        var added = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);

        Assert.Equal("bot_requested", requested.Payload.GetProperty("code").GetString());
        Assert.Equal("bot_added", added.Payload.GetProperty("code").GetString());
        Assert.Equal(battle, link.Start.BattleId);
        Assert.True(new MapCatalog().TryGet("garadoki_summer", out var map));
        Assert.Equal(map.MapFile, link.Start.MapFile);
        var roster = kit.Service<BattleService>().TryGet(battle)!;
        Assert.Single(roster.Red.Concat(roster.Blue), p => BotRuntime.IsBotId(p.Id));
    }

    [Fact]
    public async Task APoseTheWorkerReports_ReachesTheHumanAsTheBotsTankState()
    {
        var launcher = new FakeBotWorkerLauncher();
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = launcher };
        await using var kit = new BattleTestKit(factory);
        kit.Service<BotRuntime>().Options.Enabled = true;
        var host = await kit.ConnectAsync("seam_view");
        var battle = await kit.CreateAsync(host, "DM", "garadoki_summer");
        await kit.JoinAsync(host, battle, "red");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct); // bot_requested
        var link = await launcher.NextLinkAsync(kit.Ct);
        await link.TickAsync(kit.Ct);
        await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct); // bot_added
        var roster = kit.Service<BattleService>().TryGet(battle)!;
        var botId = roster.Red.Concat(roster.Blue).Single(p => BotRuntime.IsBotId(p.Id)).Id;

        link.Send(new
        {
            reports = new[] { new { id = botId, type = "pose", payload = TankStateTestData.Wire(snap: true) } },
            observations = Array.Empty<object>(),
        });

        var relayed = await WsTest.ReceiveUntilAsync(host.Socket,
            f => f.Type == MessageTypes.BattleTankState && f.GetString("playerId") == botId, kit.Ct);
        Assert.Equal(TankStateTestData.SamplePosition.X, relayed.Payload.GetProperty("position").GetProperty("x").GetDouble());
        var answer = await link.NextReplyAsync(kit.Ct);
        Assert.Contains("\"commands\":", answer);
    }
}
