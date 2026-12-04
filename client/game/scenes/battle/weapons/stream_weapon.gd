class_name StreamWeapon
extends Weapon
## firebird and freeze — a held cone sampled on a tick, ported from the RSC client's stream weapon `Luzim`
## (`AS/obfuscation/vynoq/Luzim.as`; docs/RSC_PORT_SPEC.md §3.5, §3.7, changes ST1-ST4). Firebird (`O/qef/Puge.as`)
## and freeze (`O/dozas/Zeqyfypoj.as`) are the SAME client weapon: both build `Hebesed(range, coneAngle, 5, 6, …)`
## (`Puge.as:117`; `Zeqyfypoj.as:119`) and `Luzim(energyCapacity, energyDischargeSpeed, energyRechargeSpeed,
## tickIntervalMsec, …)` (`Puge.as:123`; `Zeqyfypoj.as:122`) and differ only in the spelling of two CC fields
## (`BC:393-412`). There is NO heat model on either — the TankiVerse firebird heat gauge and the 0.2.3 hotfix
## overrides (reach 25 m, recovery `gauge / 2.4`, the 17 → 25 m damage falloff) are gone (spec D4, ST1, ST3, ST4).
## Everything the stream shows and sounds like is [StreamEffects]; this class decides who is hit and when.
##
## The energy is a time-origin pool ([Weapon.EnergyClock]), never integrated per frame (`Luzim.as:282-298`):
##   closed  `E = min(cap, R·(now − t0)/1000)`   (`nypecu`, :282-287)
##   open    `E = max(0, cap − D·(now − t0)/1000)` (`tudozu`, :289-293)
## re-based so it is continuous at every switch (`rajyba` :295-298 at the press, `stop` :244 at the release).
## Only the ratios matter, so the raw RSC numbers are used as they are (spec §1.5).
##
## One burst, in RSC's own order:
##   1. the press (`start`, `Luzim.as:218-231`): `E = nypecu(now)`, the pool switched to draining, the TICK
##      BUDGET fixed once — `N = int(1000·E/(D·T))` (`jovuwa`, :233-236) — the first tick one period out
##      (`tuco = now + T`, :227), the effects opened (:228) and `start_fire` sent (:229, [signal Weapon.shot_fired]);
##   2. every update while held (`pywukewu`, :174-185): if `N > 0` and the tick is due, tick and `N−−`
##      (`raqafoj`, :187-197) — the next tick is `actual tick time + T` (:258), so a late tick delays the rest
##      (RSC's 33 ms grid makes that 528 ms; here it is the frame) — then, if `N == 0` and `E ≤ 0`, the stream
##      stops itself and owes the server `stop_fire` (`vaseputab`, :199-208; [method Weapon.release_by_weapon]).
##      A full pool therefore always gives exactly N ticks — 10 for firebird, 18 for freeze (spec §2.2, §2.7) —
##      and the stream may outlive `E = 0` until the last of them;
##   3. the release (`stop`, :238-252): the pool switched to recharging from where it is, `N = 0`, the effects
##      closed; `stop_fire` when the player caused it ([BattleScreen] sends it on the key's edge).
## A press on an empty pool opens and closes again on the next update (:199-208 with N = 0, E = 0).
##
## What a tick reports (`tick`, `Luzim.as:254-280`): the cone of [WeaponConeTargetSystem] (`Hebesed.zimibyq`,
## `WP/shared/Hebesed.as:61-153`: 61 rays, first hit only, the marginal test, apex 0.3·L) from the barrel origin
## along the gun, and — when anything was found — one `fire_target` with the targets, their positions and the
## hit points (`O/qef/Puge.as:153-175`; `O/tupujy/Tovaha.as:55-77`; freeze `O/dewa/Wogudic.as:55-77`). Here that
## is [signal Weapon.target_hit] + [signal Weapon.damage_dealt] per target, which [BattleScreen] batches into one
## `battle.hit`. Teammates are reported too — the only validator is `health > 0` (`O/vynoq/Nykabebin.as`) — and
## the server filters them. The damage is the server's (spec §0.6 P-SERVER, §4.6, §4.7: `damage.fixed × W(d)` per
## tick); the amount on [signal Weapon.damage_dealt] is the row's `damage.fixed`, which nothing on the wire reads.
##
## What a tick does NOT do: push, or recoil. There is no `addWorldForceScaled` / `tyvedyz` anywhere in `Luzim`,
## `O/qef` or `O/dozas` (spec §2.2, §2.7 "Physics usage"; §3.5), so the rows' P-PHYS `impactForce` / `kickback`
## are never read here. The per-target `tank.fif(hitPoint)` (:271-276; `Tank.as:431-436`) only anchors the
## floating damage number, presentation.
##
## The slow and the temperatures are NOT the weapon's: the RSC client's temperature is a skin colour only and
## slows nothing; the freeze slow arrives from the server as `change_spec_tank` ×0.3 (spec §3.5, §4.7). Both are
## applied by [method PlayerTank.apply_temperature] and [method PlayerTank.apply_freeze_slow] off the server's
## messages; there is no client-side slow report any more (ST4).

