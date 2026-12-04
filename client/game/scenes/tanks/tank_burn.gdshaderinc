// The vulcan's burn, drawn procedurally on a tank: included by tank_paint, tank_track and tank_barrel so
// every surface of the tank burns together (docs/WEAPONS_SPEC.md §2.8).
//
// The vulcan's OWN overheat only (lead ruling B3/D1 of the RSC port: the vulcan is not in RSC, so its burn keeps this
// DEST look with [TankBurnEffect]). A firebird's heat and a freeze's cold are RSC's TankSkin colour transform instead
// (tank_instance.gdshaderinc), and the supply highlight that used to live here is there too.
//
// Ported vs owner-directed. The vulcan's reference is TankiVerse's client, not RSC's (the vulcan is not an RSC turret):
// it tints the meshes with a ColorTransform that TankSkin eases toward the server's `change_temperature_tank` value
// (client-main alternativa/tanks/vehicles/tanks/TankSkin.as:47-51, :308-336; TankModel.as:1905 negates it):
// at the vulcan's 0.5 that is R x1.1 - 20, G x1.0 - 30, B x0.9 - 35 on a 0..255 scale, a DARKER, warmer tank
// and nothing else. burn_albedo() keeps that shift (BURN_ORIGINAL_TINT). Everything else here -- the charred
// patches, the glowing hot spots that flicker and creep upward -- is the owner's request ("it must look like
// the tank is really burning"), not something the reference has.
//
// How it is built. `burn_amount` (0..1, per MeshInstance3D) only moves two coverage thresholds through a
// fixed, spatially coherent IGNITION ORDER: a 3D value noise of the part's own model-space position, pulled
// toward the part's hot zone. A fragment that is early in the order is scorched first and glows first, so
// the patches grow from a few spots instead of the whole tank fading to red. Coverage is linear in the
// amount by construction (measured on the real meshes, see the report), so the look follows whatever ramp
// the CPU uses for `burn_amount`, slow or fast, in and out.
//
// Rules this file keeps because Godot 4.7 enforces them:
//   * a varying can only be ASSIGNED in vertex(), never in a helper: every includer writes
//     `burn_local = VERTEX; burn_normal = NORMAL;` itself, and reads them in fragment() and PASSES them in;
//   * instance uniforms are read in fragment() and passed in too (godotengine/godot #60280, #104567);
//   * ALPHA is never read or written: that would move the material to the transparent pipeline, and the
//     shaft's hull fade (GeometryInstance3D.transparency) rides on ALPHA's default of 1 - transparency;
//   * no discard (it makes the depth pre-pass useless for every surface of the shader), no derivatives.

// --- per-tank state --------------------------------------------------------------------------------------

// 0 = untouched, 1 = fully burning; PlayerTank writes it on Body, Barrel, TrackL and TrackR of both roots.
// The materials are shared by every tank on the map, so it can only be an instance uniform.
instance uniform float burn_amount = 0.0;
// Optional: a per-tank offset (any float, e.g. hash(player id) * 100) so two burning tanks of one model do not
// wear the same patches. 0 = every tank alike.
instance uniform float burn_seed = 0.0;

// --- model-space position and normal ----------------------------------------------------------------------
// Set in each includer's vertex(); the noise is sampled at the MODEL-space position, so it is glued to the mesh
// and cannot swim when the tank drives, turns or its turret yaws.
varying vec3 burn_local;
varying vec3 burn_normal;

