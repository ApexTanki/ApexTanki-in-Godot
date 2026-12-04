class_name DynamicSky
extends Node3D
## The sky of every day and night map (owner request, 2026-10-03): the owner's realtime sky shader
## (sky/dynamic_sky.gdshader, from SourceCode.zip) on Environment.sky, a clock that moves the sun and
## the moon across it, and the map's REAL lights following them. It replaces the physical-atmosphere
## sky (AtmosphereSky) and the AUTUMN-day panorama. WINTER NIGHT keeps its panorama picture and the
## space maps keep their cube faces and aurora, both by the same instruction: MapEnvironment.apply_skybox()
## decides which of the three a battle gets, and only a battle that gets this one installs this node.
##
## TWO HALVES, because a sky needs both a resource and nodes:
##   * build_sky() (static) makes the Sky resource — shader, generated noise, the theme's colours. It is
##     called by MapEnvironment.apply_skybox(), which owns what is behind a map, and needs no scene.
##   * create_for_battle() / create() make THIS NODE, which owns the clock and the lights. The battle
##     screen and tools/map_preview.gd add it to the 3D world right after apply_skybox(), the way they
##     add SpaceSky.
##
## THE CLOCK. One 24 hour day lasts DAY_LENGTH_SECONDS. The battle's Day / Night toggle is the hour the
## battle STARTS at (START_HOUR_DAY / START_HOUR_NIGHT) and the clock then runs, so a night battle
## drifts towards dawn and a day battle towards dusk over a long fight. The sun rides a great circle
## that rises and sets 90 degrees either side of the bearing the map's own light comes from and peaks,
## at 12:00, EXACTLY where the map's own light is. That last part is the point: every map's lighting
## was calibrated with its light in that one place (docs/MAP_LOADER.md), so at noon each map renders
## as it always did and the rest of the day is that look moving, not a new look.
##
## THE LIGHTS. A `shader_type sky` shader reads its sun from LIGHT0_*, the first DirectionalLight3D
## whose sky_mode is not LIGHT_ONLY, and the map's sun cannot be that light because it has to swap
## places with the moon. So this node:
##   * takes the map's sun out of the sky (sky_mode = LIGHT_ONLY) and gives it back in _exit_tree();
##   * adds a SkySun (SKY_ONLY: lights nothing, casts nothing) as LIGHT0, standing where the sun is;
##   * every frame, with the map's own sun: aims it at the sun while the sun is up and at the moon
##     (always opposite the sun, always full) while it is not, and scales its energy and colour from
##     the map's authored values by the sun's elevation; tints the ambient and the fog the same way.
## Everything is a MULTIPLIER or a lerp over what MapEnvironment.apply() wrote, never an absolute, for
## the reason MapEnvironment's THEME_TABLE gives: the 163 maps are individually calibrated.
## Only the ambient COLOUR is written, never its energy — GraphicsSettings owns that number (the
## Lighting row multiplies it) and memoises whatever it finds there.
##
## WHAT DOES NOT RUN. A map file that is itself a night map (art drawn for the dark), STORM (its
## lightning, StormWeather, captures and restores the sun's levels and a clock under it would be undone
## every flash) and the panorama-failure fallback of WINTER NIGHT hold their hour and leave the lights
## to MapEnvironment: the sky still moves its clouds, but nothing about the lighting changes.
##
## Built entirely in code — no .tscn — for the same reason SpaceSky is: the battle scene file stays
## untouched. Every noise texture is generated here (seeded, synchronous), so the game ships no sky art.

const SHADER_PATH: String = "res://scenes/battle/map/sky/dynamic_sky.gdshader"
const SKY_SUN_NAME: StringName = &"SkySun"

# --- The clock ----------------------------------------------------------------------------------
## Real seconds in one 24 hour sky day. An hour of sky is 150 real seconds at 3600: a 15 minute battle
## moves the sun six hours — far enough to see, slow enough that nobody is blinded by dusk mid-fight.
const DAY_LENGTH_SECONDS: float = 3600.0
## The hour a daylight battle starts at, and a night one: mid-morning, and well after dark.
const START_HOUR_DAY: float = 10.0
const START_HOUR_NIGHT: float = 22.0
## The hours a held sky stands at. 0:00 puts the moon exactly where the map's own light is, so the
## shadows of an authored night map fall away from the moon you can see; 13:00 is a storm's afternoon.
const HOLD_HOUR_NIGHT: float = 0.0
const HOLD_HOUR_STORM: float = 13.0
## The sun's noon elevation is the map's own light's, kept inside these. A light that grazes the
## horizon would make a day a ten degree arc; one that stands overhead leaves no shadow to see.
const MIN_NOON_ELEVATION_DEG: float = 30.0
const MAX_NOON_ELEVATION_DEG: float = 75.0

