using System.Text.Json;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// What the bots' threat sensor needs from the server (bot plan phase 11): every player's accepted shot and railgun charge,
/// as each player's client sees them (battle.shot.fired, battle.charge.started), reaches the battle's worker in the next
/// reply — the bots' own already live in the worker, so they are not sent back.
/// </summary>
public sealed class BotThreatRelayTests
{
    private static readonly TimeSpan Bound = TimeSpan.FromSeconds(5);

    [Fact]
    public async Task APlayersShot_ReachesTheWorkerInTheNextReply()
    {
        await using var bots = await StartAsync();
        await bots.Kit.SpawnAsync(bots.Battle, bots.Host);

        await WsTest.SendAsync(bots.Host.Socket, MessageTypes.BattleShot, new
        {
            turretId = "smoky", modification = 0, muzzle = 0,
            origin = new Vector3Dto(1, 2, 3), direction = new Vector3Dto(0, 0, -1), clientTimeMs = 0,
        }, bots.Kit.Ct);
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleShotFired, bots.Kit.Ct).WaitAsync(Bound);
        var reply = await bots.TickAsync();

        var shot = Assert.Single(reply.GetProperty("shots").EnumerateArray());
        Assert.Equal((bots.Host.Id, "smoky", 3.0), (shot.GetProperty("playerId").GetString(), shot.GetProperty("turretId").GetString(),
            shot.GetProperty("origin").GetProperty("z").GetDouble()));
        Assert.Empty((await bots.TickAsync()).GetProperty("shots").EnumerateArray()); // sent once
    }

    [Fact]
    public async Task ABotsOwnShot_IsNotSentBackToItsWorker()
    {
        await using var bots = await StartAsync();

        bots.Runtime.ObserveShot(bots.Battle, new BattleShotFiredPayload(bots.Bot, "twins", 0, 0, new(0, 1, 0), new(0, 0, -1)));

        Assert.Empty((await bots.TickAsync()).GetProperty("shots").EnumerateArray());
    }

    [Fact]
    public async Task APlayersRailgunCharge_ReachesTheWorker()
    {
        await using var bots = await StartAsync();

        bots.Runtime.ObserveCharge(bots.Battle, new BattleChargeStartedPayload(bots.Host.Id, "railgun", 2));

        var charge = Assert.Single((await bots.TickAsync()).GetProperty("charges").EnumerateArray());
        Assert.Equal((bots.Host.Id, "railgun", 2), (charge.GetProperty("playerId").GetString(), charge.GetProperty("turretId").GetString(),
            charge.GetProperty("modification").GetInt32()));
    }

    [Fact]
    public async Task AMineThatBlastsABot_ReachesTheWorkerOnce_AndAHumansBlastIsItsOwnClients()
    {
        await using var bots = await StartAsync();

        bots.Runtime.ObserveMineBlast(bots.Battle, bots.Bot, new Vector3Dto(4, 1, -2), MineService.Impulse);
        bots.Runtime.ObserveMineBlast(bots.Battle, bots.Host.Id, new Vector3Dto(9, 1, 9), MineService.Impulse);
        var reply = await bots.TickAsync();

        var blast = Assert.Single(reply.GetProperty("mineBlasts").EnumerateArray());
        Assert.Equal((bots.Bot, 4.0, -2.0, MineService.Impulse), (blast.GetProperty("playerId").GetString(),
            blast.GetProperty("point").GetProperty("x").GetDouble(), blast.GetProperty("point").GetProperty("z").GetDouble(),
            blast.GetProperty("impulse").GetDouble()));
        Assert.Empty((await bots.TickAsync()).GetProperty("mineBlasts").EnumerateArray()); // sent once
    }

    private static async Task<Relay> StartAsync()
    {
        var launcher = new FakeBotWorkerLauncher();
        var factory = new ArenaWebApplicationFactory { BotWorkerLauncher = launcher };
        var kit = new BattleTestKit(factory);
        var runtime = kit.Service<BotRuntime>();
        runtime.Options.Enabled = true;
        var host = await kit.ConnectAsync("threat_host");
        var battle = await kit.CreateAsync(host, "DM");
        await kit.JoinAsync(host, battle, "red");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct);
        var link = await launcher.NextLinkAsync(kit.Ct).WaitAsync(Bound);
        await link.TickAsync(kit.Ct).WaitAsync(Bound);
        Assert.True(runtime.TryGet(battle, out var seats));
        return new Relay(factory, kit, runtime, host, battle, link, seats.Seats.Keys.Single());
    }

    private sealed record Relay(ArenaWebApplicationFactory Factory, BattleTestKit Kit, BotRuntime Runtime, TestPlayer Host,
        string Battle, FakeBotWorkerLink Link, string Bot) : IAsyncDisposable
    {
        public async Task<JsonElement> TickAsync()
            => JsonDocument.Parse(await Link.TickAsync(Kit.Ct).WaitAsync(Bound)).RootElement;

        public async ValueTask DisposeAsync()
        {
            await Kit.DisposeAsync();
            await Factory.DisposeAsync();
        }
    }
}
