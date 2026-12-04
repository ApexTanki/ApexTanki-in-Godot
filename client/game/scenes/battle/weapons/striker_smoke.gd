class_name StrikerSmoke
extends MultiMeshInstance3D
## One weapon's rocket smoke: a ring of camera-facing puffs drawn as ONE multimesh (docs/STRIKER_SPEC.md section 3
## "Effects"). A puff is dropped every [method spacing_m] metres of a rocket's flight — distance, not frames, so the trail
## looks the same at 30, 60 and 144 FPS and a faster rocket lays a longer, not a denser, line — and lives
## [constant LIFE_MS] milliseconds of wall time: it grows, greys and fades.
##
## The smoke is presentation only. A rocket's flight, homing and collision never read it, and switching it off
## ([method GraphicsSettings.particle_level] 0 drops the density, nothing drops the rocket) leaves the simulation as it was
## ("keep projectile simulation independent of whether smoke is visible").
##
## Provisional look (docs/STRIKER_SPEC.md: "brightness, trail density, sprite size and light timing are calibration
## work against period footage"): white/grey smoke, 0.45 m growing to 1.9 m, 55 % opaque fading to nothing.

## Puffs the ring holds. A salvo of four rockets at the densest spacing keeps well under this; the oldest is overwritten.
const MAX_PUFFS: int = 192
## How long a puff lives, milliseconds of wall time.
const LIFE_MS: float = 900.0
const START_SIZE_M: float = 0.45
const END_SIZE_M: float = 1.9
## The opacity at birth; it falls linearly to 0.
const START_ALPHA: float = 0.55
## Metres of flight between two puffs per [method GraphicsSettings.particle_level] (0 Low, 1 Medium, 2 High).
const SPACING_BY_LEVEL: Array[float] = [3.4, 2.0, 1.2]

## The birth time of each ring slot ([method Time.get_ticks_msec]), −1 for an empty one.
var _born_ms: PackedInt64Array = PackedInt64Array()
var _centres: PackedVector3Array = PackedVector3Array()
## Where the next puff goes.
var _next: int = 0
## How many slots are alive after the last update, so an empty ring costs no frame.
var _alive: int = 0
## A puff was laid since the last update: the multimesh is repacked once per frame (and when a count is asked for), not
## once per puff.
var _dirty: bool = false


## A smoke field ready to be parented to the weapon field.
static func create(effect_id: String = "") -> StrikerSmoke:
	var smoke: StrikerSmoke = StrikerSmoke.new()
	smoke.name = "StrikerSmoke"
	smoke.top_level = true
	smoke.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	smoke.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	smoke.custom_aabb = AABB(Vector3(-600.0, -200.0, -600.0), Vector3(1200.0, 600.0, 1200.0))
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	var multi: MultiMesh = MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = true
	multi.mesh = quad
	multi.instance_count = MAX_PUFFS
	multi.visible_instance_count = 0
	smoke.multimesh = multi
	smoke.material_override = StrikerAssets.smoke_material(effect_id)
	smoke._born_ms.resize(MAX_PUFFS)
	smoke._born_ms.fill(-1)
	smoke._centres.resize(MAX_PUFFS)
	smoke.set_process(false)
	return smoke


## Metres of flight between two puffs at the player's particle quality.
static func spacing_m() -> float:
	var level: int = clampi(GraphicsSettings.particle_level(), 0, SPACING_BY_LEVEL.size() - 1)
	return SPACING_BY_LEVEL[level]


## Drops one puff at [param world_point] now. The multimesh is repacked by the next frame ([method _process]); a caller that
## draws it at once (the warm-up) calls [method flush].
func emit_puff(world_point: Vector3) -> void:
	_born_ms[_next] = Time.get_ticks_msec()
	_centres[_next] = world_point
	_next = (_next + 1) % MAX_PUFFS
	_dirty = true
	if not is_processing():
		set_process(true)


## Repacks the multimesh now, for a caller that draws before the next frame.
func flush() -> void:
	_update(float(Time.get_ticks_msec()))


## How many puffs are alive (a check reads it to prove a burst leaves nothing behind).
func alive_count() -> int:
	if _dirty:
		_update(float(Time.get_ticks_msec()))
	return _alive


## Drops every puff now — leaving a battle, a death.
func clear() -> void:
	_born_ms.fill(-1)
	_alive = 0
	if multimesh != null:
		multimesh.visible_instance_count = 0
	set_process(false)


func _process(_delta: float) -> void:
	_update(float(Time.get_ticks_msec()))
	if _alive == 0:
		set_process(false)


## Rewrites every live slot for the clock at [param now_ms]: scale and colour from the puff's age, packed to the front of
## the multimesh so only live puffs are drawn.
func _update(now_ms: float) -> void:
	var multi: MultiMesh = multimesh
	if multi == null:
		return
	_dirty = false
	var written: int = 0
	for slot: int in range(MAX_PUFFS):
		var born: int = _born_ms[slot]
		if born < 0:
			continue
		var age: float = now_ms - float(born)
		if age >= LIFE_MS:
			_born_ms[slot] = -1
			continue
		var t: float = age / LIFE_MS
		var puff_size: float = lerpf(START_SIZE_M, END_SIZE_M, t)
		var puff_transform: Transform3D = Transform3D(Basis.IDENTITY.scaled(Vector3(puff_size, puff_size, puff_size)), _centres[slot])
		multi.set_instance_transform(written, puff_transform)
		var grey: float = lerpf(0.95, 0.55, t)
		multi.set_instance_color(written, Color(grey, grey, grey, START_ALPHA * (1.0 - t)))
		written += 1
	_alive = written
	multi.visible_instance_count = written
