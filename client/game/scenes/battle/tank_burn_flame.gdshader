// The embers of a burning tank (TankBurnEffect): additive, unlit, the sprite's own colour multiplied by
// the particle's colour over life, which is HDR (above 1) so a young ember reaches a yellow-white core
// under the battle's ACES tone mapper even with glow held off (GraphicsSettings). The file keeps its
// name from when it also drew the flames (removed at the owner's request, 2026-09-24).
shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light add, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#else
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
#endif

#include "res://scenes/battle/tank_burn_particle.gdshaderinc"
#include "res://rendering/gl/gl_blend.gdshaderinc"

// The whole effect's strength, 0..1 (the fire's level); the particle count follows it too.
uniform float intensity = 1.0;

void fragment() {
	vec4 texel = texture(sprite_texture, UV);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	texel.rgb = gl_exact_decode(texel.rgb);
#endif
	ALBEDO = texel.rgb * COLOR.rgb * intensity;
	ALPHA = texel.a * COLOR.a * burn_particle_depth_fade(SCREEN_UV, VERTEX.z, INV_PROJECTION_MATRIX);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
