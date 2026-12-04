class_name RenderOptions
extends RefCounted
## RenderOptions — the option model of the graphics settings: the current value of every
## option (RenderOptionText has their ids and their text), the presets, the validation of every
## value that is asked for, and the reading and writing of it all through SettingsStore
## (user://settings.cfg, section [graphics]). It makes no engine call and emits nothing: the
## GraphicsSettings autoload owns one instance, asks it to change a value, and applies and announces the
## change itself when the answer is "it changed". The rules that apply the values (rendering/display/,
## rendering/world/) only read the typed getters.
##
## THE PRESETS ARE THE DEV TOOLS' AGAIN SINCE THE ON/OFF PAGE (owner request of 2026-10-22: no tier a player picks;
## RenderOptionText "THE ON/OFF PAGE"): no control of the game applies one, and everything below stays as it was for
## the tools that do.
## THE PRESETS WERE THE PLAYERS' (2026-10-13; they were the dev tools' alone from 2026-10-09). apply_preset()
## sets the rows a preset covers — the five quality rows, the MSAA samples, the anisotropic filtering,
## mipmapping and the anti-aliasing mode — stores each like a row moved by hand, and the preset reads its name
## from then on.
## A ROW A PRESET SETS, MOVED BY HAND, MARKS THE PRESET CUSTOM (mark_custom()): it is no longer the preset it
## was, so the preset reads "custom" until one is applied again. So do Legacy bushes and Shot marks (and the tank
## shadow since 2026-10-22), which no preset sets but which change what is in the picture. The rows that are the player's
## screen and eye rather than a level of quality do not, and no preset touches them: the display mode, the
## resolution, the 3D render scale, gamma, saturation, the field of view, the FPS mode and the FPS and ping
## frame. A preset being applied does not undo itself either (_applying_preset).
##
## THE RESOLUTION AND THE SCREEN (2026-10-13). What the Resolution row may hold depends on the screen the window
## is on, which this model cannot ask for: FramePacing measures it and tells it (set_screen_size()). The stored
## text is kept as it is; resolution() answers it only while that screen holds it, and "native" otherwise — so a
## resolution too large for the screen the window was moved to scales nothing, is never rewritten, and is in
## force again on a screen that holds it. With no screen known (--headless) every resolution reads native.
##
## DEV TOOLS
## load_defaults() (GraphicsSettings.use_tool_defaults()) pins the whole process to the shipped defaults
## and stops writing user://settings.cfg, so a tool render never depends on (or overwrites) the player's
## own settings. Every render tool calls it; tools/ui_shot.gd --graphics= then sets single options for an
## A/B shot, or asks for the stored settings explicitly. A tool on tool defaults also runs uncapped
## (fps_uncapped(): Engine.max_fps 0) until it sets a cap itself (set_tool_fps_cap()), and it alone may
## set one or simulate a refresh rate or a screen (FramePacing.simulate_refresh_rate(),
## .simulate_screen_size()): the shipped game is only ever held to its FPS mode. Every --headless process
## runs uncapped from its start as well, whether it asks for tool defaults or not, until it sets a cap itself:
## there is no screen whose refresh rate a cap could fit, and a headless check's wall time must not depend on
## the FPS the player last chose.
## The rows that decide how many pixels are drawn and what they look like follow the same two rules:
## load_defaults(), and load_stored() in a --headless process, start on resolution native, a render scale of
## 100 %, gamma and saturation 100, no added field of view and the MSAA mode, whatever the file holds, until
## the process sets one itself (_pin_measured_rows()) — so every tool goes on measuring the frame it measured
## before those rows existed. (The anti-aliasing mode's default is 2× MSAA since 2026-11-05 (FXAA from 2026-10-22), so
## that is the mode they are pinned on since: the shipped defaults are what a tool measures.)

