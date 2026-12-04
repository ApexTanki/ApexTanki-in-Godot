class_name EnvironmentRules
extends RefCounted
## EnvironmentRules — what the GRAPHICS page makes of one Environment: the tone mapping, the effects
## this game holds off, the Skybox row (the sky or a plain colour, and where the ambient comes from), the
## Fog row (on/off and how far the haze reaches) and the Lighting row's flat ambient. Everything is
## written on top of what the Environment's owner authored and taken back exactly when the level moves,
## which is what the per-Environment memos below are for. It reads the levels from the RenderOptions it is
## given; the GraphicsSettings autoload owns the one instance and is its only caller
## (apply_to_environment()).
##
## skybox — Off / Low / Medium / High / Ultra (default Medium)
##   Off    — background_mode = BG_COLOR with plain_sky_color(): the map's own fog colour
##            (Environment.fog_light_color, written by MapEnvironment from the JSON "fogColor"),
##            darkened by SKY_OFF_DARKEN and never allowed below SKY_OFF_MIN_VALUE brightness, so a
##            winter map keeps its pale haze and a space map a near-black blue — never a black screen.
##            The ambient source falls back to AMBIENT_SOURCE_COLOR (the map's own lightened
##            shadowColor), because there is no sky left to sample. Environment.sky is left assigned,
##            so switching back needs no reload. (A map with the dynamic sky replaces that colour from its
##            first frame with the sky's own tone at the current hour — DynamicSky._apply_flat_background().)
##   Low … Ultra — the map's own sky is the background (BG_SKY, or BG_CANVAS for a space map's aurora)
##            and the ambient goes back to the source the map's owner recorded (SKY_AMBIENT_SOURCE_META).
##            The four levels are the dynamic sky's (DynamicSky.write_quality(), which owns the tiers): Low
##            draws the gradient, the sun, the moon and the stars with no clouds, Medium adds both cloud
##            layers, High the parallax that gives them depth, Ultra frayed edges, the sun's silver lining and
##            a realtime radiance cubemap. A space map's cube faces and WINTER NIGHT's panorama are single
##            pictures with no tiers, so Low … Ultra are the same picture there.
##   An Environment that carries no Sky at all (the garage preview's deliberate flat backdrop) is
##   never touched by this option: there is no skybox there to switch off.
##
## fog — Off / Low / Medium / High (default High; Ultra was removed on 2026-10-05)
##   Off    — fog_enabled = false. The density, colour and depth range are left untouched, so
##            switching back restores the map's own fog without reloading anything.
##   Low … High — fog_enabled = true for maps that ask for fog. "Asks for fog" is the fog_enabled its
##            owner authored: the three maps with fogAlpha 0 (madness, madness_old, platform) stay
##            fogless and so does every Environment that never mentioned fog — the garage preview's
##            among them. It is remembered per Environment (_fog_enabled_bases), because this script
##            overwrites the flag it has to read, and it cannot be inferred from fog_density (Godot's
##            default for that is 0.01, not 0).
##   High   — the map's own fog, exactly as MapEnvironment wrote it from the map's fogAlpha / fogColor:
##            the original's fog, calibrated in docs/MAP_LOADER.md.
##   Low / Medium — the same fog pushed back (FOG_REACH_SCALES): thinner at every distance.
##   Every change is made on top of what the map authored and taken back exactly when the level moves
##   (_fog_feature_bases); see RenderConstants.FOG_REACH_SCALES for the numbers.
##
## lighting Off — the environment's ambient energy is multiplied by NO_SUN_AMBIENT_SCALE so the map
##   stays readable without its sun (ShadowRules.apply_to_sun() hides the DirectionalLight3D): a flat,
##   shadowless ambient look instead of a dark one. The authored energy is remembered per Environment
##   and restored when the level goes back up (apply_ambient_energy()).
##
## gamma — 70 … 130 %, saturation — 50 … 150 % (both default 100; 2026-10-13. A deliberate departure from the
##   original, which had neither: docs/GRAPHICS_SPEC.md §3.13)
##   The Environment's own adjustment stage, which the renderer runs on the drawn 3D frame after the tone
##   mapper, in display values: saturation is adjustment_saturation = value / 100, and gamma is a 1D ramp in
##   adjustment_color_correction through which each channel is looked up, out = in ^ (100 / gamma) — black
##   stays black, white stays white and a higher value lifts the mid-tones (gamma_curve()). One ramp per value,
##   built the first time that value is asked for and shared by every Environment (gamma_ramp()). The interface
##   is not part of the 3D frame and is not touched.
##   100 / 100 SWITCHES NOTHING ON: the Environment is left exactly as its owner made it, so the default frame
##   is the frame of every build before these rows. When a value moves, the stage is switched on and what the
##   owner had there is remembered; back on 100 / 100 exactly that is put back. The memo is a meta on the
##   Environment itself (RenderConstants.ADJUSTMENT_BASE_META), not a table here like the others: the battle
##   screen deep-copies the scene's Environment after this script has already written it, and the copy — a new
##   object with a copy of the ramp — must still be known as adjusted by this script, or it would keep the
##   gamma it was copied with for the whole battle.
##   Unlike the rows above, these two reach EVERY Environment handed to apply(), the garage's hangar and the
##   Environments without a Sky included: they are the player's screen, not a map's look. The one exception is
##   an Environment whose owner switched the adjustment stage on itself (ColorGrade, which no screen applies
##   since 2026-10-10): it has one colour-correction slot and it is the owner's, so it is left alone.
##
## NOT HERE: global illumination, SSAO, SSIL, SSR, volumetric fog, glow, depth of field, reflection
## probes. SDFGI *replaces* the Environment's ambient instead of adding to it and so discards the
## per-map calibration (docs/GRAPHICS_SPEC.md §6); SSIL and SSR reuse previous frames, which nothing in
## this client may do; SSAO, volumetric fog and the ReflectionProbe were deleted with their rows, SSR and glow
## with theirs (2026-10-05). All of them are held off on every Environment by
## disable_scene_filters().
##
## WHICH ENVIRONMENTS. One that sits on a WorldEnvironment in the tree is found by GraphicsSettings'
## node_added hook. An Environment its owner keeps to itself — the battle screen and tools/map_preview.gd
## deep-copy the scene's Environment, so MapEnvironment can mutate it without touching the shared
## resource — never passes node_added, and its owner calls GraphicsSettings.apply_to_environment()
## instead:
##   * MapEnvironment.apply() and .apply_skybox() do it at the end, after writing the map's own sky,
##     fog and ambient, so the map's very first rendered frame already shows the player's choices;
##   * BattleScreen does it once in _ready() (its fresh copy) and again on GraphicsSettings.changed, which
##     is how a level changed during a battle reaches the running map without reloading anything.

