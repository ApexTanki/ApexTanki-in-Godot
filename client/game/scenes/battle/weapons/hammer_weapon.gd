class_name HammerWeapon
extends Weapon
## The hammer as the TLVK Reload client has it (`weapon/shotgun/ShotgunWeapon.as`, `ShotgunRicochetTargetingSystem.as`,
## `PelletDirectionCalculator.as`, `sfx/ShotgunEffects.as`, `sfx/ShotgunShotEffect.as`; docs/WEAPONS_SPEC.md §6.9) — a
## shotgun, not the single shell the TankiVerse `snowman` was (assumption A-1, now overruled by the owner's request of
## 2026-10-19). One round is twenty pellets, each a ray, each allowed ONE ricochet off the map:
##
##   1. the reload bookkeeping, before anything resolves (`shoot`, `:79-97`): the clip is three rounds; the bar reads `rounds / 3`
##      and, while the drum reloads, `1 − remaining / wait` ([method get_indicator]). **The gun waits for its reload report**
##      (owner's instruction of 2026-10-19, the rule of docs/WEAPONS_SPEC.md §6.4 again): the report — the shooter's own client
##      only — starts with the shot and the next round leaves when it ends, so a round inside the clip waits the quick
##      report's 1.288 s and the round after the third waits the full-reload report's 6.068 s, on every modification, the
##      bar, the HUD's cycle and the sound all the one length ([method round_wait_ms], [method full_reload_wait_ms]). The
##      reference's 800 ms / 2.5 s timers (`ShotgunWeapon.as:55,63`) are the waits of a build that does not wait for its sounds;
##      here they matter only on a machine with no sound data ([constant ROUND_FALLBACK_MS], [constant DRUM_FALLBACK_MS]);
##   2. the recoil at the barrel origin along −gun (`:99`, coefficient 2.0);
##   3. the aim (`ShotgunRicochetTargetingSystem`): when the turret is above ground, a fan of rays from the row's downward to its
##      upward auto-aim angle (14° and 11°) about the gun's elevation axis, each followed through at most one mirror off the map and scored by what tank it
##      reaches (the shooter's own tank counts as nothing); the direction whose neighbourhood — the vertical cone's worth of
##      rays about it — scores best, if that direction itself scored, is the axis the pellets fan about; else the gun's;
##   4. twenty pellets, each `(cos a · r · tan(0.349/2), sin a · r · tan(0.175/2))` off that axis, `a` and `r` uniform
##      (`PelletDirectionCalculator`) — a disc thickest at its centre, wider than it is tall — each cast from the barrel
##      origin to the weapon's reach: a tank takes it; the map mirrors it (`d − 2(d·n)n`) and the mirrored ray, 50 m long
##      and blind to nobody (it can strike the SHOOTER's own tank), takes it or leaves a mark where it lands (`:530-689`);
##   5. every tank struck by `n` pellets is reported once with `n` ([method last_hit_pellets]): the server rolls the row's
##      damage for a whole volley and gives the victim `n / 20` of it, and `n / 20` of the row's impulse (docs/PROTOCOL.md).
##
## What it keeps from this build, and not from the reference: reload and kickback are the reference's, but the damage, the
## impulse, the reach (`shot_range`) and the distance falloff are the row's, because the server's rows are the garage's and
## the balance's (docs/WEAPONS_SPEC.md §3); the aim's team rule is the build's (a team-mate scores 0, G1) where the reference
## has none; a ricochet that lands past the reach still draws its streak but deals nothing, so the server's reach check never
## drops a whole victim for one far pellet.
##
## Presentation is [HammerShotEffect]'s, drawn from the pack's own art as it is: every modification wears the `standard` skin's
## colours (owner's instruction of 2026-10-19 — no recolour, none per modification; this replaces the ice blue / green / amber /
## red ladder of docs/WEAPONS_SPEC.md §6.4).

