using System.Collections.Concurrent;
using System.Collections.Immutable;
using Arena.Contracts.Garage;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Players;
using Microsoft.Extensions.Logging.Abstractions;

namespace Arena.Server.Battles;

/// <summary>One player's kill / death / score counters in the battle they are in (WEAPONS_SPEC.md §5.4).</summary>
public readonly record struct CombatCounters(int Kills, int Deaths, int Score)
{
    /// <summary>All zero: what a player who has neither fired nor been hit — or who is in no battle — publishes.</summary>
    public static CombatCounters Empty { get; }
}

/// <summary>
/// Reads the counters stamped on every <c>PlayerRef</c> a roster publishes, so <see cref="Battle"/> can fill
/// <c>kills</c> / <c>deaths</c> / <c>score</c> without knowing about combat — exactly the shape
/// <see cref="Arena.Server.Realtime.IPingSource"/> already has for <c>pingMs</c>.
/// </summary>
public interface ICombatScoreSource
{
    /// <summary>That player's counters, or <see cref="CombatCounters.Empty"/> when they have none.</summary>
    CombatCounters GetCounters(string playerId);

    /// <summary>
    /// That player's counters <em>in <paramref name="battleId"/></em> — what a roster of that battle stamps. A source that
    /// knows which battle a player's counters were earned in returns <see cref="CombatCounters.Empty"/> for any other
    /// battle, so a roster can never show the kills and deaths of a battle the player came from. The default ignores
    /// the battle, for a source that does not know.
    /// </summary>
    CombatCounters GetCounters(string playerId, string battleId) => GetCounters(playerId);
}

/// <summary>
/// The equipped loadout of one player, reduced to what combat needs. <paramref name="MaxHealth"/> is the hull's
/// <c>armor</c> at the owned modification level — decision D-6 makes that stat the TankiVerse hull <c>hp</c>, so damage
/// lands on it directly with none of the Java server's normalised 0..10000 bar (recon 05 §2.1/§2.2).
/// <para>
/// <paramref name="PaintId"/> is not a combat number: it rides here because this is the one garage read the server makes
/// per battle, and the hub publishes the same snapshot as the player's <c>loadout</c> (<see cref="ToWire"/>), so what
/// other clients draw and what the <c>wrong_turret</c> check accepts come from one read. It is empty only for a source
/// that has no paint to report (a test fake); <see cref="GarageLoadoutSource"/> always fills it.
/// </para>
/// <para>
/// <paramref name="TurretSkinId"/> / <paramref name="HullSkinId"/> are the loadout values of
/// docs/GARAGE_2017_2019_SPEC.md §6.7.1.
/// </para>
/// </summary>
public sealed record CombatLoadout(
    string TurretId,
    int TurretModification,
    string HullId,
    int HullModification,
    double MaxHealth,
    string PaintId = "",
    string? TurretSkinId = null,
    string? HullSkinId = null,
    string? ShotEffectId = null,
    string? Resistances = null)
{
    /// <summary>
    /// The five look-deciding values and the two skins of docs/GARAGE_2017_2019_SPEC.md §6.2 (each skin omitted on the wire
    /// when null), as a <c>PlayerRef</c> publishes them, and the protection modules the tank wears (<see cref="Resistances"/>,
    /// omitted when none) for the nameplates.
    /// </summary>
    public TankLoadoutDto ToWire() => new(HullId, HullModification, TurretId, TurretModification, PaintId,
        TurretSkinId, HullSkinId, ShotEffectId, Resistances);

    /// <summary>
    /// Whether <paramref name="other"/> is the same EQUIPMENT (docs/GARAGE_2017_2019_SPEC.md §6.7.4): hull, turret, their
    /// modifications and the paint. <see cref="MaxHealth"/> and the two skins are left out of the comparison — a skin that
    /// was mounted while the player was in a battle is not an equipment change (no self-destruct, no cooldown: §2.6, §4.5)
    /// and reaches the tank at its next spawn instead (<see cref="RefreshedFrom"/>).
    /// </summary>
    /// <summary>
    /// This loadout as a battle sees it: with the protection modules when the battle's <c>Protection</c> setting is on, without
    /// them when it is off (protection modules design notes) — no damage reduction, no icons.
    /// </summary>
    public CombatLoadout ForProtection(bool enabled) => enabled || Resistances is null ? this : this with { Resistances = null };

    public bool SameEquipmentAs(CombatLoadout? other)
        => other is not null
           && this == other with
           {
               MaxHealth = MaxHealth,
               TurretSkinId = TurretSkinId,
               HullSkinId = HullSkinId,
               ShotEffectId = ShotEffectId,
           };

    /// <summary>
    /// This loadout with what a spawn takes over from the garage's (docs/GARAGE_2017_2019_SPEC.md §6.7.4): the skins. A skin
    /// belongs to the item, whatever its modification, so it is refreshed while the garage still holds the SAME item.
    /// </summary>
    public CombatLoadout RefreshedFrom(CombatLoadout garage)
    {
        ArgumentNullException.ThrowIfNull(garage);
        var refreshed = this;
        if (string.Equals(garage.TurretId, TurretId, StringComparison.Ordinal))
        {
            refreshed = refreshed with { TurretSkinId = garage.TurretSkinId, ShotEffectId = garage.ShotEffectId };
        }

        if (string.Equals(garage.HullId, HullId, StringComparison.Ordinal))
        {
            refreshed = refreshed with { HullSkinId = garage.HullSkinId };
        }

        return refreshed;
    }
}

/// <summary>
/// Where <see cref="CombatService"/> reads a player's equipped loadout. Abstracted so the combat rules can be tested
/// without SQLite; <see cref="GarageLoadoutSource"/> is the real one.
/// </summary>
public interface ICombatLoadoutSource
{
    Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken);
}

/// <summary>
/// Immutable view of one player's combat state. <paramref name="IsAlive"/> is "on the field" (newcome or active);
/// <paramref name="State"/> says which (docs/BATTLE_LIFECYCLE.md "Respawn"), <paramref name="Incarnation"/> is the life
/// it is about and <paramref name="RespawnAtUtc"/> when a dead tank is due back (null when no respawn is scheduled).
/// </summary>
public sealed record CombatantSnapshot(
    string PlayerId,
    string BattleId,
    string TurretId,
    int TurretModification,
    string HullId,
    double Health,
    double MaxHealth,
    bool IsAlive,
    bool IsAiming,
    int Kills,
    int Deaths,
    int Score,
    DateTime? RespawnAtUtc,
    TankLifeState State = TankLifeState.Active,
    int Incarnation = 0,
    double Temperature = 0);

/// <summary>Result of <see cref="CombatService.TryShootAsync"/>: an error code, or null when the shot is accepted.</summary>
public sealed record CombatShotResult(string? ErrorCode)
{
    public static CombatShotResult Accepted { get; } = new((string?)null);

    public bool IsSuccess => ErrorCode is null;
}

/// <summary>One victim of a <c>battle.hit</c>, with the membership and team facts the caller already resolved.</summary>
/// <param name="SameTeam">
/// True when victim and shooter are on the same team of a team battle. Isida reads it to choose heal over damage
/// (recon 05 §5.1); every other weapon reads it for the battle's friendly-fire gate (<see cref="CombatHitRequest.FriendlyFire"/>).
/// </param>
/// <param name="Distance">
/// The client-reported distance (docs/RSC_PORT_SPEC.md §4.1.2, owner decision O-G3): barrel → hit for smoky, the shell's travel for
/// twins, the whole path for ricochet, muzzle → hit for the streams and isida, explosion → victim centre for a thunder splash
/// victim. The RSC weakening reads it; ASSUMPTION A-10 checks it against <paramref name="Centre"/>.
/// </param>
/// <param name="Centre">
/// RSC port: the victim's body centre on the server's latest plausible pose (<c>TankStateService.Latest</c> +
/// <see cref="HullGeometry.Centre"/>), which the hub fills; null when there is no pose (an in-process caller, a tank that has
/// not reported one yet), and every check that needs it then passes.
/// </param>
/// <param name="Direction">
/// Optional unit direction of the shell at the hit (twins' shell heading, ricochet's last bounce segment, spec §4.1.4); null
/// means the direction of the shot the hit spends.
/// </param>
/// <param name="Speed">
/// The victim's speed on that pose, m/s (0 without one): what the distance check of ASSUMPTION A-10 allows for the pose's lag
/// (<see cref="CombatService.PoseLagSeconds"/>).
/// </param>
/// <param name="LocalPoint">
/// RSC port (WC-1): the hit point in the victim body's own frame as the shooter drew it, metres (<c>battle.hit.targets[].localPoint</c>,
/// bounded by <see cref="CombatService.MaxHitLocalPointMetres"/> on the wire), or null. A direct hit of smoky, twins, ricochet,
/// railgun, thunder or shaft relays it on <see cref="CombatDamage.LocalPoint"/>; nothing else reads it.
/// </param>
/// <param name="Pellets">
/// Hammer only: how many of the volley's <see cref="CombatService.HammerPelletCount"/> pellets this victim took (1..20 on the wire), or
/// null for all of them. The victim takes that share of the row's damage and of its impulse.
/// </param>
/// <remarks>
/// <paramref name="PierceIndex"/> is the client's own index and is validated on the wire only: the railgun's pierce factor
/// counts the bodies of the message itself (docs/RSC_PORT_SPEC.md §4.4).
/// </remarks>
public sealed record CombatHitTarget(
    string PlayerId,
    Vector3Dto Point,
    double Distance,
    int PierceIndex,
    bool SameTeam,
    Vector3Dto? Centre = null,
    Vector3Dto? Direction = null,
    double Speed = 0.0,
    Vector3Dto? LocalPoint = null,
    int? Pellets = null);

/// <summary>One resolved <c>battle.hit</c>, as the four validated fields plus its target list.</summary>
/// <param name="FriendlyFire">
/// battle_create (BATTLE_SPEC.md §8.5): the battle's friendly-fire setting (<see cref="BattleSettings.FriendlyFire"/>).
/// Off — the reference default (CreateBattleForm.as:454) and this record's — a teammate other than the shooter takes no
/// damage at all: `if (battleInfo.team &amp;&amp; controller != damager &amp;&amp; same team &amp;&amp; !friendlyFire) return;`
/// (server-main/.../battles/TankKillModel.java:60-63). RSC port (WC-3): a teammate struck by one of the nine RSC turrets' guns
/// is still pushed — a <see cref="CombatDamage"/> with damage 0 and its health as it was (RSC drops the damage only,
/// <c>K/battles/DamageProcessor.kt:70-75</c>); the streams, hammer, vulcan and the striker leave it alone. On, the teammate is
/// damaged, and killing them gives the victim a death but the killer no kill and no score (TankKillModel.java:252-257). Isida's
/// heal on an ally is not damage and ignores it.
/// </param>
/// <param name="RequireShot">
/// Final fix pass (hit authority): true for a <c>battle.hit</c> off the wire (the WebSocket hub always sets it). A hit of a
/// gun — every turret with no tick period — must then spend a shot the server accepted (<c>battle.shot</c>,
/// <see cref="CombatService.TryShootAsync"/>) no more than <see cref="CombatService.ShotHitWindowMs"/> earlier: one shot
/// per message for the pierce line and the splash (railgun, shaft, thunder), one shot per victim for the single-victim guns
/// (smoky, twins, ricochet, hammer), and a message with no shot left is refused <c>too_soon</c>. The reference ties the
/// damage to the fire message itself and runs the reload anticheat on it (SmokyModel.java:38-57 → FireableWeaponAnticheatModel
/// .check → cheatDetected, one victim per smoky shot). A tick weapon must report its <c>tickPeriod</c> (the tick gate cannot
/// be skipped by leaving it out) and, since 2026-10-13, is asked for the press behind the tick (CombatTickPress.cs) and — a
/// vulcan or an isida — resolved for one victim. False — the default — for the in-process callers (the unit tests, the mine
/// damage), which resolve a hit without a shot.
/// </param>
/// <param name="EndedOnMap">
/// True when the shot ended on the map instead of on a tank (<c>battle.hit</c>'s <c>staticPoint</c>, which the hub passes
/// on). A thunder shell then has no main target — the client lists only the tanks its explosion reached — so every listed
/// victim is splash (audit of 2026-10-01; RSC <c>fire_static</c>, docs/RSC_PORT_SPEC.md §4.5), never the direct hit that list
/// position 0 would otherwise be.
/// </param>
/// <param name="StaticPoint">
/// RSC port: that terminal point itself — thunder's explosion on a map hit, from which <c>d_shot</c> is measured (spec §4.5).
/// </param>
/// <param name="ShooterCentre">
/// RSC port: the shooter's body centre on the server's latest pose (null without one), for the distance check of ASSUMPTION A-10.
/// </param>
/// <param name="Aimed">
/// RSC port (spec §4.9): shaft's optional word that this shot was aimed. False scores the shot as a quick one whatever the
/// server's aim clock says; true or absent leaves it to that clock, which never upgrades a quick shot.
/// </param>
/// <param name="SelfDamage">
/// RSC port, owner decision O-G6: whether the shooter's own tank takes its thunder splash and its ricochet rebound —
/// <c>SelfDamageEnabled</c>, on by default (<c>K/battles/BattleProperty.kt:11</c>; <c>K/battles/DamageProcessor.kt:74</c>).
/// </param>
/// <param name="ShooterSpeed">
/// The shooter's speed on its latest pose, m/s (0 without one), for the pose lag of ASSUMPTION A-10
/// (<see cref="CombatService.PoseLagSeconds"/>).
/// </param>
/// <param name="RocketId">
/// Striker only (docs/STRIKER_SPEC.md section 6): the rocket that exploded, the id its <c>battle.shot</c> carried. With
/// <see cref="RequireShot"/> the explosion spends exactly that rocket, once; a missing, unknown, spent or expired id is
/// <c>too_soon</c> and nothing is dealt.
/// </param>
public sealed record CombatHitRequest(
    string BattleId,
    string ShooterId,
    string TurretId,
    int Modification,
    IReadOnlyList<CombatHitTarget> Targets,
    int? TickPeriodMs,
    bool FriendlyFire = false,
    bool RequireShot = false,
    bool EndedOnMap = false,
    Vector3Dto? StaticPoint = null,
    Vector3Dto? ShooterCentre = null,
    bool? Aimed = null,
    bool SelfDamage = true,
    double ShooterSpeed = 0.0,
    int? RocketId = null);

