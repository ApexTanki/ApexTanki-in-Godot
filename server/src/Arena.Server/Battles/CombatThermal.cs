using System.Collections.Immutable;
namespace Arena.Server.Battles;

/// <summary>
/// <c>battle.temperature</c>: one tank's temperature, the vulcan's burn flag and — RSC port (docs/RSC_PORT_SPEC.md §4.7) — the
/// freeze slow. <paramref name="SlowFactor"/> is RSC's <c>change_spec_tank</c> multiplier on the victim's hull max speed, hull
/// max turn speed and turret max speed: <b>1.0</b> unfrozen, <b>0.3</b> from a freeze's first tick until 3.5 s after the last
/// freeze let go (<c>K/battles/weapons/FreezeWeaponHandler.kt:29-47,74-76,91,96-99</c>); the victim's own client applies it
/// (spec §3.5 ST6). <paramref name="Temperature"/> is what the clients draw: a firebird's +0.7, a freeze's −0.8 and its thaw
/// steps −0.6 / −0.3 / 0. <paramref name="Burning"/> is the vulcan's overheat flag.
/// </summary>
public sealed record CombatTemperature(string BattleId, string PlayerId, double Temperature, bool Burning, double SlowFactor = 1.0);

/// <summary>
/// The thermal half of combat, RSC's (docs/RSC_PORT_SPEC.md §4.6, §4.7; owner decisions r3 and r9 of 2026-10-18):
/// <list type="bullet">
/// <item>A firebird tick sets the discrete <b>+0.7</b> the RSC server sends on every tick
/// (<c>K/battles/weapons/FlamethrowerWeaponHandler.kt:32,48-49</c>). No afterburn follows: RSC's loop is dead code
/// (<c>:68,85-87</c>; decision O-W10 "none", O-R3). <c>FLAME_TEMPERATURE_LIMIT</c> is never read.</item>
/// <item>A freeze's first tick on a tank no freeze holds sets the slow × <b>0.3</b> and temperature <b>−0.8</b>
/// (<c>FreezeWeaponHandler.kt:74-77</c>); later ticks only damage. When the last freeze lets go at <c>t_r</c>: × 1.0 at
/// <c>t_r + 3 500</c> ms (<c>:91,96-99</c>), then −0.6 / −0.3 / 0 at <c>t_r + 4 000 / 5 000 / 6 500</c> ms (sequential delays of
/// 500 / 1 000 / 1 500 ms, <c>:100,122-126</c>), each on the first 50 ms clock pass at or after it. A tick during that schedule
/// freezes the tank again and cancels it.</item>
/// <item>Heat over cold (P2): RSC sends the firebird's 0.7 on every one of its ticks and the freeze's steps on the freeze's own
/// clock, so on a tank both hold the heat is what stays drawn. While a firebird holds the tank its 0.7 stands — the thaw
/// temperatures are not published (the slow still restores) — and when the last firebird lets go the tank shows the freeze's
/// temperature of that moment (−0.8 / −0.6 / −0.3) or 0. A freeze's first tick on a heated tank shows −0.8 once; the
/// firebird's next tick shows 0.7 again.</item>
/// <item>No cleanses (r9), except the repair kit (owner request of 2026-11-05): an overdrive, an isida and a teammate's stream
/// leave a tank's temperature and slow alone, but a repair kit clears its user's freeze slow, heat and burn when it starts and
/// keeps them off while its 2.5 s run (<see cref="HeatByFirebird"/>, <see cref="FreezeHit"/>). A FREEZE user's repair kit
/// also releases the tanks its freeze holds (RSC <c>Repair()</c>, <c>:107-120</c>, A-7).</item>
/// </list>
/// <para>
/// <b>Bookkeeping per victim, reference-counted over the shooters</b> (O-W11): RSC keeps it per shooter, so one freezer's stop
/// would restore a victim another freezer is still hitting. Here a victim records every firebird (<c>Heaters</c>) and every
/// freeze (<c>Freezers</c>) that holds it, with that shooter's last tick on it. It is released when the last holder stops
/// (<c>battle.shot.stop</c> → <see cref="Stop"/>, or a new press of the same turret), or — ASSUMPTION A-8 — when a holder can no
/// longer send a stop (it left, died, moved battle or changed turret) or its longest burst is over, from that holder's last tick
/// on the victim. A shooter's stop touches only the tanks it held (O5).
/// </para>
/// </summary>
public sealed partial class CombatService
{
    /// <summary>A firebird tick hit sets this temperature: <c>fire = "0.7"</c> (<c>FlamethrowerWeaponHandler.kt:32,48-49</c>).</summary>
    public const double FirebirdHitTemperature = 0.7;

