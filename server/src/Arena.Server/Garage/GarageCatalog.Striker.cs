using System.Collections.Immutable;
using System.Collections.ObjectModel;
using Arena.Contracts.Garage;

namespace Arena.Server.Garage;

/// <summary>
/// The striker's garage row (docs/STRIKER_SPEC.md). A hand-written turret beside hammer and vulcan — it is not an RSC row, so
/// <c>rsc_items.json</c> and its generator know nothing of it — but, unlike them, with <see cref="TurretMechanics"/>: the
/// explosion's <see cref="TurretSplash"/> and the laser's reach <see cref="TurretMechanics.RangeM"/> are what the combat layer
/// resolves a rocket by (<c>CombatRscDamage.ResolveRscGun</c>, <c>CombatStriker.cs</c>).
/// <para>
/// Every number comes from <see cref="StrikerProfileData"/> (<c>GarageCatalog.Striker.g.cs</c>, generated from
/// <c>server/tools/striker/striker_profile.json</c>): the wiki's Striker page as it stood on 2018-10-15 (docs/BALANCE_2018.md,
/// <c>apply_balance_2018.js</c>) — damage, reload, aiming time, rocket speed, shell angular velocity, range, impact, recoil,
/// rotation, the three-point splash, the garage's rank gates and prices. The policies no source gives (tap window, flight limit, the curves inside
/// the acceleration phase) are marked as such there.
/// </para>
/// </summary>
public sealed partial class GarageCatalog
{
    private static GarageCatalogItem StrikerTurret()
    {
        var common = StrikerProfileData.Common;
        var maxTravelM = StrikerProfileData.Modifications
            .Max(m => RocketTravelBoundM(common, m.RocketInitialSpeedMps, m.RocketMaxSpeedMps));
        var modifications = ImmutableArray.CreateBuilder<GarageModification>(StrikerProfileData.Modifications.Length);
        foreach (var data in StrikerProfileData.Modifications)
        {
            modifications.Add(StrikerModification(data, common, maxTravelM));
        }

        return new GarageCatalogItem(
            "striker",
            GarageCategories.Turret,
            new LocalizedTextDto(
                "Striker",
                "Страйкер"),
            new LocalizedTextDto(
                "Four barrels, two ways to fire: tap for a single rocket, or hold to paint a target with the laser and send four homing rockets after it.",
                "Четыре ствола и два режима огня: короткое нажатие — одна ракета, удержание — лазер захватывает цель, и вслед за ней уходят четыре самонаводящиеся ракеты."),
            modifications.MoveToImmutable(),
            null);
    }

    /// <summary>One garage row of the striker: the stats the wire carries and the mechanics the combat layer resolves by.</summary>
    private static GarageModification StrikerModification(StrikerModificationData data, StrikerCommon common, double maxTravelM)
    {
        var stats = new Dictionary<string, double>(7, StringComparer.Ordinal)
        {
            // The damage roll of ONE rocket (a salvo is four of them), the reload gate between cycles, and the turret rotation
            // in degrees on the wire like every turret's (PHYSICS_SPEC.md §3).
            ["damageMin"] = data.DamageMin,
            ["damageMax"] = data.DamageMax,
            ["reloadSeconds"] = data.ReloadMs / MillisecondsPerSecond,
            ["turnSpeed"] = data.TurretRotationRadPerSecond * DegreesPerRadian,
            ["turnAcceleration"] = data.TurretTurnAccelerationRadPerSecond2 * DegreesPerRadian,
            // The two display numbers of its garage columns, as hammer's and vulcan's: the laser's reach in metres and the
            // impact force (points x 100).
            ["range"] = data.LockRangeM,
            ["impact"] = Math.Round(data.ImpactForce * 100.0, 2, MidpointRounding.AwayFromZero),
        };
        AddDisplayStats(stats, "striker", data.Level);

        var mechanics = new TurretMechanics(
            ImpulsePerPointNs: RscImpulseNewtonSecondsPerPoint,
            ImpactForce: data.ImpactForce,
            Kickback: data.Kickback,
            Weakening: null, // a rocket is not weakened by the distance it flew (nothing in the brief says so)
            FixedDamage: null,
            HealPerTick: null,
            SelfHealPercent: null,
            PierceCoeff: null,
            ChargeMs: null,
            Splash: new TurretSplash(common.SplashFullDamageRadiusM, common.SplashMinimumDamageRadiusM,
                common.SplashMinimumDamagePercent, data.SplashImpactForce,
                AvgRadiusM: common.SplashAverageRadiusM, AvgPercent: common.SplashAveragePercent),
            RangeM: data.LockRangeM,
            TickMs: null,
            Shaft: null,
            Striker: new StrikerMechanics(
                AcquisitionMs: data.AcquisitionMs,
                LockGraceMs: common.LockRecoveryGraceMs,
                SalvoRockets: common.SalvoRockets,
                SalvoIntervalMs: common.SalvoIntervalMs,
                MaxFlightMs: (int)Math.Round(common.MaxFlightSeconds * MillisecondsPerSecond, MidpointRounding.AwayFromZero),
                MaxTravelM: maxTravelM,
                SalvoReloadMs: common.SalvoReloadMs));

        return new GarageModification(
            data.Level,
            data.Price,
            data.RankId,
            new ReadOnlyDictionary<string, double>(stats),
            // Combat only — ToDto() drops both.
            data.ImpactForce,
            mechanics);
    }

    /// <summary>
    /// The farthest a rocket can have flown by the end of its life, metres: the launch speed <paramref name="launchMps"/> rising
    /// linearly to <paramref name="topSpeedMps"/> over the acceleration phase, then cruising, for
    /// <see cref="StrikerCommon.MaxFlightSeconds"/>. The largest bound over the modifications bounds every
    /// row. It is a bound for a reported burst (nothing the
    /// rocket does gets it farther from its barrel than this path length), not a rule of the game.
    /// </summary>
    private static double RocketTravelBoundM(StrikerCommon common, double launchMps, double topSpeedMps)
    {
        var launch = launchMps;
        var ramp = Math.Max(common.AccelerationPhaseSeconds, 0.0);
        var life = Math.Max(common.MaxFlightSeconds, 0.0);
        if (ramp <= 0.0)
        {
            return topSpeedMps * life;
        }

        if (life <= ramp)
        {
            var speedAtEnd = launch + ((topSpeedMps - launch) * (life / ramp));
            return 0.5 * (launch + speedAtEnd) * life;
        }

        return (0.5 * (launch + topSpeedMps) * ramp) + (topSpeedMps * (life - ramp));
    }
}
