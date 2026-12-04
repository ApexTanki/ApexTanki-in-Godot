class_name RicochetWeapon
extends ProjectileWeapon
## The bouncing shell gun. Its MECHANICS are the RSC client's (docs/RSC_PORT_SPEC.md §2.8, §3.9): the model
## `O/fatik/Fugorybo.as`, the weapon `O/fatik/Docokesy.as`, its aim `O/fatik/Bakybyb.as` (the bouncing fan) with the
## evaluators `O/fatik/Fujujys.as` / `Modipykor.as` / `Tevozyta.as` / `Kadiwitu.as`, and its shell `O/fatik/Pizafi.as`
## (flown by [WeaponProjectile] under [method WeaponProjectile.Rules.ricochet]). Its LOOK is the TankiVerse
## `sfx/shoot/ricochet/RicochetSFXModel.as` / `RicochetShot.as` presentation and the owner's electric head, all kept
## (spec §0.4, D4). Three things set it apart from the twins loop of [ProjectileWeapon]:
##   * **the gate is energy** (`Docokesy.as:63-78,137-157,206-214`): a time-origin pool
##     `E = clamp(qip·(now − t0), 0, energyCapacity)` with `qip = energyRechargeSpeed/1000` per ms; a shot needs the
##     trigger, `now ≥ nextShot` AND `E ≥ energyPerShot`, stamps `nextShot = now + reload` and re-bases
##     `t0 = now − (E − energyPerShot)/qip`, i.e. spends exactly one shot; the HUD bar is `E / energyCapacity`
##     ([method tick], [Weapon.EnergyClock]). Raw RSC units (spec §1.5: only ratios matter): M0–M2 100 000 /
##     14 378–13 151 / 10 000 per s, M3 1 000 / 128 / 100 per s (`SD:781-783/739-741/760-762/718-720`) — 6.96 to 7.81
##     shots from a full pool, 10 s from empty to full; reload 565 / 528 / 491 / 470 ms (`SD:774/732/753/711`);
##   * **the aim is the bouncing fan** (`Bakybyb.jyliry`, `Bakybyb.as:65-72`; [method bouncing_fan]): from the MUZZLE,
##     the gun axis and then `num_rays_up` 120 steps of `auto_aiming_up/120` up and `num_rays_down` 144 steps of
##     `auto_aiming_down/144` down (0.2617994 / 0.3141593 rad, `SD:770-773`) about the elevation axis, each walked
##     through the map the way the shell will fly it — mirrored at every surface up to `maxRicochetCount` — and scored
##     on the tank it ends on; the winner is the LAUNCH direction of the best line, the gun axis when none scored;
##   * **the shell mirrors off the map** up to `maxRicochetCount` 20 times (`SD:784/742/763/721`) and explodes on the
##     21st wall (`Pizafi.as:176-182`); it dies silently once `shotDistance` (81.06 / 88.43 / 95.79 / 100 m,
##     `SD:785/743/764/722`) is spent at the START of a step (`Pizafi.as:127-131`, owner decision O-W14), flies
##     `shellSpeed` 94.75 / 104.57 / 114.39 / 120 m/s (`SD:787/745/766/724`) with a six-ray ring of `shellRadius`
##     0.5 m at the base 2π/8 step (`Pizafi.as:43`, `O/facod/Jybawabaz.as:45`; O-W13 verbatim), and may hit its own
##     shooter after its first bounce (`Pizafi.considerBody`, `:282-285`).
##
## One shot is [method ProjectileWeapon._fire_rsc_shot] (`Docokesy.pekuna`, `:159-176`): the reload and the energy in
## [method tick] (`:161-162`); the recoil `kickback` at the muzzle (`:165,178-181`) and the muzzle effects
## (`:166-167`); `BattleUtils.cetyryju` blocked → a dummy, no shell (`:168,196-199`); else `beve` (`:183-194`): the
## barrel-length map ray blocked → the gun axis, else the bouncing fan; the shell from the muzzle with the barrel
## origin for its first step (`fivise`, `:216-221`). Every bounce plays a flash and a report at the surface and is
## reported through [signal Weapon.target_hit] as a map contact; a tank ends the flight with the explosion, its report,
## the impulse `impactForce × W(path)` along the current heading and the damage (`Pizafi.zuhanizu`, `:334-342`); the
## last wall explodes there (`kotaliqi`, `:198-209`); a spent path says nothing.
##
## Replaced by the RSC port (docs/RSC_PORT_SPEC.md D4, RC1-RC4), all of it mechanics: the 0.2.3 hotfix's 20° up /
## 15° down vertical assist and its re-aim after every bounce; the TankiVerse self-hit of a buried barrel
## (RicochetModel.as:409-424) and the shell's first-frame floor probe (RicochetShot.as:192-203); the unlimited
## bounces. A buried barrel is now the RSC pair of barrel tests, and the shell's own first step sweeps the barrel.
##
## The local shooter pushes its own victim (the TankiVerse D-10 fix, docs/WEAPONS_SPEC.md §8) — which is now simply
## RSC: `Pizafi.zuhanizu` calls `tyvedyz` on every client (`:339`). A remote copy pushes nobody ([member Weapon.is_local]).
##
## Two things ricochet has none of, on purpose: no crater — RSC `Pizafi.kotaliqi` (`:198-209`) and the TankiVerse
## `RicochetModel` alike never lay one — and no muzzle or explosion light: a presentation rule kept from the TankiVerse
## client, whose twelve `ricochet_m<N>_*` rows of `sfx_data.json` have no reader (weapon_lights.gd:757); the shell's
## own light is the constant written in code (RicochetShot.as:106-107, :168), ported as that constant.

