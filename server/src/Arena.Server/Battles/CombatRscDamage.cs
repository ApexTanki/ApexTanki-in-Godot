using Arena.Contracts.Realtime;
using Arena.Server.Garage;

namespace Arena.Server.Battles;

/// <summary>
/// The authoritative damage model of the nine RSC turrets (docs/RSC_PORT_SPEC.md §4): the roll, the distance weakening, the
/// distance and range checks, and the per-weapon damage and knockback formulas. RSC's client computes no damage
/// (<c>R/weapons_b.md</c> §1.1), so the formulas take the RSC server pipeline (<c>K/battles/DamageCalculator.kt:33-76</c>,
/// <c>K/battles/DamageProcessor.kt:40-118</c>) and fix its defects from the data (policy P-SERVER, P-DATA). Every number is the
/// modification's <see cref="TurretMechanics"/>, generated from <c>server/tools/rsc/rsc_items.json</c>; hammer and vulcan carry no
/// mechanics and never reach this file (decision D3).
/// </summary>
public sealed partial class CombatService
{
    /// <summary>
    /// N·s of <c>battle.damaged.impulse</c> per coefficient point for the nine RSC turrets: <b>1 650</b> =
    /// <c>BASE_IMPACT_FORCE</c> 5·10⁶ (<c>AS/alternativa/tanks/models/weapon/WeaponConst.as:9</c>) × one 33 ms physics step
    /// (<c>AS/alternativa/tanks/battle/BattleRunner.as:28,30</c>) × 0.01 cm → m (ASSUMPTION A-1), docs/RSC_PORT_SPEC.md §1.6. The
    /// row carries it as <see cref="TurretMechanics.ImpulsePerPointNs"/>; hammer, vulcan and the mines keep
    /// <see cref="ImpulseNewtonSecondsPerCoeff"/> (1 500, D3).
    /// </summary>
    public const double RscImpulseNewtonSecondsPerCoeff = GarageCatalog.RscImpulseNewtonSecondsPerPoint;

    /// <summary>
    /// One accepted gun shot (<see cref="TryShootAsync"/>) as a <c>battle.hit</c> later reads it: its server time, the client's
    /// barrel origin and direction, the shooter's body centre on the server's latest pose at that moment (null without a pose), and
    /// — shaft only — the aimed shot's drain fraction <c>f</c> (null for a quick shot, docs/RSC_PORT_SPEC.md §4.9).
    /// </summary>
    private sealed record ShotContext(DateTime At, Vector3Dto Origin, Vector3Dto Direction, Vector3Dto? ShooterCentre, double? AimFraction);

    /// <summary>
    /// Thunder's explosion for one <c>battle.hit</c>: where it went off, and <c>d_shot</c> = barrel origin → there.
    /// </summary>
    private readonly record struct ThunderBlast(Vector3Dto? Point, double ShotDistance);

    /// <summary>
    /// One resolved victim of a gun: damage before the supply multipliers, knockback in N·s, where and along what — and where the
    /// victim's client applies the push (WC-2): <paramref name="LocalPoint"/>, the shooter's point in the victim's own frame (a
    /// direct hit of the nine RSC turrets), or <paramref name="AtCentre"/> (a thunder splash victim); neither, the world point.
    /// </summary>
    private readonly record struct GunHit(
        double Damage, double Impulse, Vector3Dto Point, Vector3Dto Direction, bool Critical, Vector3Dto? LocalPoint = null,
        bool AtCentre = false);

    // ── the roll (spec §4.1.1) ───────────────────────────────────────────────────

    /// <summary>
    /// The damage roll of <paramref name="weapon"/>: the injected roll when a test pinned one; otherwise RSC's
    /// <c>getRandomDamage</c> = <c>nextGaussianRange(from, to)</c> for an RSC turret (owner decision O-G2) and the uniform roll of
    /// decision D-12 for hammer, vulcan and any turret without RSC mechanics.
    /// </summary>
    private double Roll(CombatWeapon weapon)
        => _damageRoll is { } injected ? injected(weapon.DamageMin, weapon.DamageMax)
            : weapon.Mechanics is null ? UniformRoll(weapon.DamageMin, weapon.DamageMax)
            : GaussianRoll(weapon.DamageMin, weapon.DamageMax, Random.Shared);

    /// <summary>
    /// RSC's <c>Random.nextGaussianRange</c>: <c>clamp(mean + σ·N(0,1), from, to)</c> with <c>mean = (from + to)/2</c> and
    /// <c>σ = (to − from)/6</c> (<c>K/extensions/Random.kt:6-10</c>, called by <c>K/battles/DamageCalculator.kt:60-62</c>). A fixed
    /// value (<c>from == to</c>, the <c>damage.fixed</c> rows) is returned as it is (<c>DamageCalculator.kt:36-38</c>).
    /// </summary>
    internal static double GaussianRoll(double min, double max, Random random)
    {
        if (max <= min) return min;
        var mean = (min + max) / 2.0;
        var deviation = (max - min) / 6.0;
        return Math.Clamp(mean + (deviation * StandardNormal(random)), min, max);
    }

