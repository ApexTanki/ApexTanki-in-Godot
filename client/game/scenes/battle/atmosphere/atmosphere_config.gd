class_name AtmosphereConfig
extends RefCounted
## The typed view of a map.xml's `<atmosphere>` block (docs/HALLOWEEN_ATMOSPHERE.md).
##
## [MapXmlReader] captures the block generically (each direct child of <atmosphere> is a group of attributes, each
## grandchild an item of its group, e.g. `<fire><source …/></fire>`); this class is the one place that gives those
## strings a meaning, clamps them and supplies the defaults, so a block may carry only what differs from its preset.
## Nothing here is read from any other file: every field below is a field of the XML, and every XML field is read here.
##
## Units: lengths are METRES, angles DEGREES, times seconds — except a fire `<source>`'s x / y / z, which are Tanki
## centimetres like every other position in a map.xml (TankiSpace converts them).
##
## Each effect group has its own `enabled` and `level` (a 0..2 multiplier of its amount), so fire, smoke, ash, snow,
## sky, fog and audio are adjusted independently — in the XML per map, and at run time through
## [method HalloweenAtmosphere.set_level] and the `game/atmosphere/<group>_level` project settings.

const PRESET_HALLOWEEN: String = "halloween"
const PRESET_WINTER_NIGHT: String = "winter_night"
const PRESETS: PackedStringArray = [PRESET_HALLOWEEN, PRESET_WINTER_NIGHT]

## The groups whose strength can be changed on their own (HalloweenAtmosphere.set_level()).
const GROUPS: PackedStringArray = ["fire", "smoke", "ash", "snow", "sky", "fog", "audio"]

## Fire sources are bounded here as well as in the renderer: the particle shaders hold this many in a uniform array.
const MAX_FIRE_SOURCES: int = 48

var preset: String = PRESET_HALLOWEEN
var version: int = 1

# --- wind (shared by ash, snow, flames and smoke) ---------------------------------------------------
## Compass heading the wind blows TOWARD: 0 = Godot -Z ("north"), 90 = +X. Degrees.
var wind_heading_deg: float = 62.0
## Mean speed at the ground, m/s.
var wind_speed: float = 3.0
## 0..1: how far a gust swells the speed and bends the flames.
var wind_gust: float = 0.5
var wind_gust_period: float = 9.0

# --- light -----------------------------------------------------------------------------------------
## The two colours of the original's light rule (MapEnvironment.THE LIGHT RULE): the lit side and the shade.
var light_color: Color = Color(0.55, 0.58, 0.78)
var shadow_color: Color = Color(0.14, 0.12, 0.22)
## Where the moon stands (it is also the map's single directional light). Heading as the wind's, elevation degrees.
var moon_heading_deg: float = 205.0
var moon_elevation_deg: float = 38.0

# --- fog -------------------------------------------------------------------------------------------
var fog_enabled: bool = true
var fog_level: float = 1.0
var fog_color: Color = Color(0.20, 0.17, 0.27)
## Tanki's fogAlpha, 0..1 (MapEnvironment.fog_density_for_alpha converts it).
var fog_alpha: float = 0.34
var fog_begin: float = 24.0
var fog_end: float = 230.0

# --- sky -------------------------------------------------------------------------------------------
var sky_enabled: bool = true
var sky_level: float = 1.0
var sky_zenith: Color = Color(0.055, 0.050, 0.100)
var sky_horizon: Color = Color(0.200, 0.170, 0.270)
var sky_ground: Color = Color(0.070, 0.060, 0.090)
var sky_cloud_color: Color = Color(0.150, 0.130, 0.200)
var sky_cloud_cover: float = 0.80
## Cloud drift, radians of sky per second (the sky scrolls along the wind's heading).
var sky_cloud_speed: float = 0.010
var sky_moon_color: Color = Color(0.80, 0.82, 1.0)
var sky_moon_size: float = 0.052
## 0..1: how much of the moon the cloud deck hides on average (it moves with the clouds).
var sky_moon_cover: float = 0.55
var sky_glow_color: Color = Color(1.0, 0.42, 0.10)
var sky_glow_strength: float = 0.55

# --- fire ------------------------------------------------------------------------------------------
var fire_enabled: bool = true
var fire_level: float = 1.0
## Tanki centimetres: [{ position: Vector3, height: float (m), radius: float (m), scale: float }]
var fire_sources: Array[Dictionary] = []
## Most simultaneous local firelights (also capped by the Lighting option's effect-light budget).
var fire_max_lights: int = 6
var fire_light_color: Color = Color(1.0, 0.46, 0.14)
var fire_light_energy: float = 2.4
var fire_light_range: float = 17.0
var fire_flame_scale: float = 1.0
var fire_heat_haze: bool = true

