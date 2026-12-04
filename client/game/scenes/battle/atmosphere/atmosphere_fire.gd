class_name AtmosphereFire
extends Node3D
## The burning forest of the Halloween atmosphere (docs/HALLOWEEN_ATMOSPHERE.md): flames, embers, smoke, heat shimmer and
## the firelight of the trees the map's `<fire>` block names. It is built from layers, each one cheap and each doing a job
## a particle dot cannot:
##
##   sheets    a MultiMesh of vertical flame sheets, three crossed per tree (atmo_flame_sheet.gdshader): the body of the
##             blaze, an animated flame made from the noise texture, bent downwind by the shared wind
##   tongues   billboarded licks of flame from a 16-silhouette atlas, born in the crowns and rising (GPU particles)
##   embers    sparks lifted by the heat and carried far downwind
##   smoke     one plume per tree: buoyancy that fades with age, a wind that grows with height, puffs that widen and
##             thin out to nothing high up — born overlapping, so a plume is one connected column (GPU particles)
##   haze      a few screen-space shimmer quads over the blazes (High particles only)
##   lights    a small pool of OmniLight3D handed to the sources nearest the camera, flickering; budgeted by the
##             Lighting option (GraphicsSettings.register_effect_light)
##
## Every particle is born on one of at most [constant AtmosphereConfig.MAX_FIRE_SOURCES] sources held in two uniform
## arrays, so the three particle layers are THREE draw calls for the whole forest however many trees burn.
##
## Bounds: counts are fixed by the source count and the quality tier, never by what is on screen; the light pool is
## [member AtmosphereConfig.fire_max_lights] and the Lighting budget; transparent overdraw is held down by per-puff
## alpha, near fades and soft particles.

const SHADER_SHEET: String = "res://scenes/battle/atmosphere/atmo_flame_sheet.gdshader"
const SHADER_PROCESS: String = "res://scenes/battle/atmosphere/atmo_fire_process.gdshader"
const SHADER_TONGUE: String = "res://scenes/battle/atmosphere/atmo_flame_tongue.gdshader"
const SHADER_EMBER: String = "res://scenes/battle/atmosphere/atmo_ember.gdshader"
const SHADER_SMOKE: String = "res://scenes/battle/atmosphere/atmo_smoke.gdshader"
const SHADER_HAZE: String = "res://scenes/battle/atmosphere/atmo_heat_haze.gdshader"
const TEXTURE_FLAME_NOISE: String = "res://assets/halloween_atmosphere/textures/flame_noise.png"
const TEXTURE_TONGUES: String = "res://assets/halloween_atmosphere/textures/flame_tongues.png"
const TEXTURE_PUFFS: String = "res://assets/halloween_atmosphere/textures/smoke_puffs.png"

## The visibility layer the map's geometry is put on for the particle heightfield. Nothing of the fire is on it.
const SHEETS_PER_TREE: int = 3
const TONGUES_PER_SOURCE: int = 14
const EMBERS_PER_SOURCE: int = 24
const SMOKE_PUFFS_PER_SECOND: float = 2.0
const MAX_TONGUES: int = 700
const MAX_EMBERS: int = 1200
const MAX_SMOKE: int = 2000
const TONGUE_LIFETIME_S: float = 1.15
const EMBER_LIFETIME_S: float = 4.2
const SMOKE_LIFETIME_MIN_S: float = 8.0
const SMOKE_LIFETIME_MAX_S: float = 20.0
## What Low particles keeps of each layer's count.
const LOW_QUALITY_RATIO: float = 0.45
## A firelight is assigned to the nearest source again at most this often, and fades over this long.
const LIGHT_REASSIGN_SECONDS: float = 0.35
const LIGHT_FADE_PER_SECOND: float = 2.5