    /// <summary>A standard normal deviate (Box–Muller), the distribution of Java's <c>Random.nextGaussian</c>.</summary>
    private static double StandardNormal(Random random)
    {
        var u1 = 1.0 - random.NextDouble(); // (0, 1]: the logarithm stays finite
        var u2 = random.NextDouble();
        return Math.Sqrt(-2.0 * Math.Log(u1)) * Math.Cos(2.0 * Math.PI * u2);
    }

    /// <summary>Uniform over the closed range <c>[min, max]</c> — decision D-12, hammer and vulcan.</summary>
    private static double UniformRoll(double min, double max)
        => max <= min ? min : min + (Random.Shared.NextDouble() * (max - min));

    // ── weakening, distance and range checks (spec §4.1.2, A-10, A-11) ──────────

    /// <summary>
    /// <c>W(d)</c> of the modification's <c>damage.weakening</c> (docs/RSC_PORT_SPEC.md §1.7, <see cref="TurretWeakening.At"/>); 1 for
    /// a turret without one (railgun and isida, <c>has_wwd: false</c>, <c>SD:369,556</c>).
    /// </summary>
    private static double WeakeningAt(CombatWeapon weapon, double distanceM)
        => weapon.Mechanics?.Weakening?.At(distanceM) ?? 1.0;

    /// <summary>
    /// The geometric slack of a reported distance (ASSUMPTION A-10 / A-11): the victim's hull half-diagonal — the hit point lies
    /// anywhere on its box — plus the shooter's "barrel length", which the server does not know and bounds by the shooter's own
    /// hull half-diagonal (the barrel origin and the muzzle sit on the turret over that hull). Half-diagonals are
    /// <see cref="HullGeometry.HullBox.BoundingRadius"/>, the measured collision boxes.
    /// </summary>
    private static double DistanceSlackMetres(Combatant shooter, Combatant victim)
        => HullGeometry.Of(victim.Loadout.HullId).BoundingRadius + HullGeometry.Of(shooter.Loadout.HullId).BoundingRadius;

    /// <summary>
    /// How long a pose the server holds may lag the one the shooter's client aimed at, in seconds: <b>0.5</b>. <b>ASSUMPTION</b>
    /// (part of A-10; review of 2026-10-03). The shooter's client draws every other tank 100 ms behind its newest state
    /// (<c>tank_snapshot_buffer.gd</c> <c>RENDER_DELAY_MS</c>), that state reached it one relay late, and the hit reaches the
    /// server one more trip later — while the victim's and the shooter's own newer poses have already arrived here. Two tanks
    /// driving apart are therefore farther apart on the server's poses than on the shooter's screen by their speeds × that lag.
    /// </summary>
    public const double PoseLagSeconds = 0.5;

    /// <summary>
    /// ASSUMPTION A-10 (spec §4.1.2), as the review of 2026-10-03 left it. The client-reported distance drives the weakening
    /// (owner decision O-G3) and the server's poses bound it FROM BELOW — a hit is never dropped for it: the distance the
    /// formulas read is <c>max(reported, nearest − slack)</c>. <c>nearest</c> is the pose distance shooter → victim, the shooter
    /// taken where it stood when the spent shot was fired and where it stands now, whichever is nearer (a shell flies for up to
    /// a second while its gun drives on). <c>slack</c> is <see cref="DistanceSlackMetres"/> plus what the two tanks cover in
    /// <see cref="PoseLagSeconds"/> at the speeds of their latest poses. Measured before the change: a rear-on firebird chase
    /// at 12 m used 4.66 … 5.62 m of a 5.52 … 6.37 m slack while standing still, so 45 … 115 ms of pose lag at 8 m/s dropped an
    /// honest tick (the reviewer's Godot probe). With no pose on either side the reported distance stands.
    /// </summary>
    private static double PlausibleDistance(
        CombatHitRequest request, Combatant shooter, Combatant victim, double reported, CombatHitTarget target, ShotContext? shot)
    {
        if (target.Centre is not { } victimCentre) return reported;
        var nearest = double.PositiveInfinity;
        if (shot?.ShooterCentre is { } then) nearest = Math.Min(nearest, Distance(then, victimCentre));
        if (request.ShooterCentre is { } now) nearest = Math.Min(nearest, Distance(now, victimCentre));
        if (double.IsPositiveInfinity(nearest)) return reported;
        var slack = DistanceSlackMetres(shooter, victim) + ((request.ShooterSpeed + target.Speed) * PoseLagSeconds);
        return Math.Max(reported, nearest - slack);
    }

