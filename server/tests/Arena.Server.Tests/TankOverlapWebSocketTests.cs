using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// <c>battle.tank.separate</c> over real in-memory WebSockets through the real hub (docs/PROTOCOL.md "battle.tank.separate"):
/// two ACTIVE tanks whose stored poses stay embedded both get the hint, with opposite normals; tanks apart, and a tank that is
/// not active, get none; and the stored poses are never touched. The monitor's second is counted on the shared server's
/// <see cref="ArenaWebApplicationFactory.OverlapClock"/>, which only these tests move, and each test runs the overlap pass
/// itself (<see cref="WebSocketHub.PublishTankOverlapTicksAsync"/>, the pass <see cref="TankOverlapTicker"/> runs every
/// 100 ms) after a ping round trip has proved the server stored the poses — so nothing waits on the real clock.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class TankOverlapWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly BattleTestKit _kit = new(factory);

    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    [Fact]
    public async Task TwoActiveTanksEmbedded_ForASecond_BothOwnersGetTheHint_AndTheStoredPosesStayUntouched()
    {
        var (a, b, battleId) = await TwoActiveTanksAsync();
        // Side by side, B half a metre inside A: the hulls are the fresh accounts' own (their combat loadout).
        var combat = _kit.Service<CombatService>();
        var width = Math.Min(HullGeometry.Of(combat.TryGetLoadout(a.Id, battleId)?.HullId).Width,
            HullGeometry.Of(combat.TryGetLoadout(b.Id, battleId)?.HullId).Width);
        var apart = width - 0.5;
        await _kit.PoseAsync(a, new Vector3Dto(0.0, 0.0, 0.0));
        await _kit.PoseAsync(b, new Vector3Dto(apart, 0.0, 0.0));
        await PassAsync(a, b);
        Assert.Equal(1, _kit.Service<TankOverlapMonitor>().CountOf(battleId));

        factory.OverlapClock.Advance(TimeSpan.FromMilliseconds(TankOverlapMonitor.PersistMs + 50));
        // No round trip first: the real clock may already have sent the hint, which the round trip would swallow — and the
        // next one is a quarter second of the test's own clock away, which nothing moves.
        await _kit.Service<WebSocketHub>().PublishTankOverlapTicksAsync();

        var toA = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleTankSeparate, Ct);
        var toB = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankSeparate, Ct);
        Assert.Equal(b.Id, toA.GetString("otherPlayerId"));
        Assert.Equal(a.Id, toB.GetString("otherPlayerId"));
        Assert.Equal(-1.0, toA.Payload.GetProperty("normal").GetProperty("x").GetDouble(), 6);
        Assert.Equal(1.0, toB.Payload.GetProperty("normal").GetProperty("x").GetDouble(), 6);
        foreach (var hint in new[] { toA, toB })
        {
            Assert.Equal(0.0, hint.Payload.GetProperty("normal").GetProperty("y").GetDouble());
            Assert.Equal(0.0, hint.Payload.GetProperty("normal").GetProperty("z").GetDouble(), 6);
            Assert.Equal(0.5, hint.Payload.GetProperty("depth").GetDouble(), 3);
            Assert.Equal(1, hint.Payload.GetProperty("incarnation").GetInt32());
            Assert.Equal(4, hint.Payload.EnumerateObject().Count());
        }

        // A hint, not a correction: what the server stores and relays is still exactly what each owner said.
        var states = _kit.Service<TankStateService>();
        Assert.Equal(0.0, states.Latest(battleId, a.Id)!.Position.X);
        Assert.Equal(apart, states.Latest(battleId, b.Id)!.Position.X);
    }

    [Fact]
    public async Task TanksApart_GetNoHint()
    {
        var (a, b, battleId) = await TwoActiveTanksAsync();
        await _kit.PoseAsync(a, new Vector3Dto(0.0, 0.0, 0.0));
        await _kit.PoseAsync(b, new Vector3Dto(12.0, 0.0, 0.0));
        await PassAsync(a, b);
        factory.OverlapClock.Advance(TimeSpan.FromMilliseconds(TankOverlapMonitor.PersistMs * 2));
        await PassAsync(a, b);

        Assert.Equal(0, _kit.Service<TankOverlapMonitor>().CountOf(battleId));
        foreach (var player in new[] { a, b })
        {
            Assert.DoesNotContain(await DrainAsync(player), f => f.Type == MessageTypes.BattleTankSeparate);
        }
    }

    [Fact]
    public async Task ATankRidingAnother_SunkIntoItsRoof_GetsNoHint_AndNeitherDoesItsCarrier()
    {
        // docs/RSC_PORT_SPEC.md §6.2 R5: B's stored box dips 0.30 m into the top of A's (a hard landing, or two poses stored a
        // latency apart on a bump) — deeper than the monitor's 0.25 m, but along the vertical: a stack, which the owners' own
        // passes separate upward. The old ground-plane test read it as a 3 m sideways overlap and shoved the rider off.
        var (a, b, battleId) = await TwoActiveTanksAsync();
        var combat = _kit.Service<CombatService>();
        var carrierTop = TankOverlap.BoxHeight(HullGeometry.Of(combat.TryGetLoadout(a.Id, battleId)?.HullId));
        await _kit.PoseAsync(a, new Vector3Dto(0.0, 0.0, 0.0));
        await _kit.PoseAsync(b, new Vector3Dto(0.3, carrierTop - 0.30, -0.4));
        await PassAsync(a, b);
        factory.OverlapClock.Advance(TimeSpan.FromMilliseconds(TankOverlapMonitor.PersistMs * 2));
        await PassAsync(a, b);

        Assert.Equal(0, _kit.Service<TankOverlapMonitor>().CountOf(battleId));
        foreach (var player in new[] { a, b })
        {
            Assert.DoesNotContain(await DrainAsync(player), f => f.Type == MessageTypes.BattleTankSeparate);
        }
    }

    [Fact]
    public async Task APhantom_InsideAnActiveTank_GetsNoHint_AndNeitherDoesTheActiveOne()
    {
        var a = await _kit.ConnectAsync("overlapA");
        var b = await _kit.ConnectAsync("overlapB");
        var battleId = await _kit.CreateAsync(a, "TDM");
        await _kit.JoinAsync(a, battleId, "red");
        await _kit.JoinAsync(b, battleId, "blue");
        // Only A is on the field; B is still joining — no active tank to collide with, as a phantom has none either.
        await _kit.SpawnAsync(battleId, a);
        await _kit.PoseAsync(a, new Vector3Dto(0.0, 0.0, 0.0));
        await _kit.PoseAsync(b, new Vector3Dto(1.0, 0.0, 0.0));
        await PassAsync(a, b);
        factory.OverlapClock.Advance(TimeSpan.FromMilliseconds(TankOverlapMonitor.PersistMs * 2));
        await PassAsync(a, b);

        Assert.NotEqual(TankLifeState.Active, _kit.Service<CombatService>().LifeStateOf(battleId, b.Id));
        Assert.Equal(0, _kit.Service<TankOverlapMonitor>().CountOf(battleId));
        foreach (var player in new[] { a, b })
        {
            Assert.DoesNotContain(await DrainAsync(player), f => f.Type == MessageTypes.BattleTankSeparate);
        }
    }

    [Fact]
    public async Task RealStartup_RegistersTheOverlapClock_AndOneMonitorForTheHub()
    {
        await using var host = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        using var _ = host.CreateClient();
        Assert.Contains(host.Services.GetServices<IHostedService>(), service => service is TankOverlapTicker);
        Assert.Same(host.Services.GetRequiredService<TankOverlapMonitor>(), host.Services.GetRequiredService<WebSocketHub>().Overlaps);
        Assert.Equal(TimeSpan.FromMilliseconds(100), TankOverlapTicker.Interval);
    }

    private async Task<(TestPlayer A, TestPlayer B, string BattleId)> TwoActiveTanksAsync()
    {
        var a = await _kit.ConnectAsync("overlapA");
        var b = await _kit.ConnectAsync("overlapB");
        var battleId = await _kit.CreateAsync(a, "TDM");
        await _kit.JoinAsync(a, battleId, "red");
        await _kit.JoinAsync(b, battleId, "blue");
        await _kit.SpawnAsync(battleId, a);
        await _kit.SpawnAsync(battleId, b);
        return (a, b, battleId);
    }

    /// <summary>
    /// A ping round trip on both sockets — so the server has stored every pose they sent before it — then one overlap pass.
    /// The frames the round trips skip are this test's join traffic, nothing it asserts on.
    /// </summary>
    private async Task PassAsync(TestPlayer a, TestPlayer b)
    {
        Assert.DoesNotContain(await DrainAsync(a), f => f.Type == MessageTypes.Error);
        Assert.DoesNotContain(await DrainAsync(b), f => f.Type == MessageTypes.Error);
        await _kit.Service<WebSocketHub>().PublishTankOverlapTicksAsync();
    }

    /// <summary>Sends <c>ping</c> and returns every frame that reached the socket before the <c>pong</c>.</summary>
    private async Task<List<WsFrame>> DrainAsync(TestPlayer player)
    {
        await WsTest.SendAsync(player.Socket, MessageTypes.Ping, new { }, Ct);
        var frames = new List<WsFrame>();
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(player.Socket, Ct);
            if (frame.Type == MessageTypes.Pong)
            {
                return frames;
            }

            frames.Add(frame);
        }
    }
}
