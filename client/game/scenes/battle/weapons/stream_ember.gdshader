shader_type spatial;
// A flying ember of firebird's stream: a tiny capsule of real geometry, stretched along its own velocity by the particle
// system (TRANSFORM_ALIGN_Y_TO_VELOCITY), glowing white-yellow when it leaves the flame and cooling to red as it dies.
// Additive and unshaded: order-independent, a handful of triangles each.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light add, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, cull_disabled, depth_draw_never, blend_premul_alpha, fog_disabled;
#else
render_mode unshaded, cull_disabled, depth_draw_never, blend_add, fog_disabled;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

varying float v_age;
varying float v_seed;

void vertex() {
	v_age = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	v_seed = fract(sin(float(INSTANCE_ID) * 12.9898) * 43758.5453);
}

void fragment() {
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	vec3 hot = mix(vec3(1.00, 0.92, 0.55), vec3(1.00, 0.38, 0.05), smoothstep(0.0, 0.45, v_age));
	hot = mix(hot, vec3(0.65, 0.07, 0.01), smoothstep(0.45, 1.0, v_age));
	float flicker = 0.75 + 0.25 * sin(TIME * 38.0 + v_seed * 60.0);
	ALBEDO = hot * (3.4 - 2.6 * v_age) * flicker * (0.35 + 0.65 * facing);
	ALPHA = COLOR.a;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
