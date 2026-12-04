using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;
using Xunit.Abstractions;

namespace Arena.Server.Tests.Perf;

/// <summary>
/// S3 (research perf.md §2.4 S3, §3.3): does one stalled peer delay the server clocks of OTHER battles? The real
/// <c>Program</c> on Kestrel with the production <see cref="ConnectionRegistry"/> (its 10 s per-peer send bound) and every
/// hosted ticker running, three battles:
/// <list type="bullet">
/// <item>A, CP: a flooder and a peer that completes the handshake over a 1 KB receive buffer and then never reads (the
/// <c>StalledPeerTests</c> client). The flooder self-destructs (so A's respawn broadcast also meets the stalled peer 7 s
/// later) and then sends 800 <c>battle.shot.stop</c> of 15 KB, which fills every buffer towards the stalled peer;</item>
/// <item>B, CP: one healthy watcher — the objective clock broadcasts <c>battle.objectives</c> to B every 100 ms tick, so
/// the gaps between its arrivals show any wait of that clock (the ObjectiveTicker awaits each battle's broadcast in turn,
/// WebSocketHub.Objectives.cs);</item>
/// <item>C, TDM: a victim that self-destructs at the same moment as A's flooder, and an observer: the time from its
/// <c>battle.killed</c> to its <c>battle.respawned</c> (<c>CombatService.RespawnDelayMs</c>, 7 000 ms by the server's own sequence)
/// shows any wait of the lifecycle clock (BurnTicker → PublishLifecycleTicksAsync).</item>
/// </list>
/// Printed: B's objective inter-arrival before and during the stall (p50 / p95 / p99 / max, and every gap over 150 ms, the
/// ASSUMPTION target of perf.md §3.3 S3), the longest gap and where it began, the frames B got against the 100 ms clock's
/// count, C's respawn latency, and when the stalled peer was dropped. The during-stall gaps are bounded on both sides — the
/// first from B's last baseline frame, the last up to the end of the observation — because a clock that stops at the stall
/// and resumes later otherwise leaves only its clean cadence after the restart (the first version of this test did exactly
/// that and read a 10 s freeze as "largest gap 113 ms"). Only harness sanity is asserted.
/// </summary>
[Collection(PerfCollection.Name)]
[Trait("Category", PerfCollection.Category)]
public sealed class TickerStallCouplingPerfTests(ITestOutputHelper output)
{
    private const int FloodFrames = 800;
    private const int FloodTurretIdLength = 15_000;
    private static readonly TimeSpan Baseline = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan Observe = TimeSpan.FromSeconds(22);
    private const double GapTargetMs = 150.0;

    /// <summary>The objective / round clock's period (<c>ObjectiveTicker</c>'s <c>PeriodicTimer</c>, ObjectiveTicker.cs:10).</summary>
    private const double ObjectiveTickMs = 100.0;