# --- Day, twilight, night -----------------------------------------------------------------------
## The three weights of the sky, from the sine of the sun's elevation (sun.y, −1 … 1). They sum to 1;
## twilight is whatever day and night leave. The shader reads the first two as uniforms, the lights
## below read them directly, so a dusk sky and a dusk light cannot disagree.
const DAY_FULL_AT: float = 0.40
const DAY_BEGINS_AT: float = 0.02
const NIGHT_BEGINS_AT: float = -0.02
const NIGHT_FULL_AT: float = -0.28
## The sun gives light between these (sine of elevation); on the horizon it has none, which keeps the
## grazing shadows of the last degree of dawn and dusk out of the frame. SUN_LIGHT_CURVE bends the ramp.
const SUN_LIGHT_FULL_AT: float = 0.30
const SUN_LIGHT_BEGINS_AT: float = 0.0
const SUN_LIGHT_CURVE: float = 0.75
## Moonlight comes in between these (sine of the SUN's depression).
const MOON_LIGHT_BEGINS_AT: float = 0.0
const MOON_LIGHT_FULL_AT: float = 0.25

# --- Lighting ------------------------------------------------------------------------------------
## THE NIGHT, FITTED TO THE OWNER'S PHOTOGRAPH (2026-10-04: "make night lights same looking as are in this
## photo" — Silence at night, a dark teal-blue frame, moon-cast shadows, a cool desaturated sky). It used to
## be MapEnvironment.NIGHT_SUN_ENERGY / 1.2 (0.58), "as bright as the night the owner already approved",
## which rendered the same map at a luma median of 55 against the photograph's 35. Fitted by re-rendering
## Silence at night (tools/ui_shot.gd --screen=battle --map=silence_summer --map-file=Silence/map_silence.xml
## --theme=SUMMER --night=1 --camera=-24 --size=1920x1080) and measuring the same statistics on both frames,
## mean sRGB of whole frame / luma percentiles, photograph -> render:
##     mean rgb          (33, 38, 35)   ->  (35, 40, 38)       R/G 0.87 -> 0.87    B/G 0.92 -> 0.96
##     luma p5/p25/p50   9 / 20 / 35    ->  8 / 22 / 32
##     luma p75/p95      49 / 71        ->  56 / 79
## (before: mean (60, 64, 53), p50 55, p95 138). Never scale these by eye; re-render and re-measure. The
## direct light is cool (the photograph's lit sand is olive and its concrete teal: R/G 0.87 and 0.78), the
## ambient is nearly neutral, because the frame is mostly ambient-lit and ACES drops a saturated red out of
## it altogether (R/G 0.51 at an ambient of (0.40, 0.48, 0.64)). MapEnvironment's own night preset is for
## maps drawn for the dark and is not touched.
##
## RE-FITTED 2026-10-10 for the Linear frame and the original's light rule (MapEnvironment "THE LIGHT RULE"),
## which brought the sky back unchanged and the night 40 % too bright: the same view of Silence (Garadoki/map_garadoki.xml
## with the night toggle on, the command above) measured mean (58, 57, 55), R/G 1.00, luma p5/p25/p50 21 / 40 / 55,
## p75/p95 75 / 91 with MOON_ENERGY_RATIO 0.22 and AMBIENT_NIGHT (0.74, 0.68, 0.84). Linear has no toe to drop a
## red out, so the tint can be as flat as the photograph's and the ambient simply comes down. Three renders
## (the second is what ships; the third, 0.26 and (0.26, 0.31, 0.40), only moved the median up):
##     mean rgb       (35, 40, 38) photograph   (39, 42, 40) 0.10/(0.46, 0.46, 0.56)   (35, 41, 40) shipped   (36, 43, 41)
##     R/G  B/G       0.87  0.96                0.94  0.96                               0.87  0.97            0.85  0.96
##     luma p5/p25/p50   8 / 22 / 32            10 / 25 / 43                               7 / 21 / 42            6 / 20 / 45
##     luma p75/p95     56 / 79                 55 / 63                                    55 / 63                60 / 69
## The mean, the tint and the dark end land on the photograph; the MEDIAN (42 against 32) and the top (63
## against 79) do not, because this view is mostly moon-lit ground and the Linear frame has no highlight roll-off
## to spread the two: a different night the owner prefers is a number to move here, not a rebuild.
const MOON_ENERGY_RATIO: float = 0.17
## What a low sun does to the colour of its light, and what the moon does to it. Lerps, not products:
## a multiplier on a warm map light would turn the moon grey (the NIGHT_FOG_COLOR comment's warning).
const LOW_SUN_COLOR: Color = Color(1.0, 0.62, 0.38)
const LOW_SUN_FULL_AT: float = 0.45
const MOON_COLOR: Color = Color(0.50, 0.73, 1.0)
const MOON_COLOR_BLEND: float = 0.9
## Ambient colour multipliers by period. Dusk warms the shadows a little, night cools and dims them (the
## night's are the 2026-10-10 re-fit above: the energy is never written, so the colour carries the dimming).
const AMBIENT_TWILIGHT: Color = Color(0.92, 0.78, 0.70)
const AMBIENT_NIGHT: Color = Color(0.32, 0.36, 0.46)
## The fog follows the sky's horizon: towards NIGHT_FOG_COLOR at night (MapEnvironment's own fit) and
## towards a warm haze at dusk.
const TWILIGHT_FOG_COLOR: Color = Color(0.78, 0.52, 0.40)
const TWILIGHT_FOG_BLEND: float = 0.45
## SMOOTH SUN AND MOON (2026-10-05): the light's SHADOW fades with its elevation, so the direction flip at the
## horizon (the sun's light becomes the moon's from the opposite side) and the very long, stair-stepped shadows
## of a grazing sun or moon are never drawn: the shadow is fully gone below SHADOW_FADE_BEGINS_AT (the sine of the
## elevation, about 1.7 degrees) and fully there from SHADOW_FADE_FULL_AT (about 11.5 degrees, where a shadow is
## under five times its caster's height). The same curve for the sun and the moon, because the light's direction
## is the elevation of whichever one is up. **assumption**: the numbers are where the shadow is 33 and 5 times as
## long as its caster is tall.
const SHADOW_FADE_BEGINS_AT: float = 0.03
const SHADOW_FADE_FULL_AT: float = 0.20

