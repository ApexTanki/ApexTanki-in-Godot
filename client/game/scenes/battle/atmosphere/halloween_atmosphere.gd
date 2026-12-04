class_name HalloweenAtmosphere
extends Node3D
## The reusable animated weather controller of the Halloween 2016 maps (docs/HALLOWEEN_ATMOSPHERE.md).
##
## A map.xml with an `<atmosphere>` block gets one of these from BattleScreen. It owns and joins:
##
##   [AtmosphereWind]   the single wind: one curve published as the global shader parameter `atmosphere_wind`, so the
##                      ash, the snow, the flames, the smoke and the clouds blow the same way, and the sound swells
##                      with it
##   [AtmosphereFire]   the burning forest: flame sheets, tongues, embers, smoke plumes, heat shimmer, firelight
##   [AtmosphereAsh]    the map-wide fall of ash
##   [AtmosphereSky]    the night sky: moving cloud deck, a partly veiled moon, the fires' glow on the horizon
##   [AtmosphereAudio]  wind, forest, tonal bed, positional fire, owls / crows / a far bell, on one limited bus
##   the map's own [WinterBlizzard] (snow) — joined to the same wind and told to run when the block asks for snow
##
## and a particle heightfield over the map: the map's geometry is put on one extra visibility layer and a
## [GPUParticlesCollisionHeightField3D] sees it from above, so ash and snow are killed beneath roofs, bridge decks and
## tree crowns instead of falling through them.
##
## Each effect has its own enabled flag and level in the XML; [method set_level] changes one at run time and the
## `game/atmosphere/<group>_level` project settings change one for every battle (both multiply the XML's level).
## [method setup] initialises everything on map load and [method teardown] (or leaving the tree) cleans it up, so
## repeated map loads leave nothing behind.
##
## The ORDINARY Halloween map (owner request of 2026-10-15) has no <atmosphere> block: it is the plain map.xml under the
## original Halloween skybox and the map's own visual. [method setup_plain] gives it only what the owner asked for: the
## fall of ash, on the night only (the owner tried a ground mist the same day and dropped it), on the same single wind
## and the same height field, so it falls under no roof.

signal built

## The visibility layer the map's geometry is also drawn on, for the particle heightfield's mask. Nothing else uses
## layer 20 (RenderConstants lists the layers in use).
const HEIGHT_LAYER: int = 1 << 19
const SETTING_PREFIX: String = "game/atmosphere/"

var _config: AtmosphereConfig = null
var _wind: AtmosphereWind = AtmosphereWind.new()
var _fire: AtmosphereFire = null
var _ash: AtmosphereAsh = null
var _audio: AtmosphereAudio = null
var _sky: AtmosphereSky = null
var _blizzard: WinterBlizzard = null
var _height_field: GPUParticlesCollisionHeightField3D = null
var _environment: Environment = null
var _sun: DirectionalLight3D = null
var _units_to_meters: float = 0.01
var _map_centre: Vector3 = Vector3.ZERO
var _active: bool = false
## The levels in force: group -> multiplier of the XML's own level.
var _user_levels: Dictionary = {}
var _own_snow: bool = false
## True for the ordinary Halloween map (setup_plain): a built configuration, not a map.xml block.
var _plain: bool = false


## [param context] keys: environment (Environment), sun (DirectionalLight3D), map_data (MapData), units_to_meters,
## map_root (Node3D, the loaded map), bounds (AABB in metres, MapData.ground_bounds), blizzard (WinterBlizzard, may be
## null), exclude (Array[RID] the audio's occlusion rays skip).
## Returns false when the map has no usable atmosphere block (nothing is built then).
func setup(context: Dictionary) -> bool:
	teardown()
	var map_data: MapData = context.get("map_data")
	_config = AtmosphereConfig.from_dict(map_data.atmosphere) if map_data != null else null
	if _config == null:
		return false
	_environment = context.get("environment")
	_sun = context.get("sun")
	_units_to_meters = float(context.get("units_to_meters", 0.01))
	_blizzard = context.get("blizzard")
	var bounds: AABB = context.get("bounds", AABB())
	var map_root: Node3D = context.get("map_root")
	for group: String in AtmosphereConfig.GROUPS:
		_user_levels[group] = float(ProjectSettings.get_setting(SETTING_PREFIX + group + "_level", 1.0))

	AtmosphereWind.ensure_global()
	_wind.configure(_config)
	_wind.publish()

	var fire_positions: PackedVector3Array = PackedVector3Array()
	for entry: Dictionary in _config.fire_sources:
		fire_positions.append(TankiSpace.to_godot_position(entry["position"], _units_to_meters))
	_map_centre = bounds.get_center() if bounds.size.length_squared() > 1.0 else Vector3.ZERO

	_apply_moon()
	_build_sky(fire_positions)
	if _config.ash_enabled or _config.snow_enabled:
		_build_height_field(bounds, map_root)
	_build_fire()
	_build_ash(bounds)
	_build_audio(fire_positions, context.get("exclude", [] as Array[RID]))
	_join_snow()
	_apply_levels()
	_active = true
	set_process(true)
	built.emit()
	return true


