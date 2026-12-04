// The smoke of a burning tank (TankBurnEffect): alpha-blended and LIT, so it is dark against the sky by
// day, stays dark at night instead of glowing grey, and catches the fire's own flickering light. The
// sprite gives only the puff's SHAPE (its alpha); the colour is the particle's colour over life (fresh
// soot, then older, greyer smoke), pulled toward light-grey steam while the tank is only warm.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert_wrap, specular_disabled, shadows_disabled;

#include "res://scenes/battle/tank_burn_particle.gdshaderinc"
// OpenGL 3.3 Core only: the encoded output and the sun's own pass (nothing on Vulkan), with lambert_wrap's diffuse.
#define GL_LIT_LAMBERT_WRAP
#include "res://rendering/gl/gl_lit.gdshaderinc"

// 0 = light grey steam (a tank that is only warming), 1 = black soot (a tank that is on fire).
uniform float soot = 1.0;
// The steam's colour, linear.
uniform vec3 steam_colour = vec3(0.30, 0.30, 0.30);
// How dense the puffs are; the sheet's own alpha is scaled by this before the colour ramp's alpha.
uniform float density = 1.0;

void fragment() {
	vec4 texel = texture(sprite_texture, UV);
	ALBEDO = mix(steam_colour, COLOR.rgb, clamp(soot, 0.0, 1.0));
	ALPHA = clamp(texel.a * density, 0.0, 1.0) * COLOR.a
		* burn_particle_depth_fade(SCREEN_UV, VERTEX.z, INV_PROJECTION_MATRIX);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// The colours above are linear values (rendering/gl/gl_lit.gdshaderinc).
	GL_LIT_FRAGMENT(vec3(0.0));
	ALBEDO = gl_from_linear(ALBEDO);
#endif
}
