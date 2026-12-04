class_name ZapShot
extends Node3D
## The railgun's shot: the original's straight rail, rebuilt as a 3D beam in HD and given small zaps and sparks. It is the
## owner's request of 2026-10-04 — first "rewrite the shot effect system as a zap shot" (a jagged lightning bolt, with the
## Unreal pack `Vefects_Zap_VFX`), then, looking at the original rail again ("this old effect, make it a better visual
## in HD quality, and during the shot let it have small sparks, zaps"), the rail itself, better. It replaces the
## original's two [TrailQuad]s of `railgun.png` and `sh.png`, a core strip and a glow strip scrolled and widened along the
## beam (`sfx/shoot/railgun/BeamEffect.as`, `ShotTrail.as`) — flat, 29 and 65 px wide, the glow with a visible box edge.
## What stays the original's: where the beam runs (the line the shot was traced along), its colours per modification
## (the hues of its own two textures), its timing — 2000 ms, `BeamEffect.play` (BeamEffect.as:58-70): both layers widen
## by √t from half their width to one and a half, the core is gone at half the life (`alpha = 1 − 2t`), the glow fades over
## all of it (`1 − t`) — and the charge, the lights, the sound and the crater, which are not here.
##
## WHAT THIS ADDS, all geometry and formulas, so it is as sharp at one metre as at fifty:
##   * the BEAM is a straight tube from the muzzle to where the line ends, in two shells drawn from one mesh — a thin,
##     white-hot core and a wide, soft glow — shaded by how squarely the surface faces the camera (the tube's own volume:
##     hot in the middle, the tint toward the rim, a dark shade of it at the very edge; the glow's falloff has no edge to
##     show). Bands of energy run down it, which is the original's scrolling strip as light and not as a texture;
##   * two HELICES wind round it — thin bright filaments on a screw, turning as the beam lives — which a flat strip could
##     not have: they cross in front of the beam and behind it and parallax as the camera moves;
##   * ZAPS: short jagged 3D arcs jump off the beam at random points, off the muzzle and off the impact point, a fresh set
##     every [constant ZAP_STEP_MS], for the beam's life;
##   * SPARKS: small bright streaks thrown off the beam, in bursts at the impact, that fly out, fall and go out — each one
##     a tiny tube moved by the vertex shader from its own seed, so a hundred of them cost one draw and no per-frame work;
##   * FLASHES at the muzzle, at the wall and on every pierced tank: camera-facing sprites drawn by their shader (a hot
##     core, a halo, spikes), from formulas.
## The tubes' radii are floored at under a pixel on screen, so a far beam is a clean thin line and not a flicker.
## The first version of this file (git history) was a jagged lightning bolt built the same way; the owner asked for the rail.
##
## The idea of the zaps — a flickering stroke eroded over its life and coloured dark → hue → white — is read from the
## pack's assets (`NS_Zap_*`, `MM_Lightning`: an `Erosion` threshold and a LUT lookup); its 256 px textures are not drawn.
## What is this port's own: every number below (radii, the helices, how many zaps and sparks) — a Niagara asset does not
## hand its curves over — set by eye, apart from the timing and the colours, which are the original's.
##
## Blend "normal" through [EffectMaterial]'s composite, as the beam it replaces was, so a beam in its hue keeps its colour
## over a bright sky, which an additive one would have burned to white. Unshaded and depth tested, the reasons every
## other effect has (docs/WEAPONS_SPEC.md §4.3), with the soft fade near geometry the player's soft-particles setting asks for.

## The whole shot, milliseconds: `lifeTime = 2000` (RailgunSFXModel.as:98 → BeamEffect.as:42).
const LIFE_MS: float = 2000.0
## `beginScale = 0.5`, `endScale = 1.5` (RailgunSFXModel.as:98 → BeamEffect.as:39-40): the drawn width is
## `begin + (end − begin) × √t` of the built width (:60-61, :67-68).
const GROWTH_FROM: float = 0.5
const GROWTH_TO: float = 1.5
## `this.trail.alpha = (1 − this.time / this.lifeTime × 2)` (BeamEffect.as:62): the core is gone at half the life.
const CORE_FADE_SLOPE: float = 2.0

## The beam's radii at the built width, metres: the core's and the glow shell's. The rail it replaces was 0.25 m across at its
## core and 1.275 m at its glow (RailgunSFXModel.as:98, BeamEffect.as:43-44); this is a little over half of that, since
## the owner had asked for smaller.
const CORE_RADIUS_M: float = 0.065
const GLOW_RADIUS_M: float = 0.36
## The core's radius never drops under this many pixels on screen, so a distant beam stays a thin line.
const MIN_CORE_PIXELS: float = 0.9
## Sides of a tube: enough that the core and the glow shell read as round.
const SIDES: int = 8
## A strike swells by this much of itself and settles back with this time constant: the beam lands.
const PULSE: float = 0.6
const PULSE_MS: float = 90.0
## The ends pinch to nothing over this length, metres.
const ENDS_M: float = 0.6

## The helices: how many, their radius from the beam's axis and the filament's own radius (metres), the length of one
## turn, how often a point is placed (metres), how far along the beam they run at most, and how fast they turn.
const HELICES: int = 2
const HELIX_RADIUS_M: float = 0.15
const HELIX_FILAMENT_M: float = 0.016
const HELIX_PITCH_M: float = 3.2
const HELIX_STEP_M: float = 0.25
const HELIX_MAX_M: float = 60.0
const HELIX_TURN_RAD_S: float = 8.0

## The ZAPS: a fresh set every [constant ZAP_STEP_MS]; `ZAP_MIN` to `ZAP_MAX` arcs off the beam, more on a longer one
## (`ZAP_PER_M` each metre), each of a length in [constant ZAP_LENGTH_M] metres leaving at an angle in [constant ZAP_ANGLE]
## radians; [constant MUZZLE_ZAPS] more off the muzzle and [constant IMPACT_ZAPS] off the impact point when the line ended
## on the map. An arc's tube is [constant ZAP_RADIUS] of the core's, its glow shell [constant ZAP_GLOW_RADIUS_M] metres.
const ZAP_STEP_MS: float = 70.0
const ZAP_MIN: int = 4
const ZAP_MAX: int = 9
const ZAP_PER_M: float = 0.04
const ZAP_LENGTH_M: Vector2 = Vector2(0.45, 1.5)
const ZAP_ANGLE: Vector2 = Vector2(0.9, 2.2)
const MUZZLE_ZAPS: int = 2
const IMPACT_ZAPS: int = 3
const ZAP_RADIUS: float = 0.75
const ZAP_GLOW_RADIUS_M: float = 0.13
## A zap is made of segments this long at the shortest, metres (the beam's own path is straight, so no [constant
## MIN_SEGMENT_M] of its own), in at most [constant MAX_LEVELS] halvings, displaced by [constant ROUGHNESS] of the segment.
const MIN_SEGMENT_M: float = 0.12
const MAX_LEVELS: int = 8
const ROUGHNESS: float = 0.16

## The SPARKS: how many along the beam — `SPARKS_PER_M` each metre, between `SPARKS_MIN` and `SPARKS_MAX` — and how many in
## the burst at the impact point; each streak's length (metres), speed (m/s), life (s) and gap before it is thrown again
## (s), its radius (m), the gravity (m/s²) that bends it and how long a spark's first throw may be put off (s).
const SPARKS_MIN: int = 40
const SPARKS_MAX: int = 110
const SPARKS_PER_M: float = 0.8
const IMPACT_SPARKS: int = 30
const SPARK_LENGTH_M: Vector2 = Vector2(0.3, 0.8)
const SPARK_SPEED: Vector2 = Vector2(3.0, 9.5)
const SPARK_LIFE_S: Vector2 = Vector2(0.3, 0.7)
const SPARK_GAP_S: Vector2 = Vector2(0.15, 0.9)
const SPARK_RADIUS_M: float = 0.02
const SPARK_GRAVITY: float = 5.0
const SPARK_START_S: float = 0.35
## The decoding of the spark mesh's vertex colour, which holds 8-bit unit values: speed, first throw, life and period are
## stored as a share of these (m/s, s, s, s).
const SPARK_SPEED_SCALE: float = 10.0
const SPARK_TIME_SCALE: float = 2.5

