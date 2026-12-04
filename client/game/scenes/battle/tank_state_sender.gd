class_name TankStateSender
extends RefCounted
## The sending half of the tank pose stream (docs/PROTOCOL.md "battle.tank.state"; docs/BATTLE_SPEC.md
## §4.7): decides, once per physics tick, whether the local tank's state goes on the wire now, and
## builds the payload when it does. Pure logic — no node, no socket, no engine clock — so
## tools/remote_tank_check.gd can drive it tick by tick; [BattleScreen] owns the instance, reads the
## tank into a [TankSnapshot] and does the sending.
##
## [b]What the original does, and what this port chooses.[/b] The original has no send rate at all: it
## sends a full state when the control bits change (`ChassisStateCorrectionTask.controlChanged`,
## client-to-original `TankModel.as:700-707` → `ChassisStateCorrectionTask.as:136-139`, sent on the next
## physics step by `runAfterPhysicsUpdate`, `:75-96`), at least every `MAX_INTERVAL_MS = 2000`
## (`ChassisStateCorrectionTask.as:32`, tested at `:153-156`), when the tank has drifted
## `MAX_DISTANCE = 500` cm from the last correction (`:33`), and on a collision or a jump; and it
## filters a non-mandatory send that is "almost equal" to the last one (`MoveCommandUtils.as:15-22`:
## 30 cm, 50 cm/s, 4°, 10°). RSC's sender is the same task (`AS/alternativa/tanks/models/tank/Bez.as:86-226`): a mandatory
## fullMove on 500 cm of XY drift or 200 cm of height (`:157-165`), a predicted tank contact once a second (`:184-188`),
## a contact start or end (`:140-150`), an energy jump (`:178-182`) or an event (`:72-75`); the 2 s check (`:152-155`) is
## not mandatory, and RSC's `TankModel.quta` then sends nothing but a changed control while the state is still almost
## equal (`AS/alternativa/tanks/models/tank/TankModel.as:1312-1335`). Because this port interpolates instead of simulating (see
## [TankSnapshotBuffer]) it needs a steady stream while the tank moves, so:
##   * a [constant SEND_EVERY_TICKS]-th physics tick (20 Hz at 60 Hz) sends while the state differs
##     from the last one sent by more than an epsilon — cadence, epsilons and the 2 tick minimum gap
##     are ASSUMPTIONS, not in the reference;
##   * a change of `throttle` / `steer` sends at once, never closer than [constant MIN_GAP_TICKS] to the
##     previous send — the original's `controlChanged`, ported with the gap as an ASSUMPTION;
##   * a change of the CARRIER — the tank the local one rides ([member TankSnapshot.carrier_id]: mounting one,
##     leaving it, changing from one to another) — sends at once under the same gap, so a receiver starts and
##     stops drawing the rider in its carrier's frame at the moment it happens (docs/RSC_PORT_SPEC.md §6.2 R6).
##     The carrier-relative pose itself is not in RSC; the immediate send on a contact transition is: RSC's
##     sender sends at once when the tank's contact flags change and when its grounded ray count leaves or
##     reaches zero (`qeroba` and `huwy`, `AS/alternativa/tanks/models/tank/Bez.as:140-150`, read by
##     `soqydyna`, `:130-133`, whose answer makes `jatil` send that same tick, `:86-106`);
##   * a state that has not moved is suppressed, with a keepalive every [constant KEEPALIVE_MS] of the
##     physics clock. RSC sends no chassis packet at rest: its 2 s check sends a `move` only when the state left the
##     almost-equal band (`Bez.as:101-104,152-155` → `TankModel.as:1312-1335`), and the 2 s packet a resting RSC tank
##     does send is the turret's (`AS/alternativa/tanks/models/tank/Dyh.as:14,36-46,64-67`). This port sends its full
##     state every 2 000 ms instead (ASSUMPTION of the stream design, O-C5), on the physics clock
##     (`getPhysicsTime() − lastCorrectionTime`, `ChassisStateCorrectionTask.as:155`);
##   * the first state and the first after a respawn carry `snap = true` and bypass the cadence: a
##     receiver must never miss a teleport;
##   * the first state after a failed send carries `snap = true` too, but waits: the first retry at the
##     next [constant RETRY_FIRST_TICKS], every further failure in a row doubling the wait up to one
##     keepalive. A socket whose outbound buffer is full answers every send with an error while it stays
##     open, and an immediate retry would then build, stringify and fail a snap on every physics tick.
##     ASSUMPTION (the original's socket never refuses a send).
##
## [b]`sentMs` is the sender's PHYSICS clock[/b] ([PhysicsStepClock]), not the wall clock of the tick:
## the original's `server.moveCommand(getPhysicsTime(), …)` (client-to-original TankModel.as:721,
## :738-739). Godot runs a frame's physics ticks back to back, so the wall clock would give two ticks of a
## 30 fps frame the same stamp while their states are 16.7 ms of motion apart, and a receiver interpolating
## by the stamps would draw the tank surging and braking (docs/BATTLE_SPEC.md §4.7 has the numbers). The
## physics clock puts every stamp exactly as far from the last as the simulation between them. The wire
## contract is unchanged — an integer masked to 31 bits that only receivers read — but what it counts
## is this, a deviation from protocol.md's `Time.get_ticks_msec()` toward the original.
##
## The payload is quantised (position and velocities 1 mm, quaternion 1e-4, angles 1e-3 rad — an
## ASSUMPTION, sized so a full state is about 300 bytes of JSON) before it is returned, so what is
## compared and what is sent agree to well inside every epsilon.