var _config: AtmosphereConfig = null
var _wind: AtmosphereWind = null
## metres: [{ position: Vector3 (the foot), height, radius, scale }]
var _sources: Array[Dictionary] = []
var _level: float = 1.0
var _smoke_level: float = 1.0
var _sheets: MultiMeshInstance3D = null
var _sheet_material: ShaderMaterial = null
var _tongues: GPUParticles3D = null
var _embers: GPUParticles3D = null
var _smoke: GPUParticles3D = null
var _haze: MultiMeshInstance3D = null
var _lights: Array[OmniLight3D] = []
## Per light: { source: int (-1 none), level: float, base: float, phase: float }
var _light_state: Array[Dictionary] = []
var _since_reassign: float = 0.0
## How many of the pool the Lighting option and the fire level let burn.
var _allowed_lights: int = 0
var _clock: float = 0.0
var _smoke_lifetime: float = SMOKE_LIFETIME_MAX_S
var _built: bool = false


## [param config] supplies the sources and the look, [param units_to_meters] converts the XML's centimetres,
## [param wind] is the shared wind (its global shader parameter must already exist).
func setup(config: AtmosphereConfig, units_to_meters: float, wind: AtmosphereWind) -> void:
	_config = config
	_wind = wind
	_level = config.fire_level
	_sources.clear()
	for entry: Dictionary in config.fire_sources:
		_sources.append({
			"position": TankiSpace.to_godot_position(entry["position"], units_to_meters),
			"height": float(entry["height"]), "radius": float(entry["radius"]), "scale": float(entry["scale"]),
		})
	if _sources.is_empty() or not config.fire_enabled:
		return
	_build()
	_built = true
	apply_quality()
	GraphicsSettings.changed.connect(apply_quality)


func is_built() -> bool:
	return _built


func source_count() -> int:
	return _sources.size()


## Changes the fire's strength (0..2): the flame brightness, the particle counts and the light.
func set_level(value: float) -> void:
	_level = clampf(value, 0.0, 2.0)
	if _built:
		apply_quality()


## The smoke's own strength (0..2), separate from the fire's: how many puffs a plume is made of.
func set_smoke_level(value: float) -> void:
	_smoke_level = clampf(value, 0.0, 2.0)
	if _built:
		apply_quality()


## Counts and layers follow the player's Particles and Lighting options and the level above. Every emitter keeps its full
## count in `amount` (changing it would reseed the layer) and thins itself with `amount_ratio`.
func apply_quality() -> void:
	if not _built:
		return
	var full: bool = GraphicsSettings.soft_particles_enabled()
	var ratio: float = (1.0 if full else LOW_QUALITY_RATIO) * clampf(_level, 0.0, 1.0)
	var visible_layers: bool = _level > 0.01
	for emitter: GPUParticles3D in [_tongues, _embers]:
		emitter.visible = visible_layers
		emitter.amount_ratio = maxf(ratio, 0.001)
	var smoke_ratio: float = (1.0 if full else LOW_QUALITY_RATIO) * clampf(_smoke_level, 0.0, 1.0)
	_smoke.visible = _smoke_level > 0.01 and _config.smoke_enabled
	_smoke.amount_ratio = maxf(smoke_ratio, 0.001)
	_sheets.visible = visible_layers
	_sheet_material.set_shader_parameter(&"intensity", clampf(_level, 0.0, 1.4))
	if _haze != null:
		_haze.visible = visible_layers and GraphicsSettings.particle_level() >= SettingsStore.QUALITY_HIGH \
			and _config.fire_heat_haze
	var budget: int = GraphicsSettings.EFFECT_LIGHT_BUDGETS[GraphicsSettings.lighting_level()]
	_allowed_lights = mini(_config.fire_max_lights, maxi(budget, 0)) if _level > 0.01 else 0
	# Developer switch: the environment variable atmosphere_fire_layers=<letters> keeps only those layers (s sheets, t tongues, e embers, m smoke,
	# h haze, l lights) so an artifact can be pinned to its layer. Unset = everything.
	var only: String = OS.get_environment("atmosphere_fire_layers")
	if not only.is_empty():
		_sheets.visible = _sheets.visible and only.contains("s")
		_tongues.visible = _tongues.visible and only.contains("t")
		_embers.visible = _embers.visible and only.contains("e")
		_smoke.visible = _smoke.visible and only.contains("m")
		if _haze != null:
			_haze.visible = _haze.visible and only.contains("h")
		if not only.contains("l"):
			_allowed_lights = 0


