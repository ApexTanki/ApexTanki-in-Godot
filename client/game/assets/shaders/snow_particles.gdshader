// Snow flakes, for WinterBlizzard's three particle layers (docs/BATTLE_WEATHER_SPEC.md §2). Owner
// content, not ported — new for the "cinematic blizzard" the owner asked for on 2026-09-20,
// inspired by the preset names of a Unity VFX pack they pointed at (Snow VFX, Luke Peek). One draw
// material serves the wind-driven field, the big soft foreground flakes and the low fast sheets;
// what separates them is the uniforms below, not three shaders.
//
// SECOND PASS, 2026-09-20: the first version drew a plain soft disc and read as confetti. Four
// things were added for the owner's "much more realistic" — each of them is a thing real snow does
// and a perfect circle does not:
//
//   1. an IRREGULAR OUTLINE. Real flakes are aggregates, not dots: three angular harmonics (one of
//      them six-fold, the crystal's own symmetry) push the radius in and out per flake, seeded off
//      INSTANCE_ID so no two are alike. `irregularity` is how far from a circle they go.
//   2. SOFT PARTICLES. Alpha-blended quads with no depth write cut visibly into the ground and into
//      walls; `soft_fade_distance` fades a flake out as it approaches whatever is behind it, using
//      the same depth-reconstruction idiom the BinbunVFX pack's shared/shader/main.gdshader:94-97 uses
//      (that unused part of the pack is no longer in the project).
//      This is most of what stops the field reading as "sprites pasted over the map".
//   3. A NEAR FADE. A flake that drifts into the lens would otherwise slap a big opaque blob across
//      the frame; `near_fade_start` / `near_fade_range` dissolve it before it gets there.
//   4. PER-FLAKE VARIETY beyond brightness: opacity and aspect ratio vary per particle too, so a
//      field of them has thin ones and fat ones and faint ones at once.
//
// THIRD PASS, 2026-09-20, at the owner's instruction — "make the flakes softer". The falloff was
// rewritten, not merely retuned: see the comment in fragment() for why the old two-ramp form could
// not be tuned soft and what replaced it. `core_radius`, `edge_softness` and `halo_strength` are
// gone; `flake_radius` and `softness` replace all three.
//
// The billboard is NOT hand-rolled here for the GPU layers, unlike rain_particles.gdshader. Both
// alignments they need are on the node instead (GPUParticles3D.transform_align): the field and the
// sheets use Z_BILLBOARD_Y_TO_VELOCITY, so a flake's long axis lies along its own travel and wind-blown
// snow smears the way it does in life. A vertex() that wrote MODELVIEW_MATRIX would undo that.
//
// The one exception is the foreground (lens) layer, which became a CPUParticles3D in the 2026-10-05
// optimization pass: CPUParticles3D has no transform_align, so its material sets `cpu_particles` and
// vertex() plain-Z-billboards it here, which is what keeps its big soft flakes round.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled, shadows_disabled;
// OpenGL 3.3 Core: the encoded inputs and outputs, the sun's own pass, and OpenGL's depth convention
// (rendering/gl/gl_lit.gdshaderinc, gl_depth.gdshaderinc). light() below is this shader's own.
#define GL_LIT_OWN_LIGHT
#include "res://rendering/gl/gl_lit.gdshaderinc"
#include "res://rendering/gl/gl_depth.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

uniform vec4 flake_tint : source_color = vec4(0.94, 0.97, 1.0, 0.90);
// THE BLOB. `flake_radius` is how much of the quad the flake fills, 1.0 being right out to the
// edge; `softness` is the exponent of its falloff, and it is the only knob that decides how hard
// the flake reads. 1.0 is a parabola, 2.0 the classic (1 - q^2)^2 particle kernel, and anything
// above about 3 is a haze with no discernible edge at all.
uniform float flake_radius : hint_range(0.05, 1.0) = 0.95;
uniform float softness : hint_range(0.5, 8.0) = 2.4;
// How far the outline departs from a circle: 0 is a disc, 1 is a ragged clump.
uniform float irregularity : hint_range(0.0, 1.0) = 0.55;
// Per-flake stretch of the shape across its own quad, on top of whatever the quad's own proportions
// already are.
uniform float aspect_variation : hint_range(0.0, 0.6) = 0.25;

// The glint when a flake sits between the camera and the light: sharp and per-particle, because a
// flake's faces catch the light rather than glowing like rain's broad Mie scatter.
uniform float sparkle_intensity : hint_range(0.0, 12.0) = 4.5;
uniform float sparkle_focus : hint_range(1.0, 64.0) = 28.0;
// A little self-light so snow still reads against a night sky with no sun on it. Small on purpose —
// snow is lit, not luminous — but without it a night blizzard is grey mush.
uniform float glow : hint_range(0.0, 1.0) = 0.18;

// Soft particles: how deep the fade is where a flake approaches solid geometry, in metres.
uniform float soft_fade_distance : hint_range(0.0, 8.0) = 1.2;
// ...and the near fade, so nothing ends up pressed against the lens.
uniform float near_fade_start : hint_range(0.0, 8.0) = 0.8;
uniform float near_fade_range : hint_range(0.01, 8.0) = 1.4;

// 0..1, written every frame by WinterBlizzard from its own gust curve. The storm breathes: flakes
// brighten and thicken a little as a gust comes through.
uniform float gust : hint_range(0.0, 1.0) = 0.0;

// True only on a material drawn by a CPUParticles3D (see the header): billboard the quad toward the
// camera here, because the node cannot. The GPU layers leave it false and keep their node alignment.
uniform bool cpu_particles = false;