/// <summary>
/// One victim's resolved damage; maps field for field onto <see cref="BattleDamagedPayload"/>. <paramref name="Critical"/> is
/// smoky's critical hit (docs/RSC_PORT_SPEC.md §4.2), which every client draws. <paramref name="LocalPoint"/> (a direct hit of the
/// nine RSC turrets: the shooter's point in the victim's own frame) and <paramref name="AtCentre"/> (a thunder splash victim) say
/// where the victim's client applies the push (WC-2); both unset, it applies it at <paramref name="Point"/>.
/// </summary>
public sealed record CombatDamage(
    string PlayerId,
    double Health,
    double MaxHealth,
    string SourcePlayerId,
    double Damage,
    double Impulse,
    Vector3Dto Point,
    Vector3Dto Direction,
    bool Critical = false,
    Vector3Dto? LocalPoint = null,
    bool AtCentre = false);

/// <summary>One target's resolved heal; maps field for field onto <see cref="BattleHealedPayload"/>.</summary>
public sealed record CombatHeal(string PlayerId, double Health, double MaxHealth, string SourcePlayerId, double Amount);

/// <summary>
/// One kill; its first four fields map field for field onto <see cref="BattleKilledPayload"/>. <paramref name="Credited"/> is
/// true for the kill of an enemy (not a self-kill, a self-destruction, a burn death or a teammate under friendly fire), and
/// <paramref name="Contributors"/> is the enemy damage of the shared-kill window (docs/EXPERIENCE_2015.md §3) — both for
/// the hub, which splits the kill's points; neither goes on the wire.
/// </summary>
public sealed record CombatKill(
    string VictimId,
    string? KillerId,
    string TurretId,
    int RespawnInMs,
    bool Credited = false,
    ImmutableArray<KillContribution> Contributors = default);

/// <summary>
/// One tick of a vulcan's burn: the health it took (<see cref="Damage"/>, which maps onto
/// <see cref="BattleDamagedPayload"/> with no source, no impulse and no direction) and, when it was the last of the
/// tank's health, the kill it caused.
/// </summary>
public sealed record CombatBurnTick(string BattleId, CombatDamage Damage, CombatKill? Kill);

/// <summary>
/// Result of <see cref="CombatService.ResolveHitAsync"/>. Either <see cref="ErrorCode"/> is set and nothing changed, or
/// it is null and the three lists say what to broadcast, in this order: damage, heals, kills.
/// </summary>
public sealed record CombatHitResult(
    string? ErrorCode,
    ImmutableArray<CombatDamage> Damaged,
    ImmutableArray<CombatHeal> Healed,
    ImmutableArray<CombatKill> Killed)
{
    public bool IsSuccess => ErrorCode is null;

    public static CombatHitResult Fail(string errorCode) => new(errorCode, [], [], []);
}

/// <summary>
/// The authoritative combat layer: health, the reload and tick clocks, damage resolution, heals, kills and respawn
/// (WEAPONS_SPEC.md §5.6). One instance for the whole server; state is per player, keyed by the battle they are in.
/// <para>
/// All mutable state sits behind a private <c>_gate</c> lock and every public member returns immutable snapshots, the
/// discipline <see cref="BattleService"/> uses (CONVENTIONS.md → Thread safety). The two async members hold no lock
/// across an <c>await</c>: they resolve loadouts first (a database read) and then take the lock once.
/// </para>
/// <para>
/// What this layer is <em>not</em>: it does not simulate. It holds no position, no raycast, no line of sight and no
/// hitbox — a tank's pose is relayed, not judged, by <see cref="TankStateService"/> and the hub's
/// <c>battle.tank.state</c> arm, and this layer never reads it. Who was hit is the shooter client's word, checked against
/// membership, liveness, the equipped loadout and the clock. That is the same trust boundary the original had
/// (recon 05 §3.4), minus its client-chosen reload integer.
/// </para>
/// </summary>
public sealed partial class CombatService : ICombatScoreSource
{
    /// <summary>
    /// The pause between death and the spawn sequence: RSC's wreck is removed and the client asks to respawn 3 000 ms after the
    /// death (<c>Nava(getTimer() + 3000)</c>, <c>AS/alternativa/tanks/models/tank/TankModel.as:1098</c>;
    /// <c>AS/alternativa/tanks/models/tank/spawn/Nava.as:56-61</c> → <c>K/commands/handlers/BattleHandler.kt:151-156</c>), the
    /// reference's <c>TIME_TO_PREPARE_SPAWN</c> too (TankRespawnScheduler.java:21).
    /// </summary>
    public const int RespawnPrepareDelayMs = 3_000;

    /// <summary>
    /// The spawn sequence itself (owner decision r11 of 2026-10-18, RSC): the fly camera's 3 000 ms
    /// (<c>foky</c>, <c>AS/alternativa/tanks/models/battle/battlefield/BattlefieldModel.as:171</c>;
    /// <c>AS/alternativa/tanks/models/tank/spawn/Pipujic.as:25,30-32</c>) and the server's <c>delay(1000)</c> before the spawn
    /// (<c>K/commands/handlers/BattleHandler.kt:167</c>). It was TankiVerse's 5 000 ms <c>TIME_TO_SPAWN</c>
    /// (TankRespawnScheduler.java:22).
    /// </summary>
    public const int RespawnSpawnDelayMs = 4_000;

    /// <summary>
    /// What <c>battle.killed.respawnInMs</c> carries and how long a tank stays dead: <b>7 000 ms</b>, the two delays above one
    /// after the other — the prepare, then the spawn sequence from the moment the prepare was due (RSC's two client round trips
    /// are not ported: the server runs the whole timeline on its own clock, ASSUMPTION A-S30). The phantom's 3 000 ms
    /// (<see cref="ActivationDelayMs"/>) follow it and are not part of this number.
    /// </summary>
    public const int RespawnDelayMs = RespawnPrepareDelayMs + RespawnSpawnDelayMs;

    /// <summary>
    /// Score for a lone kill: 10 (TankKillModel.java:301; the 2015 wiki's DM and lone team-mode kill,
    /// <see cref="ExperienceOptions.DmKillPoints"/>). The kill's points are no longer added here: the hub splits them —
    /// the 15-point shared kill and the 20-point flag carrier need the mode, the teams and the flags (docs/EXPERIENCE_2015.md
    /// §3, <see cref="AddKillScore"/>).
    /// </summary>
    public const int KillScore = 10;

    /// <summary>
    /// Smoky's critical chance on the server: <c>(1..100).random() &lt;= 50</c> (<c>K/battles/weapons/SmokyWeaponHandler.kt:44,46</c>),
    /// on every modification — the garage's <c>CRITICAL_HIT_CHANCE</c> (<c>W/smoky.json:43,150,257,364</c>) is display only
    /// (owner decision r2 of 2026-10-18).
    /// </summary>
    public const double SmokyCriticalChance = 0.5;

    /// <summary>
    /// Smoky's critical multiplier on the server: <c>damage × 2.0</c> (<c>SmokyWeaponHandler.kt:52-53</c>), on every modification —
    /// the garage's <c>CRITICAL_HIT_DAMAGE</c> (<c>W/smoky.json:47,154,261,368</c>) is display only (owner decision r2).
    /// </summary>
    public const double SmokyCriticalMultiplier = 2.0;

    // RSC port (docs/RSC_PORT_SPEC.md §4.4, §4.10): decision D-7's pierce factors (damage × 0.5, impulse × 0.8 per pierced body)
    // are gone. Only the railgun pierces, and its target i takes weakeningCoeff^i on both (TurretMechanics.PierceCoeff).

    /// <summary><c>WeaponConst.BASE_IMPACT_FORCE</c> (weapon/WeaponConst.as:6), the scale of every <c>impactCoeff</c>.</summary>
    private const double BaseImpactForce = 5_000_000.0;

    /// <summary>The original's forces are in centimetre units; this is the factor that makes them newtons.</summary>
    private const double ForceToNewtons = 0.01;

    /// <summary>
    /// <c>PHYSICS_STEP_MILLIS = 30</c> (battlefield/BattlefieldModel.as:145), in seconds. The original cleared its force
    /// accumulators every step, so one <c>addWorldForceScaled</c> call was an impulse of <c>F × 0.03 s</c>.
    /// </summary>
    private const double PhysicsStepSeconds = 0.03;

    /// <summary>
    /// Newton-seconds of <c>battle.damaged.impulse</c> per point of a turret's <c>impactCoeff</c> for <b>hammer, vulcan and the
    /// mines</b>: <b>1 500</b>, the product of the three TankiVerse constants above (docs/WEAPONS_SPEC.md §2.5), kept for them by
    /// decision D3 of docs/RSC_PORT_SPEC.md. The nine RSC turrets use <see cref="RscImpulseNewtonSecondsPerCoeff"/> (1 650, a
    /// 33 ms step). It is the client's own <c>Weapon.TANKIVERSE_IMPULSE_PER_COEFF</c> to the digit, which is the point: the
    /// client applies the field as newton-seconds outright and cannot recover the coefficient, because <c>battle.damaged</c>
    /// carries <c>sourcePlayerId</c> and no <c>turretId</c>. So the server does the multiplication and both halves mean the same
    /// thing.
    /// </summary>
    public const double ImpulseNewtonSecondsPerCoeff = BaseImpactForce * ForceToNewtons * PhysicsStepSeconds;

    /// <summary>
    /// What share of its row's impulse a vulcan hit tick pushes its victim with: <b>0.25</b>. The row's <c>impactCoeff</c> (the
    /// wiki's impact / 100) is the display number of a weapon that lands a tick every 250 ms, and at the full
    /// <see cref="ImpulseNewtonSecondsPerCoeff"/> it shoved a hunter 0.4 m/s (M0) to 1.8 m/s (M3) per tick — a wall of lead that
    /// punched the victim across the map. The original's vulcan is a pressure (<c>impactForce</c> 6.7 N per frame,
    /// spinup_weapon.gd KEY_RECOIL_FORCE), not a kick. Applied to the pushed impulse only: the garage's impact number and the
    /// damage are untouched. One constant to change it.
    /// </summary>
    public const double VulcanImpulseScale = 0.25;

    // RSC port: thunder's splash sphere is the row's splashDamageRadius, 12 m on every modification (SD:254,272,685,703;
    // TurretMechanics.Splash), no longer a 10 m constant.

    /// <summary>
    /// The tick period of firebird, freeze and isida, in ms: RSC's <c>tickIntervalMsec</c> (firebird <c>SD:216,236,20,79</c>,
    /// freeze <c>SD:484,451,405,359</c>) and isida's <c>checkPeriodMsec</c> (<c>SD:561,525,650,631</c>) are 500 on every
    /// modification (docs/RSC_PORT_SPEC.md §4.6-§4.8).
    /// </summary>
    public const int StreamTickPeriodMs = 500;

    /// <summary>Vulcan's tick period, in ms (WEAPONS_SPEC.md §5.6).</summary>
    public const int VulcanTickPeriodMs = 250;

    /// <summary>
    /// Slack allowed on both clocks, in ms. <b>Assumption</b>: the contract asks for a real server clock and is silent
    /// on jitter, but the server's clock starts when a frame <em>arrives</em> while the client's cycle starts when the
    /// trigger is pressed, so a strict comparison would refuse honest shots on any lossy link. 50 ms is far below the
    /// shortest gate in the catalog (twins, 250 ms: RSC <c>reload</c>, <c>SD:607,573,590,537</c>) and far below one tick (250 ms).
    /// </summary>
    public const int ClockToleranceMs = 50;

    /// <summary>
    /// How far ahead of its schedule a frame of an RSC turret may arrive on both clocks, on top of <see cref="ClockToleranceMs"/>,
    /// in ms: <b>250</b>, one twins period on every modification (RSC <c>reload</c> 250 ms, <c>SD:607,573,590,537</c>; the
    /// catalog's twins rows are RSC's again since 2026-10-18, D6), so a stalled pair of twins frames is accepted together on
    /// every modification. <b>ASSUMPTION</b> (review of
    /// 2026-10-03): the gate of the nine RSC turrets follows a SCHEDULE — each accepted frame is due one period after the one
    /// before it was due — instead of the arrival of the frame before it, so two honest frames that a network stall delivers
    /// together (twins fired every 250 ms) are both accepted, while the long-run rate stays one frame per period and the
    /// allowance is spent once, not once per frame (<see cref="PassesGate"/>; the arrival gate let a client fire every period
    /// less 50 ms for good). The reference has no server clock at all (<c>K/battles/weapons/*</c> check no reload). Hammer and
    /// vulcan keep the gate they had (decision D3): the arrival of the frame before, no allowance.
    /// </summary>
    public const int BurstCreditMs = 250;

    // RSC port (docs/RSC_PORT_SPEC.md §4.4): the railgun's charge is per modification — chargingTimeMsec 1160 / 1127 / 1093 /
    // 1060 ms (SD:371,417,284,310; TurretMechanics.ChargeMs), read by ChargeMsOf — no longer one 1 200 ms constant.

    /// <summary>
    /// Final fix pass (hit authority, <see cref="CombatHitRequest.RequireShot"/>): how long an accepted gun shot stays
    /// spendable by a <c>battle.hit</c>, in ms. <b>ASSUMPTION</b>: the reference sends shot and hit in one message and so has
    /// no such window. The longest flight in the catalog is about one second — twins flies its <c>distance</c> at an equal
    /// <c>speed</c> (65.03 … 80 m at 65.03 … 80 m/s, 1.0 s, <c>SD:614,616</c>), ricochet its <c>shotDistance</c> at
    /// <c>shellSpeed</c> (81.06 m at 94.75 m/s, 0.86 s, <c>SD:785,787</c>); the hitscan guns and the railgun's charge report in
    /// the shot's own frame — so 5 s is that flight five times over plus arrival jitter.
    /// <para>
    /// Which shot a hit spends (review of 2026-10-03; a miss used to leave its shot queued, so every later hit read the shot
    /// before its own — its direction, its origin, shaft's aimed fraction):
    /// <list type="bullet">
    /// <item>smoky, thunder, railgun and shaft resolve in the frame of their shot (<c>hitscan_weapon.gd</c>, <c>splash_weapon.gd</c>,
    /// <c>beam_weapon.gd</c>, <c>shaft_weapon.gd</c>: <c>shot_fired</c> and the reports leave in one <c>tick</c>), so their hit
    /// spends the <b>newest</b> accepted shot and every older one is dropped; a hit with no target (the shot ended on the map)
    /// spends it the same way.</item>
    /// <item>twins: one shell per shot and one report per shell — a tank, or the map (<c>staticPoint</c>) — so both spend the
    /// oldest shot; a shell that dies at its range reports nothing and its shot expires here.</item>
    /// <item>ricochet: every bounce is reported as a map contact (<c>ricochet_weapon.gd</c> <c>_on_shell_bounced</c>), so only a
    /// tank hit spends a shot, the oldest.</item>
    /// <item>hammer: as before the port (decision D3) — the oldest shot per victim, and the knockback along the latest shot.</item>
    /// </list>
    /// A shell's own direction travels with its hit (<c>targets[].direction</c>), so twins and ricochet do not depend on which
    /// queued shot the hit happens to spend.
    /// </para>
    /// </summary>
    public const int ShotHitWindowMs = 5_000;