## One call per frame from the controller: advances the light flicker and (a few times a second) hands the lights to
## the sources nearest the camera. The particle layers need no per-frame work: they run on the GPU off the shared wind.
func update(delta: float, eye: Vector3) -> void:
	if not _built:
		return
	_clock += delta
	_since_reassign += delta
	if _since_reassign >= LIGHT_REASSIGN_SECONDS:
		_since_reassign = 0.0
		_assign_lights(eye)
	for index: int in _lights.size():
		var state: Dictionary = _light_state[index]
		var light: OmniLight3D = _lights[index]
		var wanted: float = 1.0 if (int(state["source"]) >= 0 and int(state["pending"]) < 0) else 0.0
		state["level"] = move_toward(float(state["level"]), wanted, LIGHT_FADE_PER_SECOND * delta)
		if float(state["level"]) <= 0.001:
			light.visible = false
			if int(state["pending"]) >= 0:
				state["source"] = int(state["pending"])
				state["pending"] = -1
				_place_light(index)
			continue
		light.visible = true
		var phase: float = float(state["phase"])
		var flicker: float = 0.74 + 0.26 * sin(_clock * (9.0 + phase) + phase * 40.0) * sin(_clock * 3.3 + phase * 7.0) \
			+ 0.10 * sin(_clock * 17.0 + phase * 90.0)
		flicker *= 0.94 + 0.2 * _wind.gust()
		light.light_energy = _config.fire_light_energy * float(state["level"]) * clampf(flicker, 0.3, 1.25) \
			* clampf(_level, 0.0, 1.5)


## For the checks: the particles the three layers hold at full strength, the sheet and light counts, and what is switched on.
func budget() -> Dictionary:
	if not _built:
		return {}
	return {
		"tongues": _tongues.amount, "embers": _embers.amount, "smoke": _smoke.amount, "sheets": _sheets.multimesh.instance_count,
		"lights": _lights.size(), "sources": _sources.size(),
		"tongues_visible": _tongues.visible, "embers_visible": _embers.visible, "smoke_visible": _smoke.visible,
		"sheets_visible": _sheets.visible, "haze_visible": _haze != null and _haze.visible,
		"allowed_lights": _allowed_lights,
	}


## For tools: what the fire is doing.
func report_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	if not _built:
		lines.append("fire: not built (%d sources, enabled=%s)" % [_sources.size(), _config.fire_enabled if _config != null else false])
		return lines
	lines.append("fire: %d sources, level %.2f, smoke lifetime %.1f s" % [_sources.size(), _level, _smoke_lifetime])
	for pair: Array in [["tongues", _tongues], ["embers", _embers], ["smoke", _smoke]]:
		var emitter: GPUParticles3D = pair[1]
		lines.append("  %s: amount %d x ratio %.2f = %d particles, lifetime %.1f s" % [pair[0], emitter.amount,
			emitter.amount_ratio, roundi(float(emitter.amount) * emitter.amount_ratio), emitter.lifetime])
	lines.append("  sheets: %d instances, haze: %s" % [_sheets.multimesh.instance_count, _haze != null and _haze.visible])
	var lit: int = 0
	for state: Dictionary in _light_state:
		if float(state["level"]) > 0.01:
			lit += 1
	lines.append("  lights: %d of %d lit" % [lit, _lights.size()])
	return lines


# --- Building ---------------------------------------------------------------------------------------


