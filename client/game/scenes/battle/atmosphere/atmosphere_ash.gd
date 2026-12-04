class_name AtmosphereAsh
extends Node3D
## The ash fall of the Halloween atmosphere: irregular burnt flakes drifting down over the WHOLE map on the shared wind.
##
## One GPUParticles3D, sized to the map (like [AutumnLeaves] and [WinterBlizzard] — a weather box that follows the
## player is visible as a box, a fall that covers the map is not) and pushed upwind by the distance the wind carries a
## flake in its life, so the upwind edge of the map is as thick as the downwind one. The count comes from the map's AREA
## (flakes per square metre), capped, and thinned by the Particles option. Roofs, bridge decks and tree crowns are
## respected by the particle heightfield the controller builds (see HalloweenAtmosphere): a flake born beneath a solid,
## or falling into one, is killed by the process shader.
##
## The same wind that bends the flames sets the drift (global shader parameter), and a gust swells it.
##
## TWO emitters share the one process and draw shader: the map-wide fall above, and a dense CAMERA-LOCAL layer — a box
## around the player, re-centred every frame, whose flakes stay where they were born once the box moves on. The map-wide
## fall alone is thin enough to be counted from any one place; the local layer is what makes ash a precipitation you stand
## in. It fades out toward the edge of its box (the draw shader's far fade), so there is no box to see, and the map-wide
## layer is still there beyond it.

const SHADER_PROCESS: String = "res://scenes/battle/atmosphere/atmo_ash_process.gdshader"
const SHADER_DRAW: String = "res://scenes/battle/atmosphere/atmo_ash.gdshader"
const TEXTURE_FLAKES: String = "res://assets/halloween_atmosphere/textures/ash_flakes.png"

## How tall the fall is (metres above the map's floor) and the flake's life, which is the time it takes to cross it.
const BAND_M: float = 20.0
const LIFETIME_S: float = 17.0
## Fall speed of an average flake, m/s: BAND_M / LIFETIME_S is a flake that reaches the ground exactly at the end of its life.
const FALL_SPEED: float = 1.15
const MIN_FLAKES: int = 600
const MAX_FLAKES: int = 30000
## What Low particles keeps.
const LOW_QUALITY_RATIO: float = 0.35
## Margin around the map, metres, for the culling box and the emit box.
const MARGIN_M: float = 30.0
## The camera-local layer: half-width of its box on the ground plane, its height, the flakes per cubic metre it holds,
## and where its flakes fade out (the edge of the box, so no edge is seen).
const NEAR_HALF_WIDTH_M: float = 26.0
const NEAR_BAND_M: float = 16.0
const NEAR_FLAKES_PER_M3: float = 0.075
const NEAR_FADE_START_M: float = 14.0
const NEAR_FADE_RANGE_M: float = 12.0
const NEAR_LIFETIME_S: float = 14.0

var _config: AtmosphereConfig = null
var _emitter: GPUParticles3D = null
var _process_material: ShaderMaterial = null
var _draw_material: ShaderMaterial = null
var _full_amount: int = 0
var _level: float = 1.0
var _box: AABB = AABB()
var _built: bool = false
var _near: GPUParticles3D = null
var _near_process: ShaderMaterial = null
var _near_full_amount: int = 0
var _floor_y: float = 0.0


