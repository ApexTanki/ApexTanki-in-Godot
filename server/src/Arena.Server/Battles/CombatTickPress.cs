namespace Arena.Server.Battles;

/// <summary>What the press rule of the held-fire weapons does with a tick that has no press behind it (<c>Battles:TickPress</c>).</summary>
public enum TickPressMode
{
    /// <summary>The rule is not looked at: a tick is bound by its tick clock alone, as before 2026-10-13.</summary>
    Off,

    /// <summary>The tick is resolved as before and the first one of each run is logged — the default, see <see cref="Options.BattlesOptions.TickPress"/>.</summary>
    Log,

    /// <summary>The tick is refused <c>too_soon</c> and deals nothing.</summary>
    Enforce,
}

/// <summary>
/// The press rule of the four held-fire weapons — firebird, freeze, isida, vulcan (audit of 2026-10-13, finding T1). Their
/// <c>battle.hit</c> is a tick: until this rule it was bound by the tick clock alone (<see cref="PassesGate"/>), so a client
/// that never sent <c>battle.shot</c> could tick for a whole battle — nobody saw it fire and nothing tied the damage to a
/// trigger. A gun's hit has spent an accepted shot since the hit-authority pass (<see cref="CombatHitRequest.RequireShot"/>);
/// this is the same bond for a tick, on the two edges the client already sends:
/// <list type="bullet">
/// <item><c>battle.shot</c> opens the press — once per activation (stream_weapon.gd, spinup_weapon.gd, heal_weapon.gd
/// <c>activate</c>). It opens it even when the press gate refuses to relay it (<c>too_soon</c>): a release and a re-press
/// inside one tick period is an honest double tap, and its client is firing.</item>
/// <item><c>battle.shot.stop</c> closes it and leaves ONE tick owed for <see cref="ShotHitWindowMs"/>: the client flushes a
/// tick's hit at the end of its frame and sends the release of that frame at once (battle.gd <c>_open_hit_batch</c>,
/// <c>_send_held_fire_stop</c>), so the last honest tick arrives behind its own stop. A count, not a time, because a
/// handler that waited on a slow peer reads the clock late.</item>
/// <item>A firebird's or a freeze's press is spent once it is older than the turret's longest burst
/// (<see cref="FirebirdMaxBurstMs"/>, <see cref="FreezeMaxBurstMs"/>) plus <see cref="HoldTimeoutSlackMs"/> — the bound
/// the thermal holds already use (<see cref="ReleaseOrphans"/>): the pool is empty by then and the client has let go by itself.
/// Isida and vulcan have no such bound here: the server mirrors neither pool yet.</item>
/// <item>A new life, a new round and a new weapon close it with the other weapon clocks (<c>ResetWeaponClocks</c>).</item>
/// </list>
/// What it does not do: it is no energy model. A client can press again at once, so the damage per second is still what the
/// tick clock allows; the rule ties a tick to a relayed press and gives a server-side hold to build on.
/// </summary>
public sealed partial class CombatService
{
    private readonly TickPressMode _tickPress;

    /// <summary><c>Battles:TickPress</c> as this service was given it.</summary>
    public TickPressMode TickPress => _tickPress;

    /// <summary>One press of a held-fire turret, from its <c>battle.shot</c> to its <c>battle.shot.stop</c>.</summary>
    /// <param name="ClosedAtUtc">When the stop arrived; null while the trigger is held.</param>
    /// <param name="TrailingTickOwed">The one tick a closed press still pays for (see the class remarks).</param>
    private sealed record HeldPress(string TurretId, DateTime OpenedAtUtc, DateTime? ClosedAtUtc, bool TrailingTickOwed);

    /// <summary>The trigger of <paramref name="turretId"/> went down at <paramref name="now"/>. Caller holds the gate.</summary>
    private static void OpenPress(Combatant shooter, string turretId, DateTime now)
    {
        shooter.Press = new HeldPress(turretId, now, ClosedAtUtc: null, TrailingTickOwed: false);
        shooter.PresslessTickLogged = false;
    }

    /// <summary>The trigger came up: an open press of <paramref name="turretId"/> closes and owes its last tick. Caller holds the gate.</summary>
    private static void ClosePress(Combatant shooter, string turretId, DateTime now)
    {
        if (shooter.Press is { ClosedAtUtc: null } press && press.TurretId == turretId)
        {
            shooter.Press = press with { ClosedAtUtc = now, TrailingTickOwed = true };
        }
    }

    /// <summary>Whether a tick of <paramref name="turretId"/> at <paramref name="now"/> has a press behind it. Caller holds the gate.</summary>
    private static bool HasPressBehind(Combatant shooter, string turretId, DateTime now)
    {
        if (shooter.Press is not { } press || press.TurretId != turretId)
        {
            return false;
        }

        if (press.ClosedAtUtc is { } closedAt)
        {
            return press.TrailingTickOwed && (now - closedAt).TotalMilliseconds <= ShotHitWindowMs;
        }

        int? longestBurstMs = turretId switch
        {
            FirebirdTurretId => FirebirdMaxBurstMs,
            FreezeTurretId => FreezeMaxBurstMs,
            _ => null,
        };
        return longestBurstMs is not int burstMs || (now - press.OpenedAtUtc).TotalMilliseconds <= burstMs + HoldTimeoutSlackMs;
    }

    /// <summary>
    /// The rule itself, for a tick off the wire: true lets it on to its tick gate. A tick with no press behind it is refused
    /// when the rule is enforced and logged — once per run of them — when it is only watched. Caller holds the gate.
    /// </summary>
    private bool PassesPressRule(Combatant shooter, string turretId, DateTime now)
    {
        if (_tickPress == TickPressMode.Off || HasPressBehind(shooter, turretId, now))
        {
            return true;
        }

        if (!shooter.PresslessTickLogged)
        {
            shooter.PresslessTickLogged = true;
            _logger.LogInformation(
                "A {TurretId} tick of {PlayerId} in {BattleId} has no press behind it (Battles:TickPress = {Mode})",
                turretId, shooter.PlayerId, shooter.BattleId, _tickPress);
        }

        return _tickPress != TickPressMode.Enforce;
    }

    /// <summary>An accepted tick of a closed press was the one it owed. Caller holds the gate.</summary>
    private static void SpendTrailingTick(Combatant shooter, string turretId)
    {
        if (shooter.Press is { ClosedAtUtc: not null, TrailingTickOwed: true } press && press.TurretId == turretId)
        {
            shooter.Press = press with { TrailingTickOwed = false };
        }
    }

    private sealed partial class Combatant
    {
        /// <summary>The held-fire press this tank last opened (<see cref="OpenPress"/>); null before the first and after a reset.</summary>
        public HeldPress? Press { get; set; }

        /// <summary>A tick with no press behind it has been logged since the last press (<see cref="PassesPressRule"/>).</summary>
        public bool PresslessTickLogged { get; set; }
    }
}