    /// <summary>
    /// <b>ASSUMPTION A-S28</b> (owner decision r10 of 2026-10-18, posthumous hits): how long after its shooter's death a tick of a
    /// held-fire RSC turret (firebird, freeze, isida) still counts, in ms — the tick due at the death plus the network allowance
    /// the tick gate gives (<see cref="StreamTickPeriodMs"/> + <see cref="BurstCreditMs"/> + <see cref="ClockToleranceMs"/>).
    /// RSC checks no source state at all (<c>K/battles/weapons/FlamethrowerWeaponHandler.kt:39-53</c>,
    /// <c>FreezeWeaponHandler.kt:61-72</c>, <c>IsidaWeaponHandler.kt:56-91</c>); a gun's shot is bound by
    /// <see cref="ShotHitWindowMs"/> instead (<see cref="MayResolveAfterDeath"/>).
    /// </summary>
    public const int PosthumousTickWindowMs = StreamTickPeriodMs + BurstCreditMs + ClockToleranceMs;

    /// <summary>
    /// Final fix pass: the most unspent gun shots kept per turret (the oldest goes first). <b>ASSUMPTION</b>, a memory bound
    /// only: the window above holds at most 5 000 / 250 = 20 twins shots, the fastest gun in the catalog.
    /// </summary>
    public const int MaxPendingShots = 32;

    /// <summary>
    /// <b>ASSUMPTION A-S29</b>, a validation bound and never a game value: the largest component, in metres, a
    /// <c>battle.hit.targets[].localPoint</c> may have — the hit point in the victim body's own frame (WC-1). The longest hull's
    /// half-length plus its turret stays far inside it; anything beyond is no point on a tank, and the whole <c>battle.hit</c> is
    /// <c>invalid_payload</c> (the point becomes the victim's lever arm, so a value like 1e30 must never reach its physics).
    /// </summary>
    public const double MaxHitLocalPointMetres = 10.0;

    /// <summary>Health used when a hull publishes no <c>armor</c>: the client's own default (player_tank.gd:513).</summary>
    public const double FallbackMaxHealth = 200.0;

    /// <summary>
    /// How often a burning tank loses health: <b>325 ms</b>, the period of the original's <c>heatTimer</c>
    /// (<c>scheduleAtFixedRate(…, 0, 325)</c>, VulcanModel.java:70-84), whose first tick is immediate.
    /// </summary>
    public const int BurnTickPeriodMs = 325;

    /// <summary>
    /// Health a burning tank loses per tick: <b>100</b>, the original's own <c>calculateHealth(tank, 100)</c> per tick
    /// (VulcanModel.java:74) — 6.9 % of a hunter M0, so a full hunter burns out in about 4.7 s. It was 15 until 2026-10-19
    /// (an owner-directed figure that took about 31 s to kill a hunter and made the self-burn near harmless; the owner then
    /// found it too slow). One constant to change it.
    /// </summary>
    public const double BurnDamagePerTick = 100.0;

    /// <summary>The most burn ticks one <see cref="TickBurns"/> call may perform for one tank.</summary>
    public const int MaxBurnTicksPerCall = 3;

    /// <summary>
    /// The hammer's volley: twenty pellets (TLVK Reload's <c>ShotgunWeapon.as:57</c>). The row's damage and impulse are those of the whole
    /// volley; a victim that took <c>n</c> of them takes <c>n / 20</c> of each (<see cref="HammerShareOf"/>).
    /// </summary>
    public const int HammerPelletCount = 20;

    /// <summary>The hammer's clip: three rounds (<c>ShotgunWeapon.as:56</c>), then the drum's reload — the row's <c>reloadSeconds</c>.</summary>
    public const int HammerClipRounds = 3;

    /// <summary>
    /// Milliseconds between the rounds of one hammer clip (<c>ShotgunWeapon.as:63</c>, <c>reloadTime</c> 800). The row's
    /// <c>reloadSeconds</c> (2.50 s on M0 … 1.96 s on M3) is the drum's reload after the third round and gates that round's successor.
    /// </summary>
    public const double HammerRoundGapMs = 800.0;

    private const string HammerTurretId = "hammer";
    private const string SmokyTurretId = "smoky";
    private const string TwinsTurretId = "twins";
    private const string RicochetTurretId = "ricochet";
    private const string ThunderTurretId = "thunder";
    private const string IsidaTurretId = "isida";
    private const string FirebirdTurretId = "firebird";
    private const string FreezeTurretId = "freeze";
    private const string VulcanTurretId = "vulcan";
    private const string RailgunTurretId = "railgun";
    private const string ShaftTurretId = "shaft";

    private static readonly Vector3Dto Zero = new(0.0, 0.0, 0.0);

    private readonly object _gate = new();
    private readonly Dictionary<string, Combatant> _byPlayer = new(StringComparer.Ordinal);
    private readonly GarageCatalog _catalog;
    private readonly ICombatLoadoutSource _loadouts;
    private readonly ILogger<CombatService> _logger;
    private readonly TimeProvider _timeProvider;
    private readonly Func<double, double, double>? _damageRoll;
    private readonly Func<double> _critRoll;

    /// <param name="damageRoll">
    /// The damage roll, <c>min..max</c>, for tests that pin it. Left null, the roll is RSC's clamped Gaussian for the nine RSC
    /// turrets (docs/RSC_PORT_SPEC.md §4.1.1, owner decision O-G2) and decision D-12's uniform roll — which drops the original's
    /// <c>+ 1.0F</c> (RandomUtils.java:4-6) — for hammer and vulcan (<see cref="Roll"/>).
    /// </param>
    /// <param name="critRoll">
    /// Smoky's critical roll, uniform on <c>[0, 1)</c> (spec §4.2). Left null it is random — unless <paramref name="damageRoll"/> is
    /// pinned, in which case no critical ever lands, so a test that pins the damage gets that damage exactly and a test of the
    /// critical injects this roll as well.
    /// </param>
    /// <param name="tickPress"><c>Battles:TickPress</c>: what a held-fire tick with no press behind it gets (CombatTickPress.cs).</param>
    /// <param name="ledger">
    /// Where battle points go to become experience (docs/EXPERIENCE_2015.md §6). Left null — the unit tests — points stay on the
    /// scoreboard only.
    /// </param>
    /// <param name="experience">The experience ruleset (section <c>Experience</c>); left null, the 2015 defaults.</param>
    public CombatService(
        GarageCatalog catalog,
        ICombatLoadoutSource loadouts,
        ILogger<CombatService>? logger = null,
        TimeProvider? timeProvider = null,
        Func<double, double, double>? damageRoll = null,
        Func<double>? critRoll = null,
        TickPressMode tickPress = TickPressMode.Log,
        ExperienceLedger? ledger = null,
        ExperienceOptions? experience = null)
    {
        ArgumentNullException.ThrowIfNull(catalog);
        ArgumentNullException.ThrowIfNull(loadouts);
        _catalog = catalog;
        _loadouts = loadouts;
        _logger = logger ?? NullLogger<CombatService>.Instance;
        _timeProvider = timeProvider ?? TimeProvider.System;
        _damageRoll = damageRoll;
        _critRoll = critRoll ?? (damageRoll is null ? Random.Shared.NextDouble : static () => 1.0);
        _tickPress = tickPress;
        _ledger = ledger;
        _experience = experience ?? new ExperienceOptions();
    }

    /// <summary>
    /// Whether a battle's <c>Protection</c> setting is on (battle id → setting; null or an unknown battle: on). Wired in
    /// Program.cs to <see cref="BattleService.SettingsOf"/>; a loadout read for a battle with it off loses its modules
    /// (<see cref="CombatLoadout.ForProtection"/>).
    /// </summary>
    public Func<string, bool>? ProtectionEnabledFor { get; set; }

    /// <summary>
    /// Number of players with combat state: a player appears when they join a battle (<see cref="SeedCombatant"/>), or on
    /// their first combat message when the join could not read the garage.
    /// </summary>
    public int Count
    {
        get
        {
            lock (_gate)
            {
                return _byPlayer.Count;
            }
        }
    }

    /// <summary>
    /// Adds objective points to a player of <paramref name="battleId"/> (<see cref="AddObjectiveScore(string, string, int,
    /// ExperienceReason)"/> with the control-point reason).
    /// </summary>
    public void AddObjectiveScore(string battleId, string playerId, int score)
        => AddObjectiveScore(battleId, playerId, score, ExperienceReason.PointCapture);

    // RestartBattle — the reference's hide, then the 3 000 + 4 000 ms respawn — is in CombatLifecycle.cs.

    public CombatCounters GetCounters(string playerId)
    {
        if (playerId is null)
        {
            return CombatCounters.Empty;
        }

        lock (_gate)
        {
            return _byPlayer.TryGetValue(playerId, out var combatant)
                ? new CombatCounters(combatant.Kills, combatant.Deaths, combatant.Score)
                : CombatCounters.Empty;
        }
    }

    /// <inheritdoc />
    /// <remarks>
    /// Combat state is tagged with the battle it belongs to, so a player whose state is still that of another battle —
    /// the moment between <see cref="BattleService.Join"/> publishing them in a new battle and the hub resetting their
    /// combat state, or a join whose garage read failed — publishes zeros here instead of the other battle's counters.
    /// </remarks>
    public CombatCounters GetCounters(string playerId, string battleId)
    {
        if (playerId is null || battleId is null)
        {
            return CombatCounters.Empty;
        }

        lock (_gate)
        {
            return _byPlayer.TryGetValue(playerId, out var combatant) && combatant.BattleId == battleId
                ? new CombatCounters(combatant.Kills, combatant.Deaths, combatant.Score)
                : CombatCounters.Empty;
        }
    }