varying vec2 v_uv;
varying float v_seed;
varying float v_opacity;

float hash11(float x) {
	return fract(sin(x * 127.1) * 43758.5453123);
}

void vertex() {
	if (cpu_particles) {
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	}
	// One random per particle. Particles recycle their slot, so a respawned flake keeps its own
	// look rather than flickering to a new one mid-fall.
	v_seed = hash11(float(INSTANCE_ID) * 1.37 + 0.5);
	vec2 uv = (UV * 2.0) - 1.0;
	uv.y *= mix(1.0 - aspect_variation, 1.0 + aspect_variation, hash11(v_seed * 91.7));
	v_uv = uv;
	v_opacity = mix(0.55, 1.0, hash11(v_seed * 13.1 + 7.0));
}

void fragment() {
	// The outline. Three harmonics — a broad lumpiness, a finer one, and a six-fold term that is the
	// snow crystal's own symmetry — pushed into the RADIUS additively rather than divided into it.
	// Dividing was the first attempt and it was wrong: a lobe value below 1 inflates the distance
	// without bound, which cut deep notches and left long spikes, and the field rendered as a flock
	// of little white birds rather than as snow. Added, the shift is bounded at ±0.4 × irregularity
	// whatever the harmonics do.
	//
	// The amplitudes are small on purpose and `irregularity` is near zero for the distant field:
	// a flake 20 m away is a few pixels across and has no resolvable shape, so outline detail there
	// is noise, not realism. It is the big foreground flakes that are worth giving a silhouette to.
	float angle = atan(v_uv.y, v_uv.x);
	float wobble = irregularity * (
		0.20 * sin(angle * 3.0 + v_seed * 41.0)
		+ 0.12 * sin(angle * 5.0 - v_seed * 17.0)
		+ 0.08 * sin(angle * 6.0 + v_seed * 71.0));
	float dist = max(length(v_uv) - wobble, 0.0);

	// ONE falloff, not two summed and clipped. The version before this one added a `core` ramp and a
	// wider `halo` ramp and clamped the sum at 1.0, and the clamp was the bug: the halo was already
	// contributing before the core had finished falling, so `core + halo` saturated well outside
	// `core_radius` and threw the top third of the gradient away. Measured on the field layer, that
	// left 41 % of every flake's radius at flat full alpha — a disc with a sharp rim, which is what
	// "the flakes are not soft" was describing. Lowering the halo made it SOFTER, which is the sign
	// of a formulation that is fighting itself.
	//
	// What replaces it is the standard smooth particle kernel, (1 - q^2)^softness. It has no plateau,
	// its derivative is zero at the centre so the middle is a dome rather than a table, and it decays
	// smoothly to exactly zero at the flake's own radius, so nothing is truncated at the quad edge
	// either. One knob, monotone: larger `softness` is unambiguously softer.
	float q = clamp(dist / max(flake_radius, 0.001), 0.0, 1.0);
	float alpha = pow(max(1.0 - q * q, 0.0), softness) * v_opacity;
	if (alpha <= 0.003) {
		discard;
	}

	// Soft particles, the same reconstruction BinbunVFX's shared shader uses (`main.gdshader:94-97`):
	// read the depth behind this fragment, bring it back into view space, and fade the flake out as
	// the two close on each other. Without it every flake cuts a hard edge into the ground.
	float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 behind = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
	behind.xyz /= behind.w;
	alpha *= clamp(1.0 - smoothstep(behind.z + soft_fade_distance, behind.z, VERTEX.z), 0.0, 1.0);
	// View space looks down −Z, so this is the flake's distance in front of the camera.
	alpha *= clamp((-VERTEX.z - near_fade_start) / near_fade_range, 0.0, 1.0);

	vec3 colour = GL_LIT_DECODE(flake_tint.rgb) * mix(0.8, 1.2, v_seed);
	ALBEDO = colour;
	EMISSION = colour * glow * (0.7 + 0.5 * gust);
	// COLOR.a is the lifetime fade snow_process.gdshader writes: without it a flake would vanish at
	// the end of its life rather than thinning out, which is visible as a twinkle across the field.
	ALPHA = alpha * flake_tint.a * COLOR.a * (0.85 + 0.25 * gust);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	GL_LIT_FRAGMENT(EMISSION);
	ALBEDO = gl_from_linear(ALBEDO);
	EMISSION = gl_from_linear(EMISSION);
#endif
}

// `specular_disabled` above turns off Godot's own specular pass — a snowfield of thousands of
// particles is where a cheap win compounds — and this hand-rolls the one highlight worth keeping: a
// fake specular toward the sun, the same trick rain_particles.gdshader uses for its backlight,
// tuned tight and per-particle so it reads as ice catching the moon rather than the drops' broad
// glow.
void light() {
	float ndotl = max(0.0, dot(NORMAL, LIGHT));
	float sparkle = pow(max(0.0, dot(VIEW, LIGHT)), sparkle_focus) * (0.35 + 0.65 * v_seed);
	vec3 flake_light = LIGHT_COLOR * (ndotl * 0.45 + sparkle * sparkle_intensity) * ATTENUATION;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	if (LIGHT_IS_DIRECTIONAL && arena_gl_sun_ambient.a > 0.5) {
		SPECULAR_LIGHT += gl_sun_pass(ALBEDO * flake_light, ALBEDO, 0.0);
	} else {
		DIFFUSE_LIGHT += flake_light;
	}
#else
	DIFFUSE_LIGHT += flake_light;
#endif
}
