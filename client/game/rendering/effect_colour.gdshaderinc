// How a weapon-effect texel reaches the screen the way the reference put it there (docs/WEAPONS_SPEC.md §4.3,
// docs/GRAPHICS_SPEC.md §2 "Effects"). Included by every effect shader built through EffectMaterial
// (scenes/battle/weapons/effect_material.gd), which also sets the uniforms below.
//
// The reference — Alternativa3D 7.11, client-main/lib/Alternativa3D711.swc, decompiled with FFDec — drew every effect in
// 8-bit display space with nothing after it (no tone mapper):
//   * the texel is un-premultiplied (TextureMaterialFragmentShader.as:27-31), so it is straight alpha, and the
//     ColorTransform is applied to that display value (:32-36);
//   * fog (:163-186), from the view-space depth (TextureMaterialVertexShader.as:91-95) and Camera3D.as:621-630's constants:
//     f = clamp((z - near) / (far - near), 0, 1) × fogAlpha; a "normal" effect is mixed toward the fog colour,
//     rgb = rgb × (1 - f) + fogColour × f; any other blend is faded instead, alpha × (1 - f);
//   * the transparent pass blends (sourceAlpha, oneMinusSourceAlpha) for blendMode "normal" and (sourceAlpha, one)
//     for ANY other mode — add, screen, … (Camera3D.as:790-796).
// This frame instead runs ACES (exposure 1.2) over everything and applies its own fog in linear light, which lifted
// the effects' mid-tones, washed their colours toward white and, drawn additive, erased their smoke frames.
//
// fx_composite() therefore does the reference's own arithmetic in display space and hands back the radiance that lands
// exactly on it: it reads the OPAQUE frame under the pixel (hint_screen_texture: Forward+ copies it once a frame, before
// the transparent pass, whenever a visible material reads it), takes it through the frame's tone mapper to the display
// value the player sees, blends the effect over it there (8-bit-style sRGB, straight alpha), and outputs — for
// render_mode blend_premul_alpha — the pre-inverted radiance of that result minus what of the background the hardware
// blend keeps. Materials using it set fog_disabled so Godot's fog is not applied a second time.
//
// Transparent layers drawn behind the effect (another effect, a smoke cloud, the stream's own earlier particles) are
// not in the screen copy: the hardware blend keeps them by (1 - ALPHA) like the background, so the composite must not
// take more of them than the effect's coverage and its target need. A texel with no alpha left leaves the frame
// untouched, and light the tone mapper cannot show — a background past its white clip (radiance above ~0.83 at ACES
// exposure 1.2: lit snow, a lamp, a muzzle light's hot spot) — is only asked to go in proportion to the coverage
// (fx_composite's b_keep), never all of it under a faint texel: that drew the whole quad as a dark box over a smoke
// cloud (25-65 levels over a 1.5-radiance background; tools/effect_colour_check.gd "layers").
//
// Residuals, measured (docs/WEAPONS_SPEC.md §4.3): the ColorGrade compositor still grades effects after this (a few
// levels, up to ~24 on one saturated channel — same decision as the CP sprite); ACES's output gamut cannot reach some
// saturated colours with non-negative light (chart green (60,255,90) lands on (163,253,98)); each layer of a stack of
// overlapping effects blends against the opaque frame instead of what is already drawn, so a dense stack lands darker
// and more saturated than the reference's sequential composite; a "normal" effect over a background past the clip
// keeps part of that background's excess light, so it reads lighter there than the reference's clamped 8-bit frame.
//
// OPENGL 3.3 CORE (rendering/gl/README.md "Effects"). There the frame holds encoded display values and the hardware
// blends on them, which is exactly the reference's own 8-bit arithmetic: fx_composite() hands the blend the effect's
// premultiplied display colour (for ADD with an alpha of 0) and the hardware does the rest, every layer of a stack
// over what is already drawn, so neither the screen copy nor the tone mapper's inverse is needed there.
#include "res://rendering/tonemap_inverse.gdshaderinc"
#include "res://rendering/gl/gl_encoding.gdshaderinc"
// ARENA_DEPTH_NDC() for the effects' soft fades: OpenGL's depth convention (rendering/gl/gl_depth.gdshaderinc).
#include "res://rendering/gl/gl_depth.gdshaderinc"

// 0 = the reference's blendMode "normal", 1 = any other mode (add, screen), which Camera3D.as:790-796 draws as ADD.
uniform int fx_blend = 0;
// 1 = the exact composite against the opaque frame; 0 = the premultiplied fallback that reads no screen texture.
uniform int fx_exact = 1;
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
uniform sampler2D fx_screen : hint_screen_texture, filter_nearest, repeat_disable;
#endif
// The map's fog as the reference had it, written by EffectMaterial.sync_fog() from the battle Environment:
// x = near metres, y = far metres, z = fogAlpha, w = 1 when fog is on. The colour is the raw display value.
global uniform vec4 effect_fog;
global uniform vec4 effect_fog_colour;

