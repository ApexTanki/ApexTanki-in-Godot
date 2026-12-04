// The flame tongues of the burning forest (AtmosphereFire, role 0 of atmo_fire_process.gdshader): upright sprites
// from `flame_tongues.png` (16 tongue silhouettes, 4x4 cells; R heat, G detail, A coverage), turned about the
// vertical axis toward the camera so a tongue always stands up. Additive and unlit. A slow warp of the lookup
// makes each one lick instead of sliding up as a still picture.
shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light add, reproduced on the encoded frame, and OpenGL's depth convention
// (rendering/gl/gl_blend.gdshaderinc, gl_depth.gdshaderinc).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#else
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"
#include "res://rendering/gl/gl_depth.gdshaderinc"

uniform sampler2D tongues : filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

uniform vec3 core_color : source_color = vec3(1.0, 0.86, 0.50);
uniform vec3 mid_color : source_color = vec3(1.0, 0.42, 0.07);
uniform vec3 edge_color : source_color = vec3(0.62, 0.09, 0.02);
uniform float intensity = 1.15;
uniform float soft_fade = 0.8;
uniform float near_fade_start = 1.5;
uniform float near_fade_range = 3.0;
uniform float far_fade_start = 140.0;
uniform float far_fade_range = 80.0;

varying vec4 v_custom;
varying vec4 v_color;
varying float v_quad_height;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_color = COLOR;
	v_quad_height = length(MODEL_MATRIX[1].xyz);
	// Turn about the vertical axis only: the quad's right is the camera's right flattened onto the ground.
	vec3 right = normalize(vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z) + vec3(0.00001, 0.0, 0.0));
	vec3 up = vec3(0.0, 1.0, 0.0);
	vec3 forward = cross(right, up);
	mat4 turned = mat4(vec4(right, 0.0), vec4(up, 0.0), vec4(forward, 0.0), MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = VIEW_MATRIX * turned;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
		vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	float seed = v_custom.w;
	float frame = clamp(floor(v_custom.z), 0.0, 15.0);
	vec2 cell = vec2(mod(frame, 4.0), floor(frame / 4.0));
	vec2 local = UV;
	// Half of the tongues are mirrored.
	if (fract(seed * 7.31) > 0.5) {
		local.x = 1.0 - local.x;
	}
	// A lick: the lookup is pushed sideways by a travelling wave that grows toward the tip.
	float up = 1.0 - local.y;
	local.x += sin(up * 4.5 - TIME * (4.0 + seed * 2.5) + seed * 30.0) * 0.022 * up;
	vec2 atlas_uv = (clamp(local, vec2(0.0), vec2(1.0)) + cell) * 0.25;
	// The mip level is worked out from the distance and the sprite's size rather than taken from the screen-space
	// derivatives: on these particle quads the derivative-selected level came back as noise (a speckled rectangle round
	// every flame), and the size is known exactly. One cell is 128 texels tall.
	float pixels_per_metre = VIEWPORT_SIZE.y * 0.5 * PROJECTION_MATRIX[1][1] / max(-VERTEX.z, 0.1);
	float texels_per_pixel = 128.0 / max(v_quad_height * pixels_per_metre, 1.0);
	float lod = clamp(log2(max(texels_per_pixel, 1.0)), 0.0, 3.0);
	vec4 texel = textureLod(tongues, atlas_uv, lod);
	// The atlas's heat channel carries fine fibres; at the size a tongue is drawn they alias into dashes, so the colour
	// is read from a blurred level (the shape, the alpha, is not).
	vec4 heat_texel = textureLod(tongues, atlas_uv, min(lod + 1.3, 5.0));

	float heat = clamp(heat_texel.r * (1.0 - v_custom.y * 0.35), 0.0, 1.0);
	vec3 edge = edge_color;
	vec3 mid = mid_color;
	vec3 core = core_color;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	edge = gl_exact_decode(edge);
	mid = gl_exact_decode(mid);
	core = gl_exact_decode(core);
#endif
	vec3 colour = mix(edge, mid, smoothstep(0.0, 0.55, heat));
	colour = mix(colour, core, smoothstep(0.55, 1.0, heat));

	float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
	behind.xyz /= behind.w;
	// Reversed-Z: raw depth 0 is the far plane (the sky), where the reconstruction below is a huge, noisy number — nothing
	// is behind the sheet there, so no fade. (OpenGL's far plane is 1: ARENA_DEPTH_IS_FAR.)
	float soft = ARENA_DEPTH_IS_FAR(depth_raw) ? 1.0 : clamp(1.0 - smoothstep(behind.z + soft_fade, behind.z, VERTEX.z), 0.0, 1.0);
	float distance_to_eye = -VERTEX.z;
	float near = clamp((distance_to_eye - near_fade_start) / near_fade_range, 0.0, 1.0);
	float far = 1.0 - clamp((distance_to_eye - far_fade_start) / far_fade_range, 0.0, 1.0);

	ALBEDO = colour * intensity;
	ALPHA = texel.a * v_color.a * soft * near * far;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
