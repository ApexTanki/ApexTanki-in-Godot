class_name HealWeapon
extends Weapon
## isida — a beam that heals a team-mate or drains an enemy. The MECHANICS are the RSC client's
## (docs/RSC_PORT_SPEC.md §2.5, §3.8): `O/beteg/Vatejataj.as` (the model: `radius` ×100 at :64-70, the gun built at
## :95-100), `O/beteg/Futybywil.as` (the local gun — its clock, its energy and its targeting),
## `O/tyhyzah/Ryryvigep.as` (the 81 directions), `O/tyhyzah/Dyn.as` (the priority), the team bases
## `O/johek/Cata.as` / `O/qasa/Mowupime.as`, and the shared `TG/Fetajid.as` / `TG/priority/Fylem.as` /
## `O/kajiz/Dapynoc.as` loop that [WeaponTargetSystem] already ports. `AS/` paths are the decompiled RSC client,
## `O/` = `AS/obfuscation/`, `TG/` = `AS/alternativa/tanks/models/weapons/targeting/`, `SD` = `D/shots-data.json`,
## `W/` = `D/garage/items/weapons/default/` (spec §0.1). The numbers come from the row
## ([WeaponCatalogRsc], generated from `SD` `isida_m0..m3` and `W/isida.json`), never from this file.
##
## Replaced (spec D4, IS1-IS3): the 0.2.3 hotfix's 160° cone, its `capacity/5.5` and `capacity/5` rates, its
## radii 16/17/18/20 m and its recharge while the beam idled, and the TankiVerse `HealingGunTargetSystem` lock
## (sphere candidates, turret-pivot test, validation, `LOCKING_RANGE_DELTA`).
##
## One step of an open beam, in RSC's order (`Futybywil.pywukewu`, :193-220):
##   1. re-target ([method _find_target]); on a change of target body the state is decided again (`qavare`,
##      :287-316), the energy origin re-based so the pool is continuous (`nuryjuz`, :422-425), and — with a
##      target — a fresh tick budget `N = int(1000·E/(rate·checkPeriodMsec))` is fixed (`jelelo`, :346-350) with
##      the first tick one period later (`zupovupe`, :341-344); with none, `N = 0` (`hinyduby`, :318-323);
##   2. a tick when `N > 0` and it is due: `N−−`, the next one `checkPeriodMsec` after THIS tick (`raqafoj` /
##      `tick`, :230-240, :367-372) — reported through [signal Weapon.damage_dealt] (a NEGATIVE amount heals);
##   3. `N == 0` and the pool empty: the beam closes itself (`gusuj`, :222-228) with the release the wire is
##      owed ([method Weapon.release_by_weapon]).
## So a full pool buys exactly 14 ticks and lasts 7.04 s (spec §2.5 *Derived*); the beam closes once both are spent
## (a tick seen a frame late pushes the rest back, so at 60 fps the 14th lands at ~7.17 s, on an empty pool), and a
## beam with no target idles, ticks nothing and STILL DRAINS (`dischargeIdleRate`, :352-365) — unlike the hotfix.
##
## Energy (`:404-425`) is [Weapon.EnergyClock]: closed `E = min(cap, chargeRate·Δt/1000)` (`nypecu`), open
## `E = max(0, cap − rate(state)·Δt/1000)` (`tudozu`) with `dischargeIdleRate` / `dischargeDamageRate` /
## `dischargeHealingRate` (`gil`), re-based at every press, state change and release (`nuryjuz`, `cagobudu`).
## Raw RSC units; only ratios matter (spec §1.5). The HUD value is `E / capacity` (`getStatus`, :164-176).
##
## Targeting (`Futybywil.target`, :427-456): `Fetajid(Ryryvigep(coneAngle), Dapynoc(owner, radius), Fylem(Dyn))`
## (:87-98) — single-hit rays `radius` long from the BARREL ORIGIN (no `sab()`, so `Vopefow.as:45-48` keeps the
## barrel origin), every direction of an 11 × 11 grid inside the half-cone `coneAngle/2` (81) plus, while a target
## is held, the previous winning direction kept in the TURRET's frame with a +10 bonus (`fasime` / `hulaw`,
## :458-469), all cast (pre-priority `Number.MAX_VALUE`), each scored by `Dyn` ([class IsidaScorer]) with the
## marginal-collider rule (`Vopefow.as:55`). The target is the winner's first hit when it is a tank with health
## ≠ 0. RSC runs it once per 33 ms physics step; so does this ([constant RETARGET_STEP_MS]).
##
## Heal or damage (`wacujamah`, :100-103): HEALING when the target is on the shooter's own team in a team battle
## (`Tank.fiveqejav`, `AS/alternativa/tanks/battle/objects/tank/Tank.as:361-364`), DAMAGING otherwise —
## deathmatch always damages. The AMOUNT is the server's (spec §4.8, O-W8): this client reports `damage.fixed`
## (W/isida.json:64 / 352 / 646 / 940) or −`damage.heal.fixed` (:68 / 356 / 650 / 944) for the record only.
##
## No force and no recoil anywhere in the RSC isida classes (spec §2.5 "Physics usage"): the row's
## `impact_coeff` / `kickback_coeff` (P-PHYS fallback on m0) are read by nothing here.
##
## Not ported, and said so:
##   * the `start_fire` re-sent every 250 ms while a target is held (`laf = 250`, :35, :207-210) and the
##     `start_fire` / `reset_target` sent on every target change (`kaludapy`, :281-285): the RSC server damages on
##     them, but Arena damages on the 500 ms tick (owner decision O-W7), so they have no consumer on Arena's wire;
##   * a barrel-in-wall pre-test: RSC isida has none (ASSUMPTION A-18), so none is added.
##
## The beam's LOOK is the RSC / FlashTanki server's, by the owner's direction (2026-10-15, after the BinbunVFX pack of
## 2026-09-23): the ray strip and the two balls are the server's `damagingRay` / `healingRay` / `damagingBall` /
## `healingBall` pictures recoloured per modification and mode by its `bcsh` numbers, drawn through [IsidaBeam]; the
## muzzle and beam lights keep the original's curves in the server's colours ([method tint_of]); the beam ends at the
## target's turret pivot less 1.50 m; the three loops are the same recordings the server names. Presentation only
## (docs/WEAPONS_SPEC.md section 6.8).
##
## Not ported either: the camera bob while YOU are the target (`HealingGunCameraEffect.as:31`). Remote healers
## exist ([RemoteTank] replays their press, [method replay_shot]), but Arena's wire carries no target for a remote
## press, so this client never learns that the beam it draws is on YOU — the target it replays is its own guess.

## The three looks the effects know — the TankiVerse `IsisActionType` the visuals were built on. The RSC state
## ([enum State]) maps onto it one to one: IDLE → IDLE, HEALING → HEAL, DAMAGING → DAMAGE.
enum Mode {
	IDLE,    ## no target: the beam's muzzle end alone, `enemy` colour, `idle_*` lights, idle loop
	HEAL,    ## a team-mate: negative damage, `friendly_*` lights, the whole beam, `friendly` colour
	DAMAGE,  ## anyone else: positive damage, `enemy_*` lights, the whole beam, `enemy` colour
}

## RSC `IsisState` (`O/hasitaze/Gypuza.as:6-12`): OFF after `reset()`, IDLE with no target, HEALING on a team-mate,
## DAMAGING on anyone else. The open beam drains at the state's rate (`Futybywil.gil`, :352-365; OFF has none).
enum State {
	OFF,
	IDLE,
	HEALING,
	DAMAGING,
}

# --- Targeting (O/tyhyzah/Ryryvigep.as, O/tyhyzah/Dyn.as, O/qasa/Mowupime.as, O/johek/Cata.as) -------------

