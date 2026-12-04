class_name WeaponLights
extends RefCounted
## The flash of light a shot throws, transcribed from `server-main/sfx/sfx_data.json`
## (docs/WEAPONS_SPEC.md §3.3-§3.4) — every row of it. One lookup per effect: the muzzle light when
## the gun goes off, the explosion light where the shot lands, the flicker a stream weapon loops
## while its trigger is held, isida's start / loop / beam curves.
##
## Keys are the file's own `turret` strings, byte for byte — `"<turretId>_m<N>_<event>"`, as in
## `smoky_m0_muzzle`, plus the one row keyed without either (`tank_explosion`). That is not a
## convention this port invented: the original builds the key by concatenation at the call site
## (`data[turretId + "_muzzle"]`, `models/sfx/LightDataManager.as:39-53`), so keeping the spelling
## identical is what makes adding a skin a data edit. The turret ids are therefore the SOURCE's
## spellings — `flamethrower` for the garage's firebird, `frezee` for freeze, `snowman` for hammer
## (weapon_catalog.gd ASSET_IDS) — and [method loop_ids_for] takes the same.
##
## The file has 187 rows. `LightDataManager.init` splits them into two tables (:20-36): every row
## whose id begins `bonus_` goes to a colour-only table (:23-26, nine rows, no keyframes) and the
## other 178 become `LightAnimation`s. [constant ANIMATIONS] is the second table and
## [constant BONUS_COLORS] the first; 178 + 9 = 187, nothing dropped.
##
## The original's playback, which [WeaponLight] reproduces: `AnimatedLightEffect.init` gives the
## light a lifetime of `LightAnimation.getLiveTime()` — the **last keyframe's time in milliseconds**
## (`models/sfx/AnimatedLightEffect.as:37`, `LightAnimation.as:183-186`) — then `updateByTime`
## finds the fractional keyframe index for the current time (`:60-88`) and lerps intensity and both
## attenuations as plain numbers and colour **per channel in 0..1 space** between the two
## neighbouring keyframes (`:42-58`, `:115-132`). It also time-warps the curve onto whatever
## lifetime the caller asks for (`scale = time[last] / timeToLive`, `:151-159`); the railgun's charge
## light is the one weapon light that asks (RailgunSFXModel.as:122, the 600 ms `_muzzle` curve over
## the 1200 ms charge), so `duration_ms` below is the curve's own length and [method WeaponLight.play_over]
## exists for that one case.
##
## Every id the file has is here, so [method has_animation] answers false only for an id the original
## itself had nothing for. That is the right answer for a skin: eighteen skin turret ids have a model
## and no effect data at all in the original, and the original would have null-dereferenced on their
## first shot (00_PORT_SPEC §8 G-4). An unknown id is therefore not an anomaly and pushes nothing.

## Tanki distances are centimetres, here as everywhere else (TankiSpace, and the same constant in
## [BonusAssets]). The json's `attenuationBegin` / `attenuationEnd` are centimetres, so
## [method animation] divides by 100 and every distance it returns is metres.
const UNITS_TO_METERS: float = 0.01

# --- The json's own keyframe field names ---------------------------------------------------------
# `LightDataManager.init` reads exactly these five off each keyframe object and hands them to
# `LightingEffectRecord` in this order (LightDataManager.as:33).

## `attenuationBegin` — centimetres; how far the light holds full brightness.
const KEY_ATTENUATION_BEGIN: String = "attenuationBegin"
## `attenuationEnd` — centimetres; where it has fallen to nothing, i.e. the light's radius.
const KEY_ATTENUATION_END: String = "attenuationEnd"
## `color` — a 24-bit `0xRRGGBB`, written in the file as a decimal integer.
const KEY_COLOR: String = "color"
## `intensity` — the light's brightness. 0..1 in every row but one: `tank_explosion` peaks at 1.2.
const KEY_INTENSITY: String = "intensity"
## `time` — the keyframe's own time in milliseconds, 0 for the first.
const KEY_TIME: String = "time"

