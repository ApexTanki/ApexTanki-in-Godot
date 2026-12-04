using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Notifications port (docs/BATTLE_HUD_SPEC.md §2 "Battle messages"; owner request of 2026-09-24: TankiVerse parity):
/// the actor's name on every objective event, the <c>battle.notice</c> contract, and the roster rank the action feed
/// draws its rank icon from.
/// </summary>
public sealed class BattleNotificationUnitTests
{
    private static readonly Vector3Dto RedBase = new(-30, 0, 0);
    private static readonly Vector3Dto BlueBase = new(30, 0, 0);
    private static readonly Vector3Dto Center = new(0, 0, 0);
    private readonly FakeTimeProvider _time = new();
    private readonly ObjectiveService _service;

    public BattleNotificationUnitTests()
    {
        _service = new(new ObjectiveMapCatalog([new("test", RedBase, BlueBase, [new("A", Center)])]), _time);
    }

    // Objectives port (owner request of 2026-09-24: TankiVerse parity): a flag is taken, returned and delivered by the
    // owning client's battle.flag.touch (ObjectiveService.TouchFlag), no longer by a pose near it; the steps below touch.

    [Fact]
    public void EveryFlagEventNamesItsActor_AndTheNameOutlivesTheActorsLeaving()
    {
        var full = Battle(new PlayerRefDto("r", "Mirze"), new PlayerRefDto("b", "Nika"));

        Touch(full, "r", Team.Red, BlueBase, "blue");
        var taken = _service.Tick(full, [Tank("r", Team.Red, BlueBase)])!;
        var takenEvent = taken.Events.Single(e => e.Kind == "flag_taken");
        Assert.Equal("r", takenEvent.PlayerId);
        Assert.Equal("Mirze", takenEvent.PlayerName);

        _time.AdvanceSeconds(5); // past the quick-delivery anticheat
        _service.Tick(full, [Tank("r", Team.Red, RedBase)]);
        Touch(full, "r", Team.Red, RedBase, "red");
        var captured = _service.Tick(full, [Tank("r", Team.Red, RedBase)])!;
        Assert.Equal("Mirze", captured.Events.Single(e => e.Kind == "flag_captured").PlayerName);

        // The carrier takes the flag again and leaves: the roster that arrives afterwards no longer lists them, but the
        // drop still names them — the reference names a departed carrier from its cached carrierData (CTFModel.as:322).
        Touch(full, "r", Team.Red, BlueBase, "blue");
        _service.RemovePlayer("r");
        var withoutCarrier = Battle(new PlayerRefDto("b", "Nika"));
        var dropped = _service.Snapshot(withoutCarrier)!;
        var dropEvent = dropped.Events.Last(e => e.Kind == "flag_dropped");
        Assert.Equal("r", dropEvent.PlayerId);
        Assert.Equal("Mirze", dropEvent.PlayerName);

        // A defender's return names the defender.
        Touch(withoutCarrier, "b", Team.Blue, BlueBase, "blue");
        var returned = _service.Tick(withoutCarrier, [Tank("b", Team.Blue, BlueBase)])!;
        var returnEvent = returned.Events.Last(e => e.Kind == "flag_returned");
        Assert.Equal("b", returnEvent.PlayerId);
        Assert.Equal("Nika", returnEvent.PlayerName);
    }

    [Fact]
    public void EventsWithoutAnActorOrWithAnUnknownActorCarryNoName()
    {
        var battle = Battle(new PlayerRefDto("b", "Nika"));
        // "ghost" is on no roster the match has seen.
        Touch(battle, "ghost", Team.Red, BlueBase, "blue");
        _service.RemovePlayer("ghost");
        var state = _service.Tick(battle, [])!;
        Assert.Null(state.Events.Single(e => e.Kind == "flag_taken").PlayerName);
        Assert.Null(state.Events.Single(e => e.Kind == "flag_dropped").PlayerName);

        _time.AdvanceMilliseconds(ObjectiveService.ReturnDelayMs);
        var automatic = _service.Tick(battle, [])!.Events.Last(e => e.Kind == "flag_returned");
        Assert.Null(automatic.PlayerId);
        Assert.Null(automatic.PlayerName);
        Assert.Null(state.Events.Single(e => e.Kind == "round_started").PlayerName);
    }

