extends Node
## GraphicsSettings — the single owner of the graphics options of the settings screen:
## five quality rows (skybox, shadows, fog, particles, lighting), the anti-aliasing mode and its MSAA samples,
## anisotropic filtering, mipmapping, shot marks, the FPS and ping frame and the FPS mode (Engine.max_fps:
## 60 frames a second or the refresh rate of the monitor the window is on; the window presents with no
## VSync of any kind — see FramePacing.apply_display()), and since 2026-10-13 the resolution, the 3D render
## scale, gamma, saturation and the degrees added to the battle camera's field of view (the owner's "wider and
## bigger choice of graphics changes"; RenderOptionText "SINCE 2026-10-13" lists them), and since 2026-10-22 whether
## RSC's ambient tank shadow is drawn. The settings window shows twelve ON/OFF boxes and two drop-downs (Dynamic shadows
## Off / ON / ON+ and the 3D scaling) since 2026-11-05 (owner request of 2026-10-22: RenderOptionText "THE ON/OFF PAGE" and
## its BOX_ON_VALUES / BOX_OFF_VALUES; the drop-downs are SettingsDialog.GRAPHICS_SELECTS); every other value below is
## the dev tools'. It reads and writes them through SettingsStore
## (user://settings.cfg, section [graphics]), applies them to the running game immediately (no restart
## anywhere) and announces every change with [signal changed].
##
## Nothing else may write these values: the settings screen calls set_option() with a box's two values, the dev
## tools also apply_preset() and reset_options() — every option lists its whole range (option_values()) and names
## its default (default_value()) — and everything that renders (MapEnvironment, the effect lights, the battle
## screen, the garage preview, the dev tools) only *reads* the typed getters — skybox_level(),
## shadow_level(), fog_level(), particle_level(), lighting_level() and the on/off readings derived from
## them (skybox_enabled(), dynamic_shadows_enabled(), fog_enabled(), soft_particles_enabled(),
## dynamic_lighting_enabled()), aa_mode(), msaa_level(), texture_filtering(), fov_bonus_degrees(), fps_mode(),
## effective_fps(), refresh_rate(), shot_marks_enabled(), show_fps_enabled() — or calls apply_to_environment() /
## apply_to_viewport() / apply_to_particles() / register_effect_light() for the node it owns.
## The same holds for Engine.max_fps and the window's VSync mode: _apply_display() is their only
## writer in the shipped game, and the loading screen's unfocused throttle asks for its lower
## ceiling through set_background_fps_limit() instead of writing Engine.max_fps itself.
##
## A FACADE SINCE THE RENDER CORE WAS SPLIT (2026-10-09). This file is the public surface — the same
## autoload, signal, methods and constants as before, so nothing that uses it had to change — and the
## order in which things are applied. What each option does, and why, is written where it is applied:
##   rendering/core/render_option_text.gd  RenderOptionText — the option ids, the text values each takes
##                                         and their parsing. The page as the owner asked for it.
##   rendering/core/render_options.gd      RenderOptions — the option model: current values, presets,
##                                         validation, SettingsStore, "a change marks the preset custom",
##                                         the dev tools' defaults.
##   rendering/core/render_constants.gd    RenderConstants — every per-level table, meta name and layer.
##                                         Re-exported below under the same names.
##   rendering/core/render_backend.gd      RenderBackend — the renderer the game runs on (Mobile, Vulkan)
##                                         and whether this process has a screen and a rendering device.
##   rendering/display/frame_pacing.gd     FramePacing — the FPS mode, the refresh-rate and screen-size poll,
##                                         the unfocused ceilings, presentation without VSync, the window mode
##                                         and the size the Resolution row gives a window, F11.
##   rendering/world/environment_rules.gd  EnvironmentRules — tone mapping, the effects held off, the
##                                         Skybox and Fog rows, the flat ambient, gamma and saturation, the
##                                         per-Environment memos.
##   rendering/world/shadow_rules.gd       ShadowRules — the sun: shadow atlas, cascades, filter, reach,
##                                         penumbra, and its part of the Lighting row.
##   rendering/world/viewport_rules.gd     ViewportRules — the anti-aliasing mode (MSAA, FXAA or SMAA),
##                                         anisotropic filtering, the 3D scale of the render scale and the
##                                         resolution (the root viewport's alone), no TAA, debanding.
##   rendering/world/static_world.gd       StaticWorld — a loaded map's props merged into batches, and the
##                                         Legacy bushes option on the bushes.
##   rendering/color_grade.gd              ColorGrade — the battle's colour grade, a colour-correction table.
## Two blocks still live in this file, each under its own banner at the end: the effect-light budget
## (register_effect_light()) and the node_added hook with its texture-sampling /
## bushes / particles walk.
##
## WHEN IT IS APPLIED
## _ready() applies everything once. Every setter applies again and emits [signal changed].
## The refresh rate and the size of the screen the window is on are read in _ready() before that first apply,
## then re-read by a Timer child every REFRESH_POLL_SECONDS (not under --headless, which has no screen); when
## either changes, the cap and the root viewport's 3D scale are re-applied and [signal changed] is emitted as
## well — the one change no setter makes — so an open settings screen shows the new rate and the resolutions
## the new screen holds.
## SceneTree.node_added catches Environments, suns, viewports and emitters that appear later
## (entering the battle or the garage), so anything that enters the tree is already correct on its
## first frame.
## An Environment its owner keeps to itself — the battle screen and tools/map_preview.gd
## deep-copy the scene's Environment, so MapEnvironment can mutate it without touching the shared
## resource — never passes node_added, and its owner calls apply_to_environment() instead:
##   * MapEnvironment.apply() and .apply_skybox() do it at the end, after writing the map's own sky,
##     fog and ambient, so the map's very first rendered frame already shows the player's choices;
##   * BattleScreen does it once in _ready() (its fresh copy) and again on [signal changed], which is
##     how a level changed during a battle reaches the running map without reloading anything.
##
## DEV TOOLS
## use_tool_defaults() pins the whole process to the shipped defaults and stops writing
## user://settings.cfg, so a tool render never depends on (or overwrites) the player's own settings;
## a tool on it, and every --headless process, also runs uncapped until it sets a cap itself, and on the
## neutral resolution, render scale, gamma, saturation, field of view and anti-aliasing mode
## (RenderOptions "DEV TOOLS" has the whole of it).

## Emitted after any option changed and was applied. Listeners re-read the getters.
signal changed