# --- The sky's look per theme ----------------------------------------------------------------------
## Keys are the shader's own uniform names, written verbatim — except "wind", which is the cloud
## drift in uniform-units per second the script turns into the two wrapped offsets. Night is the same
## for every theme (COMMON_LOOK: the zip's own night colours), so only the day side and the cloud deck
## are here.
##
## RE-FITTED 2026-10-04 after the owner's first play-test ("the sky looks pale"). The zip's day colours
## (horizon (0.75, 0.85, 0.85), zenith (0, 0.3, 0.7)) went through ACES at exposure 1.2 and the shader's
## own extra haze blend into a near-white sky at the 5–30° a tank's camera actually looks at; these are
## deeper and the haze hugs the horizon (horizon_exponent 3 in the shader). Measured in the real battle
## frame, see docs/DYNAMIC_SKY.md.
const THEME_SKY_TABLE: Dictionary = {
	"SUMMER": {
		"sky_day": Color(0.06, 0.31, 0.80), "horizon_day": Color(0.56, 0.77, 0.96),
		"cloud_color": Color(0.90, 0.92, 0.95), "cloud_density": 0.9,
		"wind": Vector2(0.02, 0.01),
	},
	# The warm one: the blue goes teal, the haze goes amber, the deck thickens and warms.
	"AUTUMN": {
		"sky_day": Color(0.10, 0.36, 0.66), "horizon_day": Color(0.93, 0.80, 0.60),
		"horizon_sunset": Color(0.95, 0.42, 0.10),
		"cloud_color": Color(0.95, 0.84, 0.72), "cloud_density": 1.1,
		"wind": Vector2(0.03, 0.012),
	},
	# The cold one: a clear, slightly steely blue and a heavy white deck.
	"WINTER": {
		"sky_day": Color(0.14, 0.35, 0.74), "horizon_day": Color(0.66, 0.81, 0.95),
		"cloud_color": Color(0.92, 0.94, 0.98), "cloud_density": 1.3,
		"wind": Vector2(0.015, 0.01),
	},
	# The overcast one: MapEnvironment's STORM already takes the map to 45 % of its clear-weather ground
	# luma, so the deck is solid and grey and the sun is not in the picture.
	"STORM": {
		"sky_day": Color(0.19, 0.22, 0.28), "horizon_day": Color(0.38, 0.41, 0.47),
		"horizon_sunset": Color(0.40, 0.36, 0.34), "sky_sunset": Color(0.18, 0.20, 0.25),
		"cloud_color": Color(0.30, 0.32, 0.36), "cloud_density": 3.2, "cloud_depth": 3.0,
		"wind": Vector2(0.07, 0.03),
	},
}
## What no theme changes: the dusk and night colours and the sky's exposure. Written to every sky explicitly
## (a theme's own entry wins) because the Off level's flat colour reads them back from the material.
## The night pair is fitted to the owner's night photograph (see MOON_ENERGY_RATIO): a cool, desaturated
## blue-grey, R/G 0.75 and B/G 1.36 at its top in the photograph; the zip's own pair was (0.1, 0.15, 0.2) /
## (0.05, 0.10, 0.15), which rendered the sky at a third of the photograph's brightness.
const COMMON_LOOK: Dictionary = {
	"horizon_sunset": Color(0.9, 0.4, 0.1), "sky_sunset": Color(0.15, 0.2, 0.4),
	"horizon_night": Color(0.27, 0.32, 0.40), "sky_night": Color(0.16, 0.20, 0.27),
	"sky_exposure": 0.6,
}
## Where in the dome the Off level's single flat colour is taken: this far from the zenith colour towards
## the horizon one — the sky a tank's camera mostly sees.
const FLAT_SKY_HORIZON_SHARE: float = 0.2
## 1 / 2.2: how a sky's exposure carries over to a flat background colour (_apply_flat_background()).
const FLAT_EXPOSURE_POWER: float = 0.4545