    /// <summary>Current state of one player, or null when they have none.</summary>
    public CombatantSnapshot? TryGetCombatant(string playerId)
    {
        if (playerId is null)
        {
            return null;
        }

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var combatant))
            {
                return null;
            }

            return combatant.ToSnapshot();
        }
    }

    /// <summary>
    /// The player blew up their own tank: <c>battle;suicide</c> in the original
    /// (BattlefieldPlayerController.java:111-114, which handles it with no state check whatsoever).
    /// <para>
    /// It is the ordinary death path with no shooter: nobody is credited with the kill, <c>KillerId</c> is null, the
    /// victim takes the +1 death and no score moves either way — exactly what <c>TankKillModel.killTank</c> does when
    /// it broadcasts <c>kill_tank &lt;id&gt; suicide</c> with no killer id (TankKillModel.java:239). The respawn clock
    /// is the same <see cref="RespawnDelayMs"/> a weapon kill starts, because <c>respawnPlayer</c> is called the same
    /// way for both (TankKillModel.java:376).
    /// </para>
    /// <para>
    /// Returns null when the player has no combat state or is already dead. There is deliberately no rate limit and no
    /// cooldown: the original has none, and the state machine is what stops a second one — the tank cannot be killed
    /// again until it has respawned.
    /// </para>
    /// <para>
    /// 2015 ruleset (docs/EXPERIENCE_2015.md §4, VS): the self-destruction costs <paramref name="killPenalty"/> kills and
    /// <paramref name="scorePenalty"/> battle points — the hub passes the mode's (team modes 1 and 5, Deathmatch 1 and 0). Both
    /// stop at 0 (ASSUMPTION). Experience is never taken back; recent attackers get nothing (no killer).
    /// </para>
    /// </summary>
    public CombatKill? SelfDestruct(string playerId, int killPenalty = 0, int scorePenalty = 0, bool countDeath = true)
    {
        if (string.IsNullOrWhiteSpace(playerId))
        {
            return null;
        }

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var victim))
            {
                return null;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            // On the field — newcome or active. A self-destruct is allowed while newcome (the reference's countdown
            // only needs the controls, TankModel.as:1604-1611), refused while dead or still joining.
            if (!victim.IsAlive)
            {
                return null;
            }

            var respawnInMs = BeginDeath(victim, now);
            // Death zones are disabled (owner, 2026-10-16): the hub passes countDeath false and no penalties for a tank that
            // fell under the map, so the fall still respawns it but costs nothing.
            if (countDeath)
            {
                victim.Deaths++;
            }

            victim.Kills = Math.Max(0, victim.Kills - Math.Max(0, killPenalty));
            victim.Score = Math.Max(0, victim.Score - Math.Max(0, scorePenalty));

            _logger.LogInformation("{VictimId} self-destructed in {BattleId}", victim.PlayerId, victim.BattleId);
            // TurretId is "" and not a weapon: the wire's `battle.killed` carries one, and a suicide was done with
            // nothing. The client's kill feed keys on the empty killer id, not on this.
            return new CombatKill(victim.PlayerId, null, string.Empty, respawnInMs);
        }
    }

    /// <summary>
    /// Makes sure the player has combat state for <paramref name="battleId"/>, reading their loadout once and keeping
    /// it for the rest of the battle. Joining a different battle resets everything, counters included.
    /// </summary>
    public async Task<CombatantSnapshot> EnsureCombatantAsync(string battleId, string playerId, CancellationToken cancellationToken)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        ArgumentException.ThrowIfNullOrWhiteSpace(playerId);

        lock (_gate)
        {
            if (_byPlayer.TryGetValue(playerId, out var existing) && existing.BattleId == battleId)
            {
                return existing.ToSnapshot();
            }
        }

        // Outside the lock: this is a database read. Two concurrent first messages from one player can both run it;
        // they resolve the same row, so the loser of the install below simply reads the winner's state.
        var loadout = (await _loadouts.GetLoadoutAsync(playerId, cancellationToken).ConfigureAwait(false))
            .ForProtection(ProtectionEnabledFor?.Invoke(battleId) ?? true);
        var maxHealth = MaxHealthOf(loadout);

        lock (_gate)
        {
            if (_byPlayer.TryGetValue(playerId, out var raced) && raced.BattleId == battleId)
            {
                return raced.ToSnapshot();
            }

            var combatant = new Combatant(playerId, battleId, loadout, maxHealth);
            _byPlayer[playerId] = combatant;
            ApplyPendingJoin(combatant);
            _logger.LogDebug(
                "Combat state for {PlayerId} in {BattleId}: {TurretId} m{Modification} on {HullId} ({MaxHealth} HP)",
                playerId, battleId, loadout.TurretId, loadout.TurretModification, loadout.HullId, maxHealth);
            return combatant.ToSnapshot();
        }
    }

    /// <summary>
    /// The loadout this player holds combat state with in <paramref name="battleId"/>, or null when they have none there
    /// (no state at all, or state for another battle). The hub asks it before re-reading the garage on a team switch, so
    /// the loadout it publishes for the new roster row is the one the <c>wrong_turret</c> check already uses.
    /// </summary>
    public CombatLoadout? TryGetLoadout(string playerId, string battleId)
    {
        if (playerId is null || battleId is null)
        {
            return null;
        }

        lock (_gate)
        {
            return _byPlayer.TryGetValue(playerId, out var combatant) && combatant.BattleId == battleId
                ? combatant.Loadout
                : null;
        }
    }

    /// <summary>
    /// Installs <paramref name="loadout"/> as the player's combat loadout for <paramref name="battleId"/> at the moment
    /// they join it, instead of leaving <see cref="EnsureCombatantAsync"/> to read the garage on their first combat
    /// message. The hub publishes that same snapshot as the roster row's <c>loadout</c>, so the look other clients draw
    /// and the turret the server accepts cannot disagree, and a garage edit made after the join cannot make them.
    /// <para>
    /// Joining a battle the player already holds combat state in (a team switch) keeps that state untouched — health,
    /// counters and clocks — exactly as <see cref="EnsureCombatantAsync"/> does; joining a different one replaces it,
    /// counters included, as <see cref="EnsureCombatantAsync"/> does for a battle mismatch. Nothing else changes: a
    /// seeded player is at full health and alive, which is what a lazily created one is too.
    /// </para>
    /// </summary>
    public void SeedCombatant(string battleId, string playerId, CombatLoadout loadout)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        ArgumentException.ThrowIfNullOrWhiteSpace(playerId);
        ArgumentNullException.ThrowIfNull(loadout);

        lock (_gate)
        {
            if (_byPlayer.TryGetValue(playerId, out var existing) && existing.BattleId == battleId)
            {
                return;
            }

            var maxHealth = MaxHealthOf(loadout);
            var seeded = new Combatant(playerId, battleId, loadout, maxHealth);
            _byPlayer[playerId] = seeded;
            ApplyPendingJoin(seeded);
            _logger.LogDebug(
                "Seeded combat state for {PlayerId} in {BattleId}: {TurretId} m{Modification} on {HullId} ({MaxHealth} HP)",
                playerId, battleId, loadout.TurretId, loadout.TurretModification, loadout.HullId, maxHealth);
        }
    }

    private static double MaxHealthOf(CombatLoadout loadout)
        => loadout.MaxHealth > 0.0 ? loadout.MaxHealth : FallbackMaxHealth;

    /// <summary>
    /// <c>battle.shot</c>: validates liveness, the equipped loadout and the server's own reload clock, and records the
    /// shot's direction — <c>battle.hit</c> carries none and <c>battle.damaged</c> needs one for the knockback.
    /// <para>
    /// RSC port: a gun's accepted shot is recorded whole (<see cref="ShotContext"/>) — its barrel origin (thunder's
    /// <c>d_shot</c>, docs/RSC_PORT_SPEC.md §4.5), the shooter's body centre on the server pose <paramref name="shooterCentre"/>
    /// (the distance check of ASSUMPTION A-10) and, for shaft, the aimed fraction <c>f</c> on the server clock (§4.9), so the
    /// <c>battle.hit</c> that spends it reads the shot it belongs to. A <paramref name="dummy"/> shot — RSC's <c>fire_dummy</c>,
    /// a barrel under the map (§3.1.3) — spends the reload like any shot but hits nothing, so no <c>battle.hit</c> may spend it.
    /// <paramref name="aimed"/> is shaft's own word for the shot (<c>battle.shot.aimed</c>): false makes it a quick shot whatever
    /// the aim clock says (a release during the 500 ms scope activation is one, <c>O/fonu/Fepiwe.as</c>); true or absent leaves it
    /// to that clock and to the energy mirror (<see cref="ShaftAimFraction"/>).
    /// </para>
    /// </summary>
    public async Task<CombatShotResult> TryShootAsync(
        string battleId,
        string playerId,
        string turretId,
        int modification,
        Vector3Dto origin,
        Vector3Dto direction,
        CancellationToken cancellationToken,
        Vector3Dto? shooterCentre = null,
        bool dummy = false,
        bool? aimed = null,
        int? rocketId = null,
        string? targetId = null,
        int? salvoIndex = null)
    {
        await EnsureCombatantAsync(battleId, playerId, cancellationToken).ConfigureAwait(false);
        var now = _timeProvider.GetUtcNow().UtcDateTime;

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var shooter) || shooter.BattleId != battleId)
            {
                return new CombatShotResult(ErrorCodes.NotInBattle);
            }

            if (!shooter.IsAlive || IsProtected(shooter, now))
            {
                return new CombatShotResult(ErrorCodes.NotAlive);
            }

            if (!Matches(shooter, turretId, modification))
            {
                return new CombatShotResult(ErrorCodes.WrongTurret);
            }

            // A held-fire weapon (firebird, freeze, isida, vulcan) has no reload that its client ever gates on: the garage's
            // reloadSeconds of these turrets is "a garage number only" (GarageCatalog). Its press edge is therefore bounded by
            // its own tick period, which still caps press spam (every accepted press is relayed to the whole battle) and no
            // longer refuses an honest quick re-press, e.g. isida switching between allies, that other clients then never see.
            var weapon = WeaponOf(turretId, modification);
            if (turretId == StrikerTurretId)
            {
                // The striker's rockets are shots of their own, each remembered under its id (CombatStriker.cs); a salvo's
                // later rockets are not paid from the reload clock, which the generic gate below would make them.
                return AcceptStrikerShot(shooter, weapon, now, origin, direction, shooterCentre, rocketId, targetId, salvoIndex);
            }

            var reloadSeconds = ExpectedTickPeriodMs(turretId) is int pressGapMs ? pressGapMs / 1000.0
                : weapon.ReloadSeconds;
            // The press itself, which the turret's ticks are bound to (CombatTickPress.cs) — opened before the press gate below:
            // a re-press that gate will not relay is still a trigger that went down.
            if (ExpectedTickPeriodMs(turretId) is not null)
            {
                OpenPress(shooter, turretId, now);
            }

            // Shaft's quick shot is paid from its pool (WP/shaft/Hora.as:570-573): the reload alone does not gate it. Checked
            // before the reload gate, which moves when it passes (CombatRscDamage.cs, ShaftQuickShotLacksEnergy).
            if (turretId == ShaftTurretId && ShaftQuickShotLacksEnergy(shooter, weapon, now, aimed))
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            // An RSC turret's gate runs on a schedule with a one-time allowance (BurstCreditMs, PassesGate); hammer and
            // vulcan keep the arrival gate (D3). The hammer's period is its clip's: 800 ms after a round, the row's reload after the
            // clip's third.
            var gatePeriodMs = turretId == HammerTurretId ? HammerGatePeriodMs(shooter, reloadSeconds * 1000.0) : reloadSeconds * 1000.0;
            if (!PassesGate(shooter.ShotGateUtc, turretId, now, gatePeriodMs, weapon.Mechanics is null ? null : BurstCreditMs))
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            if (turretId == HammerTurretId)
            {
                shooter.HammerRoundsFired = shooter.HammerRoundsFired >= HammerClipRounds ? 1 : shooter.HammerRoundsFired + 1;
            }

            shooter.LastShotAtUtc[turretId] = now;
            // A stream's press ends its burst before: a client presses again only after a release, so whatever that burst still
            // holds (a battle.shot.stop that never arrived) is let go now (CombatThermal.cs, ReleaseOrphans). No-op otherwise.
            ReleaseThermalHolds(shooter, turretId, now);
            var aimFraction = turretId == ShaftTurretId ? ShaftAimFraction(shooter, weapon, now, aimed) : null;
            var shot = new ShotContext(now, origin, direction, shooterCentre, aimFraction);
            shooter.LastShot = shot;
            if (ExpectedTickPeriodMs(turretId) is null && !dummy)
            {
                // Final fix pass (hit authority): a gun's accepted shot is what one battle.hit may spend
                // (CombatHitRequest.RequireShot); a tick weapon is gated by its tick clock instead.
                if (!shooter.PendingShots.TryGetValue(turretId, out var pending))
                {
                    shooter.PendingShots[turretId] = pending = new Queue<ShotContext>();
                }

                DropExpiredShots(pending, now);
                if (pending.Count >= MaxPendingShots) pending.Dequeue();
                pending.Enqueue(shot);
            }

            return CombatShotResult.Accepted;
        }
    }

    /// <summary>
    /// <c>battle.charge</c>: the railgun's press edge. The reference relays <c>start_fire</c> with no check but the tank
    /// being active (BattlefieldPlayerController.java:184-189 → RailgunModel.java:35-37 → BattlefieldModel.java:244-246);
    /// this applies the same gates as a shot — in the battle, on the field and not a phantom, the equipped turret and
    /// modification — and two clocks that keep a flood off the other clients. <b>ASSUMPTION</b>, derived and not read
    /// from the reference: no charge earlier than the one that could lead to a shot the shot gate accepts — the reload
    /// since the last accepted shot less the modification's charge (<see cref="ChargeMsOf"/>: RSC <c>chargingTimeMsec</c>
    /// 1160 / 1127 / 1093 / 1060 ms, <c>SD:371,417,284,310</c>) and <see cref="ClockToleranceMs"/> — and at most one per
    /// charge less <see cref="ClockToleranceMs"/> (an honest client charges once per charge + reload, 5.5 s or more:
    /// <c>O/zoniseg/Gyly.as:147-161</c>). Neither clock touches the shot's: a railgun <c>battle.shot</c> needs no charge
    /// before it, as in the reference.
    /// <para>
    /// Why the reload gate is shortened by the charge: a held trigger charges again the moment the reload ends
    /// (beam_weapon.gd <c>tick</c> stamps the reload at the shot), so an honest re-charge leaves the client exactly one
    /// reload after its shot, and the two frames cross the network with their own delays. Against the bare reload, a
    /// shot frame only 50 ms slower than the charge frame behind it got an honest charge refused (review of 2026-09-26:
    /// 4 of 8 refused at 0-300 ms jitter). The earliest shot the shot gate takes is one reload after the last; its charge
    /// began one charge time before that, so the charge gets the same network slack the shot has (an honest railgun shoots
    /// every charge + reload against a gate of the reload alone), and a charge refused here could not have been followed by
    /// an accepted shot anyway.
    /// </para>
    /// </summary>
    public async Task<CombatShotResult> TryChargeAsync(
        string battleId,
        string playerId,
        string turretId,
        int modification,
        CancellationToken cancellationToken)
    {
        if (ChargeMsOf(turretId, modification) is null)
        {
            return new CombatShotResult(ErrorCodes.InvalidPayload);
        }

        await EnsureCombatantAsync(battleId, playerId, cancellationToken).ConfigureAwait(false);
        var now = _timeProvider.GetUtcNow().UtcDateTime;

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var shooter) || shooter.BattleId != battleId)
            {
                return new CombatShotResult(ErrorCodes.NotInBattle);
            }

            if (!shooter.IsAlive || IsProtected(shooter, now))
            {
                return new CombatShotResult(ErrorCodes.NotAlive);
            }

            if (!Matches(shooter, turretId, modification))
            {
                return new CombatShotResult(ErrorCodes.WrongTurret);
            }

            // The shooter's own numbers: the charge and the reload.
            var weapon = WeaponOf(turretId, modification);
            if (weapon.Mechanics?.ChargeMs is not int chargeMs)
            {
                return new CombatShotResult(ErrorCodes.InvalidPayload);
            }

            if (shooter.LastShotAtUtc.TryGetValue(turretId, out var lastShot)
                && (now - lastShot).TotalMilliseconds + ClockToleranceMs + chargeMs
                    < weapon.ReloadSeconds * 1000.0)
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            if (shooter.LastChargeAtUtc.TryGetValue(turretId, out var lastCharge)
                && (now - lastCharge).TotalMilliseconds + ClockToleranceMs < chargeMs)
            {
                return new CombatShotResult(ErrorCodes.TooSoon);
            }

            shooter.LastChargeAtUtc[turretId] = now;
            return CombatShotResult.Accepted;
        }
    }

    /// <summary>
    /// <c>battle.shot.stop</c>: the release edge. Always accepted — a duplicate release is a no-op, the way the Java
    /// <c>stop_fire</c> has no state check (BattlefieldPlayerController.java:209). It deliberately clears neither clock:
    /// a stop / start pair must not be a way round the tick gate.
    /// <para>
    /// RSC port (docs/RSC_PORT_SPEC.md §4.6, §4.7): a firebird's stop puts the victims no other firebird holds back to the
    /// freeze's temperature of that moment, or 0 (<c>K/battles/weapons/FlamethrowerWeaponHandler.kt:62,81</c>; P2); a freeze's
    /// stop starts the schedule of the victims no other freeze holds — × 1.0 at +<see cref="FreezeHoldMs"/> (3.5 s), −0.6 / −0.3 /
    /// 0 at +4.0 / +5.0 / +6.5 s (<c>K/battles/weapons/FreezeWeaponHandler.kt:84-126</c>; CombatThermal.cs).
    /// </para>
    /// </summary>
    /// <returns>False when the player has no combat state, which is the caller's cue that there is nothing to relay.</returns>
    public bool Stop(string playerId, string turretId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(turretId);

        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var shooter))
            {
                return false;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            ReleaseThermalHolds(shooter, turretId, now);
            ClosePress(shooter, turretId, now);
            if (turretId == IsidaTurretId)
            {
                NoteHealStop(shooter, now);
            }

            return true;
        }
    }

    /// <summary>
    /// <c>battle.aim</c>: records shaft's zoom mode. Returns false when the player has no combat state. RSC port
    /// (docs/RSC_PORT_SPEC.md §4.9): entering the mode stamps the aim start on the server clock — RSC's drain starts the moment
    /// aiming does (<c>O/gitepy/Pys.as:109,120</c> → <c>WP/shaft/Hora.as:647-651</c>) — which the next shot's aimed fraction is
    /// measured from; the client's repeated <c>aiming = true</c> frames do not move it. A shot consumes the stamp
    /// (<see cref="ShaftAimFraction"/>), so the first <c>aiming = true</c> after one stamps a new aim even when the
    /// <c>false</c> between them never arrived.
    /// </summary>
    public bool SetAiming(string playerId, bool aiming)
    {
        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var combatant))
            {
                return false;
            }

            if (aiming && (!combatant.IsAiming || combatant.AimStartedUtc is null))
            {
                combatant.AimStartedUtc = _timeProvider.GetUtcNow().UtcDateTime;
            }

            combatant.IsAiming = aiming;
            return true;
        }
    }

    /// <summary>
    /// <c>battle.heat</c>: the vulcan's gauge ran dry with the trigger held (<paramref name="burning"/> true) or the
    /// trigger came up (false) — <c>start_heat_effect</c> / <c>stop_heat_effect</c>, which the original hands to
    /// <c>VulcanModel.startHeat</c> / <c>stopHeat</c> with no state check (BattlefieldPlayerController.java:230-235).
    /// <para>
    /// Starting is honoured only for a living tank whose equipped turret is a vulcan — the original casts the weapon to
    /// <c>VulcanModel</c> and the cast throws for anything else — and only when it is not already burning (the original
    /// starts a second timer on top of the first, which is a bug this port does not keep). The first tick lands at once.
    /// Stopping ends the burn; the original then adds five post-heat ticks of 80 (VulcanModel.java:93-115), which the
    /// owner did not ask for ("until the player stops firing") and which are not here.
    /// </para>
    /// </summary>
    /// <returns>True when the state changed, which is the caller's cue to broadcast <c>battle.heat.changed</c>.</returns>
    public bool SetBurning(string playerId, bool burning)
    {
        if (string.IsNullOrWhiteSpace(playerId))
        {
            return false;
        }

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var combatant))
            {
                return false;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            if (!burning)
            {
                if (!combatant.IsBurning)
                {
                    return false;
                }

                combatant.IsBurning = false;
                return true;
            }

            if (combatant.IsBurning
                || !combatant.IsAlive
                || IsProtected(combatant, now)
                || !string.Equals(combatant.Loadout.TurretId, VulcanTurretId, StringComparison.Ordinal))
            {
                return false;
            }

            combatant.IsBurning = true;
            // The first tick lands at once.
            combatant.NextBurnAtUtc = now;
            return true;
        }
    }

    /// <summary>
    /// Runs the burn clock: every burning tank whose next tick is due loses <see cref="BurnDamagePerTick"/> health and,
    /// at zero, dies with no killer — <c>respawnPlayer(player, true)</c>, the suicide path of
    /// <c>kill_tank &lt;id&gt; suicide</c> (VulcanModel.java:80-83, BattlefieldModel.java:298-320). Meant to be called
    /// every few tens of milliseconds by <c>BurnTicker</c>; a call that is late catches up, at most
    /// <see cref="MaxBurnTicksPerCall"/> ticks at a time, the way a fixed-rate timer does.
    /// </summary>
    public ImmutableArray<CombatBurnTick> TickBurns()
    {
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            ImmutableArray<CombatBurnTick>.Builder? ticks = null;
            foreach (var combatant in _byPlayer.Values)
            {
                BurnStep(combatant, now, ref ticks);
            }

            return ticks?.ToImmutable() ?? [];
        }
    }

    /// <summary>
    /// One combatant's share of <see cref="TickBurns"/>, which <see cref="TickClocks"/> runs in its single pass too. The
    /// result list is created on the first tick (perf pass S5: every pass built one, burning tanks or not). Caller holds
    /// <see cref="_gate"/>.
    /// </summary>
    /// <remarks>
    /// A burn tick is the vulcan's own overheat, with the tank itself as the source and no killer, and the flat
    /// <see cref="BurnDamagePerTick"/> — not halved by the burning tank's double armour (<see cref="Multiplied"/> is not
    /// applied), which this server has always applied flat.
    /// </remarks>
    private void BurnStep(Combatant combatant, DateTime now, ref ImmutableArray<CombatBurnTick>.Builder? ticks)
    {
        if (!combatant.IsBurning)
        {
            return;
        }

        if (!combatant.IsAlive)
        {
            combatant.IsBurning = false;
            return;
        }

        if (IsProtected(combatant, now))
        {
            combatant.NextBurnAtUtc = now.AddMilliseconds(BurnTickPeriodMs);
            return;
        }

        var performed = 0;
        while (now >= combatant.NextBurnAtUtc && performed < MaxBurnTicksPerCall)
        {
            performed++;
            combatant.NextBurnAtUtc = combatant.NextBurnAtUtc.AddMilliseconds(BurnTickPeriodMs);
            combatant.Health = Math.Max(0.0, combatant.Health - BurnDamagePerTick);
            var damage = new CombatDamage(
                combatant.PlayerId, combatant.Health, combatant.MaxHealth, combatant.PlayerId,
                BurnDamagePerTick, 0.0, Zero, Zero);
            CombatKill? kill = null;
            if (combatant.Health <= 0.0)
            {
                var respawnInMs = BeginDeath(combatant, now);
                combatant.Deaths++;
                kill = new CombatKill(combatant.PlayerId, null, string.Empty, respawnInMs);
                _logger.LogInformation("{VictimId} burned to death in {BattleId}", combatant.PlayerId, combatant.BattleId);
            }

            (ticks ??= ImmutableArray.CreateBuilder<CombatBurnTick>()).Add(new CombatBurnTick(combatant.BattleId, damage, kill));
            if (kill is not null)
            {
                return;
            }
        }

        if (combatant.NextBurnAtUtc < now)
        {
            // Far behind (a stalled host): forget the missed ticks rather than owing them forever, and
            // start counting the next period from now.
            combatant.NextBurnAtUtc = now.AddMilliseconds(BurnTickPeriodMs);
        }
    }

    /// <summary>
    /// <c>battle.hit</c>: resolves every listed target against the catalog and this battle's health.
    /// <paramref name="request"/>'s targets must already be members of the battle — the caller owns that check, because
    /// it owns the roster, and answers <c>unknown_target</c> for anything else.
    /// </summary>
    public async Task<CombatHitResult> ResolveHitAsync(CombatHitRequest request, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(request);

        await EnsureCombatantAsync(request.BattleId, request.ShooterId, cancellationToken).ConfigureAwait(false);

        // A victim whose combat state belongs to another battle is not a target of this one, whatever the roster the
        // caller consulted says — loading them here would silently move them, health, counters and all.
        lock (_gate)
        {
            foreach (var target in request.Targets)
            {
                if (_byPlayer.TryGetValue(target.PlayerId, out var known) && known.BattleId != request.BattleId)
                {
                    return CombatHitResult.Fail(ErrorCodes.UnknownTarget);
                }
            }
        }

        // A battle member who has never fired has no state yet; a hit is a legitimate way to create it.
        foreach (var target in request.Targets)
        {
            await EnsureCombatantAsync(request.BattleId, target.PlayerId, cancellationToken).ConfigureAwait(false);
        }

        var now = _timeProvider.GetUtcNow().UtcDateTime;
        lock (_gate)
        {
            return ResolveHitCore(request, now);
        }
    }

    /// <summary>
    /// Drops one player's combat state (leaving a battle, or disconnecting). An open Isida heal session is paid first, so the
    /// experience it earned still reaches the ledger.
    /// </summary>
    public bool Forget(string playerId)
    {
        lock (_gate)
        {
            ForgetLifecycle(playerId);
            if (playerId is not null && _byPlayer.TryGetValue(playerId, out var leaving) && leaving.HealCenti > 0)
            {
                CloseHealSession(leaving, _timeProvider.GetUtcNow().UtcDateTime);
            }

            return playerId is not null && _byPlayer.Remove(playerId);
        }
    }

    /// <summary>Drops every combatant of a battle (the battle was swept or force-removed), paying open heal sessions first.</summary>
    public int ForgetBattle(string battleId)
    {
        lock (_gate)
        {
            CloseHealSessions(battleId, _timeProvider.GetUtcNow().UtcDateTime);
            _scoreChangedBattles.Remove(battleId);
            var doomed = _byPlayer.Where(pair => pair.Value.BattleId == battleId).Select(pair => pair.Key).ToArray();
            foreach (var playerId in doomed)
            {
                _byPlayer.Remove(playerId);
            }

            ForgetBattleLifecycle(battleId);
            return doomed.Length;
        }
    }

    /// <summary>
    /// Whether a turret has a charge before its shot (a <c>battle.charge</c>). Only the railgun: every other weapon's press
    /// edge already is its <c>battle.shot</c> (RSC's <c>special_entity.chargingTimeMsec</c> exists on railgun rows alone,
    /// <c>BC:363-370</c>).
    /// </summary>
    public static bool HasCharge(string? turretId) => turretId == RailgunTurretId;

    /// <summary>
    /// The charge of <paramref name="turretId"/> at <paramref name="modification"/>, in ms, or null for a turret with none: the
    /// railgun's RSC <c>chargingTimeMsec</c> 1160 / 1127 / 1093 / 1060 ms (<c>SD:371,417,284,310</c>, docs/RSC_PORT_SPEC.md §4.4),
    /// read from the catalog row.
    /// </summary>
    public int? ChargeMsOf(string turretId, int modification)
        => HasCharge(turretId) ? WeaponOf(turretId, modification).Mechanics?.ChargeMs : null;

    /// <summary>The tick period a continuous weapon must report, or null for a weapon that ticks on no clock.</summary>
    public static int? ExpectedTickPeriodMs(string turretId) => turretId switch
    {
        FirebirdTurretId or FreezeTurretId or IsidaTurretId => StreamTickPeriodMs,
        VulcanTurretId => VulcanTickPeriodMs,
        _ => null,
    };

    // ── resolution ───────────────────────────────────────────────────────────────

    /// <summary>
    /// Owner decision r10 of 2026-10-18 (posthumous hits): whether a <c>battle.hit</c> of a shooter that is not active is still
    /// resolved. RSC checks no source state — a shell keeps flying after its shooter's death and its hit is dealt and credited
    /// (<c>K/battles/weapons/{Smoky,Thunder,Twins,Ricochet,Railgun,Flamethrower,Freeze,Isida}WeaponHandler.kt</c>;
    /// <c>K/battles/DamageProcessor.kt:40-95</c>; <c>player.tank</c> stays the dead tank until <c>readyToSpawn</c>,
    /// <c>K/commands/handlers/BattleHandler.kt:163</c>). Here it must spend something the shooter was given while active:
    /// <list type="bullet">
    /// <item>the shooter is <see cref="TankLifeState.Dead"/> (not a phantom, not joining) with a death of its own, the hit comes
    /// off the wire (<see cref="CombatHitRequest.RequireShot"/>) and names the equipped turret;</item>
    /// <item>the turret is one of the nine RSC turrets — hammer, vulcan and the striker keep refusing (decision 1, D3);</item>
    /// <item>a gun: a shot is still queued for it (<see cref="ShotHitWindowMs"/>). Only shots accepted while active are there
    /// (<see cref="TryShootAsync"/> refuses a dead or phantom shooter, a dummy queues nothing), and the next spawn, a restart and
    /// an equipment change empty the queue (<c>ResetWeaponClocks</c>), so no shot of a previous life is ever spent;</item>
    /// <item>a held-fire turret (firebird, freeze, isida): the tick comes within <see cref="PosthumousTickWindowMs"/> of the
    /// death, of a press of this turret opened before it, which still has a press behind it (CombatTickPress.cs). The ordinary
    /// tick gate still applies.</item>
    /// </list>
    /// What follows is unchanged: the kill is credited to the dead shooter, its double damage was cleared at its death (RSC's
    /// <c>killSelf → deactivate()</c> clears the effects, <c>K/battles/BattleTank.kt:79-108</c>). Caller holds the gate.
    /// </summary>
    private bool MayResolveAfterDeath(Combatant shooter, CombatHitRequest request, DateTime now)
    {
        if (!request.RequireShot || shooter.State != TankLifeState.Dead || shooter.DiedAtUtc is not { } diedAt
            || !Matches(shooter, request.TurretId, request.Modification))
        {
            return false;
        }

        if (WeaponOf(request.TurretId, request.Modification).Mechanics is not { Striker: null })
        {
            return false;
        }

        if (ExpectedTickPeriodMs(request.TurretId) is null)
        {
            if (!shooter.PendingShots.TryGetValue(request.TurretId, out var pending))
            {
                return false;
            }

            DropExpiredShots(pending, now);
            return pending.Count > 0;
        }

        return (now - diedAt).TotalMilliseconds <= PosthumousTickWindowMs
               && shooter.Press is { } press && press.TurretId == request.TurretId && press.OpenedAtUtc <= diedAt
               && HasPressBehind(shooter, request.TurretId, now);
    }

    private CombatHitResult ResolveHitCore(CombatHitRequest request, DateTime now)
    {
        if (!_byPlayer.TryGetValue(request.ShooterId, out var shooter) || shooter.BattleId != request.BattleId)
        {
            return CombatHitResult.Fail(ErrorCodes.NotInBattle);
        }

        if (shooter.State != TankLifeState.Active && !MayResolveAfterDeath(shooter, request, now))
        {
            return CombatHitResult.Fail(ErrorCodes.NotAlive);
        }

        if (!Matches(shooter, request.TurretId, request.Modification))
        {
            return CombatHitResult.Fail(ErrorCodes.WrongTurret);
        }

        // Final fix pass: every target is checked before anything changes — the loop below used to find an unknown one
        // after it had already taken health off the entries before it (and after the tick gate had spent its tick).
        foreach (var target in request.Targets)
        {
            if (!_byPlayer.TryGetValue(target.PlayerId, out var listed) || listed.BattleId != request.BattleId)
            {
                return CombatHitResult.Fail(ErrorCodes.UnknownTarget);
            }
        }

        var expectedTick = ExpectedTickPeriodMs(request.TurretId);
        if (request.RequireShot && expectedTick is not null && request.TickPeriodMs is null)
        {
            // Final fix pass (hit authority): a stream or spin-up weapon that leaves tickPeriod out would skip its tick gate.
            return CombatHitResult.Fail(ErrorCodes.InvalidPayload);
        }

        if (request.TickPeriodMs is int reported)
        {
            // Same test as TickableWeaponAnticheatModel.java:16-18 — the reported period must equal the configured one —
            // and, unlike the original, also against the server's own clock.
            if (expectedTick is not int expected || reported != expected)
            {
                return CombatHitResult.Fail(ErrorCodes.InvalidPayload);
            }

            // Audit of 2026-10-13 (T1): a tick off the wire needs a press behind it (CombatTickPress.cs). Asked before the tick
            // gate, so a refused tick does not move the tick clock.
            if (request.RequireShot && !PassesPressRule(shooter, request.TurretId, now))
            {
                return CombatHitResult.Fail(ErrorCodes.TooSoon);
            }

            // Firebird, freeze and isida tick on the schedule gate (BurstCreditMs); vulcan keeps the arrival gate (D3).
            if (!PassesGate(shooter.LastTickAtUtc, request.TurretId, now, expected,
                    request.TurretId == VulcanTurretId ? null : BurstCreditMs))
            {
                return CombatHitResult.Fail(ErrorCodes.TooSoon);
            }

            SpendTrailingTick(shooter, request.TurretId);
        }

        // Final fix pass (hit authority, CombatHitRequest.RequireShot): the victims a gun's hit may name, bounded by the
        // accepted shots it has not spent yet. Null = no bound (a tick weapon, a pierce line or splash, an in-process caller).
        // RSC port: the spent shots are kept (ShotContext), so each victim is resolved against the shot it belongs to — its
        // barrel origin (thunder's d_shot), the shooter's pose when it was fired (A-10) and shaft's aimed fraction.
        int? victimBudget = null;
        List<ShotContext>? spentShots = null;
        var weapon = WeaponOf(request.TurretId, request.Modification);
        // One shot pays for a whole pierce line, a whole splash or shaft's single target; a single-victim gun pays one shot per
        // distinct victim and names no more victims than it has shots for (the rest of the list is dropped, in order).
        // The hammer is a volley: one shot pays for every victim the pellets reached.
        var perMessage = request.TurretId is RailgunTurretId or ShaftTurretId or ThunderTurretId or StrikerTurretId or HammerTurretId;
        // Which queued shot a hit spends: ShotHitWindowMs. These four resolve in the frame of their shot, so the newest is theirs.
        var resolvesInShotFrame = request.TurretId is RailgunTurretId or ShaftTurretId or ThunderTurretId or SmokyTurretId or HammerTurretId;
        if (request.RequireShot && request.TurretId == StrikerTurretId)
        {
            // A rocket is in the air for seconds and several fly at once: its explosion spends the rocket it names, exactly once
            // (CombatStriker.cs), whatever else is queued, and one rocket pays for the whole explosion — its direct hit and its
            // splash victims — like thunder's shell. A miss on the map spends it too.
            if (!TrySpendRocket(shooter, request.RocketId, now, out var rocketShot))
            {
                return CombatHitResult.Fail(ErrorCodes.TooSoon);
            }

            spentShots = [rocketShot];
        }
        else if (request.RequireShot && expectedTick is null)
        {
            var available = 0;
            if (shooter.PendingShots.TryGetValue(request.TurretId, out var pending))
            {
                DropExpiredShots(pending, now);
                available = pending.Count;
            }

            if (request.Targets.Count == 0)
            {
                // A miss: the shot ended on the map (or, for the four above, anywhere) and is spent — it can no longer be the
                // shot a later hit reads. Twins' shell reports once; ricochet reports every bounce, which spends nothing; hammer
                // is as it was (D3).
                if (available > 0 && resolvesInShotFrame) pending!.Clear();
                else if (available > 0 && request.EndedOnMap && request.TurretId == TwinsTurretId) pending!.Dequeue();
            }
            else if (available == 0)
            {
                return CombatHitResult.Fail(ErrorCodes.TooSoon);
            }
            else if (resolvesInShotFrame)
            {
                spentShots = [pending!.Last()];
                pending!.Clear();
                victimBudget = perMessage ? null : 1;
            }
            else
            {
                var needed = request.Targets.Select(t => t.PlayerId).Distinct(StringComparer.Ordinal).Count();
                var spent = Math.Min(needed, available);
                spentShots = new List<ShotContext>(spent);
                for (var i = 0; i < spent; i++) spentShots.Add(pending!.Dequeue());
                victimBudget = spent;
            }
        }
        else if (request.RequireShot && request.TurretId is VulcanTurretId or IsidaTurretId)
        {
            // Audit of 2026-10-13 (T1): a vulcan's fan and an isida's beam report ONE tank a tick (spinup_weapon.gd
            // _report_damage, heal_weapon.gd: `_hit.victim`, `_target`), so a tick that names more is resolved for the first
            // alone — it named every enemy on the map before. Firebird and freeze report a cone and are bounded by their reach.
            victimBudget = 1;
        }

        // RSC ThunderWeaponHandler.kt:44: a struck tank that is not active — a wreck (WC-12), a spawn phantom — ends the whole
        // shot before its damage, its splash (:49) and its relay (:51). The shot is spent all the same.
        if (request.TurretId == ThunderTurretId && !request.EndedOnMap && request.Targets.Count > 0
            && _byPlayer[request.Targets[0].PlayerId].State != TankLifeState.Active)
        {
            return new CombatHitResult(null, [], [], []);
        }

        // The shot this message spends: its first spent shot, or — a tick weapon, an in-process caller — the latest accepted one.
        var messageShot = spentShots is { Count: > 0 } ? spentShots[0] : shooter.LastShot;
        // RSC port (docs/RSC_PORT_SPEC.md §4.9): a shaft shot has ONE target — the aimed ray stops at the first tank and the quick
        // shot takes one targeting result (WP/shaft/Hora.as:500-542; TG/Tirufyne.as:12-16) — so every later entry is dropped.
        IReadOnlyList<CombatHitTarget> targets = request.TurretId == ShaftTurretId && request.Targets.Count > 1
            ? [request.Targets[0]]
            : request.Targets;
        // A shell that bursts — thunder's, the striker's rocket — has an explosion point.
        var listsSplash = request.TurretId is ThunderTurretId or StrikerTurretId;
        var blast = listsSplash ? ThunderBlastOf(request, targets, messageShot) : default;
        var damaged = ImmutableArray.CreateBuilder<CombatDamage>(targets.Count);
        var healed = ImmutableArray.CreateBuilder<CombatHeal>(targets.Count);
        var killed = ImmutableArray.CreateBuilder<CombatKill>(targets.Count);
        // Final fix pass (hit authority): a victim listed twice is resolved once — the client lists each victim once
        // (battle.gd _hit_entry), and a repeat was a free extra hit (one battle.hit naming a target 4 times dealt 4 hits).
        var resolved = new HashSet<string>(StringComparer.Ordinal);
        // The hammer's pellets still to be shared out: no message is worth more than one volley, whatever its entries claim.
        var pelletsLeft = HammerPelletCount;
        // The railgun's pierce line: how many bodies the shot went through before each listed one (CombatRscDamage.cs,
        // PierceLineOf). Null for every other weapon.
        var pierceLine = request.TurretId == RailgunTurretId && weapon.Mechanics is not null
            ? PierceLineOf(targets, shooter, now)
            : null;

        for (var index = 0; index < targets.Count; index++)
        {
            var target = targets[index];
            if (!resolved.Add(target.PlayerId))
            {
                continue;
            }

            if (victimBudget is int budget && resolved.Count > budget)
            {
                break;
            }

            // Every target was checked above, under the same lock.
            var victim = _byPlayer[target.PlayerId];

            if (!victim.IsAlive || IsProtected(victim, now))
            {
                // Already destroyed — by an earlier message, or by an earlier entry of this one — or a phantom that
                // cannot be hit (TankKillModel.java:57-59). Health reaches zero once and the kill is announced once.
                continue;
            }

            // A single-victim gun's n-th distinct victim belongs to the n-th shot it spent (they are queued in firing order).
            var shot = !perMessage && spentShots is { } shots && resolved.Count <= shots.Count ? shots[resolved.Count - 1] : messageShot;

            if (request.TurretId is FirebirdTurretId or FreezeTurretId)
            {
                ResolveStream(request, shooter, victim, target, weapon, damaged, killed, now);
                continue;
            }

            if (request.TurretId == IsidaTurretId)
            {
                ResolveIsida(request, shooter, victim, target, weapon, damaged, healed, killed, now);
                continue;
            }

            // battle_create: the friendly-fire gate (TankKillModel.java:60-63) — with it off a teammate takes no damage, splash
            // included; the shooter's own tank still does (`controller != damager`). RSC port (WC-3): RSC's gate drops the DAMAGE
            // only (K/battles/DamageProcessor.kt:70-75); the struck teammate is still pushed on every client
            // (AS/alternativa/tanks/models/weapon/smoky/Tujepeku.as:80-81, O/jihadufef/Ciwenukic.as:95-124,
            // O/buzoduhe/Lyfiqok.as:64-85, O/venu/Qeg.as:98-101, O/zoniseg/Gyly.as:182-196), so the nine RSC turrets resolve it
            // below and publish the push with no damage. Hammer, vulcan and the striker keep skipping a teammate (D3).
            var friendlyPush = target.SameTeam && !request.FriendlyFire && !ReferenceEquals(shooter, victim);
            if (friendlyPush && weapon.Mechanics is not { Striker: null })
            {
                continue;
            }

            // RSC port, owner decision O-G6: the shooter's own thunder splash and ricochet rebound follow the self-damage setting
            // (SelfDamageEnabled, on by default: K/battles/BattleProperty.kt:11; K/battles/DamageProcessor.kt:74).
            if (ReferenceEquals(shooter, victim) && !request.SelfDamage)
            {
                continue;
            }

            // Thunder lists the main target first and its splash victims after it (WEAPONS_SPEC.md §5.3); a shell that ended
            // on the map (staticPoint) has no main target, so then every victim is splash (docs/RSC_PORT_SPEC.md §4.5).
            var isSplash = listsSplash && (index > 0 || request.EndedOnMap);

            double damage;
            double impulse;
            Vector3Dto point;
            Vector3Dto direction;
            var critical = false;
            // Where the victim's client applies the push (WC-2): the nine RSC turrets' GunHit says; hammer and vulcan keep the
            // world point (D3).
            Vector3Dto? localPoint = null;
            var atCentre = false;
            if (weapon.Mechanics is { } mechanics)
            {
                // The nine RSC turrets: docs/RSC_PORT_SPEC.md §4 (CombatRscDamage.cs).
                // The railgun's pierce factor counts the bodies the shot went THROUGH before this one (PierceLineOf), not the
                // index the client wrote beside each one — two entries both claiming index 0 would both take the full roll —
                // and not the entry's place in the list: an entry that takes nothing (a wreck, a phantom, the shooter's own
                // id) raised the exponent (review of 2026-10-04).
                var pierced = pierceLine is not null && pierceLine.TryGetValue(target.PlayerId, out var place) ? place : 0;
                if (ResolveRscGun(request, shooter, victim, target, isSplash, weapon, mechanics, shot, blast, pierced) is not { } hit)
                {
                    continue;
                }

                (damage, impulse, point, direction, critical) = (hit.Damage, hit.Impulse, hit.Point, hit.Direction, hit.Critical);
                (localPoint, atCentre) = (hit.LocalPoint, hit.AtCentre);
            }
            else
            {
                // Hammer, vulcan and any turret without RSC mechanics keep their TankiVerse rules (decision D3): decision D-12's
                // uniform roll, vulcan's falloff, impactCoeff × 1 500 N·s along the LATEST accepted shot — what the server read
                // before the port (`shooter.LastShotDirection`), not the queued shot this hit spends.
                damage = Roll(weapon);
                // The distance falloff: the wiki's per-modification block (docs/BALANCE_2017.md) — hammer 10 % at 52-65 m, vulcan
                // 50 % at 104-131 m — and, for a vulcan row without one, the TankiVerse rule it had (full to 35 m, 15 % at 100 m).
                // Audit of 2026-10-13 (T1): read on the reported distance bounded from below by the poses, like every RSC turret's
                // (A-10, PlausibleDistance) — a hit that reported 0 m took the full roll from across the map. Never a drop.
                var distance = PlausibleDistance(request, shooter, victim, target.Distance, target, shot);
                if (weapon.Weakening is { } weakening)
                    damage *= weakening.At(distance);
                else if (request.TurretId == VulcanTurretId)
                    damage *= 1 - 0.85 * Math.Clamp((distance - 35) / 65, 0, 1);
                impulse = ImpulseOf(weapon);
                if (request.TurretId == VulcanTurretId)
                {
                    impulse *= VulcanImpulseScale;
                }

                if (request.TurretId == HammerTurretId)
                {
                    // A hammer volley is twenty pellets: this victim takes the share of the row's damage and impulse its own pellets are.
                    var pellets = Math.Min(Math.Clamp(target.Pellets ?? HammerPelletCount, 1, HammerPelletCount), pelletsLeft);
                    if (pellets <= 0)
                    {
                        continue;
                    }

                    pelletsLeft -= pellets;
                    var share = HammerShareOf(pellets);
                    damage *= share;
                    impulse *= share;
                }

                point = target.Point;
                // The hammer's pellets ricochet: a pellet that came back off a wall pushes along its OWN heading (`targets[].direction`), not
                // along the shot's. Every other TankiVerse turret keeps the shot's direction.
                direction = request.TurretId == HammerTurretId && target.Direction is { } heading
                    ? heading
                    : shooter.LastShot?.Direction ?? Zero;
            }

            if (friendlyPush)
            {
                // The teammate's push (WC-3): the RSC impulse an enemy would get, damage 0 and its health as it was — no health
                // change, no damage log (no shared kill), no supply multiplier, no kill. Smoky's crit was rolled above
                // (ResolveRscGun), so a teammate hit consumes the never-twice memory as RSC's does (SmokyWeaponHandler.kt:44-56
                // rolls before DamageProcessor.kt:70-75 drops the damage).
                damaged.Add(new CombatDamage(victim.PlayerId, victim.Health, victim.MaxHealth, shooter.PlayerId, 0.0, impulse, point,
                    direction, critical, localPoint, atCentre));
                continue;
            }

            // supplies rebuild (docs/SUPPLIES_SPEC.md §1.4): the victim's double armour halves it, the shooter's double damage
            // doubles it — every weapon passes considerDD = true, thunder's splash and a self-hit included
            // (TankKillModel.java:112-120; RSC K/battles/DamageProcessor.kt:77-85). The multiplied value is what is subtracted
            // and reported.
            damage = Multiplied(shooter, victim, damage, request.TurretId);
            ApplyDamage(shooter, victim, damage, impulse, point, direction, request.TurretId, damaged, killed, now,
                teammate: target.SameTeam, critical: critical, localPoint: localPoint, atCentre: atCentre,
                rscTurret: weapon.Mechanics is { Striker: null });
        }

        return new CombatHitResult(null, damaged.ToImmutable(), healed.ToImmutable(), killed.ToImmutable());
    }

    /// <summary>
    /// Firebird and freeze, one 500 ms tick on one body of the cone (docs/RSC_PORT_SPEC.md §4.6, §4.7; owner decisions O-W9,
    /// O-W10, O-W11). Damage <c>F · W(d)</c> over the reported muzzle → hit distance <c>d</c>: <c>F</c> = <c>damage.fixed</c>
    /// per tick (firebird 380 / 460 / 608 / 680, <c>W/flamethrower.json:69,328,587,651</c>; freeze 440 / 576 / 632 / 780,
    /// <c>W/freeze.json:60,243,298,353</c>; ASSUMPTION A-3) and <c>W</c> the row's weakening from 5 m to firebird 23.74 / 25.65 /
    /// 27.55 / 30 m, freeze 24.75 / 26.68 / 28.62 / 30 m, floor 0.5 (<c>W/flamethrower.json:72-74,331-333,590-592,654-656</c>;
    /// <c>W/freeze.json:63-65,246-248,301-303,356-358</c>), which the cone's reach keeps above <c>W(range)</c> ≈ 0.6.
    /// Knockback <b>0</b>: RSC's stream applies no force (<c>O/vynoq/Luzim.as</c>). Each hit sets RSC's temperature
    /// (CombatThermal.cs) — a firebird 0.7 on every tick, a freeze −0.8 and × 0.3 on its first tick on a tank no freeze holds.
    /// A teammate is skipped whole unless friendly fire is on (no damage, no temperature, no cleanse: r9). RSC damages every
    /// listed enemy each tick (<c>K/battles/weapons/FlamethrowerWeaponHandler.kt:39-53</c>, <c>FreezeWeaponHandler.kt:61-72</c>);
    /// its <c>delay(1000)</c> / <c>delay(5000)</c> per target are defects, not ported. The reach is checked (<c>range</c> /
    /// <c>damageAreaRange</c> + slack, A-11) and the distance against the poses (A-10).
    /// </summary>
    private void ResolveStream(
        CombatHitRequest request,
        Combatant shooter,
        Combatant victim,
        CombatHitTarget target,
        CombatWeapon weapon,
        ImmutableArray<CombatDamage>.Builder damaged,
        ImmutableArray<CombatKill>.Builder killed,
        DateTime now)
    {
        // A stream never reports its own tank (the cone skips the shooter's body). The distance is the reported one bounded
        // from below by the poses (A-10, PlausibleDistance), and a tank beyond the reach on it is dropped (A-11).
        if (ReferenceEquals(shooter, victim) || !double.IsFinite(target.Distance) || target.Distance < 0)
        {
            return;
        }

        // RSC skips a teammate whole unless friendly fire is on — no damage and no temperature
        // (K/battles/weapons/FlamethrowerWeaponHandler.kt:40-41; FreezeWeaponHandler.kt:68). The owner's same-team cleanse (a
        // firebird thawing a frozen teammate, a freeze putting out a burning one) is gone (r9 of 2026-10-18).
        if (target.SameTeam && !request.FriendlyFire)
        {
            return;
        }

        var distance = PlausibleDistance(request, shooter, victim, target.Distance, target, null);
        if (!IsWithinRange(weapon, shooter, victim, distance))
        {
            return;
        }

        var firebird = request.TurretId == FirebirdTurretId;
        var damage = Multiplied(shooter, victim, weapon.DamageMin * WeakeningAt(weapon, distance), request.TurretId);
        if (firebird) HeatByFirebird(shooter, victim, now);
        else FreezeHit(shooter, victim, now);
        ApplyDamage(shooter, victim, damage, 0.0, target.Point, shooter.LastShot?.Direction ?? Zero, request.TurretId, damaged,
            killed, now, teammate: target.SameTeam);
    }

    /// <summary>
    /// Isida, one 500 ms tick on the locked target (docs/RSC_PORT_SPEC.md §4.8; owner decisions O-W7, O-W8, policy P-DATA): the
    /// <c>checkPeriodMsec</c> tick (<c>SD:561,525,650,631</c>), not RSC's server, which damages on the client's 250 ms
    /// <c>start_fire</c> keep-alive and has no handler for the tick (<c>K/battles/weapons/IsidaWeaponHandler.kt:56-91</c>;
    /// <c>K/commands/handlers/ShotHandler.kt:88-99</c>). The catalog's numbers are RSC's again since 2026-10-18 (D6), and the
    /// data heal and self-heal are live (decision 4: O-W8 data values).
    /// <list type="bullet">
    /// <item>An enemy takes <c>F</c> = <c>damage.fixed</c> 120 / 240 / 380 / 480 (<c>W/isida.json:64,352,646,940</c>) with no
    /// weakening (<c>has_wwd</c> false, <c>SD:556</c>) and <b>no knockback</b> (no force in the isida client classes), through the
    /// supply multipliers; the healer gets back <c>F × ISIS_SELF_HEALING_PERCENT / 100</c> (35.97 / 40.88 / 45.79 / 50 %,
    /// <c>W/isida.json:40,328,622,916</c>; <see cref="TurretMechanics.SelfHealPercent"/>) of the pre-multiplier <c>F</c>, not
    /// clamped to the victim's health, as RSC passes <c>damage.damage</c> to both calls (<c>IsidaWeaponHandler.kt:60-61</c>) —
    /// RSC's server returns the whole <c>F</c> (<c>K/battles/DamageProcessor.kt:115-118</c>), the data's percent is O-W8's
    /// default.</item>
    /// <item>A teammate is healed <c>damage.heal.fixed</c> 60 / 120 / 240 / 380 (<c>W/isida.json:68,356,650,944</c>;
    /// <see cref="TurretMechanics.HealPerTick"/>), nothing at full health (<c>IsidaWeaponHandler.kt:76-79</c>). The heal leaves temperature alone, as
    /// RSC's does: its heal mode only adds health (<c>K/battles/weapons/IsidaWeaponHandler.kt:74-92</c>).</item>
    /// <item>The reach is the row's <c>radius</c> 16.78 / 18.61 / 20.43 / 22 m (<c>SD:565,529,654,635</c>) + slack (A-11).</item>
    /// </list>
    /// </summary>
    private void ResolveIsida(
        CombatHitRequest request,
        Combatant shooter,
        Combatant victim,
        CombatHitTarget target,
        CombatWeapon weapon,
        ImmutableArray<CombatDamage>.Builder damaged,
        ImmutableArray<CombatHeal>.Builder healed,
        ImmutableArray<CombatKill>.Builder killed,
        DateTime now)
    {
        // The reach is checked on the reported distance bounded from below by the poses (A-10, A-11; PlausibleDistance).
        if (ReferenceEquals(shooter, victim) || !double.IsFinite(target.Distance) || target.Distance < 0
            || !IsWithinRange(weapon, shooter, victim, PlausibleDistance(request, shooter, victim, target.Distance, target, null)))
        {
            return;
        }

        var amount = weapon.DamageMin;
        if (target.SameTeam)
        {
            // Isida neither unfreezes nor puts out a burning tank: RSC's heal mode only adds health
            // (K/battles/weapons/IsidaWeaponHandler.kt:74-92), so the heal leaves the temperature alone.
            if (TryHeal(victim, shooter.PlayerId, weapon.Mechanics?.HealPerTick ?? amount, out var heal))
            {
                healed.Add(heal);
                // 2015 ruleset (docs/EXPERIENCE_2015.md §3, rule H1): a tick that healed an ally runs the healer's heal session —
                // an active healer's only: a dead healer's posthumous tick (r10, MayResolveAfterDeath) heals but opens none, its
                // session ended at its death (BeginDeath).
                if (shooter.State == TankLifeState.Active) NoteHealTick(shooter, StreamTickPeriodMs, now);
            }

            return;
        }

        ApplyDamage(shooter, victim, Multiplied(shooter, victim, amount, request.TurretId), 0.0, target.Point, shooter.LastShot?.Direction ?? Zero,
            request.TurretId, damaged, killed, now);
        if (TryHeal(shooter, shooter.PlayerId, amount * (weapon.Mechanics?.SelfHealPercent ?? 0.0) / 100.0, out var selfHeal))
        {
            healed.Add(selfHeal);
        }
    }

    private void ApplyDamage(
        Combatant shooter,
        Combatant victim,
        double damage,
        double impulse,
        Vector3Dto point,
        Vector3Dto direction,
        string turretId,
        ImmutableArray<CombatDamage>.Builder damaged,
        ImmutableArray<CombatKill>.Builder killed,
        DateTime now,
        bool teammate = false,
        bool critical = false,
        Vector3Dto? localPoint = null,
        bool atCentre = false,
        bool rscTurret = false)
    {
        // The rolled damage is reported as rolled, not clamped to the remaining health: it is what the weapon dealt and
        // what the client's damage number shows. Health is what is clamped (RSC K/battles/DamageProcessor.kt:97-107).
        var healthBefore = victim.Health;
        victim.Health = Math.Max(0.0, victim.Health - damage);
        var selfHit = ReferenceEquals(shooter, victim);
        if (!selfHit && !teammate)
        {
            // 2015 ruleset (docs/EXPERIENCE_2015.md §3): the health an enemy actually took is what shares the kill.
            RecordDamage(victim, shooter.PlayerId, healthBefore - victim.Health, now);
        }

        // The fatal hit carries its whole impulse too (WC-4): the victim's client pushes before it dies.
        damaged.Add(new CombatDamage(
            victim.PlayerId, victim.Health, victim.MaxHealth, shooter.PlayerId, damage, impulse, point, direction, critical,
            localPoint, atCentre));

        if (victim.Health > 0.0)
        {
            return;
        }

        // The shared-kill window is read before BeginDeath clears the victim's damage log.
        var contributors = ContributorsOf(victim, now);
        var respawnInMs = BeginDeath(victim, now);
        victim.Deaths++;

        // A thunder shell into its own splash or a ricochet that comes back into the shooter's own face kills by the shooter's
        // own weapon: no kill credit. The nine RSC turrets (rscTurret) do as RSC's killBy(self) does — kill_tank names the tank as
        // its own killer (K/battles/BattleTank.kt:113-119) and its kills drop by one while it has any (:141-145); hammer, vulcan
        // and the striker keep the suicide with no killer and no cost (decision 1, lead ruling B10).
        var selfKill = selfHit;
        if (selfKill && rscTurret)
        {
            shooter.Kills = Math.Max(0, shooter.Kills - 1);
        }

        // battle_create: a teammate killed under friendly fire gives the victim a death and the killer nothing — no kill,
        // no score (TankKillModel.java:252-257). The killer is still named in battle.killed, as the reference's
        // kill_tank names them.
        var credited = !selfKill && !teammate;
        if (credited)
        {
            CreditKill(shooter);
        }

        killed.Add(new CombatKill(
            victim.PlayerId,
            selfKill && !rscTurret ? null : shooter.PlayerId,
            turretId,
            respawnInMs,
            credited,
            credited ? contributors : []));
        _logger.LogInformation(
            "{VictimId} destroyed by {KillerId} with {TurretId} in {BattleId}",
            victim.PlayerId, selfKill ? "(self)" : shooter.PlayerId, turretId, victim.BattleId);
    }

    /// <summary>
    /// The kill of an ENEMY tank is credited to <paramref name="killer"/>: +1 kill (TankKillModel.java:301). Every credit
    /// comes through here — a weapon hit and a mine (<see cref="ApplyMineDamage"/>) — never a teammate's death under friendly
    /// fire and never a self-destruction, which credit nobody. The kill's POINTS are the hub's: it splits them by the 2015
    /// rules (<see cref="CombatKill.Contributors"/>, <see cref="AddKillScore"/>). Caller holds the gate.
    /// </summary>
    private static void CreditKill(Combatant killer)
    {
        killer.Kills++;
    }

    /// <summary>
    /// Heals up to full and reports what actually landed. False at full health and for a target that is not an active
    /// tank — dead, joining or a newcome phantom — the way the original refuses them (TankKillModel.java:188-193, :201-202).
    /// </summary>
    private static bool TryHeal(Combatant target, string sourcePlayerId, double amount, out CombatHeal heal)
    {
        heal = null!;
        if (target.State != TankLifeState.Active || amount <= 0.0 || target.Health >= target.MaxHealth)
        {
            return false;
        }

        var applied = Math.Min(amount, target.MaxHealth - target.Health);
        target.Health += applied;
        heal = new CombatHeal(target.PlayerId, target.Health, target.MaxHealth, sourcePlayerId, applied);
        return true;
    }

    // The respawn itself (the old lazy RespawnIfDue) is the hosted clock's now: CombatLifecycle.cs, TickRespawns.

    private static bool Matches(Combatant combatant, string turretId, int modification)
        => string.Equals(combatant.Loadout.TurretId, turretId, StringComparison.Ordinal)
           && combatant.Loadout.TurretModification == modification;

    /// <summary>
    /// One rate gate — the shot clock or the tick clock of <paramref name="turretId"/> in <paramref name="gates"/>. False, with
    /// nothing changed, when a frame at <paramref name="now"/> comes too early; otherwise the frame passes and the gate moves on.
    /// <list type="bullet">
    /// <item><paramref name="creditMs"/> null — hammer and vulcan, as before the port (D3): a frame is due one period after the
    /// ARRIVAL of the one before it, and may come <see cref="ClockToleranceMs"/> early.</item>
    /// <item><paramref name="creditMs"/> set — the nine RSC turrets (<see cref="BurstCreditMs"/>): a frame is due one period
    /// after the one before it was DUE (or arrived, when that was later), and may come <see cref="ClockToleranceMs"/> plus the
    /// credit early. The schedule moves one period per accepted frame whatever the arrivals do, so a frame a network stall
    /// held back does not push back the frame right behind it, the earliness does not add up from frame to frame, and over any
    /// stretch the rate is one frame per period plus that one allowance.</item>
    /// </list>
    /// Caller holds the gate.
    /// </summary>
    private static bool PassesGate(Dictionary<string, DateTime> gates, string turretId, DateTime now, double periodMs, int? creditMs)
    {
        if (!gates.TryGetValue(turretId, out var from))
        {
            gates[turretId] = now;
            return true;
        }

        var due = from.AddMilliseconds(periodMs);
        if (now.AddMilliseconds(ClockToleranceMs + (creditMs ?? 0)) < due)
        {
            return false;
        }

        gates[turretId] = creditMs is not null && due > now ? due : now;
        return true;
    }

    /// <summary>Drops the shots of <paramref name="pending"/> older than <see cref="ShotHitWindowMs"/>. Caller holds the gate.</summary>
    private static void DropExpiredShots(Queue<ShotContext> pending, DateTime now)
    {
        while (pending.Count > 0 && (now - pending.Peek().At).TotalMilliseconds > ShotHitWindowMs)
        {
            pending.Dequeue();
        }
    }

    /// <summary>The share of a hammer volley's damage and impulse that <paramref name="pellets"/> of its twenty pellets are.</summary>
    private static double HammerShareOf(int pellets) => (double)pellets / HammerPelletCount;

    /// <summary>
    /// The wait the server's hammer gate asks after the last accepted round: <see cref="HammerRoundGapMs"/> inside a clip, the drum's
    /// reload (<paramref name="clipReloadMs"/>, the row's) once the clip's third round has gone. Caller holds the gate.
    /// </summary>
    private static double HammerGatePeriodMs(Combatant shooter, double clipReloadMs)
        => shooter.HammerRoundsFired >= HammerClipRounds ? clipReloadMs : HammerRoundGapMs;

    /// <summary>
    /// What <c>battle.damaged.impulse</c> carries for hammer, vulcan and any turret without RSC mechanics, in
    /// <b>newton-seconds</b>: <c>impactCoeff × <see cref="ImpulseNewtonSecondsPerCoeff"/></c> (1 500 N·s per point, decision D3),
    /// which the client's <c>battle.gd::_on_event_bus_weapon_damaged</c> divides by the physics step and hands to
    /// <c>PlayerTank.apply_weapon_hit</c> — the same newton-seconds a local shot delivers through
    /// <c>Weapon.apply_impulse_coeff</c>. Neither pierces. The nine RSC turrets carry their own point formula and 1 650 N·s scale
    /// (CombatRscDamage.cs, docs/RSC_PORT_SPEC.md §4.1.4). A turret the catalog does not know has no coefficient and therefore no
    /// knockback.
    /// </summary>
    private static double ImpulseOf(CombatWeapon weapon)
        => weapon.ImpactCoeff * ImpulseNewtonSecondsPerCoeff;

    /// <summary>
    /// The numbers a shot needs, read from the garage catalog — the same rows the client's garage draws, so the
    /// server and the stats table can never disagree (decision D-6). Three come from the published stats; the fourth,
    /// <c>impactCoeff</c>, is the impact in points the catalog deliberately keeps off the wire
    /// (<see cref="GarageModification.ImpactCoeff"/>), and the fifth the RSC mechanics of the nine RSC turrets
    /// (<see cref="GarageModification.Mechanics"/>, null for hammer and vulcan). A turret the catalog does not know yields zeros,
    /// which makes every shot legal and harmless — no damage and no knockback; the loadout check has already refused it in
    /// practice.
    /// </summary>
    private CombatWeapon WeaponOf(string turretId, int modification)
    {
        if (!_catalog.TryGet(turretId, out var item) || item.Modifications.IsDefaultOrEmpty)
        {
            _logger.LogWarning("No catalog row for turret {TurretId}; resolving it with zero damage", turretId);
            return new CombatWeapon(turretId, modification, 0.0, 0.0, 0.0, 0.0);
        }

        var level = Math.Clamp(modification, 0, item.Modifications.Length - 1);
        return BuildStockWeapon(item, turretId, level);
    }

    private static CombatWeapon BuildStockWeapon(GarageCatalogItem item, string turretId, int level)
    {
        var stats = item.Modifications[level].Stats;
        return new CombatWeapon(
            turretId,
            level,
            Stat(stats, "damageMin"),
            Stat(stats, "damageMax"),
            Stat(stats, "reloadSeconds"),
            item.Modifications[level].ImpactCoeff,
            item.Modifications[level].Mechanics)
        {
            Weakening = item.Modifications[level].Weakening,
        };
    }

    private static double Stat(IReadOnlyDictionary<string, double> stats, string key)
        => stats.TryGetValue(key, out var value) ? value : 0.0;

    /// <summary>
    /// One turret modification's combat numbers, read from the garage catalog. <paramref name="ImpactCoeff"/> is the impact in
    /// coefficient points, not newton-seconds — <see cref="ImpulseOf"/> (hammer, vulcan) or the RSC point formulas
    /// (<paramref name="Mechanics"/>, CombatRscDamage.cs) scale it.
    /// </summary>
    private sealed record CombatWeapon(
        string TurretId,
        int Modification,
        double DamageMin,
        double DamageMax,
        double ReloadSeconds,
        double ImpactCoeff,
        TurretMechanics? Mechanics = null)
    {
        /// <summary>
        /// The distance falloff of a turret with no <see cref="Mechanics"/> (hammer, vulcan; <see cref="GarageModification.Weakening"/>,
        /// docs/BALANCE_2017.md), or null: the roll is then taken as it is — and vulcan's old fixed rule applies.
        /// </summary>
        public TurretWeakening? Weakening { get; init; }
    }

    /// <summary>
    /// One player's mutable combat state. Never leaves the lock; <see cref="ToSnapshot"/> is what callers get. Its life
    /// state — <c>State</c>, <c>IsAlive</c>, <c>Incarnation</c> and the respawn schedule — is the other half of this
    /// partial class, in CombatLifecycle.cs.
    /// </summary>
    private sealed partial class Combatant
    {
        public Combatant(string playerId, string battleId, CombatLoadout loadout, double maxHealth)
        {
            PlayerId = playerId;
            BattleId = battleId;
            Loadout = loadout;
            MaxHealth = maxHealth;
            Health = maxHealth;
        }

        public string PlayerId { get; }

        public string BattleId { get; }

        /// <summary>
        /// Fixed for the stay except by an equipment change from the in-battle garage (<see cref="ChangeLoadout"/>,
        /// CombatEquipment.cs; owner request of 2026-09-24: TankiVerse parity).
        /// </summary>
        public CombatLoadout Loadout
        {
            get => _loadout;
            set
            {
                _loadout = value;
                ResistancePercents = CombatResistance.PercentsBySource(value.Resistances);
            }
        }

        private CombatLoadout _loadout = null!;

        /// <summary>The protection of <see cref="Loadout"/>'s modules, damage source → per cent (<see cref="CombatResistance"/>).</summary>
        public IReadOnlyDictionary<string, double> ResistancePercents { get; private set; } = CombatResistance.None;

        /// <summary>The hull's armour at its level; changes only with <see cref="Loadout"/>.</summary>
        public double MaxHealth { get; set; }

        public double Health { get; set; }

        public bool IsAiming { get; set; }

        /// <summary>The vulcan's overheat is burning this tank (<see cref="SetBurning"/>).</summary>
        public bool IsBurning { get; set; }

        /// <summary>When the burn's next tick is due.</summary>
        public DateTime NextBurnAtUtc { get; set; }

        public int Kills { get; set; }

        public int Deaths { get; set; }

        public int Score { get; set; }

        /// <summary>When the repair kit effect's next heal is due (CombatLifecycle.cs RepairStep; supplies rebuild).</summary>
        public DateTime NextRepairAtUtc { get; set; }

        /// <summary>The heals the running repair kit effect still has (20 at its start; 0 = no heal running).</summary>
        public int RepairTicksRemaining { get; set; }

        /// <summary>
        /// The latest accepted shot (<see cref="TryShootAsync"/>): its origin, direction, the shooter's pose then and shaft's aimed
        /// fraction. A <c>battle.hit</c> that spends no queued shot (a tick weapon, an in-process caller) reads this one.
        /// </summary>
        public ShotContext? LastShot { get; set; }

        /// <summary>
        /// When shaft's aiming began on the server clock (<see cref="SetAiming"/>); read only while <see cref="IsAiming"/>, and
        /// null again once a shot has consumed it (<see cref="ShaftAimFraction"/>).
        /// </summary>
        public DateTime? AimStartedUtc { get; set; }

        /// <summary>
        /// When the server's mirror of shaft's energy pool is full again (<see cref="ShaftAimFraction"/>); null = full. A scope
        /// can only be entered with a full pool. Reset with the reload clocks: a spawn refills the pool
        /// (<c>WP/shaft/Hora.as:283-298</c>).
        /// </summary>
        public DateTime? ShaftFullAtUtc { get; set; }

        /// <summary>
        /// The shot gate of each turret (<see cref="PassesGate"/>): the arrival of its last accepted shot for hammer and vulcan,
        /// the schedule of the nine RSC turrets. <see cref="LastShotAtUtc"/> stays the arrival for everything else that reads it.
        /// </summary>
        public Dictionary<string, DateTime> ShotGateUtc { get; } = new(StringComparer.Ordinal);

        /// <summary>
        /// Rounds of the hammer's current clip the gate has accepted (<see cref="HammerClipRounds"/> = the clip is spent and the next round
        /// waits for the drum). Reset with the weapon clocks.
        /// </summary>
        public int HammerRoundsFired { get; set; }

        /// <summary>
        /// A new life, a new round or a new weapon: every weapon clock starts afresh — the reload, charge and tick gates, the
        /// unspent shots, the held-fire press, shaft's energy mirror and aim, and smoky's critical memory.
        /// </summary>
        public void ResetWeaponClocks()
        {
            LastShotAtUtc.Clear();
            ShotGateUtc.Clear();
            LastChargeAtUtc.Clear();
            LastTickAtUtc.Clear();
            HammerRoundsFired = 0;
            PendingShots.Clear();
            Press = null;
            PresslessTickLogged = false;
            ShaftFullAtUtc = null;
            AimStartedUtc = null;
            LastSmokyCritical = false;
            ResetStriker();
        }

        /// <summary>
        /// Smoky's <c>lastIsCritical</c> (<c>K/battles/weapons/SmokyWeaponHandler.kt:18,48</c>): no two criticals in a row, per
        /// shooter, per life — RSC builds a new handler for every spawn (<c>K/commands/handlers/BattleHandler.kt:163</c> →
        /// <c>K/battles/BattlePlayer.kt:410-437</c>), so <see cref="ResetWeaponClocks"/> clears it.
        /// </summary>
        public bool LastSmokyCritical { get; set; }

        /// <summary>Server-side reload clock, one entry per turret the player has fired in this battle.</summary>
        public Dictionary<string, DateTime> LastShotAtUtc { get; } = new(StringComparer.Ordinal);

        /// <summary>When the last accepted <c>battle.charge</c> of each turret was (<see cref="TryChargeAsync"/>). Cleared with the reload clocks.</summary>
        public Dictionary<string, DateTime> LastChargeAtUtc { get; } = new(StringComparer.Ordinal);

        /// <summary>Server-side tick clock of the four continuous weapons.</summary>
        public Dictionary<string, DateTime> LastTickAtUtc { get; } = new(StringComparer.Ordinal);

        /// <summary>
        /// Final fix pass (hit authority): per gun, each accepted shot not yet spent by a <c>battle.hit</c>, oldest first
        /// (<see cref="CombatHitRequest.RequireShot"/>) — RSC port: the whole <see cref="ShotContext"/>, not only its time.
        /// Cleared with the reload clocks (a respawn, a new round, an equipment change).
        /// </summary>
        public Dictionary<string, Queue<ShotContext>> PendingShots { get; } = new(StringComparer.Ordinal);

        public CombatantSnapshot ToSnapshot() => new(
            PlayerId,
            BattleId,
            Loadout.TurretId,
            Loadout.TurretModification,
            Loadout.HullId,
            Health,
            MaxHealth,
            IsAlive,
            IsAiming,
            Kills,
            Deaths,
            Score,
            RespawnAtUtc,
            State,
            Incarnation,
            Temperature);
    }
}

