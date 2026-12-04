class_name SplashWeapon
extends HitscanWeapon
## Thunder — the smoky shot with a splash at the hit (docs/RSC_PORT_SPEC.md §3.6; everything of §3.2 applies).
##
## MECHANICS are the RSC client's (spec §0.6 P-CLIENT): the thunder model `O/jihadufef/Mihadiwo.as` builds the
## weapon `O/jihadufef/Masevyfe.as` with the shots-data `reload`, `WeaponForces(impact_force × 5e6, kickback × 5e6)`,
## the shots-data distance weakening, the targeting `Qibakid(1e6 cm)` and the splash model `O/buzoduhe/Lyfiqok.as`
## (`Mihadiwo.as:47,85-101`), whose `objectLoaded` builds `SplashParams(radiusOfMaxSplashDamage × 100,
## splashDamageRadius × 100, minSplashDamagePercent, impactForce × 5e6)` from the shots-data `special_entity`
## (`Lyfiqok.as:39-48`; `BC:427-434`). The PRESENTATION is unchanged — `ThunderSFXModel.as` and
## `ThunderShotEffect.as` of the TankiVerse client, the constants and [ThunderBurst] below (spec §0.4).
##
## The clock is smoky's (`Masevyfe.as:108-129`; the stamp `nextTime = now + reload` before the shot, `:137`).
##
## One shot, in the RSC order (`Masevyfe.as:131-164`):
##   1. the kickback at the **barrel origin** (`:139`; spec §3.1.7) and the shot effects (`:140-141`), before
##      anything is resolved;
##   2. when the turret is above ground and the sector targeting found something (`:142`): the hit point is moved
##      **1 cm along the surface normal** (`lywo`: `position.add(normal)` of a unit normal in centimetres,
##      `:63-66,144`) — the point the explosion, the splash, the push and the report all use; the explosion
##      effects (`:145`); `w = W(t)`, the shots-data distance weakening of the ray length (`:146`; spec §1.7);
##   3. the splash `Lyfiqok.byf(turret, hitPos, w, hitBody, …)` (`:147`; `Lyfiqok.as:50-90`), see
##      [method _splash_victims]: every ACTIVE tank but the one the ray struck — the shooter included — whose
##      centre is within `splashDamageRadius` of the point and that the point can see, pushed radially at its
##      centre by `w × impactForce × S(d)` (`:84`), `S` the splash falloff ([method splash_falloff], spec §1.7);
##   4. a TANK hit: `tyvedyz(hitPos, rayDir, impact × w)` — along the winning ray, at the hit, and NO radial push
##      for it (`Masevyfe.as:148-152`; `Lyfiqok.as:68`); a MAP hit: the crater (`:154-157`);
##   5. otherwise (a turret in a wall, or nothing found) a plain `fire`, no hit (`:160-163`).
##
## Damage is the server's (spec §0.6 P-SERVER, §4.5). The amounts on [signal Weapon.damage_dealt] are only the
## client stand-in of the spec's default (O-W2, ASSUMPTION A-4): the direct target `R · W(t)`, each splash victim
## its own roll `R · W(t) · S(d)`.
##
## Presentation notes kept from the TankiVerse port: `ThunderSFXModel.createShotLightEffects` (:79-86) and
## `createExplosionLightEffect` (:101-108) are called with the `thunder_m<N>_muzzle` / `_explosion` rows of
## `sfx_data.json` (00_PORT_SPEC §6.2 item 10).
##
## The presentation constants are `ThunderSFXModel`'s and `ThunderShotEffect`'s own. Where a name
## would collide with a [HitscanWeapon] constant of a different value (the explosion size, the camera
## push, the sheet grid, the sound volumes) it carries its own name here, because GDScript does not
## let a subclass redeclare a parent's member.

# --- The RSC splash keys (shots-data `special_entity`, `BC:427-434`; WeaponCatalog.EXTRAS_KEYS["thunder"]) ---

## `radiusOfMaxSplashDamage` — metres (`D/shots-data.json:252 / 270 / 683 / 701`): full splash inside it
## (`Luvidiki.as:41-44`). 0 on every modification.
const KEY_RADIUS_OF_MAX_SPLASH_DAMAGE: String = "radiusOfMaxSplashDamage"
## `splashDamageRadius` — metres (`D/shots-data.json:254 / 272 / 685 / 703`): THE splash radius — a tank whose
## body centre is within it is a candidate (`d² ≤ R²`, `Lyfiqok.as:62,70-73`), and the falloff reaches its floor
## there. 12 m on every modification.
const KEY_SPLASH_DAMAGE_RADIUS: String = "splashDamageRadius"
## `minSplashDamagePercent` — per cent (`D/shots-data.json:253 / 271 / 684 / 702`): the falloff's floor at
## `splashDamageRadius` (`Luvidiki.as:49`). 25 on every modification.
const KEY_MIN_SPLASH_DAMAGE_PERCENT: String = "minSplashDamagePercent"
## `radiusOfAvgSplashDamage` — metres: the 2018 balance's middle point of the falloff (Update 518, 2018-07-20, "added new
## parameters range of average impact and percentage of average impact"; docs/BALANCE_2018.md), the striker's alone:
## 5 m, with `avgSplashDamagePercent` 90 % there. Thunder's RSC rows carry none (`D/shots-data.json:252-254`): its curve
## is the single line.
const KEY_RADIUS_OF_AVG_SPLASH_DAMAGE: String = "radiusOfAvgSplashDamage"
const KEY_AVG_SPLASH_DAMAGE_PERCENT: String = "avgSplashDamagePercent"
## `impactForce` — coefficient points, × 5 000 000 like every RSC force (`Lyfiqok.as:45`): the radial splash
## push at full falloff, 3.3858 / 4.3489 / 5.312 / 6 (`D/shots-data.json:251 / 269 / 682 / 700`) → 5 586.57 /
## 7 175.685 / 8 764.8 / 9 900 N·s at [method Weapon.impulse_per_coeff]'s 1 650 (spec §2.6).
const KEY_IMPACT_FORCE: String = "impactForce"

# --- The splash (O/jihadufef/Masevyfe.as:63-66,144-147; O/buzoduhe/Lyfiqok.as:50-107) ------------