## [param bounds] is the map's ground box in metres ([method MapData.ground_bounds]); an empty one falls back to a
## 120 m square about the origin. [param brightness] is how bright the moonlit flakes are (0..1).
func setup(config: AtmosphereConfig, bounds: AABB, wind: AtmosphereWind, brightness: float) -> void:
	_config = config
	_level = config.ash_level
	if not config.ash_enabled:
		return
	var span: Vector2 = Vector2(bounds.size.x, bounds.size.z)
	var centre: Vector2 = Vector2(bounds.position.x + bounds.size.x * 0.5, bounds.position.z + bounds.size.z * 0.5)
	var floor_y: float = bounds.position.y
	if span.x <= 1.0 or span.y <= 1.0:
		span = Vector2(120.0, 120.0)
		centre = Vector2.ZERO
		floor_y = 0.0
	# Upwind extension: how far the mean wind carries a flake in its life.
	var wind_direction: Vector3 = wind.direction()
	var drift: float = minf(config.wind_speed * 0.85 * LIFETIME_S, 70.0)
	var extra: Vector2 = Vector2(absf(wind_direction.x), absf(wind_direction.z)) * drift
	var box_span: Vector2 = span + extra
	var box_centre: Vector2 = centre - Vector2(wind_direction.x, wind_direction.z) * drift * 0.5
	var box_size: Vector3 = Vector3(box_span.x, BAND_M, box_span.y)
	var box_middle: Vector3 = Vector3(box_centre.x, floor_y + 0.4 + BAND_M * 0.5, box_centre.y)
	var area: float = box_span.x * box_span.y
	_full_amount = clampi(roundi(area * config.ash_density), MIN_FLAKES, MAX_FLAKES)
	_floor_y = floor_y

	_process_material = ShaderMaterial.new()
	_process_material.shader = load(SHADER_PROCESS)
	_process_material.set_shader_parameter(&"box_center", box_middle)
	_process_material.set_shader_parameter(&"box_size", box_size)
	_process_material.set_shader_parameter(&"fall_speed", FALL_SPEED * config.ash_fall_speed)
	_process_material.set_shader_parameter(&"size_min", 0.10 * config.ash_size)
	_process_material.set_shader_parameter(&"size_max", 0.28 * config.ash_size)

	_draw_material = ShaderMaterial.new()
	_draw_material.shader = load(SHADER_DRAW)
	if ResourceLoader.exists(TEXTURE_FLAKES):
		_draw_material.set_shader_parameter(&"flakes", load(TEXTURE_FLAKES))
	_draw_material.set_shader_parameter(&"tint", config.ash_color)
	_draw_material.set_shader_parameter(&"opacity", config.ash_opacity)
	_draw_material.set_shader_parameter(&"brightness", brightness)
	_draw_material.set_shader_parameter(&"ember_share", config.ash_ember_share)

	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	_emitter = GPUParticles3D.new()
	_emitter.name = "AshFall"
	_emitter.amount = _full_amount
	_emitter.lifetime = LIFETIME_S
	_emitter.preprocess = LIFETIME_S
	_emitter.explosiveness = 0.0
	_emitter.randomness = 0.15
	_emitter.fixed_fps = 0
	_emitter.local_coords = false
	_emitter.draw_order = GPUParticles3D.DRAW_ORDER_INDEX
	_emitter.process_material = _process_material
	_emitter.draw_pass_1 = quad
	_emitter.material_override = _draw_material
	_emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box = AABB(box_middle - box_size * 0.5 - Vector3(MARGIN_M, 4.0, MARGIN_M),
		box_size + Vector3(MARGIN_M * 2.0, 8.0 + drift * 0.0, MARGIN_M * 2.0))
	_emitter.visibility_aabb = _box
	add_child(_emitter)
	_emitter.emitting = true
	_build_near(config, quad, brightness)
	_built = true
	apply_quality()
	GraphicsSettings.changed.connect(apply_quality)


