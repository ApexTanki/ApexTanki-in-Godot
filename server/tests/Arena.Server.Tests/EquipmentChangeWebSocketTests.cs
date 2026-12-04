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
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The garage-in-battle equipment change end to end through the real hub (docs/BATTLE_LIFECYCLE.md "Garage in battle";
/// docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity, DECISIONS G1-G5): an equip over the garage's REST
/// route changes nothing in the battle by itself; <c>battle.garage.close</c> answers whether a change is due
/// (<c>request_suicide</c> → <c>close_garage</c> / <c>init_suicide_garage</c>); <c>battle.equipment.apply</c> takes the tank
/// off the field with no death and tells everybody (<c>battle.equipment.changed</c>, the roster with the new loadout,
/// the "has changed equipment" notice); and a battle whose <c>equipmentChange</c> is off refuses the equip and never
/// answers "changed" (server-enforced, DECISIONS G3). A purchase mounts what it buys as an equip does (G-18, lead ruling
/// K8) — except in such a battle — and <c>GET /api/garage/me</c> carries the RSC re-mount delay seeds while the player sits
/// in a battle (G-22).
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class EquipmentChangeWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private const string BuyPath = "/api/garage/buy";
    private const string EquipPath = "/api/garage/equip";
    private const string UpgradePath = "/api/garage/upgrade";
    private const string MePath = "/api/garage/me";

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
    public async Task ClosingWithNothingNewEquipped_AnswersUnchanged_AndAnApplyChangesNothing()
    {
        var (socket, auth) = await Connect("eqsame");
        var battleId = await CreateAndJoin(socket, auth, equipmentChange: true);

        await WsTest.SendAsync(socket, MessageTypes.BattleGarageClose, new { seq = 1 }, Ct);
        var closed = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleGarageClosed, Ct);
        Assert.Equal(battleId, closed.GetString("battleId"));
        Assert.Equal(1, closed.Payload.GetProperty("seq").GetInt32());
        Assert.False(closed.Payload.GetProperty("changed").GetBoolean());

        await WsTest.SendAsync(socket, MessageTypes.BattleEquipmentApply, new { seq = 1.0 }, Ct);
        var answer = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleGarageClosed, Ct);
        Assert.False(answer.Payload.GetProperty("changed").GetBoolean());
        var frames = await DrainAsync(socket);
        Assert.DoesNotContain(frames, f => f.Type is MessageTypes.BattleEquipmentChanged or MessageTypes.BattleNotice);
        Assert.Equal(TankLifeState.Active, Combat.LifeStateOf(battleId, auth.Player.Id));
    }

    [Fact]
    public async Task AnEquipThenAClose_AnswersChanged_AndTheApplyTakesTheTankOffTheFieldForEveryone_WithNoDeath()
    {
        var (changer, changerAuth) = await Connect("eqchg");
        var (watcher, watcherAuth) = await Connect("eqwatch");
        var battleId = await CreateAndJoin(changer, changerAuth, equipmentChange: true, mode: "TDM");
        await WsTest.SendAsync(watcher, MessageTypes.BattleJoin, new { battleId, team = "blue" }, Ct);
        await WsTest.ReceiveTypeAsync(watcher, MessageTypes.BattleJoined, Ct);
        await Combat.SpawnActiveForTestsAsync(battleId, watcherAuth.Player.Id, Ct);

        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, BuyPath, changerAuth.AccessToken, new GarageItemRequest("railgun")))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        using (var equipped = await PostAsync(client, EquipPath, changerAuth.AccessToken, new GarageItemRequest("railgun")))
        {
            Assert.Equal(HttpStatusCode.OK, equipped.StatusCode);
        }

        // The garage edit alone changes nothing in the battle: the tank still fights with what it joined with.
        Assert.Equal("smoky", Combat.TryGetLoadout(changerAuth.Player.Id, battleId)!.TurretId);

        await WsTest.SendAsync(changer, MessageTypes.BattleGarageClose, new { seq = 4 }, Ct);
        var closed = await WsTest.ReceiveTypeAsync(changer, MessageTypes.BattleGarageClosed, Ct);
        var countdown = System.Diagnostics.Stopwatch.StartNew();
        Assert.Equal(4, closed.Payload.GetProperty("seq").GetInt32());
        Assert.True(closed.Payload.GetProperty("changed").GetBoolean());
        Assert.Equal(TankLifeState.Active, Combat.LifeStateOf(battleId, changerAuth.Player.Id));

        // DECISIONS P5: an apply sent at once — before the 3 000 ms garage countdown (TankModel.as:135) has run on the
        // server's clock — takes nothing off the field now and gets no answer; the server applies it when it is due.
        await WsTest.SendAsync(changer, MessageTypes.BattleEquipmentApply, new { seq = 4 }, Ct);
        var early = await DrainAsync(changer);
        Assert.DoesNotContain(early, f => f.Type is MessageTypes.BattleEquipmentChanged or MessageTypes.BattleGarageClosed);
        Assert.Equal(TankLifeState.Active, Combat.LifeStateOf(battleId, changerAuth.Player.Id));
        Assert.Equal("smoky", Combat.TryGetLoadout(changerAuth.Player.Id, battleId)!.TurretId);

        foreach (var socket in new[] { watcher, changer })
        {
            var changed = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleEquipmentChanged, Ct);
            Assert.True(countdown.ElapsedMilliseconds >= CombatService.GarageSuicideDelayMs - CombatService.ClockToleranceMs,
                $"the change came {countdown.ElapsedMilliseconds} ms after the \"changed\" answer");
            Assert.Equal(changerAuth.Player.Id, changed.GetString("playerId"));
            Assert.Equal("railgun", changed.Payload.GetProperty("loadout").GetProperty("turretId").GetString());
            Assert.True(changed.Payload.GetProperty("destroyed").GetBoolean());
            Assert.False(changed.Payload.GetProperty("alive").GetBoolean());
            Assert.Equal(TankLifeStates.Dead, changed.GetString("state"));
            Assert.Equal(CombatService.RespawnDelayMs, changed.Payload.GetProperty("respawnInMs").GetInt32());

            var roster = await WsTest.ReceiveUntilAsync(socket, f => f.Type == MessageTypes.BattleUpserted
                && f.Payload.GetProperty("battle").GetProperty("id").GetString() == battleId, Ct);
            var row = roster.Payload.GetProperty("battle").GetProperty("red")[0];
            Assert.Equal(changerAuth.Player.Id, row.GetProperty("id").GetString());
            Assert.Equal("railgun", row.GetProperty("loadout").GetProperty("turretId").GetString());
            Assert.Equal(0, row.GetProperty("deaths").GetInt32()); // no death counted (kPlayer, BattlefieldModel.java:283-296)
            Assert.Equal(0, row.GetProperty("kills").GetInt32());

            var notice = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleNotice, Ct);
            Assert.Equal(BattleNoticeKinds.EquipmentChanged, notice.GetString("kind"));
            Assert.Equal(changerAuth.Player.Id, notice.GetString("playerId"));
            Assert.Equal(changerAuth.Player.Username, notice.GetString("playerName"));
        }

        Assert.Equal(TankLifeState.Dead, Combat.LifeStateOf(battleId, changerAuth.Player.Id));
        Assert.Equal("railgun", Combat.TryGetLoadout(changerAuth.Player.Id, battleId)!.TurretId);
        Assert.Equal(new CombatCounters(0, 0, 0), Combat.GetCounters(changerAuth.Player.Id, battleId));

        // A repeat changes nothing more, and a late joiner is handed the applied loadout and the dead tank.
        await WsTest.SendAsync(changer, MessageTypes.BattleEquipmentApply, new { seq = 4 }, Ct);
        Assert.False((await WsTest.ReceiveTypeAsync(changer, MessageTypes.BattleGarageClosed, Ct)).Payload.GetProperty("changed").GetBoolean());
        var (late, _) = await Connect("eqlate");
        await WsTest.SendAsync(late, MessageTypes.BattleJoin, new { battleId, team = "blue" }, Ct);
        var snapshot = await WsTest.ReceiveUntilAsync(late, f => f.Type == MessageTypes.BattleUpserted
            && f.Payload.GetProperty("battle").GetProperty("id").GetString() == battleId
            && f.Payload.GetProperty("battle").GetProperty("blue").GetArrayLength() == 2, Ct);
        Assert.Equal("railgun", snapshot.Payload.GetProperty("battle").GetProperty("red")[0]
            .GetProperty("loadout").GetProperty("turretId").GetString());
        var states = await WsTest.ReceiveTypeAsync(late, MessageTypes.BattleCombatStates, Ct);
        var changerState = states.Payload.GetProperty("states").EnumerateArray()
            .Single(s => s.GetProperty("playerId").GetString() == changerAuth.Player.Id);
        Assert.Equal(TankLifeStates.Dead, changerState.GetProperty("state").GetString());
    }

    [Fact]
    public async Task AnApplyWithNoCloseFromATankOnTheField_IsHeldForTheWholeCountdown_ThenAppliedWithNoDeath()
    {
        // A modified client: equip over REST, then battle.equipment.apply straight away, with no battle.garage.close and
        // no countdown of its own. The tank must not vanish at the instant of its choosing (DECISIONS P5).
        var (socket, auth) = await Connect("eqearly");
        var battleId = await CreateAndJoin(socket, auth, equipmentChange: true);
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, BuyPath, auth.AccessToken, new GarageItemRequest("railgun")))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        using (var equipped = await PostAsync(client, EquipPath, auth.AccessToken, new GarageItemRequest("railgun")))
        {
            Assert.Equal(HttpStatusCode.OK, equipped.StatusCode);
        }

        await DrainAsync(socket);
        var countdown = System.Diagnostics.Stopwatch.StartNew();
        await WsTest.SendAsync(socket, MessageTypes.BattleEquipmentApply, new { seq = 9 }, Ct);
        var early = await DrainAsync(socket);
        Assert.DoesNotContain(early, f => f.Type is MessageTypes.BattleEquipmentChanged or MessageTypes.BattleGarageClosed);
        Assert.Equal(TankLifeState.Active, Combat.LifeStateOf(battleId, auth.Player.Id));

        var changed = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleEquipmentChanged, Ct);
        Assert.True(countdown.ElapsedMilliseconds >= CombatService.GarageSuicideDelayMs - CombatService.ClockToleranceMs,
            $"the change came {countdown.ElapsedMilliseconds} ms after the apply");
        Assert.True(changed.Payload.GetProperty("destroyed").GetBoolean());
        Assert.Equal("railgun", changed.Payload.GetProperty("loadout").GetProperty("turretId").GetString());
        Assert.Equal(new CombatCounters(0, 0, 0), Combat.GetCounters(auth.Player.Id, battleId));
    }

    [Fact]
    public async Task ABattleWithoutEquipmentChange_RefusesTheEquip_AndNeverAnswersChanged()
    {
        var (socket, auth) = await Connect("eqoff");
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, BuyPath, auth.AccessToken, new GarageItemRequest("railgun")))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        // The purchase mounted the railgun (K/commands/handlers/GarageHandler.kt:395); smoky goes back on before the join.
        using (var back = await PostAsync(client, EquipPath, auth.AccessToken, new GarageItemRequest("smoky")))
        {
            Assert.Equal(HttpStatusCode.OK, back.StatusCode);
        }

        var battleId = await CreateAndJoin(socket, auth, equipmentChange: false);

        using (var refused = await PostAsync(client, EquipPath, auth.AccessToken, new GarageItemRequest("railgun")))
        {
            await TestApi.AssertErrorAsync(refused, HttpStatusCode.Conflict, ErrorCodes.EquipmentChangeDisabled, Ct);
        }

        // Even a garage that differs by another way (written straight into it here) is never a change in this battle.
        var garage = factory.Services.GetRequiredService<GarageService>();
        Assert.True((await garage.EquipAsync(auth.Player.Id, "railgun", Ct)).IsSuccess);
        await WsTest.SendAsync(socket, MessageTypes.BattleGarageClose, new { seq = 2 }, Ct);
        Assert.False((await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleGarageClosed, Ct)).Payload.GetProperty("changed").GetBoolean());
        await WsTest.SendAsync(socket, MessageTypes.BattleEquipmentApply, new { seq = 2 }, Ct);
        Assert.False((await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleGarageClosed, Ct)).Payload.GetProperty("changed").GetBoolean());
        var frames = await DrainAsync(socket);
        Assert.DoesNotContain(frames, f => f.Type == MessageTypes.BattleEquipmentChanged);
        Assert.Equal("smoky", Combat.TryGetLoadout(auth.Player.Id, battleId)!.TurretId);
        Assert.Equal(TankLifeState.Active, Combat.LifeStateOf(battleId, auth.Player.Id));

        // Out of the battle the equip is allowed again.
        await WsTest.SendAsync(socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleLeft, Ct);
        using var allowed = await PostAsync(client, EquipPath, auth.AccessToken, new GarageItemRequest("smoky"));
        Assert.Equal(HttpStatusCode.OK, allowed.StatusCode);
    }

    [Fact]
    public async Task APurchaseInABattleWithoutEquipmentChange_DoesNotMount()
    {
        // Review Focus 2: RSC persists the mount before its RearmingEnabled check (K/commands/handlers/GarageHandler.kt:67-89 before :94)
        // — a defect not ported: in a battle whose equipmentChange is off a purchase is paid and owned, never mounted.
        var (socket, auth) = await Connect("eqbuyoff");
        var battleId = await CreateAndJoin(socket, auth, equipmentChange: false);
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, BuyPath, auth.AccessToken, new GarageItemRequest("firebird")))
        {
            var result = await ReadGarageAnswerAsync(bought);
            Assert.Contains(result.Garage.Items, i => i.ItemId == "firebird" && i.Modification == 0);
            Assert.Equal("smoky", result.Garage.Equipped.TurretId);
        }

        // The next modification is not mounted either: firebird M1 needs master_sergeant, 7 100 crystals
        // (W/flamethrower.json:276-277).
        var players = factory.Services.GetRequiredService<Arena.Server.Persistence.PlayerRepository>();
        Assert.True(await players.UpdateProgressAsync(auth.Player.Id, Arena.Server.Players.Progression.ThresholdForRank("master_sergeant"),
            100_000, Arena.Server.Players.Progression.StartingStars, Ct));
        using (var upgraded = await PostAsync(client, UpgradePath, auth.AccessToken, new GarageUpgradeRequest("firebird", 0)))
        {
            var result = await ReadGarageAnswerAsync(upgraded);
            Assert.Contains(result.Garage.Items, i => i.ItemId == "firebird" && i.Modification == 1);
            Assert.Equal("smoky", result.Garage.Equipped.TurretId);
        }

        await WsTest.SendAsync(socket, MessageTypes.BattleGarageClose, new { seq = 1 }, Ct);
        Assert.False((await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleGarageClosed, Ct)).Payload.GetProperty("changed").GetBoolean());
        Assert.Equal("smoky", Combat.TryGetLoadout(auth.Player.Id, battleId)!.TurretId);
    }

    [Fact]
    public async Task APurchaseInABattleWithEquipmentChange_MountsIt_AndTheCloseChangesTheTankAsAnEquipDoes()
    {
        // K8: RSC's purchase ends in the same tryMountItem an Equip runs (K/commands/handlers/GarageHandler.kt:395 → :53-152,
        // equipmentChanged at :152), so the garage now differs from the tank and closing it starts the ordinary change.
        var (socket, auth) = await Connect("eqbuyon");
        var battleId = await CreateAndJoin(socket, auth, equipmentChange: true);
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, BuyPath, auth.AccessToken, new GarageItemRequest("firebird")))
        {
            Assert.Equal("firebird", (await ReadGarageAnswerAsync(bought)).Garage.Equipped.TurretId);
        }

        // The purchase alone changes nothing in the battle.
        Assert.Equal("smoky", Combat.TryGetLoadout(auth.Player.Id, battleId)!.TurretId);

        await WsTest.SendAsync(socket, MessageTypes.BattleGarageClose, new { seq = 1 }, Ct);
        Assert.True((await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleGarageClosed, Ct)).Payload.GetProperty("changed").GetBoolean());

        // The server's countdown applies it with no further message (CombatService.TakeDueEquipmentChanges).
        var changed = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleEquipmentChanged, Ct);
        Assert.Equal("firebird", changed.Payload.GetProperty("loadout").GetProperty("turretId").GetString());
        Assert.True(changed.Payload.GetProperty("destroyed").GetBoolean());
        Assert.Equal("firebird", Combat.TryGetLoadout(auth.Player.Id, battleId)!.TurretId);
        Assert.Equal(new CombatCounters(0, 0, 0), Combat.GetCounters(auth.Player.Id, battleId));
    }

    // ── the RSC re-mount delay seeds (G-22, owner decision r12) ────────────────────
    // The counter arithmetic is pinned on a fake clock (EquipmentChangeTests.RemountDelay_*); the ranges here absorb a slow
    // host (one tick per 1 200 ms).

    [Fact]
    public async Task GetMe_InABattle_CarriesTheSeeds_AndAMountStartsItsCategory()
    {
        var (socket, auth) = await Connect("eqseed");
        await CreateAndJoin(socket, auth, equipmentChange: true);
        using var client = factory.CreateClient();
        Assert.Equal((0, 0), await RemountDelayAsync(client, auth.AccessToken));

        // An Equip in the battle is a mount (K/commands/handlers/GarageHandler.kt:53-152), even of the hull already on.
        using (var equipped = await PostAsync(client, EquipPath, auth.AccessToken, new GarageItemRequest("hunter")))
        {
            Assert.Equal(HttpStatusCode.OK, equipped.StatusCode);
        }

        var (turret, hull) = await RemountDelayAsync(client, auth.AccessToken);
        Assert.Equal(0, turret);
        Assert.InRange(hull, CombatService.RemountDelayCount - 3, CombatService.RemountDelayCount - 1);

        // A paint starts no counter (:98-105).
        using (var painted = await PostAsync(client, EquipPath, auth.AccessToken, new GarageItemRequest("green")))
        {
            Assert.Equal(HttpStatusCode.OK, painted.StatusCode);
        }

        var (turretAfterPaint, hullAfterPaint) = await RemountDelayAsync(client, auth.AccessToken);
        Assert.Equal(0, turretAfterPaint);
        Assert.InRange(hullAfterPaint, CombatService.RemountDelayCount - 3, hull);
    }

    [Fact]
    public async Task APurchaseInABattleWithEquipmentChange_MountsAndStartsTheCategoryDelay()
    {
        // Review Focus 2. firebird M0: recruit, 100 crystals (W/flamethrower.json:17-18); mammoth M0: recruit, 600
        // (H/mammoth.json:17-18).
        var (socket, auth) = await Connect("eqbuydelay");
        await CreateAndJoin(socket, auth, equipmentChange: true);
        using var client = factory.CreateClient();

        using (var bought = await PostAsync(client, BuyPath, auth.AccessToken, new GarageItemRequest("firebird")))
        {
            var json = await bought.Content.ReadAsStringAsync(Ct);
            Assert.True(bought.StatusCode == HttpStatusCode.OK, json);
            using var document = JsonDocument.Parse(json);
            var garage = document.RootElement.GetProperty("garage");
            Assert.Equal("firebird", garage.GetProperty("equipped").GetProperty("turretId").GetString());
            // The seeds travel with GET /me only, never with a mutation's answer (K/client/UserSocket.kt:722, the garage init).
            Assert.False(garage.TryGetProperty("remountDelay", out _));
        }

        var (turret, hull) = await RemountDelayAsync(client, auth.AccessToken);
        Assert.InRange(turret, CombatService.RemountDelayCount - 3, CombatService.RemountDelayCount - 1);
        Assert.Equal(0, hull);

        using (var bought = await PostAsync(client, BuyPath, auth.AccessToken, new GarageItemRequest("mammoth")))
        {
            Assert.Equal("mammoth", (await ReadGarageAnswerAsync(bought)).Garage.Equipped.HullId);
        }

        var (_, mammoth) = await RemountDelayAsync(client, auth.AccessToken);
        Assert.InRange(mammoth, CombatService.RemountDelayCount - 3, CombatService.RemountDelayCount - 1);
    }

    [Fact]
    public async Task APurchaseInABattleWithoutEquipmentChange_StartsNoDelay()
    {
        var (socket, auth) = await Connect("eqbuynodelay");
        await CreateAndJoin(socket, auth, equipmentChange: false);
        using var client = factory.CreateClient();
        using (var bought = await PostAsync(client, BuyPath, auth.AccessToken, new GarageItemRequest("firebird")))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        // Nothing was mounted (GarageHandler.kt:94 returns before the counters), so nothing counts down.
        Assert.Equal((0, 0), await RemountDelayAsync(client, auth.AccessToken));
    }

    [Fact]
    public async Task LeavingTheBattle_DropsTheSeeds()
    {
        // The battle exit zeroes the counters (K/commands/handlers/BattleHandler.kt:178-186).
        var (socket, auth) = await Connect("eqseedleave");
        var battleId = await CreateAndJoin(socket, auth, equipmentChange: true);
        using var client = factory.CreateClient();
        using (var equipped = await PostAsync(client, EquipPath, auth.AccessToken, new GarageItemRequest("smoky")))
        {
            Assert.Equal(HttpStatusCode.OK, equipped.StatusCode);
        }

        Assert.True((await RemountDelayAsync(client, auth.AccessToken)).TurretSec > 0);

        await WsTest.SendAsync(socket, MessageTypes.BattleLeave, new { }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleLeft, Ct);
        using (var me = await client.SendAsync(TestApi.Get(MePath, auth.AccessToken), Ct))
        {
            Assert.Equal(HttpStatusCode.OK, me.StatusCode);
            using var document = JsonDocument.Parse(await me.Content.ReadAsStringAsync(Ct));
            Assert.False(document.RootElement.TryGetProperty("remountDelay", out _));
        }

        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);
        Assert.Equal((0, 0), await RemountDelayAsync(client, auth.AccessToken));
    }

    [Fact]
    public async Task OutsideABattle_BothAreNotInBattle_AndAMissingSeqIsInvalidPayload()
    {
        var (socket, auth) = await Connect("eqnone");
        await WsTest.SendAsync(socket, MessageTypes.BattleGarageClose, new { seq = 1 }, Ct);
        var close = await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct);
        Assert.Equal(ErrorCodes.NotInBattle, close.GetString("code"));
        Assert.Equal(MessageTypes.BattleGarageClose, close.GetString("requestType"));
        await WsTest.SendAsync(socket, MessageTypes.BattleEquipmentApply, new { seq = 1 }, Ct);
        Assert.Equal(ErrorCodes.NotInBattle, (await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct)).GetString("code"));

        await CreateAndJoin(socket, auth, equipmentChange: true);
        await WsTest.SendAsync(socket, MessageTypes.BattleGarageClose, new { }, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, (await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct)).GetString("code"));
        await WsTest.SendAsync(socket, MessageTypes.BattleEquipmentApply, new { seq = -1 }, Ct);
        Assert.Equal(ErrorCodes.InvalidPayload, (await WsTest.ReceiveTypeAsync(socket, MessageTypes.Error, Ct)).GetString("code"));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private CombatService Combat => factory.Services.GetRequiredService<CombatService>();

    private async Task<(WebSocket Socket, AuthResponse Auth)> Connect(string prefix)
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        // The railgun these tests buy has a rank gate at M0 (sergeant since the owner's turret table of 2026-11-05, read from the
        // catalog): the account is given that rank directly, as GarageEndpointsTests does, because no rank gate is what these
        // tests are about.
        var players = factory.Services.GetRequiredService<Arena.Server.Persistence.PlayerRepository>();
        var railgunRank = Arena.Server.Garage.GarageCatalog.DefaultItems.Single(i => i.Id == "railgun").MinRankId(0);
        Assert.True(await players.UpdateProgressAsync(auth.Player.Id, Arena.Server.Players.Progression.ThresholdForRank(railgunRank),
            Arena.Server.Players.Progression.StartingCrystals, Arena.Server.Players.Progression.StartingStars, Ct));
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return (socket, auth);
    }

    /// <summary>Creates a battle, joins it on red and puts the tank on the field as an active one; returns its id.</summary>
    private async Task<string> CreateAndJoin(WebSocket socket, AuthResponse auth, bool equipmentChange, string mode = "DM")
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new
        {
            mapId = TestMaps.Default, mode, maxPlayers = 8, autoBalance = false, equipmentChange,
        }, Ct);
        var battle = (await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct)).Payload.GetProperty("battle");
        Assert.Equal(equipmentChange, battle.GetProperty("equipmentChange").GetBoolean());
        var battleId = battle.GetProperty("id").GetString()!;
        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team = "red" }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCombatStates, Ct);
        await Combat.SpawnActiveForTestsAsync(battleId, auth.Player.Id, Ct);
        return battleId;
    }

    /// <summary>
    /// Sends <c>ping</c> and returns every frame that reached the socket before the <c>pong</c>: the server handles one
    /// socket's frames in order, so everything sent before it has been answered by then.
    /// </summary>
    private async Task<List<WsFrame>> DrainAsync(WebSocket socket)
    {
        await WsTest.SendAsync(socket, MessageTypes.Ping, new { }, Ct);
        var frames = new List<WsFrame>();
        while (true)
        {
            var frame = await WsTest.ReceiveFrameAsync(socket, Ct);
            if (frame.Type == MessageTypes.Pong)
            {
                return frames;
            }

            frames.Add(frame);
        }
    }

    /// <summary>The <c>remountDelay</c> of <c>GET /api/garage/me</c>, which must be present (the player sits in a battle).</summary>
    private async Task<(int TurretSec, int HullSec)> RemountDelayAsync(HttpClient client, string token)
    {
        using var response = await client.SendAsync(TestApi.Get(MePath, token), Ct);
        var json = await response.Content.ReadAsStringAsync(Ct);
        Assert.True(response.StatusCode == HttpStatusCode.OK, json);
        using var document = JsonDocument.Parse(json);
        Assert.True(document.RootElement.TryGetProperty("remountDelay", out var delay), json);
        Assert.Equal(["hullSec", "turretSec"], delay.EnumerateObject().Select(p => p.Name).Order());
        return (delay.GetProperty("turretSec").GetInt32(), delay.GetProperty("hullSec").GetInt32());
    }

    /// <summary>The <c>{ player, garage }</c> of a 200 answer.</summary>
    private async Task<GarageActionResponse> ReadGarageAnswerAsync(HttpResponseMessage response)
    {
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var answer = await response.Content.ReadFromJsonAsync<GarageActionResponse>(ArenaJson.Options, Ct);
        Assert.NotNull(answer);
        return answer!;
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