## The shell mirrored off the map: [param world_point] is where, [param normal] the surface,
## [param new_direction] where it flies now, [param bounces_left] what remains of `maxRicochetCount`. The same event
## also goes out as [signal Weapon.target_hit] with a null victim.
signal shell_bounced(world_point: Vector3, normal: Vector3, new_direction: Vector3, bounces_left: int)

# --- The RSC row (`special_entity` of shots-data `ricochet_m<N>`, docs/RSC_PORT_SPEC.md §2.8) -------------------
# All seven are read from [member WeaponStats.extras] as `BC:371-383` reads them into `Pafijoban`
# (`O/fatik/Fugorybo.as:95-103` scales the three lengths ×100 into centimetres; this port works in metres).

## `energyCapacity` — the pool, raw units: 100 000 on M0–M2, 1 000 on M3 (`SD:781/739/760/718`).
const KEY_ENERGY_CAPACITY: String = "energyCapacity"
## `energyPerShot` — 14 378 / 13 764 / 13 151 / 128 (`SD:782/740/761/719`).
const KEY_ENERGY_PER_SHOT: String = "energyPerShot"
## `energyRechargeSpeed` — per second: 10 000 on M0–M2, 100 on M3 (`SD:783/741/762/720`); `qip` is it / 1000 per ms
## (`Docokesy.as:71`).
const KEY_ENERGY_RECHARGE: String = "energyRechargeSpeed"
## `maxRicochetCount` — 20 on every modification (`SD:784/742/763/721`): the bounces a shell and a fan line may take.
const KEY_MAX_RICOCHET_COUNT: String = "maxRicochetCount"
## `shotDistance` — metres of total path, bounces included: 81.06 / 88.43 / 95.79 / 100 (`SD:785/743/764/722`;
## `Pizafi.as:127`, `Bakybyb.as:87`).
const KEY_SHOT_DISTANCE: String = "shotDistance"
## `shellRadius` — metres, 0.5 on every modification (`SD:786/744/765/723`; `Pizafi.gow`, `:423-426`).
const KEY_SHELL_RADIUS: String = "shellRadius"
## `shellSpeed` — metres per second: 94.75 / 104.57 / 114.39 / 120 (`SD:787/745/766/724`; `Pizafi.as:133`).
const KEY_SHELL_SPEED: String = "shellSpeed"

# --- The bouncing fan (O/fatik/Bakybyb.as, O/fatik/Fujujys.as, O/fatik/Kadiwitu.as) ------------------------------

## `Fujujys.hatycag = 0.65` (`O/fatik/Fujujys.as:8,21`): the distance share of a fan line's score; the angle takes
## the remaining 0.35.
const FAN_DISTANCE_WEIGHT: float = 0.65
## `bebohid` (`Fujujys.as:22-23`): a line that reaches its tank with no bounce scores 2 more.
const FAN_DIRECT_BONUS: float = 2.0
## `Kadiwitu.bov = 3` (`O/fatik/Kadiwitu.as:12,40-43`): CTF's bonus for the enemy carrying the shooter's flag.
const FAN_FLAG_CARRIER_BONUS: float = 3.0
## `peta.copy(position).addScaled(0.5, normal)` (`Bakybyb.rabegyvy`, `Bakybyb.as:147`): a fan line steps 0.5 cm off
## the surface it mirrored at. (The shell steps 0.1 cm, `Pizafi.sige` — [member WeaponProjectile.Rules.bounce_escape_m].)
const FAN_BOUNCE_ESCAPE_M: float = 0.005
## Below this, a score base (the path or the widest fan angle) is treated as this, so a zero in a row cannot divide by
## zero. A numeric guard, not game content: every RSC row has 81 m or more and 0.31 rad.
const FAN_MIN_DIVISOR: float = 0.000001

# --- Presentation (RicochetModel.as, RicochetShot.as, RicochetSFXModel.as) ------------------------

