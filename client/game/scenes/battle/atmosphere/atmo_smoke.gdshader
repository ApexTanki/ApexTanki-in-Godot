// The smoke of the burning forest (AtmosphereFire, role 2 of atmo_fire_process.gdshader): soft billboards from
// `smoke_puffs.png` (16 billowy puffs; alpha is the shape, RGB a baked top-left shading), alpha-blended.
//
// The colour is built from three things, because a smoke plume at night is lit by two lights and by neither of them
// evenly: the soot itself (dark), the moon and the sky on its upper side (a cool tint pulled by the baked shading),
// and the fire below it, which tints a young puff orange and dies out with height. COLOR = (glow 0..1 from the fire,
// height 0..1 up the plume, _, alpha envelope), written by the process shader; CUSTOM.x is the billboard's roll.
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

uniform sampler2D puffs : filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

uniform vec3 soot_color : source_color = vec3(0.09, 0.085, 0.10);
// What the moon and the sky put on the upper side of a puff, display-referred.
uniform vec3 sky_tint : source_color = vec3(0.15, 0.15, 0.23);
uniform vec3 fire_tint : source_color = vec3(1.0, 0.50, 0.18);
uniform float fire_glow = 0.75;
// Soft particles, and the near fade that keeps a puff from filling the lens.
uniform float soft_fade = 3.0;
uniform float near_fade_start = 5.0;
uniform float near_fade_range = 14.0;

varying vec4 v_color;
varying vec4 v_custom;

void vertex() {
	v_color = COLOR;
	v_custom = INSTANCE_CUSTOM;
	float roll = INSTANCE_CUSTOM.x;
	mat4 facing = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	facing = facing * mat4(vec4(cos(roll), -sin(roll), 0.0, 0.0), vec4(sin(roll), cos(roll), 0.0, 0.0),
		vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * facing;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
		vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	float frame = clamp(floor(v_custom.z), 0.0, 15.0);
	vec2 cell = vec2(mod(frame, 4.0), floor(frame / 4.0));
	vec4 puff = texture(puffs, (UV + cell) * 0.25);
	float shading = puff.r;

	vec3 soot = soot_color;
	vec3 sky = sky_tint;
	vec3 fire = fire_tint;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	soot = gl_exact_decode(soot);
	sky = gl_exact_decode(sky);
	fire = gl_exact_decode(fire);
#endif
	vec3 colour = soot + sky * shading;
	colour += fire * v_color.r * fire_glow * (0.35 + 0.65 * shading);

	float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
	behind.xyz /= behind.w;
	// Reversed-Z: raw depth 0 is the far plane (the sky), where the reconstruction below is a huge, noisy number — nothing
	// is behind the sheet there, so no fade. (OpenGL's far plane is 1: ARENA_DEPTH_IS_FAR.)
	float soft = ARENA_DEPTH_IS_FAR(depth_raw) ? 1.0 : clamp(1.0 - smoothstep(behind.z + soft_fade, behind.z, VERTEX.z), 0.0, 1.0);
	float distance_to_eye = -VERTEX.z;
	float near = clamp((distance_to_eye - near_fade_start) / near_fade_range, 0.0, 1.0);

	// The quad's own rim fades out too, so no puff has a straight or round outline however the atlas cell ends.
	float rim = 1.0 - smoothstep(0.40, 1.0, length(UV * 2.0 - 1.0));
	ALBEDO = colour;
	ALPHA = pow(puff.a, 1.5) * rim * v_color.a * soft * near;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_mix(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
