using Arena.Contracts.Realtime;
using Arena.Server.Garage;

namespace Arena.Server.Battles;

/// <summary>
/// What a result of <see cref="CombatService.TrySetLockAsync"/> says: an error code, or null when the message was valid, and
/// whether it changed the lock the hub relays as <c>battle.lock.changed</c>.
/// </summary>
public sealed record CombatLockResult(string? ErrorCode, bool Changed)
{
    public bool IsSuccess => ErrorCode is null;
}

/// <summary>
/// The striker's rules on the server (docs/STRIKER_SPEC.md section 6). The server simulates no rocket: the shooter's client
/// flies it and reports where it exploded, and the combat layer checks, as for every gun, who may report what and when.
/// <list type="bullet">
/// <item><b>The lock</b> (<c>battle.lock</c>): the laser held <c>targetId</c> from some moment on. The server keeps, per
/// shooter, which target and for how long the laser really held it (the progress freezes while it is lost and a target taken
/// up again within the grace keeps it; another target starts from zero; the laser counts only once the cycle's reload is out,
/// as an honest client's does), refuses a target that is not a living enemy within the laser's reach on the server's own
/// poses, and clears all of it on a death, a respawn and an equipment change.</item>
/// <item><b>The salvo</b> (<c>battle.shot</c> with a <c>salvoIndex</c>): its first rocket needs a lock on that very target that
/// is as old as the modification's acquisition time (less the same slack every other gate has), that the laser has not let go
/// of for longer than the grace, and whose tank is still alive in the life the lock was taken on; it is paid from the reload
/// clock like a single rocket and consumes the lock. Rockets 2-4 must be the next index of the open salvo for the same target
/// and follow the salvo's own schedule, anchored at its first rocket: never faster than one per
/// <see cref="StrikerMechanics.SalvoIntervalMs"/> over a stretch, and none the worse for a stalled link that delivers them late.</item>
/// <item><b>The rocket</b>: every accepted rocket is remembered under its <c>rocketId</c> until its <c>battle.hit</c> spends it,
/// exactly once, no matter which other rockets are in the air or in which order they land; a rocket the shooter's client never
/// reports (it flew out of its lifetime) is forgotten after the same window every gun shot has (<see cref="CombatService.ShotHitWindowMs"/>).</item>
/// </list>
/// A tap's single rocket is an ordinary gun shot on the reload clock with a rocket id. Nothing here knows a map: lock
/// eligibility is membership, liveness, team and pose distance — the line of sight is the client's, as every hit's is.
/// </summary>
public sealed partial class CombatService
{
    private const string StrikerTurretId = "striker";

    /// <summary>
    /// How much shorter than the modification's acquisition time the laser may have held its target when the salvo's first
    /// rocket arrives, in ms, on top of <see cref="ClockToleranceMs"/>. <b>ASSUMPTION</b>: the lock message and the rocket
    /// each cross the link with their own delay (the same slack the other gates give a frame, <see cref="BurstCreditMs"/>).
    /// </summary>
    public const int AcquisitionSlackMs = BurstCreditMs;

    /// <summary>The most unspent rockets one shooter keeps: two salvos and the odd tap, a memory bound only.</summary>
    public const int MaxPendingRockets = 16;

    /// <summary>
    /// How long after its first rocket a salvo is still open, in ms. A whole salvo takes 750 ms; a link that stalls delivers the
    /// rest of it late, and not by seconds — a rocket that comes later than this is no part of that salvo any more.
    /// </summary>
    public const int SalvoOpenMs = 3_000;