# --- Quality (the GRAPHICS page's Skybox row, Off … Ultra) ----------------------------------------------
## Every level draws a different sky (owner request, 2026-10-04: "adapt the sky to the options off / low /
## mid / high / ultra"):
##   * Off    — one flat colour, the sky's own tone at the current hour (never reaches the shader);
##   * Low    — the gradient, the sun, the moon and the stars; no clouds at all;
##   * Medium — Low + both cloud layers, flat (one tap each);
##   * High   — Medium + the parallax step, which gives the clouds depth (two more taps);
##   * Ultra  — High + frayed cloud edges (a third, finer tap), the sun's silver lining on them, and the
##              radiance cubemap — what a tank's
##              paint reflects; the ambient is the map's own colour — filtered by the engine's realtime
##              filter every frame, so a reflection follows the moving sun.
## The cubemap is otherwise filtered over several frames at 128² (Medium) / 256² (High); Godot forces a
## REALTIME sky to 256, so that mode has no smaller size. Row 0 (Off) is Low's, for the same reason Off
## never reaches the shader.
const QUALITY_TIERS: Array[Dictionary] = [
	{"clouds": false, "parallax": false, "silver": 0.0, "detail": 0.0, "mode": Sky.PROCESS_MODE_INCREMENTAL, "radiance": Sky.RADIANCE_SIZE_64},
	{"clouds": false, "parallax": false, "silver": 0.0, "detail": 0.0, "mode": Sky.PROCESS_MODE_INCREMENTAL, "radiance": Sky.RADIANCE_SIZE_64},
	{"clouds": true, "parallax": false, "silver": 0.0, "detail": 0.0, "mode": Sky.PROCESS_MODE_INCREMENTAL, "radiance": Sky.RADIANCE_SIZE_128},
	{"clouds": true, "parallax": true, "silver": 0.0, "detail": 0.0, "mode": Sky.PROCESS_MODE_INCREMENTAL, "radiance": Sky.RADIANCE_SIZE_256},
	{"clouds": true, "parallax": true, "silver": 0.8, "detail": 0.7, "mode": Sky.PROCESS_MODE_REALTIME, "radiance": Sky.RADIANCE_SIZE_256},
]

# --- Generated textures --------------------------------------------------------------------------------
## The zip's own noise (textures/clouds/clouds_01…04.tres) rebuilt in code with the same settings. A
## NoiseTexture2D fills itself on a thread and hands the shader an empty texture for its first frames;
## a generated Image is there on the first one, which the loading overlay and every capture tool need.
const CLOUD_RESOLUTION: int = 1024
const STAR_RESOLUTION: int = 1024
const NIGHT_VARIATION_RESOLUTION: int = 512

## The compiled shader and the textures, shared by every DynamicSky in the process.
static var _shader: Shader = null
static var _texture_cache: Dictionary = {}

var _environment: Environment = null
var _material: ShaderMaterial = null
## The map's own sun, taken out of the sky for as long as this node lives, and its sky_mode as found.
var _map_sun: DirectionalLight3D = null
var _map_sun_sky_mode: int = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
var _map_sun_interpolation: Node.PhysicsInterpolationMode = Node.PHYSICS_INTERPOLATION_MODE_INHERIT
var _sky_sun: DirectionalLight3D = null

var _hour: float = START_HOUR_DAY
var _run_clock: bool = true
var _drive_lights: bool = true
var _cloud_time: float = 0.0
## The sun's elevation (sin) at the last _update(), for the flat background.
var _current_sun_y: float = 1.0
var _wind: Vector2 = Vector2(0.02, 0.01)
## The sun's orbit: its direction at noon (the map's own light, clamped) and the horizontal axis it
## rises and sets along.
var _noon: Vector3 = Vector3(0.0, 0.6, 0.8)
var _east: Vector3 = Vector3(1.0, 0.0, 0.0)
## What the map's own look was when this node took over, which every frame's lighting is a multiple of.
var _base_sun_energy: float = 1.0
var _base_sun_color: Color = Color.WHITE
var _base_shadow_opacity: float = 1.0
var _base_ambient_color: Color = Color.WHITE
var _base_fog_color: Color = Color.WHITE


# --- The Sky resource -----------------------------------------------------------------------------


## The Sky for [param battle_theme] (one of MapEnvironment.THEMES), or null when the shader could not
## be loaded (the caller then falls back to the flat background). A fresh Sky per map — the material
## carries this map's theme colours — over cached textures.
static func build_sky(battle_theme: String) -> Sky:
	var shader: Shader = _sky_shader()
	if shader == null:
		return null
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	var look: Dictionary = theme_look(battle_theme)
	for source: Dictionary in [COMMON_LOOK, look]:
		for key: Variant in source.keys():
			if String(key) != "wind":
				material.set_shader_parameter(StringName(String(key)), source[key])
	var textures: Dictionary = _textures()
	material.set_shader_parameter(&"cloud_tex_01", textures["cloud_01"])
	material.set_shader_parameter(&"cloud_tex_02", textures["cloud_02"])
	material.set_shader_parameter(&"night_noise_01", textures["stars"])
	material.set_shader_parameter(&"night_noise_02", textures["night_variation"])
	material.set_meta(&"wind", Vector2(look.get("wind", Vector2(0.02, 0.01))))
	var sky: Sky = Sky.new()
	sky.sky_material = material
	# The sun moves and the clouds drift, so the radiance cubemap has to follow: write_quality() picks
	# how (INCREMENTAL or REALTIME), never the AUTOMATIC / QUALITY modes that bake once.
	write_quality(sky)
	return sky


