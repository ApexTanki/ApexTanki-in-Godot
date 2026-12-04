using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Chat;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The premium account over the real host (owner request of 2026-10-25, the RSC premium port): <c>/addprem</c> for admins only,
/// granting the NAMED player (RSC credited the admin); the push to the target (<c>profile.updated</c> with <c>premiumUntilUtc</c> and
/// <c>premiumWelcome</c>, then <c>garage.updated</c> with the paint); <c>POST /api/premium/welcome-seen</c>; the roster's
/// <c>premium</c> at the join and in the battle chat; ×2 battle crystals with <c>premiumBonus</c> in <c>battle.finished</c> — and
/// none once the premium has run out; and the expiry sweep's push (the paint gone, the default mounted). The server's clock is the
/// real one here, so an expired premium is written straight into <c>player_premium</c>.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class PremiumWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private const string WelcomeSeenPath = "/api/premium/welcome-seen";

    private readonly List<WebSocket> _sockets = [];
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(40));
    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets) await WsTest.CloseQuietlyAsync(socket);
        _timeout.Dispose();
    }

    // ── /addprem <player> <days> ─────────────────────────────────────────────────

    [Fact]
    public async Task AddPrem_IsUnknownForAPlayer_AndGivesNothing()
    {
        var player = await Connect("prmu_p");
        var target = await Connect("prmu_t");

        await Chat(player, "/addprem " + target.Auth.Player.Username + " 5");

        var reply = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal(ChatSystemCodes.UnknownCommand, reply.GetString("code"));
        Assert.False((await Me(target.Auth)).TryGetProperty("premiumUntilUtc", out _));
        Assert.DoesNotContain(PremiumService.PaintId, await OwnedItemsAsync(target.Auth));
    }

    [Fact]
    public async Task AddPrem_GrantsTheNamedPlayer_NotTheAdmin_AndPushesTheirProfileAndGarage()
    {
        var admin = await Connect("prma_a");
        await MakeAdmin(admin.Auth);
        var target = await Connect("prma_t");
        var before = DateTime.UtcNow;

        await Chat(admin, "/addprem " + target.Auth.Player.Username.ToUpperInvariant() + " 3");

        var done = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal(ChatSystemCodes.PremiumAdded, done.GetString("code"));
        Assert.Contains("3 day", done.GetString("text"), StringComparison.Ordinal);
        Assert.Contains(target.Auth.Player.Username, done.GetString("text"), StringComparison.OrdinalIgnoreCase);

        // The target hears profile.updated (premium running, the welcome owed), then garage.updated with the paint.
        var profile = (await WsTest.ReceiveTypeAsync(target.Socket, MessageTypes.ProfileUpdated, Ct)).Payload.GetProperty("player");
        var until = profile.GetProperty("premiumUntilUtc").GetDateTime().ToUniversalTime();
        Assert.InRange(until, before.AddDays(3).AddSeconds(-5), DateTime.UtcNow.AddDays(3).AddSeconds(5));
        Assert.Equal(PremiumWelcomeKinds.Welcome, profile.GetProperty("premiumWelcome").GetString());
        var garage = (await WsTest.ReceiveTypeAsync(target.Socket, MessageTypes.GarageUpdated, Ct)).Payload.GetProperty("garage");
        Assert.Contains(garage.GetProperty("items").EnumerateArray(), i => i.GetProperty("itemId").GetString() == PremiumService.PaintId);

        Assert.True((await Me(target.Auth)).TryGetProperty("premiumUntilUtc", out _));
        Assert.Contains(PremiumService.PaintId, await OwnedItemsAsync(target.Auth));
        // The admin got nothing.
        Assert.False((await Me(admin.Auth)).TryGetProperty("premiumUntilUtc", out _));
        Assert.DoesNotContain(PremiumService.PaintId, await OwnedItemsAsync(admin.Auth));

        // A second grant extends the first one.
        await Task.Delay(600, Ct); // the chat window is 500 ms
        await Chat(admin, "/addprem " + target.Auth.Player.Username + " 2");
        Assert.Equal(ChatSystemCodes.PremiumAdded, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
        var extended = (await WsTest.ReceiveTypeAsync(target.Socket, MessageTypes.ProfileUpdated, Ct)).Payload.GetProperty("player");
        Assert.Equal(until.AddDays(2), extended.GetProperty("premiumUntilUtc").GetDateTime().ToUniversalTime());
    }

    [Theory]
    [InlineData("/addprem", ChatSystemCodes.NotEnoughArguments)]
    [InlineData("/addprem someone", ChatSystemCodes.NotEnoughArguments)]
    [InlineData("/addprem someone abc", ChatSystemCodes.InvalidNumber)]
    [InlineData("/addprem someone 0", ChatSystemCodes.InvalidNumber)]
    [InlineData("/addprem someone -2", ChatSystemCodes.InvalidNumber)]
    [InlineData("/addprem someone 3651", ChatSystemCodes.InvalidNumber)]
    [InlineData("/addprem no_such_player_zz 3", ChatSystemCodes.PlayerNotFound)]
    public async Task AddPrem_WithBadArguments_AnswersOneSystemLine(string text, string code)
    {
        var admin = await Connect("prmb");
        await MakeAdmin(admin.Auth);

        await Chat(admin, text);

        Assert.Equal(code, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
    }

    // ── POST /api/premium/welcome-seen ───────────────────────────────────────────

    [Fact]
    public async Task WelcomeSeen_ClearsThePendingGreeting_AndAnswersTheProfile()
    {
        var player = await Connect("prmw");
        await Grant(player.Auth, 2);
        var me = await Me(player.Auth);
        Assert.Equal(PremiumWelcomeKinds.Welcome, me.GetProperty("premiumWelcome").GetString());

        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Post, WelcomeSeenPath);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", player.Auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var body = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
        var answered = body.RootElement.GetProperty("player");
        Assert.True(answered.TryGetProperty("premiumUntilUtc", out _));
        Assert.False(answered.TryGetProperty("premiumWelcome", out _));
        Assert.False((await Me(player.Auth)).TryGetProperty("premiumWelcome", out _));

        // Without a token: 401.
        using var anonymous = await client.PostAsync(WelcomeSeenPath, null, Ct);
        Assert.Equal(HttpStatusCode.Unauthorized, anonymous.StatusCode);
    }

    [Fact]
    public async Task AGreetingGrantedOffline_ArrivesInTheWelcomeOfTheNextLogin()
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername("prmo"), ct: Ct);
        await Grant(auth, 1);

        var session = await Open(auth);

        var welcome = session.Welcome.Single(f => f.Type == MessageTypes.Welcome).Payload.GetProperty("player");
        Assert.Equal(PremiumWelcomeKinds.Welcome, welcome.GetProperty("premiumWelcome").GetString());
        Assert.True(welcome.TryGetProperty("premiumUntilUtc", out _));
    }

    [Fact]
    public async Task AProfileWithoutPremium_HasNoPremiumKeys()
    {
        var player = await Connect("prmn");
        var welcome = player.Welcome.Single(f => f.Type == MessageTypes.Welcome).Payload.GetProperty("player");
        Assert.False(welcome.TryGetProperty("premiumUntilUtc", out _));
        Assert.False(welcome.TryGetProperty("premiumWelcome", out _));
        var me = await Me(player.Auth);
        Assert.False(me.TryGetProperty("premiumUntilUtc", out _));
        Assert.False(me.TryGetProperty("premiumWelcome", out _));
    }

    // ── the roster stamp and the battle chat ─────────────────────────────────────

    [Fact]
    public async Task TheJoin_StampsPremiumOnTheRosterRow_OnlyForAPremiumPlayer_AndTheBattleChatCarriesIt()
    {
        var premium = await Connect("prmj_p");
        await Grant(premium.Auth, 1);
        var plain = await Connect("prmj_n");
        var battleId = await Create(premium.Socket, "TDM");
        await Join(premium.Socket, battleId, "red");
        await Join(plain.Socket, battleId, "blue");

        var roster = await RosterAsync(plain.Socket, battleId, b => b.GetProperty("blue").GetArrayLength() == 1);
        var redRow = roster.GetProperty("red").EnumerateArray().Single();
        var blueRow = roster.GetProperty("blue").EnumerateArray().Single();
        Assert.True(redRow.GetProperty("premium").GetBoolean());
        Assert.False(blueRow.TryGetProperty("premium", out _));

        await WsTest.SendAsync(premium.Socket, MessageTypes.BattleChatSend, new { text = "hello from premium" }, Ct);
        var line = await WsTest.ReceiveTypeAsync(plain.Socket, MessageTypes.BattleChatMessage, Ct);
        Assert.True(line.Payload.GetProperty("premium").GetBoolean());
        await WsTest.SendAsync(plain.Socket, MessageTypes.BattleChatSend, new { text = "hello from plain" }, Ct);
        var plainLine = await WsTest.ReceiveUntilAsync(premium.Socket,
            f => f.Type == MessageTypes.BattleChatMessage && f.GetString("text") == "hello from plain", Ct);
        Assert.False(plainLine.Payload.TryGetProperty("premium", out _));
    }

    [Fact]
    public async Task AGrantInBattle_ReStampsTheRosterRow()
    {
        var admin = await Connect("prmr_a");
        await MakeAdmin(admin.Auth);
        var player = await Connect("prmr_p");
        var battleId = await Create(player.Socket, "TDM");
        await Join(player.Socket, battleId, "red");

        await Chat(admin, "/addprem " + player.Auth.Player.Username + " 1");

        var roster = await RosterAsync(player.Socket, battleId,
            b => b.GetProperty("red").EnumerateArray().Any(r => r.TryGetProperty("premium", out _)));
        Assert.True(roster.GetProperty("red").EnumerateArray().Single().GetProperty("premium").GetBoolean());
    }

    // ── ×2 battle crystals ───────────────────────────────────────────────────────

    [Fact]
    public async Task AFinish_PaysAPremiumPlayerDouble_WithThePremiumBonusInTheTable()
    {
        var hub = factory.Services.GetRequiredService<WebSocketHub>();
        var premium = await Connect("prmx_p");
        await Grant(premium.Auth, 1);
        var plain = await Connect("prmx_n");
        var battleId = await Create(premium.Socket, "TDM");
        await Join(premium.Socket, battleId, "red");
        await Join(plain.Socket, battleId, "blue");

        // 10 × 42 = 420 crystals of fund; 0 : 0 is a draw, so each team shares ceil(420 / 2) = 210.
        hub.Rounds.AddFund(battleId, 10.0);
        await WsTest.ReceiveUntilAsync(plain.Socket, f => f.Type == MessageTypes.BattleRoundState
            && f.Payload.GetProperty("fund").GetInt32() == 420, Ct);
        Assert.True(hub.Rounds.RequestFinish(battleId));

        var finished = await WsTest.ReceiveTypeAsync(plain.Socket, MessageTypes.BattleFinished, Ct);
        var rows = finished.Payload.GetProperty("players").EnumerateArray().ToDictionary(r => r.GetProperty("id").GetString()!);
        var premiumRow = rows[premium.Auth.Player.Id];
        Assert.Equal(420, premiumRow.GetProperty("reward").GetInt32());
        Assert.Equal(210, premiumRow.GetProperty("premiumBonus").GetInt32());
        Assert.True(premiumRow.GetProperty("premium").GetBoolean());
        var plainRow = rows[plain.Auth.Player.Id];
        Assert.Equal(210, plainRow.GetProperty("reward").GetInt32());
        Assert.False(plainRow.TryGetProperty("premium", out _));
        Assert.False(plainRow.TryGetProperty("premiumBonus", out _));

        var players = factory.Services.GetRequiredService<PlayerRepository>();
        Assert.Equal(premium.Auth.Player.Crystals + 420, (await players.GetByIdAsync(premium.Auth.Player.Id, Ct))!.Crystals);
        Assert.Equal(plain.Auth.Player.Crystals + 210, (await players.GetByIdAsync(plain.Auth.Player.Id, Ct))!.Crystals);
    }

    [Fact]
    public async Task AFinish_PaysNoBonus_OnceThePremiumHasRunOut()
    {
        var hub = factory.Services.GetRequiredService<WebSocketHub>();
        var lapsed = await Connect("prmy_l");
        await Grant(lapsed.Auth, 1);
        var other = await Connect("prmy_o");
        var battleId = await Create(lapsed.Socket, "TDM");
        await Join(lapsed.Socket, battleId, "red");
        await Join(other.Socket, battleId, "blue");
        // The premium runs out during the round: it is judged at the round's end.
        await SetUntilAsync(lapsed.Auth.Player.Id, DateTime.UtcNow.AddMinutes(-1));

        hub.Rounds.AddFund(battleId, 10.0);
        await WsTest.ReceiveUntilAsync(other.Socket, f => f.Type == MessageTypes.BattleRoundState
            && f.Payload.GetProperty("fund").GetInt32() == 420, Ct);
        Assert.True(hub.Rounds.RequestFinish(battleId));

        var finished = await WsTest.ReceiveTypeAsync(other.Socket, MessageTypes.BattleFinished, Ct);
        var row = finished.Payload.GetProperty("players").EnumerateArray().Single(r => r.GetProperty("id").GetString() == lapsed.Auth.Player.Id);
        Assert.Equal(210, row.GetProperty("reward").GetInt32());
        Assert.False(row.TryGetProperty("premium", out _));
        Assert.False(row.TryGetProperty("premiumBonus", out _));
    }

    // ── the expiry sweep ─────────────────────────────────────────────────────────

    [Fact]
    public async Task TheSweep_TakesThePaintBack_MountsTheDefault_AndPushesProfileAndGarage()
    {
        var player = await Connect("prms");
        await Grant(player.Auth, 1);
        await EquipAsync(player.Auth, PremiumService.PaintId);
        var battleId = await Create(player.Socket, "TDM");
        await Join(player.Socket, battleId, "red");
        await SetUntilAsync(player.Auth.Player.Id, DateTime.UtcNow.AddSeconds(-1));

        await factory.Services.GetRequiredService<PremiumExpiryService>().SweepAsync(Ct);

        var profile = (await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ProfileUpdated, Ct)).Payload.GetProperty("player");
        Assert.False(profile.TryGetProperty("premiumUntilUtc", out _));
        Assert.False(profile.TryGetProperty("premiumWelcome", out _));
        var garage = (await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.GarageUpdated, Ct)).Payload.GetProperty("garage");
        Assert.DoesNotContain(garage.GetProperty("items").EnumerateArray(), i => i.GetProperty("itemId").GetString() == PremiumService.PaintId);
        Assert.Equal(GarageRepository.DefaultPaintId, garage.GetProperty("equipped").GetProperty("paintId").GetString());
        // The roster row is re-stamped without premium (it had it from the join).
        var roster = await RosterAsync(player.Socket, battleId,
            b => !b.GetProperty("red").EnumerateArray().Single().TryGetProperty("premium", out _));
        Assert.Single(roster.GetProperty("red").EnumerateArray());

        Assert.DoesNotContain(PremiumService.PaintId, await OwnedItemsAsync(player.Auth));
        Assert.False((await Me(player.Auth)).TryGetProperty("premiumUntilUtc", out _));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private sealed record Session(WebSocket Socket, AuthResponse Auth, List<WsFrame> Welcome);

    private async Task<Session> Connect(string prefix)
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        return await Open(auth);
    }

    private async Task<Session> Open(AuthResponse auth)
    {
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new Session(socket, auth, welcome);
    }

    private Task Chat(Session session, string text) => WsTest.SendAsync(session.Socket, MessageTypes.ChatSend, new { text }, Ct);

    private async Task MakeAdmin(AuthResponse auth)
        => Assert.NotNull(await factory.Services.GetRequiredService<PlayerRepository>().SetRoleAsync(auth.Player.Username, PlayerRoles.Admin, Ct));

    private async Task Grant(AuthResponse auth, int days)
    {
        var granted = await factory.Services.GetRequiredService<PremiumService>().GrantDaysAsync(auth.Player.Id, days, Ct);
        Assert.True(granted.IsSuccess, granted.ErrorCode);
    }

    /// <summary>Writes the premium's end straight into the table (the host runs on the real clock).</summary>
    private async Task SetUntilAsync(string playerId, DateTime untilUtc)
    {
        var database = factory.Services.GetRequiredService<SqliteDatabase>();
        await using var connection = await database.OpenConnectionAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "UPDATE player_premium SET until_utc = @until WHERE player_id = @player;";
        command.Parameters.AddWithValue("@until", DateTime.SpecifyKind(untilUtc, DateTimeKind.Utc).ToString("O", CultureInfo.InvariantCulture));
        command.Parameters.AddWithValue("@player", playerId);
        Assert.Equal(1, await command.ExecuteNonQueryAsync(Ct));
    }

    private async Task<string> Create(WebSocket socket, string mode)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode, maxPlayers = 8, timeLimitSeconds = 600, scoreLimit = 25 }, Ct);
        var created = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
        return created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }

    private async Task Join(WebSocket socket, string battleId, string team)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);
    }

    /// <summary>The next <c>battle.upserted</c> of <paramref name="battleId"/> whose battle matches <paramref name="predicate"/>.</summary>
    private async Task<JsonElement> RosterAsync(WebSocket socket, string battleId, Func<JsonElement, bool> predicate)
    {
        var frame = await WsTest.ReceiveUntilAsync(socket, f => f.Type == MessageTypes.BattleUpserted
            && f.Payload.GetProperty("battle").GetProperty("id").GetString() == battleId
            && predicate(f.Payload.GetProperty("battle")), Ct);
        return frame.Payload.GetProperty("battle");
    }

    private async Task EquipAsync(AuthResponse auth, string itemId)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Post, "/api/garage/equip")
        {
            Content = new StringContent(JsonSerializer.Serialize(new { itemId }, ArenaJson.Options), System.Text.Encoding.UTF8, "application/json"),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    /// <summary>The raw JSON of <c>GET /api/players/me</c>.</summary>
    private async Task<JsonElement> Me(AuthResponse auth)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, TestApi.MePath);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
        return document.RootElement.Clone();
    }

    /// <summary>The item ids in <c>GET /api/garage/me</c> of this account.</summary>
    private async Task<string[]> OwnedItemsAsync(AuthResponse auth)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
        return [.. document.RootElement.GetProperty("items").EnumerateArray().Select(item => item.GetProperty("itemId").GetString()!)];
    }
}