# --- Option ids: the vocabulary set_option() takes. RenderOptionText declares and documents them; they
# --- are re-exported here because the settings dialog and the dev tools spell them GraphicsSettings.OPTION_*.
const OPTION_SKYBOX: String = RenderOptionText.OPTION_SKYBOX
const OPTION_SHADOWS: String = RenderOptionText.OPTION_SHADOWS
const OPTION_FOG: String = RenderOptionText.OPTION_FOG
const OPTION_PARTICLES: String = RenderOptionText.OPTION_PARTICLES
const OPTION_LIGHTING: String = RenderOptionText.OPTION_LIGHTING
const OPTION_ANTI_ALIASING: String = RenderOptionText.OPTION_ANTI_ALIASING
const OPTION_TEXTURE_FILTERING: String = RenderOptionText.OPTION_TEXTURE_FILTERING
const OPTION_MIPMAPPING: String = RenderOptionText.OPTION_MIPMAPPING
const OPTION_DISPLAY_MODE: String = RenderOptionText.OPTION_DISPLAY_MODE
const OPTION_PRESET: String = RenderOptionText.OPTION_PRESET
const OPTION_LEGACY_BUSHES: String = RenderOptionText.OPTION_LEGACY_BUSHES
const OPTION_FPS_MODE: String = RenderOptionText.OPTION_FPS_MODE
const FPS_MODE_ADAPTIVE: String = RenderOptionText.FPS_MODE_ADAPTIVE
const FPS_MODE_UNLOCKED: String = RenderOptionText.FPS_MODE_UNLOCKED
const OPTION_SHOT_MARKS: String = RenderOptionText.OPTION_SHOT_MARKS
const OPTION_SHOW_FPS: String = RenderOptionText.OPTION_SHOW_FPS
const OPTION_AA_MODE: String = RenderOptionText.OPTION_AA_MODE
const AA_MODE_OFF: String = RenderOptionText.AA_MODE_OFF
const AA_MODE_FXAA: String = RenderOptionText.AA_MODE_FXAA
const AA_MODE_SMAA: String = RenderOptionText.AA_MODE_SMAA
const AA_MODE_MSAA: String = RenderOptionText.AA_MODE_MSAA
const OPTION_RENDER_SCALE: String = RenderOptionText.OPTION_RENDER_SCALE
const OPTION_RESOLUTION: String = RenderOptionText.OPTION_RESOLUTION
const RESOLUTION_NATIVE: String = RenderOptionText.RESOLUTION_NATIVE
const OPTION_GAMMA: String = RenderOptionText.OPTION_GAMMA
const OPTION_SATURATION: String = RenderOptionText.OPTION_SATURATION
const OPTION_FOV: String = RenderOptionText.OPTION_FOV
const EXTRA_DEFAULTS: Dictionary = RenderOptionText.EXTRA_DEFAULTS
const OPTION_FPS_CAP: String = RenderOptionText.OPTION_FPS_CAP
const TOGGLE_QUALITY_OPTIONS: Array[String] = RenderOptionText.TOGGLE_QUALITY_OPTIONS
const OPTION_IDS: Array[String] = RenderOptionText.OPTION_IDS
const QUALITY_OPTION_KEYS: Dictionary[String, String] = RenderOptionText.QUALITY_OPTION_KEYS
const ON_VALUES: PackedStringArray = RenderOptionText.ON_VALUES
const OFF_VALUES: PackedStringArray = RenderOptionText.OFF_VALUES
const BOX_ON_VALUES: Dictionary[String, String] = RenderOptionText.BOX_ON_VALUES
const BOX_OFF_VALUES: Dictionary[String, String] = RenderOptionText.BOX_OFF_VALUES

# --- Constant tables. RenderConstants declares and documents them (the refresh poll, the skybox and fog
# --- metas, the shadow tables, the fog reach, the light budgets, the tone mapping, the
# --- visual layers and the decal mask); they are re-exported here because everything outside rendering/
# --- reads them as GraphicsSettings.<NAME>.
const REFRESH_POLL_SECONDS: float = RenderConstants.REFRESH_POLL_SECONDS
const REFRESH_RATE_UNKNOWN: float = RenderConstants.REFRESH_RATE_UNKNOWN
const SPACE_SKY_CANVAS_META: StringName = RenderConstants.SPACE_SKY_CANVAS_META
const SKY_AMBIENT_SOURCE_META: StringName = RenderConstants.SKY_AMBIENT_SOURCE_META
const LEAVE_ALONE_META: StringName = RenderConstants.LEAVE_ALONE_META
const FOG_AUTHORED_META: StringName = RenderConstants.FOG_AUTHORED_META
const SKY_OFF_DARKEN: float = RenderConstants.SKY_OFF_DARKEN
const SKY_OFF_MIN_VALUE: float = RenderConstants.SKY_OFF_MIN_VALUE
const SKY_OFF_FALLBACK_COLOR: Color = RenderConstants.SKY_OFF_FALLBACK_COLOR
const SHADOW_ATLAS_SIZES: Array[int] = RenderConstants.SHADOW_ATLAS_SIZES
const SHADOW_ATLAS_16_BITS: bool = RenderConstants.SHADOW_ATLAS_16_BITS
const SHADOW_ATLAS_CAP: int = RenderConstants.SHADOW_ATLAS_CAP
const SHADOW_SPLIT_MODES: Array[int] = RenderConstants.SHADOW_SPLIT_MODES
const SHADOW_FILTERS: Array[int] = RenderConstants.SHADOW_FILTERS
const SHADOW_MAX_DISTANCES: Array[float] = RenderConstants.SHADOW_MAX_DISTANCES
const SHADOW_CASTER_MASK: int = RenderConstants.SHADOW_CASTER_MASK
const SHADOW_DISTANCE_META: StringName = RenderConstants.SHADOW_DISTANCE_META
const DIRECTIONAL_SHADOW_FADE_START: float = RenderConstants.DIRECTIONAL_SHADOW_FADE_START
const DIRECTIONAL_SHADOW_PANCAKE_SIZE: float = RenderConstants.DIRECTIONAL_SHADOW_PANCAKE_SIZE
const SHADOW_BIAS: float = RenderConstants.SHADOW_BIAS
const SHADOW_NORMAL_BIAS: float = RenderConstants.SHADOW_NORMAL_BIAS
const SHADOW_BLUR: float = RenderConstants.SHADOW_BLUR
const FOG_REACH_SCALES: Array[float] = RenderConstants.FOG_REACH_SCALES
const SOFT_PARTICLE_FADE_METERS: float = RenderConstants.SOFT_PARTICLE_FADE_METERS
const NO_SUN_AMBIENT_SCALE: float = RenderConstants.NO_SUN_AMBIENT_SCALE
const EFFECT_LIGHT_BUDGETS: Array[int] = RenderConstants.EFFECT_LIGHT_BUDGETS
const BONUS_LIGHT_POOL_SIZES: Array[int] = RenderConstants.BONUS_LIGHT_POOL_SIZES
const BONUS_GLOW_LEVELS: Array[bool] = RenderConstants.BONUS_GLOW_LEVELS
const EFFECT_LIGHT_TUNED_META: StringName = RenderConstants.EFFECT_LIGHT_TUNED_META
const EFFECT_LIGHT_FADE_BEGIN_M: float = RenderConstants.EFFECT_LIGHT_FADE_BEGIN_M
const EFFECT_LIGHT_FADE_LENGTH_M: float = RenderConstants.EFFECT_LIGHT_FADE_LENGTH_M
const EFFECT_LIGHT_MASK_META: StringName = RenderConstants.EFFECT_LIGHT_MASK_META
const EFFECT_LIGHT_SHOT_META: StringName = RenderConstants.EFFECT_LIGHT_SHOT_META
const EFFECT_LIGHT_HOOKED_META: StringName = RenderConstants.EFFECT_LIGHT_HOOKED_META
const STANDARD_RESOLUTIONS: Array[Vector2i] = RenderConstants.STANDARD_RESOLUTIONS
const MIN_3D_SCALE: float = RenderConstants.MIN_3D_SCALE
const TONEMAP_MODE: int = RenderConstants.TONEMAP_MODE
const TONEMAP_EXPOSURE: float = RenderConstants.TONEMAP_EXPOSURE
const TONEMAP_WHITE: float = RenderConstants.TONEMAP_WHITE
const PLAYER_TANK_VISUAL_LAYER: int = RenderConstants.PLAYER_TANK_VISUAL_LAYER
const BONUS_VISUAL_LAYER: int = RenderConstants.BONUS_VISUAL_LAYER
const WEAPON_VISUAL_LAYER: int = RenderConstants.WEAPON_VISUAL_LAYER
const DROP_ZONE_DECAL_CULL_MASK: int = RenderConstants.DROP_ZONE_DECAL_CULL_MASK
const BONUS_LIGHT_CULL_MASK: int = RenderConstants.BONUS_LIGHT_CULL_MASK

