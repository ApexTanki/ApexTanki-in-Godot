using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Persistence;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

public sealed class ObjectiveProductionRegistrationTests
{
    [Fact]
    public async Task RealStartup_CreatesAndJoinsEveryAdvertisedObjectiveMode_WithLoadedGeometry()
    {
        await using var host = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        using var client = host.CreateClient();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(120));
        var ct = timeout.Token;
        var objectives = host.Services.GetRequiredService<ObjectiveService>();
        // Every advertised mode the map XML can play: a capture-the-flag entry needs both flags, a control-point entry a keypoint.
        var cases = host.Services.GetRequiredService<MapCatalog>().All
            .SelectMany(map => map.Modes.Where(mode => mode is BattleMode.CTF or BattleMode.CP && objectives.Supports(map.Id, mode))
                .Select(mode => (map.Id, Mode: mode.ToString()))).ToArray();
        // Garadoki (summer and winter) plays both capture the flag and control points: at least four cases.
        Assert.True(cases.Length >= 4, $"only {cases.Length} objective cases");
        foreach (var (mapId, mode) in cases)
        {
            var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername("realmap"), ct: ct);
            // A map may have a rank floor, and the battle's range must contain its creator: make the account a Legend.
            await host.Services.GetRequiredService<PlayerRepository>().AddXpAsync(auth.Player.Id, int.MaxValue, ct);
            var wsClient = host.Server.CreateWebSocketClient();
            wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
            using var socket = await wsClient.ConnectAsync(new Uri(host.Server.BaseAddress, "/ws"), ct);
            try
            {
                await WsTest.ReceiveWelcomeSequenceAsync(socket, ct);
                await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new { mapId, mode, maxPlayers = 2 }, ct);
                var created = await WsTest.ReceiveUntilAsync(socket,
                    frame => frame.Type is MessageTypes.BattleCreated or MessageTypes.Error, ct);
                Assert.True(created.Type == MessageTypes.BattleCreated,
                    $"Production startup rejected {mapId}/{mode}: {created.Payload}");
                var id = created.Payload.GetProperty("battle").GetProperty("id").GetString();
                await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId = id, team = "red" }, ct);
                var joined = await WsTest.ReceiveUntilAsync(socket,
                    frame => frame.Type is MessageTypes.BattleJoined or MessageTypes.Error, ct);
                Assert.Equal(MessageTypes.BattleJoined, joined.Type);
                var state = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleObjectives, ct);
                Assert.Equal(id, state.GetString("battleId"));
                Assert.Equal(mode, state.GetString("mode"));
                var geometry = state.Payload.GetProperty(mode == "CTF" ? "flags" : "points");
                Assert.True(geometry.GetArrayLength() > 0, $"Missing {mode} geometry for {mapId}.");
            }
            finally { await WsTest.CloseQuietlyAsync(socket); }
        }
    }
}
