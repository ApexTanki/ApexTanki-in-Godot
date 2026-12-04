extends Node
## SettingsStore — persistent user preferences in a ConfigFile at user://settings.cfg.
## Loaded once in _ready(); every setter persists immediately.
##
## Sections: [general] locale, [audio] master_volume and weather_volume, [graphics] the graphics options (the
## GRAPHICS page's check boxes — render quality, the anti-aliasing mode, anisotropic filtering, RSC's tank shadow,
## the FPS mode — and what only the dev tools still set: the resolution and the 3D render scale, gamma, saturation,
## the added field of view, the preset),
## [camera] the chase camera's height,
## [game] show_damage (the GENERAL page's "Show damage" box), [controls] one encoded binding per action id, [mouse] the CONTROLS page's four mouse options
## (docs/CONTROLS_SPEC.md §3 — a section of their own, because prune_bindings() erases every
## [controls] key that is not an action id). This script only stores and returns them
## (clamped and type-checked); what they do to the renderer is GraphicsSettings' business, and only
## GraphicsSettings is allowed to call the graphics setters, so there is exactly one place where a
## change is persisted and applied. The camera height works the same way with PlayerTank, which
## owns the two limits and clamps to them when it reads the value back, and the bindings with
## InputBindings, which owns the action table, the encoding and the defaults — this script never
## looks inside a binding string. The mouse options belong to InputBindings too: it owns their
## defaults and the sensitivity's range and passes them in, this script only type-checks the stored
## value against them.
##
## REMOVED KEYS. A settings.cfg written by an older build can carry keys this script no longer
## knows. ConfigFile keeps every key it read, so an unknown one would be written back out for ever;
## the keys listed in REMOVED_GRAPHICS_KEYS below are erased once on load instead. Nothing else about
## such a file changes — every key that is still current keeps its stored value, and a file that
## has none of the removed keys is not rewritten.
##
## MIGRATED KEYS. The GRAPHICS page's on/off switches became quality levels (the owner's request of
## 2026-09-23: every option a drop-down of Off / Low / Medium / High / Ultra, the Shaders switch and
## the three rows behind it deleted with their effects). A file that still carries the old switches
## is converted once on load by migrate_legacy_graphics_keys() — before the removed keys are erased,
## because the conversion reads two of them — into the level that draws what that player saw (see that
## function for the one combination no level draws exactly), so a picture does not change because the
## page did.
##
## THE ON/OFF PAGE (the owner's request of 2026-10-22: every graphics option a plain ON/OFF check box, no tiers, no
## sliders, a fixed quality behind a ticked box; docs/GRAPHICS_SPEC.md §3.0). A settings.cfg an older build wrote can
## hold a level, a mode or a number the page has no box for. normalise_graphics_profile() puts each on the box it reads
## as, once on load — after the migration above, before the removed keys are erased — and the file is written back
## once: Off stays Off and every other level is the row's ON level, which is its default (QUALITY_DEFAULTS); the
## anti-aliasing mode is off or 2× MSAA, anisotropic filtering none or 4×, an exclusive full screen borderless; the rows
## the page lost go back to their neutral values (resolution native, gamma and saturation 100, no added field of
## view, preset custom). The render scale is NOT folded since 2026-11-05: the page's 3D scaling drop-down stores it.
##
## PLATFORM DEFAULTS (0.2.1, the 32-bit build; narrowed on 2026-10-22). A 32-bit process (OS.has_feature("x86_32"),
## the "Windows Alpha x86_32" presets) started lower — shadows Medium, MSAA 2×, anisotropic 4× — through
## default_quality() / default_msaa_level() / default_texture_filtering(), which every reader of a default goes through
## (the getters' fallbacks, GraphicsSettings.use_tool_defaults(), the "on" spelling of set_option()). Since the ON/OFF
## page the page's defaults are one profile on every architecture — shadows Low (2048²), FXAA, anisotropic 4×, at or
## under what the 32-bit build was lowered to — so only the MSAA sample count keeps a 32-bit default, and no box
## reaches it: only the dev tools' msaa mode draws with it. ONLY the default: a stored settings.cfg always wins.
## ASSUMPTION (owner-directed "lower defaults" for the 32-bit build, 2026-09-26; the reference has no such settings):
## MSAA 2×, chosen because AA 4× → 2× is −60 MiB measured (docs/GRAPHICS_SPEC.md §5.1) inside a 2 GB address space
## that also holds the GL driver's shadow copies.

const SETTINGS_PATH: String = "user://settings.cfg"
## The engine feature tag of a 32-bit build (OS.has_feature()), the one switch behind the platform
## defaults here and GraphicsSettings' shadow atlas cap.
const X86_32_FEATURE: String = "x86_32"
const DEFAULT_LOCALE := "en"
## The master volume of a first launch: the reference's `DEFAULT_VOLUME = 0.7` (client-main
## alternativa/tanks/model/panel/PanelModel.as:143, :336; service/settings/SettingsService.as:19, :162), which is
## `SoundMixer.soundTransform`'s volume — the whole mix, as the Master bus is here (PanelModel.as:326). Only a NEW
## settings file gets it: [method reload_from_disk] writes it into a file that is not there yet.
const DEFAULT_MASTER_VOLUME: float = 0.7
## What a settings file an older build wrote WITHOUT a volume reads as: the 1.0 that player has been hearing, so a
## player who never touched the slider is not turned down by an update.
const LEGACY_MASTER_VOLUME: float = 1.0
## The settings dialog's Weather sound slider (the owner's request of 2026-09-25), the volume of
## WEATHER_BUS_NAME. ASSUMPTION: the reference has no per-category volume to port — its settings hold
## one global volume, a mute flag and the background-sound switch only (TankiVerse client-main
## SettingEnum.as:18-22, SoundSettingsTab.as:27-43) — so the range is the Master slider's, 0..1 linear,
## and the default is 1.0 = 0 dB, the mix every weather sound had before the slider existed. The
## top stops at 0 dB on purpose: the nearest thunder already peaks at −3.0 dBFS and Master has no
## limiter (docs/BATTLE_AUDIO_SPEC.md §2b).
const DEFAULT_WEATHER_VOLUME: float = 1.0
const MIN_AUDIBLE_LINEAR: float = 0.0001