    /// <summary>
    /// ASSUMPTION A-11 / owner decision O-G5: a weapon with an RSC reach — firebird <c>range</c>, freeze <c>damageAreaRange</c>,
    /// isida <c>radius</c>, twins' flight limit, ricochet <c>shotDistance</c> (<see cref="TurretMechanics.RangeM"/>) — damages
    /// nothing beyond that reach plus the slack of <see cref="DistanceSlackMetres"/>. <paramref name="distance"/> is the
    /// distance after <see cref="PlausibleDistance"/>, so a tank the server's poses put out of reach is dropped whatever
    /// distance was reported for it — the one drop left of A-10. RSC's own server checks no range.
    /// </summary>
    private bool IsWithinRange(CombatWeapon weapon, Combatant shooter, Combatant victim, double distance)
    {
        if (weapon.Mechanics?.RangeM is not { } range) return true;
        var limit = range + DistanceSlackMetres(shooter, victim);
        if (distance <= limit) return true;
        _logger.LogDebug(
            "Dropping {VictimId} of {ShooterId}: {Distance} m is beyond {TurretId}'s {Range} m reach (A-11)",
            victim.PlayerId, shooter.PlayerId, distance, weapon.TurretId, range);
        return false;
    }

    // ── the guns (spec §4.2-§4.5, §4.9) ──────────────────────────────────────────

