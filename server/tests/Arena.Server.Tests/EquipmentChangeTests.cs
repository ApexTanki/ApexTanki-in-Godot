using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Battles;
using Arena.Contracts.Garage;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The garage-in-battle equipment change on the combat layer and the roster (docs/BATTLE_LIFECYCLE.md "Garage in battle";
/// owner request of 2026-09-24: TankiVerse parity, DECISIONS G1-G5) on a fake clock: the reference's <c>suicide1</c> —
/// <c>kPlayer(ctrl, true)</c> + <c>rPlayer(ctrl)</c> (BattlefieldModel.java:283-296, :328-346) — takes a tank off the field
/// with no death and no kill, gives it the new loadout and respawns it by the ordinary 3 000 + 4 000 ms sequence; a dead
/// tank keeps its respawn; nothing changes for the same loadout or another battle.
/// </summary>
public sealed class EquipmentChangeTests
{
    private const string Battle = "battle";
    private const string Player = "player";
    private const string Enemy = "enemy";
    private static readonly CombatLoadout Smoky = new("smoky", 0, "titan", 0, 1_000, "green");
    private static readonly CombatLoadout Railgun = new("railgun", 0, "wasp", 1, 1_400, "purple");
    private static readonly SpawnPoint Point = new(new Vector3Dto(1.0, 0.0, 2.0), 0.5);
    private readonly FakeTimeProvider _clock = new();
    private readonly CombatService _combat;

    public EquipmentChangeTests()
    {
        _combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        _combat.SeedCombatant(Battle, Player, Smoky);
        _combat.SeedCombatant(Battle, Enemy, Smoky);
    }

    // ── a tank on the field ─────────────────────────────────────────────────────

    [Fact]
    public void AnActiveTank_LeavesTheField_WithNoDeathNoKill_AndComesBackInSevenSecondsWithTheNewLoadout()
    {
        var incarnation = _combat.TryGetCombatant(Player)!.Incarnation;
        var change = Assert.IsType<CombatEquipmentChange>(_combat.ChangeLoadout(Battle, Player, Railgun));

        Assert.True(change.Destroyed);
        Assert.Equal(Railgun, change.Loadout);
        Assert.Equal(TankLifeStates.Dead, change.State.State);
        Assert.False(change.State.Alive);
        Assert.Equal(0.0, change.State.Health);
        Assert.Equal(1_400, change.State.MaxHealth);
        Assert.Equal(CombatService.RespawnDelayMs, change.State.RespawnInMs);
        Assert.Equal(incarnation + 1, change.State.Incarnation);
        // kPlayer counts no death and credits nobody; score and kills are untouched too.
        Assert.Equal(CombatCounters.Empty, _combat.GetCounters(Player, Battle));
        Assert.Equal(CombatCounters.Empty, _combat.GetCounters(Enemy, Battle));
        Assert.Equal(Railgun, _combat.TryGetLoadout(Player, Battle));
        Assert.Equal(TankLifeState.Dead, _combat.LifeStateOf(Battle, Player));

        // The ordinary respawn: prepare at 3 000 ms, spawn at 7 000 ms, with the new loadout at the new hull's health.
        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs - 1);
        Assert.True(Tick().IsEmpty);
        _clock.AdvanceMilliseconds(1);
        Assert.Equal(incarnation + 1, Assert.Single(Tick().Prepares).Payload.Incarnation);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        var spawn = Assert.Single(Tick().Respawns).State;
        Assert.Equal(Player, spawn.PlayerId);
        Assert.Equal(1_400, spawn.Health);
        Assert.Equal(1_400, spawn.MaxHealth);
        Assert.Equal(Railgun.ToWire(), spawn.Loadout);
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Player));
    }

    [Fact]
    public async Task AfterTheChange_TheNewTurretFires_AndTheOldOneIsWrongTurret()
    {
        Assert.NotNull(_combat.ChangeLoadout(Battle, Player, Railgun));
        // Off the field: no weapon fires until the respawn.
        Assert.Equal(ErrorCodes.NotAlive, (await Shoot("railgun")).ErrorCode);

        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        var spawn = Assert.Single(Tick().Respawns).State;
        _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs);
        Assert.Equal(spawn.Incarnation, Assert.Single(Tick().Activations, a => a.Payload.PlayerId == Player).Payload.Incarnation);
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, Player));

        Assert.Equal(ErrorCodes.WrongTurret, (await Shoot("smoky")).ErrorCode);
        Assert.True((await Shoot("railgun")).IsSuccess);
    }

    [Fact]
    public void APhantom_IsTakenOffTheFieldToo()
    {
        Assert.NotNull(_combat.SelfDestruct(Enemy));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Single(Tick().Respawns);
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Enemy));

        var change = Assert.IsType<CombatEquipmentChange>(_combat.ChangeLoadout(Battle, Enemy, Railgun));
        Assert.True(change.Destroyed);
        Assert.Equal(TankLifeState.Dead, _combat.LifeStateOf(Battle, Enemy));
        Assert.Equal(new CombatCounters(0, 1, 0), _combat.GetCounters(Enemy, Battle)); // only the self-destruct's death
    }

    [Fact]
    public void ARepairReservation_AndABurn_EndWithTheChange()
    {
        var vulcan = new CombatLoadout("vulcan", 0, "titan", 0, 1_000, "green");
        const string Burner = "burner";
        _combat.SeedCombatant(Battle, Burner, vulcan);
        Assert.True(_combat.SetBurning(Burner, true));
        Assert.NotEmpty(_combat.TickBurns());
        // Supplies rebuild: a repair kit reserved before the change is stale after it (clearEffects drops it).
        Assert.Null(_combat.ReserveSupply(Battle, Burner, SupplyRules.RepairKitId, parkour: false, out var reservation));

        Assert.NotNull(_combat.ChangeLoadout(Battle, Burner, Railgun));
        Assert.Null(_combat.CommitSupply(reservation!, new Dictionary<string, int>(), parkour: false));
        _clock.AdvanceMilliseconds(CombatService.BurnTickPeriodMs * 2);
        Assert.Empty(_combat.TickBurns());
        Assert.Empty(_combat.TickRepairs());
        Assert.False(_combat.TryGetCombatant(Burner)!.IsAlive);
    }

    // ── a tank that is not on the field ──────────────────────────────────────────

    [Fact]
    public void ADeadTank_KeepsTheRespawnItHad_AndOnlyItsLookChanges()
    {
        Assert.NotNull(_combat.SelfDestruct(Player));
        var dead = _combat.TryGetCombatant(Player)!;
        _clock.AdvanceMilliseconds(1_000);

        var change = Assert.IsType<CombatEquipmentChange>(_combat.ChangeLoadout(Battle, Player, Railgun));
        Assert.False(change.Destroyed);
        Assert.Equal(dead.Incarnation, change.State.Incarnation);
        Assert.Equal(CombatService.RespawnDelayMs - 1_000, change.State.RespawnInMs);
        Assert.Equal(new CombatCounters(0, 1, 0), _combat.GetCounters(Player, Battle));

        // The prepare still comes 3 000 ms after the death, not after the change (rPlayer schedules no second respawn).
        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs - 1_000);
        Assert.Single(Tick().Prepares);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        Assert.Equal(Railgun.ToWire(), Assert.Single(Tick().Respawns).State.Loadout);
    }

    [Fact]
    public void AJoiningTank_KeepsWaiting_AndItsFirstSpawnBringsTheNewLoadout()
    {
        _combat.AwaitFirstSpawn(Battle, Player);
        var change = Assert.IsType<CombatEquipmentChange>(_combat.ChangeLoadout(Battle, Player, Railgun));
        Assert.False(change.Destroyed);
        Assert.Equal(TankLifeStates.Joining, change.State.State);
        Assert.Equal(1_400, change.State.Health);
        Assert.True(Tick().IsEmpty);

        Assert.True(_combat.MarkReady(Battle, Player));
        _clock.AdvanceMilliseconds(CombatService.FirstSpawnPrepareDelayMs);
        Assert.Single(Tick().Prepares);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        var spawn = Assert.Single(Tick().Respawns).State;
        Assert.Equal(Railgun.ToWire(), spawn.Loadout);
        Assert.Equal(1_400, spawn.Health);
    }

    [Fact]
    public void DuringAFinishedRound_TheTankLeavesTheField_AndTheRestartBringsItBack()
    {
        Assert.True(_combat.FinishBattle(Battle));
        var change = Assert.IsType<CombatEquipmentChange>(_combat.ChangeLoadout(Battle, Player, Railgun));
        Assert.True(change.Destroyed);
        Assert.Equal(0, change.State.RespawnInMs); // no respawn while the round is over
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs * 2);
        Assert.True(Tick().IsEmpty);

        _combat.RestartBattle(Battle);
        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs);
        Assert.Contains(Tick().Prepares, p => p.PlayerId == Player);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        Assert.Contains(Tick().Respawns, r => r.State.PlayerId == Player && r.State.Loadout == Railgun.ToWire());
    }

    // ── nothing to change ────────────────────────────────────────────────────────

    [Fact]
    public void TheSameLoadout_AnotherBattle_OrAnUnknownPlayer_ChangeNothing()
    {
        Assert.Null(_combat.ChangeLoadout(Battle, Player, Smoky));
        Assert.Null(_combat.ChangeLoadout("another-battle", Player, Railgun));
        Assert.Null(_combat.ChangeLoadout(Battle, "nobody", Railgun));
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, Player));
        Assert.Equal(Smoky, _combat.TryGetLoadout(Player, Battle));

        // A repeat of an applied change is harmless: the loadout is already the new one.
        Assert.NotNull(_combat.ChangeLoadout(Battle, Player, Railgun));
        Assert.Null(_combat.ChangeLoadout(Battle, Player, Railgun));
    }

    [Fact]
    public void OnlyTheModification_IsAChangeToo()
    {
        // The reference compares "<id>_m<mod>" (BattlefieldPlayerController.java:128-144): an upgrade of a mounted item
        // counts.
        var upgraded = Smoky with { TurretModification = 1 };
        Assert.True(Assert.IsType<CombatEquipmentChange>(_combat.ChangeLoadout(Battle, Player, upgraded)).Destroyed);
    }

    // ── the roster ───────────────────────────────────────────────────────────────

    [Fact]
    public void UpdateLoadout_ReplacesTheRowInPlace_KeepingTeamOrderAndEverythingElse()
    {
        var battles = new BattleService(TestMaps.Catalog(), new BattlesOptions());
        // Autobalance off, so two joins may seat on red (BATTLE_SPEC.md §8.3).
        var created = battles.Create("host",
            new CreateBattleRequest(TestMaps.Default, "TDM", 8, null, false, AutoBalance: false));
        var id = created.Battle!.Id;
        var old = Smoky.ToWire();
        Assert.True(battles.Join(new PlayerRefDto("a", "Alpha", Loadout: old, Rank: 4), id, Team.Red).IsSuccess);
        Assert.True(battles.Join(new PlayerRefDto("b", "Bravo", Loadout: old), id, Team.Red).IsSuccess);
        Assert.True(battles.Join(new PlayerRefDto("c", "Charlie", Loadout: old), id, Team.Blue).IsSuccess);

        var dto = Assert.IsType<BattleDto>(battles.UpdateLoadout("a", Railgun.ToWire()));
        Assert.Equal(["a", "b"], dto.Red.Select(p => p.Id));
        Assert.Equal(Railgun.ToWire(), dto.Red[0].Loadout);
        Assert.Equal(4, dto.Red[0].Rank);
        Assert.Equal("Alpha", dto.Red[0].Username);
        Assert.Equal(old, dto.Red[1].Loadout);
        Assert.Equal(old, dto.Blue[0].Loadout);
        // A later snapshot — what a late joiner receives — carries it too.
        Assert.Equal(Railgun.ToWire(), battles.TryGet(id)!.Red[0].Loadout);

        Assert.Null(battles.UpdateLoadout("nobody", Railgun.ToWire()));
    }

    // ── the wire ─────────────────────────────────────────────────────────────────

    [Fact]
    public void TheMessageTypes_AreTheDocumentedNames()
    {
        Assert.Equal("battle.garage.close", MessageTypes.BattleGarageClose);
        Assert.Equal("battle.equipment.apply", MessageTypes.BattleEquipmentApply);
        Assert.Equal("battle.garage.closed", MessageTypes.BattleGarageClosed);
        Assert.Equal("battle.equipment.changed", MessageTypes.BattleEquipmentChanged);
        Assert.Equal("equipment_change_disabled", ErrorCodes.EquipmentChangeDisabled);
    }

    [Fact]
    public void TheRequests_TakeAnIntegralFloatSeq_AndAMissingOneIsNull()
    {
        Assert.Equal(3, JsonSerializer.Deserialize<BattleGarageCloseRequest>("""{"seq":3.0}""", ArenaJson.Options)!.Seq);
        Assert.Equal(7, JsonSerializer.Deserialize<BattleEquipmentApplyRequest>("""{"seq":7}""", ArenaJson.Options)!.Seq);
        Assert.Null(JsonSerializer.Deserialize<BattleGarageCloseRequest>("{}", ArenaJson.Options)!.Seq);
        Assert.Null(JsonSerializer.Deserialize<BattleEquipmentApplyRequest>("{}", ArenaJson.Options)!.Seq);
    }

    [Fact]
    public void TheChangedPayload_SerialisesCamelCase()
    {
        var json = JsonSerializer.Serialize(new BattleEquipmentChangedPayload("p", Railgun.ToWire(), true, 0, 1_400, false,
            TankLifeStates.Dead, 5, 8_000), ArenaJson.Options);
        using var document = JsonDocument.Parse(json);
        var root = document.RootElement;
        Assert.Equal("p", root.GetProperty("playerId").GetString());
        Assert.Equal("railgun", root.GetProperty("loadout").GetProperty("turretId").GetString());
        Assert.Equal(1, root.GetProperty("loadout").GetProperty("hullModification").GetInt32());
        Assert.True(root.GetProperty("destroyed").GetBoolean());
        Assert.Equal("dead", root.GetProperty("state").GetString());
        Assert.Equal(5, root.GetProperty("incarnation").GetInt32());
        Assert.Equal(8_000, root.GetProperty("respawnInMs").GetInt32());
        Assert.False(root.GetProperty("alive").GetBoolean());

        var closed = JsonSerializer.Serialize(new BattleGarageClosedPayload("b", 2, true), ArenaJson.Options);
        Assert.Equal("""{"battleId":"b","seq":2,"changed":true}""", closed);
    }

    // ── the RSC re-mount delay (G-22, owner decision r12) ─────────────────────────

    [Fact]
    public void RemountDelay_CountsNineHundredTicksOf1200Ms_FirstOneAtOnce()
    {
        // 15.minutes.inWholeSeconds = 900 (K/commands/handlers/GarageHandler.kt:99), decremented by
        // scheduleAtFixedRate(task, 0, 1200) (:120): the first decrement at once, then one every 1 200 ms.
        Assert.Equal(900, CombatService.RemountDelayCount);
        Assert.Equal(1_200, CombatService.RemountDelayTickMs);
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Turret, 1, false);

        Assert.Equal(new RemountDelayDto(899, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
        _clock.AdvanceMilliseconds(1_199);
        Assert.Equal(new RemountDelayDto(899, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
        _clock.AdvanceMilliseconds(1);
        Assert.Equal(new RemountDelayDto(898, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
        _clock.AdvanceMilliseconds(1_078_799 - 1_200);
        Assert.Equal(new RemountDelayDto(1, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
        _clock.AdvanceMilliseconds(1); // 899 × 1 200 ms after the mount
        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
        _clock.AdvanceMilliseconds(60_000);
        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
    }

    [Fact]
    public void RemountDelay_IsPerCategory_AndAPaintStartsNone()
    {
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Hull, 1, false);
        Assert.Equal(new RemountDelayDto(0, 899), _combat.RemountDelayOf(Battle, Player, 1, false));

        // A paint sets no counter (GarageHandler.kt:98-105: only weapon, hull and resistance have one).
        _clock.AdvanceMilliseconds(1_200);
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Paint, 1, false);
        Assert.Equal(new RemountDelayDto(0, 898), _combat.RemountDelayOf(Battle, Player, 1, false));
        // Nor does anyone else's mount, nor one for another battle.
        _combat.StartRemountDelay(Battle, Enemy, GarageCategories.Turret, 1, false);
        _combat.StartRemountDelay("another-battle", Player, GarageCategories.Turret, 1, false);
        Assert.Equal(new RemountDelayDto(0, 898), _combat.RemountDelayOf(Battle, Player, 1, false));
        Assert.Equal(new RemountDelayDto(899, 0), _combat.RemountDelayOf(Battle, Enemy, 1, false));
    }

    [Fact]
    public void RemountDelay_AnotherMountRestartsItsCategoryAtNineHundred_WithOneClock()
    {
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Turret, 1, false);
        _clock.AdvanceMilliseconds(60_000);
        Assert.Equal(new RemountDelayDto(849, 0), _combat.RemountDelayOf(Battle, Player, 1, false));

        // RSC starts one more timer per mount for every positive counter (GarageHandler.kt:107-150), so a second mount
        // counts twice as fast — a defect not ported: one decrement per 1 200 ms.
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Turret, 1, false);
        Assert.Equal(new RemountDelayDto(899, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
        _clock.AdvanceMilliseconds(1_200);
        Assert.Equal(new RemountDelayDto(898, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
    }

    [Fact]
    public void RemountDelay_IsZeroAfterTheRoundFinished()
    {
        // The round finish zeroes both counters (K/battles/Battle.kt:579-587).
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Turret, 1, false);
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Hull, 1, false);

        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf(Battle, Player, 1, true));
        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf(Battle, Player, 2, false));
    }

    [Fact]
    public void RemountDelay_StartedInTheFinishWindow_CarriesIntoTheNextRound()
    {
        // A mount after the finish zeroed the counters is not zeroed again until the next finish.
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Turret, 1, true);
        Assert.Equal(new RemountDelayDto(899, 0), _combat.RemountDelayOf(Battle, Player, 1, true));

        _clock.AdvanceMilliseconds(12_000);
        Assert.Equal(new RemountDelayDto(889, 0), _combat.RemountDelayOf(Battle, Player, 2, false));
        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf(Battle, Player, 2, true));
    }

    [Fact]
    public void RemountDelay_IsGoneOnceThePlayerLeftTheBattle()
    {
        // Leaving the battle zeroes the counters (K/commands/handlers/BattleHandler.kt:178-186): the combatant is forgotten.
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Turret, 1, false);
        Assert.True(_combat.Forget(Player));
        _combat.SeedCombatant(Battle, Player, Smoky);

        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf(Battle, Player, 1, false));
        _combat.StartRemountDelay(Battle, Player, GarageCategories.Hull, 1, false);
        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf("another-battle", Player, 1, false));
        Assert.Equal(new RemountDelayDto(0, 0), _combat.RemountDelayOf(Battle, "nobody", 1, false));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private CombatLifecycleTick Tick() => _combat.TickRespawns((_, _) => Point);

    private Task<CombatShotResult> Shoot(string turretId) => _combat.TryShootAsync(Battle, Player, turretId, 0,
        new(0, 0, 0), new(0, 0, 1), CancellationToken.None);

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(Smoky);
    }
}
