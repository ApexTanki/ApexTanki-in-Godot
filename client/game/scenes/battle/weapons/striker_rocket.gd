class_name StrikerRocket
extends Node3D
## One striker rocket in flight (docs/STRIKER_SPEC.md section 5 "The rocket").
##
## A simulated body with finite travel time, a speed ramp and a bounded turn — not a ray, not a teleport, not a mortar arc:
##   * SPEED. `v(t) = v0 + (vmax − v0)·min(t / T, 1)`: the reported 20 m/s at launch, rising over the reported 3 s
##     acceleration phase to the modification's maximum. The curve inside the phase was not recovered; LINEAR is the
##     provisional choice ([constant StrikerProfile.COMMON] says so too), and the distance of a step is the exact integral of
##     it, so a step's length never depends on where the knee falls inside it.
##   * HEADING. A guided rocket turns toward its target's body centre by at most `turn_rate · dt` per step (45 °/s
##     reported). That is bounded pursuit — the original guidance equation was not recovered — and it is the whole of the
##     rocket's dodgeability: a target that crosses it faster than 45 °/s of line-of-sight rate is missed. It never snaps to
##     the target, never pathfinds round cover and has no gravity; an unguided rocket (a tap's) flies straight.
##   * TARGET GONE. When the target dies, leaves the battle or is freed, the guidance simply ends and the rocket flies on along
##     its last heading — policy P-GONE of the spec, an implementation choice (the brief: "do not invent automatic retargeting").
##   * COLLISION. Every step sweeps the segment it is about to cross — one axial ray against the map and tanks and a ring of
##     eight rays of the rocket's radius against tanks — so a 70 m/s rocket cannot pass through a wall or a hull between two
##     steps. The shooter's own body is skipped by the sweep (a rocket leaving a barrel starts inside its hull's neighbourhood);
##     its blast still reaches it ([StrikerWeapon]'s splash).
##   * LIFE. A rocket that has flown [member Config.max_flight_seconds] without touching anything is removed — policy P-LIFE;
##     with the 4 s of the profile a flight always ends inside the server's 5 s hit window ([constant CombatService.ShotHitWindowMs]).
##
## It integrates in [method _physics_process], on the physics clock, so its path depends only on the physics step and the
## inputs — never on the render frame rate: [method step] with the same sequence of steps gives the same path at 30, 60 or
## 144 FPS (the acceptance check strikers' `striker_check` proves it by driving [method step] directly). The transform it
## writes is physics-interpolated by the engine like every other node moved in a physics tick.
##
## What it does on contact is [method _detonate]: the explosion sprite, light, sound and mark at the point — presentation, drawn
## here by the rocket itself — and the [signal detonated] the weapon turns into splash, impulses and the report to the server.
## Applied once: [member _finished] gates it, and the node frees itself. A rocket whose weapon is freed in flight is taken out
## of the air silently ([method stop]): no burst, no report.

## The rocket touched the map or a tank. [param victim] is the tank struck (null for the map); [param normal] the surface's.
## Emitted once, followed by the node's own free.
signal detonated(rocket: StrikerRocket, point: Vector3, normal: Vector3, victim: PlayerTank, travelled_m: float)
## The rocket flew its whole life and touched nothing; [param point] is where it ended. Emitted once.
signal expired(rocket: StrikerRocket, point: Vector3, travelled_m: float)