vec3 fx_srgb_to_linear(vec3 c) {
	c = clamp(c, vec3(0.0), vec3(1.0));
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec3 fx_linear_to_srgb(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(12.92 * c, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

// Godot's tone mapper forward (tonemap.glsl: exposure first, then ACES — the BakingLab fit tonemap_inverse.gdshaderinc
// inverts — or Filmic), clamped as the output is.
vec3 fx_tonemap_forward(vec3 color) {
	color *= tonemap_exposure;
	if (tonemap_curve == 2) {
		const mat3 rgb_to_rrt = mat3(
			vec3(0.59719 * ACES_BIAS, 0.35458 * ACES_BIAS, 0.04823 * ACES_BIAS),
			vec3(0.07600 * ACES_BIAS, 0.90834 * ACES_BIAS, 0.01566 * ACES_BIAS),
			vec3(0.02840 * ACES_BIAS, 0.13383 * ACES_BIAS, 0.83777 * ACES_BIAS));
		const mat3 odt_to_rgb = mat3(
			vec3(1.60475, -0.53108, -0.07367),
			vec3(-0.10208, 1.10813, -0.00605),
			vec3(-0.00327, -0.07276, 1.07602));
		color *= rgb_to_rrt;
		vec3 curve = (color * (color + ACES_A) - ACES_B) / (color * (ACES_C * color + ACES_D) + ACES_E);
		curve *= odt_to_rgb;
		color = curve / aces_rrt(tonemap_white * ACES_BIAS);
	} else if (tonemap_curve == 1) {
		color = vec3(filmic_shoulder(color.r), filmic_shoulder(color.g), filmic_shoulder(color.b)) / filmic_shoulder(tonemap_white);
	}
	return clamp(color, vec3(0.0), vec3(1.0));
}

// display_rgb: the effect's colour as the reference wrote it — raw texel, ColorTransform / tint applied, 0..1;
// a: its alpha after every multiplier (the proximity fade included); screen_uv: SCREEN_UV; view_depth: -VERTEX.z.
// Returns (ALBEDO, ALPHA) for render_mode blend_premul_alpha.
vec4 fx_composite(vec3 display_rgb, float a, vec2 screen_uv, float view_depth) {
	vec3 t = clamp(display_rgb, vec3(0.0), vec3(1.0));
	a = clamp(a, 0.0, 1.0);
	if (effect_fog.w > 0.0) {
		float f = clamp((view_depth - effect_fog.x) / max(effect_fog.y - effect_fog.x, 0.001), 0.0, 1.0) * effect_fog.z;
		if (fx_blend == 0) {
			t = mix(t, effect_fog_colour.rgb, f);
		} else {
			a *= 1.0 - f;
		}
	}
	// Nothing left to show: the frame stays exactly as it is, whatever transparent layer is already drawn there.
	if (a <= 0.0) {
		return vec4(0.0);
	}
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// The hardware's own blend, on display values (see the header): result = t × a + frame × (1 − a), or + t × a.
	return vec4(gl_from_display(t * a), fx_blend == 0 ? a : 0.0);
#else
	if (fx_exact == 0) {
		return vec4(tonemap_inverse(fx_srgb_to_linear(t * a)), fx_blend == 0 ? a : 0.0);
	}
	vec3 b_lin = textureLod(fx_screen, screen_uv, 0.0).rgb;
	vec3 b = fx_linear_to_srgb(fx_tonemap_forward(b_lin));
	vec3 target = fx_blend == 0 ? mix(b, t, a) : min(b + t * a, vec3(1.0));
	float keep = fx_blend == 0 ? 1.0 - a : 1.0;
	vec3 target_lin = tonemap_inverse(fx_srgb_to_linear(target));
	// The background as the tone mapper shows it. Past the white clip b_lin holds light no display value accounts for,
	// and removing all of it would force keep far under (1 - a) even for a faint texel — while keep also scales every
	// transparent layer already drawn behind the effect, which the screen copy does not hold. So the composite takes
	// the kept background to be b_keep, for the keep and for the light it adds: for ADD the shown background (adding
	// light never needs the excess gone: the target is clipped wherever the background is), for "normal" the shown
	// background plus the effect's coverage a of the excess (the covered share of the pixel is the effect's, the rest
	// stays as it was). The rest of the excess the blend keeps on top: invisible for ADD (the display is clipped there),
	// for "normal" it lifts the result toward the clipped background (the residual above), a smooth error in place of
	// a dark box.
	// In range b_shown = b_lin: the exact composite, unchanged.
	vec3 b_shown = tonemap_inverse(fx_srgb_to_linear(b));
	vec3 b_keep = fx_blend == 0 ? mix(b_shown, b_lin, a) : b_shown;
	// The tone mapper mixes channels, so the background the blend keeps can already be past the target in one channel;
	// keep less of it (a higher ALPHA) until no channel would need negative light.
	for (int c = 0; c < 3; c++) {
		if (b_keep[c] > 1e-6) {
			keep = min(keep, target_lin[c] / b_keep[c]);
		}
	}
	keep = clamp(keep, 0.0, 1.0);
	return vec4(max(target_lin - keep * b_keep, vec3(0.0)), 1.0 - keep);
#endif
}
