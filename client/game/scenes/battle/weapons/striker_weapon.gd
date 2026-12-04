class_name StrikerWeapon
extends Weapon
## The striker (docs/STRIKER_SPEC.md; classic Tanki Online, M0-M3, the 2017 profile): four barrels, two ways to fire.
##
##   TAP    a press shorter than `tapMaxMs` that is released fires ONE unguided rocket on the release, along the gun axis
##          after the vertical aim assistance (+9° up, −12° down: [member WeaponStats.aim_angle_up] / `_down`). It never homes.
##   HOLD   a longer press switches the laser on. While it holds an eligible enemy the acquisition runs for the
##          modification's acquisition time; when it completes, FOUR separate guided rockets leave 250 ms apart, one per
##          barrel in turn. They are not one projectile with four times the damage: each is its own [StrikerRocket] with its
##          own id, its own flight, its own explosion and its own report.
##
## The state machine ([enum State]) — the seven the brief names, one writer ([method _set_state]):
##   READY          nothing pressed, the reload clock has run.
##   PRESS_PENDING  the press went down and may still be a tap.
##   ACQUIRING      the laser is on. With a target the progress runs; with none the laser searches.
##   RECOVERY_GRACE the laser lost its target; for `lockRecoveryGraceMs` (1 s reported) taking the SAME tank up again keeps the
##                  attempt. Progress FREEZES during the grace (the brief calls this unresolved; freezing is the choice).
##   SALVO          the four rockets are leaving on their 250 ms schedule.
##   RELOADING      the reload clock (stamped at the salvo's FIRST rocket, or at the tap) has not run out.
##   DISABLED       derived, not stored: the tank is dead, a phantom, or has no weapon to use ([method state] answers it).
##
## The policies the sources do not settle are each ONE named place here (docs/STRIKER_SPEC.md section 5 lists them):
##   TRIGGER_POLICY   [constant TRIGGER_POLICY] — whether the salvo leaves when the acquisition COMPLETES while the key is
##                    held (the contemporary hands-on reports; this build's choice, labelled PROVISIONAL) or when the key is
##                    RELEASED after a completed lock (the release announcement's wording).
##   P-RELEASE        a release after the tap window and before the lock completes cancels the attempt: no rocket, no reload.
##                    A hold never turns into a tap, and a salvo is never followed by an extra single rocket.
##   P-REHOLD         a key that has been down for a tap window when the reload ends begins a new acquisition (it is a hold, not
##                    a new tap); one that went down less than a tap window before the reload ended is still a possible tap
##                    and is judged by its own release.
##   P-SWITCH         a different enemy under the laser during the grace takes over from zero, with the target-lost cue; a
##                    lock's progress never moves to another tank.
##   P-SALVO-GONE     a target that dies or leaves during a salvo: the rockets still to leave launch along the gun axis
##                    unguided, and the ones in the air fly on straight (no retargeting, ever).
##   P-DEATH          the shooter's death, a respawn and a turret swap drop the lock, the unlaunched rockets and the rockets
##                    in the air — the server forgets them with the life too (CombatStriker.ResetStriker). A lost trigger (a
##                    dialog took the controls) only cancels an attempt: a salvo that has begun is carried out.
##
## Two tests that are NOT the same, on purpose: the LASER sees along the central line from the turret's `laser` marker to the
## target's centre ([method _target_visible], against the map); each ROCKET's barrel is tested from its own barrel origin to its
## own muzzle ([method StrikerRocket._test_barrel]). The laser can see a tank that an offset barrel cannot shoot past.
##
## Local weapon vs copy ([member Weapon.is_local]): the local one decides, reports and pushes; a copy on a [RemoteTank]
## replays the launch ([method replay_shot_ex]) and the laser ([method replay_lock]) and draws everything the same, and does
## nothing else — it never reports and never pushes anybody.

## The target changed: [param target] is the tank the laser holds, or null when it let go. [BattleScreen] sends it as
## `battle.lock`. Local weapon only; debounced ([constant LOCK_LOSS_NOTIFY_MS]) so a flickering sight does not flood the wire.
signal lock_changed(target: PlayerTank)
## One rocket exploded (local weapon only). [param hits] is the explosion's victims in the order the wire wants them: the tank
## the rocket struck first (when it struck one), then the splash victims — each `{victim: PlayerTank, point: Vector3,
## distance: float}`. [param ended_on_map] is true when it met the map and [param point] is where. [BattleScreen] turns it
## into one `battle.hit` carrying the rocket's id.
signal rocket_exploded(rocket_id: int, hits: Array, ended_on_map: bool, point: Vector3)
## The state machine moved ([param new_state] is a [enum State] value).
signal state_changed(new_state: int)

enum State { READY, PRESS_PENDING, ACQUIRING, RECOVERY_GRACE, SALVO, RELOADING, DISABLED }

enum TriggerPolicy {
	COMPLETION_WHILE_HELD,  ## the salvo leaves the moment the acquisition completes, key still down
	RELEASE_AFTER_LOCK,     ## the lock completes and holds; the salvo leaves when the key comes up
}

## PROVISIONAL (brief "trigger_conflict"): the release announcement says "release after lock", the hands-on guides say the
## salvo fires on completion. The 2017 recreation prefers completion-while-held, and says so; changing this one constant
## switches the whole input rule (the server does not care: it sees a lock and then a salvo either way).
const TRIGGER_POLICY: TriggerPolicy = TriggerPolicy.COMPLETION_WHILE_HELD