## The option model: what the player (or a dev tool) chose. Filled from SettingsStore in _ready() — an
## autoload cannot read another autoload in a member initialiser.
var _options: RenderOptions = RenderOptions.new()
## The FPS mode, the refresh-rate poll, the presentation mode and the window mode.
var _pacing: FramePacing = FramePacing.new(_options)
## ignore_focus_for_tools(): a benchmark's run keeps its full frame rate without the focus.
var _ignore_focus: bool = false
## The rules for an Environment, with their per-Environment memos.
var _environment_rules: EnvironmentRules = EnvironmentRules.new(_options)
## FramePacing's last refresh-rate reading, under the name it had while it lived in this file:
## tools/display_check.gd plants a stale reading through Object.set(&"_measured_refresh_rate", …) to
## prove that the poll re-applies the cap.
var _measured_refresh_rate: float:
	get:
		return _pacing.measured_refresh_rate()
	set(value):
		_pacing.set_measured_refresh_rate(value)


func _ready() -> void:
	# The stored options, the FPS mode among them, and the first reading of the monitor's refresh rate —
	# taken here, before the first apply_all(), so the very first frame is already capped. Under --headless
	# the process starts uncapped instead (RenderOptions.load_stored()). The screen's size is read first of
	# all: it decides whether the stored resolution is in force.
	_pacing.measure_screen_size()
	_options.load_stored(RenderBackend.is_headless())
	_mipmapping_enabled = _options.mipmapping_enabled()
	_pacing.measure_refresh_rate()
	_pacing.apply_window_mode()
	# The refresh-rate poll's Timer keeps polling while the tree is paused (tools/ui_shot.gd pauses it), and
	# so does the F11 handler.
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().node_added.connect(_on_scene_tree_node_added)
	_pacing.screen_changed.connect(_on_screen_changed)
	_pacing.start_refresh_poll(self)
	apply_all()


# --- Getters -----------------------------------------------------------------------------------


## The level of quality option [param option_id] (one of QUALITY_OPTION_KEYS): a SettingsStore.QUALITY_*
## value. −1, with a warning, for an id that has no levels.
func quality_level(option_id: String) -> int:
	return _options.quality_level(option_id)


func skybox_level() -> int:
	return _options.skybox_level()


func shadow_level() -> int:
	return _options.shadow_level()


func fog_level() -> int:
	return _options.fog_level()


func particle_level() -> int:
	return _options.particle_level()


func lighting_level() -> int:
	return _options.lighting_level()


## The on/off readings of the levels, for everything that only needs to know whether the thing is
## there at all.
func skybox_enabled() -> bool:
	return _options.skybox_enabled()


func dynamic_shadows_enabled() -> bool:
	return _options.dynamic_shadows_enabled()


func fog_enabled() -> bool:
	return _options.fog_enabled()


## Particles at Medium or better: soft edges and full particle counts. Every effect with a cheaper
## tier reads this (Low is the old "soft particles off").
func soft_particles_enabled() -> bool:
	return _options.soft_particles_enabled()


func dynamic_lighting_enabled() -> bool:
	return _options.dynamic_lighting_enabled()


## The anti-aliasing mode: AA_MODE_OFF, AA_MODE_FXAA, AA_MODE_SMAA or AA_MODE_MSAA (ViewportRules applies it
## to the root viewport and every SubViewport).
func aa_mode() -> String:
	return _options.aa_mode()


## Samples per pixel the MSAA mode draws with: 0 (off), 2, 4 or 8. Answered under every anti-aliasing mode;
## a viewport is given them only while aa_mode() is AA_MODE_MSAA.
func msaa_level() -> int:
	return _options.msaa_level()


## The values msaa_level() may take, in the order the settings dialog lists them: [0, 2, 4, 8].
func msaa_levels() -> Array[int]:
	return SettingsStore.MSAA_LEVELS


## Anisotropic texture filtering samples: 0 (off), 2, 4, 8 or 16.
func texture_filtering() -> int:
	return _options.texture_filtering()


func mipmapping_enabled() -> bool:
	return _options.mipmapping_enabled()


## The Render scale row, percent (50 … 100): the share of the viewport's resolution the 3D world is drawn at. What
## the root viewport is given is root_3d_scale(). The interface is always drawn at the viewport's own resolution.
func render_scale() -> int:
	return _options.render_scale()


## The root viewport's scaling_3d_scale as the options ask for it: the render scale, never under MIN_3D_SCALE. Every
## other viewport draws at 1.0. What a tool compares the viewport with.
func root_3d_scale() -> float:
	return _options.root_3d_scale()


## The size the root window's whole picture is drawn at and stretched over the window from, aspect ratio ignored:
## the Resolution row while the window covers the screen (borderless, full screen) and names another size than the
## screen's; Vector2i.ZERO otherwise (RenderOptions.stretch_size()). The root window's content_scale_size follows it.
func stretch_size() -> Vector2i:
	return _options.stretch_size()


## The window's minimum client size (FramePacing.window_min_size()): 1280 x 720, less where the Resolution row in force
## in a plain window is smaller. scenes/main/main.gd sets it on the window.
func window_min_size() -> Vector2i:
	return _pacing.window_min_size()


## What the Resolution row lists, in order: RESOLUTION_NATIVE, then every STANDARD_RESOLUTIONS entry that the
## screen the window is on holds — width and height both — ascending by pixel count ("1280x720"). The same as
## option_values(OPTION_RESOLUTION); RESOLUTION_NATIVE alone while no screen is known (--headless).
func resolution_choices() -> PackedStringArray:
	return _options.option_values(OPTION_RESOLUTION)


## The size, in pixels, of the screen the window is on as last measured (in _ready(), then every
## REFRESH_POLL_SECONDS), or a dev tool's stand-in for it (simulate_screen_size()); Vector2i.ZERO while none
## is known — under --headless.
func screen_size() -> Vector2i:
	return _options.screen_size()


## Gamma in percent, 70 … 130 (100 changes nothing), and saturation in percent, 50 … 150 (100 changes
## nothing): EnvironmentRules.apply_adjustments() puts them on every Environment this autoload is handed.
func gamma() -> int:
	return _options.gamma()