const SECTION_GENERAL: String = "general"
const SECTION_AUDIO: String = "audio"
const SECTION_GRAPHICS: String = "graphics"
const SECTION_CAMERA: String = "camera"
const SECTION_CONTROLS: String = "controls"
## The CONTROLS page's mouse options (docs/CONTROLS_SPEC.md §3), one key per option. The reference
## (TankiVerse client-main) stores the checkbox as `mouseEnabled` and the slider as `mouseSens` in its
## SharedObject (SettingsTabView.as:69-74, ControlSettingsTab.as:84) and never stores the two
## inversion boxes; the original's settings service keys all four (SettingEnum.as:48-56), and so does
## this section (ASSUMPTION: persisted, so a player's inversion survives a restart).
const SECTION_MOUSE: String = "mouse"
const KEY_MOUSE_CONTROL: String = "control"
const KEY_MOUSE_SENSITIVITY: String = "sensitivity"
const KEY_MOUSE_Y_INVERSE: String = "y_inverse"
const KEY_MOUSE_Y_INVERSE_SHAFT_AIM: String = "y_inverse_shaft_aim"
## The driving options (docs/RSC_PORT_SPEC.md §8.1 O-C6): RSC's `inverseBackDriving` setting, which mirrors the steering
## while the tank reverses (`AS/obfuscation/garud/Rocuva.as:31,105-116`; `TankModel.as:303-306`). A section of its own:
## [constant SECTION_CONTROLS] holds bindings only and drops every key that is not an action.
const SECTION_DRIVING: String = "driving"
const KEY_INVERSE_BACK_DRIVING: String = "inverse_back_driving"
## The GENERAL page's "Show damage" box (docs/BATTLE_HUD_SPEC.md §7.3): the reference's GAME tab checkbox (client-main
## alternativa/tanks/gui/settings/tabs/game/GameSettingsTab.as:36, SettingEnum.SHOW_DAMAGE `showDamage`). On unless the
## player unticks it (service/settings/SettingsService.as:259-262 `getBoolean(SHOW_DAMAGE, true)`).
const SECTION_GAME: String = "game"
const KEY_SHOW_DAMAGE: String = "show_damage"
const DEFAULT_SHOW_DAMAGE: bool = true
const KEY_CAMERA_PITCH: String = "pitch_degrees"
const KEY_LOCALE: String = "locale"
const KEY_MASTER_VOLUME: String = "master_volume"
const KEY_WEATHER_VOLUME: String = "weather_volume"
## The five quality options of the GRAPHICS page, each stored as one of QUALITY_NAMES ("high", …).
## New names on purpose: the on/off flags the same rows used to store (skybox, dynamic_shadows, fog,
## soft_particles, dynamic_lighting) are migrated into these once and then erased, so an older build
## reading a newer file finds none of its own keys and falls back to its defaults instead of misreading
## a level.
const KEY_SKYBOX_QUALITY: String = "skybox_quality"
const KEY_SHADOW_QUALITY: String = "shadow_quality"
const KEY_FOG_QUALITY: String = "fog_quality"
const KEY_PARTICLE_QUALITY: String = "particle_quality"
const KEY_LIGHTING_QUALITY: String = "lighting_quality"
const KEY_MSAA_LEVEL: String = "msaa_level"
## Anisotropic texture filtering, stored as its sample count (one of TEXTURE_FILTERING_LEVELS).
const KEY_TEXTURE_FILTERING: String = "texture_filtering"
## Mipmap sampling for 3D materials, stored independently from the anisotropic sample count.
const KEY_MIPMAPPING: String = "mipmapping"
## Two of the extras stored under their option ids (RenderOptionText.EXTRA_DEFAULTS), named here for
## normalise_graphics_profile().
const KEY_DISPLAY_MODE: String = "display_mode"
const KEY_PRESET: String = "preset"
## The 3D render scale, stored as a whole percentage (one of RENDER_SCALE_LEVELS).
const KEY_RENDER_SCALE: String = "render_scale"
## The anti-aliasing mode ("off", "fxaa", "smaa" or "msaa") and the resolution ("native" or "<W>x<H>"), stored
## as text like the other extras (get_graphics_extra()): RenderOptionText has their values, RenderOptions reads
## them and decides what a stored text that is none of them reads as.
const KEY_AA_MODE: String = "aa_mode"
const KEY_RESOLUTION: String = "resolution"
## The three options stored as a whole number on a stepped range (get_step(), STEP_* below): gamma and
## saturation in percent, and the degrees added to the battle camera's field of view — "fov_bonus", not "fov",
## so that a stored 10 cannot be read as a field of view of ten degrees.
const KEY_GAMMA: String = "gamma"
const KEY_SATURATION: String = "saturation"
const KEY_FOV_BONUS: String = "fov_bonus"
## The one frame-rate option since 2026-10-09: the FPS mode, "adaptive" or "unlocked" (RenderOptionText),
## stored as text like the other extras (get_graphics_extra()). GraphicsSettings applies it; this only
## stores it.
const KEY_FPS_MODE: String = "fps_mode"
## The FPS slider's key (2026-09-23 to 2026-10-09), one of its steps in frames per second. Read once by
## migrate_legacy_graphics_keys(), which turns it into an FPS mode, then erased (REMOVED_GRAPHICS_KEYS).
const LEGACY_FPS_CAP_KEY: String = "fps_cap"
## The slider step up to which a stored cap becomes the Adaptive mode; anything above it becomes Unlocked.
const LEGACY_FPS_CAP_ADAPTIVE_MAX: int = 60
const MASTER_BUS_NAME: String = "Master"
## The bus every weather sound plays on, under Master: the storm's rain and thunder (StormWeather) and
## the autumn wind (MapAmbience's layer bus sends into it). The fon.mp3 / winter.mp3 beds are the
## map's general ambience, not weather, and stay off it. Built in code by ensure_weather_bus(), like
## every other bus in this project (there is no default_bus_layout.tres).
const WEATHER_BUS_NAME: String = "Weather"

## [graphics] keys an older build persisted and this one no longer has a getter for; erased from
## user://settings.cfg the first time such a file is loaded (see "REMOVED KEYS" above).
##   * global_illumination — the SDFGI row, removed with the whole option (BATTLE_HUD_SPEC §4).
##   * fps_limit — an older build's numeric FPS dropdown; a cap chosen in it is never read back.
##   * vsync — an older build's on/off VSync flag. There is no VSync of any kind any more
##     (FramePacing.apply_display()), so nothing reads it.
##   * adaptive_fps — the Adaptive FPS switch (VSYNC_ENABLED / VSYNC_MAILBOX), removed together with
##     VSync on the owner's request of 2026-09-23.
##   * fps_cap — the FPS slider's step, replaced by the FPS mode on the owner's request of 2026-10-09;
##     migrate_legacy_graphics_keys() turns it into a mode before it is erased.
##   * shaders, ambient_occlusion, volumetric_fog, reflections — the Shaders master switch and the
##     three effects behind it (SSAO, volumetric fog, the map's ReflectionProbe), deleted with their
##     effects on the owner's request of 2026-09-23. `shaders` is read once by
##     migrate_legacy_graphics_keys() first, because it decided the sky's tier (and the tier of the smoke grenade's
##     cloud, since removed on 2026-10-15).
##   * skybox, dynamic_shadows, fog, soft_particles, dynamic_lighting — the on/off flags of the rows
##     that are quality levels now; migrate_legacy_graphics_keys() turns them into LEGACY_QUALITY_KEYS'
##     levels before they are erased.
##   * texture_quality — the Texture quality row (Low / Medium / High / Ultra: a map texture size cap and
##     a viewport mipmap bias), deleted on the owner's request of 2026-10-04. What it did is fixed at
##     what its default, High, did: no cap and no extra bias. A stored level is not carried over — every
##     player now sees what a High player saw.
##   * low_latency, sun_shaft_quality, reflection_quality, box_lighting, entity_culling — five rows deleted
##     from the GRAPHICS page on the owner's request of 2026-10-05 (GPU-balanced lighting pass). Low latency
##     mode (the GPU-paced frame rate), Sun shaft quality (the screen-space shaft pass) and Reflection
##     quality (SSR) were all Off by default and are gone with their code. Box lighting's glow post-effect is
##     gone; the bonus crates' own lights stay and follow the Lighting row alone. Entity culling is no longer
##     an option: it always runs. A stored value is not carried over.
##   * low_end — the low-end PC profile, added and removed on the same day, 2026-10-13 (the owner asked for a
##     wider choice of options in its place). Nothing reads it: every row is applied as it stands, as it was
##     for every player who had the profile off.
const REMOVED_GRAPHICS_KEYS: PackedStringArray = ["global_illumination", "fps_limit", "vsync", "adaptive_fps", "fps_cap",
	"shaders", "ambient_occlusion", "volumetric_fog", "reflections",
	"skybox", "dynamic_shadows", "fog", "soft_particles", "dynamic_lighting", "texture_quality",
	"low_latency", "sun_shaft_quality", "reflection_quality", "box_lighting", "entity_culling", "low_end"]
