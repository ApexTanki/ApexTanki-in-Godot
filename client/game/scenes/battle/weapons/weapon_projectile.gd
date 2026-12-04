class_name WeaponProjectile
extends Node3D
## The swept shell that twins and ricochet fire (docs/WEAPONS_SPEC.md §2.7 (c)): a point that flies from a start point along
## a direction at a fixed speed, sweeping the segment it is about to cross with rays before it crosses it, and telling its
## weapon what it found. It flies by the decompiled RSC client's shell classes (docs/RSC_PORT_SPEC.md §3.3 TW3, §3.9 RC5):
## twins `O/venu/Qeg.as` → `O/facod/Fiwugowyr.as` → `O/facod/Jybawabaz.as`, ricochet `O/fatik/Pizafi.as`. (Until 2026-10-19
## this node also flew the TankiVerse shell of the single-shell hammer, with a floor probe and a flat ring of eight; the hammer
## fires a volley of pellets now — [HammerWeapon], docs/WEAPONS_SPEC.md §6.9 — and that flight is gone.)
##
## It is **not** a RigidBody3D. The original's shells are `IGraphicEffect`s ticked once per rendered frame from the
## battlefield's effect list, so this integrates in [method _process] on the idle clock (docs/WEAPONS_SPEC.md §2.6), one
## frame's travel of `speed × delta` at a time (owner decision O-G4: the Godot frame clock, not RSC's 33 ms grid).
##
## Everything is metres and metres per second.
##
## It is launched by [method launch_rsc] under a turret's [Rules] ([method Rules.for_stats] gives twins' or ricochet's).
## What the rules say:
##   * a **first step** from the barrel origin to the muzzle before the first flight step — twins
##     `Jybawabaz.tagadymav` (`O/facod/Jybawabaz.as:158-203`), ricochet `Pizafi.tagadymav` / `koqotec` / `rewi`
##     (`O/fatik/Pizafi.as:365-421`): the barrel-axis ray, then a ring of radial rays around the barrel origin;
##   * the **ring** has [member Rules.ring_rays] rays — 8 for twins (`Jybawabaz.mujid`, `:244-247`), 6 for
##     ricochet (`Pizafi.bigob`, `:43`) — always at the base 2π/8 step (`Jybawabaz.as:45`), so ricochet's ring
##     covers 0°…225° only (owner decision O-W13: verbatim); its first spoke is chosen in RSC's own axes
##     (`Jybawabaz.teruw`, `:83-116`), so the covered arc is RSC's;
##   * the **marginal collider** ([method WeaponTargetSystem.is_marginal], `WP/shared/Zicoha.as`): a radial
##     tank hit counts only when not occluded (twins `O/facod/Fiwugowyr.as:56`, ricochet `Pizafi.as:160-161`);
##     twins also tests the axial hit (`Fiwugowyr.as:35`), ricochet does not (`Pizafi.as:143-147`);
##   * a radial hit is reported on the centre line abreast of the contact (`Fiwugowyr.as:58`, `Pizafi.as:160`);
##   * twins' **static impact** is pulled back 1 cm along the flight (`Fiwugowyr.as:44`, `Jybawabaz.as:181`);
##   * the **range end** (owner decision O-W14): twins dies silently when `travelled > limit`, tested after
##     the step, so the last step may overshoot (`Fiwugowyr.as:68-72,90-93`); ricochet dies silently when
##     `travelled ≥ shotDistance` at the START of a step, and a step is never cut short (`Pizafi.as:127-133`);
##   * ricochet's bounce escape is 0.1 cm (`Pizafi.sige`, `:216-221`), its last wall (`bounces ≥
##     maxRicochetCount`) explodes there, 0.1 cm off the wall (`Pizafi.as:176-182`, `kotaliqi` :198-209); the rest of the
##     frame's travel is swept again after a bounce, so a 100 m/s shell takes two walls of a corridor in one frame;
##   * the shooter: twins ignores it for the whole flight (`Jybawabaz.considerBody`, `:234-237`), ricochet
##     until its first bounce (`Pizafi.considerBody`, `:282-285`).