func saturation() -> int:
	return _options.saturation()


## The degrees the Field of view row adds to the battle camera's own vertical field of view: 0 … 20, 0 by
## default. This autoload only stores it; the battle camera reads it here, and again on [signal changed].
func fov_bonus_degrees() -> float:
	return float(_options.fov_bonus())


func legacy_bushes_enabled() -> bool:
	return _options.legacy_bushes_enabled()


## Whether a shot leaves its mark on what it hits (WeaponDecal reads it for every crater).
func shot_marks_enabled() -> bool:
	return _options.shot_marks_enabled()


## Whether the battle shows its FPS and ping frame (BattleFieldNetStats).
func show_fps_enabled() -> bool:
	return _options.show_fps_enabled()



## True while a RenderingDevice exists — the Mobile renderer on Vulkan, the default renderer. False under --headless,
## whose dummy renderer has no device, and on OpenGL 3.3 Core, the launcher's other choice (RenderBackend "THE RENDERER").
func has_rendering_device() -> bool:
	return RenderBackend.has_rendering_device()


## True while the directional shadow atlas is capped at SHADOW_ATLAS_CAP: in a 32-bit process
## (SettingsStore.is_x86_32()).
func shadow_atlas_capped() -> bool:
	return ShadowRules.atlas_capped()


## The directional shadow atlas, in texels a side, that shadow level [param level] draws on THIS
## machine: SHADOW_ATLAS_SIZES[level], cut to SHADOW_ATLAS_CAP while shadow_atlas_capped(). This is
## what ShadowRules.apply_quality() writes — RenderingServer has no getter for the atlas, so a check
## reads the size back from here (tools/display_check.gd, tools/gfx_bench.gd).
func shadow_atlas_size(level: int) -> int:
	return ShadowRules.atlas_size(level)


## The values set_option() takes for [param option_id], lowest or cheapest first — the whole range of every
## row a player can set, which a settings row is built from and nothing else. For OPTION_RESOLUTION it is what
## the screen the window is on holds (resolution_choices()). Empty for "fps" (the dev tools' cap) and unknown ids.
func option_values(option_id: String) -> PackedStringArray:
	return _options.option_values(option_id)


## The current value of [param option_id] in set_option()'s vocabulary ("high", "4", "on", "unlocked",
## "1920x1080") — for every row a player can set, one of option_values(option_id).
func option_value(option_id: String) -> String:
	return _options.option_value(option_id)


## The shipped default of [param option_id] on this architecture, in the same vocabulary: what a first launch
## starts on and what reset_options() puts back. "custom" for the preset; "" for "fps" and for an unknown id.
func default_value(option_id: String) -> String:
	return RenderOptionText.default_value(option_id)


## The FPS mode the player chose: FPS_MODE_ADAPTIVE (60 frames a second) or FPS_MODE_UNLOCKED (the
## refresh rate of the monitor the window is on). What it holds the game to right now is effective_fps().
func fps_mode() -> String:
	return _options.fps_mode()


## What Engine.max_fps is held to by the FPS mode right now, frames per second: 60 in Adaptive, the
## monitor's refresh rate in Unlocked — or a dev tool's own cap (set_fps_cap()), or 0 (uncapped) while a
## dev tool runs on use_tool_defaults(), or a --headless process runs, and has set neither. The loading
## screen's unfocused ceiling (set_background_fps_limit()) is deliberately not part of it.
func effective_fps() -> int:
	return _pacing.effective_fps()


## The refresh rate, Hz, of the screen the window is on, as last measured (in _ready(), then every
## REFRESH_POLL_SECONDS): DisplayServer.screen_get_refresh_rate() of
## DisplayServer.window_get_current_screen(). REFRESH_RATE_UNKNOWN (−1) under --headless or when the
## driver does not report one. While a dev tool simulates a refresh rate, that value instead.
func refresh_rate() -> float:
	return _pacing.refresh_rate()


## The frames per second FPS mode [param mode] holds the game at on a monitor refreshing at
## [param refresh_hz] (FramePacing.mode_fps()): 60 for Adaptive, the refresh rate to the nearest whole
## frame for Unlocked, and 60 there too when the refresh rate is not known. Never 0.
static func mode_fps(mode: String, refresh_hz: float) -> int:
	return FramePacing.mode_fps(mode, refresh_hz)


## The frame-rate tone mapping chain (docs/GRAPHICS_SPEC.md §2). Read by anything that has to undo the
## curve — the cube-face sky shader pre-inverts it — so the numbers exist in exactly one place.
func tonemap_mode() -> int:
	return TONEMAP_MODE


func tonemap_exposure() -> float:
	return TONEMAP_EXPOSURE


func tonemap_white() -> float:
	return TONEMAP_WHITE


# --- Setters (persist through SettingsStore, apply at once, emit changed) -----------------------
# RenderOptions validates, stores and persists the value and says whether it changed (RenderOptionText
# reads a text value first); applying it and announcing it happen here, in that order.


## Sets quality option [param option_id] to [param level] (a SettingsStore.QUALITY_* value the option
## has — option_values()). Anything else is ignored with a warning.
func set_quality_level(option_id: String, level: int) -> void:
	if not _options.set_quality_level(option_id, level):
		return
	apply_all()
	changed.emit()


## [param level] must be 0, 2, 4 or 8; anything else is ignored with a warning.
func set_msaa_level(level: int) -> void:
	if not _options.set_msaa_level(level):
		return
	apply_all()
	changed.emit()


## [param samples] must be 0, 2, 4, 8 or 16; anything else is ignored with a warning.
func set_texture_filtering(samples: int) -> void:
	if not _options.set_texture_filtering(samples):
		return
	apply_all()
	changed.emit()


func set_mipmapping_enabled(enabled: bool) -> void:
	if not _options.set_mipmapping_enabled(enabled):
		return
	_mipmapping_enabled = enabled
	apply_all()
	changed.emit()


## [param percent] must be 50, 60, 70, 80, 90 or 100; anything else is ignored with a warning.
func set_render_scale(percent: int) -> void:
	if not _options.set_render_scale(percent):
		return
	apply_all()
	changed.emit()


## Dev tools only: holds the process at [param value] frames per second (1 to RenderOptionText.MAX_TOOL_FPS)
## in place of the FPS mode, which is how a tool measures at a given frame rate; it also ends the tool's
## uncapped mode (see use_tool_defaults()). Ignored with a warning in the shipped game (while changes
## persist), which is only ever held to its FPS mode, and for a value outside the range. Nothing is stored.
## Applies at once (Engine.max_fps on the next frame) and emits [signal changed].
## Only _apply_display() runs, not apply_all(): the cap is process-global and no node depends on it.
func set_fps_cap(value: int) -> void:
	if not _options.set_tool_fps_cap(value):
		return
	_apply_display()
	changed.emit()


## A temporary ceiling under the FPS mode's cap, frames per second; 0 clears it. While one is set,
## Engine.max_fps = min(effective_fps(), [param fps]) — just [param fps] while a dev tool runs
## uncapped. Its one user is the loading screen's unfocused throttle (AnimatedBackground.idle_fps). It
## persists nothing and emits nothing — the player's FPS mode has not changed, and effective_fps() does
## not include it. A negative value warns and clears (FramePacing.set_background_fps_limit()).
func set_background_fps_limit(fps: int) -> void:
	_pacing.set_background_fps_limit(fps)