## The old on/off flag → the quality key that replaced it (migrate_legacy_graphics_keys()).
const LEGACY_QUALITY_KEYS: Dictionary[String, String] = {
	"skybox": KEY_SKYBOX_QUALITY,
	"dynamic_shadows": KEY_SHADOW_QUALITY,
	"fog": KEY_FOG_QUALITY,
	"soft_particles": KEY_PARTICLE_QUALITY,
	"dynamic_lighting": KEY_LIGHTING_QUALITY,
}
const LEGACY_SHADERS_KEY: String = "shaders"

## Quality levels of the five quality options, in the order the drop-downs list them. Stored by name
## (QUALITY_NAMES), so the file reads "shadow_quality="high"" and a level can never be misread as a
## sample count. What each level of each option does is GraphicsSettings' (its header, and
## docs/GRAPHICS_SPEC.md §3).
const QUALITY_OFF: int = 0
const QUALITY_LOW: int = 1
const QUALITY_MEDIUM: int = 2
const QUALITY_HIGH: int = 3
const QUALITY_ULTRA: int = 4
const QUALITY_NAMES: PackedStringArray = ["off", "low", "medium", "high", "ultra"]
## Per quality key: the level a first launch gets (and a missing or unusable stored value reads as),
## and the lowest and highest level the option has. Since 2026-10-05 only Skybox still reaches Ultra:
## Dynamic shadows, Fog and Dynamic lighting stop at High (a stored "ultra" reads as High), and Soft
## particles is a two-level row, Off = Low (the old "soft particles off") and On = Medium (what the
## page's default always drew), so a stored "off" or "low" reads as Off and "medium", "high" and "ultra"
## all read as On. The effects themselves never go away.
##
## THE DEFAULTS DRAW TODAY'S PICTURE for a player who never opened the page: the shipped Shaders
## default was off, which ran the sky's (and the since removed smoke grenade's) cheaper tier — that tier is
## Medium now. Shadows, fog and lighting were at their only quality, which is High (fog High is the map's own
## fog exactly as the original drew it).
## SINCE THE ON/OFF PAGE (owner request of 2026-10-22) each default is the row's ON level, the level a ticked box
## stands for (RenderOptionText.BOX_ON_VALUES), on every architecture: Skybox Medium (every level above Off draws the
## same legacy cube sky, the dynamic sky being unused), Dynamic shadows Low (2048², four cascades, SOFT_LOW, 80 m), Fog
## High (the map's own fog), Dynamic lighting Low (the map's sun and no shot lights: the original's "Dynamic lighting"
## off) and Soft particles On. Shadows and lighting started on High until then.
const QUALITY_DEFAULTS: Dictionary[String, int] = {
	KEY_SKYBOX_QUALITY: QUALITY_MEDIUM,
	KEY_SHADOW_QUALITY: QUALITY_LOW,
	KEY_FOG_QUALITY: QUALITY_HIGH,
	KEY_PARTICLE_QUALITY: QUALITY_MEDIUM,
	KEY_LIGHTING_QUALITY: QUALITY_LOW,
}
## The ladder rows normalise_graphics_profile() folds onto Off and their ON level ("THE ON/OFF PAGE" in the header).
## Soft particles is an Off / On pair already (QUALITY_MINIMUM / QUALITY_MAXIMUM).
## Dynamic shadows is not one of them since 2026-11-05: its row is Off / ON / ON+ (off / low / medium), a three-state
## choice, and QUALITY_MAXIMUM clamps an older "high" onto ON+.
const PROFILE_QUALITY_KEYS: Array[String] = [KEY_SKYBOX_QUALITY, KEY_FOG_QUALITY, KEY_LIGHTING_QUALITY]
const QUALITY_MINIMUM: Dictionary[String, int] = {
	KEY_SKYBOX_QUALITY: QUALITY_OFF,
	KEY_SHADOW_QUALITY: QUALITY_OFF,
	KEY_FOG_QUALITY: QUALITY_OFF,
	KEY_PARTICLE_QUALITY: QUALITY_LOW,
	KEY_LIGHTING_QUALITY: QUALITY_OFF,
}
const QUALITY_MAXIMUM: Dictionary[String, int] = {
	KEY_SKYBOX_QUALITY: QUALITY_ULTRA,
	KEY_SHADOW_QUALITY: QUALITY_MEDIUM,
	KEY_FOG_QUALITY: QUALITY_HIGH,
	KEY_PARTICLE_QUALITY: QUALITY_MEDIUM,
	KEY_LIGHTING_QUALITY: QUALITY_HIGH,
}
## The 32-bit build's first-run MSAA sample count ("PLATFORM DEFAULTS" in the header; ASSUMPTION, owner-directed),
## read only through default_msaa_level(). Its lower shadow level and anisotropic sample count went on 2026-10-22: the
## ON/OFF page's profile is already at or under them.
const X86_32_MSAA_LEVEL: int = 2
## 2× on every architecture since 2026-11-05 (owner: "use 2x MSAA (low impact, moderate edge smoothing) on enabled
## mode"): the sample count the Anti-aliasing box's MSAA mode draws with.
const DEFAULT_MSAA_LEVEL: int = 2
## The only values msaa_level may take (samples per pixel; 0 = MSAA off).
const MSAA_LEVELS: Array[int] = [0, 2, 4, 8]
## The only values texture_filtering may take: anisotropic samples, 0 = off (trilinear only). The
## owner asked for 2×, 4×, 8× and 16× (2026-09-23); Off is kept first, as it is on the anti-aliasing
## row, for the weakest hardware.
const TEXTURE_FILTERING_LEVELS: Array[int] = [0, 2, 4, 8, 16]
## 4×: the "Anisotropic filtering" box's ON value since the ON/OFF page (owner request of 2026-10-22), on every
## architecture, and what project.godot renders with before the first apply
## (rendering/textures/default_filters/anisotropic_filtering_level = 2; it was 3, 8×, until then).
const DEFAULT_TEXTURE_FILTERING: int = 4
## Smaller texture levels prevent distant and slanted surfaces from shimmering by default.
const DEFAULT_MIPMAPPING: bool = true
## The only values render_scale may take: the share of the window's resolution, in percent, the 3D world is
## drawn at before it is stretched back over the window (ViewportRules; the interface is not part of it).
## ASSUMPTION (the owner-approved design of 2026-10-13; the reference has no render scale): 50 to 100 in
## steps of ten.
const RENDER_SCALE_LEVELS: Array[int] = [50, 60, 70, 80, 90, 100]
## 100 %: the window's own resolution, what every build before the option drew. The same on every
## architecture ("PLATFORM DEFAULTS").
const DEFAULT_RENDER_SCALE: int = 100
## Per step key: the value a first launch gets (and anything that is no finite number reads as), the lowest and
## the highest value the option has, and the distance between two of its values. The defaults are the neutral
## ones — a gamma and a saturation of 100 % change nothing and no degree is added to the camera — and the same
## on every architecture.
## ASSUMPTION (the owner's request of 2026-10-13 names the options and "up to 20" for the field of view; the
## reference has none of the three): gamma 70 to 130 and saturation 50 to 150 in steps of five, the field of
## view in whole degrees.
const STEP_DEFAULTS: Dictionary[String, int] = {KEY_GAMMA: 100, KEY_SATURATION: 100, KEY_FOV_BONUS: 0}
const STEP_MINIMUM: Dictionary[String, int] = {KEY_GAMMA: 70, KEY_SATURATION: 50, KEY_FOV_BONUS: 0}
const STEP_MAXIMUM: Dictionary[String, int] = {KEY_GAMMA: 130, KEY_SATURATION: 150, KEY_FOV_BONUS: 20}
const STEP_SIZES: Dictionary[String, int] = {KEY_GAMMA: 5, KEY_SATURATION: 5, KEY_FOV_BONUS: 1}