## The shell touched a tank. [param world_point] is the contact, [param direction] the flight
## direction at that moment (after any bounce), [param travelled_metres] the metres flown from the
## start point to the contact. The node frees itself after this.
signal hit_tank(victim: PlayerTank, world_point: Vector3, direction: Vector3, travelled_metres: float)
## The shell ended on the map. [param bounces_left] is what remained: 0 for twins, which never bounces, and for ricochet's
## last wall. The node frees itself after this.
signal hit_map(world_point: Vector3, normal: Vector3, direction: Vector3, travelled_metres: float, bounces_left: int)
## The shell mirrored off the map at [param world_point] and keeps flying along
## [param new_direction]; [param bounces_left] is what remains after this one (−1 when unlimited).
## Ricochet plays its bounce flash and bounce sound here (`RicochetShot.as:261-267`).
signal bounced(world_point: Vector3, normal: Vector3, new_direction: Vector3, bounces_left: int)
## The shell flew its whole range without touching anything. [param world_point] is where it faded. The node frees
## itself after this.
signal expired(world_point: Vector3, travelled_metres: float)

# --- The bounce ---------------------------------------------------------------------------------

## [param max_bounces] for the main client's ricochet, which has no cap: the shell dies at its range
## or on a tank and nowhere else (`RicochetShot.as:187`, `:254`). Any negative value means the same.
const UNLIMITED_BOUNCES: int = -1
## Ceiling on how many times the bounce loop may run inside one frame. The original has none
## (`RicochetShot.as:208` loops until the distance is spent) — this is an **assumption**, a guard
## against a degenerate wedge of geometry that would otherwise pin the frame; a legitimate flight
## takes two or three walls per frame at most, never dozens. Tripping it costs the rest of this
## frame's travel and a warning, nothing else.
const MAX_SWEEPS_PER_FRAME: int = 64

## Below this squared length the flight direction and world up are parallel, the node's roll has no
## solution and the previous basis is kept. The same **assumption** [MuzzleFlash] makes at the same
## size (muzzle_flash.gd:34); only a shell flying straight up or down reaches it.
const PARALLEL_EPSILON: float = 0.000001

# --- RSC shells (docs/RSC_PORT_SPEC.md §3.3, §3.9) ------------------------------------------------

## The RSC ring's angle step, whatever its ray count: `leci = 2π/8` (`O/facod/Jybawabaz.as:45`).
const RSC_RADIAL_ANGLE_STEP: float = TAU / 8.0


## The per-turret rules of the RSC shells (see the header).
class Rules extends RefCounted:
	enum Kind { TWINS, RICOCHET }

	var kind: Kind = Kind.TWINS
	## Radial rays in the ring: 8 twins (`Jybawabaz.mujid`), 6 ricochet (`Pizafi.bigob`).
	var ring_rays: int = 8
	## Whether an axial tank hit must pass the marginal collider (twins `Fiwugowyr.as:35`; ricochet does not).
	var marginal_axial: bool = true
	## How far a static impact is pulled back along the flight, metres: 1 cm for twins (`Fiwugowyr.as:44`,
	## the first step `Jybawabaz.as:181`); 0 for ricochet, which explodes off the wall instead.
	var static_pullback_m: float = 0.01
	## How far a bounced shell steps off the wall, metres: 0.1 cm (`Pizafi.sige`, `:218`).
	var bounce_escape_m: float = 0.001
	## How far off the wall the last wall's explosion stands, metres: 0.1 cm (`Pizafi.kotaliqi`, `:201`).
	var explode_offset_m: float = 0.001
	## Twins ignores its shooter for the whole flight (`Jybawabaz.considerBody`); ricochet only until it bounces.
	var ignore_shooter_whole_flight: bool = true

	## Twins: `Qeg` → `Fiwugowyr` → `Jybawabaz` (`O/venu/Qeg.as`, `O/facod/Fiwugowyr.as`, `O/facod/Jybawabaz.as`).
	static func twins() -> WeaponProjectile.Rules:
		var rules: WeaponProjectile.Rules = WeaponProjectile.Rules.new()
		rules.kind = Kind.TWINS
		rules.ring_rays = 8
		rules.marginal_axial = true
		rules.static_pullback_m = 0.01
		rules.ignore_shooter_whole_flight = true
		return rules

	## Ricochet: `Pizafi` → `Jybawabaz` (`O/fatik/Pizafi.as`).
	static func ricochet() -> WeaponProjectile.Rules:
		var rules: WeaponProjectile.Rules = WeaponProjectile.Rules.new()
		rules.kind = Kind.RICOCHET
		rules.ring_rays = 6
		rules.marginal_axial = false
		rules.static_pullback_m = 0.0
		rules.bounce_escape_m = 0.001
		rules.explode_offset_m = 0.001
		rules.ignore_shooter_whole_flight = false
		return rules

	## The rules of [param stats]' turret: twins' or ricochet's, null for any other turret (its weapon then fires no shell).
	static func for_stats(stats: WeaponStats) -> WeaponProjectile.Rules:
		if stats == null or not stats.is_rsc():
			return null
		match stats.turret_id:
			"twins":
				return twins()
			"ricochet":
				return ricochet()
		return null