    [Fact]
    public async Task S3_OneStalledPeer_AgainstTheClocksOfOtherBattles()
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(3));
        var ct = deadline.Token;
        await using var host = PerfHost.UseKestrelHost();
        var baseUri = host.ServerAddress();
        using var http = new HttpClient { BaseAddress = baseUri };
        var combat = host.Services.GetRequiredService<CombatService>();

        var objectivesAtB = new ArrivalLog();
        await using var flooder = await PerfClient.ConnectAsync(http, baseUri, "s3flood", ct);
        await using var watcher = await PerfClient.ConnectAsync(http, baseUri, "s3watch", ct, (_, frame, at) =>
        {
            if (frame.Type == MessageTypes.BattleObjectives) objectivesAtB.Add(at);
        });
        await using var victim = await PerfClient.ConnectAsync(http, baseUri, "s3victim", ct);
        await using var observer = await PerfClient.ConnectAsync(http, baseUri, "s3obs", ct);
        // Sits in no battle: since perf pass S2 a roster goes to the lobby and to its own battle only, so it is the lobby
        // that sees battle A's roster lose the stalled peer (the watcher in battle B used to, and no longer does).
        await using var lobby = await PerfClient.ConnectAsync(http, baseUri, "s3lobby", ct);
        var stalled = await PerfClient.ConnectStalledAsync(http, baseUri, "s3stall", ct);

        var battleA = await CreateAsync(flooder, "CP", ct);
        var battleB = await CreateAsync(watcher, "CP", ct);
        var battleC = await CreateAsync(victim, "TDM", ct);
        await JoinAsync(flooder, battleA, "red", ct);
        await JoinAsync(watcher, battleB, "red", ct);
        await JoinAsync(victim, battleC, "red", ct);
        await JoinAsync(observer, battleC, "blue", ct);
        await WsTest.SendAsync(stalled.Socket, MessageTypes.BattleJoin, new { battleId = battleA, team = "blue" }, ct);
        await WsTest.ReceiveTypeAsync(stalled.Socket, MessageTypes.BattleJoined, ct);
        // From here on the stalled client never reads again.
        await combat.SpawnActiveForTestsAsync(battleA, flooder.Id, ct);
        await combat.SpawnActiveForTestsAsync(battleB, watcher.Id, ct);
        await combat.SpawnActiveForTestsAsync(battleC, victim.Id, ct);
        await combat.SpawnActiveForTestsAsync(battleC, observer.Id, ct);

        await Task.Delay(Baseline, ct);
        var stallStart = PerfClock.NowMs;
        await flooder.SendAsync(MessageTypes.BattleSelfDestruct, new { }, ct);
        await victim.SendAsync(MessageTypes.BattleSelfDestruct, new { }, ct);
        var turretId = new string('x', FloodTurretIdLength);
        var flood = Task.Run(async () =>
        {
            for (var i = 0; i < FloodFrames; i++)
            {
                await flooder.SendAsync(MessageTypes.BattleShotStop, new { turretId }, ct);
            }
        }, ct);

        // C: the victim's kill and respawn, as the observer sees them.
        var killed = await observer.NextAsync(f => f.Type == MessageTypes.BattleKilled && f.GetString("victimId") == victim.Id, ct);
        var respawnTask = observer.NextAsync(f => f.Type == MessageTypes.BattleRespawned && f.GetString("playerId") == victim.Id, ct);
        // The stalled peer's seat given up: the roster of A without it, as the lobby gets it — the first such roster AFTER the
        // stall began (the lobby's inbox still holds A's rosters from before the stalled peer joined).
        var droppedTask = NextAfterAsync(lobby, f => f.Type == MessageTypes.BattleUpserted && IsWithout(f, battleA, stalled.Id),
            stallStart, ct);
        var observeUntil = stallStart + Observe.TotalMilliseconds;
        var respawned = await respawnTask.WaitAsync(TimeSpan.FromMilliseconds(Math.Max(observeUntil - PerfClock.NowMs, 1)), ct);
        var remaining = observeUntil - PerfClock.NowMs;
        if (remaining > 0) await Task.Delay(TimeSpan.FromMilliseconds(remaining), ct);
        double? droppedAt = droppedTask.IsCompletedSuccessfully ? (await droppedTask).AtMs : null;
        await flood.WaitAsync(TimeSpan.FromSeconds(30), ct);

        var times = objectivesAtB.Times;
        var before = times.Where(t => t < stallStart).ToArray();
        var during = times.Where(t => t >= stallStart && t <= observeUntil).ToArray();
        var gapsBefore = ArrivalLog.Gaps(before);
        // The window's gaps are bounded on both sides: the first runs from the last baseline arrival (so a clock that stops
        // at the stall shows the whole silence, not just the cadence after it resumed) and the last is the silence from the
        // last arrival to observeUntil (a clock that never resumes is a gap too, not an empty list).
        var bounded = new List<double>(during.Length + 2) { before.Length > 0 ? before[^1] : stallStart };
        bounded.AddRange(during);
        bounded.Add(observeUntil);
        var gapsDuring = ArrivalLog.Gaps(bounded);
        var longest = gapsDuring.Length == 0 ? 0 : Array.IndexOf(gapsDuring, gapsDuring.Max());
        PerfReport.Publish(output, "S3_ticker_stall_coupling", new
        {
            test = "S3 ticker coupling to a stalled peer",
            environment = PerfReport.RunEnvironment(),
            sendBoundSeconds = ConnectionRegistry.BroadcastTimeout.TotalSeconds,
            floodFrames = FloodFrames,
            floodFrameBytes = FloodTurretIdLength,
            objectivesAtOtherBattle = new
            {
                baselineGapsMs = PerfReport.Percentiles(gapsBefore),
                duringStallGapsMs = PerfReport.Percentiles(gapsDuring),
                gapsOver150MsDuringStall = gapsDuring.Where(g => g > GapTargetMs).Select(g => Math.Round(g, 1)).ToArray(),
                longestGapMs = gapsDuring.Length == 0 ? 0 : Math.Round(gapsDuring[longest], 1),
                longestGapStartsAtMsAfterStallStart = gapsDuring.Length == 0 ? 0 : Math.Round(bounded[longest] - stallStart, 1),
                firstFrameAtMsAfterStallStart = during.Length == 0 ? (double?)null : Math.Round(during[0] - stallStart, 1),
                framesDuringStall = during.Length,
                framesExpected = (int)Math.Round(Observe.TotalMilliseconds / ObjectiveTickMs),
            },
            respawnInOtherBattle = new
            {
                killedAtMsAfterStallStart = Math.Round(killed.AtMs - stallStart, 1),
                killedToRespawnedMs = Math.Round(respawned.AtMs - killed.AtMs, 1),
                expectedMs = CombatService.RespawnDelayMs,
                lateByMs = Math.Round(respawned.AtMs - killed.AtMs - CombatService.RespawnDelayMs, 1),
            },
            stalledPeerDroppedAtMsAfterStallStart = droppedAt is null ? (double?)null : Math.Round(droppedAt.Value - stallStart, 1),
        });

        Assert.True(before.Length > 5, $"the watcher got {before.Length} objective frames before the stall");
        Assert.True(during.Length > 0, "the watcher got no objective frame during the observation");
        stalled.Socket.Abort();
    }

    private static async Task<(WsFrame Frame, double AtMs)> NextAfterAsync(PerfClient client, Func<WsFrame, bool> predicate,
        double afterMs, CancellationToken ct)
    {
        while (true)
        {
            var entry = await client.NextAsync(predicate, ct);
            if (entry.AtMs >= afterMs) return entry;
        }
    }

    private static bool IsWithout(WsFrame frame, string battleId, string playerId)
    {
        var battle = frame.Payload.GetProperty("battle").Deserialize<BattleDto>(ArenaJson.Options);
        return battle is not null && battle.Id == battleId && battle.Red.Concat(battle.Blue).All(p => p.Id != playerId);
    }

    private static async Task<string> CreateAsync(PerfClient client, string mode, CancellationToken ct)
    {
        await client.SendAsync(MessageTypes.BattleCreate, new { mapId = TestMaps.Default, mode, maxPlayers = 8, autoBalance = false }, ct);
        var created = await client.NextAsync(f => f.Type == MessageTypes.BattleCreated, ct);
        return created.Frame.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }

    private static async Task JoinAsync(PerfClient client, string battleId, string team, CancellationToken ct)
    {
        await client.SendAsync(MessageTypes.BattleJoin, new { battleId, team }, ct);
        await client.NextAsync(f => f.Type == MessageTypes.BattleJoined, ct);
    }
}