## The ordinary Halloween map: the ash on the night only, nothing else (no fire, smoke, sky, sound or snow of the
## burning-forest atmosphere). [param context] is the same dictionary as [method setup]'s (map_root, bounds,
## units_to_meters are read); [param night] is the battle's night flag. Returns true when something was built (by day
## nothing is, and the map is exactly its plain self).
func setup_plain(context: Dictionary, night: bool) -> bool:
	teardown()
	if not night:
		return false
	_plain = true
	_config = plain_config(night)
	_units_to_meters = float(context.get("units_to_meters", 0.01))
	var bounds: AABB = context.get("bounds", AABB())
	var map_root: Node3D = context.get("map_root")
	for group: String in AtmosphereConfig.GROUPS:
		_user_levels[group] = float(ProjectSettings.get_setting(SETTING_PREFIX + group + "_level", 1.0))

	AtmosphereWind.ensure_global()
	_wind.configure(_config)
	_wind.publish()
	_map_centre = bounds.get_center() if bounds.size.length_squared() > 1.0 else Vector3.ZERO

	_build_height_field(bounds, map_root)
	_build_ash(bounds)
	_apply_levels()
	_active = true
	set_process(true)
	built.emit()
	return true


## The configuration setup_plain() runs on: a calm wind, the ash on, every other group off. The light colour is the
## Halloween visual's own, which is what the ash's brightness follows.
static func plain_config(night: bool) -> AtmosphereConfig:
	var config: AtmosphereConfig = AtmosphereConfig.new()
	config.valid = true
	config.preset = AtmosphereConfig.PRESET_HALLOWEEN
	config.wind_speed = 2.2
	config.wind_gust = 0.35
	config.light_color = Color8(64, 88, 104)
	config.fog_enabled = false
	config.sky_enabled = false
	config.fire_enabled = false
	config.smoke_enabled = false
	config.audio_enabled = false
	config.snow_enabled = false
	config.ash_enabled = night
	config.ash_ember_share = 0.0
	return config


## Whether a map is the ordinary Halloween map by its id or its map file (battle.gd and the preview tool share this rule):
## a name with "halloween" and no <atmosphere> block of its own.
static func is_plain_halloween(map_id: String, map_file: String, atmosphere: Dictionary) -> bool:
	if not atmosphere.is_empty():
		return false
	return map_id.to_lower().contains("halloween") or map_file.to_lower().contains("halloween")


## Frees what setup() built and leaves the wind calm. Safe to call twice.
func teardown() -> void:
	_active = false
	_plain = false
	set_process(false)
	if _audio != null and is_instance_valid(_audio):
		_audio.stop()
		_audio.queue_free()
	_audio = null
	for node: Node in [_fire, _ash, _height_field]:
		if node != null and is_instance_valid(node):
			node.queue_free()
	_fire = null
	_ash = null
	_height_field = null
	if _blizzard != null and is_instance_valid(_blizzard):
		_blizzard.set_external_wind(Vector3.ZERO, -1.0)
		_blizzard.set_density_scale(1.0)
		if _own_snow:
			_blizzard.set_blizzard_active(false)
	_own_snow = false
	_blizzard = null
	_sky = null
	AtmosphereWind.publish_calm()
	_config = null


func _exit_tree() -> void:
	teardown()


func is_active() -> bool:
	return _active


func config() -> AtmosphereConfig:
	return _config