## `pelletCount` (`ShotgunWeapon.as:57`).
const PELLET_COUNT: int = 20
## `coneHorizontalAngle` / `coneVerticalAngle` (`:49-50`), radians: the full width and height of the pellet cone.
const CONE_HORIZONTAL_RAD: float = 0.349
const CONE_VERTICAL_RAD: float = 0.175
## `magazineSize` (`:56`): three rounds.
const MAGAZINE_SIZE: int = 3
## The reference's round timer (`reloadTime` 800 ms, `:63`) and the wiki's clip reload of M0 (6 s, `clip_reload_time_sec`,
## server/tools/balance/balance_2018/balance_2018_pre_oct16.json; the reference's own `magazineReloadTime` is 2.5 s) — the wait of a
## round and of the drum when there is no report to wait for (a machine with no sound data).
const ROUND_FALLBACK_MS: int = 800
const DRUM_FALLBACK_MS: int = 6000
## `recoilForce` 2 × 5 000 000 (`:62`): 2.0 coefficient points, at the barrel origin.
const RECOIL_COEFF: float = 2.0
## `upwardAutoAim` / `downwardAutoAim` (`:64`, `:54`), radians — the reference's, used only for a row that carries none. The row's own are
## used (11° up, 14° down, `autoAimingAngleUp` / `Down`, the wiki's hammer page): the reference's two are the same two numbers the
## other way round.
const AIM_UP_RAD: float = 0.244
const AIM_DOWN_RAD: float = 0.192
## `VerticalAutoAiming`: the rays per radian are one tank's `MIN_TANK_SIZE` (90 cm) seen from the full-damage distance,
## capped at `MAXIMUM_RAYS_PER_RADIAN`.
const MIN_TANK_SIZE_M: float = 0.9
const MAX_RAYS_PER_RADIAN: float = 458.3662361046586
## `MAX_RICOCHET_COUNT` of the aim (`ShotgunRicochetTargetingSystem.as:16`) and of a pellet (`processRicochet`: one).
const MAX_RICOCHETS: int = 1
## `currOrigin = hit + 0.5 cm × normal` after the aim's mirror (`:154`) and `0.1 cm` along the mirrored pellet (`:650`).
const AIM_RICOCHET_OFFSET_M: float = 0.005
const PELLET_RICOCHET_OFFSET_M: float = 0.001
## A mirrored pellet's ray: 5000 cm (`:651`).
const RICOCHET_RAY_M: float = 50.0
## The mark a ricochet leaves where it lands (`DECAL_RADIUS` 16 cm, `:34`), metres, and how many one volley may leave: the
## battle keeps ten marks (`WeaponDecal.MAX_TEMPORARY_DECALS`), so twenty would only push every other weapon's off.
const MARK_RADIUS_M: float = 0.16
const MAX_MARKS_PER_VOLLEY: int = 10
## How many of the volley's sparkle lights are made (the reference makes one per landed pellet — up to twenty omni
## lights 800 ms long): a presentation budget.
const MAX_SPARKLE_LIGHTS: int = 8
## Used when the row has no reach (a malformed row): `ShotgunWeapon`'s own `rangeOfMinDamage` 6000 cm.
const DEFAULT_REACH_M: float = 60.0
## A wire direction shorter than this (squared, of a unit vector) cannot be normalised; the replay keeps its own aim.
const MIN_WIRE_DIRECTION_SQUARED: float = 0.00000001
## The one skin every modification draws — the pack's `standard` (`ShotgunSFX.createSFXData` reads one skin's resources) — and
## the colour of its lights (`hammer_default_shot` / `hammer_default_sparkle` of `lights.json`, 0xFABA00).
const SKIN: String = "standard"
const SKIN_LIGHT_COLOR: Color = Color(0.980392, 0.729412, 0.0)
## `snowman/shot.mp3`, `reload.mp3`, `fullreload.mp3` — byte for byte the pack's `sound_hammer_shot`, `…_shot_reload` and
## `…_clip_reload` — are read from the TankiVerse folder that already holds them.
const SHOT_SOUND: String = "turret/snowman/shot.mp3"
const RELOAD_SOUND: String = "turret/snowman/reload.mp3"
const FULL_RELOAD_SOUND: String = "turret/snowman/fullreload.mp3"

