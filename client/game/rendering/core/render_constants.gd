class_name RenderConstants
extends RefCounted
## RenderConstants — every number, name and table the render core applies, in one place and with no
## logic: the refresh-rate poll, the metas an Environment's owner leaves for the Skybox and Fog rows,
## the per-level shadow, fog and light tables, the resolutions of the Resolution row, the tone-mapping chain and the
## visual layers. A per-level table is indexed with a SettingsStore.QUALITY_* value (Off, Low, Medium, High).
##
## WHO READS IT. The rules that apply the options — FramePacing (rendering/display/), EnvironmentRules,
## ShadowRules and ViewportRules (rendering/world/) — and the effect-light budget that still lives in
## the GraphicsSettings autoload. Everything outside rendering/ keeps reading these through
## GraphicsSettings, which re-exports each one under the same name (GraphicsSettings.WEAPON_VISUAL_LAYER,
## .EFFECT_LIGHT_BUDGETS, …): that autoload is the public surface, this file is where the values live.
##
## None of the quality levels comes from the reference client — its GRAPHICS tab is eleven checkboxes
## (GraphicSettingsTab.as:57-81) — so every number below that is not a measurement is an owner-directed
## ASSUMPTION and says so.

# --- FPS mode and the monitor's refresh rate ----------------------------------------------------
## How often, in seconds, the refresh rate of the monitor the window is on is re-read — the owner's
## "the game checks systematically how many Hz the screen has" (2026-09-23).
## **assumption**: no source names an interval. One second is short enough that the Unlocked FPS mode's
## cap follows a window dragged to another monitor or a changed display mode before the player can
## open the settings to look, and a single DisplayServer query per second costs nothing measurable.
const REFRESH_POLL_SECONDS: float = 1.0
## What FramePacing.refresh_rate() returns while the refresh rate is not known: under --headless (no screen at
## all) or when the driver does not report one. The Unlocked FPS mode then holds FramePacing.UNKNOWN_REFRESH_FPS.
const REFRESH_RATE_UNKNOWN: float = -1.0

# --- Skybox off ------------------------------------------------------------------------------
## A space map's aurora background (SpaceSky) is a canvas drawn behind the 3D world through
## Environment.BG_CANVAS, not a Sky. SpaceSky tags its Environment with this meta, set to the
## CanvasLayer id the aurora draws on, so EnvironmentRules.apply_skybox() keeps background_mode = BG_CANVAS
## (with that layer as background_canvas_max_layer) instead of BG_SKY while the Skybox option is on —
## which is what carries the aurora through the map's first frame and every mid-battle GRAPHICS
## change. With the option off the background still becomes the plain colour, exactly as for a
## cube-face map, and SpaceSky hides its own ColorRect to match. Absent on every non-space map.
const SPACE_SKY_CANVAS_META: StringName = &"space_sky_canvas_layer"
## WHICH AMBIENT SOURCE the Environment's owner chose, as an Environment.AMBIENT_SOURCE_* value.
## MapEnvironment.apply_skybox() writes it; EnvironmentRules.apply_skybox() restores THAT rather than assuming
## that a map with a Sky is lit by it.
##
## It exists because the skies this game has are lit differently. A SPACE map's cube faces are
## its ambient source and always have been (AMBIENT_SOURCE_SKY, the configuration docs/MAP_LOADER.md's
## daylight calibration was measured with). Every other map's skybox is a BACKGROUND and a reflection,
## and the map stays lit by its own shadowColor (AMBIENT_SOURCE_COLOR) — so that giving 163
## individually calibrated maps a sky does not silently re-light them. Without this meta, the Skybox row's "on" branch would switch every one of them to the sky on
## its next pass. Absent on an Environment MapEnvironment has not written, which keeps the old
## behaviour for anything else that carries a Sky.
const SKY_AMBIENT_SOURCE_META: StringName = &"sky_ambient_source"
## Set (to true) on an Environment that carries a Sky and is still not a map world: the garage's hangar, whose
## sky is a background picture and whose tone mapping, ambient and effects were calibrated as they are. Such an
## Environment is left alone by every pass of EnvironmentRules, exactly as one with no Sky at all is.
const LEAVE_ALONE_META: StringName = &"graphics_leave_alone"
## WHETHER THE MAP ASKED FOR FOG, as a bool. MapEnvironment.apply() writes it together with fog_enabled
## (fogAlpha > 0, or a theme look that forces fog); EnvironmentRules.apply_fog() reads THAT instead of guessing from the
## flag it overwrites itself. Without it the guess rested on fog_density still being what it last saw —
## and WinterBlizzard rewrites fog_density every frame of a winter night, so a Fog row set to Off there
## could never give the map its fog back. Absent on an Environment MapEnvironment has not written (the
## garage's), where the density memo of EnvironmentRules.apply_fog() stays the rule.
const FOG_AUTHORED_META: StringName = &"fog_authored"
## The plain sky is the map's fog colour darkened by this much (a sky is never brighter than the
## haze in front of it).
const SKY_OFF_DARKEN: float = 0.15
## …but never darker than this HSV value, so "skybox off" can never produce a black screen.
const SKY_OFF_MIN_VALUE: float = 0.09
## Used when the Environment carries no usable fog colour at all (a dull overcast blue-grey).
const SKY_OFF_FALLBACK_COLOR: Color = Color(0.26, 0.31, 0.38, 1.0)

