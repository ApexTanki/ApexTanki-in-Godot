using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests.Support;

/// <summary>One connected test player: the socket and the account behind it.</summary>
internal sealed record TestPlayer(WebSocket Socket, AuthResponse Auth)
{
    public string Id => Auth.Player.Id;
}

/// <summary>
/// Supplies rebuild: the helpers the supply, mine and crate WebSocket tests share against the shared test server (the same
/// steps ObjectiveWebSocketTests / GoldBoxWebSocketTests write out each): connect, create, join (up to the whole join
/// sequence), put a tank on the field, send poses, buy supplies (raising the account to the supply's rank first), read
/// payloads. Every socket it opens is closed by <see cref="DisposeAsync"/>.
/// </summary>
internal sealed class BattleTestKit(ArenaWebApplicationFactory factory) : IAsyncDisposable
{
    private readonly List<WebSocket> _sockets = [];
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(45));
    private int _poseSeq;

    public CancellationToken Ct => _timeout.Token;

    public ArenaWebApplicationFactory Factory => factory;

    public T Service<T>() where T : notnull => factory.Services.GetRequiredService<T>();

    public async Task<TestPlayer> ConnectAsync(string prefix)
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new TestPlayer(socket, auth);
    }

    /// <summary>
    /// A second socket for <paramref name="player"/>'s account and token (a relaunch, or a reconnect the server has not
    /// noticed the drop of): the server replaces the first one, which it closes with 4409.
    /// </summary>
    public async Task<TestPlayer> ReconnectAsync(TestPlayer player)
    {
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + player.Auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new TestPlayer(socket, player.Auth);
    }

    public async Task<string> CreateAsync(TestPlayer host, string mode, string mapId = TestMaps.Default, string format = "NONE",
        bool? proBattle = null, bool? bonuses = null, bool? equipmentChange = null)
    {
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleCreate,
            new { mapId, mode, maxPlayers = 8, format, proBattle, bonuses, equipmentChange }, Ct);
        var created = await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleCreated, Ct);
        return created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }

    /// <summary>Joins and returns every frame of the join sequence up to its last, <c>battle.combat.states</c>.</summary>
    public async Task<List<WsFrame>> JoinAsync(TestPlayer player, string battleId, string team)
    {
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        var frames = new List<WsFrame> { await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleJoined, Ct) };
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(player.Socket, Ct);
            frames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleCombatStates);
        return frames;
    }

    /// <summary>Puts the player's tank on the field as an active tank (the internal test seam).</summary>
    public Task SpawnAsync(string battleId, TestPlayer player)
        => Service<CombatService>().SpawnActiveForTestsAsync(battleId, player.Id, Ct);

    /// <summary>A resting pose whose origin (the hull's bottom) is <paramref name="at"/>.</summary>
    public Task PoseAsync(TestPlayer player, Vector3Dto at)
    {
        var seq = Interlocked.Increment(ref _poseSeq);
        return WsTest.SendAsync(player.Socket, MessageTypes.BattleTankState, new
        {
            seq, incarnation = 1, snap = true, sentMs = seq * 100,
            position = new { x = at.X, y = at.Y, z = at.Z }, rotation = new { x = 0, y = 0, z = 0, w = 1 },
            linearVelocity = new { x = 0, y = 0, z = 0 }, angularVelocity = new { x = 0, y = 0, z = 0 },
            turretYaw = 0, turretRate = 0, throttle = 0, steer = 0,
        }, Ct);
    }

    /// <summary>
    /// Buys <paramref name="quantity"/> of <paramref name="itemId"/> over REST, the account first raised to the supply's
    /// rank (inventory.json rang_m0) and given the crystals for it.
    /// </summary>
    public async Task BuyAsync(TestPlayer player, string itemId, int quantity)
    {
        Assert.True(Service<GarageCatalog>().TryGet(itemId, out var item));
        var players = Service<PlayerRepository>();
        var record = (await players.GetByIdAsync(player.Id, Ct))!;
        var xp = Math.Max(record.TotalXp, Progression.ThresholdForRank(item.MinRankId(0)));
        Assert.True(await players.UpdateProgressAsync(player.Id, xp, Math.Max(record.Crystals, 1_000_000), record.Stars, Ct));
        using var bought = await PostAsync(player, "/api/garage/supplies/buy", new BuySupplyRequest(itemId, quantity));
        Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
    }

    public async Task<GarageStateDto> GarageAsync(TestPlayer player)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", player.Auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        return (await response.Content.ReadFromJsonAsync<GarageStateDto>(ArenaJson.Options, Ct))!;
    }

    public async Task<HttpResponseMessage> PostAsync(TestPlayer player, string path, object body)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = JsonContent.Create(body, body.GetType(), options: ArenaJson.Options),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", player.Auth.AccessToken);
        return await client.SendAsync(request, Ct);
    }

    /// <summary>Sends <c>battle.supply.use</c> and returns the answer: <c>battle.supply.used</c> or <c>battle.supply.refused</c>.</summary>
    public async Task<WsFrame> UseAsync(TestPlayer player, string itemId, int seq)
    {
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleSupplyUse, new { itemId, seq }, Ct);
        return await WsTest.ReceiveUntilAsync(player.Socket,
            f => f.Type is MessageTypes.BattleSupplyUsed or MessageTypes.BattleSupplyRefused or MessageTypes.Error, Ct);
    }

    public static T Read<T>(WsFrame frame) => frame.Payload.Deserialize<T>(ArenaJson.Options)!;

    public async ValueTask DisposeAsync()
    {
        foreach (var socket in _sockets) await WsTest.CloseQuietlyAsync(socket);
        _timeout.Dispose();
    }
}
