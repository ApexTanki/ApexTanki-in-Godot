using System.Net.WebSockets;
using System.Reflection;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Perf;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Perf pass S3 (research perf.md S3; measured before the pass: one peer that stopped reading held the objective clock of
/// EVERY battle silent for the 10 s send bound): a server clock queues its broadcasts on every peer and goes on, so a
/// stalled peer costs the clock nothing — while a healthy peer, in the stalled peer's battle as much as in another one,
/// still gets every frame of every pass, in order. The real services with every hosted service removed, so the test is the
/// clock (<see cref="PerfHost.WithoutHostedServices"/>), and the production 10 s send bound.
/// </summary>
public sealed class ClockFanOutTests
{
    private static readonly TimeSpan Prompt = TimeSpan.FromSeconds(3);

    [Fact]
    public async Task TheObjectiveClock_DoesNotWaitForAPeerThatStopsReading_AndHealthyPeersGetEveryPassInOrder()
    {
        await using var host = PerfHost.WithoutHostedServices();
        var battles = host.Services.GetRequiredService<BattleService>();
        var registry = host.Services.GetRequiredService<ConnectionRegistry>();
        var hub = host.Services.GetRequiredService<WebSocketHub>();
        Assert.Equal(ConnectionRegistry.BroadcastTimeout, registry.SendTimeout);

        var battleA = Create(battles, "clock-host-a");
        var battleB = Create(battles, "clock-host-b");
        var stalled = Seat(battles, registry, battleA, "clock-stalled", Team.Red, stall: true);
        var neighbour = Seat(battles, registry, battleA, "clock-neighbour", Team.Blue, stall: false);
        var elsewhere = Seat(battles, registry, battleB, "clock-elsewhere", Team.Red, stall: false);

        for (var pass = 1; pass <= 3; pass++)
        {
            // Before the pass the clock awaited battle A's broadcast, i.e. the stalled write, for up to 10 s.
            await hub.PublishObjectiveTicksAsync().WaitAsync(Prompt);
        }

        Assert.Equal(3, await elsewhere.WaitForObjectivesAsync(battleB, 3));
        Assert.Equal(3, await neighbour.WaitForObjectivesAsync(battleA, 3));
        AssertRising(elsewhere.Revisions(battleB));
        AssertRising(neighbour.Revisions(battleA));
        // The stalled peer's first write is still hanging and the other two wait behind it, in order.
        Assert.Empty(stalled.Revisions(battleA));

        stalled.Socket.Abort();
    }

    /// <summary>
    /// Final fix pass (publish gates): a REQUEST HANDLER's effect publish — after a supply use or a crate pickup — used to
    /// await the battle's broadcast while it held the effect gate, and the 50 ms combat clock of every battle takes the same
    /// gate at the end of its pass: one peer that stopped reading froze another battle's respawns and effects for the 10 s
    /// send bound (measured 9 219 ms for an unrelated battle's battle.effect.started). The gate now only queues.
    /// </summary>
    [Fact]
    public async Task AHandlersEffectPublish_ToAStalledPeer_DoesNotHoldTheCombatClockOfAnotherBattle()
    {
        await using var host = PerfHost.WithoutHostedServices();
        var battles = host.Services.GetRequiredService<BattleService>();
        var registry = host.Services.GetRequiredService<ConnectionRegistry>();
        var hub = host.Services.GetRequiredService<WebSocketHub>();
        var combat = host.Services.GetRequiredService<CombatService>();
        Assert.Equal(ConnectionRegistry.BroadcastTimeout, registry.SendTimeout);

        var battleA = Create(battles, "gate-host-a");
        var battleC = Create(battles, "gate-host-c");
        var stalled = Seat(battles, registry, battleA, "gate-stalled", Team.Red, stall: true);
        Seat(battles, registry, battleA, "gate-user", Team.Blue, stall: false);
        var elsewhere = Seat(battles, registry, battleC, "gate-elsewhere", Team.Red, stall: false);
        foreach (var (battleId, playerId) in new[] { (battleA, "gate-user"), (battleC, "gate-elsewhere") })
        {
            combat.SeedCombatant(battleId, playerId, new CombatLoadout("smoky", 0, "wasp", 0, 940.0));
            await combat.SpawnActiveForTestsAsync(battleId, playerId, CancellationToken.None);
        }

        // Battle A: what a handler publishes after a crate's nitro — not a clock pass, and one of A's peers never reads.
        Assert.True(combat.ApplyDropEffect(battleA, "gate-user", EffectIds.Nitro));
        var handlerPublish = (Task)typeof(WebSocketHub)
            .GetMethod("PublishEffectEventsAsync", BindingFlags.Instance | BindingFlags.NonPublic)!
            .Invoke(hub, [null, null])!;

        // Battle C: its own effect, published by the combat clock — which used to wait for the gate the handler held.
        Assert.True(combat.ApplyDropEffect(battleC, "gate-elsewhere", EffectIds.Nitro));
        await hub.PublishCombatClocksAsync().WaitAsync(Prompt);
        await handlerPublish.WaitAsync(Prompt);
        Assert.True(await elsewhere.WaitForAsync(MessageTypes.BattleEffectStarted), "battle C's effect.started never arrived");

        stalled.Socket.Abort();
    }

    private static string Create(BattleService battles, string host)
    {
        var created = battles.Create(host, new CreateBattleRequest(TestMaps.Default, "CP", 8, null, null, AutoBalance: false), creatorRank: 5);
        Assert.Null(created.ErrorCode);
        return created.Battle!.Id;
    }

    private static Peer Seat(BattleService battles, ConnectionRegistry registry, string battleId, string playerId, Team team, bool stall)
    {
        Assert.Null(battles.Join(new PlayerRefDto(playerId, playerId), battleId, team, playerRank: 5).ErrorCode);
        var socket = new GateSocket { Stalled = stall };
        registry.Register(new PlayerConnection(socket, playerId, playerId, DateTime.UtcNow.AddHours(1)));
        return new Peer(socket);
    }

    private static void AssertRising(long[] revisions)
    {
        for (var i = 1; i < revisions.Length; i++)
        {
            Assert.True(revisions[i] > revisions[i - 1], $"revisions out of order: {string.Join(", ", revisions)}");
        }
    }

    private sealed record Peer(GateSocket Socket)
    {
        public long[] Revisions(string battleId)
            => Socket.Frames()
                .Select(text => JsonSerializer.Deserialize<WsEnvelope>(text, ArenaJson.Options)!)
                .Where(e => e.Type == MessageTypes.BattleObjectives && e.Payload.GetProperty("battleId").GetString() == battleId)
                .Select(e => e.Payload.GetProperty("revision").GetInt64())
                .ToArray();

        public async Task<int> WaitForObjectivesAsync(string battleId, int count)
        {
            var deadline = DateTime.UtcNow + Prompt;
            while (Revisions(battleId).Length < count && DateTime.UtcNow < deadline)
            {
                await Task.Delay(5);
            }

            return Revisions(battleId).Length;
        }

        public async Task<bool> WaitForAsync(string type)
        {
            var deadline = DateTime.UtcNow + Prompt;
            while (DateTime.UtcNow < deadline)
            {
                if (Socket.Frames().Any(text => JsonSerializer.Deserialize<WsEnvelope>(text, ArenaJson.Options)!.Type == type)) return true;
                await Task.Delay(5);
            }

            return false;
        }
    }

    /// <summary>
    /// A socket that records what it is sent, or — <see cref="Stalled"/> — never finishes a write until it is cancelled
    /// (which aborts it, as <c>ManagedWebSocket</c> does) or <see cref="Abort"/>ed: a client that stopped reading.
    /// </summary>
    private sealed class GateSocket : WebSocket
    {
        private readonly object _lock = new();
        private readonly List<string> _frames = [];
        private readonly TaskCompletionSource _released = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private WebSocketState _state = WebSocketState.Open;

        public bool Stalled { get; init; }

        public override WebSocketState State => _state;

        public override WebSocketCloseStatus? CloseStatus => null;

        public override string? CloseStatusDescription => null;

        public override string? SubProtocol => null;

        public string[] Frames()
        {
            lock (_lock)
            {
                return [.. _frames];
            }
        }

        public override async Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType messageType, bool endOfMessage,
            CancellationToken cancellationToken)
        {
            var text = Encoding.UTF8.GetString(buffer);
            if (Stalled)
            {
                using (cancellationToken.Register(() =>
                       {
                           _state = WebSocketState.Aborted;
                           _released.TrySetCanceled(cancellationToken);
                       }))
                {
                    await _released.Task.ConfigureAwait(false);
                }
            }

            lock (_lock)
            {
                _frames.Add(text);
            }
        }

        public override void Abort()
        {
            _state = WebSocketState.Aborted;
            _released.TrySetException(new WebSocketException("aborted"));
        }

        public override Task CloseAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
        {
            _state = WebSocketState.Closed;
            return Task.CompletedTask;
        }

        public override Task CloseOutputAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
        {
            _state = WebSocketState.CloseSent;
            return Task.CompletedTask;
        }

        public override Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken cancellationToken)
            => throw new NotSupportedException("The clock only writes.");

        public override void Dispose()
        {
        }
    }
}