    /// <summary>
    /// <c>battle.lock</c>: the striker's laser acquired <paramref name="targetId"/> (taking it up again within the grace keeps
    /// the progress) or, with null, let go of it. Validated like a shot — in the battle, alive and not a phantom, the equipped
    /// turret and modification — and a target must be another living, unprotected tank of the battle, an enemy, within the
    /// laser's reach (<see cref="TurretMechanics.RangeM"/>) on the poses the hub read for it. A refusal changes nothing.
    /// </summary>
    public async Task<CombatLockResult> TrySetLockAsync(
        string battleId,
        string playerId,
        string turretId,
        int modification,
        string? targetId,
        bool targetSameTeam,
        Vector3Dto? shooterCentre,
        double shooterSpeed,
        Vector3Dto? targetCentre,
        double targetSpeed,
        CancellationToken cancellationToken)
    {
        await EnsureCombatantAsync(battleId, playerId, cancellationToken).ConfigureAwait(false);
        var now = _timeProvider.GetUtcNow().UtcDateTime;

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var shooter) || shooter.BattleId != battleId)
            {
                return new CombatLockResult(ErrorCodes.NotInBattle, false);
            }

            if (!shooter.IsAlive || IsProtected(shooter, now))
            {
                return new CombatLockResult(ErrorCodes.NotAlive, false);
            }

            if (!Matches(shooter, turretId, modification))
            {
                return new CombatLockResult(ErrorCodes.WrongTurret, false);
            }

            var weapon = WeaponOf(turretId, modification);
            if (weapon.Mechanics?.Striker is not { } striker)
            {
                return new CombatLockResult(ErrorCodes.InvalidPayload, false);
            }

            var current = shooter.StrikerLock;
            if (targetId is null)
            {
                // The laser let go: what it held so far is kept for the grace, and a salvo started right now finds it.
                if (current?.RunningSince is not { } since)
                {
                    return new CombatLockResult(null, false);
                }

                current.AccumulatedMs += Math.Max(0.0, (now - since).TotalMilliseconds);
                current.RunningSince = null;
                current.LostAtUtc = now;
                return new CombatLockResult(null, true);
            }

            if (string.Equals(targetId, playerId, StringComparison.Ordinal)
                || !_byPlayer.TryGetValue(targetId, out var target) || target.BattleId != battleId)
            {
                return new CombatLockResult(ErrorCodes.UnknownTarget, false);
            }

            // A wreck, a spawn phantom and a team-mate are no target (the client's own acquisition never picks one).
            if (!target.IsAlive || IsProtected(target, now) || targetSameTeam)
            {
                return new CombatLockResult(ErrorCodes.UnknownTarget, false);
            }

            if (weapon.Mechanics.RangeM is { } reach && shooterCentre is not null && targetCentre is not null)
            {
                var distance = Distance(shooterCentre, targetCentre) - DistanceSlackMetres(shooter, target)
                    - ((shooterSpeed + targetSpeed) * PoseLagSeconds);
                if (distance > reach)
                {
                    return new CombatLockResult(ErrorCodes.UnknownTarget, false);
                }
            }

            // The laser counts from now, or from the reload's end when it is asked for during the reload (an honest client
            // acquires only once its weapon is ready again: a held key begins the next acquisition at the reload's end).
            var countsFrom = AcquisitionMayCountFrom(shooter, weapon, now);
            if (current is not null && string.Equals(current.TargetId, targetId, StringComparison.Ordinal)
                && current.TargetLife == target.StrikerLife)
            {
                if (current.RunningSince is not null)
                {
                    return new CombatLockResult(null, false); // already held
                }

                // Taken up again: within the grace the progress goes on from where it froze, after it the target starts over
                // (a tank that has respawned since is not the one the progress was made on: starts over too).
                if (current.LostAtUtc is { } lostAt && (now - lostAt).TotalMilliseconds <= striker.LockGraceMs + AcquisitionSlackMs)
                {
                    current.RunningSince = countsFrom;
                    return new CombatLockResult(null, true);
                }
            }

            shooter.StrikerLock = new StrikerLockState(targetId, target.StrikerLife) { RunningSince = countsFrom };
            return new CombatLockResult(null, true);
        }
    }

    /// <summary>
    /// A striker's <c>battle.shot</c>, called by <see cref="TryShootAsync"/> with the gate held. Returns
    /// <see cref="CombatShotResult.Accepted"/> after remembering the rocket under its id, or the refusal code. Caller holds
    /// the gate and has already checked the shooter is alive and the turret is the equipped one.
    /// </summary>
    private CombatShotResult AcceptStrikerShot(
        Combatant shooter,
        CombatWeapon weapon,
        DateTime now,
        Vector3Dto origin,
        Vector3Dto direction,
        Vector3Dto? shooterCentre,
        int? rocketId,
        string? targetId,
        int? salvoIndex)
    {
        if (weapon.Mechanics?.Striker is not { } striker || rocketId is not int id || id <= 0)
        {
            return new CombatShotResult(ErrorCodes.InvalidPayload);
        }

        if (shooter.StrikerRockets.ContainsKey(id))
        {
            return new CombatShotResult(ErrorCodes.TooSoon); // a rocket id that is in the air is not used again
        }

        var guided = !string.IsNullOrEmpty(targetId);
        if (salvoIndex is int index && (index < 0 || index >= striker.SalvoRockets))
        {
            return new CombatShotResult(ErrorCodes.InvalidPayload);
        }

        if (guided != salvoIndex.HasValue)
        {
            return new CombatShotResult(ErrorCodes.InvalidPayload); // a target belongs to a salvo and a salvo to a target
        }

        // The reload a cycle waits is the weapon's after a tap and longer after a lock-on salvo: the gate of the NEXT cycle's
        // first rocket runs on the reload of the cycle that is over (SalvoReloadMs, docs/STRIKER_SPEC.md P-SALVO-RELOAD).
        var reloadMs = StrikerReloadMs(shooter, weapon);
        if (salvoIndex is not int salvoRocket || salvoRocket == 0)
        {
            // The start of a cycle: a tap's single rocket or a salvo's first, both paid from the reload clock.
            if (guided && !LockCoversAcquisition(shooter, targetId!, striker, now))
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            if (!PassesGate(shooter.ShotGateUtc, StrikerTurretId, now, reloadMs, BurstCreditMs))
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            // The cycle consumes the acquisition: a salvo spends it, and a tap's client holds no laser (a press that is still a
            // tap has none on yet), so a lock the server still holds then is a stale one that must not outlive the tap.
            shooter.StrikerLock = null;
            shooter.StrikerSalvo = guided ? new StrikerSalvoState(targetId!, now) : null;
            shooter.StrikerAfterSalvo = guided;
        }
        else
        {
            var salvo = shooter.StrikerSalvo;
            if (salvo is null || salvo.NextIndex != salvoRocket
                || !string.Equals(salvo.TargetId, targetId, StringComparison.Ordinal)
                || (now - salvo.StartedAtUtc).TotalMilliseconds > SalvoOpenMs)
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            // The salvo's own schedule, anchored at its first rocket: rocket k is due k intervals after it and may come the
            // clock tolerance and the burst credit early. Nothing on it moves with the arrivals, so a stalled link that delivers
            // the rest of a salvo together loses none of it, while no client gets more than a rocket per interval over a stretch.
            var due = salvo.StartedAtUtc.AddMilliseconds((double)striker.SalvoIntervalMs * salvoRocket);
            if (now.AddMilliseconds(ClockToleranceMs + BurstCreditMs) < due)
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            salvo.NextIndex++;
            if (salvo.NextIndex >= striker.SalvoRockets)
            {
                shooter.StrikerSalvo = null;
            }
        }

        // The rocket is accepted: remembered until its explosion is reported, the oldest forgotten beyond the bound.
        var shot = new ShotContext(now, origin, direction, shooterCentre, null);
        ForgetExpiredRockets(shooter, now);
        while (shooter.StrikerRockets.Count >= MaxPendingRockets)
        {
            var oldest = shooter.StrikerRockets.MinBy(pair => pair.Value.At).Key;
            shooter.StrikerRockets.Remove(oldest);
        }

        shooter.StrikerRockets[id] = new StrikerRocketState(shot, now);
        shooter.LastShot = shot;
        shooter.LastShotAtUtc[StrikerTurretId] = now;
        return CombatShotResult.Accepted;
    }

    /// <summary>
    /// When the laser's acquisition may begin to count, given that it is asked for at <paramref name="now"/>: not before the
    /// cycle's reload is out, less <see cref="ClockToleranceMs"/> and <see cref="AcquisitionSlackMs"/> (the slack every gate
    /// has). An honest client's acquisition begins once its weapon is ready again — a key held through the reload begins the
    /// next one at the reload's end (docs/STRIKER_SPEC.md P-REHOLD) — so a cycle is reload + acquisition. Counting a lock that
    /// was reported during the reload from here stops a modified client from holding the laser on through the reload and
    /// firing a salvo every acquisition time instead.
    /// </summary>
    private static DateTime AcquisitionMayCountFrom(Combatant shooter, CombatWeapon weapon, DateTime now)
    {
        if (!shooter.ShotGateUtc.TryGetValue(StrikerTurretId, out var lastCycle))
        {
            return now;
        }

        var ready = lastCycle.AddMilliseconds(StrikerReloadMs(shooter, weapon) - ClockToleranceMs - AcquisitionSlackMs);
        return ready > now ? ready : now;
    }

    /// <summary>
    /// The reload the striker's last cycle leaves to wait, in ms: the row's reload after a tap, and
    /// <see cref="StrikerMechanics.SalvoReloadMs"/> (5 s, whatever the modification) after a lock-on salvo (a salvo is four rockets
    /// and four times the damage; the owner asked for it to cost a longer reload than a single shot). A fresh life has no last
    /// cycle and so no wait.
    /// </summary>
    private static double StrikerReloadMs(Combatant shooter, CombatWeapon weapon)
    {
        var reloadMs = weapon.ReloadSeconds * 1000.0;
        return shooter.StrikerAfterSalvo && weapon.Mechanics?.Striker is { } striker
            ? Math.Max(reloadMs, striker.SalvoReloadMs)
            : reloadMs;
    }

    /// <summary>
    /// Whether the laser has held <paramref name="targetId"/> for the modification's acquisition time (less
    /// <see cref="ClockToleranceMs"/> and <see cref="AcquisitionSlackMs"/>), and the lock is still good: the progress is what the
    /// lock accumulated while it was held, plus the stretch it is being held now; a lock the laser let go of is kept for the
    /// grace only (and a lock it never let go of is, by its own word, held now); and the tank it names is still alive, in this
    /// battle, no phantom and in the life the lock was taken on — a target that has died and come back is a new tank.
    /// Caller holds the gate.
    /// </summary>
    private bool LockCoversAcquisition(Combatant shooter, string targetId, StrikerMechanics striker, DateTime now)
    {
        var held = shooter.StrikerLock;
        if (held is null || !string.Equals(held.TargetId, targetId, StringComparison.Ordinal))
        {
            return false;
        }

        if (held.RunningSince is null
            && (held.LostAtUtc is not { } lostAt || (now - lostAt).TotalMilliseconds > striker.LockGraceMs + AcquisitionSlackMs))
        {
            return false;
        }

        if (!_byPlayer.TryGetValue(targetId, out var target) || target.BattleId != shooter.BattleId
            || !target.IsAlive || IsProtected(target, now) || target.StrikerLife != held.TargetLife)
        {
            return false;
        }

        var progress = held.AccumulatedMs
            + (held.RunningSince is { } since ? Math.Max(0.0, (now - since).TotalMilliseconds) : 0.0);
        return progress + ClockToleranceMs + AcquisitionSlackMs >= striker.AcquisitionMs;
    }

    /// <summary>
    /// Spends the rocket <paramref name="rocketId"/> of <paramref name="shooter"/> for a <c>battle.hit</c>: the shot it was
    /// fired as, once. False for an unknown, already spent or expired rocket (expired after <see cref="ShotHitWindowMs"/>). Caller
    /// holds the gate.
    /// </summary>
    private static bool TrySpendRocket(Combatant shooter, int? rocketId, DateTime now, out ShotContext shot)
    {
        shot = null!;
        if (rocketId is not int id || !shooter.StrikerRockets.Remove(id, out var rocket))
        {
            return false;
        }

        if ((now - rocket.At).TotalMilliseconds > ShotHitWindowMs)
        {
            return false;
        }

        shot = rocket.Shot;
        return true;
    }

    private static void ForgetExpiredRockets(Combatant shooter, DateTime now)
    {
        if (shooter.StrikerRockets.Count == 0)
        {
            return;
        }

        foreach (var id in shooter.StrikerRockets.Where(pair => (now - pair.Value.At).TotalMilliseconds > ShotHitWindowMs)
                     .Select(pair => pair.Key).ToList())
        {
            shooter.StrikerRockets.Remove(id);
        }
    }

    /// <summary>The laser's acquisition of one target: what it accumulated while it was held, and since when it is held now.</summary>
    private sealed class StrikerLockState(string targetId, int targetLife)
    {
        public string TargetId { get; } = targetId;

        /// <summary>The target's <see cref="Combatant.StrikerLife"/> when the lock was taken: a respawn makes it another tank.</summary>
        public int TargetLife { get; } = targetLife;

        /// <summary>Ms the laser held the target before the stretch that is running now.</summary>
        public double AccumulatedMs { get; set; }

        /// <summary>When the current stretch began; null while the laser has lost the target.</summary>
        public DateTime? RunningSince { get; set; }

        /// <summary>When the laser lost the target (null while it holds it).</summary>
        public DateTime? LostAtUtc { get; set; }
    }

    /// <summary>The salvo the first guided rocket opened: which target, which rocket is due next, and when it was opened.</summary>
    private sealed class StrikerSalvoState(string targetId, DateTime startedAtUtc)
    {
        public string TargetId { get; } = targetId;

        public int NextIndex { get; set; } = 1;

        public DateTime StartedAtUtc { get; } = startedAtUtc;
    }

    /// <summary>One accepted rocket that is not yet spent: the shot it left as and when the server took it.</summary>
    private sealed record StrikerRocketState(ShotContext Shot, DateTime At);

    private sealed partial class Combatant
    {
        /// <summary>The laser's acquisition (<see cref="TrySetLockAsync"/>), null when it holds nothing.</summary>
        public StrikerLockState? StrikerLock { get; set; }

        /// <summary>True when the last striker cycle began with a lock-on salvo, false after a tap: the reload that follows is longer
        /// after a salvo (<see cref="StrikerMechanics.SalvoReloadMs"/>).</summary>
        public bool StrikerAfterSalvo { get; set; }

        /// <summary>The salvo that is in progress, null between salvos.</summary>
        public StrikerSalvoState? StrikerSalvo { get; set; }

        /// <summary>The accepted rockets a <c>battle.hit</c> has not spent yet, by id.</summary>
        public Dictionary<int, StrikerRocketState> StrikerRockets { get; } = new();

        /// <summary>
        /// Which life of this tank it is, counted by the resets below: a lock names the life it was taken on, and a tank that has
        /// died and come back (or changed its weapon, or whose round restarted) is no longer the one the lock was on.
        /// </summary>
        public int StrikerLife { get; private set; }

        /// <summary>A new life, a new round, a new weapon: no lock, no salvo, no rocket in the air — and a new life number.</summary>
        public void ResetStriker()
        {
            StrikerLife++;
            StrikerLock = null;
            StrikerSalvo = null;
            StrikerAfterSalvo = false;
            StrikerRockets.Clear();
        }
    }
}