## [param battle_theme]'s row of THEME_SKY_TABLE, SUMMER's for anything unknown.
static func theme_look(battle_theme: String) -> Dictionary:
	var key: String = MapEnvironment.normalize_theme(battle_theme)
	return THEME_SKY_TABLE.get(key, THEME_SKY_TABLE[MapEnvironment.DEFAULT_THEME]) as Dictionary


## The Skybox row's current level (QUALITY_TIERS) written onto [param sky]. Separate from the rest
## because it is the only part of this sky that can change without the map changing: the node re-writes
## it on every GRAPHICS change so the player sees the new level on the next frame.
static func write_quality(sky: Sky) -> void:
	if sky == null:
		return
	var tier: Dictionary = QUALITY_TIERS[clampi(GraphicsSettings.skybox_level(), 0, QUALITY_TIERS.size() - 1)]
	# In an order that never asks a REALTIME sky for less than 256 (the engine warns and corrects it): going
	# up, the size first; going down, the mode first.
	var mode: Sky.ProcessMode = int(tier["mode"]) as Sky.ProcessMode
	var radiance: Sky.RadianceSize = int(tier["radiance"]) as Sky.RadianceSize
	if mode == Sky.PROCESS_MODE_REALTIME:
		sky.radiance_size = radiance
		sky.process_mode = mode
	else:
		sky.process_mode = mode
		sky.radiance_size = radiance
	var material: ShaderMaterial = sky.sky_material as ShaderMaterial
	if material != null:
		material.set_shader_parameter(&"cloud_enabled", bool(tier["clouds"]))
		material.set_shader_parameter(&"cloud_parallax", bool(tier["parallax"]))
		material.set_shader_parameter(&"cloud_silver", float(tier["silver"]))
		material.set_shader_parameter(&"cloud_detail", float(tier["detail"]))


static func _sky_shader() -> Shader:
	if _shader == null:
		_shader = load(SHADER_PATH) as Shader
		if _shader == null:
			push_warning("DynamicSky: %s could not be loaded; day and night maps fall back to a flat background" % SHADER_PATH)
	return _shader


## Drops the generated textures (about 4 MB). MapEnvironment.clear_sky_cache() calls it, so a tool that
## walks every map releases them with the rest of the map assets.
static func clear_cache() -> void:
	_texture_cache.clear()


# --- The node: clock and lights ----------------------------------------------------------------------


## The node a battle gets for its map, and the one place that decides how that battle's sky behaves.
## Call it after MapEnvironment.apply_skybox() put a DynamicSky Sky on [param environment] (check
## MapEnvironment.sky_source()), and after apply(), which put the map's own look on [param map_sun].
## [param night] is the battle's own night flag (BattleScreen.battle_night()).
static func create_for_battle(environment: Environment, map_sun: DirectionalLight3D, map_theme: String,
		battle_theme: String, night: bool) -> DynamicSky:
	var look: String = MapEnvironment.normalize_theme(battle_theme)
	if MapEnvironment.is_night_map(map_theme):
		return create(environment, map_sun, HOLD_HOUR_NIGHT, false, false)
	if look == MapEnvironment.THEME_STORM:
		return create(environment, map_sun, HOLD_HOUR_STORM, false, false)
	if night and look == MapEnvironment.THEME_WINTER:
		return create(environment, map_sun, HOLD_HOUR_NIGHT, false, false)
	return create(environment, map_sun, START_HOUR_NIGHT if night else START_HOUR_DAY, true, true)


## A node whose clock starts at [param start_hour]. [param run_clock] false holds that hour;
## [param drive_lights] false leaves the map's sun, ambient and fog exactly as MapEnvironment wrote
## them and only moves the sky.
static func create(environment: Environment, map_sun: DirectionalLight3D, start_hour: float,
		run_clock: bool, drive_lights: bool) -> DynamicSky:
	var node: DynamicSky = DynamicSky.new()
	node.name = "DynamicSky"
	node._environment = environment
	node._map_sun = map_sun
	node._hour = fposmod(start_hour, 24.0)
	node._run_clock = run_clock
	node._drive_lights = drive_lights and map_sun != null and environment != null

	var towards_light: Vector3 = Vector3(0.0, 0.6, 0.8).normalized()
	if map_sun != null:
		node._map_sun_sky_mode = map_sun.sky_mode
		# The map's sun goes on lighting the map and stops being the sky's sun (see the class comment).
		map_sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
		# Its transform is set from _process() every frame, which physics interpolation (on for this project)
		# only understands for a node moved on the physics tick: it would show the sun at the last tick's pose.
		node._map_sun_interpolation = map_sun.physics_interpolation_mode
		map_sun.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		towards_light = _world_basis(map_sun).z.normalized()
		node._base_sun_energy = map_sun.light_energy
		node._base_sun_color = map_sun.light_color
		node._base_shadow_opacity = map_sun.shadow_opacity
	if environment != null:
		node._base_ambient_color = environment.ambient_light_color
		node._base_fog_color = environment.fog_light_color
		var material: ShaderMaterial = null
		if environment.sky != null:
			material = environment.sky.sky_material as ShaderMaterial
		node._material = material
		if material != null and material.has_meta(&"wind"):
			node._wind = Vector2(material.get_meta(&"wind"))
	node._set_orbit(towards_light)

	node._sky_sun = DirectionalLight3D.new()
	node._sky_sun.name = SKY_SUN_NAME
	node._sky_sun.sky_mode = DirectionalLight3D.SKY_MODE_SKY_ONLY
	node._sky_sun.shadow_enabled = false
	node._sky_sun.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	node.add_child(node._sky_sun)
	return node