# --- smoke -----------------------------------------------------------------------------------------
var smoke_enabled: bool = true
var smoke_level: float = 1.0
var smoke_opacity: float = 0.55
## Mean rise speed near the fire, m/s, and the height (m) at which the plume has thinned out completely.
var smoke_rise: float = 2.6
var smoke_height: float = 48.0
var smoke_spread: float = 1.0
var smoke_color: Color = Color(0.17, 0.155, 0.17)

# --- ash -------------------------------------------------------------------------------------------
var ash_enabled: bool = true
var ash_level: float = 1.0
var ash_color: Color = Color(0.62, 0.60, 0.58)
var ash_opacity: float = 0.82
## Flakes per square metre of map floor at level 1.
var ash_density: float = 0.22
var ash_size: float = 1.0
var ash_fall_speed: float = 1.0
## Share of the ash that glows faintly like an ember (the specks that drift off the fires).
var ash_ember_share: float = 0.03

# --- snow (the existing WinterBlizzard; this only asks it to run and joins its wind) ---------------
var snow_enabled: bool = false
var snow_level: float = 1.0

# --- audio -----------------------------------------------------------------------------------------
var audio_enabled: bool = true
var audio_level: float = 1.0
var audio_wind: float = 1.0
var audio_forest: float = 1.0
var audio_fire: float = 1.0
var audio_creatures: float = 1.0
var audio_tonal: float = 1.0
## Most simultaneous positional fire voices.
var audio_fire_voices: int = 5

## True once from_dict() read an <atmosphere> block.
var valid: bool = false


