using System.Collections.Immutable;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;

namespace Arena.Server.Battles;

/// <summary>
/// Where a tank is in its life (docs/BATTLE_LIFECYCLE.md "Respawn"). The reference's <c>TankState</c> has three values
/// (server-main/.../battles/tanks/TankState.java:4-6); <see cref="Joining"/> is the port's name for its initial
/// <c>newcome</c> before the first spawn (Tank.java:62), which the reference keeps apart only by the tank not being on
/// the field yet.
/// </summary>
public enum TankLifeState
{
    /// <summary>In the battle, not on the field yet: waiting for the client's <c>battle.ready</c> and the first spawn.</summary>
    Joining,

    /// <summary><c>suicide</c>: destroyed; the respawn clock (3 000 + 4 000 ms) is running unless the round is over.</summary>
    Dead,

    /// <summary><c>newcome</c>: on the field, semi-transparent, drives, cannot fire, cannot be hit or healed.</summary>
    Newcome,

    /// <summary><c>active</c>: a normal tank.</summary>
    Active,
}

public sealed record CombatRepairTick(string BattleId, CombatHeal Heal);

/// <summary>A <c>battle.spawn.prepare</c> owed to <paramref name="PlayerId"/> alone (TankRespawnScheduler.java:96, :102).</summary>
public sealed record CombatSpawnPrepare(string BattleId, string PlayerId, BattleSpawnPreparePayload Payload);

/// <summary>
/// A <c>battle.respawned</c> owed to the whole battle (TankRespawnScheduler.java:135-137). <paramref name="LoadoutChanged"/>:
/// the tank spawned with skins the garage gained since its last spawn
/// (<see cref="CombatService.RefreshLoadoutForSpawn"/>, docs/GARAGE_2017_2019_SPEC.md §6.7.4), so the roster row's
/// <c>loadout</c> is published again for those who join later.
/// </summary>
public sealed record CombatRespawn(string BattleId, BattleRespawnedPayload State, bool LoadoutChanged = false);

/// <summary>
/// A <c>battle.activated</c> owed to the whole battle: the server's own activation of a phantom
/// <see cref="CombatService.ActivationDelayMs"/> after its spawn (RSC <c>activate()</c> → <c>activate_tank</c> to the battle,
/// <c>K/battles/BattleTank.kt:64-77</c>).
/// </summary>
public sealed record CombatActivation(string BattleId, BattleActivatedPayload Payload);

/// <summary>
/// One pass of the respawn clock: the prepares to send to their owners, the spawns to broadcast and the activations to
/// broadcast, in that order.
/// </summary>
public sealed record CombatLifecycleTick(
    ImmutableArray<CombatSpawnPrepare> Prepares,
    ImmutableArray<CombatRespawn> Respawns,
    ImmutableArray<CombatActivation> Activations)
{
    public static CombatLifecycleTick Empty { get; } = new([], [], []);

    public bool IsEmpty => Prepares.IsDefaultOrEmpty && Respawns.IsDefaultOrEmpty && Activations.IsDefaultOrEmpty;
}

/// <summary>
/// One pass of the 50 ms combat clock (<see cref="CombatService.TickClocks"/>): what <see cref="CombatService.TickBurns"/>,
/// <see cref="CombatService.TickRepairs"/>, <see cref="CombatService.TickRespawns"/> and
/// <see cref="CombatService.TakeDueEquipmentChanges"/> would have returned, called in that order.
/// </summary>
public sealed record CombatClockTick(
    ImmutableArray<CombatBurnTick> Burns,
    ImmutableArray<CombatRepairTick> Repairs,
    CombatLifecycleTick Lifecycle,
    ImmutableArray<CombatEquipmentDue> EquipmentDue);

/// <summary>
/// Picks the spawn point of <paramref name="playerId"/> in <paramref name="battleId"/> — the hub's
/// <c>SpawnManager.getSpawnState</c> (<see cref="SpawnPointCatalog.Choose"/>), which needs the battle's map and the
/// player's team, both of which live in <see cref="BattleService"/>. Null means "no point for that map": the prepare
/// and the spawn then carry no position.
/// </summary>
public delegate SpawnPoint? CombatSpawnChooser(string battleId, string playerId);
public delegate bool CombatSpawnValidator(string battleId, string playerId, SpawnPoint? point);
public sealed record CombatSpawnOccupant(string PlayerId, int Incarnation, bool OnField, SpawnPoint Point);