## `EXPLOSION_SIZE = 266` (RicochetModel.as:50): the explosion sprite is 2.66 m square.
const EXPLOSION_SIZE_M: float = 2.66
## `getTextureAnimation(null, explosionTexture, 200, 200)`, `fps = 30` (RicochetSFXModel.as:51-52)
## over `ricochet_explosion.png`, 4000 × 200 px on all four modifications (measured): 20 frames,
## 666.67 ms. `ricochet_m<N>_explosionTextureId` (resourceImages.json:5279-5340).
const EXPLOSION_FILE: String = "ricochet_explosion.png"
const EXPLOSION_FRAME: Vector2i = Vector2i(200, 200)
const EXPLOSION_FPS: float = 30.0
## The bounce flash is the SAME sheet at `fps = 45` (RicochetSFXModel.as:53-54): 20 frames in
## 444.44 ms. The 100 × 100 `ricochet_shot_flash.png` cut for it at :41-42 is built and never read.
const BOUNCE_FLASH_FPS: float = 45.0
## `BUMP_FLASH_SIZE = 80` (RicochetShot.as:41): 0.80 m square, pushed 50 cm toward the camera
## (`posProvider.init(this.currPos, 50)`, :263).
const BOUNCE_FLASH_SIZE_M: float = 0.80
const BOUNCE_FLASH_OFFSET_M: float = 0.50
## `getTextureAnimation(null, shotTexture, 150, 150)`, `fps = 13` (RicochetSFXModel.as:55-56) over
## `ricochet_shot.png`, 1500 × 150 px (measured): 10 frames looped (RicochetShot.as:116), 769 ms per
## lap. `ricochet_m<N>_shotTextureId` (resourceImages.json:5287-5348).
const SHOT_FILE: String = "ricochet_shot.png"
const SHOT_FRAME: Vector2i = Vector2i(150, 150)
const SHOT_FPS: float = 13.0
## `SHOT_SIZE = 300` (RicochetShot.as:39): the ball is 3.00 m square.
const SHOT_SIZE_M: float = 3.00
## `sprite.softAttenuation = 80` (RicochetShot.as:115): 0.80 m.
const SHOT_SOFT_ATTENUATION_M: float = 0.80
## The ball fades over the last `1000` cm of its path (RicochetShot.as:320): 10 m.
const SHOT_FADE_LAST_M: float = 10.0
## `new TailTrail(100, 300)` (RicochetShot.as:117): the tail is 1.00 m across and reaches 3.00 m
## behind the shell (`SimplePlane(width, length, 0.5, 1)`, :447). Texture `ricochet_shot_trail.png`,
## 512 × 32 px (measured), `ricochet_m<N>_tailTrailTextureId` (resourceImages.json:5291-5352) —
## replaced by [constant TRAIL_TEXTURE], see the electric-head block below. The geometry is the
## original's; only the strip's art and its colour are not.
const TRAIL_FILE: String = "ricochet_shot_trail.png"
const TRAIL_WIDTH_M: float = 1.00
const TRAIL_LENGTH_M: float = 3.00
## `if (dot > 0.5)` (RicochetShot.as:311): past this the tail thins as the camera looks down the
## flight line.
const TRAIL_LOOK_DOWN_DOT: float = 0.5
## The shell's light: `new OmniLight(1, (SHOT_SIZE / 2 - 50) * 2.2, SHOT_SIZE * 2.2)` (RicochetShot.as:106)
## — 220 cm and 660 cm — `intensity = 0.25` (:107) and `color = 0xfca500` (:168). A constant for the
## shell's whole life, not a `sfx_data.json` curve.
const SHOT_LIGHT_BEGIN_M: float = 2.20
const SHOT_LIGHT_END_M: float = 6.60
const SHOT_LIGHT_INTENSITY: float = 0.25
const SHOT_LIGHT_COLOR: Color = Color8(0xFC, 0xA5, 0x00)
## The muzzle sprite: `SpriteShotEffect.init(shotFlashMaterial, muzzles[0], turretMesh, 20, SHOT_FLASH_SIZE,
## SHOT_FLASH_DURATION, SHOT_FLASH_FADE, ct)` (RicochetModel.as:397) with `SHOT_FLASH_SIZE = 150`,
## `SHOT_FLASH_DURATION = 100`, `SHOT_FLASH_FADE = 100` (:100-104): 20 cm past the muzzle, 1.50 m
## square, 100 ms bright, 100 ms fade. Texture `ricochet_shot_flash.png`, 100 × 100 px (measured),
## `ricochet_m<N>_shotFlashTextureId` (resourceImages.json:5283-5344).
const MUZZLE_FILE: String = "ricochet_shot_flash.png"
const MUZZLE_OFFSET_M: float = 0.20
const MUZZLE_SIZE_M: float = 1.50

# --- The electric head (assets/StylizedProjectiles/README.md) --------------------------------------

## What the shot looks like is the one part of this weapon that is NOT the original's. The flying
## ball is no longer the `ricochet_shot.png` flipbook: it is the "Stylized Projectiles" pack's
## `Projectile14 electric`, rebuilt out of that pack's textures as [ElectricShell]. Everything
## around it is untouched — the ball is still [constant SHOT_SIZE_M] across, still rides the shell,
## still fades over its last [constant SHOT_FADE_LAST_M] metres, and the tail is still the
## `TailTrail(100, 300)` plane of RicochetShot.as:117 with the same width, the same length and the
## same look-down rule. Only the art inside those shapes changed.
##
## The tail's strip is that pack's `Trail02`: a plume that is solid at one end and frays to nothing
## at the other, soft across its width as well as along its length. It goes on unturned, because
## [TrailQuad.set_uv_sideways] puts U = 0 at the near end and `Trail02` is already solid there.
const TRAIL_TEXTURE: String = "res://assets/StylizedProjectiles/trail02.png"