## The sun's orbit from the direction the map's own light comes FROM: a great circle through that
## direction (its elevation clamped to a sane noon) and the horizontal axis at right angles to its
## bearing, so the sun rises and sets on either side of the map's light and passes through it at noon.
func _set_orbit(towards_light: Vector3) -> void:
	var horizontal: Vector3 = Vector3(towards_light.x, 0.0, towards_light.z)
	if horizontal.length_squared() < 0.0001:
		horizontal = Vector3(0.0, 0.0, -1.0)
	horizontal = horizontal.normalized()
	var elevation: float = clampf(asin(clampf(towards_light.y, -1.0, 1.0)),
		deg_to_rad(MIN_NOON_ELEVATION_DEG), deg_to_rad(MAX_NOON_ELEVATION_DEG))
	_noon = horizontal * cos(elevation) + Vector3.UP * sin(elevation)
	_east = Vector3.UP.cross(horizontal)


func _ready() -> void:
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)
	_update(0.0)


func _process(delta: float) -> void:
	_update(delta)


## The map's own look is the map's again: a later map (or the garage) must not find its sun taken out
## of the sky or its levels left at some hour. is_instance_valid() guards every write, because the sun
## and the Environment may already be gone during teardown.
func _exit_tree() -> void:
	if _map_sun != null and is_instance_valid(_map_sun):
		_map_sun.sky_mode = _map_sun_sky_mode
		_map_sun.physics_interpolation_mode = _map_sun_interpolation
		if _drive_lights:
			_map_sun.light_energy = _base_sun_energy
			_map_sun.light_color = _base_sun_color
			_map_sun.shadow_opacity = _base_shadow_opacity
	if _drive_lights and _environment != null and is_instance_valid(_environment):
		_environment.ambient_light_color = _base_ambient_color
		_environment.fog_light_color = _base_fog_color


func _on_graphics_settings_changed() -> void:
	if _environment != null and is_instance_valid(_environment):
		write_quality(_environment.sky)
		# GraphicsSettings has just written its own flat colour if the Skybox row went to Off.
		_apply_flat_background()


## The hour on the sky's clock, 0 … 24.
func hour() -> float:
	return _hour


## Sets the hour and applies it at once — for a tool that has to render a given time of day.
func set_hour(value: float) -> void:
	_hour = fposmod(value, 24.0)
	_update(0.0)


## Freezes or releases the clock. A tool freezes it to render a stable frame.
func set_clock_running(running: bool) -> void:
	_run_clock = running


func is_clock_running() -> bool:
	return _run_clock


## Whether the map's own sun, ambient and fog follow the clock (false: only the sky moves).
func drives_lights() -> bool:
	return _drive_lights


## Moves the clock and the sky on by [param delta] seconds exactly as _process() does — for a tool that
## steps time by hand.
func advance(delta: float) -> void:
	_update(delta)


## The direction TOWARDS the sun at [param hour_value]: on its orbit, with 12:00 at the map's own
## light and 06:00 / 18:00 on the horizon either side of it.
func sun_direction_at(hour_value: float) -> Vector3:
	var angle: float = (hour_value - 12.0) / 12.0 * PI
	return (_noon * cos(angle) + _east * sin(angle)).normalized()


## The sky's own sun (LIGHT0 of the shader), for a tool that has to report it.
func sky_sun() -> DirectionalLight3D:
	return _sky_sun


## The weights of the sky at a sun elevation [param sun_y] (the sun direction's y): how much of it is
## day and how much is night. Twilight is what is left. Static so a tool can tabulate them.
static func day_weight(sun_y: float) -> float:
	return smoothstep(DAY_BEGINS_AT, DAY_FULL_AT, sun_y)


static func night_weight(sun_y: float) -> float:
	return 1.0 - smoothstep(NIGHT_FULL_AT, NIGHT_BEGINS_AT, sun_y)


func _update(delta: float) -> void:
	if _run_clock:
		_hour = fposmod(_hour + delta * 24.0 / DAY_LENGTH_SECONDS, 24.0)
	_cloud_time += delta
	var sun_dir: Vector3 = sun_direction_at(_hour)
	_current_sun_y = sun_dir.y
	if _sky_sun != null:
		_aim(_sky_sun, sun_dir)
	var day_w: float = day_weight(sun_dir.y)
	var night_w: float = night_weight(sun_dir.y)
	if _material != null:
		_material.set_shader_parameter(&"day_weight", day_w)
		_material.set_shader_parameter(&"night_weight", night_w)
		# Wrapped to one texture period in double precision here, so the offsets never grow and the
		# sampler's repeat makes the wrap itself invisible.
		_material.set_shader_parameter(&"wind_offset_1", Vector2(
			fposmod(_wind.x * _cloud_time * 0.1, 1.0), fposmod(_wind.y * _cloud_time * 0.1, 1.0)))
		_material.set_shader_parameter(&"wind_offset_2", Vector2(
			fposmod(_wind.x * _cloud_time * 0.05, 1.0), fposmod(_wind.y * _cloud_time * 0.05, 1.0)))
	if _drive_lights:
		_apply_lighting(sun_dir, day_w, night_w)
	if _environment != null:
		_apply_flat_background()