## Rays cast by the most recent frame's sweep, whichever shell swept last. Diagnostic only — nothing
## in the game reads it — but it is how client/game/tools/weapon_check.gd can prove the sweep is the size
## the original's is: a twins frame that finds nothing is 1 + 8 + 1 = 10 rays, a ricochet frame
## 9 per pass of the bounce loop. A sweep that quietly grows is a frame-rate problem nobody would
## otherwise see until three shells are in the air at once.
static var rays_cast_last_call: int = 0

## An optional child the weapon attaches — the plasma ball, the shell sprite, its light, the tail.
## The projectile moves and the visual rides along; the node's −Z is the heading, so a mesh points
## down the flight and a billboard simply ignores it. Freed with the node.
var visual: Node3D = null

## Unit flight direction, world space. Mirrored at every bounce.
var _direction: Vector3 = Vector3.FORWARD
## `shotSpeed`, metres per second.
var _speed_mps: float = 0.0
## `shotRange` / `shotDistance`, metres of total path — bounces included (`RicochetShot.as:255`).
var _range_m: float = 0.0
## `shotRadius`, metres: the ring's radius and the probe's reach.
var _radius_m: float = 0.0
## How many map hits may become bounces; negative for no limit.
var _max_bounces: int = 0
## What the axial and radial rays may hit — the weapon's [method Weapon.hit_collision_mask]: RSC's WEAPON group, the map
## and every tank's weapon-hit volume, turret boxes and standing wrecks included (a collider is resolved with
## [method PlayerTank.tank_of]).
var _hit_mask: int = 0
## The shooter's own body — both its RIDs, [method Weapon.shooter_exclude]; the whole of `considerBody` — honoured
## while [member _bounces] is 0.
var _exclude: Array[RID] = []
## The empty exclusion a bounced shell casts with, kept so it is not rebuilt per ray.
var _no_exclude: Array[RID] = []
## `totalDistance`, metres flown so far.
var _travelled_m: float = 0.0
## `ricochetCount`: bounces taken so far.
var _bounces: int = 0
## `radialPoints`: the ring's eight origins in world metres, advanced in lock-step with the centre.
var _ring: PackedVector3Array = PackedVector3Array()
## One query object reused for every ray, so a ricochet frame does not allocate nine of them.
var _query: PhysicsRayQueryParameters3D = null
## Set the moment the flight is decided, so a signal handler that calls [method stop] cannot make
## the same shell finish twice.
var _finished: bool = false
## The rules of the turret that fired the shell ([method launch_rsc] always sets them).
var _rules: Rules = null
## RSC: the barrel origin the first step casts from (`hiwanu`, `Jybawabaz.rykysap` :133).
var _barrel_origin: Vector3 = Vector3.ZERO
## RSC: the first step (`kipeliri`, `Jybawabaz.as:145-156`) has not run yet.
var _first_step_pending: bool = false