## `lywo`: `nikava.position.add(nikava.normal)` (`Masevyfe.as:63-66`, called at `:144`) — a unit normal added in
## the RSC centimetre world (spec §1.1), so the hit point moves 1 cm off the surface it landed on before the
## explosion, the splash, the push and the report use it.
const HIT_POINT_NORMAL_OFFSET_M: float = 0.01
## `qoz`: `0.75 × tank.ruh()` (`Lyfiqok.as:95`), `ruh()` = half the hull mesh's length (`Tank.as:259-261,351-354`):
## the two outer line-of-sight test points sit three quarters of the hull's half-length ahead of and behind its
## body centre, along the body's own forward axis (`vector.reset(0, offset, 0).transform3(baseMatrix)`, `:101-103`).
const LOS_TEST_POINT_FACTOR: float = 0.75
## `qoru` casts `raycastStatic(…, Myw.dyhan, …)` (`Lyfiqok.as:106`): only the map (the STATIC group, layer 1 here)
## can block a splash. A tank standing between the explosion and another tank does not shield it.
const LOS_COLLISION_MASK: int = 1
## What the sphere query collects: tanks, on layer 2 (player_tank.tscn:12, as weapon.gd documents). The map is
## found by the targeting, never by the sphere.
const SPLASH_COLLISION_MASK: int = 2
## How many bodies one sphere query may return. RSC walks every tank body of the collision detector with no cap
## (`Lyfiqok.as:63-64`); Godot's `intersect_shape` needs one. 64 is an **assumption** (spec TH6 keeps it) — no
## file names a battle's maximum — chosen only to be above any player count the garage could field, and a body
## with several collision shapes takes one slot per shape.
const MAX_SPLASH_CANDIDATES: int = 64

# --- The explosion (ThunderSFXModel.as:87-108) ---------------------------------------------------

## `graphicEffect.init(750, 750, data.explosionData, 0, posProvider)` (ThunderSFXModel.as:96): the
## explosion sprite is 750 cm square — more than twice smoky's 350 — with its rotation fixed at 0.
## The `thunder_explosion_size` console variable of :41 defaults to the same 750 and the live call
## passes the literal, so there is one number.
const EXPLOSION_SPRITE_SIZE_M: float = 7.50
## `posProvider.init(position, 150)` (ThunderSFXModel.as:95): 150 cm toward the camera every frame,
## so a 7.5 m sprite is not buried in the wall it went off against.
const EXPLOSION_CAMERA_OFFSET_M: float = 1.50
## `getTextureAnimation(null, explosionTexture, 170, 170)` (ThunderSFXModel.as:61) over the
## 1024 × 1024 `fire.png` (measured on disk, all four modifications): 6 columns × 6 rows = 36 frames,
## with 4 px unsampled on the right and bottom edges (G-9).
const EXPLOSION_SHEET_FRAME: Vector2i = Vector2i(170, 170)
## `animExpl.fps = 30` (ThunderSFXModel.as:62): 36 frames at 30 fps is 1200 ms of explosion.
const EXPLOSION_SHEET_FPS: float = 30.0
## `_loc3_.init(param1, 110)` (ThunderSFXModel.as:105): the explosion light stands 110 cm toward the
## camera from the hit point — smoky's is 30.
const EXPLOSION_LIGHT_CAMERA_OFFSET_M: float = 1.10
## `Sound3D.create(…, 0.7)` for the shot (ThunderSFXModel.as:73) and for the explosion (:97): both
## thunder sounds play at 0.7, against smoky's 1.0.
const THUNDER_SOUND_VOLUME: float = 0.7
## The explosion sound is created with `Sound3DEffect.create(objectPool, null, position, sound)`
## (ThunderSFXModel.as:98) — four arguments, so `playbackDelay` takes its default of 0
## (sfx/Sound3DEffect.as:30). Smoky's 100 ms is smoky's alone.
const EXPLOSION_SOUND_DELAY_MS: int = 0
## `DECAL_RADIUS = 250` centimetres (ThunderModel.as:46): the crater, dropped only where the shot hit
## the map (:340-343).
const CRATER_RADIUS_M: float = 2.50

# --- Files (manifests/resourceSound.json:125-130; ThunderModel_DECAL.as:6) -----------------------

## `thunder_shotSoundResourceId` → `turret/thunder/thunder_shot.mp3` (resourceSound.json:129-130).
const SHOT_SOUND_FILE: String = "thunder_shot.mp3"
## `thunder_explosionSoundResourceId` → `turret/thunder/thunder_fire.mp3` (resourceSound.json:125-126).
## Not `thunder_exp.mp3`: thunder does not follow smoky's naming, and no such file exists.
const EXPLOSION_SOUND_FILE: String = "thunder_fire.mp3"
## `[Embed(source="thunder.png")]` beside `ThunderModel_DECAL.as` (:6), under `weapon/thunder/` —
## 256 × 256 px, measured on disk.
const DECAL_FILE: String = "thunder/thunder.png"

## `SplashParams` (`O/buzoduhe/Luvidiki.as:17-24`), read once from the extras: `splashDamageRadius` in metres — the
## candidates' radius (`wozoj`, `:26-29`) and the falloff's outer end ...
var _splash_radius_m: float = 0.0
## ... `radiusOfMaxSplashDamage` in metres — full splash inside it ...
var _full_splash_radius_m: float = 0.0
## ... `minSplashDamagePercent` — the falloff's floor, per cent ...
var _min_splash_percent: float = 0.0
## ... the 2018 middle point, `radiusOfAvgSplashDamage` in metres and `avgSplashDamagePercent` (-1: the row has none —
## every thunder row, RSC `D/shots-data.json:252-254` — and the curve is RSC's single line) ...
var _average_splash_radius_m: float = -1.0
var _average_splash_percent: float = -1.0
## ... and `impactForce` as coefficient points — the radial push before the falloff and the weakening (`rokakop`,
## `:31-34`). The directly hit tank never takes it (`Lyfiqok.as:68`).
var _impact_force_coeff: float = 0.0
## The sphere the splash sweep asks the physics space about, built once per weapon.
var _splash_shape: SphereShape3D = null
## The query around it; only its transform changes per shot.
var _splash_query: PhysicsShapeQueryParameters3D = null


