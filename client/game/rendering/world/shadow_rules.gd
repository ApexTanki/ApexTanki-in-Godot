class_name ShadowRules
extends RefCounted
## ShadowRules — the map's sun as the Shadows and Lighting rows want it: the directional shadow atlas
## and its filter (global, RenderingServer-wide), and per sun its cascades, reach, bias and penumbra,
## whether it casts a shadow at all and whether it lights at all. Static: there is nothing to remember
## between calls but the sun's own authored reach, which is kept on the light (SHADOW_DISTANCE_META).
## The tables are RenderConstants'; GraphicsSettings.apply_all() and .apply_to_environment() are the
## callers.
##
## shadows — Off / ON / ON+ (stored off / low / medium; default ON, 2026-11-05: Alternativa3D's one-volume shadow, see
## RenderConstants "THE SUN'S SHADOW IS ONE FIXED VOLUME")
##   Off    — DirectionalLight3D.shadow_enabled = false. The sun still lights and speculars the scene;
##            only the cast shadows disappear.
##   ON, ON+ — shadow_enabled = true with that level's row of SHADOW_ATLAS_SIZES (the directional shadow atlas, the
##            one map), SHADOW_SPLIT_MODES (orthogonal: one volume, no cascades, over the light's own
##            directional_shadow_max_distance cut to SHADOW_MAX_DISTANCES) and SHADOW_FILTERS (the PCF-like soft edge).
##            The bias is a constant plus a normal offset in texels of the map (Alternativa's biasMultiplier), and the
##            sun has no penumbra of its own: the filter alone softens the edge. Every level keeps the map's own sun and
##            its authored shadow opacity.
##
## lighting, the sun's part (the effect lights' part is in GraphicsSettings)
##   Off    — the DirectionalLight3D is hidden (no per-pixel sun, no specular, no shadow pass);
##            EnvironmentRules.apply_ambient_energy() raises the ambient so the map stays readable.
##   Low … High — the sun lights, with more of its specular at each level (apply_to_sun()).
##
## LIGHTS ON THE GPU, the sun's part (2026-10-05; the owner's "all graphics optimized for light usage in
## GPU", moderate cuts; an owner-directed ASSUMPTION, picked to keep the picture and take work off the GPU):
##   * The sun's shadow reaches SHADOW_MAX_DISTANCES[level] metres (never past what the scene authored) in one
##     volume, and it does not draw weapon effects or particles into its shadow map.
##
## x86_32: the directional shadow atlas is capped at SHADOW_ATLAS_CAP in a 32-bit process (atlas_size());
## see RenderBackend "RENDERER AND x86_32".


## True while the directional shadow atlas is capped at SHADOW_ATLAS_CAP: in a 32-bit process
## (SettingsStore.is_x86_32()).
static func atlas_capped() -> bool:
	return SettingsStore.is_x86_32()


## The directional shadow atlas, in texels a side, that shadow level [param level] draws on THIS
## machine: SHADOW_ATLAS_SIZES[level], cut to SHADOW_ATLAS_CAP while atlas_capped(). This is
## what apply_quality() writes — RenderingServer has no getter for the atlas, so a check reads
## the size back from here, through GraphicsSettings.shadow_atlas_size() (tools/display_check.gd,
## tools/gfx_bench.gd).
static func atlas_size(level: int) -> int:
	var atlas: int = RenderConstants.SHADOW_ATLAS_SIZES[clampi(level, 0, RenderConstants.SHADOW_ATLAS_SIZES.size() - 1)]
	return mini(atlas, RenderConstants.SHADOW_ATLAS_CAP) if atlas_capped() else atlas


## Global (RenderingServer-wide) shadow quality: the directional atlas and filter of shadow level
## [param level]. Re-applied with every change so a scene or tool that overrode them is put back. The
## atlas is atlas_size(): the level's row, capped at SHADOW_ATLAS_CAP in a 32-bit process.
static func apply_quality(level: int) -> void:
	RenderingServer.directional_shadow_atlas_set_size(atlas_size(level), RenderConstants.SHADOW_ATLAS_16_BITS)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderConstants.SHADOW_FILTERS[level])


## The map's sun for the levels of [param options]: hidden while lighting is Off, without a shadow while
## shadows are Off, tuned for the shadow level (apply_tuning()) and with the Lighting level's share of
## its specular. [param sun] may be null.
static func apply_to_sun(sun: DirectionalLight3D, options: RenderOptions) -> void:
	# A SKY_ONLY DirectionalLight3D is not a scene light at all: DynamicSky adds one (its SkySun)
	# purely so the sky shader has a LIGHT0_* to read, and it lights, shadows and speculars
	# nothing. The Lighting row must not hide it — that would turn the sky black on a switch
	# documented as affecting the map — and the shadow block below has nothing to tune on it, so
	# it is left alone entirely.
	if sun != null and sun.sky_mode != DirectionalLight3D.SKY_MODE_SKY_ONLY:
		sun.visible = options.dynamic_lighting_enabled()
		sun.shadow_enabled = options.dynamic_shadows_enabled()
		apply_tuning(sun, options.shadow_level())
		sun.light_specular = [0.0, 0.15, 0.4, 0.75][options.lighting_level()]


## Per-light volume, reach and bias for shadow level [param level]. The reach is the scene's own
## directional_shadow_max_distance (200 m in battle.tscn, remembered the first time, so a lower level can
## be raised again) cut to SHADOW_MAX_DISTANCES[level]: an art decision that is also what the shadow pass
## pays for. What the shadow map draws is cut too (SHADOW_CASTER_MASK).
static func apply_tuning(sun: DirectionalLight3D, level: int) -> void:
	if not sun.has_meta(RenderConstants.SHADOW_DISTANCE_META):
		sun.set_meta(RenderConstants.SHADOW_DISTANCE_META, sun.directional_shadow_max_distance)
	sun.directional_shadow_max_distance = minf(float(sun.get_meta(RenderConstants.SHADOW_DISTANCE_META)), RenderConstants.SHADOW_MAX_DISTANCES[level])
	sun.directional_shadow_mode = RenderConstants.SHADOW_SPLIT_MODES[level]
	sun.directional_shadow_fade_start = RenderConstants.DIRECTIONAL_SHADOW_FADE_START
	sun.directional_shadow_pancake_size = RenderConstants.DIRECTIONAL_SHADOW_PANCAKE_SIZE
	sun.shadow_bias = RenderConstants.SHADOW_BIAS
	sun.shadow_normal_bias = RenderConstants.SHADOW_NORMAL_BIAS_COMPATIBILITY if RenderBackend.is_compatibility() \
		else RenderConstants.SHADOW_NORMAL_BIAS
	sun.shadow_blur = RenderConstants.SHADOW_BLUR
	sun.light_angular_distance = 0.0
	sun.shadow_caster_mask = RenderConstants.SHADOW_CASTER_MASK