## Puts an RSC shell in the air under [param parent] and returns it (docs/RSC_PORT_SPEC.md §3.3 TW3, §3.9 RC5) —
## `Jybawabaz.rykysap` (`O/facod/Jybawabaz.as:127-143`): it starts at [param muzzle] (`vegenel`) flying along
## [param direction], and its first step sweeps the barrel from [param barrel_origin] (`hiwanu`). [param speed_mps] is the
## shell's speed, [param range_metres] the flight limit (twins `min_damage_radius`, ricochet `shotDistance`),
## [param shot_radius_metres] the ring radius (`shellRadius`), [param max_bounces] ricochet's `maxRicochetCount` (0 for
## twins, [constant UNLIMITED_BOUNCES] for no cap), [param collision_mask] what the sweep may hit, [param exclude] the
## shooter's own body ([method Weapon.shooter_exclude]) and [param rules] twins' or ricochet's [Rules]. Null, with a warning, for arguments that cannot fly
## (no rules, no parent, a zero direction, a non-positive speed or range) — a weapon that fires nothing is a bug and not a case.
static func launch_rsc(parent: Node3D, barrel_origin: Vector3, muzzle: Vector3, direction: Vector3,
		speed_mps: float, range_metres: float, shot_radius_metres: float, max_bounces: int, collision_mask: int,
		exclude: Array[RID], rules: Rules) -> WeaponProjectile:
	if rules == null:
		push_warning("WeaponProjectile.launch_rsc: no rules for this shell")
		return null
	if parent == null:
		push_warning("WeaponProjectile.launch_rsc: no parent to fly under")
		return null
	if direction.length_squared() <= 0.0:
		push_warning("WeaponProjectile.launch_rsc: a zero direction")
		return null
	if speed_mps <= 0.0 or range_metres <= 0.0:
		push_warning("WeaponProjectile.launch_rsc: speed %.3f m/s over %.3f m cannot fly" % [speed_mps, range_metres])
		return null
	var shell: WeaponProjectile = WeaponProjectile.new()
	shell.name = "WeaponProjectile"
	shell._direction = direction.normalized()
	shell._speed_mps = speed_mps
	shell._range_m = range_metres
	shell._radius_m = maxf(shot_radius_metres, 0.0)
	shell._max_bounces = max_bounces
	shell._hit_mask = collision_mask
	shell._exclude = exclude
	shell._rules = rules
	shell._barrel_origin = barrel_origin
	shell._first_step_pending = true
	shell._query = PhysicsRayQueryParameters3D.new()
	shell._query.hit_back_faces = true
	# A world-space object: its position is the shell's, whatever its parent's transform is, and it
	# can be placed before the parent is in a tree. With `top_level` set, `position` IS the world
	# position, which is how the rest of this script reads it.
	shell.top_level = true
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	shell.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	shell.position = muzzle
	shell._orient()
	shell._build_rsc_ring(shell.position, shell._direction)
	parent.add_child(shell)
	return shell


## Metres flown so far, bounces included — `totalDistance` in metres.
func travelled() -> float:
	return _travelled_m


## The unit flight direction right now — after the last bounce, if there was one.
func heading() -> Vector3:
	return _direction


## Takes the shell out of the air without a word: no signal, no effect — `kill()`
## (`PlasmaShot.as:204-207`, `RicochetShot.as:361-364`), which the original calls when the battle
## unloads or the server has already resolved the shot.
func stop() -> void:
	_finished = true
	set_process(false)
	if not is_queued_for_deletion():
		queue_free()


# --- The RSC flight (docs/RSC_PORT_SPEC.md §3.3 TW3, §3.9 RC5) -----------------------------------


