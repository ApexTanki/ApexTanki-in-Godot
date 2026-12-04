class_name SpinupWeapon
extends Weapon
## Vulcan — a held fan with a spin-up ramp and an energy pool (docs/WEAPONS_SPEC.md §2.7 a, §3.3;
## 00_PORT_SPEC §6.10, §3.3 "Vulcan"). The port of `weapon/machinegun/MachineGunModel.as`, the one
## weapon of the original whose damage, push, sound and light are all functions of a single number:
## the spin `_state` in 0..1 (`MachineGunModel.as:87`). Everything the gun shows and plays is
## [VulcanEffects], driven once per tick with that number; this class decides who is hit and when.
##
## One activation, in the original's own order:
##   1. **press** — `activateWeapon(time)` (`MachineGunModel.as:221-227`): `active = true`, the first
##      target check one period out (`nextTargetCheckTime = time + weaponTickMsec`), the update clock
##      stamped, `battle;start_fire` sent. Nothing spins yet: the ramp runs in the update.
##   2. **every frame** — `update(time, deltaTime)` (`:320-418`), transcribed line for line in
##      [method tick]: the gun frame (`:322`); the energy — `energy −= discharge × (time − last) × 0.001`
##      while active from the press on, not from full spin (`:325-330`), clamped to 0 with the overheat
##      message once (`:331-338`), and `+= recharge × …` back to the capacity while idle (`:340-355`);
##      then `updateCharacteristicsAndEffects` (`:358`, `:435-481`): the 171-ray fan every period
##      (`:450-464`), the raw per-frame push at full spin (`:466-473`), the turret slow-down and the
##      gyroscope (`:475`, `:509-519`), the effects (`:477-480`); then the ramp itself,
##      `state = min(1, state + deltaTime / spinUpTime)` or `max(0, state − deltaTime / spinDownTime)`
##      (`:359`, `:483-507`) — AFTER the forces, so the forces of a frame see the previous frame's
##      state; then the damage report, throttled to one per **250 ms** by the literal at `:399` and sent
##      only while `state >= 1` (`:389-409`, `:295-297`); then `nextTargetCheckTime += period` (`:411-415`)
##      from where it was, never from `now`; and the HUD value is `energy / capacity` (`:417`).
##   3. **release** — `deactivateWeapon(time, send)` (`:300-309`): `active = false`, the clock stamped,
##      `battle;stop_fire`, and `stopEffects` → `MachineGunEffects.destroyEffects` (`:166-171`,
##      `MachineGunEffects.as:212-239`). The state is not touched: the barrel spins down on its own over
##      `spinDownTime`, and the sound machine follows it (`MachineGunEffects.as:183-210`).
##
## Two numbers the `.cfg` writes with a `.7` tail lose it on the way in, and this class does the same
## arithmetic: `weaponTickMsec` **50.7** is passed into an `int` parameter
## (`BattleController.as:376` → `MachineGunModel.initObject(…, weaponTickMsec:int, …)`, `:124`;
## `MachineGunData.as:28`, `:18`), so the fan re-runs every **50 ms**; `spinUpTime` / `spinDownTime`
## **1000.7** are `Number`s (`:124`, `MachineGunData.as:16`, `:20`) and keep their decimals.
##
## What is deliberately different from the shipped ActionScript, each with its ruling:
##   * **D-10** — `CommonTargetSystem.getTarget` returns false on a miss WITHOUT clearing
##     `hitInfo.body` (`CommonTargetSystem.as:79-85`), so a stream swung off a tank into open sky kept
##     pushing (`MachineGunModel.as:469-472`) and reporting (`:277-287`) the tank it last touched. Here a
##     fan that finds nothing clears the hit.
##   * **D-3, its exception** — `recoilForce` 3.7 and `impactForce` 6.7 are NOT coefficients on
##     `BASE_IMPACT_FORCE`: `applyForce` (`:430-433`) hands them to `addWorldForceScaled` raw, once per
##     rendered frame while spun up (`:466-473`). They go through [method PlayerTank.apply_weapon_hit] as
##     the newtons 00_PORT_SPEC §6.10 item 4 rules them to be — see [constant KEY_RECOIL_FORCE].
##   * **D-12** — the damage is `stats.roll_damage()` on [signal Weapon.damage_dealt], once per 250 ms
##     report that names a victim; nobody's health is written. The server's own `× 4` is the
##     server's, and so is the overheat burn: it is reported through [signal overheat_changed],
##     battle.gd sends it as `battle.heat` and the server ticks 15 health per 325 ms until the
##     trigger comes up (docs/WEAPONS_SPEC.md §6.4).
##   * **Gap, closed** — `updateSpeed` (`:509-519`) caps the turret's speed and acceleration by
##     `coeff + (1 − state) × (1 − coeff)` and sets `Tank.setGyroscopePower(state / 2)`
##     (`Tank.as:729-732`, applied in `beforePhysicsStep`, `:1143`, `:711-727`). Both reach the tank, each through the
##     seam [PlayerTank] has for it. The cap: the LOCAL weapon hands the factor to
##     [method PlayerTank.set_turret_rate_multiplier] every tick (the seam that multiplies both turret caps, as
##     `:515-516` does), so the turret slows with the spin and — as in the original — comes back over `spinDownTime`
##     after the release. The gyroscope: the tank reads it — [method PlayerTank._apply_gyroscope] asks the local weapon
##     for [method gyroscope_power] on every turret step (`Tank.as:711-727`) — so this class computes the power every
##     tick and publishes it, and nothing else.
##   * **Kept, deliberately** — a released trigger never gates on the pool: the original fires on into
##     overheat (`:331-338`), reports the state to the server, and lets the server burn the tank.
##     [method is_ready] is therefore always true, as the original has no reload gate at all.
##
## `deltaTime`: the original's is `getTimer() − bfData.time`, the previous frame's stamp on the same
## integer clock as `time` (`BattlefieldModel.as:1417-1418` → `TankModel.as:902`, `:1314` →
## `WeaponCommonModel.as:300`, `:311`). PlayerTank passes `int(roundf(delta × 1000))`, whose sum drifts
## from the ticks clock by up to half a millisecond a frame; the ramp therefore integrates
## `now_ms − last tick` itself, which IS the original's number, and the `_delta_ms` argument is unused.