## What a preset sets besides the five quality rows, by the preset's level (index =
## SettingsStore.QUALITY_*; Off is not a preset): the MSAA samples, the anisotropic filtering samples and the
## anti-aliasing mode — Low draws with none, and from Medium up it is MSAA with that level's samples.
## Mipmapping is On in every preset.
const PRESET_MSAA_LEVELS: Array[int] = [0, 0, 2, 4, 8]
const PRESET_TEXTURE_FILTERING: Array[int] = [0, 2, 4, 8, 16]
const PRESET_AA_MODES: Array[String] = [RenderOptionText.AA_MODE_OFF, RenderOptionText.AA_MODE_OFF,
	RenderOptionText.AA_MODE_MSAA, RenderOptionText.AA_MODE_MSAA, RenderOptionText.AA_MODE_MSAA]

## What set_from_text() answers: the value is none of the option's, it is the one already in force, or it was
## taken and has to be applied.
const SET_REFUSED: int = -1
const SET_UNCHANGED: int = 0
const SET_CHANGED: int = 1

## Mirrors of the persisted values, filled from SettingsStore by load_stored() (the defaults themselves
## live in SettingsStore next to the keys they are stored under; these are only placeholders until then).
## Option id (RenderOptionText.QUALITY_OPTION_KEYS) → SettingsStore.QUALITY_* level.
var _quality: Dictionary[String, int] = {}
var _msaa_level: int = 4
## Anisotropic samples: 0, 2, 4, 8 or 16.
var _texture_filtering: int = 8
var _mipmapping_enabled: bool = true
## The 3D render scale in percent: one of SettingsStore.RENDER_SCALE_LEVELS.
var _render_scale: int = 100
## Option id (RenderOptionText.STEP_OPTION_KEYS) → its value: gamma and saturation in percent, the degrees
## added to the field of view.
var _steps: Dictionary[String, int] = _default_steps()
## The resolution as it is stored: "native" or the spelling of an entry of RenderConstants.STANDARD_RESOLUTIONS.
## What is in force is resolution(), which also asks the screen.
var _resolution: String = RenderOptionText.RESOLUTION_NATIVE
## The size, in pixels, of the screen the window is on, as FramePacing last told it (set_screen_size());
## Vector2i.ZERO while none is known — under --headless, and until the first reading.
var _screen_size: Vector2i = Vector2i.ZERO
## A dev tool's own frame-rate cap, frames per second (set_tool_fps_cap()); 0 while it has set none.
var _tool_fps_cap: int = 0
## True from load_defaults() — and from the start of a --headless process — until the process sets
## a cap itself (set_tool_fps_cap(), set_option("fps", …)) or an FPS mode: Engine.max_fps is 0 meanwhile.
var _fps_uncapped: bool = false
## The extras (RenderOptionText.EXTRA_DEFAULTS): option id → its value as text.
var _extra: Dictionary = RenderOptionText.EXTRA_DEFAULTS.duplicate()
## True while apply_preset() sets the rows one by one: the preset is not marked custom by its own rows.
var _applying_preset: bool = false
## False after load_defaults(): the setters still change the values, they just stop writing
## user://settings.cfg, so a dev tool cannot change what the player sees next time.
var _persist: bool = true


# --- Loading -----------------------------------------------------------------------------------


## Reads every stored option from SettingsStore; an extra or a resolution whose stored text is not one of its
## values falls back to its default. With [param headless] (a --headless process, see "DEV TOOLS" above)
## the process starts uncapped: the stored FPS mode is still read, so the settings screen shows it, but nothing
## caps the frames until the process sets a cap. It also starts on the measured rows' neutral values, stored
## or not (_pin_measured_rows()).
## The first run is the same on every machine of one architecture: nothing here asks what the adapter is.
func load_stored(headless: bool) -> void:
	for key: String in RenderOptionText.EXTRA_DEFAULTS:
		var fallback: String = RenderOptionText.EXTRA_DEFAULTS[key]
		var value: String = SettingsStore.get_graphics_extra(key, fallback)
		_extra[key] = value if RenderOptionText.option_values(key).has(value) else fallback
	for option_id: String in RenderOptionText.QUALITY_OPTION_KEYS:
		_quality[option_id] = SettingsStore.get_quality(RenderOptionText.QUALITY_OPTION_KEYS[option_id])
	_msaa_level = SettingsStore.get_msaa_level()
	_texture_filtering = SettingsStore.get_texture_filtering()
	_mipmapping_enabled = SettingsStore.get_mipmapping_enabled()
	_render_scale = SettingsStore.get_render_scale()
	for option_id: String in RenderOptionText.STEP_OPTION_KEYS:
		_steps[option_id] = SettingsStore.get_step(RenderOptionText.STEP_OPTION_KEYS[option_id])
	# Kept whatever the screen is: whether it fits is asked every time it is read (resolution()).
	var stored_resolution: String = SettingsStore.get_graphics_extra(SettingsStore.KEY_RESOLUTION, RenderOptionText.RESOLUTION_NATIVE)
	_resolution = stored_resolution if RenderOptionText.resolution_size(stored_resolution) != Vector2i.ZERO else RenderOptionText.RESOLUTION_NATIVE
	if headless:
		_pin_measured_rows()
	_tool_fps_cap = 0
	_fps_uncapped = headless


