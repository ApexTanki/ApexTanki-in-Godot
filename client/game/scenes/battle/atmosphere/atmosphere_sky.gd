class_name AtmosphereSky
extends RefCounted
## The Halloween night sky as a [Sky] for the map's Environment: halloween_sky.gdshader with its uniforms written from
## the atmosphere's `<sky>` block, the moon's direction and the directions of the burning stands.
##
## The deck of clouds drifts with the one shared wind: [method advance] integrates the wind into the shader's
## `cloud_scroll` uniform each frame, so a gust moves the clouds faster without a jump.

const SHADER_PATH: String = "res://scenes/battle/atmosphere/halloween_sky.gdshader"
const TEXTURE_CLOUDS: String = "res://assets/halloween_atmosphere/textures/cloud_noise.png"
## One sky unit of scroll is this many metres of wind: tuned so a 3 m/s wind carries the deck across the moon in about
## two minutes.
const SCROLL_PER_METRE: float = 0.0016

var sky: Sky = null
var _material: ShaderMaterial = null
var _scroll: Vector2 = Vector2.ZERO
var _speed_scale: float = 1.0


## Builds the Sky. [param fire_positions] are the burning sources in metres and [param map_centre] the map's centre, from
## which their directions (the glow on the horizon) are taken.
static func create(config: AtmosphereConfig, fire_positions: PackedVector3Array, map_centre: Vector3) -> AtmosphereSky:
	var built: AtmosphereSky = AtmosphereSky.new()
	built._material = ShaderMaterial.new()
	built._material.shader = load(SHADER_PATH)
	if ResourceLoader.exists(TEXTURE_CLOUDS):
		built._material.set_shader_parameter(&"cloud_noise", load(TEXTURE_CLOUDS))
	built._material.set_shader_parameter(&"zenith_color", config.sky_zenith)
	built._material.set_shader_parameter(&"horizon_color", config.sky_horizon)
	built._material.set_shader_parameter(&"ground_color", config.sky_ground)
	built._material.set_shader_parameter(&"cloud_color", config.sky_cloud_color)
	built._material.set_shader_parameter(&"moon_color", config.sky_moon_color)
	built._material.set_shader_parameter(&"glow_color", config.sky_glow_color)
	built._material.set_shader_parameter(&"moon_dir", config.moon_direction())
	built._material.set_shader_parameter(&"moon_size", config.sky_moon_size)
	built._material.set_shader_parameter(&"cloud_cover", config.sky_cloud_cover)
	built._material.set_shader_parameter(&"moon_cover", config.sky_moon_cover)
	built._material.set_shader_parameter(&"glow_strength", config.sky_glow_strength * clampf(config.sky_level, 0.0, 2.0))
	built._speed_scale = config.sky_cloud_speed / 0.010
	var directions: Array[Vector4] = _glow_directions(fire_positions, map_centre)
	var padded: PackedVector4Array = PackedVector4Array()
	padded.resize(16)
	for index: int in mini(directions.size(), 16):
		padded[index] = directions[index]
	built._material.set_shader_parameter(&"glow_dirs", padded)
	built._material.set_shader_parameter(&"glow_count", mini(directions.size(), 16))
	built.sky = Sky.new()
	built.sky.sky_material = built._material
	# The sky is a background and a reflection on tank paint; it is not the ambient light (MapEnvironment records the
	# ambient source), so a small radiance map computed once is enough and the animated deck costs nothing per frame
	# beyond the background pass itself.
	built.sky.radiance_size = Sky.RADIANCE_SIZE_64
	built.sky.process_mode = Sky.PROCESS_MODE_QUALITY
	return built


## Drifts the deck by [param wind] (m/s, horizontal) over [param delta] seconds.
func advance(wind: Vector3, delta: float) -> void:
	_scroll += Vector2(wind.x, wind.z) * SCROLL_PER_METRE * delta * _speed_scale
	_material.set_shader_parameter(&"cloud_scroll", _scroll)


## The directions (xz) of the burning stands seen from the map's centre, merged into 22.5-degree bins weighted by how many
## sources fall in each.
static func _glow_directions(fire_positions: PackedVector3Array, map_centre: Vector3) -> Array[Vector4]:
	var bins: Dictionary = {}
	for position: Vector3 in fire_positions:
		var offset: Vector3 = Vector3(position.x - map_centre.x, 0.0, position.z - map_centre.z)
		if offset.length_squared() < 0.01:
			continue
		var bin: int = int(floor(fposmod(atan2(offset.x, -offset.z), TAU) / (TAU / 16.0)))
		var entry: Array = bins.get(bin, [Vector3.ZERO, 0])
		entry[0] = (entry[0] as Vector3) + offset.normalized()
		entry[1] = int(entry[1]) + 1
		bins[bin] = entry
	var peak: int = 1
	for entry: Variant in bins.values():
		peak = maxi(peak, int((entry as Array)[1]))
	var out: Array[Vector4] = []
	for bin: Variant in bins:
		var entry: Array = bins[bin]
		var direction: Vector3 = (entry[0] as Vector3).normalized()
		out.append(Vector4(direction.x, 0.0, direction.z, 0.35 + 0.65 * float(int(entry[1])) / float(peak)))
	return out