## The camera-local layer: the same shaders, a box that is moved onto the camera every frame by [method update].
func _build_near(config: AtmosphereConfig, quad: QuadMesh, brightness: float) -> void:
	if OS.get_environment("atmosphere_debug_collision") == "1":
		_process_material.set_shader_parameter(&"debug_collision", true)
	_near_process = _process_material.duplicate() as ShaderMaterial
	_near_process.set_shader_parameter(&"box_size", Vector3(NEAR_HALF_WIDTH_M * 2.0, NEAR_BAND_M, NEAR_HALF_WIDTH_M * 2.0))
	var near_draw: ShaderMaterial = _draw_material.duplicate() as ShaderMaterial
	near_draw.set_shader_parameter(&"far_fade_start", NEAR_FADE_START_M)
	near_draw.set_shader_parameter(&"far_fade_range", NEAR_FADE_RANGE_M)
	near_draw.set_shader_parameter(&"near_fade_start", 0.7)
	near_draw.set_shader_parameter(&"near_fade_range", 1.5)
	near_draw.set_shader_parameter(&"brightness", brightness)
	_near_full_amount = clampi(roundi(pow(NEAR_HALF_WIDTH_M * 2.0, 2.0) * NEAR_BAND_M * NEAR_FLAKES_PER_M3 * config.ash_density / 0.22), 200, 4000)
	_near = GPUParticles3D.new()
	_near.name = "AshNear"
	_near.amount = _near_full_amount
	_near.lifetime = NEAR_LIFETIME_S
	_near.preprocess = 0.0
	_near.explosiveness = 0.0
	_near.randomness = 0.2
	_near.fixed_fps = 0
	_near.local_coords = false
	_near.draw_order = GPUParticles3D.DRAW_ORDER_INDEX
	_near.process_material = _near_process
	_near.draw_pass_1 = quad
	_near.material_override = near_draw
	_near.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Flakes born in the box live on after it has moved, so the culling box is the whole map, as for the wide layer.
	_near.visibility_aabb = _box
	add_child(_near)
	_near.emitting = true


## Re-centres the camera-local layer on [param eye] (one uniform write a frame).
func update(eye: Vector3) -> void:
	if _near_process == null:
		return
	_near_process.set_shader_parameter(&"box_center", Vector3(eye.x, _floor_y + 0.4 + NEAR_BAND_M * 0.5, eye.z))


func is_built() -> bool:
	return _built


## 0..2: scales how much ash falls.
func set_level(value: float) -> void:
	_level = clampf(value, 0.0, 2.0)
	if _built:
		apply_quality()


func apply_quality() -> void:
	if not _built:
		return
	var full: bool = GraphicsSettings.soft_particles_enabled()
	# `amount` is the count at level 1; a level above 1 is bought with a larger amount on the next battle's setup — at run
	# time the ratio is clamped to 1, so the slider thins the fall and never reseeds it.
	var ratio: float = (1.0 if full else LOW_QUALITY_RATIO) * clampf(_level, 0.0, 1.0)
	_emitter.visible = _level > 0.01
	_emitter.amount_ratio = maxf(ratio, 0.001)
	if _near != null:
		_near.visible = _level > 0.01
		_near.amount_ratio = maxf(ratio, 0.001)


## The ash's colour and opacity for the look in use, e.g. when the moonlight changes.
func set_brightness(value: float) -> void:
	if _draw_material != null:
		_draw_material.set_shader_parameter(&"brightness", value)
	if _near != null:
		(_near.material_override as ShaderMaterial).set_shader_parameter(&"brightness", value)


## For the checks: the flakes the two layers hold at full strength and whether they are drawn.
func budget() -> Dictionary:
	if not _built:
		return {}
	return {
		"wide": _full_amount, "near": _near_full_amount, "visible": _emitter.visible,
		"wide_ratio": _emitter.amount_ratio, "near_ratio": _near.amount_ratio if _near != null else 0.0,
	}


func report_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	if not _built:
		lines.append("ash: not built (enabled=%s)" % (_config.ash_enabled if _config != null else false))
		return lines
	lines.append("ash: %d flakes x ratio %.2f = %d, density %.2f/m2, band %.0f m, lifetime %.0f s, box %.0f x %.0f m at %s" % [
		_full_amount, _emitter.amount_ratio, roundi(float(_full_amount) * _emitter.amount_ratio), _config.ash_density, BAND_M,
		LIFETIME_S, _box.size.x - MARGIN_M * 2.0, _box.size.z - MARGIN_M * 2.0, _box.get_center()])
	lines.append("ash near: %d flakes x ratio %.2f, %.0f m box, fades at %.0f m" % [_near_full_amount, _near.amount_ratio,
		NEAR_HALF_WIDTH_M * 2.0, NEAR_FADE_START_M])
	return lines