## How far off the gun axis a target may drift horizontally and stay locked, degrees (PROVISIONAL: the laser sight is the
## central line; holding a moving tank in it takes no dead aim). A new lock needs the tank on one of the aim fan's rays.
const HOLD_YAW_LIMIT_DEG: float = 7.0
## The vertical band a held target may drift in beyond the assist angles, degrees.
const HOLD_PITCH_SLACK_DEG: float = 2.0
## A target invisible this long is announced as lost to the server (and the grace is already running on this client). The
## server counts the unseen stretch as held, which only makes it more lenient than the client.
const LOCK_LOSS_NOTIFY_MS: int = 120
## Rockets kept in the air per weapon at most (a memory bound: two salvos and a tap).
const MAX_ROCKETS_IN_FLIGHT: int = 12
## How many launches the telemetry keeps.
const LAUNCH_LOG_LIMIT: int = 64
## The beam's thickness, metres.
const LASER_WIDTH_M: float = 0.035
## The beam's colour per side (PROVISIONAL: "do not assume every team uses an identical laser colour"; the inspected frame
## shows pale cyan/green): red team a warm pink, blue team a pale cyan, the rest the pale cyan-green of the footage.
const LASER_COLOUR_NEUTRAL: Color = Color(0.45, 1.0, 0.78, 0.9)
const LASER_COLOUR_RED: Color = Color(1.0, 0.42, 0.5, 0.9)
const LASER_COLOUR_BLUE: Color = Color(0.4, 0.8, 1.0, 0.9)
const LASER_VIEW_OFFSET_M: float = 0.0
## The target rectangle and ring, screen pixels and colours (the inspected frame: a red rectangle, a green ring).
const RECTANGLE_COLOUR: Color = Color(1.0, 0.18, 0.12, 0.95)
const RING_COLOUR: Color = Color(0.25, 1.0, 0.35, 0.95)
const RING_GRACE_COLOUR: Color = Color(1.0, 0.7, 0.2, 0.95)
const RING_RADIUS_PX: float = 30.0
const RING_WIDTH_PX: float = 4.0
const RECTANGLE_PAD_PX: float = 6.0
## Volumes (PROVISIONAL, calibration work against period footage).
const LAUNCH_VOLUME: float = 0.9
const AIMING_VOLUME: float = 0.6
const CUE_VOLUME: float = 0.9

# --- The numbers of THIS modification (WeaponStats.extras; generated by server/tools/striker) --------------------------

var _acquisition_ms: int = 3000
var _grace_ms: int = 1000
var _salvo_rockets: int = 4
var _salvo_interval_ms: int = 250
## The reload after a lock-on salvo, ms, whatever the modification (the `salvoReloadMs` extra, a policy of the profile:
## docs/STRIKER_SPEC.md P-SALVO-RELOAD; the row's own reload when that is longer). 0 = the same as after a single shot.
var _salvo_reload_ms: int = 0
var _tap_max_ms: int = 200
var _initial_speed_mps: float = 20.0
var _max_speed_mps: float = 55.0
var _accel_seconds: float = 3.0
var _turn_rate_rad: float = deg_to_rad(45.0)
var _reach_m: float = 100.0
var _max_flight_seconds: float = 4.0
var _rocket_radius_m: float = 0.25
var _splash_full_m: float = 1.0
var _splash_radius_m: float = 10.0
var _splash_min_percent: float = 10.0
var _splash_average_m: float = -1.0
var _splash_average_percent: float = -1.0
var _splash_impact_coeff: float = 0.0
var _splash_query: PhysicsShapeQueryParameters3D = null

# --- The machine ----------------------------------------------------------------------------------------------------

var _state: State = State.READY
var _press_ms: int = 0
var _last_tick_ms: int = 0
## The tank the laser is on while ACQUIRING / RECOVERY_GRACE; null while it only searches.
var _target: PlayerTank = null
var _progress_ms: float = 0.0
var _grace_since_ms: int = 0
## When the target went out of sight, or 0 while it is in sight (for the loss debounce).
var _unseen_since_ms: int = 0
## The target the server was last told (null = told "none" or never told).
var _announced: PlayerTank = null
## RELEASE_AFTER_LOCK: the lock is complete and waits for the key to come up.
var _lock_complete: bool = false
var _salvo_target: PlayerTank = null
var _salvo_fired: int = 0
var _next_launch_ms: int = 0
var _next_muzzle: int = 0
var _rocket_serial: int = 0
## The wire fields of the rocket whose [signal Weapon.shot_fired] is being emitted: `rocket_id`, `target` (a tank or null),
## `salvo_index` (−1 for a tap).
var _extras: Dictionary = {}
## False while a salvo's later rockets are emitted: the HUD's reload cycle starts once per cycle, with the first rocket.
var _starts_cycle: bool = true
## True when the cycle that is running (or ran last) began with a lock-on salvo: its reload is the longer one.
var _last_cycle_salvo: bool = false
var _rockets: Array[StrikerRocket] = []
var launch_log: Array[Dictionary] = []

# --- Presentation -----------------------------------------------------------------------------------------------------

var _smoke: StrikerSmoke = null
## The laser's sight line and the fan's exclusion list, kept: they do not change from one frame to the next.
var _sight_query: PhysicsRayQueryParameters3D = null
var _exclude_self: Array[RID] = []
var _beam: MeshInstance3D = null
var _beam_material: StandardMaterial3D = null
var _laser_end: Vector3 = Vector3.ZERO
var _layer: CanvasLayer = null
var _reticle: Reticle = null
var _aim_voice: AudioStreamPlayer3D = null
## A copy's laser target (from `battle.lock.changed`).
var _replay_target: PlayerTank = null


# --- Construction ---------------------------------------------------------------------------------------------------


func _on_setup() -> void:
	var extras: Dictionary = stats.extras
	_acquisition_ms = int(extras.get("acquisitionMs", _acquisition_ms))
	_grace_ms = int(extras.get("lockGraceMs", _grace_ms))
	_salvo_rockets = maxi(int(extras.get("salvoRockets", _salvo_rockets)), 1)
	_salvo_interval_ms = maxi(int(extras.get("salvoIntervalMs", _salvo_interval_ms)), 1)
	_salvo_reload_ms = maxi(int(extras.get("salvoReloadMs", _salvo_reload_ms)), 0)
	_tap_max_ms = maxi(int(extras.get("tapMaxMs", _tap_max_ms)), 1)
	_initial_speed_mps = float(extras.get("rocketInitialSpeedMps", _initial_speed_mps))
	_max_speed_mps = maxf(float(extras.get("rocketMaxSpeedMps", _max_speed_mps)), _initial_speed_mps)
	_accel_seconds = float(extras.get("accelerationPhaseSeconds", _accel_seconds))
	_turn_rate_rad = deg_to_rad(float(extras.get("homingTurnLimitDegPerSecond", 45.0)))
	_reach_m = float(extras.get("lockRangeM", _reach_m))
	_max_flight_seconds = float(extras.get("maxFlightSeconds", _max_flight_seconds))
	_rocket_radius_m = float(extras.get("rocketRadiusM", _rocket_radius_m))
	_splash_full_m = float(extras.get("radiusOfMaxSplashDamage", _splash_full_m))
	_splash_radius_m = float(extras.get("splashDamageRadius", _splash_radius_m))
	_splash_min_percent = float(extras.get("minSplashDamagePercent", _splash_min_percent))
	_splash_average_m = float(extras.get("radiusOfAvgSplashDamage", _splash_average_m))
	_splash_average_percent = float(extras.get("avgSplashDamagePercent", _splash_average_percent))
	_splash_impact_coeff = float(extras.get("impactForce", _splash_impact_coeff))
	_splash_query = SplashWeapon.sphere_query(_splash_radius_m)
	_set_state(State.READY)


