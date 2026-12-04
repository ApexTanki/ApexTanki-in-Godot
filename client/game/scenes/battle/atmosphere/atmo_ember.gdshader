// The embers of the burning forest (AtmosphereFire, role 1 of atmo_fire_process.gdshader): small round sparks, fully
// camera-facing, additive and unlit, orange-white while young and dark red as they cool. COLOR = (age, twinkle, _,
// alpha envelope), written by the process shader.
shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light add, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#else
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

uniform vec3 young_color : source_color = vec3(1.0, 0.78, 0.36);
uniform vec3 old_color : source_color = vec3(0.85, 0.20, 0.03);
uniform float intensity = 1.35;
uniform float near_fade_start = 0.6;
uniform float near_fade_range = 1.5;
uniform float far_fade_start = 90.0;
uniform float far_fade_range = 60.0;

varying vec4 v_color;

void vertex() {
	v_color = COLOR;
	mat4 facing = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = VIEW_MATRIX * facing;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
		vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float d = length(p);
	// A hot point with a small soft halo and a faint cross glint, so a distant ember still reads as a spark.
	float core = pow(clamp(1.0 - d, 0.0, 1.0), 2.2);
	float glint = max(0.0, 1.0 - abs(p.x) * 7.0) * max(0.0, 1.0 - abs(p.y) * 1.2) * 0.22
		+ max(0.0, 1.0 - abs(p.y) * 7.0) * max(0.0, 1.0 - abs(p.x) * 1.2) * 0.22;
	float shape = clamp(core + glint * (1.0 - d), 0.0, 1.0);
	vec3 young = young_color;
	vec3 old = old_color;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	young = gl_exact_decode(young);
	old = gl_exact_decode(old);
#endif
	vec3 colour = mix(young, old, clamp(v_color.r * 1.15, 0.0, 1.0));
	float distance_to_eye = -VERTEX.z;
	float near = clamp((distance_to_eye - near_fade_start) / near_fade_range, 0.0, 1.0);
	float far = 1.0 - clamp((distance_to_eye - far_fade_start) / far_fade_range, 0.0, 1.0);
	ALBEDO = colour * intensity * v_color.g;
	ALPHA = shape * v_color.a * near * far;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