## What one resolved volley hands the presentation and the reports. Also kept as the last volley for the dev checks.
class Resolved extends RefCounted:
	## The axis the pellets fanned about (the aim's winner, or the gun's) and the gun's own.
	var axis: Vector3 = Vector3.FORWARD
	var gun: Vector3 = Vector3.FORWARD
	var muzzle: Vector3 = Vector3.ZERO
	var barrel_origin: Vector3 = Vector3.ZERO
	## The picture's data.
	var visual: HammerShotEffect.Volley = HammerShotEffect.Volley.new()
	## Every pellet's first-leg unit direction, as cast, and the point each first leg struck (only the pellets that struck something).
	var directions: Array[Vector3] = []
	var first_points: Array[Vector3] = []
	## Per tank struck, in the order first struck: `{tank, pellets, point, heading, distance_sum}`.
	var victims: Array[Dictionary] = []
	## The first wall a pellet's first leg met, `{point, normal, distance}` (empty when none): the volley's `staticPoint`.
	var wall: Dictionary = {}
	## Where a mirrored pellet landed on a wall: `{point, normal}`, the marks.
	var marks: Array[Dictionary] = []
	## Counts, for the checks: first legs that hit a tank / the map / nothing, pellets that bounced, mirrored legs that
	## hit a tank / the map / nothing, and the pellets that hit the shooter's own tank.
	var first_tank: int = 0
	var first_map: int = 0
	var first_none: int = 0
	var bounces: int = 0
	var second_tank: int = 0
	var second_map: int = 0
	var second_none: int = 0
	var self_hits: int = 0

	## Pellets that dealt damage to anybody (self included).
	func pellets_that_hit() -> int:
		var total: int = 0
		for victim: Dictionary in victims:
			total += int(victim["pellets"])
		return total


## `reminderShots` (`:16`): rounds left in the clip. Full is [constant MAGAZINE_SIZE].
var _rounds_left: int = MAGAZINE_SIZE
## True for the round that emptied the clip, so its reload report is the drum's.
var _emptied_clip: bool = false
## `isMagazineReloading` (`:26`): from the round that emptied the clip until the next round leaves.
var _full_reload: bool = false
## The wait the last round started, milliseconds: what the HUD's own cycle times and what the full-reload bar fills over.
var _wait_span_ms: int = 0
## The art the volleys are drawn with ([method HammerShotEffect.Art.for_skin]).
var _art: HammerShotEffect.Art = null
var _shot_sound: AudioStream = null
var _reload_sound: AudioStream = null
var _full_reload_sound: AudioStream = null
## The reload reports still waiting on their delay or playing, so a death, a respawn or a turret swap can take them down.
var _reload_voices: Array[AudioStreamPlayer3D] = []
## The pellets' dice. One per weapon, randomised at setup.
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
## The launch direction `battle.shot.fired` carried, normalised, for the one replayed volley being resolved; zero otherwise.
var _replay_direction: Vector3 = Vector3.ZERO
## The pellets the tank being reported has taken, and the heading of the first of them at the contact, valid inside
## [signal Weapon.target_hit] / [signal Weapon.damage_dealt].
var _last_hit_pellets: int = 0
var _last_hit_heading: Vector3 = Vector3.ZERO
## The last volley this weapon resolved, for the dev checks ([method last_volley]).
var _last_volley: Resolved = null
## The one ray query every cast refills; casts are synchronous and main-thread.
var _query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()


func _on_setup() -> void:
	_rng.randomize()
	_art = HammerShotEffect.Art.for_skin(SKIN, SKIN_LIGHT_COLOR)
	_art.pellet_trail = ShotEffects.texture("hammer", shot_effect_id, "pelletTrail")
	_art.sparkle = ShotEffects.texture("hammer", shot_effect_id, "sparkle")
	_art.along = ShotEffects.sheet("hammer", shot_effect_id, "shotAlong")
	_art.across = ShotEffects.sheet("hammer", shot_effect_id, "shotAcross")
	_art.shot_light = ShotEffects.light_animation(ShotEffects.light_id("hammer", shot_effect_id, "shotLight", ""))
	_art.sparkle_light = ShotEffects.light_animation(ShotEffects.light_id("hammer", shot_effect_id, "sparkleLight", ""))
	_shot_sound = WeaponAssets.sound(SHOT_SOUND)
	_reload_sound = WeaponAssets.sound(RELOAD_SOUND)
	_full_reload_sound = WeaponAssets.sound(FULL_RELOAD_SOUND)
	_reset_magazine()


# --- The clip (ShotgunWeapon.as:71-97, :119-130) -----------------------------------------------------


## `runLogic` (`:71-77`): fire when the trigger is down and the gate is open; the HUD reads the clip.
func tick(now_ms: int, _delta_ms: int) -> float:
	if _trigger_pressed and now_ms >= _next_ready_ms:
		# `shoot` does the clip's bookkeeping BEFORE the shot resolves (`:81-97` before `:98-109`), so a volley fired
		# into a wall still costs its place in the clip and its wait.
		_reload_logic(now_ms)
		_shots += 1
		_fire_shot(now_ms)
	return get_indicator(now_ms)