## `"<turretId>_m<N>_<event>"` -> its keyframes, in file order, each one the json object
## **verbatim**: the file's own field names, its own values, centimetres and all. Nothing is
## converted here — [method animation] does that, once, on the way out.
##
## Source: `server-main/sfx/sfx_data.json`, the `data` array, all 178 rows that carry an
## `animation` — generated from the file, in the file's order, so the line numbers ascend. The
## `sfx_data.json:N` beside each entry is that entry's own `"turret"` line. Colours are written in
## hex for legibility with the file's decimal literal beside them in the comment; they are the same
## number. One value in the table is not the file's, and it says so where it stands
## (`shaft_m2_explosion`).
##
## Rows come in four shapes (counted off the file, 126 + 13 + 26 + 13 = 178): 126 two-keyframe
## ramps; 13 single keyframes (the `_shot` rows of twins, twinsxt, ricochet and snowman — a light
## with no length of its own, meant to be held for as long as the caller says); 26 three-keyframe
## pulses (isida's `_loop` and `_beam` rows, and `tank_explosion`); and 13 five-keyframe flicker
## loops (the `_shot` rows of flamethrower, flamethrowerhw, frezee and vulcan).
##
## Read-only at runtime, because a `const` Dictionary is.
const ANIMATIONS: Dictionary = {
	# ------------------------------------------------------------------------------------------------
	# SMOKY — SmokySFXModel.as:136 plays `_muzzle` at the barrel and :149 `_explosion` where the shot
	# landed (docs/WEAPONS_SPEC.md §3.3). smoky_m0_explosion is the one smoky row whose colour moves:
	# 0xFF7518 at t=0 becomes 0xFCDD76 at t=900, ported as written (§3.3 ⚠ — plausible as authored,
	# unlike A-8 below). Muzzles snuff out by collapsing the radius 5.00 m -> 0.02 m rather than fading.
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:4 — 250 ms, 2 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.9 -> 0.0; radius 5.00 -> 0.02 m
	"smoky_m0_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFCDD76, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCDD76, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:23 — 900 ms, 2 keyframes; 0xFF7518 (16741656) -> 0xFCDD76 (16571766)
	#   intensity 1.0 -> 0.0; radius 9.00 -> 9.00 m
	"smoky_m0_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 900, "color": 0xFF7518, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 900, "color": 0xFCDD76, "intensity": 0.0, "time": 900},
	],
	# sfx_data.json:42 — 250 ms, 2 keyframes; 0xFCCB76 (16567158)
	#   intensity 0.9 -> 0.0; radius 5.50 -> 0.02 m
	"smoky_m1_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 550, "color": 0xFCCB76, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCCB76, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:61 — 900 ms, 2 keyframes; 0xFCCB76 (16567158)
	#   intensity 1.0 -> 0.0; radius 9.50 -> 9.50 m
	"smoky_m1_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 950, "color": 0xFCCB76, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 950, "color": 0xFCCB76, "intensity": 0.0, "time": 900},
	],
	# sfx_data.json:80 — 250 ms, 2 keyframes; 0xFFA200 (16753152)
	#   intensity 0.9 -> 0.0; radius 6.00 -> 0.02 m
	"smoky_m2_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFA200, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFA200, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:99 — 900 ms, 2 keyframes; 0xFFA200 (16753152)
	#   intensity 1.0 -> 0.0; radius 10.00 -> 10.00 m
	"smoky_m2_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 1000, "color": 0xFFA200, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 1000, "color": 0xFFA200, "intensity": 0.0, "time": 900},
	],
	# sfx_data.json:118 — 250 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.9 -> 0.0; radius 6.50 -> 0.02 m
	"smoky_m3_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 650, "color": 0xFF7300, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:137 — 900 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 1.0 -> 0.0; radius 10.50 -> 10.50 m
	"smoky_m3_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 1050, "color": 0xFF7300, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 1050, "color": 0xFF7300, "intensity": 0.0, "time": 900},
	],

	# ------------------------------------------------------------------------------------------------
	# SNOWMAN — the garage's hammer (weapon_catalog.gd ASSET_IDS). SnowmanSFXModel.as:130 and :151 read
	# `_explosion` only; `_muzzle` and the single-keyframe `_shot` have no reader in the original client.
	# One colour, 0xFF7300, on all four modifications (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:156 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"snowman_m0_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:175 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFF7300 (16741120)
	"snowman_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFF7300, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:187 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"snowman_m0_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:206 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"snowman_m1_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:225 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFF7300 (16741120)
	"snowman_m1_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFF7300, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:237 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"snowman_m1_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:256 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"snowman_m2_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:275 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFF7300 (16741120)
	"snowman_m2_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFF7300, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:287 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"snowman_m2_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:306 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"snowman_m3_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:325 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFF7300 (16741120)
	"snowman_m3_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFF7300, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:337 — 300 ms, 2 keyframes; 0xFF7300 (16741120)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"snowman_m3_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFF7300, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7300, "intensity": 0.0, "time": 300},
	],

	# ------------------------------------------------------------------------------------------------
	# TWINS — PlasmaSFXModel.as:102 and :122 read `_explosion` only; `_muzzle` and the single-keyframe
	# `_shot` have no reader in the original client. m1's muzzle is cyan while its shot and explosion are
	# mint, and twins_m0_explosion starts at 0.5 where its siblings start at 0.3 (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:356 — 300 ms, 2 keyframes; 0x00FFFF (65535)
	#   intensity 0.4 -> 0.0; radius 5.00 -> 0.02 m
	"twins_m0_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0x00FFFF, "intensity": 0.4, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FFFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:375 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0x00FFFF (65535)
	"twins_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0x00FFFF, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:387 — 300 ms, 2 keyframes; 0x00FFFF (65535)
	#   intensity 0.5 -> 0.0; radius 4.00 -> 0.02 m
	"twins_m0_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0x00FFFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FFFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:406 — 300 ms, 2 keyframes; 0x00FFFF (65535)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"twins_m1_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0x00FFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FFFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:425 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0x66FFCC (6750156)
	"twins_m1_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0x66FFCC, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:437 — 300 ms, 2 keyframes; 0x66FFCC (6750156)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"twins_m1_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0x66FFCC, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x66FFCC, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:456 — 300 ms, 2 keyframes; 0x00FF99 (65433)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"twins_m2_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0x00FF99, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FF99, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:475 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0x00FF99 (65433)
	"twins_m2_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0x00FF99, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:487 — 300 ms, 2 keyframes; 0x00FF99 (65433)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"twins_m2_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0x00FF99, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FF99, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:506 — 300 ms, 2 keyframes; 0x00FFFF (65535)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"twins_m3_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0x00FFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FFFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:525 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0x00FF00 (65280)
	"twins_m3_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0x00FF00, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:537 — 300 ms, 2 keyframes; 0x00FF00 (65280)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"twins_m3_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0x00FF00, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FF00, "intensity": 0.0, "time": 300},
	],

	# ------------------------------------------------------------------------------------------------
	# TWINS XT — the `twinsxt` skin's own three rows, m0 only, yellow 0xFFFF00 on twins' timings.
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:556 — 300 ms, 2 keyframes; 0xFFFF00 (16776960)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"twinsxt_m0_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFFFF00, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFFF00, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:575 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFFFF00 (16776960)
	"twinsxt_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFFFF00, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:587 — 300 ms, 2 keyframes; 0xFFFF00 (16776960)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"twinsxt_m0_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFFFF00, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFFF00, "intensity": 0.0, "time": 300},
	],

	# ------------------------------------------------------------------------------------------------
	# RAILGUN — three lights played three ways (RailgunSFXModel.as:113-146): `_muzzle` is the CHARGE light,
	# an AnimatedLightEffect started with initFromTime over the charge time (:110, :122), so the 600 ms
	# curve is time-warped onto the 1200 ms charge; `_shot` is the beam's TubeLightEffect from muzzle to
	# hit (:134), 1800 ms; `_explosion` plays at the hit point (:143). The muzzle row is the only one in
	# the file that does not end at zero — it settles at 0.3 with attenuation 200/800 cm (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:606 — 1800 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0x7DF9FF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:625 — 300 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_m0_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DF9FF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:644 — 600 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_m0_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0x7DF9FF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0x7DF9FF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:663 — 1800 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_m1_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0x8A7DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:682 — 300 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_m1_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:701 — 600 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_m1_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0x8A7DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:720 — 1800 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_m2_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xE17DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:739 — 300 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_m2_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:758 — 600 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_m2_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xE17DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:777 — 1800 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_m3_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFFCB7D, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:796 — 300 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_m3_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:815 — 600 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_m3_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xFFCB7D, "intensity": 0.3, "time": 600},
	],

	# ------------------------------------------------------------------------------------------------
	# RAILGUN CS — numerically identical to railgun, keyed by the skin's own id (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:834 — 1800 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_cs_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0x7DF9FF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:853 — 300 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_cs_m0_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DF9FF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:872 — 600 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_cs_m0_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0x7DF9FF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0x7DF9FF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:891 — 1800 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_cs_m1_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0x8A7DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:910 — 300 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_cs_m1_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:929 — 600 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_cs_m1_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0x8A7DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:948 — 1800 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_cs_m2_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xE17DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:967 — 300 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_cs_m2_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:986 — 600 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_cs_m2_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xE17DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:1005 — 1800 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_cs_m3_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFFCB7D, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1024 — 300 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_cs_m3_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1043 — 600 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_cs_m3_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xFFCB7D, "intensity": 0.3, "time": 600},
	],

	# ------------------------------------------------------------------------------------------------
	# RAILGUN XT — numerically identical to railgun, keyed by the skin's own id (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:1062 — 1800 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_xt_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0x7DF9FF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1081 — 300 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_xt_m0_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DF9FF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1100 — 600 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_xt_m0_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0x7DF9FF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0x7DF9FF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:1119 — 1800 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_xt_m1_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0x8A7DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1138 — 300 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_xt_m1_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1157 — 600 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_xt_m1_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0x8A7DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:1176 — 1800 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_xt_m2_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xE17DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1195 — 300 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_xt_m2_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1214 — 600 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_xt_m2_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xE17DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:1233 — 1800 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"railgun_xt_m3_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFFCB7D, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1252 — 300 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"railgun_xt_m3_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1271 — 600 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"railgun_xt_m3_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xFFCB7D, "intensity": 0.3, "time": 600},
	],

	# ------------------------------------------------------------------------------------------------
	# TERMINATOR — railgun's timings with railgun's colours in a different order: m0 and m3 are both
	# 0xFFCB7D (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:1290 — 1800 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"terminator_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFFCB7D, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1309 — 300 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"terminator_m0_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1328 — 600 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"terminator_m0_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xFFCB7D, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:1347 — 1800 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"terminator_m1_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0x8A7DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1366 — 300 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"terminator_m1_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x8A7DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1385 — 600 ms, 2 keyframes; 0x8A7DFF (9076223)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"terminator_m1_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0x8A7DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0x8A7DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:1404 — 1800 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"terminator_m2_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xE17DFF, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1423 — 300 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"terminator_m2_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xE17DFF, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1442 — 600 ms, 2 keyframes; 0xE17DFF (14777855)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"terminator_m2_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xE17DFF, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xE17DFF, "intensity": 0.3, "time": 600},
	],
	# sfx_data.json:1461 — 1800 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.5 -> 0.0; radius 5.00 -> 0.02 m
	"terminator_m3_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFFCB7D, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 1800},
	],
	# sfx_data.json:1480 — 300 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.0; radius 6.00 -> 0.02 m
	"terminator_m3_explosion": [
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCB7D, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:1499 — 600 ms, 2 keyframes; 0xFFCB7D (16763773)
	#   intensity 0.7 -> 0.3; radius 2.00 -> 8.00 m
	"terminator_m3_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 200, "color": 0xFFCB7D, "intensity": 0.7, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 800, "color": 0xFFCB7D, "intensity": 0.3, "time": 600},
	],

	# ------------------------------------------------------------------------------------------------
	# FREZEE — the garage's freeze, in the source's own spelling. FreezeSFXModel.as:119 and :127 hand
	# `_muzzle` and `_shot` to two OmniStreamLightEffects, one welded to the muzzle and one down the
	# stream (CollisionObject3DPositionProvider, 1500 cm reach): `_muzzle` ramps UP from 0 over 200 ms as
	# the start curve, then `_shot` — five keyframes over 800 ms, attenuation 50/1500, 150/1000, 100/1500,
	# 150/1000, 50/1500 cm, intensity 0.3 throughout — loops with a ±loopTime/8 jitter
	# (StreamLightEffect.as:44, OmniStreamLightEffect.as:21).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:1518 — 200 ms, 2 keyframes; 0x00FFFF (65535)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"frezee_m0_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x00FFFF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0x00FFFF, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1537 — 800 ms, 5 keyframes; 0x00FFFF (65535)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"frezee_m0_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0x00FFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0x00FFFF, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0x00FFFF, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0x00FFFF, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0x00FFFF, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:1577 — 200 ms, 2 keyframes; 0xA4BBF5 (10796021)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"frezee_m1_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xA4BBF5, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xA4BBF5, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1596 — 800 ms, 5 keyframes; 0xA4BBF5 (10796021)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"frezee_m1_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xA4BBF5, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xA4BBF5, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xA4BBF5, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xA4BBF5, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xA4BBF5, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:1636 — 200 ms, 2 keyframes; 0x7DBED4 (8240852)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"frezee_m2_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DBED4, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0x7DBED4, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1655 — 800 ms, 5 keyframes; 0x7DBED4 (8240852)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"frezee_m2_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0x7DBED4, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0x7DBED4, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0x7DBED4, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0x7DBED4, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0x7DBED4, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:1695 — 200 ms, 2 keyframes; 0xBEDFEB (12509163)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"frezee_m3_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xBEDFEB, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xBEDFEB, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1714 — 800 ms, 5 keyframes; 0xBEDFEB (12509163)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"frezee_m3_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xBEDFEB, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xBEDFEB, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xBEDFEB, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xBEDFEB, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xBEDFEB, "intensity": 0.3, "time": 800},
	],

	# ------------------------------------------------------------------------------------------------
	# FLAMETHROWER — the garage's firebird. FlamethrowerSFXModel.as:103 and :108, the same two-light
	# start-then-loop as frezee. The flicker's intensities differ per modification (recon 06 §4.2):
	# m0 0.3 throughout; m1 0.3/0.5/0.3/0.5/0.3; m2 0.5/0.3/0.5/0.3/0.3; m3 0.4/0.6/0.4/0.6/0.4.
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:1754 — 200 ms, 2 keyframes; 0xF0E624 (15787556)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"flamethrower_m0_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xF0E624, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1773 — 800 ms, 5 keyframes; 0xF0E624 (15787556)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"flamethrower_m0_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0E624, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0E624, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 800},
	],

	# ------------------------------------------------------------------------------------------------
	# FLAMETHROWER HW — a skin's m0 pair: m1's flicker with m0's colour.
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:1813 — 200 ms, 2 keyframes; 0xF0E624 (15787556)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"flamethrowerhw_m0_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xF0E624, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1832 — 800 ms, 5 keyframes; 0xF0E624 (15787556)
	#   intensity 0.3/0.5/0.3/0.5/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"flamethrowerhw_m0_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0E624, "intensity": 0.5, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0E624, "intensity": 0.5, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0E624, "intensity": 0.3, "time": 800},
	],

	# --- flamethrower, continued (the skin's rows sit between its modifications in the file) ---
	# sfx_data.json:1872 — 200 ms, 2 keyframes; 0xF0B624 (15775268)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"flamethrower_m1_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xF0B624, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1891 — 800 ms, 5 keyframes; 0xF0B624 (15775268)
	#   intensity 0.3/0.5/0.3/0.5/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"flamethrower_m1_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0B624, "intensity": 0.5, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0B624, "intensity": 0.5, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:1931 — 200 ms, 2 keyframes; 0xF0B624 (15775268)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"flamethrower_m2_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xF0B624, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:1950 — 800 ms, 5 keyframes; 0xF0B624 (15775268)
	#   intensity 0.5/0.3/0.5/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"flamethrower_m2_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0B624, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.5, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0B624, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:1990 — 200 ms, 2 keyframes; 0xF0B624 (15775268)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"flamethrower_m3_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xF0B624, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:2009 — 800 ms, 5 keyframes; 0xF0B624 (15775268)
	#   intensity 0.4/0.6/0.4/0.6/0.4; radius 15.00/10.00/15.00/10.00/15.00 m
	"flamethrower_m3_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.4, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0B624, "intensity": 0.6, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.4, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xF0B624, "intensity": 0.6, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xF0B624, "intensity": 0.4, "time": 800},
	],

	# ------------------------------------------------------------------------------------------------
	# RICOCHET — twelve rows with NO reader in the original client: nothing under models/weapon/ricochet
	# or models/sfx calls LightDataManager for them. Kept because the file has them. Twins' timings, the
	# colour warming with each modification (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:2049 — 300 ms, 2 keyframes; 0xFFEA00 (16771584)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"ricochet_m0_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFFEA00, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFEA00, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:2068 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFFEA00 (16771584)
	"ricochet_m0_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFFEA00, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:2080 — 300 ms, 2 keyframes; 0xFFEA00 (16771584)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"ricochet_m0_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFFEA00, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFEA00, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:2099 — 300 ms, 2 keyframes; 0xFFCC00 (16763904)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"ricochet_m1_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFFCC00, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCC00, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:2118 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFFCC00 (16763904)
	"ricochet_m1_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFFCC00, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:2130 — 300 ms, 2 keyframes; 0xFFCC00 (16763904)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"ricochet_m1_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFFCC00, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFCC00, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:2149 — 300 ms, 2 keyframes; 0xFF9900 (16750848)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"ricochet_m2_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFF9900, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF9900, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:2168 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFF9900 (16750848)
	"ricochet_m2_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFF9900, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:2180 — 300 ms, 2 keyframes; 0xFF9900 (16750848)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"ricochet_m2_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFF9900, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF9900, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:2199 — 300 ms, 2 keyframes; 0xFF7700 (16742144)
	#   intensity 0.3 -> 0.0; radius 5.00 -> 0.02 m
	"ricochet_m3_muzzle": [
		{"attenuationBegin": 300, "attenuationEnd": 500, "color": 0xFF7700, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7700, "intensity": 0.0, "time": 300},
	],
	# sfx_data.json:2218 — 0 ms, single keyframe; intensity 0.5; radius 3.00 m; 0xFF7700 (16742144)
	"ricochet_m3_shot": [
		{"attenuationBegin": 100, "attenuationEnd": 300, "color": 0xFF7700, "intensity": 0.5, "time": 0},
	],
	# sfx_data.json:2230 — 300 ms, 2 keyframes; 0xFF7700 (16742144)
	#   intensity 0.3 -> 0.0; radius 4.00 -> 0.02 m
	"ricochet_m3_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 400, "color": 0xFF7700, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF7700, "intensity": 0.0, "time": 300},
	],

	# ------------------------------------------------------------------------------------------------
	# THUNDER — ThunderSFXModel.as:84 `_muzzle`, :106 `_explosion`. Smoky's timings around the widest
	# hitscan explosion light in the file, 200/1300 cm held for the whole 900 ms (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:2249 — 250 ms, 2 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.9 -> 0.0; radius 5.00 -> 0.02 m
	"thunder_m0_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFCDD76, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCDD76, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:2268 — 900 ms, 2 keyframes; 0xFCDD76 (16571766)
	#   intensity 1.0 -> 0.0; radius 13.00 -> 13.00 m
	"thunder_m0_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFCDD76, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFCDD76, "intensity": 0.0, "time": 900},
	],
	# sfx_data.json:2287 — 250 ms, 2 keyframes; 0xFCC065 (16564325)
	#   intensity 0.9 -> 0.0; radius 5.00 -> 0.02 m
	"thunder_m1_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFCC065, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCC065, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:2306 — 900 ms, 2 keyframes; 0xFCC065 (16564325)
	#   intensity 1.0 -> 0.0; radius 13.00 -> 13.00 m
	"thunder_m1_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFCC065, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFCC065, "intensity": 0.0, "time": 900},
	],
	# sfx_data.json:2325 — 250 ms, 2 keyframes; 0xFCA649 (16557641)
	#   intensity 0.9 -> 0.0; radius 5.00 -> 0.02 m
	"thunder_m2_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFCA649, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCA649, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:2344 — 900 ms, 2 keyframes; 0xFCA649 (16557641)
	#   intensity 1.0 -> 0.0; radius 13.00 -> 13.00 m
	"thunder_m2_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFCA649, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFCA649, "intensity": 0.0, "time": 900},
	],
	# sfx_data.json:2363 — 250 ms, 2 keyframes; 0xFC8942 (16550210)
	#   intensity 0.9 -> 0.0; radius 5.00 -> 0.02 m
	"thunder_m3_muzzle": [
		{"attenuationBegin": 100, "attenuationEnd": 500, "color": 0xFC8942, "intensity": 0.9, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFC8942, "intensity": 0.0, "time": 250},
	],
	# sfx_data.json:2382 — 900 ms, 2 keyframes; 0xFC8942 (16550210)
	#   intensity 1.0 -> 0.0; radius 13.00 -> 13.00 m
	"thunder_m3_explosion": [
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFC8942, "intensity": 1.0, "time": 0},
		{"attenuationBegin": 200, "attenuationEnd": 1300, "color": 0xFC8942, "intensity": 0.0, "time": 900},
	],

	# ------------------------------------------------------------------------------------------------
	# ISIDA — eight curves per modification and none of them `_muzzle` / `_shot` / `_explosion`.
	# HealingGunGraphicEffect.as:121-127 pairs `<mode>_start` (a 200 ms ramp 0 -> 0.1) with `<mode>_loop`
	# (a 400 ms 0.3 -> 0.2 -> 0.3 pulse) for enemy / friendly / idle, and :275 / :278 run `<mode>_beam`
	# along the beam as a TubeLightEffect with looped = true. idle is white on every modification
	# (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:2401 — 200 ms, 2 keyframes; 0xFDE910 (16640272)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m0_enemy_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFDE910, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2420 — 400 ms, 3 keyframes; 0xFDE910 (16640272)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m0_enemy_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFDE910, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2446 — 200 ms, 2 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m0_idle_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFFFFF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2465 — 400 ms, 3 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m0_idle_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFFFFF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2491 — 400 ms, 3 keyframes; 0xFDE910 (16640272)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m0_enemy_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFDE910, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2517 — 400 ms, 3 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m0_friendly_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DF9FF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2543 — 200 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m0_friendly_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2562 — 400 ms, 3 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m0_friendly_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DF9FF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 400},
	],

	# ------------------------------------------------------------------------------------------------
	# ISIDA HW — a skin's m0 set, isida m0's numbers under its own id.
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:2588 — 200 ms, 2 keyframes; 0xFDE910 (16640272)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isidahw_m0_enemy_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFDE910, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2607 — 400 ms, 3 keyframes; 0xFDE910 (16640272)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isidahw_m0_enemy_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFDE910, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2633 — 200 ms, 2 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isidahw_m0_idle_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFFFFF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2652 — 400 ms, 3 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isidahw_m0_idle_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFFFFF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2678 — 400 ms, 3 keyframes; 0xFDE910 (16640272)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isidahw_m0_enemy_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFDE910, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDE910, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2704 — 400 ms, 3 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isidahw_m0_friendly_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DF9FF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2730 — 200 ms, 2 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isidahw_m0_friendly_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DF9FF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2749 — 400 ms, 3 keyframes; 0x7DF9FF (8255999)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isidahw_m0_friendly_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DF9FF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DF9FF, "intensity": 0.3, "time": 400},
	],

	# --- isida, continued (the skin's rows sit between its modifications in the file) ---
	# sfx_data.json:2775 — 200 ms, 2 keyframes; 0xFDA210 (16622096)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m1_enemy_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFDA210, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDA210, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2794 — 400 ms, 3 keyframes; 0xFDA210 (16622096)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m1_enemy_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDA210, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFDA210, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDA210, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2820 — 200 ms, 2 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m1_idle_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFFFFF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2839 — 400 ms, 3 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m1_idle_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFFFFF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2865 — 400 ms, 3 keyframes; 0xFDA210 (16622096)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m1_enemy_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDA210, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFDA210, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFDA210, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2891 — 400 ms, 3 keyframes; 0x7DFFD8 (8257496)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m1_friendly_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFD8, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DFFD8, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFD8, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2917 — 200 ms, 2 keyframes; 0x7DFFD8 (8257496)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m1_friendly_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DFFD8, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFD8, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2936 — 400 ms, 3 keyframes; 0x7DFFD8 (8257496)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m1_friendly_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFD8, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DFFD8, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFD8, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:2962 — 200 ms, 2 keyframes; 0xFD6B10 (16608016)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m2_enemy_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFD6B10, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD6B10, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:2981 — 400 ms, 3 keyframes; 0xFD6B10 (16608016)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m2_enemy_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD6B10, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFD6B10, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD6B10, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3007 — 200 ms, 2 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m2_idle_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFFFFF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:3026 — 400 ms, 3 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m2_idle_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFFFFF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3052 — 400 ms, 3 keyframes; 0xFD6B10 (16608016)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m2_enemy_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD6B10, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFD6B10, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD6B10, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3078 — 400 ms, 3 keyframes; 0x7DFFAB (8257451)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m2_friendly_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFAB, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DFFAB, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFAB, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3104 — 200 ms, 2 keyframes; 0x7DFFAB (8257451)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m2_friendly_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x7DFFAB, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFAB, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:3123 — 400 ms, 3 keyframes; 0x7DFFAB (8257451)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m2_friendly_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFAB, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x7DFFAB, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x7DFFAB, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3149 — 200 ms, 2 keyframes; 0xFD1010 (16584720)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m3_enemy_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFD1010, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD1010, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:3168 — 400 ms, 3 keyframes; 0xFD1010 (16584720)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m3_enemy_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD1010, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFD1010, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD1010, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3194 — 200 ms, 2 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m3_idle_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFFFFF, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:3213 — 400 ms, 3 keyframes; 0xFFFFFF (16777215)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m3_idle_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFFFFFF, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFFFFFF, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3239 — 400 ms, 3 keyframes; 0xFD1010 (16584720)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m3_enemy_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD1010, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0xFD1010, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0xFD1010, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3265 — 400 ms, 3 keyframes; 0x1BF740 (1832768)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m3_friendly_beam": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x1BF740, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x1BF740, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x1BF740, "intensity": 0.3, "time": 400},
	],
	# sfx_data.json:3291 — 200 ms, 2 keyframes; 0x1BF740 (1832768)
	#   intensity 0.0 -> 0.1; radius 0.02 -> 7.00 m
	"isida_m3_friendly_start": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0x1BF740, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x1BF740, "intensity": 0.1, "time": 200},
	],
	# sfx_data.json:3310 — 400 ms, 3 keyframes; 0x1BF740 (1832768)
	#   intensity 0.3/0.2/0.3; radius 7.00/6.00/7.00 m
	"isida_m3_friendly_loop": [
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x1BF740, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 100, "attenuationEnd": 600, "color": 0x1BF740, "intensity": 0.2, "time": 200},
		{"attenuationBegin": 250, "attenuationEnd": 700, "color": 0x1BF740, "intensity": 0.3, "time": 400},
	],

	# ------------------------------------------------------------------------------------------------
	# SHAFT — eight rows with NO reader in the original client (no LightDataManager call under
	# models/weapon/shaft or its SFX). Kept because the file has them. shaft_m2_explosion's first keyframe
	# is the file's one typo — see that entry.
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:3336 — 600 ms, 2 keyframes; 0xFFA620 (16754208)
	#   intensity 0.5 -> 0.0; radius 6.00 -> 0.02 m
	"shaft_m0_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 600, "color": 0xFFA620, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFA620, "intensity": 0.0, "time": 600},
	],
	# sfx_data.json:3355 — 600 ms, 2 keyframes; 0xFFA620 (16754208)
	#   intensity 0.5 -> 0.0; radius 7.00 -> 0.02 m
	"shaft_m0_explosion": [
		{"attenuationBegin": 300, "attenuationEnd": 700, "color": 0xFFA620, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFFA620, "intensity": 0.0, "time": 600},
	],
	# sfx_data.json:3374 — 600 ms, 2 keyframes; 0xFF6B20 (16739104)
	#   intensity 0.5 -> 0.0; radius 6.00 -> 0.02 m
	"shaft_m1_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 600, "color": 0xFF6B20, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF6B20, "intensity": 0.0, "time": 600},
	],
	# sfx_data.json:3393 — 600 ms, 2 keyframes; 0xFF6B20 (16739104)
	#   intensity 0.5 -> 0.0; radius 7.00 -> 0.02 m
	"shaft_m1_explosion": [
		{"attenuationBegin": 300, "attenuationEnd": 700, "color": 0xFF6B20, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF6B20, "intensity": 0.0, "time": 600},
	],
	# sfx_data.json:3412 — 600 ms, 2 keyframes; 0xFF4920 (16730400)
	#   intensity 0.5 -> 0.0; radius 6.00 -> 0.02 m
	"shaft_m2_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 600, "color": 0xFF4920, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF4920, "intensity": 0.0, "time": 600},
	],
	# sfx_data.json:3431 — 600 ms, 2 keyframes; 0xFF4920 (16730400)
	#   intensity 0.5 -> 0.0; radius 7.00 -> 0.02 m
	# THE FILE'S ONE TYPO: the first keyframe reads "intensity": 16730400 — its own colour value pasted
	# into the intensity field. Every sibling has 0.5, so 0.5 it is (recon 06 §5.5, docs/WEAPONS_SPEC.md
	# §6 A-8, 00_PORT_SPEC §3.4). The one number in this table that is not the file's.
	"shaft_m2_explosion": [
		{"attenuationBegin": 300, "attenuationEnd": 700, "color": 0xFF4920, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF4920, "intensity": 0.0, "time": 600},
	],
	# sfx_data.json:3450 — 600 ms, 2 keyframes; 0xFF0000 (16711680)
	#   intensity 0.5 -> 0.0; radius 6.00 -> 0.02 m
	"shaft_m3_muzzle": [
		{"attenuationBegin": 200, "attenuationEnd": 600, "color": 0xFF0000, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF0000, "intensity": 0.0, "time": 600},
	],
	# sfx_data.json:3469 — 600 ms, 2 keyframes; 0xFF0000 (16711680)
	#   intensity 0.5 -> 0.0; radius 7.00 -> 0.02 m
	"shaft_m3_explosion": [
		{"attenuationBegin": 300, "attenuationEnd": 700, "color": 0xFF0000, "intensity": 0.5, "time": 0},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFF0000, "intensity": 0.0, "time": 600},
	],

	# ------------------------------------------------------------------------------------------------
	# TANK EXPLOSION — the one row keyed without a turret or a modification: the light of a dying tank,
	# 0 -> 1.2 in 100 ms and out by 1200 ms, radius 15.00 m at the peak — the brightest intensity in the
	# file (recon 06 §4.2). No reader found by grep in the original client; kept because the file has it.
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:3488 — 1200 ms, 3 keyframes; 0xCCA538 (13411640)
	#   intensity 0.0/1.2/0.0; radius 0.02/15.00/0.02 m
	"tank_explosion": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xCCA538, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 500, "attenuationEnd": 1500, "color": 0xCCA538, "intensity": 1.2, "time": 100},
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xCCA538, "intensity": 0.0, "time": 1200},
	],

	# ------------------------------------------------------------------------------------------------
	# VULCAN — MachineGunEffects.as:328 and :336, the stream pair again: `_muzzle` ramps up over 200 ms,
	# `_shot` is the five-keyframe 800 ms flicker at 0.3 throughout, one colour 0xFCDD76 on all four
	# modifications (recon 06 §4.2).
	# ------------------------------------------------------------------------------------------------
	# sfx_data.json:3514 — 200 ms, 2 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"vulcan_m0_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCDD76, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:3533 — 800 ms, 5 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"vulcan_m0_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:3573 — 200 ms, 2 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"vulcan_m1_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCDD76, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:3592 — 800 ms, 5 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"vulcan_m1_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:3632 — 200 ms, 2 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"vulcan_m2_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCDD76, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:3651 — 800 ms, 5 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"vulcan_m2_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 800},
	],
	# sfx_data.json:3691 — 200 ms, 2 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.0 -> 0.3; radius 0.02 -> 15.00 m
	"vulcan_m3_muzzle": [
		{"attenuationBegin": 1, "attenuationEnd": 2, "color": 0xFCDD76, "intensity": 0.0, "time": 0},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
	],
	# sfx_data.json:3710 — 800 ms, 5 keyframes; 0xFCDD76 (16571766)
	#   intensity 0.3/0.3/0.3/0.3/0.3; radius 15.00/10.00/15.00/10.00/15.00 m
	"vulcan_m3_shot": [
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 0},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 200},
		{"attenuationBegin": 100, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 400},
		{"attenuationBegin": 150, "attenuationEnd": 1000, "color": 0xFCDD76, "intensity": 0.3, "time": 600},
		{"attenuationBegin": 50, "attenuationEnd": 1500, "color": 0xFCDD76, "intensity": 0.3, "time": 800},
	],
}