## Rays of the tank ring: eight, like twins' shell (`WeaponProjectile.Rules.twins`).
const RING_RAYS: int = 8
## What the axial ray may hit: the map (layer 1) and the tanks (layer 2) — [constant Weapon.HIT_COLLISION_MASK].
const HIT_MASK: int = Weapon.HIT_COLLISION_MASK
## What the ring may hit: tanks only, so a ring ray that grazes a wall neither ends the flight nor makes it bounce — the rule
## of the other shells (`WeaponProjectile`, `PlasmaShot.as:138-151`).
const TANK_MASK: int = 2
## A rocket also ends on the WALL clock: its life is counted in physics steps, and a machine that steps physics slower
## than real time must not keep a rocket past the server's hit window — a hit reported later is refused — so a rocket is
## removed (silently) once this much more than its life has passed in real seconds. Policy P-LIFE.
const WALL_LIFE_SLACK_S: float = 0.75
## The explosion stands this far off the surface it met, along its normal (thunder's `lywo`, 1 cm).
const SURFACE_OFFSET_M: float = 0.01
## How far the mesh's nose is ahead of the node's origin, metres (the missile is about 1.17 m long, tail at the origin: measured,
## docs/STRIKER_SPEC.md section 3.2). The sweep covers the body, so the nose never stands inside a wall or a hull on the way to
## the explosion.
const NOSE_M: float = 1.17
## The mesh is drawn with its nose along local −Z: [method Basis.looking_at] makes −Z the heading.
## A heading within this of straight up or down uses another up vector.
const PARALLEL_EPSILON: float = 0.0001
## The flame quad's side at rest and its extra at full speed, metres, and where it sits behind the tail (local +Z).
const FLAME_SIZE_M: float = 0.75
const FLAME_SPEED_GAIN_M: float = 0.55
const FLAME_OFFSET_M: float = 0.30
## The flight loop's volume and the weapon voices' curve (provisional, like every Striker level).
const FLIGHT_VOLUME: float = 0.6
## Presentation sizes of the burst, metres.
const EXPLOSION_SIZE_M: float = 6.0
const EXPLOSION_CAMERA_OFFSET_M: float = 1.5
const EXPLOSION_VOLUME: float = 0.9
const MARK_RADIUS_M: float = 2.0
const EXPLOSION_LIGHT_OFFSET_M: float = 1.1

## One rocket's launch parameters. A weapon fills one per rocket; nothing here is read from the scene.
class Config extends RefCounted:
	var shot_effect_id: String = ""
	## The id the wire carries ([signal Weapon.shot_fired]'s companion field `rocketId`); 0 for a copy that has none.
	var rocket_id: int = 0
	## 0..3 inside a guided salvo, −1 for a tap's single rocket.
	var salvo_index: int = -1
	## True for a right-hand barrel: picks `sound_striker_hit_1` (right) or `hit_2` (left) for the impact.
	var right_side: bool = true
	## World metres: the muzzle (where the rocket appears) and the barrel origin (where the obstruction test starts).
	var muzzle: Vector3 = Vector3.ZERO
	var barrel_origin: Vector3 = Vector3.ZERO
	## World unit direction of the launch.
	var direction: Vector3 = Vector3.FORWARD
	var initial_speed_mps: float = 20.0
	var max_speed_mps: float = 55.0
	var acceleration_seconds: float = 3.0
	## Radians per second of the homing turn; 0 for an unguided rocket.
	var turn_rate: float = 0.0
	## The ring's radius, metres.
	var radius_m: float = 0.25
	var max_flight_seconds: float = 4.0
	## The tank it homes on, or null. The id is only carried for the weapon's reports.
	var target: PlayerTank = null
	var target_id: String = ""
	## The shooter's own body, skipped by the sweep.
	var exclude: Array[RID] = []
	## The weapon's smoke field (null: no trail) and the metres between puffs.
	var smoke: StrikerSmoke = null
	var smoke_spacing_m: float = 2.0
	## False for a rocket drawn with no art at all (a check that wants the bare simulation).
	var with_visuals: bool = true


## The rockets' shared missile and flame materials and flame quad (perf fix of 2026-10-17, OPTIMIZATION_RESULTS.md): every rocket built its
## own, and GraphicsSettings' node_added hook switched their texture filter right after they were assigned; a material
## variant stays compiled only while a material assigned with it is alive, so with no rocket in the air every salvo compiled
## them again (~18 ms of main thread per striker shot in tools/perf_battle). Nothing changes them per rocket (the flame is
## animated by its node's scale), so all rockets share one of each, built with the world's sampling already applied and
## kept for the session; the warm-up draws these same materials.
static var _shared_missile_material: StandardMaterial3D = null
static var _shared_flame_material: StandardMaterial3D = null
static var _shared_flame_quad: QuadMesh = null