## One round spent: the clip's last round starts the drum's long reload, any other the short wait.
func _reload_logic(now_ms: int) -> void:
	_rounds_left -= 1
	if _rounds_left <= 0:
		_emptied_clip = true
		_full_reload = true
		_rounds_left = MAGAZINE_SIZE
	else:
		_emptied_clip = false
		_full_reload = false
	# The gun waits for its reload report, which starts with the shot: the wait is the report's length.
	_wait_span_ms = full_reload_wait_ms() if _emptied_clip else round_wait_ms()
	_next_ready_ms = now_ms + _wait_span_ms


## `getStatus` (`:119-130`): `1 − remaining / wait` while the drum reloads, `rounds / magazineSize` otherwise
## — 1 when full, 2/3 after the first round, 1/3 after the second, then the fill.
func get_indicator(now_ms: int) -> float:
	if _full_reload:
		if now_ms >= _next_ready_ms:
			return 1.0
		return clampf(1.0 - float(_next_ready_ms - now_ms) / float(maxi(_wait_span_ms, 1)), 0.0, 1.0)
	return float(_rounds_left) / float(MAGAZINE_SIZE)


## The wait the HUD's own shadow cycle times for the round that just went off: the quick report's length inside a clip, the
## full-reload report's after the last.
func reload_seconds_for_hud() -> float:
	return float(_wait_span_ms if _wait_span_ms > 0 else round_wait_ms()) * 0.001


## How long a round inside the clip waits, milliseconds: the quick reload report (`reload.mp3`, 1.288 s) from the shot to its
## last sample, the same on every modification — or [constant ROUND_FALLBACK_MS] with no report loaded.
func round_wait_ms() -> int:
	return _report_ms(_reload_sound, ROUND_FALLBACK_MS)


## How long the round after the clip's third waits, milliseconds: the full-reload report (`fullreload.mp3`, 6.068 s) from the shot
## to its last sample, the same on every modification — or [constant DRUM_FALLBACK_MS] with no report loaded. The bar fills over it
## and is full as the report ends.
func full_reload_wait_ms() -> int:
	return _report_ms(_full_reload_sound, DRUM_FALLBACK_MS)


static func _report_ms(stream: AudioStream, fallback_ms: int) -> int:
	return int(ceilf(stream.get_length() * 1000.0)) if stream != null else fallback_ms


## The recoil coefficient of a round: the reference's 2.0 (`recoilForce`), not the row's `kickback` — the generic recoil phase of
## weapon_check reads it through this name, as it does shaft's.
func recoil_coeff() -> float:
	return RECOIL_COEFF


## Rounds left in the clip: 3 when full.
func clip_left() -> int:
	return _rounds_left


## True from the round that emptied the clip until the drum is full again.
func is_full_reloading(now_ms: int) -> bool:
	return _full_reload and now_ms < _next_ready_ms


## A spawn leaves the clip full and the gate open, and takes any reload report down.
func reset() -> void:
	super.reset()
	_reset_magazine()


func _reset_magazine() -> void:
	_rounds_left = MAGAZINE_SIZE
	_emptied_clip = false
	_full_reload = false
	_wait_span_ms = 0
	_next_ready_ms = 0
	_cancel_reload_voices()


## Death, a turret swap or leaving the battle: the reload reports that have not finished stop (`stopEffects`, `:126-132`).
func stop_effects() -> void:
	_cancel_reload_voices()


func _cancel_reload_voices() -> void:
	for voice: AudioStreamPlayer3D in _reload_voices:
		if is_instance_valid(voice):
			voice.queue_free()
	_reload_voices.clear()


# --- Another player's volley --------------------------------------------------------------------------


## One volley of another player's tank, as the wire reported it. The reload gate and the clip are the OWNER's, so none runs
## here; the pellets fan about the owner's auto-aimed direction ([param direction] of `battle.shot.fired`) from THIS tank's
## own muzzle, and are drawn with this client's own dice — the picture is the shooter's up to the scatter of the pellets,
## which the wire does not carry. A zero-length vector keeps this tank's own aim. Nothing here pushes anybody
## ([member Weapon.is_local]).
func replay_shot(now_ms: int, _origin: Vector3, direction: Vector3, _muzzle_index: int) -> void:
	if is_local:
		return
	_replay_direction = direction.normalized() if direction.is_finite() and direction.length_squared() > MIN_WIRE_DIRECTION_SQUARED else Vector3.ZERO
	_shots += 1
	_fire_shot(now_ms)
	_replay_direction = Vector3.ZERO


# --- One volley ----------------------------------------------------------------------------------------