## [param raw] is MapData.atmosphere (MapXmlReader's output); an empty or malformed block gives [code]null[/code].
static func from_dict(raw: Dictionary) -> AtmosphereConfig:
	if raw.is_empty() or not (raw.get("groups") is Dictionary):
		return null
	var config: AtmosphereConfig = AtmosphereConfig.new()
	config.valid = true
	var attrs: Dictionary = raw.get("attrs", {})
	var preset_name: String = String(attrs.get("preset", PRESET_HALLOWEEN)).strip_edges().to_lower()
	config.preset = preset_name if PRESETS.has(preset_name) else PRESET_HALLOWEEN
	config.version = _int(attrs, "version", 1)
	config._apply_preset_defaults()
	var groups: Dictionary = raw["groups"]

	var wind: Dictionary = groups.get("wind", {})
	config.wind_heading_deg = fposmod(_float(wind, "heading", config.wind_heading_deg, -720.0, 720.0), 360.0)
	config.wind_speed = _float(wind, "speed", config.wind_speed, 0.0, 25.0)
	config.wind_gust = _float(wind, "gust", config.wind_gust, 0.0, 1.0)
	config.wind_gust_period = _float(wind, "gust-period", config.wind_gust_period, 2.0, 60.0)

	var light: Dictionary = groups.get("light", {})
	config.light_color = _color(light, "color", config.light_color)
	config.shadow_color = _color(light, "shadow-color", config.shadow_color)
	config.moon_heading_deg = fposmod(_float(light, "moon-heading", config.moon_heading_deg, -720.0, 720.0), 360.0)
	config.moon_elevation_deg = _float(light, "moon-elevation", config.moon_elevation_deg, 5.0, 85.0)

	var fog: Dictionary = groups.get("fog", {})
	config.fog_enabled = _bool(fog, "enabled", config.fog_enabled)
	config.fog_level = _float(fog, "level", config.fog_level, 0.0, 2.0)
	config.fog_color = _color(fog, "color", config.fog_color)
	config.fog_alpha = _float(fog, "alpha", config.fog_alpha, 0.0, 1.0)
	config.fog_begin = _float(fog, "begin", config.fog_begin, 0.0, 400.0)
	config.fog_end = maxf(_float(fog, "end", config.fog_end, 10.0, 1500.0), config.fog_begin + 5.0)

	var sky: Dictionary = groups.get("sky", {})
	config.sky_enabled = _bool(sky, "enabled", config.sky_enabled)
	config.sky_level = _float(sky, "level", config.sky_level, 0.0, 2.0)
	config.sky_zenith = _color(sky, "zenith", config.sky_zenith)
	config.sky_horizon = _color(sky, "horizon", config.sky_horizon)
	config.sky_ground = _color(sky, "ground", config.sky_ground)
	config.sky_cloud_color = _color(sky, "cloud-color", config.sky_cloud_color)
	config.sky_cloud_cover = _float(sky, "cloud-cover", config.sky_cloud_cover, 0.0, 1.0)
	config.sky_cloud_speed = _float(sky, "cloud-speed", config.sky_cloud_speed, 0.0, 0.2)
	config.sky_moon_color = _color(sky, "moon-color", config.sky_moon_color)
	config.sky_moon_size = _float(sky, "moon-size", config.sky_moon_size, 0.01, 0.2)
	config.sky_moon_cover = _float(sky, "moon-cover", config.sky_moon_cover, 0.0, 1.0)
	config.sky_glow_color = _color(sky, "glow-color", config.sky_glow_color)
	config.sky_glow_strength = _float(sky, "glow-strength", config.sky_glow_strength, 0.0, 2.0)

	var fire: Dictionary = groups.get("fire", {})
	config.fire_enabled = _bool(fire, "enabled", config.fire_enabled)
	config.fire_level = _float(fire, "level", config.fire_level, 0.0, 2.0)
	config.fire_max_lights = _int_range(fire, "max-lights", config.fire_max_lights, 0, 16)
	config.fire_light_color = _color(fire, "light-color", config.fire_light_color)
	config.fire_light_energy = _float(fire, "light-energy", config.fire_light_energy, 0.0, 12.0)
	config.fire_light_range = _float(fire, "light-range", config.fire_light_range, 2.0, 60.0)
	config.fire_flame_scale = _float(fire, "flame-scale", config.fire_flame_scale, 0.2, 3.0)
	config.fire_heat_haze = _bool(fire, "heat-haze", config.fire_heat_haze)
	var items: Dictionary = fire.get("items", {})
	var sources: Array = items.get("source", [])
	for entry: Variant in sources:
		if config.fire_sources.size() >= MAX_FIRE_SOURCES:
			break
		if not (entry is Dictionary):
			continue
		var source: Dictionary = entry
		if not (String(source.get("x", "")).is_valid_float() and String(source.get("y", "")).is_valid_float()):
			continue
		config.fire_sources.append({
			"position": Vector3(_float(source, "x", 0.0, -1.0e6, 1.0e6), _float(source, "y", 0.0, -1.0e6, 1.0e6),
				_float(source, "z", 0.0, -1.0e5, 1.0e5)),
			"height": _float(source, "height", 7.0, 0.5, 60.0),
			"radius": _float(source, "radius", 2.0, 0.3, 20.0),
			"scale": _float(source, "scale", 1.0, 0.2, 3.0),
		})

	var smoke: Dictionary = groups.get("smoke", {})
	config.smoke_enabled = _bool(smoke, "enabled", config.smoke_enabled)
	config.smoke_level = _float(smoke, "level", config.smoke_level, 0.0, 2.0)
	config.smoke_opacity = _float(smoke, "opacity", config.smoke_opacity, 0.05, 1.0)
	config.smoke_rise = _float(smoke, "rise", config.smoke_rise, 0.5, 8.0)
	config.smoke_height = _float(smoke, "height", config.smoke_height, 8.0, 160.0)
	config.smoke_spread = _float(smoke, "spread", config.smoke_spread, 0.3, 3.0)
	config.smoke_color = _color(smoke, "color", config.smoke_color)

	var ash: Dictionary = groups.get("ash", {})
	config.ash_enabled = _bool(ash, "enabled", config.ash_enabled)
	config.ash_level = _float(ash, "level", config.ash_level, 0.0, 2.0)
	config.ash_color = _color(ash, "color", config.ash_color)
	config.ash_opacity = _float(ash, "opacity", config.ash_opacity, 0.05, 1.0)
	config.ash_density = _float(ash, "density", config.ash_density, 0.0, 2.0)
	config.ash_size = _float(ash, "size", config.ash_size, 0.3, 3.0)
	config.ash_fall_speed = _float(ash, "fall-speed", config.ash_fall_speed, 0.2, 3.0)
	config.ash_ember_share = _float(ash, "ember-share", config.ash_ember_share, 0.0, 0.3)

	var snow: Dictionary = groups.get("snow", {})
	config.snow_enabled = _bool(snow, "enabled", config.snow_enabled)
	config.snow_level = _float(snow, "level", config.snow_level, 0.0, 2.0)

	var audio: Dictionary = groups.get("audio", {})
	config.audio_enabled = _bool(audio, "enabled", config.audio_enabled)
	config.audio_level = _float(audio, "level", config.audio_level, 0.0, 2.0)
	config.audio_wind = _float(audio, "wind", config.audio_wind, 0.0, 2.0)
	config.audio_forest = _float(audio, "forest", config.audio_forest, 0.0, 2.0)
	config.audio_fire = _float(audio, "fire", config.audio_fire, 0.0, 2.0)
	config.audio_creatures = _float(audio, "creatures", config.audio_creatures, 0.0, 2.0)
	config.audio_tonal = _float(audio, "tonal", config.audio_tonal, 0.0, 2.0)
	config.audio_fire_voices = _int_range(audio, "fire-voices", config.audio_fire_voices, 0, 12)
	return config


