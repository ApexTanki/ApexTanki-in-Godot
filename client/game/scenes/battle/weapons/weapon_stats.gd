class_name WeaponStats
extends Resource
## One turret modification's numbers. Built by [WeaponCatalog]; a weapon never reads a raw Dictionary.
##
## Two sources feed it (docs/RSC_PORT_SPEC.md §0.5 D1, D3), told apart by [member source]:
##   * [enum Source].RSC — the nine turrets of the RSC reference (smoky, firebird, twins, railgun, isida,
##     thunder, freeze, ricochet, shaft). Their rows are GENERATED into [WeaponCatalogRsc] from
##     `server/tools/rsc/rsc_items.json` (the RSC shots-data `SD`, the garage `W/<id>.json` damage and physics
##     blocks), already in Arena units: metres, seconds or milliseconds as the key says, radians, raw energy.
##   * [enum Source].TANKIVERSE — hammer and vulcan, which RSC does not have. Their rows stay the TankiVerse
##     `server-main/weapons/<id>.cfg` transcription in [constant WeaponCatalog.WEAPONS], unchanged (D3).
##
## Units are converted once, by [WeaponCatalog], and never again:
##   * reloads are seconds here ([member reload_seconds]);
##   * angles are radians;
##   * `impact_coeff` / `kickback_coeff` stay coefficient points — [Weapon] turns them into newton-seconds
##     with [member impulse_per_coeff], because the scale differs per source (§1.6, D3);
##   * distances are metres.
##
## --- API the weapon families build on (RSC port, shared engine §3.1) -----------------------------
##   [member source]                 RSC or TANKIVERSE: the per-turret switch for the shared engine (the RSC
##                                   sector targeting of [WeaponTargetSystem], the RSC shell rules of
##                                   [WeaponProjectile], the 1 650 / 1 500 N·s impulse scale).
##   [member impulse_per_coeff]      N·s per coefficient point: 1 650 for RSC rows, 1 500 for hammer / vulcan.
##   [member has_weakening], [member max_damage_radius_m], [member min_damage_radius_m],
##   [member min_damage_percent]     the shots-data distance-weakening triple; [method weakening] is `W(d)`.
##   [method shell_speed_mps], [method shell_range_m], [method shell_radius_m], [method charge_ms]
##                                   family-neutral accessors over [member extras] (bots and families use them
##                                   instead of spelling the per-source keys).
##   [member extras]                 the per-family block. RSC rows: the RSC keys of spec §2 / §3 verbatim
##                                   (the `special_entity` keys of `SD`, plus a few garage properties) —
##                                   [constant WeaponCatalog.EXTRAS_KEYS] lists them per turret with units.

## Which loop the weapon runs. The twelve turrets differ by loop, not by parameters, so this picks
## the [Weapon] subclass [method WeaponCatalog.create] instantiates (WEAPONS_SPEC §2.1).
enum Family {
	HITSCAN,     ## one ray, one shot: smoky
	SPLASH,      ## a ray plus a damage sphere at the hit: thunder
	PROJECTILE,  ## a swept shell integrated across frames: twins, ricochet, hammer
	BEAM,        ## charge then a piercing line: railgun, shaft
	STREAM,      ## a held cone re-evaluated on a tick: firebird, freeze
	SPINUP,      ## a held fan with a spin-up ramp: vulcan
	HEAL,        ## a locked beam that heals: isida
	ROCKET,      ## simulated rockets, a laser lock and a homing salvo: striker (docs/STRIKER_SPEC.md)
}

## Where a row's numbers come from (docs/RSC_PORT_SPEC.md §0.5 D1, D3).
enum Source {
	TANKIVERSE,  ## hammer and vulcan: `server-main/weapons/<id>.cfg`, unchanged
	RSC,         ## the nine RSC turrets: generated from server/tools/rsc/rsc_items.json
}

## The turret id of the Godot garage (`smoky`, `thunder`, …). The RSC id differs for firebird only
## (`flamethrower`, docs/RSC_PORT_SPEC.md §2 intro); the TankiVerse id for hammer (`snowman`).
@export var turret_id: String = ""
## The TankiVerse folder and resource-id stem this turret's art lives under (`turret/<asset_id>/m<N>/`).
## The same as [member turret_id] for eight of the eleven; hammer → snowman, firebird → flamethrower and
## freeze → frezee ([constant WeaponCatalog.ASSET_IDS]). Presentation only — it never changes with the
## mechanics source (docs/RSC_PORT_SPEC.md §2 intro).
@export var asset_id: String = ""
## 0..4, the modification these numbers belong to (M4 since the owner's 2026-10-25 progression).
@export var modification: int = 0
## The modifications that have art of their own (effect sheets, lights, sounds, reticles): M0..M3.
const ART_MODIFICATION_COUNT: int = 4
## The modification whose art this weapon draws: M4 has none of its own and draws M3's (owner 2026-10-25); the numbers stay
## [member modification]'s.
var art_modification: int:
	get:
		return art_level(modification)


