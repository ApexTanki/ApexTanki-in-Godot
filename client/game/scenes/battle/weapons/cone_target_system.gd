class_name WeaponConeTargetSystem
extends RefCounted
## The cone firebird and freeze sample their stream with, ported from the RSC client's conic-area targeting
## `Hebesed.zimibyq` (`AS/alternativa/tanks/models/weapon/shared/Hebesed.as:61-153`) and its ray filter `Qytary`
## (`WP/shared/Qytary.as`), as the stream weapon `Luzim` calls it every tick (`O/vynoq/Luzim.as:254-280`;
## docs/RSC_PORT_SPEC.md §3.5, change ST5). Firebird and freeze build it with `Hebesed(range, coneAngle, 5, 6, …)`
## (`O/qef/Puge.as:117`; `O/dozas/Zeqyfypoj.as:119`).
##
## Exactly 61 rays per call, all from one apex: the centre ray down the gun axis, then [constant NUM_STEPS] = 6
## half-planes turned `π / 6` apart about the gun axis, starting on the elevation axis `navi`, each firing two
## sectors — one to either side — of [constant NUM_RAYS] = 5 rays at `k × (half_cone_angle / 5)`, `k = 1..5`
## (`Hebesed.as:77-89,109-121`; `O/jete/Fodehuqym.as:6-8`). `1 + 6 × 2 × 5 = 61`. The apex is not the barrel
## origin: it stands `0.3 × barrel_length` down the gun (`Luzim.as:24`, `Hebesed.as:71,78`), and a pre-test ray
## of `barrel_length` from the barrel origin aborts the whole call when it meets the map (`:73-76`) — the barrel
## is buried in a wall. The reach is `range + 0.7 × barrel_length` (`:72,79`).
##
## Each ray is ONE cast and keeps its FIRST hit only — no penetration (`pyjuqe`, `:123-153`; the filter's
## per-ray target list is cleared after every ray, `Qytary.kavyn` :36-43). What a ray's first hit does:
##   * the map: nothing — the ray ends there;
##   * a tank behind static geometry by the marginal collider (`Zicoha.fyfujuwub(apex, hit)`, `:132`;
##     [method WeaponTargetSystem.is_marginal]): nothing;
##   * a living tank (`O/vynoq/Nykabebin.as`: `health > 0`, the stream's only validator — TEAM-MATES ARE
##     REPORTED, the server filters them, spec §3.5) is recorded with its distance from the apex, the nearest
##     per tank kept with its hit point (`:136-145`);
##   * a dead tank — a standing wreck, whose weapon-hit volume RSC keeps until the corpse is removed
##     (`TankModel.as:1094,1098`) — stops the ray and goes on the call-wide invalid list (`Qytary.noryf`, `:146-149`), so
##     every later ray of the call skips it.
## The rays cast on RSC's WEAPON group, the map and every tank's weapon-hit volume ([constant Weapon.RSC_HIT_COLLISION_MASK];
## a collider is resolved with [method PlayerTank.tank_of]). The shooter's own body — both its RIDs — is excluded from
## every cast (`Qytary.considerBody`, `:21-24`).
##
## Per target the report is `min distance from the apex − 0.7 × barrel_length`, clamped at 0 (`:90-101`): metres
## from the barrel tip. Targets come back in the order they were first seen; RSC walks a `Dictionary`, whose order
## was never defined.
##
## FIX, not port (docs/WEAPONS_SPEC.md decision D-10): the TankiVerse cone grew its instance range by
## `0.7 × barrel_length` on every call; RSC computes the reach into a local (`Hebesed.as:79`), as this does.

## One tank inside the cone. Only [PlayerTank] colliders are ever reported.
class Target extends RefCounted:
	## The tank that was hit. Never null.
	var victim: PlayerTank = null
	## Metres from the barrel tip: the nearest hit on this tank measured from the apex, less
	## `0.7 × barrel_length`, clamped at 0 (`Hebesed.as:93-98`).
	var distance: float = 0.0
	## The nearest hit point on the tank, world metres (`cereb`, `Hebesed.as:143`) — what `fire_target` reports as
	## the hit position (`O/tupujy/Tovaha.as:55-77`; `O/dewa/Wogudic.as:55-77`).
	var point: Vector3 = Vector3.ZERO


