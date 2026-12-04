// What a LIT surface needs so OpenGL 3.3 Core (Godot's Compatibility renderer) draws the picture Vulkan draws
// (rendering/gl/README.md "Lit surfaces"; owner request of 2026-10-22). Everything here is compiled for that renderer
// alone: the engine's shader preprocessor defines CURRENT_RENDERER from the rendering method the process started with,
// so a Vulkan process compiles its includer exactly as before. Under --headless the dummy renderer counts as
// Compatibility here, which only means the branch must compile.
//
// Three things the OpenGL renderer does differently, read from its source (Godot 4.7.2, drivers/gles3/shaders/scene.glsl
// and storage/material_storage.cpp):
//   * a `source_color` texture or uniform reaches the shader as stored, sRGB-encoded, where Vulkan's sRGB views and the
//     material storage hand it over decoded. GL_LIT_DECODE() decodes it exactly, as Vulkan does.
//   * it takes ALBEDO and EMISSION as sRGB-encoded and decodes them itself (`albedo = srgb_to_linear(albedo)`, a cubic
//     approximation), where Vulkan takes them as linear. gl_from_linear() (gl_encoding.gdshaderinc) is what to write so
//     that decode lands exactly on the linear value the Vulkan branch writes.
//   * a light that casts a shadow — the map's sun — is drawn in a pass of its own whose result is encoded to sRGB and
//     ADDED to the encoded frame (`frag_color.rgb += linear_to_srgb(additive_light_color)`). Sums of encoded values are
//     far brighter than the encoded sum: a sunlit face came out about twice as bright in linear light (measured on the
//     battle's spawn view: ground 187 against Vulkan's 138). light() below hands that pass, instead of the sun's own
//     light, exactly the increment s(base + sun) − s(base), computed from the same ambient and fog the first pass used
//     (the arena_gl_sun_* globals, GlRenderer writes them every frame from the Environment in view). Measured on a test
//     quad: Vulkan and OpenGL within one 8-bit level at every sun angle and energy tried.
// What it cannot know: the light that unshadowed omni lights (a bonus crate's glow) and the sky's reflection added in the
// first pass, and a space map's sky ambient, which varies per normal (GlRenderer passes its colour term). Near those the
// sun's increment is computed against slightly too dark a base.
//
// THE INCLUDER reads its source_color inputs through GL_LIT_DECODE(), writes linear ALBEDO and EMISSION as on Vulkan,
// and at the end of fragment(), under `#if CURRENT_RENDERER == RENDERER_COMPATIBILITY`, calls GL_LIT_FRAGMENT(EMISSION)
// and then writes ALBEDO and EMISSION through gl_from_linear(). It has no light() of its own (GL_LIT_OWN_LIGHT says it
// has): light() below draws the engine's own diffuse and specular for the includer's render modes, named by defining
// GL_LIT_BURLEY or GL_LIT_LAMBERT_WRAP (Lambert otherwise) and GL_LIT_GGX (no specular otherwise; GL_LIT_SPECULAR is
// the material's specular amount, 0.5 unless defined) before the include.
//
// AN ALPHA-BLENDED includer (blend_mix: a fading tank, a spawn phantom, a half-transparent prop) defines GL_LIT_BLEND_MIX
// before the include and ends its fragment(), its ALPHA written, with GL_LIT_BLEND_FRAGMENT(albedo, metallic) in place
// of the three lines above (the linear albedo; EMISSION still linear). OpenGL mixes the encoded surface into the
// encoded frame, Vulkan mixes linear light — a half-transparent tank over a bright wall came out some twenty levels
// apart. While the sun has its own pass, the first pass draws the surface as emission alone (albedo 0), chosen so that
// its mix lands on Vulkan's mix of the ambient, emission and fog part against the opaque frame behind it (the screen
// copy, gl_blend.gdshaderinc's), and the sun's pass adds what the sun adds to Vulkan's mix; lights drawn in the first
// pass (the unshadowed omni lights) go out through SPECULAR_LIGHT, with the albedo applied here. With the shadows off
// the sun is in the first pass too, and the engine's own blend is left as it is.