    /// <summary>
    /// One victim of smoky, twins, ricochet, railgun, thunder or shaft, with the RSC formula of docs/RSC_PORT_SPEC.md §4 and the
    /// knockback of §4.1.4. Null drops the victim (a failed distance check, a splash victim outside the sphere). The damage is
    /// before the supply multipliers (<see cref="Multiplied"/>), which the caller applies.
    /// </summary>
    private GunHit? ResolveRscGun(
        CombatHitRequest request,
        Combatant shooter,
        Combatant victim,
        CombatHitTarget target,
        bool isSplash,
        CombatWeapon weapon,
        TurretMechanics mechanics,
        ShotContext? shot,
        ThunderBlast blast,
        int pierceOrdinal = 0)
    {
        var shotDirection = shot?.Direction ?? Zero;
        var perPoint = mechanics.ImpulsePerPointNs;
        switch (request.TurretId)
        {
            case SmokyTurretId:
            {
                // §4.2: damage R·W(d)·C, d = barrel → hit (hitscan_weapon.gd); C = × 2.0 on a crit, the crit rolled at 50 % and
                // never twice in a row per shooter and life — the RSC server's literals on every modification
                // (K/battles/weapons/SmokyWeaponHandler.kt:18,44-48,52-53; A-17; owner decision r2 of 2026-10-18: the garage's
                // CRITICAL_HIT_CHANCE / CRITICAL_HIT_DAMAGE are display only). The push is I·W(d) along the WINNING RAY, barrel
                // origin → hit (`tyvedyz(position, direction, rokakop() × w)`, AS/alternativa/tanks/models/weapon/smoky/Fiwyge.as:133-137;
                // spec §4.1.4) — not along the gun axis that battle.shot carries (hitscan_weapon.gd emits it before the auto-aim
                // resolves) — the crit not scaling it.
                var d = PlausibleDistance(request, shooter, victim, target.Distance, target, shot);
                var w = WeakeningAt(weapon, d);
                var critical = RollSmokyCritical(shooter);
                var c = critical ? SmokyCriticalMultiplier : 1.0;
                var roll = Roll(weapon);
                return new GunHit(roll * w * c, weapon.ImpactCoeff * w * perPoint, target.Point, RayOf(shot, target.Point), critical,
                    target.LocalPoint);
            }

            case TwinsTurretId:
            case RicochetTurretId:
            {
                // §4.3 (twins) and §4.1.4 (ricochet; R/server_damage.md §3.8): damage R·W(d) — RSC's server rolls R·W
                // (K/battles/weapons/TwinsWeaponHandler.kt:31-44, RicochetWeaponHandler.kt:23-36) — with d the client's own: the
                // shell's travel (twins, AS/obfuscation/venu/Qeg.as:91-95) or its whole path over the bounces (ricochet,
                // AS/obfuscation/fatik/Pizafi.as:168-181). Push I·W(d) along the shell (Qeg.as:91-101; Pizafi.as:334-342): the
                // shell's own heading at the hit, which the client sends with the hit (`targets[].direction`,
                // projectile_weapon.gd last_hit_heading) — a hit cannot say which of the shells in flight it was — else the
                // direction of the shot it spent. Twins 15 m → 65.03 … 80 m (W/twins.json:62-64), ricochet 67.38 → 81.06 … 100 m
                // with floor 0 (W/ricochet.json:72-74).
                var d = PlausibleDistance(request, shooter, victim, target.Distance, target, shot);
                if (!IsWithinRange(weapon, shooter, victim, d))
                {
                    return null;
                }

                var w = WeakeningAt(weapon, d);
                return new GunHit(Roll(weapon) * w, weapon.ImpactCoeff * w * perPoint, target.Point, target.Direction ?? shotDirection, false,
                    target.LocalPoint);
            }

            case RailgunTurretId:
            {
                // §4.4, owner decision O-W3: target i of the line (0 = the first body) takes its own roll R_i
                // (K/battles/weapons/RailgunWeaponHandler.kt:34-36, ASSUMPTION A-5) × weakeningCoeff^i, the client's own pierce
                // factor (AS/obfuscation/zoniseg/Gyly.as:182-196), and is pushed I·k^i along the shot. No distance weakening
                // (has_wwd false, SD:369). i is the number of bodies the shot went through before this one, counted here
                // (PierceLineOf); the client's own `pierceIndex` is not read (two entries both claiming 0 took the full roll
                // twice: review of 2026-10-03), and neither is the entry's place in the list (review of 2026-10-04).
                var pierce = mechanics.PierceCoeff ?? 1.0;
                var ordinal = Math.Max(0, pierceOrdinal);
                var k = Math.Pow(pierce, ordinal);
                return new GunHit(Roll(weapon) * k, weapon.ImpactCoeff * k * perPoint, target.Point, shotDirection, false,
                    target.LocalPoint);
            }

            case ThunderTurretId:
            case StrikerTurretId:
                // The striker's rocket bursts like thunder's shell: the tank it struck takes the roll along the rocket (no
                // weakening: its Mechanics.Weakening is null), every other tank within the splash sphere its own roll times the
                // falloff, the shooter's own included (docs/STRIKER_SPEC.md section 6).
                return ResolveThunder(request, shooter, victim, target, isSplash, weapon, mechanics, shot, blast);

            case ShaftTurretId:
            {
                // §4.9, owner decisions O-W4 / O-W6: a quick shot deals R and pushes I; an aimed shot deals R + (AIM_MAX − R)·f and
                // pushes I + (aimingImpact − I)·f (the client's lerp, AS/alternativa/tanks/models/weapon/shaft/Hora.as:671-675;
                // ASSUMPTION A-3 for the damage), f the drain fraction measured on the server clock at battle.shot. The aimed
                // shot has no weakening, and neither has the QUICK shot: RSC's damage.weakening {100, 100, 1} on every
                // modification (W/shaft.json:66-70,185-189,244-248,303-307) means none (correction C3), so W(d) = 1 there and the
                // generic falloff branch below leaves R and I whole. A battle.hit that says it was not aimed is scored quick.
                var f = request.Aimed == false ? null : shot?.AimFraction;
                var roll = Roll(weapon);
                if (f is not { } fraction || mechanics.Shaft is not { } shaft)
                {
                    var quickDistance = PlausibleDistance(request, shooter, victim, target.Distance, target, shot);
                    var quickWeakening = WeakeningAt(weapon, quickDistance);
                    return new GunHit(roll * quickWeakening, weapon.ImpactCoeff * quickWeakening * perPoint, target.Point, shotDirection,
                        false, target.LocalPoint);
                }

                var damage = roll + ((shaft.AimMaxDamage - roll) * fraction);
                var points = weapon.ImpactCoeff + ((shaft.AimingImpact - weapon.ImpactCoeff) * fraction);
                return new GunHit(damage, points * perPoint, target.Point, shotDirection, false, target.LocalPoint);
            }

            default:
                return new GunHit(Roll(weapon), weapon.ImpactCoeff * perPoint, target.Point, shotDirection, false);
        }
    }

