shader_type spatial;
// Isida's ball of the RSC / FlashTanki art (docs/WEAPONS_SPEC.md section 6.8): the server's `damagingBall` / `healingBall`, a
// 1024 x 512 atlas of 32 frames (8 x 4 cells of 128 x 128) of a wobbling plasma ball, drawn as a camera-facing sprite and
// stepped by the shader's own clock — no script runs per frame. One ball sits on the muzzle and one on the beam's end; the
// four modifications are the recolour (`adjust`). Additive, unshaded, never written to depth.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light add, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, skip_vertex_transform;
#else
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, skip_vertex_transform;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

uniform sampler2D ball_texture : filter_linear;
// x brightness (0..255 units added), y contrast, z saturation (both -100..100), w hue in degrees.
uniform vec4 adjust = vec4(0.0);
// Edge of the sprite's square, metres (the ball itself fills about two thirds of it).
uniform float size_m = 1.5;
uniform float fps = 24.0;
// 1 plays the sheet forward, -1 backward (the original plays its damage ball backwards).
uniform float direction = 1.0;
uniform vec2 grid = vec2(8.0, 4.0);
uniform float frame_count = 32.0;
uniform float gain = 1.25;
// Each ball starts on its own frame so the muzzle and the end do not pulse together.
instance uniform float phase = 0.0;

vec3 srgb_to_linear(vec3 c) {
	return mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, step(c, vec3(0.04045)));
}

vec3 adjust_color(vec3 c, vec4 p) {
	float a = radians(p.w);
	float cs = cos(a);
	float sn = sin(a);
	c = vec3(
		dot(c, vec3(0.213 + cs * 0.787 - sn * 0.213, 0.715 - cs * 0.715 - sn * 0.715, 0.072 - cs * 0.072 + sn * 0.928)),
		dot(c, vec3(0.213 - cs * 0.213 + sn * 0.143, 0.715 + cs * 0.285 + sn * 0.140, 0.072 - cs * 0.072 - sn * 0.283)),
		dot(c, vec3(0.213 - cs * 0.213 - sn * 0.787, 0.715 - cs * 0.715 + sn * 0.715, 0.072 + cs * 0.928 + sn * 0.072)));
	float s = 1.0 + (p.z > 0.0 ? 3.0 * p.z / 100.0 : p.z / 100.0);
	float gray = dot(c, vec3(0.213, 0.715, 0.072));
	c = mix(vec3(gray), c, s);
	c = (c - 0.5) * (1.0 + p.y / 100.0) + 0.5;
	c += vec3(p.x / 255.0);
	return clamp(c, 0.0, 1.0);
}

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	vec3 world = center + (right * VERTEX.x + up * VERTEX.y) * size_m;
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
}

void fragment() {
	float frames = min(frame_count, grid.x * grid.y);
	float frame = mod(floor(TIME * fps * direction + phase * frames), frames);
	vec2 cell = vec2(mod(frame, grid.x), floor(frame / grid.x));
	vec4 t = texture(ball_texture, (cell + UV) / grid);
	ALBEDO = srgb_to_linear(adjust_color(t.rgb, adjust)) * gain;
	ALPHA = t.a;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