## The chase camera's height (CONTROLS_SPEC §1), as the spring arm's pitch in degrees; negative
## lifts the camera. The default is the angle the battle screen shipped with, so a player who never
## touches the camera keys sees exactly what they saw before. The two real limits live on
## `PlayerTank` — it owns the camera and clamps to them when it reads this back — and the range
## below is only a sanity fence, so a hand-edited or future file can never put the eye under the map
## (positive) or straight down the barrel (−90°).
const DEFAULT_CAMERA_PITCH_DEGREES: float = -24.673670300327323
const CAMERA_PITCH_SANE_MIN: float = -89.0
const CAMERA_PITCH_SANE_MAX: float = 0.0

var _config: ConfigFile = ConfigFile.new()


func _ready() -> void:
	reload_from_disk()


## Reads user://settings.cfg into memory, dropping the keys this build no longer knows: what
## _ready() does, and what a check that asks "would this survive a restart?" calls instead of
## starting a second process (tools/controls_check.gd).
func reload_from_disk() -> void:
	_config = ConfigFile.new()
	var err: Error = _config.load(SETTINGS_PATH)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("SettingsStore: could not read %s (error %d); using defaults." % [SETTINGS_PATH, err])
		_config = ConfigFile.new()
	_drop_removed_keys()
	if err == ERR_FILE_NOT_FOUND:
		# A first launch: the reference's default volume, persisted with the first setting the player saves.
		_config.set_value(SECTION_AUDIO, KEY_MASTER_VOLUME, DEFAULT_MASTER_VOLUME)
	_apply_master_volume(get_master_volume())
	# The first call (from _ready()) is also what creates the Weather bus: this autoload runs before
	# anything else builds a bus, so it gets the lowest index after Master (ensure_weather_bus()).
	_apply_weather_volume(get_weather_volume())


## Brings the [graphics] section of a settings.cfg an older build wrote up to date (upgrade_graphics_section()) and saves
## only if that changed something (so the common case does not touch the file at all).
func _drop_removed_keys() -> void:
	if upgrade_graphics_section(_config):
		_save()


## The three rules every load runs on [param config]'s [graphics], in their order: the old on/off switches become quality
## levels and the FPS slider's step an FPS mode (migrate_legacy_graphics_keys()), every stored value is put on the ON/OFF
## page's profile (normalise_graphics_profile()), and the keys of REMOVED_GRAPHICS_KEYS are erased
## (drop_removed_graphics_keys()). True when any of them changed the file (the caller saves). Static so a check can run
## the load on a file of its own instead of the player's.
static func upgrade_graphics_section(config: ConfigFile) -> bool:
	var migrated: bool = migrate_legacy_graphics_keys(config)
	var normalised: bool = normalise_graphics_profile(config)
	var dropped: bool = drop_removed_graphics_keys(config)
	return migrated or normalised or dropped


## The rule behind the migration, on any [param config]: every old on/off flag of LEGACY_QUALITY_KEYS
## whose quality key is not stored yet becomes the level that draws what that flag drew. Off stays Off
## (Low on the particles row, whose Low is the old "soft particles off"); on becomes the only quality
## the row had — except on the two rows the old Shaders switch had a say in:
##   * skybox on → Medium with Shaders off (the sky's cheaper march), High with Shaders on;
##   * soft particles on → Medium with Shaders off (the old smoke grenade's cheaper march), High with Shaders on.
## A missing Shaders flag counts as its old default, off. One old combination has no level that draws
## it exactly: soft particles off with Shaders on (hard edges, but the old smoke's fine march) becomes Low,
## whose smoke was the cheaper march — the player chose "cheap particles", and Low is that row's cheap
## level. The old keys are left for
## drop_removed_graphics_keys() to erase. Returns true when a level was written (the caller saves).
## Static so tools/display_check.gd can prove it on an in-memory ConfigFile.
static func migrate_legacy_graphics_keys(config: ConfigFile) -> bool:
	if not config.has_section(SECTION_GRAPHICS):
		return false
	var shaders_value: Variant = config.get_value(SECTION_GRAPHICS, LEGACY_SHADERS_KEY, false)
	var shaders_on: bool = typeof(shaders_value) == TYPE_BOOL and bool(shaders_value)
	var written: bool = false
	for legacy_key: String in LEGACY_QUALITY_KEYS:
		var quality_key: String = LEGACY_QUALITY_KEYS[legacy_key]
		if config.has_section_key(SECTION_GRAPHICS, quality_key) \
				or not config.has_section_key(SECTION_GRAPHICS, legacy_key):
			continue
		# has_section_key() first: get_value() takes a null default as "no default" and logs an error.
		var value: Variant = config.get_value(SECTION_GRAPHICS, legacy_key)
		if typeof(value) != TYPE_BOOL:
			continue
		var level: int = QUALITY_MINIMUM[quality_key]
		if bool(value):
			match quality_key:
				KEY_SKYBOX_QUALITY, KEY_PARTICLE_QUALITY:
					level = QUALITY_HIGH if shaders_on else QUALITY_MEDIUM
				# Dynamic shadows on lands on ON (the row's default, 2026-11-05), not on ON+: the row's top is the
				# heavier level, and the flag that old never chose it.
				KEY_SHADOW_QUALITY:
					level = QUALITY_DEFAULTS[KEY_SHADOW_QUALITY]
				_:
					level = QUALITY_HIGH
		# Never above what the row has now (soft particles on with Shaders on was High, which is On = Medium).
		level = mini(level, QUALITY_MAXIMUM[quality_key])
		config.set_value(SECTION_GRAPHICS, quality_key, QUALITY_NAMES[level])
		written = true
	# The FPS slider's step becomes an FPS mode: a player who had raised the cap above 60 keeps a game that
	# follows the monitor, everyone else the 60 they had.
	if config.has_section_key(SECTION_GRAPHICS, LEGACY_FPS_CAP_KEY) and not config.has_section_key(SECTION_GRAPHICS, KEY_FPS_MODE):
		var cap: Variant = config.get_value(SECTION_GRAPHICS, LEGACY_FPS_CAP_KEY)
		if typeof(cap) == TYPE_INT or typeof(cap) == TYPE_FLOAT:
			config.set_value(SECTION_GRAPHICS, KEY_FPS_MODE, "unlocked" if float(cap) > float(LEGACY_FPS_CAP_ADAPTIVE_MAX) else "adaptive")
			written = true
	return written