func _build() -> void:
	var noise: Texture2D = _texture(TEXTURE_FLAME_NOISE)
	var tongues: Texture2D = _texture(TEXTURE_TONGUES)
	var puffs: Texture2D = _texture(TEXTURE_PUFFS)
	var bounds: AABB = _world_bounds()
	var count: int = _sources.size()
	var arrays: Dictionary = _source_arrays()

	# Flame sheets: SHEETS_PER_TREE crossed vertical quads per tree, one MultiMesh.
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	quad.center_offset = Vector3(0.0, 0.5, 0.0)
	var multimesh: MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = quad
	multimesh.instance_count = count * SHEETS_PER_TREE
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20161031
	for tree: int in count:
		var source: Dictionary = _sources[tree]
		var height: float = float(source["height"])
		var radius: float = float(source["radius"])
		var blaze: float = float(source["scale"]) * _config.fire_flame_scale
		var seed_value: float = rng.randf()
		var yaw: float = rng.randf() * PI
		for sheet: int in SHEETS_PER_TREE:
			var angle: float = yaw + float(sheet) * PI / float(SHEETS_PER_TREE)
			var width: float = radius * 2.05 * blaze
			var sheet_height: float = height * 0.78 * blaze
			var basis: Basis = Basis(Vector3.UP, angle).scaled(Vector3(width, sheet_height, 1.0))
			var origin: Vector3 = (source["position"] as Vector3) + Vector3(0.0, height * 0.13, 0.0)
			multimesh.set_instance_transform(tree * SHEETS_PER_TREE + sheet, Transform3D(basis, origin))
			multimesh.set_instance_custom_data(tree * SHEETS_PER_TREE + sheet,
				Color(fposmod(seed_value + float(sheet) * 0.31, 1.0), 0.9 + rng.randf() * 0.25, rng.randf(), height * blaze))
	_sheet_material = ShaderMaterial.new()
	_sheet_material.shader = load(SHADER_SHEET)
	_sheet_material.set_shader_parameter(&"flame_noise", noise)
	_sheets = MultiMeshInstance3D.new()
	_sheets.name = "FlameSheets"
	_sheets.multimesh = multimesh
	_sheets.material_override = _sheet_material
	_sheets.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sheets.custom_aabb = bounds
	add_child(_sheets)

	# Tongues, embers, smoke: GPU particles at the origin (their positions are world coordinates).
	var tongue_quad: QuadMesh = QuadMesh.new()
	tongue_quad.size = Vector2.ONE
	tongue_quad.center_offset = Vector3(0.0, 0.5, 0.0)
	var tongue_material: ShaderMaterial = ShaderMaterial.new()
	tongue_material.shader = load(SHADER_TONGUE)
	tongue_material.set_shader_parameter(&"tongues", tongues)
	_tongues = _emitter("FlameTongues", 0, clampi(count * TONGUES_PER_SOURCE, 24, MAX_TONGUES), TONGUE_LIFETIME_S,
		tongue_quad, tongue_material, bounds, arrays, GPUParticles3D.DRAW_ORDER_INDEX)

	var dot_quad: QuadMesh = QuadMesh.new()
	dot_quad.size = Vector2.ONE
	var ember_material: ShaderMaterial = ShaderMaterial.new()
	ember_material.shader = load(SHADER_EMBER)
	_embers = _emitter("Embers", 1, clampi(count * EMBERS_PER_SOURCE, 48, MAX_EMBERS), EMBER_LIFETIME_S,
		dot_quad, ember_material, bounds, arrays, GPUParticles3D.DRAW_ORDER_INDEX)

	_smoke_lifetime = clampf(_config.smoke_height / maxf(_config.smoke_rise * 0.8, 0.1), SMOKE_LIFETIME_MIN_S, SMOKE_LIFETIME_MAX_S)
	var puff_quad: QuadMesh = QuadMesh.new()
	puff_quad.size = Vector2.ONE
	var smoke_material: ShaderMaterial = ShaderMaterial.new()
	smoke_material.shader = load(SHADER_SMOKE)
	smoke_material.set_shader_parameter(&"puffs", puffs)
	var smoke_amount: int = clampi(roundi(float(count) * SMOKE_PUFFS_PER_SECOND * _smoke_lifetime), 40, MAX_SMOKE)
	_smoke = _emitter("Smoke", 2, smoke_amount, _smoke_lifetime, puff_quad, smoke_material, bounds, arrays,
		GPUParticles3D.DRAW_ORDER_VIEW_DEPTH)
	var process_smoke: ShaderMaterial = _smoke.process_material as ShaderMaterial
	process_smoke.set_shader_parameter(&"rise", _config.smoke_rise)
	process_smoke.set_shader_parameter(&"spread", _config.smoke_spread)
	process_smoke.set_shader_parameter(&"plume_height", _config.smoke_height)
	process_smoke.set_shader_parameter(&"opacity", _config.smoke_opacity * 0.62 if _config.smoke_enabled else 0.0)
	smoke_material.set_shader_parameter(&"soot_color", _config.smoke_color)

	# Heat shimmer: one billboard quad over each blaze.
	var haze_mesh: QuadMesh = QuadMesh.new()
	haze_mesh.size = Vector2.ONE
	var haze_multimesh: MultiMesh = MultiMesh.new()
	haze_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	haze_multimesh.use_custom_data = true
	haze_multimesh.mesh = haze_mesh
	haze_multimesh.instance_count = count
	for tree: int in count:
		var source: Dictionary = _sources[tree]
		var height: float = float(source["height"])
		var radius: float = float(source["radius"])
		var extent: Vector3 = Vector3(radius * 3.6, height * 1.25, 1.0)
		var origin: Vector3 = (source["position"] as Vector3) + Vector3(0.0, height * 0.85, 0.0)
		haze_multimesh.set_instance_transform(tree, Transform3D(Basis.IDENTITY.scaled(extent), origin))
		haze_multimesh.set_instance_custom_data(tree, Color(rng.randf(), 0.0, 0.0, 0.0))
	var haze_material: ShaderMaterial = ShaderMaterial.new()
	haze_material.shader = load(SHADER_HAZE)
	haze_material.set_shader_parameter(&"flame_noise", noise)
	# Drawn BEFORE the flames, smoke and embers: it re-reads the frame as it was before any transparent layer, so
	# anything drawn first would be overwritten by it.
	haze_material.render_priority = -20
	_haze = MultiMeshInstance3D.new()
	_haze.name = "HeatHaze"
	_haze.multimesh = haze_multimesh
	_haze.material_override = haze_material
	_haze.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_haze.custom_aabb = bounds
	add_child(_haze)

	_build_lights()


