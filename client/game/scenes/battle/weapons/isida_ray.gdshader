shader_type spatial;
// Isida's ray of the RSC / FlashTanki art (docs/WEAPONS_SPEC.md section 6.8): one 128 x 512 strip, drawn along the beam as a
// plane that turns about the beam's axis to face the camera, tiled every `tile_m` metres and flowing along it. The strip is
// the server's `damagingRay` (yellow) or `healingRay` (blue-white); the four modifications are its recolour (`adjust`).
// Additive, unshaded, never written to depth — the way every effect sprite of the original is drawn.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light add, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, skip_vertex_transform;
#else
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, skip_vertex_transform;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

// Raw texture values: the recolour below is done on the picture's own (sRGB) numbers, as the Flash filter does.
uniform sampler2D ray_texture : filter_linear_mipmap, repeat_enable;
// x brightness (0..255 units added), y contrast, z saturation (both -100..100), w hue in degrees.
uniform vec4 adjust = vec4(0.0);
// Width of the plane, metres; the strip's visible streak is about half of it.
uniform float width_m = 1.0;
// Metres of beam per repeat of the strip.
uniform float tile_m = 4.0;
// Repeats per second the picture flows along the beam; negative flows toward the muzzle.
uniform float flow = 1.1;
// A little brighter than the picture: additive streaks are dim over a lit map.
uniform float gain = 1.25;
// Metres over which the plane fades in from the muzzle and out toward the target.
uniform float fade_in_m = 0.35;
uniform float fade_out_m = 0.6;

varying float v_length;

vec3 srgb_to_linear(vec3 c) {
	return mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, step(c, vec3(0.04045)));
}

vec3 adjust_color(vec3 c, vec4 p) {
	// hue (Flash ColorMatrix.adjustHue), then saturation, contrast, brightness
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
	// The mesh is a unit plane, x -0.5..0.5 across and y 0..1 along; the node's local +Y is the beam and its Y scale the length.
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 axis = MODEL_MATRIX[1].xyz;
	float len = length(axis);
	vec3 dir = axis / max(len, 0.0001);
	vec3 to_camera = CAMERA_POSITION_WORLD - (origin + axis * 0.5);
	vec3 side = cross(dir, to_camera);
	float side_length = length(side);
	side = side_length > 0.0001 ? side / side_length : normalize(cross(dir, vec3(0.0, 1.0, 0.0)) + vec3(0.0001, 0.0, 0.0));
	vec3 world = origin + axis * VERTEX.y + side * (VERTEX.x * width_m);
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	v_length = len;
}

void fragment() {
	float along_m = (1.0 - UV.y) * v_length;
	vec2 uv = vec2(UV.x, along_m / tile_m - TIME * flow);
	vec4 t = texture(ray_texture, uv);
	vec3 c = adjust_color(t.rgb, adjust);
	float fade = smoothstep(0.0, fade_in_m, along_m) * smoothstep(0.0, fade_out_m, v_length - along_m);
	ALBEDO = srgb_to_linear(c) * gain;
	ALPHA = t.a * fade;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
