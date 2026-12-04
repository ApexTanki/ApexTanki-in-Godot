// The body of tank_paint.gdshader -- its uniforms, vertex() and fragment() -- shared with tank_paint_phantom.gdshader,
// which compiles the same paint alpha blended under TANK_PHANTOM (the spawn phantom and the corpse's fade,
// TankParts.alpha_shader_for). What the paint is and where it comes from: the header of tank_paint.gdshader.

// The vulcan's burn (`burn_amount`, per instance): see the file.
#include "res://scenes/tanks/tank_burn.gdshaderinc"
#include "res://rendering/world_texture_sampling.gdshaderinc"
// RSC's paint composition (PaintFragmentShader.as:22-42): see the file.
#include "res://scenes/tanks/tank_skin.gdshaderinc"
// The per-tank colour transform (RSC TankSkin's temperature) and supply highlight: see the file.
#include "res://scenes/tanks/tank_instance.gdshaderinc"
// OpenGL 3.3 Core only: the encoded ALBEDO / EMISSION and the sun's own pass (see the file; nothing on Vulkan), and for
// the alpha-blended _phantom variant Vulkan's linear-light blend (GL_LIT_BLEND_MIX).
#ifdef TANK_PHANTOM
#define GL_LIT_BLEND_MIX
#endif
#include "res://rendering/gl/gl_lit.gdshaderinc"

#ifdef TANK_PHANTOM
// The spawn phantom (the "newcome" state, docs/BATTLE_LIFECYCLE.md "Respawn"), 2026-10-14: the same body blended at
// this alpha, compiled only by the `_phantom` variant (TankParts.phantom_material_for); the corpse's fade writes its own
// alpha here (PlayerTank._advance_corpse_fade, RSC Nava.as:54-63). It is here and not in
// GeometryInstance3D.transparency because the Mobile renderer, the project's only one, ignores that property: the
// phantom was drawn opaque and looked exactly like an active tank.
uniform float phantom_alpha : hint_range(0.0, 1.0) = 0.5;
#endif

// This part's heat, per MATERIAL (TankParts caches one per hull / turret, so every tank that wears it shares
// these): how hot it gets, and its hot zone as (z where it starts, z where it is complete, weight, noise cells
// per metre). Defaults are the hull's -- rear deck; TankParts.make_paint_material() may override them for a turret.
uniform float burn_bias : hint_range(0.0, 1.0) = 0.42;
uniform vec4 burn_zone = vec4(1.1, 2.2, 1.0, 3.2);

uniform sampler2D details_texture : filter_linear_mipmap_anisotropic;
uniform sampler2D lightmap_texture : filter_linear_mipmap_anisotropic;
uniform sampler2D colormap_texture : filter_linear_mipmap_anisotropic, repeat_enable;
// details size / colormap size; 1x1 colormaps (the paint-colour fallback) do not care.
uniform vec2 colormap_uv_scale = vec2(1.0, 1.0);

// The three maps are read RAW (no source_color) and composited in gamma space, as the Flash original blended its
// stored 8-bit values (tank_skin.gdshaderinc), then decoded once for ALBEDO. docs/TANK_MODELS.md §2.

// A varying can only be assigned here, not in a helper of the include.
void vertex() {
	burn_local = VERTEX;
	burn_normal = NORMAL;
}

void fragment() {
	vec3 paint = tank_paint_rgb(sample_world_texture(colormap_texture, UV * colormap_uv_scale).rgb, sample_world_texture(lightmap_texture, UV).rgb);
	vec4 detail = sample_world_texture(details_texture, UV);
	vec3 skin = mix(paint, detail.rgb, detail.a);
	// RSC's temperature (a firebird's heat, a freeze's cold) on the skin, before the lighting (tank_instance.gdshaderinc).
	skin = tank_color_transform(skin, temperature_multiplier, temperature_offset);
	vec3 base = tank_srgb_to_linear(skin);
	ALBEDO = base;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	// The vulcan's own burn. Gated: a tank that is not burning pays one branch.
	if (burn_amount > 0.0) {
		vec3 env = vec3(TIME, 1.0 - smoothstep(20.0, 50.0, length(VERTEX)), burn_seed);
		vec4 m = burn_masks(burn_local, burn_normal, burn_amount, env, burn_bias, burn_zone);
		ALBEDO = burn_albedo(base, burn_amount, m);
		EMISSION = burn_emission(burn_amount, m);
	}
	// The supply highlight (tank_instance.gdshaderinc): nothing while its envelope is 0.
	EMISSION += tank_highlight(highlight_color, highlight_phase, NORMAL, VIEW);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// OpenGL decodes what it is given (rendering/gl/gl_lit.gdshaderinc): hand it the linear colours above encoded.
#ifdef TANK_PHANTOM
	ALPHA = phantom_alpha;
	GL_LIT_BLEND_FRAGMENT(ALBEDO, 0.0);
#else
	GL_LIT_FRAGMENT(EMISSION);
	ALBEDO = gl_from_linear(ALBEDO);
	EMISSION = gl_from_linear(EMISSION);
#endif
#endif
#ifdef TANK_PHANTOM
	// Last: the whole tank, tint and burn included, at the phantom's alpha (an alpha-blended pass).
	ALPHA = phantom_alpha;
#endif
}
