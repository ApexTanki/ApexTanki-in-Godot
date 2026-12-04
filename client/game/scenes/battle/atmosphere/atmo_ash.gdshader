// An ash flake (AtmosphereAsh): a camera-facing quad that shows one of 16 irregular burnt-scrap silhouettes from
// `ash_flakes.png` (alpha is the shape, RGB a mid-grey shading), rolled by the process shader's roll and FLIPPED over by a
// per-flake tumble so a flake narrows to a sliver and widens again as it turns — the thing that makes ash read as
// paper-thin scraps and not as confetti discs.
//
// Unlit and tinted: `tint` is the ash's colour (light grey over the Halloween map, dark charcoal over the snow) and
// `brightness` the moonlight it sits in. A small `ember_share` of the flakes are smouldering instead: a dull orange that
// breathes. COLOR.a is the lifetime fade from the process shader; CUSTOM = (roll, age, frame, size seed).
shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light mix, reproduced on the encoded frame, and OpenGL's depth convention
// (rendering/gl/gl_blend.gdshaderinc, gl_depth.gdshaderinc).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled;
#else
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"
#include "res://rendering/gl/gl_depth.gdshaderinc"

uniform sampler2D flakes : filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

uniform vec3 tint : source_color = vec3(0.62, 0.60, 0.58);
uniform float opacity = 0.85;
uniform float brightness = 0.7;
uniform vec3 ember_color : source_color = vec3(1.0, 0.42, 0.10);
uniform float ember_share = 0.03;
uniform float soft_fade = 0.9;
uniform float near_fade_start = 0.5;
uniform float near_fade_range = 1.2;
uniform float far_fade_start = 90.0;
uniform float far_fade_range = 70.0;

varying vec4 v_custom;
varying float v_alpha;
varying vec3 v_rgb;
varying float v_flip;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_alpha = COLOR.a;
	v_rgb = COLOR.rgb;
	float roll = INSTANCE_CUSTOM.x;
	// The tumble: the width follows |cos|, never quite closing.
	float flip = cos(TIME * (1.4 + INSTANCE_CUSTOM.w * 2.4) + INSTANCE_CUSTOM.x * 3.0);
	v_flip = flip;
	mat4 facing = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	facing = facing * mat4(vec4(cos(roll), -sin(roll), 0.0, 0.0), vec4(sin(roll), cos(roll), 0.0, 0.0),
		vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * facing;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
		vec4(length(MODEL_MATRIX[0].xyz) * mix(0.18, 1.0, abs(flip)), 0.0, 0.0, 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	float frame = clamp(floor(v_custom.z), 0.0, 15.0);
	vec2 cell = vec2(mod(frame, 4.0), floor(frame / 4.0));
	vec2 uv = UV;
	if (v_flip < 0.0) {
		uv.x = 1.0 - uv.x;
	}
	vec4 texel = texture(flakes, (uv + cell) * 0.25);
	float seed = fract(v_custom.w * 37.17 + v_custom.z * 0.113);
	bool smouldering = seed < ember_share;

	vec3 ash = tint;
	vec3 ember = ember_color;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ash = gl_exact_decode(ash);
	ember = gl_exact_decode(ember);
#endif
	vec3 colour = ash * texel.rgb * mix(0.7, 1.2, fract(seed * 13.7)) * brightness;
	// A turning flake catches the light on one face: the face-on side is brighter.
	colour *= 0.75 + 0.25 * abs(v_flip);
	if (smouldering) {
		colour = ember * (0.45 + 0.35 * sin(TIME * 3.0 + seed * 200.0)) ;
	}

	if (v_rgb.g < 0.5) {
		colour = vec3(1.0, 0.05, 0.05);
	}

	float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
	behind.xyz /= behind.w;
	// Reversed-Z: raw depth 0 is the far plane (the sky), where the reconstruction below is a huge, noisy number — nothing
	// is behind the sheet there, so no fade. (OpenGL's far plane is 1: ARENA_DEPTH_IS_FAR.)
	float soft = ARENA_DEPTH_IS_FAR(depth_raw) ? 1.0 : clamp(1.0 - smoothstep(behind.z + soft_fade, behind.z, VERTEX.z), 0.0, 1.0);
	float distance_to_eye = -VERTEX.z;
	float near = clamp((distance_to_eye - near_fade_start) / near_fade_range, 0.0, 1.0);
	float far = 1.0 - clamp((distance_to_eye - far_fade_start) / far_fade_range, 0.0, 1.0);

	ALBEDO = colour;
	ALPHA = texel.a * opacity * v_alpha * soft * near * far;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_mix(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
