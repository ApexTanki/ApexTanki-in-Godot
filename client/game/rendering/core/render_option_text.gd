class_name RenderOptionText
extends RefCounted
## RenderOptionText — the vocabulary of the graphics options: the id of every option,
## the text values each one takes, and the reading of such a text into the number the option's typed
## setter takes. Constants and static functions only: it holds no value (RenderOptions does) and makes
## no engine call. The settings screen and its set_graphics_option(), and the dev tools
## (ui_shot --graphics=, --dialog-option=, gfx_bench --configs, map_preview), all go through
## GraphicsSettings.set_option(), so the spelling of an option exists exactly once — here.
##
## THE PAGE AS THE OWNER ASKED FOR IT (2026-09-23): every option is a drop-down, not a checkbox; the
## Shaders master switch is gone, and so are the three rows it overrode — ambient occlusion (SSAO),
## volumetric fog and reflections (the map's ReflectionProbe) — together with their effects, which
## are held off on every Environment (EnvironmentRules.disable_scene_filters()); every remaining render
## option has Low / Medium / High / Ultra, each level doing something of its own; anisotropic filtering
## 2×–16× is new. None of those levels comes from the reference client — its
## GRAPHICS tab is eleven checkboxes (GraphicSettingsTab.as:57-81) — so every number that is not
## a measurement is an owner-directed ASSUMPTION and says so. The original's own on/off switch sits
## inside the levels where it has one (lighting Low is its "Dynamic lighting" off).
##
## THE PAGE AS IT IS SINCE 2026-10-05 (the GPU-balanced lighting pass): the Low latency mode, Sun shaft
## quality, Reflection quality, Box lighting and Entity culling rows are gone, and "Texture filtering" is
## named what it is, Anisotropic filtering. The three effects that were Off by default went with their code
## (the GPU-paced frame rate, the screen-space shaft pass, SSR). Box lighting's glow post-effect is gone for
## good and the bonus crates' own lights now follow the Lighting row alone. Entity culling is not an option any
## more; the feature itself (occlusion culling, the remote tanks' detail tiers, the far-light cull, the props' distance
## ranges) and the sun shafts were removed on 2026-11-05.
##
## THE ROWS (what each level does is written where it is applied; the same table is in
## docs/GRAPHICS_SPEC.md §3 and docs/UI_SPEC.md "SettingsDialog"). Levels are SettingsStore.QUALITY_OFF …
## QUALITY_ULTRA; the defaults live in SettingsStore next to the keys they are stored under.
##   skybox     Off / Low / Medium / High / Ultra (default Medium)   EnvironmentRules.apply_skybox()
##   shadows    Off / Low / Medium, shown Off / ON / ON+ (default Low = ON; four levels up to 2026-11-05)   ShadowRules
##   fog        Off / Low / Medium / High (default High)             EnvironmentRules.apply_fog()
##   particles  Off / On (default On)                                GraphicsSettings.apply_to_particles()
##   lighting   Off / Low / Medium / High (default Low; High until 2026-10-22)   ShadowRules.apply_to_sun(), the effect lights
##   aa         Off / 2× / 4× / 8× (default 4×)                      ViewportRules
##   filtering  Off / 2× / 4× / 8× / 16× (default 4×; 8× until 2026-10-22)       ViewportRules
##   mipmapping Off / On (default On)                                GraphicsSettings.apply_texture_sampling()
##   fps_mode   Adaptive / Unlocked (default Adaptive)               FramePacing
##   display_mode, preset, legacy_bushes, shot_marks, show_fps — the other "extras" (EXTRA_DEFAULTS),
##   stored as text.
##
## THE CHECKBOX PAGE OF 2026-10-09 (the owner's request: the original's checkbox page). Every row was a
## checkbox again, except Anti-aliasing, Anisotropic filtering and the new FPS mode, which were drop-downs.
## A checked box is the row's "on" (parse_quality(): its default level), an empty one its "off". The Display
## mode row was the Full screen box, and the FPS slider became the FPS mode: Adaptive holds the game at 60
## frames a second, Unlocked at the refresh rate of the monitor the window is on. There is no unlimited frame
## rate and no VSync of any kind (FramePacing).
## Ultra was removed from shadows, fog and lighting on 2026-10-05. The particles row is two of its old
## levels since the same day: Off is the old Low (SettingsStore.QUALITY_LOW) and On the old Medium
## (QUALITY_MEDIUM), which is what the page's default always drew.
##
## SINCE 2026-10-13 (the owner's request: "a wider and bigger choice of graphics changes". The original has
## none of the rows below; each is a deliberate departure, docs/GRAPHICS_SPEC.md §3.13):
##   EVERY ROW'S WHOLE RANGE IS THE PLAYERS'. option_values() answers the full list of every option a player
##   can set, cheapest first where there is a cost, and the presets (GraphicsSettings.apply_preset()) are
##   theirs as well: no level is the dev tools' alone any more.
##   aa_mode       Off / FXAA / SMAA / MSAA (default MSAA; FXAA since 2026-10-22): which anti-aliasing draws the 3D world. MSAA
##                 draws with the samples of the aa row; the other three draw with none. ViewportRules.
##   render_scale  50 / 60 / 70 / 80 / 90 / 100 (default 100): the percentage of its resolution the 3D
##                 world is drawn at, on the root viewport alone. ViewportRules.
##   resolution    native (default) or one of RenderConstants.STANDARD_RESOLUTIONS that the screen the window
##                 is on holds: the size of the window in a window, the height the 3D world is drawn at in
##                 borderless and full screen. FramePacing (the window), ViewportRules (the 3D scale).
##   gamma         70 … 130 in steps of 5 (default 100), percent: out = in ^ (100 / gamma) on the drawn 3D
##                 frame, so a higher value lifts the mid-tones. EnvironmentRules.
##   saturation    50 … 150 in steps of 5 (default 100), percent. EnvironmentRules.
##   fov           0 … 20 (default 0): the degrees added to the battle camera's own vertical field of view.
##                 The battle camera applies it (GraphicsSettings.fov_bonus_degrees()).
## The low-end PC profile that was added on the morning of the same day ("low_end") is gone again, with its
## override layer: these rows are what the owner asked for in its place.
##
## THE ON/OFF PAGE OF 2026-10-22 (the owner's requirement: every user-facing graphics option a simple ON/OFF check box,
## no Low / Medium / High / Ultra or other tier a player picks, no graphics slider, no quality drop-down; a fixed
## quality behind a ticked box). The settings window's GRAPHICS tab is fourteen boxes and nothing else; its IMAGE tab,
## the drop-downs and the sliders are gone. A ticked box asks set_option() for BOX_ON_VALUES[id], a cleared one for
## BOX_OFF_VALUES[id] — the profile, the one table of what each box means:
##   skybox medium / off (every level above Off draws the same legacy cube sky)
##   fog high / off            lighting low / off (the sun, no shot lights)         particles on / off
##   aa_mode msaa (2×) / off   filtering 4 / 0                                      mipmapping on / off
##   (shadows and the 3D scaling are drop-downs since 2026-11-05: shadows Off / ON / ON+ = off / low / medium, the
##   scaling 100 % … 50 %.)
##   display_mode borderless / windowed                fps_mode unlocked / adaptive
##   show_fps, shot_marks, legacy_bushes on / off      (tank_shadows, RSC's ambient tank shadow: removed 2026-10-25)
## Each ladder row's ON level is its default (SettingsStore.QUALITY_DEFAULTS), so "on" (ON_VALUES) still means "the
## row's default level" and is exactly the box; every box's default is one of its two values, on every architecture
## (ticked but for Legacy bushes, Full screen and Unlocked FPS).
## SettingsStore.normalise_graphics_profile() folds what an older build stored onto the boxes once on load. The rest —
## every level, the MSAA samples, the other anti-aliasing modes, the resolution, the render scale, gamma, saturation,
## the field of view, the presets — stays in this vocabulary for the dev tools (ui_shot --graphics=, gfx_bench), and no
## control of the game reaches it.