var _config: Config = null
var _heading: Vector3 = Vector3.FORWARD
var _age: float = 0.0
var _travelled_m: float = 0.0
var _finished: bool = false
## `Time.get_ticks_msec()` at the launch, for the wall-clock end of life.
var _born_ms: int = 0
## Metres until the next smoke puff, so the spacing carries across steps.
var _smoke_to_next_m: float = 0.0
var _mesh: MeshInstance3D = null
var _flame: MeshInstance3D = null
var _flight_voice: AudioStreamPlayer3D = null
## The contact the launch found before the rocket ever moved (a barrel behind a wall): detonated by the first step.
var _blocked: Dictionary = {}
var _ray: PhysicsRayQueryParameters3D = null
var _ring: PhysicsRayQueryParameters3D = null


## The shared missile material (see [member _shared_missile_material]); rebuilt while its texture could not be read yet.
static func _shared_missile() -> StandardMaterial3D:
	if _shared_missile_material == null or _shared_missile_material.albedo_texture == null:
		_shared_missile_material = StrikerAssets.rocket_material()
	GraphicsSettings.apply_texture_sampling(_shared_missile_material)
	return _shared_missile_material


## The shared flame material (see [member _shared_missile_material]).
static func _shared_flame() -> StandardMaterial3D:
	if _shared_flame_material == null or _shared_flame_material.albedo_texture == null:
		_shared_flame_material = StrikerAssets.flame_material()
	GraphicsSettings.apply_texture_sampling(_shared_flame_material)
	return _shared_flame_material


## The flame's unit quad, shared by every rocket.
static func _shared_flame_mesh() -> QuadMesh:
	if _shared_flame_quad == null:
		_shared_flame_quad = QuadMesh.new()
		_shared_flame_quad.size = Vector2.ONE
	return _shared_flame_quad


## Puts a rocket in the air under [param parent] (the weapon field) and returns it, or null for parameters that cannot fly.
## The launch itself tests the barrel: a barrel whose muzzle is behind a wall detonates against it at once.
static func launch(parent: Node3D, config: Config) -> StrikerRocket:
	if parent == null or config == null or config.direction.length_squared() <= 0.0:
		push_warning("StrikerRocket.launch: no parent or no direction")
		return null
	if config.max_speed_mps <= 0.0 or config.initial_speed_mps <= 0.0 or config.max_flight_seconds <= 0.0:
		push_warning("StrikerRocket.launch: speed %.2f..%.2f m/s over %.2f s cannot fly" % [
			config.initial_speed_mps, config.max_speed_mps, config.max_flight_seconds])
		return null
	var rocket: StrikerRocket = StrikerRocket.new()
	rocket.name = "StrikerRocket"
	rocket._config = config
	rocket._heading = config.direction.normalized()
	rocket._ray = PhysicsRayQueryParameters3D.new()
	rocket._ray.hit_back_faces = true
	rocket._ray.exclude = config.exclude
	rocket._ring = PhysicsRayQueryParameters3D.new()
	rocket._ring.hit_back_faces = true
	rocket._ring.collision_mask = TANK_MASK
	rocket._ring.exclude = config.exclude
	# World-space and moved per physics step: a top-level node, interpolated by the engine like the rest of the field.
	rocket.top_level = true
	rocket._born_ms = Time.get_ticks_msec()
	if config.with_visuals:
		rocket._build_visuals()
	var field: WeaponField = parent as WeaponField
	if field != null:
		field.add_effect(rocket)
	else:
		parent.add_child(rocket)
	rocket.global_position = config.muzzle
	rocket._orient()
	rocket.reset_physics_interpolation()
	rocket._test_barrel()
	if config.with_visuals:
		rocket._start_flight_sound()
	return rocket


## The id the wire carries.
func rocket_id() -> int:
	return _config.rocket_id if _config != null else 0


## 0..3 in a salvo, −1 for a tap.
func salvo_index() -> int:
	return _config.salvo_index if _config != null else -1


func target_id() -> String:
	return _config.target_id if _config != null else ""


func is_right_side() -> bool:
	return _config.right_side if _config != null else true


