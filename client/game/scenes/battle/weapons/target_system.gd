class_name WeaponTargetSystem
extends RefCounted
## The guns' auto-aim. Two systems live here, one per mechanics source ([member WeaponStats.source]):
##
## 1. **RSC sector targeting** (docs/RSC_PORT_SPEC.md §3.1.4-3.1.5) for the RSC turrets that aim with it —
##    smoky and thunder (`Qibakid`), twins (`Qibakid` with rays from the muzzle), railgun (`Mybuwine`,
##    penetrating) and the shaft quick shot (`Tirufyne`). Ported from the decompiled RSC client:
##    `O/qejoqa/Nogatomuz.as` (one vertical sector per tank), `O/reniril/Wit.as` (16 directions per overlap
##    interval), `TG/Fetajid.as` (cast the directions best-first, stop when the bound falls below the best
##    score), `TG/priority/Fylem.as` (scoring), the evaluators `O/johek/Kavem.as` (DM),
##    `O/qasa/Nubiwywyg.as` (TDM), `O/mujusaqim/Lib.as` (CTF), `O/zima/Rarimequ.as` (railgun),
##    `O/zima/Kyjojypyr.as` (shaft), and the casters `O/kajiz/Vopefow.as` / `Dapynoc.as` (single hit) /
##    `Wega.as` (penetrating) with the marginal collider `WP/shared/Zicoha.as`.
##    API (the families build on it):
##      [method Targeting.for_stats]   the per-turret construction (the table on that function);
##      [method Targeting.target]      one resolution from a [GunFrame] → [Result] (the RSC `Sib`);
##      [method sectors], [method split], [method select]
##                                     the three stages, public so isida (its own 81-direction grid,
##                                     `O/tyhyzah/Ryryvigep.as`) and ricochet can reuse the loop and the
##                                     scorers with their own directions ([Direction.bonus] is the RSC
##                                     `Jyzeqet.cyjoseco`, isida's +10 for the locked direction);
##      [Scorer] and its [CommonScorer], [RailgunScorer] subclasses   `Mol.roruqily` + `Fylem`;
##      [Caster]                       `Dapynoc` / `Wega` with `Vopefow.sab()` (from the muzzle);
##      [method is_marginal]           `Zicoha.fyfujuwub` (ASSUMPTION A-12 for the Godot shape);
##      [method bound_radius], [method body_position]   `Tank.wilurip`, the body's state position.
##    Diagnostics: [member rays_cast_last_call] (every cast of the last call), [member directions_last_call]
##    (directions the split produced, the gun axis excluded), [member sectors_last_call].
##
## 2. **The TankiVerse vertical fan** [method fan], unchanged, for hammer and vulcan (docs/RSC_PORT_SPEC.md
##    ASSUMPTION A-19: they are not in RSC and keep their fan) and for every caller not yet moved to (1):
##
## The auto-aim ray fan every gun of the original aims with (docs/WEAPONS_SPEC.md §2.7), ported from
## `weapon/shared/CommonTargetSystem.as:46-123` and `weapon/shared/CommonTargetEvaluator.as:16-78`.
##
## A shot is NOT the ray down the barrel. One centre ray is cast along the gun axis, then
## [param rays_up] more are fanned up in equal steps of `angle_up / rays_up` and [param rays_down]
## down in steps of `−angle_down / rays_down`, **all rotated about the turret's elevation axis** —
## there is no horizontal spread anywhere in the original. Smoky fans 73 up over 0.157080 rad and
## 97 down over 0.209440 rad, so a shot fired slightly over a tank still lands on it.
##
## The winner is the highest *priority*, not the nearest hit:
##
##     priority = 1000 − (0.65 × distance / full_damage_distance + 0.35 × angle / max_angle)
##
## with a tank on the shooter's own team and a dead tank both scoring 0 (CommonTargetEvaluator.as:53-65).
## Two rules of the original that look like bugs and are not:
##   * the centre ray reports whatever it hits, map included, and fixes the hit point;
##   * a *side* ray is only ever allowed to win when it hit a tank — a side ray that hits the map is
##     dropped on the floor (CommonTargetSystem.as:106-108), which is what stops the fan from
##     dragging a shot into the ground in front of the target.
## A side ray must beat the current best strictly (`> maxPriority`, :112), so the centre ray wins ties.

## One resolved shot. [member victim] is null when the shot landed on the map.
class Hit extends RefCounted:
	## Where the shot landed, world metres.
	var point: Vector3 = Vector3.ZERO
	## The surface normal there.
	var normal: Vector3 = Vector3.UP
	## The direction of the ray that won — the centre ray's, or the fanned one's.
	var direction: Vector3 = Vector3.FORWARD
	## Metres from the barrel origin to [member point].
	var distance: float = 0.0
	## The tank that was hit, or null for the map.
	var victim: PlayerTank = null
	## Whatever the ray hit, tank or map body.
	var collider: Object = null
	## RSC only: a tank hit that the marginal collider found occluded — static geometry inside the 13 cm box
	## from the ray origin to [member point] (`WP/shared/Zicoha.as:17,36-65`; `O/kajiz/Vopefow.as:55` sets the
	## RSC `staticHit` flag for it). It scores 0 and stops a penetrating ray, but stays a tank hit: smoky
	## still applies a shot whose winning ray ends on it (`WP/smoky/Fiwyge.as:130-137`). Always false on the
	## legacy [method fan].
	var marginal: bool = false
	## The RSC `staticHit` flag: the map, or an occluded tank.
	func is_static() -> bool:
		return victim == null or marginal


## `CommonTargetEvaluator.DISTANCE_WEIGHT` (:16): how much of the priority is distance rather than
## angle. The angle takes the remaining 0.35.
const DISTANCE_WEIGHT: float = 0.65
## `CommonTargetEvaluator.MAX_PRIORITY` (:17).
const MAX_PRIORITY: float = 1000.0

## How many rays the last [method fan] call actually cast. Diagnostic only — nothing in the game
## reads it — but it is the only way client/game/tools/weapon_check.gd can prove the fan is the size the
## weapon config asks for (smoky: 1 + 73 + 97 = 171 per shot), and a fan that quietly grows is a
## frame-rate problem nobody would otherwise see until vulcan fires it twenty times a second.
static var rays_cast_last_call: int = 0
## The one ray query every [method _cast] refills (perf pass, research perf.md C11: a query object per ray, 171 per
## smoky shot). Casts are synchronous and main-thread, so one object is never used twice at once.
static var _query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()


