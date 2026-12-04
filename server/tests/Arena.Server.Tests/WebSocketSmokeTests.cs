using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Options;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// PROTOCOL.md → WebSocket, driven through the in-memory <c>TestServer</c>: handshake auth, welcome sequence,
/// ping, heartbeat / ping measurement (BATTLE_HUD_SPEC.md §3), chat broadcast, battle create/join/leave flows, error
/// envelopes, 4409 replacement and disconnect cleanup.
/// Every test registers fresh players; battles it creates are left empty so the sweeper (real clock, 120 s) never
/// interferes and no disconnect broadcast leaks into the next test.
/// The heartbeat runs on the real clock too, so every socket receives <c>heartbeat</c> frames while a test is open:
/// strict-order reads go through <see cref="NextAsync"/>, which skips them the way it skips <c>battle.removed</c>.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class WebSocketSmokeTests : IAsyncLifetime
{
    private readonly ArenaWebApplicationFactory _factory;
    private readonly HttpClient _client;
    private readonly CancellationTokenSource _timeout = new(WsTest.Timeout);
    private readonly List<WebSocket> _sockets = [];

    public WebSocketSmokeTests(ArenaWebApplicationFactory factory)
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

    // ── handshake ────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Connect_WithValidToken_SendsWelcomeChatHistoryAndBattlesSnapshotInOrder()
    {
        var session = await ConnectNewPlayerAsync();

        // Only the sweeper and the heartbeat (both on the real clock) could interleave a frame here; everything else
        // must be exactly this sequence.
        var types = session.Welcome
            .Select(f => f.Type)
            .Where(t => t is not (MessageTypes.BattleRemoved or MessageTypes.Heartbeat))
            .ToArray();
        Assert.Equal(new[] { MessageTypes.Welcome, MessageTypes.ChatHistory, MessageTypes.BattlesSnapshot }, types);

        var welcome = session.Welcome.Single(f => f.Type == MessageTypes.Welcome);
        var player = welcome.Payload.GetProperty("player");
        Assert.Equal(session.Auth.Player.Id, player.GetProperty("id").GetString());
        Assert.Equal(session.Auth.Player.Username, player.GetProperty("username").GetString());
        Assert.Equal("recruit", player.GetProperty("rank").GetProperty("id").GetString());
        Assert.Equal(0, player.GetProperty("rank").GetProperty("legendLevel").GetInt32());
        Assert.Equal(1, player.GetProperty("level").GetInt32());
        Assert.Equal(0, player.GetProperty("totalXp").GetInt32());
        Assert.EndsWith("Z", welcome.GetString("serverTimeUtc"));

        var history = session.Welcome.Single(f => f.Type == MessageTypes.ChatHistory);
        Assert.Equal(JsonValueKind.Array, history.Payload.GetProperty("messages").ValueKind);

        var snapshot = session.Welcome.Single(f => f.Type == MessageTypes.BattlesSnapshot);
        Assert.Equal(JsonValueKind.Array, snapshot.Payload.GetProperty("battles").ValueKind);
    }

    [Fact]
    public async Task Connect_WithoutToken_IsRejectedWith401BeforeUpgrade()
    {
        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() => ConnectSocketAsync(token: null));

        Assert.Contains("401", ex.Message);
    }

    [Fact]
    public async Task Connect_WithInvalidToken_IsRejectedWith401BeforeUpgrade()
    {
        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() => ConnectSocketAsync("not.a.jwt"));

        Assert.Contains("401", ex.Message);
    }

    [Fact]
    public async Task Connect_WithAccessTokenQueryFallback_IsAccepted()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("q"), ct: Ct);

        var socket = await ConnectSocketAsync(auth.AccessToken, viaQuery: true);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);

        Assert.Equal(MessageTypes.Welcome, welcome[0].Type);
        Assert.Equal(auth.Player.Id, welcome[0].Payload.GetProperty("player").GetProperty("id").GetString());
    }

    // ── ping / errors ────────────────────────────────────────────────────────────

    [Fact]
    public async Task Ping_AnswersPong()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.Ping, new { }, Ct);
        var pong = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Pong, Ct);

        Assert.Equal(MessageTypes.Pong, pong.Type);
        Assert.Equal(JsonValueKind.Object, pong.Payload.ValueKind);
    }

    [Fact]
    public async Task UnknownType_AnswersErrorUnknownType()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, "nope", new { }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.UnknownType, "nope");
    }

    [Fact]
    public async Task MalformedJson_AnswersErrorInvalidPayloadWithEmptyRequestType()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendRawTextAsync(session.Socket, "this is not json", Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.InvalidPayload, "");
    }

    [Fact]
    public async Task EnvelopeWithoutType_AnswersErrorInvalidPayload()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendRawTextAsync(session.Socket, "{\"payload\":{}}", Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.InvalidPayload, "");
    }

    [Fact]
    public async Task ChatSend_WithNonObjectPayload_AnswersErrorInvalidPayload()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendRawTextAsync(session.Socket, "{\"type\":\"chat.send\",\"payload\":\"hi\"}", Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.InvalidPayload, MessageTypes.ChatSend);
    }

    // ── heartbeat / ping (BATTLE_HUD_SPEC.md §3) ─────────────────────────────────

    [Fact]
    public async Task Heartbeat_ReachesAPlayerWithNoBattle_AndCarriesNoPingBeforeTheFirstAnswer()
    {
        var session = await ConnectNewPlayerAsync("beat");

        await HeartbeatRoundAsync();
        var beat = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Heartbeat, Ct);

        // Sitting in the lobby is not an exception: the measurement belongs to the session, not to a battle.
        Assert.True(beat.Payload.GetProperty("id").GetInt32() > 0);
        Assert.Equal(HeartbeatIntervalMs, beat.Payload.GetProperty("intervalMs").GetInt32());
        Assert.False(beat.Payload.TryGetProperty("pingMs", out _), "an unanswered session must publish no ping at all");
    }

    [Fact]
    public async Task HeartbeatAck_MeasuresTheRoundTrip_AndTheNextHeartbeatCarriesItBack()
    {
        var session = await ConnectNewPlayerAsync("rtt");

        await HeartbeatRoundAsync();
        await AckHeartbeatAsync(session);

        // The ack is processed before anything sent after it on the same socket, so the next heartbeat that the server
        // produces after this round already carries the measurement back to its own client.
        await HeartbeatRoundAsync();
        var measured = await WsTest.ReceiveUntilAsync(
            session.Socket,
            f => f.Type == MessageTypes.Heartbeat && f.Payload.TryGetProperty("pingMs", out var value) && value.ValueKind == JsonValueKind.Number,
            Ct);

        Assert.InRange(measured.Payload.GetProperty("pingMs").GetInt32(), 0, 15_000);
    }

    [Fact]
    public async Task BattleRoster_CarriesThePingOfEveryPlayerThatAnswers_AndOmitsItForOneThatDoesNot()
    {
        var answering = await ConnectNewPlayerAsync("pgood");
        var silent = await ConnectNewPlayerAsync("pmute");
        var battleId = await CreateBattleAsync(answering, "polygon_summer", "TDM", 4);
        await JoinAsync(silent, battleId, "blue");

        // Only one of the two answers the probe.
        await HeartbeatRoundAsync();
        await AckHeartbeatAsync(answering);

        await WsTest.SendAsync(answering.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var joined = await WsTest.ReceiveTypeAsync(answering.Socket, MessageTypes.BattleJoined, Ct);
        Assert.Equal(battleId, joined.GetString("battleId"));

        var upserted = await WsTest.ReceiveUntilAsync(
            answering.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Red.Count == 1,
            Ct);

        // Every player in the battle sees everyone's ping on the same roster.
        var battle = BattleOf(upserted);
        var measured = Assert.Single(battle.Red);
        Assert.Equal(answering.Auth.Player.Id, measured.Id);
        Assert.NotNull(measured.PingMs);
        Assert.InRange(measured.PingMs!.Value, 0, 15_000);

        var unknown = Assert.Single(battle.Blue);
        Assert.Equal(silent.Auth.Player.Id, unknown.Id);
        Assert.Null(unknown.PingMs);

        // …and the field is really absent from the wire for the silent player, not sent as null.
        var roster = upserted.Payload.GetProperty("battle");
        Assert.True(roster.GetProperty("red")[0].TryGetProperty("pingMs", out _));
        Assert.False(roster.GetProperty("blue")[0].TryGetProperty("pingMs", out _));

        await LeaveAsync(answering, battleId);
        await LeaveAsync(silent, battleId);
    }

    [Fact]
    public async Task Reconnect_MeasuresTheNewSessionFromScratch()
    {
        var first = await ConnectNewPlayerAsync("relog");
        await HeartbeatRoundAsync();
        await AckHeartbeatAsync(first);

        // Same token, new socket: the old connection is closed with 4409 and its samples go with it.
        var second = await ConnectSocketAsync(first.Auth.AccessToken);
        await WsTest.ReceiveWelcomeSequenceAsync(second, Ct);
        Assert.Equal(4409, await WsTest.ReceiveCloseAsync(first.Socket, Ct));

        await HeartbeatRoundAsync();
        var beat = await WsTest.ReceiveTypeAsync(second, MessageTypes.Heartbeat, Ct);

        Assert.Equal(1, beat.Payload.GetProperty("id").GetInt32()); // ids restart with the session
        Assert.False(beat.Payload.TryGetProperty("pingMs", out _));
    }

    [Fact]
    public async Task HeartbeatAck_WithAnUnknownId_IsIgnoredWithoutAnError()
    {
        var session = await ConnectNewPlayerAsync("late");

        // A duplicate or overtaken ack is the client doing nothing wrong: no error frame, and the connection lives on.
        await WsTest.SendAsync(session.Socket, MessageTypes.HeartbeatAck, new { id = 987_654 }, Ct);
        await WsTest.SendAsync(session.Socket, MessageTypes.Ping, new { }, Ct);

        var answer = await NextAsync(session.Socket);
        Assert.Equal(MessageTypes.Pong, answer.Type);
    }

    [Theory]
    [InlineData("{\"type\":\"heartbeat.ack\",\"payload\":{}}")]
    [InlineData("{\"type\":\"heartbeat.ack\",\"payload\":{\"id\":\"soon\"}}")]
    [InlineData("{\"type\":\"heartbeat.ack\",\"payload\":{\"id\":1.5}}")]
    [InlineData("{\"type\":\"heartbeat.ack\",\"payload\":7}")]
    public async Task HeartbeatAck_WithAMalformedPayload_AnswersErrorInvalidPayload(string raw)
    {
        var session = await ConnectNewPlayerAsync("badack");

        await WsTest.SendRawTextAsync(session.Socket, raw, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.InvalidPayload, MessageTypes.HeartbeatAck);
    }

    // ── chat ─────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task ChatSend_BroadcastsChatMessageToEveryConnectedPlayer()
    {
        var observer = await ConnectNewPlayerAsync("obs");
        var sender = await ConnectNewPlayerAsync("snd");
        var text = "hello from " + sender.Auth.Player.Username;

        await WsTest.SendAsync(sender.Socket, MessageTypes.ChatSend, new { text }, Ct);

        var own = await WsTest.ReceiveUntilAsync(sender.Socket, f => IsChatMessage(f, text), Ct);
        var seen = await WsTest.ReceiveUntilAsync(observer.Socket, f => IsChatMessage(f, text), Ct);

        foreach (var frame in new[] { own, seen })
        {
            var message = frame.Payload.GetProperty("message");
            Assert.Equal(sender.Auth.Player.Id, message.GetProperty("playerId").GetString());
            Assert.Equal(sender.Auth.Player.Username, message.GetProperty("username").GetString());
            Assert.Equal(text, message.GetProperty("text").GetString());
            Assert.True(message.GetProperty("id").GetInt64() > 0);
            Assert.EndsWith("Z", message.GetProperty("sentAtUtc").GetString());
        }

        Assert.Equal(own.Payload.GetProperty("message").GetProperty("id").GetInt64(), seen.Payload.GetProperty("message").GetProperty("id").GetInt64());
    }

    [Fact]
    public async Task ChatSend_MessageAppearsInTheHistoryOfLaterConnections()
    {
        var sender = await ConnectNewPlayerAsync("hist");
        var text = "remember me " + Guid.NewGuid().ToString("N");
        await WsTest.SendAsync(sender.Socket, MessageTypes.ChatSend, new { text }, Ct);
        await WsTest.ReceiveUntilAsync(sender.Socket, f => IsChatMessage(f, text), Ct);

        var late = await ConnectNewPlayerAsync("late");

        var history = late.Welcome.Single(f => f.Type == MessageTypes.ChatHistory);
        var texts = history.Payload.GetProperty("messages").EnumerateArray().Select(m => m.GetProperty("text").GetString()).ToArray();
        Assert.Contains(text, texts);
    }

    [Fact]
    public async Task ChatSend_EmptyText_AnswersErrorMessageEmpty()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.ChatSend, new { text = "   " }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.MessageEmpty, MessageTypes.ChatSend);
    }

    [Fact]
    public async Task ChatSend_MissingText_AnswersErrorMessageEmpty()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.ChatSend, new { }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.MessageEmpty, MessageTypes.ChatSend);
    }

    [Fact]
    public async Task ChatSend_TooLongText_AnswersErrorMessageTooLong()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.ChatSend, new { text = new string('x', 301) }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.MessageTooLong, MessageTypes.ChatSend);
    }

    [Fact]
    public async Task ChatSend_SecondMessageWithin500Ms_AnswersErrorRateLimited()
    {
        var session = await ConnectNewPlayerAsync();
        var text = "first " + Guid.NewGuid().ToString("N");

        await WsTest.SendAsync(session.Socket, MessageTypes.ChatSend, new { text }, Ct);
        await WsTest.SendAsync(session.Socket, MessageTypes.ChatSend, new { text = "second" }, Ct);

        await WsTest.ReceiveUntilAsync(session.Socket, f => IsChatMessage(f, text), Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);
        AssertError(error, ErrorCodes.RateLimited, MessageTypes.ChatSend);
    }

    // ── battles ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task BattleCreate_BroadcastsUpsertedToEveryone_ThenSendsCreatedToTheCreator()
    {
        var observer = await ConnectNewPlayerAsync("obs");
        var creator = await ConnectNewPlayerAsync("cre");

        await WsTest.SendAsync(creator.Socket, MessageTypes.BattleCreate, new { mapId = "polygon_summer", mode = "TDM", maxPlayers = 4 }, Ct);

        // Order on the creator's socket: battle.upserted first, then battle.created (ReceiveUntil skips nothing else here).
        var upserted = await WsTest.ReceiveUntilAsync(
            creator.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).HostPlayerId == creator.Auth.Player.Id,
            Ct);
        var created = await WsTest.ReceiveTypeAsync(creator.Socket, MessageTypes.BattleCreated, Ct);

        var battle = BattleOf(upserted);
        Assert.Equal(battle.Id, BattleOf(created).Id);
        Assert.True(Guid.TryParse(battle.Id, out _));
        Assert.Equal("polygon_summer", battle.MapId);
        Assert.Equal("Polygon", battle.MapName);
        Assert.Equal(BattleMode.TDM, battle.Mode);
        Assert.Equal(4, battle.MaxPlayers);
        Assert.Equal(creator.Auth.Player.Id, battle.HostPlayerId);
        Assert.Empty(battle.Red);
        Assert.Empty(battle.Blue);
        // No name in the request: the server names the battle "<map name> <MODE>" and publishes it as "name".
        Assert.Equal("Polygon TDM", battle.Name);
        Assert.Equal("Polygon TDM", upserted.Payload.GetProperty("battle").GetProperty("name").GetString());
        Assert.Equal("TDM", upserted.Payload.GetProperty("battle").GetProperty("mode").GetString());
        Assert.EndsWith("Z", upserted.Payload.GetProperty("battle").GetProperty("createdAtUtc").GetString());

        var observed = await WsTest.ReceiveUntilAsync(
            observer.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battle.Id,
            Ct);
        Assert.Equal(battle.Id, BattleOf(observed).Id);
    }

    [Fact]
    public async Task BattleCreate_WithAName_PublishesTheCleanedNameToEveryoneAndInLaterSnapshots()
    {
        var observer = await ConnectNewPlayerAsync("obs");
        var creator = await ConnectNewPlayerAsync("cre");

        // Over the limit, padded, with inner runs of whitespace: the server keeps the first 25 characters after cleaning.
        await WsTest.SendAsync(creator.Socket, MessageTypes.BattleCreate,
            new { mapId = "polygon_summer", mode = "DM", maxPlayers = 4, name = "  Monte   Carlo DM and a very long tail  " }, Ct);
        var created = await WsTest.ReceiveTypeAsync(creator.Socket, MessageTypes.BattleCreated, Ct);

        var battle = BattleOf(created);
        Assert.Equal("Monte Carlo DM and a very", battle.Name);
        Assert.Equal(CreateBattleRequest.MaxNameLength, battle.Name.Length);
        Assert.Equal("Monte Carlo DM and a very", created.Payload.GetProperty("battle").GetProperty("name").GetString());

        var observed = await WsTest.ReceiveUntilAsync(
            observer.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battle.Id,
            Ct);
        Assert.Equal("Monte Carlo DM and a very", BattleOf(observed).Name);

        var late = await ConnectNewPlayerAsync("late");
        var snapshot = late.Welcome.Single(f => f.Type == MessageTypes.BattlesSnapshot);
        var listed = snapshot.Payload.GetProperty("battles").EnumerateArray().Single(b => b.GetProperty("id").GetString() == battle.Id);
        Assert.Equal("Monte Carlo DM and a very", listed.GetProperty("name").GetString());
    }

    [Fact]
    public async Task BattleCreate_WithABlankName_FallsBackToTheMapAndModeName()
    {
        var creator = await ConnectNewPlayerAsync("cre");

        await WsTest.SendAsync(creator.Socket, MessageTypes.BattleCreate,
            new { mapId = "canyon_summer", mode = "CTF", maxPlayers = 4, name = "    " }, Ct);
        var created = await WsTest.ReceiveTypeAsync(creator.Socket, MessageTypes.BattleCreated, Ct);

        Assert.Equal("Canyon CTF", BattleOf(created).Name);
    }

    [Fact]
    public async Task BattleCreate_NewBattleAppearsInTheSnapshotOfLaterConnections()
    {
        var creator = await ConnectNewPlayerAsync("cre");
        var battleId = await CreateBattleAsync(creator, "canyon_summer", "DM", 6);

        var late = await ConnectNewPlayerAsync("late");

        var snapshot = late.Welcome.Single(f => f.Type == MessageTypes.BattlesSnapshot);
        var ids = snapshot.Payload.GetProperty("battles").EnumerateArray().Select(b => b.GetProperty("id").GetString()).ToArray();
        Assert.Contains(battleId, ids);
    }

    [Fact]
    public async Task BattleCreate_WithUnknownMap_AnswersErrorMapNotFound()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleCreate, new { mapId = "arena_99", mode = "DM", maxPlayers = 4 }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.MapNotFound, MessageTypes.BattleCreate);
    }

    [Fact]
    public async Task BattleCreate_WithModeNotOfferedByTheMap_AnswersErrorInvalidMode()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleCreate, new { mapId = "arena_summer", mode = "CTF", maxPlayers = 4 }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.InvalidMode, MessageTypes.BattleCreate);
    }

    // Owner request of 2026-09-24 (TankiVerse parity, BATTLE_SPEC.md §8.2): a Deathmatch may hold an odd number of
    // players (CreateBattleForm.as:763-765), and an out-of-range count is clamped rather than refused; only a missing
    // one is still invalid_max_players.
    [Fact]
    public async Task BattleCreate_WithOddDeathmatchPlayers_KeepsThem_AndAMissingCountAnswersInvalidMaxPlayers()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleCreate, new { mapId = "polygon_summer", mode = "DM", maxPlayers = 5 }, Ct);
        var created = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleCreated, Ct);
        Assert.Equal(5, BattleOf(created).MaxPlayers);

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleCreate, new { mapId = "polygon_summer", mode = "DM" }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.InvalidMaxPlayers, MessageTypes.BattleCreate);
    }

    [Fact]
    public async Task BattleJoin_ThenLeave_SendsJoinedAndLeft_AndBroadcastsUpserted()
    {
        var session = await ConnectNewPlayerAsync("join");
        var playerId = session.Auth.Player.Id;
        var battleId = await CreateBattleAsync(session, "polygon_summer", "CTF", 4);

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);

        var joined = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleJoined, Ct);
        Assert.Equal(battleId, joined.GetString("battleId"));
        Assert.Equal("red", joined.GetString("team"));

        var afterJoin = await WsTest.ReceiveUntilAsync(
            session.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId,
            Ct);
        var joinedBattle = BattleOf(afterJoin);
        var member = Assert.Single(joinedBattle.Red);
        Assert.Equal(playerId, member.Id);
        Assert.Equal(session.Auth.Player.Username, member.Username);
        Assert.Empty(joinedBattle.Blue);

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleLeave, new { }, Ct);

        var left = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleLeft, Ct);
        Assert.Equal(battleId, left.GetString("battleId"));

        var afterLeave = await WsTest.ReceiveUntilAsync(
            session.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId,
            Ct);
        Assert.Empty(BattleOf(afterLeave).Red);
        Assert.Empty(BattleOf(afterLeave).Blue);
    }

    [Fact]
    public async Task BattleJoin_SwitchingTeamsInsideTheSameBattle_SendsJoinedAndOneUpserted_WithoutLeft()
    {
        var session = await ConnectNewPlayerAsync("swap");
        var battleId = await CreateBattleAsync(session, "polygon_summer", "TDM", 4);
        await JoinAsync(session, battleId, "red");

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId, team = "blue" }, Ct);

        var first = await NextAsync(session.Socket);
        Assert.Equal(MessageTypes.BattleJoined, first.Type);
        Assert.Equal("blue", first.GetString("team"));
        var second = await NextAsync(session.Socket);
        Assert.Equal(MessageTypes.BattleUpserted, second.Type);
        var battle = BattleOf(second);
        Assert.Empty(battle.Red);
        Assert.Equal(session.Auth.Player.Id, Assert.Single(battle.Blue).Id);

        await LeaveAsync(session, battleId);
    }

    [Fact]
    public async Task BattleJoin_AnotherBattle_LeavesTheFirst_ThenJoinsTheSecond()
    {
        var session = await ConnectNewPlayerAsync("move");
        var firstId = await CreateBattleAsync(session, "polygon_summer", "DM", 4);
        var secondId = await CreateBattleAsync(session, "canyon_summer", "DM", 4);
        await JoinAsync(session, firstId, "red");

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId = secondId, team = "blue" }, Ct);

        // Expected order: battle.upserted(first, now empty), battle.left(first), battle.joined(second), battle.upserted(second).
        var upsertedOld = await NextAsync(session.Socket);
        Assert.Equal(MessageTypes.BattleUpserted, upsertedOld.Type);
        Assert.Equal(firstId, BattleOf(upsertedOld).Id);
        Assert.Empty(BattleOf(upsertedOld).Red);

        var left = await NextAsync(session.Socket);
        Assert.Equal(MessageTypes.BattleLeft, left.Type);
        Assert.Equal(firstId, left.GetString("battleId"));

        var joined = await NextAsync(session.Socket);
        Assert.Equal(MessageTypes.BattleJoined, joined.Type);
        Assert.Equal(secondId, joined.GetString("battleId"));
        Assert.Equal("blue", joined.GetString("team"));

        var upsertedNew = await NextAsync(session.Socket);
        Assert.Equal(MessageTypes.BattleUpserted, upsertedNew.Type);
        Assert.Equal(secondId, BattleOf(upsertedNew).Id);
        Assert.Equal(session.Auth.Player.Id, Assert.Single(BattleOf(upsertedNew).Blue).Id);

        await LeaveAsync(session, secondId);
    }

    [Fact]
    public async Task BattleJoin_SameTeamTwice_AnswersErrorAlreadyInTeam()
    {
        var session = await ConnectNewPlayerAsync("dup");
        var battleId = await CreateBattleAsync(session, "polygon_summer", "DM", 4);
        await JoinAsync(session, battleId, "red");

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.AlreadyInTeam, MessageTypes.BattleJoin);
        await LeaveAsync(session, battleId);
    }

    [Fact]
    public async Task BattleJoin_FullTeam_AnswersErrorTeamFull()
    {
        var first = await ConnectNewPlayerAsync("full1");
        var second = await ConnectNewPlayerAsync("full2");
        // A team battle of 2: one slot per team (a Deathmatch's capacity is shared by both buckets since 2026-09-24).
        var battleId = await CreateBattleAsync(first, "polygon_summer", "TDM", 2);
        await JoinAsync(first, battleId, "red");

        await WsTest.SendAsync(second.Socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var error = await WsTest.ReceiveTypeAsync(second.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.TeamFull, MessageTypes.BattleJoin);
        await LeaveAsync(first, battleId);
    }

    [Fact]
    public async Task BattleJoin_UnknownBattle_AnswersErrorBattleNotFound()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId = "does-not-exist", team = "blue" }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.BattleNotFound, MessageTypes.BattleJoin);
    }

    [Fact]
    public async Task BattleJoin_WithInvalidTeam_AnswersErrorInvalidPayload()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId = "x", team = "green" }, Ct);
        var error = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Error, Ct);

        AssertError(error, ErrorCodes.InvalidPayload, MessageTypes.BattleJoin);
    }

    [Fact]
    public async Task BattleLeave_WhenAlreadyOutOfBattle_AcknowledgesIdempotently()
    {
        var session = await ConnectNewPlayerAsync();

        await WsTest.SendAsync(session.Socket, MessageTypes.BattleLeave, new { }, Ct);
        var left = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleLeft, Ct);

        Assert.Equal(string.Empty, left.GetString("battleId"));
    }

    // ── connection lifecycle ─────────────────────────────────────────────────────

    [Fact]
    public async Task SecondConnectionOfTheSamePlayer_ClosesTheFirstWith4409()
    {
        var first = await ConnectNewPlayerAsync("twice");

        var second = await ConnectSocketAsync(first.Auth.AccessToken);
        var secondWelcome = await WsTest.ReceiveWelcomeSequenceAsync(second, Ct);
        Assert.Equal(MessageTypes.Welcome, secondWelcome[0].Type);

        var closeCode = await WsTest.ReceiveCloseAsync(first.Socket, Ct);

        Assert.Equal(4409, closeCode);

        // The newer connection keeps working.
        await WsTest.SendAsync(second, MessageTypes.Ping, new { }, Ct);
        Assert.Equal(MessageTypes.Pong, (await WsTest.ReceiveTypeAsync(second, MessageTypes.Pong, Ct)).Type);
    }

    [Fact]
    public async Task Disconnect_RemovesThePlayerFromTheirTeam_AndBroadcastsUpserted()
    {
        var observer = await ConnectNewPlayerAsync("watch");
        var leaver = await ConnectNewPlayerAsync("leaver");
        var battleId = await CreateBattleAsync(leaver, "factory_summer", "CTF", 4);
        await JoinAsync(leaver, battleId, "blue");

        // The observer sees the join first...
        var afterJoin = await WsTest.ReceiveUntilAsync(
            observer.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Blue.Count == 1,
            Ct);
        Assert.Equal(leaver.Auth.Player.Id, Assert.Single(BattleOf(afterJoin).Blue).Id);

        // ...then the leaver's socket goes away without a battle.leave.
        await leaver.Socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", Ct);

        var afterDisconnect = await WsTest.ReceiveUntilAsync(
            observer.Socket,
            f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId && BattleOf(f).Blue.Count == 0,
            Ct);
        Assert.Empty(BattleOf(afterDisconnect).Red);
        Assert.Empty(BattleOf(afterDisconnect).Blue);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>The interval the server publishes in every heartbeat (Realtime:HeartbeatSeconds, factory default).</summary>
    private static readonly int HeartbeatIntervalMs = (int)new RealtimeOptions().HeartbeatInterval.TotalMilliseconds;

    private sealed record Session(WebSocket Socket, AuthResponse Auth, List<WsFrame> Welcome);

    /// <summary>Triggers one heartbeat round now instead of waiting for the timer (as the sweeper's SweepOnceAsync does).</summary>
    private Task HeartbeatRoundAsync()
        => _factory.Services.GetRequiredService<HeartbeatService>().SendRoundAsync(Ct);

    /// <summary>Reads the next heartbeat on that socket and answers it; returns the id that was acknowledged.</summary>
    private async Task<int> AckHeartbeatAsync(Session session)
    {
        var beat = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.Heartbeat, Ct);
        var id = beat.Payload.GetProperty("id").GetInt32();
        await WsTest.SendAsync(session.Socket, MessageTypes.HeartbeatAck, new { id }, Ct);
        return id;
    }

    private async Task<Session> ConnectNewPlayerAsync(string prefix = "ws")
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername(prefix), ct: Ct);
        var socket = await ConnectSocketAsync(auth.AccessToken);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new Session(socket, auth, welcome);
    }

    private async Task<WebSocket> ConnectSocketAsync(string? token, bool viaQuery = false)
    {
        var wsClient = _factory.Server.CreateWebSocketClient();
        var path = viaQuery && token is not null ? "/ws?access_token=" + Uri.EscapeDataString(token) : "/ws";
        if (token is not null && !viaQuery)
        {
            wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + token;
        }

        var socket = await wsClient.ConnectAsync(new Uri(_factory.Server.BaseAddress, path), Ct);
        _sockets.Add(socket);
        return socket;
    }

    /// <summary>Sends battle.create and consumes the creator's battle.upserted + battle.created; returns the new id.</summary>
    private async Task<string> CreateBattleAsync(Session session, string mapId, string mode, int maxPlayers)
    {
        // Autobalance off: these tests seat players on whichever team they are about, which the reference default
        // (autobalance on, BATTLE_SPEC.md §8.3) could refuse. BattleCreationTests covers autobalance itself.
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleCreate, new { mapId, mode, maxPlayers, autoBalance = false }, Ct);
        var created = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleCreated, Ct);
        return BattleOf(created).Id;
    }

    /// <summary>Sends battle.join and consumes battle.joined + the battle.upserted that follows it.</summary>
    private async Task JoinAsync(Session session, string battleId, string team)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        var joined = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleJoined, Ct);
        Assert.Equal(battleId, joined.GetString("battleId"));
        Assert.Equal(team, joined.GetString("team"));
        await WsTest.ReceiveUntilAsync(session.Socket, f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId, Ct);
    }

    /// <summary>Sends battle.leave and consumes battle.left + battle.upserted so no disconnect broadcast leaks into the next test.</summary>
    private async Task LeaveAsync(Session session, string battleId)
    {
        await WsTest.SendAsync(session.Socket, MessageTypes.BattleLeave, new { }, Ct);
        var left = await WsTest.ReceiveTypeAsync(session.Socket, MessageTypes.BattleLeft, Ct);
        Assert.Equal(battleId, left.GetString("battleId"));
        await WsTest.ReceiveUntilAsync(session.Socket, f => f.Type == MessageTypes.BattleUpserted && BattleOf(f).Id == battleId, Ct);
    }

    /// <summary>
    /// Next frame for strict-order assertions. Skips the two frames the server sends on its own schedule:
    /// <c>battle.removed</c>, which the sweeper (real clock) may broadcast for battles left empty by earlier tests if
    /// the suite runs longer than 120 s, and <c>heartbeat</c>, which every socket receives every few seconds.
    /// </summary>
    /// <remarks>Also skipped: the join snapshot's <c>battle.round.state</c> (objectives port, owner request of 2026-09-24:
    /// TankiVerse parity), which every join now carries for every mode, like <c>battle.combat.states</c>.
    /// And <c>battle.overdrive.charge</c> (0.2.3 hotfix), which the combat clock pushes to a player in a battle within 50 ms of
    /// the join: whether it lands before or after the next request the test sends is a race (the audit of 2026-10-01 saw
    /// <c>BattleJoin_AnotherBattle…</c> fail on it in about two runs of three, with the pre-audit overdrive code as well).</remarks>
    private Task<WsFrame> NextAsync(WebSocket socket)
        => WsTest.ReceiveUntilAsync(socket, f => f.Type is not (MessageTypes.BattleRemoved or MessageTypes.Heartbeat
            or MessageTypes.BattleCombatStates or MessageTypes.BattleRoundState or "battle.overdrive.charge"), Ct);

    private static BattleDto BattleOf(WsFrame frame)
    {
        var battle = frame.Payload.GetProperty("battle").Deserialize<BattleDto>(ArenaJson.Options);
        Assert.NotNull(battle);
        return battle!;
    }

    private static bool IsChatMessage(WsFrame frame, string text)
        => frame.Type == MessageTypes.ChatMessage
           && frame.Payload.TryGetProperty("message", out var message)
           && message.ValueKind == JsonValueKind.Object
           && message.TryGetProperty("text", out var value)
           && value.ValueKind == JsonValueKind.String
           && value.GetString() == text;

    private static void AssertError(WsFrame frame, string code, string requestType)
    {
        Assert.Equal(MessageTypes.Error, frame.Type);
        Assert.Equal(code, frame.GetString("code"));
        Assert.Equal(requestType, frame.GetString("requestType"));
        Assert.False(string.IsNullOrWhiteSpace(frame.GetString("message")), "error.message must not be empty");
    }
}
