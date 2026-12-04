class_name VulcanEffects
extends RefCounted
## Everything a vulcan shows and plays while it spins (docs/WEAPONS_SPEC.md §2.8; 00_PORT_SPEC §6.10
## items 6-10): the port of `weapon/machinegun/MachineGunEffects.as`, the effect controller
## [SpinupWeapon] drives once per tick with the spin state, together with the objects it owns —
##   * `machinegun/sfx/MachineGunShotEffect.as` — the two muzzle fire planes, the tracer, the two
##     sparkle sprites and the muzzle smoke, one node that lives while the gun is at full spin
##     ([ShotEffect]);
##   * `machinegun/sfx/MachineGunHitEffect.as` — dust and crumbs where the stream lands on the map,
##     spawned every 100 ms and dying on their own ([HitEffect]);
##   * `machinegun/sfx/{Smoke,SmokeParticle,Crumbs,CrumbsParticle,ParticleSystem}.as` — the tiny
##     particle framework behind both ([PuffSystem], [CrumbSystem]);
##   * `machinegun/sfx/sound/MachineGunSoundManager.as` and `MachineGunHitSoundEffect.as` — the
##     five-state sound machine and the surface-swapping hit loop ([SoundMachine]);
##   * the two `OmniStreamLightEffect`s of `MachineGunEffects.createLightEffect` (`:319-339`), which
##     are [StreamEffects.StreamLight] — the same `_muzzle`-then-`_shot` light, with its lap jitter and
##     its 250 ms fade, that firebird and freeze already run.
##
## The barrel: `updateBarrelSkin` (`MachineGunEffects.as:309-317`) is a UV animation over the faces of
## the turret mesh whose 3DS material is named `barrel` (`TankTurretDynamicSkin.as:13-19`, `:78`) — the
## striped hexagonal prism (12 of the turret object's 328 faces, `data/turrets/vulcan/m0/object.3ds`).
## `TankParts` now cuts that group into a surface of its own ([code]Barrel[/code], drawn with
## tank_barrel.gdshader) and [method _update_barrel_skin] slides its U along `15 rad/s × spin state`
## exactly as `CylinderDynamicSkin.rotate` does. The two other groups the original animates in the same
## skin, the `muzzle` end cap (`CircleDynamicSkin`) and the `band` / `band_m` ammo belt (`:260-267`),
## are NOT driven: the owner asked for the barrel, and they stay as part of the body.
##
## Every node this file makes goes under the [WeaponField] and frees itself or is stopped by
## [method destroy_effects]; every [VisualInstance3D] takes `GraphicsSettings.WEAPON_VISUAL_LAYER`.

# --- MachineGunEffects.as ------------------------------------------------------------------------

## `HIT_EFFECT_INTERVAL = 0.1` seconds (MachineGunEffects.as:31): how often a dust-and-crumbs effect
## is spawned at the hit point while the stream lands on the map (`:254-258`).
const HIT_EFFECT_INTERVAL_S: float = 0.1
## `HIT_EFFECT_OFFSET_TO_CAMERA = 50` centimetres (`:33`): the hit effect stands this far toward the
## camera, re-measured every frame (`StaticObject3DPositionProvider.as:32-41`).
const HIT_EFFECT_OFFSET_TO_CAMERA_M: float = 0.50
## `BARREL_MIN_SPEED = 0.001` and `BARREL_MAX_SPEED = 15` radians per second at full spin (`:35-37`,
## `:309-317`): the barrel turns at `BARREL_MAX_SPEED × state`, and not at all at or under the minimum.
const BARREL_MIN_SPEED_RAD_S: float = 0.001
const BARREL_MAX_SPEED_RAD_S: float = 15.0
## `BAND_STEP = 0.59`, `BAND_STEP_TIME = 0.1` seconds and `POW = 3` (`:39-43`, `:260-281`): the ammo
## belt's stepped, eased advance — kept on record, not driven (class comment).
const BAND_STEP: float = 0.59
const BAND_STEP_TIME_S: float = 0.1
const BAND_EASE_POWER: float = 3.0

# --- MachineGunShotEffect.as:23-51, centimetres ÷ 100 ------------------------------------------

## `SPARKLES_SIZE = 150` (`:23`) and `TANK_SPARKLES_SIZE = 200` (`:25`): the square sprite at the hit
## point, the larger one when the hit is a tank (`:281`).
const SPARKLES_SIZE_M: float = 1.50
const TANK_SPARKLES_SIZE_M: float = 2.00
## `SPARKLES_OFFSET_TO_CAMERA = 50` (`:27`, `:284`).
const SPARKLES_OFFSET_TO_CAMERA_M: float = 0.50
## `fireAlong = AnimatedPlane(150, 210, 0, 105, 0)` (`:29-31`, `:55`): a 1.50 m wide plane reaching
## 2.10 m down the gun from its anchor — `createFaces` centres the quad on `param4 = 105`, so its y
## range is `[0, 210]` (AnimatedPlane.as:46-48).
const FIRE_ALONG_WIDTH_M: float = 1.50
const FIRE_ALONG_LENGTH_M: float = 2.10
## `FIRE_ALONG_Y_OFFSET = -10` (`:33`, `:247`): the anchor sits 0.10 m behind the muzzle.
const FIRE_ALONG_OFFSET_M: float = -0.10
## `FIRE_ACROSS_SIZE = 130` (`:35`) at `FIRE_ACROSS_Y_OFFSET = 35` (`:37`, `:251`): a 1.30 m disc 0.35 m
## in front of the muzzle, facing down the barrel.
const FIRE_ACROSS_SIZE_M: float = 1.30
const FIRE_ACROSS_OFFSET_M: float = 0.35
## `calculateAlphaForObject(fireAlong, camera, direction, false, 8, 0.9)` (`:245`) and
## `(fireAcross, …, true, 4, 0.3)` (`:246`): `alpha = 1 − |dot|^power / divisor`, the dot inverted for
## the across plane, floored at 0 (SFXUtils.as:88-108) — the long plane fades when the camera looks
## down the barrel and the disc fades when it looks from the side.
const FIRE_ALONG_ALPHA_POWER: float = 8.0
const FIRE_ALONG_ALPHA_DIVISOR: float = 0.9
const FIRE_ACROSS_ALPHA_POWER: float = 4.0
const FIRE_ACROSS_ALPHA_DIVISOR: float = 0.3
## `Smoke(SMOKE_SIZE 170, SMOKE_SPEED 300, SMOKE_TOP 170, SMOKE_INTERVAL 0.3)` (`:41-47`, `:102`) at
## `SMOKE_Y_OFFSET = 60` (`:39`, `:296`): 1.70 m puffs rising 3.00 m/s, dying 1.70 m up, one every
## 0.3 s, from 0.60 m in front of the muzzle.
const SMOKE_OFFSET_M: float = 0.60
const SMOKE_SIZE_M: float = 1.70
const SMOKE_SPEED_MPS: float = 3.00
const SMOKE_TOP_M: float = 1.70
const SMOKE_INTERVAL_S: float = 0.3
## `TRACER_Y_OFFSET = 50` (`:49`, `:273`): the tracer starts 0.50 m in front of the muzzle, and its
## length is the hit distance minus this (`:275`).
const TRACER_OFFSET_M: float = 0.50
## `TRACER_MAX_LENGTH = 22222` (`:51`, `:269`): 222.22 m of tracer when nothing is hit.
const TRACER_MAX_LENGTH_M: float = 222.22

# --- Tracer.as -----------------------------------------------------------------------------------

## `SPEED = 15000` centimetres per second of UV travel (Tracer.as:11, `:61`).
const TRACER_SCROLL_MPS: float = 150.0
## `30 * 0.5` either side (Tracer.as:45-53): a 0.30 m wide strip.
const TRACER_WIDTH_M: float = 0.30
## `segment = 4 * 30 * texture.height / texture.width` centimetres (Tracer.as:54): one texture tile
## is this many quad widths long. [method tracer_segment_m] computes it from the strip's own size.
const TRACER_SEGMENT_WIDTHS: float = 4.0

# --- MachineGunHitEffect.as:17-25 ----------------------------------------------------------------

## `Smoke(DUST_SIZE 90, DUST_SPEED 200, DUST_TOP 60, DUST_INTERVAL 0.15)` (`:17-23`, `:43`).
const DUST_SIZE_M: float = 0.90
const DUST_SPEED_MPS: float = 2.00
const DUST_TOP_M: float = 0.60
const DUST_INTERVAL_S: float = 0.15
## `LIFE_TIME = 0.25` seconds (`:25`, `:75-79`): how long a hit effect keeps emitting before it lets
## its last particles die.
const HIT_EFFECT_LIFE_S: float = 0.25

# --- Crumbs.as:12-24 -----------------------------------------------------------------------------

## `MIN_PARTICLE_SIZE = 130` (`:12`): a crumb sprite is `130 + random × 65` centimetres (`:59`),
## scaled from [constant CRUMB_MIN_SCALE] up to 1 as it fades (`:85-92`).
const CRUMB_MIN_SIZE_M: float = 1.30
## `SPEED = 6` (`:14`): the length of the step a crumb takes **per rendered frame**, centimetres —
## `sprite.x += direction.x` with no `× dt` (`:76-78`). See [constant CRUMB_REFERENCE_FRAME_RATE].
const CRUMB_SPEED_CM_PER_FRAME: float = 6.0
## `GRAVITY = 20` (`:18`): what `direction.z -= GRAVITY * dt` (`:75`) takes off that per-frame step
## every second, centimetres per frame per second.
const CRUMB_GRAVITY_CM_PER_FRAME_S: float = 20.0
## `MAX_TIME = 0.2` seconds (`:16`): a crumb's life, `alpha = 1 − time / MAX_TIME` (`:84`).
const CRUMB_MAX_TIME_S: float = 0.2
## `INTERVAL` (`:20`) is declared `int` and initialised with `0.1`, which truncates to 0 — the shipped
## build spawns a crumb on every update until the count is full. The authored 0.1 s is used here, as
## decision D-10 says (00_PORT_SPEC §6.10 item 7).
const CRUMB_INTERVAL_S: float = 0.1
## `MAX_COUNT = 5` (`:22`) and `MIN_SCALE = 0.1` (`:24`).
const CRUMB_MAX_COUNT: int = 5
const CRUMB_MIN_SCALE: float = 0.1
## The second D-10 fix: the crumb step above is per rendered frame, so the shipped crumbs flew at
## `6 cm × fps`. Multiplying by `dt` alone would leave them 1.2 cm from where they started after
## 0.2 s; the step is therefore scaled by the frame rate the shipped client ran at, its stage cap of
## 60 fps (`BattlefieldModel.MAX_FRAMERATE = 60`, BattlefieldModel.as:160, `:236` — the refresh rate
## when the screen reports one, 60 otherwise). 6 cm × 60 = 3.60 m/s, and the gravity term 20 × 60 =
## 12.00 m/s². The choice of 60 rather than the player's own refresh rate is an **assumption**.
const CRUMB_REFERENCE_FRAME_RATE: float = 60.0

## `Smoke.MAX_COUNT = 5` puffs alive at once (Smoke.as:12).
const SMOKE_MAX_COUNT: int = 5
## `sprite.rotation = initialRotation + alpha × 0.3` radians (Smoke.as:67).
const SMOKE_ROLL_PER_ALPHA: float = 0.3