## Casts the fan and returns the winning [Hit], or null when nothing was hit at all.
##
## [param space] is the tank's own space state, [param from] the barrel origin (WeaponUtils drops the
## marker's forward component — see [method Weapon.barrel_origin]), [param direction] the gun axis and
## [param elevation_axis] the turret's +X. [param full_damage_distance] is the priority base
## ([member WeaponStats.full_damage_radius_m]: the `max_damage_radius` of the two TankiVerse rows that still aim
## with this fan — hammer 18–24 m, vulcan 100 m; the RSC turrets aim with the sector system below and thunder's
## base is its RSC `max_damage_radius`); [param exclude] holds the shooter's own RID,
## which is the whole of the original's `GunPredicate` (:131-139).
##
## [param team] is the shooter's team id: a target on the same non-empty team scores 0 and can never
## win. Every weapon passes its own [method Weapon.aim_team], because the original's evaluator is built
## from the shooter's own tank data (`CommonTargetEvaluator.create`, :31-44); "" is `BattleTeamType.NONE`,
## which scores everybody.
static func fan(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3,
		elevation_axis: Vector3, max_distance: float, angle_up: float, rays_up: int,
		angle_down: float, rays_down: int, full_damage_distance: float, collision_mask: int,
		exclude: Array[RID], team: String = "") -> Hit:
	if space == null:
		return null
	rays_cast_last_call = 0
	var gun: Vector3 = direction.normalized()
	var axis: Vector3 = elevation_axis.normalized()
	# The angle half of the priority is divided by the LARGER of the two fan angles, whichever
	# sector the ray came from (CommonTargetEvaluator.create:44).
	var max_angle: float = maxf(angle_up, angle_down)
	var best: Hit = null
	var best_priority: float = 0.0

	# The centre ray. It sets the hit whatever it found, tank or map, and only scores a priority when
	# it found a tank (CommonTargetSystem.as:53-67).
	var centre: Hit = _cast(space, from, gun, max_distance, collision_mask, exclude)
	if centre != null:
		best = centre
		if centre.victim != null:
			best_priority = _priority(centre.victim, centre.distance, 0.0, full_damage_distance, max_angle, team)

	# The two sectors, each stepped by its own angle. A negative step fans downward; the priority
	# formula always uses the magnitude (CommonTargetSystem.as:88-91). One box serves both: `maxPriority` is a
	# single field of the original (:49, :112-114), so what the up sector won is the bar the down sector has to
	# beat — a box per call let a worse tank below override a better one above.
	var best_priority_box: Array = [best_priority]
	if rays_up > 0 and angle_up > 0.0:
		best = _sector(space, from, gun, axis, angle_up / float(rays_up), rays_up, max_distance,
			collision_mask, exclude, full_damage_distance, max_angle, team, best, best_priority_box)
	if rays_down > 0 and angle_down > 0.0:
		best = _sector(space, from, gun, axis, -angle_down / float(rays_down), rays_down, max_distance,
			collision_mask, exclude, full_damage_distance, max_angle, team, best, best_priority_box)
	return best


## One sector of the fan. [param best_priority_box] is a one-element array used as an in-out
## parameter, because GDScript has no reference arguments and the two sectors share one running best.
static func _sector(space: PhysicsDirectSpaceState3D, from: Vector3, gun: Vector3, axis: Vector3,
		angle_step: float, ray_count: int, max_distance: float, collision_mask: int,
		exclude: Array[RID], full_damage_distance: float, max_angle: float, team: String,
		best: Hit, best_priority_box: Array) -> Hit:
	var magnitude: float = absf(angle_step)
	var angle: float = 0.0
	var winner: Hit = best
	for i: int in range(1, ray_count + 1):
		angle += magnitude
		# Rotating the gun axis by i × step is the same vector the original reaches by rotating the
		# previous ray one more step, without accumulating float error across 97 multiplications.
		var ray_direction: Vector3 = gun.rotated(axis, angle_step * float(i))
		var hit: Hit = _cast(space, from, ray_direction, max_distance, collision_mask, exclude)
		# A side ray that hit the map is ignored entirely — only a tank can win out here.
		if hit == null or hit.victim == null:
			continue
		var priority: float = _priority(hit.victim, hit.distance, angle, full_damage_distance, max_angle, team)
		if priority > float(best_priority_box[0]):
			best_priority_box[0] = priority
			winner = hit
	return winner


## One ray, as [method PhysicsDirectSpaceState3D.intersect_ray] answers it.
static func _cast(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3,
		max_distance: float, collision_mask: int, exclude: Array[RID]) -> Hit:
	var query: PhysicsRayQueryParameters3D = _query
	query.from = from
	query.to = from + direction.normalized() * max_distance
	query.collision_mask = collision_mask
	query.hit_back_faces = true
	query.exclude = exclude
	rays_cast_last_call += 1
	var result: Dictionary = space.intersect_ray(query)
	if result.is_empty():
		return null
	var hit: Hit = Hit.new()
	hit.point = result["position"]
	hit.normal = result["normal"]
	hit.direction = direction.normalized()
	hit.distance = from.distance_to(hit.point)
	hit.collider = result["collider"]
	# A tank's weapon-hit volume (the RSC casts) or its chassis (hammer's, vulcan's and the striker's fan) is that tank.
	hit.victim = PlayerTank.tank_of(result["collider"])
	return hit


## The original's priority (CommonTargetEvaluator.as:46-78). 0 — never a target — for a dead tank
## and for a tank on the shooter's own team; the flag-carrier bonus of the CTF branch is not applied by this
## legacy fan, which aims the vulcan and the striker (decision 1: unchanged) and answers the bot worker's
## [method Weapon.auto_aim_hit] (no flag data there, docs/RSC_PORT_SPEC.md §8.2 A-W5); the original passes `null`
## for it anyway (:44). The RSC evaluators below read [constant FLAG_CARRIER_META].
static func _priority(victim: PlayerTank, distance: float, angle: float,
		full_damage_distance: float, max_angle: float, team: String) -> float:
	if victim == null or victim.get_health() <= 0.0:
		return 0.0
	if team != "" and victim.has_meta(&"team") and String(victim.get_meta(&"team")) == team:
		return 0.0
	var distance_term: float = DISTANCE_WEIGHT * distance / maxf(full_damage_distance, 0.001)
	var angle_term: float = (1.0 - DISTANCE_WEIGHT) * angle / maxf(max_angle, 0.000001)
	return MAX_PRIORITY - (distance_term + angle_term)


# =====================================================================================================
# RSC sector targeting (docs/RSC_PORT_SPEC.md §3.1.4-3.1.5)
# =====================================================================================================