## `LightDataManager.colors` (:11, :23-26): the nine `bonus_*` rows of the same file, which carry a
## single `color` and no keyframes — the tint of a bonus drop's light, read back by
## `getBonusLightColor(bonusId)` (:55-58). Keyed by the file's own `turret` string, `0xRRGGBB` as
## above. [BonusAssets] lights its drop zones from `bonuses.json` instead, so nothing in this build
## reads these yet; they are here so that every row of the file is accounted for.
const BONUS_COLORS: Dictionary = {
	# sfx_data.json:3750 — 16711680
	"bonus_ruby": 0xFF0000,
	# sfx_data.json:3754 — 1354239
	"bonus_crystall": 0x14A9FF,
	# sfx_data.json:3758 — 65352
	"bonus_spin": 0x00FF48,
	# sfx_data.json:3762 — 16762880
	"bonus_gold": 0xFFC800,
	# sfx_data.json:3766 — 9437439
	"bonus_prize": 0x9000FF,
	# sfx_data.json:3770 — 15400704
	"bonus_nitro": 0xEAFF00,
	# sfx_data.json:3774 — 245
	"bonus_damage": 0x0000F5,
	# sfx_data.json:3778 — 16777215
	"bonus_health": 0xFFFFFF,
	# sfx_data.json:3782 — 8239104
	"bonus_armor": 0x7DB800,
}