## How much of the sun's or the moon's shadow is drawn when the light stands at [param elevation_sin] (the sine of
## its elevation, 0 at the horizon): 0 up to SHADOW_FADE_BEGINS_AT, 1 from SHADOW_FADE_FULL_AT, a smoothstep
## between. Static, so tools/sun_light_check.gd can prove the curve has no step.
static func shadow_fade(elevation_sin: float) -> float:
	return smoothstep(SHADOW_FADE_BEGINS_AT, SHADOW_FADE_FULL_AT, elevation_sin)


## The map's sun, ambient and fog at this moment: the sun while it is up, the moon while it is not,
## each a multiple of what the map authored.
func _apply_lighting(sun_dir: Vector3, day_w: float, night_w: float) -> void:
	var twilight_w: float = clampf(1.0 - day_w - night_w, 0.0, 1.0)
	var sun_up: bool = sun_dir.y >= 0.0
	var light_dir: Vector3 = sun_dir if sun_up else -sun_dir
	var energy: float = 0.0
	var color: Color = _base_sun_color
	if sun_up:
		# Raised to a power below one so a low sun already gives real (warm, long-shadowed) light: the
		# sky is at its most orange there and a map that stayed dark under it would not match.
		var sun_k: float = pow(smoothstep(SUN_LIGHT_BEGINS_AT, SUN_LIGHT_FULL_AT, sun_dir.y), SUN_LIGHT_CURVE)
		energy = _base_sun_energy * sun_k
		# The map's own colour at noon, towards a warm orange as the sun comes down.
		color = LOW_SUN_COLOR.lerp(_base_sun_color, smoothstep(0.0, LOW_SUN_FULL_AT, sun_dir.y))
	else:
		var moon_k: float = smoothstep(MOON_LIGHT_BEGINS_AT, MOON_LIGHT_FULL_AT, -sun_dir.y)
		energy = _base_sun_energy * MOON_ENERGY_RATIO * moon_k
		color = _base_sun_color.lerp(MOON_COLOR, MOON_COLOR_BLEND)
	_aim(_map_sun, light_dir)
	_map_sun.light_energy = energy
	_map_sun.light_color = color
	# The shadow fades with the light's elevation (see SHADOW_FADE_BEGINS_AT); light_dir.y is the elevation of
	# the sun while it is up and of the moon while it is not. GraphicsSettings owns shadow_enabled, not this.
	_map_sun.shadow_opacity = _base_shadow_opacity * shadow_fade(light_dir.y)

	var ambient: Color = Color(
		day_w + twilight_w * AMBIENT_TWILIGHT.r + night_w * AMBIENT_NIGHT.r,
		day_w + twilight_w * AMBIENT_TWILIGHT.g + night_w * AMBIENT_NIGHT.g,
		day_w + twilight_w * AMBIENT_TWILIGHT.b + night_w * AMBIENT_NIGHT.b)
	_environment.ambient_light_color = _base_ambient_color * ambient

	var fog: Color = _base_fog_color.lerp(MapEnvironment.NIGHT_FOG_COLOR, night_w * MapEnvironment.NIGHT_FOG_BLEND)
	fog = fog.lerp(TWILIGHT_FOG_COLOR, twilight_w * TWILIGHT_FOG_BLEND)
	_environment.fog_light_color = fog


## The Skybox row's Off level: the background is one flat colour, and this makes it the sky's own tone at
## this hour — the zenith colour towards the horizon one (FLAT_SKY_HORIZON_SHARE), weighted by the day,
## twilight and night shares, and scaled by the sky's exposure — instead of GraphicsSettings.plain_sky_color(),
## the darkened fog colour, which at noon is the pale grey the owner called "faded". Written every frame
## while the background is a colour (a cheap no-op otherwise), so it follows the clock; the first frame is
## GraphicsSettings' own colour until this node's first _update().
func _apply_flat_background() -> void:
	if _environment.background_mode != Environment.BG_COLOR or _material == null:
		return
	var day_w: float = day_weight(_current_sun_y)
	var night_w: float = night_weight(_current_sun_y)
	var twilight_w: float = clampf(1.0 - day_w - night_w, 0.0, 1.0)
	var zenith: Color = _palette(&"sky_day") * day_w + _palette(&"sky_sunset") * twilight_w + _palette(&"sky_night") * night_w
	var horizon: Color = _palette(&"horizon_day") * day_w + _palette(&"horizon_sunset") * twilight_w + _palette(&"horizon_night") * night_w
	var tone: Color = zenith.lerp(horizon, FLAT_SKY_HORIZON_SHARE)
	# A sky pixel and a flat background colour are not the same thing to the renderer even when both are
	# "this colour at this exposure": MEASURED (tools/sky_check.gd --probe, looking straight up at the zenith
	# colour; the sky pixel is matched by a flat colour of palette × exposure^0.45 and by nothing simpler —
	# 0.3 / 0.6 / 1.0 exposure need gains 0.55 / 0.8 / 1.0), a sky's exposure acts like a gamma-space gain.
	# So the flat colour is the palette tone scaled by exposure^FLAT_EXPOSURE_POWER.
	var exposure: float = float(_material.get_shader_parameter(&"sky_exposure"))
	var gain: float = pow(exposure, FLAT_EXPOSURE_POWER)
	_environment.background_color = Color(tone.r * gain, tone.g * gain, tone.b * gain).linear_to_srgb()