## Directions per overlap interval — `ragezywu = 16` (`O/reniril/Wit.as:14`).
const SECTOR_DIRECTIONS_PER_INTERVAL: int = 16
## The common evaluator's base and distance weight — `CommonTargetEvaluatorConst.jecam = 1000`, `hatycag = 0.65`
## (`AS/alternativa/tanks/models/battle/battlefield/CommonTargetEvaluatorConst.as:6,8`); the angle takes
## `1 − 0.65` (`O/johek/Kavem.as:19`). The same two numbers as the legacy fan's [constant MAX_PRIORITY] and
## [constant DISTANCE_WEIGHT].
const EVALUATOR_BASE: float = 1000.0
const EVALUATOR_DISTANCE_WEIGHT: float = 0.65
## CTF: the common evaluator's bonus for the tank carrying the shooter's flag — `sasukah = 5`
## (`O/mujusaqim/Lib.as:13,40-41`).
const CTF_CARRIER_BONUS: float = 5.0
## Railgun's evaluator `Rarimequ` (`O/zima/Rarimequ.as:17,19,39-40`): `bokepowan + 0.000001 · common` with the
## common evaluator's distance base 10 000 cm = 100 m.
const RAILGUN_COMMON_MIX: float = 0.000001
const RAILGUN_PRIORITY_DISTANCE_M: float = 100.0
## Railgun's `bokepowan` for the local team's CTF flag carrier (`O/mujusaqim/Nodof.as:32-35`); 1 for any other live enemy.
const RAILGUN_CTF_CARRIER_PRIORITY: float = 10.0
## The shaft quick shot's evaluator `Kyjojypyr`: the common evaluator with a 1·10¹⁰ cm = 1·10⁸ m distance base,
## so it ranks by angle alone (`O/zima/Kyjojypyr.as:15,31`).
const SHAFT_PRIORITY_DISTANCE_M: float = 100000000.0
## The marginal collider's half-width across the segment, 6.5 cm (`WP/shared/Zicoha.as:17`).
const MARGINAL_HALF_WIDTH_M: float = 0.065
## `Vopefow.sab()` casts from the muzzle unless the direction is within this cosine of the gun axis
## (`O/kajiz/Vopefow.as:19,45`).
const SHOT_FROM_MUZZLE_DOT: float = 0.9999
## Arena's technical cap on a physics query, metres. RSC's own reaches are larger — smoky and thunder 1·10⁶ cm
## (`WP/smoky/Riqicuso.as:49`; `O/jihadufef/Mihadiwo.as:47`), railgun and shaft 1·10¹⁰ cm
## (`TG/Mybuwine.as:12`; `WP/shaft/Fofewago.as:58,184`) — and no map is wider: owner decision O-W15 keeps the cap.
const PHYSICS_RAY_CAP_M: float = 1000.0
## The map's layer — the marginal collider's STATIC group (`Myw.dyhan`).
const STATIC_LAYER_MASK: int = 1
## The tank meta a team mode puts a tank's side in — [constant RemoteTank.TEAM_META]'s key, which the legacy
## fan and [BeamWeapon] read too.
const TEAM_META: StringName = &"team"
## The tank meta that marks the LOCAL team's flag carrier in CTF (bool): the one tank carrying the flag of the local
## tank's team — not any flag's carrier. RSC's CTF model hands exactly that body to its target evaluators (`nir` only
## for a flag whose team is the local tank's, `gaz.fiveqejav(flag.teamType)`, → `naca` → `siga`,
## `O/mujusaqim/Linizujim.as:757-765,784-791`), which give it a bonus (`Lib.as:40`, `Nodof.as:32-35`). Set by
## BattleScreen._apply_flag_carriers from the objectives snapshot: true on that carrier, false on every other tank, a
## carrier of the enemy team's flag included (the bot worker has no flag data, docs/RSC_PORT_SPEC.md §8.2 A-W5).
const FLAG_CARRIER_META: StringName = &"flag_carrier"

## Directions the last [method split] produced, the gun axis [method select] adds excluded. Diagnostic.
static var directions_last_call: int = 0
## Sectors the last [method sectors] call kept. Diagnostic.
static var sectors_last_call: int = 0
## Marginal-collider shape queries the last RSC call made. Diagnostic.
static var marginal_queries_last_call: int = 0
## The marginal collider's box and query, refilled per test (one main-thread caller at a time, like [member _query]).
static var _marginal_box: BoxShape3D = BoxShape3D.new()
static var _marginal_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()


## The RSC `AllGlobalGunParams` of one barrel (`WP/AllGlobalGunParams.as:8-14`, filled by
## `WP/WeaponUtils.as:19-32`) — [method Weapon.gun_frame] builds it.
class GunFrame extends RefCounted:
	## `hiwanu`: the muzzle marker with its forward component dropped ([method Weapon.barrel_origin]).
	var barrel_origin: Vector3 = Vector3.ZERO
	## `vegenel`: the muzzle, world.
	var muzzle: Vector3 = Vector3.ZERO
	## `direction`: the gun axis (turret −Z here), unit.
	var direction: Vector3 = Vector3.FORWARD
	## `navi`: the elevation axis (turret +X), unit.
	var navi: Vector3 = Vector3.RIGHT
	## The shooting tank — skipped by the sector pass (`Nogatomuz.as:41`) and filtered out of every cast
	## (`WP/RayCollisionFilter.as:16-19`).
	var shooter: PlayerTank = null

	## `up = navi × direction` (`Nogatomuz.as:38`): +Y for a level turret.
	func up() -> Vector3:
		return navi.cross(direction)


## One tank's vertical sector — the RSC `Lyd` (`O/qejoqa/Lyd.as`): elevation angles [left, right] about
## `navi`, and the distance from the barrel origin to the tank's bounding sphere.
class Sector extends RefCounted:
	var left: float = 0.0
	var right: float = 0.0
	var distance: float = 0.0
	var tank: PlayerTank = null


## One candidate direction — the RSC `Jyzeqet` (`O/megogi/Jyzeqet.as`): the world direction, its elevation
## angle from the gun axis, the upper bound of what it can score (sort key, `comparator` :26-29) and a bonus
## added to a score above 0 (`cyjoseco`, `TG/Fetajid.as:55-58`; isida's remembered direction, +10).
class Direction extends RefCounted:
	var direction: Vector3 = Vector3.FORWARD
	var angle: float = 0.0
	var max_priority: float = 0.0
	var bonus: float = 0.0
	## Position in the candidate list, so equal bounds keep their order through the sort (ASSUMPTION: AS3's
	## `Vector.sort` stability is unspecified; a stable order makes the port deterministic).
	var order: int = 0

	func _init(world_direction: Vector3 = Vector3.FORWARD, elevation: float = 0.0, bound: float = 0.0,
			extra: float = 0.0) -> void:
		direction = world_direction
		angle = elevation
		max_priority = bound
		bonus = extra


## One resolution — the RSC `Sib` (`TG/Sib.as`): the winning direction, the tank hits along it in order and the
## map hit that ended the line. A marginal (occluded) tank hit stays in [member hits] (`Sib.pibyli` only moves a
## non-tank LAST hit to [member static_hit], :51-65).
class Result extends RefCounted:
	## The winning direction — the gun axis when nothing scored (`TG/Fetajid.as:43,59-63`).
	var direction: Vector3 = Vector3.FORWARD
	## Every tank the winning ray met, nearest first (one at most for a single-hit caster).
	var hits: Array[WeaponTargetSystem.Hit] = []
	## The map hit that ended the line, or null.
	var static_hit: WeaponTargetSystem.Hit = null
	## The winning line's score (`Fylem.wacezu` plus any bonus); 0 when no direction scored.
	var score: float = 0.0

	## `Sib.mosylejib`: the line met anything at all.
	func has_hit() -> bool:
		return static_hit != null or not hits.is_empty()

	## `Sib.dopuneq` (`TG/Sib.as:67-74`): the map hit when there is one, else the first tank hit; null when the
	## line met nothing. For a single-hit caster this is THE hit of the shot.
	func first() -> WeaponTargetSystem.Hit:
		if static_hit != null:
			return static_hit
		return hits[0] if not hits.is_empty() else null

	## The nearest thing the line met: its first tank hit, else the map hit, else null. The same as [method first]
	## for a single-hit caster; for a penetrating one (railgun) it is the front tank, not the wall behind the line.
	func nearest() -> WeaponTargetSystem.Hit:
		if not hits.is_empty():
			return hits[0]
		return static_hit

	## Takes [param line] as the result along [param world_direction] — `Sib.pibyli` (:51-65).
	func take(world_direction: Vector3, line: Array[WeaponTargetSystem.Hit], line_score: float) -> void:
		direction = world_direction
		hits = line.duplicate()
		static_hit = null
		score = line_score
		if not hits.is_empty() and hits[hits.size() - 1].victim == null:
			static_hit = hits.pop_back()