## Dev tools only: stands in [param hz] for the measured refresh rate of the window's monitor, so the
## Unlocked mode's cap (effective_fps()) can be checked for any panel on any machine; hz <= 0 goes back to
## the measured rate. Ignored with a warning while changes persist
## (i.e. unless use_tool_defaults() ran): the shipped game only ever caps against a refresh rate it
## measured. Applies at once and emits [signal changed].
func simulate_refresh_rate(hz: float) -> void:
	if not _pacing.simulate_refresh_rate(hz):
		return
	changed.emit()


## Dev tools only: stands a screen of [param screen_size_px] pixels in for the one the window is on, so the
## Resolution row's list (resolution_choices()) and its part of the root viewport's 3D scale can be checked
## for any monitor on any machine, and under --headless, which has none; a size with a side under 1 goes back
## to the measured screen. Ignored with a warning while changes persist (i.e. unless use_tool_defaults() ran).
## The root viewport's scale is applied at once and [signal changed] is emitted; the window is not moved.
func simulate_screen_size(screen_size_px: Vector2i) -> void:
	if not _pacing.simulate_screen_size(screen_size_px):
		return
	apply_to_viewport(get_tree().root)
	changed.emit()


## Sets one option from its id and a text value: the one vocabulary the settings screen
## (set_graphics_option()) and the dev tools (--graphics=, --dialog-option=) share, so an option is
## spelled in exactly one place. [param option_id] is one of OPTION_IDS; [param value] is one of
## option_values(option_id) — off/low/medium/high/ultra for the five quality options (also on/off and
## their spellings, see ON_VALUES), off/fxaa/smaa/msaa for "aa_mode", 0/2/4/8 for "aa", 0/2/4/8/16 for
## "filtering" (anisotropic filtering), native or a listed <W>x<H> for "resolution", 50/60/70/80/90/100 for
## "render_scale", 70 … 130 for "gamma", 50 … 150 for "saturation", 0 … 20 for "fov", adaptive/unlocked for
## "fps_mode", off/on for the boxes, a preset's name for "preset" (apply_preset()) — or a whole number of
## frames per second for "fps", the dev tools' own cap. Both are trimmed and lower-cased. Returns false —
## with a warning and nothing changed — for an unknown id or an unusable value; true otherwise, also for the
## value already in force, which applies and announces nothing.
func set_option(option_id: String, value: String) -> bool:
	var id: String = RenderOptionText.normalised(option_id)
	var outcome: int = _options.set_from_text(id, value)
	if outcome == RenderOptions.SET_REFUSED:
		return false
	if outcome == RenderOptions.SET_CHANGED:
		_apply_changed([id])
		changed.emit()
	return true


## Sets every row a preset covers — the five quality rows, the MSAA samples, anisotropic filtering,
## mipmapping and the anti-aliasing mode (Off in Low, MSAA from Medium up) — to preset [param preset] ("low",
## "medium", "high" or "ultra"), then applies once and emits [signal changed] once. The rows are stored like
## rows moved by hand, and option_value(OPTION_PRESET) reads the preset's name until one of them is moved —
## in a process that persists as for the tools (the presets were the players' from 2026-10-13 and are the dev tools'
## alone again since the ON/OFF page of 2026-10-22: no control of the game applies one). A preset never touches
## the display mode, the resolution, the render scale, gamma, saturation, the field of view or the FPS mode.
## Anything else ("custom" included) only marks the preset custom.
func apply_preset(preset: String) -> void:
	if not _options.apply_preset(RenderOptionText.normalised(preset)):
		return
	_apply_changed([OPTION_PRESET])
	changed.emit()


## Puts every option of [param ids] back on its shipped default for this architecture (default_value()) — what
## a settings tab's "reset" does with the rows it shows. The rows that moved are stored like rows moved by
## hand, everything is applied once at the end and [signal changed] is emitted once; nothing is applied or
## emitted when no row moved. The preset is not a row and "fps", the dev tools' cap, has no default: both are
## skipped, as is an id that is no option (with a warning).
func reset_options(ids: Array[String]) -> void:
	var moved: Array[String] = []
	for option_id: String in ids:
		var id: String = RenderOptionText.normalised(option_id)
		if id == OPTION_PRESET or id == OPTION_FPS_CAP:
			continue
		if not OPTION_IDS.has(id):
			push_warning("GraphicsSettings: reset_options() was given '%s', which is no option; skipped." % option_id)
			continue
		if _options.set_from_text(id, default_value(id)) == RenderOptions.SET_CHANGED:
			moved.append(id)
	if moved.is_empty():
		return
	_apply_changed(moved)
	changed.emit()


## Applies what the options of [param ids] — which just changed in the model — need applied, once: the window
## for the display mode and the resolution, then everything (apply_all()), or the frame cap alone when only
## the FPS mode or the tools' cap moved (process-global, and no node depends on it). The field of view needs nothing
## applied here: the battle camera reads it when [signal changed] is emitted.
func _apply_changed(ids: Array[String]) -> void:
	_mipmapping_enabled = _options.mipmapping_enabled()
	if ids.has(OPTION_DISPLAY_MODE) or ids.has(OPTION_RESOLUTION):
		_pacing.apply_window_mode()
	var needs_everything: bool = false
	var needs_the_cap: bool = false
	for id: String in ids:
		match id:
			OPTION_FOV:
				pass
			OPTION_FPS_MODE, OPTION_FPS_CAP:
				needs_the_cap = true
			_:
				needs_everything = true
	if needs_everything:
		apply_all()
	elif needs_the_cap:
		_apply_display()


## Deterministic override for the dev tools (tools/map_preview.gd, tools/battle_check.gd,
## tools/ui_shot.gd, tools/map_check.gd, …): every option goes back to its shipped default and nothing
## is written to user://settings.cfg for the rest of the process. A tool render therefore shows the
## same picture whatever the player's own settings happen to be, and no tool run can change them.
## The setters keep working — ui_shot's --graphics=skybox:off still switches one option for an
## A/B shot — they only stop persisting. Call it before the screen under test is instantiated;
## calling it twice is harmless.
## The frame rate is the one exception to "shipped defaults": a tool runs UNCAPPED (Engine.max_fps 0,
## effective_fps() 0), whatever the player stored, so a render tool is never held to a cap —
## tools/gfx_bench.gd measures frame times under exactly this. fps_mode() reads its default, Adaptive,
## meanwhile. The uncapped mode ends when the tool itself calls set_fps_cap() or set_option("fps", …),
## or sets an FPS mode, which is how a tool checks the cap. "Shipped defaults" are the ON/OFF page's profile
## since 2026-10-22 (shadows Low, lighting Low, FXAA, anisotropic 4×), the same on every
## architecture but for the MSAA samples, which a 32-bit process starts at SettingsStore's x86_32 default.
## The rows of 2026-10-13 are on their defaults with the rest, which are the neutral ones: resolution native,
## render scale 100 %, gamma 100, saturation 100, no added field of view, the default anti-aliasing mode — so a tool
## measures what a first launch draws until it sets one itself. A window the Resolution row had
## resized gets its own size back; nothing else about the window is touched.
func use_tool_defaults() -> void:
	_options.load_defaults()
	_mipmapping_enabled = _options.mipmapping_enabled()
	_pacing.apply_window_resolution()
	apply_all()
	changed.emit()