# --- Read by BattleScreen, the bots and the checks --------------------------------------------------------------------


## The machine's state, DISABLED included (derived from the tank).
func state() -> State:
	if _tank == null or not is_instance_valid(_tank) or not _tank.is_alive() or _tank.is_spawn_protected():
		return State.DISABLED
	return _state


static func state_name(value: int) -> String:
	return State.keys()[clampi(value, 0, State.size() - 1)]


## 0..1 of the acquisition of the current target.
func acquisition_progress() -> float:
	if _acquisition_ms <= 0:
		return 0.0
	return clampf(_progress_ms / float(_acquisition_ms), 0.0, 1.0)


## The tank the laser holds now, or null.
func locked_target() -> PlayerTank:
	return _target if _target != null and is_instance_valid(_target) else null


## The wire fields of the shot being emitted by [signal Weapon.shot_fired]: `rocket_id` (> 0), `target` (a tank or null)
## and `salvo_index` (0..3, or −1 for a tap). Valid inside the signal handler.
func rocket_extras() -> Dictionary:
	return _extras


## True when the signal being emitted starts the HUD's reload cycle: the tap and a salvo's first rocket, not rockets 2-4.
func shot_starts_reload_cycle() -> bool:
	return _starts_cycle


## The HUD's wait for the cycle that just began: the row's reload after a tap, [member _salvo_reload_ms] after a lock-on
## salvo — the same wait the reload clock ([method _stamp_cycle_reload]) runs, so the bar walks 0 -> 1 over the gate.
func reload_seconds_for_hud() -> float:
	return float(cycle_reload_ms(_last_cycle_salvo)) / 1000.0


## The reload bar of the cycle that ran last: 0 -> 1 over ITS reload (the longer one after a salvo), not the row's base reload.
func get_indicator(now_ms: int) -> float:
	var reload_ms: int = cycle_reload_ms(_last_cycle_salvo)
	if now_ms >= _next_ready_ms or reload_ms <= 0:
		return 1.0
	return clampf(1.0 + float(now_ms - _next_ready_ms) / float(reload_ms), 0.0, 1.0)


## The reload of the cycle that starts now, in ms: longer after a lock-on salvo than after a single shot.
func cycle_reload_ms(salvo: bool) -> int:
	return maxi(_reload_ms(), _salvo_reload_ms) if salvo else _reload_ms()


func _stamp_cycle_reload(now_ms: int, salvo: bool) -> void:
	_last_cycle_salvo = salvo
	_next_ready_ms = now_ms + cycle_reload_ms(salvo)


func rockets_in_flight() -> int:
	_prune_rockets()
	return _rockets.size()


func in_flight_rockets() -> Array[StrikerRocket]:
	_prune_rockets()
	return _rockets.duplicate()


## The numbers a check compares against the profile.
func acquisition_ms() -> int:
	return _acquisition_ms


func grace_ms() -> int:
	return _grace_ms


func salvo_interval_ms() -> int:
	return _salvo_interval_ms


func salvo_rockets() -> int:
	return _salvo_rockets


func reach_m() -> float:
	return _reach_m


func tap_max_ms() -> int:
	return _tap_max_ms


func splash_radius_m() -> float:
	return _splash_radius_m


func smoke_field() -> StrikerSmoke:
	return _smoke if _smoke != null and is_instance_valid(_smoke) else null


# --- The trigger ------------------------------------------------------------------------------------------------------


func activate(now_ms: int) -> void:
	if _trigger_pressed:
		return  # key repeat: one press is one press
	_trigger_pressed = true
	if not is_local or state() == State.DISABLED:
		return
	# The press edge is stamped whatever the state: a key that goes down during the reload is judged, when the reload ends, by
	# how long it has been down.
	_press_ms = now_ms
	# An input read before the weapon's tick of the frame in which the reload expires finds RELOADING with the clock already run
	# out: that press is a fresh one (it may still be a tap), not a held key.
	if now_ms >= _next_ready_ms and (_state == State.READY or _state == State.RELOADING):
		_set_state(State.PRESS_PENDING)


func deactivate(now_ms: int, notify: bool = true) -> void:
	var was_pressed: bool = _trigger_pressed
	_trigger_pressed = false
	if not was_pressed or not is_local:
		return
	match _state:
		State.PRESS_PENDING:
			# A release inside the tap window is the tap; only the PLAYER's release fires it (notify), never a respawn's.
			if notify and state() != State.DISABLED and now_ms - _press_ms < _tap_max_ms:
				_fire_tap(now_ms)
			else:
				_set_state(State.READY)
		State.ACQUIRING, State.RECOVERY_GRACE:
			if notify and TRIGGER_POLICY == TriggerPolicy.RELEASE_AFTER_LOCK and _lock_complete and _target != null:
				_begin_salvo(now_ms)
			else:
				_cancel_acquisition()
		_:
			pass  # a salvo that has begun is carried out; the reload runs on


## A top-bar dialog took the controls with the key down: a cancel, not a shot (the base releases "as the player's own",
## which would fire a short press as a tap behind a dialog).
func on_controls_lost(now_ms: int) -> void:
	deactivate(now_ms, false)


## One tap on a dev tool's or the HUD's order ([method PlayerTank.fire]): the unguided rocket now, when ready.
func try_fire(now_ms: int) -> bool:
	if state() == State.DISABLED or _state != State.READY or now_ms < _next_ready_ms:
		return false
	_fire_tap(now_ms)
	return true


func reset() -> void:
	super.reset()
	_cancel_all()
	_next_muzzle = 0  # a new life leaves the first barrel first


func stop_effects() -> void:
	_cancel_all()


# --- The frame --------------------------------------------------------------------------------------------------------


func tick(now_ms: int, delta_ms: int) -> float:
	_forget_freed_targets()
	var disabled: bool = state() == State.DISABLED
	if is_local:
		if disabled and _state != State.READY:
			_cancel_all()
		else:
			match _state:
				State.PRESS_PENDING:
					if _trigger_pressed and now_ms - _press_ms >= _tap_max_ms:
						_begin_acquiring(now_ms)
				State.ACQUIRING:
					_tick_acquiring(now_ms)
				State.RECOVERY_GRACE:
					_tick_grace(now_ms)
				State.SALVO:
					_tick_salvo(now_ms)
				State.RELOADING:
					if now_ms >= _next_ready_ms:
						if _trigger_pressed and not disabled:
							if now_ms - _press_ms >= _tap_max_ms:
								_begin_acquiring(now_ms)  # P-REHOLD: the key has been down for a tap window
							else:
								_set_state(State.PRESS_PENDING)  # went down just before the reload ended: still a tap
						else:
							_set_state(State.READY)
	_update_presentation(now_ms)
	_last_tick_ms = now_ms
	return get_indicator(now_ms)