## The pool ran dry, or refilled after running dry: the original's `battle;start_heat_effect` and
## `battle;stop_heat_effect` (`MachineGunModel.as:336`, `:344`), sent once at each edge. [param overheating]
## true means the server is now burning this tank (`VulcanModel.java:64-116`, 00_PORT_SPEC §3.3).
## Reported, not applied: combat is the server's (docs/WEAPONS_SPEC.md §5). battle.gd sends it as
## `battle.heat`; the red tint arrives back as `battle.heat.changed` (docs/WEAPONS_SPEC.md §6.4).
signal overheat_changed(overheating: bool)

# --- The `.cfg` keys of vulcan's block (vulcan.cfg:11-22; weapon_catalog.gd EXTRAS_KEYS) -----------

## `energyCapacity` — the pool (vulcan.cfg:13), 700 on every modification; an `int` field
## (`MachineGunData.as:10`).
const KEY_ENERGY_CAPACITY: String = "energyCapacity"
## `energyDischargeSpeed` — pool units per second while the trigger is held (vulcan.cfg:14), 80:
## 8.75 s from full to the overheat. An `int` (`MachineGunData.as:12`).
const KEY_ENERGY_DISCHARGE_SPEED: String = "energyDischargeSpeed"
## `energyRechargeSpeed` — pool units per second while idle (vulcan.cfg:15), 65: 10.769 s to refill.
## An `int` (`MachineGunData.as:14`).
const KEY_ENERGY_RECHARGE_SPEED: String = "energyRechargeSpeed"
## `spinUpTime` — milliseconds from rest to full spin (vulcan.cfg:16), 1000.7; `spinUpSpeed = 1 /
## spinUpTime` per millisecond (`MachineGunModel.as:129`). A `Number`: the decimal survives.
const KEY_SPIN_UP_TIME: String = "spinUpTime"
## `spinDownTime` — milliseconds from full spin to rest (vulcan.cfg:19), 1000.7 (`:130`).
const KEY_SPIN_DOWN_TIME: String = "spinDownTime"
## `weaponTickMsec` — milliseconds between two runs of the fan (vulcan.cfg:17), **50.7 in the file,
## 50 in the client**: the value crosses an `int` parameter (`MachineGunModel.as:124`) into a
## `SecureInt` (`MachineGunData.as:18`, `:30`, `:35`). `int()` here truncates the same way.
const KEY_WEAPON_TICK_MS: String = "weaponTickMsec"
## `damageTickMsec` (vulcan.cfg:18), 0.7 — transmitted and never read by the client; the real damage
## cadence is the 250 ms literal of `MachineGunModel.as:399`. Carried in the extras, read by nobody.
const KEY_DAMAGE_TICK_MS: String = "damageTickMsec"
## `weaponTurnDecelerationCoeff` (vulcan.cfg:20), 0.7: the turret's speed and acceleration caps are
## multiplied by `coeff + (1 − state) × (1 − coeff)` — 1.0 at rest, 0.7 at full spin
## (`MachineGunModel.as:512-516`).
const KEY_TURN_DECELERATION_COEFF: String = "weaponTurnDecelerationCoeff"
## `recoilForce` (vulcan.cfg:21), 3.7 — the shooter's shove at the muzzle along −gun, applied RAW every
## rendered frame at full spin (`MachineGunModel.as:468`, `:420-423`, `:430-433`), never multiplied by
## `WeaponConst.BASE_IMPACT_FORCE`. The unit is 00_PORT_SPEC §6.10 item 4's ruling — newtons, "pass
## them as forces, not impulses" — and that ruling is an **assumption** about a number whose own
## file gives it no unit: `Body.addWorldForceScaled` works in the original's centimetre space, where
## the same literal would be 0.037 N. Either way it is a pressure, not a kick: 3.7 N on a 1965 kg
## hunter is 0.0019 m/s², and that is what "a jet of bullets exerts a physical effect … in the form of
## pressure" (turrets.json:1066) looked like.
const KEY_RECOIL_FORCE: String = "recoilForce"
## `impactForce` (vulcan.cfg:22), 6.7 — the victim's shove at the hit point along +gun, likewise raw,
## per frame, at full spin (`MachineGunModel.as:469-472`, `:425-428`).
const KEY_IMPACT_FORCE: String = "impactForce"
## `flame_speed` (vulcan.cfg:11), 100.0 — server-only, never sent to the client (00_PORT_SPEC §3.3).
const KEY_FLAME_SPEED: String = "flame_speed"

