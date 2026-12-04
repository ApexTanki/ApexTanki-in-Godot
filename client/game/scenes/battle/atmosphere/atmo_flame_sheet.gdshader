// A flame sheet of the burning forest (AtmosphereFire): a vertical quad drawn three times per tree, turned 60 degrees
// apart, so a blaze has volume from every side. The flame is made here from `flame_noise.png` — three channels
// scrolled upward at different speeds and used to warp, cut and heat the body — so it is a different animated flame on
// every tree without a frame of art: a wide base, tongues that part and break at the top, a hot core that flickers.
//
// Additive and unlit: the fire is the light source. Nothing here depends on the sun, so the flame looks the same at
// any hour of the map. The wind (global uniform `atmosphere_wind`, the one wind of every atmosphere effect) bends the
// top of the sheet downwind; a gust bends it further and brightens it.
//
// INSTANCE_CUSTOM (MultiMesh custom data): x = seed 0..1, y = intensity, z = phase, w = flame height in metres.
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

global uniform vec4 atmosphere_wind;

uniform sampler2D flame_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;

// The three colours of the heat ramp, display-referred (the frame is Linear-tonemapped: nothing above 1 helps).
uniform vec3 core_color : source_color = vec3(1.0, 0.82, 0.42);
uniform vec3 mid_color : source_color = vec3(1.0, 0.36, 0.05);
uniform vec3 edge_color : source_color = vec3(0.55, 0.06, 0.01);
uniform float intensity = 1.0;
uniform float flame_speed = 1.0;
// Soft particles: how far in front of the surface behind it the sheet fades to nothing, metres.
uniform float soft_fade = 1.1;
// A sheet closer to the camera than this fades out, so a burning tree seen from inside does not fill the lens.
uniform float near_fade_start = 1.5;
uniform float near_fade_range = 3.5;
// Beyond this the sheet thins to nothing (the sky glow and the smoke carry a distant fire).
uniform float far_fade_start = 150.0;
uniform float far_fade_range = 90.0;
uniform float bend = 1.0;

varying float v_height;
varying vec4 v_custom;

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_height = clamp(1.0 - UV.y, 0.0, 1.0);
	float seed = INSTANCE_CUSTOM.x;
	float flame_h = max(INSTANCE_CUSTOM.w, 0.5);
	vec3 w = vec3(atmosphere_wind.x, 0.0, atmosphere_wind.z);
	float lean = v_height * v_height * flame_h * bend * (0.07 + 0.045 * length(w)) * (1.0 + atmosphere_wind.w * 0.9);
	float sway = sin(TIME * (1.6 + seed * 1.4) + seed * 31.0) * 0.05 * v_height * flame_h;
	vec3 offset_world = normalize(w + vec3(0.0001, 0.0, 0.0)) * lean + vec3(sway, 0.0, sway * 0.6);
	// World offset into the instance's local space (the sheet is turned and scaled per instance).
	VERTEX += (inverse(MODEL_MATRIX) * vec4(offset_world, 0.0)).xyz;
}

void fragment() {
	float seed = v_custom.x;
	float t = v_height;
	float x = UV.x * 2.0 - 1.0;
	float time = TIME * flame_speed;

	// Three octaves of the noise, scrolled upward at different speeds: the flame's turbulence.
	// Read a mip level down (lod 1.2): the shape wants the broad structure of the noise, and the finest texel row of a
	// scrolled lookup is what stair-steps a flame's edge.
	float n1 = textureLod(flame_noise, vec2(UV.x * 0.7 + seed * 7.0, t * 0.50 - time * 0.40), 1.2).r;
	float n2 = textureLod(flame_noise, vec2(UV.x * 1.2 - seed * 3.0, t * 0.85 - time * 0.72), 1.2).g;
	float n3 = textureLod(flame_noise, vec2(UV.x * 1.9 + seed * 5.0, t * 1.30 - time * 1.20), 1.2).b;
	// Low frequencies do the moving; the finest one only roughens the rim a little (large amplitudes at high frequency
	// stair-step the edge of the flame).
	float turbulence = (n1 - 0.5) * 1.05 + (n2 - 0.5) * 0.42 + (n3 - 0.5) * 0.14;

	// Body: wide at the foot, narrowing into tongues; the turbulence swings it more the higher it is.
	float half_width = mix(0.95, 0.14, pow(t, 0.8));
	float warped = x + turbulence * (0.2 + 1.15 * t);
	float body = 1.0 - smoothstep(half_width * 0.30, half_width, abs(warped));
	// The tip breaks up where the noise says, so the flame has a ragged, licking top.
	float top = 0.60 + 0.40 * n2;
	float cut = 1.0 - smoothstep(top - 0.26, top, t + (n3 - 0.5) * 0.20);
	float foot = smoothstep(0.0, 0.09, t);
	float shape = clamp(body * cut * foot, 0.0, 1.0);

	// Heat: hot in the lower-middle of the body, cooling toward the tips and the edges.
	float heat = clamp(shape * (1.2 - t * 0.85) + (n1 - 0.5) * 0.3, 0.0, 1.0);
	vec3 edge = edge_color;
	vec3 mid = mid_color;
	vec3 core = core_color;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	edge = gl_exact_decode(edge);
	mid = gl_exact_decode(mid);
	core = gl_exact_decode(core);
#endif
	vec3 colour = mix(edge, mid, smoothstep(0.0, 0.5, heat));
	colour = mix(colour, core, smoothstep(0.5, 0.95, heat));

	// Flicker: two incommensurate sines per flame, a little more in a gust.
	float flicker = 0.80 + 0.20 * sin(TIME * (8.0 + seed * 6.0) + seed * 50.0) * sin(TIME * 3.1 + seed * 11.0);
	flicker *= 0.94 + 0.14 * atmosphere_wind.w;

	// Soft particles and the near / far fades.
	float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
	behind.xyz /= behind.w;
	// Reversed-Z: raw depth 0 is the far plane (the sky), where the reconstruction below is a huge, noisy number — nothing
	// is behind the sheet there, so no fade. (OpenGL's far plane is 1: ARENA_DEPTH_IS_FAR.)
	float soft = ARENA_DEPTH_IS_FAR(depth_raw) ? 1.0 : clamp(1.0 - smoothstep(behind.z + soft_fade, behind.z, VERTEX.z), 0.0, 1.0);
	float distance_to_eye = -VERTEX.z;
	float near = clamp((distance_to_eye - near_fade_start) / near_fade_range, 0.0, 1.0);
	float far = 1.0 - clamp((distance_to_eye - far_fade_start) / far_fade_range, 0.0, 1.0);

	// A sheet seen nearly edge-on is a thin horizontal smear of the noise: fade it out as it turns away, so of the three
	// crossed sheets the ones facing the eye carry the flame.
	float facing = abs(dot(normalize(VERTEX), normalize(NORMAL)));
	float seen = smoothstep(0.10, 0.50, facing);

	ALBEDO = colour * intensity * v_custom.y * flicker;
	ALPHA = shape * soft * near * far * seen;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 gl_out = gl_vulkan_add(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
