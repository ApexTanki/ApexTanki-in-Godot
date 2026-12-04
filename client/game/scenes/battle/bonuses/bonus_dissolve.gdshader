// The crate material, with the dissolve that ends a bonus's life (docs/DROP_ZONES_SPEC.md §3).
//
// Everything below the "dissolve" divider is a port of `VOiD1 Gaming - Free Dissolve Shader for
// Unity URP`, from the .unitypackage the owner supplied: `Shadergraph/Dissolve Shadergraph.shadergraph`
// and the values saved in `Material/Disshove.mat`. The graph is small enough to quote whole — a
// Position, two Steps and a noise branch — and this is it, node for node:
//
//     n     = Voronoi Noise ? Voronoi(uv0, angleOffset 2, Vornoi Cell Density).Out
//                           : Simple Noise(uv0, Noise Scale)
//     r     = Remap(n, 0..1 -> -Noise Strength .. +Noise Strength)
//     cut   = r + Cutoff Height
//     alpha = Step(Edge = position.y, In = cut)            -> clip(alpha - 0.5)
//     edge  = Step(Edge = cut, In = position.y + Edge Width) -> Emission = edge * Edge Color
//
// So a plane at `cut` sweeps through the model, everything above it is clipped away, and the band of
// `Edge Width` just under the front is lit with the edge colour. The noise makes the front ragged
// instead of flat, which is the whole effect.
//
// [b]Two things are deliberately not the package's.[/b]
//
// The plane is in MODEL space, not the package's world space (its Position node is `m_Space: 2`).
// The package animates a static sphere; a crate turns as it falls, rolls onto a slope, is scaled by
// the ground spawn, and rises 3.3 m/s once a tank takes it. A world-space plane would re-solidify a
// crate that climbs back above it, so the sweep is anchored to the crate itself.
//
// `Cutoff Height` is derived from a normalised `dissolve` rather than set directly. The package
// animates the height from 6 to -5 over 3 s because its preview model happens to be ~11 units tall;
// here [member model_bottom] and [member model_top] come from the crate's own AABB, so the same
// 0 -> 1 sweep clears any model it is put on.
//
// The uniforms the crate's other animations need — albedo, alpha, the additive white flash — are the
// two knobs `BonusCrate` has always had, kept here so one material serves the crate's whole life.
shader_type spatial;
// The StandardMaterial3D this replaced: CULL_BACK and DEPTH_DRAW_ALWAYS, for the reason BonusCrate
// records — a closed box shows its own far faces through the near ones the moment the alpha
// animations make it translucent. The crate now renders in the transparent pass for its whole life
// rather than only while fading, because a shader that writes ALPHA cannot opt back into the opaque
// one; depth_draw_always is what keeps the result the same.
render_mode blend_mix, depth_draw_always, cull_back;

#include "res://rendering/world_texture_sampling.gdshaderinc"
// OpenGL 3.3 Core only: the encoded inputs and outputs and the sun's own pass (nothing on Vulkan). The crate draws the
// engine's default modes, Burley diffuse and Schlick-GGX specular.
#define GL_LIT_BURLEY
#define GL_LIT_GGX
#include "res://rendering/gl/gl_lit.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// Own colour and alpha. `BonusCrate.set_alpha()` writes the alpha; the spawn fade, the removal and
// the pickup are all that knob.
uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
// Additive white, 0..1 — the original Flash client's `ColorTransform.redOffset/...` over 255, which
// is the spawn flash and the pickup flash. `BonusCrate.set_flash()`.
uniform float flash : hint_range(0.0, 1.0) = 0.0;
// The classic HD crates' normal map and roughness (`BonusAssets._make_classic_material`), copied in
// by `BonusCrate._own_material`. The 3DS crates have no normal map, and 1.0 is the roughness the
// shader has always drawn them with (Godot's own default when ROUGHNESS is not written).
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_normal_map = false;
uniform float normal_depth = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 1.0;
// A glow of the crate's own and its metalness, both off for the wooden and gold crates: the container
// (`BonusAssets._container_mesh`) glows with its own atlas at `emission_energy` (the picture times `emission_tint`) and
// is a quarter metal. `BonusCrate._own_material` copies them from the cached StandardMaterial3D.
uniform float emission_energy : hint_range(0.0, 4.0) = 0.0;
uniform vec3 emission_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform float metallic : hint_range(0.0, 1.0) = 0.0;