## Resolves thunder's art and its RSC splash block (`Lyfiqok.objectLoaded`, `O/buzoduhe/Lyfiqok.as:39-48`). The
## explosion sheet is cut on thunder's own grid (170 × 170, not smoky's 102 × 102), so the parent's setup is not
## called.
func _on_setup() -> void:
	_explosion_sheet = WeaponAssets.sheet(_asset_path("fire.png"), EXPLOSION_SHEET_FRAME.x,
		EXPLOSION_SHEET_FRAME.y, EXPLOSION_SHEET_FPS)
	_muzzle_texture = WeaponAssets.texture(_asset_path("shot.png"))
	_decal_texture = WeaponAssets.decal_texture(_decal_path())
	_shot_sound = WeaponAssets.sound(_sound_path("shot"))
	_impact_sound = WeaponAssets.sound(_sound_path("explosion"))
	_splash_radius_m = float(stats.extras.get(KEY_SPLASH_DAMAGE_RADIUS, 0.0))
	_full_splash_radius_m = float(stats.extras.get(KEY_RADIUS_OF_MAX_SPLASH_DAMAGE, 0.0))
	_average_splash_radius_m = float(stats.extras.get(KEY_RADIUS_OF_AVG_SPLASH_DAMAGE, -1.0))
	_average_splash_percent = float(stats.extras.get(KEY_AVG_SPLASH_DAMAGE_PERCENT, -1.0))
	_min_splash_percent = float(stats.extras.get(KEY_MIN_SPLASH_DAMAGE_PERCENT, 0.0))
	_impact_force_coeff = float(stats.extras.get(KEY_IMPACT_FORCE, 0.0))
	if _splash_radius_m <= 0.0:
		push_warning("SplashWeapon: %s m%d has no usable \"%s\"; the splash sphere is off." % [
			stats.turret_id, stats.modification, KEY_SPLASH_DAMAGE_RADIUS])
	_splash_query = sphere_query(_splash_radius_m)
	_splash_shape = _splash_query.shape as SphereShape3D


## The query the splash sweep asks the physics space with ([method victims_in_sphere]): a sphere of [param radius_m]
## on the tank layer ([constant SPLASH_COLLISION_MASK]), bodies only. Built once per weapon; only its transform changes
## per shot.
static func sphere_query(radius_m: float) -> PhysicsShapeQueryParameters3D:
	var shape: SphereShape3D = SphereShape3D.new()
	shape.radius = maxf(radius_m, 0.0)
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = SPLASH_COLLISION_MASK
	query.collide_with_bodies = true
	query.collide_with_areas = false
	return query


## One shot (`O/jihadufef/Masevyfe.as:131-164`). The reload gate has already run in [method Weapon.tick] and
## stamped the next ready time (`:137`).
func _fire_shot(now_ms: int) -> void:
	var index: int = _barrel_index()
	var origin: Vector3 = barrel_origin(index)
	var direction: Vector3 = gun_direction()

	# Step 1 — the kickback at the BARREL ORIGIN (`addWorldForceScaled(gela.hiwanu, gela.direction, −razo())`,
	# Masevyfe.as:139) and the burst (:141), before anything is resolved.
	apply_kickback(index, true)
	_play_shot_effects(index)
	shot_fired.emit(origin, direction, index)

	# Step 2 — `cetyryju(body, gela) && jyhyjip(gela, nikava)` (:142): a turret in a wall, or a winning line that
	# met nothing, is a plain `fire` (:160-163) — the reload is spent and nothing is reported.
	if not is_turret_above_ground(index):
		return
	var hit: WeaponTargetSystem.Hit = _trace(origin, direction)
	if hit == null:
		return
	# `lywo(nikava)` (:144, :63-66): the hit point itself moves 1 cm along the surface normal, before the
	# explosion (:145), the splash (:147), the push (:151) and the report (:152, :157) use it. The ray length `t`
	# is not touched (`Nypufejo.distance`), so `W(t)` and the reported distance are the ray's.
	if hit.normal.length_squared() > 0.0:
		hit.point += hit.normal.normalized() * HIT_POINT_NORMAL_OFFSET_M
	var w: float = stats.weakening(hit.distance)  # `weakening.sygyta(nikava.distance)` (:146)

	# Step 3 — the splash `fomyw.byf(turret, position, w, body, ids, distances)` (:147; Lyfiqok.as:50-90), BEFORE the
	# direct push. The directly hit body is excluded from it (Lyfiqok.as:68).
	for victim: PlayerTank in _splash_victims(hit):
		var centre: Vector3 = centre_of(victim)
		var outward: Vector3 = centre - hit.point
		var falloff: float = splash_falloff(outward.length())
		if outward.length_squared() > 0.0:
			# `tyvedyz(body.state.position, normalize(bodyPos − hitPos), w × rokakop(d))` (Lyfiqok.as:82-84): radial,
			# at the body centre, so no torque.
			apply_impulse_coeff(victim, centre, outward.normalized(), w * _impact_force_coeff * falloff)
		# The client stand-in of the spec's splash damage `R_j · W(t) · S(d_j)` (§4.5, O-W2, ASSUMPTION A-4).
		damage_dealt.emit(victim, stats.roll_damage() * w * falloff, hit.point)

	# Step 4 — the direct target (:148-152) or the crater (:154-157).
	if hit.victim != null:
		_apply_main_impact(hit.victim, hit.point, hit.direction, w)
		damage_dealt.emit(hit.victim, stats.roll_damage() * w, hit.point)
	elif _decal_texture != null:
		var parent: Node3D = _effect_parent()
		if parent != null:
			WeaponDecal.drop(parent, hit.point, hit.normal, CRATER_RADIUS_M, _decal_texture, true)

	# The explosion (`effects.zazyra(nikava.position)`, :145) at the moved point.
	_play_impact_effects(hit)
	target_hit.emit(hit.point, hit.normal, hit.victim, hit.distance)


## The direct target's push: `tank.tyvedyz(nikava.position, nikava.direction, rokakop() × w)`
## (`O/jihadufef/Masevyfe.as:151`) — [member WeaponStats.impact_coeff] scaled by the weakening [param w] of the ray
## length, along the winning ray [param ray_direction], at the (moved) hit [param point], torque and all. Nothing
## radial: the splash skips the directly hit body (`O/buzoduhe/Lyfiqok.as:68`).
func _apply_main_impact(victim: PlayerTank, point: Vector3, ray_direction: Vector3, w: float) -> void:
	apply_impulse_coeff(victim, point, ray_direction, stats.impact_coeff * w)


