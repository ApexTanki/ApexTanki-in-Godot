using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The gold box's wiring (goldbox port): the real startup registers the embedded region catalog, one
/// <see cref="GoldBoxService"/> shared by the hub and the supply service, and the <see cref="GoldTicker"/> clock; and the
/// sweeper forgets a removed battle's gold boxes.
/// </summary>
public sealed class GoldBoxProductionRegistrationTests
{
    [Fact]
    public async Task RealStartup_RegistersTheGoldClock_AndLoadsTheShippedGoldRegions()
    {
        await using var host = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        using var _ = host.CreateClient();
        Assert.Contains(host.Services.GetServices<IHostedService>(), service => service is GoldTicker);
        var catalog = host.Services.GetRequiredService<BonusRegionCatalog>();
        Assert.Equal(12, catalog.GoldRegions("garadoki_summer", BattleMode.DM).Length);   // map_garadoki.xml: 12 crystal_100 regions
        Assert.Same(host.Services.GetRequiredService<GoldBoxService>(), host.Services.GetRequiredService<WebSocketHub>().Gold);
    }

    [Fact]
    public async Task Sweeper_ForgetsTheGoldBoxesOfTheBattleItRemoves()
    {
        var clock = new FakeTimeProvider();
        var battles = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = 60 }, clock);
        var gold = new GoldBoxService(TestMaps.BonusRegions(), clock, () => 0.0);
        var sweeper = new BattleSweeper(battles, new ConnectionRegistry(), NullLogger<BattleSweeper>.Instance, clock, gold: gold);
        var battle = battles.Create("p-host", TestMaps.Default, "TDM", 4).Battle!;
        var alice = new PlayerRefDto("p-alice", "Alice");
        battles.Join(alice, battle.Id, Team.Red);
        gold.ApplyFund(battles.TryGet(battle.Id)!, 140);
        Assert.NotNull(gold.Snapshot(battle.Id));
        battles.Leave(alice.Id);

        clock.AdvanceSeconds(61);
        await sweeper.SweepOnceAsync(CancellationToken.None);

        Assert.Null(battles.TryGet(battle.Id));
        Assert.Null(gold.Snapshot(battle.Id));
    }
}
