using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

[Collection(ServerCollection.Name)]
public sealed class ObjectiveWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly List<WebSocket> _sockets = [];
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(40));
    private CancellationToken Ct => _timeout.Token;
    public Task InitializeAsync() => Task.CompletedTask;
    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets) await WsTest.CloseQuietlyAsync(socket);
        _timeout.Dispose();
    }

    [Fact]
    public async Task CtfStateReachesBothTeamsAndLateJoiners_DeathDropsAndDefenderReturns_OutsidePlayersReceiveNoObjectives()
    {
        var red = await Connect("ctfred");
        var blue = await Connect("ctfblue");
        var outside = await Connect("outside");
        var id = await Create(red.Socket, "CTF");
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");
        await Spawn(id, red);
        await Spawn(id, blue);
        await Pose(red.Socket, 1, 100);
        await Touch(red.Socket, "blue");
        var captured = await State(blue.Socket, s => s.Flags.Any(f => f.CarrierId == red.Auth.Player.Id));
        Assert.Equal(id, captured.BattleId);
        Assert.Equal("carried", captured.Flags.Single(f => f.Team == "blue").State);
        await State(red.Socket, s => s.Flags.Any(f => f.CarrierId == red.Auth.Player.Id));

        var late = await Connect("late");
        await Join(late.Socket, id, "red");
        var lateState = await State(late.Socket, _ => true);
        Assert.Equal(red.Auth.Player.Id, lateState.Flags.Single(f => f.Team == "blue").CarrierId);

        await WsTest.SendAsync(red.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleKilled, Ct);
        var dropped = await State(blue.Socket, s => s.Flags.Any(f => f.Team == "blue" && f.State == "dropped"));
        Assert.InRange(dropped.Flags.Single(f => f.Team == "blue").ReturnInMs, 1, 20000);
        await Pose(blue.Socket, 1, 100);
        await Touch(blue.Socket, "blue");
        await State(late.Socket, s => s.Events.Any(e => e.Kind == "flag_returned" && e.PlayerId == blue.Auth.Player.Id));

        // Clients cannot publish objective results or scores.
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleObjectives, new { redScore = 999 }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.UnknownType, refused.GetString("code"));

        await WsTest.SendAsync(outside.Socket, MessageTypes.Ping, new { }, Ct);
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(outside.Socket, Ct);
            Assert.NotEqual(MessageTypes.BattleObjectives, frame.Type);
            Assert.NotEqual(MessageTypes.BattleRoundState, frame.Type);
            if (frame.Type == MessageTypes.Pong) break;
        }
    }

    [Fact]
    public async Task ATouchIsCheckedAgainstTheStoredPose_AndAMalformedOneIsInvalidPayload()
    {
        var red = await Connect("tchred");
        var blue = await Connect("tchblue");
        var id = await Create(red.Socket, "CTF");
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");
        await Spawn(id, red);

        // No pose at all, then a pose 30 m from the blue flag: neither touch takes it.
        await Touch(red.Socket, "blue");
        await Pose(red.Socket, 1, 70);
        await Touch(red.Socket, "blue");
        for (var i = 0; i < 5; i++)
        {
            var state = await State(blue.Socket, _ => true);
            Assert.DoesNotContain(state.Flags, f => f.CarrierId is not null);
        }

        await WsTest.SendAsync(red.Socket, MessageTypes.BattleFlagTouch, new { team = "green" }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, refused.GetString("code"));

        await Pose(red.Socket, 2, 100);
        await Touch(red.Socket, "blue");
        await State(blue.Socket, s => s.Flags.Any(f => f.CarrierId == red.Auth.Player.Id));

        // The F key with no ground below: dropped and returned at once (suicide_flag).
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleFlagDrop, new { overGround = false }, Ct);
        var home = await State(blue.Socket, s => s.Events.Any(e => e.Kind == "flag_returned" && e.PlayerId is null));
        Assert.All(home.Flags, f => Assert.Equal("base", f.State));
    }

    [Fact]
    public async Task CpProgressIsPublishedWithoutClientCaptureCommands_AndLeavingRemovesPresence()
    {
        var red = await Connect("cpred");
        var blue = await Connect("cpblue");
        var id = await Create(red.Socket, "CP");
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");
        await Spawn(id, red);
        await Spawn(id, blue);
        await Pose(red.Socket, 1, 0);
        var taking = await State(blue.Socket, s => s.Points.Any(p => p.Progress < -1 && p.RedCount == 1));
        Assert.Null(taking.Points[0].Owner);
        Assert.Equal(new[] { red.Auth.Player.Id }, taking.Points[0].Occupants);
        // The next step's speed and the step's age travel with the score (CP visuals, owner request of 2026-09-24).
        Assert.Equal(-10, taking.Points[0].ProgressRate);
        Assert.InRange(taking.Points[0].ProgressAgeMs, 0, Arena.Server.Battles.ObjectiveService.PointStepMs);
        await Pose(blue.Socket, 1, 0);
        await State(blue.Socket, s => s.Points[0].Contested);
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleLeft, Ct);
        var left = await State(blue.Socket, s => s.Points[0].RedCount == 0 && s.Points[0].BlueCount == 1);
        Assert.False(left.Points[0].Contested);
        Assert.Contains(left.Events, e => e.Kind == "point_left" && e.PlayerId == red.Auth.Player.Id);
    }

    [Fact]
    public async Task ATankNotYetActive_TakesNoFlag_UntilItIsOnTheFieldAsAnActiveTank()
    {
        // Decision R6 (docs/BATTLE_LIFECYCLE.md "Respawn"): a joining, dead or phantom (newcome) tank takes no flag and
        // holds no point — the reference's CTFModel.java:43 needs `active`. The hub asks CombatService for the life state.
        var red = await Connect("r6red");
        var blue = await Connect("r6blue");
        var id = await Create(red.Socket, "CTF");
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");

        // Still joining (no battle.ready, no spawn): parked on the blue flag and touching it for a dozen objective ticks.
        for (var seq = 1; seq <= 12; seq++)
        {
            await Pose(red.Socket, seq, 100);
            await Touch(red.Socket, "blue");
            var state = await State(blue.Socket, _ => true);
            Assert.DoesNotContain(state.Flags, f => f.CarrierId == red.Auth.Player.Id);
        }

        await Spawn(id, red);
        await Pose(red.Socket, 13, 100);
        await Touch(red.Socket, "blue");
        await State(blue.Socket, s => s.Flags.Any(f => f.CarrierId == red.Auth.Player.Id));
    }

    [Fact]
    public async Task EveryModeGetsItsRoundState_AndAFinishCreditsTheFundOnceThenRestartsTheRound()
    {
        var hub = factory.Services.GetRequiredService<WebSocketHub>();
        var red = await Connect("rndred");
        var blue = await Connect("rndblue");
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode = "TDM", maxPlayers = 8, timeLimitSeconds = 600, scoreLimit = 25 }, Ct);
        var created = (await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        var id = created.GetProperty("id").GetString()!;
        // Fix pass (BATTLE_SPEC.md §8.6): the record carries the round clock for the lobby from the very first publish.
        Assert.InRange(created.GetProperty("timeLeftMs").GetInt32(), 590_000, 600_000);
        await Join(red.Socket, id, "red");
        var joinRound = await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleRoundState, Ct);
        Assert.Equal(600, joinRound.Payload.GetProperty("timeLimitSec").GetInt32());
        Assert.Equal(25, joinRound.Payload.GetProperty("scoreLimit").GetInt32());
        Assert.Equal("running", joinRound.GetString("phase"));
        Assert.InRange(joinRound.Payload.GetProperty("remainingMs").GetInt32(), 590_000, 600_000);
        await Join(blue.Socket, id, "blue");

        // 10 × 42 = 420 crystals of fund; 0 : 0 is a draw, so each team shares ceil(420 / 2) = 210.
        hub.Rounds.AddFund(id, 10.0);
        var fund = await WsTest.ReceiveUntilAsync(blue.Socket, f => f.Type == MessageTypes.BattleRoundState
            && f.Payload.GetProperty("fund").GetInt32() == 420, Ct);
        Assert.Equal(id, fund.GetString("battleId"));

        Assert.True(hub.Rounds.RequestFinish(id));
        Assert.False(hub.Rounds.RequestFinish(id));
        // The credit's profile.updated goes out first, then the table (the reference credits in calculatePrizes before it
        // broadcasts battle_finish, TankKillModel.java:384-387).
        var profile = await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.ProfileUpdated, Ct);
        var crystals = profile.Payload.GetProperty("player").GetProperty("crystals").GetInt32();
        var finished = await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleFinished, Ct);
        var results = finished.Payload.Deserialize<BattleFinishedPayload>(ArenaJson.Options)!;
        Assert.Equal(BattleRoundServiceFinishWindow, results.RestartInMs);
        Assert.Null(results.Winner);
        Assert.Equal(2, results.Players.Count);
        Assert.All(results.Players, p => Assert.Equal(210, p.Reward));
        var stored = await factory.Services.GetRequiredService<PlayerRepository>().GetByIdAsync(blue.Auth.Player.Id, Ct);
        Assert.Equal(crystals, stored!.Crystals);
        Assert.Equal(blue.Auth.Player.Crystals + 210, stored.Crystals);
        // The lobby's copy of the record stops its clock for the window.
        await WsTest.ReceiveUntilAsync(blue.Socket, f => LobbyClock(f, id) == 0, Ct);

        // Combat is gated during the window, and a late joiner sees the table with the countdown as it stands.
        var late = await Connect("rndlate");
        await Join(late.Socket, id, "red");
        var lateRound = await WsTest.ReceiveTypeAsync(late.Socket, MessageTypes.BattleRoundState, Ct);
        Assert.Equal("finished", lateRound.GetString("phase"));
        var lateResults = await WsTest.ReceiveTypeAsync(late.Socket, MessageTypes.BattleFinished, Ct);
        Assert.InRange(lateResults.Payload.GetProperty("restartInMs").GetInt32(), 1, BattleRoundServiceFinishWindow);

        // Ten seconds later: the restart's record runs the battle's own limit again, then round 2, running, fund 0 — and no
        // second credit.
        await WsTest.ReceiveUntilAsync(blue.Socket, f => LobbyClock(f, id) > 590_000, Ct);
        var restarted = await WsTest.ReceiveUntilAsync(blue.Socket, f => f.Type == MessageTypes.BattleRoundState
            && f.Payload.GetProperty("round").GetInt32() == 2, Ct);
        Assert.Equal("running", restarted.GetString("phase"));
        Assert.Equal(0, restarted.Payload.GetProperty("fund").GetInt32());
        var after = await factory.Services.GetRequiredService<PlayerRepository>().GetByIdAsync(blue.Auth.Player.Id, Ct);
        Assert.Equal(stored.Crystals, after!.Crystals);
    }

    [Fact]
    public async Task ASupplyUseInTheFinishWindow_IsRefusedAsInactive_AndConsumesNothing()
    {
        // Fix pass (research objectives.md §3.2 S5): the reference locks every slot with PLAYER_INACTIVE at battle_finish
        // (client-main InventoryModel.as:75-77); the server refuses the REST use in the window with the death's own
        // not_alive, whatever the client sends.
        var hub = factory.Services.GetRequiredService<WebSocketHub>();
        var player = await Connect("supfin");
        // Supplies rebuild: nitro is a Corporal's supply (inventory.json:48, rang_m0 4).
        Assert.True(await factory.Services.GetRequiredService<PlayerRepository>().UpdateProgressAsync(player.Auth.Player.Id,
            Arena.Server.Players.Progression.ThresholdForRank("corporal"), player.Auth.Player.Crystals, player.Auth.Player.Stars, Ct));
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, "/api/garage/supplies/buy", player.Auth.AccessToken, new BuySupplyRequest("nitro", 2)))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        var id = await Create(player.Socket, "DM");
        await Join(player.Socket, id, "red");
        await Spawn(id, player);
        using (var used = await PostAsync(client, UseSupplyPath, player.Auth.AccessToken, new GarageItemRequest("nitro")))
        {
            Assert.Equal(HttpStatusCode.OK, used.StatusCode);
        }

        Assert.True(hub.Rounds.RequestFinish(id));
        await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleFinished, Ct);
        using (var refused = await PostAsync(client, UseSupplyPath, player.Auth.AccessToken, new GarageItemRequest("nitro")))
        {
            await TestApi.AssertErrorAsync(refused, HttpStatusCode.Conflict, ErrorCodes.NotAlive, Ct);
        }

        // Out of the battle the last one is still there: the refusal consumed nothing. (Supplies rebuild: a supply is only
        // used inside a battle now, so the garage state is what tells — docs/SUPPLIES_SPEC.md §2.7.)
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleLeft, Ct);
        using var me = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        me.Headers.Authorization = new AuthenticationHeaderValue("Bearer", player.Auth.AccessToken);
        using var state = await client.SendAsync(me, Ct);
        var garage = await state.Content.ReadFromJsonAsync<GarageStateDto>(ArenaJson.Options, Ct);
        Assert.Equal(1, garage!.Supplies["nitro"]);
    }

    [Fact]
    public async Task AnEquipmentChange_DropsTheCarriedFlagWhereTheTankStood()
    {
        // research objectives.md §3.5: the reference's kPlayer → test() drops the flag at the tank's position
        // (BattlefieldModel.java:283-296, :412-434); the hub's PublishEquipmentChangeAsync → DropKilledObjectives.
        var red = await Connect("eqfred");
        var blue = await Connect("eqfblue");
        var id = await Create(red.Socket, "CTF", equipmentChange: true);
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");
        await Spawn(id, red);
        await Spawn(id, blue);
        await Pose(red.Socket, 1, 100);
        await Touch(red.Socket, "blue");
        await State(blue.Socket, s => s.Flags.Any(f => f.CarrierId == red.Auth.Player.Id));

        await ChangeTurret(red, "railgun");
        await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleEquipmentChanged, Ct);
        var dropped = await State(blue.Socket, s => s.Flags.Any(f => f.Team == "blue" && f.State == "dropped"));
        Assert.Null(dropped.Flags.Single(f => f.Team == "blue").CarrierId);
        Assert.Contains(dropped.Events, e => e.Kind == "flag_dropped" && e.PlayerId == red.Auth.Player.Id);
    }

    [Fact]
    public async Task AnEquipmentChange_TakesTheTankOffTheControlPoint()
    {
        var red = await Connect("eqpred");
        var blue = await Connect("eqpblue");
        var id = await Create(red.Socket, "CP", equipmentChange: true);
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");
        await Spawn(id, red);
        await Pose(red.Socket, 1, 0);
        await State(blue.Socket, s => (s.Points[0].Occupants ?? []).Contains(red.Auth.Player.Id));

        await ChangeTurret(red, "railgun");
        var left = await State(blue.Socket, s => s.Events.Any(e => e.Kind == "point_left" && e.PlayerId == red.Auth.Player.Id));
        Assert.DoesNotContain(red.Auth.Player.Id, left.Points[0].Occupants ?? []);
        Assert.Equal(0, left.Points[0].RedCount);
    }

    /// <summary>The <c>timeLeftMs</c> of a <c>battle.upserted</c> for <paramref name="battleId"/>; -1 for any other frame.</summary>
    private static int LobbyClock(WsFrame frame, string battleId)
    {
        if (frame.Type != MessageTypes.BattleUpserted) return -1;
        var battle = frame.Payload.GetProperty("battle");
        return battle.GetProperty("id").GetString() == battleId && battle.TryGetProperty("timeLeftMs", out var left)
            ? left.GetInt32() : -1;
    }

    private const int BattleRoundServiceFinishWindow = Arena.Server.Battles.BattleRoundService.FinishWindowMs;

    /// <summary>Puts the player's tank on the field as an active tank through the internal test seam.</summary>
    private Task Spawn(string battleId, (WebSocket Socket, AuthResponse Auth) player)
        => factory.Services.GetRequiredService<Arena.Server.Battles.CombatService>()
            .SpawnActiveForTestsAsync(battleId, player.Auth.Player.Id, Ct);

    private async Task<(WebSocket Socket, AuthResponse Auth)> Connect(string prefix)
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return (socket, auth);
    }
    private async Task<string> Create(WebSocket socket, string mode, int? timeLimitSeconds = null, int? scoreLimit = null,
        bool? equipmentChange = null)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode, maxPlayers = 8, timeLimitSeconds, scoreLimit, equipmentChange }, Ct);
        var created = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
        return created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }
    private async Task Join(WebSocket socket, string battleId, string team)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);
    }
    private const string UseSupplyPath = "/api/garage/supplies/use";

    /// <summary>
    /// The in-battle garage's equipment change as the client runs it (EquipmentChangeWebSocketTests): buy and equip
    /// <paramref name="turret"/> over REST, <c>battle.garage.close</c> (answered "changed"), then <c>battle.equipment.apply</c>,
    /// which the server holds for its 3 000 ms countdown and applies when due.
    /// </summary>
    private async Task ChangeTurret((WebSocket Socket, AuthResponse Auth) player, string turret)
    {
        // The account is given the turret's M0 rank first (the RSC railgun needs gefreiter, W/railgun.json:17,
        // docs/RSC_PORT_SPEC.md D5) with the starting crystals: no rank gate is what these tests are about.
        var minRank = Arena.Server.Garage.GarageCatalog.DefaultItems.Single(i => i.Id == turret).MinRankId(0);
        Assert.True(await factory.Services.GetRequiredService<PlayerRepository>().UpdateProgressAsync(player.Auth.Player.Id,
            Arena.Server.Players.Progression.ThresholdForRank(minRank), Arena.Server.Players.Progression.StartingCrystals,
            Arena.Server.Players.Progression.StartingStars, Ct));
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, "/api/garage/buy", player.Auth.AccessToken, new GarageItemRequest(turret)))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        using (var equipped = await PostAsync(client, "/api/garage/equip", player.Auth.AccessToken, new GarageItemRequest(turret)))
        {
            Assert.Equal(HttpStatusCode.OK, equipped.StatusCode);
        }

        await WsTest.SendAsync(player.Socket, MessageTypes.BattleGarageClose, new { seq = 1 }, Ct);
        var closed = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleGarageClosed, Ct);
        Assert.True(closed.Payload.GetProperty("changed").GetBoolean());
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleEquipmentApply, new { seq = 1 }, Ct);
    }

    private static async Task<HttpResponseMessage> PostAsync(HttpClient client, string path, string token, object body)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = JsonContent.Create(body, body.GetType(), options: ArenaJson.Options),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return await client.SendAsync(request);
    }

    private Task Touch(WebSocket socket, string team) => WsTest.SendAsync(socket, MessageTypes.BattleFlagTouch, new { team }, Ct);
    private Task Pose(WebSocket socket, int seq, double x) => WsTest.SendAsync(socket, MessageTypes.BattleTankState, new
    {
        seq, incarnation = 1, snap = true, sentMs = seq * 100,
        position = new { x, y = 0, z = 0 }, rotation = new { x = 0, y = 0, z = 0, w = 1 },
        linearVelocity = new { x = 0, y = 0, z = 0 }, angularVelocity = new { x = 0, y = 0, z = 0 },
        turretYaw = 0, turretRate = 0, throttle = 0, steer = 0,
    }, Ct);
    private async Task<BattleObjectivesPayload> State(WebSocket socket, Func<BattleObjectivesPayload, bool> predicate)
    {
        while (true)
        {
            var frame = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleObjectives, Ct);
            var value = frame.Payload.Deserialize<BattleObjectivesPayload>(ArenaJson.Options)!;
            if (predicate(value)) return value;
        }
    }
}