## A priority calculator — the RSC `Fylem` around a `Mol` (`TG/priority/Fylem.as`, `O/zima/Mol.as`).
## [method score] is `Mol.roruqily(tank, t, angle)`: override it. [member penetration] is `Fylem.tos`, the factor
## each further tank of a line is weighted by (0 for single-hit weapons, `weakeningCoeff` for railgun).
class Scorer extends RefCounted:
	var penetration: float = 0.0

	## What hitting [param _victim] at [param _distance] metres along a direction [param _angle] radians off the
	## gun axis is worth. 0 means "not a target".
	func score(_victim: PlayerTank, _distance: float, _angle: float) -> float:
		return 0.0

	## Whether [method score] comes in two halves — [method fixed], which does not depend on the angle, and
	## [method score_fixed], which finishes it for one. [method WeaponTargetSystem._emit_interval] then asks each open
	## sector's fixed half ONCE per overlap interval instead of the whole score once per direction: who the tank is,
	## whether it is alive and whose side it is on are the same for all sixteen directions (perf, review of 2026-10-03:
	## `split` alone cost 1.2 ms with five tanks on the bearing and 10-13 ms with twenty, at one [method score] per
	## direction per open sector). The two halves must compose to exactly [method score]. False by default.
	func splits_score() -> bool:
		return false

	## The angle-independent half of [method score] for one sector. Only called when [method splits_score].
	func fixed(_victim: PlayerTank, _distance: float) -> PackedFloat64Array:
		return PackedFloat64Array()

	## [method score] from its [method fixed] half and the direction's [param _angle].
	func score_fixed(_fixed: PackedFloat64Array, _angle: float) -> float:
		return 0.0

	## [method direction_bound] over the [method fixed] halves of the open sectors, in the same nearest-first order.
	func direction_bound_fixed(angle: float, fixed_by_distance: Array[PackedFloat64Array]) -> float:
		var best: float = 0.0
		var i: int = fixed_by_distance.size() - 1
		while i >= 0:
			best = maxf(score_fixed(fixed_by_distance[i], angle) + penetration * best, best)
			i -= 1
		return best

	## `Fylem.weme` (`Fylem.as:22-34`): the upper bound of a direction at [param angle] over the sectors open
	## there, [param by_distance] sorted nearest first: walked from the farthest, `best = max(score(sector) +
	## tos·best, best)`.
	func direction_bound(angle: float, by_distance: Array[WeaponTargetSystem.Sector]) -> float:
		var best: float = 0.0
		var i: int = by_distance.size() - 1
		while i >= 0:
			var sector: WeaponTargetSystem.Sector = by_distance[i]
			best = maxf(score(sector.tank, sector.distance, angle) + penetration * best, best)
			i -= 1
		return best

	## `Fylem.wacezu` (`Fylem.as:41-62`): Σ over the line's hits of `score(hit) × tos^i`, a static or marginal
	## hit scoring 0 (`kigulise`, :54-62).
	func line_score(angle: float, line: Array[WeaponTargetSystem.Hit]) -> float:
		var weight: float = 1.0
		var total: float = 0.0
		for hit: WeaponTargetSystem.Hit in line:
			if not hit.is_static():
				total += score(hit.victim, hit.distance, angle) * weight
			weight *= penetration
		return total


## The common evaluator through `Jig` (smoky, thunder, twins; `O/zima/Jig.as:22-34`) or `Kyjojypyr` (the shaft
## quick shot): `1000 − (0.65·t/fullDist + 0.35·|angle|/maxAngle)` per battle mode ([method common]).
class CommonScorer extends Scorer:
	## The distance base: `max_damage_radius` through `Jig.mosez` (`Jig.as:26,36-39`;
	## `O/cefivofyh/DistanceWeakening.as:40-43`), 1·10⁸ m for shaft.
	var full_distance_m: float = 1.0
	## `max(auto_aiming_down, auto_aiming_up)` (`Jig.as:28`; `Kyjojypyr.as:26`).
	var max_angle: float = 1.0
	## The shooter's side; "" in deathmatch.
	var team: String = ""

	func _init(full_distance: float = 1.0, widest_angle: float = 1.0, side: String = "") -> void:
		full_distance_m = full_distance
		max_angle = widest_angle
		team = side

	func score(victim: PlayerTank, distance: float, angle: float) -> float:
		return WeaponTargetSystem.common(victim, distance, angle, full_distance_m, max_angle, team)

	func splits_score() -> bool:
		return true

	func fixed(victim: PlayerTank, distance: float) -> PackedFloat64Array:
		return WeaponTargetSystem.common_fixed(victim, distance, full_distance_m, team)

	func score_fixed(fixed_half: PackedFloat64Array, angle: float) -> float:
		return WeaponTargetSystem.common_from(fixed_half, angle, max_angle)

	## [method Scorer.direction_bound_fixed] with [method WeaponTargetSystem.common_from] written out in the loop — the
	## same expression term for term, so the same number — because this runs once per direction per open sector.
	func direction_bound_fixed(angle: float, fixed_by_distance: Array[PackedFloat64Array]) -> float:
		var angle_term: float = (1.0 - WeaponTargetSystem.EVALUATOR_DISTANCE_WEIGHT) * absf(angle) / maxf(max_angle, 0.000001)
		var best: float = 0.0
		var i: int = fixed_by_distance.size() - 1
		while i >= 0:
			var fixed_half: PackedFloat64Array = fixed_by_distance[i]
			var value: float = 0.0
			if fixed_half[0] != 0.0:
				value = WeaponTargetSystem.EVALUATOR_BASE - (fixed_half[1] + angle_term) + fixed_half[2]
			best = maxf(value + penetration * best, best)
			i -= 1
		return best


