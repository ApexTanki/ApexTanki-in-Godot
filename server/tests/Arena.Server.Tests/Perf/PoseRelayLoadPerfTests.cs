using System.Collections.Concurrent;
using System.Text.Json;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;
using Xunit.Abstractions;

namespace Arena.Server.Tests.Perf;

/// <summary>
/// S4 (research perf.md §2.4 S4, §3.3): 16 clients on real sockets in one battle, each streaming <c>battle.tank.state</c> at
/// the client's 20 Hz (docs/PROTOCOL.md "Tank state: assumptions") for 10 s, against the real <c>Program</c> on Kestrel with
/// every hosted service running. Every sender records the exact <see cref="PerfClock"/> time of each pose it sends, keyed
/// by (its player id, <c>seq</c>) — one clock shared by all clients of this process — and every relayed pose carries both
/// keys, so the arrival minus that time is the relay latency. (The wire's <c>sentMs</c> is an integer, so it is not used:
/// its truncation would bias every sample upwards by 0-1 ms.)
/// <para>
/// Printed: relay latency (p50 / p95 / p99 / max ms), poses relayed against the 16 × 15 × 20 × 10 s possible, and the
/// process counters of the measured window — CPU ms, allocations, <see cref="Monitor.LockContentionCount"/>, collections.
/// The counters are the whole test process: the server AND the 16 clients' own sockets and JSON, which are the same work
/// before and after a server change, so the difference between two runs is the server's. Run in Release (the report says
/// which configuration it measured). Only harness sanity is asserted.
/// </para>
/// </summary>
[Collection(PerfCollection.Name)]
[Trait("Category", PerfCollection.Category)]
public sealed class PoseRelayLoadPerfTests(ITestOutputHelper output)
{
    private const int Clients = 16;
    private const int PoseHz = 20;
    private static readonly TimeSpan Warmup = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan Measured = TimeSpan.FromSeconds(10);

    [Fact]
    public async Task S4_SixteenClientsAt20Hz_RelayLatencyAndServerCost()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(3));
        var ct = deadline.Token;
        await using var host = PerfHost.UseKestrelHost();
        var baseUri = host.ServerAddress();
        using var http = new HttpClient { BaseAddress = baseUri };
        var combat = host.Services.GetRequiredService<CombatService>();

        var measuring = 0;
        var latencies = new ConcurrentQueue<double>();
        var relayed = 0L;
        var unmatched = 0L;
        var sentAt = new ConcurrentDictionary<(string PlayerId, int Seq), double>();
        void OnFrame(PerfClient _, WsFrame frame, double at)
        {
            if (frame.Type != MessageTypes.BattleTankState || Volatile.Read(ref measuring) == 0) return;
            Interlocked.Increment(ref relayed);
            // The exact send time the sender recorded, not the wire's integer sentMs: truncating it would add a uniform
            // 0-1 ms to every sample (0.5 ms on average), a quarter or more of a ~1-2 ms relay latency.
            if (frame.Payload.TryGetProperty("playerId", out var player) && player.ValueKind == JsonValueKind.String
                && frame.Payload.TryGetProperty("seq", out var seq) && seq.TryGetInt32(out var seqValue)
                && sentAt.TryGetValue((player.GetString()!, seqValue), out var sent))
            {
                latencies.Enqueue(at - sent);
            }
            else
            {
                Interlocked.Increment(ref unmatched);
            }
        }

        var clients = new List<PerfClient>();
        try
        {
            for (var i = 0; i < Clients; i++)
            {
                clients.Add(await PerfClient.ConnectAsync(http, baseUri, $"s4c{i:D2}", ct, OnFrame));
            }

            await clients[0].SendAsync(MessageTypes.BattleCreate,
                new { mapId = TestMaps.Default, mode = "TDM", maxPlayers = Clients, autoBalance = false }, ct);
            var created = await clients[0].NextAsync(f => f.Type == MessageTypes.BattleCreated, ct);
            var battleId = created.Frame.Payload.GetProperty("battle").GetProperty("id").GetString()!;
            for (var i = 0; i < Clients; i++)
            {
                await clients[i].SendAsync(MessageTypes.BattleJoin, new { battleId, team = i % 2 == 0 ? "red" : "blue" }, ct);
                await clients[i].NextAsync(f => f.Type == MessageTypes.BattleJoined, ct);
                await combat.SpawnActiveForTestsAsync(battleId, clients[i].Id, ct);
            }

            using var stop = CancellationTokenSource.CreateLinkedTokenSource(ct);
            var senders = clients.Select((client, index) => SendPosesAsync(client, index, sentAt, stop.Token)).ToArray();
            await Task.Delay(Warmup, ct);
            var counters = ProcessCounters.Start();
            Volatile.Write(ref measuring, 1);
            await Task.Delay(Measured, ct);
            Volatile.Write(ref measuring, 0);
            var process = counters.Stop();
            await stop.CancelAsync();
            await Task.WhenAll(senders.Select(t => t.ContinueWith(_ => { }, TaskScheduler.Default)));

            var possible = (long)Clients * (Clients - 1) * PoseHz * (long)Measured.TotalSeconds;
            PerfReport.Publish(output, "S4_pose_relay_load", new
            {
                test = "S4 pose relay load",
                environment = PerfReport.RunEnvironment(),
                clients = Clients,
                poseHz = PoseHz,
                measuredSeconds = Measured.TotalSeconds,
                relayLatencyMs = PerfReport.Percentiles(latencies.ToArray()),
                posesRelayed = Interlocked.Read(ref relayed),
                posesWithoutSendTime = Interlocked.Read(ref unmatched),
                posesPossible = possible,
                process,
            });
            Assert.True(Interlocked.Read(ref relayed) > possible / 2,
                $"only {Interlocked.Read(ref relayed)} of {possible} poses were relayed: the harness did not run as designed");
        }
        finally
        {
            foreach (var client in clients) await client.DisposeAsync();
        }
    }

    /// <summary>
    /// One client's 20 Hz stream: a tank driving a circle, the first state a snap, <c>sentMs</c> on the shared clock. The
    /// exact send time of every (player, seq) is recorded in <paramref name="sentAt"/> before the frame leaves, so an
    /// arrival can never look it up too early.
    /// </summary>
    private static async Task SendPosesAsync(PerfClient client, int index,
        ConcurrentDictionary<(string PlayerId, int Seq), double> sentAt, CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(1000.0 / PoseHz));
        var seq = 0;
        try
        {
            while (await timer.WaitForNextTickAsync(ct))
            {
                seq++;
                var angle = index * 0.4 + seq * 0.04;
                var now = PerfClock.NowMs;
                sentAt[(client.Id, seq)] = now;
                await client.SendAsync(MessageTypes.BattleTankState, PerfPose.Request(seq, 1, seq == 1, now,
                    20.0 * Math.Cos(angle) + index * 3.0, 20.0 * Math.Sin(angle), angle), ct);
            }
        }
        catch (OperationCanceledException)
        {
            // the measurement is over
        }
    }
}