## `vyzebeqep = 11` (`O/tyhyzah/Ryryvigep.as:11`): the directions are an 11 × 11 grid over the square
## `±tan(coneAngle/2)` on the turret's up and elevation axes (:46-70), kept when within the half-cone.
const GRID_SIZE: int = 11
## The previous winning direction's bonus: `new Jyzeqet(dir, angle, MAX_VALUE, 10)` (`Ryryvigep.as:71-74`), added
## to a score above 0 (`TG/Fetajid.as:55-58`).
const LOCKED_DIRECTION_BONUS: float = 10.0
## `Dyn` (`O/tyhyzah/Dyn.as`): the common evaluator's weight `purihynuv = 0.0001` (:17, :60), its distance base
## `radius − pazuvid` with `pazuvid = 50` cm (:19, :38), and the bonus `nojobawac = 100` of the tank already held
## (:21, :63-66).
const EVALUATOR_WEIGHT: float = 0.0001
const PRIORITY_DISTANCE_OFFSET_M: float = 0.50
const CURRENT_TARGET_BONUS: float = 100.0
## The team base `Qunomili` per battle mode: deathmatch `Cata` → 1 (`O/johek/Cata.as:14-17`); team modes `Mowupime`
## (`O/qasa/Mowupime.as:26-44`) → a team-mate at full health 1, a hurt one 3, plus 5 when it is hot (temperature
## above 0.0001) or 4 when it is cold (below −0.0001), an enemy 2. A hurt friend outranks an enemy; a healthy
## one does not.
const TEAM_BASE_DEATHMATCH: float = 1.0
const TEAM_BASE_FULL_ALLY: float = 1.0
const TEAM_BASE_HURT_ALLY: float = 3.0
const TEAM_BASE_ENEMY: float = 2.0
const HOT_ALLY_BONUS: float = 5.0
const COLD_ALLY_BONUS: float = 4.0
## `sote = 0.0001` (`Mowupime.as:12`): the temperature dead band (:33-40) and the full-health tolerance (:41).
const TEAM_BASE_EPSILON: float = 0.0001
## The half-cone, radians: RSC `coneAngle / 2` (`Ryryvigep.as:26`) of `coneAngle` 0.3490658503988659 (`SD:558 / 522 /
## 647 / 628`, the same on all four modifications) — 10°. A class constant because the bots read it with no weapon
## at hand (client/game/server_sim/bot_world.gd `weapon_data`, bot_weapon_bridge.gd `_safe_shot`); the gun itself aims
## with its row's [method half_cone_angle], and heal_checks.gd proves the two agree on every modification.
const CONE_HALF_ANGLE_RAD: float = 0.17453292519943295
## How often an open beam re-targets, milliseconds: once per RSC physics step — `Futybywil` is a `LogicUnit` whose
## `fivuli` the runner calls every 33 ms step (`AS/alternativa/tanks/battle/BattleRunner.as:28,30,193-228`). The
## tick and the stop test still run on every rendered frame with exact millisecond timers (spec O-G4).
const RETARGET_STEP_MS: int = 33

# --- The RSC keys this family reads out of [member WeaponStats.extras] (`special_entity`, BC:413-426) ----------

const KEY_CONE_ANGLE: String = "coneAngle"                  # rad, the FULL cone — SD:558 / 522 / 647 / 628
const KEY_CAPACITY: String = "capacity"                     # raw energy, 10000 — SD:559 / 523 / 648 / 629
const KEY_CHARGE_RATE: String = "chargeRate"                # units/s closed, 900 / 964 / 1038 / 1111 — SD:560 / 524 / 649 / 630
const KEY_CHECK_PERIOD: String = "checkPeriodMsec"          # ms per tick, 500 — SD:561 / 525 / 650 / 631
const KEY_DISCHARGE_IDLE: String = "dischargeIdleRate"      # units/s open, no target, 1420 — SD:562 / 526 / 651 / 632
const KEY_DISCHARGE_DAMAGE: String = "dischargeDamageRate"  # units/s open on an enemy, 1420 — SD:563 / 527 / 652 / 633
const KEY_DISCHARGE_HEALING: String = "dischargeHealingRate" # units/s open on a team-mate, 1420 — SD:564 / 528 / 653 / 634
const KEY_RADIUS: String = "radius"                         # m, the ray length, 16.78 / 18.61 / 20.43 / 22 — SD:565 / 529 / 654 / 635
const KEY_HEAL_FIXED: String = "healFixed"                  # HP per tick to a team-mate, W/isida.json:68 / 356 / 650 / 944 (O-W8)
const KEY_SELF_HEAL_PERCENT: String = "selfHealPercent"     # % of a damage tick healed to the shooter, W/isida.json:40 / 328 / 622 / 916 (O-W8)

# --- Presentation (models/sfx/healing/HealingGunGraphicEffect.as, HealingGunSFXModel.as) ----------
# Where the beam runs, the lights' curves and the loops are the original's; how the beam looks is the RSC
# server's art ([IsidaBeam], owner-directed 2026-10-15), so no sprite, sheet or ray-strip number of the
# original is carried here.

## `izida_end_offset` console var, default 150 cm (HealingGunGraphicEffect.as:32): the beam stops
## this short of the target pivot, and its end — the pack's end ball — sits there (:238, :245-250).
const END_POSITION_OFFSET_M: float = 1.50
## The shortest beam drawn, 10 cm: `beamLength = 10` when the offset overshoots (:239-241) and the
## `Shaft.length` setter clamps anything under 10 (:420-422). Also the stub IDLE aims the beam's
## muzzle end down the gun axis with.
const SHAFT_MIN_LENGTH_M: float = 0.10
## `Sound3D.create(sound, 1000, 2000, 2, 1)` (HealingGunSoundEffect.as:138): base volume 1 — the
## last argument (Sound3D.as:98, `_baseVolume = param5`).
const SOUND_VOLUME: float = 1.0
## The same call's own falloff: near 1000 cm, far 2000 cm, delimiter 2 (Sound3D.as:97-99, the
## `nearRadius` and the `volumeCoefficient = (sqrt(farDelimiter) − 1) / (far − near)`) — isida
## alone tightens the shared 1000 / 5000 / 5 (SoundOptions.as:6-8): flat to 10 m, 0.5 at 20 m. Handed to
## [method WeaponAudio.play_3d] with every loop ([method _start_voice]).
const SOUND_NEAR_M: float = 10.0
const SOUND_FAR_M: float = 20.0
const SOUND_FAR_DELIMITER: float = 2.0
## `NUM_LOOPS = 100000` (HealingGunSoundEffect.as:17): the three clips loop until the mode changes
## or the trigger comes up. A real, seamless loop here (A-7), kept through a crowded moment.
const SOUND_LOOPS: int = 100000
## `MP3_BEGINNING_GAP = 200` (client-to-original `weapon/healing/HealingGunSoundEffect.as:28`): the original starts
## every loop `play(MP3_BEGINNING_GAP, NUM_LOOPS)` (`:81`, `:136`), past the MP3 encoder padding, and Flash's
## `play(startTime, loops)` goes back to `startTime` on every repeat — so the loop runs from 200 ms to the end. The
## fork plays from 0 (client-main `:72`, `:141`); for sound this port follows the original where the two disagree
## (docs/BATTLE_AUDIO_SPEC.md, the header and §3.2, the owner's instruction) — the same gap the engine skips.
const SOUND_START_MS: int = 200
## The `sfx_data.json` event names per mode (HealingGunGraphicEffect.as:118-128, :272-279):
## DAMAGE plays `enemy_*`, HEAL `friendly_*`, IDLE `idle_*`. The beam's tint reads the same rows'
## colour, IDLE excepted ([method tint_of]).
const LIGHT_PREFIX_IDLE: String = "idle"
const LIGHT_PREFIX_HEAL: String = "friendly"
const LIGHT_PREFIX_DAMAGE: String = "enemy"

## Light ids [method tint_of] found no row for and has already warned about, so a turret id with no
## sfx data warns once and not on every mode change.
static var _missing_tints: Dictionary = {}
## The asset id of the isida in the original's tables; the beam and the lights of this turret are the RSC server's.
const RSC_ASSET_ID: String = "isida"

## Diagnostics of the last [method _find_target] of any isida: the rays it cast (every direction plus the gun
## axis — RSC casts them all) and the directions it built (grid plus the remembered one). Kept here and NOT in
## [member WeaponTargetSystem.rays_cast_last_call], which stays the guns' auto-aim counter (client/game/tools/aim_check.gd
## proves no vertical fan runs while isida fires).
static var rays_cast_last_call: int = 0
static var directions_last_call: int = 0