## Which CC field names the row carries and which look the stream wears. Decided by the asset id (the
## TankiVerse art id, `flamethrower` / `frezee`, [constant WeaponCatalog.ASSET_IDS]); both run the one loop.
enum Kind {
	FIREBIRD,  ## RSC `flamethrower`: `coneAngle`, `range` (`Puge.as:69-74`; `BC:393-402`)
	FREEZE,    ## RSC `freeze`: `damageAreaConeAngle`, `damageAreaRange` (`Zeqyfypoj.as:70-75`; `BC:403-412`)
}

# --- The RSC key spellings this class reads (weapon_catalog.gd EXTRAS_KEYS) ------------------------

## `coneAngle` — the FULL cone, radians (shots-data `special_entity`, e.g. `SD:211`), 0.3490659 = 20°.
const KEY_FIREBIRD_CONE_ANGLE: String = "coneAngle"
## `range` — metres past the muzzle (`SD:212 / 232 / 16 / 75`), 18.74 / 20.65 / 22.55 / 25; ×100 into
## `ConicAreaData` in RSC's centimetres (`Puge.as:72`).
const KEY_FIREBIRD_RANGE_M: String = "range"
## `damageAreaConeAngle` — the FULL cone, radians (`SD:479 / 446 / 400 / 354`), 0.3490659.
const KEY_FREEZE_CONE_ANGLE: String = "damageAreaConeAngle"
## `damageAreaRange` — metres past the muzzle (`SD:480 / 447 / 401 / 355`), 19.75 / 21.68 / 23.62 / 25
## (`Zeqyfypoj.as:73`).
const KEY_FREEZE_RANGE_M: String = "damageAreaRange"
## `energyCapacity` — raw units (`Luzim` `energyCapacity`, :34,67): firebird 100000 ×3 / 10000, freeze
## 1000 / 100000 / 100000 / 1000 (`SD:213…76`, `SD:481…356`).
const KEY_ENERGY_CAPACITY: String = "energyCapacity"
## `energyDischargeSpeed` — units per second while open (`ridezuja`, :36,68; `tudozu` :289-293).
const KEY_ENERGY_DISCHARGE_SPEED: String = "energyDischargeSpeed"
## `energyRechargeSpeed` — units per second while closed (:38,69; `nypecu` :282-287).
const KEY_ENERGY_RECHARGE_SPEED: String = "energyRechargeSpeed"
## `tickIntervalMsec` — milliseconds between two target checks (`tickInterval`, :40,70), 500 on every row.
const KEY_TICK_INTERVAL_MS: String = "tickIntervalMsec"

## `0.5 × coneAngle` (`Hebesed.as:54`): the row carries the full cone, the sampler and the particles want the half.
const HALF: float = 0.5
## Every stream fires from barrel 0 (`Luzim.tick` reads the one muzzle, :259-261); the turrets carry one marker.
const MUZZLE_INDEX: int = 0

## The CC spelling and the look.
var _kind: Kind = Kind.FIREBIRD
## `nijumepi` (`Luzim.as:58`): the stream is open.
var _open: bool = false
## The pool: `energyCapacity` and the time origin `zusa` (:60) with its current rate.
var _energy: Weapon.EnergyClock = Weapon.EnergyClock.new()
## `cysyge` (:62): ticks this burst may still make, fixed at the press (`jovuwa`, :233-236).
var _ticks_left: int = 0
## `tuco` (:52): the millisecond the next tick is due, on the [method Time.get_ticks_msec] clock.
var _next_tick_ms: int = 0
## `tickInterval` (:40), milliseconds.
var _tick_ms: int = 0
## The cone's reach past the barrel tip, metres (`range` / `damageAreaRange`).
var _reach_m: float = 0.0
## Half the row's cone angle, radians.
var _half_cone_angle: float = 0.0
## `energyCapacity`, `ridezuja` (= `energyDischargeSpeed`) and `energyRechargeSpeed` (:34-38).
var _capacity: float = 0.0
var _discharge_per_s: float = 0.0
var _recharge_per_s: float = 0.0
## The per-turret presentation numbers, built once.
var _look: StreamEffects.Look = null
## The stream that is open right now, or null.
var _effects: StreamEffects = null