func _fire_shot(_now_ms: int) -> void:
	var gun: WeaponTargetSystem.GunFrame = gun_frame(0)
	if gun == null:
		return
	apply_kickback(0, true, RECOIL_COEFF)
	var above_ground: bool = is_turret_above_ground(0)
	var axis: Vector3 = _volley_axis(gun, above_ground)
	var resolved: Resolved = _resolve(gun, axis)
	_last_volley = resolved
	_play_effects(gun, resolved)
	# `fireCommand(…, dirToTarget)`: the wire carries the muzzle and the direction the volley fanned about.
	shot_fired.emit(gun.muzzle, axis, 0)
	_report(resolved)


## The axis the pellets fan about: the owner's, off the wire, for a replayed volley; the gun's own when the turret is under
## the map (`:101-108`); the auto-aim's winner otherwise ([method _aim_direction]).
func _volley_axis(gun: WeaponTargetSystem.GunFrame, above_ground: bool) -> Vector3:
	if not is_local and _replay_direction != Vector3.ZERO:
		return _replay_direction
	if not above_ground:
		return gun.direction
	return _aim_direction(gun)


## `ShotgunRicochetTargetingSystem.getShotDirection` (`:73-103`, `:160-206`). Directions from `−downward` to `+upward` about
## the gun's elevation axis, `up + down + 1` of them stepped evenly; each is followed through at most one mirror and scored
## ([method _aim_priority]); then the one whose window of `⌊cone / step⌋ + 1` neighbours scores most — ties take the middle
## one — steers the volley if that direction itself found a tank, else the gun's axis is kept.
func _aim_direction(gun: WeaponTargetSystem.GunFrame) -> Vector3:
	if _tank == null or not _tank.is_inside_tree():
		return gun.direction
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	if space == null:
		return gun.direction
	var reach: float = _reach_m()
	var full: float = maxf(stats.full_damage_radius_m, 0.001)
	var aim_up: float = stats.aim_angle_up if stats.aim_angle_up > 0.0 else AIM_UP_RAD
	var aim_down: float = stats.aim_angle_down if stats.aim_angle_down > 0.0 else AIM_DOWN_RAD
	var per_radian: float = minf(MAX_RAYS_PER_RADIAN, 1.0 / (2.0 * atan(MIN_TANK_SIZE_M / (2.0 * full))))
	var rays_up: int = ceili(aim_up * per_radian)
	var rays_down: int = ceili(aim_down * per_radian)
	var count: int = rays_up + rays_down + 1
	var step: float = (aim_up + aim_down) / float(maxi(rays_up + rays_down, 1))
	# `countSectors = coneVerticalAngle / angleStep` assigned to an int: truncated.
	var sectors: int = int(CONE_VERTICAL_RAD / step)
	var max_angle: float = maxf(aim_up, aim_down)
	var team: String = aim_team()
	var directions: Array[Vector3] = []
	var priorities: PackedFloat64Array = PackedFloat64Array()
	for index: int in range(count):
		var angle: float = -aim_down + float(index) * step
		var direction: Vector3 = gun.direction.rotated(gun.navi, angle)
		directions.append(direction)
		priorities.append(_aim_priority(space, gun.barrel_origin, direction, angle, reach, max_angle, team))
	var half: int = sectors >> 1
	var best_sum: float = 0.0
	var best: Array[int] = []
	for index: int in range(count):
		var sum: float = 0.0
		for offset: int in range(-half, half + 1):
			var neighbour: int = index + offset
			if neighbour >= 0 and neighbour < count:
				sum += priorities[neighbour]
		if sum > best_sum:
			best_sum = sum
			best = [index]
		elif sum == best_sum and sum > 0.0:
			best.append(index)
	if best.is_empty():
		return gun.direction
	var chosen: int = best[(best.size() - 1) >> 1]
	return directions[chosen] if priorities[chosen] > 0.0 else gun.direction