## Railgun's `Rarimequ` (`O/zima/Rarimequ.as:27-41`): `bokepowan(tank) + 0.000001 · common(tank, t, angle; 100 m)`,
## with [member penetration] = the row's `weakeningCoeff` (`TG/Mybuwine.as:14-17`). Allies and the dead score 0;
## there are no negative scores (spec §3.4).
class RailgunScorer extends Scorer:
	var max_angle: float = 1.0
	var team: String = ""

	func _init(widest_angle: float = 1.0, side: String = "", weakening_coeff: float = 0.0) -> void:
		max_angle = widest_angle
		team = side
		penetration = weakening_coeff

	func score(victim: PlayerTank, distance: float, angle: float) -> float:
		var common_score: float = WeaponTargetSystem.common(victim, distance, angle,
			WeaponTargetSystem.RAILGUN_PRIORITY_DISTANCE_M, max_angle, team)
		return WeaponTargetSystem.target_priority(victim, team) + WeaponTargetSystem.RAILGUN_COMMON_MIX * common_score

	func splits_score() -> bool:
		return true

	## The common evaluator's fixed half with `bokepowan` appended (index 3).
	func fixed(victim: PlayerTank, distance: float) -> PackedFloat64Array:
		var fixed_half: PackedFloat64Array = WeaponTargetSystem.common_fixed(victim, distance,
			WeaponTargetSystem.RAILGUN_PRIORITY_DISTANCE_M, team)
		fixed_half.append(WeaponTargetSystem.target_priority(victim, team))
		return fixed_half

	func score_fixed(fixed_half: PackedFloat64Array, angle: float) -> float:
		return fixed_half[3] + WeaponTargetSystem.RAILGUN_COMMON_MIX * WeaponTargetSystem.common_from(fixed_half, angle, max_angle)

	## [method Scorer.direction_bound_fixed] with [method score_fixed] written out in the loop, term for term.
	func direction_bound_fixed(angle: float, fixed_by_distance: Array[PackedFloat64Array]) -> float:
		var angle_term: float = (1.0 - WeaponTargetSystem.EVALUATOR_DISTANCE_WEIGHT) * absf(angle) / maxf(max_angle, 0.000001)
		var best: float = 0.0
		var i: int = fixed_by_distance.size() - 1
		while i >= 0:
			var fixed_half: PackedFloat64Array = fixed_by_distance[i]
			var common_score: float = 0.0
			if fixed_half[0] != 0.0:
				common_score = WeaponTargetSystem.EVALUATOR_BASE - (fixed_half[1] + angle_term) + fixed_half[2]
			best = maxf(fixed_half[3] + WeaponTargetSystem.RAILGUN_COMMON_MIX * common_score + penetration * best, best)
			i -= 1
		return best


## A ray processor — the RSC `Locit`: `Dapynoc` (single hit, `O/kajiz/Dapynoc.as:33-43`) or `Wega` (penetrating,
## `O/kajiz/Wega.as:41-56`), both on `Vopefow.raycast` (`O/kajiz/Vopefow.as:42-59`).
class Caster extends RefCounted:
	## How far a ray reaches, metres (already capped at [constant WeaponTargetSystem.PHYSICS_RAY_CAP_M]).
	var max_distance_m: float = 1000.0
	## `Wega`: recast from the same origin past every tank until a static hit (`Wega.as:45-53`).
	var penetrating: bool = false
	## `Vopefow.sab()`: rays leave the muzzle unless within [constant WeaponTargetSystem.SHOT_FROM_MUZZLE_DOT] of the
	## gun axis (twins only, `O/venu/Duq.as:68`).
	var from_muzzle: bool = false
	## What a ray may hit: RSC's group WEAPON (`Myw.WEAPON`, `O/kajiz/Vopefow.as:53`) — the map and every tank's
	## weapon-hit volume, turret boxes and standing wrecks included ([constant Weapon.RSC_HIT_COLLISION_MASK]).
	var collision_mask: int = Weapon.RSC_HIT_COLLISION_MASK

	func _init(reach: float = 1000.0, through: bool = false, muzzle_origin: bool = false) -> void:
		max_distance_m = minf(reach, WeaponTargetSystem.PHYSICS_RAY_CAP_M)
		penetrating = through
		from_muzzle = muzzle_origin
		collision_mask = Weapon.RSC_HIT_COLLISION_MASK

	## Where a ray along [param world_direction] starts (`Vopefow.as:45-52`).
	func origin_for(frame: WeaponTargetSystem.GunFrame, world_direction: Vector3) -> Vector3:
		if from_muzzle and world_direction.dot(frame.direction) <= WeaponTargetSystem.SHOT_FROM_MUZZLE_DOT:
			return frame.muzzle
		return frame.barrel_origin

	## The hits along [param world_direction], nearest first. Every tank hit's
	## [member WeaponTargetSystem.Hit.marginal] is the RSC `staticHit` rule (`Vopefow.as:55`); a penetrating cast
	## stops at the first static hit, which is included (`Wega.as:47-51`), and recasts from the SAME origin with
	## each tank it met filtered out (`Wega.as:45,52`; `O/zoniseg/Vakog.as`) — the whole body, both its RIDs
	## ([method PlayerTank.weapon_ray_exclude]), as the shooter's own two are from the start.
	func cast(space: PhysicsDirectSpaceState3D, frame: WeaponTargetSystem.GunFrame,
			world_direction: Vector3) -> Array[WeaponTargetSystem.Hit]:
		var line: Array[WeaponTargetSystem.Hit] = []
		if space == null or frame == null or max_distance_m <= 0.0:
			return line
		var origin: Vector3 = origin_for(frame, world_direction)
		var exclude: Array[RID] = []
		if frame.shooter != null:
			exclude.append_array(frame.shooter.weapon_ray_exclude())
		while true:
			var hit: WeaponTargetSystem.Hit = WeaponTargetSystem._cast(space, origin, world_direction,
				max_distance_m, collision_mask, exclude)
			if hit == null:
				break
			if hit.victim != null:
				hit.marginal = WeaponTargetSystem.is_marginal(space, origin, hit.point)
			line.append(hit)
			if not penetrating or hit.is_static():
				break
			exclude.append_array(hit.victim.weapon_ray_exclude())
		return line