## Reads the row and builds this modification's look. The numbers were already read once by
## [method reset], which [method Weapon.setup] calls first; reading them twice is cheaper than a
## second entry point.
func _on_setup() -> void:
	_read_stats()
	if _kind == Kind.FIREBIRD:
		_look = StreamEffects.firebird_look(stats.art_modification)
	else:
		_look = StreamEffects.freeze_look(stats.art_modification)
	# 2018 shot colors use authored textures, independent of the modification's old color transform.
	_look.particle_sheet = ShotEffects.sheet(stats.turret_id, shot_effect_id, "particle")
	_look.plane_sheet = ShotEffects.sheet(stats.turret_id, shot_effect_id, "muzzle")
	_look.plane_fps = _look.plane_sheet.fps if _look.plane_sheet != null else 25.0
	_look.plane_multiplier = Vector4.ONE
	_look.plane_offset = Vector4.ZERO
	_look.hd_kind = StreamHd.KIND_NONE
	_look.gradient_t = PackedFloat64Array()
	_look.gradient_multiplier = []
	_look.gradient_offset = []
	_look.start_light = ShotEffects.light_animation(ShotEffects.light_id(stats.turret_id, shot_effect_id, "startLight", ""))
	_look.loop_light = ShotEffects.light_animation(ShotEffects.light_id(stats.turret_id, shot_effect_id, "loopLight", ""))


## The trigger went down. RSC's press only sets `piru` (`suvu`, `Luzim.as:146-152`) and the next update opens
## the stream (`bomekutub` → `start`, :210-231); here the press IS the edge, so the stream opens at once. A
## second press while the stream is open — [method Weapon.try_fire] on a held trigger — changes nothing.
func activate(now_ms: int) -> void:
	super.activate(now_ms)
	if _open:
		return
	_start(now_ms)


## `battle.shot.fired` for a stream is the PRESS (one per burst, like [signal shot_fired] above), so replaying
## it is pressing: the stream opens on this tank's turret and its pool and cone run on this tank's own
## [method tick] until `battle.shot.stopped` ([method Weapon.replay_stop] → [method deactivate]). The pool uses
## the shooter's own numbers, so a burst that runs dry releases here on the same beat it does there. The cone's
## reports go to no listener ([member Weapon.is_local]). A repeated press changes nothing ([method activate]),
## which is what makes a lost or duplicated packet harmless.
func replay_shot(now_ms: int, _origin: Vector3, _direction: Vector3, _muzzle_index: int) -> void:
	if is_local:
		return
	activate(now_ms)


## The trigger came up, or the pool ran dry (`stop`, `Luzim.as:238-252`): the stream closes, the budget is
## cleared and the pool recharges from where it is. [param notify] is RSC's `stop(time, true)` →
## `callback.stop` → `stop_fire` (:247-250), kept for the wire.
func deactivate(now_ms: int, notify: bool = true) -> void:
	super.deactivate(now_ms, notify)
	_stop(now_ms)


## One update (`fivuli`, `Luzim.as:159-172` → `pywukewu`, :174-185). Returns the HUD value `E / cap`.
func tick(now_ms: int, _delta_ms: int) -> float:
	if _open:
		if not _trigger_pressed:
			# :181-184 — open with the trigger up. Unreachable here (the release edge calls deactivate()
			# itself, which RSC defers to this update), kept so a stream can never be left open.
			_stop(now_ms)
			return get_indicator(now_ms)
		# `raqafoj` (:187-197): a tick when one is due and the budget allows it.
		if _ticks_left > 0 and _next_tick_ms <= now_ms:
			_tick_cone(now_ms)
			_ticks_left -= 1
		# `vaseputab` (:199-208): the budget spent AND the pool dry — the stream lets go by itself and owes
		# the server `stop_fire` ([signal Weapon.released_by_weapon]).
		if _ticks_left == 0 and _energy.energy(now_ms) <= 0.0:
			release_by_weapon(now_ms)
	return get_indicator(now_ms)