## True while the rocket still homes on a living target.
func is_guided() -> bool:
	return _config != null and _config.turn_rate > 0.0 and _target_alive()


func heading() -> Vector3:
	return _heading


func age_seconds() -> float:
	return _age


func travelled_metres() -> float:
	return _travelled_m


func is_finished() -> bool:
	return _finished


## The speed at flight time [param age_seconds], m/s: the linear ramp.
func speed_at(age_seconds_value: float) -> float:
	return speed_at_params(age_seconds_value, _config.initial_speed_mps, _config.max_speed_mps, _config.acceleration_seconds)


## The ramp on explicit parameters (the check reads it without a node).
static func speed_at_params(age_seconds_value: float, initial: float, maximum: float, ramp_seconds: float) -> float:
	if ramp_seconds <= 0.0:
		return maximum
	return initial + (maximum - initial) * clampf(age_seconds_value / ramp_seconds, 0.0, 1.0)


## Metres flown between two flight times: the integral of the ramp, exact across its knee.
static func distance_between(age_from: float, age_to: float, initial: float, maximum: float, ramp_seconds: float) -> float:
	if age_to <= age_from:
		return 0.0
	if ramp_seconds <= 0.0:
		return maximum * (age_to - age_from)
	var distance: float = 0.0
	if age_from < ramp_seconds:
		var ramp_to: float = minf(age_to, ramp_seconds)
		var v_from: float = speed_at_params(age_from, initial, maximum, ramp_seconds)
		var v_to: float = speed_at_params(ramp_to, initial, maximum, ramp_seconds)
		distance += 0.5 * (v_from + v_to) * (ramp_to - age_from)
	if age_to > ramp_seconds:
		distance += maximum * (age_to - maxf(age_from, ramp_seconds))
	return distance


func _physics_process(delta: float) -> void:
	step(delta)


## One simulation step of [param dt] seconds: steer, move, sweep, detonate or expire. Public so a check can drive the
## rocket on a fixed clock of its own — the render frame rate is not an input anywhere in here.
func step(dt: float) -> void:
	if _finished or _config == null or dt <= 0.0:
		return
	if not _blocked.is_empty():
		var blocked_victim: Variant = _blocked.get("victim")
		_detonate(_blocked.get("point", global_position), _blocked.get("normal", -_heading),
			blocked_victim as PlayerTank if blocked_victim != null and is_instance_valid(blocked_victim) else null)
		return
	var space: PhysicsDirectSpaceState3D = _space()
	var from: Vector3 = global_position
	var age_before: float = _age
	_age += dt
	_steer(from, dt)
	var distance: float = distance_between(age_before, _age, _config.initial_speed_mps, _config.max_speed_mps,
		_config.acceleration_seconds)
	var to: Vector3 = from + _heading * distance
	if space != null:
		# The segment the BODY crosses this step: from the tail where it was to the nose where it will be. Every contact is the
		# nose's (or the body's, for a wall that was already beside it at the launch).
		var contact: Dictionary = _sweep(space, from, to + _heading * NOSE_M)
		if not contact.is_empty():
			# The nose's own path: the length of the segment ahead of where the nose stood (0 when the body was inside it).
			_travelled_m += maxf(from.distance_to(contact["point"] as Vector3) - NOSE_M, 0.0)
			_detonate(contact["point"] as Vector3, contact["normal"] as Vector3, contact.get("victim") as PlayerTank)
			return
	global_position = to
	_travelled_m += distance
	_orient()
	_lay_smoke(from, to, distance)
	_animate_flame()
	if _age >= _config.max_flight_seconds 			or float(Time.get_ticks_msec() - _born_ms) / 1000.0 >= _config.max_flight_seconds + WALL_LIFE_SLACK_S:
		_expire()


## Bounded pursuit: rotate the heading toward the target's centre by at most `turn_rate · dt`.
func _steer(from: Vector3, dt: float) -> void:
	if _config.turn_rate <= 0.0:
		return
	if not _target_alive():
		_config.target = null
		return
	var wanted: Vector3 = SplashWeapon.centre_of(_config.target) - from
	if wanted.length_squared() <= 0.000001:
		return
	_heading = turn_toward(_heading, wanted.normalized(), _config.turn_rate * dt)