func _emitter(node_name: String, role: int, amount: int, lifetime: float, mesh: Mesh, material: ShaderMaterial,
		bounds: AABB, arrays: Dictionary, order: GPUParticles3D.DrawOrder) -> GPUParticles3D:
	var process_material: ShaderMaterial = ShaderMaterial.new()
	process_material.shader = load(SHADER_PROCESS)
	process_material.set_shader_parameter(&"role", role)
	process_material.set_shader_parameter(&"source_count", _sources.size())
	process_material.set_shader_parameter(&"fire_src", arrays["src"])
	process_material.set_shader_parameter(&"fire_dim", arrays["dim"])
	process_material.set_shader_parameter(&"flame_scale", _config.fire_flame_scale)
	var emitter: GPUParticles3D = GPUParticles3D.new()
	emitter.name = node_name
	emitter.amount = amount
	emitter.lifetime = lifetime
	emitter.preprocess = lifetime
	emitter.explosiveness = 0.0
	emitter.randomness = 1.0
	emitter.fixed_fps = 0
	emitter.local_coords = false
	emitter.draw_order = order
	emitter.process_material = process_material
	emitter.draw_pass_1 = mesh
	emitter.material_override = material
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emitter.visibility_aabb = bounds
	add_child(emitter)
	emitter.emitting = true
	return emitter


## The two uniform arrays every particle layer reads its sources from, padded to the shader's 48.
func _source_arrays() -> Dictionary:
	var src: PackedVector4Array = PackedVector4Array()
	var dim: PackedVector4Array = PackedVector4Array()
	src.resize(AtmosphereConfig.MAX_FIRE_SOURCES)
	dim.resize(AtmosphereConfig.MAX_FIRE_SOURCES)
	for index: int in _sources.size():
		var source: Dictionary = _sources[index]
		var foot: Vector3 = source["position"]
		src[index] = Vector4(foot.x, foot.y, foot.z, float(source["scale"]))
		dim[index] = Vector4(float(source["height"]), float(source["radius"]), 0.0, 0.0)
	return { "src": src, "dim": dim }