## The splash falloff `S(d)` — `Luvidiki.bemum` (`O/buzoduhe/Luvidiki.as:36-50`; spec §1.7), [param distance_m]
## from the (moved) hit point to a body centre, with `r0` = `radiusOfMaxSplashDamage`, `R` = `splashDamageRadius`,
## `p` = `minSplashDamagePercent`:
##   1                                         if `d < r0`;
##   `0.01·(p + (R − d)(100 − p)/(R − r0))`    for `r0 ≤ d ≤ R`.
## With RSC's 0 / 12 m / 25 %: 1.0 at the hit, 0.625 at 6 m, 0.25 at 12 m. Beyond `R` there is no splash at all —
## the candidates are cut at `d ≤ R` (`Lyfiqok.as:62,73`) — so this returns 0 there; RSC's own `0.1·p` for that
## unreachable branch (`Luvidiki.as:45-48`) is a typo the spec does not port (§8.3). A degenerate `R ≤ r0` keeps
## the full splash up to `R`.
func splash_falloff(distance_m: float) -> float:
	return splash_curve(distance_m, _full_splash_radius_m, _splash_radius_m, _min_splash_percent,
		_average_splash_radius_m, _average_splash_percent)


## [method splash_falloff] on explicit `SplashParams`: `r0` = [param full_radius_m], `R` = [param radius_m], `p` =
## [param min_percent]. The 2018 balance's middle point (Update 518, docs/BALANCE_2018.md; the server's
## `TurretSplash.Falloff`) is [param average_radius_m] / [param average_percent], given by the striker only (thunder's RSC
## rows have none, `D/shots-data.json:252-254`): with both given (the radius strictly between `r0` and `R`) the curve is two
## straight lines, 100 % at `r0` to the average at its radius, then on to `p` % at `R`.
static func splash_curve(distance_m: float, full_radius_m: float, radius_m: float, min_percent: float,
		average_radius_m: float = -1.0, average_percent: float = -1.0) -> float:
	if distance_m < full_radius_m:
		return 1.0
	if distance_m > radius_m:
		return 0.0
	var span: float = radius_m - full_radius_m
	if span <= 0.0:
		return 1.0
	if average_radius_m > full_radius_m and average_radius_m < radius_m and average_percent >= 0.0:
		if distance_m <= average_radius_m:
			return 0.01 * (100.0 - (100.0 - average_percent) * (distance_m - full_radius_m) / (average_radius_m - full_radius_m))
		return 0.01 * (min_percent + (radius_m - distance_m) * (average_percent - min_percent) / (radius_m - average_radius_m))
	return 0.01 * (min_percent + (radius_m - distance_m) * (100.0 - min_percent) / span)


## The splash candidates of `Lyfiqok.byf` (`O/buzoduhe/Lyfiqok.as:62-86`) around the (moved) hit point:
##   * every tank body whose state is ACTIVE (`tank.state == ClientTankState.neqahi`, `:68`) — here a tank that is
##     alive and not a phantom ([method PlayerTank.is_alive], [method PlayerTank.is_spawn_protected]); the sphere asks
##     for the chassis of an active tank only (layer 2, [constant PlayerTank.ACTIVE_TANK_LAYER]: a phantom's and a
##     standing wreck's chassis are on layer 0 — the wreck stays a weapon target through its hit volume, layer 4, which
##     the splash does not walk);
##   * that is not the body the ray struck (`body != hitBody`, `:68`) — the SHOOTER is not excluded (it is one of
##     the detector's tank bodies like every other);
##   * whose body CENTRE is within `splashDamageRadius` (`d² ≤ R²`, `:62,70-73`) — the overlap of its shapes alone
##     is not enough;
##   * that the point can see ([method has_line_of_sight], `qoz`, `:75`).
## The detector's tank list is asked of the physics space as a sphere query of radius `R` on the tank layer, which
## returns a superset of the centres inside `R`.
func _splash_victims(hit: WeaponTargetSystem.Hit) -> Array[PlayerTank]:
	var victims: Array[PlayerTank] = []
	if _tank == null or not _tank.is_inside_tree() or _splash_query == null or _splash_radius_m <= 0.0:
		return victims
	return victims_in_sphere(_tank.get_world_3d().direct_space_state, _splash_query, hit.point, _splash_radius_m,
		hit.victim)


## The sweep of [method _splash_victims] on explicit arguments — [param query] a [method sphere_query] of
## [param radius_m], [param point] the (moved) explosion point, [param direct_victim] the body the shot struck (null for
## the map), which the splash skips (`body != hitBody`, `O/buzoduhe/Lyfiqok.as:68`).
static func victims_in_sphere(space: PhysicsDirectSpaceState3D, query: PhysicsShapeQueryParameters3D, point: Vector3,
		radius_m: float, direct_victim: PlayerTank) -> Array[PlayerTank]:
	var victims: Array[PlayerTank] = []
	if space == null or query == null or radius_m <= 0.0:
		return victims
	query.transform = Transform3D(Basis.IDENTITY, point)
	var radius_sqr: float = radius_m * radius_m
	for result: Dictionary in space.intersect_shape(query, MAX_SPLASH_CANDIDATES):
		var victim: PlayerTank = PlayerTank.tank_of(result.get("collider"))
		if victim == null or victim == direct_victim or victims.has(victim):
			continue
		if not victim.is_alive() or victim.is_spawn_protected():
			continue
		var centre: Vector3 = centre_of(victim)
		if centre.distance_squared_to(point) > radius_sqr:
			continue
		if has_line_of_sight(space, victim, centre, point):
			victims.append(victim)
	return victims