## Every third physics tick: 20 Hz at the project's 60 Hz. ASSUMPTION.
const SEND_EVERY_TICKS: int = 3
## Two sends are never closer than this many physics ticks, whatever the reason but a snap. ASSUMPTION.
const MIN_GAP_TICKS: int = 2
## A resting tank still says so this often — `MAX_INTERVAL_MS`, `ChassisStateCorrectionTask.as:32`.
const KEEPALIVE_MS: int = 2000
## The snap that replaces a failed send is tried again this many physics ticks after the failure at the
## earliest — one send interval — and each further failure in a row doubles the wait, up to
## [constant KEEPALIVE_MS]. ASSUMPTION.
const RETRY_FIRST_TICKS: int = SEND_EVERY_TICKS

## "The state has changed" thresholds against the last state SENT. ASSUMPTIONS (the original's are
## coarser: 30 cm, 50 cm/s, 4°, 10° — `MoveCommandUtils.as:15-22` — because it dead-reckons between
## packets and this port cannot).
const EPSILON_POSITION_M: float = 0.01
const EPSILON_ROTATION_RAD: float = 0.0017453292519943296 # 0.1°
const EPSILON_LINEAR_VELOCITY: float = 0.01
const EPSILON_ANGULAR_VELOCITY: float = 0.01
const EPSILON_TURRET_YAW_RAD: float = 0.0017453292519943296 # 0.1°
## The turret's own rate. Not in protocol.md's list of epsilons, and it has to be: a turret that stops
## moves no farther, so without it the "still turning" that the receiver last heard would stay on
## the wire's last word for up to a keepalive. ASSUMPTION.
const EPSILON_TURRET_RATE: float = 0.01

## Rounding steps of the payload, [method snappedf]'s `step`. ASSUMPTIONS.
const QUANT_LINEAR: float = 0.001
const QUANT_QUATERNION: float = 0.0001
const QUANT_ANGLE: float = 0.001
## `sentMs` is the physics clock, rounded to a millisecond and masked to 31 bits (protocol.md "sentMs").
const SENT_MS_MASK: int = 0x7FFFFFFF

## The next `seq`; starts at 1 per battle screen (protocol.md section 3).
var _next_seq: int = 1
## The last state sent, raw (unquantised), and when: physics tick and physics-clock milliseconds.
var _last: TankSnapshot = null
var _last_tick: int = 0
var _last_stamp_ms: float = 0.0
var _force_snap: bool = false
## The next state goes out as soon as the minimum gap allows, moved or not ([method request_mandatory]).
var _force_mandatory: bool = false
## Failed sends in a row, and the tick before which the snap that replaces them is not tried again.
var _failed_sends: int = 0
var _retry_tick: int = 0
## True from a commit until the caller has either reported it failed ([method request_snap]) or polled
## again: a poll that finds it still set knows the last send went out, which ends a failure streak.
var _awaiting_verdict: bool = false
## The physics clock `sentMs` counts.
var _clock: PhysicsStepClock = null


## [param clock] is the physics clock to stamp with; a tool that drives the sender with a synthetic
## tick rate passes its own. Null builds one on the engine's settings.
func _init(clock: PhysicsStepClock = null) -> void:
	_clock = clock if clock != null else PhysicsStepClock.new()


