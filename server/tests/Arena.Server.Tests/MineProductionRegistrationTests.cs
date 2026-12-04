using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Options;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild wiring (docs/SUPPLIES_SPEC.md §3.6): the real startup registers one <see cref="MineService"/> shared by
/// the hub and the supply service, one <see cref="BattleSupplyService"/> the hub uses, and the <see cref="MineTicker"/> clock;
/// and the sweeper forgets a removed battle's mines.
/// </summary>
public sealed class MineProductionRegistrationTests
{
    [Fact]
    public async Task RealStartup_RegistersTheMineClock_AndOneMineServiceAndSupplyServiceForEveryone()
    {
        await using var host = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        using var _ = host.CreateClient();
        Assert.Contains(host.Services.GetServices<IHostedService>(), service => service is MineTicker);
        Assert.Same(host.Services.GetRequiredService<MineService>(), host.Services.GetRequiredService<WebSocketHub>().Mines);
        Assert.NotNull(host.Services.GetRequiredService<BattleSupplyService>());
        Assert.Equal(TimeSpan.FromMilliseconds(50), MineTicker.Interval);
    }

    [Fact]
    public async Task Sweeper_ForgetsTheMinesOfTheBattleItRemoves()
    {
        var clock = new FakeTimeProvider();
        var battles = new BattleService(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = 60 }, clock);
        var mines = new MineService(clock);
        var sweeper = new BattleSweeper(battles, new ConnectionRegistry(), NullLogger<BattleSweeper>.Instance, clock, mines: mines);
        var battle = battles.Create("p-host", TestMaps.Default, "TDM", 4).Battle!;
        var alice = new PlayerRefDto("p-alice", "Alice");
        battles.Join(alice, battle.Id, Team.Red);
        mines.CommitPlacement(battle.Id, alice.Id, Team.Red, new Vector3Dto(0, 0, 0));
        battles.Leave(alice.Id);

        clock.AdvanceSeconds(61);
        await sweeper.SweepOnceAsync(CancellationToken.None);

        Assert.Null(battles.TryGet(battle.Id));
        Assert.Equal(0, mines.CountOf(battle.Id));
        Assert.False(mines.HasMines);
    }
}
