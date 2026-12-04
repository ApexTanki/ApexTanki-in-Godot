using System.Diagnostics;
using System.Reflection;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;
using Xunit.Abstractions;

namespace Arena.Server.Tests.Perf;

/// <summary>
/// S1 (research perf.md §2.4 S1, §3.3): the cost of one pass of the 100 ms objective / round clock
/// (<see cref="WebSocketHub.PublishObjectiveTicksAsync"/>, driven in production by <see cref="ObjectiveTicker"/>) over many
/// battles, in process: the real services from the real composition root, with every hosted service removed so this test
/// is the only caller, 8 players per battle each with a registered connection on a <see cref="NullWebSocket"/> (the
/// fan-out costs the server's own serialisation and registry work, nothing of a transport), and every tank active with a
/// fresh pose before every tick (poses stored outside the timed region).
/// <para>
/// Printed per scenario: µs per tick (p50 / p95 / p99 / max), bytes allocated per tick on the ticking thread and in the
/// whole process, <see cref="Monitor.LockContentionCount"/>, and the frames / bytes the tick fanned out. When the hub also
/// has the goldbox clock (<c>PublishGoldTicksAsync</c>, found by reflection so this harness does not depend on it), the
/// same figures are printed for it. Only harness sanity is asserted.
/// </para>
/// </summary>
[Collection(PerfCollection.Name)]
[Trait("Category", PerfCollection.Category)]
public sealed class ObjectiveTickerPerfTests(ITestOutputHelper output)
{
    private const int PlayersPerBattle = 8;
    private const int WarmupTicks = 50;
    private const int MeasuredTicks = 1000;
    private static readonly CombatLoadout Loadout = new("smoky", 0, "hunter", 0, 1_000, "green");