## The world box that holds every flame and the whole of every plume: the sources' spread plus how far the wind can
## carry a puff in its life, and the plume's height. Used as the culling box of every layer.
func _world_bounds() -> AABB:
	var low: Vector3 = Vector3(INF, INF, INF)
	var high: Vector3 = Vector3(-INF, -INF, -INF)
	for source: Dictionary in _sources:
		var foot: Vector3 = source["position"]
		low = low.min(foot)
		high = high.max(foot)
	var drift: float = 18.0 + _config.wind_speed * 2.2 * SMOKE_LIFETIME_MAX_S
	low -= Vector3(drift, 8.0, drift)
	high += Vector3(drift, _config.smoke_height + 16.0, drift)
	return AABB(low, high - low)


func _build_lights() -> void:
	var count: int = clampi(_config.fire_max_lights, 0, 16)
	for index: int in count:
		var light: OmniLight3D = OmniLight3D.new()
		light.name = "FireLight%d" % index
		light.light_color = _config.fire_light_color
		light.light_energy = 0.0
		light.omni_range = _config.fire_light_range
		light.omni_attenuation = 1.4
		light.light_specular = 0.2
		light.shadow_enabled = false
		light.visible = false
		add_child(light)
		GraphicsSettings.register_effect_light(light, false)
		_lights.append(light)
		_light_state.append({ "source": -1, "pending": -1, "level": 0.0, "phase": float(index) * 1.7 + 0.3 })


## Gives each light a source: the nearest sources to the camera, one light each, keeping a light on the source it already
## has while that source is still among them (so nothing swaps for no reason). A light that has to move fades out first
## and takes its new source at zero level (update()).
func _assign_lights(eye: Vector3) -> void:
	if _lights.is_empty():
		return
	var ranked: Array[Dictionary] = []
	for index: int in _sources.size():
		var crown: Vector3 = (_sources[index]["position"] as Vector3) + Vector3(0.0, float(_sources[index]["height"]) * 0.55, 0.0)
		ranked.append({ "index": index, "distance": eye.distance_squared_to(crown) })
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["distance"]) < float(b["distance"]))
	var wanted: Array[int] = []
	for rank: int in mini(mini(_lights.size(), _allowed_lights), ranked.size()):
		wanted.append(int(ranked[rank]["index"]))
	var kept: Array[int] = []
	var free_lights: Array[int] = []
	for index: int in _lights.size():
		var state: Dictionary = _light_state[index]
		var target: int = int(state["pending"]) if int(state["pending"]) >= 0 else int(state["source"])
		if target >= 0 and wanted.has(target) and not kept.has(target):
			kept.append(target)
		else:
			free_lights.append(index)
	var missing: Array[int] = []
	for source_index: int in wanted:
		if not kept.has(source_index):
			missing.append(source_index)
	for index: int in free_lights:
		var state: Dictionary = _light_state[index]
		if missing.is_empty():
			# Nothing left to light: this one fades out where it is.
			state["pending"] = -1
			state["source"] = -1
			continue
		var next_source: int = missing.pop_back()
		if float(state["level"]) <= 0.001:
			state["source"] = next_source
			state["pending"] = -1
			_place_light(index)
		else:
			state["pending"] = next_source


func _place_light(index: int) -> void:
	var source_index: int = int(_light_state[index]["source"])
	if source_index < 0 or source_index >= _sources.size():
		return
	var source: Dictionary = _sources[source_index]
	_lights[index].global_position = (source["position"] as Vector3) + Vector3(0.0, float(source["height"]) * 0.55, 0.0)


static func _texture(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	push_warning("AtmosphereFire: %s is not in the project; that layer draws without its texture." % path)
	return null