/// <summary>
/// The real <see cref="ICombatLoadoutSource"/>: the player's equipped ids — turret, hull and paint — come from the garage
/// (<c>GarageService.GetStateAsync</c> → <c>GarageStateDto.Equipped</c>, seeded with smoky / hunter / green for a player
/// who has never visited it), their modification levels from the owned-items list of the same state, and
/// <c>maxHealth</c> from the hull's <c>armor</c> stat at that level. That whole path is one SQLite read, which is why
/// <see cref="CombatService"/> caches the result for the battle instead of reading it per shot.
/// <para>
/// The skins mounted on the equipped turret and hull (<c>GarageStateDto.Skins.Mounted</c>) ride along as
/// <c>TurretSkinId</c> / <c>HullSkinId</c> — TankiVerse's <c>turret_skin</c> and the skin id it sends as <c>hull_id</c>
/// (<c>JSONUtils.java:718-732</c>).
/// </para>
/// </summary>
public sealed class GarageLoadoutSource : ICombatLoadoutSource
{
    private readonly GarageService _garage;
    private readonly GarageCatalog _catalog;

    public GarageLoadoutSource(GarageService garage, GarageCatalog catalog)
    {
        ArgumentNullException.ThrowIfNull(garage);
        ArgumentNullException.ThrowIfNull(catalog);
        _garage = garage;
        _catalog = catalog;
    }