# --- Option ids: the vocabulary set_option() takes, shared by the settings screen's rows and
# --- its set_graphics_option(), and by the dev tools (ui_shot --graphics=, --dialog-option=,
# --- gfx_bench --configs, map_preview), so the spelling of an option exists exactly once.
const OPTION_SKYBOX: String = "skybox"
const OPTION_SHADOWS: String = "shadows"
const OPTION_FOG: String = "fog"
const OPTION_PARTICLES: String = "particles"
const OPTION_LIGHTING: String = "lighting"
const OPTION_ANTI_ALIASING: String = "aa"
const OPTION_TEXTURE_FILTERING: String = "filtering"
const OPTION_MIPMAPPING: String = "mipmapping"
const OPTION_DISPLAY_MODE: String = "display_mode"
## The display mode in which the window is a window: the one mode in which the Resolution row sizes the window
## instead of stretching the picture over the screen (RenderOptions.stretch_size()). The other two are "borderless"
## and "fullscreen".
const DISPLAY_MODE_WINDOWED: String = "windowed"
const OPTION_PRESET: String = "preset"
const OPTION_LEGACY_BUSHES: String = "legacy_bushes"
## The frame-rate option (the owner's request of 2026-10-09): "adaptive" holds the game at
## FramePacing.ADAPTIVE_FPS, "unlocked" at the refresh rate of the monitor the window is on. Process-global
## — Engine.max_fps — so FramePacing.apply_display() writes it once per apply instead of per viewport.
const OPTION_FPS_MODE: String = "fps_mode"
const FPS_MODE_ADAPTIVE: String = "adaptive"
const FPS_MODE_UNLOCKED: String = "unlocked"
## Whether a shot leaves its mark on what it hits (WeaponDecal), and whether the battle shows the FPS and
## ping frame (BattleFieldNetStats).
const OPTION_SHOT_MARKS: String = "shot_marks"
const OPTION_SHOW_FPS: String = "show_fps"
## The rows of 2026-10-13 ("SINCE 2026-10-13" above): the anti-aliasing mode and its four values, the 3D render
## scale in percent (SettingsStore.RENDER_SCALE_LEVELS), the resolution and the value that means "the screen's
## own", and the three whole-number rows.
const OPTION_AA_MODE: String = "aa_mode"
const AA_MODE_OFF: String = "off"
const AA_MODE_FXAA: String = "fxaa"
const AA_MODE_SMAA: String = "smaa"
const AA_MODE_MSAA: String = "msaa"
const OPTION_RENDER_SCALE: String = "render_scale"
const OPTION_RESOLUTION: String = "resolution"
const RESOLUTION_NATIVE: String = "native"
const OPTION_GAMMA: String = "gamma"
const OPTION_SATURATION: String = "saturation"
const OPTION_FOV: String = "fov"
## The options stored as text rather than as a level or a number, and the value each starts on. (The resolution
## is text too, but what it may be depends on the screen: RenderOptions keeps it apart.)
## The anti-aliasing mode starts on MSAA, the box's ON value, since 2026-11-05 (FXAA from 2026-10-22 until then), with
## the 2× samples of SettingsStore.DEFAULT_MSAA_LEVEL.
const EXTRA_DEFAULTS: Dictionary = {"display_mode": "windowed", "preset": "custom", "legacy_bushes": "off",
	"fps_mode": "adaptive", "shot_marks": "on", "show_fps": "on", "aa_mode": "msaa"}