## The preset's values for everything a block may leave out. The Halloween preset is the field defaults above.
func _apply_preset_defaults() -> void:
	if preset != PRESET_WINTER_NIGHT:
		return
	# Cold blue moonlight over winter surfaces, a deeper blue-violet night, darker charcoal ash on top of the snow.
	wind_heading_deg = 62.0
	wind_speed = 3.6
	light_color = Color(0.42, 0.55, 0.86)
	shadow_color = Color(0.11, 0.14, 0.27)
	moon_heading_deg = 205.0
	moon_elevation_deg = 40.0
	fog_color = Color(0.18, 0.23, 0.40)
	fog_alpha = 0.36
	fog_begin = 20.0
	fog_end = 210.0
	sky_zenith = Color(0.040, 0.060, 0.140)
	sky_horizon = Color(0.170, 0.210, 0.350)
	sky_ground = Color(0.080, 0.100, 0.170)
	sky_cloud_color = Color(0.120, 0.150, 0.250)
	sky_cloud_cover = 0.82
	sky_moon_color = Color(0.74, 0.84, 1.0)
	smoke_color = Color(0.13, 0.14, 0.18)
	ash_color = Color(0.17, 0.165, 0.17)
	ash_opacity = 0.9
	ash_density = 0.16
	snow_enabled = true


## The `visual` block MapEnvironment.apply() reads (the keys of a map JSON's "visual"): the colours of the light
## rule, the fog and its two limits in Tanki centimetres. No sun angles are written — the controller places the
## moon itself — and gravity is left to the map. Merged over a map's own visual by MapData.apply_xml().
func visual_block() -> Dictionary:
	return {
		"lightColor": _to_rgb_int(light_color),
		"shadowColor": _to_rgb_int(shadow_color),
		"fogColor": _to_rgb_int(fog_color),
		"fogAlpha": fog_alpha * clampf(fog_level, 0.0, 2.0) if fog_enabled else 0.0,
		"nearLimit": fog_begin * 100.0,
		"farLimit": fog_end * 100.0,
	}


## The static form for MapData (which holds the raw block and has no instance).
static func visual_block_of(raw: Dictionary) -> Dictionary:
	var config: AtmosphereConfig = from_dict(raw)
	return config.visual_block() if config != null else {}


## The unit vector from the ground TOWARD the moon.
func moon_direction() -> Vector3:
	var heading: float = deg_to_rad(moon_heading_deg)
	var elevation: float = deg_to_rad(moon_elevation_deg)
	return Vector3(cos(elevation) * sin(heading), sin(elevation), -cos(elevation) * cos(heading)).normalized()


## The horizontal unit vector the wind blows along.
func wind_direction() -> Vector3:
	var heading: float = deg_to_rad(wind_heading_deg)
	return Vector3(sin(heading), 0.0, -cos(heading))


## Human-readable summary of what was read, for the check tool and the report.
func describe() -> String:
	return "preset=%s wind=%.0f deg %.1f m/s fire=%s(%d sources) smoke=%s ash=%s(%.2f/m2) snow=%s sky=%s fog=%s audio=%s" % [
		preset, wind_heading_deg, wind_speed, fire_enabled, fire_sources.size(), smoke_enabled, ash_enabled,
		ash_density, snow_enabled, sky_enabled, fog_enabled, audio_enabled]


static func _to_rgb_int(color: Color) -> int:
	return (roundi(clampf(color.r, 0.0, 1.0) * 255.0) << 16) | (roundi(clampf(color.g, 0.0, 1.0) * 255.0) << 8) \
		| roundi(clampf(color.b, 0.0, 1.0) * 255.0)


static func _float(source: Dictionary, key: String, fallback: float, low: float, high: float) -> float:
	var text: String = String(source.get(key, ""))
	if text.is_valid_float():
		return clampf(text.to_float(), low, high)
	return fallback


static func _int(source: Dictionary, key: String, fallback: int) -> int:
	var text: String = String(source.get(key, ""))
	return text.to_int() if text.is_valid_int() else fallback


static func _int_range(source: Dictionary, key: String, fallback: int, low: int, high: int) -> int:
	return clampi(_int(source, key, fallback), low, high)


static func _bool(source: Dictionary, key: String, fallback: bool) -> bool:
	var text: String = String(source.get(key, "")).strip_edges().to_lower()
	if text == "true" or text == "1" or text == "yes" or text == "on":
		return true
	if text == "false" or text == "0" or text == "no" or text == "off":
		return false
	return fallback


static func _color(source: Dictionary, key: String, fallback: Color) -> Color:
	var text: String = String(source.get(key, "")).strip_edges()
	if not text.is_empty() and Color.html_is_valid(text):
		return Color.html(text)
	return fallback
