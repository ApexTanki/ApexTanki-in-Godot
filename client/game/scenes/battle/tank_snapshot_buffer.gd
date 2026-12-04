class_name TankSnapshotBuffer
extends RefCounted
## The receiving half of the tank pose stream (docs/PROTOCOL.md "battle.tank.state"; docs/BATTLE_SPEC.md
## §4.7): one remote tank's buffered [TankSnapshot]s, and the interpolator that turns them into the pose
## the tank is drawn at. Pure logic — no node, no engine clock — so tools/remote_tank_check.gd can drive
## it with a synthetic stream and a synthetic "now".
##
## [b]A deliberate deviation from the original, not a port.[/b] The original simulates a remote tank
## with its physics model and corrects it by a 0.5 blend of position, velocities and orientation on
## every packet (client-to-original `TankModel.as:577-591`, `adjustIncomingMovementCommand`, factor
## `0.5` at `:585`, run by `move` → `evaluateMove` → `setChassisState`, `:543-562`; the TankiVerse
## client-main does the same blend in its own `move`, `TankModel.as:651-681`), smoothing the drawn hull
## with a second-stage 0.3 filter (client-main `RemoteHullTransformUpdater.as:15-59`,
## `SMOOTHING_COEFF = π / 10.4719`). Arena's remote tank has no wheel model and cannot diverge, so it
## plays back a buffered snapshot stream instead: the render clock runs [constant RENDER_DELAY_MS]
## behind the newest data, the two snapshots around it are blended, and packet loss degrades to a
## bounded extrapolation rather than to a simulation that has drifted.
##
## What each rule is, and where its number comes from:
##   * Position — cubic Hermite between the two bracketing snapshots, using their linear velocities as
##     tangents. ASSUMPTION (the original blends, it does not interpolate).
##   * Orientation — slerp; velocities — lerp; turret yaw — [method lerp_angle]; control bits — the
##     EARLIER snapshot's, so the engine sound changes at the moment the drawn tank does. ASSUMPTION.
##   * [constant RENDER_DELAY_MS] 100 ms — two send intervals at 20 Hz plus jitter margin. ASSUMPTION.
##   * Past the newest snapshot: extrapolate with its velocities for at most
##     [constant EXTRAPOLATION_CAP_MS] (ASSUMPTION), then hold the pose with zero velocities. The
##     control bits are held too — a tank pressed against a wall with the key down is at rest and
##     sends only this port's 2000 ms keepalive ([constant TankStateSender.KEEPALIVE_MS]; RSC sends no chassis packet at
##     rest — its 2 s check sends a `move` only when the state left the almost-equal band,
##     `AS/alternativa/tanks/models/tank/Bez.as:101-104,152-155` → `TankModel.as:1312-1335` — and the resting tank's 2 s
##     packet is the turret's, `Dyh.as:14,36-46,64-67`; ASSUMPTION of the stream design, O-C5), and its engine must keep
##     roaring in between.
##   * Clock alignment: the offset (`arrival − sent`, the receiver's clock minus the sender's) is walked,
##     one packet at a time, toward the FLOOR of the last [constant OFFSET_WINDOW] packets — the smallest
##     `arrival − sent` among them, never a single packet's own — closing
##     [constant OFFSET_FALL_PER_PACKET] of the gap when the floor is below it and
##     [constant OFFSET_RISE_PER_PACKET] when above. So one late packet never moves the render clock, a
##     genuinely slower path is followed slowly and a faster one quickly, and jitter that keeps coming
##     back — the sender's frame phase (`sentMs` is its physics clock and the packet leaves at its frame),
##     this client's own frame (which is when the arrival is read) — leaves the offset standing on its
##     floor. The rule it replaces (fall at once to any faster packet, rise 5 % toward every slower one)
##     sawed on that jitter and drew a steadily driving tank with hops of up to 30 % in its speed
##     (measured, tools/remote_tank_check.gd part 3 "stamps"). ASSUMPTION, all of it; reset on a snap.
##   * Snap — no interpolation, the buffer is cleared, the caller teleports — on: the `snap` flag, a
##     changed incarnation, the first snapshot, two consecutive snapshots more than
##     [constant SNAP_DISTANCE_M] apart (the original's `MAX_DISTANCE = 500` cm,
##     client-to-original `ChassisStateCorrectionTask.as:33`; the number is the original's, using it as
##     a receiver-side teleport threshold is ASSUMPTION — the original tests the sender's own drift, in
##     XY only), a gap in the stream longer than [constant MAX_GAP_MS] (ASSUMPTION: past the keepalive
##     there is nothing worth interpolating across), and a sender that has RESTARTED (below). RSC's receiver snaps a
##     remote tank to its last packet when it is 2 000 cm from it or after 4 000 ms of silence
##     (`AS/alternativa/tanks/models/tank/Piqy.as:25-68`, the timer reset on every packet by `vun` at :63-68;
##     built with 4000 / 2000 at `TankModel.as:677-682`).
##   * Ordering. A state older than the newest by the sender's clock is stale and refused, a state with
##     the same clock and an old `seq` is a duplicate; `seq` only breaks ties. The one thing that may
##     go backwards is the sender itself: a `snap` is ALWAYS taken, whatever its clock and `seq` say
##     (bar an exact duplicate), because a sender whose game process restarted has its clock back near
##     0 and one whose battle screen was rebuilt has its `seq` back at 1 — and refusing either would
##     freeze the tank at its last pose for as long as the old clock or counter had run. For the same
##     reason a non-snap state that is behind by more than [constant MAX_GAP_MS] (a relay reorders by
##     milliseconds, not seconds) or ahead by the clock with an old `seq` is read as a restart whose
##     snap was lost — the relay's skip-if-busy may drop one — and snaps. ASSUMPTION, all of it: the
##     original's stream is ordered by its transport and has no counter to go back.
##   * The carrier-relative pose (docs/RSC_PORT_SPEC.md §6.2 R6; [member TankSnapshot.carrier_id]): a tank that rides
##     another carries its pose in that tank's frame beside its world pose, and the buffer plays it back by the same
##     rules IN THAT FRAME ([method _interpolate], [method _extrapolate_carrier]). What draws it is
##     [method RemoteTank._ride_step]; the snap, ordering and clock rules above read the world pose alone. ASSUMPTION
##     (not in RSC, whose remote tanks are simulated and ride by their own suspension).
##   * [constant CAPACITY] 32 snapshots: 1.6 s at 20 Hz. ASSUMPTION.

