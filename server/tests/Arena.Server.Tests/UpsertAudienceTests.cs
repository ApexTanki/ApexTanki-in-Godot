using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts.Auth;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Perf pass S2 (research perf.md S2 / §3.5-B): <c>battle.upserted</c> goes to the players who sit in no battle (the lobby,
/// the reference's BATTLESELECT audience, BattlefieldPlayerController.java:373-385) and to the battle's own members — no
/// longer to the players of every other battle — and a player who leaves a battle is handed the whole list
/// (<c>battles.snapshot</c>) after <c>battle.left</c>, so the lobby they return to shows what they were not told meanwhile.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class UpsertAudienceTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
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
    public async Task AKillsRoster_ReachesTheLobbyAndTheBattle_ButNotThePlayersOfAnotherBattle()
    {
        var combat = factory.Services.GetRequiredService<CombatService>();
        var lobby = await Connect("upl");
        var inA = await Connect("upa");
        var inB = await Connect("upb");
        var battleA = await Create(inA.Socket, "TDM");
        await Join(inA.Socket, battleA, "red");
        var battleB = await Create(inB.Socket, "TDM");
        await Join(inB.Socket, battleB, "red");
        await combat.SpawnActiveForTestsAsync(battleB, inB.Auth.Player.Id, Ct);

        await WsTest.SendAsync(inB.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);

        // The lobby and the battle's own member get the roster with the death.
        await WsTest.ReceiveUntilAsync(lobby.Socket, f => IsRosterWithDeaths(f, battleB, inB.Auth.Player.Id, 1), Ct);
        await WsTest.ReceiveUntilAsync(inB.Socket, f => IsRosterWithDeaths(f, battleB, inB.Auth.Player.Id, 1), Ct);

        // The player of battle A gets none of battle B's rosters — not the create, not the join, not the kill. The fan-out
        // that reached the lobby had queued its frame for every recipient already, so a pong answered after it is behind
        // any such frame.
        await WsTest.SendAsync(inA.Socket, MessageTypes.Ping, new { }, Ct);
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(inA.Socket, Ct);
            Assert.False(frame.Type == MessageTypes.BattleUpserted && BattleId(frame) == battleB,
                "a player of another battle was sent battle B's roster");
            if (frame.Type == MessageTypes.Pong) break;
        }

        await Leave(inA.Socket);
        await Leave(inB.Socket);
    }

    [Fact]
    public async Task ALeaver_GetsTheBattleListAfterBattleLeft_WithWhatChangedWhileTheyWereAway()
    {
        var combat = factory.Services.GetRequiredService<CombatService>();
        var inA = await Connect("upsa");
        var inB = await Connect("upsb");
        var battleA = await Create(inA.Socket, "TDM");
        await Join(inA.Socket, battleA, "red");
        var battleB = await Create(inB.Socket, "TDM");
        await Join(inB.Socket, battleB, "blue");
        await combat.SpawnActiveForTestsAsync(battleA, inA.Auth.Player.Id, Ct);

        // A change in battle A while B's player sits in B: they are not told.
        await WsTest.SendAsync(inA.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveUntilAsync(inA.Socket, f => IsRosterWithDeaths(f, battleA, inA.Auth.Player.Id, 1), Ct);

        await WsTest.SendAsync(inB.Socket, MessageTypes.BattleLeave, new { }, Ct);
        var left = await WsTest.ReceiveUntilAsync(inB.Socket, f => f.Type == MessageTypes.BattleLeft, Ct);
        Assert.Equal(battleB, left.GetString("battleId"));

        // After battle.left: the list, with battle A as it is now and battle B without the leaver.
        var afterLeft = new List<WsFrame>();
        WsFrame snapshot;
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(inB.Socket, Ct);
            if (frame.Type == MessageTypes.BattlesSnapshot)
            {
                snapshot = frame;
                break;
            }

            afterLeft.Add(frame);
        }

        Assert.DoesNotContain(afterLeft, f => f.Type == MessageTypes.BattleUpserted && BattleId(f) == battleA);
        var battles = snapshot.Payload.GetProperty("battles").EnumerateArray().ToArray();
        var rowA = battles.Single(b => b.GetProperty("id").GetString() == battleA);
        var shooter = rowA.GetProperty("red").EnumerateArray().Single(p => p.GetProperty("id").GetString() == inA.Auth.Player.Id);
        Assert.Equal(1, shooter.GetProperty("deaths").GetInt32());
        var rowB = battles.Single(b => b.GetProperty("id").GetString() == battleB);
        Assert.Equal(0, rowB.GetProperty("red").GetArrayLength());
        Assert.Equal(0, rowB.GetProperty("blue").GetArrayLength());

        // Back in the lobby, battle A's next change reaches them again.
        await combat.SpawnActiveForTestsAsync(battleA, inA.Auth.Player.Id, Ct);
        await WsTest.SendAsync(inA.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveUntilAsync(inB.Socket, f => IsRosterWithDeaths(f, battleA, inA.Auth.Player.Id, 2), Ct);

        await Leave(inA.Socket);
    }

    /// <summary>
    /// Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): a spectator is "in" the watched battle for this audience rule — it
    /// gets that battle's rosters and, like a seated player, none of another battle's.
    /// </summary>
    [Fact]
    public async Task ASpectator_GetsTheWatchedBattlesUpserts_AndNoOtherBattles()
    {
        var combat = factory.Services.GetRequiredService<CombatService>();
        var inA = await Connect("upsp_a");
        var inB = await Connect("upsp_b");
        var admin = await Connect("upsp_s");
        Assert.NotNull(await factory.Services.GetRequiredService<Arena.Server.Persistence.PlayerRepository>()
            .SetRoleAsync(admin.Auth.Player.Username, Arena.Server.Players.PlayerRoles.Admin, Ct));
        var battleA = await Create(inA.Socket, "TDM");
        await Join(inA.Socket, battleA, "red");
        var battleB = await Create(inB.Socket, "TDM");
        await Join(inB.Socket, battleB, "red");
        await combat.SpawnActiveForTestsAsync(battleA, inA.Auth.Player.Id, Ct);
        await combat.SpawnActiveForTestsAsync(battleB, inB.Auth.Player.Id, Ct);

        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleSpectate, new { battleId = battleA }, Ct);
        await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleCombatStates, Ct);

        // A change in the other battle: the lobby gets it, the spectator of A does not.
        await WsTest.SendAsync(inB.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveUntilAsync(inB.Socket, f => IsRosterWithDeaths(f, battleB, inB.Auth.Player.Id, 1), Ct);
        await WsTest.SendAsync(admin.Socket, MessageTypes.Ping, new { }, Ct);
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(admin.Socket, Ct);
            Assert.False(frame.Type == MessageTypes.BattleUpserted && BattleId(frame) == battleB,
                "a spectator of another battle was sent battle B's roster");
            if (frame.Type == MessageTypes.Pong) break;
        }

        // A change in the watched battle reaches the spectator.
        await WsTest.SendAsync(inA.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveUntilAsync(admin.Socket, f => IsRosterWithDeaths(f, battleA, inA.Auth.Player.Id, 1), Ct);

        await Leave(admin.Socket);
        await Leave(inA.Socket);
        await Leave(inB.Socket);
    }

    private static string? BattleId(WsFrame frame)
        => frame.Payload.TryGetProperty("battle", out var battle) && battle.ValueKind == JsonValueKind.Object
            ? battle.GetProperty("id").GetString()
            : null;

    private static bool IsRosterWithDeaths(WsFrame frame, string battleId, string playerId, int deaths)
    {
        if (frame.Type != MessageTypes.BattleUpserted || BattleId(frame) != battleId) return false;
        var battle = frame.Payload.GetProperty("battle");
        return battle.GetProperty("red").EnumerateArray().Concat(battle.GetProperty("blue").EnumerateArray())
            .Any(p => p.GetProperty("id").GetString() == playerId
                && p.TryGetProperty("deaths", out var value) && value.GetInt32() == deaths);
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

    private async Task Leave(WebSocket socket)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattlesSnapshot, Ct);
    }
}