# --- Public API ----------------------------------------------------------------------------------


## The light animation of [param light_id] — `"smoky_m0_muzzle"` and the like — as the original's
## keyframe curve plus the two-point flattening the first callers were written against:
## [codeblock]
## {"duration_ms": int,                 # the last keyframe's time, milliseconds
##  "keyframes": [                      # every keyframe of the row, in order — THE TRUTH
##      {"time_ms": int,                # milliseconds from the start, 0 for the first
##       "intensity": float,            # light energy at that keyframe
##       "attenuation_begin": float,    # metres: how far full brightness reaches
##       "attenuation_end": float,      # metres: the light's radius
##       "color": Color},               # opaque
##      ...],
##  "intensity_from": float,            # = keyframes[0].intensity
##  "intensity_to": float,              # = keyframes[-1].intensity
##  "attenuation_begin_from": float,    # metres, first keyframe
##  "attenuation_begin_to": float,      # metres, last keyframe
##  "attenuation_end_from": float,      # metres, first keyframe
##  "attenuation_end_to": float,        # metres, last keyframe
##  "color": Color}                     # = keyframes[0].color
## [/codeblock]
## The flat `_from` / `_to` keys are derived from the first and last keyframe and stay for the
## callers that read them; they are exact for a two-keyframe ramp and lose the middle of anything
## longer — the five-keyframe flicker of a stream weapon, the colour swing of `smoky_m0_explosion`
## (0xFF7518 -> 0xFCDD76, WEAPONS_SPEC §3.3) — which is why [WeaponLight] plays `keyframes` when
## they are present. All distances are METRES: the json is in centimetres and this is where the
## division happens. Every call builds a fresh Dictionary, so a caller may edit what it gets.
##
## {} for an id the file has no row for, and nothing is pushed — a skin legitimately has no light of
## its own (00_PORT_SPEC §8 G-4), so the caller simply does not make one.
static func animation(light_id: String) -> Dictionary:
	if light_id.begins_with("shot2019:"):
		return ShotEffects.light_animation(light_id)
	var frames: Array = _frames(light_id)
	if frames.is_empty():
		return {}
	var keyframes: Array[Dictionary] = []
	for entry: Variant in frames:
		if entry is Dictionary:
			keyframes.append(_keyframe(entry))
	if keyframes.is_empty():
		return {}
	var first: Dictionary = keyframes[0]
	var last: Dictionary = keyframes[keyframes.size() - 1]
	return {
		"duration_ms": int(last["time_ms"]),
		"keyframes": keyframes,
		"intensity_from": float(first["intensity"]),
		"intensity_to": float(last["intensity"]),
		"attenuation_begin_from": float(first["attenuation_begin"]),
		"attenuation_begin_to": float(last["attenuation_begin"]),
		"attenuation_end_from": float(first["attenuation_end"]),
		"attenuation_end_to": float(last["attenuation_end"]),
		"color": first["color"],
	}