# --- Shadow quality, per level (index = SettingsStore.QUALITY_*) ---------------------------------
## THE SUN'S SHADOW IS ONE FIXED VOLUME, as Alternativa3D's DirectionalLightShadow draws it (owner request of 2026-11-05,
## the engine source in Alternativa3D-master): the scene is rendered once from the light into one depth map, a pixel
## further from the light than the map says is in shadow, and only the one directional light casts a shadow (no effect
## light does, GraphicsSettings.register_effect_light()). Three levels, shown as Off / ON / ON+ on the GRAPHICS page and
## stored as the QUALITY_* names off / low / medium (the row's top is Medium, SettingsStore.QUALITY_MAXIMUM): the map's
## size (Alternativa's mapSize, a power of two up to 2048), the filtering (its pcfOffset: a soft edge from sampling the
## neighbouring texels) and the reach of the volume (its width / height / farBoundPosition) are what the levels change.
##
## The directional shadow atlas, 32-bit depth, per shadow level (Off, ON, ON+). Off keeps ON's atlas (the sun's shadow
## is simply switched off; the atlas is global and costs nothing while no light uses it). With one volume the whole
## atlas is the one map: ON 1024² over 80 m (~7.8 cm per texel), ON+ 2048² over 100 m (~4.9 cm).
## **assumption** (owner-directed levels; the numbers are not the original's).
const SHADOW_ATLAS_SIZES: Array[int] = [1024, 1024, 2048]
const SHADOW_ATLAS_16_BITS: bool = false
## The largest directional shadow atlas drawn in a 32-bit process, whatever the level's row says
## (ShadowRules.atlas_size()). **assumption** (owner's decision for the 32-bit build, 2026-09-26: "shadow atlas
## <= 4096"; no reference number). With no level above 2048² it changes nothing, and is kept because the tools
## still read GraphicsSettings.shadow_atlas_size().
const SHADOW_ATLAS_CAP: int = 4096
## One volume per shadow level: DirectionalLight3D's orthogonal mode, a single split with no cascades, like
## Alternativa3D's one DirectionalLightShadow box. (Four cascades were drawn from 2026-10-25 on, after two had shown the
## "blades", the self-shadowing stripes that came from each cascade getting half of the square atlas, 2:1 texels: one
## split owns the whole square atlas, 1:1, so there is nothing for the normal bias to be short of. The caster pass is
## drawn once instead of four times, which is the point for a weak GPU.)
const SHADOW_SPLIT_MODES: Array[int] = [
	DirectionalLight3D.SHADOW_ORTHOGONAL, DirectionalLight3D.SHADOW_ORTHOGONAL, DirectionalLight3D.SHADOW_ORTHOGONAL]
