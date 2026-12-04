using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The railgun's press edge over the real hub (docs/PROTOCOL.md <c>battle.charge</c> → <c>battle.charge.started</c>;
/// docs/WEAPONS_SPEC.md §2.13): the reference's <c>battle;start_fire</c> (client-main RailgunModel.as:288, :292-295),
/// relayed as <c>start_fire &lt;tankId&gt;</c> (BattlefieldModel.java:244-246) so every other client shows the charge on
/// that tank. Relayed to the whole battle ahead of the shot that follows it, rate-limited, and refused silently (a
/// combat refusal) or with an <c>error</c> (a malformed frame, no battle) by the same rules as <c>battle.shot</c>.
/// <para>
/// "Nothing arrived" is asserted with the ping barrier of <see cref="MultiplayerRelayTests"/>: the sender is drained first,
/// which settles its own receive loop, and then the watcher.
/// </para>
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class RailgunChargeRelayTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    /// <summary>The shooter's railgun is upgraded to this modification, so a charge naming another one is a wrong turret.</summary>
    private const int Modification = 2;

    private readonly BattleTestKit _kit = new(factory);

    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    [Fact]
    public async Task Charge_IsRelayedToEveryMember_SenderIncluded_AheadOfItsShot()
    {
        var (shooter, watcher, battleId) = await RailgunAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleCharge, Charge(), Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, Shot(), Ct);

        var seen = await CollectUntilAsync(watcher, f => f.Type == MessageTypes.BattleShotFired);
        var started = Assert.Single(seen, f => f.Type == MessageTypes.BattleChargeStarted);
        Assert.Equal(shooter.Id, started.GetString("playerId"));
        Assert.Equal("railgun", started.GetString("turretId"));
        Assert.Equal(Modification, started.Payload.GetProperty("modification").GetInt32());
        Assert.Equal(3, started.Payload.EnumerateObject().Count());

        // The shooter hears its own charge too (every combat relay goes to the whole battle); its client skips its own id.
        var echo = await WsTest.ReceiveTypeAsync(shooter.Socket, MessageTypes.BattleChargeStarted, Ct);
        Assert.Equal(shooter.Id, echo.GetString("playerId"));
        Assert.DoesNotContain(await DrainAsync(shooter), f => f.Type == MessageTypes.Error);
    }

    [Fact]
    public async Task Charges_BackToBack_AreRelayedOnce()
    {
        var (shooter, watcher, battleId) = await RailgunAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await DrainAsync(watcher);

        for (var i = 0; i < 5; i++)
        {
            await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleCharge, Charge(), Ct);
        }

        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(watcher);
        Assert.Single(seen, f => f.Type == MessageTypes.BattleChargeStarted);
        Assert.DoesNotContain(sender, f => f.Type == MessageTypes.Error); // a refused charge is only logged
    }

    [Theory]
    [InlineData("no turret")]
    [InlineData("negative modification")]
    [InlineData("a turret with no charge")]
    public async Task Charge_Malformed_IsAnsweredWithInvalidPayload_AndNotRelayed(string what)
    {
        var (shooter, watcher, battleId) = await RailgunAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await DrainAsync(watcher);
        object body = what switch
        {
            "no turret" => new { modification = Modification },
            "negative modification" => new { turretId = "railgun", modification = -1 },
            _ => new { turretId = "smoky", modification = 0 },
        };

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleCharge, body, Ct);

        var error = await WsTest.ReceiveTypeAsync(shooter.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleCharge, error.GetString("requestType"));
        await DrainAsync(shooter);
        Assert.DoesNotContain(await DrainAsync(watcher), f => f.Type == MessageTypes.BattleChargeStarted);
    }

    [Fact]
    public async Task Charge_FromAPlayerInNoBattle_IsNotInBattle()
    {
        var lobby = await _kit.ConnectAsync("chargeLobby");

        await WsTest.SendAsync(lobby.Socket, MessageTypes.BattleCharge, new { turretId = "railgun", modification = 0 }, Ct);

        var error = await WsTest.ReceiveTypeAsync(lobby.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.NotInBattle, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleCharge, error.GetString("requestType"));
    }

    [Fact]
    public async Task Charge_FromATankNotOnTheField_OrNamingAnotherModification_IsRefusedSilently()
    {
        var (shooter, watcher, battleId) = await RailgunAndWatcherAsync();
        await DrainAsync(watcher);

        // Joined but not spawned: the reference relays start_fire only for an "active" tank (BattlefieldPlayerController.java:184-186).
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleCharge, Charge(), Ct);
        // The barrier before the spawn: the server has handled that charge while the tank was still off the field.
        var joining = await DrainAsync(shooter);
        await _kit.SpawnAsync(battleId, shooter);
        // On the field, but the charge names railgun m3 while m2 is equipped: wrong_turret.
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleCharge, new { turretId = "railgun", modification = 3 }, Ct);

        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(watcher);
        Assert.DoesNotContain(joining.Concat(sender), f => f.Type is MessageTypes.Error or MessageTypes.BattleChargeStarted);
        Assert.DoesNotContain(seen, f => f.Type == MessageTypes.BattleChargeStarted);
    }

    [Fact]
    public async Task Charge_InTheRoundsFinishWindow_IsDroppedSilently()
    {
        var (shooter, watcher, battleId) = await RailgunAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        Assert.True(_kit.Service<WebSocketHub>().Rounds.RequestFinish(battleId));
        await DrainAsync(watcher);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleCharge, Charge(), Ct);

        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(watcher);
        Assert.DoesNotContain(sender, f => f.Type is MessageTypes.Error or MessageTypes.BattleChargeStarted);
        Assert.DoesNotContain(seen, f => f.Type == MessageTypes.BattleChargeStarted);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>
    /// A railgun m2 shooter (bought, upgraded and equipped over the real REST garage BEFORE the join, which is when the
    /// loadout is read) and a watcher, in one TDM battle on opposite teams.
    /// </summary>
    private async Task<(TestPlayer Shooter, TestPlayer Watcher, string BattleId)> RailgunAndWatcherAsync()
    {
        var shooter = await _kit.ConnectAsync("chargeS");
        await EquipRailgunAsync(shooter);
        var watcher = await _kit.ConnectAsync("chargeW");
        var battleId = await _kit.CreateAsync(shooter, "TDM");
        await _kit.JoinAsync(shooter, battleId, "red");
        await _kit.JoinAsync(watcher, battleId, "blue");
        return (shooter, watcher, battleId);
    }

    /// <summary>
    /// The account first given the top rank and a fortune in the database (as <c>MultiplayerRelayTests</c> does), so no
    /// price or rank gate is what these tests are about.
    /// </summary>
    private async Task EquipRailgunAsync(TestPlayer player)
    {
        var players = _kit.Service<PlayerRepository>();
        Assert.True(await players.UpdateProgressAsync(
            player.Id, Progression.ThresholdForRank(Progression.RankIds[^1]), 5_000_000, Progression.StartingStars, Ct));
        foreach (var path in new[] { "/api/garage/buy", "/api/garage/upgrade", "/api/garage/upgrade", "/api/garage/equip" })
        {
            using var response = await _kit.PostAsync(player, path, new GarageItemRequest("railgun"));
            Assert.True(response.IsSuccessStatusCode, $"{path} railgun -> {(int)response.StatusCode}");
        }
    }

    private static object Charge() => new { turretId = "railgun", modification = Modification };

    private static object Shot() => new
    {
        turretId = "railgun",
        modification = Modification,
        muzzle = 0,
        origin = new Vector3Dto(0, 1, 0),
        direction = new Vector3Dto(0, 0, -1),
        clientTimeMs = 1,
    };

    /// <summary>Sends <c>ping</c> and returns every frame that reached the socket before the <c>pong</c>.</summary>
    private async Task<List<WsFrame>> DrainAsync(TestPlayer player)
    {
        await WsTest.SendAsync(player.Socket, MessageTypes.Ping, new { }, Ct);
        var frames = new List<WsFrame>();
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(player.Socket, Ct);
            if (frame.Type == MessageTypes.Pong)
            {
                return frames;
            }

            frames.Add(frame);
        }
    }

    /// <summary>Every frame from now up to and including the first that satisfies <paramref name="last"/>.</summary>
    private async Task<List<WsFrame>> CollectUntilAsync(TestPlayer player, Func<WsFrame, bool> last)
    {
        var frames = new List<WsFrame>();
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(player.Socket, Ct);
            frames.Add(frame);
            if (last(frame))
            {
                return frames;
            }
        }
    }
}