## `procesingHitAndGetTargetPriority` (`:105-138`): one aim ray, mirrored once off the map. The shooter's own tank is
## ignored until the ray has bounced and then scores nothing (`considerBody`, `:68-71`; `:128-131`); a live tank of another
## side scores `1000 − (0.65 × travelled / reach + 0.35 × |angle| / maxAngle)` over the whole path travelled
## ([method WeaponTargetSystem.common], the team rule of G1 included).
func _aim_priority(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3, angle: float, reach: float,
		max_angle: float, team: String) -> float:
	var origin: Vector3 = from
	var heading: Vector3 = direction
	var remaining: float = reach
	var bounces: int = 0
	var own: Array[RID] = [_tank.get_rid()]
	var nobody: Array[RID] = []
	while remaining > 0.0:
		var hit: Dictionary = _cast(space, origin, heading, remaining, own if bounces == 0 else nobody)
		if hit.is_empty():
			return 0.0
		var point: Vector3 = hit["position"]
		remaining = maxf(remaining - origin.distance_to(point), 0.0)
		var tank: PlayerTank = hit["collider"] as PlayerTank
		if tank != null and tank != _tank:
			return WeaponTargetSystem.common(tank, reach - remaining, angle, reach, max_angle, team)
		if tank != null:
			return 0.0
		if bounces >= MAX_RICOCHETS:
			return 0.0
		bounces += 1
		heading = _mirror(heading, hit["normal"])
		# Past the wall by a hair, on the mirrored side — the reference steps along the normal, whose sign a back-face hit
		# of a one-sided map mesh does not guarantee.
		origin = point + heading * AIM_RICOCHET_OFFSET_M
	return 0.0


## `d − 2(d·n)n` (`processRicochet`, `:153`; `:649`), whichever way [param normal] faces.
static func _mirror(direction: Vector3, normal: Vector3) -> Vector3:
	return direction - normal * (2.0 * direction.dot(normal))


## One ray: map and tanks, [param exclude] left out. The result of `intersect_ray`, empty when nothing was met.
func _cast(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3, length: float, exclude: Array[RID]) -> Dictionary:
	_query.from = from
	_query.to = from + direction * length
	_query.collision_mask = HIT_COLLISION_MASK
	# RSC collision triangles are two-sided (see [method Weapon.is_turret_above_ground]).
	_query.hit_back_faces = true
	_query.exclude = exclude
	return space.intersect_ray(_query)


## The weapon's reach, metres: `rangeOfMinDamage`, the length of the first leg (`ShotgunWeapon.as:60-61`, `:535`) — the
## row's `shot_range`, which is the end of its distance falloff.
func _reach_m() -> float:
	var reach: float = stats.shell_range_m()
	return reach if reach > 0.0 else DEFAULT_REACH_M


## Casts the twenty pellets about [param axis] and writes down everything the picture, the marks and the reports need
## (`initPelletEffectsAndCorrectMaxSmokeDistance`, `:530-749`).
func _resolve(gun: WeaponTargetSystem.GunFrame, axis: Vector3) -> Resolved:
	var resolved: Resolved = Resolved.new()
	resolved.axis = axis
	resolved.gun = gun.direction
	resolved.muzzle = gun.muzzle
	resolved.barrel_origin = gun.barrel_origin
	resolved.visual.muzzle = gun.muzzle
	resolved.visual.gun = gun.direction
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state if _tank != null and _tank.is_inside_tree() else null
	var reach: float = _reach_m()
	var own: Array[RID] = []
	if _tank != null:
		own.append(_tank.get_rid())
	var nobody: Array[RID] = []
	var max_x: float = tan(CONE_HORIZONTAL_RAD * 0.5)
	var max_y: float = tan(CONE_VERTICAL_RAD * 0.5)
	var horizontal: Vector3 = gun.navi
	var vertical: Vector3 = horizontal.cross(axis).normalized()
	var by_tank: Dictionary = {}
	for index: int in range(PELLET_COUNT):
		var radius: float = _rng.randf()
		var around: float = _rng.randf() * TAU
		var direction: Vector3 = (axis + horizontal * (cos(around) * radius * max_x)
			+ vertical * (sin(around) * radius * max_y)).normalized()
		resolved.directions.append(direction)
		var pellet: HammerShotEffect.Pellet = HammerShotEffect.Pellet.new()
		resolved.visual.pellets.append(pellet)
		var hit: Dictionary = _cast(space, gun.barrel_origin, direction, reach, own) if space != null else {}
		if hit.is_empty():
			resolved.first_none += 1
			pellet.direction = direction
			pellet.length_m = HammerShotEffect.FREE_FLIGHT_M
			continue
		var point: Vector3 = hit["position"]
		var leg_one: float = gun.barrel_origin.distance_to(point)
		# `getMaxPelletDistancesAndCorrectMaxSmokeDistance` (`:691-708`): the streak is as long as the line from the MUZZLE
		# to the hit — and none at all when the hit lies behind the muzzle (inside the barrel's length).
		var from_muzzle: Vector3 = point - gun.muzzle
		pellet.direction = from_muzzle.normalized() if from_muzzle.length_squared() > 0.000001 else direction
		pellet.length_m = from_muzzle.length() if leg_one > gun.barrel_origin.distance_to(gun.muzzle) else 0.0
		pellet.has_sparkle = true
		pellet.sparkle_at = point
		pellet.sparkle_direction = direction
		resolved.first_points.append(point)
		var tank: PlayerTank = hit["collider"] as PlayerTank
		if tank != null:
			resolved.first_tank += 1
			_tally(resolved, by_tank, tank, point, direction, leg_one)
			continue
		resolved.first_map += 1
		resolved.visual.smoke_limit_m = minf(resolved.visual.smoke_limit_m, pellet.length_m)
		if resolved.wall.is_empty():
			resolved.wall = {"point": point, "normal": _facing(hit["normal"], direction), "distance": leg_one}
		# The ricochet (`initPelletTrailAndSparkleEffectsRicochet`, `:644-689`).
		resolved.bounces += 1
		var mirrored: Vector3 = _mirror(direction, hit["normal"])
		var origin: Vector3 = point + mirrored * PELLET_RICOCHET_OFFSET_M
		pellet.has_ricochet = true
		pellet.b_origin = origin
		pellet.b_direction = mirrored
		pellet.b_length_m = RICOCHET_RAY_M
		var second: Dictionary = _cast(space, origin, mirrored, RICOCHET_RAY_M, nobody)
		if second.is_empty():
			resolved.second_none += 1
			continue
		var landed: Vector3 = second["position"]
		var leg_two: float = origin.distance_to(landed)
		pellet.b_length_m = leg_two
		pellet.b_direction = (landed - origin).normalized() if leg_two > 0.000001 else mirrored
		var second_tank: PlayerTank = second["collider"] as PlayerTank
		if second_tank != null:
			resolved.second_tank += 1
			if second_tank == _tank:
				resolved.self_hits += 1
			# `initSparkle(param3, rayHit.position, pelletDirection)` re-places the pellet's one sparkle on the tank.
			pellet.sparkle_at = landed
			pellet.sparkle_direction = mirrored
			# A tank struck past the reach deals nothing: the server drops a victim reported beyond it.
			if leg_one + leg_two <= reach:
				_tally(resolved, by_tank, second_tank, landed, mirrored, leg_one + leg_two)
		else:
			resolved.second_map += 1
			if resolved.marks.size() < MAX_MARKS_PER_VOLLEY:
				resolved.marks.append({"point": landed, "normal": _facing(second["normal"], mirrored)})
	return resolved