/// <summary>
/// The respawn state machine of <see cref="CombatService"/> — the port of <c>TankRespawnScheduler</c>
/// (server-main/.../battles/timer/schedulers/runtime/TankRespawnScheduler.java) on RSC's timeline (owner decision r11 of
/// 2026-10-18, superseding the TankiVerse-parity timings of 2026-09-24; docs/BATTLE_LIFECYCLE.md "Respawn"; decisions R1,
/// R2, R6).
/// <para>
/// Death → <see cref="RespawnPrepareDelayMs"/> (3 000 ms: the wreck is gone, RSC <c>TankModel.as:1098</c>,
/// <c>Nava.as:56-61</c>) → the server picks the point and sends the dead player alone a <c>battle.spawn.prepare</c> →
/// <see cref="RespawnSpawnDelayMs"/> (4 000 ms: the fly camera's 3 000, <c>BattlefieldModel.as:171</c> /
/// <c>Pipujic.as:30-32</c>, and <c>delay(1000)</c>, <c>K/commands/handlers/BattleHandler.kt:167</c>) →
/// <c>battle.respawned</c> to everybody at full health, <see cref="TankLifeState.Newcome"/> → the server activates the
/// phantom <see cref="ActivationDelayMs"/> (3 000 ms) later on its own clock, whatever it overlaps, and broadcasts
/// <c>battle.activated</c> (<c>delay(3000)</c>, <c>newTank.activate()</c>, <c>BattleHandler.kt:170-171</c>). The first spawn
/// of a stay is the same sequence started by the client's <c>battle.ready</c> with <see cref="FirstSpawnPrepareDelayMs"/>
/// (1 ms) instead of 3 000 (<c>startRespawn(onlySpawn = true)</c>, TankRespawnScheduler.java:41); a round restart is it for
/// everybody at once, with no death counted (<see cref="RestartBattle"/>).
/// </para>
/// <para>
/// Everything runs on the hosted 50 ms clock (<c>BurnTicker</c> → <c>WebSocketHub.PublishCombatClocksAsync</c> →
/// <see cref="TickClocks"/>, or <see cref="TickRespawns"/>); nothing advances it lazily on another request. The spawn is due
/// exactly <see cref="RespawnSpawnDelayMs"/> after the prepare was DUE, not after the tick that ran it, so a late tick never
/// makes a respawn later than 7 000 ms plus one tick; the activation is due <see cref="ActivationDelayMs"/> after the
/// spawn ran.
/// </para>
/// <para>
/// Deliberate differences: one schedule per life (<c>startRespawn</c> puts a second task on top of a pending one,
/// TankRespawnScheduler.java:37-41; only the client's guard stops a double spawn there); a self-destruct of a tank that is
/// not on the field is refused (the reference's has no state check, BattlefieldPlayerController.java:111-114); and RSC's
/// two client round trips (<c>ready_to_respawn</c>, <c>ready_to_spawn</c>) and the hold of the spawn while a window is open
/// over the battle (<c>Pipujic.as:30</c>) are not ported — the server runs the timeline itself (ASSUMPTION A-S30). RSC's
/// client request <c>activate_tank</c> has no handler (<c>K/commands/CommandName.kt:220</c>), and neither has this server:
/// <c>battle.activate</c> is gone.
/// </para>
/// </summary>
public sealed partial class CombatService
{
    public const int OccupiedSpawnRetryMs = 250;
    private readonly object _respawnGate = new();

    /// <summary>Pending prepares reserve their point; newly spawned tanks retain a position before their first pose arrives.</summary>
    public CombatSpawnOccupant[] SpawnOccupants(string battleId)
    {
        lock (_gate)
            return _byPlayer.Values.Where(t => t.BattleId == battleId)
                .Select(t => (Tank: t, Point: t.IsAlive ? t.LastSpawn : t.PreparedSpawn))
                .Where(x => x.Point is not null)
                .Select(x => new CombatSpawnOccupant(x.Tank.PlayerId, x.Tank.Incarnation, x.Tank.IsAlive, x.Point!))
                .ToArray();
    }
    /// <summary>
    /// <c>startRespawn(player, onlySpawn = true)</c> schedules the first prepare 1 ms after the client asked
    /// (TankRespawnScheduler.java:41), so the first spawn follows 4 000 ms after loading (decision R2; RSC's first prepare at
    /// load stage 2, <c>K/battles/BattlePlayer.kt:322-327</c>).
    /// </summary>
    public const int FirstSpawnPrepareDelayMs = 1;

    /// <summary>
    /// How long a newcome tank stays a phantom: 3 000 ms after its spawn the server activates it on its own clock
    /// (<c>delay(3000)</c>, <c>newTank.activate()</c>, <c>K/commands/handlers/BattleHandler.kt:170-171</c>;
    /// <c>K/battles/BattleTank.kt:64-77</c>; owner decision r11 of 2026-10-18). <c>battle.respawned.activationDelayMs</c>
    /// carries it. It was TankiVerse's client-asked <c>invisible_time</c> of 3 500 ms (JSONUtils.java:703).
    /// </summary>
    public const int ActivationDelayMs = 3_000;

    // TankiVerse HealthEffect.java: 200 hull HP every 100 ms, up to 4,000 HP in two seconds. The rules live in SupplyRules
    // (supplies rebuild); these names stay for the callers that read them. The repair kit's 30 s cooldown is the supply
    // cooldown table's now (SupplyRules, CombatEffects.cs), not a constant of its own.
    public const int RepairTickMs = SupplyRules.RepairTickMs;
    public const int RepairHpPerTick = SupplyRules.RepairHpPerTick;
    public const int RepairDurationMs = SupplyRules.RepairEffectMs;

    /// <summary>Players whose join has been announced before they had combat state (the garage read failed at join).</summary>
    private readonly Dictionary<string, string> _pendingJoins = new(StringComparer.Ordinal);

    /// <summary>
    /// Battles whose round is over (the objective intermission): the reference's <c>battleFinish = true</c>, while which
    /// <c>respawnPlayer</c> returns at once (BattlefieldModel.java:299-301) and every pending respawn is cancelled
    /// (<c>cancelRespawn</c>, :229-232). <see cref="RestartBattle"/> ends it.
    /// </summary>
    private readonly HashSet<string> _finishedBattles = new(StringComparer.Ordinal);

    /// <summary>
    /// The player has just joined <paramref name="battleId"/> (the hub's <c>battle.join</c>): their tank is
    /// <see cref="TankLifeState.Joining"/> — in the battle, not on the field — until the client's <c>battle.ready</c>
    /// starts the first spawn. Applied to combat state that exists for that battle, or remembered for the moment it is
    /// created (<see cref="EnsureCombatantAsync"/> after a join whose garage read failed).
    /// </summary>
    public void AwaitFirstSpawn(string battleId, string playerId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        ArgumentException.ThrowIfNullOrWhiteSpace(playerId);
        lock (_gate)
        {
            if (_byPlayer.TryGetValue(playerId, out var tank) && tank.BattleId == battleId)
            {
                SetJoining(tank);
                _pendingJoins.Remove(playerId);
                return;
            }

            _pendingJoins[playerId] = battleId;
        }
    }

