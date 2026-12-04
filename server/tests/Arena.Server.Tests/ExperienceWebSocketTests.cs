using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The 2015 experience system end to end through the real hub and database (docs/EXPERIENCE_2015.md): a kill's points
/// split by the hub, the battle score and the account experience they become after a flush, the flush applied once, the
/// rank-up message, the self-destruct penalties, and experience that survives a leave and a reconnect. The shared test
/// server runs with <c>Experience:FlushIntervalMs = 0</c>, so every flush here is the test's own
/// (<see cref="WebSocketHub.FlushExperienceAsync"/>).
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class ExperienceWebSocketTests : IAsyncLifetime
{
    private readonly ArenaWebApplicationFactory _factory;
    private readonly HttpClient _client;
    private readonly CancellationTokenSource _timeout = new(WsTest.Timeout);
    private readonly List<WebSocket> _sockets = [];

    public ExperienceWebSocketTests(ArenaWebApplicationFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
    }

    private CancellationToken Ct => _timeout.Token;

    private CombatService Combat => _factory.Services.GetRequiredService<CombatService>();

    private WebSocketHub Hub => _factory.Services.GetRequiredService<WebSocketHub>();

    private PlayerRepository Players => _factory.Services.GetRequiredService<PlayerRepository>();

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

    [Fact]
    public async Task ALoneKillIsTenBattlePoints_AndAfterTheFlushTenExperience_AppliedOnce()
    {
        var (a, b, battleId) = await TwoPlayersAsync("xpKill");
        await SpawnAsync(battleId, a, b);
        Combat.SetHealthForTests(battleId, b.Id, 1.0);

        await ShootAsync(a, b);
        var killed = await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleKilled, Ct);
        Assert.Equal((b.Id, a.Id), (killed.GetString("victimId"), killed.GetString("killerId")));
        Assert.Equal(10, Combat.GetCounters(a.Id, battleId).Score);

        await DrainAsync(a);
        Assert.True(await Hub.FlushExperienceAsync([a.Id], Ct) >= 1);
        var profile = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.ProfileUpdated, Ct);
        Assert.Equal(10, profile.Payload.GetProperty("player").GetProperty("totalXp").GetInt32());
        Assert.Equal(10, (await Players.GetByIdAsync(a.Id, Ct))!.TotalXp);
        Assert.Equal(0, (await Players.GetByIdAsync(b.Id, Ct))!.TotalXp); // a death costs nothing

        // Flushing again writes nothing more.
        Assert.Equal(0, await Hub.FlushExperienceAsync([a.Id], Ct));
        Assert.Equal(10, (await Players.GetByIdAsync(a.Id, Ct))!.TotalXp);
    }

    [Fact]
    public async Task ASharedTeamKillSplitsFifteenByDamage_TheKillCountGoesToTheFinalBlow()
    {
        var a = await ConnectAsync("xpShareA");
        var c = await ConnectAsync("xpShareC");
        var b = await ConnectAsync("xpShareB");
        var battleId = await CreateBattleAsync(a);
        await JoinAsync(a, battleId, "red");
        await JoinAsync(c, battleId, "red");
        await JoinAsync(b, battleId, "blue");
        await SpawnAsync(battleId, a, b, c);

        await ShootAsync(a, b);
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleDamaged, Ct);
        Combat.SetHealthForTests(battleId, b.Id, 50.0); // c's shot takes the last 50
        await ShootAsync(c, b);
        await WsTest.ReceiveTypeAsync(b.Socket, MessageTypes.BattleKilled, Ct);

        var shooterA = Combat.GetCounters(a.Id, battleId);
        var shooterC = Combat.GetCounters(c.Id, battleId);
        Assert.Equal(15, shooterA.Score + shooterC.Score);
        Assert.True(shooterA.Score > shooterC.Score && shooterC.Score >= 1, $"a {shooterA.Score}, c {shooterC.Score}");
        Assert.Equal((0, 1), (shooterA.Kills, shooterC.Kills));

        await Hub.FlushExperienceAsync([a.Id, c.Id], Ct);
        Assert.Equal(shooterA.Score, (await Players.GetByIdAsync(a.Id, Ct))!.TotalXp);
        Assert.Equal(shooterC.Score, (await Players.GetByIdAsync(c.Id, Ct))!.TotalXp);
    }

    [Fact]
    public async Task ATdmSelfDestructCostsFivePointsAKillAndATeamKill_ButNoExperience()
    {
        var (a, b, battleId) = await TwoPlayersAsync("xpSelf");
        await SpawnAsync(battleId, a, b);
        Combat.SetHealthForTests(battleId, b.Id, 1.0);
        await ShootAsync(a, b);
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleKilled, Ct);
        var rounds = _factory.Services.GetRequiredService<BattleRoundService>();
        Assert.Equal(1, rounds.Snapshot(battleId)!.RedScore);

        await WsTest.SendAsync(a.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveUntilAsync(a.Socket,
            f => f.Type == MessageTypes.BattleKilled && f.GetString("victimId") == a.Id, Ct);

        Assert.Equal(new CombatCounters(0, 1, 5), Combat.GetCounters(a.Id, battleId));
        Assert.Equal(0, rounds.Snapshot(battleId)!.RedScore);
        await Hub.FlushExperienceAsync([a.Id], Ct);
        Assert.Equal(10, (await Players.GetByIdAsync(a.Id, Ct))!.TotalXp); // experience is never taken back
    }

    [Fact]
    public async Task ASelfDestructUnderTheMapIsAFall_CostsNoDeathNoKillNoScoreNoTeamKill()
    {
        // Death zones are disabled (owner request of 2026-10-16): the client reports a fall as battle.selfdestruct, and the
        // pose it last sent is under the map's lower death zone.
        var (a, b, battleId) = await TwoPlayersAsync("xpFall");
        await SpawnAsync(battleId, a, b);
        Combat.SetHealthForTests(battleId, b.Id, 1.0);
        await ShootAsync(a, b);
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleKilled, Ct);
        var rounds = _factory.Services.GetRequiredService<BattleRoundService>();
        Assert.Equal(1, rounds.Snapshot(battleId)!.RedScore);
        var before = Combat.GetCounters(a.Id, battleId);

        // The server trusts a pose only as far as a tank can have moved (TankStateService.MaxPlausibleSpeed), so the tank is
        // put under the map the way a fall would have taken it: as the plausible position of its life, 10 m under the zone
        // this host's objective catalog gives the map (-1000 m for a hand-built one, -13 m .. -25 m for a real file).
        var fallY = _factory.Services.GetRequiredService<ObjectiveService>().Map("polygon_summer")!.KillHeight - 10.0;
        _factory.Services.GetRequiredService<TankStateService>().Respawned(battleId, a.Id, 1, new Vector3Dto(0, fallY, 0));
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleTankState, new
        {
            seq = 900, incarnation = 1, snap = true, sentMs = 90_000,
            position = new { x = 0, y = fallY, z = 0 }, rotation = new { x = 0, y = 0, z = 0, w = 1 },
            linearVelocity = new { x = 0, y = -20, z = 0 }, angularVelocity = new { x = 0, y = 0, z = 0 },
            turretYaw = 0, turretRate = 0, throttle = 0, steer = 0,
        }, Ct);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveUntilAsync(a.Socket,
            f => f.Type == MessageTypes.BattleKilled && f.GetString("victimId") == a.Id, Ct);

        Assert.Equal(before, Combat.GetCounters(a.Id, battleId)); // the tank respawns, nothing else changes
        Assert.Equal(1, rounds.Snapshot(battleId)!.RedScore);     // and the team keeps its kill
    }

    [Fact]
    public async Task ASelfDestructInsideAMapKillBoxIsAFall_CostsNoDeathNoKillNoScoreNoTeamKill()
    {
        // Owner request of 2026-10-24: the in-map kill boxes (<special-geometry> <special-box action="kill">) are penalty-free
        // like the fall under the map. The client reports entering one as battle.selfdestruct, and the pose it last sent is
        // inside the box.
        var (a, b, battleId) = await TwoPlayersAsync("xpKillBox");
        await SpawnAsync(battleId, a, b);
        Combat.SetHealthForTests(battleId, b.Id, 1.0);
        await ShootAsync(a, b);
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleKilled, Ct);
        var rounds = _factory.Services.GetRequiredService<BattleRoundService>();
        Assert.Equal(1, rounds.Snapshot(battleId)!.RedScore);
        var before = Combat.GetCounters(a.Id, battleId);

        // The middle of the map's first kill box, well above its lower death zone: only the box can make this a fall.
        var map = _factory.Services.GetRequiredService<ObjectiveService>().Map("polygon_summer")!;
        var box = Assert.IsType<KillBoxDefinition>(map.KillBoxes.FirstOrDefault());
        var inside = new Vector3Dto((box.Min.X + box.Max.X) / 2, (box.Min.Y + box.Max.Y) / 2, (box.Min.Z + box.Max.Z) / 2);
        Assert.True(inside.Y > map.KillHeight + 10, $"the box at {inside.Y} m is not above the death zone {map.KillHeight} m");
        _factory.Services.GetRequiredService<TankStateService>().Respawned(battleId, a.Id, 1, inside);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleTankState, new
        {
            seq = 901, incarnation = 1, snap = true, sentMs = 91_000,
            position = new { x = inside.X, y = inside.Y, z = inside.Z }, rotation = new { x = 0, y = 0, z = 0, w = 1 },
            linearVelocity = new { x = 0, y = -5, z = 0 }, angularVelocity = new { x = 0, y = 0, z = 0 },
            turretYaw = 0, turretRate = 0, throttle = 0, steer = 0,
        }, Ct);
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveUntilAsync(a.Socket,
            f => f.Type == MessageTypes.BattleKilled && f.GetString("victimId") == a.Id, Ct);

        Assert.Equal(before, Combat.GetCounters(a.Id, battleId)); // the tank respawns, nothing else changes
        Assert.Equal(1, rounds.Snapshot(battleId)!.RedScore);     // and the team keeps its kill
    }

    [Fact]
    public async Task ExperienceEarnedBeforeALeaveIsStillWritten_AndAReconnectSeesIt()
    {
        var (a, b, battleId) = await TwoPlayersAsync("xpLeave");
        await SpawnAsync(battleId, a, b);
        Combat.SetHealthForTests(battleId, b.Id, 1.0);
        await ShootAsync(a, b);
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleKilled, Ct);

        await LeaveAsync(a, battleId); // the battle score goes with the seat, the earned experience does not
        await Hub.FlushExperienceAsync([a.Id], Ct);

        var again = await ReconnectAsync(a);
        var welcome = again.Welcome.Single(f => f.Type == MessageTypes.Welcome);
        Assert.Equal(10, welcome.Payload.GetProperty("player").GetProperty("totalXp").GetInt32());
    }

    [Fact]
    public async Task AddScoreAcrossThreeRanks_SendsOneRankUpListingEachRank_WithTheFinalRanksReward()
    {
        var player = await ConnectAsync("xpRankUp");
        await WsTest.SendAsync(player.Socket, MessageTypes.ChatSend, new { text = "/addscore 1600" }, Ct);

        var profile = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ProfileUpdated, Ct);
        var next = await WsTest.ReceiveFrameAsync(player.Socket, Ct);
        Assert.Equal(MessageTypes.ProfileRankUp, next.Type); // straight after the profile
        var payload = next.Payload;
        Assert.Equal(1_600, profile.Payload.GetProperty("player").GetProperty("totalXp").GetInt32());
        Assert.Equal((1, 4), (payload.GetProperty("rankBefore").GetInt32(), payload.GetProperty("rankAfter").GetInt32()));
        Assert.Equal(["private", "gefreiter", "corporal"],
            payload.GetProperty("ranks").EnumerateArray().Select(r => r.GetProperty("id").GetString()!).ToArray());
        Assert.Equal(120, payload.GetProperty("rewardCrystals").GetInt32());
        Assert.Equal("addscore", payload.GetProperty("source").GetString());
        Assert.Equal(1_600, payload.GetProperty("player").GetProperty("totalXp").GetInt32());
    }

    [Fact]
    public async Task AFlushThatCrossesARankSendsTheRankUp_AndRestampsTheRoster()
    {
        var (a, b, battleId) = await TwoPlayersAsync("xpBattleRank");
        await SpawnAsync(battleId, a, b);
        Assert.NotNull(await Players.AddXpAsync(a.Id, 95, Ct)); // 5 short of Private
        Combat.SetHealthForTests(battleId, b.Id, 1.0);
        await ShootAsync(a, b);
        await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleKilled, Ct);
        await DrainAsync(a);

        await Hub.FlushExperienceAsync([a.Id], Ct);

        var rankUp = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.ProfileRankUp, Ct);
        Assert.Equal("battle", rankUp.GetString("source"));
        Assert.Equal(2, rankUp.Payload.GetProperty("rankAfter").GetInt32());
        Assert.Equal(10, rankUp.Payload.GetProperty("rewardCrystals").GetInt32());
        var roster = await WsTest.ReceiveUntilAsync(a.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Red.Any(p => p.Id == a.Id && p.Rank == 2), Ct);
        Assert.NotNull(roster);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────────────────────────────────────

    private sealed record Session(WebSocket Socket, AuthResponse Auth, List<WsFrame> Welcome)
    {
        public string Id => Auth.Player.Id;
    }

    private async Task<(Session A, Session B, string BattleId)> TwoPlayersAsync(string prefix)
    {
        var a = await ConnectAsync(prefix + "A");
        var b = await ConnectAsync(prefix + "B");
        var battleId = await CreateBattleAsync(a);
        await JoinAsync(a, battleId, "red");
        await JoinAsync(b, battleId, "blue");
        return (a, b, battleId);
    }

    private async Task SpawnAsync(string battleId, params Session[] sessions)
    {
        foreach (var session in sessions)
        {
            await Combat.SpawnActiveForTestsAsync(battleId, session.Id, Ct);
        }
    }

    /// <summary>One smoky shot and its hit on <paramref name="victim"/>, as a client sends them.</summary>
    private async Task ShootAsync(Session shooter, Session victim)
    {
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
            targets = new[] { new { playerId = victim.Id, point = new Vector3Dto(0, 1, 0), distance = 10.0, pierceIndex = 0 } },
        }, Ct);
    }

    private async Task<Session> ConnectAsync(string prefix)
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername(prefix), ct: Ct);
        return await OpenAsync(auth);
    }

    private Task<Session> ReconnectAsync(Session session) => OpenAsync(session.Auth);

    private async Task<Session> OpenAsync(AuthResponse auth)
    {
        var wsClient = _factory.Server.CreateWebSocketClient();
        wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await wsClient.ConnectAsync(new Uri(_factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new Session(socket, auth, welcome);
    }

    private async Task<string> CreateBattleAsync(Session session)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleCreate,
            new { mapId = "polygon_summer", mode = "TDM", maxPlayers = 8, autoBalance = false }, Ct);
        var created = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleCreated, Ct);
        return BattleOf(created).Id;
    }

    private async Task JoinAsync(Session session, string battleId, string team)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleJoined, Ct);
        await WsTest.ReceiveUntilAsync(session.Socket, f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId, Ct);
    }

    private async Task LeaveAsync(Session session, string battleId)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleLeave, new { }, Ct);
        var left = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleLeft, Ct);
        Assert.Equal(battleId, left.GetString("battleId"));
    }

    /// <summary>Everything that reached the socket before the answer to a <c>ping</c>.</summary>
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

    private static BattleDto BattleOf(WsFrame frame)
    {
        var battle = frame.Payload.GetProperty("battle").Deserialize<BattleDto>(ArenaJson.Options);
        Assert.NotNull(battle);
        return battle!;
    }
}