## RSC `Dyn` (`O/tyhyzah/Dyn.as:52-66`) as a [WeaponTargetSystem.Scorer] for `Fylem(Dyn)` (`tos` 0, single hit):
## `0` for a tank with no health (:54-57), else `teamBase(tank) + 0.0001 · common(tank, t, angle; radius − 0.5 m,
## coneAngle) + (100 if it is the tank already held)` (:58-60). `common` is the battle mode's evaluator
## ([method WeaponTargetSystem.common]: `O/johek/Kavem.as` DM, `O/qasa/Nubiwywyg.as` TDM — 0 for a team-mate —,
## `O/mujusaqim/Lib.as` CTF), `teamBase` is [method HealWeapon.team_base].
class IsidaScorer extends WeaponTargetSystem.Scorer:
	## The shooter's side; "" in deathmatch.
	var team: String = ""
	## `vubucoz = radius − 50` cm (`Dyn.as:38`).
	var full_distance_m: float = 1.0
	## `bycuqobak = coneAngle` — the FULL cone (`Dyn.as:39`).
	var max_angle: float = 1.0
	## `Dyn.target`: the tank the last sweep took (`juvilyvyb`, :42-45), cleared with the target (`doverizu`, :47-50).
	var current: PlayerTank = null

	func score(victim: PlayerTank, distance: float, angle: float) -> float:
		if victim == null or not is_instance_valid(victim) or victim.get_health() <= 0.0:
			return 0.0
		var common_score: float = WeaponTargetSystem.common(victim, distance, angle, full_distance_m, max_angle, team)
		var held: bool = current != null and is_instance_valid(current) and victim == current
		return HealWeapon.team_base(victim, team) + HealWeapon.EVALUATOR_WEIGHT * common_score \
			+ (HealWeapon.CURRENT_TARGET_BONUS if held else 0.0)


# --- The numbers, resolved once in _on_setup (the row's `special_entity`, BC:413-426) ----------------------

## `coneAngle`, radians — the FULL cone (`Ryryvigep.as:26` halves it).
var _cone_angle: float = 0.0
## `chargeRate`, units per second while the beam is closed (`nypecu`, :404-409).
var _charge_rate: float = 0.0
## `dischargeIdleRate` / `dischargeDamageRate` / `dischargeHealingRate`, units per second while open (`gil`).
var _discharge_idle: float = 0.0
var _discharge_damage: float = 0.0
var _discharge_healing: float = 0.0
## `checkPeriodMsec`, milliseconds between ticks.
var _check_period_ms: int = 0
## `radius`, metres — the length of every targeting ray from the barrel origin (`Dapynoc(owner, radius)`, :92).
var _radius_m: float = 0.0
## The grid of [method _build_grid] in the gun's own frame: the offsets along the elevation axis (x) and the
## turret's up (y), and each direction's angle off the gun axis. Doubles, as the source's `Number`s.
var _grid_x: PackedFloat64Array = PackedFloat64Array()
var _grid_y: PackedFloat64Array = PackedFloat64Array()
var _grid_angle: PackedFloat64Array = PackedFloat64Array()
## `Dapynoc(owner, radius)` — the single-hit caster from the barrel origin.
var _caster: WeaponTargetSystem.Caster = null
## `Fylem(Dyn)` — see [class IsidaScorer].
var _scorer: IsidaScorer = null

# --- The gun's state (Futybywil.as:49-85) ------------------------------------------------------------------

## `nijumepi` — the beam is open.
var _open: bool = false
## `state` (:69).
var _state: State = State.OFF
## The energy pool and its time origin `zusa` (:67, :404-425).
var _energy: Weapon.EnergyClock = null
## `cysyge` — the ticks left in the budget fixed at the last change of target (:73, :346-350).
var _ticks_left: int = 0
## `tuco` — when the next tick is due, on the clock of [method Time.get_ticks_msec] (:71, :341-344, :367-370).
var _next_tick_ms: int = 0
## `currentTarget` (:75) — the tank body the beam is on, or null.
var _target: PlayerTank = null
## `tatuqidec` (:79) — the hit the last sweep returned, and its point and normal in the target's own frame,
## which is what the tick reports (`localHitPoint`, `Vatejataj.fejewewa`, :173-181).
var _target_hit: WeaponTargetSystem.Hit = null
var _target_local_point: Vector3 = Vector3.ZERO
var _target_local_normal: Vector3 = Vector3.UP
## `mefumy` held in the turret's frame between sweeps (`fasime` / `hulaw`, :458-469), and whether one is held.
var _locked_direction_local: Vector3 = Vector3.FORWARD
var _has_locked_direction: bool = false
## When the last sweep ran, for [constant RETARGET_STEP_MS].
var _last_retarget_ms: int = 0
## The look the effects are showing.
var _mode: Mode = Mode.IDLE

# --- The art (HealingGunSFXData.as) ------------------------------------------------------------
# The sounds only: the beam's four pictures and two shaders are [IsidaBeam]'s, which loads and caches them
# itself.

## The three loops, each a looping copy of the cached stream.
var _idle_sound: AudioStream = null
var _heal_sound: AudioStream = null
var _damage_sound: AudioStream = null

# --- What is playing (HealingGunGraphicEffect.as:42-64, HealingGunSoundEffect.as:20-27) ---------

## True between the first [method _apply_mode] and [method _destroy_effects].
var _effects_live: bool = false
## The beam — one [IsidaBeam] from the first [method _apply_mode] of a burst to
## [method _destroy_effects], re-dressed (not rebuilt) on every mode change, IDLE included. It
## stands for the original's spark, ray and end ball together (HealingGunGraphicEffect.as:42-64).
var _beam: IsidaBeam = null
## `OmniStreamLightEffect` at the muzzle: the `_start` curve once, then the `_loop` curve.
var _muzzle_light_start: WeaponLight = null
var _muzzle_light_loop: WeaponLight = null
var _muzzle_loop_animation: Dictionary = {}
## When the start curve began and how long it is, so the loop can take over.
var _light_started_ms: int = 0
var _light_start_length_ms: int = 0
## `TubeLightEffect` from the muzzle to the target — one omni light at the beam's midpoint here.
var _beam_light: WeaponLight = null
## The mode loop: one voice from the mode's start to its end (HealingGunSoundEffect.as:64-79).
var _voice: AudioStreamPlayer3D = null


## Resolves the row's numbers, the direction grid, the caster, the scorer and the energy pool (full, as RSC's
## `reset()` leaves it), then the three loops. The streams are cached inside [WeaponAssets] and the beam's art
## inside [IsidaBeam], so a turret swap costs dictionary lookups.
func _on_setup() -> void:
	_cone_angle = _extra(KEY_CONE_ANGLE)
	_charge_rate = _extra(KEY_CHARGE_RATE)
	_discharge_idle = _extra(KEY_DISCHARGE_IDLE)
	_discharge_damage = _extra(KEY_DISCHARGE_DAMAGE)
	_discharge_healing = _extra(KEY_DISCHARGE_HEALING)
	_check_period_ms = int(roundf(_extra(KEY_CHECK_PERIOD)))
	_radius_m = _extra(KEY_RADIUS)
	_build_grid()
	# `new Dapynoc(owner, radius)` (Futybywil.as:92): single hit, from the barrel origin (no `sab()`).
	_caster = WeaponTargetSystem.Caster.new(_radius_m, false, false)
	# `new Dyn(cc)` (:90): distance base `radius − 50 cm` (Dyn.as:38), angle base the full `coneAngle` (:39).
	_scorer = IsidaScorer.new()
	_scorer.full_distance_m = _radius_m - PRIORITY_DISTANCE_OFFSET_M
	_scorer.max_angle = _cone_angle
	_energy = Weapon.EnergyClock.new(_extra(KEY_CAPACITY))
	_energy.reset(Time.get_ticks_msec(), _energy.capacity, _charge_rate)

	# HealingGunSFXModel.as:58, :62, :66 through WeaponsManager.as:160, files per
	# resourceSound.json:113-123. The heal slot is `healingSoundId` here and not the source's
	# `damagingSoundId` (D-11).
	_idle_sound = _looping_copy(WeaponAssets.sound(_sound_path("idle")))
	_heal_sound = _looping_copy(WeaponAssets.sound(_sound_path("healing")))
	_damage_sound = _looping_copy(WeaponAssets.sound(_sound_path("damage")))


# --- The trigger (Futybywil.as:242-248, :374-402) --------------------------------------------------


## The press: `suvu` (Futybywil.as:250-256) and, on the gun's next step, `bomekutub` → `start` (:242-248, :374-384):
## the beam opens, the first sweep runs at once, and the state, the energy origin and the tick budget follow from
## what it found (`loqu` → `qavare`, :275-316). Opens even on an empty pool — RSC does, and closes it again on the
## next step (`gusuj`). [signal Weapon.shot_fired] is the press either way: the `battle.shot.fired` the other
## clients replay.
func activate(now_ms: int) -> void:
	super.activate(now_ms)
	if _open or _tank == null or _energy == null:
		return
	_open = true
	_shots += 1
	_last_retarget_ms = now_ms
	var hit: WeaponTargetSystem.Hit = _find_target()
	_take_hit(hit)
	_target = hit.victim if hit != null else null
	_restate(now_ms)
	shot_fired.emit(barrel_origin(0), gun_direction(), 0)