## Changes one effect's strength for this battle (0..2, on top of the XML's level): fire, smoke, ash, snow, sky, fog or
## audio. Fog and sky take effect through the Environment.
func set_level(group: String, value: float) -> void:
	if not AtmosphereConfig.GROUPS.has(group):
		push_warning("HalloweenAtmosphere: unknown group '%s' (%s)" % [group, ", ".join(AtmosphereConfig.GROUPS)])
		return
	_user_levels[group] = clampf(value, 0.0, 2.0)
	_apply_levels()


func get_level(group: String) -> float:
	return float(_user_levels.get(group, 1.0))


func _process(delta: float) -> void:
	if not _active:
		return
	var wind: Vector3 = _wind.advance(delta)
	_wind.publish()
	if _sky != null:
		_sky.advance(wind, delta)
	if _blizzard != null and is_instance_valid(_blizzard):
		_blizzard.set_external_wind(_wind.direction(), _wind.gust())
	var camera: Camera3D = get_viewport().get_camera_3d()
	var eye: Vector3 = camera.global_position if camera != null else _map_centre
	if _fire != null:
		_fire.update(delta, eye)
	if _ash != null:
		_ash.update(eye)
	if _audio != null:
		_audio.update(delta, eye, get_world_3d().direct_space_state)


## The parts, for the tools and the checks (null when a part was not built).
func fire() -> AtmosphereFire:
	return _fire


func ash() -> AtmosphereAsh:
	return _ash


func audio() -> AtmosphereAudio:
	return _audio


## True for the ordinary Halloween map (setup_plain).
func is_plain() -> bool:
	return _plain


## The wind blowing now (horizontal, m/s) and the gust (0..1).
func wind_velocity() -> Vector3:
	return _wind.velocity()


func wind_gust() -> float:
	return _wind.gust()


## For the tools and the validation report: what is built and how much.
func report_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	if _config == null:
		lines.append("atmosphere: none")
		return lines
	if _plain:
		lines.append("atmosphere: plain Halloween (ash on)")
		if _ash != null:
			lines.append_array(_ash.report_lines())
		return lines
	lines.append("atmosphere: %s" % _config.describe())
	lines.append("wind: %.1f m/s toward %.0f deg, gust %.2f; height field: %s" % [_wind.velocity().length(),
		_config.wind_heading_deg, _wind.gust(), _height_field != null])
	if _fire != null:
		lines.append_array(_fire.report_lines())
	if _ash != null:
		lines.append_array(_ash.report_lines())
	if _audio != null:
		lines.append_array(_audio.report_lines())
	lines.append("levels: %s" % str(_user_levels))
	return lines


# --- Parts ----------------------------------------------------------------------------------------


## The moon is the map's single directional light: its direction comes from the block, its colour and energy from the
## light rule MapEnvironment already applied from the block's `<light>` colours.
func _apply_moon() -> void:
	if _sun == null:
		return
	_sun.basis = Basis.looking_at(-_config.moon_direction(), Vector3.UP)


func _build_sky(fire_positions: PackedVector3Array) -> void:
	if _environment == null or not _config.sky_enabled:
		return
	_sky = AtmosphereSky.create(_config, fire_positions, _map_centre)
	_environment.sky = _sky.sky
	_environment.background_mode = Environment.BG_SKY
	_environment.background_energy_multiplier = 1.0
	_environment.sky_rotation = Vector3.ZERO
	# The sky carries its own haze at the horizon, matched to the fog colour; the engine's sky fog stays off.
	_environment.fog_sky_affect = 0.0
	# As for every day and night map, the sky is a background and a reflection, not the ambient light: the ambient is the
	# light rule's own shadow colour (MapEnvironment.apply_skybox), recorded so the Skybox row keeps it.
	_environment.set_meta(GraphicsSettings.SKY_AMBIENT_SOURCE_META, Environment.AMBIENT_SOURCE_COLOR)
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	# The player's Skybox / Fog rows go on top once more, exactly as MapEnvironment.apply_skybox() does at its end.
	GraphicsSettings.apply_to_environment(_environment, null)