# --- MachineGunSFXData.as -------------------------------------------------------------------------

## The sheets are cut square: fire 128 px (MachineGunSFXData.as:61-62), dust 64 px (`:63`), smoke
## 128 px (`:64`), sparkles `512 / 4` = 128 px (`:65-66`), all at 30 fps (`:61-66`). The frame counts
## are never declared — `GraphicsUtils.getTextureAnimation` derives them from the PNG, and so does
## [method WeaponAssets.sheet]: 16 for every one of these (G-9) — 512 × 512 ÷ 128 for fire, smoke and
## the two sparkles, 256 × 256 ÷ 64 for the dust, all measured on disk.
const FIRE_FRAME_PX: int = 128
const DUST_FRAME_PX: int = 64
const SMOKE_FRAME_PX: int = 128
const SPARKLES_FRAME_PX: int = 128
const SHEET_FPS: float = 30.0
## `BCSHFilter.createFilter(10, 3, 34, 2.4)` (MachineGunSFXData.as:57-59): brightness, contrast,
## saturation and hue, applied to `fire_across`, `fire_along` (`:61-62`) and the tracer (`:67`,
## `:88-91`) and to nothing else — the `tankSparklesFilter` of `:58` is built and never used.
## [method color_matrix] builds the matrix exactly as `AdjustColor` does.
const BCSH_BRIGHTNESS: float = 10.0
const BCSH_CONTRAST: float = 3.0
const BCSH_SATURATION: float = 34.0
const BCSH_HUE_DEGREES: float = 2.4
## `AdjustColor.s_arrayOfDeltaIndex[3] = 0.04` (AdjustColor.as:6, indexed at `:45`): the contrast
## table entry for 3.
const BCSH_CONTRAST_DELTA: float = 0.04
## `ColorMatrix.LUMINANCER / G / B` (ColorMatrix.as:6-10), the saturation weights.
const LUMINANCE: Vector3 = Vector3(0.3086, 0.6094, 0.082)
## Flash's colour matrix works on 0..255 channels, and its offsets are in the same units
## (`ColorMatrix.SetBrightnessMatrix` writes the brightness straight into column 4, `:25-27`).
const CHANNEL_MAX: float = 255.0
## `SFXUtils.setEffectParams` sets `softAttenuation = 80` centimetres on the fire planes, the smoke
## puffs and the crumbs (SFXUtils.as:81; MachineGunShotEffect.as:103-104, SmokeParticle.as:23,
## CrumbsParticle.as:24). The sparkle sprites take the engine default, which is inside the closed
## SWC (G-2), so using the same 0.80 m for them is an **assumption**.
const SOFT_ATTENUATION_M: float = 0.80

## The shared art, one file per effect for all four modifications: `resourceImages.json:6576-6605`
## maps `vulcan_m0_*` to these eight files and `:6609-6638`, `:6642-…` map `vulcan_m1_*`, `vulcan_m2_*`
## and `vulcan_m3_*` to the same eight (`WeaponsManager.as:188` asks by `<id>_fireAcross` and its
## siblings). The `m0..m3` folders hold only the turret model.
const TEXTURE_FOLDER: String = "turret/vulcan"
const FIRE_ACROSS_FILE: String = "fire_across.png"
const FIRE_ALONG_FILE: String = "fire_along.png"
const DUST_FILE: String = "dust.png"
const SMOKE_FILE: String = "smoke.png"
const SPARKLES_FILE: String = "sparkles.png"
const TANK_SPARKLES_FILE: String = "sparkles_tank_hit.png"
const TRACER_FILE: String = "tracer.png"
const CRUMBS_FILE: String = "crumbs.png"
## The seven sounds, by their `resourceSound.json` ids (MachineGunSFXData.as:49-55 asks for exactly
## these) and files (resourceSound.json:229-254).
const SOUND_CHAIN_START: String = "turret/vulcan/vulcan_start_1.mp3"
const SOUND_TURBINE_START: String = "turret/vulcan/vulcan_start_2.mp3"
const SOUND_SHOOT_END: String = "turret/vulcan/vulcan_end_1.mp3"
const SOUND_SHOOT_LOOP: String = "turret/vulcan/vulcan_fire_loop.mp3"
const SOUND_LONG_FAIL: String = "turret/vulcan/vulcan_end_2.mp3"
const SOUND_HIT_GROUND: String = "turret/vulcan/vulcan_hit_loop_2.mp3"
const SOUND_HIT_TANK: String = "turret/vulcan/vulcan_hit_loop.mp3"

# --- The lights (MachineGunEffects.as:319-339) -----------------------------------------------------

## `CollisionObject3DPositionProvider.init(turret, muzzle, detector, 1500)` (`:335`): the stream-end
## light looks 15.00 m down the gun for the map.
const STREAM_LIGHT_RANGE_M: float = 15.0
## The provider's default `coeff = 0.5` (CollisionObject3DPositionProvider.as:53): the light stands
## half way to the first static hit, or half way to the range (`:65-69`).
const STREAM_LIGHT_COEFF: float = 0.5
## `MIN_DISTANCE = 20` centimetres and `SMOOTH = 0.2` (CollisionObject3DPositionProvider.as:23-24):
## a jump under 0.20 m is taken at once, a larger one at a fifth per frame (`:70-78`).
const STREAM_LIGHT_SNAP_M: float = 0.20
const STREAM_LIGHT_SMOOTH: float = 0.2
## Only the map is probed for the light's distance — `CollisionGroup.STATIC`
## (CollisionObject3DPositionProvider.as:66), layer 1 here (PlayerTank.RAY_COLLISION_MASK).
const STATIC_COLLISION_MASK: int = 1

# --- Sound machine (MachineGunSoundManager.as:18-38) ------------------------------------------------

## The five states (`:18-26`).
enum SoundState { INACTIVE, BEGIN, SHOOT, END, END_FAIL }
## `VOLUME = 0.7` (`:28`), every clip, through `Sound3D.create(sound, 1000, 5000, 5, VOLUME)` (`:96`,
## `:203`) — the shared falloff of [WeaponAudio].
const SOUND_VOLUME: float = 0.7
## `START_SOUND_START_TIME = 115` ms (`:30`): the chain-start clip is seeked this far in (`:97`).
const CHAIN_START_SEEK_MS: int = 115
## `BEGIN_SOUND_LENGTH = 3520` ms (`:32`): the turbine clip is seeked to `3520 − spinUpTime` so it
## reaches its end as the spin completes (`:94`) — 2519.3, through an `int` parameter (`:139`): 2519.
const BEGIN_SOUND_LENGTH_MS: int = 3520
## `SHOOT_SOUND_START_TIME = 80` ms (`:34`, `:108`) — where the fire loop starts and, Flash's
## `play(startTime, loops)` returning to `startTime`, where every repeat of it starts again —
## `END_SOUND_START_TIME = 100` ms (`:36`, `:117`), `END_FAIL_SOUND_START_TIME = 27` ms (`:38`, `:126`).
const SHOOT_SEEK_MS: int = 80
const END_SEEK_MS: int = 100
const END_FAIL_SEEK_MS: int = 27
## `createSoundEffect(shootSound, 80, 1000000)` (`:108`) and `NUMBER_OF_LOOPS = 99999` on the hit
## clips (MachineGunHitSoundEffect.as:14, `:63`): loops in all but name — real loops here (A-7).
const SHOOT_LOOPS_AS_SHIPPED: int = 1000000
const HIT_LOOPS_AS_SHIPPED: int = 99999

## The one compiled sprite shader, shared by every plane of both blends (the blend is the material's).
static var _shader: Shader = null
## The two unit quads, [0] centred and [1] anchored at its near edge.
static var _unit_meshes: Array[ArrayMesh] = [null, null]
## The tracer strip with the BCSH filter baked in, built once per process.
static var _filtered_tracer: Texture2D = null
## The BCSH matrix and offset (0..1 space), built once.
static var _bcsh_basis: Basis = Basis.IDENTITY
static var _bcsh_offset: Vector3 = Vector3.ZERO
static var _bcsh_built: bool = false

## The weapon this belongs to; the field, turret and tank are read off it.
var _weapon: SpinupWeapon = null
## The live shot effect, or null between bursts (`shotEffect`, MachineGunEffects.as:72).
var _shot: ShotEffect = null
## The five-state sound machine, built with the weapon (`soundManager`, `:90`).
var _sound: SoundMachine = null
## `hitEffectTime` (`:60`): seconds since the last hit effect.
var _hit_effect_time_s: float = 0.0
## `hasHit` / `isHitInTank` / `targetPosition` (`:84-88`).
var _has_hit: bool = false
var _is_hit_in_tank: bool = false
var _target: Vector3 = Vector3.ZERO
## `state` as last handed to [method update] (`:94`, `:144`).
var _state: float = 0.0
## The turret's `Barrel` surface (tank_barrel.gdshader), found the first frame it is needed, and the
## slide it is at: `rotation × radius × real2UVratio` wrapped into one strip period, UV units.
var _barrel: MeshInstance3D = null
var _barrel_scroll: float = 0.0
## `radius × real2UVratio` of the vulcan's barrel group, UV per radian (TankParts.Part).
var _barrel_uv_per_radian: float = 0.0
## The two stream lights (`muzzleLightEffect`, `lightEffect`, `:56-58`); either may be null when the
## turret has no light data (G-4) or between bursts.
var _muzzle_light: StreamEffects.StreamLight = null
var _stream_light: StreamEffects.StreamLight = null
## `CollisionObject3DPositionProvider.currentDistance` (`:31`) for the stream-end light.
var _stream_light_distance_m: float = 0.0
## The gun frame the weapon last handed over (`globalMuzzle`, `barrelOrigin`, `:78-80`).
var _muzzle: Vector3 = Vector3.ZERO
var _barrel_origin: Vector3 = Vector3.ZERO
var _direction: Vector3 = Vector3.FORWARD

## The art, resolved once.
var _fire_across: WeaponAssets.Sheet = null
var _fire_along: WeaponAssets.Sheet = null
var _dust: WeaponAssets.Sheet = null
var _smoke: WeaponAssets.Sheet = null
var _sparkles: WeaponAssets.Sheet = null
var _tank_sparkles: WeaponAssets.Sheet = null
var _crumbs: Texture2D = null


## Binds to [param weapon] and resolves the art and the sounds (`MachineGunSFXData`, `:47-68`).
## Everything is cached in [WeaponAssets], so the second vulcan costs dictionary lookups.
func _init(weapon: SpinupWeapon) -> void:
	_weapon = weapon
	_fire_across = ShotEffects.sheet("vulcan", weapon.shot_effect_id, "fireAcross")
	_fire_along = ShotEffects.sheet("vulcan", weapon.shot_effect_id, "fireAlong")
	_dust = ShotEffects.sheet("vulcan", weapon.shot_effect_id, "dust")
	_smoke = ShotEffects.sheet("vulcan", weapon.shot_effect_id, "smoke")
	_sparkles = ShotEffects.sheet("vulcan", weapon.shot_effect_id, "sparkles")
	_tank_sparkles = ShotEffects.sheet("vulcan", weapon.shot_effect_id, "tankSparkles")
	_crumbs = WeaponAssets.texture(TEXTURE_FOLDER.path_join(CRUMBS_FILE))
	# The tracer's BCSH bake is a GDScript loop over the 32 x 1024 strip's pixels, done once per process by whichever
	# call comes first. Made here — when the weapon is built, which for the local tank is the battle's load behind
	# the overlay — and not by the first burst, whose shot effect asks for it in the middle of a fight.
	tracer_texture()
	_sound = SoundMachine.new(self)