## The four modifications differ by colour and by nothing else. The original does not vary here —
## `ricochet_m0` through `ricochet_m3` are the same orange ball, and the shell's light is one
## hardcoded `0xfca500` on all four ([constant SHOT_LIGHT_COLOR], RicochetShot.as:168) — so these
## four are a choice of this build and not a value read out of `ricochet.cfg` or the ActionScript:
## a light yellow, a medium yellow, an orange and a red, in modification order.
const SHELL_COLOUR_M0: Color = Color8(0xFF, 0xF1, 0x8A)
const SHELL_COLOUR_M1: Color = Color8(0xFF, 0xC4, 0x1F)
const SHELL_COLOUR_M2: Color = Color8(0xFF, 0x7A, 0x0F)
const SHELL_COLOUR_M3: Color = Color8(0xFF, 0x2A, 0x14)
const MUZZLE_BRIGHT_MS: int = 100
const MUZZLE_FADE_MS: int = 100
## Every ricochet report plays at 0.8: the shot (RicochetModel.as:401), the explosion (:318) and the bounce
## (RicochetShot.as:267).
const SOUND_VOLUME: float = 0.8
## `ricochet_shotSoundId`, `ricochetSoundId`, `ricochet_explosionSoundId`
## (resourceSound.json:161-170; RicochetModel.as:401, :318; RicochetShot.as:267).
const SHOT_SOUND_FILE: String = "turret/ricochet/ricochet_shot.mp3"
const BOUNCE_SOUND_FILE: String = "turret/ricochet/ricochet_ricochet.mp3"
const EXPLOSION_SOUND_FILE: String = "turret/ricochet/ricochet_explosion.mp3"

## How many launch directions the last [method bouncing_fan] walked (1 + 120 + 144 = 265 on every RSC row) and how
## many rays they cost in all, bounces included. Diagnostic only: client/game/tools/weapon_checks/projectile_checks.gd reads
## them, and tools/aim_check.gd and tools/replay_check.gd set the first to -1 and read it back to prove that a REPLAYED
## shot casts no fan (the remote copy launches along the wire's direction, `O/fatik/Cykulez.as` `pekuna`).
static var fan_directions_last_call: int = 0
static var fan_rays_last_call: int = 0

## The energy pool (`Docokesy.nase` / `letihajo`, `O/fatik/Docokesy.as:206-214`), raw RSC units, on the
## [method Time.get_ticks_msec] clock the reload gate is stamped on. Built in [method _reset_pool].
var _pool: Weapon.EnergyClock = null
## The bounce flash sheet — the explosion sheet cut again at 45 fps.
var _bounce_sheet: WeaponAssets.Sheet = null
## The tail strip.
var _trail_texture: Texture2D = null
var _bounce_sound: AudioStream = null
var _explosion_sound: AudioStream = null
## The shell light's single held keyframe, in the shape [WeaponLight] plays.
var _shell_light_animation: Dictionary = {}
## This modification's colour: the head, the tail and the shell's light all take it.
var _shell_colour: Color = SHELL_COLOUR_M0


## The colour [constant SHELL_COLOUR_M0] … [constant SHELL_COLOUR_M3] of modification
## [param modification]. Out-of-range modifications clamp, as everywhere else that reads one.
static func shell_colour(modification: int) -> Color:
	match clampi(modification, 0, 3):
		0:
			return SHELL_COLOUR_M0
		1:
			return SHELL_COLOUR_M1
		2:
			return SHELL_COLOUR_M2
		_:
			return SHELL_COLOUR_M3


## The shared loop's art through the base, then ricochet's own: the bounce sheet, the tail, the two
## extra reports and the constant shell light; and a full pool.
func _on_setup() -> void:
	super._on_setup()
	_bounce_sheet = WeaponAssets.sheet(_asset_path(EXPLOSION_FILE, stats.art_modification),
		EXPLOSION_FRAME.x, EXPLOSION_FRAME.y, BOUNCE_FLASH_FPS)
	_shell_colour = ShotEffects.color("ricochet", shot_effect_id, "shellLight")
	_trail_texture = ShotEffects.texture("ricochet", shot_effect_id, "trail")
	_bounce_sound = WeaponAssets.sound(BOUNCE_SOUND_FILE)
	_explosion_sound = WeaponAssets.sound(EXPLOSION_SOUND_FILE)
	# The light follows the head, so a red m3 does not trail an orange glow. Its shape — the two
	# attenuation radii and the intensity — is still the original's constant (RicochetShot.as:106-107).
	_shell_light_animation = _constant_light(_shell_colour, SHOT_LIGHT_INTENSITY,
		SHOT_LIGHT_BEGIN_M, SHOT_LIGHT_END_M)
	_reset_pool()


# --- The energy gate (Docokesy.fivuli / pekuna / nase / letihajo, O/fatik/Docokesy.as:137-214) ------------------


## `Docokesy.fivuli` (`O/fatik/Docokesy.as:142-157`): with the trigger down and `now ≥ nextShot`, the pool is read
## (`nase`, `:206-209`) and a shot goes when it holds `energyPerShot` (`:150`); `pekuna` then stamps
## `nextShot = now + reload` (`:161`) and re-bases the pool to what is left (`letihajo(now, E − energyPerShot)`,
## `:162,211-214`) before anything resolves. The pool refills on its own between calls — it is a closed form of
## the time, not a per-frame sum — so [param _delta_ms] is not read. Returns the HUD value.
func tick(now_ms: int, _delta_ms: int) -> float:
	if _trigger_pressed and now_ms >= _next_ready_ms and energy(now_ms) >= energy_per_shot():
		stamp_reload(now_ms)
		_pool.spend(now_ms, energy_per_shot())
		_shots += 1
		_fire_shot(now_ms)
	return get_indicator(now_ms)