# --- The numbers that are code in the original ----------------------------------------------------

## The damage report throttle: `if (timeSinceLastShot >= 250)` (`MachineGunModel.as:399`) against
## `lastFiringTime`, which is then set to `currentTime` (`:404`) — NOT `+= 250`, so this one clock
## drifts by up to a frame per report, unlike the fan's. `TIME_SHOOT_MAX = 500` (`:317`) is declared
## and never read.
const DAMAGE_REPORT_PERIOD_MS: int = 250
## `0.001 × (time − lastUpdateTime)` (`MachineGunModel.as:329`, `:349`): the pool integrates whole
## milliseconds of the ticks clock against a per-second rate.
const MS_TO_S: float = 0.001
## The spin at which the gun fires: `state >= 1` gates the report (`:295`), the push (`:466`) and the
## target hand-over (`:456`); `state == 1` gates the effects (`MachineGunEffects.as:169`). The ramp
## clamps at exactly 1 (`:489`), so the two tests agree.
const FULL_SPIN: float = 1.0
## `tank.setGyroscopePower(state / 2)` (`MachineGunModel.as:517`): the original divides the spin by 2, so at full spin
## the turret keeps half of its world aim when the hull turns (`Tank.as:711-727`). This build's divisor is 1: a spun-up
## gun keeps its whole aim, the "gyro aim remains stable relative to hull turns" docs/HOTFIX_0_2_3.md names for the
## Vulcan (docs/WEAPONS_SPEC.md §3.3 still lists the original's 0.500 at full spin).
const GYROSCOPE_POWER_DIVISOR: float = 1.0
## `muzzles[0]` (`MachineGunModel.as:322`, `:448`); the vulcan turrets carry one marker named
## `muzzle` (docs/WEAPONS_SPEC.md §4.2).
const MUZZLE_INDEX: int = 0
## The floor under a ramp time or a period, milliseconds, so a malformed 0 in a row cannot divide by
## nothing or spin the fan every frame. An **assumption**; every value the file writes is 1000.7 and 50.7.
const MIN_PERIOD_MS: float = 1.0

## `active` (`MachineGunModel.as:65`): the trigger is held.
var _active: bool = false
## `_state` (`:87`): the spin, 0 at rest, 1 firing.
var _state: float = 0.0
## `currentEnergy` (`:59`), pool units, from the capacity down to 0.
var _energy: float = 0.0
## `nextTargetCheckTime` (`:61`), on the ticks clock.
var _next_check_ms: int = 0
## `lastUpdateTime` (`:63`): the pool's clock.
var _last_update_ms: int = 0
## The previous tick's `now_ms`: the ramp's `deltaTime` is the difference (class comment).
var _last_tick_ms: int = 0
## `lastFiringTime` (`:318`): when the last 250 ms report window opened. Never reset by the original —
## the first active frame after a rest always reports.
var _last_fire_ms: int = 0
## `flaming` (`:316`): the overheat message has been sent and not yet withdrawn.
var _overheating: bool = false
## `hitInfo` (`:75`) as the last fan left it, or null when the last fan found nothing (D-10).
var _hit: WeaponTargetSystem.Hit = null
## `oldTarget` (`:103`): the body the last fan hit, for the target-change bookkeeping of `:380-384`.
var _old_target: Node3D = null
## The presentation, built once per weapon.
var _effects: VulcanEffects = null