// --- dissolve -------------------------------------------------------------------------------------

// 0 = whole crate, 1 = nothing left. Driven by `BonusBox` off the lifetime clock.
uniform float dissolve : hint_range(0.0, 1.0) = 0.0;
// The model's own extent along Y, in metres — set from the mesh AABB, not guessed.
uniform float model_bottom = -0.75;
uniform float model_top = 0.75;

// `Boolean_707F4C21` "Voronoi Noise", true in Disshove.mat, which is also what the package's
// "Dissolve Animation Default Voronoi" clip is named after.
uniform bool voronoi_noise = true;
// The Voronoi node's Angle Offset, a constant 2.0 in the graph (its slot carries no edge).
uniform float voronoi_angle_offset = 2.0;
// `Vector1_C8E292BE` "Vornoi Cell Density". THE PACKAGE SAVES 100; this is a choice, not a ported
// value. Cell density is counted across UV space, so it does not scale with the model the way the
// two below do: 100 cells over a crate face is 1.5 cm grit that reads as noise rather than as a
// crate coming apart. 14 puts the cells at roughly 10 cm.
uniform float voronoi_cell_density = 14.0;
// `Vector1_36B9162F` "Noise Scale" (50 in the package) — only read when voronoi_noise is off.
uniform float noise_scale = 50.0;
// `Vector1_9C074DA1` "Noise Strength", how far the noise pushes the front off the flat plane, in
// metres. THE PACKAGE SAVES 1.0 against a model ~11 units tall; 1.5/11 of that is 0.136, which is
// the same fraction of a 1.5 m crate.
uniform float noise_strength = 0.136;
// `Vector1_5C4FEA22` "Edge Width", the lit band under the front, in metres. THE PACKAGE SAVES 0.05,
// which scaled the same way would be 7 mm — under a pixel at battle distance. 0.03 m is a choice:
// the thinnest band that still reads on a 1.5 m crate.
uniform float edge_width = 0.03;
// `Color_7E097FF4` "Edge Color". The package stores it HDR at (11.67, 20.08, 23.97) — direction
// (0.487, 0.838, 1.0) at 24x, meant to be blown out by bloom. This project holds glow off on every
// Environment it shows (GraphicsSettings._disable_scene_filters), so the 24x is not usable and
// `edge_energy` carries a value that reads as hot under the project's tonemapper instead.
// BonusCrate overwrites the colour with the bonus's own light colour, so a medkit crumbles green.
uniform vec3 edge_color : source_color = vec3(0.487, 0.838, 1.0);
uniform float edge_energy : hint_range(0.0, 16.0) = 3.0;

// Model-space position: `fragment()`'s own VERTEX is in view space, and the sweep is anchored to the
// crate (see the header).
varying vec3 model_position;

// --- Unity ShaderGraph's noise nodes, transcribed ---------------------------------------------------

// `unity_voronoi_noise_randomVector`. HLSL's float2x2(15.27, 47.63, 99.41, 89.98) is row-major and
// mul(UV, m) treats UV as a row vector, so the columns below are the HLSL rows read down.
vec2 voronoi_random_vector(vec2 uv, float offset) {
	mat2 m = mat2(vec2(15.27, 99.41), vec2(47.63, 89.98));
	uv = fract(sin(uv * m) * 46839.32);
	return vec2(sin(uv.y * offset) * 0.5 + 0.5, cos(uv.x * offset) * 0.5 + 0.5);
}

// `Unity_Voronoi_float`, Out only — the graph does not use the Cells output.
float voronoi_noise_value(vec2 uv, float angle_offset, float cell_density) {
	vec2 g = floor(uv * cell_density);
	vec2 f = fract(uv * cell_density);
	float nearest = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 lattice = vec2(float(x), float(y));
			vec2 offset = voronoi_random_vector(lattice + g, angle_offset);
			float d = distance(lattice + offset, f);
			nearest = min(nearest, d);
		}
	}
	return nearest;
}