## `battle.shot.fired` for isida is the PRESS ([signal shot_fired] is emitted once per activation), so
## replaying it is pressing — best effort, and honestly a PARTIAL replay: the beam takes a target chosen
## HERE, by [method _find_target] against this client's picture of the tanks around the remote healer, not
## the one the shooter took. DEVIATION from RSC: there the server relays the shooter's own target to the
## other clients (`set_target`, BC:725-736; `Vatejataj.rojad`, :144-171), and Arena's wire carries none for a
## press — only `battle.damaged` / `battle.healed` name the true victim, after the fact. The sweep is a pure
## query with the same numbers on both sides, so the two normally agree; they differ for a tank at the cone's
## edge or one that moved during the render delay. Heal or damage comes from [method team_of] on the two
## tanks, which is why [BattleScreen] gives the local tank its `team` meta too. The tick reports go to no
## listener ([member Weapon.is_local]) — the server rolls them.
func replay_shot(now_ms: int, _origin: Vector3, _direction: Vector3, _muzzle_index: int) -> void:
	if is_local:
		return
	activate(now_ms)


## The release: `dygajocyc` (:258-261) and, on the gun's next step, `stop` (:386-402) — the held target and
## its priority bonus dropped, the energy origin re-based onto the recharge (`cagobudu`, :394, :417-420), the
## budget emptied and every effect of the burst destroyed (`effects.tesebelyd`, :396). [param notify] is the
## source's `stop_fire` (:397-400): the key's own release reaches the wire through PlayerTank's
## `fire_trigger_changed`, the empty pool's through [method Weapon.release_by_weapon].
func deactivate(now_ms: int, notify: bool = true) -> void:
	super.deactivate(now_ms, notify)
	if not _open:
		return
	if _scorer != null:
		_scorer.current = null
	_target = null
	_target_hit = null
	_open = false
	_energy.set_rate(now_ms, _charge_rate)
	_ticks_left = 0
	_destroy_effects()


## One rendered frame of the gun (`fivuli`, :178-191, run on Arena's frame clock with exact millisecond timers,
## spec O-G4). Returns `E / capacity`, the HUD value (`getStatus`, :164-176).
func tick(now_ms: int, delta_ms: int) -> float:
	if _tank == null or _energy == null or _energy.capacity <= 0.0:
		return 1.0
	if _open:
		_step_open(now_ms)
	if _effects_live:
		_update_effects(now_ms, delta_ms)
	return get_indicator(now_ms)


## `E / capacity` (`getStatus`, :164-176) — what [method tick] returns, without advancing anything.
func get_indicator(now_ms: int) -> float:
	if _energy == null or _energy.capacity <= 0.0:
		return 1.0
	return clampf(_energy.ratio(now_ms), 0.0, 1.0)


## A press does something as long as there is energy to spend: on an empty pool RSC opens and closes the beam
## again on the next step without a tick (`gusuj`, :222-228).
func is_ready(now_ms: int) -> bool:
	return _energy != null and _energy.energy(now_ms) > 0.0


## `reset()` (Futybywil.as:152-162): no target and no priority bonus, the beam closed, the budget and the tick
## clock at 0, the state OFF — and the pool full: RSC's `zusa = 0` makes the closed pool
## `min(cap, chargeRate · getTimer()/1000)`, which is the capacity on any clock that has run for seconds. Anything
## still playing goes too, because a respawn here reuses this node rather than rebinding a fresh model.
func reset() -> void:
	super.reset()
	_open = false
	_state = State.OFF
	_target = null
	_target_hit = null
	_ticks_left = 0
	_next_tick_ms = 0
	_has_locked_direction = false
	if _scorer != null:
		_scorer.current = null
	if _energy != null:
		_energy.reset(Time.get_ticks_msec(), _energy.capacity, _charge_rate)
	_destroy_effects()


## Death, a turret swap or leaving the battle — `destroyEffectsByOwner` (HealingGunSFXModel.as:123-140).
func stop_effects() -> void:
	_destroy_effects()


## The effects live under the field, not under this node, so a weapon freed with its tank must take
## them along — the original's `TankEvent.UNLOADED` branch (HealingGunModel.as:323-327).
func _exit_tree() -> void:
	_destroy_effects()


# --- Read-outs for the dev checks, the HUD and the bots ---------------------------------------------------


## True while the beam is open (`nijumepi`).
func is_beam_open() -> bool:
	return _open


## The look the effects are showing.
func get_mode() -> Mode:
	return _mode


## The RSC state (`Gypuza`).
func get_state() -> State:
	return _state


## The tank the beam is on, or null.
func get_target() -> PlayerTank:
	return _target


## The hit the last sweep took the target by (`tatuqidec`), or null: its world point, normal, distance from the
## barrel origin, direction and whether the marginal collider found it occluded.
func get_target_hit() -> WeaponTargetSystem.Hit:
	return _target_hit


## The pool now, raw RSC units (0..`capacity`).
func get_charge() -> float:
	return get_energy(Time.get_ticks_msec())


## The pool at [param now_ms], raw RSC units.
func get_energy(now_ms: int) -> float:
	return _energy.energy(now_ms) if _energy != null else 0.0


## `capacity`, raw RSC units.
func get_capacity() -> float:
	return _energy.capacity if _energy != null else 0.0


## `checkPeriodMsec`, milliseconds.
func get_tick_period_ms() -> int:
	return _check_period_ms


## `cysyge` — the ticks left in the current budget.
func get_ticks_left() -> int:
	return _ticks_left


## `tuco` — when the next tick is due (meaningful while [method get_ticks_left] is above 0).
func get_next_tick_ms() -> int:
	return _next_tick_ms


## The rate the open beam drains at in [param state], units per second (`gil`, :352-365); 0 for OFF.
func discharge_rate(state: State) -> float:
	match state:
		State.DAMAGING:
			return _discharge_damage
		State.HEALING:
			return _discharge_healing
		State.IDLE:
			return _discharge_idle
	return 0.0


## `chargeRate`, units per second while the beam is closed.
func charge_rate() -> float:
	return _charge_rate


## How far the beam reaches, metres: the RSC ray length `radius` from the barrel origin
## (`Dapynoc(owner, radius)`, Futybywil.as:92; ×100 into centimetres at Vatejataj.as:64-70). The bots' reach.
func get_lock_range_m() -> float:
	return _radius_m


## The half-cone the directions are spread over, radians: `coneAngle / 2` (`Ryryvigep.as:26`).
func half_cone_angle() -> float:
	return _cone_angle * 0.5


## How many grid directions one sweep casts (81 for RSC's 10° half-cone), the remembered direction and the gun
## axis not counted.
func grid_direction_count() -> int:
	return _grid_angle.size()


## The beam while the effects are live — also in IDLE, where [method IsidaBeam.is_beam_shown] is
## false and only its muzzle end is drawn — else null.
func get_beam() -> IsidaBeam:
	return _beam if is_instance_valid(_beam) else null


## The beam's colour for [param mode] on this weapon's own turret and modification: [method tint_of].
func tint_for(mode: Mode) -> Color:
	if stats == null:
		return Color.WHITE
	return tint_of(stats.asset_id, stats.art_modification, mode)