## One rendered frame of an RSC shell: the first step once (`Jybawabaz.runBeforePhysicsUpdate` →
## `katyhiteh`, `O/facod/Jybawabaz.as:145-165`), then the flight step of the turret's shell class.
func _process(delta: float) -> void:
	if _finished:
		return
	var space: PhysicsDirectSpaceState3D = _space()
	if space == null:
		return
	rays_cast_last_call = 0
	if _first_step_pending:
		_first_step_pending = false
		if _rsc_first_step(space) or _finished:
			return
		# Nothing on the barrel: the ring is rebuilt at the shell around the flight and a normal step runs in
		# the same tick (`Jybawabaz.katyhiteh`, :160-164).
		_build_rsc_ring(position, _direction)
	if _rules.kind == Rules.Kind.TWINS:
		_rsc_twins_step(space, delta)
	else:
		_rsc_ricochet_step(space, delta)
	if not _finished:
		_orient()


## The first step, from the barrel origin to the muzzle. True when it ended the shell.
##
## Twins, `Jybawabaz.tagadymav` (`O/facod/Jybawabaz.as:167-203`): one ray of barrel length along the barrel
## (barrel origin → muzzle, shooter filtered); a tank is a hit, anything else an impact pulled back 1 cm
## (`:176-185`); otherwise a ring around the barrel origin with the barrel as its axis, cast along the barrel,
## where only a tank counts, reported on the barrel axis (`:186-201`). The hit distance is the ray's `t`
## (`pawa`, `:264-267`), the direction the barrel's.
##
## Ricochet, `Pizafi.koqotec` (`O/fatik/Pizafi.as:374-396`): the same barrel ray; a tank is a hit at distance 0;
## a wall is the shell's last wall when the bounce count is spent (explodes, `kotaliqi`) and otherwise a bounce
## that leaves the shell ON the barrel axis with its flight mirrored (`:389-393`), after which the flight goes
## on (`return false`); with nothing on the barrel, `rewi` (`:398-421`): a ring around the barrel origin about
## the barrel axis whose rays fly along the SHOT direction, tanks only, at distance 0.
func _rsc_first_step(space: PhysicsDirectSpaceState3D) -> bool:
	var axis: Vector3 = position - _barrel_origin
	var length: float = axis.length()
	if length <= 0.000001:
		return false
	axis /= length
	var barrel: Dictionary = _cast(space, _barrel_origin, axis, length, _hit_mask, _current_exclude())
	if _rules.kind == Rules.Kind.TWINS:
		if not barrel.is_empty():
			var point: Vector3 = barrel["position"]
			var along: float = _barrel_origin.distance_to(point)
			var victim: PlayerTank = PlayerTank.tank_of(barrel["collider"])
			if victim != null:
				_rsc_end_on_tank(victim, point, axis, along)
			else:
				_rsc_end_on_map(point - axis * _rules.static_pullback_m, barrel["normal"], axis, along)
			return true
		_build_rsc_ring(_barrel_origin, axis)
		for origin: Vector3 in _ring:
			var radial: Dictionary = _cast(space, origin, axis, length, _hit_mask, _current_exclude())
			if not radial.is_empty():
				var tank: PlayerTank = PlayerTank.tank_of(radial["collider"])
				if tank != null:
					var t: float = origin.distance_to(radial["position"])
					_rsc_end_on_tank(tank, _barrel_origin + axis * t, axis, t)
					return true
		return false
	# Ricochet.
	if not barrel.is_empty():
		var point: Vector3 = barrel["position"]
		var normal: Vector3 = barrel["normal"]
		var victim: PlayerTank = PlayerTank.tank_of(barrel["collider"])
		if victim != null:
			_rsc_end_on_tank(victim, point, axis, 0.0)
			return true
		if _max_bounces >= 0 and _bounces >= _max_bounces:
			_rsc_end_on_map(point + normal * _rules.explode_offset_m, normal, _direction, _travelled_m)
			return true
		_bounces += 1
		position = point
		_rsc_bounce(normal)
		return _finished
	_build_rsc_ring(_barrel_origin, axis)
	for origin: Vector3 in _ring:
		var radial: Dictionary = _cast(space, origin, _direction, length, _hit_mask, _current_exclude())
		if not radial.is_empty():
			var tank: PlayerTank = PlayerTank.tank_of(radial["collider"])
			if tank != null:
				var t: float = origin.distance_to(radial["position"])
				_rsc_end_on_tank(tank, _barrel_origin + axis * t, axis, 0.0)
				return true
	return false