    public async Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
    {
        var state = await _garage.GetStateAsync(playerId, cancellationToken).ConfigureAwait(false);
        var turretId = state.Equipped.TurretId;
        var hullId = state.Equipped.HullId;
        var turretLevel = LevelOf(state.Items, turretId);
        var hullLevel = LevelOf(state.Items, hullId);

        var maxHealth = CombatService.FallbackMaxHealth;
        if (_catalog.TryGet(hullId, out var hull) && !hull.Modifications.IsDefaultOrEmpty)
        {
            var clamped = Math.Clamp(hullLevel, 0, hull.Modifications.Length - 1);
            if (hull.Modifications[clamped].Stats.TryGetValue("armor", out var armor) && armor > 0.0)
            {
                maxHealth = armor;
            }
        }

        return new CombatLoadout(turretId, turretLevel, hullId, hullLevel, maxHealth, state.Equipped.PaintId,
            TurretSkinId: MountedSkinOf(state, turretId),
            HullSkinId: MountedSkinOf(state, hullId),
            ShotEffectId: state.ShotEffects.Mounted.TryGetValue(turretId, out var shotId)
                && ShotEffectCatalog.Find(shotId)?.TurretId == turretId ? shotId : null,
            Resistances: CombatResistance.Encode(state.Resistances, id => state.Items.FirstOrDefault(i => i.ItemId == id)?.Modification));
    }

    /// <summary>
    /// The skin mounted on <paramref name="itemId"/> (<c>GarageStateDto.Skins.Mounted</c>, §6.2), or null for the standard
    /// look. Published only when it is a catalog skin of that very item, so a battle never names a look no client can build.
    /// </summary>
    private static string? MountedSkinOf(Arena.Contracts.Garage.GarageStateDto state, string itemId)
        => state.Skins.Mounted.TryGetValue(itemId, out var skinId) ? GarageCatalog.SkinOfItemOrNull(skinId, itemId) : null;

    private static int LevelOf(IReadOnlyList<Arena.Contracts.Garage.OwnedItemDto> items, string itemId)
    {
        foreach (var item in items)
        {
            if (string.Equals(item.ItemId, itemId, StringComparison.Ordinal))
            {
                return Math.Max(0, item.Modification);
            }
        }

        return 0;
    }
}
