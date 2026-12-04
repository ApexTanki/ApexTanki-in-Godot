// Heat shimmer above the burning forest (AtmosphereFire): a camera-facing quad over each blaze that re-reads the
// frame behind it a few pixels off, moved by two scrolling channels of the flame noise. It adds no colour of its own —
// the air just wobbles. Restrained on purpose: the strength is a fraction of a percent of the screen, and the whole
// effect fades with distance, so it reads as heat rising off the crowns and never as a lens smear. It is the only
// effect of the atmosphere that samples the screen, so it is a High-particles-only layer.
shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light mix, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#else
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

global uniform vec4 atmosphere_wind;

uniform sampler2D screen_texture : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D flame_noise : filter_linear_mipmap, repeat_enable;
uniform float strength = 0.010;
uniform float near_fade_start = 6.0;
uniform float near_fade_range = 10.0;
uniform float far_fade_start = 55.0;
uniform float far_fade_range = 55.0;

varying vec4 v_custom;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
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
	// An oval of rising air that is strongest in the middle and gone at the rim.
	float mask = 1.0 - smoothstep(0.25, 1.0, length(vec2(p.x * 0.9, p.y * 0.75)));
	float seed = v_custom.x;
	vec2 base = vec2(UV.x * 1.3 + seed * 5.0, UV.y * 1.1);
	float n1 = texture(flame_noise, base - vec2(0.0, TIME * 0.45)).r - 0.5;
	float n2 = texture(flame_noise, base * 1.7 + vec2(0.37, -TIME * 0.62)).g - 0.5;
	float distance_to_eye = -VERTEX.z;
	float near = clamp((distance_to_eye - near_fade_start) / near_fade_range, 0.0, 1.0);
	float far = 1.0 - clamp((distance_to_eye - far_fade_start) / far_fade_range, 0.0, 1.0);
	float amount = mask * near * far * (1.0 + atmosphere_wind.w * 0.5);
	vec2 offset = vec2(n1, n2) * strength * amount;
	ALBEDO = texture(screen_texture, clamp(SCREEN_UV + offset, vec2(0.001), vec2(0.999))).rgb;
	ALPHA = clamp(amount * 1.6, 0.0, 1.0);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// The screen copy holds encoded values here: the light Vulkan's copy holds is their decode.
	vec4 gl_out = gl_vulkan_mix(gl_exact_decode(ALBEDO), ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