## One twins step — `Fiwugowyr.update` (`O/facod/Fiwugowyr.as:22-73`): the axial ray over this frame's travel
## (`nibovif`, :105-109) — a non-occluded tank is a hit, anything else an impact 1 cm short of the contact
## (:33-47); then the ring, where only a non-occluded tank counts, reported on the centre line (:49-66); then
## `travelled += speed·dt` and, past the limit, a silent end (:68-72, `lefy` :90-93; O-W14). The hit distance
## is `travelled + t` (`Jybawabaz.pawa`).
func _rsc_twins_step(space: PhysicsDirectSpaceState3D, delta: float) -> void:
	var length: float = _speed_mps * delta
	if length <= 0.0:
		return
	var previous: Vector3 = position
	var axial: Dictionary = _cast(space, previous, _direction, length, _hit_mask, _current_exclude())
	if not axial.is_empty():
		var point: Vector3 = axial["position"]
		var along: float = previous.distance_to(point)
		var victim: PlayerTank = PlayerTank.tank_of(axial["collider"])
		if victim != null and not (_rules.marginal_axial and WeaponTargetSystem.is_marginal(space, previous, point)):
			_finish_tank(victim, point, along)
		else:
			_finish_map(point - _direction * _rules.static_pullback_m, axial["normal"], along)
		return
	for i: int in range(_ring.size()):
		var origin: Vector3 = _ring[i]
		var radial: Dictionary = _cast(space, origin, _direction, length, _hit_mask, _current_exclude())
		if not radial.is_empty():
			var tank: PlayerTank = PlayerTank.tank_of(radial["collider"])
			if tank != null and not WeaponTargetSystem.is_marginal(space, previous, radial["position"]):
				var t: float = origin.distance_to(radial["position"])
				_finish_tank(tank, previous + _direction * t, t)
				return
		_ring[i] = origin + _direction * length
	position = previous + _direction * length
	_travelled_m += length
	if _travelled_m > _range_m:
		_finish_expired()


## One ricochet step — `Pizafi.update` (`O/fatik/Pizafi.as:118-196`): gone silently when the path is spent at
## the start (:127-131); then `shellSpeed·dt` (never cut short, :133) is swept in a loop: the axial ray (a tank
## is a hit at the contact, no marginal test, :139-148), the six radial rays up to the wall (a non-occluded tank
## counts, on the centre line, :153-171), then the wall: the last one explodes there (:176-182), any other is a
## bounce (:183-188, `sige` :216-221) and the rest of the travel is swept again.
func _rsc_ricochet_step(space: PhysicsDirectSpaceState3D, delta: float) -> void:
	if _travelled_m >= _range_m:
		_finish_expired()
		return
	var remaining: float = _speed_mps * delta
	var sweeps: int = 0
	while remaining > 0.0:
		sweeps += 1
		if sweeps > MAX_SWEEPS_PER_FRAME:
			push_warning("WeaponProjectile: %d bounces in one frame at %v, the rest of the frame is dropped" % [
				sweeps - 1, position])
			break
		var wall_at: float = -1.0
		var wall_point: Vector3 = Vector3.ZERO
		var wall_normal: Vector3 = Vector3.ZERO
		var segment: float = remaining
		var axial: Dictionary = _cast(space, position, _direction, remaining, _hit_mask, _current_exclude())
		if not axial.is_empty():
			var point: Vector3 = axial["position"]
			var along: float = position.distance_to(point)
			var victim: PlayerTank = PlayerTank.tank_of(axial["collider"])
			if victim != null:
				_finish_tank(victim, point, along)
				return
			wall_at = along
			wall_point = point
			wall_normal = axial["normal"]
			segment = along
		for i: int in range(_ring.size()):
			var origin: Vector3 = _ring[i]
			var radial: Dictionary = _cast(space, origin, _direction, segment, _hit_mask, _current_exclude())
			if not radial.is_empty():
				var t: float = origin.distance_to(radial["position"])
				var centre: Vector3 = position + _direction * t
				var tank: PlayerTank = PlayerTank.tank_of(radial["collider"])
				if tank != null and not WeaponTargetSystem.is_marginal(space, position, centre):
					_finish_tank(tank, centre, t)
					return
			_ring[i] = origin + _direction * segment
		if wall_at >= 0.0:
			_travelled_m += wall_at
			remaining -= wall_at
			if _max_bounces >= 0 and _bounces >= _max_bounces:
				position += _direction * wall_at
				_rsc_end_on_map(wall_point + wall_normal * _rules.explode_offset_m, wall_normal, _direction,
					_travelled_m)
				return
			_bounces += 1
			position += _direction * wall_at
			_rsc_bounce(wall_normal)
			if _finished:
				return
		else:
			_travelled_m += remaining
			position += _direction * remaining
			remaining = 0.0