## The beam's colour for [param mode] on modification [param modification] of [param asset_id] —
## not chosen here: it is the colour the SOURCE already gives that modification and mode, the
## `<asset_id>_m<N>_<prefix>_loop` row of sfx_data.json ([WeaponLights]; the `_start`, `_loop`
## and `_beam` rows of one mode all carry the same colour), prefix `friendly` for HEAL and `enemy`
## for DAMAGE. For isida (weapon_lights.gd, sfx_data.json:2420, :2794, :2981, :3168 and :2562,
## :2936, :3123, :3310):
##   DAMAGE  m0 0xFDE910, m1 0xFDA210, m2 0xFD6B10, m3 0xFD1010
##   HEAL    m0 0x7DF9FF, m1 0x7DFFD8, m2 0x7DFFAB, m3 0x1BF740
## IDLE is a **departure** from the source, owner-directed: the file's `idle` rows are 0xFFFFFF on
## all four modifications (sfx_data.json:2465, :2839, :3026, :3213), which would draw M0-M3
## identically whenever nothing is locked — all a player testing alone ever sees — against the
## owner's rule that a weapon's modifications differ by colour, so IDLE takes the modification's
## `enemy` colour. The original's idle ART is one file on all four too —
## resourceserver-main/turret/isida/m0..m3/idle_spark.png are byte-identical (one SHA-256,
## c71e18ab…) — so the departure is from its sprite as well as its light table. `enemy` rather than
## `friendly` is this port's pick (**assumption**; the friendly set differs pairwise as well): in a
## battle without teams the gun can only ever DAMAGE (HealingGunModel.as:395, [method mode_for]), so
## the enemy colour is the one every modification can be seen in on any battle. The idle LIGHT keeps
## its white row. [constant Color.WHITE], the pack's own untinted look, with one warning per id when
## the row is missing.
static func tint_of(asset_id: String, modification: int, mode: Mode) -> Color:
	# Since 2026-10-15 the colours are the RSC / FlashTanki server's own (IsidaRscData.LIGHT_COLORS, docs/WEAPONS_SPEC.md
	# section 6.8): the `<mode>_loop` row of the modification. A turret that is not the isida keeps the original table.
	if asset_id == RSC_ASSET_ID:
		return _rsc_colour(modification, _rsc_light_key(mode, "loop"))
	var prefix: String = LIGHT_PREFIX_HEAL if mode == Mode.HEAL else LIGHT_PREFIX_DAMAGE
	var light_id: String = _light_key(asset_id, modification, prefix + "_loop")
	var found: Variant = WeaponLights.animation(light_id).get(WeaponLight.KEY_COLOR)
	if found is Color:
		var tint: Color = found
		return tint
	if not _missing_tints.has(light_id):
		_missing_tints[light_id] = true
		push_warning("HealWeapon: sfx_data has no \"%s\" row; the beam keeps the pack's untinted look." % light_id)
	return Color.WHITE


## The RSC server's light colour `<key>` of [param modification] ([constant IsidaRscData.LIGHT_COLORS]); white for an index or a
## key it does not have.
static func _rsc_colour(modification: int, key: String) -> Color:
	var rows: Array[Dictionary] = IsidaRscData.LIGHT_COLORS
	if modification < 0 or modification >= rows.size() or not rows[modification].has(key):
		return Color.WHITE
	return Color.hex((int(rows[modification][key]) << 8) | 0xFF)


## The json's name of a mode's light row: enemy / friend for DAMAGE / HEAL, idle for IDLE, then the suffix
## (start, loop, beam).
static func _rsc_light_key(mode: Mode, suffix: String) -> String:
	match mode:
		Mode.HEAL:
			return "friend_" + suffix
		Mode.DAMAGE:
			return "enemy_" + suffix
	return "idle_" + suffix


## [param animation] (a [method WeaponLights.animation] result) with every colour replaced by [param colour] — the curves are the
## original's, the RSC server only changes the colours. {} stays {}.
static func _recoloured(animation: Dictionary, colour: Color) -> Dictionary:
	if animation.is_empty():
		return animation
	var result: Dictionary = animation.duplicate(true)
	result[WeaponLight.KEY_COLOR] = colour
	var frames: Variant = result.get(WeaponLight.KEY_KEYFRAMES)
	if frames is Array:
		for frame: Variant in frames:
			if frame is Dictionary:
				(frame as Dictionary)[WeaponLight.KEY_COLOR] = colour
	return result


## Heal or damage on [param victim] (`Futybywil.wacujamah`, :100-103), as the look the effects show.
func mode_for(victim: PlayerTank) -> Mode:
	return _effects_mode(victim)


## The point the beam ends at (less [constant END_POSITION_OFFSET_M]): the tank's %TurretRoot origin, the
## original's `turretMesh.matrix × (0,0,0)` (HealingGunGraphicEffect.as:235-236). Presentation only since the RSC
## port — the tick reports the ray's own hit point ([method get_target_hit]), as RSC's `localHitPoint` does.
## Recovered from the muzzle frame, which is that root's transform applied to the muzzle marker
## (PlayerTank.get_muzzle_transform).
static func turret_pivot_of(tank: PlayerTank) -> Vector3:
	var frame: Transform3D = tank.get_muzzle_transform(0)
	return frame.origin - frame.basis * tank.get_muzzle_local(0)


## The team a tank plays for: its `team` meta as a String, "" when it has none — the same key
## [WeaponTargetSystem] reads ([constant WeaponTargetSystem.TEAM_META], [constant RemoteTank.TEAM_META]). "" is
## `BattleTeamType.NONE`.
static func team_of(tank: PlayerTank) -> String:
	if tank != null and tank.has_meta(&"team"):
		return String(tank.get_meta(&"team"))
	return ""


## The team base `Qunomili.roruqily` of [param victim] for a shooter on [param team] ("" = deathmatch): `Cata`
## (`O/johek/Cata.as:14-17`) or `Mowupime` (`O/qasa/Mowupime.as:26-44`) — see [constant TEAM_BASE_DEATHMATCH].
## "Full health" is `health > maxHealth − 0.0001` (:41).
static func team_base(victim: PlayerTank, team: String) -> float:
	if team == "":
		return TEAM_BASE_DEATHMATCH
	if team_of(victim) != team:
		return TEAM_BASE_ENEMY
	if victim.get_health() > victim.get_max_health() - TEAM_BASE_EPSILON:
		return TEAM_BASE_FULL_ALLY
	var temperature: float = temperature_of(victim)
	var bonus: float = 0.0
	if temperature > TEAM_BASE_EPSILON:
		bonus = HOT_ALLY_BONUS
	elif temperature < -TEAM_BASE_EPSILON:
		bonus = COLD_ALLY_BONUS
	return TEAM_BASE_HURT_ALLY + bonus


## RSC `Tank.batubazy()` — the tank's temperature, + hot / − cold, as the server last sent it. [PlayerTank] has no
## public getter for it yet: this reads `get_temperature()` when one exists and otherwise the two halves
## `apply_temperature` stores (`_temperature_heat`, `_temperature_cold`, player_tank.gd). 0 for none.
static func temperature_of(tank: PlayerTank) -> float:
	if tank == null or not is_instance_valid(tank):
		return 0.0
	if tank.has_method(&"get_temperature"):
		return float(tank.call(&"get_temperature"))
	var heat: Variant = tank.get(&"_temperature_heat")
	var cold: Variant = tank.get(&"_temperature_cold")
	return (float(heat) if heat is float else 0.0) - (float(cold) if cold is float else 0.0)


# --- One step of the open beam (Futybywil.pywukewu, :193-220) ----------------------------------------------


## `pywukewu` (:193-220) on an open beam whose trigger is held (a release closes the beam in [method deactivate],
## which is the source's `!piru` branch, :216-219).
func _step_open(now_ms: int) -> void:
	# `nurafiboh` (:263-273): a target that was killed or left the battle is dropped at once — the state falls to
	# IDLE without waiting for the next sweep.
	if _target != null and not _is_live(_target):
		_target = null
		_target_hit = null
		_restate(now_ms)
	if now_ms - _last_retarget_ms >= RETARGET_STEP_MS:
		_last_retarget_ms = now_ms
		var hit: WeaponTargetSystem.Hit = _find_target()
		_take_hit(hit)
		var body: PlayerTank = hit.victim if hit != null else null
		if body != _target:
			# `loqu` (:275-279): a new target body, or none.
			_target = body
			_restate(now_ms)
		# The same target: `ligipov` (:332-339) re-aims the effects at the new hit point — here the beam is placed
		# every frame by [method _update_effects] — and the 250 ms `start_fire` re-send (:207-210) is not ported
		# (O-W7, see the header).
	# `raqafoj` (:230-240): a due tick spends one of the budget; the next is due a period after THIS one (`tick`,
	# :367-372), so a tick seen late pushes the rest back, as in RSC.
	if _ticks_left > 0 and now_ms >= _next_tick_ms:
		_ticks_left -= 1
		_next_tick_ms = now_ms + _check_period_ms
		_report_tick()
	# `gusuj` (:222-228): the budget spent and the pool empty — the beam closes itself, with the `stop_fire` it
	# owes the server. The player's key may still be down; PlayerTank only re-activates on the next press edge,
	# as RSC's `stop` clears `piru` (:392).
	if _ticks_left == 0 and _energy.energy(now_ms) <= 0.0:
		release_by_weapon(now_ms)


