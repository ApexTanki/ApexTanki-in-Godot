using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The battle chat and its commands over the real hub (docs/CHAT_COMMANDS_SPEC.md §3.5, §4, §5.4): the routing errors,
/// all-channel delivery to the battle only, team-only delivery to the sender's team only (the original's
/// <c>addTeamMessage</c>, A19), DM forcing the team flag off, the finish window, the commands with their
/// <c>battle.chat.system</c> replies, <c>/dropgold</c> for admins, and the roster rank after an <c>/addscore</c> rank-up.
/// <para>
/// As in ChatCommandWebSocketTests, every frame that takes the 500 ms chat window comes from a FRESH player, and absence
/// is shown with a sentinel line sent after the tested frame's own echo or answer.
/// </para>
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class BattleChatWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly List<WebSocket> _sockets = [];
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(40));
    private CancellationToken Ct => _timeout.Token;
    private WebSocketHub Hub => factory.Services.GetRequiredService<WebSocketHub>();

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets) await WsTest.CloseQuietlyAsync(socket);
        _timeout.Dispose();
    }

    [Fact]
    public async Task OutsideABattle_IsNotInBattle_AndAMalformedPayloadIsInvalidPayload()
    {
        var player = await Connect("bcr");

        await WsTest.SendAsync(player.Socket, MessageTypes.BattleChatSend, "not an object", Ct);
        var malformed = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.InvalidPayload, MessageTypes.BattleChatSend), (malformed.GetString("code"), malformed.GetString("requestType")));

        await WsTest.SendAsync(player.Socket, MessageTypes.BattleChatSend, new { text = 5, team = false }, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, (await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, Ct)).GetString("code"));

        await Say(player, "hello", team: false);
        var outside = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.NotInBattle, MessageTypes.BattleChatSend), (outside.GetString("code"), outside.GetString("requestType")));

        // A command outside a battle is refused the same way: it never reaches the command path.
        await Say(player, "/addcry 5", team: false);
        Assert.Equal(ErrorCodes.NotInBattle, (await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, Ct)).GetString("code"));
    }

    [Fact]
    public async Task AllLines_ReachTheWholeBattleOnly_AndTeamLines_TheSendersTeamOnly()
    {
        var a = await Connect("bcd_a");
        var b = await Connect("bcd_b");
        var c = await Connect("bcd_c");
        var d = await Connect("bcd_d");
        var id = await Create(a, "TDM");
        await Join(a, id, "red");
        await Join(b, id, "blue");
        await Join(c, id, "red");
        var other = await Create(d, "TDM");
        await Join(d, other, "red");

        // A's all line: A, B and C get it, with A's team and rank; D, in another battle, does not.
        var all = "all " + Guid.NewGuid().ToString("N");
        await Say(a, all, team: false);
        foreach (var member in new[] { a, b, c })
        {
            var line = Read<BattleChatMessagePayload>(await ReceiveChatAsync(member));
            Assert.Equal((id, a.Auth.Player.Id, a.Auth.Player.Username, 1, BattleChatTeams.Red, false, all),
                (line.BattleId, line.PlayerId, line.Username, line.Rank, line.Team, line.TeamOnly, line.Text));
            Assert.True(line.Id > 0);
        }

        var dSentinel = "d " + Guid.NewGuid().ToString("N");
        await Say(d, dSentinel, team: false);
        var dLine = Read<BattleChatMessagePayload>(await ReceiveChatAsync(d));
        Assert.Equal((other, dSentinel), (dLine.BattleId, dLine.Text));

        // C's team line (C: A's window is taken): A and C get it; B's next chat line is B's own sentinel.
        var team = "team " + Guid.NewGuid().ToString("N");
        await Say(c, team, team: true);
        foreach (var member in new[] { c, a })
        {
            var line = Read<BattleChatMessagePayload>(await ReceiveChatAsync(member));
            Assert.Equal((c.Auth.Player.Id, BattleChatTeams.Red, true, team), (line.PlayerId, line.Team, line.TeamOnly, line.Text));
        }

        var bSentinel = "b " + Guid.NewGuid().ToString("N");
        await Say(b, bSentinel, team: false);
        var bLine = Read<BattleChatMessagePayload>(await ReceiveChatAsync(b));
        Assert.Equal((b.Auth.Player.Id, BattleChatTeams.Blue, false, bSentinel), (bLine.PlayerId, bLine.Team, bLine.TeamOnly, bLine.Text));
    }

    [Fact]
    public async Task InDeathmatch_TheTeamFlagIsForcedOff_AndTheTeamIsNone()
    {
        var sender = await Connect("bcdm_s");
        var other = await Connect("bcdm_o");
        var id = await Create(sender, "DM");
        await Join(sender, id, "red");
        await Join(other, id, "red");

        var text = "dm " + Guid.NewGuid().ToString("N");
        await Say(sender, text, team: true);

        foreach (var member in new[] { sender, other })
        {
            var line = Read<BattleChatMessagePayload>(await ReceiveChatAsync(member));
            Assert.Equal((BattleChatTeams.None, false, text), (line.Team, line.TeamOnly, line.Text));
        }
    }

    [Fact]
    public async Task InTheFinishWindow_ALineIsStillDelivered()
    {
        var player = await Connect("bcfin");
        var id = await Create(player, "TDM");
        await Join(player, id, "red");
        Assert.True(Hub.Rounds.RequestFinish(id));

        var text = "gg " + Guid.NewGuid().ToString("N");
        await Say(player, text, team: false);

        Assert.Equal(text, Read<BattleChatMessagePayload>(await ReceiveChatAsync(player)).Text);
    }

    [Fact]
    public async Task Commands_InBattle_AreNeverBroadcast_AndAnswerWithBattleChatSystem()
    {
        var crystals = await Connect("bcc_m");
        var unknown = await Connect("bcc_u");
        var sentinel = await Connect("bcc_s");
        var later = await Connect("bcc_l");
        var id = await Create(crystals, "TDM");
        await Join(crystals, id, "red");
        await Join(sentinel, id, "blue"); // autobalance: red may not get ahead of blue (BattleService.JoinSettingsError)
        await Join(unknown, id, "red");
        await Join(later, id, "blue");
        var everyone = new[] { crystals, unknown, sentinel, later };

        await Say(crystals, "/addcry 5", team: true);
        var profile = await WsTest.ReceiveTypeAsync(crystals.Socket, MessageTypes.ProfileUpdated, Ct);
        Assert.Equal(Progression.StartingCrystals + 5, profile.Payload.GetProperty("player").GetProperty("crystals").GetInt32());

        // Every member's next battle chat frame is the sentinel's line: the command reached nobody, the sender's
        // teammate and both enemies included, and the sender got no system line.
        var line = "sentinel " + Guid.NewGuid().ToString("N");
        await Say(sentinel, line, team: false);
        foreach (var member in everyone)
        {
            var next = await ReceiveChatAsync(member);
            Assert.Equal((MessageTypes.BattleChatMessage, line), (next.Type, next.GetString("text")));
        }

        await Say(unknown, "/xyz", team: false);
        var reply = Read<BattleChatSystemPayload>(await WsTest.ReceiveTypeAsync(unknown.Socket, MessageTypes.BattleChatSystem, Ct));
        Assert.Equal((id, ChatSystemCodes.UnknownCommand, "Command unknown"), (reply.BattleId, reply.Code, reply.Text));

        // The unknown command and its reply reached only its sender: everyone's next frame is the second sentinel.
        var second = "sentinel " + Guid.NewGuid().ToString("N");
        await Say(later, second, team: false);
        foreach (var member in everyone)
        {
            var next = await ReceiveChatAsync(member);
            Assert.Equal((MessageTypes.BattleChatMessage, second), (next.Type, next.GetString("text")));
        }
    }

    [Fact]
    public async Task DropGold_ByAnAdminDemotedMidSession_IsUnknownOnTheNextCommand()
    {
        var admin = await ConnectAdmin("bcdem");
        var id = await Create(admin, "TDM");
        await Join(admin, id, "red");

        await Say(admin, "/dropgold", team: false);
        Assert.Equal(GoldSources.Command,
            Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleGoldAnnounced, Ct)).Source);

        // Demoted while connected (what `set-role <name> player` does): the role is read on every command (A39), so the
        // same session's next /dropgold is an unknown command. The 500 ms chat window must pass first; until then the
        // command is refused rate_limited before the role is read (§3.2), so poll in steps of at most 100 ms.
        Assert.Equal(PlayerRoles.Player, (await factory.Services.GetRequiredService<PlayerRepository>()
            .SetRoleAsync(admin.Auth.Player.Username, PlayerRoles.Player, Ct))!.Role);
        WsFrame answer;
        do
        {
            await Task.Delay(100, Ct);
            await Say(admin, "/dropgold", team: false);
            answer = await WsTest.ReceiveUntilAsync(admin.Socket, f => f.Type is MessageTypes.BattleChatSystem or MessageTypes.Error, Ct);
            if (answer.Type == MessageTypes.Error)
            {
                Assert.Equal(ErrorCodes.RateLimited, answer.GetString("code"));
            }
        }
        while (answer.Type == MessageTypes.Error);

        Assert.Equal(ChatSystemCodes.UnknownCommand, answer.GetString("code"));
        Assert.Single(Hub.Gold.Snapshot(id)!.Pending);
    }

    [Fact]
    public async Task DropGold_ByAnAdmin_AnnouncesToEveryMember_WithTheSoonLine_SourceCommand()
    {
        var admin = await ConnectAdmin("bcg_a");
        var watcher = await Connect("bcg_w");
        var full = await ConnectAdmin("bcg_f");
        var id = await Create(admin, "TDM");
        await Join(admin, id, "red");
        await Join(watcher, id, "blue");
        await Join(full, id, "blue");

        await Say(admin, "/dropgold 2", team: false);

        foreach (var member in new[] { watcher, admin })
        {
            var regions = new List<int>();
            for (var i = 0; i < 2; i++)
            {
                var notice = await WsTest.ReceiveUntilAsync(member.Socket, f => f.Type is MessageTypes.BattleNotice or MessageTypes.BattleGoldAnnounced, Ct);
                Assert.Equal((MessageTypes.BattleNotice, BattleNoticeKinds.GoldSoon, null), (notice.Type, notice.GetString("kind"), notice.GetString("playerId")));
                var announced = Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(member.Socket, MessageTypes.BattleGoldAnnounced, Ct));
                Assert.Equal((id, GoldSources.Command, 28_000), (announced.BattleId, announced.Source, announced.DropInMs));
                Assert.Null(announced.PlayerId);
                regions.Add(announced.RegionIndex);
            }

            Assert.Equal([TestMaps.LowGoldRegionIndex, TestMaps.HighGoldRegionIndex], regions);
        }

        // Both gold regions are in use now: another admin's drop finds none.
        await Say(full, "/dropgold", team: false);
        var none = Read<BattleChatSystemPayload>(await WsTest.ReceiveTypeAsync(full.Socket, MessageTypes.BattleChatSystem, Ct));
        Assert.Equal((ChatSystemCodes.NoGoldRegion, "There is no free place for a gold box."), (none.Code, none.Text));
    }

    [Fact]
    public async Task DropGold_ForMoreThanTheFreeRegions_AnnouncesTheFreeOnesSilently()
    {
        var first = await ConnectAdmin("bcgp_1");
        var second = await ConnectAdmin("bcgp_2");
        var sentinel = await Connect("bcgp_s");
        var id = await Create(first, "TDM");
        await Join(first, id, "red");
        await Join(sentinel, id, "blue"); // autobalance: red may not get ahead of blue (BattleService.JoinSettingsError)
        await Join(second, id, "red");

        await Say(first, "/dropgold", team: false); // count defaults to 1
        Assert.Equal(TestMaps.LowGoldRegionIndex,
            Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(second.Socket, MessageTypes.BattleGoldAnnounced, Ct)).RegionIndex);

        await Say(second, "/dropgold 99", team: false);
        var announced = Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(second.Socket, MessageTypes.BattleGoldAnnounced, Ct));
        Assert.Equal((TestMaps.HighGoldRegionIndex, GoldSources.Command), (announced.RegionIndex, announced.Source));

        // No system line for the partial drop: the second admin's next chat frame is the sentinel's line.
        var line = "sentinel " + Guid.NewGuid().ToString("N");
        await Say(sentinel, line, team: false);
        var next = await ReceiveChatAsync(second);
        Assert.Equal((MessageTypes.BattleChatMessage, line), (next.Type, next.GetString("text")));
        Assert.Equal(2, Hub.Gold.Snapshot(id)!.Pending.Count);
    }

    [Fact]
    public async Task DropGold_IsUnknownForAPlayer()
    {
        var player = await Connect("bcgu");
        var id = await Create(player, "TDM");
        await Join(player, id, "red");

        await Say(player, "/dropgold", team: false);

        Assert.Equal(ChatSystemCodes.UnknownCommand, (await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleChatSystem, Ct)).GetString("code"));
        Assert.Null(Hub.Gold.Snapshot(id));
    }

    [Fact]
    public async Task DropGold_WithTheBonusBoxesOff_StillAnnounces_BecauseAGoldBoxIsNotABonusBox()
    {
        var admin = await ConnectAdmin("bcgb_a");
        var id = await CreateWith(admin, new { mapId = TestMaps.Default, mode = "TDM", maxPlayers = 8, bonuses = false });
        await Join(admin, id, "red");

        await Say(admin, "/dropgold", team: false);

        var announced = Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleGoldAnnounced, Ct));
        Assert.Equal((id, GoldSources.Command), (announced.BattleId, announced.Source));
    }

    [Fact]
    public async Task DropGold_IsRefused_WithGoldBoxesOff_InTheFinishWindow_AndOnAMapWithoutGoldRegions()
    {
        var off = await ConnectAdmin("bcgr_p");
        var offId = await CreateWith(off, new { mapId = TestMaps.Default, mode = "TDM", maxPlayers = 8, goldDropZones = false });
        await Join(off, offId, "red");
        await Say(off, "/dropgold", team: false);
        var disabled = Read<BattleChatSystemPayload>(await WsTest.ReceiveTypeAsync(off.Socket, MessageTypes.BattleChatSystem, Ct));
        Assert.Equal((offId, ChatSystemCodes.NoGoldRegion), (disabled.BattleId, disabled.Code));
        Assert.Null(Hub.Gold.Snapshot(offId));

        var finished = await ConnectAdmin("bcgr_f");
        var finishedId = await Create(finished, "TDM");
        await Join(finished, finishedId, "red");
        Assert.True(Hub.Rounds.RequestFinish(finishedId));
        await Say(finished, "/dropgold", team: false);
        var over = Read<BattleChatSystemPayload>(await WsTest.ReceiveTypeAsync(finished.Socket, MessageTypes.BattleChatSystem, Ct));
        Assert.Equal((ChatSystemCodes.RoundFinished, "The round is over. Try again after the restart."), (over.Code, over.Text));
        Assert.Null(Hub.Gold.Snapshot(finishedId));

        var noGold = await ConnectAdmin("bcgr_n");
        var noGoldId = await Create(noGold, "TDM", mapId: TestMaps.NoGoldMap);
        await Join(noGold, noGoldId, "red");
        await Say(noGold, "/dropgold 2", team: false);
        Assert.Equal(ChatSystemCodes.NoGoldRegion, (await WsTest.ReceiveTypeAsync(noGold.Socket, MessageTypes.BattleChatSystem, Ct)).GetString("code"));

        var invalid = await ConnectAdmin("bcgr_i");
        await Join(invalid, noGoldId, "blue");
        await Say(invalid, "/dropgold 0", team: false);
        Assert.Equal(ChatSystemCodes.InvalidNumber, (await WsTest.ReceiveTypeAsync(invalid.Socket, MessageTypes.BattleChatSystem, Ct)).GetString("code"));
    }

    [Fact]
    public async Task AddScore_ThatChangesTheRank_ReStampsTheRosterRow_ForTheBattleAndTheLobby()
    {
        var climber = await Connect("bcrk_c");
        var mate = await Connect("bcrk_m");
        var lobby = await Connect("bcrk_l");
        var id = await Create(climber, "TDM");
        await Join(climber, id, "red");
        await Join(mate, id, "blue");

        await Say(climber, "/addscore 100", team: false);

        var profile = await WsTest.ReceiveTypeAsync(climber.Socket, MessageTypes.ProfileUpdated, Ct);
        Assert.Equal((100, 2), (profile.Payload.GetProperty("player").GetProperty("totalXp").GetInt32(),
            profile.Payload.GetProperty("player").GetProperty("level").GetInt32()));
        foreach (var observer in new[] { climber, mate, lobby })
        {
            var upserted = await WsTest.ReceiveUntilAsync(observer.Socket,
                f => f.Type == MessageTypes.BattleUpserted && RosterRank(f, id, climber.Auth.Player.Id) == 2, Ct);
            Assert.Equal(id, upserted.Payload.GetProperty("battle").GetProperty("id").GetString());
        }
    }

    // ── helpers ────────────────────────────────────────────────────────────────────────────────────────────────────────

    private sealed record Session(WebSocket Socket, AuthResponse Auth);

    private async Task<Session> Connect(string prefix)
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new Session(socket, auth);
    }

    private async Task<Session> ConnectAdmin(string prefix)
    {
        var session = await Connect(prefix);
        Assert.NotNull(await factory.Services.GetRequiredService<PlayerRepository>()
            .SetRoleAsync(session.Auth.Player.Username, PlayerRoles.Admin, Ct));
        return session;
    }

    /// <summary>Creates a battle; <paramref name="extra"/> makes it a PRO battle, which has no bonuses unless asked.</summary>
    private async Task<string> Create(Session host, string mode, string mapId = TestMaps.Default, bool extra = false)
    {
        object request = extra
            ? new { mapId, mode, maxPlayers = 8, proBattle = true }
            : new { mapId, mode, maxPlayers = 8 };
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleCreate, request, Ct);
        var created = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleCreated, Ct);
        return created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }

    /// <summary>Creates a battle from a hand-made request (the settings a test needs), and returns its id.</summary>
    private async Task<string> CreateWith(Session host, object request)
    {
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleCreate, request, Ct);
        var created = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleCreated, Ct);
        return created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }

    /// <summary>Joins and waits for the whole join sequence (its last frame is <c>battle.combat.states</c>), so the round exists.</summary>
    private async Task Join(Session session, string battleId, string team)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        var answer = await WsTest.ReceiveUntilAsync(session.Socket, f => f.Type is MessageTypes.BattleJoined or MessageTypes.Error, Ct);
        Assert.True(answer.Type == MessageTypes.BattleJoined, $"join refused: {answer.GetString("code")}");
        await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleCombatStates, Ct);
    }

    private Task Say(Session session, string text, bool team)
        => WsTest.SendAsync(session.Socket, MessageTypes.BattleChatSend, new { text, team }, Ct);

    /// <summary>The next battle chat frame (a line or a system line) the session receives.</summary>
    private Task<WsFrame> ReceiveChatAsync(Session session)
        => WsTest.ReceiveUntilAsync(session.Socket, f => f.Type is MessageTypes.BattleChatMessage or MessageTypes.BattleChatSystem, Ct);

    private static int? RosterRank(WsFrame upserted, string battleId, string playerId)
    {
        var battle = upserted.Payload.GetProperty("battle");
        if (battle.GetProperty("id").GetString() != battleId) return null;
        foreach (var side in new[] { "red", "blue" })
        {
            foreach (var row in battle.GetProperty(side).EnumerateArray())
            {
                if (row.GetProperty("id").GetString() == playerId)
                {
                    return row.TryGetProperty("rank", out var rank) ? rank.GetInt32() : null;
                }
            }
        }

        return null;
    }

    private static T Read<T>(WsFrame frame) => frame.Payload.Deserialize<T>(ArenaJson.Options)!;
}
