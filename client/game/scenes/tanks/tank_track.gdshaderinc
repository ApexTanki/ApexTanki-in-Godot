// The body of tank_track.gdshader -- its uniforms, vertex() and fragment() -- shared with tank_track_phantom.gdshader,
// which compiles the same tracks alpha blended under TANK_PHANTOM (the spawn phantom, TankParts.alpha_shader_for; a dead
// tank's treads wear the hull's dead paint instead, PlayerTank._wreck_material_for). What the track material is and
// where it comes from: the header of tank_track.gdshader.

// The vulcan's burn (`burn_amount`, per instance): see the file.
#include "res://scenes/tanks/tank_burn.gdshaderinc"
#include "res://rendering/world_texture_sampling.gdshaderinc"
// The colour transform and the sRGB decode the paint uses (tank_skin.gdshaderinc).
#include "res://scenes/tanks/tank_skin.gdshaderinc"
// The per-tank colour transform and supply highlight. The tracks are hull faces in RSC (TankSkin.as:107, :316: the
// hull mesh's colorTransform covers them), so they take the hull's tint.
#include "res://scenes/tanks/tank_instance.gdshaderinc"
// OpenGL 3.3 Core only: the encoded ALBEDO / EMISSION and the sun's own pass (see the file; nothing on Vulkan), and for
// the alpha-blended _phantom variant Vulkan's linear-light blend (GL_LIT_BLEND_MIX).
#ifdef TANK_PHANTOM
#define GL_LIT_BLEND_MIX
#endif
#include "res://rendering/gl/gl_lit.gdshaderinc"

#ifdef TANK_PHANTOM
// The spawn phantom (the "newcome" state, docs/BATTLE_LIFECYCLE.md "Respawn"), 2026-10-14: the same body blended at
// this alpha, compiled only by the `_phantom` variant (TankParts.phantom_material_for). It is here and not in
// GeometryInstance3D.transparency because the Mobile renderer, the project's only one, ignores that property: the
// phantom was drawn opaque and looked exactly like an active tank.
uniform float phantom_alpha : hint_range(0.0, 1.0) = 0.5;
#endif

// RSC's treads are `new TrackMaterial(hull.details)` (AS/obfuscation/zosehicat/Now.as `hidysyv`;
// AS/alternativa/tanks/materials/TrackMaterial.as, an opaque TextureMaterial): the details texture alone, no lightmap
// and no colormap.
uniform sampler2D details_texture : filter_linear_mipmap_anisotropic, repeat_enable;
// UV units travelled; += metres_moved * Part.track_uv_per_metre, per track instance.
instance uniform float track_scroll = 0.0;
// The burn's heat on the tracks (see tank_burn.gdshaderinc): cooler than the hull, and the same rear zone as its
// hull, which TankParts.make_track_material() writes from the hull's own box (weight halved).
uniform float burn_bias : hint_range(0.0, 1.0) = 0.15;
uniform vec4 burn_zone = vec4(1.1, 2.2, 0.5, 3.2);

// The details are read RAW (no source_color), as the Flash original drew its stored 8-bit values, and decoded once
// for ALBEDO. docs/TANK_MODELS.md §2.

void vertex() {
	burn_local = VERTEX;
	burn_normal = NORMAL;
}

void fragment() {
	vec3 tread = sample_world_texture(details_texture, vec2(UV.x + track_scroll, UV.y)).rgb;
	// RSC's temperature on the tread, before the lighting (tank_instance.gdshaderinc).
	tread = tank_color_transform(tread, temperature_multiplier, temperature_offset);
	vec3 base = tank_srgb_to_linear(tread);
	ALBEDO = base;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	// The vulcan's own burn.
	if (burn_amount > 0.0) {
		vec3 env = vec3(TIME, 1.0 - smoothstep(20.0, 50.0, length(VERTEX)), burn_seed);
		// The tracks are the coolest part: a little soot, a few embers at the very rear.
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
