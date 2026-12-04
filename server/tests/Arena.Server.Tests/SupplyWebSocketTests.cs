using System.Net;
using System.Net.Http.Json;
using Arena.Contracts;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;
using static Arena.Server.Tests.Support.BattleTestKit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild over the real hub (docs/SUPPLIES_SPEC.md §2; docs/PROTOCOL.md "Supplies"): <c>battle.supply.use</c>
/// answered to the sender alone (used / refused, never a toast), the effect to every member after the answer, the repair
/// kit's heal and its end, a death's kill line before its <c>ended</c>, the late joiner's snapshot order, the legacy REST
/// use whose broadcast leaves from the clock, and the PRO / finish-window / not-yet-on-the-field refusals.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class SupplyWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly BattleTestKit _kit = new(factory);
    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    [Fact]
    public async Task AUse_IsAnsweredToTheSenderAlone_AndItsEffectReachesEveryMemberAfterTheAnswer()
    {
        var red = await _kit.ConnectAsync("sup_r");
        var blue = await _kit.ConnectAsync("sup_b");
        await _kit.BuyAsync(red, "double_damage", 2);
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.JoinAsync(blue, id, "blue");
        await _kit.SpawnAsync(id, red);
        await _kit.SpawnAsync(id, blue);

        await WsTest.SendAsync(red.Socket, MessageTypes.BattleSupplyUse, new { itemId = "double_damage", seq = 7.0 }, Ct);
        var redFrames = new List<WsFrame>();
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(red.Socket, Ct);
            redFrames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleEffectStarted);

        var usedIndex = redFrames.FindIndex(f => f.Type == MessageTypes.BattleSupplyUsed);
        Assert.InRange(usedIndex, 0, redFrames.Count - 2); // the answer first, then the broadcast (InventoryController.java:122-125)
        var used = Read<BattleSupplyUsedPayload>(redFrames[usedIndex]);
        Assert.Equal((id, "double_damage", 7, 1, 45_000), (used.BattleId, used.ItemId, used.Seq, used.Count, used.EffectMs));
        Assert.Equal(new SupplyCooldownDto("double_damage", 60_000, false), Assert.Single(used.Cooldowns)); // nothing else held

        var started = Read<BattleEffectStartedPayload>(await WsTest.ReceiveUntilAsync(blue.Socket, f =>
        {
            Assert.NotEqual(MessageTypes.BattleSupplyUsed, f.Type); // the answer is the sender's alone
            return f.Type == MessageTypes.BattleEffectStarted;
        }, Ct));
        Assert.Equal(new BattleEffectStartedPayload(id, red.Id, EffectIds.DoubleDamage, 45_000, EffectSources.Supply), started);
        Assert.Equal(1, (await _kit.GarageAsync(red)).Supplies["double_damage"]);

        // A second use while the effect runs: refused to the sender with its seq, nothing spent.
        var refused = await _kit.UseAsync(red, "double_damage", 8);
        Assert.Equal(MessageTypes.BattleSupplyRefused, refused.Type);
        Assert.Equal(new BattleSupplyRefusedPayload(id, "double_damage", 8, ErrorCodes.TooSoon), Read<BattleSupplyRefusedPayload>(refused));
        Assert.Equal(1, (await _kit.GarageAsync(red)).Supplies["double_damage"]);
    }

    [Fact]
    public async Task MalformedUnknownAndOutsideUses_AreAnswered_ByTheHouseRule()
    {
        var player = await _kit.ConnectAsync("sup_m");

        var outside = await _kit.UseAsync(player, "nitro", 1);
        Assert.Equal((MessageTypes.Error, ErrorCodes.NotInBattle), (outside.Type, outside.GetString("code")));

        var id = await _kit.CreateAsync(player, "DM");
        await _kit.JoinAsync(player, id, "red");
        await _kit.SpawnAsync(id, player);

        await WsTest.SendAsync(player.Socket, MessageTypes.BattleSupplyUse, new { itemId = "nitro" }, Ct); // no seq
        var malformed = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.InvalidPayload, MessageTypes.BattleSupplyUse), (malformed.GetString("code"), malformed.GetString("requestType")));

        var unknown = await _kit.UseAsync(player, "smoky", 2);
        Assert.Equal(ErrorCodes.ItemNotFound, Read<BattleSupplyRefusedPayload>(unknown).Code);
        var none = await _kit.UseAsync(player, "nitro", 3);
        Assert.Equal(ErrorCodes.NoSupplies, Read<BattleSupplyRefusedPayload>(none).Code);
    }

    [Fact]
    public async Task TheRepairKit_IsSeenByEveryone_ItsHealOnlyByItsHealthAudience_AndItsEndGoesOutWhenItsHealStops()
    {
        var red = await _kit.ConnectAsync("sup_rk");
        var blue = await _kit.ConnectAsync("sup_rk_b");
        var mate = await _kit.ConnectAsync("sup_rk_m");
        await _kit.BuyAsync(red, "repair_kit", 1);
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.JoinAsync(blue, id, "blue");
        await _kit.JoinAsync(mate, id, "red");
        await _kit.SpawnAsync(id, red);
        await _kit.SpawnAsync(id, blue);
        var hit = await _kit.Service<CombatService>().ResolveHitAsync(new CombatHitRequest(id, blue.Id, "smoky", 0,
            [new CombatHitTarget(red.Id, new Vector3Dto(0, 0, 0), 1, 0, false)], null), Ct);
        Assert.Single(hit.Damaged);

        var used = Read<BattleSupplyUsedPayload>(await _kit.UseAsync(red, "repair_kit", 1));
        Assert.Equal(2_500, used.EffectMs);
        Assert.Equal(new SupplyCooldownDto("repair_kit", 30_000, false), used.Cooldowns[0]);

        // 140..220 missing: full after at most two heals; the next finds full health and the effect ends (HealthEffect.java:30-41).
        // (The first heal is due at the use itself, so the clock may carry it before or after the started line.)
        var blueFrames = new List<WsFrame>();
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(blue.Socket, Ct);
            blueFrames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleEffectEnded);

        var started = Read<BattleEffectStartedPayload>(blueFrames.Single(f => f.Type == MessageTypes.BattleEffectStarted));
        Assert.Equal((red.Id, EffectIds.RepairKit, 2_500), (started.PlayerId, started.Effect, started.DurationMs));
        Assert.Equal(new BattleEffectEndedPayload(id, red.Id, EffectIds.RepairKit, EffectEndReasons.Expired), Read<BattleEffectEndedPayload>(frame));
        // The heal itself goes to red's health audience (WC-5: the tank, the spectators, its team) — its teammate sees it, blue,
        // its enemy, does not.
        Assert.DoesNotContain(blueFrames, f => f.Type == MessageTypes.BattleHealed);
        var mateFrames = new List<WsFrame>();
        do
        {
            frame = await WsTest.ReceiveFrameAsync(mate.Socket, Ct);
            mateFrames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleEffectEnded);

        Assert.Contains(mateFrames, f => f.Type == MessageTypes.BattleHealed && f.GetString("playerId") == red.Id);
    }

    [Fact]
    public async Task ADeath_SendsTheKillLineFirst_ThenTheEffectsEnd()
    {
        var red = await _kit.ConnectAsync("sup_d");
        await _kit.BuyAsync(red, "nitro", 1);
        var id = await _kit.CreateAsync(red, "DM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.SpawnAsync(id, red);
        Assert.Equal(MessageTypes.BattleSupplyUsed, (await _kit.UseAsync(red, "nitro", 1)).Type);
        await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleEffectStarted, Ct);

        await WsTest.SendAsync(red.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        var next = await WsTest.ReceiveUntilAsync(red.Socket, f => f.Type is MessageTypes.BattleKilled or MessageTypes.BattleEffectEnded, Ct);
        Assert.Equal(MessageTypes.BattleKilled, next.Type);
        var ended = Read<BattleEffectEndedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleEffectEnded, Ct));
        Assert.Equal((EffectIds.Nitro, EffectEndReasons.Cleared), (ended.Effect, ended.Reason));

        var dead = await _kit.UseAsync(red, "nitro", 2);
        Assert.Equal(ErrorCodes.NotAlive, Read<BattleSupplyRefusedPayload>(dead).Code);
    }

    [Fact]
    public async Task ALateJoiner_GetsBonusesThenMinesThenEffectsThenCombatStates()
    {
        var red = await _kit.ConnectAsync("sup_j");
        await _kit.BuyAsync(red, "mine", 1);
        await _kit.BuyAsync(red, "double_armor", 1);
        var id = await _kit.CreateAsync(red, "DM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.SpawnAsync(id, red);
        _kit.Service<WebSocketHub>().Rounds.AddFund(id, 4.0); // a gold being announced
        await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleGoldAnnounced, Ct);
        await _kit.PoseAsync(red, new Vector3Dto(30, 0, 30)); // read by the same receive loop before the use
        // Armour first: a mine's dependent cooldowns would lock the armour slot (ServerInventoryModel.as:112), not the reverse.
        Assert.Equal(MessageTypes.BattleSupplyUsed, (await _kit.UseAsync(red, "double_armor", 1)).Type);
        Assert.Equal(MessageTypes.BattleSupplyUsed, (await _kit.UseAsync(red, "mine", 2)).Type);

        var joiner = await _kit.ConnectAsync("sup_j2");
        var frames = await _kit.JoinAsync(joiner, id, "red");
        var types = frames.Select(f => f.Type).ToList();
        var bonus = types.IndexOf(MessageTypes.BattleBonusState);
        var mines = types.IndexOf(MessageTypes.BattleMineState);
        var effects = types.IndexOf(MessageTypes.BattleEffectState);
        var combat = types.IndexOf(MessageTypes.BattleCombatStates);
        Assert.True(bonus >= 0 && bonus < mines && mines < effects && effects < combat, string.Join(", ", types));

        var mineState = Read<BattleMineStatePayload>(frames[mines]);
        Assert.Equal(red.Id, Assert.Single(mineState.Mines).OwnerId);
        var effectState = Read<BattleEffectStatePayload>(frames[effects]);
        var armour = Assert.Single(effectState.Effects);
        Assert.Equal((red.Id, EffectIds.DoubleArmor, 45_000), (armour.PlayerId, armour.Effect, armour.DurationMs));
        Assert.InRange(armour.RemainingMs, 35_000, 45_000);
        Assert.Empty(effectState.Cooldowns); // the joiner's own: none
    }

    [Fact]
    public async Task TheLegacyRestUse_StillAnswers200_AndItsEffectReachesTheBattleFromTheClock()
    {
        var red = await _kit.ConnectAsync("sup_rest");
        var blue = await _kit.ConnectAsync("sup_rest_b");
        await _kit.BuyAsync(red, "nitro", 2);
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.JoinAsync(blue, id, "blue");
        await _kit.SpawnAsync(id, red);

        using var used = await _kit.PostAsync(red, "/api/garage/supplies/use", new GarageItemRequest("nitro"));
        Assert.Equal(HttpStatusCode.OK, used.StatusCode);
        var body = (await used.Content.ReadFromJsonAsync<GarageActionResponse>(ArenaJson.Options, Ct))!;
        Assert.Equal(1, body.Garage.Supplies["nitro"]);
        var started = Read<BattleEffectStartedPayload>(await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleEffectStarted, Ct));
        Assert.Equal((red.Id, EffectIds.Nitro), (started.PlayerId, started.Effect));
    }

    [Fact]
    public async Task AProBattle_TheFinishWindow_AndATankNotYetOnTheField_AreRefused()
    {
        var pro = await _kit.ConnectAsync("sup_pro");
        await _kit.BuyAsync(pro, "gold", 1);
        var proId = await _kit.CreateAsync(pro, "DM", proBattle: true);
        await _kit.JoinAsync(pro, proId, "red");
        await _kit.SpawnAsync(proId, pro);
        Assert.Equal(ErrorCodes.SuppliesDisabled, Read<BattleSupplyRefusedPayload>(await _kit.UseAsync(pro, "gold", 1)).Code);

        var player = await _kit.ConnectAsync("sup_fin");
        await _kit.BuyAsync(player, "gold", 1);
        var id = await _kit.CreateAsync(player, "DM");
        await _kit.JoinAsync(player, id, "red");
        // Still joining (the reference client's PLAYER_INACTIVE lock, InventoryModel.as:64-73): not_alive.
        Assert.Equal(ErrorCodes.NotAlive, Read<BattleSupplyRefusedPayload>(await _kit.UseAsync(player, "gold", 1)).Code);
        await _kit.SpawnAsync(id, player);
        Assert.True(_kit.Service<WebSocketHub>().Rounds.RequestFinish(id));
        await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleFinished, Ct);
        // The finish window: answered not_alive (not dropped), so the client's in-flight guard is released.
        Assert.Equal(ErrorCodes.NotAlive, Read<BattleSupplyRefusedPayload>(await _kit.UseAsync(player, "gold", 2)).Code);
        Assert.Equal(1, (await _kit.GarageAsync(player)).Supplies["gold"]);
    }
}