## `energyCapacity`, `energyDischargeSpeed`, `energyRechargeSpeed` as the extras hold them.
var _capacity: float = 0.0
var _discharge_rate: float = 0.0
var _recharge_rate: float = 0.0
## `spinUpTime` / `spinDownTime`, milliseconds.
var _spin_up_ms: float = 0.0
var _spin_down_ms: float = 0.0
## `weaponTickMsec` after the `int` parameter: 50.
var _tick_ms: int = 0
## `weaponTurnDecelerationCoeff`.
var _turn_deceleration_coeff: float = 1.0
## `recoilForce` / `impactForce`, newtons (see [constant KEY_RECOIL_FORCE]).
var _recoil_force_n: float = 0.0
var _impact_force_n: float = 0.0
## What `updateSpeed` computed on the last tick: the turret cap factor and the gyroscope power.
var _turret_turn_factor: float = 1.0
var _gyroscope_power: float = 0.0
## True while the local tank's turret multiplier is one this weapon wrote (the barrel has been spinning since): what
## [method _release_turret_rate] undoes.
var _turret_rate_held: bool = false

## Diagnostics for the check (D-8): fans run, rays cast and damage reports made since
## [method reset_counters].
var _fans_run: int = 0
var _rays_cast: int = 0
var _damage_reports: int = 0


## Reads the `.cfg` block — already done once by [method reset], which [method Weapon.setup] calls
## first — and builds the presentation, which needs the tank and the turret to be known.
func _on_setup() -> void:
	_read_stats()
	_effects = VulcanEffects.new(self)


## The trigger went down (`activateWeapon`, `MachineGunModel.as:221-227`): the first fan one period
## out, the pool's clock stamped. A second press while held — [method Weapon.try_fire] on a held
## trigger — changes nothing. The HUD hears one shot per activation (player_tank.gd:571-573) and
## then reads the pool through [method get_indicator].
func activate(now_ms: int) -> void:
	super.activate(now_ms)
	if _active:
		return
	_active = true
	_next_check_ms = now_ms + _tick_ms
	_last_update_ms = now_ms
	_shots += 1
	shot_fired.emit(barrel_origin(MUZZLE_INDEX), gun_direction(), MUZZLE_INDEX)


## The wire's `battle.shot.fired` for a held weapon is the PRESS (it is sent once per activation and
## [signal shot_fired] is emitted once per activation, above), so replaying it is pressing: the spin
## ramp, the fan and the effects then run on this tank's own [method tick], exactly as the shooter's
## do, until `battle.shot.stopped` arrives ([method Weapon.replay_stop] → [method deactivate]). The
## original's remote vulcan loop is commented out wholesale (`MachineGunModel.as:361-378`), so this
## follows decision D-1 — the local path. A press on a spun-up gun changes nothing ([method activate]).
func replay_shot(now_ms: int, _origin: Vector3, _direction: Vector3, _muzzle_index: int) -> void:
	if is_local:
		return
	activate(now_ms)


## The trigger came up (`deactivateWeapon`, `MachineGunModel.as:300-309`): the clock stamped, the
## effects destroyed at once — the shot effect, the hit loop and the lights (`MachineGunEffects.as:212-239`)
## — while the spin state itself runs down over `spinDownTime` on the next ticks, and the sound machine
## plays the end clip that state asks for. [param notify] is the original's `sendServerCommand`, kept
## for the wire.
func deactivate(now_ms: int, notify: bool = true) -> void:
	super.deactivate(now_ms, notify)
	if not _active:
		return
	_active = false
	_last_update_ms = now_ms
	if _effects != null:
		_effects.destroy_effects()