# --- The MachineGunEffects surface -----------------------------------------------------------------


## `setTargetPosition(position, isTank)` (MachineGunEffects.as:109-122): the fan found something —
## the hit loop moves there and swaps clip by surface, the shot effect points its tracer and sparkles.
func set_target(world_point: Vector3, is_tank: bool) -> void:
	_prune()
	_has_hit = true
	_is_hit_in_tank = is_tank
	_target = world_point
	_sound.play_hit(world_point, is_tank)
	if _shot != null:
		_shot.set_target(world_point, is_tank)


## `clearTargetPosition(false)` (`:124-135`): nothing in the fan — hit loop off, tracer to full length,
## sparkles hidden.
func clear_target() -> void:
	_prune()
	_has_hit = false
	_sound.stop_hit()
	if _shot != null:
		_shot.clear_target()


## `MachineGunEffects.update` (`:137-181`), once per weapon tick: [param delta_ms] the frame,
## [param state] the spin 0..1, [param active] the trigger, the gun frame in world metres, and the
## two ramp times in milliseconds for the sound machine.
func update(delta_ms: int, state: float, active: bool, muzzle_world: Vector3, barrel_origin: Vector3,
		gun_direction: Vector3, spin_up_ms: float, spin_down_ms: float) -> void:
	_prune()
	_muzzle = muzzle_world
	_barrel_origin = barrel_origin
	_direction = gun_direction
	# :139-142 — `shotEffect.updateValues(globalMuzzle, barrelOrigin)`.
	if _shot != null:
		_shot.update_values(muzzle_world, gun_direction)
	# :144 — the state is written BEFORE the sound machine reads it and before destroyEffects tests it.
	_state = state
	# :157 — `playSound(state, active, spinUpTime, spinDownTime)`.
	_sound.play_sound(state, active, spin_up_ms, spin_down_ms)
	_sound.tick(delta_ms, _turret_point())
	var delta_s: float = float(delta_ms) / 1000.0
	# :170-171 — `hitEffectTime += dt`, whatever the state.
	_hit_effect_time_s += delta_s
	# :169, :172-179 — `_loc4_ = param2 == 1`: effects exist only at full spin and go the frame it slips.
	if state == 1.0:
		_update_effects_for_shooting()
	else:
		destroy_effects()
	_place_stream_light()
	# :180 — `updateBarrelSkin(dt, state)`, whatever the state.
	_update_barrel_skin(delta_s, state)


## `updateBarrelSkin` (MachineGunEffects.as:309-317) and `CylinderDynamicSkin.rotate`
## (CylinderDynamicSkin.as:85-100): the barrel turns at `BARREL_MAX_SPEED × state` radians per second,
## and what the eye sees is its texture sliding along U by `rotation × radius × real2UVratio` modulo one
## period of the strip. The accumulation is kept already wrapped — the same number, without a float
## that grows for as long as the gun keeps firing.
func _update_barrel_skin(delta_s: float, state: float) -> void:
	var speed: float = BARREL_MAX_SPEED_RAD_S * state
	if speed <= BARREL_MIN_SPEED_RAD_S:
		return
	var barrel: MeshInstance3D = _find_barrel()
	if barrel == null:
		return
	_barrel_scroll = fposmod(_barrel_scroll + speed * delta_s * _barrel_uv_per_radian, TankParts.BARREL_UV_PERIOD)
	barrel.set_instance_shader_parameter(&"barrel_scroll", _barrel_scroll)


## The turret's `Barrel` surface, or null for a tank whose turret model has none (no data folder on
## this machine). Looked up again if the tank was rebuilt under it.
func _find_barrel() -> MeshInstance3D:
	if _barrel != null and is_instance_valid(_barrel):
		return _barrel
	_barrel = null
	var turret: Node3D = _weapon.turret_node() if _weapon != null else null
	if turret == null:
		return null
	_barrel = turret.get_node_or_null(NodePath(TankModel.BARREL_NAME)) as MeshInstance3D
	if _barrel != null:
		var part: TankParts.Part = TankParts.get_part(TankParts.Kind.TURRET, _weapon.stats.turret_id, _weapon.stats.modification)
		_barrel_uv_per_radian = part.barrel_uv_per_radian if part != null else 0.0
	return _barrel


## `destroyEffects` (`:212-239`): target cleared (`:214`), shot effect stopped — its smoke finishes on
## its own (`:215`, `:241-248`) —, the shoot loop cut when the gun was at full spin (`:218-221`), both
## lights stopped (`:228-237`), which for a [StreamEffects.StreamLight] is the 250 ms fade.
func destroy_effects() -> void:
	_prune()
	clear_target()
	if _shot != null:
		_shot.stop()
		_shot = null
	if _state >= 1.0:
		_sound.stop_sound()
	_stop_lights()


## The weapon is leaving the tree (death, a turret swap, the end of the battle): nothing this object
## made may outlive it — the loops in particular, which nobody else holds (`MachineGunSoundManager.destroy`,
## `:163-173`). The lights are dropped rather than faded: a fade needs a frame nobody may give it.
func destroy() -> void:
	_prune()
	clear_target()
	if _shot != null:
		_shot.stop()
		_shot = null
	for light: StreamEffects.StreamLight in [_muzzle_light, _stream_light]:
		if is_instance_valid(light) and not light.is_queued_for_deletion():
			light.queue_free()
	_muzzle_light = null
	_stream_light = null
	_sound.destroy()


## How many nodes this object currently keeps alive: the shot effect, the two lights and the voices.
## The weapon check reads it to prove a spin-down leaves nothing behind.
func live_node_count() -> int:
	_prune()
	var count: int = 0
	if is_instance_valid(_shot):
		count += 1
	for light: StreamEffects.StreamLight in [_muzzle_light, _stream_light]:
		if is_instance_valid(light):
			count += 1
	return count + _sound.live_voice_count()


## The shot effect of the current burst, or null.
func shot_effect() -> ShotEffect:
	_prune()
	return _shot


## Which of the five states the sound machine is in.
func sound_state() -> SoundState:
	return _sound.state()


## The sound machine, for the check.
func sound_machine() -> SoundMachine:
	return _sound


## True while the last fan handed over a target.
func has_target() -> bool:
	return _has_hit


## The muzzle light of the current burst, or null.
func muzzle_light() -> StreamEffects.StreamLight:
	_prune()
	return _muzzle_light


## The stream-end light of the current burst, or null.
func stream_light() -> StreamEffects.StreamLight:
	_prune()
	return _stream_light


# --- Shooting ---------------------------------------------------------------------------------------


## `updateEffectsForShooting` (`:250-268`) without the band step (`:260-267`, class comment).
func _update_effects_for_shooting() -> void:
	_create_shot_effect()
	if _has_hit and _hit_effect_time_s >= HIT_EFFECT_INTERVAL_S:
		_hit_effect_time_s = 0.0
		_create_hit_effect()


## `createHitGraphicEffect` (`:283-295`): only for a hit on the map (`:287`) — a tank gets sparkles,
## never dust.
func _create_hit_effect() -> void:
	if _is_hit_in_tank:
		return
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	HitEffect.spawn(parent, _target, _dust, _crumbs)


## `createShotEffect` (`:297-307`): the shot effect and both lights, once per burst.
func _create_shot_effect() -> void:
	if _shot != null:
		return
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	_shot = ShotEffect.spawn(parent, _fire_along, _fire_across, _sparkles, _tank_sparkles, _smoke,
		tracer_texture(), _muzzle, _direction)
	if _shot == null:
		return
	if _has_hit:
		_shot.set_target(_target, _is_hit_in_tank)
	_create_lights(parent)


# --- Lights -----------------------------------------------------------------------------------------


## `createLightEffect` (`:319-339`): a muzzle light welded to the turret at the muzzle marker
## (`MuzzlePositionProvider`, `:326-327`) and a stream-end light on a
## `CollisionObject3DPositionProvider(turret, muzzle, detector, 1500)` (`:334-335`), each an
## `OmniStreamLightEffect` playing `vulcan_m<N>_muzzle` once and then looping `vulcan_m<N>_shot`
## (`:328`, `:336`; `OmniStreamLightEffect.as:14-27`) — the [StreamEffects.StreamLight] of the stream
## family, lap jitter and 250 ms fade included. Both are created behind a null test (`:323`, `:331`),
## so a burst never doubles them.
func _create_lights(parent: Node3D) -> void:
	_prune()
	var turret: Node3D = _weapon.turret_node()
	if turret == null:
		return
	var start_curve: Dictionary = WeaponLights.animation(_light_id("muzzle"))
	var loop_curve: Dictionary = WeaponLights.animation(_light_id("shot"))
	if not is_instance_valid(_muzzle_light):
		_muzzle_light = StreamEffects.StreamLight.start(parent, start_curve, loop_curve, turret,
			_weapon.muzzle_local(), Vector3.ZERO)
	if not is_instance_valid(_stream_light):
		_stream_light_distance_m = 0.0
		_stream_light = StreamEffects.StreamLight.start(parent, start_curve, loop_curve, null,
			Vector3.ZERO, _stream_light_point())


## `CollisionObject3DPositionProvider.updateObjectPosition` → `initPosition` (`:83-86`, `:62-82`),
## every frame the light is alive, its fade included (`StreamLightEffect.as:73`).
func _place_stream_light() -> void:
	_prune()
	if is_instance_valid(_stream_light):
		_stream_light.place_at(_stream_light_point())


## `CollisionObject3DPositionProvider.initPosition` (`:62-82`): half way to the first map hit within
## 15 m of the barrel origin, or half way to 15 m (`:65-69`), smoothed by a fifth per frame past a
## 0.20 m jump (`:70-78`).
func _stream_light_point() -> Vector3:
	var target_m: float = STREAM_LIGHT_RANGE_M * STREAM_LIGHT_COEFF
	var tank: PlayerTank = _weapon.tank_node()
	if tank != null and tank.is_inside_tree():
		var space: PhysicsDirectSpaceState3D = tank.get_world_3d().direct_space_state
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			_barrel_origin, _barrel_origin + _direction * STREAM_LIGHT_RANGE_M)
		query.collision_mask = STATIC_COLLISION_MASK
		query.hit_back_faces = true
		var result: Dictionary = space.intersect_ray(query)
		if not result.is_empty():
			target_m = _barrel_origin.distance_to(result["position"]) * STREAM_LIGHT_COEFF
	var step: float = target_m - _stream_light_distance_m
	if absf(step) <= STREAM_LIGHT_SNAP_M:
		_stream_light_distance_m = target_m
	else:
		_stream_light_distance_m += step * STREAM_LIGHT_SMOOTH
	return _barrel_origin + _direction * _stream_light_distance_m


## `muzzleLightEffect.stop(); lightEffect.stop()` (`:228-237`): both begin their 250 ms fade
## (`StreamLightEffect.as:102-106`) and free themselves at its end.
func _stop_lights() -> void:
	_prune()
	for light: StreamEffects.StreamLight in [_muzzle_light, _stream_light]:
		if is_instance_valid(light):
			light.stop()
	_muzzle_light = null
	_stream_light = null