## The soft-shadow filter per shadow level, Alternativa's pcfOffset: a filtered edge from sampling the neighbouring
## texels of the map (both ON levels filter, the sharper-looking hard edge of a pcfOffset of 0 is not offered).
## ON uses SOFT_LOW, ON+ SOFT_MEDIUM. NOT SOFT_HIGH, MEASURED: on the RTX 3070 this project is measured on (Godot
## 4.7.2, Vulkan 1.4, NVIDIA driver), SOFT_HIGH together with Skybox Ultra's full-resolution cloud march lost the
## Vulkan device ("Couldn't wait for Vulkan fence (VkResult error -4)", then a crash) within 2 800 frames, three runs
## out of three at 1080p and at 1440p — while either one alone, and the pair with SOFT_MEDIUM, ran 2 800 frames
## clean. A level a player can pick must not be able to take the game down.
const SHADOW_FILTERS: Array[int] = [
	RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW,
	RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM]
## How far the sun's shadow reaches per shadow level, metres (Alternativa's volume width / farBoundPosition): the scene's
## own directional_shadow_max_distance (200 m in battle.tscn) is the ceiling, so a smaller scene (the garage's 55 m) is
## never pushed out. **assumption**: the volume is what the one map's texels are spread over, so a longer reach needs
## the bigger map: ON 1024² over 80 m, ON+ 2048² over 100 m.
const SHADOW_MAX_DISTANCES: Array[float] = [80.0, 80.0, 100.0]
## What a light's shadow map leaves out (Light3D.shadow_caster_mask): weapon effects (flashes, beams, tracers,
## smoke sprites) cast no shadow. They live on WEAPON_VISUAL_LAYER, and every emitter also casts none
## (GraphicsSettings.apply_to_particles()). The sun and every effect light use it.
const SHADOW_CASTER_MASK: int = 0xFFFFF & ~WEAPON_VISUAL_LAYER
## Meta that remembers the sun's authored directional_shadow_max_distance (see ShadowRules.apply_tuning()).
const SHADOW_DISTANCE_META: StringName = &"graphics_shadow_distance"
## Shadows fade out over the last 15 % of the shadow distance instead of popping away.
const DIRECTIONAL_SHADOW_FADE_START: float = 0.85
## Godot's default 20 m; keeps the depth range tight enough that the bias stays small.
const DIRECTIONAL_SHADOW_PANCAKE_SIZE: float = 20.0
## Constant depth offset. Godot's default (0.1) is meant for much coarser shadow maps and
## detaches small props from their own shadow ("peter-panning") at the cascade sizes above;
## 0.03 removes acne on the ground tiles while keeping contact shadows attached.
const SHADOW_BIAS: float = 0.03
## Normal-offset bias, in shadow-map texels (so it scales with each cascade): what actually
## removes self-shadowing acne on the large flat surfaces these maps are built from. 1.8 since 2026-10-25: at 1.2
## the four-cascade layouts still left a fine moire grain on smooth ground (asphalt), MEASURED gone at 1.8 with the
## tank's own contact shadow still attached.
const SHADOW_NORMAL_BIAS: float = 1.8
## The same on OpenGL 3.3 Core (rendering/gl/README.md "Shadows"): its fixed PCF kernel turns the self-shadowing that
## Vulkan's rotated kernel leaves as a fine grain into stripes across flat ground at 1.2, and the constant bias changes
## nothing there (0.03 to 0.3, measured). 2.5 texels clears them and keeps contact shadows attached.
const SHADOW_NORMAL_BIAS_COMPATIBILITY: float = 2.5
const SHADOW_BLUR: float = 1.0