## The flashes: the muzzle's and the impact's size (metres across at their widest), how long they live, and how far the
## impact's is pushed towards the camera so the wall does not cut it in half (BillboardSheet's offset-to-camera idea).
const MUZZLE_FLASH_M: float = 1.7
const IMPACT_FLASH_M: float = 2.3
const IMPACT_PUSH_M: float = 0.5
const FLASH_LIFE_MS: float = 300.0
## The contact flash on a pierced hull: size, life, push towards the camera (the hull would cut it too).
const CONTACT_FLASH_M: float = 1.3
const CONTACT_LIFE_MS: float = 220.0
const CONTACT_PUSH_M: float = 0.3
## The flare's spin, radians a second.
const FLARE_SPIN: float = 1.4
## [TrailQuad.SOFT_ATTENUATION_METRES]'s counterpart for the zap: the same 0.80 m the rail it replaces used.
const SOFT_ATTENUATION_M: float = 0.80

## The coloured shot effects' own characters (owner 2026-10-24: "keep the default effect on this weapon, and for the rest
## think up different effects by their colours; black must be a dark, evil style"; then "all effects too large, zap
## animations only on the default railgun, darkness black not red"; 2026-10-25: "the shot must be the same size as the
## original, just with no zaps; you may also change the inner stripe effect"). The `standard` shot effect is the [Style]
## of the constants above, unchanged, and the only one with zaps. The coloured ones are its size (radii, helix radius,
## flashes, sparks' thickness) and differ by their helices' count and turn, their sparks' motion and the PATTERN of the
## core's inner stripe (`band_shape`, [constant BOLT_SHADER_BODY]); every number is set by eye.
##   gold      ROYAL — slow broad pulses of light, three lazy helices, a fall of fine gold dust;
##   blue      STORM — a fast electric crackle in the stripe, a single fast coil, sparks flung far;
##   green     TOXIC — bubbles drifting down the stripe, a tight coil, acid drops dripping off the beam;
##   blood     BLOOD — a heartbeat (a double throb) running down the stripe, heavy red drops falling;
##   snow      FROST — the stripe in hard ice segments creeping slowly, three fine slow helices, drifting snow;
##   violet    ARCANE — two waves interfering into a shimmering weave, four fast rune rings, sparks floating UP;
##   darkness  ABYSS — black only: a black heart with a dark grey rim in a near-black smoke shroud, voids drifting through
##             the stripe, black helices turning the other way, black ash rising, flashes black.
const STYLES: Dictionary = {
	"gold": {"zaps": false, "helices": 3, "helix_pitch_m": 4.6, "helix_turn_rad_s": 3.5, "sparks_per_m": 1.2,
		"sparks_max": 140, "impact_sparks": 30, "spark_speed": Vector2(0.6, 2.0), "spark_life_s": Vector2(0.7, 1.3),
		"spark_gravity": 1.6, "band_shape": 1, "band_amount": 0.5, "band_freq": 0.8, "band_speed": 14.0,
		"hot": Color("fffbea")},
	"blue": {"zaps": false, "helices": 1, "helix_pitch_m": 1.2, "helix_turn_rad_s": 15.0,
		"spark_speed": Vector2(5.0, 11.0), "spark_gravity": 3.0, "band_shape": 2, "band_amount": 0.55, "band_freq": 3.0,
		"band_speed": 60.0},
	"green": {"zaps": false, "glow_value": 0.9, "helix_pitch_m": 1.1, "helix_turn_rad_s": 6.0, "sparks_per_m": 1.0,
		"spark_speed": Vector2(0.3, 1.2), "spark_life_s": Vector2(0.5, 1.0), "spark_gravity": 9.0, "band_shape": 3,
		"band_amount": 0.5, "band_freq": 1.2, "band_speed": 6.0, "hot": Color("efffef")},
	"blood": {"zaps": false, "glow_value": 0.8, "helix_pitch_m": 2.4, "helix_turn_rad_s": 3.0, "impact_sparks": 35,
		"spark_speed": Vector2(1.2, 3.0), "spark_life_s": Vector2(0.4, 0.8), "spark_gravity": 14.0, "band_shape": 4,
		"band_amount": 0.6, "band_freq": 0.5, "band_speed": 6.0, "hot": Color("ffc4c4"), "spark_hot": Color("ff6a6a")},
	"snow": {"zaps": false, "helices": 3, "helix_pitch_m": 5.0, "helix_turn_rad_s": 2.5, "sparks_per_m": 1.4,
		"sparks_max": 160, "spark_speed": Vector2(0.3, 1.0), "spark_life_s": Vector2(0.9, 1.6), "spark_gravity": 0.8,
		"band_shape": 5, "band_amount": 0.4, "band_freq": 1.6, "band_speed": 3.0},
	"violet": {"zaps": false, "helices": 4, "helix_pitch_m": 2.2, "helix_turn_rad_s": 12.0,
		"spark_speed": Vector2(0.6, 2.0), "spark_life_s": Vector2(0.6, 1.1), "spark_gravity": -3.5, "band_shape": 6,
		"band_amount": 0.5, "band_freq": 2.5, "band_speed": 22.0},
	"darkness": {"zaps": false, "glow_tint": Color.WHITE, "core_tint": Color.WHITE, "hot": Color.BLACK,
		"spark_hot": Color.BLACK, "glow_value": 0.05, "core_value": 0.14, "helix_pitch_m": 2.8, "helix_turn_rad_s": -5.0,
		"sparks_per_m": 0.9, "impact_sparks": 30, "spark_speed": Vector2(0.5, 1.6), "spark_life_s": Vector2(0.8, 1.5),
		"spark_gravity": -2.5, "band_shape": 7, "band_amount": 0.6, "band_freq": 0.6, "band_speed": 5.0},
}