## `qavare` (:287-316) after the target body changed: the state from the target (`wacujamah`, :100-103), the energy
## origin re-based onto the new state's drain so the pool is continuous (`nuryjuz`, :307, :422-425), then either
## `hinyduby` (no target, :318-323: the effects to IDLE, the priority bonus dropped, no budget) or `wuv` (:325-330:
## the budget `N = int(1000·E/(rate·checkPeriodMsec))` (`jelelo`, :346-350), the first tick one period away
## (`zupovupe`, :341-344) and the effects on the target (`ligipov`, :332-339)).
func _restate(now_ms: int) -> void:
	if _target == null:
		_state = State.IDLE
	elif _effects_mode(_target) == Mode.HEAL:
		_state = State.HEALING
	else:
		_state = State.DAMAGING
	_energy.set_rate(now_ms, -discharge_rate(_state))
	if _target == null:
		if _scorer != null:
			_scorer.current = null
		_ticks_left = 0
		_apply_mode(Mode.IDLE, now_ms)
		return
	_ticks_left = Weapon.EnergyClock.tick_budget(_energy.energy(now_ms), discharge_rate(_state), float(_check_period_ms))
	_next_tick_ms = now_ms + _check_period_ms
	_apply_mode(_mode_of(_state), now_ms)


## The look of [param state]: HEALING → HEAL, DAMAGING → DAMAGE, IDLE and OFF → IDLE.
static func _mode_of(state: State) -> Mode:
	match state:
		State.HEALING:
			return Mode.HEAL
		State.DAMAGING:
			return Mode.DAMAGE
	return Mode.IDLE


## A tank the beam may stay on: still in the world and alive (the `TankEvent.KILLED` / `UNLOADED` that RSC's
## model turns into `nurafiboh`).
static func _is_live(tank: PlayerTank) -> bool:
	return tank != null and is_instance_valid(tank) and tank.is_inside_tree() and tank.is_alive()


# --- The tick ----------------------------------------------------------------------------------


## One tick on the target — RSC `onTick` (`Vatejataj.as:136-142`): `fire_target {incarnation, targetPosition,
## localHitPoint}`, the point of the last sweep's hit in the target's own frame (`fejewewa`, :173-181). Here
## [signal Weapon.target_hit] carries that point back in the world as the target stands now, the hit's normal
## and its distance from the barrel origin — Arena's `battle.hit` entry — and [signal Weapon.damage_dealt] the
## amount for the record: `damage.fixed` on an enemy, −`damage.heal.fixed` on a team-mate (a heal is a NEGATIVE
## amount). The server rolls what counts (spec §4.8; O-W7, O-W8).
func _report_tick() -> void:
	if _target == null or not is_instance_valid(_target) or _target_hit == null:
		return
	var point: Vector3 = _target.global_transform * _target_local_point
	var normal: Vector3 = (_target.global_basis * _target_local_normal).normalized()
	var amount: float = -_heal_per_tick() if _state == State.HEALING else stats.roll_damage()
	target_hit.emit(point, normal, _target, barrel_origin(0).distance_to(point))
	damage_dealt.emit(_target, amount, point)


## HP a tick heals a team-mate: the row's `healFixed` (`W/isida.json` `damage.heal.fixed`, :68 / 356 / 650 / 944).
func _heal_per_tick() -> float:
	return float(stats.extras.get(KEY_HEAL_FIXED, stats.damage_min))


## HP a DAMAGING tick gives back to the shooter, for the record: `damage.fixed × ISIS_SELF_HEALING_PERCENT / 100` —
## 43.164 / 98.112 / 174.002 / 240 (spec §4.8, O-W8, P-DATA: W/isida.json:64 / 352 / 646 / 940 and :40 / 328 / 622 /
## 916), of the tick's damage before any supply multiplier and not clamped to the victim's health, as RSC passes the
## same `damage.damage` to both calls (`K/battles/weapons/IsidaWeaponHandler.kt:60-61`; RSC's own server heals 100 %,
## a placeholder the data overrides). The SERVER applies it (`battle.healed`); nothing on this client does.
func self_heal_per_tick() -> float:
	if stats == null:
		return 0.0
	return stats.damage_min * float(stats.extras.get(KEY_SELF_HEAL_PERCENT, 0.0)) / 100.0


# --- Targeting (Futybywil.target, :427-469) --------------------------------------------------------------


## `Ryryvigep.javacydel` (:40-70) in the gun's own frame: the 11 × 11 grid from `−screen/2` in steps of
## `screen/10`, `screen = 2·tan(coneAngle/2)` (:26-27, :48-49), accumulated exactly as the source adds its steps
## (:65, :68), each point `(x, y)` kept when the direction `gun + y·up + x·navi` lies within the half-cone
## (:56-64). The test is made on the frame-independent `acos(1/√(1 + x² + y²))` — ASSUMPTION: RSC tests the
## normalised WORLD vector, and because twelve grid points sit exactly on the 10° edge, its count drifts between
## 69 and 81 with the turret's orientation (float rounding); the exact count, 81, is what spec §3.8 states and
## what this keeps on every orientation.
func _build_grid() -> void:
	_grid_x = PackedFloat64Array()
	_grid_y = PackedFloat64Array()
	_grid_angle = PackedFloat64Array()
	var half: float = _cone_angle / 2.0
	var screen: float = tan(half) * 2.0
	var step: float = screen / float(GRID_SIZE - 1)
	var y: float = -screen * 0.5
	for _row: int in GRID_SIZE:
		var x: float = -screen * 0.5
		for _column: int in GRID_SIZE:
			var angle: float = acos(1.0 / sqrt(1.0 + x * x + y * y))
			if angle <= half:
				_grid_x.append(x)
				_grid_y.append(y)
				_grid_angle.append(angle)
			x += step
		y += step


## `target()` (:427-456): one sweep. The grid in the world (`javacydel`), plus — while a target is held — the
## previous winning direction carried with the turret (`hulaw` + `ryzyvu`, :432-437) with its +10; all cast by
## `Fetajid.target` ([method WeaponTargetSystem.select]: every direction's bound is `MAX_VALUE`, so all are cast,
## then the gun axis, which only wins when nothing scored); the winning direction remembered in the turret's frame
## (`fasime`, :443, :458-463). The result is the winner's first hit when it is a tank (`Sib.zoma` / `dopuneq`,
## `TG/Sib.as:41-44,67-74`) whose health is not 0 (:446-451) — and that tank takes the +100 of the next sweep
## (`rub.juvilyvyb`, :452). A marginal (occluded) tank hit scores 0 but stays in the line (`Sib.pibyli`, :51-65), so
## it can still come back when no direction scored at all: ported as written (spec §3.8).
func _find_target() -> WeaponTargetSystem.Hit:
	if _tank == null or not _tank.is_inside_tree() or _caster == null or _scorer == null:
		return null
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	var frame: WeaponTargetSystem.GunFrame = gun_frame(0)
	if space == null or frame == null:
		return null
	var turret_basis: Basis = _turret.global_basis.orthonormalized()
	var directions: Array[WeaponTargetSystem.Direction] = []
	var up: Vector3 = frame.up()
	for i: int in _grid_angle.size():
		var world: Vector3 = (frame.direction + up * _grid_y[i] + frame.navi * _grid_x[i]).normalized()
		directions.append(WeaponTargetSystem.Direction.new(world, _grid_angle[i], INF))
	if _target != null and _has_locked_direction:
		var locked: Vector3 = (turret_basis * _locked_direction_local).normalized()
		directions.append(WeaponTargetSystem.Direction.new(locked,
			acos(clampf(locked.dot(frame.direction), -1.0, 1.0)), INF, LOCKED_DIRECTION_BONUS))
	_scorer.team = team_of(_tank)
	# The guns' diagnostics are theirs: kept across this sweep (see [member rays_cast_last_call]).
	var guns_rays: int = WeaponTargetSystem.rays_cast_last_call
	var guns_marginal: int = WeaponTargetSystem.marginal_queries_last_call
	WeaponTargetSystem.rays_cast_last_call = 0
	var result: WeaponTargetSystem.Result = WeaponTargetSystem.select(space, frame, directions, _caster, _scorer)
	rays_cast_last_call = WeaponTargetSystem.rays_cast_last_call
	directions_last_call = directions.size()
	WeaponTargetSystem.rays_cast_last_call = guns_rays
	WeaponTargetSystem.marginal_queries_last_call = guns_marginal
	_locked_direction_local = turret_basis.inverse() * result.direction
	_has_locked_direction = true
	if result.hits.is_empty():
		return null
	var hit: WeaponTargetSystem.Hit = result.first()
	if hit == null or hit.victim == null or hit.victim.get_health() <= 0.0:
		return null
	_scorer.current = hit.victim
	return hit