    [Fact]
    public void ForgettingTheBattleForgetsItsNames()
    {
        _service.Snapshot(Battle(new PlayerRefDto("r", "Mirze")));
        _service.ForgetBattle("ctf");
        Touch(Battle(), "r", Team.Red, BlueBase, "blue");
        var state = _service.Tick(Battle(), [Tank("r", Team.Red, BlueBase)])!;
        Assert.Null(state.Events.Single(e => e.Kind == "flag_taken").PlayerName);
    }

    [Fact]
    public void WireNamesAndOmittedNulls()
    {
        Assert.Equal("battle.notice", MessageTypes.BattleNotice);
        // container_soon / container_taken: owner request of 2026-10-14 (containers from the sky).
        Assert.Equal(new[] { "container_soon", "container_taken", "equipment_changed", "gold_dropped", "gold_soon", "gold_taken" },
            BattleNoticeKinds.All.Order(StringComparer.Ordinal).ToArray());

        var named = JsonSerializer.Serialize(new BattleNoticePayload("b1", 7, BattleNoticeKinds.GoldTaken, "p1", "Mirze"), ArenaJson.Options);
        Assert.Equal("""{"battleId":"b1","id":7,"kind":"gold_taken","playerId":"p1","playerName":"Mirze"}""", named);
        var system = JsonSerializer.Serialize(new BattleNoticePayload("b1", 8, BattleNoticeKinds.GoldSoon, null, null), ArenaJson.Options);
        Assert.Equal("""{"battleId":"b1","id":8,"kind":"gold_soon"}""", system);

        var objectiveEvent = JsonSerializer.Serialize(new ObjectiveEventDto(3, "flag_taken", "red", "p1", null, "Mirze"), ArenaJson.Options);
        Assert.Contains("\"playerName\":\"Mirze\"", objectiveEvent);
        Assert.DoesNotContain("playerName", JsonSerializer.Serialize(new ObjectiveEventDto(4, "round_started", "", null, null), ArenaJson.Options));

        Assert.Contains("\"rank\":5", JsonSerializer.Serialize(new PlayerRefDto("p1", "Mirze", Rank: 5), ArenaJson.Options));
        Assert.DoesNotContain("rank", JsonSerializer.Serialize(new PlayerRefDto("p1", "Mirze"), ArenaJson.Options));
    }

    private static ObjectiveTank Tank(string id, Team team, Vector3Dto position) => new(id, team, position, true, 1);

    private void Touch(BattleDto battle, string id, Team team, Vector3Dto position, string flagTeam)
    {
        var hull = HullGeometry.Fallback;
        _service.TouchFlag(battle, new ObjectiveToucher(id, team, HullGeometry.Centre(position, null, hull), hull.BoundingRadius, true), flagTeam);
    }

    private BattleDto Battle(params PlayerRefDto[] players) => new("ctf", "test", "Test", BattleMode.CTF, 8, "r", _time.UtcNow,
        players.Where(p => p.Id != "b").ToArray(), players.Where(p => p.Id == "b").ToArray());
}