## `getStatus` = `nase(now) / energyCapacity` (`O/fatik/Docokesy.as:137-140`) — the bar is the pool, not the reload.
## 1 for a row with no pool.
func get_indicator(now_ms: int) -> float:
	if energy_capacity() <= 0.0:
		return 1.0
	return clampf(energy(now_ms) / energy_capacity(), 0.0, 1.0)


## Ready when the reload gate is open AND the pool holds a shot (`Docokesy.as:147-150`).
func is_ready(now_ms: int) -> bool:
	return super.is_ready(now_ms) and energy(now_ms) >= energy_per_shot()


## `reset()` (`O/fatik/Docokesy.as:130-135`): `nextShot = 0` and the time origin 0 — a full pool.
func reset() -> void:
	super.reset()
	if stats != null:
		_reset_pool()


## Ricochet leaves no crater: neither `Pizafi.kotaliqi` (`O/fatik/Pizafi.as:198-209`) nor the TankiVerse
## `RicochetModel` calls one.
func leaves_crater() -> bool:
	return false


## The pool at [param now_ms] (now when −1), raw RSC units: `clamp(qip·(now − t0), 0, energyCapacity)`
## (`O/fatik/Docokesy.as:206-209`).
func energy(now_ms: int = -1) -> float:
	if _pool == null:
		return 0.0
	return _pool.energy(Time.get_ticks_msec() if now_ms < 0 else now_ms)


## `energyCapacity` of the row.
func energy_capacity() -> float:
	return float(stats.extras.get(KEY_ENERGY_CAPACITY, 0.0))


## `energyPerShot` of the row.
func energy_per_shot() -> float:
	return float(stats.extras.get(KEY_ENERGY_PER_SHOT, 0.0))


## `energyRechargeSpeed` of the row, per second.
func energy_recharge_per_second() -> float:
	return float(stats.extras.get(KEY_ENERGY_RECHARGE, 0.0))


## A full pool from now on, refilling at `energyRechargeSpeed` (RSC `reset` sets the time origin to 0, which on the
## running clock is a full pool, `Docokesy.as:132`).
func _reset_pool() -> void:
	_pool = Weapon.EnergyClock.new(energy_capacity())
	_pool.reset(Time.get_ticks_msec(), energy_capacity(), energy_recharge_per_second())


# --- The aim (Bakybyb.jyliry) -----------------------------------------------------------------------------------


## The bouncing fan of this modification ([method bouncing_fan]) from [param from] — the MUZZLE: `beve` hands
## `jyliry` the gun params' `vegenel` (`O/fatik/Docokesy.as:191`) — about the elevation axis `navi`, over the row's
## `shotDistance`, `auto_aiming_up`/`num_rays_up`, `auto_aiming_down`/`num_rays_down` and `maxRicochetCount`
## (`Docokesy.pamylip`, `:80-89`), scored from the shooter's side ([method Weapon.aim_team]: the mode evaluator is the
## shooter's own, `battleService.gemokir()`, `:88`).
func _aim_direction(from: Vector3, gun: Vector3) -> Vector3:
	if _tank == null or not _tank.is_inside_tree():
		return gun
	return bouncing_fan(_tank.get_world_3d().direct_space_state, from, gun, elevation_axis(), _shell_range_m(),
		stats.aim_angle_up, stats.aim_rays_up, stats.aim_angle_down, stats.aim_rays_down, _max_bounces(), _tank,
		aim_team())


# --- Presentation ---------------------------------------------------------------------------------


## The base ball, then the tail, the fade over the last 10 m and the constant light
## (`RicochetShot.addToContainer`, :163-169).
func _dress_shell(shell: WeaponProjectile) -> void:
	super._dress_shell(shell)
	var visual: ShellVisual = shell.visual as ShellVisual
	if visual == null:
		return
	# The ball: the pack's electric head where the `ricochet_shot.png` flipbook used to be, the same
	# 3.00 m across (RicochetShot.as:39) with the same soft attenuation (:115). [ShellVisual] fades
	# it over the last metres exactly as it faded the sprite.
	# The classic 2018/2019 ricochet head is the authored flipbook built by the base.
	if _trail_texture != null:
		var head: Vector3 = shell.global_position
		# blendMode "normal": `TailTrail` sets none (RicochetShot.as:442-454).
		var trail: TrailQuad = TrailQuad.between(visual, head, head - shell.heading() * TRAIL_LENGTH_M,
			TRAIL_WIDTH_M, _trail_texture, false, 0)
		if trail != null:
			# `setUVs(1,1, 1,0, 0,0, 0,1)` (RicochetShot.as:448): one tile, turned a quarter turn so
			# the strip runs along the tail (trail_quad.gd, `set_uv_sideways`).
			trail.set_uv_sideways(true)
			trail.set_uv_tiles(1.0)
			visual.trail = trail
			visual.trail_tint = Color.WHITE
			visual.trail_length_m = TRAIL_LENGTH_M
			visual.trail_look_down_dot = TRAIL_LOOK_DOWN_DOT
	visual.fade_last_m = SHOT_FADE_LAST_M
	visual.range_m = _shell_range_m()
	visual.light = WeaponLight.play_loop(visual, _shell_light_animation, shell, Vector3.ZERO)


