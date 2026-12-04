// A track mark of the snow battles (track_marks.gd): one instance of TrackMarks' MultiMesh ring per mark, a unit quad lying
// on the ground (QuadMesh, orientation FACE_Y: its normal is the instance's up, its length runs along the instance's z).
//
// Per instance: the transform places and scales the quad on the ground; INSTANCE_CUSTOM = (birth on TrackMarks' clock s,
// peak alpha, 0, 0). Its whole life is decided here, in the vertex stage, from that birth and the clock uniform:
// alpha = peak x smoothstep(0, fade_in, age) x smoothstep(1, 0, age / lifetime), which is EXACTLY 0 at age >= lifetime, where the quad
// also collapses to a point so nothing is rasterised. TrackMarks.age_alpha() is the same formula in GDScript (checked by
// tools/snow_surface_check.gd). Beyond near_m the mark fades out, gone at far_m.
//
// The mark mixes the ground toward a blue-grey `tint` by that alpha, unlit, with a soft rounded-rectangle edge from the UV
// (no texture, no depth texture). The tint stays BELOW the snow's own brightness, by day and by night, so a mark can only
// darken what is under it: the winter night's snow is dark (rgb 39, 53, 92 near the camera, MapEnvironment) and a mark that
// mixed toward anything brighter would glow, which the design forbids.
shader_type spatial;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// OpenGL 3.3 Core: Vulkan's linear-light mix, reproduced on the encoded frame (rendering/gl/gl_blend.gdshaderinc).
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#else
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#endif
#include "res://rendering/gl/gl_blend.gdshaderinc"

// TrackMarks' clock, seconds: written once per rendered frame.
uniform float now_s = 0.0;
// SnowSurface.TRACK_LIFETIME.
uniform float lifetime = 10.0;
uniform float fade_in_s = 0.15;
// The distances, metres, between which a mark fades out with the camera's distance.
uniform float near_m = 45.0;
uniform float far_m = 60.0;
// The colour a full-strength mark mixes the ground toward, LINEAR light (SnowSurface.MARK_TINTS, converted by TrackMarks);
// no source_color hint, so neither renderer converts it again.
uniform vec3 tint = vec3(0.27, 0.36, 0.48);

varying float mark_alpha;

void vertex() {
	float age = now_s - INSTANCE_CUSTOM.x;
	if (age < 0.0 || age >= lifetime) {
		// Not born yet or done: every corner on one point, so the quad draws nothing.
		VERTEX = vec3(0.0);
		mark_alpha = 0.0;
	} else {
		float ramp = fade_in_s > 0.0 ? smoothstep(0.0, fade_in_s, age) : 1.0;
		float left = 1.0 - age / lifetime;
		float ease_out = left * left * (3.0 - 2.0 * left);
		float distance_m = length((VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz);
		mark_alpha = INSTANCE_CUSTOM.y * ramp * ease_out * (1.0 - smoothstep(near_m, far_m, distance_m));
	}
}

void fragment() {
	// A soft rounded rectangle: full inside, easing out over the outer 45 % of each half-extent.
	vec2 edge = abs(UV * 2.0 - 1.0);
	float shape = (1.0 - smoothstep(0.55, 1.0, edge.x)) * (1.0 - smoothstep(0.55, 1.0, edge.y));
	ALBEDO = tint;
	ALPHA = mark_alpha * shape;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// Under about 0.4 % the encoded round trip of the premultiplied output is all there is (it would lighten the quad's
	// rim by a level or two): draw nothing there.
	if (ALPHA < 0.004) {
		discard;
	}
	vec4 gl_out = gl_vulkan_mix(ALBEDO, ALPHA, SCREEN_UV);
	ALBEDO = gl_out.rgb;
	ALPHA = gl_out.a;
#endif
}