## The tubes' shader body, under [constant EffectMaterial.SHADER_HEADER]; one shader for every tube, `glow_mode` 0 the
## white-hot core, 1 the soft glow shell, 2 a helix filament. The mesh carries, per vertex: the centre line point in
## VERTEX, the outward direction in NORMAL, the taper (a share of the radius) in UV.x, the distance along its path in UV.y
## and the earlier-burn bias in COLOR.r; the vertex shader pushes each vertex out to the radius, floored at
## [constant MIN_CORE_PIXELS] for the core and the filament. `tint_colour` is the glow's hue and `core_colour` the core's
## own (the original's two textures differ), both as display values with the brightest channel 1. `time` moves the bands
## of energy down the beam.
const BOLT_SHADER_BODY: String = """
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 tint_colour = vec3(1.0);
uniform vec3 core_colour = vec3(1.0);
// What the centre ramps to (white; black for the abyss), and the energy bands' depth, spacing and speed.
uniform vec3 hot_colour = vec3(1.0);
uniform float band_amount = 0.12;
uniform float band_freq = 2.3;
uniform float band_speed = 40.0;
// The inner stripe's pattern: 0 the standard sine bands, 1 broad pulses, 2 crackle, 3 bubbles, 4 heartbeat, 5 ice segments,
// 6 an interference weave, 7 drifting voids.
uniform float band_shape = 0.0;
uniform float radius = 0.06;
uniform float min_pixels = 0.9;
// 0 = the white-hot core, 1 = the soft glow shell, 2 = a helix filament.
uniform float glow_mode = 0.0;
// The burn-out threshold 0..1 (the zaps' arcs use it), the opacity, the shot's seed and the clock in seconds.
uniform float erosion = 0.0;
uniform float strength = 1.0;
uniform float seed = 0.0;
uniform float time = 0.0;
// Metres of proximity fade; 0 switches the fade off (the player's soft-particles setting).
uniform float fade_distance = 0.0;

varying float v_along;
varying float v_bias;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

float noise1(float x) {
	float cell = floor(x);
	float f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(hash11(cell), hash11(cell + 1.0), f);
}

// The inner stripe at phase x, -1..1, in the pattern band_shape names.
float stripe(float x) {
	if (band_shape < 0.5) {
		return sin(x);
	} else if (band_shape < 1.5) {
		return smoothstep(0.4, 1.0, sin(x)) * 2.0 - 1.0;
	} else if (band_shape < 2.5) {
		return (noise1(x * 2.0 + seed) * 0.6 + noise1(x * 7.0 - seed) * 0.4) * 2.0 - 1.0;
	} else if (band_shape < 3.5) {
		return smoothstep(0.5, 0.8, noise1(x * 1.7 + seed)) * 2.0 - 1.0;
	} else if (band_shape < 4.5) {
		float p = fract(x / 6.2832);
		return clamp(exp(-pow((p - 0.1) * 18.0, 2.0)) + 0.7 * exp(-pow((p - 0.26) * 18.0, 2.0)), 0.0, 1.0) * 2.0 - 1.0;
	} else if (band_shape < 5.5) {
		float p = fract(x * 0.5);
		return (smoothstep(0.0, 0.06, p) - smoothstep(0.62, 0.68, p)) * 2.0 - 1.0;
	} else if (band_shape < 6.5) {
		return sin(x) * sin(x * 0.37 + time * 3.0);
	}
	return 1.0 - 2.0 * smoothstep(0.55, 0.75, noise1(x * 0.9 + seed));
}

void vertex() {
	v_along = UV.y;
	v_bias = COLOR.r;
	vec4 view_pos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// A pixel's width in metres at this depth (an orthographic projection has no depth in it: its [3][3] is 1).
	float depth_m = PROJECTION_MATRIX[3][3] >= 0.5 ? 1.0 : max(-view_pos.z, 0.1);
	float pixel_m = 2.0 * depth_m / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	float floor_r = (glow_mode > 0.5 && glow_mode < 1.5) ? 0.0 : min_pixels * pixel_m;
	VERTEX += NORMAL * max(radius, floor_r) * UV.x;
}

void fragment() {
	if (!FRONT_FACING) {
		discard;
	}
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float burn = clamp(erosion + v_bias, 0.0, 1.3);
	// Burns out in patches: a two-octave noise along the path against a threshold that rises with the burn.
	float patches = noise1(v_along * 1.9 + seed) * 0.65 + noise1(v_along * 7.3 + seed * 3.1) * 0.35;
	float low = burn * 1.3 - 0.2;
	float kept = smoothstep(low - 0.1, low + 0.1, patches);
	vec3 rgb;
	float alpha;
	if (glow_mode < 0.5) {
		float body = smoothstep(0.0, 0.35, facing - burn * 0.4);
		// The pack's LUT as a function of how square the surface faces: dark shade at the rim, the hue, white in the middle.
		rgb = mix(core_colour * 0.3, core_colour, smoothstep(0.0, 0.5, facing));
		rgb = mix(rgb, hot_colour, smoothstep(0.35, 0.85, facing));
		// Bands of energy running away from the muzzle: the original's scrolling strip, as light.
		float bands = 1.0 - band_amount + band_amount * stripe(v_along * band_freq - time * band_speed);
		alpha = body * kept * strength * bands;
	} else if (glow_mode < 1.5) {
		float roll = 0.78 + 0.22 * noise1(v_along * 0.55 - time * 11.0 + seed);
		rgb = mix(tint_colour * 0.85, tint_colour, facing);
		alpha = pow(facing, 2.2) * 0.75 * (1.0 - burn * 0.5) * smoothstep(low - 0.25, low + 0.25, patches) * strength * roll;
	} else {
		float body = smoothstep(0.0, 0.4, facing);
		rgb = mix(tint_colour, hot_colour, smoothstep(0.3, 0.9, facing));
		float far_fade = 1.0 - smoothstep(35.0, 58.0, v_along);
		alpha = body * strength * far_fade * (0.7 + 0.3 * sin(v_along * 3.1 - time * 30.0));
	}
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	vec4 fx = fx_composite(rgb, alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

## The sparks' shader body. Each spark is a two-ring tube, head and tail, built once; the vertex shader moves it. Per
## vertex: the head or tail point in VERTEX, the ring direction in NORMAL, the spark's flight direction in TANGENT, the
## taper in UV.x (1 at the head, 0 at the tail) and in COLOR (as shares of [constant SPARK_SPEED_SCALE] and
## [constant SPARK_TIME_SCALE]): the speed, the time of the first throw, the life, and the period of the repeat. A spark
## flies `dir × speed × age`, falls with `gravity`, thins as it ages and is gone between throws and after `spark_end`.
const SPARK_SHADER_BODY: String = """
uniform vec3 tint_colour = vec3(1.0);
uniform vec3 hot_colour = vec3(1.0);
uniform float radius = 0.011;
uniform float min_pixels = 1.2;
uniform float shot_time = 0.0;
uniform float spark_end = 2.0;
uniform float gravity = 5.0;
uniform float speed_scale = 10.0;
uniform float time_scale = 2.5;
uniform float strength = 1.0;

varying float v_share;
varying float v_alive;

void vertex() {
	float speed = COLOR.r * speed_scale;
	float first = COLOR.g * time_scale;
	float life = max(COLOR.b * time_scale, 0.01);
	float period = max(COLOR.a * time_scale, life);
	float since = shot_time - first;
	float age = mod(max(since, 0.0), period);
	float alive = (since >= 0.0 && shot_time < spark_end && age < life) ? 1.0 : 0.0;
	vec3 flown = TANGENT * speed * age + vec3(0.0, -0.5 * gravity * age * age, 0.0);
	float share = age / life;
	vec4 view_pos = MODELVIEW_MATRIX * vec4(VERTEX + flown, 1.0);
	float depth_m = PROJECTION_MATRIX[3][3] >= 0.5 ? 1.0 : max(-view_pos.z, 0.1);
	float pixel_m = 2.0 * depth_m / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	float thick = max(radius * (1.0 - share), min_pixels * pixel_m) * UV.x * alive;
	VERTEX += flown + NORMAL * thick;
	v_share = share;
	v_alive = alive;
}