#include "res://rendering/gl/gl_encoding.gdshaderinc"
#include "res://rendering/gl/gl_tonemap.gdshaderinc"

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
// rgb: the ambient light the first pass adds (linear, colour × energy); a: 1 while the sun is drawn in a pass of its own
// (its shadow is on), 0 otherwise — then the sun is part of the first pass and needs nothing here.
global uniform vec4 arena_gl_sun_ambient;
// x: fog begin, y: fog end (metres), z: density (0 = no fog), w: depth curve; a negative w is exponential fog.
global uniform vec4 arena_gl_sun_fog;
// rgb: the fog colour the first pass mixes in (linear, colour × energy).
global uniform vec4 arena_gl_sun_fog_colour;

// The first pass's emission and the fragment's distance from the camera, from fragment() (GL_LIT_FRAGMENT).
varying vec3 gl_lit_emission;
varying float gl_lit_distance;

#define GL_LIT_FRAGMENT(emission) gl_lit_emission = (emission); gl_lit_distance = length(VERTEX)
#define GL_LIT_DECODE(c) gl_lit_decode(c)

// The exact sRGB decode, as Vulkan's sRGB views decode a texel (gl_encoding.gdshaderinc).
vec3 gl_lit_decode(vec3 c) {
	return gl_exact_decode(c);
}

// The fog amount the first pass mixed in at [param view_distance] (scene.glsl fog_process(), depth or exponential).
float gl_lit_fog_amount(float view_distance) {
	if (arena_gl_sun_fog.z <= 0.0) {
		return 0.0;
	}
	if (arena_gl_sun_fog.w < 0.0) {
		return 1.0 - exp(min(0.0, -view_distance * arena_gl_sun_fog.z));
	}
	float z = smoothstep(arena_gl_sun_fog.x, arena_gl_sun_fog.y, view_distance);
	return pow(z, arena_gl_sun_fog.w) * arena_gl_sun_fog.z;
}

// What the sun's own pass must add: the first pass with the sun's [param direct] radiance on top, tone-mapped and
// encoded, minus the first pass alone, both clipped at white as the frame is — handed back as the radiance the pass's
// own tone mapping and encoding turn into exactly that. It goes out through SPECULAR_LIGHT, which the pass adds without
// multiplying by the albedo, and is divided by the fog's share because the pass multiplies what it adds by (1 − fog).
// (The parameters are named so no includer's uniform can collide with them: Godot refuses a parameter that shadows one.)
vec3 gl_sun_pass(vec3 direct, vec3 surface_albedo, float surface_metallic) {
	float fog = gl_lit_fog_amount(gl_lit_distance);
	vec3 base = mix(surface_albedo * (1.0 - surface_metallic) * arena_gl_sun_ambient.rgb + gl_lit_emission,
		arena_gl_sun_fog_colour.rgb, fog);
	vec3 shown = min(gl_engine_encode(gl_tonemap(base + direct * (1.0 - fog))), vec3(1.0))
		- min(gl_engine_encode(gl_tonemap(base)), vec3(1.0));
	return gl_tonemap_inverse(gl_engine_encode_inverse(max(shown, vec3(0.0)))) / max(1.0 - fog, 0.0001);
}

#ifdef GL_LIT_BLEND_MIX
// The opaque frame under the surface (the engine copies it once, before the transparent pass).
uniform sampler2D gl_lit_screen : hint_screen_texture, filter_nearest, repeat_disable;
// From fragment() to light(): the true linear albedo and metallic (the first pass is handed an albedo of 0), the alpha,
// and the frame behind as shown.
varying vec3 gl_lit_albedo;
varying float gl_lit_metallic;
varying float gl_lit_alpha;
varying vec3 gl_lit_behind_shown;

#define GL_LIT_BLEND_FRAGMENT(albedo, metallic) GL_LIT_FRAGMENT(EMISSION); gl_lit_albedo = (albedo); gl_lit_metallic = (metallic); gl_lit_alpha = clamp(ALPHA, 0.0, 1.0); gl_lit_behind_shown = textureLod(gl_lit_screen, SCREEN_UV, 0.0).rgb; EMISSION = gl_lit_blend_emission(gl_lit_albedo, gl_lit_metallic, gl_lit_alpha, gl_lit_behind_shown); ALBEDO = gl_lit_blend_albedo(gl_lit_albedo)