## `createExplosion` (RicochetModel.as:310-319): the base sprite (no light — see the class comment)
## plus the explosion report at the point.
func _play_impact_effects(world_point: Vector3, victim: PlayerTank) -> void:
	super._play_impact_effects(world_point, victim)
	var parent: Node3D = _effect_parent()
	if _explosion_sound != null and parent != null:
		WeaponAudio.play_3d(parent, _explosion_sound, world_point, SOUND_VOLUME, 0)


## A bounce (RicochetShot.as:261-267; RSC `Pizafi.vepa`, `O/fatik/Pizafi.as:183-187,352-363`): the flash and the
## report at the surface, then the bounce for whoever follows the shell. Nothing goes on the wire: RSC reports a shell's
## bounce points with its end — the `fire_target` / `fire_static` of the tank or the last wall
## (`O/fatik/Pizafi.as:145,164,179,187`; `O/kewic/Palina.as:89-107`) — so no [signal Weapon.target_hit] here (TR-35).
## The shell flies on along its mirrored heading: RSC never re-aims a bounced shell (the 0.2.3 hotfix's re-aim is gone,
## docs/RSC_PORT_SPEC.md RC2).
func _on_shell_bounced(world_point: Vector3, normal: Vector3, new_direction: Vector3,
		bounces_left: int, _shell: WeaponProjectile) -> void:
	var parent: Node3D = _effect_parent()
	if parent != null:
		if _bounce_sheet != null:
			# blendMode "normal": `bumpFlashEffect.init(…)` passes none (RicochetShot.as:265; docs/WEAPONS_SPEC.md §4.3).
			BillboardSheet.play(parent, _bounce_sheet, world_point, BOUNCE_FLASH_SIZE_M,
				BOUNCE_FLASH_OFFSET_M, false, _effect_tint())
		if _bounce_sound != null:
			WeaponAudio.play_3d(parent, _bounce_sound, world_point, SOUND_VOLUME, 0)
	shell_bounced.emit(world_point, normal, new_direction, bounces_left)


# --- The overridable bits ------------------------------------------------------------------------


## The authored muzzle, bounce and hit sprites already carry their selected shot-effect color.
func _effect_tint() -> Color:
	# Source sprites already carry the selected cosmetic color.
	return Color.TRANSPARENT


static func _effect_tint_for(modification: int) -> Color:
	var colour: Color = shell_colour(modification)
	return Color(colour.r, colour.g, colour.b, 1.0)


## Ricochet's own numbers in the shared profile's shape. Everything here is a constant above.
func _build_profile() -> Profile:
	var p: Profile = Profile.new()
	p.asset_id = "ricochet"
	p.explosion_file = EXPLOSION_FILE
	p.explosion_frame = EXPLOSION_FRAME
	p.explosion_fps = EXPLOSION_FPS
	p.explosion_size_m = EXPLOSION_SIZE_M
	p.tank_hit_scale = TANK_HIT_EXPLOSION_SCALE
	p.explosion_light = false
	# Classic animated head from the selected shot profile.
	p.shell_sprite = true
	p.shell_file = SHOT_FILE
	p.shell_frame = SHOT_FRAME
	p.shell_fps = SHOT_FPS
	p.shell_size_m = SHOT_SIZE_M
	# `sprite.rotation = 6.28 * Math.random()` (RicochetShot.as:150).
	p.shell_random_roll = true
	p.shell_soft_attenuation_m = SHOT_SOFT_ATTENUATION_M
	# The light is the constant one of [method _dress_shell], not a `_shot` row.
	p.shell_light = false
	p.muzzle_sprite = true
	p.muzzle_file = MUZZLE_FILE
	p.muzzle_offset_m = MUZZLE_OFFSET_M
	p.muzzle_size_m = MUZZLE_SIZE_M
	p.muzzle_bright_ms = MUZZLE_BRIGHT_MS
	p.muzzle_fade_ms = MUZZLE_FADE_MS
	p.muzzle_light = false
	# Leave the selected source colors intact on every modification.
	p.effect_tint = Color.TRANSPARENT
	# `Sound3DEffect.create(..., globalMuzzlePosition, sound)` (RicochetModel.as:402).
	p.shot_sound_file = SHOT_SOUND_FILE
	p.shot_sound_volume = SOUND_VOLUME
	p.shot_sound_at_muzzle = true
	p.decal_file = ""
	return p


## `maxRicochetCount` of the row — 20 on every modification (`SD:784/742/763/721`): the shell's bounces before the
## wall that ends it (`Pizafi.as:176-182`), and a fan line's (`Bakybyb.rabegyvy`, `O/fatik/Bakybyb.as:139-151`).
func _max_bounces() -> int:
	return int(stats.extras.get(KEY_MAX_RICOCHET_COUNT, 0))


# --- Helpers -------------------------------------------------------------------------------------