// --- tunables (all in metres / seconds / radiance; ACES at exposure 1.2, no glow -- see the report) ---------
const vec3 BURN_LUMA = vec3(0.2126, 0.7152, 0.0722);
// 1 = keep the original's darker/warmer shift underneath the char, 0 = drop it.
const float BURN_ORIGINAL_TINT = 1.0;
// How fast the patches creep up the model, m/s.
const float BURN_PATCH_DRIFT = 0.02;
// The flame field: noise cells per metre (x, y, z) -- tall thin tongues -- and how fast they rise (field units/s).
const vec3 BURN_FLAME_FREQ = vec3(6.5, 2.8, 6.5);
const float BURN_FLAME_RISE = 1.2;
// How far the flame field (0..1, ~uniform) pushes the glow edge, in ignition-order units.
const float BURN_FLAME_AMP = 0.36;
// Amount at which scorching / glowing start (the first flicker of char is visible almost at once).
const float BURN_CHAR_START = 0.03;
const float BURN_GLOW_START = 0.12;
// The hottest place of a part is scorched within this fraction of the order (1 = no zone at all).
const float BURN_ZONE_PULL = 0.30;
// Top-facing surfaces catch fire more than side faces: weight of a vertical wall relative to a roof. A part
// whose bias is 1 (the barrel: a hot tube, not a deck) weighs every side alike.
const float BURN_SIDE_WEIGHT = 0.20;
// GLOW is kept to the hot zone: outside it a fragment needs this much more reach to glow, which only the barrel
// ever has. Without it a fifth of the whole tank glowed in blotches, which read as lava camouflage, not a fire
// (first render, 2026-09-22). Inside the zone, the glow takes this share of the order at most.
const float BURN_GLOW_OUTSIDE = 0.55;
const float BURN_GLOW_ZONE_SHARE = 0.75;
// Ragged edges: one fine octave (cells per metre) moves the ignition order by up to +-BURN_EDGE_ROUGH / 2.
const float BURN_EDGE_FREQ = 14.0;
const float BURN_EDGE_ROUGH = 0.14;
// Widths of the soft edges, in ignition-order units (about 4 cm per 0.1 on the real meshes).
const float BURN_SOOT_SPAN = 0.45;
const float BURN_GLOW_EDGE = 0.05;
const float BURN_HEAT_SPAN = 0.30;
// Radiance of the red channel of a glowing patch at heat k = 0 and k = 1, and its hue at both ends. ACES at
// exposure 1.2 / white 1.0 with no glow turns these into #660001 (k = 0), #e25214 (0.5), #ff8d2d (0.7),
// #ffd061 (1.0): dark ember -> red -> orange -> amber. Do not go past ~1.5: ACES just washes it to pale yellow.
const float BURN_GLOW_MIN = 0.10;
const float BURN_GLOW_MAX = 1.25;
const vec3 BURN_FIRE_COLD = vec3(1.0, 0.06, 0.004);
const vec3 BURN_FIRE_HOT = vec3(1.0, 0.22, 0.02);
// The dull red the paint right around a hot spot radiates (radiance), and how far round it reaches, in
// ignition-order units. Only there: a dull red over every scorched patch turned the whole hull maroon
// (second render, 2026-09-22), which is the flat "red on the whole model" the owner asked to lose.
const vec3 BURN_RADIANT = vec3(0.03, 0.0025, 0.0);
const float BURN_NEAR_SPAN = 0.12;

// --- noise: 3D value noise on a float hash, cheap and identical on every GPU that has fract() ---------------

// Dave Hoskins' "hash without sine": no sin(), so no precision cliff; lattice coordinates here stay below ~100.
float burn_hash(vec3 p) {
	vec3 q = fract(p * 0.1031);
	q += vec3(dot(q, q.zyx + 31.32));
	return fract((q.x + q.y) * q.z);
}

float burn_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = burn_hash(i);
	float n100 = burn_hash(i + vec3(1.0, 0.0, 0.0));
	float n010 = burn_hash(i + vec3(0.0, 1.0, 0.0));
	float n110 = burn_hash(i + vec3(1.0, 1.0, 0.0));
	float n001 = burn_hash(i + vec3(0.0, 0.0, 1.0));
	float n101 = burn_hash(i + vec3(1.0, 0.0, 1.0));
	float n011 = burn_hash(i + vec3(0.0, 1.0, 1.0));
	float n111 = burn_hash(i + vec3(1.0, 1.0, 1.0));
	return mix(mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
			mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y), f.z);
}

// Two octaves, mean 0.5, standard deviation 0.137 (measured); smoothstep(0.22, 0.78, .) makes it ~uniform.
float burn_fbm(vec3 p) {
	return burn_noise(p) * 0.65 + burn_noise(p * 2.13 + vec3(17.1, 3.7, 9.2)) * 0.35;
}

// --- the look ------------------------------------------------------------------------------------------------