## One RSC targeting system — a `Fetajid` with its direction calculator, ray processor and priority calculator
## (`TG/Fetajid.as:24-30`) — plus the auto-aim limits the sector pass reads from the shots-data row.
class Targeting extends RefCounted:
	var scorer: WeaponTargetSystem.Scorer = null
	var caster: WeaponTargetSystem.Caster = null
	## `Nogatomuz.fesuhum`: tanks whose bounding sphere starts farther than this are not sectored (`:54-58`).
	var max_distance_m: float = 1000.0
	## `auto_aiming_up` / `auto_aiming_down` of the row (`Nogatomuz.as:74-76`).
	var angle_up: float = 0.0
	var angle_down: float = 0.0

	## The RSC construction of [param stats]' turret, or null for a turret that does not aim with sectors.
	## [param team] is the shooter's side ("" in deathmatch).
	##
	## | turret | RSC construction | reach | scorer | caster |
	## |---|---|---|---|---|
	## | smoky | `new Qibakid(owner, weapon, 1e6 cm)` (`WP/smoky/Riqicuso.as:49,143`) | 1·10⁴ m → cap | `Jig`, fullDist `max_damage_radius` | single |
	## | thunder | `new Qibakid(…, 1e6 cm)` (`O/jihadufef/Mihadiwo.as:47,96`) | 1·10⁴ m → cap | `Jig` | single |
	## | twins | `new Qibakid(…, weakening.wyky())` + `sab()` (`O/venu/Duq.as:67-68`) | `min_damage_radius` | `Jig` | single, from the muzzle |
	## | railgun | `new Mybuwine(owner, id, weakeningCoeff)` (`O/zoniseg/Nel.as:210`; `TG/Mybuwine.as:12-17`) | 1·10⁸ m → cap | `Rarimequ`, tos `weakeningCoeff` | penetrating |
	## | shaft (quick shot) | `new Tirufyne(owner, id, 1e10 cm)` (`WP/shaft/Fofewago.as:58,184`; `TG/Tirufyne.as:12-16`) | 1·10⁸ m → cap | `Kyjojypyr` | single |
	##
	## "→ cap": [constant WeaponTargetSystem.PHYSICS_RAY_CAP_M] (O-W15). `maxAngle = max(down, up)` throughout.
	static func for_stats(stats: WeaponStats, team: String) -> WeaponTargetSystem.Targeting:
		if stats == null or not stats.is_rsc():
			return null
		var widest: float = maxf(stats.aim_angle_down, stats.aim_angle_up)
		var targeting: WeaponTargetSystem.Targeting = WeaponTargetSystem.Targeting.new()
		targeting.angle_up = stats.aim_angle_up
		targeting.angle_down = stats.aim_angle_down
		match stats.turret_id:
			"smoky", "thunder":
				targeting.max_distance_m = minf(stats.max_range_m, WeaponTargetSystem.PHYSICS_RAY_CAP_M)
				targeting.scorer = WeaponTargetSystem.CommonScorer.new(stats.max_damage_radius_m, widest, team)
				targeting.caster = WeaponTargetSystem.Caster.new(targeting.max_distance_m, false, false)
			"twins":
				targeting.max_distance_m = minf(stats.min_damage_radius_m, WeaponTargetSystem.PHYSICS_RAY_CAP_M)
				targeting.scorer = WeaponTargetSystem.CommonScorer.new(stats.max_damage_radius_m, widest, team)
				targeting.caster = WeaponTargetSystem.Caster.new(targeting.max_distance_m, false, true)
			"railgun":
				targeting.max_distance_m = minf(stats.max_range_m, WeaponTargetSystem.PHYSICS_RAY_CAP_M)
				targeting.scorer = WeaponTargetSystem.RailgunScorer.new(widest, team,
					float(stats.extras.get("weakeningCoeff", 0.0)))
				targeting.caster = WeaponTargetSystem.Caster.new(targeting.max_distance_m, true, false)
			"shaft":
				targeting.max_distance_m = minf(stats.max_range_m, WeaponTargetSystem.PHYSICS_RAY_CAP_M)
				targeting.scorer = WeaponTargetSystem.CommonScorer.new(WeaponTargetSystem.SHAFT_PRIORITY_DISTANCE_M,
					widest, team)
				targeting.caster = WeaponTargetSystem.Caster.new(targeting.max_distance_m, false, false)
			_:
				return null
		return targeting

	## `Fetajid.target` with the sector direction calculator (`O/qejoqa/Sohok.as:24-28`): sectors → split →
	## select. Null without a space or a frame.
	func target(space: PhysicsDirectSpaceState3D, frame: WeaponTargetSystem.GunFrame) -> WeaponTargetSystem.Result:
		if space == null or frame == null:
			return null
		WeaponTargetSystem.rays_cast_last_call = 0
		WeaponTargetSystem.marginal_queries_last_call = 0
		var found: Array[WeaponTargetSystem.Sector] = WeaponTargetSystem.sectors(space, frame, max_distance_m,
			angle_up, angle_down)
		var directions: Array[WeaponTargetSystem.Direction] = WeaponTargetSystem.split(frame, found, scorer)
		return WeaponTargetSystem.select(space, frame, directions, caster, scorer)


## Step 1 — `Nogatomuz.kiduzozik` (`O/qejoqa/Nogatomuz.as:34-81`): one vertical sector per other tank, in the
## order [method _tanks_around] walks them (the RSC walks its registry unsorted, `:39-46`; port as written). For a tank with
## body position `p` and bounding radius `R` ([method bound_radius]): `v = p − barrelOrigin`, `d = |v|`, edge
## distance `max(0, d − R)` (skipped beyond [param max_distance_m]); horizontal angle `α = atan2(v·navi, v·dir)`,
## vertical `β = atan2(v·up, v·dir)`, half-width `w = asin(min(R, d)/d)`; skipped when `|α| > w`; the sector is
## `[max(β − w, −angle_down), min(β + w, angle_up)]`, kept when non-empty.
##
## Which tanks: RSC's registry ([method in_registry]) — every tank of the battle but the shooter within reach, allies,
## phantoms and standing wrecks included, as `TankUsersRegistry.wakosibi()` holds live, newcome and dead users alike.
## A phantom and a wreck only ever score 0 (the evaluators score a dead tank 0, `O/johek/Kavem.as:15-22`; a phantom's
## rays pass it, its boxes being in no WEAPON group, while a wreck's stop on it), so what they change is where the
## overlap intervals split, never who scores.
static func sectors(space: PhysicsDirectSpaceState3D, frame: GunFrame, max_distance_m: float, angle_up: float,
		angle_down: float) -> Array[Sector]:
	var found: Array[Sector] = []
	sectors_last_call = 0
	if space == null or frame == null:
		return found
	var navi: Vector3 = frame.navi
	var gun: Vector3 = frame.direction
	var up: Vector3 = frame.up()
	for tank: PlayerTank in _tanks_around(space, frame):
		var v: Vector3 = body_position(tank) - frame.barrel_origin
		var d: float = v.length()
		if d <= 0.0:
			continue
		var radius: float = bound_radius(tank)
		var edge: float = maxf(0.0, d - radius)
		if edge > max_distance_m:
			continue
		var along: float = v.dot(gun)
		var horizontal: float = atan2(v.dot(navi), along)
		var vertical: float = atan2(v.dot(up), along)
		var half_width: float = asin(minf(radius, d) / d)
		if absf(horizontal) > half_width:
			continue
		var left: float = maxf(vertical - half_width, -angle_down)
		var right: float = minf(vertical + half_width, angle_up)
		if left < right:
			var sector: Sector = Sector.new()
			sector.left = left
			sector.right = right
			sector.distance = edge
			sector.tank = tank
			found.append(sector)
	sectors_last_call = found.size()
	return found


## Step 2 — `Wit.vuvesyli` (`O/reniril/Wit.as:32-61`) with its open set `Nuq` (`O/reniril/Nuq.as`): a sweep over
## the sectors in the given order that cuts the elevation range into the intervals where the same sectors overlap,
## and puts [constant SECTOR_DIRECTIONS_PER_INTERVAL] directions into each ([method _emit_interval]). Ported
## statement for statement, including what an unsorted input does to the sweep.
static func split(frame: GunFrame, found: Array[Sector], scorer: Scorer) -> Array[Direction]:
	var out: Array[Direction] = []
	directions_last_call = 0
	if frame == null or scorer == null:
		return out
	var by_right: Array[Sector] = []      # `kapo`: open sectors by right end, ascending
	var by_distance: Array[Sector] = []   # `zyqoq`: open sectors by distance, ascending
	var cursor: float = -INF
	for sector: Sector in found:
		var left: float = sector.left
		while not by_right.is_empty() and cursor < left:
			var right: float = minf(by_right[0].right, left)
			_emit_interval(frame, cursor, right, by_distance, scorer, out)
			_close_until(right, by_right, by_distance)
			cursor = right
		cursor = left
		_open(sector, by_right, by_distance)
	while not by_right.is_empty():
		var right_end: float = by_right[0].right
		_emit_interval(frame, cursor, right_end, by_distance, scorer, out)
		_close_until(right_end, by_right, by_distance)
		cursor = right_end
	directions_last_call = out.size()
	return out