func _tick_acquiring(now_ms: int) -> void:
	var step_ms: float = float(maxi(now_ms - _last_tick_ms, 0))
	var origin: Vector3 = _laser_origin()
	if _target == null:
		var scan: Dictionary = _scan(origin)
		_laser_end = scan["end"]
		var candidate: PlayerTank = scan["candidate"]
		if candidate != null:
			_acquire(candidate, now_ms)
		return
	var holds: bool = _holds_target(_target, origin)
	if holds:
		_unseen_since_ms = 0
		if _lock_complete:
			return
		_progress_ms = minf(_progress_ms + step_ms, float(_acquisition_ms))
		if _progress_ms >= float(_acquisition_ms):
			_on_acquired(now_ms)
		return
	_enter_grace(now_ms)


func _tick_grace(now_ms: int) -> void:
	var origin: Vector3 = _laser_origin()
	var scan: Dictionary = _scan(origin)
	_laser_end = scan["end"]
	if _target != null and (_target_visible(_target, origin) or (scan["victim"] == _target and _eligible(_target))):
		# The same tank again inside the grace: the attempt goes on from where it froze.
		_unseen_since_ms = 0
		_set_state(State.ACQUIRING)
		if _announced != _target:
			_announce(_target)
		_start_aiming_sound()
		return
	var other: PlayerTank = scan["candidate"]
	if other != null and other != _target:
		# P-SWITCH: another enemy took the laser; the old attempt is over and the new one starts from zero.
		_play_cue("target_lost")
		_acquire(other, now_ms)
		_set_state(State.ACQUIRING)
		return
	_announce_loss_if_due(now_ms)
	if now_ms - _grace_since_ms >= _grace_ms:
		_expire_grace()


func _tick_salvo(now_ms: int) -> void:
	if _salvo_fired < _salvo_rockets and now_ms >= _next_launch_ms:
		_fire_salvo_rocket(now_ms)
		_salvo_fired += 1
		# Anchored on the schedule, never "now + interval": the cadence does not drift with the frame rate. A hitch of more
		# than one interval re-anchors instead of bursting two rockets into one frame (the server's gate allows one early).
		var late: int = now_ms - _next_launch_ms
		_next_launch_ms = (now_ms if late > _salvo_interval_ms else _next_launch_ms) + _salvo_interval_ms
	if _salvo_fired >= _salvo_rockets:
		_salvo_target = null
		_set_state(State.RELOADING if now_ms < _next_ready_ms else State.READY)


# --- Acquisition ------------------------------------------------------------------------------------------------------


## A tank node can be freed under the weapon (its player left, its model was rebuilt): the reference is dropped the frame it
## happens, before any typed parameter, typed local or cast could be handed a freed instance. The state machine goes on as if
## the laser had simply lost that tank.
func _forget_freed_targets() -> void:
	# Only is_instance_valid() tells a freed instance from a live one here: a freed object is neither a valid tank nor a reliable
	# "not null", so each reference is asked and, when it is no tank, simply set to null.
	if not is_instance_valid(_target):
		if _progress_ms > 0.0 or _lock_complete or _aim_voice != null:
			# It was a held tank that vanished: the attempt on it is over (one the laser let go of has reset these already).
			_progress_ms = 0.0
			_lock_complete = false
			_unseen_since_ms = 0
			_stop_aiming_sound()
		_target = null
	if not is_instance_valid(_salvo_target):
		_salvo_target = null
	if not is_instance_valid(_announced):
		_announced = null
	if not is_instance_valid(_replay_target):
		_replay_target = null


func _begin_acquiring(now_ms: int) -> void:
	_target = null
	_progress_ms = 0.0
	_lock_complete = false
	_unseen_since_ms = 0
	_last_tick_ms = now_ms
	_laser_end = _laser_origin() + gun_direction() * _reach_m
	_set_state(State.ACQUIRING)


func _acquire(candidate: PlayerTank, now_ms: int) -> void:
	_target = candidate
	_progress_ms = 0.0
	_lock_complete = false
	_unseen_since_ms = 0
	_announce(candidate)
	_start_aiming_sound()


func _enter_grace(now_ms: int) -> void:
	_grace_since_ms = now_ms
	_unseen_since_ms = now_ms
	_stop_aiming_sound()
	_set_state(State.RECOVERY_GRACE)


func _expire_grace() -> void:
	_play_cue("target_lost")
	_target = null
	_progress_ms = 0.0
	_lock_complete = false
	_unseen_since_ms = 0
	_announce(null)
	_set_state(State.ACQUIRING)


## The progress reached the acquisition time: the completion cue, and — under the trigger policy — the salvo.
func _on_acquired(now_ms: int) -> void:
	_stop_aiming_sound()
	_play_cue("acquisition_complete")
	_lock_complete = true
	if TRIGGER_POLICY == TriggerPolicy.COMPLETION_WHILE_HELD:
		_begin_salvo(now_ms)


## An attempt that ends without a shot: a release before the lock, a death, a lost trigger.
func _cancel_acquisition() -> void:
	_stop_aiming_sound()
	var had_target: bool = _target != null
	_target = null
	_progress_ms = 0.0
	_lock_complete = false
	_unseen_since_ms = 0
	if had_target or _announced != null:
		_announce(null)
	_set_state(State.READY)


func _begin_salvo(now_ms: int) -> void:
	_salvo_target = _target
	_salvo_fired = 0
	_next_launch_ms = now_ms
	# The server consumes the lock with the salvo's first rocket: from here no loss is ever announced.
	_announced = null
	_target = null
	_progress_ms = 0.0
	_lock_complete = false
	_unseen_since_ms = 0
	_stop_aiming_sound()
	_set_state(State.SALVO)
	# The first rocket leaves in this very call, so the reload clock and the HUD cycle start with it.
	_tick_salvo(now_ms)