## The option model the levels are read from.
var _options: RenderOptions = null

## Environment instance id → { "base": float, "written": float }: the ambient energy its owner
## authored and the value this script last wrote, so the "lighting Off" boost can be
## undone exactly and a later MapEnvironment.apply() (which writes its own energy) is picked up
## as a new base instead of being multiplied twice.
var _ambient_energy_bases: Dictionary[int, Dictionary] = {}

## Environment instance id → { "base": bool, "written": bool }: the same memo for fog_enabled — the
## flag its owner authored (MapEnvironment's fogAlpha > 0, or false for an Environment that never
## mentioned fog) and the value this script last wrote. Without it the authored intent would be lost
## the first time the Fog row was Off, and it cannot be recovered from fog_density (Godot's
## default is 0.01, so "density > 0" is true for an Environment that never asked for fog).
var _fog_enabled_bases: Dictionary[int, Dictionary] = {}

## Environment instance id → { property: { "base": float, "written": float } } for the two fog
## properties the levels move (the depth begin and end, FOG_REACH_SCALES): what the map authored and what this
## script last wrote, the same memo as the ambient energy's, so another level takes back exactly what
## this one did and a re-authored map is picked up as a new base.
var _fog_feature_bases: Dictionary[int, Dictionary] = {}

## Gamma in percent → its ramp (gamma_ramp()): each is built once and handed to every Environment.
var _gamma_ramps: Dictionary[int, ImageTexture] = {}