## Forgets the nodes that freed themselves under this object — a shot effect whose smoke ran out, a
## light at the end of its fade, or anything the field took with it. A freed instance in a typed
## member is not an error until it is handed to a typed parameter or an inferred typed array, and
## every method that does so calls this first.
func _prune() -> void:
	if not is_instance_valid(_shot):
		_shot = null
	if not is_instance_valid(_muzzle_light):
		_muzzle_light = null
	if not is_instance_valid(_stream_light):
		_stream_light = null


# --- Shared helpers -------------------------------------------------------------------------------


## `<asset id>_m<N>_<event>`, the `sfx_data.json` key (LightDataManager.as:39-46).
func _light_id(event: String) -> String:
	return "%s_m%d_%s" % [_weapon.stats.asset_id, _weapon.stats.art_modification, event]


## Where world-space effects go — the weapon's choice, which is [HitscanWeapon]'s.
func _effect_parent() -> Node3D:
	return _weapon.effect_parent()


## Where the turret-mounted sounds sit this frame (`MobileSound3DEffect` reads `turret.x/y/z`,
## MobileSound3DEffect.as:95-97).
func _turret_point() -> Vector3:
	var turret: Node3D = _weapon.turret_node()
	if turret != null and turret.is_inside_tree():
		return turret.global_position
	return _muzzle


## The active camera, or null in a headless tool.
static func camera_of(node: Node3D) -> Camera3D:
	if node == null or not node.is_inside_tree():
		return null
	return node.get_viewport().get_camera_3d()


## `SFXUtils.calculateAlphaForObject` (SFXUtils.as:88-108): `1 − |dot(toCamera, direction)|^power /
## divisor`, the dot inverted for [param invert], floored at 0.
static func view_alpha(object_point: Vector3, camera: Camera3D, direction: Vector3, invert: bool,
		power: float, divisor: float) -> float:
	if camera == null:
		return 1.0
	var to_camera: Vector3 = camera.global_position - object_point
	if to_camera.length_squared() <= 0.0:
		return 1.0
	var dot: float = absf(to_camera.normalized().dot(direction))
	if invert:
		dot = 1.0 - dot
	return maxf(1.0 - pow(dot, power) / divisor, 0.0)


## `StaticObject3DPositionProvider.updateObjectPosition` (`:32-41`): [param point] pushed
## [param offset_m] toward the camera; the point itself when there is none.
static func toward_camera(point: Vector3, camera: Camera3D, offset_m: float) -> Vector3:
	if camera == null:
		return point
	var to_camera: Vector3 = camera.global_position - point
	if to_camera.length_squared() <= 0.0:
		return point
	return point + to_camera.normalized() * offset_m


## `segment` of Tracer.as:54 in metres: `4 × 0.30 m × height / width` of the strip — 38.40 m for
## the 32 × 1024 `tracer.png`.
static func tracer_segment_m(strip: Texture2D) -> float:
	if strip == null or strip.get_width() <= 0:
		return TRACER_SEGMENT_WIDTHS * TRACER_WIDTH_M
	return TRACER_SEGMENT_WIDTHS * TRACER_WIDTH_M * float(strip.get_height()) / float(strip.get_width())


## The tracer strip with the BCSH filter baked into its pixels — `getTracerMaterial` runs
## `GraphicsUtils.createFilteredImage` over the bitmap once (MachineGunSFXData.as:88-91,
## GraphicsUtils.as:51-56). 32 × 1024 pixels, done once per process. Null when the strip is missing.
static func tracer_texture() -> Texture2D:
	if _filtered_tracer != null:
		return _filtered_tracer
	var source: Texture2D = WeaponAssets.texture(TEXTURE_FOLDER.path_join(TRACER_FILE))
	if source == null:
		return null
	var image: Image = source.get_image()
	if image == null or image.is_empty():
		return source
	image = image.duplicate() as Image
	image.convert(Image.FORMAT_RGBA8)
	var matrix: Basis = color_matrix()
	var offset: Vector3 = color_offset()
	for y: int in image.get_height():
		for x: int in image.get_width():
			var pixel: Color = image.get_pixel(x, y)
			var rgb: Vector3 = (matrix * Vector3(pixel.r, pixel.g, pixel.b) + offset).clamp(Vector3.ZERO, Vector3.ONE)
			image.set_pixel(x, y, Color(rgb.x, rgb.y, rgb.z, pixel.a))
	var filtered: ImageTexture = ImageTexture.create_from_image(image)
	filtered.resource_name = "tracer_bcsh.png"
	_filtered_tracer = filtered
	return _filtered_tracer


## The 3 × 3 part of `BCSHFilter.createFilter(10, 3, 34, 2.4)`'s matrix, for 0..1 channels; the
## additive part is [method color_offset]. `AdjustColor.CalculateFinalMatrix` (AdjustColor.as:106-118)
## multiplies with `DynamicMatrix.Multiply`'s default PREPEND order (`this = other × this`,
## DynamicMatrix.as:127-224, the else branch at `:182-222`), so the product is
## `hue × saturation × contrast × brightness` and brightness is applied first.
static func color_matrix() -> Basis:
	_build_bcsh()
	return _bcsh_basis


## The offset half of the BCSH filter, already divided by 255.
static func color_offset() -> Vector3:
	_build_bcsh()
	return _bcsh_offset


## `AdjustColor` (AdjustColor.as:24-90) over `ColorMatrix` (ColorMatrix.as:19-122), transcribed:
##   * brightness 10 → `+10` on each channel (SetBrightnessMatrix, `:19-28`);
##   * contrast 3 → `0.04 × 127 + 127 = 132.08` (AdjustColor.as:45), scale `132.08 / 127`, offset
##     `0.5 × (127 − 132.08)` (SetContrastMatrix, `:30-44`);
##   * saturation 34 → `s = 1 + 3 × 34 / 100 = 2.02` (AdjustColor.as:67), `(1 − s) × luminance + s × I`
##     (SetSaturationMatrix, `:46-65`);
##   * hue 2.4° → the three-term rotation matrix of SetHueMatrix (`:67-122`) at `2.4 × π / 180`
##     (AdjustColor.as:88).
static func _build_bcsh() -> void:
	if _bcsh_built:
		return
	# Brightness: identity with an offset of 10 channel units.
	var brightness_m: Basis = Basis.IDENTITY
	var brightness_o: Vector3 = Vector3.ONE * (BCSH_BRIGHTNESS / CHANNEL_MAX)
	# Contrast.
	var contrast_value: float = BCSH_CONTRAST_DELTA * 127.0 + 127.0
	var contrast_scale: float = contrast_value / 127.0
	var contrast_m: Basis = Basis.IDENTITY.scaled(Vector3.ONE * contrast_scale)
	var contrast_o: Vector3 = Vector3.ONE * (0.5 * (127.0 - contrast_value) / CHANNEL_MAX)
	# Saturation.
	var s: float = 1.0 + 3.0 * BCSH_SATURATION / 100.0
	var saturation_m: Basis = _rows(
		Vector3((1.0 - s) * LUMINANCE.x + s, (1.0 - s) * LUMINANCE.y, (1.0 - s) * LUMINANCE.z),
		Vector3((1.0 - s) * LUMINANCE.x, (1.0 - s) * LUMINANCE.y + s, (1.0 - s) * LUMINANCE.z),
		Vector3((1.0 - s) * LUMINANCE.x, (1.0 - s) * LUMINANCE.y, (1.0 - s) * LUMINANCE.z + s))
	# Hue (ColorMatrix.as:78-110): `A + cos × B + sin × C`, written row by row as SetValue(row, col).
	var angle: float = deg_to_rad(BCSH_HUE_DEGREES)
	var c: float = cos(angle)
	var sn: float = sin(angle)
	var hue_m: Basis = _rows(
		Vector3(0.213 + c * (1.0 - 0.213) + sn * (-0.213), 0.715 + c * (-0.715) + sn * (-0.715), 0.072 + c * (-0.072) + sn * (1.0 - 0.072)),
		Vector3(0.213 + c * (-0.213) + sn * 0.143, 0.715 + c * (1.0 - 0.715) + sn * 0.14, 0.072 + c * (-0.072) + sn * (-0.283)),
		Vector3(0.213 + c * (-0.213) + sn * (-(1.0 - 0.213)), 0.715 + c * (-0.715) + sn * 0.715, 0.072 + c * (1.0 - 0.072) + sn * 0.072))
	# Compose affine maps: (M2, o2) after (M1, o1) is (M2 × M1, M2 × o1 + o2).
	var m: Basis = brightness_m
	var o: Vector3 = brightness_o
	m = contrast_m * m
	o = contrast_m * o + contrast_o
	m = saturation_m * m
	o = saturation_m * o
	m = hue_m * m
	o = hue_m * o
	_bcsh_basis = m
	_bcsh_offset = o
	_bcsh_built = true


## A [Basis] whose matrix rows are the three vectors, so `basis * v` is the row-vector product Flash
## computes (`red = m00 r + m01 g + m02 b + m04`).
static func _rows(r0: Vector3, r1: Vector3, r2: Vector3) -> Basis:
	return Basis(Vector3(r0.x, r1.x, r2.x), Vector3(r0.y, r1.y, r2.y), Vector3(r0.z, r1.z, r2.z))


## The shared sprite shader. The body is [BillboardSheet]'s frame-rect shader plus a per-plane alpha
## (`Object3D.alpha`) and the BCSH matrix (identity for everything but the two fire sheets), under
## [constant EffectMaterial.SHADER_HEADER]; the blend is the material's.
static func sprite_shader() -> Shader:
	if _shader == null:
		_shader = EffectMaterial.make_shader(SPRITE_SHADER_BODY)
	return _shader


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): the sprite shader's pipelines
## through [method SpritePlane.create] — ADD on both unit quads (the two fire planes) and "normal" on the centred
## one (sparkles, smoke, crumbs) — on the blank texture, [constant EffectMaterial.WARM_SIZE_M] across at
## [method EffectMaterial.warm_spot]; the tracer is [method TrailQuad.warm]'s. The planes are placed once, as
## [method ShotEffect.spawn] places its own; the caller frees them. Nothing when [param field] is not in the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var texture: Texture2D = EffectMaterial.blank_texture()
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	var along: SpritePlane = SpritePlane.create(field, null, texture, true, true, color_matrix(), color_offset())
	if along != null:
		along.place_along(spot, camera.global_basis.x, EffectMaterial.WARM_SIZE_M, EffectMaterial.WARM_SIZE_M, camera)
		nodes.append(along)
	var across: SpritePlane = SpritePlane.create(field, null, texture, true, false, color_matrix(), color_offset())
	if across != null:
		across.place_billboard(spot, EffectMaterial.WARM_SIZE_M, 0.0, camera)
		nodes.append(across)
	var plain: SpritePlane = SpritePlane.create(field, null, texture, false, false, Basis.IDENTITY, Vector3.ZERO)
	if plain != null:
		plain.place_billboard(spot, EffectMaterial.WARM_SIZE_M, 0.0, camera)
		nodes.append(plain)
	return nodes