## Snapshots kept per tank; the oldest is dropped past it.
const CAPACITY: int = 32
## How far behind "now" (sender clock, after alignment) the tank is drawn, milliseconds.
const RENDER_DELAY_MS: float = 100.0
## How long past the newest snapshot the tank keeps moving on its last velocity, milliseconds.
const EXTRAPOLATION_CAP_MS: float = 250.0
## Two consecutive snapshots further apart than this teleport instead of interpolating, metres.
const SNAP_DISTANCE_M: float = 5.0
## The share of the gap between the running offset and the window's floor that one packet closes, when
## the floor is above the offset (a path that has become slower). ASSUMPTION.
const OFFSET_RISE_PER_PACKET: float = 0.05
## The same when the floor is BELOW the offset (a faster packet). Faster than the rise — a render clock
## that is behind only adds delay, one that is ahead extrapolates — but not at once, because every
## millisecond the offset moves in one packet is a millisecond the drawn tank jumps in one frame (6 %
## of a 60 Hz frame). ASSUMPTION.
const OFFSET_FALL_PER_PACKET: float = 0.25
## How many recent packets the floor of `arrival − sent` is taken over: 1.6 s at 20 Hz, the buffer's own
## [constant CAPACITY]. ASSUMPTION.
const OFFSET_WINDOW: int = 32
## A stream that goes quiet for longer than this (the keepalive is 2000 ms) restarts with a snap.
const MAX_GAP_MS: float = 3000.0
## `sentMs` is the sender's tick counter masked to 31 bits, so it wraps after 24.8 days of uptime; a
## step backwards larger than this is a wrap and not a stale packet.
const CLOCK_WRAP_MS: float = 1073741824.0

## Oldest first. The buffer keeps the references it is given: a caller must not edit a snapshot it
## has pushed.
var _snapshots: Array[TankSnapshot] = []
## `arrival − sent` as aligned so far, milliseconds — the receiver's clock minus the sender's.
var _offset_ms: float = 0.0
## `arrival − sent` of the last [constant OFFSET_WINDOW] packets, oldest first: what the floor is taken
## over.
var _differences: PackedFloat64Array = PackedFloat64Array()
var _last_seq: int = -1
## Set by a snap push, cleared by [method take_snap]: "the tank must be teleported to the newest pose".
var _snap_pending: bool = false