func _init(options: RenderOptions) -> void:
	_options = options


## Every rule on [param environment] (not null), in the order they depend on each other: the effects
## held off, the skybox, the fog flag, the ambient energy, the tone mapping and the fog's reach, then gamma
## and saturation.
## The Environment's owner (MapEnvironment, or any other) has written the map's own values before this
## runs, so the player's choices end up on top of them.
func apply(environment: Environment) -> void:
	# A new Environment (a map, a garage preview) is where the memos of freed ones are dropped: apply_all() alone left
	# three per play cycle behind while no option changed (perf pass: soak probe, _fog_* / _ambient_* +3 per cycle).
	if not _fog_enabled_bases.has(environment.get_instance_id()):
		prune_memos()
	disable_scene_filters(environment)
	apply_skybox(environment)
	apply_fog(environment)
	apply_ambient_energy(environment)
	apply_world_effects(environment)
	apply_adjustments(environment)


## The flat sky colour used while the skybox is off: the map's own fog colour (its horizon haze),
## darkened a little and floored at SKY_OFF_MIN_VALUE so it always reads as sky, never as black.
static func plain_sky_color(environment: Environment) -> Color:
	var color: Color = RenderConstants.SKY_OFF_FALLBACK_COLOR
	if environment != null and environment.fog_light_color.v > 0.01:
		color = environment.fog_light_color
	color = color.darkened(RenderConstants.SKY_OFF_DARKEN)
	if color.v < RenderConstants.SKY_OFF_MIN_VALUE:
		color.v = RenderConstants.SKY_OFF_MIN_VALUE
	color.a = 1.0
	return color


func apply_skybox(environment: Environment) -> void:
	# An Environment without a Sky has no skybox to switch off, and its background is somebody's
	# deliberate flat colour (the garage preview's backdrop): leave it alone entirely.
	if environment.sky == null or environment.has_meta(RenderConstants.LEAVE_ALONE_META):
		return
	if _options.skybox_enabled():
		# A space map's background is the aurora canvas (SpaceSky), drawn behind the world through
		# BG_CANVAS; every other map's is its own Sky (the dynamic one, or WINTER NIGHT's panorama). The Sky is
		# left assigned as the reflection source on both (and as the ambient source on a space map, see
		# _authored_ambient_source()).
		# has_meta() guards the read: get_meta() treats a null default as "no default" and logs an error on
		# every non-space Environment otherwise.
		if environment.has_meta(RenderConstants.SPACE_SKY_CANVAS_META):
			environment.background_mode = Environment.BG_CANVAS
			environment.background_canvas_max_layer = int(environment.get_meta(RenderConstants.SPACE_SKY_CANVAS_META))
		else:
			environment.background_mode = Environment.BG_SKY
		# The source the Environment's owner asked for, not "it has a Sky, so the sky lights it": a
		# day or night map's skybox is a background and a reflection only. See SKY_AMBIENT_SOURCE_META.
		environment.ambient_light_source = _authored_ambient_source(environment)
		return
	environment.background_color = plain_sky_color(environment)
	environment.background_mode = Environment.BG_COLOR
	# No sky to sample: the ambient falls back to the map's own (lightened) shadow colour.
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR


## The ambient source [param environment]'s owner recorded (SKY_AMBIENT_SOURCE_META), or
## AMBIENT_SOURCE_SKY for an Environment that carries a Sky and never recorded one — which is what
## every skybox in this game did before there were two kinds of them.
static func _authored_ambient_source(environment: Environment) -> int:
	if not environment.has_meta(RenderConstants.SKY_AMBIENT_SOURCE_META):
		return Environment.AMBIENT_SOURCE_SKY
	return int(environment.get_meta(RenderConstants.SKY_AMBIENT_SOURCE_META))


## fog_enabled = the owner's authored flag and the player's Fog row (any level but Off). The authored
## flag is re-read whenever the Environment no longer holds what this script last wrote, so
## MapEnvironment.apply() (fogAlpha > 0) and apply_skybox() (which calls back here with the flag this
## script itself wrote) are both handled, and the row can only ever take fog away — never add it to an
## Environment that never asked for any, such as the garage preview's flat backdrop.
##
## The density is remembered with the flag purely to tell those two apart: a bool has only two
## states, so "the flag still equals what I wrote" is not on its own proof that nobody re-authored
## it — with the row Off, this script writes false, and a map whose fogAlpha is 0 then writes
## false as well. MapEnvironment always writes fog_density with fog_enabled, so a density that moved
## is that missing evidence.
func apply_fog(environment: Environment) -> void:
	var id: int = environment.get_instance_id()
	var current: bool = environment.fog_enabled
	var density: float = environment.fog_density
	var authored: bool = current
	var memo: Dictionary = _fog_enabled_bases.get(id, {})
	if environment.has_meta(RenderConstants.FOG_AUTHORED_META):
		authored = bool(environment.get_meta(RenderConstants.FOG_AUTHORED_META))
	elif not memo.is_empty() and current == bool(memo.get("written", false)) \
			and is_equal_approx(density, float(memo.get("density", density))):
		authored = bool(memo.get("base", current))
	var target: bool = authored and _options.fog_enabled()
	environment.fog_enabled = target
	_fog_enabled_bases[id] = {"base": authored, "written": target, "density": density}


## ambient_light_energy = the owner's authored value, times NO_SUN_AMBIENT_SCALE while lighting is
## Off. The authored value is re-read whenever it differs from what this script last wrote, so
## MapEnvironment's night preset (which lowers it) is never multiplied twice or undone.
func apply_ambient_energy(environment: Environment) -> void:
	var id: int = environment.get_instance_id()
	var current: float = environment.ambient_light_energy
	var base_energy: float = current
	var memo: Dictionary = _ambient_energy_bases.get(id, {})
	if not memo.is_empty() and is_equal_approx(current, float(memo.get("written", 0.0))):
		base_energy = float(memo.get("base", current))
	var target: float = base_energy if _options.dynamic_lighting_enabled() else base_energy * RenderConstants.NO_SUN_AMBIENT_SCALE
	environment.ambient_light_energy = target
	_ambient_energy_bases[id] = {"base": base_energy, "written": target}


## The tone mapping and the fog's reach for the Fog row's level (docs/GRAPHICS_SPEC.md §2-3).
##
## An Environment that carries no Sky is left alone here completely — that is somebody's deliberate
## flat backdrop (the garage's tank preview), not a map world: it has no skybox to switch, no map
## fog to layer onto, and its own tone mapping is part of how the garage was calibrated.
func apply_world_effects(environment: Environment) -> void:
	if environment.sky == null or environment.has_meta(RenderConstants.LEAVE_ALONE_META):
		return
	environment.tonemap_mode = RenderConstants.TONEMAP_MODE
	environment.tonemap_exposure = RenderConstants.TONEMAP_EXPOSURE
	environment.tonemap_white = RenderConstants.TONEMAP_WHITE
	var level: int = _options.fog_level()
	_apply_fog_feature(environment, &"fog_depth_begin", RenderConstants.FOG_REACH_SCALES[level], 0.0, false)
	_apply_fog_feature(environment, &"fog_depth_end", RenderConstants.FOG_REACH_SCALES[level], 0.0, false)