## `Pizafi.sige` (`O/fatik/Pizafi.as:216-221`) and the bounce effects call (`vepa`, :183-187): step 0.1 cm off the
## wall, mirror the flight (`dir −= 2(dir·n)n`), rebuild the ring around it, tell the weapon.
func _rsc_bounce(normal: Vector3) -> void:
	position += normal * _rules.bounce_escape_m
	_direction = (_direction - normal * (2.0 * _direction.dot(normal))).normalized()
	_build_rsc_ring(position, _direction)
	bounced.emit(position, normal, _direction, _bounces_left())


## An RSC tank hit decided outside the per-step [method _finish_tank] (the first step): the shell stands at
## [param point], [param travelled_metres] is the distance reported (`pawa` / `zuhanizu`).
func _rsc_end_on_tank(victim: PlayerTank, point: Vector3, direction: Vector3, travelled_metres: float) -> void:
	_finished = true
	set_process(false)
	_travelled_m = travelled_metres
	position = point
	hit_tank.emit(victim, point, direction, _travelled_m)
	queue_free()


## An RSC map ending that does not add a segment of its own (the first step, ricochet's last wall).
func _rsc_end_on_map(point: Vector3, normal: Vector3, direction: Vector3, travelled_metres: float) -> void:
	_finished = true
	set_process(false)
	_travelled_m = travelled_metres
	hit_map.emit(point, normal, direction, _travelled_m, _bounces_left())
	queue_free()


## The RSC ring (`Jybawabaz.mikizimez`, `O/facod/Jybawabaz.as:214-227`): [member Rules.ring_rays] points at the
## shell radius around [param centre], the first on a perpendicular to [param axis] chosen in RSC's own axes
## (`teruw`, :83-116 — the world axis the line is least aligned with, x then y then z on ties), each next one
## turned [constant RSC_RADIAL_ANGLE_STEP] about the axis. RSC is X-right, Y-forward, Z-up; this world is
## X-right, −Z-forward, Y-up, a proper rotation of it, so the spoke is built in RSC components and turned back.
func _build_rsc_ring(centre: Vector3, axis: Vector3) -> void:
	var count: int = _rules.ring_rays
	if _ring.size() != count:
		_ring.resize(count)
	var d: Vector3 = axis.normalized()
	var rsc: Vector3 = Vector3(d.x, -d.z, d.y)
	var index: int = 0
	var smallest: float = absf(rsc.x)
	if absf(rsc.y) < smallest:
		smallest = absf(rsc.y)
		index = 1
	if absf(rsc.z) < smallest:
		index = 2
	var spoke_rsc: Vector3 = Vector3.ZERO
	match index:
		0:
			spoke_rsc = Vector3(0.0, rsc.z, -rsc.y)
		1:
			spoke_rsc = Vector3(-rsc.z, 0.0, rsc.x)
		_:
			spoke_rsc = Vector3(rsc.y, -rsc.x, 0.0)
	var spoke: Vector3 = Vector3(spoke_rsc.x, spoke_rsc.z, -spoke_rsc.y)
	spoke = spoke.normalized() * _radius_m if spoke.length_squared() > 0.0 else Vector3.ZERO
	for i: int in range(count):
		_ring[i] = centre + spoke
		spoke = spoke.rotated(d, RSC_RADIAL_ANGLE_STEP)