## Adds [param snapshot], which arrived at [param arrival_ms] on the receiver's `Time.get_ticks_msec()`
## clock. Returns false — and changes nothing — for a packet that is malformed (non-finite), stale
## (older than the newest by the sender's clock, by less than a restart) or a duplicate; true when it
## was kept.
##
## A kept packet may also have been a snap: the buffer was cleared and [method take_snap] answers
## true until the caller has teleported the tank.
func push(snapshot: TankSnapshot, arrival_ms: float) -> bool:
	if snapshot == null or not snapshot.is_finite_state():
		return false
	var latest: TankSnapshot = _snapshots.back() if not _snapshots.is_empty() else null
	var snapping: bool = snapshot.snap or latest == null
	if latest != null:
		var sent_delta: float = float(snapshot.sent_ms) - float(latest.sent_ms)
		if snapshot.snap:
			# A teleport the sender asked for is always taken (class comment, "Ordering") — only the
			# exact same packet twice is not.
			if snapshot.seq == _last_seq and is_zero_approx(sent_delta):
				return false
		elif -sent_delta > CLOCK_WRAP_MS:
			# The sender's 31-bit clock wrapped past 2^31.
			snapping = true
		elif -sent_delta > MAX_GAP_MS:
			# Seconds behind: not a reordered packet but a sender whose clock restarted, whose snap was lost.
			snapping = true
		elif sent_delta < 0.0:
			return false
		elif snapshot.seq <= _last_seq:
			if is_zero_approx(sent_delta):
				return false
			# Newer by the clock with an old counter: a sender whose `seq` restarted (a new battle screen),
			# whose snap was lost.
			snapping = true
		elif snapshot.incarnation != latest.incarnation \
				or sent_delta > MAX_GAP_MS \
				or snapshot.origin.distance_to(latest.origin) > SNAP_DISTANCE_M:
			snapping = true
	var difference: float = arrival_ms - float(snapshot.sent_ms)
	if snapping:
		_snapshots.clear()
		_differences.clear()
		_offset_ms = difference
		_snap_pending = true
	_differences.append(difference)
	if _differences.size() > OFFSET_WINDOW:
		_differences.remove_at(0)
	if not snapping:
		var floor_ms: float = difference
		for value: float in _differences:
			floor_ms = minf(floor_ms, value)
		if floor_ms < _offset_ms:
			_offset_ms += (floor_ms - _offset_ms) * OFFSET_FALL_PER_PACKET
		else:
			_offset_ms += (floor_ms - _offset_ms) * OFFSET_RISE_PER_PACKET
	_snapshots.append(snapshot)
	if _snapshots.size() > CAPACITY:
		_snapshots.pop_front()
	_last_seq = snapshot.seq
	return true


## The render clock in the SENDER's time base for a receiver clock of [param now_ms]: what
## [method sample] looks the pose up at.
func render_time_ms(now_ms: float) -> float:
	return now_ms - _offset_ms - RENDER_DELAY_MS


## Fills [param out] with the pose the tank is drawn at for a receiver clock of [param now_ms] and
## returns true; false, leaving [param out] alone, while the buffer is empty.
##
## Only the motion members of [param out] are written ([method TankSnapshot.copy_pose_from]): the
## pose, both velocities, the turret and the two control bits. The velocities are the spline's own —
## what the body is given so that the getters an engine sound and a track scroll read keep working.
func sample(now_ms: float, out: TankSnapshot) -> bool:
	var count: int = _snapshots.size()
	if count == 0:
		return false
	var render_ms: float = render_time_ms(now_ms)
	var first: TankSnapshot = _snapshots[0]
	if render_ms <= float(first.sent_ms):
		# Not due yet (the first 100 ms after a snap): hold the snapshot's pose, at rest — on its carrier too, if it has
		# one (it holds its place on that tank's roof).
		out.copy_pose_from(first)
		out.linear_velocity = Vector3.ZERO
		out.angular_velocity = Vector3.ZERO
		out.turret_rate = 0.0
		out.carrier_linear_velocity = Vector3.ZERO
		out.carrier_angular_velocity = Vector3.ZERO
		return true
	var index: int = 0
	for candidate: int in range(count - 1, -1, -1):
		if float(_snapshots[candidate].sent_ms) <= render_ms:
			index = candidate
			break
	if index >= count - 1:
		_extrapolate(_snapshots[count - 1], render_ms - float(_snapshots[count - 1].sent_ms), out)
		return true
	_interpolate(_snapshots[index], _snapshots[index + 1], render_ms, out)
	return true