## The model half of GraphicsSettings.use_tool_defaults(): every option goes back to its shipped default
## and nothing is written to user://settings.cfg for the rest of the process. The frame rate is the one
## exception to "shipped defaults": the FPS mode reads its default, Adaptive, but the process is
## uncapped (fps_uncapped()) until it sets a cap itself. "Shipped defaults" are this platform's: a 32-bit
## process gets SettingsStore's x86_32 defaults, exactly what a player there gets.
func load_defaults() -> void:
	_persist = false
	_extra = RenderOptionText.EXTRA_DEFAULTS.duplicate()
	for option_id: String in RenderOptionText.QUALITY_OPTION_KEYS:
		_quality[option_id] = SettingsStore.default_quality(RenderOptionText.QUALITY_OPTION_KEYS[option_id])
	_msaa_level = SettingsStore.default_msaa_level()
	_texture_filtering = SettingsStore.default_texture_filtering()
	_mipmapping_enabled = SettingsStore.DEFAULT_MIPMAPPING
	_pin_measured_rows()
	# The mode reads its default; _fps_uncapped keeps Engine.max_fps at 0 until the tool sets a cap.
	_tool_fps_cap = 0
	_fps_uncapped = true


## The rows that decide how many pixels are drawn and what they look like, on their shipped defaults — what
## the tool defaults and a --headless start are pinned on ("DEV TOOLS" above): resolution native, render scale
## 100 %, gamma 100, saturation 100, no added field of view, the default anti-aliasing mode (2× MSAA since 2026-11-05).
func _pin_measured_rows() -> void:
	_resolution = RenderOptionText.RESOLUTION_NATIVE
	_render_scale = SettingsStore.DEFAULT_RENDER_SCALE
	_steps = _default_steps()
	_extra[RenderOptionText.OPTION_AA_MODE] = RenderOptionText.EXTRA_DEFAULTS[RenderOptionText.OPTION_AA_MODE]


## Every stepped option on its default (SettingsStore.STEP_DEFAULTS), by option id.
static func _default_steps() -> Dictionary[String, int]:
	var steps: Dictionary[String, int] = {}
	for option_id: String in RenderOptionText.STEP_OPTION_KEYS:
		steps[option_id] = SettingsStore.STEP_DEFAULTS[RenderOptionText.STEP_OPTION_KEYS[option_id]]
	return steps


## False after load_defaults() — nothing this process changes is persisted.
func persists_changes() -> bool:
	return _persist


## The size of the screen the window is on, as last told; Vector2i.ZERO while none is known.
func screen_size() -> Vector2i:
	return _screen_size


## FramePacing's reading of the screen the window is on (or a dev tool's stand-in for it); a size with a side
## under 1 means "not known". Nothing is stored and nothing is marked: the screen is not an option.
func set_screen_size(screen_size_px: Vector2i) -> void:
	_screen_size = screen_size_px if screen_size_px.x > 0 and screen_size_px.y > 0 else Vector2i.ZERO


# --- Getters -----------------------------------------------------------------------------------