## A surface normal turned to face the ray that struck it.
static func _facing(normal: Vector3, ray: Vector3) -> Vector3:
	return -normal if normal.dot(ray) > 0.0 else normal


## One pellet struck [param tank]: counted once more for it, its first point and heading kept, its path length summed.
func _tally(resolved: Resolved, by_tank: Dictionary, tank: PlayerTank, point: Vector3, heading: Vector3, path: float) -> void:
	var key: int = tank.get_instance_id()
	var entry: Dictionary = by_tank.get(key, {})
	if entry.is_empty():
		entry = {"tank": tank, "pellets": 0, "point": point, "heading": heading, "distance_sum": 0.0}
		by_tank[key] = entry
		resolved.victims.append(entry)
	entry["pellets"] = int(entry["pellets"]) + 1
	entry["distance_sum"] = float(entry["distance_sum"]) + path


## The shot's sound and light, the volley's picture and its marks, and the shooter's reload report
## (`ShotgunEffects.createShotEffects`, `createReloadSoundEffect`, `createMagazineReloadSoundEffect`).
func _play_effects(gun: WeaponTargetSystem.GunFrame, resolved: Resolved) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	if _shot_sound != null:
		WeaponAudio.play_3d(parent, _shot_sound, gun.muzzle, 1.0, 0)
	if _art != null and not _art.shot_light.is_empty():
		WeaponLight.play(parent, _art.shot_light, gun.muzzle, _turret, _tank.get_muzzle_local(0))
	if _art != null:
		HammerShotEffect.play(parent, resolved.visual, _art)
		_drop_marks(parent, resolved)
		_light_sparkles(parent, resolved)
	if is_local:
		_play_reload_report(parent, gun.barrel_origin)


## A crater where each mirrored pellet landed on the map (`showMark`, `:747-752`): one of the four marks, unrotated.
func _drop_marks(parent: Node3D, resolved: Resolved) -> void:
	if _art.marks.is_empty():
		return
	for mark: Dictionary in resolved.marks:
		var texture: Texture2D = _art.marks[_rng.randi_range(0, _art.marks.size() - 1)]
		WeaponDecal.drop(parent, mark["point"], mark["normal"], MARK_RADIUS_M, texture, false)