## False while this process runs on use_tool_defaults() — nothing it changes is persisted.
func persists_changes() -> bool:
	return _options.persists_changes()


## What F11 and the top bar's fullscreen button do: windowed while the window is full screen (borderless or exclusive),
## borderless otherwise, through set_option() so the stored display mode, the Full screen box and settings.cfg follow
## the window. The target is read from the window itself, not from the stored mode, which a window the OS moved leaves
## stale; when the stored mode already is the target the window is put on it again, so a stale one is never stuck.
func toggle_fullscreen() -> void:
	var target: String = FramePacing.fullscreen_toggle_target()
	if _options.display_mode() == target:
		_pacing.apply_window_mode()
	else:
		set_option(OPTION_DISPLAY_MODE, target)


# --- Applying ----------------------------------------------------------------------------------


## Applies every option to the whole running tree: the root viewport, the global shadow quality
## and each Environment / DirectionalLight3D / SubViewport / particle emitter / effect light currently
## in it.
func apply_all() -> void:
	RenderingServer.global_shader_parameter_set(&"arena_mipmapping_enabled", _options.mipmapping_enabled())
	ShadowRules.apply_quality(shadow_level())
	_apply_display()
	apply_to_viewport(get_tree().root)
	_environment_rules.prune_memos()
	_apply_to_subtree(get_tree().root)
	_apply_effect_lights()


## The map's Environment and its sun. MapEnvironment (or any other owner of an Environment) calls
## this after writing the map's own values, so the player's choices end up on top of them.
## Either argument may be null. (EnvironmentRules.apply() for the Environment, ShadowRules.apply_to_sun()
## for the sun.)
func apply_to_environment(environment: Environment, sun: DirectionalLight3D) -> void:
	if environment != null:
		_environment_rules.apply(environment)
	ShadowRules.apply_to_sun(sun, _options)


## MSAA, anisotropic filtering and the screen-space AA of one viewport (the root Window or a
## SubViewport), and the 3D render scale of the root one: ViewportRules.apply().
func apply_to_viewport(viewport: Viewport) -> void:
	ViewportRules.apply(viewport, _options)


## The flat sky colour used while the skybox is off: the map's own fog colour (its horizon haze),
## darkened a little and floored at SKY_OFF_MIN_VALUE so it always reads as sky, never as black.
func plain_sky_color(environment: Environment) -> Color:
	return EnvironmentRules.plain_sky_color(environment)


# --- Private members the tools and the engine still call here ---------------------------------------
# tools/hotfix_graphics_check.gd calls _input() and _notification() directly; _apply_display(),
# _apply_skybox() and _apply_ambient_energy() are the names other scripts' comments point at.


## The frame-rate cap and the presentation mode: FramePacing.apply_display(), which says why.
func _apply_display() -> void:
	_pacing.apply_display()


## The Skybox row on one Environment: EnvironmentRules.apply_skybox().
func _apply_skybox(environment: Environment) -> void:
	_environment_rules.apply_skybox(environment)


## The Lighting row's flat ambient on one Environment: EnvironmentRules.apply_ambient_energy().
func _apply_ambient_energy(environment: Environment) -> void:
	_environment_rules.apply_ambient_energy(environment)


## F11 toggles full screen (toggle_fullscreen()). The test stays inline: this runs for every input event.
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F11:
		toggle_fullscreen()
		get_viewport().set_input_as_handled()


## Dev tools only (tools/perf_battle.gd, tools/gfx_bench.gd --ignore-focus): the benchmark measures at full speed
## whatever window has the focus - the unfocused cap would turn every frame of a run another window took the focus from
## into a 33 ms one (seen on 2026-10-23, CLIENT_OPTIMIZATION_REPORT.md). Never called by the game.
func ignore_focus_for_tools(ignore: bool) -> void:
	_ignore_focus = ignore
	if ignore:
		_pacing.set_application_focused(true)


## An unfocused game is held to FramePacing.UNFOCUSED_FPS_LIMIT and gets its cap back with the focus.
func _notification(what: int) -> void:
	if not is_node_ready() or _ignore_focus:
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_pacing.set_application_focused(false)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_pacing.set_application_focused(true)


## The poll saw another refresh rate (and applied the cap again) or another screen size: the Resolution row's
## part of the root viewport's scale follows the screen's height, and an open settings screen shows the new
## rate and the resolutions the new screen holds.
func _on_screen_changed() -> void:
	apply_to_viewport(get_tree().root)
	changed.emit()


# =====================================================================================================
# EFFECT LIGHTS — the Lighting row's budget for the lights of shots, fires and bonus crates.
#
# lighting — Off / Low / Medium / High (default Low, the Dynamic lighting box's ON, since 2026-10-22: High until then;
#   Ultra was removed on 2026-10-05; Medium and High are the dev tools' since the ON/OFF page)
#   Off    — the DirectionalLight3D is hidden (no per-pixel sun, no specular, no shadow pass) and the
#            environment's ambient energy is multiplied by NO_SUN_AMBIENT_SCALE so the map stays
#            readable: a flat, shadowless ambient look instead of a dark one. The authored energy is
#            remembered per Environment and restored when the level goes back up. No effect lights.
#   Low    — the sun, and no effect light lights anything: this is the original's "Dynamic lighting"
#            off, which switched the camera's deferred lighting off so shots, explosions, burning
#            tanks and bonus crates stopped lighting their surroundings (DayGameMode.as:91-104, read
#            by TextureMaterial.as:250 / PaintMaterial.as:75 / TrackMaterial.as:54).
#   Medium — the sun and the effect lights, but at most EFFECT_LIGHT_BUDGETS[2] (4) shot lights at once
#            (the newest; a burning tank's fire is not a shot light and always lights) — the fight with
#            the most going on costs the least.
#   High   — the sun and up to 8 shot lights (it was every one of them, then 12, before the GPU pass).
#   No effect light casts a shadow at any level (it was the newest two at Ultra): the original never
#   gave an effect light a shadow map (SFXUtils.as:85), and a shadowed omni light is six draws of the
#   scene it lights.
#   The bonus crates are NOT effect lights any more (2026-11-06, RenderConstants "THE BONUS CRATES' GLOW IS TWO LAYERS"):
#   they follow this row through BonusLightPool (a fixed pool of BONUS_LIGHT_POOL_SIZES[level] real lights: none at Off,
#   then 2 / 3 / 4, which the pool itself reads) and the fake glow every crate carries (BONUS_GLOW_LEVELS[level]: none
#   at Off). Neither registers here, so nothing below ever budgets, masks or reorders a crate's light.
#   The effect lights are the ones their owners hand to register_effect_light(): WeaponLight and the tank
#   fire's FireLight. A light is switched off through light_cull_mask = 0, not
#   `visible`, because the fire light drives its own visibility. The Mobile renderer lights a mesh with at
#   most 8 omni lights and leaves a light whose mask misses the mesh out of that count, so a dark light
#   takes no place from a lit one; WeaponLight also stops writing a dark light every frame.
#   (The sun's part of this row is applied by ShadowRules.apply_to_sun(), the ambient's by
#   EnvironmentRules.apply_ambient_energy(); the effect lights' part is the code below.)
#
# LIGHTS ON THE GPU (2026-10-05; the owner's "all graphics optimized for light usage in GPU", moderate cuts)
#   Every number is an owner-directed ASSUMPTION, picked to keep the picture and take work off the GPU:
#   * Effect lights (WeaponLight, the tank fire, the bonus crate glow) are tuned once when registered
#     (_tune_effect_light()): the light fades out between EFFECT_LIGHT_FADE_BEGIN_M and
#     +EFFECT_LIGHT_FADE_LENGTH_M (the renderer drops it, no script per frame), and weapon effects are
#     left out of what it lights' shadow (SHADOW_CASTER_MASK, WEAPON_VISUAL_LAYER left out). No effect
#     light casts a shadow at any level any more (the Ultra levels that did are gone), so there is no
#     positional shadow atlas to size.
#   * The shot-light budgets (Medium / High) are lower than they were, EFFECT_LIGHT_BUDGETS; the bonus crates' lights are a
#     fixed pool, BONUS_LIGHT_POOL_SIZES.
# =====================================================================================================

