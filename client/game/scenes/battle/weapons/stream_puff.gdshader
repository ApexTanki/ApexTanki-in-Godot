shader_type spatial;
// One lump of firebird's flame or freeze's frost: a real 3D mesh (a sphere, GPU-instanced by stream_hd.gd), not a flat
// sprite. Its geometry is pushed about by a 3D noise volume in the vertex stage; its colour comes from how deep the eye ray
// goes through the volume (the limb is thin, the middle thick) and from the same noise volume sampled at the pixel's own
// point in the puff's 3D space, so it reads as a body from every side and the pattern stays put in the puff when the
// camera moves. Unshaded, front faces only, no depth write: a lump costs a few texture taps per pixel and ~450 triangles.
render_mode unshaded, cull_back, depth_draw_never, blend_premul_alpha, fog_disabled;

#include "res://scenes/battle/weapons/stream_hd_noise.gdshaderinc"
// OpenGL 3.3 Core only: Vulkan's linear-light premultiplied blend on the encoded frame, and OpenGL's depth convention
// (rendering/gl/gl_blend.gdshaderinc, gl_depth.gdshaderinc).
#include "res://rendering/gl/gl_blend.gdshaderinc"
#include "res://rendering/gl/gl_depth.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// 0 = flame (hot, rising, soot at its tail), 1 = frost (cold, billowing, glinting).
uniform float frost = 0.0;
// Metres over which a lump fades where it meets the map or a tank, so it never cuts a hard line through them.
uniform float fade_distance = 1.0;
// How far the noise pushes the surface, as a share of the radius.
uniform float lump = 0.5;
// Whole-layer brightness; stream_hd.gd lowers it for a stream far from the camera.
uniform float intensity = 1.0;

varying vec3 v_local;
varying float v_age;
varying float v_seed;

void vertex() {
	// INSTANCE_CUSTOM.y is the particle's age as a share of its life (ParticleProcessMaterial).
	v_age = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	v_seed = hd_hash11(float(INSTANCE_ID) * 1.7 + 3.0);
	vec3 dir = normalize(VERTEX);
	vec3 q = dir * 0.8 + vec3(v_seed * 7.0, v_seed * 3.0, v_seed * 5.0 - TIME * mix(0.50, 0.18, frost));
	// The lumps grow with age, but are capped: past a point they would fold the sphere over itself into sharp creases.
	float bulge = (hd_n3(q) - 0.5) * lump * (0.65 + 0.45 * v_age);
	VERTEX *= 1.0 + bulge * 1.6;
	v_local = VERTEX;
	// The whole lump sways about its path as it ages: the flame's wobble and the mist's drift. A function of the particle and
	// the clock only, so a stream stays inside its cone (the particle system's own turbulence scattered it far outside).
	float sway_time = TIME * mix(3.2, 1.3, frost) + v_seed * 23.0;
	VERTEX += vec3(sin(sway_time), cos(sway_time * 0.83 + 1.3), sin(sway_time * 0.61 + 4.1) * 0.5) * mix(0.10, 0.16, frost) * v_age;
}

// A flame's colour by heat: embers, red, orange, yellow, white-hot. Above 1 the light is brighter than the display's white
// and the tone mapper rolls it off, which is what makes a core read as light and not as a coloured shape.
vec3 flame_ramp(float h) {
	vec3 c = mix(vec3(0.20, 0.018, 0.006), vec3(0.95, 0.16, 0.02), smoothstep(0.0, 0.25, h));
	c = mix(c, vec3(1.00, 0.45, 0.05), smoothstep(0.20, 0.50, h));
	c = mix(c, vec3(1.00, 0.80, 0.30), smoothstep(0.45, 0.80, h));
	return mix(c, vec3(1.00, 0.96, 0.82), smoothstep(0.75, 1.15, h));
}

void fragment() {
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float thick = pow(facing, 0.6);
	// The limb goes to nothing, so the sphere's polygon edge is never the edge of the puff.
	float limb = smoothstep(0.0, mix(0.42, 0.62, frost), facing);

	// The pixel's own point in the puff's 3D space, the pattern sliding through it as the gas flows.
	vec3 p = v_local * 1.1 + vec3(v_seed * 11.0, v_seed * 5.0, -TIME * mix(1.2, 0.30, frost));
	float body = hd_fbm3(p * 0.8);
	float fine = hd_n3(p * 2.9 + vec3(1.7, 0.3, 0.9));
	float field = thick * 0.95 + (body - 0.5) * 1.15 + (fine - 0.5) * 0.40 - v_age * 0.40;
	float density = smoothstep(mix(0.20, 0.30, frost), mix(0.62, 0.74, frost), field) * limb;
	// Light and shade inside the volume: the valleys of the noise are the self-shadowed side, the ridges the lit one.
	float relief = 0.45 + 0.75 * smoothstep(0.25, 0.80, body * 0.7 + fine * 0.3 + thick * 0.15);

	// Soft contact with whatever the lump is inside of.
	float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
	depth_view.xyz /= depth_view.w;
	float soft = clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	// A lump that goes by the camera dissolves instead of filling the screen with one colour.
	float near_fade = smoothstep(0.6, 3.2, -VERTEX.z);
	float envelope = COLOR.a * intensity * soft * near_fade;

	// --- flame: emissive, mostly additive, going to soot at the tail
	float heat = clamp(field - 0.10, 0.0, 1.0) * (1.15 - v_age * 0.90) * (0.70 + 0.55 * body);
	vec3 fire_light = flame_ramp(heat) * (0.30 + 2.1 * heat * heat) * relief;
	float fire_alpha = density * (1.0 - smoothstep(0.70, 1.0, v_age));
	float smoke = smoothstep(0.40, 1.0, v_age) * density * 0.80;
	vec3 flame_rgb = fire_light * fire_alpha * (1.0 - smoke) + vec3(0.040, 0.036, 0.034) * smoke;
	float flame_a = clamp(fire_alpha * 0.42 + smoke, 0.0, 1.0);

	// --- frost: cold light, alpha-blended so it stays visible over a bright sky, lit on its ridges and
	// blue in its valleys, with glints inside the volume
	vec3 mist = mix(vec3(0.06, 0.26, 0.64), vec3(0.30, 0.62, 0.94), smoothstep(0.10, 0.60, density));
	mist = mix(mist, vec3(0.66, 0.86, 1.00), smoothstep(0.55, 1.00, density * thick * relief));
	mist *= 0.50 + 0.55 * relief;
	float glint = smoothstep(0.80, 0.94, hd_n3(p * 7.0 + vec3(0.0, 0.0, floor(TIME * 9.0) * 0.37))) * density;
	float frost_alpha = density * 0.40 * (1.0 - smoothstep(0.75, 1.0, v_age));
	vec3 frost_rgb = mist * frost_alpha + vec3(0.80, 1.00, 1.00) * glint * 1.8;
	float frost_a = frost_alpha;

	ALBEDO = mix(flame_rgb, frost_rgb, frost) * envelope;
	ALPHA = clamp(mix(flame_a, frost_a, frost) * envelope, 0.0, 1.0);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_premul(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