## [param current] turned toward [param wanted] (both unit) by at most [param max_angle] radians: the whole of the rocket's
## guidance. Exactly [param wanted] when it is within the limit; never past it; deterministic for the antiparallel case.
static func turn_toward(current: Vector3, wanted: Vector3, max_angle: float) -> Vector3:
	var angle: float = current.angle_to(wanted)
	if angle <= max_angle or angle <= 0.0:
		return wanted
	var axis: Vector3 = current.cross(wanted)
	if axis.length_squared() <= 0.0000001:
		# Straight away from the target: any perpendicular does, and the same one every time.
		axis = current.cross(Vector3.UP)
		if axis.length_squared() <= 0.0000001:
			axis = current.cross(Vector3.RIGHT)
	return current.rotated(axis.normalized(), max_angle).normalized()


func _target_alive() -> bool:
	if _config == null or _config.target == null or not is_instance_valid(_config.target):
		return false
	var target: PlayerTank = _config.target
	return target.is_inside_tree() and target.is_alive()


## The sweep of one step: the nearest of the axial ray (map and tanks) and the ring (tanks) along `from → to`.
## Returns {point, normal, victim} — victim null for the map — or {} when the segment is clear.
func _sweep(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_distance: float = INF
	_ray.from = from
	_ray.to = to
	_ray.collision_mask = HIT_MASK
	var axial: Dictionary = space.intersect_ray(_ray)
	if not axial.is_empty():
		var axial_point: Vector3 = axial["position"]
		best_distance = from.distance_to(axial_point)
		best = {"point": axial_point, "normal": axial["normal"], "victim": axial["collider"] as PlayerTank}
	if _config.radius_m > 0.0 and to.distance_squared_to(from) > 0.0:
		var forward: Vector3 = (to - from).normalized()
		var side: Vector3 = forward.cross(Vector3.UP)
		if side.length_squared() < PARALLEL_EPSILON:
			side = forward.cross(Vector3.RIGHT)
		side = side.normalized()
		var lift: Vector3 = side.cross(forward).normalized()
		for index: int in range(RING_RAYS):
			var angle: float = TAU * float(index) / float(RING_RAYS)
			var offset: Vector3 = (side * cos(angle) + lift * sin(angle)) * _config.radius_m
			_ring.from = from + offset
			_ring.to = to + offset
			var radial: Dictionary = space.intersect_ray(_ring)
			if radial.is_empty():
				continue
			var victim: PlayerTank = radial["collider"] as PlayerTank
			if victim == null:
				continue
			var distance: float = (from + offset).distance_to(radial["position"] as Vector3)
			if distance < best_distance:
				best_distance = distance
				# The report is on the centre line abreast of the contact, like the other shells'.
				best = {"point": (radial["position"] as Vector3) - offset, "normal": radial["normal"], "victim": victim}
	return best


## A barrel behind a wall: a ray from the barrel origin to the muzzle that finds the map or a tank means the rocket was
## born inside it — it detonates there on its first step, instead of appearing on the far side of the wall. The laser's own
## visibility is a different test (the weapon's, from the `laser` marker): the central laser may see a tank while an
## offset barrel is blocked.
func _test_barrel() -> void:
	var space: PhysicsDirectSpaceState3D = _space()
	if space == null or _config.barrel_origin.distance_squared_to(_config.muzzle) <= 0.0001:
		return
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(_config.barrel_origin, _config.muzzle)
	query.collision_mask = HIT_MASK
	query.hit_back_faces = true
	query.exclude = _config.exclude
	var result: Dictionary = space.intersect_ray(query)
	if result.is_empty():
		return
	var point: Vector3 = result["position"]
	_blocked = {"point": point, "normal": result["normal"], "victim": result["collider"] as PlayerTank}
	global_position = point


func _space() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var world: World3D = get_world_3d()
	return world.direct_space_state if world != null else null


func _orient() -> void:
	var up: Vector3 = Vector3.UP
	if absf(_heading.dot(up)) > 1.0 - PARALLEL_EPSILON:
		up = Vector3.FORWARD
	global_basis = Basis.looking_at(_heading, up)


## A puff every `smoke_spacing_m` of flight, placed along the step.
func _lay_smoke(from: Vector3, to: Vector3, distance: float) -> void:
	var smoke: StrikerSmoke = _config.smoke
	if smoke == null or not is_instance_valid(smoke) or _config.smoke_spacing_m <= 0.0 or distance <= 0.0:
		return
	var along: float = _smoke_to_next_m
	var direction: Vector3 = (to - from) / distance
	while along <= distance:
		# The tail is behind the rocket's centre by about its length: the puff starts there.
		smoke.emit_puff(from + direction * along)
		along += _config.smoke_spacing_m
	_smoke_to_next_m = along - distance


func _animate_flame() -> void:
	if _flame == null:
		return
	var speed: float = speed_at(_age)
	var flicker: float = 1.0 + 0.10 * sin(_age * 55.0)
	var side: float = (FLAME_SIZE_M + FLAME_SPEED_GAIN_M * clampf(speed / maxf(_config.max_speed_mps, 0.001), 0.0, 1.0)) * flicker
	_flame.scale = Vector3(side, side, side)


func _build_visuals() -> void:
	var mesh: ArrayMesh = StrikerAssets.rocket_mesh()
	if mesh != null:
		_mesh = MeshInstance3D.new()
		_mesh.name = "Missile"
		_mesh.mesh = mesh
		_mesh.material_override = _shared_missile()
		_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mesh)
	_flame = MeshInstance3D.new()
	_flame.name = "Flame"
	_flame.mesh = _shared_flame_mesh()
	_flame.material_override = _shared_flame()
	_flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Behind the tail: the mesh's tail is at the origin and its nose toward −Z, so +Z is behind it.
	_flame.position = Vector3(0.0, 0.0, FLAME_OFFSET_M)
	add_child(_flame)
	_animate_flame_initial()