## Everything of the attempt, the salvo and the air: death, respawn, turret swap, a lost trigger.
func _cancel_all() -> void:
	_trigger_pressed = false
	var had_lock: bool = _announced != null
	_stop_aiming_sound()
	_target = null
	_salvo_target = null
	_progress_ms = 0.0
	_lock_complete = false
	_salvo_fired = 0
	_unseen_since_ms = 0
	_replay_target = null
	_announced = null
	if had_lock and is_local:
		lock_changed.emit(null)
	for rocket: StrikerRocket in _rockets:
		if is_instance_valid(rocket):
			rocket.stop()
	_rockets.clear()
	if _smoke != null and is_instance_valid(_smoke):
		_smoke.clear()
	_hide_presentation()
	_set_state(State.READY)


func _set_state(value: State) -> void:
	if _state == value:
		return
	_state = value
	state_changed.emit(int(value))


# --- Sight ------------------------------------------------------------------------------------------------------------


## Where the laser leaves the turret: the `laser` marker's world position (the first muzzle on a model that names none).
func _laser_origin() -> Vector3:
	var local: Vector3 = _tank.get_laser_local() if _tank.has_laser_marker() else _tank.get_muzzle_local(0)
	return _turret.global_transform * local


## One look along the laser: the best enemy on the vertical aim fan from the laser origin (the legacy fan with the reported
## +9° / −12° band) and where the beam ends — on the first thing the winning ray met, the map clipping it. `candidate` is the
## eligible enemy the fan picked, `victim` whatever tank its winning ray landed on (eligible or not).
func _scan(origin: Vector3) -> Dictionary:
	var result: Dictionary = {"candidate": null, "victim": null, "end": origin + gun_direction() * _reach_m}
	if _tank == null or not _tank.is_inside_tree():
		return result
	if _exclude_self.is_empty():
		_exclude_self = [_tank.get_rid()]
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	var hit: WeaponTargetSystem.Hit = WeaponTargetSystem.fan(space, origin, gun_direction(), elevation_axis(),
		minf(_reach_m, WeaponTargetSystem.PHYSICS_RAY_CAP_M), stats.aim_angle_up, stats.aim_rays_up, stats.aim_angle_down,
		stats.aim_rays_down, _reach_m, HIT_COLLISION_MASK, _exclude_self, aim_team())
	if hit == null:
		return result
	result["end"] = hit.point
	result["victim"] = hit.victim
	if hit.victim != null and _eligible(hit.victim):
		result["candidate"] = hit.victim
	return result


## Whether the laser still holds [param victim]: its centre is inside the hold cone with nothing of the map between, or — a
## broadside tank close by has its centre far off the sight line while its hull still crosses it — the aim fan's winning ray
## lands on it. What takes a target is the fan's ray; what keeps it must not be stricter, or the lock would flap (lost, grace,
## taken again) at close range. The fan is only cast when the cheap test has failed.
func _holds_target(victim: PlayerTank, origin: Vector3) -> bool:
	if _target_visible(victim, origin):
		return true
	var scan: Dictionary = _scan(origin)
	_laser_end = scan["end"]
	return scan["victim"] == victim and _eligible(victim)


## May the laser hold [param victim]: a living, unprotected tank on another team that is not this weapon's own.
func _eligible(victim: PlayerTank) -> bool:
	if victim == null or not is_instance_valid(victim) or victim == _tank or not victim.is_inside_tree():
		return false
	if not victim.is_alive() or victim.is_spawn_protected():
		return false
	var team: String = aim_team()
	if team != "" and victim.has_meta(&"team") and String(victim.get_meta(&"team")) == team:
		return false
	return true


## The laser's visibility test, from the `laser` marker to the target's centre: in reach, inside the hold cone, and nothing of
## the map between. (The barrel's own obstruction is the rocket's test, not this one.)
func _target_visible(victim: PlayerTank, origin: Vector3) -> bool:
	if not _eligible(victim):
		return false
	var centre: Vector3 = SplashWeapon.centre_of(victim)
	var to_target: Vector3 = centre - origin
	var distance: float = to_target.length()
	if distance > _reach_m:
		return false
	if distance > 0.001:
		var local: Vector3 = _turret.global_basis.inverse() * (to_target / distance)
		var yaw: float = atan2(local.x, -local.z)
		var pitch: float = atan2(local.y, Vector2(local.x, local.z).length())
		if absf(yaw) > deg_to_rad(HOLD_YAW_LIMIT_DEG):
			return false
		var slack: float = deg_to_rad(HOLD_PITCH_SLACK_DEG)
		if pitch > stats.aim_angle_up + slack or pitch < -(stats.aim_angle_down + slack):
			return false
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	if space == null:
		return true
	if _sight_query == null:
		_sight_query = PhysicsRayQueryParameters3D.new()
		_sight_query.collision_mask = STATIC_GROUP_MASK
		_sight_query.hit_back_faces = true
	_sight_query.from = origin
	_sight_query.to = centre
	return space.intersect_ray(_sight_query).is_empty()


# --- Wire -------------------------------------------------------------------------------------------------------------


## Tells the server (through [signal lock_changed]) which tank the laser holds, once per change.
func _announce(target: PlayerTank) -> void:
	if target == _announced:
		return
	_announced = target
	if is_local:
		lock_changed.emit(target)


## A target that has been out of sight for [constant LOCK_LOSS_NOTIFY_MS] is announced as lost (the client's own grace has
## been running since the first unseen frame).
func _announce_loss_if_due(now_ms: int) -> void:
	if _announced != null and _unseen_since_ms > 0 and now_ms - _unseen_since_ms >= LOCK_LOSS_NOTIFY_MS:
		_announce(null)


# --- Firing -----------------------------------------------------------------------------------------------------------


## The tap: one unguided rocket, along the vertically assisted axis, paid from the reload clock.
func _fire_tap(now_ms: int) -> void:
	_set_state(State.RELOADING)
	_stamp_cycle_reload(now_ms, false)
	_starts_cycle = true
	var muzzle: int = _take_muzzle()
	var direction: Vector3 = _assisted_direction(muzzle)
	_launch_local(now_ms, muzzle, direction, null, -1)


## One rocket of the salvo, guided onto the salvo's target (while it lives).
func _fire_salvo_rocket(now_ms: int) -> void:
	var index: int = _salvo_fired
	if index == 0:
		_stamp_cycle_reload(now_ms, true)
	_starts_cycle = index == 0
	var muzzle: int = _take_muzzle()
	var wire_target: PlayerTank = _salvo_target if _salvo_target != null and is_instance_valid(_salvo_target) else null
	var target: PlayerTank = wire_target if wire_target != null and wire_target.is_alive() else null
	# Whatever the target did, its id travels: the server's salvo is keyed on it, not on its health (a target that left the
	# battle altogether is no node any more, and BattleScreen keeps the id the lock named).
	_launch_local(now_ms, muzzle, gun_direction(), wire_target, index, target)
	_starts_cycle = true