// True while the blend is drawn here: the sun has a pass of its own.
bool gl_lit_blending() {
	return arena_gl_sun_ambient.a > 0.5;
}

// [param radiance] as the frame shows it (tone-mapped, encoded, clipped at white), and back.
vec3 gl_lit_shown(vec3 radiance) {
	return min(gl_engine_encode(gl_tonemap(radiance)), vec3(1.0));
}

vec3 gl_lit_unshown(vec3 shown) {
	return gl_tonemap_inverse(gl_engine_encode_inverse(shown));
}

// What the first pass mixes into the frame: the ambient on the albedo, the emission, the fog over both.
vec3 gl_lit_first_pass(vec3 surface_albedo, float surface_metallic, float fog) {
	return mix(surface_albedo * (1.0 - surface_metallic) * arena_gl_sun_ambient.rgb + gl_lit_emission,
		arena_gl_sun_fog_colour.rgb, fog);
}

// The encoded colour the first pass must blend in (at [param alpha], over [param behind_shown]) for the frame to show
// Vulkan's linear mix of [param first] — clipped to what a blend can write.
vec3 gl_lit_blend_source(vec3 first, float alpha, vec3 behind_shown) {
	vec3 target = gl_lit_shown(mix(gl_lit_unshown(behind_shown), first, alpha));
	return clamp((target - behind_shown * (1.0 - alpha)) / max(alpha, 0.0001), vec3(0.0), vec3(1.0));
}

// The EMISSION fragment() hands the engine (encoded for its decode): with an albedo of 0 the first pass draws
// mix(emission, fog colour, fog), so the emission whose drawing is gl_lit_blend_source().
vec3 gl_lit_blend_emission(vec3 surface_albedo, float surface_metallic, float alpha, vec3 behind_shown) {
	if (!gl_lit_blending()) {
		return gl_from_linear(gl_lit_emission);
	}
	float fog = gl_lit_fog_amount(gl_lit_distance);
	vec3 drawn = gl_lit_unshown(gl_lit_blend_source(gl_lit_first_pass(surface_albedo, surface_metallic, fog), alpha, behind_shown));
	return gl_from_linear(max((drawn - arena_gl_sun_fog_colour.rgb * fog) / max(1.0 - fog, 0.0001), vec3(0.0)));
}

vec3 gl_lit_blend_albedo(vec3 surface_albedo) {
	return gl_lit_blending() ? vec3(0.0) : gl_from_linear(surface_albedo);
}

// The sun's pass of a blended surface: it adds alpha × its encoded output to the frame (SRC_ALPHA, ONE), and must add
// what the sun's [param direct] radiance adds to Vulkan's mix over what the first pass left there.
vec3 gl_sun_pass_blend(vec3 direct) {
	float fog = gl_lit_fog_amount(gl_lit_distance);
	float alpha = max(gl_lit_alpha, 0.0001);
	vec3 first = gl_lit_first_pass(gl_lit_albedo, gl_lit_metallic, fog);
	vec3 behind = gl_lit_unshown(gl_lit_behind_shown);
	vec3 left = gl_lit_blend_source(first, alpha, gl_lit_behind_shown) * alpha + gl_lit_behind_shown * (1.0 - alpha);
	vec3 both = gl_lit_shown(mix(behind, first + direct * (1.0 - fog), alpha));
	vec3 added = min(max(both - left, vec3(0.0)) / alpha, vec3(1.0));
	return gl_lit_unshown(added) / max(1.0 - fog, 0.0001);
}
#endif

#ifndef GL_LIT_OWN_LIGHT
#ifndef GL_LIT_SPECULAR
#define GL_LIT_SPECULAR 0.5
#endif

float gl_lit_schlick(float cosine) {
	float rest = 1.0 - cosine;
	float rest2 = rest * rest;
	return rest2 * rest2 * rest;
}