func _animate_flame_initial() -> void:
	if _flame != null:
		var side: float = FLAME_SIZE_M
		_flame.scale = Vector3(side, side, side)


## The flight loop (`sound_striker_rocket_flight`): positional, following the rocket, ended with it.
func _start_flight_sound() -> void:
	var stream: AudioStream = StrikerAssets.looping_copy(StrikerAssets.sound("rocket_flight"))
	if stream == null:
		return
	var parent: Node3D = get_parent() as Node3D
	if parent == null:
		return
	_flight_voice = WeaponAudio.play_3d(parent, stream, global_position, FLIGHT_VOLUME, 0, 0,
		WeaponAudio.NEAR_RADIUS_METRES, WeaponAudio.FAR_RADIUS_METRES, WeaponAudio.FAR_DELIMITER, self, true)


func _stop_flight_sound() -> void:
	if _flight_voice != null and is_instance_valid(_flight_voice):
		_flight_voice.queue_free()
	_flight_voice = null


## The end of a flight that touched something: the effects at the point, the signal for the weapon, the node gone.
func _detonate(point: Vector3, normal: Vector3, victim: PlayerTank) -> void:
	if _finished:
		return
	_finished = true
	var surface_normal: Vector3 = normal.normalized() if normal.length_squared() > 0.0 else -_heading
	var burst: Vector3 = point + surface_normal * SURFACE_OFFSET_M
	global_position = burst
	_stop_flight_sound()
	if _config.with_visuals:
		play_impact_effects(get_parent() as Node3D, burst, surface_normal, _config.right_side, victim == null, _config.shot_effect_id)
	detonated.emit(self, burst, surface_normal, victim, _travelled_m)
	set_physics_process(false)
	queue_free()


func _expire() -> void:
	if _finished:
		return
	_finished = true
	_stop_flight_sound()
	expired.emit(self, global_position, _travelled_m)
	set_physics_process(false)
	queue_free()


## Takes the rocket out of the air without a word (a death, a battle left): no signal, no effect.
func stop() -> void:
	_finished = true
	_stop_flight_sound()
	set_physics_process(false)
	if not is_queued_for_deletion():
		queue_free()


func _exit_tree() -> void:
	_stop_flight_sound()