## The rule behind "THE ON/OFF PAGE" (header), on any [param config]: every stored [graphics] value the page has no
## box for becomes the value of the box it reads as (owner request of 2026-10-22).
##   * skybox, fog, lighting (PROFILE_QUALITY_KEYS): "off" stays off; any other stored value — a level, a
##     misspelling, a number — is the row's ON level, its default (QUALITY_DEFAULTS: medium, high, low). Shadows are
##     left to the row's own range (off / low / medium; a stored "high" reads as medium);
##   * Soft particles, an Off / On pair stored as "low" / "medium": "off" and "low" are Off, any other value On (what
##     get_quality() already read an older "high" or "ultra" as);
##   * the anti-aliasing mode: "off" stays off, anything else is "msaa" (RenderOptionText.AA_MODE_OFF / _MSAA, spelled
##     here because this script never reads RenderOptionText), with the sample count DEFAULT_MSAA_LEVEL (2×);
##   * anisotropic filtering: 0 stays 0, any other value is DEFAULT_TEXTURE_FILTERING (4);
##   * the display mode: "fullscreen" (exclusive, which no box sets) is "borderless", the Full screen box's;
##   * the rows the page lost: gamma, saturation and the field of view on their neutral defaults, the resolution
##     "native", the preset "custom". The render scale is left as stored (the 3D scaling drop-down is the page's).
## A key that is not stored is left out: what it reads as is the neutral value already. Run after
## migrate_legacy_graphics_keys(), whose levels it folds. Returns true when it wrote (the caller saves); a file it
## wrote once has nothing left for it. Static so a check can prove it on an in-memory ConfigFile.
static func normalise_graphics_profile(config: ConfigFile) -> bool:
	if not config.has_section(SECTION_GRAPHICS):
		return false
	var written: bool = false
	for quality_key: String in PROFILE_QUALITY_KEYS:
		var off: bool = _stored_text(config, quality_key) == QUALITY_NAMES[QUALITY_OFF]
		written = _normalise_key(config, quality_key, QUALITY_NAMES[QUALITY_OFF if off else QUALITY_DEFAULTS[quality_key]]) or written
	var particles_off: bool = _stored_text(config, KEY_PARTICLE_QUALITY) in [QUALITY_NAMES[QUALITY_OFF], QUALITY_NAMES[QUALITY_LOW]]
	written = _normalise_key(config, KEY_PARTICLE_QUALITY,
		QUALITY_NAMES[QUALITY_MINIMUM[KEY_PARTICLE_QUALITY] if particles_off else QUALITY_DEFAULTS[KEY_PARTICLE_QUALITY]]) or written
	written = _normalise_key(config, KEY_AA_MODE, "off" if _stored_text(config, KEY_AA_MODE) == "off" else "msaa") or written
	written = _normalise_key(config, KEY_MSAA_LEVEL, DEFAULT_MSAA_LEVEL) or written
	var samples: Variant = config.get_value(SECTION_GRAPHICS, KEY_TEXTURE_FILTERING, DEFAULT_TEXTURE_FILTERING)
	var no_samples: bool = (typeof(samples) == TYPE_INT or typeof(samples) == TYPE_FLOAT) and float(samples) == 0.0
	written = _normalise_key(config, KEY_TEXTURE_FILTERING, 0 if no_samples else DEFAULT_TEXTURE_FILTERING) or written
	if _stored_text(config, KEY_DISPLAY_MODE) == "fullscreen":
		written = _normalise_key(config, KEY_DISPLAY_MODE, "borderless") or written
	for step_key: String in STEP_DEFAULTS:
		written = _normalise_key(config, step_key, STEP_DEFAULTS[step_key]) or written
	written = _normalise_key(config, KEY_RESOLUTION, "native") or written
	written = _normalise_key(config, KEY_PRESET, "custom") or written
	return written


## Writes [param value] under [param key] of [param config]'s [graphics] when the key is stored with another value or
## another type; true when it wrote. A key that is not stored is not written.
static func _normalise_key(config: ConfigFile, key: String, value: Variant) -> bool:
	if not config.has_section_key(SECTION_GRAPHICS, key):
		return false
	var stored: Variant = config.get_value(SECTION_GRAPHICS, key)
	if typeof(stored) == typeof(value) and stored == value:
		return false
	config.set_value(SECTION_GRAPHICS, key, value)
	return true


## [param key]'s stored [graphics] text, trimmed and lower-cased; "" for a key that is not stored or holds no text.
static func _stored_text(config: ConfigFile, key: String) -> String:
	if not config.has_section_key(SECTION_GRAPHICS, key):
		return ""
	var value: Variant = config.get_value(SECTION_GRAPHICS, key)
	return String(value).strip_edges().to_lower() if typeof(value) == TYPE_STRING else ""


## The rule behind _drop_removed_keys(), on any [param config]: erases every REMOVED_GRAPHICS_KEYS
## entry from its [graphics] section and returns true when something was erased (the caller saves).
## Static so tools/display_check.gd can prove it on an in-memory ConfigFile without touching the
## player's own user://settings.cfg.
static func drop_removed_graphics_keys(config: ConfigFile) -> bool:
	if not config.has_section(SECTION_GRAPHICS):
		return false
	var dropped: bool = false
	for key: String in REMOVED_GRAPHICS_KEYS:
		if not config.has_section_key(SECTION_GRAPHICS, key):
			continue
		config.erase_section_key(SECTION_GRAPHICS, key)
		dropped = true
	return dropped