## The heightfield the precipitation collides with. The map's geometry nodes are given [constant HEIGHT_LAYER] (kept on
## their own layer too) and the heightfield's mask is that layer alone, so tanks, crates and effects are not in it.
func _build_height_field(bounds: AABB, map_root: Node3D) -> void:
	if map_root == null or OS.get_environment("atmosphere_no_heightfield") == "1":
		return
	var geometry: Node = map_root.get_node_or_null("Geometry")
	if geometry != null:
		_tag_geometry(geometry)
	var span: Vector2 = Vector2(bounds.size.x, bounds.size.z)
	var centre: Vector3 = bounds.get_center()
	var floor_y: float = bounds.position.y
	if span.x <= 1.0 or span.y <= 1.0:
		return
	_height_field = GPUParticlesCollisionHeightField3D.new()
	_height_field.name = "PrecipitationHeightField"
	_height_field.size = Vector3(span.x + 16.0, 64.0, span.y + 16.0)
	_height_field.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_2048 \
		if GraphicsSettings.particle_level() >= SettingsStore.QUALITY_HIGH else GPUParticlesCollisionHeightField3D.RESOLUTION_1024
	# Rendered once when it appears: the map's roofs do not move.
	_height_field.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED
	_height_field.follow_camera_enabled = false
	_height_field.heightfield_mask = HEIGHT_LAYER
	add_child(_height_field)
	_height_field.global_position = Vector3(centre.x, floor_y + 20.0, centre.z)


func _tag_geometry(node: Node) -> void:
	var instance: GeometryInstance3D = node as GeometryInstance3D
	if instance != null:
		instance.layers |= HEIGHT_LAYER
	for child: Node in node.get_children():
		_tag_geometry(child)


func _build_fire() -> void:
	_fire = AtmosphereFire.new()
	_fire.name = "Fire"
	add_child(_fire)
	_fire.setup(_config, _units_to_meters, _wind)


func _build_ash(bounds: AABB) -> void:
	_ash = AtmosphereAsh.new()
	_ash.name = "Ash"
	add_child(_ash)
	# A flake is lit by the moon, so it is as bright as the moonlit ground is: the light colour's luminance, floored.
	var moon: Color = _config.light_color
	var brightness: float = clampf(0.45 + 0.9 * (moon.r * 0.3 + moon.g * 0.59 + moon.b * 0.11), 0.5, 1.2)
	_ash.setup(_config, bounds, _wind, brightness)


func _build_audio(fire_positions: PackedVector3Array, exclude: Array[RID]) -> void:
	_audio = AtmosphereAudio.new()
	_audio.name = "Audio"
	add_child(_audio)
	_audio.setup(_config, _wind, fire_positions, exclude)


## The map's existing snow: asked to run when the block says snow (it normally runs for WINTER NIGHT only) and joined to
## the shared wind from the first frame.
func _join_snow() -> void:
	if _blizzard == null or not is_instance_valid(_blizzard):
		return
	if _config.snow_enabled:
		_blizzard.set_external_wind(_wind.direction(), _wind.gust())
		if not _blizzard.is_snowing():
			_blizzard.set_blizzard_active(true)
			_own_snow = true


func _apply_levels() -> void:
	if _config == null:
		return
	if _fire != null:
		_fire.set_level(_config.fire_level * get_level("fire"))
		_fire.set_smoke_level(_config.smoke_level * get_level("smoke") if _config.smoke_enabled else 0.0)
	if _ash != null:
		_ash.set_level(_config.ash_level * get_level("ash"))
	if _audio != null:
		_audio.set_level(_config.audio_level * get_level("audio"))
	if _blizzard != null and is_instance_valid(_blizzard) and _config.snow_enabled:
		var snow: float = _config.snow_level * get_level("snow")
		_blizzard.set_density_scale(snow)
	if _environment != null and get_level("fog") != 1.0:
		_apply_fog_level()


## The fog's strength changed from outside (set_level("fog") or the project setting): the block's fogAlpha scaled by the
## level goes onto the Environment's density, 0 switches the haze off, and the player's Fog row goes on top again.
func _apply_fog_level() -> void:
	if not _config.fog_enabled:
		return
	var level: float = clampf(_config.fog_level * get_level("fog"), 0.0, 2.0)
	_environment.fog_density = MapEnvironment.fog_density_for_alpha(clampf(_config.fog_alpha * level, 0.0, 1.0))
	_environment.set_meta(GraphicsSettings.FOG_AUTHORED_META, level > 0.001)
	GraphicsSettings.apply_to_environment(_environment, null)