    /// <summary>A freeze's first tick on a tank no freeze holds sets this temperature: <c>sendTemperatureUpdate(…, -0.8)</c> (<c>FreezeWeaponHandler.kt:77</c>).</summary>
    public const double FreezeTemperature = -0.8;

    /// <summary>
    /// The freeze slow: speed, turn speed and turret rotation speed × <b>0.3</b> from a freeze's first tick
    /// (<c>updateTankSpecifications(targetTank, 0.3)</c>, <c>FreezeWeaponHandler.kt:38-40,75</c>).
    /// </summary>
    public const double FreezeSlowFactor = 0.3;

    /// <summary>
    /// How long a tank stays slowed after the last freeze let go, in ms: <c>delay(3500)</c>, then × 1.0
    /// (<c>FreezeWeaponHandler.kt:91,96-99</c>).
    /// </summary>
    public const int FreezeHoldMs = 3_500;

    /// <summary>
    /// When the freeze's thaw ends after the last freeze let go, in ms: the restore at 3 500, then the steps after sequential
    /// delays of 500 / 1 000 / 1 500 ms (<c>FreezeWeaponHandler.kt:100,122-126</c>) — temperature 0 at 6 500.
    /// </summary>
    public const int FreezeThawEndMs = 6_500;

    /// <summary>
    /// The thaw steps after the last freeze let go: −0.6, −0.3 and <c>temperature</c> (0, <c>:88</c>) after sequential delays of
    /// 500, 1 000 and 1 500 ms behind the restore (<c>FreezeWeaponHandler.kt:100,122-126</c>).
    /// </summary>
    private static readonly (int AtMs, double Temperature)[] FreezeThawSteps = [(4_000, -0.6), (5_000, -0.3), (FreezeThawEndMs, 0.0)];

    /// <summary>
    /// The longest a firebird can stream from one press, in ms: <c>energyCapacity / energyDischargeSpeed</c> = 100 000 / 20 000
    /// (M0-M2) and 10 000 / 2 000 (M3) = <b>5 s</b> on every modification (<c>SD:213-214,233-234,17-18,76-77</c>; the pool only
    /// drains while firing, <c>O/vynoq/Luzim.as:289-293</c>).
    /// </summary>
    public const int FirebirdMaxBurstMs = 5_000;

    /// <summary>
    /// The longest a freeze can stream from one press, in ms: RSC's <c>energyCapacity / energyDischargeSpeed</c> = 1 000 / 111
    /// on M0 and M3 and 100 000 / 11 100 on M1 and M2 = <b>9.009 s</b> (<c>SD:481,483,448,450,402,404,356,358</c>; the pool only
    /// drains while firing, <c>O/vynoq/Luzim.as:289-293</c>), rounded up to the next millisecond so a full honest burst is never
    /// released early.
    /// </summary>
    public const int FreezeMaxBurstMs = 9_010;

    /// <summary>
    /// <b>ASSUMPTION</b> (part of A-8; review of 2026-10-03): how long past its longest burst a stream's hold is still taken to
    /// be running, in ms — the stop frame's own delay. A holder whose last press is older than the burst plus this has let go
    /// whether or not its <c>battle.shot.stop</c> ever arrived: a client that never sends the stop would otherwise keep every
    /// tank it touched once at × 0.3 for good.
    /// </summary>
    public const int HoldTimeoutSlackMs = 1_000;