## Whether the local tank's state may be put on the wire at all right now (protocol.md section 3
## "Gate"): not an offline preview (there is no wire), the tank is placed, the screen is not being
## left (a message after `battle.leave` would draw an `error` envelope and a toast), the player is
## in a battle, and the socket is open. It is deliberately NOT gated on the tank being dead or the
## battle being held by a top-bar dialog (BattleScreen._set_dialog_open): a corpse keeps rolling on
## the owner's screen and must on everybody else's, and a held tank is still coasting.
static func gates_open(offline_preview: bool, is_spawned: bool, is_leaving: bool, battle_id: String,
		socket_open: bool) -> bool:
	return not offline_preview and is_spawned and not is_leaving and not battle_id.is_empty() and socket_open


## The next state to send, or {} for "nothing this tick". [param tick] is the physics tick the state
## belongs to (`Engine.get_physics_frames()` in `_physics_process`), [param now_ms] the wall clock
## (`Time.get_ticks_msec()`) read at that tick — only to keep the physics clock on it — and
## [param state] is the local tank's state right now (only its motion members and
## [member TankSnapshot.incarnation] are read). Call it on every physics tick, sending or not: every call
## feeds the clock.
##
## Calling it commits the send: the returned state becomes "the last one sent". A caller whose
## `send_message` then fails must call [method request_snap], so the state that was lost is replaced
## by a full teleport instead of by a delta from a state nobody received.
func poll(tick: int, now_ms: int, state: TankSnapshot) -> Dictionary:
	var stamp_ms: float = _clock.at_tick(tick, float(now_ms))
	if _awaiting_verdict:
		# Polled again with no request_snap() in between: the last commit went out.
		_awaiting_verdict = false
		_failed_sends = 0
	if not state.is_finite_state():
		# Never put a NaN on the wire: JSON has none, and the server would answer `invalid_payload`,
		# which the client turns into a toast — at 20 Hz.
		return {}
	if _last == null or state.incarnation != _last.incarnation:
		return _commit(tick, stamp_ms, state, true)
	if _force_snap:
		if tick < _retry_tick:
			return {}
		return _commit(tick, stamp_ms, state, true)
	if tick - _last_tick < MIN_GAP_TICKS:
		return {}
	if _force_mandatory:
		# A caller needs the server to hold the tank's state of now (request_mandatory): sent whatever the cadence says.
		_force_mandatory = false
		return _commit(tick, stamp_ms, state, false)
	if state.throttle != _last.throttle or state.steer != _last.steer:
		return _commit(tick, stamp_ms, state, false)
	if state.carrier_id != _last.carrier_id:
		# Mounted a tank, left it, or changed carriers: at once, as RSC sends on a contact transition (`Bez.as:140-150`).
		return _commit(tick, stamp_ms, state, false)
	if tick % SEND_EVERY_TICKS != 0:
		return {}
	if _differs(state) or stamp_ms - _last_stamp_ms >= float(KEEPALIVE_MS):
		return _commit(tick, stamp_ms, state, false)
	return {}


## Feeds the physics clock one tick without deciding anything — for the ticks on which [method poll] is
## not called (the tank is not placed yet, the socket is not open). The clock settles on the smallest
## reading over the ticks it sees; one that has seen a few seconds of them stamps the very first state
## on the same footing as the ones after it, where a clock anchored by that first state could put it up
## to a burst of ticks off the rest, and a receiver would align its render clock to that outlier.
func observe_tick(tick: int, now_ms: int) -> void:
	var _stamp: float = _clock.at_tick(tick, float(now_ms))


## The last state did not go out: the next state will be a `snap = true` one, whatever the tank is
## doing, tried again [constant RETRY_FIRST_TICKS] after the failure and later still after every further
## failure in a row (see the class comment). A respawn's snap does not wait for it.
func request_snap() -> void:
	_force_snap = true
	_awaiting_verdict = false
	_failed_sends += 1
	var cap_ticks: int = maxi(int(ceilf(float(KEEPALIVE_MS) / _clock.step_ms)), RETRY_FIRST_TICKS)
	var wait_ticks: int = mini(RETRY_FIRST_TICKS << mini(_failed_sends - 1, 16), cap_ticks)
	_retry_tick = _last_tick + wait_ticks


## The next state is sent on the next tick the minimum gap allows, even if the tank has not moved — the reference's
## `TankModel.mandatoryUpdate()`, which the gold box pickup calls right before `attempt_to_take_bonus`
## (client-main BattlefieldModel.as:486-496), so the server checks the touch against where the tank is now and not a
## keepalive up to [constant KEEPALIVE_MS] old (docs/DROP_ZONES_SPEC.md "Gold box"). Not a snap.
func request_mandatory() -> void:
	_force_mandatory = true