## `Lyfiqok.qoz` / `qoru` (`O/buzoduhe/Lyfiqok.as:92-107`), ported point for point. Three test points on the
## victim's own forward axis — `0`, `−offset`, `+offset` in that order (`:96`), `offset = 0.75 × half the hull
## length` (`:95`), along the body's local +Y there, which is local −Z here (player_tank.gd:14-16) — each joined
## to the (already moved) hit point by the exact segment `testPoint − hitPos` (`raycastStatic(hitPos, vector,
## STATIC, maxTime 1)`, `:104-106`). Static geometry only. The splash is blocked only when ALL THREE segments are
## (`qoz` is `qoru(0) && qoru(−o) && qoru(+o)`, and `byf` skips the tank when it is true, `:75`): one clear line
## is enough.
##
## Back faces count (`hit_back_faces`): RSC's collision triangles are two-sided, the rule
## [method Weapon.is_turret_above_ground] and [WeaponProjectile] follow too. [param point] is that hit point,
## [param centre] the victim's [method centre_of]. Static, like [method victims_in_sphere], which calls it.
static func has_line_of_sight(space: PhysicsDirectSpaceState3D, victim: PlayerTank, centre: Vector3,
		point: Vector3) -> bool:
	var half_length_m: float = victim.get_hull_size().z * 0.5
	var offset_m: float = LOS_TEST_POINT_FACTOR * half_length_m
	var forward: Vector3 = -victim.global_basis.z.normalized()
	for along: float in [0.0, -offset_m, offset_m]:
		var test_point: Vector3 = centre + forward * along
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(point, test_point)
		query.collision_mask = LOS_COLLISION_MASK
		query.hit_back_faces = true
		if space.intersect_ray(query).is_empty():
			return true
	return false


## The victim's centre in world metres — `tank.qiniwu().state.position` (`O/buzoduhe/Lyfiqok.as:70,84`), the body's
## own centre. It is measured from the same point [method PlayerTank.apply_weapon_hit] takes its lever arm from,
## so a push applied here carries no torque, as RSC's push at `state.position` does. Static: [method victims_in_sphere]
## measures the candidates with it, and it is the point a splash victim's reported distance is measured to.
static func centre_of(victim: PlayerTank) -> Vector3:
	return victim.global_transform * victim.center_of_mass


## The muzzle burst, the muzzle light and the gun report. No [MuzzleFlash] quad: thunder's flash is
## [ThunderBurst] (ThunderSFXModel.as:71-72), and its report plays **at the muzzle** at 0.7
## (:73-76), not at the turret origin at 1.0 as smoky's does.
func _play_shot_effects(index: int) -> void:
	var parent: Node3D = _effect_parent()
	var local_muzzle: Vector3 = _tank.get_muzzle_local(index)
	if _muzzle_texture != null:
		# Under the TURRET, like the smoky flash: the burst re-reads the turret's matrix every frame
		# (ThunderShotEffect.as:96-97) and must not outlive it.
		ThunderBurst.play(_turret, local_muzzle, _muzzle_texture)
	var muzzle_light: Dictionary = WeaponLights.animation(_light_id("muzzle"))
	if not muzzle_light.is_empty() and parent != null:
		# `createShotLightEffects` (ThunderSFXModel.as:79-86) on a MuzzlePositionProvider — never
		# called by the original, called here on 00_PORT_SPEC §6.2 item 10.
		WeaponLight.play(parent, muzzle_light, muzzle_transform(index).origin, _turret, local_muzzle)
	if _shot_sound != null and parent != null:
		WeaponAudio.play_3d(parent, _shot_sound, muzzle_transform(index).origin, THUNDER_SOUND_VOLUME, 0)


## The 7.5 m explosion sprite, its light 1.10 m toward the camera and the undelayed impact report,
## at the point the shot resolved onto (ThunderSFXModel.as:87-108).
func _play_impact_effects(hit: WeaponTargetSystem.Hit) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	if _explosion_sheet != null:
		# blendMode "normal": the explosion passes no blend (ThunderSFXModel.as:96), so
		# AnimatedSpriteEffectNew.as:28's default holds (docs/WEAPONS_SPEC.md §4.3). Only the burst at the
		# muzzle is SCREEN.
		BillboardSheet.play(parent, _explosion_sheet, hit.point, EXPLOSION_SPRITE_SIZE_M,
			EXPLOSION_CAMERA_OFFSET_M, false)
	var explosion_light: Dictionary = WeaponLights.animation(_light_id("explosion"))
	if not explosion_light.is_empty():
		# `createExplosionLightEffect` (ThunderSFXModel.as:101-108) — 00_PORT_SPEC §6.2 item 10.
		WeaponLight.play(parent, explosion_light,
			_toward_camera(hit.point, EXPLOSION_LIGHT_CAMERA_OFFSET_M), null, Vector3.ZERO)
	if _impact_sound != null:
		WeaponAudio.play_3d(parent, _impact_sound, hit.point, THUNDER_SOUND_VOLUME, EXPLOSION_SOUND_DELAY_MS)


# --- The small overridable bits ----------------------------------------------------------------


## `turret/thunder/thunder_shot.mp3` and `turret/thunder/thunder_fire.mp3`, one level above the
## modification folders (manifests/resourceSound.json:125-130).
func _sound_path(event: String) -> String:
	var file_name: String = SHOT_SOUND_FILE if event == "shot" else EXPLOSION_SOUND_FILE
	return "turret/%s/%s" % [stats.asset_id, file_name]


## `thunder/thunder.png` under the decal folder (ThunderModel_DECAL.as:6).
func _decal_path() -> String:
	return DECAL_FILE


# --- Read by the weapon check ------------------------------------------------------------------


## The splash radius in metres — RSC `splashDamageRadius` (12 m): a tank whose body centre is this close to the
## explosion is a splash candidate (`O/buzoduhe/Lyfiqok.as:62,70-73`). The bots size their blast margins with it
## (client/game/server_sim/bot_weapon_bridge.gd, bot_world.gd).
func splash_radius_m() -> float:
	return _splash_radius_m


## RSC `radiusOfMaxSplashDamage` in metres (0): the full-splash radius of [method splash_falloff].
func full_splash_radius_m() -> float:
	return _full_splash_radius_m


## RSC `minSplashDamagePercent` (25): the floor of [method splash_falloff] at [method splash_radius_m], per cent.
func min_splash_percent() -> float:
	return _min_splash_percent


## RSC `special_entity.impactForce` as coefficient points: the radial splash push before the falloff and the
## weakening, in units of [method Weapon.impulse_per_coeff] (`O/buzoduhe/Lyfiqok.as:45,84`).
func impact_force_coeff() -> float:
	return _impact_force_coeff