## `MachineGunModel.update` (`:320-418`), in its order — see the class comment. Returns the HUD value
## `energy / capacity` (`:417`): 1 is a full pool.
func tick(now_ms: int, _delta_ms: int) -> float:
	if _tank == null or not is_instance_valid(_tank) or not _tank.is_inside_tree() or _turret == null:
		return _indicator()
	# `deltaTime` — the previous frame's stamp to this one, on the ticks clock (class comment).
	var frame_ms: int = maxi(now_ms - _last_tick_ms, 0)
	_last_tick_ms = now_ms

	# :322 — `calculateGunParams` every frame.
	var muzzle_world: Vector3 = muzzle_transform(MUZZLE_INDEX).origin
	var origin: Vector3 = barrel_origin(MUZZLE_INDEX)
	var gun: Vector3 = gun_direction()

	# :324-355 — the pool.
	var elapsed_ms: int = now_ms - _last_update_ms
	if _active:
		if _energy >= 0.0:
			_energy -= _discharge_rate * float(elapsed_ms) * MS_TO_S
		if _energy <= 0.0:
			_energy = 0.0
			if not _overheating:
				# :334-337 — `battle;start_heat_effect`, once. The gun goes on firing.
				_overheating = true
				overheat_changed.emit(true)
	else:
		if _overheating:
			# :342-345 — `battle;stop_heat_effect`, once, on the first idle frame.
			_overheating = false
			overheat_changed.emit(false)
		if _energy < _capacity:
			_energy = minf(_energy + _recharge_rate * float(elapsed_ms) * MS_TO_S, _capacity)
	_last_update_ms = now_ms

	# :358 — the fan, the push, the turret, the effects, all on the PREVIOUS frame's state.
	_update_characteristics_and_effects(now_ms, frame_ms, muzzle_world, origin, gun)

	# :359 — the ramp.
	_update_state(frame_ms)

	# :380-384 — the target-change bookkeeping (`changeTargetCommand` without `activeShoot` sends
	# nothing, :295); kept as the seam a remote presentation would hang on.
	var body: Node3D = _hit.victim if _hit != null else null
	if _old_target != body:
		_old_target = body

	# :386-409 — one report per 250 ms while the trigger is held; sent only at full spin (:295-297).
	if _active and now_ms - _last_fire_ms >= DAMAGE_REPORT_PERIOD_MS:
		_report_damage()
		_last_fire_ms = now_ms

	# :411-415 — the fan's clock advances from where it was, never from `now`.
	if now_ms >= _next_check_ms:
		_next_check_ms += _tick_ms

	return _indicator()


## The HUD value without advancing anything: the pool as the last tick left it.
func get_indicator(_now_ms: int) -> float:
	return _indicator()


## Always true: the original has no gate of any kind on the press — a spent pool spins up and fires
## into the overheat (`MachineGunModel.as:331-338`), and `reloadMsec` (vulcan.cfg:28) is read by
## nobody in `MachineGunModel`.
func is_ready(_now_ms: int) -> bool:
	return true


## `reset()` (`MachineGunModel.as:185-195`): the pool full, the clock stamped with the current time,
## the spin at rest, the gyroscope off — and, unlike the original, whatever was still playing is
## dropped with it. The original's `reset` leaves the effects to the death path (`stopEffects`,
## `:166-183`, called by TankModel); with one entry point here a respawn cannot leave a loop running
## over a tank that is no longer firing.
##
## The fan's clock is set one period out, where the original's `reset` does not touch
## `nextTargetCheckTime` at all. DEVIATION, on purpose: that field starts at 0 against `getTimer()`
## (`:61`, `:411-415` advances it by one period per frame), so a gun reset long after the program
## started runs its fan on EVERY frame until the clock has caught up with the uptime — minutes, for a
## tank built or respawned late in a session — at a cost of 171 rays a fan and with nothing to show for
## it: the fan's result only reaches a player at full spin, and [method activate] re-seeds the clock on
## every press (`:224`). Seeded here, a reset gun runs the one fan per period the original settles into.
func reset() -> void:
	super.reset()
	if stats != null:
		_read_stats()
	var was_overheating: bool = _overheating
	_active = false
	_state = 0.0
	_energy = _capacity
	_overheating = false
	_hit = null
	_old_target = null
	_last_update_ms = Time.get_ticks_msec()
	_next_check_ms = _last_update_ms + _tick_ms
	_last_tick_ms = _last_update_ms
	_turret_turn_factor = 1.0
	_gyroscope_power = 0.0
	_release_turret_rate()
	if _effects != null:
		_effects.destroy()
	# A fall respawn resets the weapon with no death message: if the gauge was dry the server is still
	# burning this tank, and only this edge tells it to stop (`stop_heat_effect`, MachineGunModel.as:344).
	if was_overheating:
		overheat_changed.emit(false)


## Death, a turret swap or leaving the battle (`stopEffects`, `MachineGunModel.as:166-171`): the
## trigger is released the way a respawn releases it, and every node the presentation still holds —
## the loops in particular, which nobody else holds — goes with it.
func stop_effects() -> void:
	deactivate(Time.get_ticks_msec(), false)
	_release_turret_rate()
	if _effects != null:
		_effects.destroy()


## The effects live under the field, not under this node, so a weapon freed with its tank must take
## them along — the same rule [HealWeapon] follows ([method HealWeapon._exit_tree]).
func _exit_tree() -> void:
	if _effects != null:
		_effects.destroy()


# --- For the HUD, the battle screen and the check -------------------------------------------------


## True while the trigger is held — `active`.
func is_spinning() -> bool:
	return _active


## The spin, 0 at rest and 1 firing — `_state`.
func spin_state() -> float:
	return _state


## The pool in its own units, from `energyCapacity` down to 0.
func energy() -> float:
	return _energy


## `energyCapacity`.
func energy_capacity() -> float:
	return _capacity


## True between the overheat message and its withdrawal — `flaming`.
func is_overheated() -> bool:
	return _overheating