    /// <summary>
    /// The railgun's pierce line of one <c>battle.hit</c>: for every listed body the shot went THROUGH, how many it went
    /// through before it — the <c>i</c> of <c>weakeningCoeff^i</c> (docs/RSC_PORT_SPEC.md §4.4). A listed tank that is not
    /// in the result takes the plain roll (<c>i</c> = 0) and raises nothing.
    /// <para>
    /// A body counts when the shell can have gone through it: a living tank that is no spawn phantom and not the shooter's
    /// own — a teammate too, whatever the friendly-fire setting, because the penetrating ray passes through every tank
    /// (<c>O/kajiz/Wega.as:41-56</c>) even where it deals nothing — and a standing wreck: owner decision r5 of 2026-10-18 makes
    /// a wreck a solid weapon target for <see cref="DeathPresentationMs"/> (it keeps its WEAPON collision group until it is
    /// removed, <c>AS/alternativa/tanks/models/tank/TankModel.as:1094,1098</c>; WC-12), so the ray goes through it as through
    /// any body (<c>O/zoniseg/Gyly.as:182-196</c>) while it takes nothing itself. An entry that is none of these — a wreck
    /// that is gone, a phantom, the shooter's own id — counts for nothing. Until the review of 2026-10-04 the count was the
    /// entry's place in the list, so such an entry listed first raised the exponent of everything behind it. The factor is 1
    /// or below: counting a body can only lower what the next one takes, so the bodies count in the order the client lists
    /// its line in.
    /// </para>
    /// Caller holds the gate.
    /// </summary>
    private Dictionary<string, int> PierceLineOf(
        IReadOnlyList<CombatHitTarget> targets,
        Combatant shooter,
        DateTime now)
    {
        var line = new Dictionary<string, int>(targets.Count, StringComparer.Ordinal);
        var listed = new HashSet<string>(StringComparer.Ordinal);
        foreach (var target in targets)
        {
            if (!listed.Add(target.PlayerId) || !_byPlayer.TryGetValue(target.PlayerId, out var body))
            {
                continue;
            }

            var wreck = body.State == TankLifeState.Dead && body.DiedAtUtc is { } died
                        && (now - died).TotalMilliseconds < DeathPresentationMs;
            if (ReferenceEquals(body, shooter) || (!body.IsAlive && !wreck) || IsProtected(body, now))
            {
                continue;
            }

            line[target.PlayerId] = line.Count;
        }

        return line;
    }

    /// <summary>
    /// Thunder (docs/RSC_PORT_SPEC.md §4.5, owner decision O-W2, ASSUMPTION A-4). The direct target takes <c>R · W(d_shot)</c> and
    /// is pushed <c>I · W(d_shot)</c> along the shot (<c>AS/obfuscation/jihadufef/Masevyfe.as:146-152</c>). Every splash victim
    /// <c>j</c> — the direct target excluded (<c>AS/obfuscation/buzoduhe/Lyfiqok.as:68</c>), the shooter included — within
    /// <c>splashDamageRadius</c> of the explosion takes its own roll <c>R_j · W(d_shot) · S(d_j)</c> and is pushed
    /// <c>splash impactForce · W(d_shot) · S(d_j)</c> radially, explosion → its centre, at the centre (<c>Lyfiqok.as:45,82-84</c>):
    /// the client's splash impulse product, the only splash curve RSC defines (correction C4). RSC's server rolls each splash
    /// victim on the weakening curve and stops at the first inactive tank (<c>K/battles/weapons/ThunderWeaponHandler.kt:54-70</c>);
    /// both defects are not ported.
    /// </summary>
    private GunHit? ResolveThunder(
        CombatHitRequest request,
        Combatant shooter,
        Combatant victim,
        CombatHitTarget target,
        bool isSplash,
        CombatWeapon weapon,
        TurretMechanics mechanics,
        ShotContext? shot,
        ThunderBlast blast)
    {
        // A striker's rocket has a life: nothing it reports can lie farther from its barrel than it can fly (the best
        // modification's top speed, for the longest life — StrikerMechanics.MaxTravelM). The burst is measured as thunder's
        // d_shot is: the reported point from the spent shot's origin, and for the direct victim also bounded from below by the
        // poses (a point reported next to the barrel for a tank hundreds of metres away does not hide it). Past that the whole
        // report is dropped: an honest rocket cannot be out there.
        if (mechanics.Striker is { MaxTravelM: > 0.0 } rocket && shot is not null)
        {
            var burstDistance = isSplash
                ? blast.ShotDistance
                : Math.Max(blast.ShotDistance, PlausibleDistance(request, shooter, victim, blast.ShotDistance, target, shot));
            if (burstDistance > rocket.MaxTravelM + StrikerBurstSlackM)
            {
                _logger.LogDebug(
                    "Dropping striker report of {ShooterId} on {VictimId}: {Distance} m from its barrel, a rocket flies {Max} m",
                    shooter.PlayerId, target.PlayerId, burstDistance, rocket.MaxTravelM);
                return null;
            }
        }

        if (!isSplash)
        {
            // d_shot is the server's own measure from the spent shot's origin to the reported hit point, bounded from below by
            // the poses like every reported distance (A-10, PlausibleDistance; with no shot on record there is nothing to
            // bound). The push follows the winning ray, barrel origin → hit (`tyvedyz(position, direction, rokakop() × w)`,
            // Masevyfe.as:151), not the gun axis battle.shot carries (splash_weapon.gd emits it before the auto-aim resolves).
            var dShot = shot is null ? blast.ShotDistance : PlausibleDistance(request, shooter, victim, blast.ShotDistance, target, shot);
            var direct = WeakeningAt(weapon, dShot);
            // WC-1: the direct target is pushed at the shooter's point in its own frame (relativeHitPoint,
            // O/jihadufef/Mihadiwo.as:157,177); the striker's rocket keeps its world point (decision D3).
            return new GunHit(Roll(weapon) * direct, weapon.ImpactCoeff * direct * mechanics.ImpulsePerPointNs, target.Point,
                RayOf(shot, target.Point), false, mechanics.Striker is null ? target.LocalPoint : null);
        }

        return mechanics.Splash is { } splash
            ? ResolveSplashVictim(request, shooter, victim, target, weapon, mechanics, splash, shot, blast)
            : null;
    }