    // Coalesce up to one event per player between hosted clock passes.
    private readonly Dictionary<string, CombatTemperature> _temperatures = new(StringComparer.Ordinal);

    public ImmutableArray<CombatTemperature> TakeTemperatureEvents()
    {
        lock (_gate)
        {
            var result = _temperatures.Values.Where(e => _byPlayer.TryGetValue(e.PlayerId, out var tank)
                && tank.BattleId == e.BattleId).ToImmutableArray();
            _temperatures.Clear();
            return result;
        }
    }

    // `burning`: the vulcan's own overheat.
    private void QueueThermal(Combatant tank)
        => _temperatures[tank.PlayerId] = new(tank.BattleId, tank.PlayerId, tank.Temperature, tank.IsBurning, tank.SlowFactor);

    private void SetTemperature(Combatant tank, double value)
    {
        if (Math.Abs(tank.Temperature - value) < 0.00001) return;
        tank.Temperature = value;
        QueueThermal(tank);
    }

    private void SetSlow(Combatant tank, double factor)
    {
        if (Math.Abs(tank.SlowFactor - factor) < 0.00001) return;
        tank.SlowFactor = factor;
        QueueThermal(tank);
    }

    /// <summary>
    /// Everything thermal back to neutral — temperature 0, the vulcan's burn off, the freeze slow × 1.0, every holder and the
    /// thaw schedule dropped. A death, a spawn, a round restart and a join call it; nothing a living tank does or uses does (r9).
    /// </summary>
    private void ClearTemperature(Combatant tank)
    {
        var wasBurning = tank.IsBurning;
        tank.IsBurning = false;
        tank.Heaters?.Clear();
        tank.Freezers?.Clear();
        tank.ThawBaseUtc = null;
        SetTemperature(tank, 0);
        SetSlow(tank, 1.0);
        if (wasBurning) QueueThermal(tank);
    }

    /// <summary>
    /// The temperature a freeze gives <paramref name="tank"/> at <paramref name="at"/>: −0.8 while a freeze holds it and through
    /// the hold after the last one let go, then the thaw steps (<see cref="FreezeThawSteps"/>), else 0.
    /// </summary>
    private static double FreezeTemperatureAt(Combatant tank, DateTime at)
    {
        if (tank.Freezers is { Count: > 0 }) return FreezeTemperature;
        if (tank.ThawBaseUtc is not { } released) return 0.0;
        var elapsed = (at - released).TotalMilliseconds;
        var temperature = FreezeTemperature;
        foreach (var (atMs, step) in FreezeThawSteps)
        {
            if (elapsed >= atMs) temperature = step;
        }

        return temperature;
    }

    /// <summary>
    /// A firebird tick dealt damage to <paramref name="victim"/>: temperature <see cref="FirebirdHitTemperature"/> on every tick hit,
    /// not an accumulating step (<c>FlamethrowerWeaponHandler.kt:32,48-49</c>; spec §4.6) — over a freeze's cold too (P2) — held
    /// until the shooter's stop (<see cref="ReleaseThermalHolds"/>) or its release (A-8). No afterburn follows (O-W10 "none", O-R3).
    /// </summary>
    private void HeatByFirebird(Combatant shooter, Combatant victim, DateTime now)
    {
        if (victim.Effects[EffectSlotRepair] is not null) return;
        (victim.Heaters ??= new(StringComparer.Ordinal))[shooter.PlayerId] = now;
        SetTemperature(victim, FirebirdHitTemperature);
    }