## The `seq` the next state will carry.
func next_seq() -> int:
	return _next_seq


## How many sends in a row have failed (0 once one goes out).
func failed_sends() -> int:
	return _failed_sends


## The physics clock `sentMs` counts, for tools.
func clock() -> PhysicsStepClock:
	return _clock


## True when [param state] is more than an epsilon away from the last state sent (always true before
## anything was sent).
func differs_from_last(state: TankSnapshot) -> bool:
	return _last == null or _differs(state)


func _differs(state: TankSnapshot) -> bool:
	if state.origin.distance_to(_last.origin) > EPSILON_POSITION_M:
		return true
	if state.orientation.angle_to(_last.orientation) > EPSILON_ROTATION_RAD:
		return true
	if state.linear_velocity.distance_to(_last.linear_velocity) > EPSILON_LINEAR_VELOCITY:
		return true
	if state.angular_velocity.distance_to(_last.angular_velocity) > EPSILON_ANGULAR_VELOCITY:
		return true
	if absf(angle_difference(_last.turret_yaw, state.turret_yaw)) > EPSILON_TURRET_YAW_RAD:
		return true
	# The place on a carrier's roof counts like the place in the world (the same two epsilons): a rider that moves on
	# its carrier is a state its receivers draw differently, whatever its world pose did (spec §6.2 R6).
	if not state.carrier_id.is_empty() and state.carrier_id == _last.carrier_id:
		if state.carrier_origin.distance_to(_last.carrier_origin) > EPSILON_POSITION_M:
			return true
		if state.carrier_orientation.angle_to(_last.carrier_orientation) > EPSILON_ROTATION_RAD:
			return true
	return absf(state.turret_rate - _last.turret_rate) > EPSILON_TURRET_RATE


func _commit(tick: int, stamp_ms: float, state: TankSnapshot, snap: bool) -> Dictionary:
	if _last == null:
		_last = TankSnapshot.new()
	_last.copy_from(state)
	_last_tick = tick
	_last_stamp_ms = stamp_ms
	_force_snap = false
	_awaiting_verdict = true
	var seq: int = _next_seq
	_next_seq += 1
	return _payload(seq, roundi(stamp_ms) & SENT_MS_MASK, state, snap)


## The wire form (`BattleTankStateRequest`, protocol.md section 2), every number rounded to its step.
## Vectors are three named doubles and a quaternion four, the shape NetClient decodes them from. The
## optional `carrier` (docs/PROTOCOL.md "carrier"; spec §6.2 R6) is written only while the state names one,
## rounded by the same steps: a state that rides no tank is byte for byte the state of every earlier client.
static func _payload(seq: int, sent_ms: int, state: TankSnapshot, snap: bool) -> Dictionary:
	var payload: Dictionary = {
		"seq": seq,
		"incarnation": state.incarnation,
		"snap": snap,
		"sentMs": sent_ms,
		"position": _vector(state.origin, QUANT_LINEAR),
		"rotation": _quaternion(state.orientation, QUANT_QUATERNION),
		"linearVelocity": _vector(state.linear_velocity, QUANT_LINEAR),
		"angularVelocity": _vector(state.angular_velocity, QUANT_LINEAR),
		"turretYaw": snappedf(state.turret_yaw, QUANT_ANGLE),
		"turretRate": snappedf(state.turret_rate, QUANT_ANGLE),
		"throttle": state.throttle,
		"steer": state.steer,
	}
	if not state.carrier_id.is_empty():
		payload["carrier"] = {
			"playerId": state.carrier_id,
			"position": _vector(state.carrier_origin, QUANT_LINEAR),
			"rotation": _quaternion(state.carrier_orientation, QUANT_QUATERNION),
			"linearVelocity": _vector(state.carrier_linear_velocity, QUANT_LINEAR),
			"angularVelocity": _vector(state.carrier_angular_velocity, QUANT_LINEAR),
		}
	return payload


static func _vector(value: Vector3, step: float) -> Dictionary:
	return {"x": snappedf(value.x, step), "y": snappedf(value.y, step), "z": snappedf(value.z, step)}


static func _quaternion(value: Quaternion, step: float) -> Dictionary:
	return {"x": snappedf(value.x, step), "y": snappedf(value.y, step), "z": snappedf(value.z, step),
		"w": snappedf(value.w, step)}