## Step 3 — `Fetajid.target` (`TG/Fetajid.as:37-66`): adds the plain gun axis with bound 0, sorts best bound
## first, then casts until a direction's bound falls below the best real score; each cast is scored with
## [method Scorer.line_score] (+ its [member Direction.bonus] when above 0) and kept when it beats the best, or
## ties it on the gun axis (`angle == 0`). Nothing above 0 → the gun axis and whatever it met. Ties in the sort
## keep the input order (see [member Direction.order]).
static func select(space: PhysicsDirectSpaceState3D, frame: GunFrame, directions: Array[Direction], caster: Caster,
		scorer: Scorer) -> Result:
	var result: Result = Result.new()
	if frame == null:
		return result
	result.direction = frame.direction
	var candidates: Array[Direction] = directions.duplicate()
	candidates.append(Direction.new(frame.direction, 0.0, 0.0, 0.0))
	for i: int in candidates.size():
		candidates[i].order = i
	candidates.sort_custom(_better_bound)
	var best: float = -INF
	for candidate: Direction in candidates:
		if candidate.max_priority < best:
			break
		var line: Array[Hit] = []
		if caster != null:
			line = caster.cast(space, frame, candidate.direction)
		var score: float = scorer.line_score(candidate.angle, line) if scorer != null else 0.0
		if score > 0.0:
			score += candidate.bonus
		if score > best or (score == best and candidate.angle == 0.0):
			best = score
			result.take(candidate.direction, line, score)
	return result


## The RSC common evaluator per battle mode (`O/johek/Kavem.as:15-22` DM, `O/qasa/Nubiwywyg.as:25-33` TDM,
## `O/mujusaqim/Lib.as:34-44` CTF): `1000 − (0.65·distance/full_distance + 0.35·|angle|/max_angle)` for a live tank;
## 0 for a dead one and, when [param team] is not "", for a team-mate; +5 for the local team's flag carrier
## ([constant FLAG_CARRIER_META]). Never negative in practice: the distance term stays far below 1000.
static func common(victim: PlayerTank, distance: float, angle: float, full_distance: float, max_angle: float,
		team: String) -> float:
	if victim == null or victim.get_health() <= 0.0:
		return 0.0
	if team != "" and _same_team(victim, team):
		return 0.0
	var bonus: float = CTF_CARRIER_BONUS if team != "" and _carries_flag(victim) else 0.0
	return EVALUATOR_BASE - (EVALUATOR_DISTANCE_WEIGHT * distance / maxf(full_distance, 0.000001)
		+ (1.0 - EVALUATOR_DISTANCE_WEIGHT) * absf(angle) / maxf(max_angle, 0.000001)) + bonus


## The half of [method common] that does not depend on the angle, for [method Scorer.fixed]: `[is a target (1 or 0),
## the distance term 0.65·distance/full_distance, the flag-carrier bonus]`. [method common_from] finishes it; the two
## are [method common]'s own expression cut in two, term for term and in the same order, so the result is the same
## number bit for bit (`aim_check` compares them).
static func common_fixed(victim: PlayerTank, distance: float, full_distance: float, team: String) -> PackedFloat64Array:
	if victim == null or victim.get_health() <= 0.0:
		return PackedFloat64Array([0.0, 0.0, 0.0])
	if team != "" and _same_team(victim, team):
		return PackedFloat64Array([0.0, 0.0, 0.0])
	var bonus: float = CTF_CARRIER_BONUS if team != "" and _carries_flag(victim) else 0.0
	return PackedFloat64Array([1.0, EVALUATOR_DISTANCE_WEIGHT * distance / maxf(full_distance, 0.000001), bonus])


## [method common] from its [method common_fixed] half and the direction's [param angle].
static func common_from(fixed_half: PackedFloat64Array, angle: float, max_angle: float) -> float:
	if fixed_half[0] == 0.0:
		return 0.0
	return EVALUATOR_BASE - (fixed_half[1]
		+ (1.0 - EVALUATOR_DISTANCE_WEIGHT) * absf(angle) / maxf(max_angle, 0.000001)) + fixed_half[2]


## Railgun's `bokepowan` per battle mode (`O/johek/Mifycutez.as:14-17` DM, `O/qasa/Hysuwes.as:24-36` TDM,
## `O/mujusaqim/Nodof.as:21-37` CTF): 0 for a dead tank or a team-mate, 10 for the local team's flag carrier, else 1.
static func target_priority(victim: PlayerTank, team: String) -> float:
	if victim == null or victim.get_health() <= 0.0:
		return 0.0
	if team != "" and _same_team(victim, team):
		return 0.0
	if team != "" and _carries_flag(victim):
		return RAILGUN_CTF_CARRIER_PRIORITY
	return 1.0