func _launch_local(now_ms: int, muzzle: int, direction: Vector3, wire_target: PlayerTank, salvo_index: int,
		homing_target: PlayerTank = null) -> void:
	_shots += 1
	_rocket_serial += 1
	var id: int = _rocket_serial
	_extras = {"rocket_id": id, "target": wire_target if salvo_index >= 0 else null, "salvo_index": salvo_index}
	var muzzle_point: Vector3 = muzzle_transform(muzzle).origin
	apply_kickback(muzzle, false)
	_play_launch_effects(muzzle)
	_record_launch(now_ms, id, muzzle, muzzle_point, salvo_index)
	# The wire's origin is the muzzle and its direction the launch direction, like the other shells'.
	shot_fired.emit(muzzle_point, direction, muzzle)
	_spawn_rocket(muzzle, direction, homing_target if salvo_index >= 0 else null, salvo_index, id, true)
	_extras = {}


## Which barrel is next: the provisional R, L, R, L of the marker order (muzzle1..4 are right-up, left-up, right-low,
## left-low on the Reload turret). The sequence of the original was reported only as "alternating"; replace this order if
## dated footage shows another.
func _take_muzzle() -> int:
	var count: int = maxi(_tank.get_muzzle_count(), 1)
	var index: int = _next_muzzle % count
	_next_muzzle = (index + 1) % count
	return index


## The tap's direction: the aim fan's winning ray (vertical assist only — a tap never homes), else the gun axis.
func _assisted_direction(muzzle: int) -> Vector3:
	var axis: Vector3 = gun_direction()
	if _tank == null or not _tank.is_inside_tree():
		return axis
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	var hit: WeaponTargetSystem.Hit = WeaponTargetSystem.fan(space, barrel_origin(muzzle), axis, elevation_axis(),
		minf(_reach_m, WeaponTargetSystem.PHYSICS_RAY_CAP_M), stats.aim_angle_up, stats.aim_rays_up, stats.aim_angle_down,
		stats.aim_rays_down, _reach_m, HIT_COLLISION_MASK, [_tank.get_rid()], aim_team())
	if hit != null and hit.victim != null and hit.direction.is_finite():
		return hit.direction.normalized()
	return axis


func _spawn_rocket(muzzle: int, direction: Vector3, homing_target: PlayerTank, salvo_index: int, id: int,
		local: bool) -> StrikerRocket:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return null
	var config: StrikerRocket.Config = StrikerRocket.Config.new()
	config.shot_effect_id = shot_effect_id
	config.rocket_id = id
	config.salvo_index = salvo_index
	config.right_side = _is_right_side(muzzle)
	config.muzzle = muzzle_transform(muzzle).origin
	config.barrel_origin = barrel_origin(muzzle)
	config.direction = direction
	config.initial_speed_mps = _initial_speed_mps
	config.max_speed_mps = _max_speed_mps
	config.acceleration_seconds = _accel_seconds
	config.turn_rate = _turn_rate_rad if homing_target != null else 0.0
	config.radius_m = _rocket_radius_m
	config.max_flight_seconds = _max_flight_seconds
	config.target = homing_target
	config.exclude = [_tank.get_rid()]
	config.smoke = _ensure_smoke()
	config.smoke_spacing_m = StrikerSmoke.spacing_m()
	var rocket: StrikerRocket = StrikerRocket.launch(parent, config)
	if rocket == null:
		return null
	_prune_rockets()
	while _rockets.size() >= MAX_ROCKETS_IN_FLIGHT:
		var oldest: StrikerRocket = _rockets.pop_front()
		if is_instance_valid(oldest):
			oldest.stop()
	_rockets.append(rocket)
	if local:
		rocket.detonated.connect(_on_rocket_detonated)
	return rocket


func _is_right_side(muzzle: int) -> bool:
	return _tank.get_muzzle_local(muzzle).x >= 0.0


func _prune_rockets() -> void:
	var live: Array[StrikerRocket] = []
	for rocket: StrikerRocket in _rockets:
		if is_instance_valid(rocket) and not rocket.is_finished():
			live.append(rocket)
	_rockets = live


func _record_launch(now_ms: int, id: int, muzzle: int, point: Vector3, salvo_index: int) -> void:
	launch_log.append({"time_ms": now_ms, "rocket_id": id, "muzzle": muzzle, "position": point, "salvo_index": salvo_index})
	if launch_log.size() > LAUNCH_LOG_LIMIT:
		launch_log.pop_front()


# --- The explosion (local weapon: gameplay; the rocket drew the effects) ---------------------------------------------


func _on_rocket_detonated(rocket: StrikerRocket, point: Vector3, normal: Vector3, victim: PlayerTank, travelled: float) -> void:
	var hits: Array = []
	var direct: PlayerTank = victim if victim != null and is_instance_valid(victim) else null
	if direct != null:
		hits.append({"victim": direct, "point": point, "distance": travelled})
		# The direct target is pushed along the rocket, at the contact, with the rocket's own coefficient.
		apply_impulse_coeff(direct, point, rocket.heading(), stats.impact_coeff)
	# Every other tank whose body centre is inside the sphere and that the burst can see — the shooter's own included: the
	# splash is the one thing that hurts it (docs/STRIKER_SPEC.md "self-damage").
	if _tank != null and _tank.is_inside_tree() and _splash_query != null:
		var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
		for splash_victim: PlayerTank in SplashWeapon.victims_in_sphere(space, _splash_query, point, _splash_radius_m, direct):
			var centre: Vector3 = SplashWeapon.centre_of(splash_victim)
			var outward: Vector3 = centre - point
			var falloff: float = SplashWeapon.splash_curve(outward.length(), _splash_full_m, _splash_radius_m,
				_splash_min_percent, _splash_average_m, _splash_average_percent)
			if falloff <= 0.0:
				continue
			if outward.length_squared() > 0.0:
				apply_impulse_coeff(splash_victim, centre, outward.normalized(), _splash_impact_coeff * falloff)
			hits.append({"victim": splash_victim, "point": centre, "distance": outward.length()})
	rocket_exploded.emit(rocket.rocket_id(), hits, direct == null, point)
	_prune_rockets()


