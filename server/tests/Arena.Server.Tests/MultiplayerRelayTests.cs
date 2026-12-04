using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Battles;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The multiplayer synchronisation contract (PROTOCOL.md → <c>battle.tank.state</c>, <c>battle.tank.states</c> and the
/// <c>loadout</c> on a <c>PlayerRef</c>), driven over real in-memory WebSockets through the real hub: two accounts in one
/// battle, one sends its pose, the other must see it — with the right tank underneath it.
/// <para>
/// "Nothing arrived" is asserted with a barrier: the observer sends <c>ping</c> and reads until the <c>pong</c>, and the
/// frames in front of it are everything the server had already written to that socket. The sender is drained first
/// (<see cref="DrainAsync"/> on it settles its own receive loop, which runs its messages in order), so a relay that had
/// been going to reach the observer has done so before the observer's barrier is asked.
/// </para>
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class MultiplayerRelayTests : IAsyncLifetime
{
    private readonly ArenaWebApplicationFactory _factory;
    private readonly HttpClient _client;
    private readonly CancellationTokenSource _timeout = new(WsTest.Timeout);
    private readonly List<WebSocket> _sockets = [];

    public MultiplayerRelayTests(ArenaWebApplicationFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
    }

    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets)
        {
            await WsTest.CloseQuietlyAsync(socket);
        }

        _timeout.Dispose();
        _client.Dispose();
    }

    // ── the relay ────────────────────────────────────────────────────────────────

    [Fact]
    public async Task TankState_ReachesTheOtherMemberWithThePlayerId_AndIsNeverEchoedToTheSender()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        await SendStateAsync(a, TankStateTestData.Wire(seq: 7, incarnation: 2, snap: true, sentMs: 424_242));

        var relayed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(a.Id, relayed.GetString("playerId"));

        // The request's members, untouched, plus playerId and nothing else.
        var payload = relayed.Payload;
        Assert.Equal(7, payload.GetProperty("seq").GetInt32());
        Assert.Equal(2, payload.GetProperty("incarnation").GetInt32());
        Assert.True(payload.GetProperty("snap").GetBoolean());
        Assert.Equal(424_242, payload.GetProperty("sentMs").GetInt32());
        Assert.Equal(12.5, payload.GetProperty("position").GetProperty("x").GetDouble());
        Assert.Equal(0.75, payload.GetProperty("position").GetProperty("y").GetDouble());
        Assert.Equal(-40.0, payload.GetProperty("position").GetProperty("z").GetDouble());
        Assert.Equal(0.7071068, payload.GetProperty("rotation").GetProperty("y").GetDouble());
        Assert.Equal(0.7071068, payload.GetProperty("rotation").GetProperty("w").GetDouble());
        Assert.Equal(-8.0, payload.GetProperty("linearVelocity").GetProperty("z").GetDouble());
        Assert.Equal(0.5, payload.GetProperty("angularVelocity").GetProperty("y").GetDouble());
        Assert.Equal(0.25, payload.GetProperty("turretYaw").GetDouble());
        Assert.Equal(-0.1, payload.GetProperty("turretRate").GetDouble());
        Assert.Equal(1, payload.GetProperty("throttle").GetInt32());
        Assert.Equal(-1, payload.GetProperty("steer").GetInt32());
        Assert.Equal(13, payload.EnumerateObject().Count());

        // The sender is not an audience: nothing of its own pose comes back.
        var seenBySender = await DrainAsync(a);
        Assert.DoesNotContain(seenBySender, f => f.Type == MessageTypes.BattleTankState);
        Assert.DoesNotContain(seenBySender, f => f.Type == MessageTypes.Error);
    }

    [Fact]
    public async Task TankState_ReachesOnlyTheMembersOfTheSendersBattle()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();
        var (c, d, _) = await TwoPlayersInABattleAsync();
        var lobby = await ConnectNewPlayerAsync("lobby"); // connected, in no battle

        await SendStateAsync(a, TankStateTestData.Wire());
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        await DrainAsync(a);

        foreach (var outsider in new[] { c, d, lobby })
        {
            var seen = await DrainAsync(outsider);
            Assert.DoesNotContain(seen, f => f.Type == MessageTypes.BattleTankState);
        }
    }

    [Fact]
    public async Task TankState_IsRelayedWhileTheSendersTankIsDead_BecauseThereIsNoLivenessGate()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SpawnActiveAsync(battleId, a); // only a tank on the field can self-destruct

        // a blows up its own tank; every member is told it is dead.
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        var killed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleKilled, Ct);
        Assert.Equal(a.Id, killed.GetString("victimId"));

        // The corpse keeps rolling on its owner's screen and must keep moving on everyone else's.
        await SendStateAsync(a, TankStateTestData.Wire(seq: 3));
        var relayed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        Assert.Equal(a.Id, relayed.GetString("playerId"));
        Assert.Equal(3, relayed.Payload.GetProperty("seq").GetInt32());
    }

    [Fact]
    public async Task Death_RealHostedClock_PreparesForTheOwnerAlone_AndRespawnsForEveryone_WithoutCombatTraffic()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SpawnActiveAsync(battleId, a); // incarnation 1 on the field
        await SendStateAsync(a, TankStateTestData.Wire(seq: 1, incarnation: 1, snap: true));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        var killed = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleKilled, Ct);
        Assert.Equal(a.Id, killed.GetString("victimId"));
        Assert.Equal(CombatService.RespawnDelayMs, killed.Payload.GetProperty("respawnInMs").GetInt32());

        // No manual TickRespawns call or simulated respawn packet: Program must register the hosted clock. 3 000 ms after
        // the death the owner — and only the owner (TankRespawnScheduler.java:96, :102) — is told where it will spawn…
        var prepare = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleSpawnPrepare, Ct);
        Assert.Equal(2, prepare.Payload.GetProperty("incarnation").GetInt32());
        // …with no position: the test map (polygon_summer) is not in the shipped spawn catalog.
        Assert.Equal(100, Math.Abs(prepare.Payload.GetProperty("position").GetProperty("x").GetDouble()));
        Assert.Equal(0, prepare.Payload.GetProperty("position").GetProperty("z").GetDouble());

        // …and 4 000 ms later everybody is told the tank is back.
        var ownerSpawn = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleRespawned, Ct);
        var observerFrames = new List<WsFrame>();
        var observerSpawn = await WsTest.ReceiveUntilAsync(b.Socket, frame =>
        {
            observerFrames.Add(frame);
            return frame.Type == MessageTypes.BattleRespawned;
        }, Ct);
        Assert.DoesNotContain(observerFrames, f => f.Type == MessageTypes.BattleSpawnPrepare);
        foreach (var spawn in new[] { ownerSpawn, observerSpawn })
        {
            Assert.Equal(a.Id, spawn.GetString("playerId"));
            Assert.Equal(2, spawn.Payload.GetProperty("incarnation").GetInt32());
            Assert.True(spawn.Payload.GetProperty("health").GetDouble() > 0);
            Assert.Equal(spawn.Payload.GetProperty("maxHealth").GetDouble(), spawn.Payload.GetProperty("health").GetDouble());
            Assert.Equal(CombatService.ActivationDelayMs, spawn.Payload.GetProperty("activationDelayMs").GetInt32());
            Assert.Equal("smoky", spawn.Payload.GetProperty("loadout").GetProperty("turretId").GetString());
        }

        var combat = _factory.Services.GetRequiredService<CombatService>();
        Assert.Equal(TankLifeState.Newcome, combat.LifeStateOf(battleId, a.Id));
        // A pose of the new life is relayed as ever, and starts nothing on the server.
        await SendStateAsync(a, TankStateTestData.Wire(seq: 2, incarnation: 2, snap: true));
        var newPose = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(2, newPose.Payload.GetProperty("incarnation").GetInt32());
        Assert.Equal(TankLifeState.Newcome, combat.LifeStateOf(battleId, a.Id));
    }

    [Fact]
    public async Task FirstSpawn_ReadyPrepareRespawn_AndTheServersActivation_RoundTripOverTheRealHub()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        var combat = _factory.Services.GetRequiredService<CombatService>();
        Assert.Equal(TankLifeState.Joining, combat.LifeStateOf(battleId, a.Id));

        // The join snapshot already says "joining" for the joiner (docs/PROTOCOL.md battle.combat.states).
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleReady, new { }, Ct);
        var prepare = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleSpawnPrepare, Ct);
        Assert.Equal(1, prepare.Payload.GetProperty("incarnation").GetInt32());

        var spawned = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleRespawned, Ct);
        Assert.Equal(a.Id, spawned.GetString("playerId"));
        Assert.Equal(1, spawned.Payload.GetProperty("incarnation").GetInt32());
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleRespawned, Ct);
        Assert.Equal(TankLifeState.Newcome, combat.LifeStateOf(battleId, a.Id));

        // Nothing is sent: the hosted clock activates the phantom ActivationDelayMs after its spawn and tells everybody
        // (owner decision r11: K/commands/handlers/BattleHandler.kt:170-171; RSC's activate_tank request has no handler).
        using var bound = CancellationTokenSource.CreateLinkedTokenSource(Ct);
        bound.CancelAfter(CombatService.ActivationDelayMs + 1_000);
        foreach (var peer in new[] { b, a })
        {
            var activated = await WsTest.ReceiveTypeAsync(peer.Socket, MessageTypes.BattleActivated, bound.Token);
            Assert.Equal(a.Id, activated.GetString("playerId"));
            Assert.Equal(1, activated.Payload.GetProperty("incarnation").GetInt32());
        }

        Assert.Equal(TankLifeState.Active, combat.LifeStateOf(battleId, a.Id));

        // A second ready changes nothing.
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleReady, new { }, Ct);
        Assert.DoesNotContain(await DrainAsync(a), f => f.Type is MessageTypes.BattleSpawnPrepare or MessageTypes.BattleActivated);
        Assert.Equal(TankLifeState.Active, combat.LifeStateOf(battleId, a.Id));
    }

    [Fact]
    public async Task Ready_FromAPlayerInNoBattle_IsNotInBattle_AndBattleActivateIsUnknown()
    {
        var lobby = await ConnectNewPlayerAsync("lobbyready");
        await WsTest.SendAsync(lobby.Socket, MessageTypes.BattleReady, new { }, Ct);
        Assert.Equal(ErrorCodes.NotInBattle, (await WsTest.ReceiveTypeAsync(lobby.Socket, MessageTypes.Error, Ct)).GetString("code"));
        // The activation request is gone from the protocol (WC-8): an old client's message is an unknown type.
        await WsTest.SendAsync(lobby.Socket, "battle.activate", new { incarnation = 1 }, Ct);
        Assert.Equal(ErrorCodes.UnknownType, (await WsTest.ReceiveTypeAsync(lobby.Socket, MessageTypes.Error, Ct)).GetString("code"));
    }

    [Fact]
    public async Task TankState_AcceptsTheIntegralFloatsGodotSends_AndRelaysEveryNumberUntouched()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        // Exactly what a Godot client puts on the wire: every counter, the clock and both control bits as JSON floats.
        await WsTest.SendRawTextAsync(a.Socket, """
            {"type":"battle.tank.state","payload":{"seq":7.0,"incarnation":2.0,"snap":false,"sentMs":123456.0,
             "position":{"x":1.2345,"y":0.5,"z":-3.0},"rotation":{"x":0.0,"y":0.0,"z":0.0,"w":1.0},
             "linearVelocity":{"x":0.0,"y":0.0,"z":-8.125},"angularVelocity":{"x":0.0,"y":0.0,"z":0.0},
             "turretYaw":0.5,"turretRate":0.0,"throttle":1.0,"steer":-1.0}}
            """, Ct);

        var relayed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        var payload = relayed.Payload;

        Assert.Equal(7, payload.GetProperty("seq").GetInt32());
        Assert.Equal(2, payload.GetProperty("incarnation").GetInt32());
        Assert.Equal(123_456, payload.GetProperty("sentMs").GetInt32());
        Assert.Equal(1, payload.GetProperty("throttle").GetInt32());
        Assert.Equal(-1, payload.GetProperty("steer").GetInt32());
        Assert.Equal(1.2345, payload.GetProperty("position").GetProperty("x").GetDouble()); // not re-quantised
        Assert.Equal(-8.125, payload.GetProperty("linearVelocity").GetProperty("z").GetDouble());
    }

    // ── the optional carrier (docs/RSC_PORT_SPEC.md §6.2 R6) ─────────────────────

    [Fact]
    public async Task TankState_WithACarrier_IsRelayedUnchanged_BesideTheAbsolutePose_AndHandedToALateJoiner()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();

        // a rides b: the carrier names b, and a's pose in b's frame rides along with the absolute one. The server has b's own
        // pose — right under a — so the frame agrees with what it holds (TankStateService.WithCheckedCarrier).
        await SendStateAsync(b, TankStateTestData.Wire(seq: 1));
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleTankState, Ct);
        var riding = TankStateTestData.Wire(seq: 4, incarnation: 1, sentMs: 4_000);
        riding["carrier"] = TankStateTestData.Carrier(b.Id);
        await SendStateAsync(a, riding);

        var relayed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        AssertCarrier(relayed.Payload, b.Id);
        // The absolute pose is relayed exactly as without a carrier, and nothing else rides along: 13 members + carrier.
        Assert.Equal(a.Id, relayed.GetString("playerId"));
        Assert.Equal(12.5, relayed.Payload.GetProperty("position").GetProperty("x").GetDouble());
        Assert.Equal(-8.0, relayed.Payload.GetProperty("linearVelocity").GetProperty("z").GetDouble());
        Assert.Equal(14, relayed.Payload.EnumerateObject().Count());
        Assert.DoesNotContain(await DrainAsync(a), f => f.Type == MessageTypes.Error);

        // The stored state keeps it: a late joiner sees the rider on its carrier at once.
        var late = await ConnectNewPlayerAsync("late");
        await WsTest.SendAsync(late.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var frames = await CollectUntilAsync(late.Socket, f => f.Type == MessageTypes.BattleTankStates);
        var stored = Assert.Single(frames[^1].Payload.GetProperty("states").EnumerateArray(),
            s => s.GetProperty("playerId").GetString() == a.Id);
        AssertCarrier(stored, b.Id);
    }

    [Fact]
    public async Task TankState_TheCarrierGoesWhenTheNextStateHasNone()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        await SendStateAsync(b, TankStateTestData.Wire(seq: 1)); // the carrier's own pose, right under the rider
        var riding = TankStateTestData.Wire(seq: 1);
        riding["carrier"] = TankStateTestData.Carrier(b.Id);
        await SendStateAsync(a, riding);
        await SendStateAsync(a, TankStateTestData.Wire(seq: 2)); // it drove off its carrier

        var first = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        var second = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        Assert.True(first.Payload.TryGetProperty("carrier", out _));
        Assert.False(second.Payload.TryGetProperty("carrier", out _)); // absent, never null
        Assert.Equal(13, second.Payload.EnumerateObject().Count());
    }

    [Fact]
    public async Task TankState_WithACarrierTheServerCannotConfirm_IsRelayedWithoutIt_TheWorldPoseStands()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        // A carrier nobody in the battle is (the server holds no pose for it): the state is relayed, its carrier is not — a
        // receiver draws the absolute pose (docs/PROTOCOL.md "carrier"; TankStateService.WithCheckedCarrier).
        var stranger = TankStateTestData.Wire(seq: 1);
        stranger["carrier"] = TankStateTestData.Carrier("somebody-else");
        await SendStateAsync(a, stranger);
        var first = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        // A carrier that IS in the battle but 100 m from where the frame puts the rider: the same.
        var far = TankStateTestData.Wire(seq: 1);
        far["position"] = new Vector3Dto(TankStateTestData.SamplePosition.X + 100.0, 0.75, -40.0);
        await SendStateAsync(b, far);
        var faraway = TankStateTestData.Wire(seq: 2);
        faraway["carrier"] = TankStateTestData.Carrier(b.Id);
        await SendStateAsync(a, faraway);
        var second = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        foreach (var relayed in new[] { first, second })
        {
            Assert.False(relayed.Payload.TryGetProperty("carrier", out _));
            Assert.Equal(13, relayed.Payload.EnumerateObject().Count());
            Assert.Equal(12.5, relayed.Payload.GetProperty("position").GetProperty("x").GetDouble());
        }

        Assert.DoesNotContain(await DrainAsync(a), f => f.Type == MessageTypes.Error);
    }

    public static TheoryData<string> MalformedCarriers => new()
    {
        "missing:playerId", "missing:position", "missing:rotation", "missing:linearVelocity", "missing:angularVelocity",
        "missing:position.y", "missing:rotation.w", "null:playerId", "null:rotation", "blank:playerId", "quaternion:zero",
        "notAnObject",
    };

    [Theory]
    [MemberData(nameof(MalformedCarriers))]
    public async Task TankState_WithAMalformedCarrier_IsAnsweredWithInvalidPayload_AndNotRelayed(string what)
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        var body = TankStateTestData.Wire();
        var carrier = JsonSerializer.SerializeToNode(TankStateTestData.Carrier(b.Id), ArenaJson.Options)!.AsObject();
        if (what == "notAnObject")
        {
            body["carrier"] = b.Id;
        }
        else
        {
            var (kind, member) = what.Split(':') is [var k, var m] ? (k, m) : throw new ArgumentException(what);
            switch (kind)
            {
                case "missing" when member.Split('.') is [var outer, var component]:
                    Assert.True(carrier[outer]!.AsObject().Remove(component));
                    break;
                case "missing": Assert.True(carrier.Remove(member)); break;
                case "null": carrier[member] = null; break;
                case "blank": carrier[member] = "   "; break;
                case "quaternion": carrier["rotation"] = JsonSerializer.SerializeToNode(new QuaternionDto(0, 0, 0, 0), ArenaJson.Options); break;
                default: throw new ArgumentOutOfRangeException(nameof(what));
            }

            body["carrier"] = carrier;
        }

        await SendStateAsync(a, body);

        var error = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleTankState, error.GetString("requestType"));
        Assert.DoesNotContain(await DrainAsync(b), f => f.Type == MessageTypes.BattleTankState);
    }

    [Theory]
    [InlineData("position")]
    [InlineData("linearVelocity")]
    [InlineData("angularVelocity")]
    [InlineData("self")]
    [InlineData("longId")]
    public async Task TankState_WithACarrierOutOfRange_IsDroppedSilently_WithNoErrorFrame(string what)
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        var good = TankStateTestData.Carrier(b.Id);
        var bad = TankStateTestData.Wire(seq: 5);
        bad["carrier"] = what switch
        {
            "position" => good with { Position = new Vector3Dto(0, TankStateService.MaxCarrierOffsetMetres + 0.5, 0) },
            "linearVelocity" => good with { LinearVelocity = new Vector3Dto(1_500, 0, 0) },
            "angularVelocity" => good with { AngularVelocity = new Vector3Dto(0, 0, -1_001) },
            "self" => good with { PlayerId = a.Id },
            "longId" => good with { PlayerId = new string('x', TankStateService.MaxCarrierIdLength + 1) },
            _ => throw new ArgumentOutOfRangeException(nameof(what)),
        };

        await SendStateAsync(a, bad);
        await SendStateAsync(a, TankStateTestData.Wire(seq: 10));

        // The only thing b ever sees is the valid one that followed.
        var relayed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(10, relayed.Payload.GetProperty("seq").GetInt32());
        Assert.DoesNotContain(await DrainAsync(a), f => f.Type == MessageTypes.Error);
        Assert.DoesNotContain(await DrainAsync(b), f => f.Type == MessageTypes.BattleTankState);
    }

    /// <summary>The relayed <c>carrier</c> is <see cref="TankStateTestData.Carrier"/> for <paramref name="carrierId"/>, number for number.</summary>
    private static void AssertCarrier(JsonElement state, string carrierId)
    {
        var carrier = state.GetProperty("carrier");
        Assert.Equal(carrierId, carrier.GetProperty("playerId").GetString());
        Assert.Equal(0.25, carrier.GetProperty("position").GetProperty("x").GetDouble());
        Assert.Equal(1.485, carrier.GetProperty("position").GetProperty("y").GetDouble());
        Assert.Equal(-0.5, carrier.GetProperty("position").GetProperty("z").GetDouble());
        Assert.Equal(0.0871557, carrier.GetProperty("rotation").GetProperty("y").GetDouble());
        Assert.Equal(0.9961947, carrier.GetProperty("rotation").GetProperty("w").GetDouble());
        Assert.Equal(-0.125, carrier.GetProperty("linearVelocity").GetProperty("z").GetDouble());
        Assert.Equal(0.03125, carrier.GetProperty("angularVelocity").GetProperty("y").GetDouble());
        Assert.Equal(5, carrier.EnumerateObject().Count());
    }

    // ── ordering ─────────────────────────────────────────────────────────────────

    [Fact]
    public async Task TankState_StaleSeqIsDropped_ButASnapReBaselines()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        // 5 taken, 3 stale, 6 taken; then a respawn restarts the counter with a snap at 1, after which 1 is stale
        // (the baseline is the snap's) and 2 is taken.
        await SendStateAsync(a, TankStateTestData.Wire(seq: 5));
        await SendStateAsync(a, TankStateTestData.Wire(seq: 3));
        await SendStateAsync(a, TankStateTestData.Wire(seq: 6));
        await SendStateAsync(a, TankStateTestData.Wire(seq: 1, incarnation: 1, snap: true));
        await SendStateAsync(a, TankStateTestData.Wire(seq: 1, incarnation: 1));
        await SendStateAsync(a, TankStateTestData.Wire(seq: 2, incarnation: 1));

        var received = new List<int>();
        while (received.Count < 4)
        {
            var frame = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
            received.Add(frame.Payload.GetProperty("seq").GetInt32());
        }

        Assert.Equal([5, 6, 1, 2], received);

        await DrainAsync(a);
        var extra = await DrainAsync(b);
        Assert.DoesNotContain(extra, f => f.Type == MessageTypes.BattleTankState); // 3 and the second 1 never came
    }

    [Fact]
    public async Task TankState_TheRateBucketThinsAFlood_ButNeverLosesASnap()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        const int flood = 600;
        for (var seq = 1; seq <= flood; seq++)
        {
            await SendStateAsync(a, TankStateTestData.Wire(seq: seq));
        }

        // The respawn that must never be lost, sent while the bucket is empty: it is stored at once and relayed as soon
        // as the bucket has a token again.
        await SendStateAsync(a, TankStateTestData.Wire(seq: 100_000, incarnation: 1, snap: true));

        var received = new List<WsFrame>();
        WsFrame last;
        do
        {
            last = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
            received.Add(last);
        }
        while (!last.Payload.GetProperty("snap").GetBoolean());

        Assert.Equal(100_000, last.Payload.GetProperty("seq").GetInt32());

        // The burst got through and most of a few hundred sent in a few milliseconds were not relayed, with no error.
        var ordinary = received.Count - 1;
        Assert.InRange(ordinary, TankStateService.BucketCapacity, flood / 2);
        var seqs = received.Take(ordinary).Select(f => f.Payload.GetProperty("seq").GetInt32()).ToArray();
        Assert.Equal(seqs.OrderBy(s => s).ToArray(), seqs); // what got through is still in order

        var seenBySender = await DrainAsync(a);
        Assert.DoesNotContain(seenBySender, f => f.Type == MessageTypes.Error);
    }

    [Fact]
    public async Task TankState_AfterABurst_TheNewestStateStillArrives_AndIsWhatALateJoinerIsHanded()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();

        // A network stall delivers a pile of states at once, and the tank came to rest at the last of them. The sender
        // counted every one as sent, so nothing it does later corrects a server that kept an older one.
        const int burst = 200;
        for (var seq = 1; seq <= burst; seq++)
        {
            await SendStateAsync(a, TankStateTestData.Wire(seq: seq, sentMs: seq * 50));
        }

        var relayed = new List<int>();
        int newest;
        do
        {
            newest = (await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct)).Payload.GetProperty("seq").GetInt32();
            relayed.Add(newest);
        }
        while (newest != burst);

        Assert.True(relayed.Count < burst, "the bucket thinned the burst"); // so the newest one was not simply in the burst
        Assert.Equal(relayed.Order().ToArray(), relayed.ToArray());

        var late = await ConnectNewPlayerAsync("late");
        await WsTest.SendAsync(late.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var frames = await CollectUntilAsync(late.Socket, f => f.Type == MessageTypes.BattleTankStates);
        var stored = Assert.Single(frames[^1].Payload.GetProperty("states").EnumerateArray());
        Assert.Equal(burst, stored.GetProperty("seq").GetInt32());
        Assert.Equal(burst * 50, stored.GetProperty("sentMs").GetInt32());
    }

    [Fact]
    public async Task TankState_AFloodOfSnapsIsRateLimitedLikeAnyOtherState_ButTheLastOneStillArrives()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        // A client that marks every frame a teleport (hostile, or a respawn poll gone wrong) must not buy an unlimited
        // relay with it: every snap makes each receiver clear its buffer, teleport the tank and re-parse on its main thread.
        const int flood = 600;
        for (var seq = 1; seq <= flood; seq++)
        {
            await SendStateAsync(a, TankStateTestData.Wire(seq: seq, snap: true));
        }

        var relayed = 0;
        int newest;
        do
        {
            newest = (await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct)).Payload.GetProperty("seq").GetInt32();
            relayed++;
        }
        while (newest != flood);

        Assert.InRange(relayed, TankStateService.BucketCapacity, flood / 2);
        Assert.DoesNotContain(await DrainAsync(a), f => f.Type == MessageTypes.Error);
    }

    // ── refusals ─────────────────────────────────────────────────────────────────

    public static TheoryData<string> OutOfRangeCases => new()
    {
        "position", "linearVelocity", "angularVelocity", "turretYaw", "turretRate", "negativeSeq", "negativeIncarnation",
    };

    [Theory]
    [MemberData(nameof(OutOfRangeCases))]
    public async Task TankState_OutOfRange_IsDroppedSilently_WithNoErrorFrame(string what)
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        var bad = TankStateTestData.Wire(seq: 5);
        switch (what)
        {
            case "position": bad["position"] = new Vector3Dto(0, 10_000.5, 0); break;
            case "linearVelocity": bad["linearVelocity"] = new Vector3Dto(1_500, 0, 0); break;
            case "angularVelocity": bad["angularVelocity"] = new Vector3Dto(0, 0, -1_001); break;
            case "turretYaw": bad["turretYaw"] = 13.0; break;
            case "turretRate": bad["turretRate"] = 2_000.0; break;
            case "negativeSeq": bad["seq"] = -1; break;
            case "negativeIncarnation": bad["incarnation"] = -3; break;
            default: throw new ArgumentOutOfRangeException(nameof(what));
        }

        await SendStateAsync(a, bad);
        await SendStateAsync(a, TankStateTestData.Wire(seq: 10));

        // The only thing b ever sees is the valid one that followed.
        var relayed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(10, relayed.Payload.GetProperty("seq").GetInt32());

        var seenBySender = await DrainAsync(a);
        Assert.DoesNotContain(seenBySender, f => f.Type == MessageTypes.Error);
        var extra = await DrainAsync(b);
        Assert.DoesNotContain(extra, f => f.Type == MessageTypes.BattleTankState);
    }

    public static TheoryData<string> MalformedCases => new()
    {
        "missing:seq", "missing:incarnation", "missing:snap", "missing:sentMs", "missing:position", "missing:rotation",
        "missing:linearVelocity", "missing:angularVelocity", "missing:turretYaw", "missing:turretRate", "missing:throttle",
        "missing:steer", "null:position", "throttle:2", "steer:-2", "quaternion:zero", "quaternion:huge",
        "seq:fraction", "turretYaw:string", "payload:array",
        // A component missing inside a vector or the quaternion is a missing member too, not a silent 0.0.
        "missing:position.z", "missing:position.x", "missing:rotation.w", "missing:linearVelocity.y", "missing:angularVelocity.x",
    };

    [Theory]
    [MemberData(nameof(MalformedCases))]
    public async Task TankState_Malformed_IsAnsweredWithInvalidPayload_AndNotRelayed(string what)
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        if (what == "payload:array")
        {
            await WsTest.SendRawTextAsync(a.Socket, """{"type":"battle.tank.state","payload":[1,2,3]}""", Ct);
        }
        else
        {
            var body = TankStateTestData.Wire();
            var (kind, member) = what.Split(':') is [var k, var m] ? (k, m) : throw new ArgumentException(what);
            switch (kind)
            {
                case "missing" when member.Split('.') is [var outer, var component]:
                    var inner = JsonSerializer.SerializeToNode(body[outer], ArenaJson.Options)!.AsObject();
                    Assert.True(inner.Remove(component));
                    body[outer] = inner;
                    break;
                case "missing": body.Remove(member); break;
                case "null": body[member] = null; break;
                case "throttle": body["throttle"] = int.Parse(member); break;
                case "steer": body["steer"] = int.Parse(member); break;
                case "quaternion": body["rotation"] = member == "zero" ? new QuaternionDto(0, 0, 0, 0) : new QuaternionDto(1, 1, 1, 1); break;
                case "seq": body["seq"] = 1.5; break;
                case "turretYaw": body["turretYaw"] = "left"; break;
                default: throw new ArgumentOutOfRangeException(nameof(what));
            }

            await SendStateAsync(a, body);
        }

        var error = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleTankState, error.GetString("requestType"));

        var seenByReceiver = await DrainAsync(b);
        Assert.DoesNotContain(seenByReceiver, f => f.Type == MessageTypes.BattleTankState);
    }

    [Fact]
    public async Task TankState_ANumberBeyondDoubleRange_IsNonFinite_AndAnsweredWithInvalidPayload()
    {
        var (a, b, _) = await TwoPlayersInABattleAsync();

        // 1e999 parses to +infinity instead of failing, so only the finite check stands between it and every receiver.
        await WsTest.SendRawTextAsync(a.Socket, """
            {"type":"battle.tank.state","payload":{"seq":1,"incarnation":0,"snap":false,"sentMs":1,
             "position":{"x":1e999,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0,"w":1},
             "linearVelocity":{"x":0,"y":0,"z":0},"angularVelocity":{"x":0,"y":0,"z":0},
             "turretYaw":0,"turretRate":0,"throttle":0,"steer":0}}
            """, Ct);

        var error = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
        Assert.DoesNotContain(await DrainAsync(b), f => f.Type == MessageTypes.BattleTankState);
    }

    [Fact]
    public async Task TankState_InvalidPayloadIsAnsweredEvenFromAPlayerInNoBattle()
    {
        var lone = await ConnectNewPlayerAsync("lone");
        var body = TankStateTestData.Wire();
        body.Remove("position");

        await SendStateAsync(lone, body);

        var error = await WsTest.ReceiveTypeAsync(lone.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
    }

    [Fact]
    public async Task TankState_FromAPlayerInNoBattle_IsDroppedWithNoErrorFrame()
    {
        var (_, b, _) = await TwoPlayersInABattleAsync();
        var lone = await ConnectNewPlayerAsync("lone");

        // ~20 Hz for a second: if any of these were answered with not_in_battle the client would show a toast each.
        for (var seq = 1; seq <= 20; seq++)
        {
            await SendStateAsync(lone, TankStateTestData.Wire(seq: seq));
        }

        var seenByLone = await DrainAsync(lone);
        Assert.DoesNotContain(seenByLone, f => f.Type == MessageTypes.Error);
        var seenByMember = await DrainAsync(b);
        Assert.DoesNotContain(seenByMember, f => f.Type == MessageTypes.BattleTankState);
    }

    // ── late join ────────────────────────────────────────────────────────────────

    [Fact]
    public async Task LateJoiner_ReceivesTheFullStoredStateOfEveryOtherMember_AfterJoinedAndUpserted()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SendStateAsync(a, TankStateTestData.Wire(seq: 3, incarnation: 1, sentMs: 3_000));
        await SendStateAsync(b, TankStateTestData.Wire(seq: 9, sentMs: 9_000));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct); // a's is stored once b has it
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleTankState, Ct); // and b's once a has it

        var late = await ConnectNewPlayerAsync("late");
        await WsTest.SendAsync(late.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var frames = await CollectUntilAsync(late.Socket, f => f.Type == MessageTypes.BattleTankStates);

        // Order: battle.joined, then the battle.upserted that publishes the joiner, then the snapshot.
        var joinedAt = frames.FindIndex(f => f.Type == MessageTypes.BattleJoined);
        var upsertedAt = frames.FindIndex(f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId);
        var statesAt = frames.Count - 1;
        Assert.True(joinedAt >= 0 && joinedAt < upsertedAt && upsertedAt < statesAt, "joined, upserted, states — in that order");

        var states = frames[statesAt].Payload.GetProperty("states");
        Assert.Equal(2, states.GetArrayLength());
        var byPlayer = states.EnumerateArray().ToDictionary(s => s.GetProperty("playerId").GetString()!);
        Assert.Equal(new[] { a.Id, b.Id }.Order(StringComparer.Ordinal).ToArray(), states.EnumerateArray().Select(s => s.GetProperty("playerId").GetString()!).ToArray()); // ordered by player id

        // The full state, not the original's position-only snapshot.
        var fromA = byPlayer[a.Id];
        Assert.Equal(3, fromA.GetProperty("seq").GetInt32());
        Assert.Equal(1, fromA.GetProperty("incarnation").GetInt32());
        Assert.Equal(3_000, fromA.GetProperty("sentMs").GetInt32());
        Assert.Equal(12.5, fromA.GetProperty("position").GetProperty("x").GetDouble());
        Assert.Equal(0.7071068, fromA.GetProperty("rotation").GetProperty("w").GetDouble());
        Assert.Equal(-8.0, fromA.GetProperty("linearVelocity").GetProperty("z").GetDouble());
        Assert.Equal(0.5, fromA.GetProperty("angularVelocity").GetProperty("y").GetDouble());
        Assert.Equal(0.25, fromA.GetProperty("turretYaw").GetDouble());
        Assert.Equal(-0.1, fromA.GetProperty("turretRate").GetDouble());
        Assert.Equal(1, fromA.GetProperty("throttle").GetInt32());
        Assert.Equal(-1, fromA.GetProperty("steer").GetInt32());
        Assert.Equal(9, byPlayer[b.Id].GetProperty("seq").GetInt32());
    }

    [Fact]
    public async Task LateJoiner_GetsNoStatesFrameWhenNobodyHasSentAPose()
    {
        var battleId = await CreateBattleAsync(await ConnectNewPlayerAsync("host"));
        var first = await ConnectNewPlayerAsync("first");
        await JoinAsync(first, battleId, "red");

        var seen = await DrainAsync(first);

        Assert.DoesNotContain(seen, f => f.Type == MessageTypes.BattleTankStates);
    }

    [Fact]
    public async Task LateJoiner_DoesNotReceiveItsOwnStoredStateBack()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SendStateAsync(a, TankStateTestData.Wire(seq: 4));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        // a switches team inside the battle: a second battle.join, answered like a join — but a's own pose is not
        // among the states it is handed (and, being a fresh baseline, is not stored any more either).
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleJoin, new { battleId, team = "blue" }, Ct);
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleJoined, Ct);
        var seen = await DrainAsync(a);

        Assert.DoesNotContain(seen, f => f.Type == MessageTypes.BattleTankStates);
    }

    // ── forgetting ───────────────────────────────────────────────────────────────

    [Fact]
    public async Task Leave_ForgetsTheStoredState_SoALaterJoinerIsNotHandedAGhost()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SendStateAsync(a, TankStateTestData.Wire(seq: 4));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        await LeaveAsync(a, battleId);

        var late = await ConnectNewPlayerAsync("late");
        await JoinAsync(late, battleId, "red");
        var seen = await DrainAsync(late);
        Assert.DoesNotContain(seen, f => f.Type == MessageTypes.BattleTankStates);
    }

    [Fact]
    public async Task Disconnect_ForgetsTheStoredState_SoALaterJoinerIsNotHandedAGhost()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SendStateAsync(a, TankStateTestData.Wire(seq: 4));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        // a's socket goes away without a battle.leave; b learns of it from the roster that no longer lists a.
        await a.Socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", Ct);
        await WsTest.ReceiveUntilAsync(
            b.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Red.Count == 0,
            Ct);

        var late = await ConnectNewPlayerAsync("late");
        await JoinAsync(late, battleId, "red");
        var seen = await DrainAsync(late);
        Assert.DoesNotContain(seen, f => f.Type == MessageTypes.BattleTankStates);
    }

    [Fact]
    public async Task Join_StartsFromAFreshBaseline_ForAnotherBattleAndForATeamSwitch()
    {
        var (a, b, first) = await TwoPlayersInABattleAsync();
        await SendStateAsync(a, TankStateTestData.Wire(seq: 50));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        // a moves to a second battle: its pose in the first is forgotten, so a later joiner of the first gets no ghost…
        var host = await ConnectNewPlayerAsync("host");
        var second = await CreateBattleAsync(host);
        var watcher = await ConnectNewPlayerAsync("watch");
        await JoinAsync(watcher, second, "blue");
        await JoinAsync(a, second, "red");
        var late = await ConnectNewPlayerAsync("late");
        await JoinAsync(late, first, "red");
        Assert.DoesNotContain(await DrainAsync(late), f => f.Type == MessageTypes.BattleTankStates);

        // …and the sequence restarts: seq 1 is well below the old 50 and is taken.
        await SendStateAsync(a, TankStateTestData.Wire(seq: 1));
        var moved = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(a.Id, moved.GetString("playerId"));
        Assert.Equal(1, moved.Payload.GetProperty("seq").GetInt32());

        // A team switch (the same battle, the other team) is a join too, and starts fresh in the same way.
        await SendStateAsync(a, TankStateTestData.Wire(seq: 60));
        await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleTankState, Ct);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleJoin, new { battleId = second, team = "blue" }, Ct);
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleJoined, Ct);
        await SendStateAsync(a, TankStateTestData.Wire(seq: 2));
        var afterSwitch = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(2, afterSwitch.Payload.GetProperty("seq").GetInt32());
    }

    [Fact]
    public async Task Join_ThatTheServerRefuses_LeavesTheStoredStateAlone()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SendStateAsync(a, TankStateTestData.Wire(seq: 4));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        // a asks for the team it is already on: refused, and nothing about a's place in the battle has changed.
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.AlreadyInTeam, refused.GetString("code"));

        var late = await ConnectNewPlayerAsync("late");
        await WsTest.SendAsync(late.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var frames = await CollectUntilAsync(late.Socket, f => f.Type == MessageTypes.BattleTankStates);

        Assert.Equal(a.Id, Assert.Single(frames[^1].Payload.GetProperty("states").EnumerateArray()).GetProperty("playerId").GetString());
    }

    // ── a replaced connection (4409) ─────────────────────────────────────────────

    [Fact]
    public async Task AReplacedConnection_GivesUpItsBattleSeat_SoNoFrozenGhostIsLeftBehind()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SendStateAsync(a, TankStateTestData.Wire(seq: 3));
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleTankState, Ct);

        // The same account opens a second connection: a relaunch while the first is still running, or a reconnect after
        // a blip the server has not noticed yet. The old socket is closed with 4409, and — as the client assumes of every
        // socket that closes (net_client.gd _forget_battle_membership) — its battle seat goes with it.
        var again = await ReconnectAsync(a);
        Assert.Equal(4409, await WsTest.ReceiveCloseAsync(a.Socket, Ct));

        // The new session's own battles.snapshot already shows the roster without the old seat…
        var listed = again.Welcome.Single(f => f.Type == MessageTypes.BattlesSnapshot).Payload.GetProperty("battles")
            .EnumerateArray().Single(battle => battle.GetProperty("id").GetString() == battleId)
            .Deserialize<BattleDto>(ArenaJson.Options)!;
        Assert.DoesNotContain(listed.Red.Concat(listed.Blue), p => p.Id == a.Id);

        // …every other member is told the seat is empty…
        var roster = await WsTest.ReceiveUntilAsync(
            b.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Red.Count == 0,
            Ct);
        Assert.Equal(b.Id, Assert.Single(BattleOf(roster).Blue).Id);

        // …a later joiner is handed no pose for a tank nobody drives…
        var late = await ConnectNewPlayerAsync("late");
        await JoinAsync(late, battleId, "blue");
        Assert.DoesNotContain(await DrainAsync(late), f => f.Type == MessageTypes.BattleTankStates);

        // …and the new session can sit down on the very team the old one held (no already_in_team).
        await JoinAsync(again, battleId, "red");
    }

    [Fact]
    public async Task AReplacedConnection_IsNoLongerListenedTo_WhileItCloses()
    {
        var host = await ConnectNewPlayerAsync("host");
        var battleId = await CreateBattleAsync(host);
        var old = await ConnectNewPlayerAsync("old");

        var again = await ReconnectAsync(old);

        // A frame the old client still had on its way when it was replaced: a join from it must not seat the player behind
        // the back of the session that replaced it (which would then sit in the lobby, listed in a battle it is not in).
        try
        {
            await WsTest.SendAsync(old.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        }
        catch (Exception ex) when (ex is WebSocketException or InvalidOperationException)
        {
            // already closed on this side: nothing was sent, which is the point anyway
        }

        var seenByOld = await CollectUntilClosedAsync(old.Socket);
        Assert.DoesNotContain(MessageTypes.BattleJoined, seenByOld);

        // The old connection's handler has finished once the registry holds only the new one.
        var registry = _factory.Services.GetRequiredService<Arena.Server.Realtime.ConnectionRegistry>();
        Assert.True(
            SpinWait.SpinUntil(() => registry.All.Count(c => c.PlayerId == old.Id) == 1, WsTest.Timeout),
            "the replaced connection is cleaned up");
        Assert.Null(_factory.Services.GetRequiredService<BattleService>().GetBattleIdOf(old.Id));
        Assert.DoesNotContain(await DrainAsync(again), f => f.Type == MessageTypes.BattleJoined);
    }

    // ── a direct switch from one battle to another ───────────────────────────────

    [Fact]
    public async Task ADirectSwitch_LeavesTheOldBattlesCountersAndCombatStateBehind_EvenWhenNoLoadoutIsSeeded()
    {
        var garage = new SwitchableLoadouts();
        using var host = _factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
        {
            services.RemoveAll<ICombatLoadoutSource>();
            services.AddSingleton<ICombatLoadoutSource>(garage);
        }));
        using var client = host.CreateClient();

        var player = await ConnectNewPlayerAsync("switch", host, client);
        var shooter = await ConnectNewPlayerAsync("shoot", host, client);
        var first = await CreateBattleAsync(player);
        var second = await CreateBattleAsync(shooter);
        await JoinAsync(player, first, "red");
        await JoinAsync(shooter, second, "blue");
        var combat = host.Services.GetRequiredService<CombatService>();
        // Both on the field (the respawn handshake itself is FirstSpawn_ReadyPrepareRespawnActivate_RoundTripOverTheRealHub).
        await combat.SpawnActiveForTestsAsync(first, player.Id, Ct);
        await combat.SpawnActiveForTestsAsync(second, shooter.Id, Ct);

        // A death in the first battle…
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        Assert.Equal(player.Id, (await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleKilled, Ct)).GetString("victimId"));

        // …then straight into the second with no battle.leave, while the garage cannot be read, so nothing is seeded.
        garage.Broken = true;
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleJoin, new { battleId = second, team = "red" }, Ct);
        var roster = await WsTest.ReceiveUntilAsync(
            shooter.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == second && BattleOf(f).Red.Any(p => p.Id == player.Id),
            Ct);
        garage.Broken = false;

        // The first battle's death is not the second's: the very first roster that lists the player here reads zero…
        Assert.Equal(0, BattleOf(roster).Red.Single(p => p.Id == player.Id).Deaths);

        // …and the first battle's (dead) combat state is gone — nothing was seeded, so nothing is left at all…
        Assert.Null(combat.TryGetCombatant(player.Id));

        // …so once the player is on the field here they can be hit: a hit on a victim whose state belongs to another
        // battle is refused as unknown_target, and one on a corpse deals nothing, so a battle.damaged at all means fresh,
        // living state for this battle (read from the garage once it was mended).
        await combat.SpawnActiveForTestsAsync(second, player.Id, Ct);
        // A gun's hit spends an accepted shot (final fix pass, hit authority): the shot first, as a client sends it.
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, new
        {
            turretId = "smoky",
            modification = 0,
            muzzle = 0,
            origin = new Vector3Dto(0, 1, 0),
            direction = new Vector3Dto(0, 0, 1),
            clientTimeMs = 0,
        }, Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleHit, new
        {
            turretId = "smoky",
            modification = 0,
            targets = new[] { new { playerId = player.Id, point = new Vector3Dto(0, 1, 0), distance = 10.0, pierceIndex = 0 } },
        }, Ct);
        var damaged = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleDamaged, Ct);
        Assert.Equal(player.Id, damaged.GetString("playerId"));
        Assert.Equal(200.0, damaged.Payload.GetProperty("maxHealth").GetDouble());
    }

    // ── battle.hit's localPoint: the push point in the victim's own frame (WC-1, WC-2) ──────────────────────────────

    [Fact]
    public async Task BattleHit_WithALocalPointBeyondTenMetres_IsInvalidPayload()
    {
        // The local point is relayed to the victim's physics as a lever arm, so it is bounded like any reported vector:
        // every component finite and within CombatService.MaxHitLocalPointMetres (ASSUMPTION A-S29), else the whole hit is refused.
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SpawnActiveAsync(battleId, a);
        await SpawnActiveAsync(battleId, b);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleShot, Shot("smoky"), Ct);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleHit, new
        {
            turretId = "smoky",
            modification = 0,
            targets = new[]
            {
                new
                {
                    playerId = b.Id, point = new Vector3Dto(0, 1, -5), distance = 5.0, pierceIndex = 0,
                    localPoint = new Vector3Dto(10.01, 0, 0),
                },
            },
        }, Ct);

        var error = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleHit, error.GetString("requestType"));
        Assert.DoesNotContain(await DrainAsync(b), f => f.Type == MessageTypes.BattleDamaged);
        var victim = _factory.Services.GetRequiredService<CombatService>().TryGetCombatant(b.Id)!;
        Assert.Equal(victim.MaxHealth, victim.Health);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(-1)]
    [InlineData(21)]
    public async Task BattleHit_WithAPelletCountOutsideTheVolley_IsInvalidPayload(int pellets)
    {
        // targets[].pellets is the hammer's: 1..CombatService.HammerPelletCount, else the whole hit is refused like any malformed
        // entry — the share of a volley a victim takes is read off it.
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SpawnActiveAsync(battleId, a);
        await SpawnActiveAsync(battleId, b);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleShot, Shot("smoky"), Ct);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleHit, new
        {
            turretId = "smoky",
            modification = 0,
            targets = new[]
            {
                new { playerId = b.Id, point = new Vector3Dto(0, 1, -5), distance = 5.0, pierceIndex = 0, pellets },
            },
        }, Ct);

        var error = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleHit, error.GetString("requestType"));
        var victim = _factory.Services.GetRequiredService<CombatService>().TryGetCombatant(b.Id)!;
        Assert.Equal(victim.MaxHealth, victim.Health);
    }

    [Fact]
    public async Task BattleHit_LocalPoint_IsRelayedOnBattleDamaged()
    {
        var (a, b, battleId) = await TwoPlayersInABattleAsync();
        await SpawnActiveAsync(battleId, a);
        await SpawnActiveAsync(battleId, b);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleShot, Shot("smoky"), Ct);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleHit, new
        {
            turretId = "smoky",
            modification = 0,
            targets = new[]
            {
                new
                {
                    playerId = b.Id, point = new Vector3Dto(0, 1, -5), distance = 5.0, pierceIndex = 0,
                    localPoint = new Vector3Dto(0.5, 1.0, -2.0),
                },
            },
        }, Ct);

        var damaged = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleDamaged, Ct);
        Assert.Equal(b.Id, damaged.GetString("playerId"));
        Assert.Equal(new Vector3Dto(0.5, 1.0, -2.0),
            damaged.Payload.GetProperty("localPoint").Deserialize<Vector3Dto>(ArenaJson.Options));
        Assert.False(damaged.Payload.TryGetProperty("atCentre", out _));
    }

    // ── shaft's zoom edge ────────────────────────────────────────────────────────

    [Fact]
    public async Task BattleAim_IsRelayedAsTheZoomEdgeAlone_WithNoDirection()
    {
        // RSC draws no laser pointer and relays no aim direction: laserPointerBlueColor / laserPointerRedColor
        // (D/shots-data.json:57-58) have no reader, and another player's shaft shows the zoom loop only
        // (AS/alternativa/tanks/models/weapon/shaft/Dilewa.as; owner decision r8, O-R8). The relay is the player and the
        // edge, whatever the sender adds to it.
        var a = await ConnectNewPlayerAsync("aimA");
        var b = await ConnectNewPlayerAsync("aimB");
        await EquipShaftAsync(a.Auth);
        var battleId = await CreateBattleAsync(a);
        await JoinAsync(a, battleId, "red");
        await JoinAsync(b, battleId, "blue");
        await SpawnActiveAsync(battleId, a);

        await WsTest.SendAsync(a.Socket, MessageTypes.BattleAim,
            new { turretId = "shaft", aiming = true, energy = 1.0, direction = new Vector3Dto(1, 0, 0) }, Ct);

        var changed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleAimChanged, Ct);
        Assert.Equal(new[] { "aiming", "playerId" }, changed.Payload.EnumerateObject().Select(p => p.Name).Order(StringComparer.Ordinal));
        Assert.Equal(a.Id, changed.GetString("playerId"));
        Assert.True(changed.Payload.GetProperty("aiming").GetBoolean());
    }

    // ── the loadout on PlayerRef ─────────────────────────────────────────────────

    [Fact]
    public async Task Roster_CarriesEachPlayersEquippedLoadoutOnTheWire()
    {
        var plain = await ConnectNewPlayerAsync("plain"); // the default garage: smoky / hunter / green, all level 0
        var fancy = await ConnectNewPlayerAsync("fancy");
        await EquipFancyLoadoutAsync(fancy.Auth); // railgun m2 on hornet m1 in emerald

        var battleId = await CreateBattleAsync(plain);
        await JoinAsync(plain, battleId, "red");
        await WsTest.SendAsync(fancy.Socket, MessageTypes.BattleJoin, new { battleId, team = "blue" }, Ct);
        var upserted = await WsTest.ReceiveUntilAsync(
            plain.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Blue.Count == 1,
            Ct);

        // The keys are really on the wire, camelCase, nested under each roster row…
        var roster = upserted.Payload.GetProperty("battle");
        var plainLoadout = roster.GetProperty("red")[0].GetProperty("loadout");
        var fancyLoadout = roster.GetProperty("blue")[0].GetProperty("loadout");
        Assert.Equal(plain.Id, roster.GetProperty("red")[0].GetProperty("id").GetString());
        Assert.Equal(fancy.Id, roster.GetProperty("blue")[0].GetProperty("id").GetString());
        // The five look values; the skins are omitted while null (docs/GARAGE_2017_2019_SPEC.md §6.2).
        Assert.Equal(5, plainLoadout.EnumerateObject().Count());

        // …and carry what each player's garage had equipped at the moment they joined.
        Assert.Equal("hunter", plainLoadout.GetProperty("hullId").GetString());
        Assert.Equal(0, plainLoadout.GetProperty("hullModification").GetInt32());
        Assert.Equal("smoky", plainLoadout.GetProperty("turretId").GetString());
        Assert.Equal(0, plainLoadout.GetProperty("turretModification").GetInt32());
        Assert.Equal("green", plainLoadout.GetProperty("paintId").GetString());

        Assert.Equal("hornet", fancyLoadout.GetProperty("hullId").GetString());
        Assert.Equal(1, fancyLoadout.GetProperty("hullModification").GetInt32());
        Assert.Equal("railgun", fancyLoadout.GetProperty("turretId").GetString());
        Assert.Equal(2, fancyLoadout.GetProperty("turretModification").GetInt32());
        Assert.Equal("emerald", fancyLoadout.GetProperty("paintId").GetString());

        // A player who connects later sees the very same rows in battles.snapshot: the field rides on every roster.
        var observer = await ConnectNewPlayerAsync("observer");
        var snapshot = observer.Welcome.Single(f => f.Type == MessageTypes.BattlesSnapshot).Payload.GetProperty("battles");
        var listed = snapshot.EnumerateArray().Single(b => b.GetProperty("id").GetString() == battleId);
        Assert.Equal("railgun", listed.GetProperty("blue")[0].GetProperty("loadout").GetProperty("turretId").GetString());
        Assert.Equal("green", listed.GetProperty("red")[0].GetProperty("loadout").GetProperty("paintId").GetString());
    }

    [Fact]
    public async Task ThePublishedLoadout_IsTheOneTheWrongTurretCheckAccepts_EvenAfterTheGarageChanges()
    {
        var shooter = await ConnectNewPlayerAsync("shoot");
        var watcher = await ConnectNewPlayerAsync("watch");
        var battleId = await CreateBattleAsync(shooter);
        await JoinAsync(shooter, battleId, "red"); // published: smoky m0 (the garage default)
        await JoinAsync(watcher, battleId, "blue");

        // A second window equips a railgun mid-battle. The look everybody was told about does not change, and neither
        // does what the server accepts: the join-time snapshot is the one truth (it used to be read at the first shot).
        await GrantRailgunRankAsync(shooter.Auth);
        using (var bought = await PostAsync("/api/garage/buy", shooter.Auth.AccessToken, new GarageItemRequest("railgun")))
        {
            bought.EnsureSuccessStatusCode();
        }

        using (var equipped = await PostAsync("/api/garage/equip", shooter.Auth.AccessToken, new GarageItemRequest("railgun")))
        {
            equipped.EnsureSuccessStatusCode();
        }

        await _factory.Services.GetRequiredService<CombatService>().SpawnActiveForTestsAsync(battleId, shooter.Id, Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, Shot("railgun"), Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, Shot("smoky"), Ct);

        var fired = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleShotFired, Ct);
        Assert.Equal("smoky", fired.GetString("turretId"));
        Assert.Equal(shooter.Id, fired.GetString("playerId"));

        await DrainAsync(shooter);
        var extra = await DrainAsync(watcher);
        Assert.DoesNotContain(extra, f => f.Type == MessageTypes.BattleShotFired); // the railgun shot was refused
    }

    [Fact]
    public async Task ATeamSwitchRepublishesTheJoinTimeLoadout_ButALeaveAndRejoinReadsTheGarageAgain()
    {
        var player = await ConnectNewPlayerAsync("switch");
        var watcher = await ConnectNewPlayerAsync("watch");
        var battleId = await CreateBattleAsync(player);
        await JoinAsync(player, battleId, "red"); // published: smoky, the garage default
        await JoinAsync(watcher, battleId, "blue");

        await GrantRailgunRankAsync(player.Auth);
        using (var bought = await PostAsync("/api/garage/buy", player.Auth.AccessToken, new GarageItemRequest("railgun")))
        {
            bought.EnsureSuccessStatusCode();
        }

        using (var equipped = await PostAsync("/api/garage/equip", player.Auth.AccessToken, new GarageItemRequest("railgun")))
        {
            equipped.EnsureSuccessStatusCode();
        }

        // A team switch is a second battle.join of the same battle: it re-publishes what the combat layer already holds
        // for the player (smoky), so the roster and the wrong_turret check keep agreeing.
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleJoin, new { battleId, team = "blue" }, Ct);
        var switched = await WsTest.ReceiveUntilAsync(
            watcher.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Blue.Any(p => p.Id == player.Id),
            Ct);
        var switchedRow = BattleOf(switched).Blue.Single(p => p.Id == player.Id);
        Assert.Equal("smoky", switchedRow.Loadout!.TurretId);
        Assert.Equal("green", switchedRow.Loadout.PaintId);

        // Leaving ends the stay, so the next join is a fresh one and reads the garage as it is now.
        await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleJoined, Ct);
        await LeaveAsync(player, battleId);
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var rejoined = await WsTest.ReceiveUntilAsync(
            watcher.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Red.Any(p => p.Id == player.Id),
            Ct);
        Assert.Equal("railgun", BattleOf(rejoined).Red.Single(p => p.Id == player.Id).Loadout!.TurretId);
    }

    [Fact]
    public async Task APlayerWhoseGarageCannotBeRead_StillJoins_WithTheLoadoutAbsentFromTheWire()
    {
        // The real garage seeds defaults for a player with no rows, so "no garage" is only reachable by a read that
        // fails: this host swaps the loadout source for one that throws, everything else is the real composition root.
        using var broken = _factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
        {
            services.RemoveAll<ICombatLoadoutSource>();
            services.AddSingleton<ICombatLoadoutSource, ThrowingLoadouts>();
        }));
        using var client = broken.CreateClient();

        var first = await ConnectNewPlayerAsync("nogarage1", broken, client);
        var second = await ConnectNewPlayerAsync("nogarage2", broken, client);
        var battleId = await CreateBattleAsync(first);

        await JoinAsync(first, battleId, "red");
        await WsTest.SendAsync(second.Socket, MessageTypes.BattleJoin, new { battleId, team = "blue" }, Ct);
        var joined = await WsTest.ReceiveTypeAsync(second.Socket, MessageTypes.BattleJoined, Ct);
        Assert.Equal(battleId, joined.GetString("battleId"));
        var upserted = await WsTest.ReceiveUntilAsync(
            first.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Blue.Count == 1,
            Ct);

        // Absent — the key is not there, not sent as null — on both rows; the counters and the ping keys are unaffected.
        var roster = upserted.Payload.GetProperty("battle");
        Assert.False(roster.GetProperty("red")[0].TryGetProperty("loadout", out _));
        Assert.False(roster.GetProperty("blue")[0].TryGetProperty("loadout", out _));
        Assert.True(roster.GetProperty("red")[0].TryGetProperty("kills", out _));
        Assert.Equal(first.Id, BattleOf(upserted).Red.Single().Id);
        Assert.Null(BattleOf(upserted).Red.Single().Loadout);

        // And the player is a full member: the pose stream works.
        await WsTest.SendAsync(first.Socket, MessageTypes.BattleTankState, TankStateTestData.Wire(), Ct);
        var relayed = await WsTest.ReceiveTypeAsync(second.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(first.Id, relayed.GetString("playerId"));
    }

    [Fact]
    public void TheContainerWiresTheHostedSweeperToTheCombatAndTankStateServices()
    {
        // BattleSweeper takes both as optional constructor parameters, so a registration slip would silently leave them
        // null and the sweep would stop forgetting anything: pin that the real composition root supplies the real ones.
        var sweeper = _factory.Services.GetServices<Microsoft.Extensions.Hosting.IHostedService>().OfType<BattleSweeper>().Single();
        const System.Reflection.BindingFlags Fields = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;

        Assert.Same(_factory.Services.GetRequiredService<CombatService>(), typeof(BattleSweeper).GetField("_combat", Fields)!.GetValue(sweeper));
        Assert.Same(_factory.Services.GetRequiredService<TankStateService>(), typeof(BattleSweeper).GetField("_tankStates", Fields)!.GetValue(sweeper));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private sealed record Session(WebSocket Socket, AuthResponse Auth, List<WsFrame> Welcome)
    {
        public string Id => Auth.Player.Id;
    }

    /// <summary>A garage that is down: every read throws, as a database failure would.</summary>
    private sealed class ThrowingLoadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => throw new InvalidOperationException("the garage is unavailable");
    }

    /// <summary>A garage that reads smoky m0 on wasp m0 in green until the test breaks it, and again once it mends it.</summary>
    private sealed class SwitchableLoadouts : ICombatLoadoutSource
    {
        private volatile bool _broken;

        public bool Broken
        {
            get => _broken;
            set => _broken = value;
        }

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => _broken
                ? throw new InvalidOperationException("the garage is unavailable")
                : Task.FromResult(new CombatLoadout("smoky", 0, "wasp", 0, 200.0, "green"));
    }

    private async Task<(Session A, Session B, string BattleId)> TwoPlayersInABattleAsync()
    {
        var a = await ConnectNewPlayerAsync("relayA");
        var b = await ConnectNewPlayerAsync("relayB");
        var battleId = await CreateBattleAsync(a);
        await JoinAsync(a, battleId, "red");
        await JoinAsync(b, battleId, "blue");
        return (a, b, battleId);
    }

    private Task SendStateAsync(Session session, Dictionary<string, object?> body)
        => WsTest.SendAsync(session.Socket, MessageTypes.BattleTankState, body, Ct);

    [Fact]
    public async Task APose_NeverStartsOrActivatesALife_TheServerClockAndBattleActivateDo()
    {
        // Before the respawn port the first accepted pose of a life started its protection clock (ConfirmSpawnPose). The
        // reference has no such thing: the spawn is the server's own scheduler and the activation the client's explicit
        // activate_tank (docs/BATTLE_LIFECYCLE.md "Respawn"). A pose — snap or not — changes nothing about the life.
        var player = await ConnectNewPlayerAsync("poseSpawn");
        var battleId = await CreateBattleAsync(player);
        await JoinAsync(player, battleId, "red");
        var combat = _factory.Services.GetRequiredService<CombatService>();
        await DrainAsync(player); // the join's own snapshot (battle.combat.states "joining") is not what is asserted

        await SendStateAsync(player, TankStateTestData.Wire(seq: 1, incarnation: 1, snap: true));
        await SendStateAsync(player, TankStateTestData.Wire(seq: 2, incarnation: 1, snap: false));
        var frames = await DrainAsync(player);

        Assert.DoesNotContain(frames, f => f.Type is MessageTypes.BattleCombatStates or MessageTypes.BattleRespawned
            or MessageTypes.BattleActivated or MessageTypes.BattleSpawnPrepare);
        Assert.Equal(TankLifeState.Joining, combat.LifeStateOf(battleId, player.Id));
        var snapshot = Assert.Single(combat.SnapshotBattle(battleId, [player.Id]));
        Assert.Equal(TankLifeStates.Joining, snapshot.State);
        Assert.False(snapshot.Alive);
    }

    /// <summary>
    /// Puts <paramref name="session"/>'s tank straight onto the field as an active tank through the internal test seam,
    /// for the tests that are about something that needs a living tank and not about the respawn handshake itself.
    /// </summary>
    private Task SpawnActiveAsync(string battleId, Session session)
        => _factory.Services.GetRequiredService<CombatService>().SpawnActiveForTestsAsync(battleId, session.Id, Ct);

    /// <summary>
    /// Sends <c>ping</c> and returns every frame that reached the socket before the <c>pong</c>. The server runs one
    /// receive loop per socket in order, so this doubles as "the server has finished everything I sent before".
    /// </summary>
    private async Task<List<WsFrame>> DrainAsync(Session session)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.Ping, new { }, Ct);
        var frames = new List<WsFrame>();
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(session.Socket, Ct);
            if (frame.Type == MessageTypes.Pong)
            {
                return frames;
            }

            frames.Add(frame);
        }
    }

    /// <summary>The types of every frame from now until the server closes the socket (or it is already closed).</summary>
    private async Task<List<string>> CollectUntilClosedAsync(WebSocket socket)
    {
        var types = new List<string>();
        try
        {
            while (true)
            {
                types.Add((await WsTest.ReceiveFrameAsync(socket, Ct)).Type);
            }
        }
        catch (InvalidOperationException)
        {
            return types; // the close frame (WsTest.ReceiveFrameAsync), or a socket that is already closed
        }
        catch (WebSocketException)
        {
            return types;
        }
    }

    /// <summary>
    /// A second socket for the same account and token — what a relaunched game, or a reconnect after a drop the server
    /// has not noticed yet, opens. The server replaces the first one with it (close code 4409).
    /// </summary>
    private async Task<Session> ReconnectAsync(Session session)
    {
        var wsClient = _factory.Server.CreateWebSocketClient();
        wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + session.Auth.AccessToken;
        var socket = await wsClient.ConnectAsync(new Uri(_factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new Session(socket, session.Auth, welcome);
    }

    /// <summary>Every frame from now up to and including the first that satisfies <paramref name="last"/>.</summary>
    private async Task<List<WsFrame>> CollectUntilAsync(WebSocket socket, Func<WsFrame, bool> last)
    {
        var frames = new List<WsFrame>();
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(socket, Ct);
            frames.Add(frame);
            if (last(frame))
            {
                return frames;
            }
        }
    }

    private async Task<Session> ConnectNewPlayerAsync(
        string prefix = "ws", WebApplicationFactory<Program>? host = null, HttpClient? client = null)
    {
        var auth = await TestApi.RegisterAsync(client ?? _client, TestApi.NewUsername(prefix), ct: Ct);
        var wsClient = (host ?? _factory).Server.CreateWebSocketClient();
        wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await wsClient.ConnectAsync(new Uri((host ?? _factory).Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new Session(socket, auth, welcome);
    }

    /// <summary>Sends battle.create (a 4-player TDM on polygon_summer) and returns the new id from battle.created.</summary>
    private async Task<string> CreateBattleAsync(Session session)
    {
        // Autobalance off (battle_create, BATTLE_SPEC.md §8.3): these tests seat players on whichever team the relay case
        // needs, which the reference default (autobalance on) could refuse.
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleCreate,
            new { mapId = "polygon_summer", mode = "TDM", maxPlayers = 8, autoBalance = false }, Ct);
        var created = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleCreated, Ct);
        return BattleOf(created).Id;
    }

    /// <summary>Sends battle.join and consumes battle.joined and the battle.upserted that follows it.</summary>
    private async Task JoinAsync(Session session, string battleId, string team)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        var joined = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleJoined, Ct);
        Assert.Equal(battleId, joined.GetString("battleId"));
        await WsTest.ReceiveUntilAsync(session.Socket, f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId, Ct);
    }

    /// <summary>Sends battle.leave and consumes battle.left and the battle.upserted that follows it.</summary>
    private async Task LeaveAsync(Session session, string battleId)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleLeave, new { }, Ct);
        var left = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleLeft, Ct);
        Assert.Equal(battleId, left.GetString("battleId"));
        await WsTest.ReceiveUntilAsync(session.Socket, f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId, Ct);
    }

    private static BattleDto BattleOf(WsFrame frame)
    {
        var battle = frame.Payload.GetProperty("battle").Deserialize<BattleDto>(ArenaJson.Options);
        Assert.NotNull(battle);
        return battle!;
    }

    private static object Shot(string turretId) => new
    {
        turretId,
        modification = 0,
        muzzle = 0,
        origin = new Vector3Dto(0, 1, 0),
        direction = new Vector3Dto(0, 0, -1),
        clientTimeMs = 1,
    };

    /// <summary>
    /// Railgun m2 on hornet m1 in emerald, bought and upgraded through the real REST garage. The account is first given
    /// the top rank and a fortune directly in the database, as <c>GarageEndpointsTests</c> does, so no price or rank
    /// gate is what this test is about.
    /// </summary>
    private async Task EquipFancyLoadoutAsync(AuthResponse auth)
    {
        var players = _factory.Services.GetRequiredService<PlayerRepository>();
        Assert.True(await players.UpdateProgressAsync(
            auth.Player.Id, Progression.ThresholdForRank(Progression.RankIds[^1]), 5_000_000, Progression.StartingStars, Ct));

        foreach (var (path, item) in new[]
        {
            ("/api/garage/buy", "railgun"), ("/api/garage/buy", "hornet"), ("/api/garage/buy", "emerald"),
            ("/api/garage/upgrade", "railgun"), ("/api/garage/upgrade", "railgun"), ("/api/garage/upgrade", "hornet"),
            ("/api/garage/equip", "railgun"), ("/api/garage/equip", "hornet"), ("/api/garage/equip", "emerald"),
        })
        {
            using var response = await PostAsync(path, auth.AccessToken, new GarageItemRequest(item));
            Assert.True(response.IsSuccessStatusCode, $"{path} {item} -> {(int)response.StatusCode}");
        }
    }

    /// <summary>
    /// Shaft m0 bought and equipped through the real REST garage, the account first given the top rank and a fortune
    /// directly in the database as <see cref="EquipFancyLoadoutAsync"/> does, so no price or rank gate is what the test is about.
    /// </summary>
    private async Task EquipShaftAsync(AuthResponse auth)
    {
        var players = _factory.Services.GetRequiredService<PlayerRepository>();
        Assert.True(await players.UpdateProgressAsync(
            auth.Player.Id, Progression.ThresholdForRank(Progression.RankIds[^1]), 5_000_000, Progression.StartingStars, Ct));

        foreach (var path in new[] { "/api/garage/buy", "/api/garage/equip" })
        {
            using var response = await PostAsync(path, auth.AccessToken, new GarageItemRequest("shaft"));
            Assert.True(response.IsSuccessStatusCode, $"{path} shaft -> {(int)response.StatusCode}");
        }
    }

    /// <summary>
    /// The railgun's M0 has a rank gate (sergeant since the owner's turret table of 2026-11-05; read from the catalog so a
    /// rebalance does not break this); a new account is a recruit, so it is given that rank directly, as
    /// <see cref="EquipFancyLoadoutAsync"/> does, keeping the starting crystals.
    /// </summary>
    private async Task GrantRailgunRankAsync(AuthResponse auth)
    {
        var players = _factory.Services.GetRequiredService<PlayerRepository>();
        var rank = Arena.Server.Garage.GarageCatalog.DefaultItems.Single(i => i.Id == "railgun").MinRankId(0);
        Assert.True(await players.UpdateProgressAsync(
            auth.Player.Id, Progression.ThresholdForRank(rank), Progression.StartingCrystals, Progression.StartingStars, Ct));
    }

    private async Task<HttpResponseMessage> PostAsync(string path, string token, object body)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = JsonContent.Create(body, body.GetType(), options: ArenaJson.Options),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return await _client.SendAsync(request, Ct);
    }
}
