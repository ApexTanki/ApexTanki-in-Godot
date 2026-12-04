// The per-tank state every tank surface carries, included by tank_paint, tank_track and tank_barrel: RSC's TankSkin colour
// transform (TankSkin.as:114-115, :241-268) and the supply highlight (owner request of 2026-10-14, kept). The materials are
// shared by every tank on the map, so all of it is instance uniforms, which PlayerTank writes on the hull's body and
// tracks and the turret's body and barrel alike.
//
// Rules this file keeps because Godot 4.7 enforces them:
//   * instance uniforms are read in fragment() and passed in (godotengine/godot #60280, #104567);
//   * ALPHA is never read or written here (the phantom's alpha is its variant's own, #ifdef TANK_PHANTOM).

// --- the temperature colour transform ------------------------------------------------------------------------------
// RSC TankSkin: the hull mesh (track faces included) and the turret wear one ColorTransform (TankSkin.as:107-110,
// :312-320) that eases every rendered frame 3 % of the way toward identity + |temperature| x (X - identity), X the hot
// transform (1, 0.75, 0.6; -16, -66, -66) above 0 and the cold one (0.8, 1, 1.2; +40, +60, +70) below (:114-115,
// :241-267; Tank.as:552); the paint shader applies it to the skin before lighting (PaintFragmentShader.as:59-63).
// PlayerTank eases it (PlayerTank._advance_temperature_tint) and writes it here: the multipliers, and the offsets on a
// 0..1 scale (Flash's offset / 255). Identity = no heat, no cold.
instance uniform vec3 temperature_multiplier = vec3(1.0);
instance uniform vec3 temperature_offset = vec3(0.0);

// --- the supply highlight (owner request of 2026-10-14) ----------------------------------------------------
// Ported from VOiD1 Gaming's "Free Highlight Shader for Unity URP" (its whole graph: Time -> Sine -> Remap
// (-1..1 to 0..1) -> Lerp(0, 1) -> x Fresnel Power -> Fresnel Effect(power) x Highlight Color -> Emission): a
// Fresnel rim whose POWER breathes, so the glow swings between a whole-body flash (power 0: fresnel is 1 on every
// fragment) and a bare outline (power = Fresnel Power, the package's 3: only the grazing edges). The package
// loops it forever on a red object; here it is a one-shot that PlayerTank.play_supply_highlight() plays on a tank
// that picked up a supply crate or used a supply from the bar, in the supply's own colour (SplashColor).
//   highlight_color.rgb  the supply's colour, linear
//   highlight_color.a    the envelope, 0 = off (one branch) .. 1; PlayerTank fades it in and out
//   highlight_phase      seconds since the highlight began: the breath's clock, per tank off the shared material
// Passed into tank_highlight() like every instance uniform (this file's rule).
instance uniform vec4 highlight_color = vec4(0.0);
instance uniform float highlight_phase = 0.0;
// The package's "Fresnel Power" default.
const float HIGHLIGHT_FRESNEL_POWER = 3.0;
// Seconds per breath (the package's sin(Time) has a 6.3 s period; a pickup lasts a second and a half).
const float HIGHLIGHT_BREATH_SECONDS = 0.8;
// Radiance of the colour at full envelope. The flash phase puts it on the whole tank, so it stays under 1.
const float HIGHLIGHT_INTENSITY = 0.9;

vec3 tank_highlight(vec4 color, float phase, vec3 normal, vec3 view) {
	if (color.a <= 0.0) {
		return vec3(0.0);
	}
	// Starts at 0: the flash comes first, then the rim, then the flash again.
	float breath = 0.5 - 0.5 * cos(phase * 6.2831853 / HIGHLIGHT_BREATH_SECONDS);
	float power = max(breath * HIGHLIGHT_FRESNEL_POWER, 0.001);
	float rim = pow(1.0 - clamp(dot(normalize(normal), normalize(view)), 0.0, 1.0), power);
	return color.rgb * (rim * color.a * HIGHLIGHT_INTENSITY);
}