func get_locale() -> String:
	var value: Variant = _config.get_value(SECTION_GENERAL, KEY_LOCALE, DEFAULT_LOCALE)
	if typeof(value) != TYPE_STRING:
		return DEFAULT_LOCALE
	var locale: String = value
	if locale.strip_edges().is_empty():
		return DEFAULT_LOCALE
	return locale


func set_locale(locale: String) -> void:
	_config.set_value(SECTION_GENERAL, KEY_LOCALE, locale)
	_save()


func get_master_volume() -> float:
	var value: Variant = _config.get_value(SECTION_AUDIO, KEY_MASTER_VOLUME, LEGACY_MASTER_VOLUME)
	var value_type: int = typeof(value)
	if value_type != TYPE_FLOAT and value_type != TYPE_INT:
		return LEGACY_MASTER_VOLUME
	return clampf(float(value), 0.0, 1.0)


func set_master_volume(value: float) -> void:
	var clamped: float = clampf(value, 0.0, 1.0)
	_config.set_value(SECTION_AUDIO, KEY_MASTER_VOLUME, clamped)
	_apply_master_volume(clamped)
	_save()


## The audio bus only, without writing user://settings.cfg: what a control that changes continuously
## calls while the player is still moving it (the settings dialog's volume slider has step 0.01, so a
## single drag would otherwise be up to 100 full ConfigFile.save() calls on the main thread). The
## caller persists the value once the gesture is over, with set_master_volume().
func preview_master_volume(value: float) -> void:
	_apply_master_volume(clampf(value, 0.0, 1.0))


## The Weather sound slider's value, 0..1 linear (DEFAULT_WEATHER_VOLUME when missing or unusable) —
## the same reading rules as get_master_volume().
func get_weather_volume() -> float:
	var value: Variant = _config.get_value(SECTION_AUDIO, KEY_WEATHER_VOLUME, DEFAULT_WEATHER_VOLUME)
	var value_type: int = typeof(value)
	if value_type != TYPE_FLOAT and value_type != TYPE_INT:
		return DEFAULT_WEATHER_VOLUME
	return clampf(float(value), 0.0, 1.0)


func set_weather_volume(value: float) -> void:
	var clamped: float = clampf(value, 0.0, 1.0)
	_config.set_value(SECTION_AUDIO, KEY_WEATHER_VOLUME, clamped)
	_apply_weather_volume(clamped)
	_save()


## The Weather bus only, without writing user://settings.cfg — preview_master_volume()'s rule for
## the Weather sound slider while it is being dragged; set_weather_volume() persists at the end.
func preview_weather_volume(value: float) -> void:
	_apply_weather_volume(clampf(value, 0.0, 1.0))


## The index of WEATHER_BUS_NAME, adding it if it is missing; either way its send is (re)set to
## Master. Idempotent and by name, so it coexists with any other bus built in code (MapAmbience's two,
## BattleAudio's BattleVoices): nothing here assumes an index.
##
## THE ORDERING RULE: the Weather bus must have a LOWER index than every bus that sends into it.
## Godot mixes a bus whose send target has an equal or higher index straight into Master, while
## AudioServer.get_bus_send() still names the target — measured in Godot 4.7.2 on 2026-09-25: a bus
## at index 1 sending to a muted bus at index 2 still reached Master at −8.9 dB. This autoload is the
## first thing that builds a bus (reload_from_disk() from _ready()), so Weather sits at index 1, and a
## bus that sends into it is created later with a higher index; MapAmbience._build_buses() also calls
## this first and moves its layer bus behind Weather if it ever finds it in front, and
## tools/ambience_check.gd asserts the order.
func ensure_weather_bus() -> int:
	var index: int = AudioServer.get_bus_index(WEATHER_BUS_NAME)
	if index < 0:
		AudioServer.add_bus()
		index = AudioServer.bus_count - 1
		if index < 0:
			return -1
		AudioServer.set_bus_name(index, WEATHER_BUS_NAME)
	AudioServer.set_bus_send(index, MASTER_BUS_NAME)
	return index


# --- Graphics (GRAPHICS page of the settings dialog; applied by GraphicsSettings) -------------


## True in a 32-bit process — the "Windows Alpha x86_32" builds — where the platform defaults below
## apply and GraphicsSettings caps the shadow atlas. Static, so a tool can ask without the autoload.
static func is_x86_32() -> bool:
	return OS.has_feature(X86_32_FEATURE)


## The first-run level of quality option [param quality_key]: QUALITY_DEFAULTS' level, the same on every
## platform since 2026-10-22 (the 32-bit build's lower shadow level went with the ON/OFF page). QUALITY_HIGH,
## with a warning, for a key that is not a quality option. Every reader of a quality default goes through here.
static func default_quality(quality_key: String) -> int:
	if not QUALITY_DEFAULTS.has(quality_key):
		push_warning("SettingsStore: '%s' is not a quality option." % quality_key)
		return QUALITY_HIGH
	return QUALITY_DEFAULTS[quality_key]


## The first-run MSAA sample count on this platform: DEFAULT_MSAA_LEVEL (2), X86_32_MSAA_LEVEL (2) in a
## 32-bit process.
static func default_msaa_level() -> int:
	return X86_32_MSAA_LEVEL if is_x86_32() else DEFAULT_MSAA_LEVEL


## The first-run anisotropic sample count: DEFAULT_TEXTURE_FILTERING (4) on every platform since 2026-10-22 (the
## 32-bit build's own 4× is the profile's).
static func default_texture_filtering() -> int:
	return DEFAULT_TEXTURE_FILTERING


## The stored level of the quality option [param quality_key] (one of QUALITY_DEFAULTS' keys): one of
## the QUALITY_* levels, clamped into that option's QUALITY_MINIMUM .. QUALITY_MAXIMUM — so a level a row
## no longer has (shadows, fog or lighting stored as "ultra", particles as "high") reads as the nearest one
## it does have, and every array GraphicsSettings indexes by level stays in range. A missing, misspelt
## or non-text stored value — a hand-edited file — reads as the option's default on this platform
## (default_quality()).
func get_quality(quality_key: String) -> int:
	if not QUALITY_DEFAULTS.has(quality_key):
		push_warning("SettingsStore: '%s' is not a quality option." % quality_key)
		return QUALITY_HIGH
	var fallback: int = default_quality(quality_key)
	var value: Variant = _config.get_value(SECTION_GRAPHICS, quality_key, QUALITY_NAMES[fallback])
	if typeof(value) != TYPE_STRING:
		return fallback
	var level: int = QUALITY_NAMES.find(String(value).strip_edges().to_lower())
	if level < 0:
		return fallback
	return clampi(level, QUALITY_MINIMUM[quality_key], QUALITY_MAXIMUM[quality_key])


## Stores [param level] for [param quality_key] when the option has that level; anything else is
## refused with a warning and nothing is stored (the caller, GraphicsSettings, only passes valid ones).
func set_quality(quality_key: String, level: int) -> void:
	if not QUALITY_DEFAULTS.has(quality_key) or level < QUALITY_MINIMUM[quality_key] or level > QUALITY_MAXIMUM[quality_key]:
		push_warning("SettingsStore: level %d is not a level of '%s'; not stored." % [level, quality_key])
		return
	_config.set_value(SECTION_GRAPHICS, quality_key, QUALITY_NAMES[level])
	_save()