# --- Fog, per level (index = SettingsStore.QUALITY_*) ----------------------------------------------
## Everything here is applied on top of what the map authored, only on an Environment with a sky (the
## garage's backdrop never gains any of it), and taken back exactly when the level changes
## (EnvironmentRules' _fog_feature_bases). HIGH IS THE MAP'S OWN FOG, untouched: MapEnvironment's depth fog from fogAlpha
## / fogColor, calibrated against the original (docs/MAP_LOADER.md) — the default, and what the Fog
## switch drew before it had levels.
## **assumption** (owner-directed levels, none of this is in the original; picked from A/B renders on
## day, night and winter maps, docs/GRAPHICS_SPEC.md §3). The depth fog costs nothing measurable at any
## setting, so the levels are what the fog LOOKS like, not what it costs:
##   * FOG_REACH_SCALES — the fog's begin and end distances (fog_depth_begin / fog_depth_end) times
##     this: Low 1.6 and Medium 1.25 push the haze back, so it is thinner at every distance ("light
##     fog"); High keeps the map's own. Never nearer than the map's own, so no level shows
##     less than Off does or hides more than the original did.
## (The Ultra level, whose haze glowed towards the sun and took the sky's colour in the distance, was
## removed on 2026-10-05.)
## fog_sky_affect is NOT one of them: the sky sits at infinite depth, so any sky affect tints the whole
## sky evenly rather than the horizon — measured at 0.25 it lifted the entire sky by ~10 sRGB levels.
const FOG_REACH_SCALES: Array[float] = [1.0, 1.6, 1.25, 1.0]

# --- Soft particles / flat ambient -------------------------------------------------------------
## Distance over which a particle fades out as it approaches solid geometry.
const SOFT_PARTICLE_FADE_METERS: float = 0.6
## Ambient energy multiplier while lighting is Off: the sun contributed roughly a third
## of the lit brightness in these maps, so the ambient is raised by half to compensate.
const NO_SUN_AMBIENT_SCALE: float = 1.5

# --- Effect lights ---------------------------------------------------------------------------------
## How many shot lights (WeaponLight — muzzle flashes, explosions, beams) may light at the same time per
## Lighting level, the newest winning (index = SettingsStore.QUALITY_*; Off and Low light none).
## **assumption** (owner-directed levels, cut on 2026-10-05 from 4 / 12 / 20 to lighten the GPU, which pays
## for every light that overlaps a pixel): four at Medium covers a duel with both tanks firing and their hits;
## eight at High covers a crowded fight without the tail of old flashes. (Ultra, which had twelve and gave
## the newest two a shadow, was removed the same day.)
const EFFECT_LIGHT_BUDGETS: Array[int] = [0, 0, 4, 8]
## THE BONUS CRATES' GLOW IS TWO LAYERS (2026-11-06; owner: "near a crate the light sometimes does not load, sometimes it
## appears with no touch, sometimes only at the touch"). It used to be one OmniLight3D per crate, budgeted by
## BONUS_LIGHT_BUDGETS [0, 8, 12, 16] with the NEWEST lights winning, recomputed whenever any light registered or left the
## tree: tools/bonus_light_check.gd measured a crate released 120 m away darkening the glowing crate beside the tank, the
## nearest crate dark for every frame the tank stood by it, and a pickup creating a brand-new full-energy light
## (BonusLightFade) at the touch; tools/bonus_light_gpu_check.gd measured the Mobile renderer pairing a mesh with at most 8
## omni lights, an ARBITRARY 8 of them, so a ground mesh under more glows than that leaves some dark whatever the budget
## says. Now:
##   1. every crate carries a FAKE GLOW (BonusGlowQuad): an additive, unshaded quad on the floor under it, no lighting, no
##      budget, always the same;
##   2. a small FIXED POOL of real OmniLight3D nodes (BonusLightPool), made once when the battle starts and never made,
##      freed, hidden or re-masked again, lights the crates that matter most (nearest the local tank) — and only the tanks and
##      the crates (BONUS_LIGHT_CULL_MASK), never the floor or the props: the floor's glow is the fake glow of 1. alone.
## The pool's size per Lighting level (index = SettingsStore.QUALITY_*): none at Off (no real light of any kind), then 2 / 3 / 4.
## **assumption** (owner-directed: "for example 3-4"; Low, the default and the weakest GPUs', gets the fewest): the Mobile renderer
## lights a mesh with 8 omni lights at most, and these share the ground and the tank with the shot lights
## (EFFECT_LIGHT_BUDGETS) and the tank fires, so the pool is kept well under half of that.
const BONUS_LIGHT_POOL_SIZES: Array[int] = [0, 2, 3, 4]
## Whether the fake glow shows per Lighting level. Off draws none: the original's "Dynamic lighting" off switched every light of
## a bonus crate off with the rest (DayGameMode.as:91-104), and a glow on the floor is that light.
const BONUS_GLOW_LEVELS: Array[bool] = [false, true, true, true]
## That the GPU tuning of an effect light has been done (GraphicsSettings._tune_effect_light()).
const EFFECT_LIGHT_TUNED_META: StringName = &"graphics_effect_light_tuned"
## An effect light fades out of the renderer by itself with distance (Light3D.distance_fade_*), with no script
## per frame: fully lit up to FADE_BEGIN, gone at FADE_BEGIN + FADE_LENGTH.
## **assumption**: a muzzle or explosion light reaches 5-10 m.
## The bonus crates' lights are exempt (2026-10-15): a crate's glow is what shows a pick-up from afar, it reaches only
## 5 m wherever the camera is, and a crate that did not glow beyond 80 m was the same defect as the one that did not
## glow beyond the nearest few.
const EFFECT_LIGHT_FADE_BEGIN_M: float = 80.0
const EFFECT_LIGHT_FADE_LENGTH_M: float = 30.0
## Metas an effect light carries once registered: the cull mask its owner gave it (restored when the
## level lets it light again) and whether it is a shot light (budgeted from Medium up).
const EFFECT_LIGHT_MASK_META: StringName = &"graphics_effect_light_mask"
const EFFECT_LIGHT_SHOT_META: StringName = &"graphics_effect_light_shot"
## Set once the light's tree signals are connected, so registering it again does not connect twice.
const EFFECT_LIGHT_HOOKED_META: StringName = &"graphics_effect_light_hooked"