## The sprite shader's body: frame rect, plane alpha, colour matrix, and Godot's own proximity fade
## for the soft-particles setting (the same reconstruction billboard_sheet.gd:54-73 carries). The matrix is
## `BCSHFilter`'s ColorMatrixFilter, which Flash runs on the 8-bit display channels, so it is applied to the RAW
## texel (effect_colour.gdshaderinc); on linear values its +10 brightness lifted black by ~49 levels. The
## tracer's copy is baked on the CPU on the same raw pixels ([method tracer_texture]).
const SPRITE_SHADER_BODY: String = """
uniform sampler2D sheet_texture : filter_linear, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec4 frame_uv = vec4(0.0, 0.0, 1.0, 1.0);
uniform float plane_alpha = 1.0;
uniform mat3 color_matrix = mat3(1.0);
uniform vec3 color_offset = vec3(0.0);
uniform float fade_distance = 0.0;

void fragment() {
	vec4 texel = texture(sheet_texture, frame_uv.xy + UV * frame_uv.zw);
	vec3 display_rgb = clamp(color_matrix * texel.rgb + color_offset, 0.0, 1.0);
	float texel_alpha = texel.a * plane_alpha;
	if (fade_distance > 0.0) {
		float depth_raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
		vec4 depth_view = INV_PROJECTION_MATRIX * ARENA_DEPTH_NDC(SCREEN_UV, depth_raw);
		depth_view.xyz /= depth_view.w;
		texel_alpha *= clamp(1.0 - smoothstep(depth_view.z + fade_distance, depth_view.z, VERTEX.z), 0.0, 1.0);
	}
	vec4 fx = fx_composite(display_rgb, texel_alpha, SCREEN_UV, -VERTEX.z);
	ALBEDO = fx.rgb;
	ALPHA = fx.a;
}
"""


## The unit quad of `AnimatedPlane.createFaces` (AnimatedPlane.as:44-52): x across `[−0.5, 0.5]`,
## y along — centred `[−0.5, 0.5]` for [param anchored] false, `[0, 1]` for the fire-along plane
## whose origin is shifted by half its length (`param4 = FIRE_ALONG_LENGTH * 0.5`,
## MachineGunShotEffect.as:55) — with UVs `(0,0) (0,1) (1,1) (1,0)` for a, b, c, d (`:49`): the
## frame's top at +y, its left at −x; both windings (`:50`), so the material culls nothing.
static func unit_mesh(anchored: bool) -> ArrayMesh:
	var slot: int = 1 if anchored else 0
	if _unit_meshes[slot] != null:
		return _unit_meshes[slot]
	var bottom: float = 0.0 if anchored else -0.5
	var top: float = 1.0 if anchored else 0.5
	var vertices: PackedVector3Array = PackedVector3Array([
		Vector3(-0.5, top, 0.0),    # a — left, top
		Vector3(-0.5, bottom, 0.0), # b — left, bottom
		Vector3(0.5, bottom, 0.0),  # c — right, bottom
		Vector3(0.5, top, 0.0),     # d — right, top
	])
	var uvs: PackedVector2Array = PackedVector2Array([
		Vector2(0.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0),
	])
	var indices: PackedInt32Array = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var surface: Array = []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = vertices
	surface[Mesh.ARRAY_TEX_UV] = uvs
	surface[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	_unit_meshes[slot] = mesh
	return mesh


# ====================================================================================================
# Inner classes
# ====================================================================================================


## One textured quad showing a frame of a sheet (or a whole still), with the alpha and the colour
## matrix the shader takes. It is both `AnimatedPlane` (AnimatedPlane.as) and `AnimatedSprite3D`
## (engine3d/AnimatedSprite3D.as): [method set_time] is the former's `setTime`, [method advance] the
## latter's `update`. The owner places it — this node knows nothing about muzzles or cameras.
class SpritePlane extends MeshInstance3D:
	var _material: ShaderMaterial = null
	var _sheet: WeaponAssets.Sheet = null
	## `numFrames` (AnimatedPlane.as:27, AnimatedSprite3D.as:14) — 1 for a still.
	var _frame_count: int = 1
	## `fps` (AnimatedSprite3D.as:16) / `framesPerTimeUnit` (AnimatedPlane.as:29).
	var _fps: float = 0.0
	## `currentFrame` (AnimatedSprite3D.as:18), fractional.
	var _frame: float = 0.0
	## `looped` (AnimatedSprite3D.as:10).
	var looped: bool = false

	## Builds a plane under [param parent] showing [param sheet] (or [param still] when the sheet is
	## null); [param additive] picks the blend, [param anchored] the unit quad, [param matrix] and
	## [param offset] the colour transform. Null when there is nothing to draw.
	static func create(parent: Node3D, sheet: WeaponAssets.Sheet, still: Texture2D, additive: bool,
			anchored: bool, matrix: Basis, offset: Vector3) -> SpritePlane:
		var texture: Texture2D = sheet.texture if sheet != null else still
		if parent == null or texture == null:
			return null
		var plane: SpritePlane = SpritePlane.new()
		plane.name = "VulcanSprite"
		plane._sheet = sheet
		plane._frame_count = maxi(sheet.frame_count, 1) if sheet != null else 1
		plane._fps = sheet.fps if sheet != null else 0.0
		plane.mesh = VulcanEffects.unit_mesh(anchored)
		var material: ShaderMaterial = ShaderMaterial.new()
		material.shader = VulcanEffects.sprite_shader()
		EffectMaterial.configure(material, additive)
		material.set_shader_parameter(&"sheet_texture", texture)
		material.set_shader_parameter(&"color_matrix", matrix)
		material.set_shader_parameter(&"color_offset", offset)
		material.set_shader_parameter(&"fade_distance",
			VulcanEffects.SOFT_ATTENUATION_M if GraphicsSettings.soft_particles_enabled() else 0.0)
		plane._material = material
		plane.material_override = material
		# `useShadowMap = false`, `useLight = false` (SFXUtils.as:82-85, AnimatedSprite3D.as:23-24).
		plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		plane.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		plane.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
		plane.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		parent.add_child(plane)
		plane.set_frame_index(0)
		return plane

	## `setFrameIndex` (AnimatedSprite3D.as:54-58): frame [param index] modulo the count.
	func set_frame_index(index: int) -> void:
		if _material == null:
			return
		var rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0)
		if _sheet != null and _frame_count > 0:
			rect = _sheet.frame_uv(posmod(index, _frame_count))
		_material.set_shader_parameter(&"frame_uv", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))

	## `AnimatedPlane.setTime` (`:71-79`): `int(time × fps)`, capped at the last frame. The callers
	## pass `time % getOneLoopTime()` (MachineGunShotEffect.as:249, `:252`), so the cap is only reached
	## by rounding.
	func set_time(time_s: float) -> void:
		var index: int = int(time_s * _fps)
		if index >= _frame_count:
			index = _frame_count - 1
		set_frame_index(maxi(index, 0))

	## `getOneLoopTime` (AnimatedPlane.as:88-91), seconds; 0 for a still.
	func loop_time_s() -> float:
		if _fps <= 0.0:
			return 0.0
		return float(_frame_count) / _fps

	## `AnimatedSprite3D.update` (`:68-83`): `currentFrame += fps × dt`, wrapped when looped and held on
	## the last frame otherwise.
	func advance(delta_s: float) -> void:
		_frame += _fps * delta_s
		if _frame >= float(_frame_count):
			if looped:
				_frame = fmod(_frame, float(_frame_count))
			else:
				_frame = float(_frame_count - 1)
		set_frame_index(int(_frame))

	## `Object3D.alpha`.
	func set_alpha(alpha: float) -> void:
		if _material != null:
			_material.set_shader_parameter(&"plane_alpha", clampf(alpha, 0.0, 1.0))

	## `SFXUtils.alignObjectPlaneToView` for an anchored plane (SFXUtils.as:30-75): local +Y along
	## [param direction] from [param origin], the face rolled about it toward [param camera] — the
	## frame trail_quad.gd:277-307 builds. [param width_m] across, [param length_m] along.
	func place_along(origin: Vector3, direction: Vector3, width_m: float, length_m: float, camera: Camera3D) -> void:
		var fwd: Vector3 = direction.normalized()
		var face: Vector3 = Vector3.ZERO
		if camera != null:
			face = camera.global_position - origin
			face -= fwd * face.dot(fwd)
		if face.length_squared() <= 0.000001:
			face = fwd.cross(Vector3.UP)
			if face.length_squared() <= 0.000001:
				face = fwd.cross(Vector3.RIGHT)
		face = face.normalized()
		var side: Vector3 = fwd.cross(face).normalized()
		global_transform = Transform3D(Basis(side * width_m, fwd * length_m, face), origin)

	## A camera-facing sprite of [param size_m] at [param point], rolled [param roll] radians about
	## the view axis — `Sprite3D` with its `rotation` (Smoke.as:67). Without a camera the sprite keeps
	## the world axes.
	func place_billboard(point: Vector3, size_m: float, roll: float, camera: Camera3D) -> void:
		var frame: Basis = camera.global_basis if camera != null else Basis.IDENTITY
		if roll != 0.0:
			frame = frame * Basis(Vector3(0.0, 0.0, 1.0), roll)
		global_transform = Transform3D(frame.scaled(Vector3.ONE * size_m), point)


## `Smoke` over `ParticleSystem` (Smoke.as, ParticleSystem.as): up to five camera-facing puffs,
## one every [member _interval_s], each rising at [member _speed_mps] and dying [member _top_m] up,
## with the triangular alpha of Smoke.as:65 and the roll of `:67`.
class PuffSystem extends RefCounted:
	## One puff: its sprite, its birth height and its birth roll (SmokeParticle.as:13-15).
	class Puff extends RefCounted:
		var sprite: SpritePlane = null
		var point: Vector3 = Vector3.ZERO
		var initial_y: float = 0.0
		var initial_roll: float = 0.0

	var _parent: Node3D = null
	var _sheet: WeaponAssets.Sheet = null
	var _size_m: float = 1.0
	var _speed_mps: float = 1.0
	var _top_m: float = 1.0
	var _interval_s: float = 1.0
	var _max_count: int = VulcanEffects.SMOKE_MAX_COUNT
	## `emit`, `time` (ParticleSystem.as:12-16).
	var _emit: bool = false
	var _time_s: float = 0.0
	var _emitter: Vector3 = Vector3.ZERO
	var _puffs: Array[Puff] = []

	func _init(parent: Node3D, sheet: WeaponAssets.Sheet, size_m: float, speed_mps: float, top_m: float,
			interval_s: float) -> void:
		_parent = parent
		_sheet = sheet
		_size_m = size_m
		_speed_mps = speed_mps
		_top_m = top_m
		_interval_s = interval_s

	## `start()` / `stop()` (ParticleSystem.as:34-42).
	func start() -> void:
		_emit = true

	func stop() -> void:
		_emit = false

	## `setEmitterPosition` (Smoke.as:46-49).
	func set_emitter(point: Vector3) -> void:
		_emitter = point

	## How many puffs are alive.
	func count() -> int:
		return _puffs.size()

	## `ParticleSystem.update` (`:44-69`): emit on the interval while emitting and under the cap, step
	## every puff, drop the dead ones; true while emitting or while any puff lives.
	func update(delta_s: float, camera: Camera3D) -> bool:
		if _emit:
			_time_s += delta_s
			if _time_s >= _interval_s:
				_time_s = 0.0
				if _puffs.size() < _max_count:
					_create()
		var alive: Array[Puff] = []
		for puff: Puff in _puffs:
			if _step(puff, delta_s, camera):
				alive.append(puff)
			else:
				_delete(puff)
		_puffs = alive
		return _emit or not _puffs.is_empty()

	## `clear()` (ParticleSystem.as:71-80): every puff gone, emission off.
	func clear() -> void:
		for puff: Puff in _puffs:
			_delete(puff)
		_puffs.clear()
		_emit = false

	## `Smoke.onCreateParticle` (`:51-56`): a puff at the emitter with a random roll; the sheet plays
	## once, `looped` false (SmokeParticle.as:30 sets the data and nothing sets the flag).
	func _create() -> void:
		if _sheet == null or _parent == null:
			return
		var puff: Puff = Puff.new()
		puff.sprite = SpritePlane.create(_parent, _sheet, null, false, false, Basis.IDENTITY, Vector3.ZERO)
		if puff.sprite == null:
			return
		puff.point = _emitter
		puff.initial_y = _emitter.y
		puff.initial_roll = randf() * TAU
		_puffs.append(puff)

	## `Smoke.onUpdateParticle` (`:58-72`). `sprite.z` is Alternativa's up, Godot's +Y.
	func _step(puff: Puff, delta_s: float, camera: Camera3D) -> bool:
		if not is_instance_valid(puff.sprite):
			return false
		puff.sprite.advance(delta_s)
		puff.point.y += _speed_mps * delta_s
		var rise: float = puff.point.y - puff.initial_y
		var alpha: float = 1.0 - absf(_top_m / 2.0 - rise) * 2.0 / _top_m
		puff.sprite.set_alpha(alpha)
		puff.sprite.place_billboard(puff.point, _size_m, puff.initial_roll + alpha * VulcanEffects.SMOKE_ROLL_PER_ALPHA, camera)
		return rise < _top_m

	func _delete(puff: Puff) -> void:
		if is_instance_valid(puff.sprite):
			puff.sprite.queue_free()
		puff.sprite = null