## `Zicoha.fyfujuwub(a, b)` (`WP/shared/Zicoha.as:36-65`): true when static geometry touches a box of half-width
## [constant MARGINAL_HALF_WIDTH_M] across and half the segment's length along it, centred on the segment
## [param from] → [param to] and turned along it. ASSUMPTION A-12: a [BoxShape3D] of 0.13 × length × 0.13 m against
## the map layer. A tank seen past a wall corner is "marginal": it scores 0 and stops a penetrating ray.
static func is_marginal(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	if space == null:
		return false
	var segment: Vector3 = to - from
	var length: float = segment.length()
	var along: Vector3 = segment / length if length > 0.000001 else Vector3.UP
	var side: Vector3 = Vector3.UP.cross(along) if absf(along.y) < 0.99 else Vector3.RIGHT.cross(along)
	side = side.normalized()
	var across: Vector3 = side.cross(along).normalized()
	_marginal_box.size = Vector3(2.0 * MARGINAL_HALF_WIDTH_M, maxf(length, 0.0001), 2.0 * MARGINAL_HALF_WIDTH_M)
	_marginal_query.shape = _marginal_box
	_marginal_query.transform = Transform3D(Basis(side, along, across), (from + to) * 0.5)
	_marginal_query.collision_mask = STATIC_LAYER_MASK
	_marginal_query.collide_with_bodies = true
	_marginal_query.collide_with_areas = false
	marginal_queries_last_call += 1
	return not space.intersect_shape(_marginal_query, 1).is_empty()


## `Tank.wilurip()` — the tank's bounding radius `|(halfX, halfY, h/2)| + |m23|` (`Tank.as:585-588,750-756`):
## the hull's half width and half length, half the tank-box height `h` (mesh height less the 0.15 m track
## clearance, `Tank.as:504`), plus the box centre's height over the body origin (`m23 = h/2 − meshHeight/2`,
## `Cuqubyci.as:90-97`). Here: [method PlayerTank.get_hull_size], [constant PlayerTank.TRACK_CLEARANCE] (the
## same 0.15 m, `PlayerTank._apply_hull_geometry`) and the body's centre of mass, which sits where RSC's body
## origin does (mesh height / 2 above the box bottom).
static func bound_radius(tank: PlayerTank) -> float:
	var hull_size: Vector3 = tank.get_hull_size()
	var box_height: float = maxf(hull_size.y - PlayerTank.TRACK_CLEARANCE, 0.2)
	var half: Vector3 = Vector3(hull_size.x * 0.5, hull_size.z * 0.5, box_height * 0.5)
	return half.length() + absf(box_height * 0.5 - tank.center_of_mass.y)


## The tank body's state position (`Tank.qiniwu().state.position`): its centre of mass in the world.
static func body_position(tank: PlayerTank) -> Vector3:
	return tank.global_transform * tank.center_of_mass


## Every tank but the shooter that a shot in [param space] could meet — the RSC registry walk of `Nogatomuz.as:39-45`.
## The registry is the scene tree's [constant PlayerTank.TANK_GROUP], walked in tree order (RSC walks its own
## unsorted); kept are the tanks [method in_registry] keeps — live, phantom or a standing wreck, with a pose — whose world
## is [param space]'s. [method sectors] then drops a tank whose bounding sphere starts beyond the reach (`:54-58`), so no
## distance is asked here.
##
## The physics space is NOT asked for them (it was until 2026-10-04, with a sphere of the reach): Godot Physics culls a
## shape query to its first 2 048 broadphase pairs BEFORE it reads the collision mask
## (`GodotSpace3D::INTERSECTION_QUERY_MAX`), static shapes first, and a real map holds more than that within a gun's
## reach. On garadoki_summer a 300 m sphere on the tank layer came back with 2 047 map shapes filtered away and none of
## the tank 8 m ahead; 100 m still found it among 877 (measured through tools/mp_client.gd by tools/e2e_multiplayer.ps1).
## Smoky, thunder, railgun and shaft, whose reach is [constant PHYSICS_RAY_CAP_M], then found no sector
## on any real map and shot along the gun axis. tools/aim_check.gd now runs every SECTORS case in a space holding 2 304
## static shapes.
static func _tanks_around(space: PhysicsDirectSpaceState3D, frame: GunFrame) -> Array[PlayerTank]:
	var tanks: Array[PlayerTank] = []
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null or space == null:
		return tanks
	for node: Node in tree.get_nodes_in_group(PlayerTank.TANK_GROUP):
		var tank: PlayerTank = node as PlayerTank
		if tank == frame.shooter or not in_registry(tank):
			continue
		if tank.get_world_3d().direct_space_state != space:
			continue
		tanks.append(tank)
	return tanks


## RSC's registry walk (`O/qejoqa/Nogatomuz.as:39-45`, `TankUsersRegistry.wakosibi()`): every tank of the battle —
## live, phantom and dead alike — while it is on the field (a wreck until its corpse is removed, `TankModel.as:1098`);
## a [RemoteTank] only once it has a pose (ASSUMPTION A-W1: a copy with no pose has no position to sector). A phantom's
## rays pass it, a standing wreck's stop on it (its weapon-hit volume is on [constant PlayerTank.TANK_HIT_LAYER]).
static func in_registry(tank: PlayerTank) -> bool:
	if tank == null or not tank.is_inside_tree() or tank.is_off_field():
		return false
	var remote: RemoteTank = tank as RemoteTank
	return remote == null or remote.has_pose()


## `Nuq.add` (`O/reniril/Nuq.as:39-66`): inserted before the first open sector whose right end (resp. distance)
## is greater, so equal keys keep their arrival order.
static func _open(sector: Sector, by_right: Array[Sector], by_distance: Array[Sector]) -> void:
	var i: int = 0
	while i < by_right.size() and not (sector.right < by_right[i].right):
		i += 1
	by_right.insert(i, sector)
	var j: int = 0
	while j < by_distance.size() and not (sector.distance < by_distance[j].distance):
		j += 1
	by_distance.insert(j, sector)


## `Nuq.setosohuj` (`Nuq.as:68-80`): closes every open sector whose right end is at or before [param boundary].
static func _close_until(boundary: float, by_right: Array[Sector], by_distance: Array[Sector]) -> void:
	while not by_right.is_empty():
		var first: Sector = by_right[0]
		if first.right > boundary:
			break
		by_right.remove_at(0)
		by_distance.erase(first)


## `Wit.piwoqyb(a, b)` (`O/reniril/Wit.as:63-87`): [constant SECTOR_DIRECTIONS_PER_INTERVAL] directions at
## `a + (b − a)/16·(i + 0.5)`, the gun turned about `navi`, each with the bound [method Scorer.direction_bound]
## over the sectors open in the interval; the gun axis itself (angle 0) when `a ≤ 0 ≤ b`. Rotating the gun by
## each angle directly is the vector the source reaches by stepping one matrix, without its float drift.
static func _emit_interval(frame: GunFrame, a: float, b: float, by_distance: Array[Sector], scorer: Scorer,
		out: Array[Direction]) -> void:
	var step: float = (b - a) / float(SECTOR_DIRECTIONS_PER_INTERVAL)
	var angle: float = a + step * 0.5
	# The open sectors are the same for the whole interval, so a scorer that can split its score gives each sector's
	# angle-independent half once here ([method Scorer.splits_score]); the bounds are the same numbers either way.
	var split_score: bool = scorer.splits_score()
	var fixed_by_distance: Array[PackedFloat64Array] = []
	if split_score:
		for sector: Sector in by_distance:
			fixed_by_distance.append(scorer.fixed(sector.tank, sector.distance))
	for i: int in SECTOR_DIRECTIONS_PER_INTERVAL:
		out.append(Direction.new(frame.direction.rotated(frame.navi, angle), angle,
			scorer.direction_bound_fixed(angle, fixed_by_distance) if split_score
			else scorer.direction_bound(angle, by_distance)))
		angle += step
	if a <= 0.0 and 0.0 <= b:
		out.append(Direction.new(frame.direction, 0.0,
			scorer.direction_bound_fixed(0.0, fixed_by_distance) if split_score
			else scorer.direction_bound(0.0, by_distance)))


## The sort of [method select]: best bound first, input order on a tie.
static func _better_bound(a: Direction, b: Direction) -> bool:
	if a.max_priority != b.max_priority:
		return a.max_priority > b.max_priority
	return a.order < b.order


## `PlayerTank.fiveqejav` for the RSC evaluators: [param tank] is on [param team] (the [constant TEAM_META] meta).
static func _same_team(tank: PlayerTank, team: String) -> bool:
	return tank.has_meta(TEAM_META) and String(tank.get_meta(TEAM_META)) == team


## Whether [param tank] carries the LOCAL team's flag — RSC's `nir` / `naca` carrier ([constant FLAG_CARRIER_META]); a
## tank carrying the enemy team's flag is not one.
static func _carries_flag(tank: PlayerTank) -> bool:
	return bool(tank.get_meta(FLAG_CARRIER_META, false))
