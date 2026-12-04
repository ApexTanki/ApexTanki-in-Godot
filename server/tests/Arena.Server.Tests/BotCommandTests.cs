using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

[Collection(ServerCollection.Name)]
public sealed class BotCommandTests(ArenaWebApplicationFactory factory)
{
    [Theory]
    [InlineData("disabled", "bots_disabled")]
    [InlineData("mode", "bots_disabled")]
    [InlineData("command", "bots_disabled")]
    [InlineData("skill", "bots_unavailable")]
    public async Task ServerConfigurationGatesAllocation(string setting, string expected)
    {
        await using var isolated = new ArenaWebApplicationFactory();
        await using var kit = new BattleTestKit(isolated);
        var host = await kit.ConnectAsync("bot_config");
        var options = kit.Service<BotRuntime>().Options;
        options.Enabled = setting != "disabled"; // off unless configured: what is under test is each gate on its own
        if (setting == "mode") options.EnabledModes = ["CP"];
        if (setting == "command") options.AddBotCommand = false; // production: bots only fill the permanent battles, hosts cannot add them
        if (setting == "skill") options.Skill = "unlimited";
        var battle = await kit.CreateAsync(host, "TDM");
        await kit.JoinAsync(host, battle, "red");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        var reply = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        Assert.Equal(expected, reply.Payload.GetProperty("code").GetString());
        Assert.Equal(0, kit.Service<BotRuntime>().ActiveSimulations);
        Assert.Single(kit.Service<BattleService>().TryGet(battle)!.Red);
    }

    [Fact]
    public async Task LobbyCommandExplainsThatABattleIsRequired()
    {
        await using var kit = new BattleTestKit(factory);
        var player = await kit.ConnectAsync("bot_lobby");
        await WsTest.SendAsync(player.Socket, MessageTypes.ChatSend, new { text = "/addbot" }, kit.Ct);
        var reply = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, kit.Ct);
        Assert.Equal("not_in_battle", reply.Payload.GetProperty("code").GetString());
    }

    [Fact]
    public async Task VisitorCannotFillSomeoneElsesBattleWithBots()
    {
        await using var kit = new BattleTestKit(factory);
        var host = await kit.ConnectAsync("bot_owner");
        var visitor = await kit.ConnectAsync("bot_guest");
        var battle = await kit.CreateAsync(host, "TDM");
        await kit.JoinAsync(host, battle, "red");
        await kit.JoinAsync(visitor, battle, "blue");
        await WsTest.SendAsync(visitor.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        var reply = await WsTest.ReceiveTypeAsync(visitor.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        Assert.Equal("bot_host_only", reply.Payload.GetProperty("code").GetString());
        var roster = kit.Service<BattleService>().TryGet(battle)!;
        Assert.Equal(2, roster.Red.Count + roster.Blue.Count);
    }

    [Fact]
    public async Task ExtraArgumentsCannotTurnOneCommandIntoAnUnboundedAllocation()
    {
        await using var kit = new BattleTestKit(factory);
        var host = await kit.ConnectAsync("bot_count");
        var battle = await kit.CreateAsync(host, "DM");
        await kit.JoinAsync(host, battle, "red");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot 999999" }, kit.Ct);
        var reply = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        Assert.Equal("bot_usage", reply.Payload.GetProperty("code").GetString());
        Assert.Single(kit.Service<BattleService>().TryGet(battle)!.Red);
    }
}