## `Crumbs` over `ParticleSystem` (Crumbs.as): up to five debris sprites thrown from the hit point,
## falling under gravity, fading and growing over 0.2 s, with the two D-10 fixes of
## [constant VulcanEffects.CRUMB_INTERVAL_S] and [constant VulcanEffects.CRUMB_REFERENCE_FRAME_RATE].
class CrumbSystem extends RefCounted:
	## One crumb: sprite, drawn size, world point, velocity in metres per second and age
	## (CrumbsParticle.as:13-17).
	class Crumb extends RefCounted:
		var sprite: SpritePlane = null
		var size_m: float = 1.0
		var point: Vector3 = Vector3.ZERO
		var velocity: Vector3 = Vector3.ZERO
		var time_s: float = 0.0

	var _parent: Node3D = null
	var _texture: Texture2D = null
	var _emit: bool = false
	var _time_s: float = 0.0
	var _emitter: Vector3 = Vector3.ZERO
	var _crumbs: Array[Crumb] = []

	func _init(parent: Node3D, texture: Texture2D) -> void:
		_parent = parent
		_texture = texture

	func start() -> void:
		_emit = true

	func stop() -> void:
		_emit = false

	func set_emitter(point: Vector3) -> void:
		_emitter = point

	## How many crumbs are alive.
	func count() -> int:
		return _crumbs.size()

	## `ParticleSystem.update` (`:44-69`) with the authored 0.1 s interval.
	func update(delta_s: float, camera: Camera3D) -> bool:
		if _emit:
			_time_s += delta_s
			if _time_s >= VulcanEffects.CRUMB_INTERVAL_S:
				_time_s = 0.0
				if _crumbs.size() < VulcanEffects.CRUMB_MAX_COUNT:
					_create()
		var alive: Array[Crumb] = []
		for crumb: Crumb in _crumbs:
			if _step(crumb, delta_s, camera):
				alive.append(crumb)
			else:
				_delete(crumb)
		_crumbs = alive
		return _emit or not _crumbs.is_empty()

	func clear() -> void:
		for crumb: Crumb in _crumbs:
			_delete(crumb)
		_crumbs.clear()
		_emit = false

	## `Crumbs.onCreateParticle` (`:56-68`): size `130 + random × 65` cm, a direction of
	## `(random × 2 − 1, −random, random × 2 − 1)` in Alternativa's axes (x, forward y, up z) scaled to
	## `SPEED`, here turned into metres per second by the 60 fps reference.
	func _create() -> void:
		if _texture == null or _parent == null:
			return
		var crumb: Crumb = Crumb.new()
		crumb.sprite = SpritePlane.create(_parent, null, _texture, false, false, Basis.IDENTITY, Vector3.ZERO)
		if crumb.sprite == null:
			return
		crumb.size_m = VulcanEffects.CRUMB_MIN_SIZE_M + randf() * VulcanEffects.CRUMB_MIN_SIZE_M / 2.0
		var tanki_direction: Vector3 = Vector3(randf() * 2.0 - 1.0, -randf(), randf() * 2.0 - 1.0)
		var direction: Vector3 = TankiSpace.to_godot_vector(tanki_direction).normalized()
		crumb.velocity = direction * (VulcanEffects.CRUMB_SPEED_CM_PER_FRAME * VulcanEffects.CRUMB_REFERENCE_FRAME_RATE * 0.01)
		crumb.point = _emitter
		crumb.time_s = 0.0
		_crumbs.append(crumb)

	## `Crumbs.onUpdateParticle` (`:70-97`): gravity on the up component, the step, the age, the alpha
	## `1 − t / MAX_TIME`, the scale `max(1 − alpha, MIN_SCALE)`.
	func _step(crumb: Crumb, delta_s: float, camera: Camera3D) -> bool:
		if not is_instance_valid(crumb.sprite):
			return false
		crumb.velocity.y -= VulcanEffects.CRUMB_GRAVITY_CM_PER_FRAME_S * VulcanEffects.CRUMB_REFERENCE_FRAME_RATE * 0.01 * delta_s
		crumb.point += crumb.velocity * delta_s
		crumb.time_s = minf(crumb.time_s + delta_s, VulcanEffects.CRUMB_MAX_TIME_S)
		var alpha: float = 1.0 - crumb.time_s / VulcanEffects.CRUMB_MAX_TIME_S
		var scale: float = maxf(1.0 - alpha, VulcanEffects.CRUMB_MIN_SCALE)
		crumb.sprite.set_alpha(alpha)
		crumb.sprite.place_billboard(crumb.point, crumb.size_m * scale, 0.0, camera)
		return alpha > 0.0

	func _delete(crumb: Crumb) -> void:
		if is_instance_valid(crumb.sprite):
			crumb.sprite.queue_free()
		crumb.sprite = null