## The burst at [param point]: the 8 x 4 explosion atlas once (alpha-blended, not additive), its light, the side's impact
## sound and — only where the map was struck — the mark. Static so the weapon can play the same burst for a rocket it
## detonates by other means.
static func play_impact_effects(parent: Node3D, point: Vector3, normal: Vector3, right_side: bool, on_map: bool, effect_id: String = "") -> void:
	if parent == null:
		return
	var sheet: WeaponAssets.Sheet = ShotEffects.sheet("striker", effect_id, "explosion")
	if sheet != null:
		BillboardSheet.play(parent, sheet, point, EXPLOSION_SIZE_M, EXPLOSION_CAMERA_OFFSET_M, false)
	var light: Dictionary = ShotEffects.light_animation(ShotEffects.light_id("striker", effect_id, "explosionLight", ""))
	WeaponLight.play(parent, light, _toward_camera(parent, point, EXPLOSION_LIGHT_OFFSET_M), null, Vector3.ZERO)
	var sound: AudioStream = StrikerAssets.impact_sound(right_side)
	if sound != null:
		WeaponAudio.play_3d(parent, sound, point, EXPLOSION_VOLUME, 0)
	if on_map:
		var mark: Texture2D = StrikerAssets.mark_decal()
		if mark != null:
			WeaponDecal.drop(parent, point, normal, MARK_RADIUS_M, mark, true)


## WeaponWarmup's draw of the rocket's own pipelines, behind the loading overlay, so the first rocket of a battle is not the frame
## that compiles them: the unshaded opaque missile surface, the additive camera-facing flame, the alpha-blended smoke
## multimesh with per-instance colour and the additive laser box — each a few centimetres in front of the camera. The missile
## and the flame draw the rockets' own shared materials (kept for the session, so this compile stays); the smoke and the laser
## a blank texture (a pipeline depends on the material's state, never on what the texture holds). The explosion is BillboardSheet's.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null:
		return nodes
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	var blank: Texture2D = EffectMaterial.blank_texture()

	var missile: MeshInstance3D = MeshInstance3D.new()
	missile.name = "WarmStrikerMissile"
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3.ONE * EffectMaterial.WARM_SIZE_M
	missile.mesh = box
	missile.material_override = _shared_missile()
	missile.top_level = true
	field.add_effect(missile)
	missile.global_position = spot
	nodes.append(missile)

	var flame: MeshInstance3D = MeshInstance3D.new()
	flame.name = "WarmStrikerFlame"
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE * EffectMaterial.WARM_SIZE_M
	flame.mesh = quad
	flame.material_override = _shared_flame()
	flame.top_level = true
	field.add_effect(flame)
	flame.global_position = spot
	nodes.append(flame)

	var smoke: StrikerSmoke = StrikerSmoke.create()
	field.add_effect(smoke)
	smoke.material_override = StrikerAssets.smoke_material()
	(smoke.material_override as StandardMaterial3D).albedo_texture = blank
	# The field's node stands at the warm spot and the puff at its own origin: the one draw is where the camera looks.
	smoke.global_position = spot
	smoke.emit_puff(Vector3.ZERO)
	smoke.flush()
	nodes.append(smoke)

	var beam: MeshInstance3D = MeshInstance3D.new()
	beam.name = "WarmStrikerLaser"
	var beam_box: BoxMesh = BoxMesh.new()
	beam_box.size = Vector3(0.01, 0.01, EffectMaterial.WARM_SIZE_M)
	beam.mesh = beam_box
	beam.material_override = StrikerAssets.laser_material(Color.WHITE)
	beam.top_level = true
	field.add_effect(beam)
	beam.global_position = spot
	nodes.append(beam)
	return nodes


static func _toward_camera(parent: Node3D, point: Vector3, distance: float) -> Vector3:
	var camera: Camera3D = null
	var field: WeaponField = parent as WeaponField
	if field != null:
		camera = field.active_camera()
	if camera == null and parent.is_inside_tree():
		camera = parent.get_viewport().get_camera_3d()
	if camera == null:
		return point
	return point + (camera.global_position - point).normalized() * distance