[Collection(ServerCollection.Name)]
public sealed class BattleNotificationWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly List<WebSocket> _sockets = [];
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(25));
    private CancellationToken Ct => _timeout.Token;
    public Task InitializeAsync() => Task.CompletedTask;
    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets) await WsTest.CloseQuietlyAsync(socket);
        _timeout.Dispose();
    }

    [Fact]
    public async Task BattleNoticeReachesEveryMemberWithTheActorsName_AndNoOneOutside()
    {
        var hub = factory.Services.GetRequiredService<WebSocketHub>();
        var red = await Connect("ntcred");
        var blue = await Connect("ntcblue");
        var outside = await Connect("ntcout");
        var id = await Create(red.Socket, "TDM");
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");

        var sent = await hub.PublishBattleNoticeAsync(id, BattleNoticeKinds.GoldTaken, red.Auth.Player.Id);
        Assert.NotNull(sent);
        foreach (var socket in new[] { red.Socket, blue.Socket })
        {
            var frame = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleNotice, Ct);
            Assert.Equal(id, frame.GetString("battleId"));
            Assert.Equal("gold_taken", frame.GetString("kind"));
            Assert.Equal(red.Auth.Player.Id, frame.GetString("playerId"));
            Assert.Equal(red.Auth.Player.Username, frame.GetString("playerName"));
            Assert.Equal(sent.Id, frame.Payload.GetProperty("id").GetInt64());
        }

        // A notice with no actor, and a strictly rising id.
        var soon = await hub.PublishBattleNoticeAsync(id, BattleNoticeKinds.GoldSoon);
        var soonFrame = await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleNotice, Ct);
        Assert.Equal("gold_soon", soonFrame.GetString("kind"));
        Assert.False(soonFrame.Payload.TryGetProperty("playerId", out _));
        Assert.False(soonFrame.Payload.TryGetProperty("playerName", out _));
        Assert.True(soon!.Id > sent.Id);

        // A caller-supplied name wins for a player who is no longer on the roster.
        var departed = await hub.PublishBattleNoticeAsync(id, BattleNoticeKinds.EquipmentChanged, "gone-player", "Gone");
        var departedFrame = await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleNotice, Ct);
        Assert.Equal("Gone", departedFrame.GetString("playerName"));
        Assert.True(departed!.Id > soon.Id);

        await Assert.ThrowsAsync<ArgumentOutOfRangeException>(() => hub.PublishBattleNoticeAsync(id, "crystal_taken"));
        Assert.Null(await hub.PublishBattleNoticeAsync("no-such-battle", BattleNoticeKinds.GoldSoon));

        // Nobody outside the battle hears it: the ping's pong is the first thing that arrives.
        await WsTest.SendAsync(outside.Socket, MessageTypes.Ping, new { }, Ct);
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(outside.Socket, Ct);
            Assert.NotEqual(MessageTypes.BattleNotice, frame.Type);
            if (frame.Type == MessageTypes.Pong) break;
        }
    }

    [Fact]
    public async Task RosterRowsCarryTheJoinersRank_AndObjectiveEventsCarryTheActorsName()
    {
        var red = await Connect("ntfred");
        var blue = await Connect("ntfblue");
        var id = await Create(red.Socket, "CTF");
        await Join(red.Socket, id, "red");
        await WsTest.SendAsync(blue.Socket, MessageTypes.BattleJoin, new { battleId = id, team = "blue" }, Ct);
        await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleJoined, Ct);
        var roster = await WsTest.ReceiveUntilAsync(blue.Socket, f => f.Type == MessageTypes.BattleUpserted
            && f.Payload.GetProperty("battle").GetProperty("id").GetString() == id
            && f.Payload.GetProperty("battle").GetProperty("blue").GetArrayLength() == 1, Ct);
        var redRow = roster.Payload.GetProperty("battle").GetProperty("red")[0];
        // A new account has no experience: rank index 1, Recruit (Progression.RankIndexForTotalXp).
        Assert.Equal(1, redRow.GetProperty("rank").GetInt32());

        var combat = factory.Services.GetRequiredService<CombatService>();
        await combat.SpawnActiveForTestsAsync(id, red.Auth.Player.Id, Ct);
        await combat.SpawnActiveForTestsAsync(id, blue.Auth.Player.Id, Ct);
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleTankState, new
        {
            seq = 1, incarnation = 1, snap = true, sentMs = 100,
            position = new { x = 100, y = 0, z = 0 }, rotation = new { x = 0, y = 0, z = 0, w = 1 },
            linearVelocity = new { x = 0, y = 0, z = 0 }, angularVelocity = new { x = 0, y = 0, z = 0 },
            turretYaw = 0, turretRate = 0, throttle = 0, steer = 0,
        }, Ct);
        // Objectives port: the owning client reports the touch (battle.flag.touch), the server checks it against the pose.
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleFlagTouch, new { team = "blue" }, Ct);
        var taken = await WsTest.ReceiveUntilAsync(blue.Socket, f => f.Type == MessageTypes.BattleObjectives
            && f.Payload.GetProperty("events").EnumerateArray().Any(e => e.GetProperty("kind").GetString() == "flag_taken"), Ct);
        var takenEvent = taken.Payload.GetProperty("events").EnumerateArray().Single(e => e.GetProperty("kind").GetString() == "flag_taken");
        Assert.Equal(red.Auth.Player.Id, takenEvent.GetProperty("playerId").GetString());
        Assert.Equal(red.Auth.Player.Username, takenEvent.GetProperty("playerName").GetString());
    }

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

    private async Task<string> Create(WebSocket socket, string mode)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new { mapId = TestMaps.Default, mode, maxPlayers = 8 }, Ct);
        var created = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
        return created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }

    private async Task Join(WebSocket socket, string battleId, string team)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);
    }
}
