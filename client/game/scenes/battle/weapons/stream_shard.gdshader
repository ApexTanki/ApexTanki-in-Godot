shader_type spatial;
// A shard of ice thrown by freeze's stream: a small faceted bipyramid, real geometry tumbling in 3D (the particle system
// rotates it on all three axes). Facets come from the screen-space derivative of the surface, so each one is flat and
// catches its own glint as it turns; the rim goes pale like ice seen edge-on. Premultiplied alpha so it holds up over a
// bright sky, unlike an additive glint.
render_mode unshaded, cull_back, depth_draw_never, blend_premul_alpha, fog_disabled;
// OpenGL 3.3 Core only: Vulkan's linear-light premultiplied blend on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
#include "res://rendering/gl/gl_blend.gdshaderinc"

varying float v_age;
varying float v_seed;

void vertex() {
	v_age = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	v_seed = fract(sin(float(INSTANCE_ID) * 12.9898) * 43758.5453);
}

void fragment() {
	vec3 facet = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	float to_eye = clamp(abs(dot(facet, normalize(VIEW))), 0.0, 1.0);
	float sheen = pow(abs(dot(facet, normalize(vec3(0.35, 0.80, 0.50)))), 6.0);
	float twinkle = pow(max(sin(TIME * 21.0 + v_seed * 90.0 + float(FRONT_FACING) * 0.0), 0.0), 8.0);
	vec3 ice = mix(vec3(0.20, 0.58, 0.95), vec3(0.90, 0.98, 1.00), pow(1.0 - to_eye, 1.5) * 0.7 + sheen * 0.6);
	ice += vec3(0.8, 1.0, 1.0) * (sheen * 0.8 + twinkle * 0.9);
	float alpha = COLOR.a * 0.92;
	ALBEDO = ice * alpha;
	ALPHA = alpha;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_premul(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