## [param level] clamped to the modifications that have art ([constant ART_MODIFICATION_COUNT]).
static func art_level(level: int) -> int:
	return clampi(level, 0, ART_MODIFICATION_COUNT - 1)
@export var family: Family = Family.HITSCAN
## Where the numbers come from, and so which rules of the shared engine apply (see the header).
@export var source: Source = Source.TANKIVERSE
## The reload gate, seconds. RSC: shots-data `reload` / 1000 (`WP/WeaponObject.as:29-33`); 0 for firebird,
## freeze and isida, whose rate is their tick and energy model (`SD` rows, spec §1.2). TankiVerse:
## `reloadMsec / 1000`. The HUD bar takes its length from it.
@export var reload_seconds: float = 0.0
## The damage roll, HP against the hull's armour: RSC `damage.range.from` / `.to`, or `damage.fixed` twice
## for the per-tick weapons (spec §2); TankiVerse `min_damage` / `max_damage`. Damage itself is the server's
## (spec §0.6 P-SERVER); the client only reports it.
@export var damage_min: float = 0.0
@export var damage_max: float = 0.0

## Auto-aim reach above and below the gun axis, radians: RSC `auto_aiming_up` / `auto_aiming_down` (the
## sector limits of `O/qejoqa/Nogatomuz.as:74-76`); TankiVerse `autoAimingAngleUp` / `Down`.
@export var aim_angle_up: float = 0.0
@export var aim_angle_down: float = 0.0
## RSC `num_rays_up` / `num_rays_down`: read by ricochet's bouncing fan only (`O/fatik/Bakybyb.as:51-53`); the
## other RSC turrets aim with the sector system and ignore them (spec §1.2). TankiVerse `numRaysUp` / `Down`:
## the vertical fan of [method WeaponTargetSystem.fan] (hammer, vulcan).
@export var aim_rays_up: int = 0
@export var aim_rays_down: int = 0

## The shove the shot gives its victim, coefficient points (RSC garage `physics.impactForce`, or spec
## §0.6 P-PHYS; TankiVerse `impactCoeff`). Newton-seconds are `impact_coeff × impulse_per_coeff`.
@export var impact_coeff: float = 0.0
## The shove the shot gives the shooter, coefficient points (RSC `physics.kickback`, or the wire fallback
## 1.4043 of `K/garage/ServerEntities.kt:342` under P-PHYS; TankiVerse `kickback`).
@export var kickback_coeff: float = 0.0
## Newton-seconds per coefficient point. RSC: `WeaponConst.BASE_IMPACT_FORCE` 5 000 000
## (`WP/WeaponConst.as:9`) × one 33 ms step (`AS/alternativa/tanks/battle/BattleRunner.as:28,30`) × 0.01 m/cm
## = 1 650 (spec §1.6, ASSUMPTION A-1 for the cm → m factor). TankiVerse (hammer, vulcan): the 30 ms step
## of `BattlefieldModel.as:145` → 1 500, kept unchanged (D3). [WeaponCatalog] sets it per row.
@export var impulse_per_coeff: float = 1650.0

## Turret yaw rate cap rad/s and its ramp rad/s². RSC `physics.turretRotationSpeed` /
## `turretTurnAcceleration` (or P-PHYS); TankiVerse `turretRotationSpeed` / `turretRotationAccel`.
## PlayerTank reads the catalog's `turnSpeed` / `turnAcceleration`; the pair is carried here so the
## checks can prove the two agree.
@export var turn_speed: float = 0.0
@export var turn_acceleration: float = 0.0

## RSC `has_wwd` (`BC:1586-1589`): whether the turret has a distance-weakening model at all. False for
## railgun and isida, and for the TankiVerse rows (their falloff is inert, WEAPONS_SPEC §3.2).
@export var has_weakening: bool = false
## RSC shots-data `max_damage_radius`, metres: the weakening's full-damage end ("from").
@export var max_damage_radius_m: float = 0.0
## RSC shots-data `min_damage_radius`, metres: the weakening's floor start ("to"). Also twins' shell flight
## limit (`O/venu/Qeg.as:86-89`) and twins' auto-aim reach (`O/venu/Duq.as:67`).
@export var min_damage_radius_m: float = 0.0
## RSC shots-data `min_damage_percent`, per cent, clamped to ≤ 100 (`O/cefivofyh/Tevyky.as:23,25-28`).
@export var min_damage_percent: float = 0.0

## The auto-aim priority base, metres — the `fullDist` of the evaluator. RSC: `max_damage_radius` for the
## turrets that aim with `Jig` (smoky, thunder, twins; `O/zima/Jig.as:26,36-39`) — railgun's 100 m and the
## shaft quick shot's 1·10⁸ m are constants of their own evaluators ([WeaponTargetSystem]). TankiVerse:
## `max_damage_radius` (hammer 18–24 m, vulcan 100 m).
@export var full_damage_radius_m: float = 100.0
## How far the weapon looks for a target, metres. See [method WeaponCatalog._max_range] for the per-turret
## source; the physics queries cap it at 1 000 m (spec O-W15).
@export var max_range_m: float = 1000.0