# --- The resolution, the 3D scale and gamma (docs/GRAPHICS_SPEC.md §3.13) --------------------------
## The resolutions the Resolution row offers besides "native", ascending by pixel count — the order the row lists
## them in (so 1280 x 1024 comes after 1440 x 900, and 3840 x 2160 after 5120 x 1440). A row's list is the entries
## the screen the window is on holds, width and height both (RenderOptionText.resolution_values()).
## The table is the owner's ("all the official resolutions", 2026-10-13): the common 4:3, 5:4, 16:10, 16:9, 21:9
## and 32:9 panel sizes from 1024 x 768 to 8K.
const STANDARD_RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1280, 800), Vector2i(1360, 768), Vector2i(1366, 768),
	Vector2i(1440, 900), Vector2i(1280, 1024), Vector2i(1536, 864), Vector2i(1600, 900), Vector2i(1680, 1050),
	Vector2i(1920, 1080), Vector2i(1920, 1200), Vector2i(2560, 1080), Vector2i(2560, 1440), Vector2i(2560, 1600),
	Vector2i(3440, 1440), Vector2i(3840, 1600), Vector2i(5120, 1440), Vector2i(3840, 2160), Vector2i(5120, 2880),
	Vector2i(7680, 4320)]
## The least the root viewport's scaling_3d_scale may be, whatever the render scale asks for
## (RenderOptions.root_3d_scale()): a quarter of the viewport's lines, the bottom of the engine's own range for
## the property. **assumption**: the owner's request names no floor; below it the picture is no longer readable.
const MIN_3D_SCALE: float = 0.25
## Texels of the gamma ramp (EnvironmentRules.gamma_ramp()): one per level of an 8-bit display value, so the
## curve is exact at each of them and the linear filter only has to bridge a 255th.
const GAMMA_RAMP_WIDTH: int = 256
## Set on an Environment whose adjustment stage EnvironmentRules.apply_adjustments() switched on for gamma or
## saturation: a Dictionary with the brightness, contrast, saturation and colour-correction table its owner had
## there (put back when both rows return to 100) and what the rule wrote. A meta, so that a deep copy of the
## Environment carries it too. Absent on every Environment while gamma and saturation are 100.
const ADJUSTMENT_BASE_META: StringName = &"graphics_adjustment_base"
## Set (to the gamma, in percent) on a ramp texture EnvironmentRules.gamma_ramp() built, so a copy of one is
## still known for what it is.
const GAMMA_RAMP_META: StringName = &"graphics_gamma_ramp"