## The HUD value without advancing anything: `getStatus` = `E / energyCapacity` (`Luzim.as:132-144`), 1 when
## full, for both turrets (firebird's bar is no longer `1 − heat`). 1 for a row with no pool.
func get_indicator(now_ms: int) -> float:
	if _capacity <= 0.0:
		return 1.0
	return clampf(_energy.ratio(now_ms), 0.0, 1.0)


## True when a press would make a stream that lives past the next update: any energy left. RSC opens on every
## press and lets `vaseputab` close an empty one again (:199-208); [method activate] keeps that, this only
## answers the HUD.
func is_ready(now_ms: int) -> bool:
	return _energy.energy(now_ms) > 0.0


## `reset()` (`Luzim.as:123-130`): closed, no budget, no tick due, and `zusa = 0` — which makes `nypecu` the full
## capacity — so a fresh spawn has a full pool. A stream still standing is closed first.
func reset() -> void:
	super.reset()
	if stats != null:
		_read_stats()
	_close_effects()
	_open = false
	_ticks_left = 0
	_next_tick_ms = 0
	_energy = Weapon.EnergyClock.new(_capacity)
	_energy.reset(Time.get_ticks_msec(), _capacity, _recharge_per_s)


## Death, a turret swap or leaving the battle (`deactivate` → `disable(false)`, `Luzim.as:99-121`): the stream
## closes, no `stop_fire` is owed, and the pool keeps recharging.
func stop_effects() -> void:
	deactivate(Time.get_ticks_msec(), false)


## Tools only (tools/battle_sync_check.gd, the forced release): the state a full burst ends in — the pool dry
## and the budget spent — at [param now_ms], so the next [method tick] of an open stream lets go by itself
## exactly as `vaseputab` does (:199-208). Nothing in a battle calls it.
func empty_pool(now_ms: int) -> void:
	_energy.reset(now_ms, 0.0, -_discharge_per_s if _open else _recharge_per_s)
	_ticks_left = 0


# --- For the HUD, the battle screen and the check -------------------------------------------------


## Which CC spelling and look this weapon runs.
func kind() -> Kind:
	return _kind


## True while the stream is open — the trigger is held and the burst has not run dry.
func is_streaming() -> bool:
	return _open


## The pool now, raw RSC units.
func gauge() -> float:
	return _energy.energy(Time.get_ticks_msec())


## The pool's full scale: `energyCapacity`.
func gauge_full() -> float:
	return _capacity


## Ticks the open burst may still make (`cysyge`); 0 while closed.
func ticks_left() -> int:
	return _ticks_left


## Milliseconds between two target checks (`tickIntervalMsec`).
func tick_period_ms() -> int:
	return _tick_ms


## The cone's reach past the barrel tip, metres.
func reach_m() -> float:
	return _reach_m


## Half the row's cone angle, radians — what the sampler and the particles are built with.
func half_cone_angle() -> float:
	return _half_cone_angle


## The stream that is open right now, or null.
func effects() -> StreamEffects:
	return _effects


## The look this weapon draws with.
func look() -> StreamEffects.Look:
	return _look


# --- The loop -----------------------------------------------------------------------------------


## `start` (`Luzim.as:218-231`): the idle energy now, the pool re-based onto the drain (`rajyba`, :295-298), the
## budget `N = int(1000·E/(D·T))` (`jovuwa`, :233-236), the first tick one period out (:227), the effects
## (:228) and `start_fire` (:229 → `Puge.start` → `fycubi`, `O/qef/Puge.as:143-146`; `O/tupujy/Tovaha.as:79-84`).
func _start(now_ms: int) -> void:
	_open = true
	var energy: float = _energy.energy(now_ms)
	_energy.set_rate(now_ms, -_discharge_per_s)
	_ticks_left = Weapon.EnergyClock.tick_budget(energy, _discharge_per_s, float(_tick_ms))
	_next_tick_ms = now_ms + _tick_ms
	_open_effects()
	# The HUD hears one shot per burst (player_tank.gd:571-573) and then reads the pool.
	_shots += 1
	shot_fired.emit(barrel_origin(MUZZLE_INDEX), gun_direction(), MUZZLE_INDEX)


## `stop` (`Luzim.as:238-252`) without its wire half: the pool re-based onto the recharge from where it is
## (`zusa = now − E/R·1000`, :244), the budget cleared (:245), the effects closed (:246).
func _stop(now_ms: int) -> void:
	if not _open:
		return
	_open = false
	_energy.set_rate(now_ms, _recharge_per_s)
	_ticks_left = 0
	_close_effects()