## Rays per sector — `gavime`, the third constructor argument 5 (`O/jete/Fodehuqym.as:6`; `Puge.as:117`).
const NUM_RAYS: int = 5
## Half-planes about the gun axis — `huq`, the fourth constructor argument 6 (`O/jete/Fodehuqym.as:8`).
const NUM_STEPS: int = 6
## `buk = 0.3` (`O/vynoq/Luzim.as:24`), passed as `zimibyq`'s third argument: the apex sits this fraction of the
## barrel length down the gun (`Hebesed.as:71,78`).
const FIRE_ORIGIN_OFFSET_COEFF: float = 0.3

## How many cone rays the last [method cone] call cast: 61 for every call that got past the pre-test, 0 for
## one that did not. Diagnostic only — it is how a tool proves the cone is the size the RSC constants say.
static var rays_cast_last_call: int = 0
## How many `intersect_ray` queries the last call made: the pre-test plus one per cone ray (62 per tick now
## that a ray never penetrates).
static var casts_last_call: int = 0
## The one ray query every [method _intersect] refills (perf pass, research perf.md C11: one query object per ray was
## allocated, 61+ per stream tick). Casts are synchronous and main-thread, so one object is never used twice at once.
static var _query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()


## Samples the cone and returns every living tank inside it, or an empty array — also when the
## pre-test found the barrel inside the map.
##
## [param space] is the shooter's own space state; [param barrel_origin] and [param gun_direction]
## the gun frame ([method Weapon.barrel_origin], [method Weapon.gun_direction]);
## [param barrel_length] the muzzle marker's forward offset in metres ([method Weapon.barrel_length]);
## [param range_metres] the cone's reach past the barrel tip (RSC firebird `special_entity.range`, freeze
## `damageAreaRange`); [param half_cone_angle] radians — `Hebesed` halves the full `coneAngle` /
## `damageAreaConeAngle` in its constructor (`Hebesed.as:54`), so 0.3490659 arrives here as 0.1745329;
## [param collision_mask] is the weapon's [method Weapon.hit_collision_mask] and [param exclude] its
## [method Weapon.shooter_exclude].
##
## [param rotation_axis] is `navi` (`Hebesed.as:77`) — the turret's elevation axis, [method Weapon.elevation_axis] —
## the first half-plane is laid through. The six half-planes cover the full circle at 30° whatever the starting
## phase, so a caller without it may leave the default and the horizontal perpendicular to the gun is used,
## which for a level tank is the same axis.
static func cone(space: PhysicsDirectSpaceState3D, barrel_origin: Vector3, gun_direction: Vector3,
		barrel_length: float, range_metres: float, half_cone_angle: float, collision_mask: int,
		exclude: Array[RID], rotation_axis: Vector3 = Vector3.ZERO) -> Array[Target]:
	var targets: Array[Target] = []
	rays_cast_last_call = 0
	casts_last_call = 0
	if space == null:
		return targets
	var gun: Vector3 = gun_direction.normalized()
	if gun.length_squared() <= 0.0:
		push_warning("WeaponConeTargetSystem: zero gun direction; nothing sampled.")
		return targets

	# :71-72 — where the apex stands, and how much of the barrel lies beyond it.
	var fire_origin_offset: float = FIRE_ORIGIN_OFFSET_COEFF * barrel_length
	var extra_range: float = barrel_length - fire_origin_offset

	# :73-76 — the pre-test. A hit on the map aborts everything; a hit on a tank does not, and it is
	# not recorded either: the cone proper finds that tank again from the apex.
	var blocking: Dictionary = _intersect(space, barrel_origin, gun, barrel_length, collision_mask, exclude)
	if not blocking.is_empty() and PlayerTank.tank_of(blocking["collider"]) == null:
		return targets

	# :78 — the apex; :79 — the reach, into a LOCAL.
	var apex: Vector3 = barrel_origin + gun * fire_origin_offset
	var reach: float = range_metres + extra_range

	# The per-call state RSC keeps in two dictionaries (`piju`, `cereb`, :69-70) and in the filter's invalid
	# set (`Qytary.mozyhi`). Keyed by instance id so a tank freed mid-call cannot poison a dictionary key.
	var min_distance: Dictionary = {}
	var nearest_point: Dictionary = {}
	var order: Array[PlayerTank] = []
	var invalid: Array[RID] = []

	# :80 — the centre ray.
	_cast_ray(space, apex, gun, reach, collision_mask, exclude, invalid, min_distance, nearest_point, order)

	# :77, :81-89 — the six half-planes. The sector axis starts on `navi` and is turned π / huq about the gun
	# after each pair of sectors.
	var axis: Vector3 = rotation_axis - gun * rotation_axis.dot(gun)
	if axis.length_squared() <= 0.0:
		axis = gun.cross(Vector3.UP)
		if axis.length_squared() <= 0.0:
			axis = gun.cross(Vector3.RIGHT)
	axis = axis.normalized()
	var turn: Basis = Basis(gun, PI / float(NUM_STEPS))
	var angle_step: float = half_cone_angle / float(NUM_RAYS)
	for _step: int in range(NUM_STEPS):
		_sector(space, apex, gun, axis, angle_step, reach, collision_mask, exclude, invalid,
			min_distance, nearest_point, order)
		_sector(space, apex, gun, axis, -angle_step, reach, collision_mask, exclude, invalid,
			min_distance, nearest_point, order)
		axis = (turn * axis).normalized()

	# :90-101 — the report.
	for victim: PlayerTank in order:
		var key: int = victim.get_instance_id()
		var target: Target = Target.new()
		target.victim = victim
		target.distance = maxf(float(min_distance[key]) - extra_range, 0.0)
		target.point = nearest_point[key]
		targets.append(target)
	return targets