## Keeps [param hit] as `tatuqidec`, with its point and normal in the hit tank's own frame for the tick.
func _take_hit(hit: WeaponTargetSystem.Hit) -> void:
	_target_hit = hit
	if hit == null or hit.victim == null or not is_instance_valid(hit.victim):
		return
	var body: Transform3D = hit.victim.global_transform
	_target_local_point = body.affine_inverse() * hit.point
	_target_local_normal = (body.basis.inverse() * hit.normal).normalized()


## `wacujamah` (Futybywil.as:100-103): DAMAGE unless the shooter is on a team and [param victim] on the same one
## (`Tank.fiveqejav`, `Tank.as:361-364`: same team and team ≠ NONE) — deathmatch always damages.
func _effects_mode(victim: PlayerTank) -> Mode:
	var mine: String = team_of(_tank)
	if mine == "" or mine != team_of(victim):
		return Mode.DAMAGE
	return Mode.HEAL


# --- The effects (HealingGunSFX / HealingGunGraphicEffect / HealingGunSoundEffect) --------------


## `createOrUpdateEffects` (HealingGunSFXModel.as:82-122) landing on the graphic effect's
## `updateMode` (HealingGunGraphicEffect.as:287-359), `setTargetParams` (:141-150) and the sound
## effect's `updateMode` (HealingGunSoundEffect.as:110-144): the beam is built once per burst and
## re-dressed for the mode in [method tint_for]'s colour — IDLE shows its muzzle end alone, where
## the original dropped its ray and end ball and kept the spark (:305-317), HEAL / DAMAGE show all
## of it, where the original added them (:318-359) — and placed on this same frame; the muzzle
## light restarts from its `_start` curve and the beam light is rebuilt (or, for IDLE, dropped);
## the loop sound swaps clip.
func _apply_mode(mode: Mode, now_ms: int) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	_effects_live = true
	_mode = mode

	# The beam: the owner's pack stands for the spark, the ray and the end ball together, so one
	# node is re-dressed rather than three rebuilt, and a HEAL <-> DAMAGE switch in one step (a
	# remote beam) changes colour too — the original swapped the end-ball art only while building
	# the ray (:321, :342).
	if _beam == null or not is_instance_valid(_beam):
		_beam = IsidaBeam.make(parent)
	if _beam != null:
		_beam.shot_effect_id = shot_effect_id
		var modification: int = stats.art_modification if stats != null else 0
		if mode == Mode.IDLE:
			_beam.show_idle(tint_for(Mode.IDLE), modification)
		else:
			_beam.show_beam(tint_for(mode), mode == Mode.HEAL, modification)
		_place_beam()

	# `createLightEffect` (:109-131), called again by `setTargetParams` (:145) on every update.
	_restart_muzzle_light(mode, now_ms)
	# `createBeamLight` (:256-281): killed and rebuilt; nothing for IDLE (:263-266).
	_restart_beam_light(mode)
	# `HealingGunSoundEffect.updateMode` (:110-144): the old voice is destroyed and the new clip
	# starts; the pan and volume it carried over are recomputed by the new voice on its first frame.
	_start_voice(_sound_for(mode))


## `play` (HealingGunGraphicEffect.as:155-193) plus the light and sound bookkeeping the composite
## effect did per frame. The beam is placed every frame (:164-168 kept the spark on the muzzle,
## :188-191 re-ran `updateShaft`); the original's sprite clock and frame stepping (:163, :169-187)
## have nothing left to drive — the pack animates itself in its shaders and emitters — so the frame
## delta is not read.
func _update_effects(now_ms: int, _delta_ms: int) -> void:
	if _tank == null or not _tank.is_inside_tree():
		return
	_place_beam()
	# The beam light below keeps the physics muzzle it always had; only the beam is drawn from the
	# drawn pose ([method _drawn_muzzle_frame]).
	var muzzle: Vector3 = muzzle_transform(0).origin

	# `StreamLightEffect.play` (:44-58): the start curve runs to its end, then the loop takes over.
	if not _muzzle_loop_animation.is_empty() and (_muzzle_light_loop == null or not is_instance_valid(_muzzle_light_loop)) \
			and now_ms - _light_started_ms >= _light_start_length_ms:
		var parent: Node3D = _effect_parent()
		if parent != null:
			_muzzle_light_loop = WeaponLight.play_loop(parent, _muzzle_loop_animation, _turret,
				_tank.get_muzzle_local(0))
	# `TubeLightEffect.play` (:64-86): the light spans muzzle to target every frame; one omni at the
	# midpoint here.
	if _beam_light != null and is_instance_valid(_beam_light) and _target != null and is_instance_valid(_target):
		_beam_light.place_at((muzzle + turret_pivot_of(_target)) * 0.5)



## Where the beam goes this frame, from the gun as it is DRAWN ([method _drawn_muzzle_frame]).
## IDLE: a [constant SHAFT_MIN_LENGTH_M] stub down the gun axis — only the muzzle end is drawn
## ([method IsidaBeam.show_idle]), so the stub does nothing but aim it along the barrel, the way the
## original's spark sat on the muzzle (HealingGunGraphicEffect.as:164-168). Reusing the source's
## 10 cm clamp as that aim is an **assumption**: the source has no IDLE beam to aim; any non-zero
## length down the barrel draws the same. HEAL / DAMAGE: [method _update_shaft]. Rolled about the
## gun frame's own up (+Y) — an **assumption** too: the original's ray was a plane turned to face the
## camera (`SFXUtils.alignObjectPlaneToView`, HealingGunGraphicEffect.as:254), with no roll of its own
## to keep; this makes the pack's flares and particles turn with the turret, not the world.
func _place_beam() -> void:
	if _beam == null or not is_instance_valid(_beam):
		return
	if _tank == null or not _tank.is_inside_tree():
		return
	var frame: Transform3D = _drawn_muzzle_frame()
	if _mode == Mode.IDLE:
		var gun: Vector3 = -frame.basis.z.normalized()
		_beam.place(frame.origin, frame.origin + gun * SHAFT_MIN_LENGTH_M, frame.basis.y)
	else:
		_update_shaft(frame)


## `updateShaft` (HealingGunGraphicEffect.as:232-255): the length to the target pivot less the end
## offset, never under 10 cm, and the beam's end — the pack's end ball — there. The random ray
## strip it picked every frame (:234, :360-363) has no counterpart: the pack's beam is one mesh.
## Both ends as DRAWN: [param frame] is [method _drawn_muzzle_frame] and the pivot the target's
## %TurretRoot as the renderer interpolates it ([method PlayerTank.get_turret_transform_interpolated]),
## the same point [method turret_pivot_of] reads off the physics pose for the lock and the tick.
func _update_shaft(frame: Transform3D) -> void:
	if _target == null or not is_instance_valid(_target) or not _target.is_inside_tree():
		return
	if _beam == null or not is_instance_valid(_beam):
		return
	var muzzle: Vector3 = frame.origin
	# (:235-247)
	var span: Vector3 = _target.get_turret_transform_interpolated().origin - muzzle
	var beam_length: float = span.length() - END_POSITION_OFFSET_M
	if beam_length < 0.0:
		beam_length = SHAFT_MIN_LENGTH_M
	beam_length = maxf(beam_length, SHAFT_MIN_LENGTH_M)
	var direction: Vector3 = span.normalized() if span.length_squared() > 0.0 else -frame.basis.z.normalized()
	# (:248-250) the end sits on the beam's end — BeamEndPivot, placed by the pack.
	_beam.place(muzzle, muzzle + direction * beam_length, frame.basis.y)


## The muzzle frame as it is DRAWN this frame: [method PlayerTank.get_muzzle_transform]'s own
## construction (the turret's basis at the marker) on [method PlayerTank.get_turret_transform_interpolated]
## instead of the physics pose. With physics interpolation on (project.godot
## `physics/common/physics_interpolation=true`) the tank is
## drawn between two physics steps, so a beam placed every rendered frame from the physics pose
## would leave the drawn barrel by up to one step of travel — 0.133 m at 8 m/s and 60 Hz, measured —
## the reason PlayerTank's camera and [method ShaftWeapon._turret_frame] read the drawn pose too. The
## lock and the tick stay on [method Weapon.muzzle_transform].
func _drawn_muzzle_frame() -> Transform3D:
	var frame: Transform3D = _tank.get_turret_transform_interpolated()
	frame.origin = frame * _tank.get_muzzle_local(0)
	return frame


