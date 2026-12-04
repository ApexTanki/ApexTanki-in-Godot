using System.Net;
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
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// BATTLE_SPEC.md §8 end to end, through the real hub on the shared test server: <c>battle.create</c> carries every
/// setting and the battle publishes them; the hub reads the creator's and the joiner's rank from the account (the Recruit
/// ban, the "creator fits the range" rule and <c>rank_out_of_range</c>); and the "No-supplies" battle refuses the supply
/// endpoint. The shared server allows Recruits to create (<see cref="ArenaWebApplicationFactory.AllowRecruitCreate"/>);
/// the ban itself runs on a private server with the option off.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class BattleSettingsWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private const string UseSupplyPath = "/api/garage/supplies/use";

    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly List<WebSocket> _sockets = [];

    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets)
        {
            await WsTest.CloseQuietlyAsync(socket);
        }

        _timeout.Dispose();
    }

    [Fact]
    public async Task Create_CarriesEverySetting_AndTheBattlePublishesThem()
    {
        var (socket, _) = await Connect(factory, "bsall");

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new
        {
            mapId = TestMaps.Default, mode = "TDM", maxPlayers = 6, theme = "AUTUMN", night = false, name = "Settings",
            timeLimitSeconds = 1800, scoreLimit = 25, minRank = 1, maxRank = 12, autoBalance = false, friendlyFire = true,
            privateBattle = true, proBattle = true, bonuses = true, equipmentChange = true,
            format = "XP_BP", goldDropZones = false, protection = true, dominationMode = true,
            alterations = true, // a field of the removed turret alterations: an older client may still send it, and it is ignored
            microUpgrades = true, // a field of the removed micro-upgrades: an older client may still send it, and it is ignored
            smoke = true, // a field of the removed smoke grenade (2026-10-15): a release 1.0.6b client still sends it, and it is ignored
        }, Ct);
        var created = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
        var battle = created.Payload.GetProperty("battle");

        Assert.Equal(6, battle.GetProperty("maxPlayers").GetInt32());
        Assert.Equal(1800, battle.GetProperty("timeLimitSeconds").GetInt32());
        Assert.Equal(25, battle.GetProperty("scoreLimit").GetInt32());
        Assert.Equal(1, battle.GetProperty("minRank").GetInt32());
        Assert.Equal(12, battle.GetProperty("maxRank").GetInt32());
        Assert.False(battle.GetProperty("autoBalance").GetBoolean());
        Assert.True(battle.GetProperty("friendlyFire").GetBoolean());
        Assert.True(battle.GetProperty("privateBattle").GetBoolean());
        Assert.True(battle.GetProperty("proBattle").GetBoolean());
        Assert.True(battle.GetProperty("bonuses").GetBoolean());
        // XP/BP forces it off whatever was asked (LobbyManager.java:608-610).
        Assert.False(battle.GetProperty("equipmentChange").GetBoolean());
        // The removed alterations switch is neither read nor published any more.
        Assert.False(battle.TryGetProperty("alterations", out _));
        // So is the removed micro-upgrades switch.
        Assert.False(battle.TryGetProperty("microUpgrades", out _));
        Assert.Equal("XP_BP", battle.GetProperty("format").GetString());
        // The removed smoke switch is neither read nor published any more.
        Assert.False(battle.TryGetProperty("smoke", out _));
        // Map settings (2026-09-24): TDM keeps what it offers (Goldboxes and Protection) and forces the CTF-only domination off.
        Assert.False(battle.GetProperty("goldDropZones").GetBoolean());
        Assert.True(battle.GetProperty("protection").GetBoolean());
        Assert.False(battle.GetProperty("dominationMode").GetBoolean());
    }

    [Fact]
    public async Task Create_TheMapSettingsOfEachMode_ArePublishedAsSent()
    {
        var (socket, _) = await Connect(factory, "bsmap");

        // CTF: domination mode (stored only) is kept; Bonus boxes Off with Supplies On — the two are independent.
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new
        {
            mapId = TestMaps.Default, mode = "CTF", maxPlayers = 4, proBattle = false, bonuses = false, goldDropZones = true,
            protection = false, dominationMode = true, autoBalance = true, friendlyFire = true,
        }, Ct);
        var ctf = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        Assert.False(ctf.GetProperty("proBattle").GetBoolean());
        Assert.False(ctf.GetProperty("bonuses").GetBoolean());
        Assert.True(ctf.GetProperty("goldDropZones").GetBoolean());
        Assert.False(ctf.GetProperty("protection").GetBoolean());
        Assert.True(ctf.GetProperty("dominationMode").GetBoolean());
        Assert.True(ctf.GetProperty("autoBalance").GetBoolean());
        Assert.True(ctf.GetProperty("friendlyFire").GetBoolean());

        // DM: the team options and domination mode are forced off.
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new
        {
            mapId = TestMaps.Default, mode = "DM", maxPlayers = 4, dominationMode = true, autoBalance = true,
            friendlyFire = true, goldDropZones = false,
        }, Ct);
        var dm = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        Assert.False(dm.GetProperty("dominationMode").GetBoolean());
        Assert.False(dm.GetProperty("autoBalance").GetBoolean());
        Assert.False(dm.GetProperty("friendlyFire").GetBoolean());
        Assert.False(dm.GetProperty("goldDropZones").GetBoolean());
        Assert.True(dm.GetProperty("bonuses").GetBoolean()); // not named, not PRO: the legacy default
    }

    /// <summary>
    /// The create form's Bonus boxes and Features groups (owner request of 2026-10-10), end to end: the battle publishes the
    /// crate kinds it lets drop and the two feature flags, a request with no kinds ticked has no bonus boxes, and a
    /// request without any of the fields gets all four kinds and every feature.
    /// </summary>
    [Fact]
    public async Task Create_PublishesTheBonusKindsAndTheFeatures()
    {
        var (socket, _) = await Connect(factory, "bskind");

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new
        {
            mapId = TestMaps.Default, mode = "TDM", maxPlayers = 4, bonuses = true, bonusKinds = new[] { "nitro", "health", "bogus" },
            flashbang = false, overdrive = false,
        }, Ct);
        var some = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        Assert.True(some.GetProperty("bonuses").GetBoolean());
        Assert.Equal(["health", "nitro"], some.GetProperty("bonusKinds").EnumerateArray().Select(kind => kind.GetString()).ToArray());
        Assert.False(some.GetProperty("flashbang").GetBoolean());
        Assert.False(some.GetProperty("overdrive").GetBoolean());

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new
        {
            mapId = TestMaps.Default, mode = "DM", maxPlayers = 4, bonuses = true, bonusKinds = Array.Empty<string>(),
        }, Ct);
        var none = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        Assert.False(none.GetProperty("bonuses").GetBoolean());
        Assert.Equal(0, none.GetProperty("bonusKinds").GetArrayLength());

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new { mapId = TestMaps.Default, mode = "CTF", maxPlayers = 4 }, Ct);
        var plain = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        Assert.True(plain.GetProperty("bonuses").GetBoolean());
        Assert.Equal(["health", "double_armor", "double_damage", "nitro"],
            plain.GetProperty("bonusKinds").EnumerateArray().Select(kind => kind.GetString()).ToArray());
        Assert.True(plain.GetProperty("flashbang").GetBoolean());
        Assert.True(plain.GetProperty("overdrive").GetBoolean());
    }

    /// <summary>
    /// The smoke grenade was removed on 2026-10-15 (docs/PROTOCOL.md "Removed 2026-10-15"), but release 1.0.6b clients are
    /// still live: their create form sends <c>smoke</c> in every <c>battle.create</c>. The unknown field is ignored, the
    /// battle is created with every other setting as sent, and it publishes no <c>smoke</c> of its own - for every mode
    /// and for both values.
    /// </summary>
    [Theory]
    [InlineData("DM", true)]
    [InlineData("DM", false)]
    [InlineData("TDM", true)]
    [InlineData("CP", false)]
    [InlineData("CTF", true)]
    public async Task Create_ARequestCarryingTheRemovedSmokeField_StillCreatesTheBattle(string mode, bool smoke)
    {
        var (socket, _) = await Connect(factory, "bssmkc");

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new
        {
            mapId = TestMaps.Default, mode, maxPlayers = 6, name = "Old client", goldDropZones = false, smoke,
        }, Ct);
        var created = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
        var battle = created.Payload.GetProperty("battle");

        Assert.Equal(mode, battle.GetProperty("mode").GetString());
        Assert.Equal(6, battle.GetProperty("maxPlayers").GetInt32());
        Assert.Equal("Old client", battle.GetProperty("name").GetString());
        Assert.False(battle.GetProperty("goldDropZones").GetBoolean());
        Assert.False(battle.TryGetProperty("smoke", out _));
    }

    /// <summary>
    /// A 1.0.6b client in a battle still throws its grenade with <c>battle.smoke</c>. The type is gone, so it is answered
    /// like every other type the server does not know - <c>error</c> with <c>unknown_type</c> and the type echoed as
    /// <c>requestType</c> - and nothing else happens: nothing is broadcast to the battle, the connection stays open and
    /// the next message is handled.
    /// </summary>
    [Fact]
    public async Task BattleSmoke_IsAnUnknownType_AndTheConnectionStaysUsable()
    {
        await using var kit = new BattleTestKit(factory);
        var player = await kit.ConnectAsync("bssmku");
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode = "DM", maxPlayers = 4 }, kit.Ct);
        var battleId = (await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleCreated, kit.Ct))
            .Payload.GetProperty("battle").GetProperty("id").GetString()!;
        await kit.JoinAsync(player, battleId, "red");
        await kit.SpawnAsync(battleId, player);

        await WsTest.SendAsync(player.Socket, "battle.smoke", new
        {
            throwId = 7,
            origin = new { x = 1.0, y = 2.0, z = 3.0 },
            velocity = new { x = 0.0, y = 0.0, z = -13.7 },
            rest = new { x = 1.0, y = 2.0, z = -24.0 },
            flightMs = 3200,
        }, kit.Ct);
        var refused = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, kit.Ct);
        Assert.Equal(ErrorCodes.UnknownType, refused.GetString("code"));
        Assert.Equal("battle.smoke", refused.GetString("requestType"));

        // Still connected and still served: a ping is answered, and no smoke frame went out in between.
        await WsTest.SendAsync(player.Socket, MessageTypes.Ping, new { }, kit.Ct);
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(player.Socket, kit.Ct);
            Assert.False(frame.Type.StartsWith("battle.smoke", StringComparison.Ordinal), frame.Type);
            if (frame.Type == MessageTypes.Pong)
            {
                break;
            }
        }
    }

    /// <summary>
    /// The Infection mode, the Competitive party with its matchmaking and Bomb Defusal were removed on 2026-10-17 (docs/PROTOCOL.md
    /// "WebSocket"). A client that still sends one of their requests gets the answer of every unknown type - <c>error</c> with
    /// <c>unknown_type</c> and the type echoed as <c>requestType</c> - and stays connected.
    /// </summary>
    [Theory]
    [InlineData("infection.join")]
    [InlineData("party.get")]
    [InlineData("party.find")]
    [InlineData("bd.queue.leave")]
    [InlineData("bd.voice")]
    public async Task ARequestOfARemovedMode_IsAnUnknownType_AndTheConnectionStaysUsable(string type)
    {
        var (socket, _) = await Connect(factory, "bsgone");

        await WsTest.SendAsync(socket, type, new { }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.UnknownType, refused.GetString("code"));
        Assert.Equal(type, refused.GetString("requestType"));

        await WsTest.SendAsync(socket, MessageTypes.Ping, new { }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.Pong, Ct);
    }

    /// <summary>
    /// The removed modes are no battle modes any more: a <c>battle.create</c> naming one is <c>invalid_mode</c>. The creator is
    /// past Recruit, so the answer is the mode's and not the Recruit ban's whatever <c>Battles:AllowRecruitCreate</c> says.
    /// </summary>
    [Theory]
    [InlineData("BOMB")]
    [InlineData("INFECTION")]
    public async Task Create_WithARemovedMode_IsInvalidMode(string mode)
    {
        var (socket, auth) = await Connect(factory, "bsgonem");
        await SetTotalXpAsync(auth, 3_700); // rank 5

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new { mapId = TestMaps.Default, mode, maxPlayers = 10 }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidMode, refused.GetString("code"));
        Assert.Equal(MessageTypes.BattleCreate, refused.GetString("requestType"));
    }

    [Fact]
    public async Task Create_WithARangeAboveTheCreator_IsRefused_AndARaisedAccountMayCreateIt()
    {
        var (socket, auth) = await Connect(factory, "bsrange");

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode = "DM", maxPlayers = 4, minRank = 5, maxRank = 9 }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidRankRange, refused.GetString("code"));
        Assert.Equal(MessageTypes.BattleCreate, refused.GetString("requestType"));

        // 3 700 total XP is rank index 5 (Progression.Thresholds); the hub reads the rank fresh on every create.
        await SetTotalXpAsync(auth, 3_700);
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode = "DM", maxPlayers = 4, minRank = 5, maxRank = 9 }, Ct);
        var created = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
        Assert.Equal(5, created.Payload.GetProperty("battle").GetProperty("minRank").GetInt32());
    }

    [Fact]
    public async Task Join_OutsideTheRankRange_IsRefusedWithRankOutOfRange()
    {
        var (host, hostAuth) = await Connect(factory, "bshost");
        await SetTotalXpAsync(hostAuth, 3_700); // rank 5
        await WsTest.SendAsync(host, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode = "DM", maxPlayers = 4, minRank = 3, maxRank = 9 }, Ct);
        var battleId = (await WsTest.ReceiveTypeAsync(host, MessageTypes.BattleCreated, Ct))
            .Payload.GetProperty("battle").GetProperty("id").GetString();

        var (recruit, _) = await Connect(factory, "bsrecr");
        await WsTest.SendAsync(recruit, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(recruit, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.RankOutOfRange, refused.GetString("code"));

        await WsTest.SendAsync(host, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        await WsTest.ReceiveTypeAsync(host, MessageTypes.BattleJoined, Ct);
    }

    [Fact]
    public async Task ANoSuppliesBattle_RefusesTheSupplyEndpoint_WithoutConsumingAnything()
    {
        var (socket, auth) = await Connect(factory, "bspro");
        await SetTotalXpAsync(auth, 1_500); // supplies rebuild: nitro is a Corporal's supply (inventory.json:48, rang_m0 4)
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, "/api/garage/supplies/buy", auth.AccessToken, new BuySupplyRequest("nitro", 2)))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate,
            new { mapId = TestMaps.Default, mode = "DM", maxPlayers = 4, proBattle = true }, Ct);
        var battleId = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct))
            .Payload.GetProperty("battle").GetProperty("id").GetString();
        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);

        using var response = await PostAsync(client, UseSupplyPath, auth.AccessToken, new GarageItemRequest("nitro"));
        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        var error = await TestApi.ReadErrorAsync(response, Ct);
        Assert.Equal(ErrorCodes.SuppliesDisabled, error.Error.Code);

        // Nothing was consumed. (Supplies rebuild: a supply is only used inside a battle now — outside one the endpoint is
        // 409 not_in_battle, docs/SUPPLIES_SPEC.md §2.7 — so the garage state is what tells.)
        await WsTest.SendAsync(socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleLeft, Ct);
        using var me = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        me.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var state = await client.SendAsync(me, Ct);
        var garage = await state.Content.ReadFromJsonAsync<GarageStateDto>(ArenaJson.Options, Ct);
        Assert.Equal(2, garage!.Supplies["nitro"]);
    }

    [Fact]
    public async Task ARecruit_CannotCreate_OnAServerThatKeepsTheReferenceBan()
    {
        await using var strict = new ArenaWebApplicationFactory { AllowRecruitCreate = false };
        var (socket, auth) = await Connect(strict, "bsban");

        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new { mapId = TestMaps.Default, mode = "DM", maxPlayers = 4 }, Ct);
        var refused = await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.CreateRankTooLow, refused.GetString("code"));

        // A Private (100 XP, rank index 2) may.
        var players = strict.Services.GetRequiredService<PlayerRepository>();
        Assert.True(await players.UpdateProgressAsync(auth.Player.Id, 100, auth.Player.Crystals, auth.Player.Stars, Ct));
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new { mapId = TestMaps.Default, mode = "DM", maxPlayers = 4 }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private async Task<(WebSocket Socket, AuthResponse Auth)> Connect(ArenaWebApplicationFactory server, string prefix)
    {
        using var client = server.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        var ws = server.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(server.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return (socket, auth);
    }

    private async Task SetTotalXpAsync(AuthResponse auth, int totalXp)
    {
        var players = factory.Services.GetRequiredService<PlayerRepository>();
        Assert.True(await players.UpdateProgressAsync(auth.Player.Id, totalXp, auth.Player.Crystals, auth.Player.Stars, Ct));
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
}