## Every registered effect light, in registration order (the newest last).
var _effect_lights: Array[Light3D] = []


## Hands an effect light to the Lighting row: [param light] is switched off below Medium and budgeted from
## Medium up when [param shot] (EFFECT_LIGHT_BUDGETS, the newest win); it never casts a shadow. Its owner calls this once, after giving it the cull mask it lights with (before or
## after adding it to the tree); the light drops out of the registry while it is out of the tree and
## comes back, as the newest, when it enters again. Registering twice is harmless. The light is also tuned
## for the GPU, once (_tune_effect_light()).
func register_effect_light(light: Light3D, shot: bool) -> void:
	if light == null:
		return
	_tune_effect_light(light)
	# The owner's mask is recorded once: a light registered again may already be held at 0 here.
	if not light.has_meta(EFFECT_LIGHT_MASK_META):
		light.set_meta(EFFECT_LIGHT_MASK_META, light.light_cull_mask)
	light.set_meta(EFFECT_LIGHT_SHOT_META, shot)
	if not light.has_meta(EFFECT_LIGHT_HOOKED_META):
		# Left while the light is out of the tree and taken back when it comes in again, so a light
		# that is moved under another parent keeps following the Lighting row.
		light.set_meta(EFFECT_LIGHT_HOOKED_META, true)
		light.tree_exited.connect(_on_effect_light_tree_exited.bind(light))
		light.tree_entered.connect(_on_effect_light_tree_entered.bind(light))
	if not _effect_lights.has(light):
		_effect_lights.append(light)
	_apply_effect_lights()


## Every registered effect light as the Lighting level wants it: lit (its own cull mask) or not (mask 0). None casts a
## shadow. Shot lights are budgeted by EFFECT_LIGHT_BUDGETS, the newest first so the budget keeps the newest flashes; the
## tank fire's light is not a shot light and always lights from Medium up. Freed lights are dropped on the way. (The bonus
## crates' lights are not here: BonusLightPool owns them, and a light that is a pool slot never registers.)
func _apply_effect_lights() -> void:
	var level: int = lighting_level()
	var shot_budget: int = EFFECT_LIGHT_BUDGETS[level]
	var shots_lit: int = 0
	for i: int in range(_effect_lights.size() - 1, -1, -1):
		var light: Light3D = _effect_lights[i]
		if not is_instance_valid(light):
			_effect_lights.remove_at(i)
			continue
		var shot: bool = bool(light.get_meta(EFFECT_LIGHT_SHOT_META, false))
		var lit: bool = level >= SettingsStore.QUALITY_MEDIUM
		if shot and lit:
			shots_lit += 1
			lit = shots_lit <= shot_budget
		light.light_cull_mask = int(light.get_meta(EFFECT_LIGHT_MASK_META, 0xFFFFF)) if lit else 0
		light.shadow_enabled = false


## The GPU side of an effect light, done once when it is registered: it casts no shadow, the weapon
## effects are left out of what it would cast, and the renderer fades it out by distance on its own
## (EFFECT_LIGHT_FADE_*). It touches nothing the light's owner chose: range, energy, colour.
func _tune_effect_light(light: Light3D) -> void:
	if light.has_meta(EFFECT_LIGHT_TUNED_META):
		return
	light.set_meta(EFFECT_LIGHT_TUNED_META, true)
	light.shadow_enabled = false
	light.shadow_caster_mask = SHADOW_CASTER_MASK
	light.distance_fade_enabled = true
	light.distance_fade_begin = EFFECT_LIGHT_FADE_BEGIN_M
	light.distance_fade_length = EFFECT_LIGHT_FADE_LENGTH_M


## A registered light left the tree (it freed itself, or its owner went): forget it and let the budget
## hand its place to the next newest.
func _on_effect_light_tree_exited(light: Light3D) -> void:
	_effect_lights.erase(light)
	_apply_effect_lights()


## A registered light that had left the tree is back (moved under another parent): it counts again,
## as the newest.
func _on_effect_light_tree_entered(light: Light3D) -> void:
	if not _effect_lights.has(light):
		_effect_lights.append(light)
	_apply_effect_lights()


# =====================================================================================================
# NODES THAT ENTER THE TREE — the node_added hook and the walk it shares with apply_all(): texture
# sampling (mipmapping), the bush pair, particle emitters, and handing each Environment, sun and
# viewport to its rules. Kept in this file as it was: a later step of the render core replaces the hook
# with explicit registration by the owner of each material, viewport and emitter.
#
# particles — Off / On (default On; since 2026-10-05, before that Low / Medium / High / Ultra)
#   The row is two of the old levels: Off is the old Low (SettingsStore.QUALITY_LOW) and On the old Medium
#   (QUALITY_MEDIUM), which is what the page's default always drew. The effects themselves never go.
#   Off    — the old "Soft particles off": every particle draw material gets
#            proximity_fade_enabled = false (hard edges where smoke meets the ground), and the effects
#            that have a cheaper tier (weather, the tank fire) draw their reduced particle counts.
#   On     — the old "Soft particles on": proximity_fade_distance = SOFT_PARTICLE_FADE_METERS, full
#            counts. (The smoke grenade's cloud, which marched a tier of its own per level, went on 2026-10-15.)
#   soft_particles_enabled() is "On", so every effect that already read it keeps working.
#   This is applied to every emitter that enters the tree, so effects added later are covered. No
#   emitter casts a shadow.
#
# mipmapping — Off / On (default On)
#   On samples smaller texture levels as world surfaces recede, with the selected anisotropy.
#   Off samples the full-resolution level. Both apply to existing and newly loaded 3D meshes;
#   world shaders read arena_mipmapping_enabled. UI textures and procedural/depth samples are unchanged.
#   The glTF loader builds missing mip chains once, so changing this option never reloads the map.
# =====================================================================================================