    [Theory]
    [InlineData("mixed_50_battles", 50, 5, 5)]
    [InlineData("dm_tdm_only_50_battles", 50, 0, 0)]
    public async Task S1_ObjectiveAndRoundTicker_CostPerTick(string scenario, int battleCount, int cpBattles, int ctfBattles)
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(5));
        var ct = deadline.Token;
        await using var host = PerfHost.WithoutHostedServices();
        var services = host.Services;
        var battles = services.GetRequiredService<BattleService>();
        var combat = services.GetRequiredService<CombatService>();
        var tankStates = services.GetRequiredService<TankStateService>();
        var registry = services.GetRequiredService<ConnectionRegistry>();
        var hub = services.GetRequiredService<WebSocketHub>();

        var sockets = new List<NullWebSocket>();
        var players = new List<(string BattleId, string PlayerId, BattleMode Mode, int Index)>();
        for (var b = 0; b < battleCount; b++)
        {
            var mode = b < cpBattles ? "CP" : b < cpBattles + ctfBattles ? "CTF" : b % 2 == 0 ? "TDM" : "DM";
            var created = battles.Create($"perf-host-{b}", new CreateBattleRequest(TestMaps.Default, mode, 16, null, null,
                AutoBalance: false), creatorRank: 5);
            Assert.NotNull(created.Battle);
            var battleId = created.Battle!.Id;
            for (var p = 0; p < PlayersPerBattle; p++)
            {
                var playerId = $"perf-{b:D2}-{p}";
                var joined = battles.Join(new PlayerRefDto(playerId, playerId), battleId, p % 2 == 0 ? Team.Red : Team.Blue, playerRank: 5);
                Assert.Null(joined.ErrorCode);
                combat.SeedCombatant(battleId, playerId, Loadout);
                await combat.SpawnActiveForTestsAsync(battleId, playerId, ct);
                var socket = new NullWebSocket();
                sockets.Add(socket);
                registry.Register(new PlayerConnection(socket, playerId, playerId, DateTime.UtcNow.AddHours(1)));
                players.Add((battleId, playerId, created.Battle.Mode, p));
            }
        }

        var seq = new Dictionary<string, int>(StringComparer.Ordinal);
        var clock = Stopwatch.StartNew();
        void StorePoses()
        {
            foreach (var (battleId, playerId, mode, index) in players)
            {
                var next = seq.GetValueOrDefault(playerId) + 1;
                seq[playerId] = next;
                // CP: on point A (the synthetic catalog's origin), so the point job has occupants; the rest spread out.
                var x = mode == BattleMode.CP ? index * 0.5 : 20.0 + index * 6.0;
                var state = new BattleTankStatePayload(playerId, next, 1, next == 1, (int)clock.ElapsedMilliseconds,
                    new Vector3Dto(x, 0, 0), new QuaternionDto(0, 0, 0, 1), new Vector3Dto(0, 0, 0), new Vector3Dto(0, 0, 0),
                    0, 0, 0, 0);
                tankStates.TryStore(battleId, state);
            }
        }

        var objective = await MeasureAsync(() => hub.PublishObjectiveTicksAsync(), StorePoses, sockets);
        var goldMethod = typeof(WebSocketHub).GetMethod("PublishGoldTicksAsync", BindingFlags.Public | BindingFlags.Instance, Type.EmptyTypes);
        object? gold = null;
        if (goldMethod is not null && goldMethod.ReturnType == typeof(Task))
        {
            gold = await MeasureAsync(() => (Task)goldMethod.Invoke(hub, null)!, StorePoses, sockets);
        }

        PerfReport.Publish(output, "S1_" + scenario, new
        {
            test = "S1 objective / round ticker",
            scenario,
            environment = PerfReport.RunEnvironment(),
            battles = battleCount,
            cpBattles,
            ctfBattles,
            players = players.Count,
            ticks = MeasuredTicks,
            publishObjectiveTicks = objective,
            publishGoldTicks = gold,
        });
        Assert.Equal(battleCount * PlayersPerBattle, players.Count);
    }

    /// <summary>
    /// <see cref="WarmupTicks"/> untimed passes, then <see cref="MeasuredTicks"/> timed ones; the pose refresh between two
    /// passes is outside every figure. The per-thread allocation is exact when the pass completes on the calling thread
    /// (every NullWebSocket write completes synchronously); the process-wide one also counts any other thread of the host
    /// during the pass (nothing else runs: every hosted service is removed).
    /// </summary>
    private static async Task<object> MeasureAsync(Func<Task> tick, Action between, IReadOnlyList<NullWebSocket> sockets)
    {
        for (var i = 0; i < WarmupTicks; i++)
        {
            between();
            await tick();
        }

        var micros = new List<double>(MeasuredTicks);
        var threadBytes = new List<double>(MeasuredTicks);
        var framesBefore = sockets.Sum(s => s.Frames);
        var bytesBefore = sockets.Sum(s => s.Bytes);
        long processBytes = 0;
        long contentions = 0;
        for (var i = 0; i < MeasuredTicks; i++)
        {
            between();
            var processBefore = GC.GetTotalAllocatedBytes(precise: true);
            var contentionBefore = Monitor.LockContentionCount;
            var allocatedBefore = GC.GetAllocatedBytesForCurrentThread();
            var started = Stopwatch.GetTimestamp();
            await tick();
            var elapsed = Stopwatch.GetElapsedTime(started);
            threadBytes.Add(GC.GetAllocatedBytesForCurrentThread() - allocatedBefore);
            contentions += Monitor.LockContentionCount - contentionBefore;
            processBytes += GC.GetTotalAllocatedBytes(precise: true) - processBefore;
            micros.Add(elapsed.TotalMilliseconds * 1000.0);
        }

        return new
        {
            microsPerTick = PerfReport.Percentiles(micros),
            threadAllocatedBytesPerTick = PerfReport.Percentiles(threadBytes),
            processAllocatedBytesPerTick = Math.Round((double)processBytes / MeasuredTicks, 1),
            lockContentions = contentions,
            framesPerTick = Math.Round((double)(sockets.Sum(s => s.Frames) - framesBefore) / MeasuredTicks, 2),
            bytesPerTick = Math.Round((double)(sockets.Sum(s => s.Bytes) - bytesBefore) / MeasuredTicks, 1),
        };
    }
}