## The level of quality option [param option_id] (one of QUALITY_OPTION_KEYS): a SettingsStore.QUALITY_*
## value. −1, with a warning, for an id that has no levels.
func quality_level(option_id: String) -> int:
	if not _quality.has(option_id):
		push_warning("GraphicsSettings: '%s' has no quality levels." % option_id)
		return -1
	return _quality[option_id]


func skybox_level() -> int:
	return _quality[RenderOptionText.OPTION_SKYBOX]


func shadow_level() -> int:
	return _quality[RenderOptionText.OPTION_SHADOWS]


func fog_level() -> int:
	return _quality[RenderOptionText.OPTION_FOG]


func particle_level() -> int:
	return _quality[RenderOptionText.OPTION_PARTICLES]


func lighting_level() -> int:
	return _quality[RenderOptionText.OPTION_LIGHTING]


## The on/off readings of the levels, for everything that only needs to know whether the thing is
## there at all.
func skybox_enabled() -> bool:
	return skybox_level() > SettingsStore.QUALITY_OFF


func dynamic_shadows_enabled() -> bool:
	return shadow_level() > SettingsStore.QUALITY_OFF


func fog_enabled() -> bool:
	return fog_level() > SettingsStore.QUALITY_OFF


## Particles at Medium or better: soft edges and full particle counts. Every effect with a cheaper
## tier reads this (Low is the old "soft particles off").
func soft_particles_enabled() -> bool:
	return particle_level() >= SettingsStore.QUALITY_MEDIUM


func dynamic_lighting_enabled() -> bool:
	return lighting_level() > SettingsStore.QUALITY_OFF


## The anti-aliasing mode: RenderOptionText.AA_MODE_OFF, _FXAA, _SMAA or _MSAA (ViewportRules applies it).
func aa_mode() -> String:
	return str(_extra[RenderOptionText.OPTION_AA_MODE])


## Samples per pixel the MSAA mode draws with: 0 (off), 2, 4 or 8. Stored and answered under every
## anti-aliasing mode; only aa_mode() "msaa" draws with them.
func msaa_level() -> int:
	return _msaa_level


## Anisotropic texture filtering samples: 0 (off), 2, 4, 8 or 16.
func texture_filtering() -> int:
	return _texture_filtering


func mipmapping_enabled() -> bool:
	return _mipmapping_enabled


## The share of its resolution the 3D world is drawn at, percent: one of SettingsStore.RENDER_SCALE_LEVELS.
## What the root viewport is given is root_3d_scale(), which also holds the Resolution row's part.
func render_scale() -> int:
	return _render_scale


## Gamma in percent, 70 … 130; 100 changes nothing (EnvironmentRules.apply_adjustments()).
func gamma() -> int:
	return _steps[RenderOptionText.OPTION_GAMMA]


## Saturation in percent, 50 … 150; 100 changes nothing (EnvironmentRules.apply_adjustments()).
func saturation() -> int:
	return _steps[RenderOptionText.OPTION_SATURATION]


## The whole degrees added to the battle camera's own vertical field of view, 0 … 20.
func fov_bonus() -> int:
	return _steps[RenderOptionText.OPTION_FOV]


## The resolution in force: the stored one while the screen the window is on holds it — width and height
## both — and "native" otherwise ("THE RESOLUTION AND THE SCREEN" above).
func resolution() -> String:
	var wanted: Vector2i = RenderOptionText.resolution_size(_resolution)
	if wanted == Vector2i.ZERO or wanted.x > _screen_size.x or wanted.y > _screen_size.y:
		return RenderOptionText.RESOLUTION_NATIVE
	return _resolution


## resolution() in pixels; Vector2i.ZERO for "native".
func resolution_size() -> Vector2i:
	return RenderOptionText.resolution_size(resolution())