## True when [param light_id] has a row here, so a caller can decide whether to build a light at
## all rather than test [method animation]'s result for emptiness.
static func has_animation(light_id: String) -> bool:
	return not _frames(light_id).is_empty()


## Every id the file has for one turret modification — `"<turret_asset_id>_m<modification>_*"` —
## sorted, so a family can find its `_shot`, `_muzzle`, `_explosion`, isida's `_enemy_beam` and the
## rest without guessing which events its data carries: smoky has two, railgun three, isida eight,
## and the stream weapons a `_muzzle` and a `_shot` and no `_explosion` at all. [param turret_asset_id]
## is the SOURCE's spelling (`flamethrower`, `frezee`, `snowman`, `railgun_cs`), the way the keys
## are. Empty for a turret or modification the file has nothing for, and nothing is pushed.
static func loop_ids_for(turret_asset_id: String, modification: int) -> PackedStringArray:
	var prefix: String = "%s_m%d_" % [turret_asset_id.strip_edges().to_lower(), modification]
	var ids: PackedStringArray = PackedStringArray()
	for light_id: String in ANIMATIONS:
		if light_id.begins_with(prefix):
			ids.append(light_id)
	ids.sort()
	return ids


## `LightDataManager.getBonusLightColor` (:55-58): the tint of [param bonus_id]'s light, opaque.
## The original indexed a Dictionary and cast the miss to `uint`, which is 0 — so an unknown id
## comes back opaque black here too, and nothing is pushed.
static func bonus_light_color(bonus_id: String) -> Color:
	return _color(int(BONUS_COLORS.get(bonus_id.strip_edges().to_lower(), 0)))