## The three options whose value is a whole number on a stepped range, and the SettingsStore key each is stored
## under (its STEP_* tables hold the range, the step and the default).
const STEP_OPTION_KEYS: Dictionary[String, String] = {
	OPTION_GAMMA: SettingsStore.KEY_GAMMA,
	OPTION_SATURATION: SettingsStore.KEY_SATURATION,
	OPTION_FOV: SettingsStore.KEY_FOV_BONUS,
}
## A frame-rate cap for the dev tools alone (GraphicsSettings.set_fps_cap(), --graphics=fps:120): a tool that
## measures at a given frame rate holds the process there. It is not an option of the page and is never
## stored; set_option() takes a whole number from 1 to MAX_TOOL_FPS as text.
const OPTION_FPS_CAP: String = "fps"
const MAX_TOOL_FPS: int = 1000
## The quality options that are an Off / On pair, not a ladder: Soft particles (Off = SettingsStore.QUALITY_LOW,
## On = QUALITY_MEDIUM, the page's old default). option_values() lists them as "off" and "on".
const TOGGLE_QUALITY_OPTIONS: Array[String] = [OPTION_PARTICLES]
## Every id set_option() accepts. An unknown id warns and changes nothing. (The order is this list's own: the
## settings screen arranges its rows itself.)
const OPTION_IDS: Array[String] = [OPTION_SKYBOX, OPTION_SHADOWS, OPTION_FOG, OPTION_PARTICLES,
	OPTION_LIGHTING, OPTION_AA_MODE, OPTION_ANTI_ALIASING, OPTION_TEXTURE_FILTERING, OPTION_MIPMAPPING,
	OPTION_RESOLUTION, OPTION_RENDER_SCALE, OPTION_GAMMA, OPTION_SATURATION, OPTION_FOV, OPTION_FPS_MODE,
	OPTION_FPS_CAP, OPTION_DISPLAY_MODE, OPTION_PRESET, OPTION_LEGACY_BUSHES, OPTION_SHOT_MARKS, OPTION_SHOW_FPS]
