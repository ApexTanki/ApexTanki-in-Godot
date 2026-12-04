using System.Diagnostics;
using System.Text.Json;
using Arena.Contracts;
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
/// S4, the server's own share (perf pass of 2026-09-24): what one inbound <c>battle.tank.state</c> costs the server — what
/// the receive loop does once the frame's bytes are in (the UTF-8 check, then <see cref="WebSocketHub.DispatchAsync"/>),
/// the relay to the 15 other members included. Every member sits on a <see cref="NullWebSocket"/>, whose writes complete
/// at once, so the whole path runs on the calling thread and its allocations are exactly the server's
/// (<see cref="GC.GetAllocatedBytesForCurrentThread"/>) — <c>PoseRelayLoadPerfTests</c> measures the whole process, its
/// 16 in-process clients included. 16 players take turns, one pose each per 50 ms round (20 Hz each, inside the token
/// bucket), after warm-up rounds. Printed: µs and bytes per pose, and the frames relayed against those expected. Only
/// harness sanity is asserted.
/// </summary>
[Collection(PerfCollection.Name)]
[Trait("Category", PerfCollection.Category)]
public sealed class PoseServerPathPerfTests(ITestOutputHelper output)
{
    private const int Players = 16;
    private const int WarmupRounds = 20;
    private const int MeasuredRounds = 100;
    private static readonly TimeSpan Round = TimeSpan.FromMilliseconds(50);

    [Fact]
    public async Task S4_ServerPath_PerInboundPose()
    {
        await using var host = PerfHost.WithoutHostedServices();
        var battles = host.Services.GetRequiredService<BattleService>();
        var registry = host.Services.GetRequiredService<ConnectionRegistry>();
        var hub = host.Services.GetRequiredService<WebSocketHub>();
        var combat = host.Services.GetRequiredService<CombatService>();
        var created = battles.Create("s4path-host", new CreateBattleRequest(TestMaps.Default, "TDM", 16, null, null, AutoBalance: false),
            creatorRank: 5);
        Assert.NotNull(created.Battle);
        var battleId = created.Battle!.Id;
        var connections = new List<PlayerConnection>(Players);
        var sockets = new List<NullWebSocket>(Players);
        for (var p = 0; p < Players; p++)
        {
            var id = $"s4path-{p:D2}";
            Assert.Null(battles.Join(new PlayerRefDto(id, id), battleId, p % 2 == 0 ? Team.Red : Team.Blue, playerRank: 5).ErrorCode);
            combat.SeedCombatant(battleId, id, new CombatLoadout("smoky", 0, "hunter", 0, 1_000, "green"));
            await combat.SpawnActiveForTestsAsync(battleId, id, CancellationToken.None);
            var socket = new NullWebSocket();
            sockets.Add(socket);
            var connection = new PlayerConnection(socket, id, id, DateTime.UtcNow.AddHours(1));
            registry.Register(connection);
            connections.Add(connection);
        }

        var seq = new int[Players];
        var micros = new List<double>(Players * MeasuredRounds);
        var bytes = new List<double>(Players * MeasuredRounds);
        long framesBefore = 0;
        for (var round = 0; round < WarmupRounds + MeasuredRounds; round++)
        {
            if (round == WarmupRounds) framesBefore = sockets.Sum(s => s.Frames);
            for (var p = 0; p < Players; p++)
            {
                // The frame a client sends, built outside the timed region.
                var frame = JsonSerializer.SerializeToUtf8Bytes(new WsOutboundEnvelope(MessageTypes.BattleTankState,
                    PerfPose.Request(++seq[p], 1, false, seq[p] * 50.0, 10.0 + p, 20.0 + (seq[p] * 0.1), 0.2)), ArenaJson.Options);
                var before = GC.GetAllocatedBytesForCurrentThread();
                var started = Stopwatch.GetTimestamp();
                var utf8 = new ReadOnlyMemory<byte>(frame);
                Assert.True(System.Text.Unicode.Utf8.IsValid(utf8.Span));
                await hub.DispatchAsync(connections[p], utf8, CancellationToken.None);
                var elapsed = Stopwatch.GetElapsedTime(started);
                var allocated = GC.GetAllocatedBytesForCurrentThread() - before;
                if (round >= WarmupRounds)
                {
                    micros.Add(elapsed.TotalMilliseconds * 1000.0);
                    bytes.Add(allocated);
                }
            }

            await Task.Delay(Round);
        }

        var relayed = sockets.Sum(s => s.Frames) - framesBefore;
        PerfReport.Publish(output, "S4_pose_server_path", new
        {
            test = "S4 server path per inbound pose",
            environment = PerfReport.RunEnvironment(),
            players = Players,
            poses = micros.Count,
            framesRelayed = relayed,
            framesExpected = micros.Count * (Players - 1),
            microsPerPose = PerfReport.Percentiles(micros),
            threadAllocatedBytesPerPose = PerfReport.Percentiles(bytes),
        });
        Assert.Equal(Players * MeasuredRounds, micros.Count);
    }
}