## One sector (`dypelinin`, `Hebesed.as:109-121`): [constant NUM_RAYS] rays at `k × angle_step` from the gun,
## turned about [param axis]. A negative step is the other side of the half-plane. Rotating the gun by
## `k × step` is the same vector RSC reaches by accumulating the angle (:115), without the accumulation.
static func _sector(space: PhysicsDirectSpaceState3D, apex: Vector3, gun: Vector3, axis: Vector3,
		angle_step: float, reach: float, collision_mask: int, exclude: Array[RID],
		invalid: Array[RID], min_distance: Dictionary, nearest_point: Dictionary,
		order: Array[PlayerTank]) -> void:
	for k: int in range(1, NUM_RAYS + 1):
		var direction: Vector3 = gun.rotated(axis, angle_step * float(k))
		_cast_ray(space, apex, direction, reach, collision_mask, exclude, invalid, min_distance,
			nearest_point, order)


## One ray (`pyjuqe`, `Hebesed.as:123-153`): one cast from the apex, its first hit only. A non-occluded tank is
## recorded with its distance from the apex when it is alive, or put on the call-wide [param invalid] list when
## it is dead; the map and an occluded tank do nothing.
static func _cast_ray(space: PhysicsDirectSpaceState3D, origin: Vector3, direction: Vector3,
		length: float, collision_mask: int, exclude: Array[RID], invalid: Array[RID],
		min_distance: Dictionary, nearest_point: Dictionary, order: Array[PlayerTank]) -> void:
	rays_cast_last_call += 1
	var skip: Array[RID] = []
	skip.append_array(exclude)
	skip.append_array(invalid)
	var result: Dictionary = _intersect(space, origin, direction, length, collision_mask, skip)
	if result.is_empty():
		return
	var victim: PlayerTank = PlayerTank.tank_of(result["collider"])
	if victim == null:
		# The map (`body.tank == null`, :132): the ray ends here.
		return
	var point: Vector3 = result["position"]
	if WeaponTargetSystem.is_marginal(space, origin, point):
		# Seen past a wall corner (:132): not a target.
		return
	var travelled: float = origin.distance_to(point)
	if victim.get_health() > 0.0:
		# A valid target (`Nykabebin`): the nearest distance and its point kept (:136-145).
		var key: int = victim.get_instance_id()
		if not min_distance.has(key) or float(min_distance[key]) > travelled:
			min_distance[key] = travelled
			nearest_point[key] = point
		if not order.has(victim):
			order.append(victim)
	else:
		# A dead tank — a standing wreck: excluded for the rest of the CALL (`noryf`, :146-149), its whole body.
		invalid.append_array(victim.weapon_ray_exclude())


## One `intersect_ray`, as [WeaponTargetSystem] casts it: both faces, the given exclusions.
static func _intersect(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3,
		length: float, collision_mask: int, exclude: Array[RID]) -> Dictionary:
	var query: PhysicsRayQueryParameters3D = _query
	query.from = from
	query.to = from + direction * length
	query.collision_mask = collision_mask
	query.hit_back_faces = true
	query.exclude = exclude
	casts_last_call += 1
	return space.intersect_ray(query)