## [param property] = what the map authored × [param scale] + [param added], clamped to 0..1 when
## [param fraction] (sun scatter and aerial perspective are fractions; the depth distances are metres).
## The authored value is re-read whenever the Environment no longer holds what this script last wrote,
## so a map that re-authors it (MapEnvironment.apply() writes the depth range, WinterBlizzard's night
## preset its own) is a new base, and another level takes back exactly what this one did.
func _apply_fog_feature(environment: Environment, property: StringName, scale: float, added: float,
		fraction: bool) -> void:
	var id: int = environment.get_instance_id()
	var current: float = float(environment.get(property))
	var memos: Dictionary = _fog_feature_bases.get(id, {})
	var memo: Dictionary = memos.get(property, {})
	var base_value: float = current
	if not memo.is_empty() and is_equal_approx(current, float(memo.get("written", NAN))):
		base_value = float(memo.get("base", current))
	var target: float = base_value * scale + added
	if fraction:
		target = clampf(target, 0.0, 1.0)
	environment.set(property, target)
	memos[property] = {"base": base_value, "written": target}
	_fog_feature_bases[id] = memos


## Gamma and saturation on [param environment] (the header's "gamma … saturation" has the whole rule): nothing at
## all while both are 100 and this script never switched the stage on there; the stage on, with the ramp and the
## saturation, while either is not; and the owner's own values back when both return to 100. An Environment whose
## adjustment stage its owner switched on — or took over after this script had — is the owner's and is left alone.
func apply_adjustments(environment: Environment) -> void:
	var gamma: int = _options.gamma()
	var saturation: float = float(_options.saturation()) / 100.0
	var neutral: bool = gamma == SettingsStore.STEP_DEFAULTS[SettingsStore.KEY_GAMMA] and is_equal_approx(saturation, 1.0)
	# { "brightness", "contrast", "saturation": float, "correction": Texture }: the stage as the owner left it
	# when this script switched it on; plus "written_saturation" and "written_ramp", what this script put there.
	var base: Dictionary = {}
	if environment.has_meta(RenderConstants.ADJUSTMENT_BASE_META):
		base = environment.get_meta(RenderConstants.ADJUSTMENT_BASE_META)
		if not _holds_written_adjustments(environment, base):
			# The owner wrote the stage after this script did: what is there now is the owner's.
			environment.remove_meta(RenderConstants.ADJUSTMENT_BASE_META)
			base = {}
	if base.is_empty():
		if neutral or environment.adjustment_enabled:
			return
		base = {"brightness": environment.adjustment_brightness, "contrast": environment.adjustment_contrast,
			"saturation": environment.adjustment_saturation, "correction": environment.adjustment_color_correction}
	if neutral:
		environment.adjustment_enabled = false
		environment.adjustment_brightness = float(base["brightness"])
		environment.adjustment_contrast = float(base["contrast"])
		environment.adjustment_saturation = float(base["saturation"])
		environment.adjustment_color_correction = base["correction"] as Texture
		environment.remove_meta(RenderConstants.ADJUSTMENT_BASE_META)
		return
	var ramp: ImageTexture = gamma_ramp(gamma)
	environment.adjustment_enabled = true
	# The stage was off, so whatever brightness and contrast it carried never showed: they stay out of the picture.
	environment.adjustment_brightness = 1.0
	environment.adjustment_contrast = 1.0
	environment.adjustment_saturation = saturation
	environment.adjustment_color_correction = ramp
	base["written_saturation"] = saturation
	base["written_ramp"] = ramp != null
	environment.set_meta(RenderConstants.ADJUSTMENT_BASE_META, base)