## The explosion sheet this weapon plays, or null when the data folder is not on this machine.
func explosion_sheet() -> WeaponAssets.Sheet:
	return _explosion_sheet


# --- The muzzle burst ----------------------------------------------------------------------------


## `sfx/shoot/thunder/ThunderShotEffect` (`:21-191`) and its file-private `Trail` (`:202-245`): three
## camera-facing billboards of `shot.png` and three flat amber triangles that shoot out of the barrel
## for exactly 50 ms and are gone. Every frame the effect re-reads the turret's matrix for the muzzle
## point and the gun axis (`:96-100`), so it follows a turning turret; then the sprites slide down
## the gun axis at their three speeds (`:105-107`, `:111-113`) and the rays at theirs
## (`:102-104`, `:108-110`), each ray rolled by its own random angle about the gun (`:77-79`) and
## offset sideways in that rolled frame (`:185-187`).
##
## `BlendMode.SCREEN` on all six (`:152`, `:216`): the reference's transparent pass draws every blend but
## "normal" as (sourceAlpha, one), so SCREEN is ADD there (Camera3D.as:790-796 of the decompiled
## Alternativa3D711.swc; [EffectMaterial]) and it is ADD here, through the effect composite. The sprite material is built from the
## whole 75 × 75 `shot.png` (`ThunderSFXModel.as:58`); its `MIPMAP_RESOLUTION = 2` (`:36`) has no
## equivalent, because [WeaponAssets] builds every weapon texture without mipmaps.
##
## Lifecycle copies [MuzzleFlash]: a static factory, physics interpolation off because the motion is
## per rendered frame, everything in [method _process], `queue_free()` on itself. The counter is
## tested BEFORE it is advanced (`:92-95`, `:114`), so the burst is still drawn on the frame its
## time runs out and dies on the next one. No object pool.
class ThunderBurst extends Node3D:
	## `timeToLive = 50` milliseconds (ThunderShotEffect.as:70).
	const LIFE_MS: float = 50.0
	## Three sprites and three rays (ThunderShotEffect.as:41-46).
	const ELEMENT_COUNT: int = 3
	## `speed1 = 500`, `speed2 = 1000`, `speed3 = 1500` cm/s (ThunderShotEffect.as:24-26): how fast
	## each sprite slides down the gun axis, in m/s.
	const SPRITE_SPEEDS_M_S: Array[float] = [5.0, 10.0, 15.0]
	## `distance1 = 40`, `distance2 = 75`, `distance3 = 80` cm (ThunderShotEffect.as:71-73): where
	## each sprite starts in front of the muzzle, metres. Over the 50 ms they reach 0.65 / 1.25 / 1.55.
	const SPRITE_START_M: Array[float] = [0.40, 0.75, 0.80]
	## `createSprite(120)`, `(99.75)`, `(79.5)` (ThunderShotEffect.as:141-143): the sprites' sides,
	## metres — `Sprite3D(size, size)` is square (:150).
	const SPRITE_SIZES_M: Array[float] = [1.20, 0.9975, 0.795]
	## `raySpeed1 = 1500`, `raySpeed2 = 2500`, `raySpeed3 = 1300` cm/s (ThunderShotEffect.as:27-29):
	## how fast each ray's base slides down the gun axis, in m/s, from `rayDistance = 0` (:74-76).
	const RAY_SPEEDS_M_S: Array[float] = [15.0, 25.0, 13.0]
	## `new Trail(0.8, …)`, `(0.75, …)`, `(0.82, …)` (ThunderShotEffect.as:144-146): the scale each
	## ray's length is built with.
	const RAY_SCALES: Array[float] = [0.8, 0.75, 0.82]
	## `setRayMatrix(…, dx, dz)` with `(0, 10)`, `(−7, 0)`, `(7, 0)` cm (ThunderShotEffect.as:108-110):
	## each ray's sideways offset in its own rolled frame — `x` along the frame's X (:185 `dx ×
	## trailMatrix.a`), `y` along its Z (`dz × trailMatrix.c`) — in metres.
	const RAY_OFFSETS_M: Array[Vector2] = [Vector2(0.0, 0.10), Vector2(-0.07, 0.0), Vector2(0.07, 0.0)]
	## `w = 4` cm (ThunderShotEffect.as:207): the triangle's base runs from −w to +w, so it is 8 cm
	## wide at the muzzle end.
	const RAY_HALF_WIDTH_M: float = 0.04
	## `h = 240 × scale` cm (ThunderShotEffect.as:208): the triangle's apex, before the scale —
	## 1.92 / 1.80 / 1.968 m for the three rays.
	const RAY_BASE_LENGTH_M: float = 2.40
	## `new FillMaterial(4294753806)` (ThunderShotEffect.as:34) — `0xFFFCBE0E`, an opaque amber:
	## RGB (252, 190, 14). Kept as the 24-bit value the file encodes.
	const RAY_COLOR_RGB: int = 0xFCBE0E
	## `alpha = 0.3` on the Trail mesh (ThunderShotEffect.as:217).
	const RAY_ALPHA: float = 0.3
	## `if (dir.y < -0.99999 || dir.y > 0.99999)` (ThunderShotEffect.as:164): when the gun axis is
	## parallel to the frame's own +Y there is no rotation to build, and the frame is a flat turn
	## about Z instead (:166-169).
	const PARALLEL_LIMIT: float = 0.99999

	## One triangle mesh per ray scale, shared by every burst — the original's `Trail` geometry is
	## built once per effect instance too, but its instances are pooled (:58-62).
	static var _ray_meshes: Array[ArrayMesh] = [null, null, null]
	## The amber fill, shared: `rayMaterial` is a `static var` in the source as well (:34).
	static var _ray_material: ShaderMaterial = null
	## The rays' flat-fill shader, compiled once.
	static var _ray_shader: Shader = null
	## One quad per sprite size, shared by every burst.
	static var _sprite_meshes: Array[QuadMesh] = [null, null, null]

	## The turret the burst re-reads every frame (ThunderShotEffect.as:65, :96).
	var _turret: Node3D = null
	## `localMuzzlePoint` (:66), in turret-local metres.
	var _local_muzzle: Vector3 = Vector3.ZERO
	## `timeToLive` (:56), fractional because Godot counts a frame in seconds.
	var _remaining_ms: float = LIFE_MS
	## `distance1..3` (:47-49) — how far down the gun axis each sprite sits, metres.
	var _sprite_distances: PackedFloat64Array = PackedFloat64Array()
	## `rayDistance1..3` (:50-52) — how far down the gun axis each ray's base sits, metres.
	var _ray_distances: PackedFloat64Array = PackedFloat64Array()
	## `angle1..3` (:53-55): each ray's roll about the gun axis, radians, random per burst (:77-79).
	var _ray_rolls: PackedFloat64Array = PackedFloat64Array()
	## `sprite.rotation = 2π × random()` (:151): each sprite's roll about the view axis, radians.
	var _sprite_rolls: PackedFloat64Array = PackedFloat64Array()
	## `sprite1..3` (:41-43), in order.
	var _sprites: Array[MeshInstance3D] = []
	## `ray1..3` (:44-46), in order.
	var _rays: Array[MeshInstance3D] = []


	## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one burst through
	## [method play] on a turret stand-in ([method EffectMaterial.warm_anchor]) — the additive sprite pipeline
	## on the sprite quads and the fill shader's on the ray triangles — on the blank texture. The burst lives
	## its own 50 ms at least through the drawn frame; the anchor is what is returned and the caller frees it.
	## Nothing when [param field] is not in the tree.
	static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
		var nodes: Array[Node] = []
		if field == null or camera == null or not field.is_inside_tree():
			return nodes
		var anchor: Node3D = EffectMaterial.warm_anchor(field, camera)
		var burst: ThunderBurst = play(anchor, Vector3.ZERO, EffectMaterial.blank_texture())
		if burst == null:
			anchor.free()
			return nodes
		nodes.append(anchor)
		return nodes


	## Fires the burst on [param turret] at [param local_muzzle] (turret-local metres) with
	## [param texture] on the three sprites — `init(turret, muzzleLocalPoint, material)`
	## (ThunderShotEffect.as:63-80) — and returns the node, or null when there is nothing to draw it
	## on. Placed once here, so the first drawn frame is already at the muzzle.
	static func play(turret: Node3D, local_muzzle: Vector3, texture: Texture2D) -> ThunderBurst:
		if turret == null or texture == null:
			return null
		var burst: ThunderBurst = ThunderBurst.new()
		burst.name = "ThunderBurst"
		burst._turret = turret
		burst._local_muzzle = local_muzzle
		burst._remaining_ms = LIFE_MS
		# Driven per rendered frame, so it must not also be interpolated between physics ticks; the
		# children inherit the setting.
		burst.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		var sprite_material: ShaderMaterial = _build_sprite_material(texture)
		for index: int in ELEMENT_COUNT:
			burst._sprite_distances.append(SPRITE_START_M[index])
			burst._ray_distances.append(0.0)
			burst._ray_rolls.append(randf() * TAU)
			burst._sprite_rolls.append(randf() * TAU)
			var sprite: MeshInstance3D = MeshInstance3D.new()
			sprite.name = "Sprite%d" % (index + 1)
			sprite.mesh = _sprite_mesh(index)
			sprite.material_override = sprite_material
			_dress(sprite)
			burst.add_child(sprite)
			burst._sprites.append(sprite)
			var ray: MeshInstance3D = MeshInstance3D.new()
			ray.name = "Ray%d" % (index + 1)
			ray.mesh = _ray_mesh(index)
			ray.material_override = _fill_material()
			_dress(ray)
			burst.add_child(ray)
			burst._rays.append(ray)
		# Under the turret and not under the WeaponField, for the reason MuzzleFlash gives: a burst
		# that outlived its turret by a frame would hang in the air where the tank was.
		turret.add_child(burst)
		burst._advance(0.0)
		return burst


	## How much of the burst is left, milliseconds. Reaches 0 on the frame after the last one drawn.
	func remaining_ms() -> int:
		return maxi(int(roundf(_remaining_ms)), 0)


	func _process(delta: float) -> void:
		if not is_instance_valid(_turret) or not _turret.is_inside_tree():
			queue_free()
			return
		# `if (timeToLive < 0) return false` BEFORE the decrement (ThunderShotEffect.as:92-95, :114):
		# drawn on the frame the time runs out, gone on the next.
		if _remaining_ms < 0.0:
			queue_free()
			return
		_advance(delta)
		_remaining_ms -= delta * 1000.0


	## One `play(millis, camera)` (ThunderShotEffect.as:90-116) with [param dt] seconds: the turret's
	## frame, the ray distances advanced, the sprites placed at their CURRENT distances, the rays
	## placed, then the sprite distances advanced — that order is the source's, and it is why the
	## sprites are seen at 0.40 / 0.75 / 0.80 m on their first frame while the rays already moved.
	func _advance(dt: float) -> void:
		if not is_inside_tree() or not is_instance_valid(_turret) or not _turret.is_inside_tree():
			return
		var turret_transform: Transform3D = _turret.global_transform
		# `turretMatrix.transformVector(localMuzzlePoint, basePoint)` (:96-97), and the gun axis is
		# the matrix's axis 1 (:98-100) — turret +Y over there, −Z here (tanki_space.gd:16-17).
		var base_point: Vector3 = turret_transform * _local_muzzle
		var gun: Vector3 = -turret_transform.basis.z.normalized()
		for index: int in ELEMENT_COUNT:
			_ray_distances[index] += dt * RAY_SPEEDS_M_S[index]
		var camera: Camera3D = get_viewport().get_camera_3d()
		for index: int in ELEMENT_COUNT:
			_place_sprite(index, base_point + gun * _sprite_distances[index], camera)
		for index: int in ELEMENT_COUNT:
			_place_ray(index, base_point, gun)
		for index: int in ELEMENT_COUNT:
			_sprite_distances[index] += dt * SPRITE_SPEEDS_M_S[index]


	## `setSpritePosition` (ThunderShotEffect.as:155-160) plus what `Sprite3D` does on its own: a
	## screen-aligned quad — the camera's basis, as [BillboardSheet] does — rolled about the view axis
	## by the sprite's own `rotation` (:151). With no camera (a headless tool) only the point is set.
	func _place_sprite(index: int, point: Vector3, camera: Camera3D) -> void:
		var sprite: MeshInstance3D = _sprites[index]
		if camera == null:
			sprite.global_position = point
			return
		sprite.global_transform = Transform3D(
			camera.global_basis * Basis(Vector3.BACK, _sprite_rolls[index]), point)


	## `setRayMatrix` (ThunderShotEffect.as:161-188): the frame is a roll about the trail's own +Y by
	## the ray's angle (:163) followed by the rotation that carries +Y onto the gun axis (:164-180),
	## and the position is the base point moved down the gun by the ray's distance, then sideways by
	## `dx` along the frame's X and `dz` along its Z (:185-187).
	func _place_ray(index: int, base_point: Vector3, gun: Vector3) -> void:
		var frame_basis: Basis = _gun_frame(gun) * Basis(Vector3.UP, _ray_rolls[index])
		var lateral: Vector2 = RAY_OFFSETS_M[index]
		var point: Vector3 = base_point + gun * _ray_distances[index] \
			+ frame_basis.x * lateral.x + frame_basis.z * lateral.y
		_rays[index].global_transform = Transform3D(frame_basis, point)


	## The rotation that carries local +Y onto [param gun] (ThunderShotEffect.as:164-179): about
	## `axis = (dir.z, 0, −dir.x)` — which is `Y × dir` — by `acos(dir.y)`, the smallest such turn;
	## or, with the gun parallel to Y, a flat turn about Z of 0 or π (:166-169).
	static func _gun_frame(gun: Vector3) -> Basis:
		if absf(gun.y) > PARALLEL_LIMIT:
			return Basis(Vector3.BACK, PI if gun.y < 0.0 else 0.0)
		var axis: Vector3 = Vector3(gun.z, 0.0, -gun.x).normalized()
		return Basis(axis, acos(clampf(gun.y, -1.0, 1.0)))


	## `useShadowMap = false` / `useLight = false` on every effect object (SFXUtils.as:82-85), the
	## weapon visual layer every effect of this port carries, and no GI for something that lives 50 ms.
	static func _dress(instance: MeshInstance3D) -> void:
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		instance.layers = GraphicsSettings.WEAPON_VISUAL_LAYER


	## The [param index]th sprite's quad — `Sprite3D(size, size)` (ThunderShotEffect.as:150) — built
	## on first use and shared.
	static func _sprite_mesh(index: int) -> QuadMesh:
		if _sprite_meshes[index] == null:
			var quad: QuadMesh = QuadMesh.new()
			quad.size = Vector2(SPRITE_SIZES_M[index], SPRITE_SIZES_M[index])
			_sprite_meshes[index] = quad
		return _sprite_meshes[index]


	## The [param index]th ray's triangle — `Trail(scale, material)` (ThunderShotEffect.as:205-218):
	## `a(−w, 0, 0)`, `b(w, 0, 0)`, `c(0, h, 0)` with UVs `(0,0)`, `(0,1)`, `(1,0.5)` (:209-211), and
	## both windings so the plane has two faces (:212-213). Built on first use and shared.
	static func _ray_mesh(index: int) -> ArrayMesh:
		if _ray_meshes[index] != null:
			return _ray_meshes[index]
		var length_m: float = RAY_BASE_LENGTH_M * RAY_SCALES[index]
		var vertices: PackedVector3Array = PackedVector3Array([
			Vector3(-RAY_HALF_WIDTH_M, 0.0, 0.0),  # a — left, at the muzzle end
			Vector3(RAY_HALF_WIDTH_M, 0.0, 0.0),   # b — right, at the muzzle end
			Vector3(0.0, length_m, 0.0),           # c — the apex, down the gun
		])
		var uvs: PackedVector2Array = PackedVector2Array([
			Vector2(0.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, 0.5),
		])
		var indices: PackedInt32Array = PackedInt32Array([0, 1, 2, 2, 1, 0])
		var surface: Array = []
		surface.resize(Mesh.ARRAY_MAX)
		surface[Mesh.ARRAY_VERTEX] = vertices
		surface[Mesh.ARRAY_TEX_UV] = uvs
		surface[Mesh.ARRAY_INDEX] = indices
		var triangle: ArrayMesh = ArrayMesh.new()
		triangle.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
		_ray_meshes[index] = triangle
		return triangle


	## The sprites' material: [BillboardSheet]'s effect shader over the whole `shot.png` (frame rect 0..1, no
	## recolour, no proximity fade — the sprites set no `softAttenuation`), unshaded (`useLight = false` on every effect
	## plane, SFXUtils.as:82-85), depth write off and cull disabled as every effect plane is (docs/WEAPONS_SPEC.md §4.3),
	## additive for the source's SCREEN (see the class comment), linear filtering with no mipmaps because [WeaponAssets]
	## builds none. One material serves all three sprites, as `data.shotMaterial` does (ThunderShotEffect.as:67-69).
	static func _build_sprite_material(texture: Texture2D) -> ShaderMaterial:
		var material: ShaderMaterial = BillboardSheet._build_material(texture, true, Color(0.0, 0.0, 0.0, 0.0))
		material.set_shader_parameter(&"fade_distance", 0.0)
		return material


	## The rays' material — `FillMaterial(0xFFFCBE0E)` at `alpha = 0.3` with `BlendMode.SCREEN`
	## (ThunderShotEffect.as:34, :216-217): a flat colour, no texture, additive (SCREEN, as above), both faces drawn,
	## through the effect composite. Built on first use and shared, as the source's static `rayMaterial` is.
	static func _fill_material() -> ShaderMaterial:
		if _ray_material != null:
			return _ray_material
		if _ray_shader == null:
			_ray_shader = EffectMaterial.make_shader("""
// The fill colour as the reference wrote it (raw display value) and its alpha.
uniform vec4 fill = vec4(1.0);

void fragment() {
	vec4 fx = fx_composite(fill.rgb, fill.a, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
""")
		var material: ShaderMaterial = ShaderMaterial.new()
		material.shader = _ray_shader
		EffectMaterial.configure(material, true)
		var fill: Color = Color.hex((RAY_COLOR_RGB << 8) | 0xFF)
		material.set_shader_parameter(&"fill", Vector4(fill.r, fill.g, fill.b, RAY_ALPHA))
		_ray_material = material
		return material