## The per-family block. RSC rows: the RSC keys of spec §2 / §3 in Arena units (metres, ms, rad, raw
## energy); TankiVerse rows: the `.cfg` keys raw. [constant WeaponCatalog.EXTRAS_KEYS] lists both.
@export var extras: Dictionary = {}


## The damage one shot rolls, HP. Uniform between [member damage_min] and [member damage_max] — a client-side
## stand-in only: the server rolls the damage that counts (RSC: a clamped Gaussian, spec §4.1.1).
func roll_damage() -> float:
	return randf_range(damage_min, damage_max)


## True when this row runs on the RSC rules of the shared engine.
func is_rsc() -> bool:
	return source == Source.RSC


## The client distance weakening `W(d)` (spec §1.7), [param distance_m] metres from where the weapon measures
## it (barrel origin for a ray, path travelled for a shell). `O/cefivofyh/DistanceWeakening.as:23-38`, identical
## to `Tevyky.sygyta` (`O/cefivofyh/Tevyky.as:32-48`):
##   1                                          if `to − from ≤ 0` or `d ≤ from`;
##   `0.01·p`                                   if `d ≥ to`;
##   `0.01·(p + (to − d)(100 − p)/(to − from))` otherwise,
## with `from` = [member max_damage_radius_m], `to` = [member min_damage_radius_m], `p` =
## [member min_damage_percent] (≤ 100). 1 for a row without the model ([member has_weakening] false: railgun,
## isida, hammer, vulcan). The server's `K/battles/DamageCalculator.kt:64-76` is the same curve with
## `minimum = p/100`, which is why one function serves damage and impulse (spec §1.7).
func weakening(distance_m: float) -> float:
	if not has_weakening:
		return 1.0
	var from: float = max_damage_radius_m
	var to: float = min_damage_radius_m
	var percent: float = minf(min_damage_percent, 100.0)
	if to - from <= 0.0 or distance_m <= from:
		return 1.0
	if distance_m >= to:
		return 0.01 * percent
	return 0.01 * (percent + (to - distance_m) * (100.0 - percent) / (to - from))


## The shell's speed, m/s, whatever the row's spelling: RSC twins `special_entity.speed` (`O/venu/Qeg.as:81-84`),
## RSC ricochet `shellSpeed` (`O/fatik/Fugorybo.as:95-103`), TankiVerse hammer `shot_speed`. 0 for a weapon
## with no shell.
func shell_speed_mps() -> float:
	if is_rsc():
		match turret_id:
			"twins":
				return float(extras.get("speed", 0.0))
			"ricochet":
				return float(extras.get("shellSpeed", 0.0))
		return 0.0
	return float(extras.get("shot_speed", 0.0))


## The shell's flight limit, metres: RSC twins `min_damage_radius` (`O/venu/Qeg.as:86-89`, its `distance` only
## fades the sprite), RSC ricochet `shotDistance` (`O/fatik/Pizafi.as:127-131`), TankiVerse hammer `shot_range`.
## 0 for a weapon with no shell.
func shell_range_m() -> float:
	if is_rsc():
		match turret_id:
			"twins":
				return min_damage_radius_m
			"ricochet":
				return float(extras.get("shotDistance", 0.0))
		return 0.0
	return float(extras.get("shot_range", 0.0))


## The shell's ring radius, metres: RSC `shellRadius` (twins `O/venu/Qeg.as:150-153`, ricochet
## `O/fatik/Pizafi.as:423-426`), TankiVerse hammer `shot_radius`. 0 for a weapon with no shell.
func shell_radius_m() -> float:
	if is_rsc():
		match turret_id:
			"twins", "ricochet":
				return float(extras.get("shellRadius", 0.0))
		return 0.0
	return float(extras.get("shot_radius", 0.0))


## Milliseconds of charge before the shot: RSC railgun `special_entity.chargingTimeMsec` (`BC:363-370`;
## `O/zoniseg/Gobu.as:15-30`). 0 for every other turret.
func charge_ms() -> int:
	if is_rsc() and turret_id == "railgun":
		return int(extras.get("chargingTimeMsec", 0))
	return 0


## True when the numbers are usable: a non-negative reload, a damage range in order, and a fan that is
## either absent or complete. [WeaponCatalog] pushes an error instead of building a broken weapon.
func is_valid() -> bool:
	if reload_seconds < 0.0 or damage_min < 0.0 or damage_max < damage_min:
		return false
	if aim_rays_up < 0 or aim_rays_down < 0 or aim_angle_up < 0.0 or aim_angle_down < 0.0:
		return false
	if impulse_per_coeff <= 0.0:
		return false
	return max_range_m > 0.0