// pos, nrm : model-space position (metres) and normal, from the varyings (read them in fragment()).
// amount   : burn_amount.
// env      : x = TIME, y = detail 0..1 (1 near the camera, 0 far: turns the flame flicker off where it would
//            shimmer), z = burn_seed.
// bias     : how hot this part gets, 0..1 (barrel 1.0 ... tracks 0.15).
// zone     : x, y = model-space z where the hot zone starts / is complete (y < x is fine: the front of the
//            turret), z = weight of the zone, w = noise cells per metre of the patch field.
// returns  : x = soot depth 0..1 (0 = outside a scorched patch), y = glow 0..1, z = heat of the glow 0..1,
//            w = how close the fragment is to a glowing patch 0..1 (the dull red that surrounds one).
vec4 burn_masks(vec3 pos, vec3 nrm, float amount, vec3 env, float bias, vec4 zone) {
	float a = clamp(amount, 0.0, 1.0);
	// How much of the ignition order has been reached: char first, glow later, and never all of it on a
	// cool part (tracks) -- linear in the amount.
	float reach_char = mix(0.10, 0.85, bias) * clamp((a - BURN_CHAR_START) / (1.0 - BURN_CHAR_START), 0.0, 1.0);
	float reach_glow = mix(0.05, 0.85, bias * bias) * clamp((a - BURN_GLOW_START) / (1.0 - BURN_GLOW_START), 0.0, 1.0);

	// The ignition order: an (almost) uniform rank per fragment, 0 = first to catch.
	vec3 q = vec3(pos.x + env.z * 13.7, pos.y - env.x * BURN_PATCH_DRIFT, pos.z + env.z * 7.3) * zone.w;
	float rank = smoothstep(0.22, 0.78, burn_fbm(q));
	// Pulled toward the hot zone (rear deck of a hull, muzzle end of the turret) and toward the roof.
	float zt = clamp((pos.z - zone.x) / (zone.y - zone.x), 0.0, 1.0);
	float top = clamp(nrm.y / max(length(nrm), 0.0001), 0.0, 1.0);
	float side_weight = mix(BURN_SIDE_WEIGHT, 1.0, bias * bias);
	float hot = zt * zt * (3.0 - 2.0 * zt) * mix(side_weight, 1.0, top) * zone.z;
	// Ragged edges: a fine octave, faded out with distance like the flames.
	float fine = burn_noise(vec3(pos.x + env.z * 3.3, pos.y, pos.z + env.z * 1.7) * BURN_EDGE_FREQ);
	rank = clamp(rank + (fine - 0.5) * BURN_EDGE_ROUGH * env.y, 0.0, 1.0);
	// Char spreads from the zone outward over the whole part; glow stays inside the zone.
	float rank_char = rank * mix(1.0, BURN_ZONE_PULL, hot);
	float rank_glow = rank * mix(1.0, BURN_GLOW_ZONE_SHARE, hot) + (1.0 - hot) * BURN_GLOW_OUTSIDE;

	// The flame field: tall thin cells scrolling up the model make the glow edge lick and flicker.
	vec3 f = vec3(pos.x + env.z * 5.1, pos.y, pos.z) * BURN_FLAME_FREQ;
	f.y -= env.x * BURN_FLAME_RISE;
	float flame = mix(0.5, smoothstep(0.22, 0.78, burn_fbm(f)), env.y);
	float rank_f = max(rank_glow - (flame - 0.5) * BURN_FLAME_AMP, 0.0);

	float soot_depth = smoothstep(0.0, BURN_SOOT_SPAN, reach_char - rank_char);
	float glow = smoothstep(0.0, BURN_GLOW_EDGE, reach_glow - rank_f);
	float heat = clamp((reach_glow - rank_f) / BURN_HEAT_SPAN, 0.0, 1.0) * mix(0.7, 1.3, flame);
	float near = smoothstep(-BURN_NEAR_SPAN, 0.0, reach_glow - rank_f) * step(0.0001, reach_glow);
	return vec4(soot_depth, glow, clamp(heat, 0.0, 1.0), near);
}

// The paint after the burn. Only ever called with amount > 0 (the includers gate on it), so an untouched tank is
// bit-identical to before.
vec3 burn_albedo(vec3 rgb, float amount, vec4 m) {
	float a = clamp(amount, 0.0, 1.0);
	// The original's own heat shift, on the displayed (gamma) values like Flash's ColorTransform.
	float t = a * BURN_ORIGINAL_TINT;
	vec3 g = pow(max(rgb, vec3(0.0)), vec3(1.0 / 2.2));
	g = clamp(g * mix(vec3(1.0), vec3(1.1, 1.0, 0.9), t) - t * vec3(20.0, 30.0, 35.0) / 255.0, vec3(0.0), vec3(1.0));
	rgb = pow(g, vec3(2.2));
	// Char: brown scorch at the edge of a patch, black soot inside it; the paint's own light/dark structure
	// (its luminance) is kept so panel lines and baked AO still read through the soot.
	float luma = dot(rgb, BURN_LUMA);
	vec3 scorch = vec3(luma) * vec3(0.62, 0.52, 0.44);
	vec3 soot = vec3(luma * 0.25) * vec3(1.0, 0.94, 0.88);
	vec3 burnt = mix(scorch, soot, smoothstep(0.30, 0.90, m.x));
	return mix(rgb, burnt, smoothstep(0.0, 0.25, m.x) * 0.75);
}

// The glow. Added after lighting, so a hot spot shines on the dark side and at night; a hotter spot is also a
// yellower one, which is ACES's own hue skew doing half of the work.
vec3 burn_emission(float amount, vec4 m) {
	float a = clamp(amount, 0.0, 1.0);
	float k = m.z;
	vec3 fire = mix(BURN_FIRE_COLD, BURN_FIRE_HOT, k) * mix(BURN_GLOW_MIN, BURN_GLOW_MAX, k * k);
	return fire * m.y + BURN_RADIANT * (m.w * a);
}