    /// <summary>
    /// A freeze tick dealt damage to <paramref name="victim"/>. The first tick on a tank no freeze holds — RSC's
    /// <c>speedReduced != true</c> (<c>FreezeWeaponHandler.kt:74</c>) — slows it × <see cref="FreezeSlowFactor"/> (<c>:75</c>) and
    /// chills it to <see cref="FreezeTemperature"/> (<c>:77</c>), a heated tank too, and cancels a thaw schedule it falls into;
    /// every later tick only records this shooter's hold. RSC's <c>delay(5000)</c> after the first hit (<c>:78</c>), which only
    /// made the rest of that packet's victims late, is a defect and is not ported (spec §8.3).
    /// </summary>
    private void FreezeHit(Combatant shooter, Combatant victim, DateTime now)
    {
        if (victim.Effects[EffectSlotRepair] is not null) return;
        var freezers = victim.Freezers ??= new(StringComparer.Ordinal);
        var entering = freezers.Count == 0;
        freezers[shooter.PlayerId] = now;
        if (!entering) return;
        victim.ThawBaseUtc = null;
        SetSlow(victim, FreezeSlowFactor);
        SetTemperature(victim, FreezeTemperature);
    }

    /// <summary>
    /// <paramref name="shooter"/> let go of <paramref name="turretId"/> at <paramref name="at"/> (a stop, or a new press). Only the
    /// tanks this shooter held are touched (O5): a firebird's victims that no other firebird holds show the freeze's temperature
    /// of that moment, or 0 (<c>FlamethrowerWeaponHandler.kt:62,81</c> sends "0"; a frozen tank keeps its frost, P2); a freeze's
    /// victims that no other freeze holds start the schedule from <paramref name="at"/> (<c>FreezeWeaponHandler.kt:84-126</c>).
    /// Caller holds the gate.
    /// </summary>
    private void ReleaseThermalHolds(Combatant shooter, string turretId, DateTime at)
    {
        var firebird = turretId == FirebirdTurretId;
        if (!firebird && turretId != FreezeTurretId) return;
        foreach (var victim in _byPlayer.Values)
        {
            if (victim.BattleId != shooter.BattleId) continue;
            var holds = firebird ? victim.Heaters : victim.Freezers;
            if (holds is null || !holds.Remove(shooter.PlayerId) || holds.Count > 0) continue;
            if (firebird) SetTemperature(victim, FreezeTemperatureAt(victim, at));
            else victim.ThawBaseUtc = at;
        }
    }

    /// <summary>
    /// A repair kit started on <paramref name="user"/> (ASSUMPTION A-7): RSC runs its FREEZE user's <c>Repair()</c>
    /// (<c>K/battles/effect/RepairKitEffect.kt:49-52</c> → <c>FreezeWeaponHandler.kt:107-120</c>): the tanks this freeze holds that no
    /// other freeze holds are free at once — slow × <b>1.0</b> and temperature 0 (<c>:110</c>; a firebird's heat stands, P2). RSC
    /// multiplies by <b>0.0</b> there (<c>:114</c>), which pins the tanks at speed 0: a bug the running RSC jar does not have
    /// (<c>runtime.verify.md</c> RT-01), not ported (owner decision O-W11). The user's own temperature and slow are untouched (r9);
    /// a firebird user's kit does nothing (<c>stopAllOperations</c>, <c>RepairKitEffect.kt:49</c>).
    /// </summary>
    private void ReleaseFreezeHoldsOfRepairKitUser(Combatant user)
    {
        if (user.Loadout.TurretId != FreezeTurretId) return;
        foreach (var victim in _byPlayer.Values)
        {
            if (victim.BattleId != user.BattleId || victim.Freezers is not { } freezers
                || !freezers.Remove(user.PlayerId) || freezers.Count > 0)
            {
                continue;
            }

            victim.ThawBaseUtc = null;
            SetSlow(victim, 1.0);
            if (victim.Heaters is not { Count: > 0 }) SetTemperature(victim, 0.0);
        }
    }