## The Mipmapping option as the walk below reads it: this block's own copy of
## RenderOptions.mipmapping_enabled(), written wherever that can change (_ready(),
## set_mipmapping_enabled(), use_tool_defaults()). A plain member and not a call into the model, because
## _world_texture_filter() runs for every material of every node that enters the tree — thousands for a
## loaded map — and a call per material there was measurable in the map's load time (MEASURED with
## tools/map_preview.gd --render-bench on skyscrapers, 3 734 props: about 10 ms of the geometry stage).
var _mipmapping_enabled: bool = true


## Soft-particle mode of one emitter (GPUParticles3D or CPUParticles3D), and no shadow cast by any of them:
## a particle quad in the sun's shadow map is a draw into every cascade for something that never reads as a
## shadow (an emitter casts by default).
func apply_to_particles(emitter: GeometryInstance3D) -> void:
	if emitter == null:
		return
	emitter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var soft: bool = soft_particles_enabled()
	for material: Material in _particle_materials(emitter):
		var standard_material: BaseMaterial3D = material as BaseMaterial3D
		if standard_material == null:
			continue
		standard_material.proximity_fade_enabled = soft
		if soft:
			standard_material.proximity_fade_distance = SOFT_PARTICLE_FADE_METERS


## Every material a particle emitter draws with: an override plus each draw pass / mesh surface.
func _particle_materials(emitter: GeometryInstance3D) -> Array[Material]:
	var materials: Array[Material] = []
	if emitter.material_override != null:
		materials.append(emitter.material_override)
	var meshes: Array[Mesh] = []
	var gpu_emitter: GPUParticles3D = emitter as GPUParticles3D
	if gpu_emitter != null:
		for index: int in range(gpu_emitter.draw_passes):
			var draw_pass: Mesh = gpu_emitter.get_draw_pass_mesh(index)
			if draw_pass != null:
				meshes.append(draw_pass)
	var cpu_emitter: CPUParticles3D = emitter as CPUParticles3D
	if cpu_emitter != null and cpu_emitter.mesh != null:
		meshes.append(cpu_emitter.mesh)
	for mesh: Mesh in meshes:
		for surface: int in range(mesh.get_surface_count()):
			var surface_material: Material = mesh.surface_get_material(surface)
			if surface_material != null:
				materials.append(surface_material)
	return materials


## Applies every option to [param node] and its descendants (used for the whole tree and for a
## single node that entered it later).
func _apply_to_subtree(node: Node) -> void:
	_apply_to_node(node)
	for child: Node in node.get_children():
		_apply_to_subtree(child)


func _apply_to_node(node: Node) -> void:
	if node is MeshInstance3D and node.has_meta(&"legacy_bush_mesh"):
		(node as MeshInstance3D).mesh = node.get_meta(&"legacy_bush_mesh" if legacy_bushes_enabled() else &"modern_bush_mesh")
		(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if legacy_bushes_enabled() else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_apply_texture_sampling_to_node(node)
	var camera: Camera3D = node as Camera3D
	if camera != null:
		_disable_depth_blur(camera.attributes)
		return
	var world_environment: WorldEnvironment = node as WorldEnvironment
	if world_environment != null:
		_disable_depth_blur(world_environment.camera_attributes)
		apply_to_environment(world_environment.environment, null)
		return
	var sun: DirectionalLight3D = node as DirectionalLight3D
	if sun != null:
		apply_to_environment(null, sun)
		return
	var viewport: Viewport = node as Viewport
	if viewport != null:
		apply_to_viewport(viewport)
		return
	if node is GPUParticles3D or node is CPUParticles3D:
		apply_to_particles(node as GeometryInstance3D)


## Keep each material's nearest/linear family, while making mipmapping and the viewport's
## anisotropic sample count apply consistently to imported glTF and legacy world textures.
## Texture pixels are prepared by their asset loader, never read back during a settings change.
func apply_texture_sampling(material: Material) -> void:
	var seen: Dictionary = {}
	while material != null and not seen.has(material.get_instance_id()):
		seen[material.get_instance_id()] = true
		var base: BaseMaterial3D = material as BaseMaterial3D
		if base != null:
			base.texture_filter = _world_texture_filter(base.texture_filter)
		material = material.next_pass


func _world_texture_filter(current: int) -> BaseMaterial3D.TextureFilter:
	var nearest: bool = current in [BaseMaterial3D.TEXTURE_FILTER_NEAREST,
		BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS,
		BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC]
	if not _mipmapping_enabled:
		return BaseMaterial3D.TEXTURE_FILTER_NEAREST if nearest else BaseMaterial3D.TEXTURE_FILTER_LINEAR
	return BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC if nearest \
		else BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC


func _apply_texture_sampling_to_node(node: Node) -> void:
	if node is MeshInstance3D:
		var instance: MeshInstance3D = node as MeshInstance3D
		apply_texture_sampling(instance.material_override)
		apply_texture_sampling(instance.material_overlay)
		if instance.mesh != null:
			for surface: int in instance.mesh.get_surface_count():
				apply_texture_sampling(instance.get_active_material(surface))
	elif node is MultiMeshInstance3D:
		var instance: MultiMeshInstance3D = node as MultiMeshInstance3D
		apply_texture_sampling(instance.material_override)
		apply_texture_sampling(instance.material_overlay)
		if instance.multimesh != null and instance.multimesh.mesh != null:
			for surface: int in instance.multimesh.mesh.get_surface_count():
				apply_texture_sampling(instance.multimesh.mesh.surface_get_material(surface))
	elif node is SpriteBase3D:
		var sprite: SpriteBase3D = node as SpriteBase3D
		sprite.texture_filter = _world_texture_filter(sprite.texture_filter)
	elif node is GPUParticles3D or node is CPUParticles3D:
		for material: Material in _particle_materials(node as GeometryInstance3D):
			apply_texture_sampling(material)


## Depth of field never ships: switch it off on any CameraAttributesPractical a Camera3D or
## WorldEnvironment brings into the tree. No scene carries one, so this is normally a no-op.
func _disable_depth_blur(attributes: CameraAttributes) -> void:
	var practical: CameraAttributesPractical = attributes as CameraAttributesPractical
	if practical != null:
		practical.dof_blur_near_enabled = false
		practical.dof_blur_far_enabled = false
		practical.dof_blur_amount = 0.0


## Nodes that appear after startup (the battle world, the garage preview) get the current settings
## the moment they enter the tree. This runs for every node of a loaded map as well, so it stays a
## handful of casts and nothing else: an Environment a screen keeps to itself never enters the tree
## at all, and its owner calls apply_to_environment() after writing the map's own values instead
## (MapEnvironment.apply() / .apply_skybox(), BattleScreen).
func _on_scene_tree_node_added(node: Node) -> void:
	_apply_to_node(node)
	# A procedural model may assign its mesh/materials in _ready(), after node_added fired.
	if node is GeometryInstance3D and not node.is_node_ready():
		node.ready.connect(_apply_texture_sampling_to_node.bind(node), CONNECT_ONE_SHOT)