    /// <summary>
    /// <c>battle.ready</c>: the client has loaded the map (<c>get_init_data_local_tank</c>, BattlefieldModel.as:606-609 →
    /// BattlefieldModel.java:354-363). A joining tank starts its first spawn; anything else only records that the client
    /// is ready (a round restart spawns ready players). True when a spawn was scheduled.
    /// </summary>
    public bool MarkReady(string battleId, string playerId)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId) return false;
            tank.Ready = true;
            if (tank.State != TankLifeState.Joining) return false;
            return ScheduleRespawn(tank, _timeProvider.GetUtcNow().UtcDateTime, FirstSpawnPrepareDelayMs);
        }
    }

    /// <summary>
    /// True when the player's tank is an active tank of <paramref name="battleId"/> — decision R6: a joining, dead or
    /// phantom tank takes no flag, captures no point and picks up no bonus (CTFModel.java:43 needs <c>active</c>, the
    /// client gates DOM capture on it, Point.as:45, and a newcome tank has no <c>BONUS_WITH_TANK</c> collision group,
    /// TankModel.as:1453-1490).
    /// </summary>
    public bool IsActive(string battleId, string playerId)
    {
        lock (_gate)
        {
            return playerId is not null && _byPlayer.TryGetValue(playerId, out var tank)
                && tank.BattleId == battleId && tank.State == TankLifeState.Active;
        }
    }

    /// <summary>The player's life state in <paramref name="battleId"/>, or null when they hold no combat state there.</summary>
    public TankLifeState? LifeStateOf(string battleId, string playerId)
    {
        lock (_gate)
        {
            return playerId is not null && _byPlayer.TryGetValue(playerId, out var tank) && tank.BattleId == battleId
                ? tank.State
                : null;
        }
    }

    /// <summary>
    /// How long every client shows a death: RSC's wreck stands 3 000 ms after the kill — solid, a weapon target (owner decision
    /// r5) — fading out over its last 500 ms (<c>alpha = clamp((end − t) / 500, 0, 1)</c>) and removed at its end
    /// (<c>Nava(getTimer() + 3000)</c>, <c>AS/alternativa/tanks/models/tank/TankModel.as:1098</c>;
    /// <c>AS/alternativa/tanks/models/tank/spawn/Nava.as:56-61</c>) — the client's <c>PlayerTank.CORPSE_SECONDS</c> 3.0 s, where
    /// its <c>is_off_field()</c> turns true. Mirrored here, not sent: the two must change together. A standing wreck still
    /// counts in a railgun's pierce line (<see cref="PierceLineOf"/>).
    /// </summary>
    public const int DeathPresentationMs = 3_000;

    /// <summary>
    /// Milliseconds since the player's tank in <paramref name="battleId"/> was destroyed — the death every kill site shares
    /// (<see cref="BeginDeath"/>), the one each client shows with an explosion and a wreck — or null when the tank is not
    /// dead, or is dead with nothing shown: a round restart takes every tank off the field with no explosion
    /// (<see cref="RestartBattle"/>). Measured on the respawn clock's own time from the instant <see cref="BeginDeath"/>
    /// schedules the respawn from, and not read back from <see cref="Combatant.RespawnAtUtc"/>, which an occupied spawn point
    /// moves later (<see cref="OccupiedSpawnRetryMs"/>) and a finished round clears.
    /// </summary>
    public int? DeathAgeMs(string battleId, string playerId)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId
                || tank.State != TankLifeState.Dead || tank.DiedAtUtc is not { } diedAt)
                return null;
            return (int)Math.Clamp((_timeProvider.GetUtcNow().UtcDateTime - diedAt).TotalMilliseconds, 0, int.MaxValue);
        }
    }

    /// <summary>
    /// The tank is between lives with nothing of it on anybody's screen: joining (not on the field yet), or dead with its
    /// death shown in full — <see cref="DeathPresentationMs"/> after the kill, at once for a death that showed nothing
    /// (<see cref="DeathAgeMs"/> null). A newcome tank is on the field (half-transparent, driving) and is never between lives;
    /// neither is a dead one whose explosion or wreck is still playing. What the bot fill takes a seat from or re-equips
    /// (owner report of 2026-10-03: a bot whose seat went in the first 110 ms of its death died with no explosion).
    /// </summary>
    public bool IsBetweenLives(string battleId, string playerId)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId) return false;
            return tank.State == TankLifeState.Joining
                || (tank.State == TankLifeState.Dead && (tank.DiedAtUtc is not { } diedAt
                    || (_timeProvider.GetUtcNow().UtcDateTime - diedAt).TotalMilliseconds >= DeathPresentationMs));
        }
    }

    /// <summary>
    /// The round of <paramref name="battleId"/> is over — the reference's <c>battleFinish</c> (BattlefieldModel.java:206-234):
    /// every pending respawn is cancelled (<c>cancelRespawn</c>, :229-232) and none is scheduled until
    /// <see cref="RestartBattle"/> (<c>respawnPlayer</c> returns while finished, :299-301). A tank that dies meanwhile
    /// stays dead until the restart. Tanks on the field stay where they are. Idempotent; true the first time.
    /// </summary>
    public bool FinishBattle(string battleId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        lock (_gate)
        {
            if (!_finishedBattles.Add(battleId)) return false;
            // The round's results are read after this (WebSocketHub.FinishRound): open heal sessions are paid into it first.
            CloseHealSessions(battleId, _timeProvider.GetUtcNow().UtcDateTime);
            foreach (var tank in _byPlayer.Values.Where(t => t.BattleId == battleId))
            {
                CancelSchedule(tank);
            }

            return true;
        }
    }

    /// <summary>True while <paramref name="battleId"/>'s round is over (<see cref="FinishBattle"/> without a restart yet).</summary>
    public bool IsBattleFinished(string battleId)
    {
        lock (_gate)
        {
            return battleId is not null && _finishedBattles.Contains(battleId);
        }
    }

    /// <summary>
    /// A new round — <c>TankKillModel.battleRestart</c> (TankKillModel.java:142-200): every counter back to zero, and
    /// every tank that is in the game taken off the field with NO explosion and NO death counted, then respawned by the
    /// ordinary 3 000 + 4 000 ms sequence (<c>respawnPlayer(player, false)</c>, :191). Decision R2. A player still loading
    /// the map (joining, no <c>battle.ready</c> yet) is left joining: their own ready spawns them. Ends
    /// <see cref="FinishBattle"/>. Returns the battle's new combat states, which the caller broadcasts so every client
    /// removes the tanks (the reference client's <c>battleRestart</c>, BattlefieldModel.as:550-567).
    /// </summary>
    public ImmutableArray<BattleCombatStatePayload> RestartBattle(string battleId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        lock (_gate)
        {
            _finishedBattles.Remove(battleId);
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            // Experience earned in the round is already in the ledger; a heal session still open is paid before the reset.
            CloseHealSessions(battleId, now);
            var result = ImmutableArray.CreateBuilder<BattleCombatStatePayload>();
            foreach (var tank in _byPlayer.Values.Where(t => t.BattleId == battleId))
            {
                tank.RecentDamage.Clear();
                tank.IsAiming = tank.IsBurning = false;
                ClearTemperature(tank);
                QueueOverdrive(tank, 0);
                tank.OverdriveLastUtc = default;
                // supplies rebuild: battleRestart clears every tank's effects and locks (BattlefieldModel.java:142-155).
                ClearEffects(tank);
                tank.Kills = tank.Deaths = tank.Score = 0;
                tank.ResetWeaponClocks();
                if (tank.State != TankLifeState.Joining || tank.Ready)
                {
                    CancelSchedule(tank);
                    tank.State = TankLifeState.Dead;
                    // Taken off with no explosion, and every corpse with it: nothing of a death is on screen after this.
                    tank.DiedAtUtc = null;
                    tank.Health = 0.0;
                    ScheduleRespawn(tank, now, RespawnPrepareDelayMs);
                }

                result.Add(ToWire(tank, now));
            }

            return result.ToImmutable();
        }
    }

    public ImmutableArray<BattleCombatStatePayload> SnapshotBattle(string battleId, IReadOnlyCollection<string> members)
    {
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            return _byPlayer.Values.Where(t => t.BattleId == battleId && members.Contains(t.PlayerId))
                .Select(t => ToWire(t, now)).ToImmutableArray();
        }
    }

    /// <summary>
    /// One pass of the respawn clock: every phantom whose <see cref="ActivationDelayMs"/> is over becomes active and is
    /// returned for the battle, every prepare that is due picks its point through <paramref name="choose"/> and is returned
    /// for its owner, every spawn that is due puts its tank back on the field (newcome, full health) and is returned for the
    /// battle. <paramref name="choose"/> runs OUTSIDE this service's lock, because it reads <see cref="BattleService"/>, whose
    /// roster stamping reads this service (<see cref="GetCounters(string, string)"/>).
    /// </summary>
    public CombatLifecycleTick TickRespawns(CombatSpawnChooser? choose = null, CombatSpawnValidator? validate = null)
    {
        List<(Combatant Tank, int Incarnation)>? due = null;
        var spawnDue = false;
        ImmutableArray<CombatActivation>.Builder? activations = null;
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            foreach (var tank in _byPlayer.Values)
            {
                // One scan for every question (perf pass S5: the spawn question was a second scan, with a closure).
                ActivationStep(tank, now, ref activations);
                CheckRespawn(tank, now, ref due, ref spawnDue);
            }

            if (due is null && !spawnDue)
            {
                return activations is null ? CombatLifecycleTick.Empty : new CombatLifecycleTick([], [], activations.ToImmutable());
            }
        }

        return RunRespawns(due, choose, validate, takeEquipment: false, activations, out _);
    }

    /// <summary>
    /// One pass of the whole 50 ms combat clock — <see cref="TickBurns"/>, <see cref="TickRepairs"/>,
    /// <see cref="TickRespawns"/> and <see cref="TakeDueEquipmentChanges"/>, with the same results in the same order — in one
    /// scan of the combatants, and a second only when a respawn is due or a garage countdown is running (perf pass S5: the
    /// clock scanned every combatant on the server four to five times per pass and built two result lists whether anything
    /// was due or not). Every step touches only its own tank, so running them tank by tank gives what running them list by
    /// list gave; a garage change is still judged after that tank's respawn step, as it was. What the hub's
    /// <c>PublishCombatClocksAsync</c> calls.
    /// </summary>
    public CombatClockTick TickClocks(CombatSpawnChooser? choose = null, CombatSpawnValidator? validate = null)
    {
        ImmutableArray<CombatBurnTick>.Builder? burns = null;
        ImmutableArray<CombatRepairTick>.Builder? repairs = null;
        ImmutableArray<CombatActivation>.Builder? activations = null;
        List<(Combatant Tank, int Incarnation)>? due = null;
        var spawnDue = false;
        var equipmentPending = false;
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            foreach (var tank in _byPlayer.Values)
            {
                BurnStep(tank, now, ref burns);
                ThermalStep(tank, now);
                OverdriveStep(tank, now);
                RepairStep(tank, now, ref repairs);
                // 2015 ruleset: an Isida heal session is paid once the fire was released or no heal landed for a while.
                HealStep(tank, now);
                // supplies rebuild: the effects whose time is up end (battle.effect.ended "expired", drained by the hub).
                EffectStep(tank, now);
                ActivationStep(tank, now, ref activations);
                CheckRespawn(tank, now, ref due, ref spawnDue);
                equipmentPending |= tank.EquipmentChangeDueUtc is not null;
            }
        }

        var burnTicks = burns?.ToImmutable() ?? [];
        var repairTicks = repairs?.ToImmutable() ?? [];
        if (due is null && !spawnDue)
        {
            // No respawn step this pass: only a running garage countdown needs looking at.
            var activated = activations is null ? CombatLifecycleTick.Empty : new CombatLifecycleTick([], [], activations.ToImmutable());
            return new CombatClockTick(burnTicks, repairTicks, activated, equipmentPending ? TakeDueEquipmentChanges() : []);
        }

        var lifecycle = RunRespawns(due, choose, validate, takeEquipment: true, activations, out var equipment);
        return new CombatClockTick(burnTicks, repairTicks, lifecycle, equipment);
    }

    /// <summary>
    /// One tank's activation on the server clock (owner decision r11 of 2026-10-18): a phantom becomes active
    /// <see cref="ActivationDelayMs"/> after its spawn, whatever it overlaps — RSC's server activates the tank it has just
    /// spawned after <c>delay(3000)</c> (<c>K/commands/handlers/BattleHandler.kt:170-171</c> → <c>K/battles/BattleTank.kt:64-77</c>)
    /// and its client's own <c>activate_tank</c> request has no handler (<c>K/commands/CommandName.kt:220</c>). A tank that
    /// left the field during its phantom (a death, a restart, an equipment change) is not newcome any more and is activated
    /// only after its next spawn. Caller holds the gate.
    /// </summary>
    private static void ActivationStep(Combatant tank, DateTime now, ref ImmutableArray<CombatActivation>.Builder? activations)
    {
        if (tank.State != TankLifeState.Newcome || now < tank.SpawnedAtUtc.AddMilliseconds(ActivationDelayMs)) return;
        tank.State = TankLifeState.Active;
        (activations ??= ImmutableArray.CreateBuilder<CombatActivation>()).Add(
            new CombatActivation(tank.BattleId, new BattleActivatedPayload(tank.PlayerId, tank.Incarnation)));
    }

    /// <summary>Whether <paramref name="tank"/>'s prepare or spawn is due (<see cref="TickRespawns"/>'s first scan). Caller holds the gate.</summary>
    private static void CheckRespawn(Combatant tank, DateTime now, ref List<(Combatant Tank, int Incarnation)>? due, ref bool spawnDue)
    {
        if (tank.PrepareAtUtc is { } prepareAt && now >= prepareAt)
        {
            (due ??= []).Add((tank, tank.Incarnation));
        }

        if (tank.SpawnAtUtc is { } spawnAt && now >= spawnAt)
        {
            spawnDue = true;
        }
    }

    /// <summary>
    /// The rest of <see cref="TickRespawns"/> once something is due: the spawn points of the due prepares are chosen outside
    /// the lock, then the prepares are applied and every due spawn is run — and, for <see cref="TickClocks"/>
    /// (<paramref name="takeEquipment"/>), each tank's garage countdown is judged right after its spawn step
    /// (<see cref="TakeDueEquipmentChanges"/>'s step), in the same scan. <paramref name="activations"/> are the activations
    /// the first scan already ran (<see cref="ActivationStep"/>); they go out with the result.
    /// </summary>
    private CombatLifecycleTick RunRespawns(List<(Combatant Tank, int Incarnation)>? due, CombatSpawnChooser? choose,
        CombatSpawnValidator? validate,
        bool takeEquipment, ImmutableArray<CombatActivation>.Builder? activations,
        out ImmutableArray<CombatEquipmentDue> equipment)
    {
        // Choosers/validators read BattleService and MUST run outside _gate (roster lock order).
        // Serializing this phase makes each committed prepare visible to the next selection.
        lock (_respawnGate)
        {
            return RunRespawnsSerial(due, choose, validate, takeEquipment, activations, out equipment);
        }
    }

    private CombatLifecycleTick RunRespawnsSerial(List<(Combatant Tank, int Incarnation)>? due,
        CombatSpawnChooser? choose, CombatSpawnValidator? validate, bool takeEquipment,
        ImmutableArray<CombatActivation>.Builder? activations, out ImmutableArray<CombatEquipmentDue> equipment)
    {
        var prepares = ImmutableArray.CreateBuilder<CombatSpawnPrepare>();
        var respawns = ImmutableArray.CreateBuilder<CombatRespawn>();
        foreach (var (tank, incarnation) in due ?? [])
        {
            var point = choose?.Invoke(tank.BattleId, tank.PlayerId);
            lock (_gate)
            {
                // Still the same state object, the same life and still waiting for that prepare: a leave, a rejoin, a
                // restart or a finished round between the two locks drops it.
                if (!_byPlayer.TryGetValue(tank.PlayerId, out var current) || !ReferenceEquals(current, tank)
                    || tank.Incarnation != incarnation || tank.PrepareAtUtc is not { } prepareAt)
                {
                    continue;
                }

                if (choose is not null && point is null)
                {
                    tank.PrepareAtUtc = _timeProvider.GetUtcNow().UtcDateTime.AddMilliseconds(OccupiedSpawnRetryMs);
                    continue;
                }
                tank.PrepareAtUtc = null;
                tank.PreparedSpawn = point;
                tank.SpawnAtUtc = prepareAt.AddMilliseconds(RespawnSpawnDelayMs);
                prepares.Add(new CombatSpawnPrepare(tank.BattleId, tank.PlayerId,
                    new BattleSpawnPreparePayload(tank.Incarnation, point?.Position, point?.Yaw)));
            }
        }

        List<(Combatant Tank, int Incarnation, SpawnPoint? Point)> spawning;
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            spawning = _byPlayer.Values.Where(t => t.SpawnAtUtc is { } at && now >= at)
                .Select(t => (t, t.Incarnation, t.PreparedSpawn)).ToList();
        }
        foreach (var (tank, incarnation, point) in spawning)
        {
            var available = validate?.Invoke(tank.BattleId, tank.PlayerId, point) ?? true;
            lock (_gate)
            {
                if (!_byPlayer.TryGetValue(tank.PlayerId, out var current) || !ReferenceEquals(current, tank)
                    || tank.Incarnation != incarnation || tank.SpawnAtUtc is null || tank.PreparedSpawn != point)
                    continue;
                var now = _timeProvider.GetUtcNow().UtcDateTime;
                if (!available)
                {
                    CancelSchedule(tank);
                    tank.PrepareAtUtc = now.AddMilliseconds(OccupiedSpawnRetryMs);
                    continue;
                }
                SpawnStep(tank, now, respawns);
            }
        }
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            ImmutableArray<CombatEquipmentDue>.Builder? equipmentDue = null;
            foreach (var tank in _byPlayer.Values)
            {
                if (takeEquipment)
                {
                    EquipmentStep(tank, now, ref equipmentDue);
                }
            }

            equipment = equipmentDue?.ToImmutable() ?? [];
            return new CombatLifecycleTick(prepares.ToImmutable(), respawns.ToImmutable(), activations?.ToImmutable() ?? []);
        }
    }

    /// <summary>One tank's spawn step of <see cref="TickRespawns"/>: a due spawn puts it back on the field. Caller holds the gate.</summary>
    private void SpawnStep(Combatant tank, DateTime now, ImmutableArray<CombatRespawn>.Builder respawns)
    {
        if (tank.SpawnAtUtc is not { } spawnAt || now < spawnAt) return;
        tank.SpawnAtUtc = null;
        tank.State = TankLifeState.Newcome;
        tank.Health = tank.MaxHealth;
        tank.SpawnedAtUtc = now;
        tank.IsAiming = tank.IsBurning = false;
        ClearTemperature(tank);
        // The overdrive charge is NOT zeroed by a respawn (owner request of 2026-10-14); only the clock restarts, so the time
        // between the death and the first active tick is not counted.
        tank.OverdriveLastUtc = default;
        ClearRepair(tank);
        tank.ResetWeaponClocks();
        var point = tank.PreparedSpawn;
        tank.LastSpawn = point;
        tank.PreparedSpawn = null;
        var loadoutChanged = tank.LoadoutRefreshed;
        tank.LoadoutRefreshed = false;
        respawns.Add(new CombatRespawn(tank.BattleId, new BattleRespawnedPayload(
            tank.PlayerId, tank.Incarnation, tank.Health, tank.MaxHealth, point?.Position, point?.Yaw,
            ActivationDelayMs, tank.Loadout.ToWire()), loadoutChanged));
    }

    /// <summary>
    /// The repair kit's heal clock alone (the old lifecycle pass; <see cref="TickClocks"/> runs the same step for every
    /// tank): every running repair effect's due heal ticks, as <c>battle.healed</c>. An effect whose heal loop ended is ended
    /// too (its <c>battle.effect.ended</c> is queued, <see cref="TakeEffectEvents"/>).
    /// </summary>
    public ImmutableArray<CombatRepairTick> TickRepairs()
    {
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            ImmutableArray<CombatRepairTick>.Builder? result = null;
            foreach (var tank in _byPlayer.Values)
            {
                RepairStep(tank, now, ref result);
            }
            return result?.ToImmutable() ?? [];
        }
    }

    /// <summary>
    /// One tank's heal step — the repair kit's <c>HealthEffect</c> loop (HealthEffect.java:24-46): while the <c>repair_kit</c>
    /// effect runs, a heal of <see cref="RepairHpPerTick"/> every <see cref="RepairTickMs"/> starting at its start, a late
    /// clock catching up the ticks that fell inside the effect's time; the loop ends — and with it the effect
    /// (<c>deactivate()</c>, :39-41; <c>battle.effect.ended</c> "expired") — at the first heal that fails (full health, not an
    /// active tank: <c>healPlayer</c>, TankKillModel.java:185-205) or after <see cref="SupplyRules.RepairMaxTicks"/> heals
    /// (4 000 HP). A single test when no heal runs; the result list is created on the first heal (perf pass S5). Caller
    /// holds the gate.
    /// </summary>
    private void RepairStep(Combatant tank, DateTime now, ref ImmutableArray<CombatRepairTick>.Builder? result)
    {
        if (tank.RepairTicksRemaining <= 0)
        {
            return;
        }

        if (tank.Effects[EffectSlotRepair] is not { } effect)
        {
            // The effect was cleared (death, restart): the heal goes with it.
            tank.RepairTicksRemaining = 0;
            return;
        }

        while (tank.RepairTicksRemaining > 0 && now >= tank.NextRepairAtUtc && tank.NextRepairAtUtc < effect.EndsAtUtc)
        {
            if (!TryHeal(tank, tank.PlayerId, RepairHpPerTick, out var heal))
            {
                tank.RepairTicksRemaining = 0;
                break;
            }

            tank.RepairTicksRemaining--;
            tank.NextRepairAtUtc = tank.NextRepairAtUtc.AddMilliseconds(RepairTickMs);
            (result ??= ImmutableArray.CreateBuilder<CombatRepairTick>()).Add(new CombatRepairTick(tank.BattleId, heal));
        }

        if (tank.RepairTicksRemaining <= 0)
        {
            EndEffect(tank, EffectSlotRepair, EffectEndReasons.Expired);
        }
    }

    /// <summary>
    /// TEST SEAM ONLY (internal, <c>InternalsVisibleTo</c> the test project): puts the player's tank straight onto the
    /// field as an active tank, the state the full ready → 4 s → 3 s sequence ends in, so a WebSocket test about
    /// something else does not spend 7 s of real time on it. Creates the combat state first when there is none (a join
    /// whose garage read failed). Never called by the server.
    /// </summary>
    internal async Task SpawnActiveForTestsAsync(string battleId, string playerId, CancellationToken cancellationToken)
    {
        await EnsureCombatantAsync(battleId, playerId, cancellationToken).ConfigureAwait(false);
        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId) return;
            CancelSchedule(tank);
            tank.Ready = true;
            tank.Incarnation++;
            tank.State = TankLifeState.Active;
            tank.Health = tank.MaxHealth;
            tank.SpawnedAtUtc = _timeProvider.GetUtcNow().UtcDateTime;
        }
    }

    /// <summary>
    /// TEST SEAM ONLY (internal, <c>InternalsVisibleTo</c> the test project): sets the tank's health — so a test of what a kill
    /// pays (docs/EXPERIENCE_2015.md) can end a tank with one shot. Leaves its damage log alone. Never called by the server.
    /// </summary>
    internal void SetHealthForTests(string battleId, string playerId, double health)
    {
        lock (_gate)
        {
            if (_byPlayer.TryGetValue(playerId, out var tank) && tank.BattleId == battleId)
            {
                tank.Health = Math.Clamp(health, 0.0, tank.MaxHealth);
            }
        }
    }

    /// <summary>
    /// TEST SEAM ONLY (internal, <c>InternalsVisibleTo</c> the test project): puts the player's tank straight into
    /// <paramref name="state"/> (alive at full health for Newcome and Active), without its respawn clocks — for a test about
    /// what happens in that state. A newcome is spawned now, so the server activates it <see cref="ActivationDelayMs"/> later
    /// as it does every phantom (<see cref="ActivationStep"/>). Never called by the server.
    /// </summary>
    internal void SetLifeStateForTests(string battleId, string playerId, TankLifeState state)
    {
        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId) return;
            CancelSchedule(tank);
            tank.State = state;
            tank.Health = state is TankLifeState.Newcome or TankLifeState.Active ? tank.MaxHealth : 0.0;
            if (state == TankLifeState.Newcome) tank.SpawnedAtUtc = _timeProvider.GetUtcNow().UtcDateTime;
        }
    }

    /// <summary>
    /// TEST SEAM ONLY (internal, <c>InternalsVisibleTo</c> the test project): moves the player's last death
    /// <paramref name="milliseconds"/> into the past, so a test about what follows its presentation
    /// (<see cref="DeathPresentationMs"/>) does not spend 3 s of real time on it. Never called by the server.
    /// </summary>
    internal void BackdateDeathForTests(string battleId, string playerId, int milliseconds)
    {
        lock (_gate)
        {
            if (_byPlayer.TryGetValue(playerId, out var tank) && tank.BattleId == battleId && tank.DiedAtUtc is { } diedAt)
                tank.DiedAtUtc = diedAt.AddMilliseconds(-milliseconds);
        }
    }

    /// <summary>
    /// The death half every kill site shares (<c>TankKillModel.killTank</c> :229-231 and <c>respawnPlayer(kill)</c>,
    /// BattlefieldModel.java:311-325): the tank is dead, stops aiming and burning, its supplies' cooldowns are cleared
    /// (<c>clearEffects</c> empties <c>lockEffects</c>, BattlefieldPlayerController.java:351-358) and its respawn is
    /// scheduled. The caller counts the death and the kill. Returns the delay the kill message announces: 7 000 ms, or 0
    /// when the round is over and no respawn was scheduled.
    /// </summary>
    private int BeginDeath(Combatant tank, DateTime now)
    {
        // 2015 ruleset (CombatExperience.cs): a dead healer's heal session ends — lost, as the 2015 Isida guide has it, or
        // paid (Experience:IsidaHealLostOnDeath) — and a dead tank's damage log is spent: the next life owes nobody a share.
        if (tank.HealCenti > 0)
        {
            EndHealSessionAtDeath(tank, now);
        }

        tank.RecentDamage.Clear();
        tank.State = TankLifeState.Dead;
        tank.DiedAtUtc = now;
        tank.Health = 0.0;
        tank.IsAiming = false;
        tank.IsBurning = false;
        ClearTemperature(tank);
        // The overdrive charge is NOT zeroed by a death (owner request of 2026-10-14: "it must not reset on death"); it waits,
        // frozen, until the tank is active again (CombatService.OverdriveStep). The equipment change (ChangeLoadout) comes
        // through here too and keeps it as well.
        tank.OverdriveLastUtc = default;
        // supplies rebuild: clearEffects — every effect ends (battle.effect.ended "cleared"), locks and reservation go
        // (CombatEffects.cs). Every kill site, the self-destruct, the burn death, the mine kill and the equipment change
        // (ChangeLoadout → BeginDeath) come through here; each of those sites publishes the held ended lines after its own
        // kill line (WebSocketHub.OnTankOffFieldAsync).
        ClearEffects(tank, holdForKill: true);
        CancelSchedule(tank);
        return ScheduleRespawn(tank, now, RespawnPrepareDelayMs) ? RespawnDelayMs : 0;
    }

    /// <summary>
    /// <c>TankRespawnScheduler.startRespawn</c> (:26-47) with <c>incarnation++</c> (BattlefieldModel.java:324): the next
    /// life's prepare is due in <paramref name="delayMs"/>. Refused while a schedule is already pending — the reference
    /// puts a second task over the first, the bug the one-schedule rule exists to avoid — and while the round is over.
    /// </summary>
    private bool ScheduleRespawn(Combatant tank, DateTime now, int delayMs)
    {
        if (tank.PrepareAtUtc is not null || tank.SpawnAtUtc is not null) return false;
        if (_finishedBattles.Contains(tank.BattleId)) return false;
        tank.Incarnation++;
        tank.PrepareAtUtc = now.AddMilliseconds(delayMs);
        return true;
    }

    private static void CancelSchedule(Combatant tank)
    {
        tank.PrepareAtUtc = null;
        tank.SpawnAtUtc = null;
        tank.PreparedSpawn = null;
    }

    private void SetJoining(Combatant tank)
    {
        CancelSchedule(tank);
        tank.State = TankLifeState.Joining;
        tank.Ready = false;
        tank.IsAiming = tank.IsBurning = false;
        ClearTemperature(tank);
        QueueOverdrive(tank, 0);
        tank.OverdriveLastUtc = default;
        ClearEffects(tank); // supplies rebuild: a tank going back to joining carries no effect
    }

    /// <summary>A combatant created for a battle whose join was announced before it existed starts joining.</summary>
    private void ApplyPendingJoin(Combatant tank)
    {
        if (_pendingJoins.Remove(tank.PlayerId, out var battleId) && battleId == tank.BattleId)
        {
            SetJoining(tank);
        }
    }

    private void ForgetLifecycle(string? playerId)
    {
        if (playerId is not null) _pendingJoins.Remove(playerId);
    }

    private void ForgetBattleLifecycle(string battleId)
    {
        _finishedBattles.Remove(battleId);
        foreach (var doomed in _pendingJoins.Where(pair => pair.Value == battleId).Select(pair => pair.Key).ToArray())
        {
            _pendingJoins.Remove(doomed);
        }
    }

    /// <summary>Stops a heal still running (a spawn starts clean; the effect itself was cleared at the death).</summary>
    private static void ClearRepair(Combatant tank)
    {
        tank.RepairTicksRemaining = 0;
    }

    /// <summary>
    /// The phantom state: a <see cref="TankLifeState.Newcome"/> tank neither fires nor is hit, healed, repaired or burnt
    /// (TankKillModel.java:57-59, :188-190; BattlefieldPlayerController.java:184-200) until the server activates it,
    /// <see cref="ActivationDelayMs"/> after its spawn (<see cref="ActivationStep"/>; RSC spawn protection,
    /// <c>K/commands/handlers/BattleHandler.kt:170-171</c>). Kept under its old name so the guards written as
    /// <c>!IsAlive || IsProtected(...)</c> read "not an active tank".
    /// </summary>
    private static bool IsProtected(Combatant tank, DateTime now) => tank.State == TankLifeState.Newcome;

    private static string WireState(TankLifeState state) => state switch
    {
        TankLifeState.Joining => TankLifeStates.Joining,
        TankLifeState.Dead => TankLifeStates.Dead,
        TankLifeState.Newcome => TankLifeStates.Newcome,
        _ => TankLifeStates.Active,
    };

    private static BattleCombatStatePayload ToWire(Combatant tank, DateTime now)
    {
        var respawnInMs = tank.State == TankLifeState.Dead && tank.RespawnAtUtc is { } due
            ? Math.Max(0, (int)Math.Ceiling((due - now).TotalMilliseconds))
            : 0;
        var activationInMs = tank.State == TankLifeState.Newcome
            ? Math.Max(0, (int)Math.Ceiling((tank.SpawnedAtUtc.AddMilliseconds(ActivationDelayMs) - now).TotalMilliseconds))
            : 0;
        // `burning`: the vulcan's own overheat — a joiner sees the same flame the battle.temperature showed.
        return new BattleCombatStatePayload(tank.PlayerId, tank.Health, tank.MaxHealth, tank.IsAlive,
            WireState(tank.State), tank.Incarnation, respawnInMs, activationInMs, tank.Temperature,
            tank.IsBurning,
            tank.SlowFactor < 1.0 ? tank.SlowFactor : null); // RSC port: the freeze slow (docs/RSC_PORT_SPEC.md §4.7), CombatThermal.cs
    }

    /// <summary>The lifecycle half of <see cref="Combatant"/>.</summary>
    private sealed partial class Combatant
    {
        /// <summary>Where the tank is in its life. A combatant made outside a join (a test, a lazy first message) is active.</summary>
        public TankLifeState State { get; set; } = TankLifeState.Active;

        /// <summary>Newcome or active: on the field. What the pre-lifecycle code called alive.</summary>
        public bool IsAlive => State is TankLifeState.Newcome or TankLifeState.Active;

        /// <summary>The life the tank is on — the next one's while dead — and the pose stream's <c>incarnation</c>.</summary>
        public int Incarnation { get; set; }

        /// <summary>The client has sent <c>battle.ready</c> in this stay.</summary>
        public bool Ready { get; set; }

        /// <summary>When the pending prepare is due, or null.</summary>
        public DateTime? PrepareAtUtc { get; set; }

        /// <summary>When the pending spawn is due, or null.</summary>
        public DateTime? SpawnAtUtc { get; set; }

        /// <summary>The point the prepare picked, which the spawn uses; null before it (or for a map with no points).</summary>
        public SpawnPoint? PreparedSpawn { get; set; }
        public SpawnPoint? LastSpawn { get; set; }

        /// <summary>When the tank last went on the field (the activation clock).</summary>
        public DateTime SpawnedAtUtc { get; set; }

        /// <summary>When the tank was last destroyed (<see cref="BeginDeath"/>), or null since a death that showed nothing (a restart).</summary>
        public DateTime? DiedAtUtc { get; set; }

        /// <summary>When the tank is due back on the field, or null when no respawn is scheduled.</summary>
        public DateTime? RespawnAtUtc => SpawnAtUtc ?? PrepareAtUtc?.AddMilliseconds(RespawnSpawnDelayMs);
    }
}