    /// <summary>
    /// One tank's share of the 50 ms combat clock (<see cref="TickClocks"/>): a dead tank is neutral; holders that can no longer
    /// stop are released from their last tick (A-8); a running freeze schedule restores the slow at <see cref="FreezeHoldMs"/> and
    /// publishes its due thaw step unless a firebird holds the tank (P2). Caller holds the gate.
    /// </summary>
    private void ThermalStep(Combatant tank, DateTime now)
    {
        if (!tank.IsAlive)
        {
            ClearTemperature(tank);
            return;
        }

        if (tank.Heaters is { Count: > 0 } heaters && ReleaseOrphans(tank, heaters, FirebirdTurretId, now) is not null
            && heaters.Count == 0)
        {
            SetTemperature(tank, FreezeTemperatureAt(tank, now));
        }

        if (tank.Freezers is { Count: > 0 } freezers && ReleaseOrphans(tank, freezers, FreezeTurretId, now) is { } lastTick
            && freezers.Count == 0)
        {
            tank.ThawBaseUtc = lastTick;
        }

        if (tank.ThawBaseUtc is not { } released)
        {
            return;
        }

        var elapsed = (now - released).TotalMilliseconds;
        if (elapsed >= FreezeHoldMs) SetSlow(tank, 1.0);
        if (tank.Heaters is not { Count: > 0 }) SetTemperature(tank, FreezeTemperatureAt(tank, now));
        if (elapsed >= FreezeThawEndMs) tank.ThawBaseUtc = null;
    }

    /// <summary>
    /// Drops from <paramref name="holds"/> every shooter that can no longer send its stop — gone, in another battle, dead, or no
    /// longer carrying <paramref name="turretId"/> (ASSUMPTION A-8) — and every shooter whose stop is overdue: its burst cannot
    /// still be running, because its last press of the turret (or, with no press on record, its last tick on this tank) is
    /// older than the turret's longest burst (<see cref="FirebirdMaxBurstMs"/>, <see cref="FreezeMaxBurstMs"/>) plus
    /// <see cref="HoldTimeoutSlackMs"/>. Returns the latest of their last ticks on
    /// <paramref name="tank"/> — where the freeze schedule starts from (A-8) — or null when none was dropped.
    /// </summary>
    private DateTime? ReleaseOrphans(Combatant tank, Dictionary<string, DateTime> holds, string turretId, DateTime now)
    {
        DateTime? latest = null;
        List<string>? orphans = null;
        var burstMs = turretId == FirebirdTurretId ? FirebirdMaxBurstMs : FreezeMaxBurstMs;
        foreach (var (holderId, lastTick) in holds)
        {
            if (_byPlayer.TryGetValue(holderId, out var holder) && holder.BattleId == tank.BattleId && holder.IsAlive
                && holder.Loadout.TurretId == turretId
                && (now - (holder.LastShotAtUtc.TryGetValue(turretId, out var pressed) ? pressed : lastTick)).TotalMilliseconds
                    <= burstMs + HoldTimeoutSlackMs)
            {
                continue;
            }

            (orphans ??= []).Add(holderId);
            latest = latest is { } seen && seen >= lastTick ? seen : lastTick;
        }

        if (orphans is null) return null;
        foreach (var orphan in orphans) holds.Remove(orphan);
        return latest;
    }

    private sealed partial class Combatant
    {
        /// <summary>What the clients draw: +0.7 heated, −0.8 frozen, a thaw step, or 0.</summary>
        public double Temperature { get; set; }

        /// <summary>The freeze slow on this tank's hull and turret: 1.0, or <see cref="FreezeSlowFactor"/> while frozen.</summary>
        public double SlowFactor { get; set; } = 1.0;

        /// <summary>The firebirds holding this tank's heat: shooter id → that shooter's last tick on it. Created on first use.</summary>
        public Dictionary<string, DateTime>? Heaters { get; set; }

        /// <summary>The freezes holding this tank: shooter id → that shooter's last tick on it. Created on first use.</summary>
        public Dictionary<string, DateTime>? Freezers { get; set; }

        /// <summary>When the last freeze let go (the origin of the restore and the thaw steps), or null when no schedule runs.</summary>
        public DateTime? ThawBaseUtc { get; set; }
    }
}
