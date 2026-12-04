using System.Text.Json;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The striker's two messages over the real hub (docs/PROTOCOL.md <c>battle.lock</c> → <c>battle.lock.changed</c>, the rocket
/// fields of <c>battle.shot</c> / <c>battle.shot.fired</c> and <c>battle.hit</c>; docs/STRIKER_SPEC.md section 6): the laser's
/// lock is relayed to the whole battle on a change only, a refusal is silent, a malformed frame is answered, and a rocket's
/// explosion spends the rocket the shot carried exactly once. The salvo's timing needs seconds of real clock and is the
/// combat layer's tests (<see cref="StrikerCombatTests"/>), on a fake one.
/// <para>
/// "Nothing arrived" is asserted with the ping barrier of <see cref="MultiplayerRelayTests"/>: the sender is drained first,
/// which settles its own receive loop, and then the watcher.
/// </para>
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class StrikerRelayTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly BattleTestKit _kit = new(factory);

    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    // ── battle.lock ──────────────────────────────────────────────────────────────

    [Fact]
    public async Task Lock_IsRelayedToEveryMember_SenderIncluded_OnAChangeOnly()
    {
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        await DrainAsync(watcher);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock(watcher.Id), Ct);

        var changed = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleLockChanged, Ct);
        Assert.Equal(shooter.Id, changed.GetString("playerId"));
        Assert.Equal("striker", changed.GetString("turretId"));
        Assert.Equal(watcher.Id, changed.GetString("targetId"));
        Assert.Equal(3, changed.Payload.EnumerateObject().Count());
        // The shooter hears its own lock too (every combat relay goes to the whole battle); its client skips its own id.
        var echo = await WsTest.ReceiveTypeAsync(shooter.Socket, MessageTypes.BattleLockChanged, Ct);
        Assert.Equal(watcher.Id, echo.GetString("targetId"));

        // The same lock again changes nothing and is not relayed: a repeated message is not an amplifier.
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock(watcher.Id), Ct);
        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(watcher);
        Assert.DoesNotContain(sender.Concat(seen), f => f.Type is MessageTypes.BattleLockChanged or MessageTypes.Error);

        // Letting go is a change: relayed with no target.
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock(null), Ct);
        var released = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleLockChanged, Ct);
        Assert.Equal(shooter.Id, released.GetString("playerId"));
        Assert.True(!released.Payload.TryGetProperty("targetId", out var target) || target.ValueKind == JsonValueKind.Null);
    }

    /// <summary>
    /// The striker M0's lock range, 2018 wiki "Range (m)" (400 on M0, 456.47 / 489.41 / 522.35 on M1-M3; the profile's
    /// striker.range_m). The test's striker is a stock M0.
    /// </summary>
    private const double StrikerM0LockRangeM = 400.0;

    /// <summary>
    /// How far past (or inside) the reach the tests put the target, so the verdict is the range and not the slack the check
    /// allows: it takes both hulls' bounding radii (about 3 m each) off the distance, and the tanks stand still.
    /// </summary>
    private const double ReachMarginM = 25.0;

    [Fact]
    public async Task Lock_OnATankBeyondTheLasersReach_IsRefusedSilently()
    {
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        await _kit.PoseAsync(shooter, new Vector3Dto(0, 0, 0));
        await _kit.PoseAsync(watcher, new Vector3Dto(0, 0, -(StrikerM0LockRangeM + ReachMarginM)));
        // The poses are the server's own: each socket is drained so both frames are handled before the lock is.
        await DrainAsync(shooter);
        await DrainAsync(watcher);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock(watcher.Id), Ct);

        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(watcher);
        Assert.DoesNotContain(sender.Concat(seen), f => f.Type is MessageTypes.BattleLockChanged or MessageTypes.Error);
    }

    [Fact]
    public async Task Lock_OnATankJustInsideTheLasersReach_IsRelayed()
    {
        // The other side of the refusal above: the same two tanks, the target now ReachMarginM inside the 400 m of the M0 laser.
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        await _kit.PoseAsync(shooter, new Vector3Dto(0, 0, 0));
        await _kit.PoseAsync(watcher, new Vector3Dto(0, 0, -(StrikerM0LockRangeM - ReachMarginM)));
        await DrainAsync(shooter);
        await DrainAsync(watcher);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock(watcher.Id), Ct);

        var changed = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleLockChanged, Ct);
        Assert.Equal(shooter.Id, changed.GetString("playerId"));
        Assert.Equal(watcher.Id, changed.GetString("targetId"));
    }

    [Fact]
    public async Task Lock_OnATeamMate_AStranger_OrNamingAnotherTurret_IsRefusedSilently()
    {
        var shooter = await _kit.ConnectAsync("lockS");
        await EquipStrikerAsync(shooter);
        var mate = await _kit.ConnectAsync("lockM");
        var enemy = await _kit.ConnectAsync("lockE");
        var battleId = await _kit.CreateAsync(shooter, "TDM");
        // Red 2 : blue 1, inside the teams' balance (red 2 : blue 0 is not).
        await _kit.JoinAsync(shooter, battleId, "red");
        await _kit.JoinAsync(enemy, battleId, "blue");
        await _kit.JoinAsync(mate, battleId, "red");
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, mate);
        await DrainAsync(mate);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock(mate.Id), Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock("nobody-here"), Ct);
        // The equipped turret is the striker: a lock that names another one is a wrong turret, a combat refusal.
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, new { turretId = "smoky", modification = 0, targetId = mate.Id }, Ct);

        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(mate);
        Assert.DoesNotContain(sender.Concat(seen), f => f.Type is MessageTypes.BattleLockChanged or MessageTypes.Error);
    }

    [Theory]
    [InlineData("no turret")]
    [InlineData("negative modification")]
    [InlineData("an empty target id")]
    public async Task Lock_Malformed_IsAnsweredWithInvalidPayload_AndNotRelayed(string what)
    {
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        await DrainAsync(watcher);
        object body = what switch
        {
            "no turret" => new { modification = 0, targetId = watcher.Id },
            "negative modification" => new { turretId = "striker", modification = -1, targetId = watcher.Id },
            _ => new { turretId = "striker", modification = 0, targetId = "" },
        };

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, body, Ct);

        var error = await WsTest.ReceiveTypeAsync(shooter.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleLock, error.GetString("requestType"));
        await DrainAsync(shooter);
        Assert.DoesNotContain(await DrainAsync(watcher), f => f.Type == MessageTypes.BattleLockChanged);
    }

    [Fact]
    public async Task Lock_FromAPlayerInNoBattle_IsNotInBattle()
    {
        var lobby = await _kit.ConnectAsync("lockLobby");

        await WsTest.SendAsync(lobby.Socket, MessageTypes.BattleLock, new { turretId = "striker", modification = 0, targetId = "someone" }, Ct);

        var error = await WsTest.ReceiveTypeAsync(lobby.Socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.NotInBattle, error.GetString("code"));
        Assert.Equal(MessageTypes.BattleLock, error.GetString("requestType"));
    }

    [Fact]
    public async Task Lock_InTheRoundsFinishWindow_IsDroppedSilently()
    {
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        Assert.True(_kit.Service<WebSocketHub>().Rounds.RequestFinish(battleId));
        await DrainAsync(watcher);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleLock, Lock(watcher.Id), Ct);

        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(watcher);
        Assert.DoesNotContain(sender.Concat(seen), f => f.Type is MessageTypes.BattleLockChanged or MessageTypes.Error);
    }

    // ── the rocket's id on battle.shot, battle.shot.fired and battle.hit ─────────

    [Fact]
    public async Task ATapsRocketId_IsRelayedWithItsShot_AndNoTargetOrSalvoIndex()
    {
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        await DrainAsync(watcher);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, Shot(rocketId: 31), Ct);

        var fired = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleShotFired, Ct);
        Assert.Equal(shooter.Id, fired.GetString("playerId"));
        Assert.Equal("striker", fired.GetString("turretId"));
        Assert.Equal(31, fired.Payload.GetProperty("rocketId").GetInt32());
        Assert.False(fired.Payload.TryGetProperty("targetId", out var target) && target.ValueKind != JsonValueKind.Null);
        Assert.False(fired.Payload.TryGetProperty("salvoIndex", out var index) && index.ValueKind != JsonValueKind.Null);
    }

    [Fact]
    public async Task ARocketWithoutAnId_OrANonPositiveOne_IsInvalidPayload_AndNotRelayed()
    {
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        await DrainAsync(watcher);

        // No id: the combat layer calls it malformed, and a malformed frame is answered like in every other handler; a
        // negative id is refused before the combat layer. Neither reaches the other members.
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, Shot(rocketId: null), Ct);
        var missing = await WsTest.ReceiveTypeAsync(shooter.Socket, MessageTypes.Error, Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, Shot(rocketId: -4), Ct);
        var negative = await WsTest.ReceiveTypeAsync(shooter.Socket, MessageTypes.Error, Ct);

        foreach (var error in new[] { missing, negative })
        {
            Assert.Equal(ErrorCodes.InvalidPayload, error.GetString("code"));
            Assert.Equal(MessageTypes.BattleShot, error.GetString("requestType"));
        }

        await DrainAsync(shooter);
        Assert.DoesNotContain(await DrainAsync(watcher), f => f.Type == MessageTypes.BattleShotFired);
    }

    [Fact]
    public async Task AnExplosion_SpendsItsRocketOnce_AndTheSecondReportDealsNothing()
    {
        var (shooter, watcher, battleId) = await StrikerAndWatcherAsync();
        await _kit.SpawnAsync(battleId, shooter);
        await _kit.SpawnAsync(battleId, watcher);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleShot, Shot(rocketId: 41), Ct);
        await DrainAsync(shooter);
        await DrainAsync(watcher);

        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleHit, Hit(41, watcher.Id), Ct);
        var damaged = await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleDamaged, Ct);
        Assert.Equal(watcher.Id, damaged.GetString("playerId"));
        Assert.Equal(shooter.Id, damaged.GetString("sourcePlayerId"));
        Assert.True(damaged.Payload.GetProperty("damage").GetDouble() > 0.0);

        // The same rocket again, and a rocket that never flew: refused as too soon, which is logged and not answered. Both
        // sockets are drained first: the shooter heard the first explosion's damage too.
        await DrainAsync(shooter);
        await DrainAsync(watcher);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleHit, Hit(41, watcher.Id), Ct);
        await WsTest.SendAsync(shooter.Socket, MessageTypes.BattleHit, Hit(42, watcher.Id), Ct);
        var sender = await DrainAsync(shooter);
        var seen = await DrainAsync(watcher);
        Assert.DoesNotContain(sender.Concat(seen), f => f.Type is MessageTypes.BattleDamaged or MessageTypes.Error);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>
    /// A striker M0 shooter (bought and equipped over the real REST garage BEFORE the join, which is when the loadout is
    /// read) and a watcher, in one TDM battle on opposite teams.
    /// </summary>
    private async Task<(TestPlayer Shooter, TestPlayer Watcher, string BattleId)> StrikerAndWatcherAsync()
    {
        var shooter = await _kit.ConnectAsync("strikerS");
        await EquipStrikerAsync(shooter);
        var watcher = await _kit.ConnectAsync("strikerW");
        var battleId = await _kit.CreateAsync(shooter, "TDM");
        await _kit.JoinAsync(shooter, battleId, "red");
        await _kit.JoinAsync(watcher, battleId, "blue");
        return (shooter, watcher, battleId);
    }

    /// <summary>
    /// The account first given the top rank and a fortune in the database (as <c>RailgunChargeRelayTests</c> does), so no
    /// price or rank gate is what these tests are about.
    /// </summary>
    private async Task EquipStrikerAsync(TestPlayer player)
    {
        var players = _kit.Service<PlayerRepository>();
        Assert.True(await players.UpdateProgressAsync(
            player.Id, Progression.ThresholdForRank(Progression.RankIds[^1]), 5_000_000, Progression.StartingStars, Ct));
        foreach (var path in new[] { "/api/garage/buy", "/api/garage/equip" })
        {
            using var response = await _kit.PostAsync(player, path, new GarageItemRequest("striker"));
            Assert.True(response.IsSuccessStatusCode, $"{path} striker -> {(int)response.StatusCode}");
        }
    }

    private static object Lock(string? targetId) => new { turretId = "striker", modification = 0, targetId };

    private static object Shot(int? rocketId) => new
    {
        turretId = "striker",
        modification = 0,
        muzzle = 0,
        origin = new Vector3Dto(0, 1, 0),
        direction = new Vector3Dto(0, 0, -1),
        clientTimeMs = 1,
        rocketId,
    };

    private static object Hit(int rocketId, string victimId) => new
    {
        turretId = "striker",
        modification = 0,
        rocketId,
        targets = new[] { new { playerId = victimId, point = new Vector3Dto(0, 1, -20), distance = 3.0, pierceIndex = 0 } },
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
}