## `createLightEffect` (:109-131) as an `OmniStreamLightEffect`: the previous one stopped
## (:111-114), `<prefix>_start` played once welded to the muzzle, `<prefix>_loop` queued for when it
## ends (StreamLightEffect.as:44-58). The `±loopTime/8` jitter per lap and the 250 ms fade on stop
## (StreamLightEffect.as:15, :42, :74-86) are not reproduced — [WeaponLight] exposes neither
## (known gap, shared with the stream family).
func _restart_muzzle_light(mode: Mode, now_ms: int) -> void:
	_stop_muzzle_lights()
	var prefix: String = _light_prefix(mode)
	var start_animation: Dictionary = _rsc_light(WeaponLights.animation(_light_id(prefix + "_start")), mode, "start")
	_muzzle_loop_animation = _rsc_light(WeaponLights.animation(_light_id(prefix + "_loop")), mode, "loop")
	_light_started_ms = now_ms
	_light_start_length_ms = int(start_animation.get(WeaponLight.KEY_DURATION_MS, 0))
	var parent: Node3D = _effect_parent()
	if parent == null or start_animation.is_empty():
		return
	_muzzle_light_start = WeaponLight.play(parent, start_animation, muzzle_transform(0).origin,
		_turret, _tank.get_muzzle_local(0))


## `createBeamLight` (:256-281): the old tube light killed, a new `<prefix>_beam` looped between the
## muzzle and the target for HEAL / DAMAGE, none for IDLE. Godot has no tube light, so this is one
## [WeaponLight] with the curve's own radii, re-placed at the beam's midpoint every frame
## (assumption: the midpoint is where a line source's brightness is centred).
func _restart_beam_light(mode: Mode) -> void:
	_stop_beam_light()
	if mode == Mode.IDLE or _target == null or not is_instance_valid(_target):
		return
	var animation: Dictionary = _rsc_light(WeaponLights.animation(_light_id(_light_prefix(mode) + "_beam")), mode, "beam")
	var parent: Node3D = _effect_parent()
	if parent == null or animation.is_empty():
		return
	var mid: Vector3 = (muzzle_transform(0).origin + turret_pivot_of(_target)) * 0.5
	_beam_light = WeaponLight.play_loop(parent, animation, null, mid)


## [param animation] in this weapon's RSC colour for [param mode] and [param suffix] (see [method tint_of]); untouched for a
## turret that is not the isida.
func _rsc_light(animation: Dictionary, mode: Mode, suffix: String) -> Dictionary:
	if stats == null or stats.asset_id != RSC_ASSET_ID or not ShotEffects.profiles("isida").is_empty():
		return animation
	return _recoloured(animation, _rsc_colour(stats.art_modification, _rsc_light_key(mode, suffix)))


## Swaps the loop clip: the running voice goes, the new one starts at the turret origin
## (`updateMode` destroys the old Sound3D and starts the new one, HealingGunSoundEffect.as:110-144).
func _start_voice(stream: AudioStream) -> void:
	_stop_voice()
	if stream == null:
		return
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	# `play(MP3_BEGINNING_GAP, NUM_LOOPS)` (client-to-original :81) on `Sound3D.create(sound, 1000, 2000, 2, 1)`
	# (client-main :138, client-to-original :133), re-reading `position = object.x/y/z` with `object` the turret
	# every frame (client-main :74-77): the turret origin, not the muzzle. From 200 ms and back to 200 ms on every
	# repeat ([constant SOUND_START_MS]). Looping, it stays through a budget drop and starts again from 200 ms when
	# it fits (`enabled` only drops the channel, :51-63, and `play` opens a new one, :70-73).
	_voice = WeaponAudio.play_3d(parent, stream, _turret.global_position, SOUND_VOLUME, 0, SOUND_START_MS,
		SOUND_NEAR_M, SOUND_FAR_M, SOUND_FAR_DELIMITER, _turret, true)


## `destroy` (HealingGunGraphicEffect.as:199-227) and the sound effect's (HealingGunSoundEffect.as:86-97):
## every node this weapon put in the world, gone.
func _destroy_effects() -> void:
	_stop_beam()
	_stop_muzzle_lights()
	_stop_beam_light()
	_stop_voice()
	_effects_live = false
	_mode = Mode.IDLE


## The beam — the pack instance that stands for the original's spark, ray and end ball — freed. Only
## [method _destroy_effects] calls it: an IDLE frame keeps the beam and hides its shaft and end
## ([method IsidaBeam.show_idle]) where the original's `removeFromParent` dropped them (:308-309).
func _stop_beam() -> void:
	if _beam != null and is_instance_valid(_beam):
		_beam.stop()
	_beam = null


## The muzzle pair. Each reference is tested where it stands: the `_start` curve is a one-shot that
## frees itself after 200 ms, and a freed node handed to a typed parameter is a runtime error.
func _stop_muzzle_lights() -> void:
	if is_instance_valid(_muzzle_light_start):
		_muzzle_light_start.stop()
	if is_instance_valid(_muzzle_light_loop):
		_muzzle_light_loop.stop()
	_muzzle_light_start = null
	_muzzle_light_loop = null
	_muzzle_loop_animation = {}


func _stop_beam_light() -> void:
	if is_instance_valid(_beam_light):
		_beam_light.stop()
	_beam_light = null


func _stop_voice() -> void:
	if _voice != null and is_instance_valid(_voice):
		_voice.queue_free()
	_voice = null


# --- Per-mode lookups ----------------------------------------------------------------------------


func _sound_for(mode: Mode) -> AudioStream:
	match mode:
		Mode.HEAL:
			return _heal_sound
		Mode.DAMAGE:
			return _damage_sound
		_:
			return _idle_sound


## `enemy` / `friendly` / `idle` (HealingGunGraphicEffect.as:118-128).
func _light_prefix(mode: Mode) -> String:
	match mode:
		Mode.HEAL:
			return LIGHT_PREFIX_HEAL
		Mode.DAMAGE:
			return LIGHT_PREFIX_DAMAGE
		_:
			return LIGHT_PREFIX_IDLE


# --- Paths and assets ----------------------------------------------------------------------------


## One number of the family block, or 0 with a warning when the catalog row lacks it.
func _extra(key: String) -> float:
	if stats == null or not stats.extras.has(key):
		push_warning("HealWeapon: %s m%d has no \"%s\" in its extras; the gauge is inert." % [
			stats.turret_id if stats != null else "?", stats.modification if stats != null else -1, key])
		return 0.0
	return float(stats.extras[key])


## `turret/<asset id>/<clip>.mp3`: the three loops sit beside the modification folders, shared by
## all four (resourceSound.json:113-123).
func _sound_path(clip: String) -> String:
	return "turret/%s/%s.mp3" % [stats.asset_id, clip]


## `<asset id>_m<N>_<event>`, exactly as `LightDataManager` keys `sfx_data.json`. The original
## builds the key from the SHOOTER's turret id in both light calls (HealingGunGraphicEffect.as:121-127
## and :275-278 receive the owner's `TankData`, HealingGunSFX.as:32, :83).
func _light_id(event: String) -> String:
	var role: String = ""
	match event:
		"enemy_start": role = "enemyStartLight"
		"enemy_loop": role = "enemyLoopLight"
		"enemy_beam": role = "enemyBeamLight"
		"friendly_start", "idle_start": role = "startLight"
		"friendly_loop", "idle_loop", "friendly_beam": role = "loopLight"
	return ShotEffects.light_id("isida", shot_effect_id, role, _light_key(stats.asset_id, stats.art_modification, event))


## The key [method _light_id] builds, for any turret and modification — [method tint_of] reads the
## same rows without a weapon.
static func _light_key(asset_id: String, modification: int, event: String) -> String:
	return "%s_m%d_%s" % [asset_id, modification, event]


## Where a world-space effect goes: the battle's [WeaponField], or — in a dev tool that built a tank
## with no field in the tree — the tank's own parent, the nearest node that does not turn with the
## turret. The same rule as [method HitscanWeapon._effect_parent].
func _effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank


## A looping copy of a cached stream. [WeaponAssets] hands out every stream with looping off and
## shares it, so the loop flag goes on a copy (weapon_assets.gd:221-224).
static func _looping_copy(stream: AudioStream) -> AudioStream:
	if stream == null:
		return null
	var copy: AudioStream = stream.duplicate() as AudioStream
	if copy is AudioStreamMP3:
		(copy as AudioStreamMP3).loop = true
	elif copy is AudioStreamWAV:
		(copy as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	return copy