## Fills [param out] with the tank's pose NOW rather than as it is drawn — the newest snapshot moved on by its own
## velocities to the receiver clock [param now_ms], with no render delay — and returns true; false, leaving [param out]
## alone, while the buffer is empty. Past [constant EXTRAPOLATION_CAP_MS] it holds, at rest, exactly as
## [method sample] does.
##
## This is the pose a tank-versus-tank contact is resolved against (docs/PHYSICS_SPEC.md "Tank-versus-tank contact";
## [method RemoteTank.get_contact_bodies]): the reference collides with a remote tank's local body, which each packet
## pulls toward the latest state and the local simulation carries forward from there (client-to-original
## TankModel.as:543-591), i.e. about one path latency behind its owner — not the drawn pose, which is
## [constant RENDER_DELAY_MS] further back. The drawn pose stays [method sample].
func sample_present(now_ms: float, out: TankSnapshot) -> bool:
	var last: TankSnapshot = newest()
	if last == null:
		return false
	var overrun: float = newest_overrun_ms(now_ms)
	_extrapolate(last, overrun, out)
	if overrun < 0.0:
		# An instant just before the newest stamp (a contact samples one step back, and a packet can be that fresh): carried
		# back by the same velocity, so the pose never runs ahead of the instant it is asked for.
		out.origin = last.origin + last.linear_velocity * (overrun * 0.001)
	return true


## How far the receiver clock [param now_ms], in the sender's time base, is past the newest snapshot's own stamp,
## milliseconds (0 while the buffer is empty). Past [constant EXTRAPOLATION_CAP_MS] the stream is silent: the present
## pose ([method sample_present]) is held; past [constant MAX_GAP_MS] the stream is broken and a contact treats the tank
## as immovable ([method RemoteTank.is_contact_movable]).
func newest_overrun_ms(now_ms: float) -> float:
	var last: TankSnapshot = newest()
	if last == null:
		return 0.0
	return (now_ms - _offset_ms) - float(last.sent_ms)


## True exactly once after a snap push, then false until the next one. The caller answers it by
## teleporting the tank (and resetting its physics interpolation) to [method newest].
func take_snap() -> bool:
	var pending: bool = _snap_pending
	_snap_pending = false
	return pending


func is_snap_pending() -> bool:
	return _snap_pending


func is_empty() -> bool:
	return _snapshots.is_empty()


func size() -> int:
	return _snapshots.size()


## The most recent snapshot kept, or null while the buffer is empty.
func newest() -> TankSnapshot:
	return _snapshots.back() if not _snapshots.is_empty() else null


## The clock offset as aligned so far, milliseconds (receiver clock minus sender clock).
func offset_ms() -> float:
	return _offset_ms


func clear() -> void:
	_snapshots.clear()
	_differences.clear()
	_snap_pending = false
	_last_seq = -1
	_offset_ms = 0.0