# --- Endings ------------------------------------------------------------------------------------


## A tank at [param point], [param along] metres down the ray that found it. The centre is moved
## abreast of the contact first (RicochetShot.as:220, :243), then the weapon is told and the node
## goes.
func _finish_tank(victim: PlayerTank, point: Vector3, along: float) -> void:
	_finished = true
	set_process(false)
	_travelled_m += along
	position += _direction * along
	hit_tank.emit(victim, point, _direction, _travelled_m)
	queue_free()


## The map at [param point] with [param normal], [param along] metres down the ray that found it.
func _finish_map(point: Vector3, normal: Vector3, along: float) -> void:
	_finished = true
	set_process(false)
	_travelled_m += along
	position += _direction * along
	hit_map.emit(point, normal, _direction, _travelled_m, _bounces_left())
	queue_free()


## The range is spent: the weapon is told with [signal expired] and may say nothing (RSC does not).
func _finish_expired() -> void:
	_finished = true
	set_process(false)
	expired.emit(position, _travelled_m)
	queue_free()


# --- Helpers ------------------------------------------------------------------------------------


## One ray of [param length] metres from [param from] along [param direction], as
## [method PhysicsDirectSpaceState3D.intersect_ray] answers it: empty when nothing was hit.
## [member PhysicsRayQueryParameters3D.hit_back_faces] is left at its default, true — the original's
## own collision primitives are unconditionally two-sided (`CollisionTriangle.as`,
## `CollisionRect.as:14`'s `twoSided = true`), and `false` here used to be a mistaken attempt at "a
## ray that starts inside a body it may hit does not report that body": that is
## [member PhysicsRayQueryParameters3D.hit_from_inside] (also left at its own default, false), and in
## any case the shooter's own tank is kept out of a hit by [member exclude], not by which faces a
## shape answers from. `hit_back_faces = false` has no effect on the convex plane/box primitives
## ([BoxShape3D] has no back face to speak of) but silently made every triangle-collision surface
## ([ConcavePolygonShape3D], `map_loader.gd`'s `_build_collision`) solid from only one approach
## direction — a shot from the other side passed clean through to whatever was behind it. Bug fixed
## 2026-09-21; the same correction was made everywhere else in this folder that builds a
## [PhysicsRayQueryParameters3D] against the map.
func _cast(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3, length: float,
		collision_mask: int, exclude: Array[RID]) -> Dictionary:
	if length <= 0.0:
		return {}
	_query.from = from
	_query.to = from + direction * length
	_query.collision_mask = collision_mask
	_query.exclude = exclude
	rays_cast_last_call += 1
	return space.intersect_ray(_query)


## `considerBody`: a twins shell ignores its shooter for the whole flight (`Jybawabaz.considerBody`,
## `O/facod/Jybawabaz.as:234-237`); a ricochet shell until its first bounce, after which the shooter is fair game
## (`Pizafi.considerBody`, `O/fatik/Pizafi.as:282-285`).
func _current_exclude() -> Array[RID]:
	if _rules.ignore_shooter_whole_flight:
		return _exclude
	return _exclude if _bounces == 0 else _no_exclude


## Bounces the shell may still take: −1 when there is no limit, else the count remaining.
func _bounces_left() -> int:
	if _max_bounces < 0:
		return UNLIMITED_BOUNCES
	return maxi(_max_bounces - _bounces, 0)


## The tank's space state, or null outside a tree — a shell parented under a node that is not in a
## tree yet simply waits.
func _space() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var world: World3D = get_world_3d()
	return world.direct_space_state if world != null else null


## Points the node's −Z down the flight line with world up as the reference, so an attached mesh
## flies nose first. A vertical flight keeps the basis it had (see [constant PARALLEL_EPSILON]).
func _orient() -> void:
	var side: Vector3 = _direction.cross(Vector3.UP)
	if side.length_squared() < PARALLEL_EPSILON:
		return
	side = side.normalized()
	var up: Vector3 = side.cross(_direction).normalized()
	basis = Basis(side, up, -_direction)

