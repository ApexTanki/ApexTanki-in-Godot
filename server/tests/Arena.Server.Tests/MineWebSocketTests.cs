using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;
using static Arena.Server.Tests.Support.BattleTestKit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild over the real hub (docs/SUPPLIES_SPEC.md §1.7, §3.4, §3.6; docs/PROTOCOL.md "Mines"): the Mine supply
/// lays a mine at the owner's stored pose, it arms 2 000 ms later on the server's clock (the shared server's
/// <see cref="ArenaWebApplicationFactory.MineClock"/>), a valid touch explodes it — exploded → damaged → killed with
/// <c>turretId</c> "mine" — and every refusal goes to the sender alone; the owner's death, leave, equipment change,
/// disconnect, 4409 replacement, battle switch and team switch remove its mines, the finish clears them silently, a CTF base
/// keeps them away, and the owner reads its answer before the placed line.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class MineWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private static readonly Vector3Dto OwnerAt = new(20, 0, 20);
    private static readonly Vector3Dto VictimAt = new(20.5, 0, 20);
    private readonly BattleTestKit _kit = new(factory);
    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    [Fact]
    public async Task AMine_IsPlaced_Arms_AndATouchExplodesIt_DamagesAndKillsForItsOwner()
    {
        var (owner, victim, id) = await BattleAsync("TDM");
        var placed = await LayAsync(owner, id, [victim]);
        Assert.Equal(2_000, placed.ArmInMs);
        Assert.Equal(owner.Id, placed.OwnerId);
        Assert.Equal(new Vector3Dto(20, 1.485 / 2, 20), placed.Position); // the owner's body centre (hunter, the starter hull: 1.485 m tall)

        // Unarmed: too_soon, to the sender alone.
        await _kit.PoseAsync(victim, VictimAt);
        Assert.Equal(ErrorCodes.TooSoon, (await TouchAsync(victim, placed.MineId)).Code);

        factory.MineClock.Advance(TimeSpan.FromMilliseconds(MineService.ArmingDelayMs));
        Assert.Equal(placed.MineId, Read<BattleMineArmedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineArmed, Ct)).MineId);

        // The victim is worn down to 800 HP first, so the 800..1800 roll kills for sure (the starter hull is hunter M0 with
        // 1 500 HP, H/hunter.json:19). Through the test seam and not smoky hits: RSC's 50 % critical of × 2 (r2,
        // SmokyWeaponHandler.kt:44-53) let three random hits kill the victim before the mine armed.
        var combat = _kit.Service<CombatService>();
        combat.SetHealthForTests(id, victim.Id, MineService.DamageMin);

        await _kit.PoseAsync(victim, VictimAt);
        await WsTest.SendAsync(victim.Socket, MessageTypes.BattleMineTouch, new { mineId = placed.MineId }, Ct);
        var exploded = Read<BattleMineExplodedPayload>(await WsTest.ReceiveTypeAsync(owner.Socket, MessageTypes.BattleMineExploded, Ct));
        Assert.Equal((placed.MineId, owner.Id, victim.Id, 6_435.0), (exploded.MineId, exploded.OwnerId, exploded.PlayerId, exploded.Impulse));
        var damaged = await WsTest.ReceiveTypeAsync(owner.Socket, MessageTypes.BattleDamaged, Ct);
        Assert.Equal((victim.Id, owner.Id), (damaged.GetString("playerId"), damaged.GetString("sourcePlayerId")));
        Assert.Equal(0.0, damaged.Payload.GetProperty("impulse").GetDouble());
        var killed = await WsTest.ReceiveTypeAsync(owner.Socket, MessageTypes.BattleKilled, Ct);
        Assert.Equal((victim.Id, owner.Id, "mine"), (killed.GetString("victimId"), killed.GetString("killerId"), killed.GetString("turretId")));
        Assert.Equal(1, combat.GetCounters(owner.Id, id).Kills);
        Assert.Equal(0, _kit.Service<WebSocketHub>().Mines.CountOf(id));

        // The mine is gone: a second touch finds nothing.
        Assert.Equal(ErrorCodes.MineNotFound, (await TouchAsync(owner, placed.MineId)).Code);
    }

    [Fact]
    public async Task TheOwnersAndATeammatesTouch_AreRefusedUnknownTarget_AndBadTouchesAreErrors()
    {
        var (owner, victim, id) = await BattleAsync("TDM");
        var mate = await _kit.ConnectAsync("mine_mate");
        await _kit.JoinAsync(mate, id, "red");
        await _kit.SpawnAsync(id, mate);
        var placed = await LayAsync(owner, id, [victim]);
        factory.MineClock.Advance(TimeSpan.FromMilliseconds(MineService.ArmingDelayMs));
        await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineArmed, Ct);

        await _kit.PoseAsync(owner, VictimAt);
        Assert.Equal(ErrorCodes.UnknownTarget, (await TouchAsync(owner, placed.MineId)).Code);
        await _kit.PoseAsync(mate, VictimAt);
        Assert.Equal(ErrorCodes.UnknownTarget, (await TouchAsync(mate, placed.MineId)).Code);
        Assert.Equal(ErrorCodes.MineNotFound, (await TouchAsync(victim, "mine_999")).Code);
        await _kit.PoseAsync(victim, new Vector3Dto(80, 0, 80));
        Assert.Equal(ErrorCodes.TooFar, (await TouchAsync(victim, placed.MineId)).Code);

        await WsTest.SendAsync(victim.Socket, MessageTypes.BattleMineTouch, new { }, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, (await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.Error, Ct)).GetString("code"));
        var outside = await _kit.ConnectAsync("mine_out");
        await WsTest.SendAsync(outside.Socket, MessageTypes.BattleMineTouch, new { mineId = placed.MineId }, Ct);
        Assert.Equal(ErrorCodes.NotInBattle, (await WsTest.ReceiveTypeAsync(outside.Socket, MessageTypes.Error, Ct)).GetString("code"));
        Assert.Equal(1, _kit.Service<WebSocketHub>().Mines.CountOf(id));
    }

    [Fact]
    public async Task TheOwnersDeath_RemovesItsMines_AfterTheKillLine()
    {
        var (owner, victim, id) = await BattleAsync("DM");
        var placed = await LayAsync(owner, id, [victim]);

        await WsTest.SendAsync(owner.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        var first = await WsTest.ReceiveUntilAsync(victim.Socket, f => f.Type is MessageTypes.BattleKilled or MessageTypes.BattleMineRemoved, Ct);
        Assert.Equal(MessageTypes.BattleKilled, first.Type);
        var removed = Read<BattleMineRemovedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineRemoved, Ct));
        Assert.Equal((owner.Id, MineRemovedReasons.Death), (removed.OwnerId, removed.Reason));
        Assert.Equal([placed.MineId], removed.MineIds);
    }

    [Fact]
    public async Task TheOwnersLeave_RemovesItsMines()
    {
        var (owner, victim, id) = await BattleAsync("DM");
        var placed = await LayAsync(owner, id, [victim]);

        await WsTest.SendAsync(owner.Socket, MessageTypes.BattleLeave, new { }, Ct);
        var removed = Read<BattleMineRemovedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineRemoved, Ct));
        Assert.Equal((owner.Id, MineRemovedReasons.Leave, placed.MineId), (removed.OwnerId, removed.Reason, Assert.Single(removed.MineIds)));
    }

    // ── fix pass (supplies_fix_srv, review finding 6): every other removal path of the hub (design §7.1) ─────────────────

    /// <summary>
    /// An equipment change that takes the owner's tank off the field (<c>kPlayer → playerDied</c>, BattlefieldModel.java:283-296)
    /// removes its mines, after <c>battle.equipment.changed</c> (docs/SUPPLIES_SPEC.md §2.4 rule 7) — WebSocketHub.cs
    /// PublishEquipmentChangeAsync. The change comes from the server's own 3 000 ms garage countdown.
    /// </summary>
    [Fact]
    public async Task TheOwnersEquipmentChange_RemovesItsMines_AfterTheChangeLine()
    {
        var (owner, victim, id) = await BattleAsync("TDM");
        var placed = await LayAsync(owner, id, [victim]);
        foreach (var path in new[] { "/api/garage/buy", "/api/garage/equip" })
        {
            using var response = await _kit.PostAsync(owner, path, new Arena.Contracts.Garage.GarageItemRequest("railgun"));
            Assert.Equal(System.Net.HttpStatusCode.OK, response.StatusCode);
        }

        await WsTest.SendAsync(owner.Socket, MessageTypes.BattleGarageClose, new { seq = 1 }, Ct);
        Assert.True((await WsTest.ReceiveTypeAsync(owner.Socket, MessageTypes.BattleGarageClosed, Ct)).Payload.GetProperty("changed").GetBoolean());

        var first = await WsTest.ReceiveUntilAsync(victim.Socket, f => f.Type is MessageTypes.BattleEquipmentChanged or MessageTypes.BattleMineRemoved, Ct);
        Assert.Equal(MessageTypes.BattleEquipmentChanged, first.Type);
        var removed = Read<BattleMineRemovedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineRemoved, Ct));
        Assert.Equal((owner.Id, MineRemovedReasons.Equipment, placed.MineId), (removed.OwnerId, removed.Reason, Assert.Single(removed.MineIds)));
        Assert.Equal(0, _kit.Service<WebSocketHub>().Mines.CountOf(id));
    }

    /// <summary>A disconnect (DropSeat → <c>removeUser → playerDied</c>, BattlefieldModel.java:382-386) removes the owner's mines ("leave").</summary>
    [Fact]
    public async Task TheOwnersDisconnect_RemovesItsMines()
    {
        var (owner, victim, id) = await BattleAsync("DM");
        var placed = await LayAsync(owner, id, [victim]);

        await owner.Socket.CloseAsync(System.Net.WebSockets.WebSocketCloseStatus.NormalClosure, "bye", Ct);
        var removed = Read<BattleMineRemovedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineRemoved, Ct));
        Assert.Equal((owner.Id, MineRemovedReasons.Leave, placed.MineId), (removed.OwnerId, removed.Reason, Assert.Single(removed.MineIds)));
        Assert.Equal(0, _kit.Service<WebSocketHub>().Mines.CountOf(id));
    }

    /// <summary>
    /// A replaced connection (4409) gives up its seat (DropSeatOfReplaced, inside the new socket's welcome batch): the mines go
    /// ("leave"), published by the mines' clock.
    /// </summary>
    [Fact]
    public async Task TheOwnersReplacedConnection_RemovesItsMines()
    {
        var (owner, victim, id) = await BattleAsync("DM");
        var placed = await LayAsync(owner, id, [victim]);

        await _kit.ReconnectAsync(owner);
        Assert.Equal(4409, await WsTest.ReceiveCloseAsync(owner.Socket, Ct));
        var removed = Read<BattleMineRemovedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineRemoved, Ct));
        Assert.Equal((owner.Id, MineRemovedReasons.Leave, placed.MineId), (removed.OwnerId, removed.Reason, Assert.Single(removed.MineIds)));
        Assert.Equal(0, _kit.Service<WebSocketHub>().Mines.CountOf(id));
    }

    /// <summary>A join straight into another battle takes the owner's mines out of the one it left ("leave"), to its members.</summary>
    [Fact]
    public async Task TheOwnersSwitchToAnotherBattle_RemovesItsMinesFromTheOldOne()
    {
        var (owner, victim, id) = await BattleAsync("DM");
        var placed = await LayAsync(owner, id, [victim]);
        var host = await _kit.ConnectAsync("mine_sw_h");
        var other = await _kit.CreateAsync(host, "DM");

        await _kit.JoinAsync(owner, other, "red");
        var removed = Read<BattleMineRemovedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineRemoved, Ct));
        Assert.Equal((id, owner.Id, MineRemovedReasons.Leave, placed.MineId),
            (removed.BattleId, removed.OwnerId, removed.Reason, Assert.Single(removed.MineIds)));
        Assert.Equal(0, _kit.Service<WebSocketHub>().Mines.CountOf(id));
    }

    /// <summary>
    /// A team switch inside the battle removes the owner's mines ("team", ASSUMPTION A-mine-8 / design D34: laid for the old
    /// team, they would be the new team's own) and keeps the tank's life and effects.
    /// </summary>
    [Fact]
    public async Task TheOwnersTeamSwitch_RemovesItsMines_AndKeepsTheTanksLife()
    {
        var (owner, victim, id) = await BattleAsync("TDM");
        var placed = await LayAsync(owner, id, [victim]);

        await _kit.JoinAsync(owner, id, "blue");
        var removed = Read<BattleMineRemovedPayload>(await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleMineRemoved, Ct));
        Assert.Equal((owner.Id, MineRemovedReasons.Team, placed.MineId), (removed.OwnerId, removed.Reason, Assert.Single(removed.MineIds)));
        Assert.Equal(0, _kit.Service<WebSocketHub>().Mines.CountOf(id));
        Assert.Equal(TankLifeState.Active, _kit.Service<CombatService>().LifeStateOf(id, owner.Id));
    }

    /// <summary>
    /// Review finding 4 (docs/SUPPLIES_SPEC.md §2.4 rule 1): the owner reads its answer before the mine's placed line, however
    /// the 50 ms mines' clock falls — every frame up to the placed line is read, none skipped.
    /// </summary>
    [Fact]
    public async Task TheOwnerReadsItsAnswer_BeforeTheMinesPlacedLine()
    {
        var (owner, _, id) = await BattleAsync("DM");
        await _kit.PoseAsync(owner, OwnerAt);
        await WsTest.SendAsync(owner.Socket, MessageTypes.BattleSupplyUse, new { itemId = "mine", seq = 1 }, Ct);
        var frames = new List<WsFrame>();
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(owner.Socket, Ct);
            frames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleMinePlaced);

        var usedAt = frames.FindIndex(f => f.Type == MessageTypes.BattleSupplyUsed);
        Assert.True(usedAt >= 0 && usedAt < frames.Count - 1, string.Join(", ", frames.Select(f => f.Type)));
        Assert.Equal(id, Read<BattleMinePlacedPayload>(frame).BattleId);
    }

    [Fact]
    public async Task TheFinish_ClearsEveryMineSilently()
    {
        var (owner, victim, id) = await BattleAsync("DM");
        await LayAsync(owner, id, [victim]);
        Assert.True(_kit.Service<WebSocketHub>().Rounds.RequestFinish(id));
        await WsTest.ReceiveTypeAsync(victim.Socket, MessageTypes.BattleFinished, Ct);
        Assert.Equal(0, _kit.Service<WebSocketHub>().Mines.CountOf(id));

        var joiner = await _kit.ConnectAsync("mine_fin_j");
        Assert.DoesNotContain(await _kit.JoinAsync(joiner, id, "red"), f => f.Type == MessageTypes.BattleMineState);
    }

    [Fact]
    public async Task AMine_NearACtfBase_IsRefused_AndNothingIsSpent()
    {
        var (owner, _, id) = await BattleAsync("CTF");
        await _kit.PoseAsync(owner, new Vector3Dto(-100, 0, 1)); // the test map's red base is (-100, 0, 0)
        var refused = await _kit.UseAsync(owner, "mine", 1);
        Assert.Equal(new BattleSupplyRefusedPayload(id, "mine", 1, ErrorCodes.MineNearBase), Read<BattleSupplyRefusedPayload>(refused));
        Assert.Equal(1, (await _kit.GarageAsync(owner)).Supplies["mine"]);

        await _kit.PoseAsync(owner, OwnerAt);
        Assert.Equal(MessageTypes.BattleSupplyUsed, (await _kit.UseAsync(owner, "mine", 2)).Type);
    }

    [Fact]
    public async Task AMine_WithoutAFreshPose_IsRefusedStalePose()
    {
        var (owner, _, id) = await BattleAsync("DM");
        var refused = Read<BattleSupplyRefusedPayload>(await _kit.UseAsync(owner, "mine", 1));
        Assert.Equal((id, ErrorCodes.StalePose), (refused.BattleId, refused.Code));
        Assert.Equal(1, (await _kit.GarageAsync(owner)).Supplies["mine"]);
    }

    // ── helpers ─────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>A battle of <paramref name="mode"/> with an owner (red, one mine bought) and a victim (blue), both on the field.</summary>
    private async Task<(TestPlayer Owner, TestPlayer Victim, string BattleId)> BattleAsync(string mode)
    {
        var owner = await _kit.ConnectAsync("mine_o");
        var victim = await _kit.ConnectAsync("mine_v");
        await _kit.BuyAsync(owner, "mine", 1);
        var id = await _kit.CreateAsync(owner, mode);
        await _kit.JoinAsync(owner, id, "red");
        await _kit.JoinAsync(victim, id, "blue");
        await _kit.SpawnAsync(id, owner);
        await _kit.SpawnAsync(id, victim);
        return (owner, victim, id);
    }

    /// <summary>Lays the owner's mine at <see cref="OwnerAt"/>; returns the <c>battle.mine.placed</c> every watcher got.</summary>
    private async Task<BattleMinePlacedPayload> LayAsync(TestPlayer owner, string battleId, TestPlayer[] watchers)
    {
        await _kit.PoseAsync(owner, OwnerAt);
        var used = await _kit.UseAsync(owner, "mine", 1);
        Assert.Equal(MessageTypes.BattleSupplyUsed, used.Type);
        var payload = Read<BattleSupplyUsedPayload>(used);
        Assert.Equal((battleId, 0, 2_000), (payload.BattleId, payload.Count, payload.EffectMs));
        Assert.Equal(new SupplyCooldownDto("mine", 30_000, false), payload.Cooldowns[0]);
        var placed = Read<BattleMinePlacedPayload>(await WsTest.ReceiveTypeAsync(owner.Socket, MessageTypes.BattleMinePlaced, Ct));
        foreach (var watcher in watchers)
        {
            Assert.Equal(placed, Read<BattleMinePlacedPayload>(await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleMinePlaced, Ct)));
        }

        return placed;
    }

    private async Task<BattleMineRefusedPayload> TouchAsync(TestPlayer player, string mineId)
    {
        await WsTest.SendAsync(player.Socket, MessageTypes.BattleMineTouch, new { mineId }, Ct);
        return Read<BattleMineRefusedPayload>(await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleMineRefused, Ct));
    }
}