## Milliseconds between two runs of the fan — `weaponTickMsec` after its `int` parameter: 50.
func tick_period_ms() -> int:
	return _tick_ms


## `spinUpTime`, milliseconds — 1000.7.
func spin_up_ms() -> float:
	return _spin_up_ms


## `spinDownTime`, milliseconds — 1000.7.
func spin_down_ms() -> float:
	return _spin_down_ms


## `recoilForce` in newtons, the per-frame shove on the shooter at full spin.
func recoil_force_n() -> float:
	return _recoil_force_n


## `impactForce` in newtons, the per-frame shove on the victim at full spin.
func impact_force_n() -> float:
	return _impact_force_n


## What the turret's speed and acceleration caps should be multiplied by this frame —
## `coeff + (1 − state) × (1 − coeff)` (`MachineGunModel.as:512`): 1.0 at rest, 0.7 at full spin.
## The local weapon hands it to [method PlayerTank.set_turret_rate_multiplier] every tick (class comment, "Gap").
func turret_turn_factor() -> float:
	return _turret_turn_factor


## `state / GYROSCOPE_POWER_DIVISOR` (`MachineGunModel.as:517`): the share of the hull's yaw the turret should NOT
## follow. [PlayerTank] reads it on every turret step ([method PlayerTank._apply_gyroscope], class comment, "Gap").
func gyroscope_power() -> float:
	return _gyroscope_power


## The last fan's result, or null when it found nothing.
func current_hit() -> WeaponTargetSystem.Hit:
	return _hit


## The presentation this weapon drives.
func effects() -> VulcanEffects:
	return _effects


## How many fans have run since [method reset_counters].
func fan_count() -> int:
	return _fans_run


## How many rays those fans cast in all — 171 per fan for the `.cfg`'s 73 + 97 + the centre (D-8).
func rays_cast_total() -> int:
	return _rays_cast


## How many 250 ms reports named a victim since [method reset_counters].
func damage_report_count() -> int:
	return _damage_reports


## Zeroes the three counters above.
func reset_counters() -> void:
	_fans_run = 0
	_rays_cast = 0
	_damage_reports = 0


## The tank this weapon belongs to — for the presentation, which needs its physics space and its
## velocity and has no other way to them.
func tank_node() -> PlayerTank:
	return _tank


## %TurretRoot — what the muzzle plane, the muzzle light and the turret-mounted voices follow.
func turret_node() -> Node3D:
	return _turret


## The muzzle marker in turret-local metres (`muzzles[0]`).
func muzzle_local() -> Vector3:
	return _tank.get_muzzle_local(MUZZLE_INDEX) if _tank != null else Vector3.ZERO


## Where world-space effects go: the battle's [WeaponField], or — in a dev tool that built a tank with
## no field in the tree — the tank's own parent (hitscan_weapon.gd:179-190).
func effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank


# --- The tick -----------------------------------------------------------------------------------