## THE ON/OFF PAGE (header): what a ticked box of the GRAPHICS tab asks set_option() for, and what a cleared one asks for,
## by option id — the profile. A box is shown ticked while its option is anything but its OFF value. The Anti-aliasing box
## is 2× MSAA when ticked (SettingsStore.DEFAULT_MSAA_LEVEL; owner request of 2026-11-05). Dynamic shadows and the 3D
## scaling are not boxes since that day but drop-downs (SettingsDialog.GRAPHICS_SELECTS: shadows off / low / medium shown
## as Off / ON / ON+).
const BOX_ON_VALUES: Dictionary[String, String] = {
	OPTION_SHOW_FPS: "on", OPTION_MIPMAPPING: "on", OPTION_SKYBOX: "medium", OPTION_FOG: "high",
	OPTION_SHOT_MARKS: "on", OPTION_LEGACY_BUSHES: "on",
	OPTION_LIGHTING: "low", OPTION_PARTICLES: "on", OPTION_AA_MODE: AA_MODE_MSAA, OPTION_TEXTURE_FILTERING: "4",
	OPTION_DISPLAY_MODE: "borderless", OPTION_FPS_MODE: FPS_MODE_UNLOCKED,
}
const BOX_OFF_VALUES: Dictionary[String, String] = {
	OPTION_SHOW_FPS: "off", OPTION_MIPMAPPING: "off", OPTION_SKYBOX: "off", OPTION_FOG: "off",
	OPTION_SHOT_MARKS: "off", OPTION_LEGACY_BUSHES: "off",
	OPTION_LIGHTING: "off", OPTION_PARTICLES: "off", OPTION_AA_MODE: AA_MODE_OFF, OPTION_TEXTURE_FILTERING: "0",
	OPTION_DISPLAY_MODE: DISPLAY_MODE_WINDOWED, OPTION_FPS_MODE: FPS_MODE_ADAPTIVE,
}
## The five options with quality levels, and the SettingsStore key each is stored under.
const QUALITY_OPTION_KEYS: Dictionary[String, String] = {
	OPTION_SKYBOX: SettingsStore.KEY_SKYBOX_QUALITY,
	OPTION_SHADOWS: SettingsStore.KEY_SHADOW_QUALITY,
	OPTION_FOG: SettingsStore.KEY_FOG_QUALITY,
	OPTION_PARTICLES: SettingsStore.KEY_PARTICLE_QUALITY,
	OPTION_LIGHTING: SettingsStore.KEY_LIGHTING_QUALITY,
}
## Accepted by set_option() for a quality option besides the level names: "on" (and its spellings)
## means the option's default level, "off" its lowest — so a tool or a note written for the old
## switches (--graphics=shadows:off, fog:on) still asks for something sensible.
const ON_VALUES: PackedStringArray = ["on", "true", "1"]
const OFF_VALUES: PackedStringArray = ["off", "false", "0"]