    /// <summary>
    /// One splash victim of a shell that bursts — thunder's splash path, taking the weapon's <paramref name="splash"/>
    /// (docs/RSC_PORT_SPEC.md §4.5). Victim <c>j</c> — the direct target excluded, the shooter included under the
    /// self-damage setting (O-G6) — within <c>RadiusM</c> of the burst takes its own roll <c>R_j · W(d_shot) · S(d_j)</c> and is
    /// pushed <c>ImpactForce · W(d_shot) · S(d_j)</c> radially, burst → its centre. <c>W</c> is the weapon's own weakening over
    /// <c>d_shot</c>, the barrel → burst distance (<see cref="ThunderBlastOf"/>).
    /// </summary>
    private GunHit? ResolveSplashVictim(
        CombatHitRequest request,
        Combatant shooter,
        Combatant victim,
        CombatHitTarget target,
        CombatWeapon weapon,
        TurretMechanics mechanics,
        TurretSplash splash,
        ShotContext? shot,
        ThunderBlast blast)
    {
        // d_j: the reported explosion → victim-centre distance (battle.gd _hit_distance; Lyfiqok.as:77-80 reports the same),
        // bounded from below by the server's own explosion → centre distance less the victim's half-diagonal (the hit point's
        // slack) and what the victim covers in PoseLagSeconds (A-10). Outside the sphere the victim is dropped: the reach check.
        var dj = target.Distance;
        if (blast.Point is { } explosion && target.Centre is { } centre)
        {
            dj = Math.Max(dj, Distance(explosion, centre) - HullGeometry.Of(victim.Loadout.HullId).BoundingRadius
                - (target.Speed * PoseLagSeconds));
        }

        if (dj > splash.RadiusM)
        {
            _logger.LogDebug(
                "Dropping splash victim {VictimId} of {ShooterId}: {Distance} m is outside the {Radius} m sphere",
                target.PlayerId, shooter.PlayerId, dj, splash.RadiusM);
            return null;
        }

        var w = WeakeningAt(weapon, blast.ShotDistance);
        var s = splash.Falloff(dj);
        var point = target.Centre ?? target.Point;
        var direction = blast.Point is { } from && target.Centre is { } to && Direction(from, to) is { } radial
            ? radial
            : shot?.Direction ?? Zero;
        // WC-2: thunder's splash victim is pushed at its own centre (`body.state.position`, Lyfiqok.as:84), never at a local point
        // the client listed for it; the striker's splash keeps its world point (decision D3).
        return new GunHit(Roll(weapon) * w * s, splash.ImpactForce * w * s * mechanics.ImpulsePerPointNs, point, direction, false,
            AtCentre: mechanics.Striker is null);
    }

    /// <summary>
    /// What a reported striker burst may exceed the farthest a rocket can fly by, metres: the barrel's own offset from the shot's
    /// origin and the hit point's place on the hull. <b>ASSUMPTION</b>, a margin and no measurement.
    /// </summary>
    public const double StrikerBurstSlackM = 6.0;

    /// <summary>
    /// The winning ray of a hitscan shot as the server can know it: the spent shot's barrel origin → the reported hit point
    /// (<c>Nypufejo.direction</c>, the direction RSC's client pushes its target along, <c>WP/smoky/Fiwyge.as:136-137</c>;
    /// <c>O/jihadufef/Masevyfe.as:151</c>; docs/RSC_PORT_SPEC.md §4.1.4 "shot ray (hit − barrel origin)"). The gun axis of the
    /// shot when the two coincide; zero with no shot on record.
    /// </summary>
    private static Vector3Dto RayOf(ShotContext? shot, Vector3Dto hitPoint)
        => shot is null ? Zero : Direction(shot.Origin, hitPoint) ?? shot.Direction;