## One of the sky material's colour uniforms (set by build_sky(); opaque white if it somehow is not).
func _palette(uniform: StringName) -> Color:
	var value: Variant = _material.get_shader_parameter(uniform)
	return value as Color if value is Color else Color.WHITE


## Points [param light] so that light travels away from [param direction] — in world space once it is in
## the tree, which is where the map's sun always is by the time the clock runs. A node that is not in a tree
## yet (a tool building a probe) has no world transform to write, so it gets the local basis.
static func _aim(light: Node3D, direction: Vector3) -> void:
	var basis: Basis = _basis_towards(direction)
	if light.is_inside_tree():
		light.global_basis = basis
	else:
		light.basis = basis


static func _world_basis(node: Node3D) -> Basis:
	return node.global_basis if node.is_inside_tree() else node.basis


## A Basis whose +Z is [param direction] — the column a sky shader reads as LIGHT0_DIRECTION and the
## way a DirectionalLight3D's light travels towards the ground. Basis.looking_at() points −Z at its
## target, so it is given the opposite. The up vector only fixes the roll; it is swung aside when the
## direction is vertical, where looking_at() would have no plane to work in.
static func _basis_towards(direction: Vector3) -> Basis:
	var wanted: Vector3 = direction.normalized()
	if wanted.is_zero_approx():
		wanted = Vector3.UP
	var up: Vector3 = Vector3.UP
	if absf(wanted.y) > 0.999:
		up = Vector3(0.0, 0.0, -1.0)
	return Basis.looking_at(-wanted, up)


# --- Generated textures ---------------------------------------------------------------------------


## The four noise textures, built once and cached until clear_cache(): the two cloud layers and the two
## star layers. Each is the zip's own FastNoiseLite setting, generated seamless, with a mip chain —
## the shader looks at the cloud plane down to the horizon, where one pixel covers many texels.
static func _textures() -> Dictionary:
	if not _texture_cache.is_empty():
		return _texture_cache
	# clouds_01: simplex, six octaves, seed 4.
	var cloud_one: FastNoiseLite = FastNoiseLite.new()
	cloud_one.noise_type = FastNoiseLite.TYPE_SIMPLEX
	cloud_one.seed = 4
	cloud_one.fractal_octaves = 6
	# clouds_02: Perlin, eight octaves — the finer, wispier layer the first is multiplied by.
	var cloud_two: FastNoiseLite = FastNoiseLite.new()
	cloud_two.noise_type = FastNoiseLite.TYPE_PERLIN
	cloud_two.fractal_octaves = 8
	# clouds_04, inverted: cellular noise whose cell CENTRES are the bright points — the stars.
	var stars: FastNoiseLite = FastNoiseLite.new()
	stars.noise_type = FastNoiseLite.TYPE_CELLULAR
	stars.fractal_octaves = 3
	# clouds_03: broad cellular cells, the faint variation in the night sky's own colour.
	var variation: FastNoiseLite = FastNoiseLite.new()
	variation.noise_type = FastNoiseLite.TYPE_CELLULAR
	variation.frequency = 0.008
	# One noise, size, invert and skirt per texture; the four are independent, so they are generated side
	# by side on the worker pool: ~365 ms for the slowest instead of ~1 s for the sum, on the main thread
	# while a battle's loading overlay is up. The images are made off-thread (pure data, each task writes
	# its own slot) and become textures here, where the RenderingServer is used.
	var noises: Array[FastNoiseLite] = [cloud_one, cloud_two, stars, variation]
	var sizes: Array[int] = [CLOUD_RESOLUTION, CLOUD_RESOLUTION, STAR_RESOLUTION, NIGHT_VARIATION_RESOLUTION]
	var inverts: Array[bool] = [false, false, true, false]
	var skirts: Array[float] = [0.2, 0.4, 0.2, 0.2]
	var images: Array[Image] = [null, null, null, null]
	var generate: Callable = func(index: int) -> void:
		var image: Image = noises[index].get_seamless_image(sizes[index], sizes[index], inverts[index], false, skirts[index])
		image.generate_mipmaps()
		images[index] = image
	var group: int = WorkerThreadPool.add_group_task(generate, noises.size(), -1, true, "DynamicSky noise")
	WorkerThreadPool.wait_for_group_task_completion(group)
	_texture_cache = {
		"cloud_01": ImageTexture.create_from_image(images[0]),
		"cloud_02": ImageTexture.create_from_image(images[1]),
		"stars": ImageTexture.create_from_image(images[2]),
		"night_variation": ImageTexture.create_from_image(images[3]),
	}
	return _texture_cache