## What parse_value() returns for a value its option does not take.
const INVALID_VALUE: int = -1


## An option id or a value as set_option() compares it: trimmed and lower-cased.
static func normalised(text: String) -> String:
	return text.strip_edges().to_lower()


## The values set_option() takes for [param option_id], lowest or cheapest first — the dev tools' whole range of the
## option (the settings window's boxes take two of them, BOX_ON_VALUES / BOX_OFF_VALUES). Empty for "fps" (the dev tools' cap, any whole number) and unknown ids.
## For "resolution" it is the whole vocabulary, "native" and every entry of the table; which of them the
## screen holds is RenderOptions.option_values()'s to say, because this script knows no screen.
static func option_values(option_id: String) -> PackedStringArray:
	match option_id:
		OPTION_DISPLAY_MODE: return PackedStringArray([DISPLAY_MODE_WINDOWED, "borderless", "fullscreen"])
		OPTION_PRESET: return PackedStringArray(["low", "medium", "high", "ultra", "custom"])
		OPTION_FPS_MODE: return PackedStringArray([FPS_MODE_ADAPTIVE, FPS_MODE_UNLOCKED])
		OPTION_AA_MODE: return PackedStringArray([AA_MODE_OFF, AA_MODE_FXAA, AA_MODE_SMAA, AA_MODE_MSAA])
		OPTION_LEGACY_BUSHES, OPTION_SHOT_MARKS, OPTION_SHOW_FPS: return PackedStringArray(["off", "on"])
		OPTION_RESOLUTION: return resolution_values(Vector2i.MAX)
	if QUALITY_OPTION_KEYS.has(option_id):
		if TOGGLE_QUALITY_OPTIONS.has(option_id):
			return PackedStringArray(["off", "on"])
		var key: String = QUALITY_OPTION_KEYS[option_id]
		return SettingsStore.QUALITY_NAMES.slice(SettingsStore.QUALITY_MINIMUM[key], SettingsStore.QUALITY_MAXIMUM[key] + 1)
	var values: PackedStringArray = PackedStringArray()
	if STEP_OPTION_KEYS.has(option_id):
		for step_value: int in SettingsStore.step_values(STEP_OPTION_KEYS[option_id]):
			values.append(str(step_value))
		return values
	match option_id:
		OPTION_ANTI_ALIASING:
			for level: int in SettingsStore.MSAA_LEVELS:
				values.append(str(level))
		OPTION_TEXTURE_FILTERING:
			for level: int in SettingsStore.TEXTURE_FILTERING_LEVELS:
				values.append(str(level))
		OPTION_MIPMAPPING:
			values = PackedStringArray(["off", "on"])
		OPTION_RENDER_SCALE:
			for percent: int in SettingsStore.RENDER_SCALE_LEVELS:
				values.append(str(percent))
	return values