## Cubic Hermite position between [param a] and [param b] at [param render_ms] (sender clock). The
## tangents are the snapshots' own linear velocities scaled by the span, so a tank that was measured
## doing 8 m/s passes through both packets at 8 m/s and never cuts a corner.
func _interpolate(a: TankSnapshot, b: TankSnapshot, render_ms: float, out: TankSnapshot) -> void:
	var span_ms: float = float(b.sent_ms) - float(a.sent_ms)
	if span_ms <= 0.0:
		out.copy_pose_from(b)
		return
	var u: float = clampf((render_ms - float(a.sent_ms)) / span_ms, 0.0, 1.0)
	var h: float = span_ms * 0.001
	var u2: float = u * u
	var u3: float = u2 * u
	var h00: float = 2.0 * u3 - 3.0 * u2 + 1.0
	var h10: float = u3 - 2.0 * u2 + u
	var h01: float = -2.0 * u3 + 3.0 * u2
	var h11: float = u3 - u2
	out.origin = a.origin * h00 + a.linear_velocity * (h10 * h) + b.origin * h01 + b.linear_velocity * (h11 * h)
	out.orientation = a.orientation.slerp(b.orientation, u)
	out.linear_velocity = a.linear_velocity.lerp(b.linear_velocity, u)
	out.angular_velocity = a.angular_velocity.lerp(b.angular_velocity, u)
	out.turret_yaw = lerp_angle(a.turret_yaw, b.turret_yaw, u)
	out.turret_rate = lerpf(a.turret_rate, b.turret_rate, u)
	out.throttle = a.throttle
	out.steer = a.steer
	out.incarnation = a.incarnation
	# The carrier-relative pose (docs/RSC_PORT_SPEC.md §6.2 R6), interpolated IN THE CARRIER'S FRAME by the same rules
	# as the world pose: Hermite on the place with the relative velocities as tangents, slerp, lerp. Only between two
	# states on the same carrier; a state that leaves its carrier (or changes it) is sent at once
	# ([TankStateSender], `Bez.as:140-150`), so until then the tank is still on the earlier state's carrier, carried on by
	# that state's own relative velocity, and a state that mounts one is on none until it is reached. ASSUMPTION, all of
	# it (RSC has no such frame).
	if a.carrier_id.is_empty():
		out.clear_carrier()
	elif a.carrier_id == b.carrier_id:
		out.carrier_id = a.carrier_id
		out.carrier_origin = a.carrier_origin * h00 + a.carrier_linear_velocity * (h10 * h) + b.carrier_origin * h01 \
			+ b.carrier_linear_velocity * (h11 * h)
		out.carrier_orientation = a.carrier_orientation.slerp(b.carrier_orientation, u)
		out.carrier_linear_velocity = a.carrier_linear_velocity.lerp(b.carrier_linear_velocity, u)
		out.carrier_angular_velocity = a.carrier_angular_velocity.lerp(b.carrier_angular_velocity, u)
	else:
		_extrapolate_carrier(a, render_ms - float(a.sent_ms), out)


## Past the newest snapshot [param last]: keep moving on its velocities for at most
## [constant EXTRAPOLATION_CAP_MS], then stand still. [param overrun_ms] is how far the render clock
## is past it.
func _extrapolate(last: TankSnapshot, overrun_ms: float, out: TankSnapshot) -> void:
	var seconds: float = minf(maxf(overrun_ms, 0.0), EXTRAPOLATION_CAP_MS) * 0.001
	out.copy_pose_from(last)
	out.origin = last.origin + last.linear_velocity * seconds
	var spin: float = last.angular_velocity.length() * seconds
	if spin > 0.000001:
		out.orientation = (Quaternion(last.angular_velocity.normalized(), spin) * last.orientation).normalized()
	out.turret_yaw = wrapf(last.turret_yaw + last.turret_rate * seconds, -PI, PI)
	_extrapolate_carrier(last, overrun_ms, out)
	if overrun_ms > EXTRAPOLATION_CAP_MS:
		out.linear_velocity = Vector3.ZERO
		out.angular_velocity = Vector3.ZERO
		out.turret_rate = 0.0


## The carrier-relative pose of [param last] carried on by its own relative velocities for [param overrun_ms], by the
## rule of [method _extrapolate]: at most [constant EXTRAPOLATION_CAP_MS], then it holds its place on the carrier, at
## rest in that frame — so a rider whose stream falls silent stays where it stood on the roof and goes on with its
## carrier, where its world pose alone would leave it standing in the road. None when [param last] has no carrier.
func _extrapolate_carrier(last: TankSnapshot, overrun_ms: float, out: TankSnapshot) -> void:
	if last.carrier_id.is_empty():
		out.clear_carrier()
		return
	var seconds: float = minf(maxf(overrun_ms, 0.0), EXTRAPOLATION_CAP_MS) * 0.001
	out.carrier_id = last.carrier_id
	out.carrier_origin = last.carrier_origin + last.carrier_linear_velocity * seconds
	out.carrier_orientation = last.carrier_orientation
	var spin: float = last.carrier_angular_velocity.length() * seconds
	if spin > 0.000001:
		out.carrier_orientation = (Quaternion(last.carrier_angular_velocity.normalized(), spin) * last.carrier_orientation).normalized()
	out.carrier_linear_velocity = last.carrier_linear_velocity
	out.carrier_angular_velocity = last.carrier_angular_velocity
	if overrun_ms > EXTRAPOLATION_CAP_MS:
		out.carrier_linear_velocity = Vector3.ZERO
		out.carrier_angular_velocity = Vector3.ZERO