## `updateCharacteristicsAndEffects` (`MachineGunModel.as:435-481`) for the local tank: the fan when
## its period is due (`:450-464`), the raw push at full spin (`:466-473`), the turret numbers (`:475`)
## and the presentation (`:477-480`). [param frame_ms] is the frame's `deltaTime`.
func _update_characteristics_and_effects(now_ms: int, frame_ms: int, muzzle_world: Vector3,
		origin: Vector3, gun: Vector3) -> void:
	if now_ms >= _next_check_ms:
		if is_local or _active or _state > 0.0:
			# :455 — `targetSystem.getTarget(barrelOrigin, gunDir, xAxis, tank, hitInfo)`.
			_hit = _trace(origin, gun)
			_fans_run += 1
			_rays_cast += WeaponTargetSystem.rays_cast_last_call
		else:
			# A REPLAYED gun at rest: its fan could only feed the target point of the hit effects, which
			# exist at full spin alone, so it is not cast. The original casts none for another player's
			# gun at all — its remote loop is commented out wholesale (`MachineGunModel.as:361-378`) — and
			# a fan per period for every idle vulcan in the battle would be 171 rays each for nothing.
			_hit = null
		if _state >= FULL_SPIN and _hit != null:
			# :456-459 — the presentation learns the point and whether it is a tank.
			_effects.set_target(_hit.point, _hit.victim != null)
			target_hit.emit(_hit.point, _hit.normal, _hit.victim, _hit.distance)
		else:
			# :460-463 — `clearTargetPosition(false)`.
			_effects.clear_target()
	if _state >= FULL_SPIN and is_local:
		# The two pushes bypass [method Weapon.apply_impulse_coeff] (raw newtons per frame, not
		# coefficient points), so they carry their own [member Weapon.is_local] guard: a REPLAYED vulcan
		# (another player's, from `battle.shot.fired`) must never shove the local tank it happens to be
		# aimed at — the server already sends that knockback as `battle.damaged`.
		#
		# :468 — `addRecoilForShooter(gunDir, 1, tank, muzzle, recoilForce)`:
		# `addWorldForceScaled(muzzle, gunDir, −recoilForce)` (:422, :432), raw newtons, this frame.
		_tank.apply_weapon_hit(muzzle_world, -gun * _recoil_force_n)
		if _hit != null and _hit.victim != null:
			# :469-472 — `addImpactToTarget(gunDir, 1, body, hitPos, impactForce)` (:427).
			_hit.victim.apply_weapon_hit(_hit.point, gun * _impact_force_n)
	_update_speed()
	# The presentation is placed from the pose the turret is DRAWN at, not the physics pose the fan,
	# the pushes above use. The fire planes, the disc, the tracer and the lights
	# hang under the WeaponField with interpolation off and are re-placed on every rendered frame, so
	# from the physics pose they stood up to one tick of travel off the drawn barrel — 0.045 m ahead
	# at 8 m/s forward and 0.100 m back INTO the barrel in reverse, measured. The original places them
	# from the turret's interpolated skin every frame (MachineGunShotEffect's `updateValues`; the skin
	# is `interpolatePhysicsState(t)`, Tank.as:1072-1093, updated before the effects play,
	# BattlefieldModel.as:1560-1612) — the same rule [method HealWeapon._drawn_muzzle_frame] follows.
	var drawn: Transform3D = _tank.get_turret_transform_interpolated()
	var local_muzzle: Vector3 = _tank.get_muzzle_local(MUZZLE_INDEX)
	_effects.update(frame_ms, _state, _active, drawn * local_muzzle,
		drawn * Vector3(local_muzzle.x, local_muzzle.y, 0.0), -drawn.basis.z.normalized(),
		_spin_up_ms, _spin_down_ms)


## `updateState` (`MachineGunModel.as:483-507`) for the local tank: `min(1, state + dt × spinUpSpeed)`
## while held, `max(0, state − dt × spinDownSpeed)` otherwise, with the speeds `1 / spinUpTime` and
## `1 / spinDownTime` per millisecond (`:129-130`).
func _update_state(frame_ms: int) -> void:
	if _active:
		_state = minf(FULL_SPIN, _state + float(frame_ms) / _spin_up_ms)
	else:
		_state = maxf(0.0, _state - float(frame_ms) / _spin_down_ms)


## `updateSpeed` (`MachineGunModel.as:509-519`): the two numbers the turret takes — the cap factor, which goes to
## the local tank ([method _apply_turret_rate]), and the gyroscope power, which the tank reads from
## [method gyroscope_power] (class comment, "Gap"). Run every tick, so the factor follows the barrel up with the spin
## and down over `spinDownTime` after the release, and the tank gets the neutral 1.0 once, on the tick the barrel comes
## to rest. A gun at rest writes nothing: the original writes every frame because the weapon is the only owner of the
## cap there, but a multiplier somebody else holds on a tank this weapon is not slowing is theirs.
func _update_speed() -> void:
	_turret_turn_factor = _turn_deceleration_coeff + (1.0 - _state) * (1.0 - _turn_deceleration_coeff)
	_gyroscope_power = _state / GYROSCOPE_POWER_DIVISOR
	if _state > 0.0:
		_turret_rate_held = true
		_apply_turret_rate(_turret_turn_factor)
	else:
		_release_turret_rate()


## Hands the tank its turret speed back at the neutral 1.0 — once, and only if this weapon was slowing it. Called when
## the barrel comes to rest and when the weapon is reset or stopped.
func _release_turret_rate() -> void:
	if _turret_rate_held:
		_turret_rate_held = false
		_apply_turret_rate(1.0)


## `tank.setMaxTurretTurnSpeed(max × factor)` and `tank.setTurnAcceleration(max × factor)` (`MachineGunModel.as:515-516`)
## on the LOCAL tank: [PlayerTank] multiplies both of its turret caps by the one number
## [method PlayerTank.set_turret_rate_multiplier] holds, and this weapon and [ShaftWeapon] are the only writers. A
## replayed gun never touches the remote tank it hangs on (that turret follows the pose stream). A dead tank gets
## the neutral 1.0: PlayerTank clears the multiplier at a death, and the barrel's spin-down, which goes on ticking
## over the corpse, must not write the slow-down back.
func _apply_turret_rate(factor: float) -> void:
	if not is_local or _tank == null or not is_instance_valid(_tank):
		return
	_tank.set_turret_rate_multiplier(factor if _tank.is_alive() else 1.0)