## `tick` (`Luzim.as:254-280`): the next tick one period after THIS one (`tuco = time + tickInterval`, :258),
## then the cone.
func _tick_cone(now_ms: int) -> void:
	_next_tick_ms = now_ms + _tick_ms
	_sample_cone()


## One target check (`Luzim.as:259-276`): the gun frame of barrel 0, the 61-ray cone, and one report per living
## tank inside it. The world point on the report is the nearest hit on that tank, and there is no surface
## normal — the cone never measures one — so [signal Weapon.target_hit] carries a zero normal. The distance is
## Hebesed's `max(0, minT − 0.7·L)`, metres from the muzzle (`Hebesed.as:90-101`), what the server weakens by.
func _sample_cone() -> void:
	if _tank == null or not is_instance_valid(_tank) or not _tank.is_inside_tree():
		return
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	# RSC's WEAPON group (`Hebesed.as:16`, `nuc = Myw.WEAPON`): the weapon-hit volumes, standing wrecks included.
	var exclude: Array[RID] = shooter_exclude()
	var targets: Array[WeaponConeTargetSystem.Target] = WeaponConeTargetSystem.cone(space,
		barrel_origin(MUZZLE_INDEX), gun_direction(), barrel_length(MUZZLE_INDEX), _reach_m,
		_half_cone_angle, hit_collision_mask(), exclude, elevation_axis())
	for target: WeaponConeTargetSystem.Target in targets:
		# `damage.fixed` per tick (W/flamethrower.json:69, W/freeze.json:60, …; O-W9, A-3) — reported, never
		# applied: the server deals `fixed × W(d)` (spec §4.6, §4.7).
		damage_dealt.emit(target.victim, stats.roll_damage(), target.point)
		target_hit.emit(target.point, Vector3.ZERO, target.victim, target.distance)


# --- Effects ------------------------------------------------------------------------------------


## `addFlameEffects` / `sfxModel.createEffects` (FlamethrowerModel.as:227, FreezeModel.as:130).
func _open_effects() -> void:
	_close_effects()
	if _look == null or _tank == null or _turret == null:
		return
	_effects = StreamEffects.open(_effect_parent(), _turret, _tank, _tank.get_muzzle_local(MUZZLE_INDEX),
		_reach_m, _half_cone_angle, _look)


## `removeFlameEffects` / `destroyEffects` (FlamethrowerModel.as:245, FreezeModel.as:144): the stream
## closes and frees itself once its last particle has flown out.
func _close_effects() -> void:
	if _effects != null and is_instance_valid(_effects):
		_effects.close()
	_effects = null


## Where the stream and its world-space lights go: the battle's [WeaponField], or — in a dev tool
## that built a tank with no field in the tree — the tank's own parent (hitscan_weapon.gd:179-190).
func _effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank


# --- The row ------------------------------------------------------------------------------------


## The per-family block into typed fields (spec ST3). The variant is the asset id — the TankiVerse turret id the
## art and the lights are keyed by — and an id that is neither gets firebird's spelling with whatever keys it
## has, after one warning; nothing else in this build can produce one. Both kinds read the same energy quadruple
## (`Hiharec`, `BC:397,407`; `O/jete/Hiharec.as:17-44`).
func _read_stats() -> void:
	if stats.asset_id == StreamEffects.ASSET_FREZEE:
		_kind = Kind.FREEZE
		_reach_m = _extra(KEY_FREEZE_RANGE_M)
		_half_cone_angle = HALF * _extra(KEY_FREEZE_CONE_ANGLE)
	else:
		if stats.asset_id != StreamEffects.ASSET_FLAMETHROWER:
			push_warning("StreamWeapon: %s (asset %s) is neither flamethrower nor frezee; reading firebird's keys." % [stats.turret_id, stats.asset_id])
		_kind = Kind.FIREBIRD
		_reach_m = _extra(KEY_FIREBIRD_RANGE_M)
		_half_cone_angle = HALF * _extra(KEY_FIREBIRD_CONE_ANGLE)
	_capacity = maxf(_extra(KEY_ENERGY_CAPACITY), 0.0)
	_discharge_per_s = maxf(_extra(KEY_ENERGY_DISCHARGE_SPEED), 0.0)
	_recharge_per_s = maxf(_extra(KEY_ENERGY_RECHARGE_SPEED), 0.0)
	_tick_ms = int(_extra(KEY_TICK_INTERVAL_MS))


## One number out of [member WeaponStats.extras], 0 for a key the row lacks — [WeaponCatalog] has already said
## so once.
func _extra(key: String) -> float:
	return float(stats.extras.get(key, 0.0))