## The size the root window's whole picture - the interface and the 3D world - is drawn at and then stretched over the
## window from, aspect ratio ignored: the Resolution row while the window covers the screen (borderless or full
## screen). "1280x1024" on a 16:9 screen is a 5:4 picture stretched to the screen's width, the way a stretched
## resolution is in a shooter (owner request of 2026-10-15, "resolution aspect ratios doesn't stretch"; until then the row
## only lowered the 3D world's lines at the screen's own aspect ratio). Vector2i.ZERO for "native", for the screen's own
## size and in a window, where the row is the window's size instead (FramePacing.apply_window_resolution()).
## ViewportRules.apply_content_stretch() writes it to the root window.
func stretch_size() -> Vector2i:
	var wanted: Vector2i = resolution_size()
	if wanted == Vector2i.ZERO or wanted == _screen_size or display_mode() == RenderOptionText.DISPLAY_MODE_WINDOWED:
		return Vector2i.ZERO
	return wanted


## The root viewport's scaling_3d_scale: the render scale, never under RenderConstants.MIN_3D_SCALE. It is a share of
## the root viewport's own lines, which are the Resolution row's when stretch_size() is set. Every other viewport
## draws at 1.0 (ViewportRules.render_scale()).
func root_3d_scale() -> float:
	return maxf(float(_render_scale) / 100.0, RenderConstants.MIN_3D_SCALE)


## The FPS mode the player chose: RenderOptionText.FPS_MODE_ADAPTIVE or FPS_MODE_UNLOCKED. What it
## holds the game to is FramePacing.effective_fps().
func fps_mode() -> String:
	return str(_extra[RenderOptionText.OPTION_FPS_MODE])


## A dev tool's own frame-rate cap, frames per second, or 0 while it has set none (set_tool_fps_cap()).
func tool_fps_cap() -> int:
	return _tool_fps_cap


## True while no FPS limit is in force at all: a dev tool on load_defaults(), or a --headless process,
## that has not set a cap itself.
func fps_uncapped() -> bool:
	return _fps_uncapped


## Whether a shot leaves its mark on what it hits.
func shot_marks_enabled() -> bool:
	return _extra[RenderOptionText.OPTION_SHOT_MARKS] == "on"


## Whether the battle shows its FPS and ping frame.
func show_fps_enabled() -> bool:
	return _extra[RenderOptionText.OPTION_SHOW_FPS] == "on"


## The stored window mode: "windowed", "borderless" or "fullscreen" (FramePacing.apply_window_mode()).
func display_mode() -> String:
	return str(_extra[RenderOptionText.OPTION_DISPLAY_MODE])


func legacy_bushes_enabled() -> bool:
	return _extra[RenderOptionText.OPTION_LEGACY_BUSHES] == "on"


## The values set_option() takes for [param option_id], lowest or cheapest first: RenderOptionText's list, and
## for the resolution the part of it the screen the window is on holds ("native" alone while none is known).
func option_values(option_id: String) -> PackedStringArray:
	if option_id == RenderOptionText.OPTION_RESOLUTION:
		return RenderOptionText.resolution_values(_screen_size)
	return RenderOptionText.option_values(option_id)


## The current value of [param option_id] in set_option()'s vocabulary ("high", "4", "ultra", "1920x1080"):
## what the row holds and the settings screen shows.
func option_value(option_id: String) -> String:
	if _extra.has(option_id):
		return str(_extra[option_id])
	if RenderOptionText.QUALITY_OPTION_KEYS.has(option_id):
		if RenderOptionText.TOGGLE_QUALITY_OPTIONS.has(option_id):
			return "on" if _quality[option_id] >= SettingsStore.QUALITY_MAXIMUM[RenderOptionText.QUALITY_OPTION_KEYS[option_id]] else "off"
		return SettingsStore.QUALITY_NAMES[_quality[option_id]]
	if _steps.has(option_id):
		return str(_steps[option_id])
	match option_id:
		RenderOptionText.OPTION_ANTI_ALIASING:
			return str(_msaa_level)
		RenderOptionText.OPTION_TEXTURE_FILTERING:
			return str(_texture_filtering)
		RenderOptionText.OPTION_MIPMAPPING:
			return "on" if _mipmapping_enabled else "off"
		RenderOptionText.OPTION_RENDER_SCALE:
			return str(_render_scale)
		RenderOptionText.OPTION_RESOLUTION:
			return resolution()
		RenderOptionText.OPTION_FPS_CAP:
			return str(_tool_fps_cap)
	return ""


