// The FAKE half of a bonus crate's glow (BonusGlowQuad; RenderConstants "THE BONUS CRATES' GLOW IS TWO LAYERS"): a patch
// of light on the floor under the crate, drawn additive and unshaded, so it costs no lighting, no light budget and no
// per-mesh light slot, and is the same on every approach. The real light the pool gives the crates nearest the tank sits
// on top of it.
//
// The profile is the one an omni light of the crate's own numbers (BonusAssets: range 5 m, attenuation 1.0, centre
// 0.75 m above the floor) leaves on a flat floor, evaluated here instead of sampled from a texture: Godot's
// omni attenuation (1 - (d/range)^4)^2 / d^attenuation times the floor's cosine h / d, where d is the distance to the
// light and h its height. Divided by its value under the light, so `glow` alone sets how strong it is. (A texture
// would need a sampler and a mip chain for what is one smooth function of the distance.)
//
// One shared material draws every crate's glow: the tint and the strength are an INSTANCE uniform, so crates do not
// copy a material, and a fading glow (breathing, dissolve, pickup) writes one vec4.
shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light add, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#else
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

// rgb = the glow's LINEAR colour times its energy; a = its strength, 0..1 (0 draws nothing). Written per crate by
// BonusGlowQuad.set_glow(); no source_color hint, so neither renderer converts it.
instance uniform vec4 glow = vec4(0.0);
// What the quad's edge is, in metres from its centre: the light's range. The quad is built 2 x reach wide.
instance uniform float reach_m = 5.0;
// The light's height over the floor, metres: the crate's centre (BonusCrate.HALF_SIZE).
uniform float height_m = 0.75;
// Godot's omni_attenuation of the crate's light (the default).
uniform float attenuation = 1.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p) * reach_m;
	float dd = r * r + height_m * height_m;
	float q = dd / (reach_m * reach_m);
	float window = max(1.0 - q * q, 0.0);
	window *= window;
	float cosine = height_m / sqrt(dd);
	// Godot divides by d^attenuation; the floor's cosine is h / d; both are 1 at r = 0 (d = h), which is what normalises it.
	float shape = window * cosine * pow(height_m / sqrt(dd), attenuation);
	ALBEDO = glow.rgb;
	ALPHA = clamp(shape * glow.a, 0.0, 1.0);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