# --- A copy's replay -----------------------------------------------------------------------------------------------


## `battle.shot.fired` of a striker: [param extras] carries the optional wire fields the receiving tank resolved:
## `rocket_id`, `target` (the tank node the id named, or null) and `salvo_index`.
func replay_shot_ex(now_ms: int, origin: Vector3, direction: Vector3, muzzle_index: int, extras: Dictionary) -> void:
	if is_local:
		return
	var count: int = maxi(_tank.get_muzzle_count(), 1)
	var muzzle: int = clampi(muzzle_index, 0, count - 1)
	var raw_target: Variant = extras.get("target")
	var target: PlayerTank = raw_target as PlayerTank if raw_target != null and is_instance_valid(raw_target) else null
	var salvo_index: int = int(extras.get("salvo_index", -1))
	# The owner's laser is off from the moment a rocket leaves (a salvo consumes the lock; the server announces no loss for
	# it): the copy's beam goes with the first rocket, not with the owner's next lock message.
	_replay_target = null
	var launch_direction: Vector3 = direction.normalized() if direction.is_finite() and direction.length_squared() > 0.0 \
		else gun_direction()
	var rocket_id: int = int(extras.get("rocket_id", 0))
	var muzzle_point: Vector3 = muzzle_transform(muzzle).origin
	_shots += 1
	_play_launch_effects(muzzle)
	_record_launch(now_ms, rocket_id, muzzle, muzzle_point, salvo_index)
	# Like every weapon's replay: the copy's shot is announced too (only a LOCAL weapon's signal reaches the wire).
	_extras = {"rocket_id": rocket_id, "target": target, "salvo_index": salvo_index}
	shot_fired.emit(muzzle_point, launch_direction, muzzle)
	_extras = {}
	_spawn_rocket(muzzle, launch_direction, target if salvo_index >= 0 and target != null and is_instance_valid(target) \
		else null, salvo_index, rocket_id, false)


func replay_shot(now_ms: int, origin: Vector3, direction: Vector3, muzzle_index: int) -> void:
	replay_shot_ex(now_ms, origin, direction, muzzle_index, {})


## `battle.lock.changed`: the owner's laser holds [param target] (a tank node) or let go (null).
func replay_lock(target: PlayerTank) -> void:
	if is_local:
		return
	_replay_target = target if target != null and is_instance_valid(target) else null


func replay_stop(now_ms: int) -> void:
	pass  # a striker has no held burst to end; its lock ends on `battle.lock.changed`


# --- Presentation -----------------------------------------------------------------------------------------------------


func _update_presentation(now_ms: int) -> void:
	var beam_from: Vector3 = Vector3.ZERO
	var beam_to: Vector3 = Vector3.ZERO
	var show_beam: bool = false
	var show_reticle: bool = false
	var target: PlayerTank = null
	var space_ok: bool = _tank != null and is_instance_valid(_tank) and _tank.is_inside_tree()
	if space_ok and is_local and (_state == State.ACQUIRING or _state == State.RECOVERY_GRACE):
		show_beam = true
		beam_from = _laser_visual_origin()
		beam_to = _laser_end
		if _target != null and is_instance_valid(_target) and _state == State.ACQUIRING:
			beam_to = SplashWeapon.centre_of(_target)
		show_reticle = true
		target = _target
	elif space_ok and not is_local and _replay_target != null and is_instance_valid(_replay_target) \
			and _replay_target.is_alive():
		show_beam = true
		beam_from = _laser_visual_origin()
		beam_to = _clip_to_map(beam_from, SplashWeapon.centre_of(_replay_target))
	if show_beam:
		_show_beam(beam_from, beam_to)
	else:
		_hide_beam()
	if show_reticle and is_local:
		_show_reticle(target)
	else:
		_hide_reticle()


## The beam starts on the turret as it is DRAWN (the physics-interpolated pose), so it does not step against the model.
func _laser_visual_origin() -> Vector3:
	var local: Vector3 = _tank.get_laser_local() if _tank.has_laser_marker() else _tank.get_muzzle_local(0)
	return _tank.get_turret_transform_interpolated() * local


## [param to] pulled back to the first map surface on the line (the beam is clipped by the scene).
func _clip_to_map(from: Vector3, to: Vector3) -> Vector3:
	if _tank == null or not _tank.is_inside_tree():
		return to
	var space: PhysicsDirectSpaceState3D = _tank.get_world_3d().direct_space_state
	if space == null:
		return to
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = STATIC_GROUP_MASK
	query.hit_back_faces = true
	var result: Dictionary = space.intersect_ray(query)
	return result["position"] as Vector3 if not result.is_empty() else to


func _show_beam(from: Vector3, to: Vector3) -> void:
	var length: float = from.distance_to(to)
	if length < 0.02:
		_hide_beam()
		return
	if _beam == null or not is_instance_valid(_beam):
		_beam = _build_beam()
		if _beam == null:
			return
	var direction: Vector3 = (to - from) / length
	var up: Vector3 = Vector3.UP if absf(direction.dot(Vector3.UP)) < 0.999 else Vector3.FORWARD
	var beam_basis: Basis = Basis.looking_at(direction, up) * Basis.from_scale(Vector3(1.0, 1.0, length))
	_beam.global_transform = Transform3D(beam_basis, from + direction * (length * 0.5))
	_beam.visible = true
	if _beam_material != null:
		_beam_material.albedo_color = _laser_colour()


func _hide_beam() -> void:
	if _beam != null and is_instance_valid(_beam):
		_beam.visible = false


func _build_beam() -> MeshInstance3D:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return null
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(LASER_WIDTH_M, LASER_WIDTH_M, 1.0)
	_beam_material = StrikerAssets.laser_material(_laser_colour())
	var beam: MeshInstance3D = MeshInstance3D.new()
	beam.name = "StrikerLaser"
	beam.mesh = box
	beam.material_override = _beam_material
	beam.top_level = true
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var field: WeaponField = parent as WeaponField
	if field != null:
		field.add_effect(beam)
	else:
		parent.add_child(beam)
	return beam


func _laser_colour() -> Color:
	match aim_team():
		"red":
			return LASER_COLOUR_RED
		"blue":
			return LASER_COLOUR_BLUE
	return LASER_COLOUR_NEUTRAL