## The stored anisotropic filtering (0, 2, 4, 8 or 16 samples); anything else reads as this platform's
## default (default_texture_filtering()).
func get_texture_filtering() -> int:
	var fallback: int = default_texture_filtering()
	var value: Variant = _config.get_value(SECTION_GRAPHICS, KEY_TEXTURE_FILTERING, fallback)
	var value_type: int = typeof(value)
	if value_type != TYPE_INT and value_type != TYPE_FLOAT:
		return fallback
	var samples: int = int(value)
	if float(samples) != float(value) or not TEXTURE_FILTERING_LEVELS.has(samples):
		return fallback
	return samples


## Stores [param value] when it is one of TEXTURE_FILTERING_LEVELS; anything else is refused with a
## warning and nothing is stored.
func set_texture_filtering(value: int) -> void:
	if not TEXTURE_FILTERING_LEVELS.has(value):
		push_warning("SettingsStore: texture filtering %d is not one of %s; not stored." % [value, str(TEXTURE_FILTERING_LEVELS)])
		return
	_config.set_value(SECTION_GRAPHICS, KEY_TEXTURE_FILTERING, value)
	_save()


## A missing or malformed value keeps mipmapping enabled; only a stored bool overrides the default.
func get_mipmapping_enabled() -> bool:
	var value: Variant = _config.get_value(SECTION_GRAPHICS, KEY_MIPMAPPING, DEFAULT_MIPMAPPING)
	return bool(value) if typeof(value) == TYPE_BOOL else DEFAULT_MIPMAPPING


func set_mipmapping_enabled(enabled: bool) -> void:
	_config.set_value(SECTION_GRAPHICS, KEY_MIPMAPPING, enabled)
	_save()



## The stored 3D render scale in percent, one of RENDER_SCALE_LEVELS. A number between two steps or outside
## them — a hand-edited file — reads as the nearest step there is (75 as 80, 30 as 50, 250 as 100), the way a
## quality level a row no longer has reads as the nearest one it does have; a missing value and anything
## that is not a finite number read as DEFAULT_RENDER_SCALE.
func get_render_scale() -> int:
	var value: Variant = _config.get_value(SECTION_GRAPHICS, KEY_RENDER_SCALE, DEFAULT_RENDER_SCALE)
	var value_type: int = typeof(value)
	if (value_type != TYPE_INT and value_type != TYPE_FLOAT) or not is_finite(float(value)):
		return DEFAULT_RENDER_SCALE
	var nearest: int = RENDER_SCALE_LEVELS[0]
	for level: int in RENDER_SCALE_LEVELS:
		# <= so that a value half way between two steps reads as the sharper one.
		if absf(float(value) - float(level)) <= absf(float(value) - float(nearest)):
			nearest = level
	return nearest


## Stores [param value] when it is one of RENDER_SCALE_LEVELS; anything else is refused with a warning and
## nothing is stored.
func set_render_scale(value: int) -> void:
	if not RENDER_SCALE_LEVELS.has(value):
		push_warning("SettingsStore: render scale %d is not one of %s; not stored." % [value, str(RENDER_SCALE_LEVELS)])
		return
	_config.set_value(SECTION_GRAPHICS, KEY_RENDER_SCALE, value)
	_save()


## The values the stepped option [param step_key] (one of STEP_DEFAULTS' keys) may take, lowest first.
static func step_values(step_key: String) -> Array[int]:
	var values: Array[int] = []
	if STEP_DEFAULTS.has(step_key):
		values.assign(range(STEP_MINIMUM[step_key], STEP_MAXIMUM[step_key] + 1, STEP_SIZES[step_key]))
	return values


## The stored value of the stepped option [param step_key]: get_render_scale()'s reading rules on that option's
## range. A number between two steps or outside the range — a hand-edited file — reads as the nearest step there
## is (a gamma of 112 as 110, 60 as 70, 200 as 130), half way as the higher one; a missing value and anything
## that is not a finite number read as the option's default.
func get_step(step_key: String) -> int:
	if not STEP_DEFAULTS.has(step_key):
		push_warning("SettingsStore: '%s' is not a stepped option." % step_key)
		return 0
	var fallback: int = STEP_DEFAULTS[step_key]
	var value: Variant = _config.get_value(SECTION_GRAPHICS, step_key, fallback)
	var value_type: int = typeof(value)
	if (value_type != TYPE_INT and value_type != TYPE_FLOAT) or not is_finite(float(value)):
		return fallback
	var minimum: int = STEP_MINIMUM[step_key]
	var maximum: int = STEP_MAXIMUM[step_key]
	var step: int = STEP_SIZES[step_key]
	# Clamped first, so the division below never sees a number too large to round.
	var steps_up: int = floori((clampf(float(value), float(minimum), float(maximum)) - float(minimum)) / float(step) + 0.5)
	return mini(minimum + steps_up * step, maximum)


## Stores [param value] for [param step_key] when the option has that value; anything else is refused with a
## warning and nothing is stored.
func set_step(step_key: String, value: int) -> void:
	if not step_values(step_key).has(value):
		push_warning("SettingsStore: %d is not a value of '%s'; not stored." % [value, step_key])
		return
	_config.set_value(SECTION_GRAPHICS, step_key, value)
	_save()


## Samples per pixel (0, 2, 4 or 8); an unknown stored value falls back to this platform's default
## (default_msaa_level()).
func get_msaa_level() -> int:
	var fallback: int = default_msaa_level()
	var value: Variant = _config.get_value(SECTION_GRAPHICS, KEY_MSAA_LEVEL, fallback)
	var value_type: int = typeof(value)
	if value_type != TYPE_INT and value_type != TYPE_FLOAT:
		return fallback
	var level: int = int(value)
	if not MSAA_LEVELS.has(level):
		return fallback
	return level


## Stores [param value] when it is one of MSAA_LEVELS; anything else stores this platform's default.
func set_msaa_level(value: int) -> void:
	var level: int = value if MSAA_LEVELS.has(value) else default_msaa_level()
	_config.set_value(SECTION_GRAPHICS, KEY_MSAA_LEVEL, level)
	_save()


# --- Camera (CONTROLS_SPEC §1; written by PlayerTank, which owns the limits) -------------------


## The stored camera height in degrees. A missing, non-numeric or out-of-range entry — a file from
## an older build, or one a player edited — reads as the default instead of failing.
func get_camera_pitch_degrees() -> float:
	var value: Variant = _config.get_value(SECTION_CAMERA, KEY_CAMERA_PITCH, DEFAULT_CAMERA_PITCH_DEGREES)
	var value_type: int = typeof(value)
	if value_type != TYPE_FLOAT and value_type != TYPE_INT:
		return DEFAULT_CAMERA_PITCH_DEGREES
	return clampf(float(value), CAMERA_PITCH_SANE_MIN, CAMERA_PITCH_SANE_MAX)


