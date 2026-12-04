using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The respawn state machine (docs/BATTLE_LIFECYCLE.md "Respawn"; owner decision r11 of 2026-10-18: RSC's timeline) on a
/// fake clock: first spawn on <c>battle.ready</c>, death → 3 000 ms prepare → 4 000 ms spawn → the phantom until the server
/// activates it 3 000 ms later (<c>K/commands/handlers/BattleHandler.kt:151-172</c>), the round finish and restart
/// (BattlefieldModel.java:206-234, TankKillModel.java:142-200), and the repair kit riding on it.
/// </summary>
public sealed class CombatLifecycleTests
{
    private const string Battle = "battle";
    private const string Player = "player";
    private const string Enemy = "enemy";
    private static readonly SpawnPoint Point = new(new Vector3Dto(1.5, 2.0, -3.0), 0.75);
    private readonly FakeTimeProvider _clock = new();
    private readonly CombatService _combat;
    private readonly List<(string BattleId, string PlayerId)> _chosen = [];

    public CombatLifecycleTests()
    {
        _combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        _combat.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 1_000));
        _combat.SeedCombatant(Battle, Enemy, new CombatLoadout("smoky", 0, "titan", 0, 1_000));
    }

    [Fact]
    public void SimultaneousJoinsReserveDistinctPoints_AndRepeatedRespawnsKeepServerPositions()
    {
        SpawnPoint[] points = [new(new(0, 0, 0), 0), new(new(30, 0, 0), 1)];
        // What a clearance rule would be: the first point no other tank holds (a pending prepare holds its point too).
        SpawnPoint? ChooseSafe(string battle, string player)
        {
            var held = _combat.SpawnOccupants(battle).Where(o => o.PlayerId != player).Select(o => o.Point.Position).ToArray();
            return points.FirstOrDefault(p => !held.Contains(p.Position));
        }
        foreach (var player in new[] { Player, Enemy })
        {
            _combat.AwaitFirstSpawn(Battle, player);
            _combat.MarkReady(Battle, player);
        }
        _clock.AdvanceMilliseconds(1);
        var prepares = _combat.TickRespawns(ChooseSafe).Prepares;
        Assert.Equal(2, prepares.Length);
        Assert.NotEqual(prepares[0].Payload.Position, prepares[1].Payload.Position);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        var spawns = _combat.TickRespawns(ChooseSafe).Respawns;
        Assert.Equal(2, spawns.Length);
        foreach (var spawn in spawns)
            Assert.Equal(prepares.Single(p => p.PlayerId == spawn.State.PlayerId).Payload.Position, spawn.State.Position);
        // A tank with no received pose still occupies the point the server just assigned.
        Assert.All(_combat.SpawnOccupants(Battle), o => Assert.True(o.OnField));
        for (var life = 0; life < 3; life++)
        {
            _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs);
            Assert.Contains(_combat.TickRespawns(ChooseSafe).Activations, a => a.Payload.PlayerId == Player);
            Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, Player));
            Assert.NotNull(_combat.SelfDestruct(Player));
            _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
            var next = Assert.Single(_combat.TickRespawns(ChooseSafe).Respawns);
            Assert.NotEqual(spawns.Single(s => s.State.PlayerId == Enemy).State.Position, next.State.Position);
        }
    }

    [Fact]
    public void OccupiedPrepareAndNewlyBlockedPlacementRetryWithoutSendingFallbackCoordinates()
    {
        _combat.AwaitFirstSpawn(Battle, Player);
        _combat.MarkReady(Battle, Player);
        _clock.AdvanceMilliseconds(1);
        Assert.True(_combat.TickRespawns((_, _) => null).IsEmpty);
        Assert.Equal(TankLifeState.Joining, _combat.LifeStateOf(Battle, Player));
        _clock.AdvanceMilliseconds(CombatService.OccupiedSpawnRetryMs);
        Assert.Single(_combat.TickRespawns((_, _) => Point).Prepares);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        Assert.True(_combat.TickRespawns((_, _) => Point, (_, _, _) => false).IsEmpty);
        Assert.Empty(_combat.SpawnOccupants(Battle));
        Assert.Equal(TankLifeState.Joining, _combat.LifeStateOf(Battle, Player));
        _clock.AdvanceMilliseconds(CombatService.OccupiedSpawnRetryMs);
        Assert.Single(_combat.TickRespawns((_, _) => Point).Prepares);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        Assert.Equal(Point.Position, Assert.Single(_combat.TickRespawns((_, _) => Point, (_, _, _) => true).Respawns).State.Position);
    }

    [Fact]
    public void FinishedRoundReleasesPendingSpawnReservations()
    {
        _combat.AwaitFirstSpawn(Battle, Player);
        _combat.MarkReady(Battle, Player);
        _clock.AdvanceMilliseconds(1);
        Assert.Single(Tick().Prepares);
        Assert.Single(_combat.SpawnOccupants(Battle));
        _combat.FinishBattle(Battle);
        Assert.Empty(_combat.SpawnOccupants(Battle));
    }

    // ── the first spawn ──────────────────────────────────────────────────────────

    [Fact]
    public async Task FirstSpawn_WaitsForReady_PreparesOneMillisecondLater_AndSpawnsFourSecondsAfterThat()
    {
        Assert.Equal(4_000, CombatService.RespawnSpawnDelayMs);
        _combat.AwaitFirstSpawn(Battle, Player);
        Assert.Equal(TankLifeState.Joining, _combat.LifeStateOf(Battle, Player));
        _clock.AdvanceSeconds(20);

        // Not on the field: it cannot be hit and cannot fire, and no clock runs until the client is ready.
        Assert.Empty((await Hit(Player)).Damaged);
        Assert.Equal(ErrorCodes.NotAlive, (await Shoot(Player)).ErrorCode);
        Assert.True(Tick().IsEmpty);

        Assert.True(_combat.MarkReady(Battle, Player));
        Assert.False(_combat.MarkReady(Battle, Player)); // a second ready schedules nothing
        Assert.True(Tick().IsEmpty);
        _clock.AdvanceMilliseconds(CombatService.FirstSpawnPrepareDelayMs);
        var first = Tick();
        var prepare = Assert.Single(first.Prepares);
        Assert.Empty(first.Respawns);
        Assert.Equal(Player, prepare.PlayerId);
        Assert.Equal(1, prepare.Payload.Incarnation);
        Assert.Equal(Point.Position, prepare.Payload.Position);
        Assert.Equal(Point.Yaw, prepare.Payload.Yaw);
        Assert.Equal((Battle, Player), Assert.Single(_chosen));

        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs - 1);
        Assert.True(Tick().IsEmpty);
        _clock.AdvanceMilliseconds(1);
        var spawn = Assert.Single(Tick().Respawns).State;
        Assert.Equal(Player, spawn.PlayerId);
        Assert.Equal(1, spawn.Incarnation);
        Assert.Equal(1_000, spawn.Health);
        Assert.Equal(1_000, spawn.MaxHealth);
        Assert.Equal(Point.Position, spawn.Position);
        Assert.Equal(Point.Yaw, spawn.Yaw);
        Assert.Equal(CombatService.ActivationDelayMs, spawn.ActivationDelayMs);
        Assert.Equal("smoky", spawn.Loadout!.TurretId);
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Player));
        Assert.True(Tick().IsEmpty);
    }

    [Fact]
    public async Task AJoinAnnouncedBeforeTheCombatStateExists_StillStartsJoining()
    {
        const string Late = "late";
        _combat.AwaitFirstSpawn(Battle, Late);
        await _combat.EnsureCombatantAsync(Battle, Late, CancellationToken.None);
        Assert.Equal(TankLifeState.Joining, _combat.LifeStateOf(Battle, Late));
        Assert.False(_combat.TryGetCombatant(Late)!.IsAlive);

        // …but only for the battle it was announced for, and only once.
        const string Other = "other";
        _combat.AwaitFirstSpawn("somewhere-else", Other);
        await _combat.EnsureCombatantAsync(Battle, Other, CancellationToken.None);
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, Other));
    }

    [Fact]
    public void WithoutAChooser_ThePrepareAndTheSpawnCarryNoPosition()
    {
        _combat.AwaitFirstSpawn(Battle, Player);
        _combat.MarkReady(Battle, Player);
        _clock.AdvanceMilliseconds(1);
        var prepare = Assert.Single(_combat.TickRespawns().Prepares);
        Assert.Null(prepare.Payload.Position);
        Assert.Null(prepare.Payload.Yaw);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        var spawn = Assert.Single(_combat.TickRespawns().Respawns).State;
        Assert.Null(spawn.Position);
        Assert.Null(spawn.Yaw);
    }

    // ── death and respawn ────────────────────────────────────────────────────────

    [Fact]
    public void RespawnTimeline_IsRscs_PrepareAtThree_SpawnAtSeven_ActiveAtTen()
    {
        // Owner decision r11 of 2026-10-18, RSC's timeline: the wreck goes and the spawn is prepared 3 000 ms after the death
        // (AS/alternativa/tanks/models/tank/TankModel.as:1098; AS/alternativa/tanks/models/tank/spawn/Nava.as:56-61 → readyToSpawn
        // → K/commands/handlers/BattleHandler.kt:151-156); the fly camera's 3 000 ms (AS/alternativa/tanks/models/battle/battlefield/
        // BattlefieldModel.as:171; AS/alternativa/tanks/models/tank/spawn/Pipujic.as:30-32) and the server's delay(1000)
        // (BattleHandler.kt:167) put the tank on the field 7 000 ms after the death, and the server activates it 3 000 ms later on
        // its own clock (BattleHandler.kt:170-172).
        Assert.Equal(3_000, CombatService.RespawnPrepareDelayMs);
        Assert.Equal(4_000, CombatService.RespawnSpawnDelayMs);
        Assert.Equal(7_000, CombatService.RespawnDelayMs);
        Assert.Equal(3_000, CombatService.ActivationDelayMs);
        Assert.Equal(3_000, CombatService.DeathPresentationMs);

        var killed = Assert.IsType<CombatKill>(_combat.SelfDestruct(Player));
        Assert.Equal(7_000, killed.RespawnInMs);
        _clock.AdvanceMilliseconds(2_999);
        Assert.True(Tick().IsEmpty);
        _clock.AdvanceMilliseconds(1);                       // t = 3 000
        Assert.Single(Tick().Prepares);
        _clock.AdvanceMilliseconds(3_999);
        Assert.True(Tick().IsEmpty);
        _clock.AdvanceMilliseconds(1);                       // t = 7 000
        var spawn = Assert.Single(Tick().Respawns).State;
        Assert.Equal(3_000, spawn.ActivationDelayMs);
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Player));
        _clock.AdvanceMilliseconds(2_999);
        Assert.True(Tick().IsEmpty);
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Player));
        _clock.AdvanceMilliseconds(1);                       // t = 10 000
        var activation = Assert.Single(Tick().Activations);
        Assert.Equal(new CombatActivation(Battle, new BattleActivatedPayload(Player, spawn.Incarnation)), activation);
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, Player));
        Assert.True(Tick().IsEmpty);                         // once
    }

    [Fact]
    public void Death_PreparesAtThreeSeconds_AndRespawnsAtSeven_WithTheNextIncarnation()
    {
        var killed = Assert.IsType<CombatKill>(_combat.SelfDestruct(Player));
        Assert.Null(killed.KillerId);
        Assert.Equal(CombatService.RespawnDelayMs, killed.RespawnInMs);
        Assert.Null(_combat.SelfDestruct(Player)); // dead: a second one is refused
        Assert.Equal(new CombatCounters(0, 1, 0), _combat.GetCounters(Player));
        Assert.Equal(TankLifeState.Dead, _combat.LifeStateOf(Battle, Player));

        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs - 1);
        Assert.True(Tick().IsEmpty);
        _clock.AdvanceMilliseconds(1);
        var prepare = Assert.Single(Tick().Prepares);
        Assert.Equal(Player, prepare.PlayerId);
        Assert.Equal(1, prepare.Payload.Incarnation);

        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs - 1);
        Assert.True(Tick().IsEmpty);
        _clock.AdvanceMilliseconds(1);
        var spawn = Assert.Single(Tick().Respawns).State;
        Assert.Equal(1, spawn.Incarnation);
        Assert.Equal(1_000, spawn.Health);
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Player));
        Assert.Equal(new CombatCounters(0, 1, 0), _combat.GetCounters(Player));
    }

    [Fact]
    public void TheSpawnIsDueFourSecondsAfterThePrepareWasDue_EvenWhenTheTickRanLate()
    {
        _combat.SelfDestruct(Player);
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs - 1); // one very late tick runs the prepare
        Assert.Single(Tick().Prepares);
        _clock.AdvanceMilliseconds(1);
        Assert.Single(Tick().Respawns); // 7 000 ms after the death, not 4 000 ms after the late tick
    }

    [Fact]
    public void ThePrepareAndTheSpawnCanBothFallIntoOneTick_PrepareFirst()
    {
        _combat.SelfDestruct(Player);
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs + 500);
        var tick = Tick();
        Assert.Single(tick.Prepares);
        Assert.Single(tick.Respawns);
        Assert.Equal(tick.Prepares[0].Payload.Incarnation, tick.Respawns[0].State.Incarnation);
    }

    [Fact]
    public async Task ADeadTankCannotBeHitFireOrRepair()
    {
        _combat.SelfDestruct(Player);
        Assert.Empty((await Hit(Player)).Damaged);
        Assert.Equal(ErrorCodes.NotAlive, (await Shoot(Player)).ErrorCode);
        Assert.Equal(ErrorCodes.NotAlive, ReserveRepair(out _));
    }

    // ── the phantom and its activation ───────────────────────────────────────────

    [Fact]
    public async Task Newcome_CannotFireBeHitOrRepaired_UntilTheServerActivatesIt()
    {
        var incarnation = SpawnNewcome(Player);
        Assert.Empty((await Hit(Player)).Damaged);
        Assert.Equal(ErrorCodes.NotAlive, (await Shoot(Player)).ErrorCode);
        Assert.Equal(ErrorCodes.NotAlive, ReserveRepair(out _));
        Assert.False(_combat.IsActive(Battle, Player));

        // Nothing is asked of the client: RSC's activate_tank request has no handler (K/commands/CommandName.kt:220); the
        // server activates the phantom it spawned 3 000 ms later (K/commands/handlers/BattleHandler.kt:170-171).
        _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs - 1);
        Assert.True(Tick().IsEmpty);
        Assert.Empty((await Hit(Player)).Damaged);
        Assert.Equal(ErrorCodes.NotAlive, (await Shoot(Player)).ErrorCode);
        Assert.Equal(ErrorCodes.NotAlive, ReserveRepair(out _));
        _clock.AdvanceMilliseconds(1);
        var activation = Assert.Single(Tick().Activations);
        Assert.Equal(new BattleActivatedPayload(Player, incarnation), activation.Payload);

        Assert.True(_combat.IsActive(Battle, Player));
        Assert.Single((await Hit(Player)).Damaged);
        Assert.Null((await Shoot(Player)).ErrorCode);
    }

    [Fact]
    public void ANewcomeThatDiesOrIsRestartedDuringItsPhantom_IsNeverActivated()
    {
        // The activation belongs to the life it was due for: RSC's readyToSpawn activates the tank it has just spawned
        // (K/commands/handlers/BattleHandler.kt:163-171; BattleTank.activate, K/battles/BattleTank.kt:64-77), so a phantom taken
        // off the field — by a death, or by a round restart in another battle — is activated only ActivationDelayMs after its
        // NEXT spawn, as that spawn's incarnation.
        const string Other = "other-battle";
        const string Restarted = "restarted";
        _combat.SeedCombatant(Other, Restarted, new CombatLoadout("smoky", 0, "titan", 0, 1_000));
        foreach (var (battle, player) in new[] { (Battle, Player), (Other, Restarted) })
        {
            _combat.AwaitFirstSpawn(battle, player);
            Assert.True(_combat.MarkReady(battle, player));
        }

        _clock.AdvanceMilliseconds(CombatService.FirstSpawnPrepareDelayMs);
        Assert.Equal(2, Tick().Prepares.Length);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        Assert.Equal(2, Tick().Respawns.Length);             // two phantoms, spawned at t = 0

        _clock.AdvanceMilliseconds(1_000);
        Assert.NotNull(_combat.SelfDestruct(Player));
        Assert.True(_combat.FinishBattle(Other));
        _combat.RestartBattle(Other);

        // Every 50 ms pass until both are back on the field and 3 000 ms past it.
        var respawns = new List<(int AtMs, CombatRespawn Respawn)>();
        var activations = new List<(int AtMs, CombatActivation Activation)>();
        const int back = 1_000 + CombatService.RespawnDelayMs;
        for (var at = 1_050; at <= back + CombatService.ActivationDelayMs + 1_000; at += 50)
        {
            _clock.AdvanceMilliseconds(50);
            var tick = Tick();
            respawns.AddRange(tick.Respawns.Select(r => (at, r)));
            activations.AddRange(tick.Activations.Select(a => (at, a)));
        }

        Assert.Equal(2, respawns.Count);
        Assert.All(respawns, r => Assert.Equal(back, r.AtMs));
        Assert.Equal(2, activations.Count);
        Assert.All(activations, a => Assert.Equal(back + CombatService.ActivationDelayMs, a.AtMs));
        Assert.Equal(
            respawns.Select(r => (r.Respawn.BattleId, r.Respawn.State.PlayerId, r.Respawn.State.Incarnation)).OrderBy(r => r.PlayerId),
            activations.Select(a => (a.Activation.BattleId, a.Activation.Payload.PlayerId, a.Activation.Payload.Incarnation))
                .OrderBy(a => a.PlayerId));
    }

    [Fact]
    public void SelfDestruct_IsAllowedWhileNewcome_AndRefusedWhileJoining()
    {
        SpawnNewcome(Player);
        Assert.NotNull(_combat.SelfDestruct(Player));

        _combat.AwaitFirstSpawn(Battle, Enemy);
        Assert.Null(_combat.SelfDestruct(Enemy));
    }

    [Fact]
    public async Task Death_ClearsTheRepairCooldown_LikeTheReferenceClearEffects()
    {
        await Hit(Player);
        UseRepair();
        Assert.Equal(ErrorCodes.TooSoon, ReserveRepair(out _));
        _combat.SelfDestruct(Player);

        var incarnation = SpawnAfterDeath();
        _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs);
        Assert.Equal(incarnation, Assert.Single(Tick().Activations).Payload.Incarnation);
        await Hit(Player);
        Assert.Null(ReserveRepair(out _)); // 10 s after a 30 s cooldown started
    }

    // ── round finish and restart ─────────────────────────────────────────────────

    [Fact]
    public async Task Restart_TakesEveryoneOffTheFieldWithoutADeath_AndRespawnsThemThroughThreePlusFour()
    {
        _combat.SelfDestruct(Enemy);
        Assert.Equal(new CombatCounters(0, 1, 0), _combat.GetCounters(Enemy));
        const string Loading = "loading";
        _combat.AwaitFirstSpawn(Battle, Loading);
        await _combat.EnsureCombatantAsync(Battle, Loading, CancellationToken.None);

        var states = _combat.RestartBattle(Battle);

        Assert.Equal(3, states.Length);
        var player = Assert.Single(states, s => s.PlayerId == Player);
        Assert.Equal(TankLifeStates.Dead, player.State);
        Assert.False(player.Alive);
        Assert.Equal(CombatService.RespawnDelayMs, player.RespawnInMs);
        Assert.Equal(TankLifeStates.Joining, Assert.Single(states, s => s.PlayerId == Loading).State);
        // No death is counted and every counter starts again.
        Assert.Equal(CombatCounters.Empty, _combat.GetCounters(Player));
        Assert.Equal(CombatCounters.Empty, _combat.GetCounters(Enemy));

        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs);
        Assert.Equal(2, Tick().Prepares.Length);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        var respawns = Tick().Respawns;
        Assert.Equal(2, respawns.Length);
        Assert.All(respawns, r => Assert.Equal(1_000, r.State.Health));
        Assert.Equal(TankLifeState.Joining, _combat.LifeStateOf(Battle, Loading));
    }

    /// <summary>
    /// Owner report of 2026-10-03: a dead tank is between lives (what the bot fill takes a seat from or re-equips) only once
    /// every client has shown its death — the wreck, which stands and fades out over its last 0.5 s (r5, RSC Nava.as:56-61):
    /// <see cref="CombatService.DeathPresentationMs"/>, the client's CORPSE_SECONDS. A restart's death showed nothing, a
    /// joining tank is between lives at once, a newcome one never.
    /// </summary>
    [Fact]
    public void BetweenLives_IsJoiningOrADeathShownOut_NeverANewcome()
    {
        Assert.False(_combat.IsBetweenLives(Battle, Player));
        Assert.Null(_combat.DeathAgeMs(Battle, Player));
        Assert.NotNull(_combat.SelfDestruct(Player));
        Assert.Equal(0, _combat.DeathAgeMs(Battle, Player));
        _clock.AdvanceMilliseconds(CombatService.DeathPresentationMs - 1);
        Assert.False(_combat.IsBetweenLives(Battle, Player));
        _clock.AdvanceMilliseconds(1);
        Assert.True(_combat.IsBetweenLives(Battle, Player));
        Assert.Equal(CombatService.DeathPresentationMs, _combat.DeathAgeMs(Battle, Player));

        Assert.NotNull(_combat.SelfDestruct(Enemy));
        _combat.RestartBattle(Battle);
        Assert.Equal(TankLifeState.Dead, _combat.LifeStateOf(Battle, Enemy));
        Assert.Null(_combat.DeathAgeMs(Battle, Enemy));
        Assert.True(_combat.IsBetweenLives(Battle, Enemy));

        _combat.SetLifeStateForTests(Battle, Player, TankLifeState.Newcome);
        Assert.False(_combat.IsBetweenLives(Battle, Player));
        _combat.AwaitFirstSpawn(Battle, Player);
        Assert.True(_combat.IsBetweenLives(Battle, Player));
    }

    [Fact]
    public void FinishBattle_CancelsPendingRespawns_AndADeathDuringItWaitsForTheRestart()
    {
        _combat.SelfDestruct(Player);
        Assert.True(_combat.FinishBattle(Battle));
        Assert.False(_combat.FinishBattle(Battle));
        Assert.True(_combat.IsBattleFinished(Battle));
        _clock.AdvanceSeconds(20);
        Assert.True(Tick().IsEmpty);

        var late = Assert.IsType<CombatKill>(_combat.SelfDestruct(Enemy));
        Assert.Equal(0, late.RespawnInMs); // nothing is scheduled while the round is over
        Assert.True(Tick().IsEmpty);

        _combat.RestartBattle(Battle);
        Assert.False(_combat.IsBattleFinished(Battle));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Equal(2, Tick().Respawns.Length);
    }

    [Fact]
    public void AReadyDuringTheFinishedRound_SpawnsWithTheRestart()
    {
        _combat.FinishBattle(Battle);
        _combat.AwaitFirstSpawn(Battle, Player);
        Assert.False(_combat.MarkReady(Battle, Player));
        _clock.AdvanceSeconds(10);
        Assert.True(Tick().IsEmpty);
        _combat.RestartBattle(Battle);
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Contains(Tick().Respawns, r => r.State.PlayerId == Player);
    }

    // ── bookkeeping ──────────────────────────────────────────────────────────────

    [Fact]
    public async Task Leaving_CancelsHealthAndRespawnTimers_AndRejoinStartsFresh()
    {
        await Hit(Player);
        UseRepair();
        Assert.True(_combat.Forget(Player));
        Assert.Empty(_combat.TickRepairs());
        _combat.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 1_000));
        _combat.SelfDestruct(Player);
        _combat.Forget(Player);
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.True(Tick().IsEmpty);
        Assert.Null(_combat.TryGetCombatant(Player));
    }

    [Fact]
    public void ALeaveBetweenThePrepareAndTheSpawn_SpawnsNothing()
    {
        _combat.SelfDestruct(Player);
        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs);
        Assert.Single(Tick().Prepares);
        _combat.Forget(Player);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        Assert.True(Tick().IsEmpty);
    }

    [Fact]
    public void ForgetBattle_DropsTheFinishedFlagAndPendingJoins()
    {
        _combat.FinishBattle(Battle);
        _combat.AwaitFirstSpawn(Battle, "pending");
        Assert.Equal(2, _combat.ForgetBattle(Battle));
        Assert.False(_combat.IsBattleFinished(Battle));
        // A battle with the same id later is not finished, and the old pending join does not follow the player there.
        _combat.SeedCombatant(Battle, "pending", new CombatLoadout("smoky", 0, "titan", 0, 1_000));
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, "pending"));
    }

    [Fact]
    public void Snapshot_ReportsStateIncarnationAndBothClocks()
    {
        _combat.AwaitFirstSpawn(Battle, Player);
        _combat.SelfDestruct(Enemy);
        var states = _combat.SnapshotBattle(Battle, [Player, Enemy]);
        var joining = Assert.Single(states, s => s.PlayerId == Player);
        Assert.False(joining.Alive);
        Assert.Equal(TankLifeStates.Joining, joining.State);
        Assert.Equal(0, joining.RespawnInMs);
        var dead = Assert.Single(states, s => s.PlayerId == Enemy);
        Assert.False(dead.Alive);
        Assert.Equal(TankLifeStates.Dead, dead.State);
        Assert.Equal(0, dead.Health);
        Assert.Equal(1, dead.Incarnation);
        Assert.Equal(CombatService.RespawnDelayMs, dead.RespawnInMs);

        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Tick();
        _clock.AdvanceMilliseconds(1_000);
        var newcome = Assert.Single(_combat.SnapshotBattle(Battle, [Enemy]));
        Assert.True(newcome.Alive);
        Assert.Equal(TankLifeStates.Newcome, newcome.State);
        Assert.Equal(CombatService.ActivationDelayMs - 1_000, newcome.ActivationInMs);

        var stillJoining = Assert.Single(_combat.SnapshotBattle(Battle, [Player, "nobody"]));
        Assert.Equal(TankLifeStates.Joining, stillJoining.State);
    }

    // ── repair kit (HealthEffect.java) ───────────────────────────────────────────

    [Fact]
    public async Task Repair_ChangesRealHp_AndTheNextHitUsesTheRepairedValue()
    {
        // smoky m0's top roll is 330 (2018 wiki smoky M0 "Max damage"), on a 1 000 HP tank; the kit heals 20 a tick (200 HP a second).
        await Hit(Player);
        Assert.Equal(670, _combat.TryGetCombatant(Player)!.Health);
        UseRepair();
        var heal = Assert.Single(_combat.TickRepairs()).Heal;
        Assert.Equal(20, heal.Amount);
        Assert.Equal(690, heal.Health);
        Assert.Equal(360, Assert.Single((await Hit(Player)).Damaged).Health); // 690 − 330: the hit reads the repaired value
        _clock.AdvanceMilliseconds(100);
        Assert.Equal(380, Assert.Single(_combat.TickRepairs()).Heal.Health);
        _clock.AdvanceMilliseconds(100);
        Assert.Equal(400, Assert.Single(_combat.TickRepairs()).Heal.Health);
    }

    [Fact]
    public async Task Repair_ReservesOnce_AndAnInventoryFailureReleasesTheReservation()
    {
        await Hit(Player);
        Assert.Null(ReserveRepair(out var first));
        Assert.Equal(ErrorCodes.TooSoon, ReserveRepair(out _)); // one open reservation per player (design D36)
        _combat.ReleaseSupply(first!);
        Assert.Null(ReserveRepair(out var second));
        Assert.NotNull(_combat.CommitSupply(second!, Held, parkour: false));
        Assert.Equal(ErrorCodes.TooSoon, ReserveRepair(out _));
        // The repair kit's own 30 s cooldown (ServerInventoryModel.as:88); the clock ends its 2 s effect meanwhile.
        _clock.AdvanceMilliseconds(SupplyRules.OwnCooldownMs(SupplyRules.RepairKitId));
        _combat.TickClocks();
        await Hit(Player);
        Assert.Null(ReserveRepair(out _));
    }

    [Fact]
    public async Task Death_CancelsRepair_AndStaleInventoryCompletionCannotHealANewLife()
    {
        await Hit(Player);
        Assert.Null(ReserveRepair(out var reservation));
        _combat.SelfDestruct(Player);
        Assert.Null(_combat.CommitSupply(reservation!, Held, parkour: false)); // the unit is spent, nothing starts
        Assert.Empty(_combat.TickRepairs());
        Assert.Equal(0, _combat.TryGetCombatant(Player)!.Health);
        Assert.Equal(ErrorCodes.NotAlive, ReserveRepair(out _));
    }

    [Fact]
    public void FullHealth_AndUnknownBattle_RefuseRepairWithoutAReservation()
    {
        Assert.Equal(ErrorCodes.HealthFull, ReserveRepair(out _));
        Assert.Equal(ErrorCodes.NotInBattle, _combat.ReserveSupply("another", Player, SupplyRules.RepairKitId, false, out _));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>What the player holds after a spend: one more repair kit (so no dependent cooldown is skipped).</summary>
    private static readonly IReadOnlyDictionary<string, int> Held = new Dictionary<string, int> { [SupplyRules.RepairKitId] = 1 };

    /// <summary>The first half of a repair kit use (supplies rebuild: <see cref="CombatService.ReserveSupply"/>).</summary>
    private string? ReserveRepair(out SupplyReservation? reservation)
        => _combat.ReserveSupply(Battle, Player, SupplyRules.RepairKitId, parkour: false, out reservation);

    /// <summary>A whole repair kit use: reserved and committed, as <see cref="BattleSupplyService"/> does after the spend.</summary>
    private void UseRepair()
    {
        Assert.Null(ReserveRepair(out var reservation));
        Assert.NotNull(_combat.CommitSupply(reservation!, Held, parkour: false));
    }

    private CombatLifecycleTick Tick() => _combat.TickRespawns((battleId, playerId) =>
    {
        _chosen.Add((battleId, playerId));
        return Point;
    });

    /// <summary>The real first-spawn sequence up to the phantom; returns its incarnation.</summary>
    private int SpawnNewcome(string playerId)
    {
        _combat.AwaitFirstSpawn(Battle, playerId);
        Assert.True(_combat.MarkReady(Battle, playerId));
        _clock.AdvanceMilliseconds(CombatService.FirstSpawnPrepareDelayMs);
        Assert.Single(Tick().Prepares);
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        return Assert.Single(Tick().Respawns).State.Incarnation;
    }

    /// <summary>A dead <see cref="Player"/> through 3 000 + 4 000 ms to the phantom; returns its incarnation.</summary>
    private int SpawnAfterDeath()
    {
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        return Assert.Single(Tick().Respawns).State.Incarnation;
    }

    private Task<CombatHitResult> Hit(string victim) => _combat.ResolveHitAsync(
        new CombatHitRequest(Battle, victim == Enemy ? Player : Enemy, "smoky", 0,
            [new CombatHitTarget(victim, new(0, 0, 0), 1, 0, false)], null), CancellationToken.None);

    private Task<CombatShotResult> Shoot(string shooter) => _combat.TryShootAsync(Battle, shooter, "smoky", 0,
        new(0, 0, 0), new(0, 0, 1), CancellationToken.None);

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(new CombatLoadout("smoky", 0, "titan", 0, 1_000));
    }
}