## The lights of the landed pellets (`sparkleLightAnimation`, 800 ms), spread over the volley and capped.
func _light_sparkles(parent: Node3D, resolved: Resolved) -> void:
	if _art.sparkle_light.is_empty():
		return
	var landed: Array[Vector3] = []
	for pellet: HammerShotEffect.Pellet in resolved.visual.pellets:
		if pellet.has_sparkle:
			landed.append(pellet.sparkle_at)
	if landed.is_empty():
		return
	var stride: int = maxi(ceili(float(landed.size()) / float(MAX_SPARKLE_LIGHTS)), 1)
	for index: int in range(0, landed.size(), stride):
		WeaponLight.play(parent, _art.sparkle_light, landed[index], null, Vector3.ZERO)


## The report of this round — the drum's after the last — from the first sample of the shot, following the turret
## (`MobileSound3DEffect`, `addReloadSound`, `:134-148`; the reference starts it later and the build does not: the gun waits for it,
## so it begins when the wait does and ends when the wait, the HUD's cycle and the bar do).
func _play_reload_report(parent: Node3D, origin: Vector3) -> void:
	var stream: AudioStream = _full_reload_sound if _emptied_clip else _reload_sound
	if stream == null:
		return
	var voice: AudioStreamPlayer3D = WeaponAudio.play_3d(parent, stream, origin, 1.0, 0, 0,
		WeaponAudio.NEAR_RADIUS_METRES, WeaponAudio.FAR_RADIUS_METRES, WeaponAudio.FAR_DELIMITER, _turret)
	if voice == null:
		return
	var live: Array[AudioStreamPlayer3D] = []
	for held: AudioStreamPlayer3D in _reload_voices:
		if is_instance_valid(held):
			live.append(held)
	live.append(voice)
	_reload_voices = live


# --- What the volley reports ---------------------------------------------------------------------------


## The hits of one volley, once per tank struck, in the order the first pellet struck them. [param resolved]'s victims carry
## the count: the server rolls the row's damage for a whole volley and gives each tank `n / 20` of it. The push each tank
## takes here is the same share of the row's impulse (a replayed volley pushes nobody, [method Weapon.apply_impulse_coeff]) and
## the shooter's own tank takes its push from the server's `battle.damaged` like any victim. A volley that struck no tank but
## met the map reports where its first wall stood, so the server can close the shot.
func _report(resolved: Resolved) -> void:
	for entry: Dictionary in resolved.victims:
		var tank: PlayerTank = entry["tank"]
		var pellets: int = int(entry["pellets"])
		var share: float = float(pellets) / float(PELLET_COUNT)
		var point: Vector3 = entry["point"]
		var heading: Vector3 = entry["heading"]
		if tank != _tank:
			apply_impulse_coeff(tank, point, heading, stats.impact_coeff * share)
		_last_hit_pellets = pellets
		_last_hit_heading = heading
		damage_dealt.emit(tank, stats.roll_damage() * share, point)
		target_hit.emit(point, -heading, tank, float(entry["distance_sum"]) / float(pellets))
	_last_hit_pellets = 0
	_last_hit_heading = Vector3.ZERO
	if resolved.victims.is_empty() and not resolved.wall.is_empty():
		target_hit.emit(resolved.wall["point"], resolved.wall["normal"], null, float(resolved.wall["distance"]))


## How many pellets the tank being reported has taken — valid inside the [signal Weapon.target_hit] and
## [signal Weapon.damage_dealt] of that tank, where [BattleScreen] and the bot bridge read it for `battle.hit`'s
## `targets[].pellets`.
func last_hit_pellets() -> int:
	return _last_hit_pellets


## The heading of the first pellet that struck the tank being reported, at the contact (valid where [method last_hit_pellets] is):
## `battle.hit`'s `targets[].direction`, along which the victim is pushed — a pellet that came back off a wall pushes the way
## it flew then, not the way the volley went.
func last_hit_heading() -> Vector3:
	return _last_hit_heading


## The last volley this weapon resolved, or null — for the dev checks.
func last_volley() -> Resolved:
	return _last_volley


## The art the volleys are drawn with — for the dev checks.
func art() -> HammerShotEffect.Art:
	return _art


## Where a world-space effect goes: the battle's [WeaponField], or — in a dev tool that built a tank with no field in the tree
## — the tank's own parent. The same rule as [method ProjectileWeapon._effect_parent].
func _effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank
