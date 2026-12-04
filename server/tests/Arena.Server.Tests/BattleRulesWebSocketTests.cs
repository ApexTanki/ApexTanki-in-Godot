using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Persistence;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The garage's skins through the real hub (docs/GARAGE_2017_2019_SPEC.md §4.5, §6.7.4, §6.8): the join reads the garage and the
/// roster publishes the mounted skin, and a skin mounted while the player is in the battle is not an equipment change
/// (<c>battle.garage.close</c> answers "unchanged", no self-destruct): it reaches the tank, <c>battle.respawned.loadout</c> and
/// the roster at its next spawn.
/// The combat-layer half of the same rules: <see cref="BattleRulesCombatTests"/>.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class BattleRulesWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(45));
    private readonly List<WebSocket> _sockets = [];

    private CancellationToken Ct => _timeout.Token;

    private CombatService Combat => factory.Services.GetRequiredService<CombatService>();

    private BattleService Battles => factory.Services.GetRequiredService<BattleService>();

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets)
        {
            await WsTest.CloseQuietlyAsync(socket);
        }

        _timeout.Dispose();
    }

    /// <summary>
    /// Skins through the real hub (docs/GARAGE_2017_2019_SPEC.md §4.5, §6.7.4, §6.8): the join publishes the mounted skin; a skin
    /// mounted from the in-battle garage is not an equipment change — <c>battle.garage.close</c> answers "unchanged", the tank
    /// stays on the field in its old look — and the next spawn, its <c>battle.respawned.loadout</c> and the roster carry the new
    /// one (ASSUMPTION A-SK-4).
    /// </summary>
    [Fact]
    public async Task Skins_AreOnTheRosterAtTheJoin_AndASkinMountedDuringTheBattleAppliesAtTheNextSpawn()
    {
        var (socket, auth) = await Connect("skin");
        var garage = factory.Services.GetRequiredService<Arena.Server.Garage.GarageService>();
        await GiveSkinsAsync(auth.Player.Id, "smoky_xt", "hunter_xt");
        Assert.True((await garage.MountSkinAsync(auth.Player.Id, "smoky", "smoky_xt", Ct)).IsSuccess);

        var battleId = await CreateAndJoin(socket);

        // The five stock values and the one skin; the hull wears none, so its key is omitted (§6.2).
        var joined = RosterLoadout(battleId, auth.Player.Id);
        Assert.Equal("smoky_xt", joined.GetProperty("turretSkinId").GetString());
        Assert.False(joined.TryGetProperty("hullSkinId", out _));
        Assert.Equal(6, joined.EnumerateObject().Count());
        await Combat.SpawnActiveForTestsAsync(battleId, auth.Player.Id, Ct);

        // In the battle: the hull gets its skin, the turret goes back to "Standard settings".
        Assert.True((await garage.MountSkinAsync(auth.Player.Id, "hunter", "hunter_xt", Ct)).IsSuccess);
        Assert.True((await garage.MountSkinAsync(auth.Player.Id, "smoky", null, Ct)).IsSuccess);

        await WsTest.SendAsync(socket, MessageTypes.BattleGarageClose, new { seq = 1 }, Ct);
        var closed = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleGarageClosed, Ct);
        Assert.False(closed.Payload.GetProperty("changed").GetBoolean());
        Assert.Equal(TankLifeState.Active, Combat.LifeStateOf(battleId, auth.Player.Id));
        Assert.Equal("smoky_xt", Combat.TryGetLoadout(auth.Player.Id, battleId)!.TurretSkinId);
        Assert.Null(Combat.TryGetLoadout(auth.Player.Id, battleId)!.HullSkinId);

        // The next spawn — 3 000 + 4 000 ms after the death — wears the garage's look.
        Assert.NotNull(Combat.SelfDestruct(auth.Player.Id));
        var respawned = await WsTest.ReceiveUntilAsync(socket, f => f.Type == MessageTypes.BattleRespawned
            && f.GetString("playerId") == auth.Player.Id, Ct);
        var loadout = respawned.Payload.GetProperty("loadout");
        Assert.Equal("hunter_xt", loadout.GetProperty("hullSkinId").GetString());
        Assert.False(loadout.TryGetProperty("turretSkinId", out _));
        Assert.Equal(1_500.0, respawned.Payload.GetProperty("maxHealth").GetDouble()); // a skin changes no number: hunter M0 1500

        // …and the roster row follows, for whoever joins later.
        var roster = await WsTest.ReceiveUntilAsync(socket, f => f.Type == MessageTypes.BattleUpserted
            && f.Payload.GetProperty("battle").GetProperty("id").GetString() == battleId
            && f.Payload.GetProperty("battle").GetProperty("red")[0].GetProperty("loadout").TryGetProperty("hullSkinId", out _), Ct);
        var row = roster.Payload.GetProperty("battle").GetProperty("red")[0].GetProperty("loadout");
        Assert.Equal("hunter_xt", row.GetProperty("hullSkinId").GetString());
        Assert.False(row.TryGetProperty("turretSkinId", out _));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>Gives skins straight into the shared database, as a container does.</summary>
    private async Task GiveSkinsAsync(string playerId, params string[] skinIds)
    {
        var repository = factory.Services.GetRequiredService<GarageRepository>();
        var outcome = await repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                foreach (var skinId in skinIds)
                {
                    Assert.True(Arena.Server.Garage.GarageCatalog.TryGetSkin(skinId, out var skin), skinId);
                    await tx.AddSkinAsync(skin.Id, skin.ItemId, ct);
                }

                return null;
            },
            Ct);
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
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

    /// <summary>Creates a deathmatch and joins it.</summary>
    private async Task<string> CreateAndJoin(WebSocket socket)
    {
        var request = new Dictionary<string, object> { ["mapId"] = TestMaps.Default, ["mode"] = "DM", ["maxPlayers"] = 8 };
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, request, Ct);
        var battle = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        var battleId = battle.GetProperty("id").GetString()!;
        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCombatStates, Ct);
        return battleId;
    }

    /// <summary>The roster row's <c>loadout</c> of <paramref name="playerId"/>, as the wire carries it.</summary>
    private JsonElement RosterLoadout(string battleId, string playerId)
    {
        var battle = Battles.TryGet(battleId);
        Assert.NotNull(battle);
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(battle, ArenaJson.Options));
        var row = document.RootElement.GetProperty("red").EnumerateArray().Single(p => p.GetProperty("id").GetString() == playerId);
        return row.GetProperty("loadout").Clone();
    }
}