## Persists the camera height. The caller (PlayerTank) has already clamped it to the camera's own
## limits; this only keeps the file inside the sane range.
func set_camera_pitch_degrees(value: float) -> void:
	_config.set_value(SECTION_CAMERA, KEY_CAMERA_PITCH, clampf(value, CAMERA_PITCH_SANE_MIN, CAMERA_PITCH_SANE_MAX))
	_save()


# --- Controls (CONTROLS_SPEC §2; written by InputBindings, which owns the table) ---------------


## True when [param action_id] has a usable binding in the file. A key an older build wrote with
## another type (an Array, a number) counts as absent, so InputBindings falls back to the default
## for it instead of reading it as "deliberately unbound".
func has_binding(action_id: String) -> bool:
	if not _config.has_section_key(SECTION_CONTROLS, action_id):
		return false
	return typeof(_config.get_value(SECTION_CONTROLS, action_id, null)) == TYPE_STRING


## The encoded binding of [param action_id] ("" when there is none). The encoding is
## InputBindings'; this script only stores the string.
func get_binding(action_id: String) -> String:
	var value: Variant = _config.get_value(SECTION_CONTROLS, action_id, "")
	if typeof(value) != TYPE_STRING:
		return ""
	return value


func set_binding(action_id: String, encoded: String) -> void:
	_config.set_value(SECTION_CONTROLS, action_id, encoded)
	_save()


## Forgets every stored binding, so the table falls back to its defaults (Reset to defaults).
func clear_bindings() -> void:
	if not _config.has_section(SECTION_CONTROLS):
		return
	_config.erase_section(SECTION_CONTROLS)
	_save()


## Erases the [controls] keys that are not in [param known_action_ids] — a binding an older build
## wrote for an action this one no longer has. Same rule as REMOVED_GRAPHICS_KEYS above: the file is
## only rewritten when there was something to drop.
func prune_bindings(known_action_ids: PackedStringArray) -> void:
	if not _config.has_section(SECTION_CONTROLS):
		return
	var dropped: bool = false
	for key: String in _config.get_section_keys(SECTION_CONTROLS):
		if known_action_ids.has(key):
			continue
		_config.erase_section_key(SECTION_CONTROLS, key)
		dropped = true
	if dropped:
		_save()


# --- Mouse (CONTROLS_SPEC §3; written by InputBindings, which owns the defaults) ----------------


## The stored on/off mouse option [param key] (KEY_MOUSE_CONTROL, KEY_MOUSE_Y_INVERSE or
## KEY_MOUSE_Y_INVERSE_SHAFT_AIM). Anything but a stored bool — missing, "true", 1 — reads as
## [param fallback], the caller's default.
func get_mouse_flag(key: String, fallback: bool) -> bool:
	var value: Variant = _config.get_value(SECTION_MOUSE, key, fallback)
	if typeof(value) != TYPE_BOOL:
		return fallback
	return bool(value)


func set_mouse_flag(key: String, value: bool) -> void:
	_config.set_value(SECTION_MOUSE, key, value)
	_save()


## The stored on/off driving option [param key] ([constant KEY_INVERSE_BACK_DRIVING]); anything but a stored bool reads
## as [param fallback], the caller's default (InputBindings owns it).
func get_driving_flag(key: String, fallback: bool) -> bool:
	var value: Variant = _config.get_value(SECTION_DRIVING, key, fallback)
	if typeof(value) != TYPE_BOOL:
		return fallback
	return bool(value)


func set_driving_flag(key: String, value: bool) -> void:
	_config.set_value(SECTION_DRIVING, key, value)
	_save()


## Whether the floating damage numbers are drawn (docs/BATTLE_HUD_SPEC.md §7.3): [constant DEFAULT_SHOW_DAMAGE] when none is
## stored, and for anything but a stored bool. BattleDamageIndicators reads it on every number, so a change applies at once.
func get_show_damage() -> bool:
	var value: Variant = _config.get_value(SECTION_GAME, KEY_SHOW_DAMAGE, DEFAULT_SHOW_DAMAGE)
	if typeof(value) != TYPE_BOOL:
		return DEFAULT_SHOW_DAMAGE
	return bool(value)


func set_show_damage(enabled: bool) -> void:
	_config.set_value(SECTION_GAME, KEY_SHOW_DAMAGE, enabled)
	_save()


## The stored mouse look sensitivity, a whole number between [param minimum] and [param maximum]. A
## number outside them is clamped; a fractional one is cut toward zero first, as the reference's
## `setMouseSensitivity(value:int)` truncates its slider's continuous value (ControlSettingsTab.as:85);
## anything that is not a number reads as [param fallback].
func get_mouse_sensitivity(fallback: int, minimum: int, maximum: int) -> int:
	var value: Variant = _config.get_value(SECTION_MOUSE, KEY_MOUSE_SENSITIVITY, fallback)
	var value_type: int = typeof(value)
	if value_type != TYPE_INT and value_type != TYPE_FLOAT:
		return fallback
	return clampi(int(value), minimum, maximum)


func set_mouse_sensitivity(value: int) -> void:
	_config.set_value(SECTION_MOUSE, KEY_MOUSE_SENSITIVITY, value)
	_save()


# --- Audio -------------------------------------------------------------------------------------


func _apply_master_volume(linear_volume: float) -> void:
	var bus_index: int = AudioServer.get_bus_index(MASTER_BUS_NAME)
	if bus_index < 0:
		push_warning("SettingsStore: audio bus '%s' not found." % MASTER_BUS_NAME)
		return
	var muted: bool = linear_volume <= 0.0
	AudioServer.set_bus_mute(bus_index, muted)
	AudioServer.set_bus_volume_db(bus_index, linear_to_db(maxf(linear_volume, MIN_AUDIBLE_LINEAR)))


## _apply_master_volume()'s rule on the Weather bus (muted at 0, otherwise linear → dB), building the
## bus first if it is not there yet.
func _apply_weather_volume(linear_volume: float) -> void:
	var bus_index: int = ensure_weather_bus()
	if bus_index < 0:
		push_warning("SettingsStore: audio bus '%s' could not be created." % WEATHER_BUS_NAME)
		return
	AudioServer.set_bus_mute(bus_index, linear_volume <= 0.0)
	AudioServer.set_bus_volume_db(bus_index, linear_to_db(maxf(linear_volume, MIN_AUDIBLE_LINEAR)))


func _save() -> void:
	var err: Error = _config.save(SETTINGS_PATH)
	if err != OK:
		push_error("SettingsStore: failed to save %s (error %d)." % [SETTINGS_PATH, err])


func get_graphics_extra(key: String, fallback: String) -> String:
	var value: Variant = _config.get_value(SECTION_GRAPHICS, key, fallback)
	return value if value is String else fallback

func set_graphics_extra(key: String, value: String) -> void:
	_config.set_value(SECTION_GRAPHICS, key, value)
	_save()