## The red rectangle and green ring of the period footage, screen space, over the target the laser holds.
func _show_reticle(target: PlayerTank) -> void:
	if _reticle == null or not is_instance_valid(_reticle):
		if not is_inside_tree():
			return
		_layer = CanvasLayer.new()
		_layer.name = "StrikerSight"
		_reticle = Reticle.new()
		_reticle.name = "Reticle"
		_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_reticle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_layer.add_child(_reticle)
		add_child(_layer)
	_reticle.visible = true
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	_reticle.set_view(camera, target, acquisition_progress(), _state == State.RECOVERY_GRACE, _lock_complete)


func _hide_reticle() -> void:
	if _reticle != null and is_instance_valid(_reticle):
		_reticle.visible = false


func _hide_presentation() -> void:
	_hide_beam()
	_hide_reticle()


func _ensure_smoke() -> StrikerSmoke:
	if _smoke != null and is_instance_valid(_smoke):
		return _smoke
	var parent: Node3D = _effect_parent()
	if parent == null:
		return null
	_smoke = StrikerSmoke.create(shot_effect_id)
	var field: WeaponField = parent as WeaponField
	if field != null:
		field.add_effect(_smoke)
	else:
		parent.add_child(_smoke)
	return _smoke


## Where a world-space effect goes: the battle's [WeaponField], else the tank's own parent (a dev tool with no field).
func _effect_parent() -> Node3D:
	if _field != null and is_instance_valid(_field):
		return _field
	_field = WeaponField.for_node(self)
	if _field != null:
		return _field
	if _tank != null and _tank.get_parent() is Node3D:
		return _tank.get_parent() as Node3D
	return _tank


func _play_launch_effects(muzzle: int) -> void:
	var parent: Node3D = _effect_parent()
	if parent == null:
		return
	var point: Vector3 = muzzle_transform(muzzle).origin
	var sound: AudioStream = StrikerAssets.launch_sound(_is_right_side(muzzle))
	if sound != null:
		WeaponAudio.play_3d(parent, sound, point, LAUNCH_VOLUME, 0)
	WeaponLight.play(parent, StrikerAssets.muzzle_light(), point, _turret, _tank.get_muzzle_local(muzzle))


## One of the event cues, a one-shot at the turret (aim_2 on a loss, aim_3 on completion — never swapped).
func _play_cue(event: String) -> void:
	var parent: Node3D = _effect_parent()
	var sound: AudioStream = StrikerAssets.sound(event)
	if parent == null or sound == null or _turret == null:
		return
	WeaponAudio.play_3d(parent, sound, _turret.global_position, CUE_VOLUME, 0, 0,
		WeaponAudio.NEAR_RADIUS_METRES, WeaponAudio.FAR_RADIUS_METRES, WeaponAudio.FAR_DELIMITER, _turret, false)


## The acquisition's own sound (`sound_striker_aim_1`), from the first moment a target is held until the state exits —
## the clip's length is not the acquisition time and nothing here reads it.
func _start_aiming_sound() -> void:
	_stop_aiming_sound()
	var stream: AudioStream = StrikerAssets.looping_copy(StrikerAssets.sound("aiming"))
	var parent: Node3D = _effect_parent()
	if stream == null or parent == null or _turret == null:
		return
	_aim_voice = WeaponAudio.play_3d(parent, stream, _turret.global_position, AIMING_VOLUME, 0, 0,
		WeaponAudio.NEAR_RADIUS_METRES, WeaponAudio.FAR_RADIUS_METRES, WeaponAudio.FAR_DELIMITER, _turret, true)


func _stop_aiming_sound() -> void:
	if _aim_voice != null and is_instance_valid(_aim_voice):
		_aim_voice.queue_free()
	_aim_voice = null


func _exit_tree() -> void:
	_stop_aiming_sound()
	if _beam != null and is_instance_valid(_beam):
		_beam.queue_free()
	_beam = null
	for rocket: StrikerRocket in _rockets:
		if is_instance_valid(rocket):
			rocket.stop()
	_rockets.clear()
	# The smoke field belongs to this weapon: left in the weapon field it would outlive every rebuild of the tank.
	if _smoke != null and is_instance_valid(_smoke):
		_smoke.queue_free()
	_smoke = null


## The 2-D half of the sight: a rectangle round the target and a progress ring at its centre.
class Reticle extends Control:
	var _camera: Camera3D = null
	var _target: PlayerTank = null
	var _progress: float = 0.0
	var _grace: bool = false
	var _complete: bool = false

	func set_view(camera: Camera3D, target: PlayerTank, progress: float, grace: bool, complete: bool) -> void:
		_camera = camera
		_target = target
		_progress = progress
		_grace = grace
		_complete = complete
		queue_redraw()

	func _draw() -> void:
		if _camera == null or _target == null or not is_instance_valid(_target) or not _target.is_inside_tree():
			return
		var bounds: Rect2 = _screen_bounds()
		if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
			return
		draw_rect(bounds, RECTANGLE_COLOUR, false, 2.0)
		var centre: Vector2 = bounds.get_center()
		draw_arc(centre, RING_RADIUS_PX, 0.0, TAU, 48, Color(0.0, 0.0, 0.0, 0.35), RING_WIDTH_PX)
		var colour: Color = RING_GRACE_COLOUR if _grace else RING_COLOUR
		var sweep: float = TAU * (1.0 if _complete else _progress)
		if sweep > 0.0:
			draw_arc(centre, RING_RADIUS_PX, -PI * 0.5, -PI * 0.5 + sweep, 48, colour, RING_WIDTH_PX)

	## The target's hull box (its size at its own pose) as a screen rectangle, padded.
	func _screen_bounds() -> Rect2:
		var size_m: Vector3 = _target.get_hull_size()
		var centre: Vector3 = SplashWeapon.centre_of(_target)
		var basis: Basis = _target.global_basis
		var low: Vector2 = Vector2(INF, INF)
		var high: Vector2 = Vector2(-INF, -INF)
		var any: bool = false
		for sx: float in [-0.5, 0.5]:
			for sy: float in [-0.5, 0.5]:
				for sz: float in [-0.5, 0.5]:
					var corner: Vector3 = centre + basis * Vector3(size_m.x * sx, size_m.y * sy, size_m.z * sz)
					if _camera.is_position_behind(corner):
						continue
					var point: Vector2 = _camera.unproject_position(corner)
					low = Vector2(minf(low.x, point.x), minf(low.y, point.y))
					high = Vector2(maxf(high.x, point.x), maxf(high.y, point.y))
					any = true
		if not any:
			return Rect2()
		var pad: Vector2 = Vector2(RECTANGLE_PAD_PX, RECTANGLE_PAD_PX)
		return Rect2(low - pad, (high - low) + pad * 2.0)