# --- Setters (validate, store, persist; true = the value changed and has to be applied) --------------


## Sets option [param option_id] from the text [param value], both trimmed and lower-cased first: the one
## door GraphicsSettings.set_option() and .reset_options() go through. SET_REFUSED — with a warning and
## nothing changed — for an unknown id or a value the option does not have (option_values()); SET_UNCHANGED
## for the value already in force; SET_CHANGED when it was taken, stored and has to be applied. A preset name
## applies that preset (apply_preset()).
func set_from_text(option_id: String, value: String) -> int:
	var id: String = RenderOptionText.normalised(option_id)
	var wanted: String = RenderOptionText.normalised(value)
	if _extra.has(id) or id == RenderOptionText.OPTION_RESOLUTION:
		if not option_values(id).has(wanted):
			push_warning("GraphicsSettings: '%s' is not a value of '%s' (expected one of %s)." % [value, id, str(option_values(id))])
			return SET_REFUSED
		var taken: bool = false
		match id:
			RenderOptionText.OPTION_PRESET:
				taken = apply_preset(wanted)
			RenderOptionText.OPTION_RESOLUTION:
				taken = set_resolution(wanted)
			_:
				taken = set_extra(id, wanted)
		return SET_CHANGED if taken else SET_UNCHANGED
	var parsed: int = RenderOptionText.parse_value(id, wanted)
	if parsed == RenderOptionText.INVALID_VALUE:
		return SET_REFUSED
	var moved: bool = false
	if RenderOptionText.QUALITY_OPTION_KEYS.has(id):
		moved = set_quality_level(id, parsed)
	elif RenderOptionText.STEP_OPTION_KEYS.has(id):
		moved = set_step_value(id, parsed)
	else:
		match id:
			RenderOptionText.OPTION_ANTI_ALIASING:
				moved = set_msaa_level(parsed)
			RenderOptionText.OPTION_TEXTURE_FILTERING:
				moved = set_texture_filtering(parsed)
			RenderOptionText.OPTION_MIPMAPPING:
				moved = set_mipmapping_enabled(parsed == 1)
			RenderOptionText.OPTION_RENDER_SCALE:
				moved = set_render_scale(parsed)
			RenderOptionText.OPTION_FPS_CAP:
				moved = set_tool_fps_cap(parsed)
	return SET_CHANGED if moved else SET_UNCHANGED


## Sets quality option [param option_id] to [param level] (a SettingsStore.QUALITY_* value the option
## has — RenderOptionText.option_values()). Anything else is ignored with a warning. True when the level
## changed.
func set_quality_level(option_id: String, level: int) -> bool:
	if not RenderOptionText.QUALITY_OPTION_KEYS.has(option_id):
		push_warning("GraphicsSettings: '%s' has no quality levels; ignored." % option_id)
		return false
	var key: String = RenderOptionText.QUALITY_OPTION_KEYS[option_id]
	if level < SettingsStore.QUALITY_MINIMUM[key] or level > SettingsStore.QUALITY_MAXIMUM[key]:
		push_warning("GraphicsSettings: %d is not a level of '%s'; ignored." % [level, option_id])
		return false
	if level == _quality[option_id]:
		return false
	_quality[option_id] = level
	mark_custom()
	if _persist:
		SettingsStore.set_quality(key, level)
	return true


## [param level] must be 0, 2, 4 or 8; anything else is ignored with a warning. True when it changed.
func set_msaa_level(level: int) -> bool:
	if not SettingsStore.MSAA_LEVELS.has(level):
		push_warning("GraphicsSettings: MSAA level %d is not one of %s; ignored." % [level, str(SettingsStore.MSAA_LEVELS)])
		return false
	if level == _msaa_level:
		return false
	_msaa_level = level
	mark_custom()
	if _persist:
		SettingsStore.set_msaa_level(level)
	return true


