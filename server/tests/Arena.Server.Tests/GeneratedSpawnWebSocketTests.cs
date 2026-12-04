using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

public sealed class GeneratedSpawnWebSocketTests
{
    [Theory]
    [InlineData("DM")]
    [InlineData("TDM")]
    [InlineData("CTF")]
    [InlineData("CP")]
    public async Task EmbeddedMapSpawnsAreBroadcastIdenticallyToBothClients(string mode)
    {
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(35));
        var ct = timeout.Token;
        var sockets = new List<WebSocket>();
        try
        {
            using var http = factory.CreateClient();
            var firstAuth = await TestApi.RegisterAsync(http, TestApi.NewUsername("gsfirst"), ct: ct);
            var secondAuth = await TestApi.RegisterAsync(http, TestApi.NewUsername("gssecond"), ct: ct);
            var first = await Connect(factory, firstAuth.AccessToken, ct);
            var second = await Connect(factory, secondAuth.AccessToken, ct);
            sockets.AddRange([first, second]);
            await WsTest.SendAsync(first, MessageTypes.BattleCreate, new {
                mapId = "garadoki_summer", mode, maxPlayers = 4, autoBalance = false,
            }, ct);
            var created = await WsTest.ReceiveTypeAsync(first, MessageTypes.BattleCreated, ct);
            var battleId = created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
            await WsTest.SendAsync(first, MessageTypes.BattleJoin, new { battleId, team = "red" }, ct);
            await WsTest.ReceiveTypeAsync(first, MessageTypes.BattleJoined, ct);
            await WsTest.SendAsync(second, MessageTypes.BattleJoin, new { battleId, team = "blue" }, ct);
            await WsTest.ReceiveTypeAsync(second, MessageTypes.BattleJoined, ct);
            await WsTest.SendAsync(first, MessageTypes.BattleReady, new { }, ct);
            await WsTest.SendAsync(second, MessageTypes.BattleReady, new { }, ct);
            var firstPrepare = await WsTest.ReceiveTypeAsync(first, MessageTypes.BattleSpawnPrepare, ct);
            var secondPrepare = await WsTest.ReceiveTypeAsync(second, MessageTypes.BattleSpawnPrepare, ct);
            var a = await ReceiveSpawns(first, ct);
            var b = await ReceiveSpawns(second, ct);
            foreach (var player in new[] { firstAuth.Player.Id, secondAuth.Player.Id })
            {
                Assert.Equal(a[player].Position, b[player].Position);
                Assert.Equal(a[player].Yaw, b[player].Yaw);
                Assert.Equal(a[player].Incarnation, b[player].Incarnation);
            }
            Assert.Equal(firstPrepare.Payload.GetProperty("position").GetRawText(), JsonSerializer.Serialize(a[firstAuth.Player.Id].Position, ArenaJson.Options));
            Assert.Equal(secondPrepare.Payload.GetProperty("position").GetRawText(), JsonSerializer.Serialize(a[secondAuth.Player.Id].Position, ArenaJson.Options));
            // DM chooses independently from a shared list; two phantom tanks may legally
            // receive the same point. This test verifies catalog membership and replication.
            var map = new SpawnPointCatalog().Find("garadoki_summer")!;
            var battleMode = Enum.Parse<BattleMode>(mode);
            Assert.Contains(SpawnPointCatalog.Candidates(map, battleMode, battleMode == BattleMode.DM ? null : Team.Red),
                p => p.Position == a[firstAuth.Player.Id].Position && p.Yaw == a[firstAuth.Player.Id].Yaw);
            Assert.Contains(SpawnPointCatalog.Candidates(map, battleMode, battleMode == BattleMode.DM ? null : Team.Blue),
                p => p.Position == a[secondAuth.Player.Id].Position && p.Yaw == a[secondAuth.Player.Id].Yaw);
        }
        finally
        {
            foreach (var socket in sockets) await WsTest.CloseQuietlyAsync(socket);
        }
    }

    private static async Task<WebSocket> Connect(ArenaWebApplicationFactory factory, string token, CancellationToken ct)
    {
        var client = factory.Server.CreateWebSocketClient();
        client.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + token;
        var socket = await client.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), ct);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, ct);
        return socket;
    }

    private static async Task<Dictionary<string, BattleRespawnedPayload>> ReceiveSpawns(WebSocket socket, CancellationToken ct)
    {
        var result = new Dictionary<string, BattleRespawnedPayload>();
        while (result.Count < 2)
        {
            var frame = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleRespawned, ct);
            var state = frame.Payload.Deserialize<BattleRespawnedPayload>(ArenaJson.Options)!;
            result.Add(state.PlayerId, state);
        }
        return result;
    }
}