    /// <summary>
    /// Thunder's explosion for this message: the shell's <c>staticPoint</c> on a map hit, else the direct target's reported hit
    /// point (the splash entries carry the same point); <c>d_shot</c> = that point's distance from the spent shot's barrel origin,
    /// computed here because the client's main entry carries the explosion → centre distance instead (spec §4.5). 0 — no
    /// weakening — when either end is unknown.
    /// </summary>
    private static ThunderBlast ThunderBlastOf(CombatHitRequest request, IReadOnlyList<CombatHitTarget> targets, ShotContext? shot)
    {
        var point = request.StaticPoint ?? (targets.Count > 0 ? targets[0].Point : null);
        return new ThunderBlast(point, point is not null && shot is not null ? Distance(shot.Origin, point) : 0.0);
    }

    /// <summary>
    /// Smoky's critical (docs/RSC_PORT_SPEC.md §4.2): the RSC server's <c>(1..100).random() &lt;= 50 &amp;&amp; !lastIsCritical</c>
    /// (<see cref="SmokyCriticalChance"/>; <c>K/battles/weapons/SmokyWeaponHandler.kt:18,44,46,48</c>; A-17), whatever the
    /// modification. The roll is drawn on every resolved smoky hit, also while the memory forbids a crit (<c>:44</c> draws
    /// before <c>:46</c> tests), and every resolved hit updates the memory, as RSC's <c>fireTarget</c> does.
    /// </summary>
    private bool RollSmokyCritical(Combatant shooter)
    {
        var roll = _critRoll();
        var critical = !shooter.LastSmokyCritical && roll < SmokyCriticalChance;
        shooter.LastSmokyCritical = critical;
        return critical;
    }

    /// <summary>
    /// How far a shaft's aim may seem to begin before its pool is full again, in ms: the two frames that are compared — the
    /// shot that emptied the pool and the <c>battle.aim</c> that begins the next aim — each arrive with their own delay.
    /// <b>ASSUMPTION</b>: what the shot gate itself allows a frame (<see cref="BurstCreditMs"/> plus
    /// <see cref="ClockToleranceMs"/>). An aim that seems to begin earlier than this is scored as a quick shot.
    /// </summary>
    public const int ShaftRefillToleranceMs = BurstCreditMs + ClockToleranceMs;

    /// <summary>
    /// One accepted shaft shot at <paramref name="now"/> (spec §4.9): returns its aimed fraction
    /// <c>f = clamp((t_shot − t_aimStart) · discharge_rate / max_energy, 0, 1)</c> on the server clock (<c>SD:35,37</c>: full
    /// drain 3.93 / 3.49 / 3.13 / 3.00 s), or null for a quick shot, and CONSUMES the aim — the review of 2026-10-03 found one
    /// <c>battle.aim</c> scoring every later shot at the full aimed damage.
    /// <para>
    /// A quick shot is: the client's own word (<paramref name="aimed"/> false — a release during the 500 ms scope activation
    /// fires <c>hawapule(niba)</c>, <c>O/fonu/Fepiwe.as</c>; <c>WP/shaft/Hora.as:562-601</c>), no aim on record, or an aim that
    /// began before the server's mirror of the pool was full: RSC enters the scope only with a full pool (READY → ACTIVATION
    /// "after 200 ms and a full pool", <c>O/gitepy/Cawejew.as:27-37</c>; RSC's <c>minAimedShotEnergy</c> = <c>max_energy</c> =
    /// 1000 on every modification, <c>SD:35,49 / 94,108 / 133,147 / 172,186</c>).
    /// </para>
    /// <para>
    /// The mirror (<see cref="Combatant.ShaftFullAtUtc"/>) is RSC's pool in closed form (<c>Hora.as:375-379</c>): it refills at
    /// <c>charge_rate</c>; an aimed shot leaves <c>min(E, max − minAimedShotEnergy)</c> (<c>Hora.as:497</c>), 0 with RSC's data,
    /// so the refill is 1000 / 124.08 … 1000 / 130 = 8.06 … 7.69 s (<c>SD:36,95,134,173</c>); a quick shot takes <c>fastShotEnergy</c> off the pool it was charged against —
    /// the pool at the shot, or, released during the activation, the pool the scope was entered with (<c>niba</c>, the drain
    /// refunded: <c>Hora.as:570-573,600</c>), which the mirror reads the same way because it never drains. A full aimed shot
    /// therefore needs the refill, the 200 ms hold and the drain: about 12 s a cycle, as on the client.
    /// </para>
    /// </summary>
    private static double? ShaftAimFraction(Combatant shooter, CombatWeapon weapon, DateTime now, bool? aimed)
    {
        if (weapon.Mechanics?.Shaft is not { MaxEnergy: > 0, ChargeRate: > 0 } shaft)
        {
            return null;
        }

        double? fraction = null;
        if (ShaftAimStartOf(shooter, aimed) is { } start)
        {
            fraction = Math.Clamp((now - start).TotalSeconds * shaft.DischargeRate / shaft.MaxEnergy, 0.0, 1.0);
        }

        // The pool the shot leaves behind, and when it is full again.
        var pool = ShaftPoolAt(shooter, shaft, now);
        var left = fraction is { } f
            ? Math.Min(shaft.MaxEnergy * (1.0 - f), shaft.MaxEnergy - shaft.MinAimedShotEnergy)
            : pool - shaft.FastShotEnergy;
        left = Math.Clamp(left, 0.0, shaft.MaxEnergy);
        shooter.ShaftFullAtUtc = now.AddSeconds((shaft.MaxEnergy - left) / shaft.ChargeRate);
        // Consumed: the next shot is aimed only after a new battle.aim (SetAiming restamps it).
        shooter.AimStartedUtc = null;
        return fraction;
    }