## `changeTargetCommand(turret, true)` (`MachineGunModel.as:271-298`, called from `:402`): the
## `battle;fire` message goes out only while `state >= 1` (`:295`), naming the tank the last fan hit
## or nobody. A report that names nobody does nothing on the server; here it is nothing at all.
##
## The fan's own hit goes out first, as [signal Weapon.target_hit]: that signal is emitted only on the frames the
## fan ran (every 50 ms), and a 250 ms report that lands on another frame reached the battle screen with no
## distance of its own, which it then measured from the barrel origin of the PRESS (battle.gd
## `_on_weapon_damage_dealt` against `_shot_origin`) — a stale number for a tank that has moved since, and the one
## the server's 35-100 m damage falloff reads. [member WeaponTargetSystem.Hit.distance] is from the fan's own barrel.
func _report_damage() -> void:
	if _state < FULL_SPIN:
		return
	if _hit == null or _hit.victim == null:
		return
	_damage_reports += 1
	target_hit.emit(_hit.point, _hit.normal, _hit.victim, _hit.distance)
	damage_dealt.emit(_hit.victim, stats.roll_damage(), _hit.point)


## The auto-aim fan of [WeaponTargetSystem] — `CommonTargetSystem.getTarget` — fed with this
## modification's own cone: 73 up over 0.157080 rad, 97 down over 0.209440 rad, 1000 m
## (`maxTargetingDistance = 100000`, `MachineGunModel.as:119`). Null when nothing was hit (D-10). Scored
## from the shooter's side ([method Weapon.aim_team]): the local gun's evaluator is its own tank's
## (`MachineGunModel.as:206`) and a remote gun's is built from THAT shooter's data (`:259`).
func _trace(origin: Vector3, direction: Vector3) -> WeaponTargetSystem.Hit:
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	var exclude: Array[RID] = [_tank.get_rid()]
	return WeaponTargetSystem.fan(space, origin, direction, elevation_axis(), stats.max_range_m,
		stats.aim_angle_up, stats.aim_rays_up, stats.aim_angle_down, stats.aim_rays_down,
		stats.full_damage_radius_m, HIT_COLLISION_MASK, exclude, aim_team())


## The 0..1 the bar draws: `currentEnergy / energyCapacity` (`MachineGunModel.as:417`), clamped.
func _indicator() -> float:
	if _capacity <= 0.0:
		return 1.0
	return clampf(_energy / _capacity, 0.0, 1.0)


# --- The `.cfg` block -----------------------------------------------------------------------------


## The per-family block into typed fields, with the two coercions the original's `initObject`
## signature performs (`MachineGunModel.as:124`): the three pool numbers and the period through
## `int`, the two ramp times as `Number`s.
func _read_stats() -> void:
	_capacity = float(int(_extra(KEY_ENERGY_CAPACITY)))
	_discharge_rate = float(int(_extra(KEY_ENERGY_DISCHARGE_SPEED)))
	_recharge_rate = float(int(_extra(KEY_ENERGY_RECHARGE_SPEED)))
	_spin_up_ms = clampf(_extra(KEY_SPIN_UP_TIME), 1000.0, 2000.0)
	_spin_down_ms = _extra(KEY_SPIN_DOWN_TIME)
	_tick_ms = int(_extra(KEY_WEAPON_TICK_MS))
	_turn_deceleration_coeff = _extra(KEY_TURN_DECELERATION_COEFF)
	_recoil_force_n = _extra(KEY_RECOIL_FORCE)
	_impact_force_n = _extra(KEY_IMPACT_FORCE)
	if _spin_up_ms < MIN_PERIOD_MS or _spin_down_ms < MIN_PERIOD_MS or _tick_ms < int(MIN_PERIOD_MS):
		push_warning("SpinupWeapon: %s m%d has a spin or tick time under %.0f ms (%s %.1f, %s %.1f, %s %d); floored." % [
			stats.turret_id, stats.modification, MIN_PERIOD_MS, KEY_SPIN_UP_TIME, _spin_up_ms,
			KEY_SPIN_DOWN_TIME, _spin_down_ms, KEY_WEAPON_TICK_MS, _tick_ms])
		_spin_up_ms = maxf(_spin_up_ms, MIN_PERIOD_MS)
		_spin_down_ms = maxf(_spin_down_ms, MIN_PERIOD_MS)
		_tick_ms = maxi(_tick_ms, int(MIN_PERIOD_MS))
	if _capacity <= 0.0:
		push_warning("SpinupWeapon: %s m%d has no usable \"%s\"; the HUD reads full." % [
			stats.turret_id, stats.modification, KEY_ENERGY_CAPACITY])


## One `.cfg` number out of [member WeaponStats.extras], 0 for a key the row lacks — [WeaponCatalog]
## has already said so once.
func _extra(key: String) -> float:
	return float(stats.extras.get(key, 0.0))