## The shipped default of [param option_id] on this platform, in set_option()'s vocabulary: what a first launch
## starts on and what GraphicsSettings.reset_options() puts back ("low", "4", "native", "100"; for the "aa" samples a
## 32-bit process answers SettingsStore's x86_32 default). "custom" for the preset, which is not a row. "" for "fps" — the dev
## tools' cap has no default — and for an unknown id.
static func default_value(option_id: String) -> String:
	if EXTRA_DEFAULTS.has(option_id):
		return str(EXTRA_DEFAULTS[option_id])
	if QUALITY_OPTION_KEYS.has(option_id):
		var key: String = QUALITY_OPTION_KEYS[option_id]
		var level: int = SettingsStore.default_quality(key)
		if TOGGLE_QUALITY_OPTIONS.has(option_id):
			return "on" if level >= SettingsStore.QUALITY_MAXIMUM[key] else "off"
		return SettingsStore.QUALITY_NAMES[level]
	if STEP_OPTION_KEYS.has(option_id):
		return str(SettingsStore.STEP_DEFAULTS[STEP_OPTION_KEYS[option_id]])
	match option_id:
		OPTION_ANTI_ALIASING:
			return str(SettingsStore.default_msaa_level())
		OPTION_TEXTURE_FILTERING:
			return str(SettingsStore.default_texture_filtering())
		OPTION_MIPMAPPING:
			return "on" if SettingsStore.DEFAULT_MIPMAPPING else "off"
		OPTION_RENDER_SCALE:
			return str(SettingsStore.DEFAULT_RENDER_SCALE)
		OPTION_RESOLUTION:
			return RESOLUTION_NATIVE
	return ""


## A resolution as the Resolution row spells it: "1920x1080".
static func resolution_text(resolution: Vector2i) -> String:
	return "%dx%d" % [resolution.x, resolution.y]


## The entry of RenderConstants.STANDARD_RESOLUTIONS that [param text] (normalised) spells, or Vector2i.ZERO
## for "native" and for anything that is not the own spelling of an entry — "1300x700", "1920x", "01920x1080".
static func resolution_size(text: String) -> Vector2i:
	for resolution: Vector2i in RenderConstants.STANDARD_RESOLUTIONS:
		if resolution_text(resolution) == text:
			return resolution
	return Vector2i.ZERO


## What the Resolution row lists on a screen of [param screen_size] pixels: "native", then every entry of
## RenderConstants.STANDARD_RESOLUTIONS that screen holds — width and height both — in the table's order,
## ascending by pixel count. Only "native" for a screen that is not known (Vector2i.ZERO: --headless).
static func resolution_values(screen_size: Vector2i) -> PackedStringArray:
	var values: PackedStringArray = PackedStringArray([RESOLUTION_NATIVE])
	for resolution: Vector2i in RenderConstants.STANDARD_RESOLUTIONS:
		if resolution.x <= screen_size.x and resolution.y <= screen_size.y:
			values.append(resolution_text(resolution))
	return values