    /// <summary>
    /// When the aim of the shot being taken began, or null for a QUICK shot (<see cref="ShaftAimFraction"/>): the client's
    /// own word, no aim on record, or an aim that began before the mirror of the pool was full.
    /// </summary>
    private static DateTime? ShaftAimStartOf(Combatant shooter, bool? aimed)
        => aimed != false && shooter.IsAiming && shooter.AimStartedUtc is { } start
           && (shooter.ShaftFullAtUtc is not { } fullAt || start.AddMilliseconds(ShaftRefillToleranceMs) >= fullAt)
            ? start
            : null;

    /// <summary>The server's mirror of shaft's pool at <paramref name="now"/>, 0 … <c>max_energy</c> (<see cref="ShaftAimFraction"/>).</summary>
    private static double ShaftPoolAt(Combatant shooter, ShaftMechanics shaft, DateTime now)
    {
        var missing = shooter.ShaftFullAtUtc is { } refill && refill > now ? (refill - now).TotalSeconds * shaft.ChargeRate : 0.0;
        return Math.Clamp(shaft.MaxEnergy - missing, 0.0, shaft.MaxEnergy);
    }

    /// <summary>
    /// Whether a shaft shot at <paramref name="now"/> is a quick shot the pool cannot pay for. RSC's quick shot goes only
    /// when the pool holds <c>fastShotEnergy</c>, which it then spends (<c>WP/shaft/Hora.as:570-573</c>; shaft_weapon.gd
    /// <c>is_ready</c>, <c>_quick_shot</c>), so an honest client never sends one below it. On a stock row the reload is at
    /// least the refill of one quick shot (M0: 3.59 s against 443.28 / 124.08 = 3.57 s) and the reload gate alone was
    /// enough; Rapid-fire mode (docs/GARAGE_2017_2019_SPEC.md §3.6 Shaft row 4: <c>reload =0.5</c>,
    /// <c>energyPerShot =375</c>, <c>energyRecharge ×0.85</c>) makes the POOL the limit — two shots from a full pool, then
    /// one per 375 / 105.468 = 3.56 s — where the reload gate alone took one every 0.5 s (reviewer's probe of 2026-10-04,
    /// M0, 20 s: 41 shots accepted where the pool pays for 8).
    /// <para>
    /// The mirror (<see cref="ShaftPoolAt"/>) never drains and is never below the client's pool, so it refuses no honest
    /// shot; the allowance is what the shot gate gives a frame, in energy: <see cref="ShaftRefillToleranceMs"/> of
    /// refill. An aimed shot is not asked (it is entered on a full pool, <see cref="ShaftAimStartOf"/>). Nothing is
    /// changed here: a refused shot leaves the mirror and the gate as they were.
    /// </para>
    /// </summary>
    private static bool ShaftQuickShotLacksEnergy(Combatant shooter, CombatWeapon weapon, DateTime now, bool? aimed)
    {
        if (weapon.Mechanics?.Shaft is not { MaxEnergy: > 0, ChargeRate: > 0 } shaft || ShaftAimStartOf(shooter, aimed) is not null)
        {
            return false;
        }

        var allowance = ShaftRefillToleranceMs / 1000.0 * shaft.ChargeRate;
        return ShaftPoolAt(shooter, shaft, now) + allowance < shaft.FastShotEnergy;
    }

    private static double Distance(Vector3Dto a, Vector3Dto b)
    {
        var x = a.X - b.X;
        var y = a.Y - b.Y;
        var z = a.Z - b.Z;
        return Math.Sqrt((x * x) + (y * y) + (z * z));
    }

    /// <summary>The unit vector <paramref name="from"/> → <paramref name="to"/>, or null when the two coincide.</summary>
    private static Vector3Dto? Direction(Vector3Dto from, Vector3Dto to)
    {
        var length = Distance(from, to);
        return length < 1e-6 ? null : new Vector3Dto((to.X - from.X) / length, (to.Y - from.Y) / length, (to.Z - from.Z) / length);
    }
}