## `MachineGunShotEffect` (machinegun/sfx/MachineGunShotEffect.as): the muzzle planes, the tracer,
## the sparkles and the muzzle smoke of one burst. Self-animating in [method _process], the way the
## battlefield's effect loop drove `play()`; the weapon only feeds it the gun frame and the target.
## After [method stop] it lives until its last smoke puff has risen (`isPlaying || isShooting`,
## `:165`) and then frees itself.
class ShotEffect extends Node3D:
	var _fire_along: SpritePlane = null
	var _fire_across: SpritePlane = null
	var _sparkles: SpritePlane = null
	var _tank_sparkles: SpritePlane = null
	var _tracer: TrailQuad = null
	var _smoke: PuffSystem = null
	var _segment_m: float = 1.0
	## `offset` of Tracer.as:24, metres of UV travel.
	var _tracer_offset_m: float = 0.0
	## `time` (`:71`), seconds since the burst began — both fire planes are indexed from it.
	var _time_s: float = 0.0
	var _muzzle: Vector3 = Vector3.ZERO
	var _direction: Vector3 = Vector3.FORWARD
	var _target: Vector3 = Vector3.ZERO
	var _has_hit: bool = false
	var _is_hit_in_tank: bool = false
	## `isShooting` (`:83`) — false after [method stop].
	var _shooting: bool = true

	## Builds the effect under [param parent] and starts it (`init` + `addToContainer`, `:107-155`).
	static func spawn(parent: Node3D, fire_along: WeaponAssets.Sheet, fire_across: WeaponAssets.Sheet,
			sparkles: WeaponAssets.Sheet, tank_sparkles: WeaponAssets.Sheet, smoke: WeaponAssets.Sheet,
			tracer: Texture2D, muzzle: Vector3, direction: Vector3) -> ShotEffect:
		if parent == null:
			return null
		var effect: ShotEffect = ShotEffect.new()
		effect.name = "VulcanShotEffect"
		effect._muzzle = muzzle
		effect._direction = direction
		effect.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		# The planes are placed in this node's _process from the gun frame the weapon handed over in the tank's
		# own _process (SpinupWeapon.tick → VulcanEffects.update), so it must run after every tank, whatever the
		# field's place in the tree: before it, the planes stood one frame behind the drawn barrel (0.11-0.14 m
		# reversing at 8 m/s, weapon_check's rendering phase with the field created ahead of the tank).
		effect.process_priority = BattleScreen.PROCESS_PRIORITY_AFTER_TANK
		parent.add_child(effect)
		var matrix: Basis = VulcanEffects.color_matrix()
		var offset: Vector3 = VulcanEffects.color_offset()
		# `blendMode = BlendMode.ADD` on both fire planes (:227, :230), with the BCSH filter of
		# MachineGunSFXData.as:61-62 in the matrix.
		effect._fire_along = SpritePlane.create(effect, fire_along, null, true, true, matrix, offset)
		effect._fire_across = SpritePlane.create(effect, fire_across, null, true, false, matrix, offset)
		# The sparkles are unfiltered (`getTextureAnimation`, MachineGunSFXData.as:65-66) and take the
		# engine's default blend, "normal": MachineGunShotEffect.as:59-61 set none (docs/WEAPONS_SPEC.md §4.3).
		effect._sparkles = SpritePlane.create(effect, sparkles, null, false, false, Basis.IDENTITY, Vector3.ZERO)
		effect._tank_sparkles = SpritePlane.create(effect, tank_sparkles, null, false, false, Basis.IDENTITY, Vector3.ZERO)
		# `sparkles.looped = true`, `tankSparkles.looped = true` (:120, :122).
		if effect._sparkles != null:
			effect._sparkles.looped = true
			effect._sparkles.hide()
		if effect._tank_sparkles != null:
			effect._tank_sparkles.looped = true
			effect._tank_sparkles.hide()
		effect._smoke = PuffSystem.new(effect, smoke, VulcanEffects.SMOKE_SIZE_M, VulcanEffects.SMOKE_SPEED_MPS,
			VulcanEffects.SMOKE_TOP_M, VulcanEffects.SMOKE_INTERVAL_S)
		effect._smoke.start()
		if tracer != null:
			var origin: Vector3 = muzzle + direction * VulcanEffects.TRACER_OFFSET_M
			effect._tracer = TrailQuad.between(effect, origin, origin + direction, VulcanEffects.TRACER_WIDTH_M, tracer, true, 0)
			effect._segment_m = VulcanEffects.tracer_segment_m(tracer)
			if effect._tracer != null:
				effect._tracer.set_uv_tile_length(effect._segment_m)
		# The two fire planes are placed now, the way every other effect places itself as it is built
		# (the tracer above, [MuzzleFlash], [BillboardSheet]): the weapon builds this effect during its
		# own tick, after the field's nodes have processed, so without it both planes were drawn for one
		# frame at the world origin, where SpritePlane.create leaves them (weapon_check's rendering
		# phase measured them 17.8 m off the barrel at the start of a burst).
		effect._play_fire(VulcanEffects.camera_of(effect))
		return effect

	## `updateValues` (`:128-132`): the gun frame of this tick.
	func update_values(muzzle: Vector3, direction: Vector3) -> void:
		_muzzle = muzzle
		_direction = direction

	## `setTargetPosition` (`:168-173`).
	func set_target(point: Vector3, is_tank: bool) -> void:
		_target = point
		_has_hit = true
		_is_hit_in_tank = is_tank

	## `clearTargetPosition(false)` (`:175-179`).
	func clear_target() -> void:
		_has_hit = false

	## `kill` + `stop` (`:197-221`): the planes, the tracer and the sparkles go now; the smoke stops
	## emitting and the node lives on until its puffs are gone.
	func stop() -> void:
		_shooting = false
		if _smoke != null:
			_smoke.stop()
		if is_instance_valid(_tracer):
			_tracer.stop()
		_tracer = null
		for plane: SpritePlane in [_fire_along, _fire_across, _sparkles, _tank_sparkles]:
			if is_instance_valid(plane):
				plane.hide()

	## True until [method stop].
	func is_shooting() -> bool:
		return _shooting

	## How many smoke puffs are in the air.
	func puff_count() -> int:
		return _smoke.count() if _smoke != null else 0

	## The sparkle sprite drawn this frame — the tank one, the ground one — or null.
	func visible_sparkles() -> SpritePlane:
		if is_instance_valid(_tank_sparkles) and _tank_sparkles.visible:
			return _tank_sparkles
		if is_instance_valid(_sparkles) and _sparkles.visible:
			return _sparkles
		return null

	## The tracer, or null.
	func tracer() -> TrailQuad:
		return _tracer

	## `play` (`:157-166`): the fire planes, the tracer and sparkles, the smoke; alive while shooting or
	## while a puff still rises.
	func _process(delta: float) -> void:
		var camera: Camera3D = VulcanEffects.camera_of(self)
		if _shooting:
			_play_fire(camera)
			_play_tracer_and_sparkles(delta, camera)
		var playing: bool = _play_smoke(delta, camera)
		_time_s += delta
		if not playing and not _shooting:
			queue_free()

	## `playFire` (`:243-253`): alpha by view angle, the long plane rolled to the camera 0.10 m behind
	## the muzzle, the disc 0.35 m in front facing down the barrel, both on the burst clock.
	func _play_fire(camera: Camera3D) -> void:
		if is_instance_valid(_fire_along):
			var origin: Vector3 = _muzzle + _direction * VulcanEffects.FIRE_ALONG_OFFSET_M
			_fire_along.set_alpha(VulcanEffects.view_alpha(origin, camera, _direction, false,
				VulcanEffects.FIRE_ALONG_ALPHA_POWER, VulcanEffects.FIRE_ALONG_ALPHA_DIVISOR))
			_fire_along.place_along(origin, _direction, VulcanEffects.FIRE_ALONG_WIDTH_M, VulcanEffects.FIRE_ALONG_LENGTH_M, camera)
			var loop_s: float = _fire_along.loop_time_s()
			_fire_along.set_time(fmod(_time_s, loop_s) if loop_s > 0.0 else 0.0)
		if is_instance_valid(_fire_across):
			var centre: Vector3 = _muzzle + _direction * VulcanEffects.FIRE_ACROSS_OFFSET_M
			_fire_across.set_alpha(VulcanEffects.view_alpha(centre, camera, _direction, true,
				VulcanEffects.FIRE_ACROSS_ALPHA_POWER, VulcanEffects.FIRE_ACROSS_ALPHA_DIVISOR))
			# `rotateAcrossEffect` (:234-241) turns the disc's normal onto the gun with no roll of its
			# own: its local +X stays the turret's right, so local +Y is `gun × right` — world down for a
			# level gun, which is where the original's rotationX = −π/2 puts the frame's top.
			var right: Vector3 = _direction.cross(Vector3.UP)
			if right.length_squared() <= 0.000001:
				right = Vector3.RIGHT
			right = right.normalized()
			var down: Vector3 = _direction.cross(right).normalized()
			_fire_across.global_transform = Transform3D(
				Basis(right * VulcanEffects.FIRE_ACROSS_SIZE_M, down * VulcanEffects.FIRE_ACROSS_SIZE_M, _direction), centre)
			var loop_s: float = _fire_across.loop_time_s()
			_fire_across.set_time(fmod(_time_s, loop_s) if loop_s > 0.0 else 0.0)

	## `playTracerAndSparkles` (`:255-276`): toward the target when there is one, else straight ahead
	## for 222.22 m; the sparkle sprite for the surface at the target, pushed 0.50 m to the camera.
	func _play_tracer_and_sparkles(delta: float, camera: Camera3D) -> void:
		var tracer_direction: Vector3 = _direction
		var length_m: float = VulcanEffects.TRACER_MAX_LENGTH_M
		if _has_hit:
			var span: Vector3 = _target - _muzzle
			length_m = span.length()
			if length_m > 0.0:
				tracer_direction = span / length_m
			_play_sparkles(delta, camera)
		else:
			_hide_sparkles()
		var origin: Vector3 = _muzzle + _direction * VulcanEffects.TRACER_OFFSET_M
		var drawn_m: float = maxf(length_m - VulcanEffects.TRACER_OFFSET_M, 0.0)
		if is_instance_valid(_tracer):
			# Tracer.update (:59-68): `offset += SPEED × dt`, near V `1 + offset / segment`, far V that
			# minus `length / segment` — the far end's V is TrailQuad's scroll.
			_tracer_offset_m += VulcanEffects.TRACER_SCROLL_MPS * delta
			_tracer.set_endpoints(origin, origin + tracer_direction * drawn_m)
			_tracer.set_uv_scroll(1.0 + _tracer_offset_m / _segment_m - drawn_m / _segment_m)

	## `playSparkles` (`:278-286`): only the sprite for the surface is shown and advanced.
	func _play_sparkles(delta: float, camera: Camera3D) -> void:
		_hide_sparkles()
		var sprite: SpritePlane = _tank_sparkles if _is_hit_in_tank else _sparkles
		if not is_instance_valid(sprite):
			return
		sprite.visible = _shooting
		sprite.advance(delta)
		var size_m: float = VulcanEffects.TANK_SPARKLES_SIZE_M if _is_hit_in_tank else VulcanEffects.SPARKLES_SIZE_M
		sprite.place_billboard(VulcanEffects.toward_camera(_target, camera, VulcanEffects.SPARKLES_OFFSET_TO_CAMERA_M), size_m, 0.0, camera)

	func _hide_sparkles() -> void:
		if is_instance_valid(_sparkles):
			_sparkles.hide()
		if is_instance_valid(_tank_sparkles):
			_tank_sparkles.hide()

	## `playSmokeAndSetPlaying` (`:294-299`): the emitter rides 0.60 m in front of the muzzle.
	func _play_smoke(delta: float, camera: Camera3D) -> bool:
		if _smoke == null:
			return false
		_smoke.set_emitter(_muzzle + _direction * VulcanEffects.SMOKE_OFFSET_M)
		return _smoke.update(delta, camera)

	func _exit_tree() -> void:
		if _smoke != null:
			_smoke.clear()


## `MachineGunHitEffect` (machinegun/sfx/MachineGunHitEffect.as): dust and crumbs at a map hit,
## emitting for 0.25 s and gone when the last particle is. Self-animating, self-freeing.
class HitEffect extends Node3D:
	var _dust: PuffSystem = null
	var _crumbs: CrumbSystem = null
	var _target: Vector3 = Vector3.ZERO
	## `time` (`:38`), seconds.
	var _time_s: float = 0.0

	## `init` + `addToContainer` (`:47-62`) under [param parent] at [param target].
	static func spawn(parent: Node3D, target: Vector3, dust: WeaponAssets.Sheet, crumbs: Texture2D) -> HitEffect:
		if parent == null:
			return null
		var effect: HitEffect = HitEffect.new()
		effect.name = "VulcanHitEffect"
		effect._target = target
		effect.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		parent.add_child(effect)
		effect._dust = PuffSystem.new(effect, dust, VulcanEffects.DUST_SIZE_M, VulcanEffects.DUST_SPEED_MPS,
			VulcanEffects.DUST_TOP_M, VulcanEffects.DUST_INTERVAL_S)
		effect._crumbs = CrumbSystem.new(effect, crumbs)
		effect._dust.start()
		effect._crumbs.start()
		return effect

	## How many dust puffs and crumbs are alive.
	func particle_count() -> int:
		return _dust.count() + _crumbs.count()

	## `play` (`:69-82`): the emitter re-placed toward the camera every frame, emission stopped after
	## the life time, freed when both systems are empty.
	func _process(delta: float) -> void:
		var camera: Camera3D = VulcanEffects.camera_of(self)
		var point: Vector3 = VulcanEffects.toward_camera(_target, camera, VulcanEffects.HIT_EFFECT_OFFSET_TO_CAMERA_M)
		_dust.set_emitter(point)
		_crumbs.set_emitter(point)
		_time_s += delta
		if _time_s >= VulcanEffects.HIT_EFFECT_LIFE_S:
			_dust.stop()
			_crumbs.stop()
		var dust_alive: bool = _dust.update(delta, camera)
		var crumbs_alive: bool = _crumbs.update(delta, camera)
		if not (dust_alive or crumbs_alive):
			queue_free()

	func _exit_tree() -> void:
		if _dust != null:
			_dust.clear()
		if _crumbs != null:
			_crumbs.clear()