## One held keyframe in the shape [method WeaponLights.animation] hands out, so [WeaponLight] can
## play a light that the original wrote as constants rather than as a `sfx_data.json` row.
static func _constant_light(color: Color, intensity: float, begin_metres: float, end_metres: float) -> Dictionary:
	var frame: Dictionary = {
		WeaponLight.KEY_TIME_MS: 0,
		WeaponLight.KEY_INTENSITY: intensity,
		WeaponLight.KEY_ATTENUATION_BEGIN: begin_metres,
		WeaponLight.KEY_ATTENUATION_END: end_metres,
		WeaponLight.KEY_COLOR: color,
	}
	return {
		WeaponLight.KEY_DURATION_MS: 0,
		WeaponLight.KEY_KEYFRAMES: [frame],
		WeaponLight.KEY_INTENSITY_FROM: intensity,
		WeaponLight.KEY_INTENSITY_TO: intensity,
		WeaponLight.KEY_ATTENUATION_BEGIN_FROM: begin_metres,
		WeaponLight.KEY_ATTENUATION_BEGIN_TO: begin_metres,
		WeaponLight.KEY_ATTENUATION_END_FROM: end_metres,
		WeaponLight.KEY_ATTENUATION_END_TO: end_metres,
		WeaponLight.KEY_COLOR: color,
	}


# --- The bouncing fan (RSC Bakybyb, O/fatik/Bakybyb.as) ----------------------------------------------------------


## The running state of one [method bouncing_fan] call — `Bakybyb`'s fields (`O/fatik/Bakybyb.as:25-45`) — plus the
## ray query the whole fan reuses.
class FanState extends RefCounted:
	## `wazuk`: the best score so far, 0 until a line scores (`Bakybyb.as:77,132-136`).
	var best_score: float = 0.0
	## The LAUNCH direction of the best line (`_arg_5.copy(_arg_4)`, `:135`: the direction the walk started with,
	## not its mirrored last leg).
	var result: Vector3 = Vector3.ZERO
	## `fesuhum`: `shotDistance`, metres.
	var shot_distance: float = 0.0
	## `max(cotodima, linaze)` = `max(auto_aiming_up, auto_aiming_down)` (`:131`).
	var max_angle: float = 0.0
	## `maxRicochetCount` (`:57,142`).
	var max_ricochets: int = 0
	## `cupy`: the shooter (`wewekav`, `:74-78`).
	var shooter: PlayerTank = null
	## The shooter's side, "" in deathmatch (the mode evaluator, `Docokesy.as:88`).
	var team: String = ""
	var query: PhysicsRayQueryParameters3D = null
	## `considerBody` (`:60-63`): the shooter is invisible while the line has not bounced (`lywufa == 0`).
	var shooter_only: Array[RID] = []
	var nobody: Array[RID] = []


## `Bakybyb.jyliry(muzzle, gun, navi, shooterBody, result)` (`O/fatik/Bakybyb.as:65-72`): the gun axis first
## (angle 0, `qoci(…, 0, …)`), then [param rays_up] directions stepped by `+angle_up / rays_up` and [param rays_down]
## stepped by `−angle_down / rays_down` about [param navi] (`himomage`, `:153-170` — no horizontal spread), each
## walked by [method _walk_direction]. Returns the LAUNCH direction of the best line when one scored above 0, else
## the gun axis (`zufabyfiv`, `:172-179`). [param from] is the muzzle, [param shot_distance] `shotDistance` (the fan
## reaches exactly as far as the shell flies), [param max_ricochets] `maxRicochetCount`, [param team] the shooter's
## side ("" scores everybody). A side with no rays casts nothing (RSC's loop runs zero times).
static func bouncing_fan(space: PhysicsDirectSpaceState3D, from: Vector3, gun: Vector3, navi: Vector3,
		shot_distance: float, angle_up: float, rays_up: int, angle_down: float, rays_down: int,
		max_ricochets: int, shooter: PlayerTank, team: String = "") -> Vector3:
	fan_directions_last_call = 0
	fan_rays_last_call = 0
	var axis_gun: Vector3 = gun.normalized()
	if space == null or shot_distance <= 0.0:
		return axis_gun
	var state: FanState = FanState.new()
	state.shot_distance = shot_distance
	state.max_angle = maxf(angle_up, angle_down)
	state.max_ricochets = max_ricochets
	state.shooter = shooter
	state.team = team
	state.query = PhysicsRayQueryParameters3D.new()
	# `Myw.WEAPON`: the map and every tank's weapon-hit volume, turret boxes and standing wrecks included
	# (`Bakybyb.as:90`; [constant Weapon.RSC_HIT_COLLISION_MASK]); RSC collision triangles are two-sided
	# (see [method WeaponProjectile._cast]). The shooter's whole body is filtered until the first mirror.
	state.query.collision_mask = Weapon.RSC_HIT_COLLISION_MASK
	state.query.hit_back_faces = true
	if shooter != null:
		state.shooter_only = shooter.weapon_ray_exclude()
	var axis: Vector3 = navi.normalized()
	_walk_direction(space, state, from, axis_gun, 0.0)
	if rays_up > 0:
		_fan_side(space, state, from, axis_gun, axis, angle_up / float(rays_up), rays_up)
	if rays_down > 0:
		_fan_side(space, state, from, axis_gun, axis, -angle_down / float(rays_down), rays_down)
	return state.result if state.best_score > 0.0 else axis_gun


