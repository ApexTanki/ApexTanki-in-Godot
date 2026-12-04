using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Spectator mode over the real hub (0.2.1, docs/BATTLE_SPEC.md §8.9, docs/PROTOCOL.md <c>battle.spectate</c>; owner
/// request of 2026-09-26: the reference's admin spectator, LobbyManager.java:279-284, :662-673): the refusals, the join
/// sequence a spectator gets, the broadcasts it receives, its chat and commands, leaving, disconnecting, the sweep rule
/// and the profile flag <c>canSpectate</c>.
/// <para>
/// As in BattleChatWebSocketTests, every frame that takes the 500 ms chat window comes from a FRESH player, and absence
/// is shown with a sentinel sent after the tested frame's own echo or answer.
/// </para>
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class SpectatorWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private BattleTestKit _kit = null!;
    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync()
    {
        _kit = new BattleTestKit(factory);
        return Task.CompletedTask;
    }

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    [Fact]
    public async Task NonAdmin_IsForbidden_MalformedIsInvalidPayload_UnknownIsNotFound_SeatedIsAlreadyInBattle()
    {
        var player = await _kit.ConnectAsync("spf_p");
        var admin = await ConnectAdminAsync("spf_a");
        var id = await _kit.CreateAsync(player, "TDM");
        await _kit.JoinAsync(player, id, "red");

        await WsTest.SendAsync(player.Socket, MessageTypes.BattleSpectate, new { battleId = id }, Ct);
        var forbidden = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.Forbidden, MessageTypes.BattleSpectate), (forbidden.GetString("code"), forbidden.GetString("requestType")));

        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleSpectate, "not an object", Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct)).GetString("code"));
        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleSpectate, new { battleId = "  " }, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct)).GetString("code"));

        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleSpectate, new { battleId = "no-such-battle" }, Ct);
        var notFound = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.BattleNotFound, MessageTypes.BattleSpectate), (notFound.GetString("code"), notFound.GetString("requestType")));

        // A seated admin may not spectate; an admin who spectates may not join.
        var seated = await ConnectAdminAsync("spf_s");
        await _kit.JoinAsync(seated, id, "blue");
        await WsTest.SendAsync(seated.Socket, MessageTypes.BattleSpectate, new { battleId = id }, Ct);
        Assert.Equal(ErrorCodes.AlreadyInBattle, (await WsTest.ReceiveTypeAsync(seated.Socket, MessageTypes.Error, Ct)).GetString("code"));

        await SpectateAsync(admin, id);
        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleJoin, new { battleId = id, team = "red" }, Ct);
        var join = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.AlreadyInBattle, MessageTypes.BattleJoin), (join.GetString("code"), join.GetString("requestType")));
        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleSpectate, new { battleId = id }, Ct);
        Assert.Equal(ErrorCodes.AlreadyInBattle, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct)).GetString("code"));

        await LeaveAsync(admin);
    }

    [Fact]
    public async Task Admin_GetsJoinedWithSpectatorFlag_ThenTheRosterAndTheSnapshots_AndIsNotOnTheRoster()
    {
        var red = await _kit.ConnectAsync("spj_r");
        var blue = await _kit.ConnectAsync("spj_b");
        var admin = await ConnectAdminAsync("spj_a");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.JoinAsync(blue, id, "blue");
        await _kit.SpawnAsync(id, red);
        await _kit.PoseAsync(red, new Vector3Dto(1, 0, 2));
        // Everyone in the battle has seen the pose relay before the spectator arrives, and red's queue is drained up to a
        // line of its own (blue's join roster and the spawn frames are behind it).
        await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleTankState, Ct);
        var before = "before " + Guid.NewGuid().ToString("N");
        await SayAsync(red, before);
        await WsTest.ReceiveUntilAsync(red.Socket, f => f.Type == MessageTypes.BattleChatMessage && f.GetString("text") == before, Ct);

        var frames = await SpectateAsync(admin, id);

        // battle.joined: the id, spectator true and NO team key.
        Assert.Equal(MessageTypes.BattleJoined, frames[0].Type);
        Assert.Equal(id, frames[0].GetString("battleId"));
        Assert.True(frames[0].Payload.GetProperty("spectator").GetBoolean());
        Assert.False(frames[0].Payload.TryGetProperty("team", out _));

        // Then the watched battle's record, players only; then the snapshots, battle.combat.states last.
        Assert.Equal(MessageTypes.BattleUpserted, frames[1].Type);
        var battle = frames[1].Payload.GetProperty("battle");
        Assert.Equal(id, battle.GetProperty("id").GetString());
        var rosterIds = battle.GetProperty("red").EnumerateArray().Concat(battle.GetProperty("blue").EnumerateArray())
            .Select(p => p.GetProperty("id").GetString()).ToArray();
        Assert.Equal(new[] { red.Id, blue.Id }, rosterIds);
        Assert.DoesNotContain(admin.Id, rosterIds);
        var types = frames.Skip(2).Select(f => f.Type).ToArray();
        Assert.Equal(MessageTypes.BattleCombatStates, types[^1]);
        Assert.Contains(MessageTypes.BattleTankStates, types);
        Assert.Contains(MessageTypes.BattleRoundState, types);
        Assert.True(Array.IndexOf(types, MessageTypes.BattleTankStates) < Array.IndexOf(types, MessageTypes.BattleRoundState));
        var poses = frames.Single(f => f.Type == MessageTypes.BattleTankStates).Payload.GetProperty("states").EnumerateArray().ToArray();
        Assert.Equal(red.Id, Assert.Single(poses).GetProperty("playerId").GetString());
        var states = frames[^1].Payload.GetProperty("states").EnumerateArray().Select(s => s.GetProperty("playerId").GetString()).ToArray();
        Assert.DoesNotContain(admin.Id, states);

        // The seated players got NO battle.upserted for the spectator: red's next battle frame is blue's sentinel line
        // (a fresh sender — red's own 500 ms chat window is still running from the line above).
        var sentinel = "sentinel " + Guid.NewGuid().ToString("N");
        await SayAsync(blue, sentinel);
        var next = await WsTest.ReceiveUntilAsync(red.Socket, f => f.Type is MessageTypes.BattleUpserted or MessageTypes.BattleChatMessage, Ct);
        Assert.Equal((MessageTypes.BattleChatMessage, sentinel), (next.Type, next.GetString("text")));

        Assert.Null(_kit.Service<BattleService>().GetBattleIdOf(admin.Id));
        Assert.Equal(id, _kit.Service<BattleService>().SpectatedBattleIdOf(admin.Id));
        await LeaveAsync(admin);
    }

    [Fact]
    public async Task Spectator_ReceivesTheBattlesBroadcasts_PosesAndTeamChatIncluded()
    {
        var red = await _kit.ConnectAsync("spb_r");
        var blue = await _kit.ConnectAsync("spb_b");
        var later = await _kit.ConnectAsync("spb_l");
        var elsewhere = await _kit.ConnectAsync("spb_e");
        var admin = await ConnectAdminAsync("spb_a");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.JoinAsync(blue, id, "blue");
        var other = await _kit.CreateAsync(elsewhere, "TDM");
        await _kit.JoinAsync(elsewhere, other, "red");
        await SpectateAsync(admin, id);

        // An all line and a team-only line (ASSUMPTION S3: the reference sends every chat line to spectators).
        var all = "all " + Guid.NewGuid().ToString("N");
        await SayAsync(red, all);
        var allLine = BattleTestKit.Read<BattleChatMessagePayload>(await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleChatMessage, Ct));
        Assert.Equal((id, red.Id, false, all), (allLine.BattleId, allLine.PlayerId, allLine.TeamOnly, allLine.Text));
        var team = "team " + Guid.NewGuid().ToString("N");
        await SayAsync(blue, team, teamOnly: true);
        var teamLine = BattleTestKit.Read<BattleChatMessagePayload>(await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleChatMessage, Ct));
        Assert.Equal((blue.Id, true, team), (teamLine.PlayerId, teamLine.TeamOnly, teamLine.Text));

        // A relayed pose.
        await _kit.SpawnAsync(id, red);
        await _kit.PoseAsync(red, new Vector3Dto(3, 0, 4));
        var pose = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleTankState, Ct);
        Assert.Equal(red.Id, pose.GetString("playerId"));
        Assert.Equal(3.0, pose.Payload.GetProperty("position").GetProperty("x").GetDouble());

        // A later join's roster.
        await _kit.JoinAsync(later, id, "blue");
        var upserted = await WsTest.ReceiveUntilAsync(admin.Socket, f => f.Type == MessageTypes.BattleUpserted
            && f.Payload.GetProperty("battle").GetProperty("blue").EnumerateArray().Any(p => p.GetProperty("id").GetString() == later.Id), Ct);
        Assert.Equal(id, upserted.Payload.GetProperty("battle").GetProperty("id").GetString());

        // A player in another battle got none of it: their next chat frame is their own sentinel.
        var sentinel = "elsewhere " + Guid.NewGuid().ToString("N");
        await SayAsync(elsewhere, sentinel);
        var next = await WsTest.ReceiveUntilAsync(elsewhere.Socket, f => f.Type is MessageTypes.BattleChatMessage or MessageTypes.BattleSpectatorMessage, Ct);
        Assert.Equal((MessageTypes.BattleChatMessage, sentinel), (next.Type, next.GetString("text")));

        await LeaveAsync(admin);
    }

    [Fact]
    public async Task Spectator_CombatMessages_AreNotInBattle()
    {
        var red = await _kit.ConnectAsync("spc_r");
        var admin = await ConnectAdminAsync("spc_a");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await SpectateAsync(admin, id);

        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleShot, new
        {
            turretId = "smoky", modification = 0, muzzle = 0,
            origin = new { x = 0, y = 1, z = 0 }, direction = new { x = 0, y = 0, z = 1 },
        }, Ct);
        var shot = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.NotInBattle, MessageTypes.BattleShot), (shot.GetString("code"), shot.GetString("requestType")));

        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleReady, new { }, Ct);
        var ready = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.NotInBattle, MessageTypes.BattleReady), (ready.GetString("code"), ready.GetString("requestType")));

        // Still spectating: a line from the player reaches them.
        var line = "still " + Guid.NewGuid().ToString("N");
        await SayAsync(red, line);
        Assert.Equal(line, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleChatMessage, Ct)).GetString("text"));
        await LeaveAsync(admin);
    }

    [Fact]
    public async Task SpectatorChat_ReachesPlayersAndSpectators_AsSpectatorMessage()
    {
        var red = await _kit.ConnectAsync("sps_r");
        var elsewhere = await _kit.ConnectAsync("sps_e");
        var admin = await ConnectAdminAsync("sps_a");
        var second = await ConnectAdminAsync("sps_b");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        var other = await _kit.CreateAsync(elsewhere, "TDM");
        await _kit.JoinAsync(elsewhere, other, "red");
        await SpectateAsync(admin, id);
        await SpectateAsync(second, id);

        var text = "watching " + Guid.NewGuid().ToString("N");
        await SayAsync(admin, text, teamOnly: true); // the team flag is ignored (ASSUMPTION S4)

        foreach (var receiver in new[] { red, admin, second })
        {
            var frame = await WsTest.ReceiveTypeAsync(receiver.Socket, MessageTypes.BattleSpectatorMessage, Ct);
            var message = BattleTestKit.Read<BattleSpectatorMessagePayload>(frame);
            Assert.Equal((id, admin.Auth.Player.Username, text), (message.BattleId, message.From, message.Text));
            Assert.True(message.Id > 0);
            Assert.Equal(DateTimeKind.Utc, message.SentAtUtc.Kind);
            Assert.False(frame.Payload.TryGetProperty("team", out _));
        }

        // A malformed frame and the rate window answer as the battle chat does.
        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleChatSend, new { text = 5 }, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct)).GetString("code"));
        await SayAsync(admin, "too fast");
        var limited = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.RateLimited, MessageTypes.BattleChatSend), (limited.GetString("code"), limited.GetString("requestType")));

        // The other battle's player got nothing.
        var sentinel = "elsewhere " + Guid.NewGuid().ToString("N");
        await SayAsync(elsewhere, sentinel);
        var next = await WsTest.ReceiveUntilAsync(elsewhere.Socket, f => f.Type is MessageTypes.BattleChatMessage or MessageTypes.BattleSpectatorMessage, Ct);
        Assert.Equal((MessageTypes.BattleChatMessage, sentinel), (next.Type, next.GetString("text")));

        await LeaveAsync(admin);
        await LeaveAsync(second);
    }

    [Fact]
    public async Task Spectator_DropGold_Works()
    {
        var red = await _kit.ConnectAsync("spg_r");
        var admin = await ConnectAdminAsync("spg_a");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await SpectateAsync(admin, id);

        await SayAsync(admin, "/dropgold");

        foreach (var receiver in new[] { red, admin })
        {
            var announced = await WsTest.ReceiveTypeAsync(receiver.Socket, MessageTypes.BattleGoldAnnounced, Ct);
            Assert.Equal(id, announced.GetString("battleId"));
            Assert.Equal(GoldSources.Command, announced.GetString("source"));
        }

        await LeaveAsync(admin);
    }

    // ── health fan-out and battle.critical (SD-38, WC-5, WC-6) ───────────────────────────────────────────────────────────

    [Fact]
    public async Task BattleDamaged_ReachesOnlyTheVictimTheShooterTheVictimsTeamAndSpectators()
    {
        // RSC sends change_health to the tank itself, the spectators and, in a team mode, the tank's teammates
        // (K/battles/BattleTank.kt:340-357), and damage_tank to the source alone (K/battles/DamageProcessor.kt:92-94): an enemy of
        // the victim that did not shoot learns nothing about its health. The kill still goes to everyone.
        var a = await _kit.ConnectAsync("sph_a"); // red, the shooter
        var b = await _kit.ConnectAsync("sph_b"); // blue, the victim
        var d = await _kit.ConnectAsync("sph_d"); // red, the shooter's teammate
        var c = await _kit.ConnectAsync("sph_c"); // blue, the victim's teammate
        var admin = await ConnectAdminAsync("sph_s");
        var id = await _kit.CreateAsync(a, "TDM");
        await _kit.JoinAsync(a, id, "red");
        await _kit.JoinAsync(b, id, "blue");
        await _kit.JoinAsync(d, id, "red");
        await _kit.JoinAsync(c, id, "blue");
        await SpectateAsync(admin, id);
        await _kit.SpawnAsync(id, a);
        await _kit.SpawnAsync(id, b);

        await SmokyHitAsync(_kit, a, b);
        foreach (var receiver in new[] { a, b, c, admin })
        {
            var damaged = await WsTest.ReceiveTypeAsync(receiver.Socket, MessageTypes.BattleDamaged, Ct);
            Assert.Equal((b.Id, a.Id), (damaged.GetString("playerId"), damaged.GetString("sourcePlayerId")));
        }

        // D got none: its frames up to the shooter's next line — sent after the hit, so behind any battle.damaged — hold none.
        var sentinel = "after the hit " + Guid.NewGuid().ToString("N");
        await SayAsync(a, sentinel);
        var untilLine = await ReceiveFramesUntilAsync(_kit, d,
            f => f.Type == MessageTypes.BattleChatMessage && f.GetString("text") == sentinel);
        Assert.DoesNotContain(untilLine, f => f.Type == MessageTypes.BattleDamaged);

        // The kill reaches everyone: a second shot after smoky m0's reload (1 848 ms, D/shots-data.json:662) on a tank at 1 HP.
        await Task.Delay(SmokyM0ReloadMs + 150, Ct);
        _kit.Service<CombatService>().SetHealthForTests(id, b.Id, 1);
        await SmokyHitAsync(_kit, a, b);
        var untilKilled = await ReceiveFramesUntilAsync(_kit, d, f => f.Type == MessageTypes.BattleKilled);
        Assert.Equal((b.Id, a.Id), (untilKilled[^1].GetString("victimId"), untilKilled[^1].GetString("killerId")));
        Assert.DoesNotContain(untilKilled, f => f.Type == MessageTypes.BattleDamaged);
        Assert.Equal(0.0, (await WsTest.ReceiveTypeAsync(c.Socket, MessageTypes.BattleDamaged, Ct)).Payload.GetProperty("health").GetDouble());

        await LeaveAsync(admin);
    }

    [Fact]
    public async Task BattleCritical_ReachesEveryoneButTheShooter()
    {
        // RSC's ShotTarget (isCritical) goes to every client but the shooter's (K/battles/weapons/SmokyWeaponHandler.kt:59-60),
        // whose remote smoky draws the critical at the victim (AS/alternativa/tanks/models/weapon/smoky/Tujepeku.as:83-86). Here
        // battle.critical carries it, as battle.damaged no longer reaches a third tank (WC-5, WC-6); the shooter's own yellow
        // number stays on battle.damaged.critical. A roll of 0 makes the first hit critical.
        await using var critical = new ArenaWebApplicationFactory { CombatCritRoll = static () => 0.0 };
        await using var kit = new BattleTestKit(critical);
        var a = await kit.ConnectAsync("spk_a");
        var b = await kit.ConnectAsync("spk_b");
        var c = await kit.ConnectAsync("spk_c");
        var id = await kit.CreateAsync(a, "DM");
        foreach (var player in new[] { a, b, c }) await kit.JoinAsync(player, id, "red");
        await kit.SpawnAsync(id, a);
        await kit.SpawnAsync(id, b);

        await SmokyHitAsync(kit, a, b);

        var damaged = await WsTest.ReceiveTypeAsync(a.Socket, MessageTypes.BattleDamaged, kit.Ct);
        Assert.Equal(b.Id, damaged.GetString("playerId"));
        Assert.True(damaged.Payload.GetProperty("critical").GetBoolean());
        foreach (var observer in new[] { b, c })
        {
            var frames = await ReceiveFramesUntilAsync(kit, observer, f => f.Type == MessageTypes.BattleCritical);
            var payload = BattleTestKit.Read<BattleCriticalPayload>(frames[^1]);
            Assert.Equal((b.Id, a.Id), (payload.PlayerId, payload.SourcePlayerId));
            // The victim had its battle.damaged first; C, an enemy of both that did not shoot, none.
            Assert.Equal(observer == b, frames.Any(f => f.Type == MessageTypes.BattleDamaged));
        }

        // The shooter got none: its frames up to its own next line hold no battle.critical.
        var sentinel = "after the crit " + Guid.NewGuid().ToString("N");
        await WsTest.SendAsync(a.Socket, MessageTypes.BattleChatSend, new { text = sentinel, team = false }, kit.Ct);
        var untilLine = await ReceiveFramesUntilAsync(kit, a,
            f => f.Type == MessageTypes.BattleChatMessage && f.GetString("text") == sentinel);
        Assert.DoesNotContain(untilLine, f => f.Type == MessageTypes.BattleCritical);
    }

    [Fact]
    public async Task Leave_RemovesTheSpectator_WithBattleLeftAndTheList_AndNoUpsert()
    {
        var red = await _kit.ConnectAsync("spl_r");
        var admin = await ConnectAdminAsync("spl_a");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await SpectateAsync(admin, id);

        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleLeave, new { }, Ct);
        var left = await WsTest.ReceiveUntilAsync(admin.Socket, f => f.Type is not MessageTypes.Heartbeat, Ct);
        Assert.Equal((MessageTypes.BattleLeft, id), (left.Type, left.GetString("battleId")));
        var list = await WsTest.ReceiveUntilAsync(admin.Socket, f => f.Type is not MessageTypes.Heartbeat, Ct);
        Assert.Equal(MessageTypes.BattlesSnapshot, list.Type);
        Assert.Contains(list.Payload.GetProperty("battles").EnumerateArray(), b => b.GetProperty("id").GetString() == id);

        // The roster did not change, so the player gets no battle.upserted: their next battle frame is their own line.
        var line = "after " + Guid.NewGuid().ToString("N");
        await SayAsync(red, line);
        var next = await WsTest.ReceiveUntilAsync(red.Socket, f => f.Type is MessageTypes.BattleUpserted or MessageTypes.BattleChatMessage, Ct);
        Assert.Equal((MessageTypes.BattleChatMessage, line), (next.Type, next.GetString("text")));

        // The former spectator is not in the audience any more: a pong answered after that line, with no chat line before it.
        await WsTest.SendAsync(admin.Socket, MessageTypes.Ping, new { }, Ct);
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(admin.Socket, Ct);
            Assert.NotEqual(MessageTypes.BattleChatMessage, frame.Type);
            if (frame.Type == MessageTypes.Pong) break;
        }

        Assert.Null(_kit.Service<BattleService>().SpectatedBattleIdOf(admin.Id));
    }

    [Fact]
    public async Task Disconnect_RemovesTheSpectator()
    {
        var red = await _kit.ConnectAsync("spd_r");
        var admin = await ConnectAdminAsync("spd_a");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await SpectateAsync(admin, id);
        var battles = _kit.Service<BattleService>();
        Assert.Equal(id, battles.SpectatedBattleIdOf(admin.Id));

        await WsTest.CloseQuietlyAsync(admin.Socket);

        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (battles.SpectatedBattleIdOf(admin.Id) is not null && DateTime.UtcNow < deadline)
        {
            await Task.Delay(50, Ct);
        }

        Assert.Null(battles.SpectatedBattleIdOf(admin.Id));
        Assert.Equal(new[] { red.Id }, battles.AudienceIds(id).ToArray());
    }

    [Fact]
    public async Task ASpectatedEmptyBattle_IsNotSwept()
    {
        var host = await _kit.ConnectAsync("spw_h");
        var admin = await ConnectAdminAsync("spw_a");
        var id = await _kit.CreateAsync(host, "TDM");
        await _kit.JoinAsync(host, id, "red");
        await SpectateAsync(admin, id);
        var battles = _kit.Service<BattleService>();

        await WsTest.SendAsync(host.Socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattlesSnapshot, Ct);
        // The spectator sees the roster without the host.
        var upserted = await WsTest.ReceiveUntilAsync(admin.Socket, f => f.Type == MessageTypes.BattleUpserted
            && f.Payload.GetProperty("battle").GetProperty("id").GetString() == id, Ct);
        Assert.Equal(0, upserted.Payload.GetProperty("battle").GetProperty("red").GetArrayLength());

        Assert.DoesNotContain(id, battles.RemoveEmptyOlderThan(TimeSpan.Zero, DateTime.UtcNow.AddHours(1)));
        Assert.NotNull(battles.TryGet(id));

        await LeaveAsync(admin);
        Assert.Contains(id, battles.RemoveEmptyOlderThan(TimeSpan.Zero, DateTime.UtcNow.AddHours(1)));
    }

    [Fact]
    public async Task Profile_CarriesCanSpectateOnlyForAdmins()
    {
        // The role is set before the sockets connect, so the welcome frames carry the effective profile.
        using var client = factory.CreateClient();
        var adminAuth = await TestApi.RegisterAsync(client, TestApi.NewUsername("spp_a"), ct: Ct);
        var playerAuth = await TestApi.RegisterAsync(client, TestApi.NewUsername("spp_p"), ct: Ct);
        Assert.NotNull(await _kit.Service<PlayerRepository>().SetRoleAsync(adminAuth.Player.Username, PlayerRoles.Admin, Ct));

        foreach (var (auth, admin) in new[] { (adminAuth, true), (playerAuth, false) })
        {
            var ws = factory.Server.CreateWebSocketClient();
            ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
            var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
            var welcome = (await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct))[0];
            Assert.Equal(MessageTypes.Welcome, welcome.Type);
            AssertCanSpectate(welcome.Payload.GetProperty("player"), admin);
            await WsTest.CloseQuietlyAsync(socket);

            using var request = new HttpRequestMessage(HttpMethod.Get, TestApi.MePath);
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
            using var response = await client.SendAsync(request, Ct);
            Assert.Equal(HttpStatusCode.OK, response.StatusCode);
            using var me = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
            AssertCanSpectate(me.RootElement, admin);
        }

        static void AssertCanSpectate(JsonElement profile, bool admin)
        {
            if (admin)
            {
                Assert.True(profile.GetProperty("canSpectate").GetBoolean());
            }
            else
            {
                Assert.False(profile.TryGetProperty("canSpectate", out _));
            }

            Assert.False(profile.TryGetProperty("role", out _));
        }
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private async Task<TestPlayer> ConnectAdminAsync(string prefix)
    {
        var player = await _kit.ConnectAsync(prefix);
        Assert.NotNull(await _kit.Service<PlayerRepository>().SetRoleAsync(player.Auth.Player.Username, PlayerRoles.Admin, Ct));
        return player;
    }

    /// <summary>Spectates and returns every frame of the sequence up to its last, <c>battle.combat.states</c>.</summary>
    private async Task<List<WsFrame>> SpectateAsync(TestPlayer admin, string battleId)
    {
        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleSpectate, new { battleId }, Ct);
        var first = await WsTest.ReceiveUntilAsync(admin.Socket, f => f.Type is MessageTypes.BattleJoined or MessageTypes.Error, Ct);
        Assert.True(first.Type == MessageTypes.BattleJoined, $"spectate refused: {first.GetString("code")}");
        var frames = new List<WsFrame> { first };
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(admin.Socket, Ct);
            frames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleCombatStates);
        return frames;
    }

    private async Task LeaveAsync(TestPlayer player)
    {
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattlesSnapshot, Ct);
    }

    private Task SayAsync(TestPlayer player, string text, bool teamOnly = false)
        => WsTest.SendAsync(player.Socket, MessageTypes.BattleChatSend, new { text, team = teamOnly }, Ct);

    /// <summary>Smoky m0's reload, the gap between two accepted shots (<c>D/shots-data.json:662</c>).</summary>
    private const int SmokyM0ReloadMs = 1848;

    /// <summary>
    /// One smoky shot and its hit on <paramref name="victim"/>, as a client sends them (the hit spends the accepted shot;
    /// MultiplayerRelayTests' pattern).
    /// </summary>
    private static async Task SmokyHitAsync(BattleTestKit kit, TestPlayer shooter, TestPlayer victim)
    {
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, new
        {
            turretId = "smoky", modification = 0, muzzle = 0,
            origin = new Vector3Dto(0, 1, 0), direction = new Vector3Dto(0, 0, 1), clientTimeMs = 0,
        }, kit.Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleHit, new
        {
            turretId = "smoky", modification = 0,
            targets = new[] { new { playerId = victim.Id, point = new Vector3Dto(0, 1, 0), distance = 10.0, pierceIndex = 0 } },
        }, kit.Ct);
    }

    /// <summary>Every frame <paramref name="player"/> receives up to and including the first that matches <paramref name="last"/>.</summary>
    private static async Task<List<WsFrame>> ReceiveFramesUntilAsync(BattleTestKit kit, TestPlayer player, Func<WsFrame, bool> last)
    {
        var frames = new List<WsFrame>();
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(player.Socket, kit.Ct);
            frames.Add(frame);
        }
        while (!last(frame));
        return frames;
    }
}