// `Unity_SimpleNoise_RandomValue_float`.
float noise_random_value(vec2 uv) {
	return fract(sin(dot(uv, vec2(12.9898, 78.233))) * 43758.5453);
}

// `Unity_SimpleNoise_ValueNoise_float`.
float value_noise(vec2 uv) {
	vec2 i = floor(uv);
	vec2 f = fract(uv);
	f = f * f * (3.0 - 2.0 * f);
	float r0 = noise_random_value(i + vec2(0.0, 0.0));
	float r1 = noise_random_value(i + vec2(1.0, 0.0));
	float r2 = noise_random_value(i + vec2(0.0, 1.0));
	float r3 = noise_random_value(i + vec2(1.0, 1.0));
	return mix(mix(r0, r1, f.x), mix(r2, r3, f.x), f.y);
}

// `Unity_SimpleNoise_float`: three octaves at 1/1, 1/2 and 1/4 scale, weighted 1/8, 1/4 and 1/2.
float simple_noise(vec2 uv, float scale) {
	float t = 0.0;
	t += value_noise(uv * scale) * 0.125;
	t += value_noise(uv * scale * 0.5) * 0.25;
	t += value_noise(uv * scale * 0.25) * 0.5;
	return t;
}

// --- The graph ---------------------------------------------------------------------------------------

void vertex() {
	model_position = VERTEX;
}

void fragment() {
	vec4 picture = sample_world_texture(albedo_texture, UV);
	vec4 colour = albedo_color;
	vec3 glow_tint = emission_tint;
	vec3 edge_tint = edge_color;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// OpenGL hands the source_color inputs over encoded (rendering/gl/gl_lit.gdshaderinc).
	picture.rgb = GL_LIT_DECODE(picture.rgb);
	colour.rgb = GL_LIT_DECODE(colour.rgb);
	glow_tint = GL_LIT_DECODE(glow_tint);
	edge_tint = GL_LIT_DECODE(edge_tint);
#endif
	vec4 base = picture * colour;

	// Branch(Predicate = Voronoi Noise, True = Voronoi.Out, False = Simple Noise.Out).
	float n = voronoi_noise
			? voronoi_noise_value(UV, voronoi_angle_offset, voronoi_cell_density)
			: simple_noise(UV, noise_scale);
	// Remap(n, 0..1 -> -Noise Strength .. +Noise Strength).
	float r = mix(-noise_strength, noise_strength, n);
	// Cutoff Height, swept over the model's own extent. The margin is what guarantees the two ends
	// are clean: at dissolve = 0 the plane is above the highest the noise can push a fragment's
	// threshold, at dissolve = 1 it is below the lowest, edge band included.
	float margin = noise_strength + edge_width;
	float cut = mix(model_top + margin, model_bottom - margin, dissolve) + r;

	// Step(Edge = position.y, In = cut) -> clip(alpha - 0.5). The graph's alpha is 0 or 1 and its
	// clip threshold is 0.5, so this is the same hard cut, one branch earlier.
	if (model_position.y > cut) {
		discard;
	}

	// Step(Edge = cut, In = position.y + Edge Width) -> Multiply by Edge Color -> Emission. Gated on
	// the dissolve running at all, so a crate standing at rest never wears a rim of light.
	float edge = step(cut, model_position.y + edge_width) * step(0.0001, dissolve);

	ALBEDO = base.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	if (use_normal_map) {
		NORMAL_MAP = sample_world_texture(normal_texture, UV).rgb;
		NORMAL_MAP_DEPTH = normal_depth;
	}
	// The crate's own flash is additive white over its colour, exactly as the StandardMaterial3D's
	// emission was; the dissolve's edge is added on top of it.
	EMISSION = vec3(flash) + edge_tint * edge_energy * edge + picture.rgb * glow_tint * emission_energy;
	ALPHA = base.a;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	GL_LIT_FRAGMENT(EMISSION);
	ALBEDO = gl_from_linear(ALBEDO);
	EMISSION = gl_from_linear(EMISSION);
#endif
}