## [param samples] must be 0, 2, 4, 8 or 16; anything else is ignored with a warning. True when it
## changed.
func set_texture_filtering(samples: int) -> bool:
	if not SettingsStore.TEXTURE_FILTERING_LEVELS.has(samples):
		push_warning("GraphicsSettings: texture filtering %d is not one of %s; ignored." % [samples, str(SettingsStore.TEXTURE_FILTERING_LEVELS)])
		return false
	if samples == _texture_filtering:
		return false
	_texture_filtering = samples
	mark_custom()
	if _persist:
		SettingsStore.set_texture_filtering(samples)
	return true


## True when it changed.
func set_mipmapping_enabled(enabled: bool) -> bool:
	if enabled == _mipmapping_enabled:
		return false
	_mipmapping_enabled = enabled
	mark_custom()
	if _persist:
		SettingsStore.set_mipmapping_enabled(enabled)
	return true


## [param percent] must be one of SettingsStore.RENDER_SCALE_LEVELS; anything else is ignored with a
## warning. True when it changed. No preset sets the scale, so it leaves the preset standing.
func set_render_scale(percent: int) -> bool:
	if not SettingsStore.RENDER_SCALE_LEVELS.has(percent):
		push_warning("GraphicsSettings: render scale %d is not one of %s; ignored." % [percent, str(SettingsStore.RENDER_SCALE_LEVELS)])
		return false
	if percent == _render_scale:
		return false
	_render_scale = percent
	if _persist:
		SettingsStore.set_render_scale(percent)
	return true


## Sets the stepped option [param option_id] (gamma, saturation or fov) to [param value], one of the values
## its range has (RenderOptionText.option_values()); anything else is ignored with a warning. True when it
## changed. No preset sets these, so they leave the preset standing.
func set_step_value(option_id: String, value: int) -> bool:
	if not RenderOptionText.STEP_OPTION_KEYS.has(option_id):
		push_warning("GraphicsSettings: '%s' is not a stepped option; ignored." % option_id)
		return false
	var key: String = RenderOptionText.STEP_OPTION_KEYS[option_id]
	if not SettingsStore.step_values(key).has(value):
		push_warning("GraphicsSettings: %d is not a value of '%s'; ignored." % [value, option_id])
		return false
	if value == _steps[option_id]:
		return false
	_steps[option_id] = value
	if _persist:
		SettingsStore.set_step(key, value)
	return true


## Sets the resolution to [param wanted], one of option_values("resolution") — the caller checks that, so it
## is "native" or an entry the screen holds. Compared with what is STORED, not with what is in force: "native"
## asked for while a stored resolution does not fit the screen replaces it, so it cannot come back on another
## screen. True when the stored text changed. No preset sets the resolution, so it leaves the preset standing.
func set_resolution(wanted: String) -> bool:
	if wanted == _resolution:
		return false
	_resolution = wanted
	if _persist:
		SettingsStore.set_graphics_extra(SettingsStore.KEY_RESOLUTION, wanted)
	return true


## Dev tools only: holds the process at [param value] frames per second (1 to
## RenderOptionText.MAX_TOOL_FPS) in place of the FPS mode, and ends the uncapped mode (fps_uncapped()),
## which is why the same value is still a change while that mode lasts. Ignored with a warning while
## changes persist — the shipped game is only ever held to its FPS mode — and for a value outside the
## range. True when the cap has to be applied again.
func set_tool_fps_cap(value: int) -> bool:
	if _persist:
		push_warning("GraphicsSettings: set_fps_cap(%d) is for dev tools on use_tool_defaults(); ignored." % value)
		return false
	if value < 1 or value > RenderOptionText.MAX_TOOL_FPS:
		push_warning("GraphicsSettings: FPS cap %d is not from 1 to %d; ignored." % [value, RenderOptionText.MAX_TOOL_FPS])
		return false
	if value == _tool_fps_cap and not _fps_uncapped:
		return false
	_tool_fps_cap = value
	_fps_uncapped = false
	return true