## `MachineGunSoundManager` (machinegun/sfx/sound/MachineGunSoundManager.as) with
## `MachineGunHitSoundEffect` folded in: one turret-mounted voice at a time in one of five states,
## the layered chain-start clip beside it, and one looping hit voice at the target.
##
## Which state a frame asks for is `MachineGunEffects.playSound` (`MachineGunEffects.as:183-210`),
## transcribed in [method play_sound] together with its `wasShooting` flag (`:92`, `:190`, `:199`,
## `:202`) — set when the loop played, cleared only when the spin has reached 0 while released, so a
## gun released, re-pressed and released again before a full spin still plays the end clip.
##
## Every voice is a [WeaponAudio] voice, so the falloff, the pan and the voice budget are the shared
## ones, and each is `createSound3D`'s `Sound3D.create(sound, 1000, 5000, 5, VOLUME)` (`:201-204`):
##   * the seek is `sound.play(startTime, loops)` (Sound3D.as:166-173, MobileSound3DEffect.as:87-94) —
##     [method WeaponAudio.play_3d]'s `seek_ms`, the clip's remainder being the voice's life;
##   * a loop returns to that same start time on every repeat (Flash's `play(startTime, loops)`), so the
##     fire loop repeats from 80 ms (`:108`) and the hit loops from 0 (MachineGunHitSoundEffect.as:63); both
##     have more than one loop, so a crowded moment only stops them and they start again when they fit
##     (MobileSound3DEffect.as:57-75, :162-174; MachineGunHitSoundEffect.as:59-67, :86-92);
##   * the position: `MobileSound3DEffect` reads the turret's position every frame
##     (MobileSound3DEffect.as:95-97), so the turret voices' point is moved each tick.
## The fail clip's fade is `MobileSound3DEffect.fade(ms)` (`:151-154`, `:98-107`): the volume walks
## to 0 over the given time and the clip then plays on silently to its end, as it did.
class SoundMachine extends RefCounted:
	## The [VulcanEffects] this machine belongs to, held WEAKLY: the effects object holds the machine,
	## and both are RefCounted, so a strong reference back would be a cycle that nothing ever frees — every
	## vulcan built, and every remote vulcan rebuilt for a roster change, would keep its pair and its
	## sheets alive for the rest of the run.
	var _owner_ref: WeakRef = null
	## `_currentState` (`:43`).
	var _state: SoundState = SoundState.INACTIVE
	## `wasShooting` (MachineGunEffects.as:92).
	var _was_shooting: bool = false
	## `_currentSoundEffect` (`:61`) — the one voice the machine swaps.
	var _current: WeaponAudio.Voice = null
	## The chain-start clip, layered under the turbine and never tracked by the original (`:95-98`);
	## kept only to follow the turret.
	var _chain: WeaponAudio.Voice = null
	## The hit loop (`hitSoundEffect`, `:63`) and the surface it plays for.
	var _hit: WeaponAudio.Voice = null
	var _hit_is_tank: bool = false
	## `_barrelAccelTime` (`:65`, `:82`): `spinUpTime`, milliseconds, as the manager was built with.
	var _barrel_accel_time_ms: float = 0.0
	## `barrelTime` (`:67`, `:100`): the spin progress in milliseconds the last begin call reported.
	var _barrel_time_ms: int = 0
	## `MobileSound3DEffect.volumeFadeSpeed` / `actualVolume` (`:38-40`): volume units per millisecond,
	## 0 when not fading.
	var _fade_per_ms: float = 0.0
	var _fade_volume: float = 0.0
	var _chain_start: AudioStream = null
	var _turbine_start: AudioStream = null
	var _shoot_end: AudioStream = null
	var _shoot_loop: AudioStream = null
	var _long_fail: AudioStream = null
	var _hit_ground: AudioStream = null
	var _hit_tank: AudioStream = null

	func _init(owner: VulcanEffects) -> void:
		_owner_ref = weakref(owner)
		_chain_start = WeaponAssets.sound(VulcanEffects.SOUND_CHAIN_START)
		_turbine_start = WeaponAssets.sound(VulcanEffects.SOUND_TURBINE_START)
		_shoot_end = WeaponAssets.sound(VulcanEffects.SOUND_SHOOT_END)
		_shoot_loop = WeaponAssets.sound(VulcanEffects.SOUND_SHOOT_LOOP)
		_long_fail = WeaponAssets.sound(VulcanEffects.SOUND_LONG_FAIL)
		_hit_ground = WeaponAssets.sound(VulcanEffects.SOUND_HIT_GROUND)
		_hit_tank = WeaponAssets.sound(VulcanEffects.SOUND_HIT_TANK)

	## Which of the five states the machine is in.
	func state() -> SoundState:
		return _state

	## `MachineGunEffects.playSound` (`:183-210`): which state the frame asks for. [param spin_up_ms]
	## is the `spinUpTime` the manager was constructed with (`:155`).
	func play_sound(state: float, active: bool, spin_up_ms: float, spin_down_ms: float) -> void:
		_prune()
		_barrel_accel_time_ms = spin_up_ms
		if active:
			if state == 1.0:
				play_shoot()
				_was_shooting = true
			else:
				# `playBeginSound(spinUpTime * param1)` (:194) into an `int` parameter (:87).
				play_begin(int(spin_up_ms * state))
		elif state == 0.0:
			_was_shooting = false
			stop_sound()
		elif _was_shooting:
			play_end()
		else:
			# `playEndFailSound(param1 * spinDownTime)` (:208) into an `int` parameter (:121).
			play_end_fail(int(state * spin_down_ms))

	## `playBeginSound` (`:87-101`): the turbine seeked to `3520 − spinUpTime` (2519.3 → 2519 through
	## the `int` parameter of `:139`) and the chain start at 115 ms, once; the barrel time every call.
	func play_begin(barrel_time_ms: int) -> void:
		if _state != SoundState.BEGIN:
			_state = SoundState.BEGIN
			_create_sound_effect(_turbine_start, int(float(VulcanEffects.BEGIN_SOUND_LENGTH_MS) - _barrel_accel_time_ms), false, 0)
			_drop(_chain)
			_chain = _start(_chain_start, VulcanEffects.CHAIN_START_SEEK_MS, false, _turret_point())
		_barrel_time_ms = barrel_time_ms

	## `playShootSound` (`:103-110`): the loop, from 80 ms.
	func play_shoot() -> void:
		if _state != SoundState.SHOOT:
			_state = SoundState.SHOOT
			_create_sound_effect(_shoot_loop, VulcanEffects.SHOOT_SEEK_MS, true, 0)

	## `playEndSound` (`:112-119`): the wind-down after real firing, from 100 ms.
	func play_end() -> void:
		if _state != SoundState.END:
			_state = SoundState.END
			_create_sound_effect(_shoot_end, VulcanEffects.END_SEEK_MS, false, 0)

	## `playEndFailSound` (`:121-128`): released before full spin — the long fail clip seeked to
	## `spinUpTime − barrelTime + 27` ms (an `int` parameter, `:139`) and faded over
	## `state × spinDownTime` ms (`:146-149`).
	func play_end_fail(fade_ms: int) -> void:
		if _state != SoundState.END_FAIL:
			_state = SoundState.END_FAIL
			_create_sound_effect(_long_fail, int(_barrel_accel_time_ms - float(_barrel_time_ms) + float(VulcanEffects.END_FAIL_SEEK_MS)), false, fade_ms)

	## `stopSound` (`:130-137`).
	func stop_sound() -> void:
		if _state != SoundState.INACTIVE:
			_state = SoundState.INACTIVE
			_kill_current()

	## `playHitSound` + `MachineGunHitSoundEffect.setTarget` (`:152-161`; MachineGunHitSoundEffect.as:43-52):
	## one loop at the target, swapped — both stopped, the other started — when the surface changes.
	func play_hit(point: Vector3, is_tank: bool) -> void:
		_prune()
		if _hit != null and _hit_is_tank != is_tank:
			_drop(_hit)
			_hit = null
		if _hit == null:
			_hit = _start(_hit_tank if is_tank else _hit_ground, 0, true, point)
			_hit_is_tank = is_tank
		if _hit != null:
			_move(_hit, point)

	## `stopHitSounds` (`:184-191`) → `kill` (MachineGunHitSoundEffect.as:80-84).
	func stop_hit() -> void:
		_prune()
		_drop(_hit)
		_hit = null

	## Once per tick: the turret voices follow the turret, the fail clip fades.
	func tick(delta_ms: int, turret_point: Vector3) -> void:
		_prune()
		if _current != null:
			_move(_current, turret_point)
		if _chain != null:
			_move(_chain, turret_point)
		if _fade_per_ms > 0.0 and _current != null:
			_fade_volume -= _fade_per_ms * float(delta_ms)
			if _fade_volume <= 0.0:
				_fade_volume = 0.0
				_fade_per_ms = 0.0
			_current._base_volume = _fade_volume

	## `destroy` (`:163-173`): every voice gone.
	func destroy() -> void:
		_prune()
		_kill_current()
		_drop(_chain)
		_chain = null
		stop_hit()
		_state = SoundState.INACTIVE
		_was_shooting = false

	## How many voices this machine still holds.
	func live_voice_count() -> int:
		_prune()
		var count: int = 0
		for voice: WeaponAudio.Voice in [_current, _chain, _hit]:
			if voice != null and not voice.is_queued_for_deletion():
				count += 1
		return count

	## How many of those are real loops — the fire loop and the hit loop; the ones a release must cut.
	func live_loop_count() -> int:
		_prune()
		var count: int = 0
		for voice: WeaponAudio.Voice in [_current, _hit]:
			if voice != null and not voice.is_queued_for_deletion() and _is_looping(voice.stream):
				count += 1
		return count

	## `createSoundEffect` (`:139-150`): kill the current voice, start the next at the turret, fade it
	## when asked.
	func _create_sound_effect(stream: AudioStream, seek_ms: int, looping: bool, fade_ms: int) -> void:
		_kill_current()
		_current = _start(stream, seek_ms, looping, _turret_point())
		_fade_per_ms = 0.0
		if fade_ms > 0 and _current != null:
			_fade_volume = VulcanEffects.SOUND_VOLUME
			_fade_per_ms = _fade_volume / float(fade_ms)

	## `killCurrentSound` (`:206-213`).
	func _kill_current() -> void:
		_prune()
		_drop(_current)
		_current = null
		_fade_per_ms = 0.0

	## Forgets the voices that freed themselves — a one-shot at its end, or anything the field took
	## with it — so no freed instance reaches a typed parameter or an inferred typed array.
	func _prune() -> void:
		if not is_instance_valid(_current):
			_current = null
		if not is_instance_valid(_chain):
			_chain = null
		if not is_instance_valid(_hit):
			_hit = null

	## The owning effects object, or null once it is gone (see [member _owner_ref]).
	func _effects_owner() -> VulcanEffects:
		return _owner_ref.get_ref() as VulcanEffects if _owner_ref != null else null

	## Where the turret-mounted voices play: the owner's turret point, the origin once it is gone.
	func _turret_point() -> Vector3:
		var effects: VulcanEffects = _effects_owner()
		return effects._turret_point() if effects != null else Vector3.ZERO

	## One voice at [param point], seeked [param seek_ms] in, looping (back to [param seek_ms]) when asked.
	func _start(stream: AudioStream, seek_ms: int, looping: bool, point: Vector3) -> WeaponAudio.Voice:
		var effects: VulcanEffects = _effects_owner()
		var parent: Node3D = effects._effect_parent() if effects != null else null
		if stream == null or parent == null:
			return null
		return WeaponAudio.play_3d(parent, stream, point, VulcanEffects.SOUND_VOLUME, 0, maxi(seek_ms, 0),
			WeaponAudio.NEAR_RADIUS_METRES, WeaponAudio.FAR_RADIUS_METRES, WeaponAudio.FAR_DELIMITER, null,
			looping) as WeaponAudio.Voice

	## The voice's point; its node is BattleAudio's to place (battle_audio.gd, the class comment).
	func _move(voice: WeaponAudio.Voice, point: Vector3) -> void:
		if not is_instance_valid(voice):
			return
		voice._world_point = point

	func _drop(voice: WeaponAudio.Voice) -> void:
		if is_instance_valid(voice) and not voice.is_queued_for_deletion():
			voice.stop()
			voice.queue_free()

	static func _is_looping(stream: AudioStream) -> bool:
		if stream is AudioStreamMP3:
			return (stream as AudioStreamMP3).loop
		if stream is AudioStreamWAV:
			return (stream as AudioStreamWAV).loop_mode != AudioStreamWAV.LOOP_DISABLED
		return false