## True while [param environment]'s adjustment stage still holds what this script last wrote there ([param base]):
## switched on, with that saturation, and with a gamma ramp or with no table at all. A ramp is known by its own
## meta, not by being the one in _gamma_ramps: a deep copy of the Environment carries a copy of the texture.
static func _holds_written_adjustments(environment: Environment, base: Dictionary) -> bool:
	var correction: Texture = environment.adjustment_color_correction
	var holds_ramp: bool = correction != null and correction.has_meta(RenderConstants.GAMMA_RAMP_META)
	return environment.adjustment_enabled \
		and is_equal_approx(environment.adjustment_saturation, float(base.get("written_saturation", 1.0))) \
		and holds_ramp == bool(base.get("written_ramp", false)) and (holds_ramp or correction == null)


## What a display value [param value] (0 … 1) becomes at gamma [param gamma] percent: value ^ (100 / gamma).
## 0 and 1 stay; above 100 the mid-tones are lifted, below 100 lowered; 100 is the value itself.
static func gamma_curve(value: float, gamma: int) -> float:
	return pow(clampf(value, 0.0, 1.0), 100.0 / float(maxi(gamma, 1)))


## The ramp of gamma [param gamma] percent, or null for 100 (no curve, so no texture and no lookup): a
## RenderConstants.GAMMA_RAMP_WIDTH × 1 texture whose texel i holds gamma_curve() of i / (width − 1) on every
## channel. The renderer looks each channel of the frame up in it with a linear filter, so the first texel is
## black's and the last one white's, exactly. Half floats: an 8-bit ramp would round every level twice.
## Built once per value and kept (_gamma_ramps) — every Environment gets the same texture, and moving the row
## back to a value it had costs nothing.
func gamma_ramp(gamma: int) -> ImageTexture:
	if gamma == SettingsStore.STEP_DEFAULTS[SettingsStore.KEY_GAMMA]:
		return null
	if _gamma_ramps.has(gamma):
		return _gamma_ramps[gamma]
	var width: int = RenderConstants.GAMMA_RAMP_WIDTH
	var image: Image = Image.create_empty(width, 1, false, Image.FORMAT_RGBAH)
	for texel: int in width:
		var level: float = gamma_curve(float(texel) / float(width - 1), gamma)
		image.set_pixel(texel, 0, Color(level, level, level, 1.0))
	var ramp: ImageTexture = ImageTexture.create_from_image(image)
	ramp.set_meta(RenderConstants.GAMMA_RAMP_META, gamma)
	_gamma_ramps[gamma] = ramp
	return ramp


## Environment effects this game does not use, held off on every Environment it shows (with a Sky or
## without, so the garage preview's too): glow lays a blurred copy of the bright areas over the
## frame (its Box lighting row, and with it the glow, were deleted on 2026-10-05); SSR, SDFGI and SSIL
## reuse previous frames (SSIL gathers from the previous frame's colour buffer; the Reflection quality row
## that switched SSR on was deleted the same day); SSAO and volumetric fog were deleted from the GRAPHICS
## page with their rows (the owner's request of 2026-09-23). No scene, map or option enables them; this
## keeps the render core the one owner of that state, as ViewportRules.apply() is for TAA, FXAA and 3D
## scaling. tools/motion_probe.gd fails a run in which any of the frame-blending ones is on.
static func disable_scene_filters(environment: Environment) -> void:
	environment.glow_enabled = false
	environment.ssr_enabled = false
	environment.sdfgi_enabled = false
	environment.ssil_enabled = false
	environment.ssao_enabled = false
	environment.volumetric_fog_enabled = false


## Drops the fog / ambient memos of Environments that have been freed (one per battle at most).
func prune_memos() -> void:
	for id: int in _ambient_energy_bases.keys():
		if not is_instance_id_valid(id):
			_ambient_energy_bases.erase(id)
	for id: int in _fog_enabled_bases.keys():
		if not is_instance_id_valid(id):
			_fog_enabled_bases.erase(id)
	for id: int in _fog_feature_bases.keys():
		if not is_instance_id_valid(id):
			_fog_feature_bases.erase(id)