# --- Table access ----------------------------------------------------------------------------------


## The keyframes of [param light_id] in file order, or [] when there are none. Ids are assembled
## from a turret id and a modification number, both lowercase wherever they are written down; the
## normalisation makes a stray capital or a trailing space a match instead of a miss, exactly as
## [BonusAssets] normalises its map bonus names.
static func _frames(light_id: String) -> Array:
	if light_id.begins_with("shot2019:"):
		return ShotEffects.data().get("lights", {}).get(light_id.trim_prefix("shot2019:"), [])
	var entry: Variant = ANIMATIONS.get(light_id.strip_edges().to_lower())
	return entry if entry is Array else []


## One json keyframe in the shape [method animation] hands out: the five fields renamed to what
## they are on this side, centimetres to metres, the packed colour to a [Color]. This is the whole of
## the conversion, so it happens in exactly one place.
static func _keyframe(frame: Dictionary) -> Dictionary:
	return {
		"time_ms": int(frame.get(KEY_TIME, 0)),
		"intensity": float(frame.get(KEY_INTENSITY, 0.0)),
		"attenuation_begin": float(frame.get(KEY_ATTENUATION_BEGIN, 0.0)) * UNITS_TO_METERS,
		"attenuation_end": float(frame.get(KEY_ATTENUATION_END, 0.0)) * UNITS_TO_METERS,
		"color": _color(int(frame.get(KEY_COLOR, 0))),
	}


## The json's 24-bit `0xRRGGBB` as an opaque [Color]. The same shift [BonusAssets] uses on the
## bonus lights' own colours, which come out of a sibling file in the same format.
static func _color(value: int) -> Color:
	return Color.hex((value << 8) | 0xFF)