## What the text [param value] asks of option [param option_id], as the number its typed setter takes:
## the level of a quality option (parse_quality()), the samples of "aa" (0/2/4/8) and of "filtering"
## (0/2/4/8/16, also "off" and a trailing "x"), 1 or 0 for "mipmapping" on or off, the percentage of
## "render_scale" (50/60/70/80/90/100), of "gamma" and of "saturation", the degrees of "fov", the frames
## per second of "fps" (1 to MAX_TOOL_FPS). INVALID_VALUE — with a warning — for an unknown id or a value
## the option does not take. Both texts are normalised here. The extras (EXTRA_DEFAULTS) and the resolution
## are not parsed: their values stay text, and RenderOptions.set_from_text() handles them before it asks.
static func parse_value(option_id: String, value: String) -> int:
	var id: String = normalised(option_id)
	var wanted: String = normalised(value)
	if not OPTION_IDS.has(id):
		push_warning("GraphicsSettings: unknown option '%s' (expected one of %s)." % [option_id, str(OPTION_IDS)])
		return INVALID_VALUE
	if QUALITY_OPTION_KEYS.has(id):
		var level: int = parse_quality(id, wanted)
		if level < 0:
			push_warning("GraphicsSettings: '%s' is not a level of '%s' (expected one of %s)." % [value, id, str(option_values(id))])
			return INVALID_VALUE
		return level
	if STEP_OPTION_KEYS.has(id):
		# Compared with its own spelling, as the FPS cap is below: "+100" and "0100" are no value of a row.
		if not option_values(id).has(wanted):
			push_warning("GraphicsSettings: '%s' is not a value of '%s' (expected one of %s)." % [value, id, str(option_values(id))])
			return INVALID_VALUE
		return wanted.to_int()
	match id:
		OPTION_ANTI_ALIASING:
			if not wanted.is_valid_int() or not SettingsStore.MSAA_LEVELS.has(wanted.to_int()):
				push_warning("GraphicsSettings: anti-aliasing value '%s' is not one of %s." % [value, str(SettingsStore.MSAA_LEVELS)])
				return INVALID_VALUE
			return wanted.to_int()
		OPTION_TEXTURE_FILTERING:
			var samples: String = "0" if OFF_VALUES.has(wanted) else wanted.trim_suffix("x")
			if not samples.is_valid_int() or not SettingsStore.TEXTURE_FILTERING_LEVELS.has(samples.to_int()):
				push_warning("GraphicsSettings: texture filtering value '%s' is not one of %s." % [value, str(SettingsStore.TEXTURE_FILTERING_LEVELS)])
				return INVALID_VALUE
			return samples.to_int()
		OPTION_MIPMAPPING:
			if not ON_VALUES.has(wanted) and not OFF_VALUES.has(wanted):
				push_warning("GraphicsSettings: %s value '%s' must be off or on." % [id, value])
				return INVALID_VALUE
			return 1 if ON_VALUES.has(wanted) else 0
		OPTION_RENDER_SCALE:
			if not wanted.is_valid_int() or not SettingsStore.RENDER_SCALE_LEVELS.has(wanted.to_int()):
				push_warning("GraphicsSettings: render scale value '%s' is not one of %s." % [value, str(SettingsStore.RENDER_SCALE_LEVELS)])
				return INVALID_VALUE
			return wanted.to_int()
		OPTION_FPS_CAP:
			# Compared with its own spelling: is_valid_int() also passes "+120" and "0120", and digits past
			# 64 bits make to_int() log an engine error before the warning below.
			var fps: int = wanted.to_int() if wanted.length() <= 4 and wanted.is_valid_int() else 0
			if fps < 1 or fps > MAX_TOOL_FPS or str(fps) != wanted:
				push_warning("GraphicsSettings: FPS cap value '%s' is not a whole number from 1 to %d." % [value, MAX_TOOL_FPS])
				return INVALID_VALUE
			return fps
	return INVALID_VALUE


## [param wanted] (trimmed, lower-case) as a level of quality option [param option_id], or −1: a level
## name the option has, or an on/off spelling (on = the option's default level, off = its lowest). A level
## the option no longer has (shadows:ultra) is refused, so a tool line that still asks for it says so.
## The two-level particles row also takes the old level names, so an older --graphics= line keeps working:
## low is Off, and medium, high and ultra are On.
static func parse_quality(option_id: String, wanted: String) -> int:
	var key: String = QUALITY_OPTION_KEYS[option_id]
	var minimum: int = SettingsStore.QUALITY_MINIMUM[key]
	var maximum: int = SettingsStore.QUALITY_MAXIMUM[key]
	if TOGGLE_QUALITY_OPTIONS.has(option_id):
		if ON_VALUES.has(wanted) or wanted in ["medium", "high", "ultra"]:
			return maximum
		if OFF_VALUES.has(wanted) or wanted == "low":
			return minimum
		return -1
	var level: int = SettingsStore.QUALITY_NAMES.find(wanted)
	if level >= minimum and level <= maximum:
		return level
	if ON_VALUES.has(wanted):
		return SettingsStore.default_quality(key)
	if OFF_VALUES.has(wanted):
		return minimum
	return -1