# --- Tone mapping (docs/GRAPHICS_SPEC.md §2) ----------------------------------------------------
## LINEAR, exposure 1: the frame has no tone curve, because the original had none. Alternativa wrote
## texel × light straight to the screen and clipped at white, and MapEnvironment's light rule ("THE LIGHT RULE"
## there) reproduces that product in linear light — which only reaches the screen unchanged when nothing bends it
## afterwards. Owner decision of 2026-10-10 ("I want the same look" as a picture of the original): the ACES frame
## this replaced (exposure 1.2, fitted against a still older Filmic chain) crushed the shadows 30-50 % below the
## original's and pushed the saturation up, which is what the picture did not have.
## This is the one place the frame's tone mapper is decided, for the battle screen and both tools/map_preview.gd
## modes alike: GraphicsSettings.apply_to_environment() runs after MapEnvironment.apply() wrote the map's own
## values, so it has the last word. Anything that has to undo the curve (the cube-face sky shader, the effects'
## exact composite) reads these three numbers — GraphicsSettings' tonemap_mode(), tonemap_exposure(),
## tonemap_white() — and hard-codes no curve of its own; under Linear the inverse is the colour itself.
const TONEMAP_MODE: int = Environment.TONE_MAPPER_LINEAR
const TONEMAP_EXPOSURE: float = 1.0
## Not read by the Linear curve; pinned with the other two because the sky shader is handed all three.
const TONEMAP_WHITE: float = 1.0

# --- Visual layers ---------------------------------------------------------------------------------
## The visual layer the player's own tank draws on (PlayerTank puts every one of its
## VisualInstance3Ds there).
const PLAYER_TANK_VISUAL_LAYER: int = 1 << 1
## The visual layer a bonus crate and its parachute draw on (BonusBox puts every one of its
## VisualInstance3Ds there). Separate from the tank's because drop-zone decals exclude both.
const BONUS_VISUAL_LAYER: int = 1 << 2
## The visual layer every weapon effect draws on — muzzle flashes, explosions, tracers, beams and
## the lights that go with them (WeaponField stamps it over everything it builds). Its own layer
## because a drop zone's ground icon would otherwise be painted onto the flash standing over it
## (docs/WEAPONS_SPEC.md §2).
const WEAPON_VISUAL_LAYER: int = 1 << 3
## What a drop zone's ground icon may be painted on: the map, and nothing that stands on it
## (docs/DROP_ZONES_SPEC.md §2).
##
## A Decal projects onto every surface inside its box on every layer of its cull mask, and the box
## has to reach above the floor to survive a slope or a kerb — so with the default mask (all twenty
## layers) the icon is painted straight onto the side of any tank parked on the zone, and onto the
## crate standing in the middle of it. Excluding the two layers those live on leaves the projection
## exactly where it belongs and costs nothing.
const DROP_ZONE_DECAL_CULL_MASK: int = 0xFFFFF & ~(PLAYER_TANK_VISUAL_LAYER | BONUS_VISUAL_LAYER | WEAPON_VISUAL_LAYER)
## What the bonus pool's real lights (BonusLightPool) light: the tanks (the player's and every remote one) and the crates with
## their cords and parachutes, nothing else (2026-11-07, owner: "restrict layers"). The floor is covered by each crate's fake
## patch, which is the same for every crate, so the ground and the props never need a pool light, and they are what a light
## costs the most on: on the Mobile renderer a light is evaluated for every pixel of every mesh paired with it, and the ground
## meshes are the biggest ones in view. Cost: a wall or a prop beside a crate no longer takes the crate's colour.
const BONUS_LIGHT_CULL_MASK: int = PLAYER_TANK_VISUAL_LAYER | BONUS_VISUAL_LAYER