void fragment() {
	if (!FRONT_FACING || v_alive < 0.5) {
		discard;
	}
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	vec3 rgb = mix(tint_colour, hot_colour, smoothstep(0.2, 0.8, facing) * (1.0 - v_share * 0.6));
	float alpha = smoothstep(0.0, 0.4, facing) * (1.0 - v_share * v_share) * strength;
	vec4 fx = fx_composite(rgb, alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

## The compiled shaders, shared by every shot.
static var _bolt_shader: Shader = null
static var _spark_shader: Shader = null

## The glow's hue and the core's, as the weapon chose them (BeamWeapon.BEAM_GLOW_TINTS, BEAM_CORE_TINTS; white on XT).
var _tint: Color = Color.WHITE
var _core_tint: Color = Color.WHITE
## The shot effect's character ([constant STYLES]); the standard rail unless [method play] was given one.
var _style: Style = Style.new()
## The shot's seed: the sparks, the bands and the burn patches come from it, the zaps from it and their step.
var _seed: int = 0
var _from: Vector3 = Vector3.ZERO
var _to: Vector3 = Vector3.FORWARD
var _axis: Vector3 = Vector3.FORWARD
var _length_m: float = 1.0
## The two directions perpendicular to the line.
var _side_u: Vector3 = Vector3.RIGHT
var _side_v: Vector3 = Vector3.UP
var _at_surface: bool = false
## Milliseconds since [method play], fractional because Godot counts a frame in seconds; and how long the shot lives.
var _age_ms: float = 0.0
var _life_ms: float = LIFE_MS
## The beam's two shells and the helix, and their materials.
var _core_material: ShaderMaterial = null
var _glow_material: ShaderMaterial = null
var _helix_material: ShaderMaterial = null
var _beam_shells: Array[MeshInstance3D] = []
var _helix: MeshInstance3D = null
## The zaps' mesh (rebuilt on a step), its shells and materials, and how many tubes it holds.
var _zap_mesh: ArrayMesh = null
var _zap_core_material: ShaderMaterial = null
var _zap_glow_material: ShaderMaterial = null
var _zap_shells: Array[MeshInstance3D] = []
var _zap_step: int = -1
var _zap_count: int = 0
## The sparks' material.
var _spark_material: ShaderMaterial = null
## How many tubes the beam's body holds (the core path and the helices).
var _body_tubes: int = 0


## Draws the shot from [param from_point] (the muzzle) to [param to_point] (where the line ends) under [param parent]
## and returns the node. [param glow_tint] and [param core_tint] are the weapon's colours for it —
## BeamWeapon.BEAM_GLOW_TINTS and BEAM_CORE_TINTS, white on the XT skin; [param at_surface] is true when the line ended on
## the map, which is when the impact's flash, zaps and sparks are drawn (a line that only went through tanks ends 200 m
## out on nothing).
## [param style] is the shot effect's character ([method style_for]); null is the standard rail.
static func play(parent: Node3D, from_point: Vector3, to_point: Vector3, glow_tint: Color, core_tint: Color,
		at_surface: bool, style: Style = null) -> ZapShot:
	if parent == null:
		return null
	var shot: ZapShot = ZapShot.new()
	shot.name = "ZapShot"
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	shot.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if style != null:
		shot._style = style
	parent.add_child(shot)
	shot._start(from_point, to_point, _styled(glow_tint, shot._style.glow_tint), _styled(core_tint, shot._style.core_tint),
		at_surface, LIFE_MS)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = shot._seed
	shot._flash(from_point, 0.0, shot._style.muzzle_flash_m * shot._style.flash_scale, rng)
	if at_surface:
		shot._flash(to_point, IMPACT_PUSH_M, shot._style.impact_flash_m * shot._style.flash_scale, rng)
	shot._update()
	return shot


## The flash on a hull the line went through at [param point], in [param tint] (or [param style]'s own glow): a burst
## and a flare, small and quick. Not part of a [ZapShot] node — one per pierced tank, each frees itself.
static func contact(parent: Node3D, point: Vector3, tint: Color, style: Style = null) -> void:
	if parent == null:
		return
	if style == null:
		style = Style.new()
	tint = _styled(tint, style.glow_tint)
	var size_m: float = CONTACT_FLASH_M * style.flash_scale
	Flare.play(parent, 0.0, point, tint, size_m * 0.6, size_m, CONTACT_LIFE_MS, CONTACT_PUSH_M, 0.0, style.hot,
		style.glow_value)
	Flare.play(parent, 1.0, point, tint, size_m, size_m * 1.5, CONTACT_LIFE_MS * 0.8,
		CONTACT_PUSH_M, FLARE_SPIN, style.hot, style.glow_value)


## [param override] when a style names one (alpha above 0), else [param tint].
static func _styled(tint: Color, override: Color) -> Color:
	return override if override.a > 0.0 else tint


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one shot and one flash — the tube shader's
## three shells, the sparks' shader and the flash's — [constant EffectMaterial.WARM_SIZE_M] long, across the view at
## [method EffectMaterial.warm_spot], with their own processing switched off so they live until the caller frees them.
## Nothing when [param field] is not in the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	var far_point: Vector3 = spot + camera.global_basis.x * EffectMaterial.WARM_SIZE_M
	var shot: ZapShot = ZapShot.new()
	shot.name = "ZapShotWarm"
	field.add_child(shot)
	# After add_child, not before: a node that defines `_process` has it switched on again when it becomes ready.
	shot.set_process(false)
	shot._start(spot, far_point, Color.WHITE, Color.WHITE, false, EffectMaterial.WARM_LIFE_MS)
	var flash: Flare = Flare.play(shot, 1.0, spot, Color.WHITE, EffectMaterial.WARM_SIZE_M, EffectMaterial.WARM_SIZE_M,
		EffectMaterial.WARM_LIFE_MS, 0.0, 0.0)
	if flash != null:
		flash.set_process(false)
	nodes.append(shot)
	return nodes


## Ends the shot now. Safe to call twice.
func stop() -> void:
	set_process(false)
	if not is_queued_for_deletion():
		queue_free()


## Milliseconds the shot has been alive — for the check.
func elapsed_ms() -> int:
	return int(roundf(_age_ms))


## How many tubes the beam's body holds (the core path and the helices), and how many flashes this shot drew — for the
## check.
func bolt_count() -> int:
	return _body_tubes


func flash_count() -> int:
	var count: int = 0
	for child: Node in get_children():
		if child is Flare:
			count += 1
	return count


## How many mesh instances the shot draws besides its flashes: the beam's two shells, the helix, the zaps' two shells and
## the sparks — for the check.
func part_count() -> int:
	var count: int = 0
	for child: Node in get_children():
		if child is MeshInstance3D and not child is Flare:
			count += 1
	return count


## The glow's and the core's hue as the shader reads them — for the check.
func tint_parameter() -> Variant:
	return _glow_material.get_shader_parameter(&"tint_colour") if _glow_material != null else null


func core_parameter() -> Variant:
	return _core_material.get_shader_parameter(&"core_colour") if _core_material != null else null


func _process(delta: float) -> void:
	# Tested before it is advanced, as the rail it replaces was (BeamEffect.as:53): drawn on the frame its time runs out.
	if _age_ms > _life_ms:
		stop()
		return
	_update()
	_age_ms += delta * 1000.0


## Sets the shot up: the line, the seed, the beam and its helices, the zaps' and the sparks' meshes, and the first build.
func _start(from_point: Vector3, to_point: Vector3, glow_tint: Color, core_tint: Color, at_surface: bool,
		life_ms: float) -> void:
	_tint = glow_tint
	_core_tint = core_tint
	_life_ms = life_ms
	_at_surface = at_surface
	_from = from_point
	_to = to_point
	var span: Vector3 = to_point - from_point
	_axis = span.normalized() if span.length_squared() > TrailQuad.PARALLEL_EPSILON else Vector3.FORWARD
	if span.length() < ENDS_M:
		_to = from_point + _axis * ENDS_M
	_length_m = _from.distance_to(_to)
	_side_u = _axis.cross(Vector3.UP)
	if _side_u.length_squared() < TrailQuad.PARALLEL_EPSILON:
		_side_u = _axis.cross(Vector3.RIGHT)
	_side_u = _side_u.normalized()
	_side_v = _axis.cross(_side_u).normalized()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_seed = int(rng.randi())
	var seed_value: float = float(_seed % 97)

	# The beam: one straight path, drawn twice (the glow first, so the core lies over it).
	var beam_mesh: ArrayMesh = ArrayMesh.new()
	var beam: TubeArrays = TubeArrays.new()
	beam.origin = _from
	var ends: float = minf(ENDS_M, _length_m * 0.45)
	beam.add_tube(PackedVector3Array([_from, _from + _axis * ends, _to - _axis * ends, _to]), 1.0, 0.0, 0.0, true)
	_commit(beam_mesh, beam)
	_core_material = _bolt_material(0.0, _style.core_radius_m, glow_tint, core_tint, seed_value, _style)
	_glow_material = _bolt_material(1.0, _style.glow_radius_m, glow_tint, core_tint, seed_value, _style)
	_glow_material.render_priority = 0
	_core_material.render_priority = 1
	_beam_shells.append(_add_instance(beam_mesh, _glow_material, "BeamGlow"))
	_beam_shells.append(_add_instance(beam_mesh, _core_material, "BeamCore"))

	# The helices: thin filaments on a screw round the same line, turned as a whole by [method _update].
	var helix_mesh: ArrayMesh = ArrayMesh.new()
	var helix: TubeArrays = TubeArrays.new()
	helix.origin = _from
	var span_m: float = minf(_length_m, HELIX_MAX_M)
	var steps: int = maxi(int(span_m / HELIX_STEP_M), 2)
	for k: int in maxi(_style.helices, 1):
		var points: PackedVector3Array = PackedVector3Array()
		points.resize(steps + 1)
		for i: int in steps + 1:
			var along: float = span_m * float(i) / float(steps)
			var theta: float = TAU * along / _style.helix_pitch_m + TAU * float(k) / float(maxi(_style.helices, 1))
			points[i] = _from + _axis * along + (_side_u * cos(theta) + _side_v * sin(theta)) * _style.helix_radius_m
		helix.add_tube(points, 1.0, 0.0, 0.0, true)
	_commit(helix_mesh, helix)
	_body_tubes = beam.tubes + helix.tubes
	_helix_material = _bolt_material(2.0, _style.helix_filament_m, glow_tint, core_tint, seed_value, _style)
	_helix_material.render_priority = 1
	_helix = _add_instance(helix_mesh, _helix_material, "BeamHelix")

	# The zaps: a mesh of short arcs, rebuilt on a step — the standard rail's alone.
	if _style.zaps:
		_start_zaps(glow_tint, core_tint)

	# The sparks: a mesh built once, moved by its shader.
	_spark_material = _spark_material_for(glow_tint, _style)
	_add_instance(_build_sparks(rng), _spark_material, "Sparks")


## The zaps' mesh, its two shells and the first set.
func _start_zaps(glow_tint: Color, core_tint: Color) -> void:
	_zap_mesh = ArrayMesh.new()
	_zap_core_material = _bolt_material(0.0, _style.core_radius_m * ZAP_RADIUS, glow_tint, core_tint, float(_seed % 89), _style)
	_zap_glow_material = _bolt_material(1.0, _style.zap_glow_radius_m, glow_tint, core_tint, float(_seed % 89), _style)
	_zap_glow_material.render_priority = 0
	_zap_core_material.render_priority = 1
	_zap_shells.append(_add_instance(_zap_mesh, _zap_glow_material, "ZapGlow"))
	_zap_shells.append(_add_instance(_zap_mesh, _zap_core_material, "ZapCore"))
	_rebuild_zaps(0)


## A mesh instance of [param mesh] with [param material], in world space at the beam's start (every mesh here is built
## relative to it, so that is where it sits, and a mesh instance's origin is inside the view when the beam starts there).
func _add_instance(mesh: ArrayMesh, material: ShaderMaterial, instance_name: String) -> MeshInstance3D:
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = instance_name
	instance.mesh = mesh
	instance.material_override = material
	instance.top_level = true
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	instance.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	# The vertex shaders push the surface out, and the sparks fly out, past the mesh's own bounds.
	instance.extra_cull_margin = 12.0
	instance.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(instance)
	instance.global_position = _from
	return instance


## Writes the animation for the current age (`BeamEffect.play`, BeamEffect.as:58-70, in a tube's terms): both layers widen
## by √t, the core is gone at half the life and the glow fades over all of it; the landing pulse; the helices turn; the
## clock the bands and the sparks read; and the zaps' step.
func _update() -> void:
	var share: float = clampf(_age_ms / LIFE_MS, 0.0, 1.0)
	var growth: float = GROWTH_FROM + (GROWTH_TO - GROWTH_FROM) * sqrt(share)
	var pulse: float = 1.0 + PULSE * exp(-_age_ms / PULSE_MS)
	var seconds: float = _age_ms * 0.001
	var core_strength: float = clampf(1.0 - share * CORE_FADE_SLOPE, 0.0, 1.0)
	var glow_strength: float = clampf(1.0 - share, 0.0, 1.0)
	_core_material.set_shader_parameter(&"radius", _style.core_radius_m * growth * pulse)
	_core_material.set_shader_parameter(&"strength", core_strength)
	_glow_material.set_shader_parameter(&"radius", _style.glow_radius_m * growth * (1.0 + 0.4 * (pulse - 1.0)))
	_glow_material.set_shader_parameter(&"strength", glow_strength)
	_helix_material.set_shader_parameter(&"strength", clampf(1.0 - share * 1.6, 0.0, 1.0))
	for material: ShaderMaterial in [_core_material, _glow_material, _helix_material]:
		material.set_shader_parameter(&"time", seconds)
	_beam_shells[1].visible = core_strength > 0.0
	_helix.visible = share < 0.625
	_helix.global_transform = Transform3D(Basis(_axis, _style.helix_turn_rad_s * seconds), _from)
	if _zap_mesh != null:
		var step: int = int(_age_ms / _style.zap_step_ms)
		if step != _zap_step:
			_rebuild_zaps(step)
		var zap_strength: float = pow(1.0 - share, 0.6) * (0.6 + 0.4 * _noise(float(step) * 1.3 + float(_seed % 89)))
		for material: ShaderMaterial in [_zap_core_material, _zap_glow_material]:
			material.set_shader_parameter(&"strength", zap_strength)
			material.set_shader_parameter(&"time", seconds)
	_spark_material.set_shader_parameter(&"shot_time", seconds)
	_spark_material.set_shader_parameter(&"strength", pow(1.0 - share, 0.4))
	_spark_material.set_shader_parameter(&"spark_end", LIFE_MS * 0.001 * 0.95)


## Builds the zaps for step [param step]: a few short jagged arcs off the beam at random points, off the muzzle and, when
## the line ended on the map, off the impact point. Seeded by the shot and the step, so a step is a fresh set.
func _rebuild_zaps(step: int) -> void:
	_zap_step = step
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = _seed ^ (step * 15485863 + 7)
	var body: TubeArrays = TubeArrays.new()
	body.origin = _from
	var lengths: Vector2 = _style.zap_length_m
	var count: int = clampi(roundi(float(_style.zap_min) + _length_m * _style.zap_per_m + rng.randf_range(-1.0, 1.0)),
		_style.zap_min, _style.zap_max)
	for i: int in count:
		var origin: Vector3 = _from + _axis * (rng.randf() * _length_m)
		var direction: Vector3 = _direction_from(_axis, rng.randf_range(_style.zap_angle.x, _style.zap_angle.y), rng.randf() * TAU)
		_add_arc(body, origin, direction, rng.randf_range(lengths.x, lengths.y), rng)
	for i: int in _style.muzzle_zaps:
		_add_arc(body, _from, _direction_from(_axis, rng.randf_range(0.3, 0.9), rng.randf() * TAU),
			rng.randf_range(lengths.x, lengths.y), rng)
	if _at_surface:
		for i: int in _style.impact_zaps:
			_add_arc(body, _to + (_side_u * rng.randf_range(-1.0, 1.0) + _side_v * rng.randf_range(-1.0, 1.0)) * 0.2,
				_direction_from(-_axis, rng.randf_range(0.2, 1.3), rng.randf() * TAU),
				rng.randf_range(lengths.x, lengths.y), rng)
	_zap_count = body.tubes
	_commit(_zap_mesh, body)


## One arc of [param length_m] from [param origin] along [param direction], jagged, tapering to nothing at its tip.
func _add_arc(body: TubeArrays, origin: Vector3, direction: Vector3, length_m: float, rng: RandomNumberGenerator) -> void:
	var side_u: Vector3 = direction.cross(Vector3.UP)
	if side_u.length_squared() < TrailQuad.PARALLEL_EPSILON:
		side_u = direction.cross(Vector3.RIGHT)
	side_u = side_u.normalized()
	var side_v: Vector3 = direction.cross(side_u).normalized()
	var path: PackedVector3Array = _jagged(origin, origin + direction * length_m, rng, side_u, side_v, _style.roughness)
	body.add_tube(path, 1.0, 0.0, 100.0 * rng.randf(), false)


## The sparks' mesh: [constant SPARKS_PER_M] a metre of the beam (a share of them near the muzzle, a share near the impact
## point), and a burst of [constant IMPACT_SPARKS] from the impact point when the line ended on the map, each with its
## own direction, speed, life and rhythm — see [constant SPARK_SHADER_BODY].
func _build_sparks(rng: RandomNumberGenerator) -> ArrayMesh:
	var mesh: ArrayMesh = ArrayMesh.new()
	var sparks: TubeArrays = TubeArrays.new()
	sparks.origin = _from
	var count: int = clampi(roundi(_length_m * _style.sparks_per_m), _style.sparks_min, _style.sparks_max)
	for i: int in count:
		var along: float = rng.randf() * _length_m
		if rng.randf() < 0.2:
			along = rng.randf() * minf(_length_m, 3.0)
		var direction: Vector3 = (_side_u * cos(rng.randf() * TAU) + _side_v * sin(rng.randf() * TAU)).normalized()
		direction = (direction * rng.randf_range(0.7, 1.0) + _axis * rng.randf_range(-0.4, 0.8)).normalized()
		_add_spark(sparks, _from + _axis * along, direction, rng, SPARK_START_S)
	if _at_surface:
		for i: int in _style.impact_sparks:
			var direction: Vector3 = _direction_from(-_axis, rng.randf_range(0.0, 1.3), rng.randf() * TAU)
			_add_spark(sparks, _to, direction, rng, 0.2)
	_commit(mesh, sparks)
	return mesh


## One spark thrown from [param head] along [param direction]: its length, speed, life, first throw (within
## [param start_s] seconds) and the gap before it is thrown again are drawn from [param rng].
func _add_spark(body: TubeArrays, head: Vector3, direction: Vector3, rng: RandomNumberGenerator, start_s: float) -> void:
	var life: float = rng.randf_range(_style.spark_life_s.x, _style.spark_life_s.y)
	body.add_spark(head, direction, rng.randf_range(_style.spark_length_m.x, _style.spark_length_m.y),
		rng.randf_range(_style.spark_speed.x, _style.spark_speed.y) / SPARK_SPEED_SCALE, rng.randf() * start_s / SPARK_TIME_SCALE,
		life / SPARK_TIME_SCALE, (life + rng.randf_range(_style.spark_gap_s.x, _style.spark_gap_s.y)) / SPARK_TIME_SCALE)


## Replaces [param mesh]'s one surface with [param body]'s arrays.
func _commit(mesh: ArrayMesh, body: TubeArrays) -> void:
	mesh.clear_surfaces()
	var surface: Array = []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = body.vertices
	surface[Mesh.ARRAY_NORMAL] = body.normals
	surface[Mesh.ARRAY_TEX_UV] = body.uvs
	surface[Mesh.ARRAY_COLOR] = body.colors
	surface[Mesh.ARRAY_INDEX] = body.indices
	if not body.tangents.is_empty():
		surface[Mesh.ARRAY_TANGENT] = body.tangents
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)


## One flare pair at [param point], [param size_m] across at its widest: the burst under the spiked flare.
func _flash(point: Vector3, push_m: float, size_m: float, rng: RandomNumberGenerator) -> void:
	Flare.play(self, 0.0, point, _tint, size_m * 0.6, size_m, FLASH_LIFE_MS, push_m, 0.0, _style.hot, _style.glow_value)
	var flare: Flare = Flare.play(self, 1.0, point, _tint, size_m, size_m * 1.5, FLASH_LIFE_MS * 0.8, push_m,
		FLARE_SPIN if rng.randf() < 0.5 else -FLARE_SPIN, _style.hot, _style.glow_value)
	if flare != null:
		flare.set_roll(rng.randf() * TAU)


## [param start] to [param end] as a lightning path: the segment halved level after level, every midpoint pushed sideways
## by [param roughness] of its segment along [param side_u] and [param side_v], in as many levels as take it down to
## [constant MIN_SEGMENT_M]. The ends stay where they are.
static func _jagged(start: Vector3, end: Vector3, rng: RandomNumberGenerator, side_u: Vector3, side_v: Vector3,
		roughness: float = ROUGHNESS) -> PackedVector3Array:
	var points: PackedVector3Array = PackedVector3Array([start, end])
	var length_m: float = start.distance_to(end)
	var levels: int = clampi(ceili(log(maxf(length_m / MIN_SEGMENT_M, 1.0)) / log(2.0)), 1, MAX_LEVELS)
	for _level: int in levels:
		var next: PackedVector3Array = PackedVector3Array()
		next.resize(points.size() * 2 - 1)
		for i: int in points.size() - 1:
			var a: Vector3 = points[i]
			var b: Vector3 = points[i + 1]
			var amplitude: float = roughness * a.distance_to(b)
			next[i * 2] = a
			next[i * 2 + 1] = (a + b) * 0.5 + (side_u * rng.randf_range(-1.0, 1.0) + side_v * rng.randf_range(-1.0, 1.0)) * amplitude
		next[next.size() - 1] = points[points.size() - 1]
		points = next
	return points


## A unit vector [param angle] radians off [param axis], turned [param roll] radians round it.
static func _direction_from(axis: Vector3, angle: float, roll: float) -> Vector3:
	var side: Vector3 = axis.cross(Vector3.UP)
	if side.length_squared() < TrailQuad.PARALLEL_EPSILON:
		side = axis.cross(Vector3.RIGHT)
	side = side.normalized()
	var up: Vector3 = axis.cross(side)
	return (axis * cos(angle) + (side * cos(roll) + up * sin(roll)) * sin(angle)).normalized()


## A pseudo-random 0..1 from [param x] — the zaps' flicker.
static func _noise(x: float) -> float:
	return fposmod(sin(x * 12.9898) * 43758.5453, 1.0)


## [param tint] scaled so its brightest channel is 1 — brightness comes from the shading, never from the tint.
static func _display_tint(tint: Color) -> Vector3:
	var peak: float = maxf(maxf(tint.r, tint.g), maxf(tint.b, 0.001))
	return Vector3(tint.r, tint.g, tint.b) / peak


## One tube shell's material: the shared shader, the reference's blend ("normal") and the frame's tone mapper, the two
## hues, the radius and the shell it is, and [param style]'s hot colour, glow value and bands (null: the standard rail's).
static func _bolt_material(glow_mode: float, radius_m: float, glow_tint: Color, core_tint: Color, seed_value: float,
		style: Style = null) -> ShaderMaterial:
	if _bolt_shader == null:
		_bolt_shader = EffectMaterial.make_shader(BOLT_SHADER_BODY)
	if style == null:
		style = Style.new()
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _bolt_shader
	EffectMaterial.configure(material, false)
	material.set_shader_parameter(&"tint_colour", _display_tint(glow_tint) * style.glow_value)
	material.set_shader_parameter(&"core_colour", _display_tint(core_tint) * style.core_value)
	material.set_shader_parameter(&"hot_colour", Vector3(style.hot.r, style.hot.g, style.hot.b))
	material.set_shader_parameter(&"band_amount", style.band_amount)
	material.set_shader_parameter(&"band_freq", style.band_freq)
	material.set_shader_parameter(&"band_speed", style.band_speed)
	material.set_shader_parameter(&"band_shape", float(style.band_shape))
	material.set_shader_parameter(&"glow_mode", glow_mode)
	material.set_shader_parameter(&"radius", radius_m)
	material.set_shader_parameter(&"min_pixels", MIN_CORE_PIXELS)
	material.set_shader_parameter(&"seed", seed_value)
	material.set_shader_parameter(&"fade_distance", SOFT_ATTENUATION_M if GraphicsSettings.soft_particles_enabled() else 0.0)
	return material


## The sparks' material: the sparks' shader, the blend, the hue and the constants the vertex shader decodes the mesh with.
static func _spark_material_for(tint: Color, style: Style = null) -> ShaderMaterial:
	if _spark_shader == null:
		_spark_shader = EffectMaterial.make_shader(SPARK_SHADER_BODY)
	if style == null:
		style = Style.new()
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _spark_shader
	EffectMaterial.configure(material, false)
	material.set_shader_parameter(&"tint_colour", _display_tint(tint) * style.glow_value)
	material.set_shader_parameter(&"hot_colour", Vector3(style.spark_hot.r, style.spark_hot.g, style.spark_hot.b))
	material.set_shader_parameter(&"radius", style.spark_radius_m)
	material.set_shader_parameter(&"gravity", style.spark_gravity)
	material.set_shader_parameter(&"speed_scale", SPARK_SPEED_SCALE)
	material.set_shader_parameter(&"time_scale", SPARK_TIME_SCALE)
	material.render_priority = 2
	return material


## The style of [param effect_id] — a railgun shot effect's profile id (`gold`, `darkness`, …); the standard [Style]
## (the constants) for `standard`, an empty id or one without its own entry in [constant STYLES].
static func style_for(effect_id: String) -> Style:
	var style: Style = Style.new()
	var overrides: Dictionary = STYLES.get(effect_id, {})
	for key: String in overrides:
		style.set(key, overrides[key])
	style.id = effect_id if STYLES.has(effect_id) else "standard"
	return style


## Everything one shot's look is built from. The defaults are the constants above — the standard rail; [constant STYLES]
## overrides them per shot effect. `glow_tint` / `core_tint` replace the hues the weapon passes when their alpha is not 0;
## `hot` is what every part ramps to at its centre (white, or black for the abyss), `spark_hot` the sparks' own, and
## `glow_value` darkens the glow shell's hue (1 = the hue at its brightest channel).
class Style extends RefCounted:
	var id: String = "standard"
	var glow_tint: Color = Color(0, 0, 0, 0)
	var core_tint: Color = Color(0, 0, 0, 0)
	var hot: Color = Color.WHITE
	var spark_hot: Color = Color.WHITE
	var glow_value: float = 1.0
	## The core's hue scaled the same way (the abyss's dark grey rim), and whether the shot has zaps at all.
	var core_value: float = 1.0
	var zaps: bool = true
	## The muzzle, impact and contact flashes' size, a share of the standard ones.
	var flash_scale: float = 1.0
	var core_radius_m: float = CORE_RADIUS_M
	var glow_radius_m: float = GLOW_RADIUS_M
	var helices: int = HELICES
	var helix_radius_m: float = HELIX_RADIUS_M
	var helix_filament_m: float = HELIX_FILAMENT_M
	var helix_pitch_m: float = HELIX_PITCH_M
	var helix_turn_rad_s: float = HELIX_TURN_RAD_S
	var zap_step_ms: float = ZAP_STEP_MS
	var zap_min: int = ZAP_MIN
	var zap_max: int = ZAP_MAX
	var zap_per_m: float = ZAP_PER_M
	var zap_length_m: Vector2 = ZAP_LENGTH_M
	var zap_angle: Vector2 = ZAP_ANGLE
	var muzzle_zaps: int = MUZZLE_ZAPS
	var impact_zaps: int = IMPACT_ZAPS
	var zap_glow_radius_m: float = ZAP_GLOW_RADIUS_M
	var roughness: float = ROUGHNESS
	var sparks_min: int = SPARKS_MIN
	var sparks_max: int = SPARKS_MAX
	var sparks_per_m: float = SPARKS_PER_M
	var impact_sparks: int = IMPACT_SPARKS
	var spark_length_m: Vector2 = SPARK_LENGTH_M
	var spark_speed: Vector2 = SPARK_SPEED
	var spark_life_s: Vector2 = SPARK_LIFE_S
	var spark_gap_s: Vector2 = SPARK_GAP_S
	var spark_radius_m: float = SPARK_RADIUS_M
	var spark_gravity: float = SPARK_GRAVITY
	var band_amount: float = 0.12
	var band_freq: float = 2.3
	var band_speed: float = 40.0
	## The inner stripe's pattern ([constant BOLT_SHADER_BODY] `stripe`): 0 the standard sine bands.
	var band_shape: int = 0
	var muzzle_flash_m: float = MUZZLE_FLASH_M
	var impact_flash_m: float = IMPACT_FLASH_M


## The arrays of one mesh of tubes — every path of a set appended to the same arrays, so a set is one surface.
class TubeArrays extends RefCounted:
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	## Only a set of sparks has these: the flight direction of each vertex's spark, four floats a vertex (xyz, then 1).
	var tangents: PackedFloat32Array = PackedFloat32Array()
	## How many tubes have been added.
	var tubes: int = 0
	## The point every vertex is written relative to — the mesh sits there, so a mesh instance's origin is where the beam starts.
	var origin: Vector3 = Vector3.ZERO

	## Appends a tube round [param points]. Per vertex: the centre point, the outward direction (a ring that is parallel
	## transported along the path, so it does not twist), the radius share in UV.x — [param radius_scale], pinched to
	## nothing at both ends when [param both_ends], else tapering from the root to nothing at the tip — the distance along
	## the path plus [param along_offset] in UV.y, and [param burn_bias] in COLOR.r.
	func add_tube(points: PackedVector3Array, radius_scale: float, burn_bias: float, along_offset: float, both_ends: bool) -> void:
		var count: int = points.size()
		if count < 2:
			return
		tubes += 1
		var sides: int = ZapShot.SIDES
		var along: PackedFloat32Array = PackedFloat32Array()
		along.resize(count)
		var total: float = 0.0
		for i: int in count:
			if i > 0:
				total += points[i].distance_to(points[i - 1])
			along[i] = total
		var base: int = vertices.size()
		vertices.resize(base + count * sides)
		normals.resize(base + count * sides)
		uvs.resize(base + count * sides)
		colors.resize(base + count * sides)
		var first_tangent: Vector3 = (points[1] - points[0]).normalized()
		var reference: Vector3 = Vector3.UP if absf(first_tangent.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
		var ring_normal: Vector3 = (reference - first_tangent * reference.dot(first_tangent)).normalized()
		var burn_colour: Color = Color(burn_bias, 0.0, 0.0, 1.0)
		for i: int in count:
			var tangent: Vector3 = (points[mini(i + 1, count - 1)] - points[maxi(i - 1, 0)]).normalized()
			ring_normal = (ring_normal - tangent * ring_normal.dot(tangent)).normalized()
			var binormal: Vector3 = tangent.cross(ring_normal)
			var taper: float
			if both_ends:
				taper = minf(minf(along[i], total - along[i]) / ZapShot.ENDS_M, 1.0)
			else:
				taper = pow(maxf(1.0 - along[i] / maxf(total, 0.001), 0.0), 0.8)
			taper *= radius_scale
			for s: int in sides:
				var angle: float = TAU * float(s) / float(sides)
				var slot: int = base + i * sides + s
				vertices[slot] = points[i] - origin
				normals[slot] = ring_normal * cos(angle) + binormal * sin(angle)
				uvs[slot] = Vector2(taper, along[i] + along_offset)
				colors[slot] = burn_colour
		var first_index: int = indices.size()
		indices.resize(first_index + (count - 1) * sides * 6)
		var write: int = first_index
		for i: int in count - 1:
			for s: int in sides:
				var a: int = base + i * sides + s
				var b: int = base + i * sides + (s + 1) % sides
				var c: int = base + (i + 1) * sides + s
				var d: int = base + (i + 1) * sides + (s + 1) % sides
				indices[write] = a
				indices[write + 1] = c
				indices[write + 2] = b
				indices[write + 3] = b
				indices[write + 4] = c
				indices[write + 5] = d
				write += 6

	## Appends one spark: a tube of two rings of four sides, [param head] and [param head] − [param direction] ×
	## [param length_m], the head at full radius and the tail at none. [param speed], [param first], [param life] and
	## [param period] are already shares of the shader's scales and go into COLOR; [param direction] goes into TANGENT.
	func add_spark(head: Vector3, direction: Vector3, length_m: float, speed: float, first: float, life: float,
			period: float) -> void:
		tubes += 1
		var sides: int = 4
		var side: Vector3 = direction.cross(Vector3.UP)
		if side.length_squared() < 0.000001:
			side = direction.cross(Vector3.RIGHT)
		side = side.normalized()
		var up: Vector3 = direction.cross(side)
		var base: int = vertices.size()
		var colour: Color = Color(clampf(speed, 0.0, 1.0), clampf(first, 0.0, 1.0), clampf(life, 0.0, 1.0), clampf(period, 0.0, 1.0))
		for ring: int in 2:
			var centre: Vector3 = head if ring == 0 else head - direction * length_m
			for s: int in sides:
				var angle: float = TAU * float(s) / float(sides)
				vertices.append(centre - origin)
				normals.append(side * cos(angle) + up * sin(angle))
				uvs.append(Vector2(1.0 if ring == 0 else 0.0, 0.0))
				colors.append(colour)
				tangents.append(direction.x)
				tangents.append(direction.y)
				tangents.append(direction.z)
				tangents.append(1.0)
		for s: int in sides:
			var a: int = base + s
			var b: int = base + (s + 1) % sides
			var c: int = base + sides + s
			var d: int = base + sides + (s + 1) % sides
			indices.append_array(PackedInt32Array([a, b, c, b, d, c]))


## A camera-facing quad that pops from one size to another and fades, drawn entirely by its shader: a hot core, a halo
## and — for the flare — spikes, from formulas, so it has no resolution. Self-freeing.
class Flare extends MeshInstance3D:
	## The shader body, under [constant EffectMaterial.SHADER_HEADER]: the shape is a ramp from the tint at the soft edge to
	## white at the hot centre, like the beam's. `ray_amount` is 0 for the burst and 1 for the flare.
	const SHADER_BODY: String = """
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 tint_colour = vec3(1.0);
uniform vec3 hot_colour = vec3(1.0);
uniform float ray_amount = 1.0;
uniform float strength = 1.0;
// Metres of proximity fade; 0 switches the fade off (the player's soft-particles setting).
uniform float fade_distance = 0.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float core = exp(-r * r * 26.0);
	float halo = exp(-r * 4.2) * 0.5;
	float spikes = pow(abs(cos(a * 3.0)), 48.0) * exp(-r * 3.0) * 1.2 + pow(abs(cos(a * 2.0 + 0.7)), 80.0) * exp(-r * 4.5) * 0.8;
	float shape = clamp(core + halo + spikes * ray_amount, 0.0, 1.0) * (1.0 - smoothstep(0.7, 1.0, r));
	vec3 display_rgb = mix(tint_colour, hot_colour, smoothstep(0.25, 0.9, shape));
	float alpha = shape * strength;
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	vec4 fx = fx_composite(display_rgb, alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""

	static var _shader: Shader = null
	## The shared unit quad every flash draws.
	static var _quad: QuadMesh = null

	var _point: Vector3 = Vector3.ZERO
	var _push_m: float = 0.0
	var _age_ms: float = 0.0
	var _life_ms: float = 1.0
	var _size_from: float = 1.0
	var _size_to: float = 1.0
	var _spin: float = 0.0
	var _roll: float = 0.0
	var _material: ShaderMaterial = null

	## A flash at [param point] under [param parent], growing from [param size_from] to [param size_to] metres across over
	## [param life_ms] and fading as it does, spinning [param spin] radians a second, drawn [param push_m] towards the
	## camera; [param ray_amount] 0 is the soft burst, 1 the spiked flare.
	static func play(parent: Node3D, ray_amount: float, point: Vector3, tint: Color, size_from: float, size_to: float,
			life_ms: float, push_m: float, spin: float, hot: Color = Color.WHITE, value: float = 1.0) -> Flare:
		if parent == null:
			return null
		if _shader == null:
			_shader = EffectMaterial.make_shader(SHADER_BODY)
		if _quad == null:
			_quad = QuadMesh.new()
			_quad.size = Vector2.ONE
		var flash: Flare = Flare.new()
		flash.name = "ZapFlash"
		flash._point = point
		flash._push_m = push_m
		flash._life_ms = maxf(life_ms, 1.0)
		flash._size_from = size_from
		flash._size_to = size_to
		flash._spin = spin
		flash._material = ShaderMaterial.new()
		flash._material.shader = _shader
		EffectMaterial.configure(flash._material, false)
		flash._material.set_shader_parameter(&"ray_amount", ray_amount)
		flash._material.set_shader_parameter(&"tint_colour", ZapShot._display_tint(tint) * value)
		flash._material.set_shader_parameter(&"hot_colour", Vector3(hot.r, hot.g, hot.b))
		flash._material.set_shader_parameter(&"fade_distance",
			ZapShot.SOFT_ATTENUATION_M if GraphicsSettings.soft_particles_enabled() else 0.0)
		flash.mesh = _quad
		flash.material_override = flash._material
		flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flash.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		flash.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
		# Driven per rendered frame, so it must not also be interpolated between physics ticks.
		flash.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		parent.add_child(flash)
		flash._apply()
		return flash

	## The roll the flash starts with, radians.
	func set_roll(roll: float) -> void:
		_roll = roll
		_apply()

	func _process(delta: float) -> void:
		if _age_ms >= _life_ms:
			queue_free()
			return
		_age_ms += delta * 1000.0
		_apply()

	## The size, the opacity and the placement for the current age: eased out, so it pops and then lingers.
	func _apply() -> void:
		var share: float = clampf(_age_ms / _life_ms, 0.0, 1.0)
		var eased: float = 1.0 - (1.0 - share) * (1.0 - share)
		var size_m: float = lerpf(_size_from, _size_to, eased)
		_material.set_shader_parameter(&"strength", (1.0 - share) * (1.0 - share))
		if not is_inside_tree():
			return
		var camera: Camera3D = get_viewport().get_camera_3d()
		var place: Vector3 = _point
		var facing: Basis = Basis.IDENTITY
		if camera != null:
			var to_camera: Vector3 = camera.global_position - _point
			if to_camera.length_squared() > TrailQuad.PARALLEL_EPSILON:
				place += to_camera.normalized() * _push_m
			# The quad's normal is local +Z and a camera looks down its own −Z, so the camera's basis turns it back toward it.
			facing = camera.global_basis
		var turned: Basis = facing * Basis(Vector3.BACK, _roll + _spin * _age_ms * 0.001)
		global_transform = Transform3D(turned * size_m, place)
