using System.Diagnostics;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;
using Xunit.Abstractions;

namespace Arena.Server.Tests.Perf;

/// <summary>
/// S5 (research perf.md S5; perf pass of 2026-09-24): one pass of the 50 ms combat clock — <see cref="BurnTicker.TickOnceAsync"/>,
/// the burns, repairs, respawns and garage countdowns — over 50 battles × 8 combatants, in process with every hosted service
/// removed. Two states: every tank active and nothing burning, repairing, dying or changing equipment (the idle case), then
/// one tank per battle dead and waiting for its respawn. The pass runs marked as a clock pass once
/// (<see cref="WebSocketHub.BeginClockPass"/>), as the hosted loop runs it. Printed: µs and bytes allocated on the ticking
/// thread per pass. Only harness sanity is asserted.
/// </summary>
[Collection(PerfCollection.Name)]
[Trait("Category", PerfCollection.Category)]
public sealed class CombatClockPerfTests(ITestOutputHelper output)
{
    private const int Battles = 50;
    private const int PlayersPerBattle = 8;
    private const int WarmupPasses = 200;
    private const int MeasuredPasses = 2000;

    [Fact]
    public async Task S5_CombatClock_CostPerPass()
    {
        await using var host = PerfHost.WithoutHostedServices();
        var battles = host.Services.GetRequiredService<BattleService>();
        var combat = host.Services.GetRequiredService<CombatService>();
        var hub = host.Services.GetRequiredService<WebSocketHub>();
        var ticker = new BurnTicker(hub, NullLogger<BurnTicker>.Instance);
        hub.BeginClockPass();
        var firstOfBattle = new List<string>(Battles);
        for (var b = 0; b < Battles; b++)
        {
            var created = battles.Create($"s5-host-{b}", new CreateBattleRequest(TestMaps.Default, "TDM", 16, null, null, AutoBalance: false),
                creatorRank: 5);
            Assert.NotNull(created.Battle);
            for (var p = 0; p < PlayersPerBattle; p++)
            {
                var id = $"s5-{b:D2}-{p}";
                Assert.Null(battles.Join(new PlayerRefDto(id, id), created.Battle!.Id, p % 2 == 0 ? Team.Red : Team.Blue, playerRank: 5).ErrorCode);
                combat.SeedCombatant(created.Battle.Id, id, new CombatLoadout("smoky", 0, "hunter", 0, 1_000, "green"));
                await combat.SpawnActiveForTestsAsync(created.Battle.Id, id, CancellationToken.None);
                if (p == 0) firstOfBattle.Add(id);
            }
        }

        var idle = await MeasureAsync(ticker);
        foreach (var id in firstOfBattle)
        {
            Assert.NotNull(combat.SelfDestruct(id));
        }

        var respawnPending = await MeasureAsync(ticker);
        PerfReport.Publish(output, "S5_combat_clock", new
        {
            test = "S5 combat clock per pass",
            environment = PerfReport.RunEnvironment(),
            combatants = Battles * PlayersPerBattle,
            passes = MeasuredPasses,
            idle,
            respawnPending,
        });
        Assert.Equal(Battles, firstOfBattle.Count);
    }

    private static async Task<object> MeasureAsync(BurnTicker ticker)
    {
        for (var i = 0; i < WarmupPasses; i++)
        {
            await ticker.TickOnceAsync(CancellationToken.None);
        }

        var micros = new List<double>(MeasuredPasses);
        var bytes = new List<double>(MeasuredPasses);
        for (var i = 0; i < MeasuredPasses; i++)
        {
            var before = GC.GetAllocatedBytesForCurrentThread();
            var started = Stopwatch.GetTimestamp();
            await ticker.TickOnceAsync(CancellationToken.None);
            micros.Add(Stopwatch.GetElapsedTime(started).TotalMilliseconds * 1000.0);
            bytes.Add(GC.GetAllocatedBytesForCurrentThread() - before);
        }

        return new { microsPerPass = PerfReport.Percentiles(micros), threadAllocatedBytesPerPass = PerfReport.Percentiles(bytes) };
    }
}