## Sets extra [param option_id] (an id of RenderOptionText.EXTRA_DEFAULTS) to [param wanted], one of its
## RenderOptionText.option_values() — the caller checks that. The anti-aliasing mode (a row the presets set),
## Legacy bushes and Shot marks mark the preset custom; the display mode, the FPS mode and the FPS and ping
## frame do not. True when it changed
## — and for the FPS mode also when a dev tool's uncapped mode or its own cap was in force, because
## setting the mode ends both: the mode is what runs from then on. The preset itself is not set here: picking
## one is apply_preset().
func set_extra(option_id: String, wanted: String) -> bool:
	var ends_tool_cap: bool = option_id == RenderOptionText.OPTION_FPS_MODE and (_fps_uncapped or _tool_fps_cap > 0)
	if _extra[option_id] == wanted and not ends_tool_cap:
		return false
	_extra[option_id] = wanted
	if _persist:
		SettingsStore.set_graphics_extra(option_id, wanted)
	if option_id == RenderOptionText.OPTION_FPS_MODE:
		_fps_uncapped = false
		_tool_fps_cap = 0
	elif option_id != RenderOptionText.OPTION_DISPLAY_MODE and option_id != RenderOptionText.OPTION_SHOW_FPS:
		mark_custom()
	return true


## The "a preset's row moved by hand marks the preset custom" rule: the preset reads "custom" from now on.
## Nothing happens while a preset is being applied — its own rows must not undo it — and nothing is written
## when it reads "custom" already, which is every move after the first.
func mark_custom() -> void:
	if _applying_preset or _extra[RenderOptionText.OPTION_PRESET] == "custom":
		return
	_extra[RenderOptionText.OPTION_PRESET] = "custom"
	if _persist:
		SettingsStore.set_graphics_extra(RenderOptionText.OPTION_PRESET, "custom")


# --- Presets ---------------------------------------------------------------------------------------


## The level preset [param preset] stands for: 1 (Low) … 4 (Ultra). Less than 1 for "custom" and for
## anything that is not a preset, which apply_preset() answers by marking the preset custom.
static func preset_level(preset: String) -> int:
	return SettingsStore.QUALITY_NAMES.find(preset)


## The level quality option [param option_id] takes in the preset of level [param level]. A row that
## tops out below the preset takes its own top (Ultra: Skybox Ultra, Shadows / Fog / Lighting High,
## Particles On), and Particles' bottom is Off (Low preset), never above its On.
static func preset_quality_level(option_id: String, level: int) -> int:
	var key: String = RenderOptionText.QUALITY_OPTION_KEYS[option_id]
	return clampi(level, SettingsStore.QUALITY_MINIMUM[key], SettingsStore.QUALITY_MAXIMUM[key])


## Sets every row a preset covers to preset [param preset] ("low", "medium", "high" or "ultra") — the five
## quality rows, the MSAA samples, the anisotropic filtering, mipmapping (On) and the anti-aliasing mode —
## each stored like a row moved by hand, and names the preset, which is stored too. Nothing else is touched:
## the display mode, the resolution, the render scale, gamma, saturation, the field of view and the FPS mode
## are not a preset's. Anything that is not a preset ("custom" included) only marks the preset custom.
## True when a row or the preset's name changed.
func apply_preset(preset: String) -> bool:
	var level: int = preset_level(preset)
	if level < 1:
		var was_named: bool = _extra[RenderOptionText.OPTION_PRESET] != "custom"
		mark_custom()
		return was_named
	_applying_preset = true
	var moved: bool = false
	for option_id: String in RenderOptionText.QUALITY_OPTION_KEYS:
		moved = set_quality_level(option_id, preset_quality_level(option_id, level)) or moved
	moved = set_msaa_level(PRESET_MSAA_LEVELS[level]) or moved
	moved = set_texture_filtering(PRESET_TEXTURE_FILTERING[level]) or moved
	moved = set_mipmapping_enabled(true) or moved
	moved = set_extra(RenderOptionText.OPTION_AA_MODE, PRESET_AA_MODES[level]) or moved
	_applying_preset = false
	if _extra[RenderOptionText.OPTION_PRESET] == preset:
		return moved
	_extra[RenderOptionText.OPTION_PRESET] = preset
	if _persist:
		SettingsStore.set_graphics_extra(RenderOptionText.OPTION_PRESET, preset)
	return true