// The engine's light_compute() (scene.glsl, the default path) for the includer's diffuse and specular modes: light colour
// × energy × π in LIGHT_COLOR, the shadow in ATTENUATION. The sun, while its shadow is on, goes through gl_sun_pass().
void light() {
	vec3 lit_albedo = ALBEDO;
#ifdef GL_LIT_BLEND_MIX
	// The first pass of a blended surface has an albedo of 0 (GL_LIT_BLEND_FRAGMENT): the true one is here.
	if (gl_lit_blending()) {
		lit_albedo = gl_lit_albedo;
	}
#endif
	float n_dot_l = min(dot(NORMAL, LIGHT), 1.0);
	float c_n_dot_l = max(n_dot_l, 0.0);
	vec3 diffuse = vec3(0.0);
	vec3 specular_light = vec3(0.0);
#if defined(GL_LIT_BURLEY) || defined(GL_LIT_GGX)
	vec3 half_vector = normalize(VIEW + LIGHT);
	float c_l_dot_h = clamp(dot(LIGHT, half_vector), 0.0, 1.0);
	float c_n_dot_v = max(dot(NORMAL, VIEW), 1e-4);
#endif
	if (METALLIC < 1.0) {
#if defined(GL_LIT_BURLEY)
		float fd90_minus_1 = 2.0 * c_l_dot_h * c_l_dot_h * ROUGHNESS - 0.5;
		float fd_v = 1.0 + fd90_minus_1 * gl_lit_schlick(c_n_dot_v);
		float fd_l = 1.0 + fd90_minus_1 * gl_lit_schlick(c_n_dot_l);
		diffuse = LIGHT_COLOR * ((1.0 / PI) * fd_v * fd_l * c_n_dot_l) * ATTENUATION;
#elif defined(GL_LIT_LAMBERT_WRAP)
		diffuse = LIGHT_COLOR * (max(0.0, (n_dot_l + ROUGHNESS) / ((1.0 + ROUGHNESS) * (1.0 + ROUGHNESS))) * (1.0 / PI)) * ATTENUATION;
#else
		diffuse = LIGHT_COLOR * (c_n_dot_l * (1.0 / PI)) * ATTENUATION;
#endif
	}
#ifdef GL_LIT_GGX
	if (ROUGHNESS > 0.0) {
		float alpha_ggx = ROUGHNESS * ROUGHNESS;
		float c_n_dot_h = clamp(dot(NORMAL, half_vector), 0.0, 1.0);
		float ggx_a = c_n_dot_h * alpha_ggx;
		float ggx_k = alpha_ggx / (1.0 - c_n_dot_h * c_n_dot_h + ggx_a * ggx_a);
		float ggx_d = ggx_k * ggx_k * (1.0 / PI);
		float ggx_g = 0.5 / mix(2.0 * c_n_dot_l * c_n_dot_v, c_n_dot_l + c_n_dot_v, alpha_ggx);
		float dielectric = 0.16 * GL_LIT_SPECULAR * GL_LIT_SPECULAR;
		vec3 ggx_f0 = mix(vec3(dielectric), lit_albedo, METALLIC);
		float ggx_f90 = clamp(50.0 * ggx_f0.g, 0.0, 1.0);
		vec3 ggx_f = ggx_f0 + (ggx_f90 - ggx_f0) * gl_lit_schlick(c_l_dot_h);
		specular_light = c_n_dot_l * ggx_d * ggx_f * ggx_g * LIGHT_COLOR * ATTENUATION * SPECULAR_AMOUNT;
	}
#endif
	vec3 lit_direct = lit_albedo * (1.0 - METALLIC) * diffuse + specular_light;
#ifdef GL_LIT_BLEND_MIX
	// A blended surface's sun pass, and the other lights of its first pass with the albedo applied here.
	if (gl_lit_blending()) {
		SPECULAR_LIGHT += LIGHT_IS_DIRECTIONAL ? gl_sun_pass_blend(lit_direct) : lit_direct;
	} else
#endif
	if (LIGHT_IS_DIRECTIONAL && arena_gl_sun_ambient.a > 0.5) {
		SPECULAR_LIGHT += gl_sun_pass(lit_direct, lit_albedo, METALLIC);
	} else {
		DIFFUSE_LIGHT += diffuse;
		SPECULAR_LIGHT += specular_light;
	}
}
#endif
#else
// Vulkan: the inputs are linear already.
#define GL_LIT_DECODE(c) (c)
#endif