## `himomage` (`O/fatik/Bakybyb.as:153-170`): [param ray_count] directions, the i-th the gun turned by
## `i × angle_step` about [param axis], scored with the angle's magnitude (`:158-162`). Turning the gun by each angle
## directly is the vector RSC reaches by stepping one matrix, without its float drift.
static func _fan_side(space: PhysicsDirectSpaceState3D, state: FanState, from: Vector3, gun: Vector3, axis: Vector3,
		angle_step: float, ray_count: int) -> void:
	var magnitude: float = absf(angle_step)
	for i: int in range(1, ray_count + 1):
		_walk_direction(space, state, from, gun.rotated(axis, angle_step * float(i)), magnitude * float(i))


## `Bakybyb.qoci` (`O/fatik/Bakybyb.as:80-126`): one launch direction walked through the map for `shotDistance` of
## path. Each leg is a WEAPON ray for what is left of the path (`:90`); nothing hit ends the walk (`:90-93`). A tank
## hit is VALID once the line has bounced, and before that only when the marginal collider finds no map across the
## leg (`Zicoha.fyfujuwub`, `:101-111`; [method WeaponTargetSystem.is_marginal]). A valid tank other than the shooter
## is scored on the path so far and ends the walk (`:112-116`, `kaleticus`); a valid hit on the shooter — possible only
## after a bounce — ends it with no score (`:117-120`); anything else, the map or a marginal tank before the first
## bounce, MIRRORS the line — `dir −= 2(dir·n)n`, the next leg from `hit + 0.5 cm·n` (`rabegyvy`, `:139-151`) — until
## `maxRicochetCount` mirrors are spent (`:121-124,142`).
static func _walk_direction(space: PhysicsDirectSpaceState3D, state: FanState, from: Vector3, direction: Vector3,
		angle: float) -> void:
	fan_directions_last_call += 1
	var bounces: int = 0
	var origin: Vector3 = from
	var heading: Vector3 = direction
	var remaining: float = state.shot_distance
	while remaining > 0.0:
		state.query.from = origin
		state.query.to = origin + heading * remaining
		state.query.exclude = state.shooter_only if bounces == 0 else state.nobody
		fan_rays_last_call += 1
		var hit: Dictionary = space.intersect_ray(state.query)
		if hit.is_empty():
			return
		var point: Vector3 = hit["position"]
		remaining = maxf(remaining - origin.distance_to(point), 0.0)
		var tank: PlayerTank = PlayerTank.tank_of(hit["collider"])
		var valid: bool = false
		if tank != null:
			valid = bounces > 0 or not WeaponTargetSystem.is_marginal(space, origin, point)
		if tank != null and tank != state.shooter and valid:
			var score: float = _line_score(state, tank, bounces, state.shot_distance - remaining, angle)
			if score > state.best_score:
				state.best_score = score
				state.result = direction
			return
		if valid:
			return
		if bounces >= state.max_ricochets:
			return
		bounces += 1
		var normal: Vector3 = hit["normal"]
		# Renormalised only against float drift: the mirror of a unit vector is a unit vector.
		heading = (heading - normal * (2.0 * heading.dot(normal))).normalized()
		origin = point + normal * FAN_BOUNCE_ESCAPE_M


## The mode evaluator `roruqily(tank, bounces, travelled, angle, shotDistance, maxAngle)` (`O/fatik/Zer.as:8`) on
## `Fujujys.bebohid` (`O/fatik/Fujujys.as:15-26`): `1 − (0.65·travelled/shotDistance + 0.35·angle/maxAngle)`, plus 2
## for a line with no bounce, for a live tank; 0 for a dead one. Deathmatch scores everybody (`Modipykor.as:13-16`);
## a team mode scores a team-mate 0 (`Tevozyta.as:23-31`, `Kadiwitu.as:33-46`) and CTF adds 3 for the flag carrier
## (`Kadiwitu.as:40-43`; [constant WeaponTargetSystem.FLAG_CARRIER_META], set by BattleScreen._apply_flag_carriers
## from the objectives snapshot).
static func _line_score(state: FanState, tank: PlayerTank, bounces: int, travelled: float, angle: float) -> float:
	if state.team != "" and tank.has_meta(WeaponTargetSystem.TEAM_META) \
			and String(tank.get_meta(WeaponTargetSystem.TEAM_META)) == state.team:
		return 0.0
	var score: float = 0.0
	if tank.get_health() > 0.0:
		score = 1.0 - (FAN_DISTANCE_WEIGHT * travelled / maxf(state.shot_distance, FAN_MIN_DIVISOR)
			+ (1.0 - FAN_DISTANCE_WEIGHT) * angle / maxf(state.max_angle, FAN_MIN_DIVISOR))
		if bounces == 0:
			score += FAN_DIRECT_BONUS
	if state.team != "" and bool(tank.get_meta(WeaponTargetSystem.FLAG_CARRIER_META, false)):
		score += FAN_FLAG_CARRIER_BONUS
	return score
