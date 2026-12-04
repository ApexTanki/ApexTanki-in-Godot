class_name ClassicFollowCamera
extends RefCounted
## ProTLVK Game.swf FollowCameraController, converted from centimetres/Z-up
## to metres/Y-up. Source: the decompiled Game.swf's
## alternativa/tanks/camera/FollowCameraController.as, plus Tank.as:472.
## The caller owns collision queries, persistence and the Camera3D node.
## Geometry follows the source; follow dynamics use analytic time integration
## to keep motion consistent when render cadence changes.
##
## One deliberate departure (owner request of 2026-10-13, docs/CONTROLS_SPEC.md §3.4): in mouse mode the
## camera does not chase the mouse look, it IS the mouse look on every frame — see [method step]. That is the MOUSE's
## alone: the camera-height keys (Q / E by default) and the wheel keep their acceleration in mouse mode too (owner
## request of 2026-10-15) — the height they set is eased at HEIGHT_EASE_GAIN, see [method _ease_height].

const DEFAULT_RELATIVE_HEIGHT: float = 0.2
const HEIGHT_RATE: float = 0.7
const MAX_DELTA: float = 0.1
const COLLIDER_RADIUS: float = 0.5
const COLLISION_CLEARANCE: float = 0.001
const MIN_REACH: float = 3.0
const POSITION_GAIN: float = 5.0
## The camera-height keys' own gain in mouse mode (owner request of 2026-10-15: at the eye's 5 the acceleration was "very
## heavy"): the height the keys set runs after the asked one with a time constant of 1 / 12 s, so a held key trails by
## rate / gain = 0.7 / 12 = 0.058 of the range instead of 0.14 and reaches its full speed in about a fifth of a second.
## A look, not a source number; the keyboard camera keeps the source's 5 on the eye.
const HEIGHT_EASE_GAIN: float = 12.0
const TURRET_ANGLE_GAIN: float = 3.0
## The source's angular gain while the camera follows the mouse (FollowCameraController.as:50-51). No
## mouse movement goes through it any more: it only runs out what a view still differs by when the mouse
## look takes it over (a keyboard camera that was trailing, the respawn's fly camera).
const MOUSE_ANGLE_GAIN: float = 9.0
## A handed-over angle this small is dropped, so that the camera ends ON the mouse look instead of
## approaching it for ever: a thousandth of a pixel.
const MOUSE_ANGLE_EPSILON: float = 0.000001
const VIEW_PITCH_BIAS: float = PI / 18.0
const MIN_CORRECTION_PITCH: float = PI / 36.0
const TARGET_HEIGHT: float = 0.1
## A height this close to the one the keys asked for has arrived (a thousandth of the camera's whole height range).
const HEIGHT_EPSILON: float = 0.0001
const CURVE_0: Vector2 = Vector2(1.45, 5.45)
const CURVE_1: Vector2 = Vector2(9.30, 13.95)
const CURVE_2: Vector2 = Vector2(22.45, 15.65)
const CURVE_3: Vector2 = Vector2(31.05, 7.60)

var pitch_correction_enabled: bool = true
## Smoothed camera eye in world metres; it lags desired_position by the source gain
## (in mouse mode: only by what the pivot itself travels).
var eye_position: Vector3 = Vector3.ZERO
var look_pitch_radians: float = 0.0
var yaw_radians: float = 0.0
## Reach to the collision-resolved target eye, before eye_position smoothing.
var actual_reach: float = 0.0
var nominal_reach: float = 0.0
## Distance along the initial sweep / nominal reach, before upward recovery. In mouse mode it is the
## arm's own: the sweep's at once where that is shorter, growing back to it where the sweep lets the
## arm out again ([method _arm_fraction]).
var collision_fraction: float = 1.0
var desired_position: Vector3 = Vector3.ZERO
var desired_pitch_radians: float = 0.0

## The height the camera keys / wheel asked for (0 low .. 1 high): what is saved and what get_relative_height() says.
var _relative_height: float = DEFAULT_RELATIVE_HEIGHT
## The height the view is at: _relative_height itself except in mouse mode, where it runs after it with the
## keyboard camera's own acceleration (the eye's lag cannot do it there: it is the pivot's alone in mouse mode).
var _shown_height: float = DEFAULT_RELATIVE_HEIGHT
## _relative_height as the last step saw it: the closed form of the ease needs how far the target moved since.
var _height_seen: float = DEFAULT_RELATIVE_HEIGHT
var _mouse_look_shift: float = 0.0
var _initialized: bool = false
var _target_yaw: float = 0.0
## The pivot the last target was resolved around: mouse mode lags its travel and nothing else.
var _pivot: Vector3 = Vector3.ZERO
## What the sweep itself last found free, as a fraction of the nominal reach: what collision_fraction
## grows back to in mouse mode.
var _swept_fraction: float = 1.0


## Puts the camera AT the height at once (a setting loaded, a pitch set by a tool, a spawn): no ease.
func set_relative_height(value: float) -> void:
	_relative_height = clampf(value, 0.0, 1.0)
	_shown_height = _relative_height
	_height_seen = _relative_height
	nominal_reach = get_nominal_offset().length()


func get_relative_height() -> float:
	return _relative_height


## +1 raises, -1 lowers. Both held is supplied as0 by the input owner. Moves the height the keys ask for at the
## source's constant rate; the view gets there in [method step] (eased in mouse mode, the eye's lag does it in keyboard
## mode).
func advance_height(direction: float, delta: float) -> void:
	_relative_height = clampf(
		_relative_height + clampf(direction, -1.0, 1.0) * HEIGHT_RATE * clampf(delta, 0.0, MAX_DELTA), 0.0, 1.0)


func set_mouse_look_shift(value: float) -> void:
	_mouse_look_shift = clampf(value, -1.0, 1.0)
	nominal_reach = get_nominal_offset().length()


## x=height above turret pivot; y=horizontal distance behind it, in metres.
func get_nominal_offset() -> Vector2:
	return curve_offset(clampf(_shown_height + _mouse_look_shift * 0.1, 0.0, 1.0))


## Start or respawn without a flight from the previous tank's position.
## pivot is turret.global_position + UP*TARGET_HEIGHT; forward is target_forward().
## cast(origin, unit_direction, distance_metres, radius_metres) returns a safe
## sphere CENTRE endpoint. Physics cast_motion already includes the radius;
## apply only COLLISION_CLEARANCE additionally, never add the radius twice.
func reset(pivot: Vector3, forward: Vector3, cast: Callable = Callable()) -> Transform3D:
	_shown_height = _relative_height
	_height_seen = _relative_height
	var desired: Transform3D = _resolve_target(pivot, forward, cast)
	eye_position = desired.origin
	look_pitch_radians = desired_pitch_radians
	yaw_radians = _forward_yaw(forward)
	_target_yaw = yaw_radians
	_initialized = true
	return get_transform()


## Adopt a fly camera's current view without jumping to the live tank. Seed the
## target history separately so the next step follows normal tank movement.
func resume_from(view: Transform3D, pivot: Vector3, forward: Vector3, cast: Callable = Callable()) -> void:
	_shown_height = _relative_height
	_height_seen = _relative_height
	_resolve_target(pivot, forward, cast)
	eye_position = view.origin
	var angles: Vector3 = view.basis.get_euler()
	look_pitch_radians = angles.x
	yaw_radians = angles.y
	_target_yaw = _forward_yaw(forward)
	_initialized = true


## Advances the follow by one rendered frame. The first-order lag (POSITION_GAIN, TURRET_ANGLE_GAIN) is
## integrated exactly against a target moving linearly over the frame, so the lag is v / gain at any
## frame rate and the eye cannot overshoot.
##
## [param mouse_mode] ([param forward] is the mouse look) is NOT the source's follow at its faster gain
## but the owner's rule of 2026-10-13 (docs/CONTROLS_SPEC.md §3.4): a lag on the mouse starts slowly,
## catches up and goes on turning after the hand has stopped, which reads as acceleration. So the yaw
## and the look pitch are the target's own on this very frame, and the eye is the collision-resolved
## place for them plus the one lag that is not the mouse's — behind the PIVOT's travel, the chase feel
## of a tank driving off. Around a standing tank the camera is rigid to the mouse. Only the arm's
## LENGTH is not always the sweep's on the frame: a wall shortens it at once, but it grows back
## smoothly ([method _arm_fraction]) — never the rotation, so nothing the hand does waits for it.
func step(delta: float, pivot: Vector3, forward: Vector3, cast: Callable = Callable(), mouse_mode: bool = false) -> Transform3D:
	if not _initialized:
		return reset(pivot, forward, cast)
	var dt: float = clampf(delta, 0.0, MAX_DELTA)
	if dt <= 0.0:
		return get_transform()
	var previous_position: Vector3 = desired_position
	var previous_pitch: float = desired_pitch_radians
	var previous_yaw: float = _target_yaw
	var previous_pivot: Vector3 = _pivot
	_ease_height(dt, mouse_mode)
	var desired: Transform3D = _resolve_target(pivot, forward, cast, dt if mouse_mode else 0.0)
	_target_yaw = _forward_yaw(forward)
	var decay: float = exp(-POSITION_GAIN * dt)
	# The same closed form for both: what the eye was off its place by decays, and the travel of what it
	# follows is trailed — the whole place's behind the turret, the pivot's alone behind the mouse, so
	# that an orbit the mouse turns drags nothing. Whatever the eye was off by when mouse mode began (a
	# trailing keyboard camera, resume_from()) is in that first term and runs out without a jump.
	var travel: Vector3 = pivot - previous_pivot if mouse_mode else desired.origin - previous_position
	var velocity: Vector3 = travel / dt
	eye_position = desired.origin + (eye_position - previous_position) * decay \
		- velocity * ((1.0 - decay) / POSITION_GAIN)
	if mouse_mode:
		look_pitch_radians = _settle_angle(look_pitch_radians, previous_pitch, desired_pitch_radians, dt)
		yaw_radians = _settle_angle(yaw_radians, previous_yaw, _target_yaw, dt)
	else:
		look_pitch_radians = _follow_angle(look_pitch_radians, previous_pitch, desired_pitch_radians, TURRET_ANGLE_GAIN, dt)
		yaw_radians = _follow_angle(yaw_radians, previous_yaw, _target_yaw, TURRET_ANGLE_GAIN, dt)
	return get_transform()


## The height the view is at this frame. Keyboard mode: the height the keys asked for, and the eye's lag
## (POSITION_GAIN, in [method step]) is the acceleration. Mouse mode has no lag on the eye but the pivot's, so the
## camera-height keys' acceleration is made here, on the height itself: it runs after the asked height by a
## first-order lag at HEIGHT_EASE_GAIN, integrated exactly against a target that moved linearly over the frame (the
## eye's own closed form) — it starts quickly but not at once, trails by rate / HEIGHT_EASE_GAIN while the key is held,
## eases to a stop after it, and never overshoots. The mouse's own vertical shift is not in it: that stays exact.
func _ease_height(dt: float, mouse_mode: bool) -> void:
	if not mouse_mode:
		_shown_height = _relative_height
		_height_seen = _relative_height
		return
	var decay: float = exp(-HEIGHT_EASE_GAIN * dt)
	var velocity: float = (_relative_height - _height_seen) / dt
	var eased: float = _relative_height + (_shown_height - _height_seen) * decay \
		- velocity * ((1.0 - decay) / HEIGHT_EASE_GAIN)
	_height_seen = _relative_height
	if is_zero_approx(velocity) and absf(eased - _relative_height) < HEIGHT_EPSILON:
		eased = _relative_height
	_shown_height = clampf(eased, 0.0, 1.0)


static func _follow_angle(current: float, previous: float, target: float, gain: float, dt: float) -> float:
	var travel: float = wrapf(target - previous, -PI, PI)
	var error: float = wrapf(current - previous, -PI, PI)
	var decay: float = exp(-gain * dt)
	return wrapf(previous + travel + error * decay - travel * ((1.0 - decay) / (gain * dt)), -PI, PI)


## Mouse mode's angle: [param target] itself. What the camera was off the last target by — nothing,
## unless the mouse look has just taken the view over — runs out at MOUSE_ANGLE_GAIN on its own, so the
## target's travel since then (the mouse's) is never part of it.
static func _settle_angle(current: float, previous: float, target: float, dt: float) -> float:
	var carried: float = wrapf(current - previous, -PI, PI) * exp(-MOUSE_ANGLE_GAIN * dt)
	if absf(carried) < MOUSE_ANGLE_EPSILON:
		return target
	return wrapf(target + carried, -PI, PI)


func get_transform() -> Transform3D:
	return Transform3D(Basis.from_euler(Vector3(look_pitch_radians, yaw_radians, 0.0)), eye_position)


## [param grow_dt] > 0 (mouse mode's frame time) lets the arm grow back instead of taking the sweep's
## length at once; 0 is the source's own resolution.
func _resolve_target(pivot: Vector3, forward: Vector3, cast: Callable, grow_dt: float = 0.0) -> Transform3D:
	_pivot = pivot
	var offset: Vector2 = get_nominal_offset()
	var elevation: float = atan2(offset.x, offset.y)
	nominal_reach = offset.length()
	var flat_forward: Vector3 = Vector3(forward.x, 0.0, forward.z)
	if flat_forward.length() < 0.00001:
		# FollowCameraController uses source+X in the degenerate case too.
		flat_forward = Vector3.RIGHT
	else:
		flat_forward = flat_forward.normalized()
	var direction: Vector3 = (-flat_forward * offset.y + Vector3.UP * offset.x) / nominal_reach
	var endpoint: Vector3 = _cast_endpoint(cast, pivot, direction, nominal_reach)
	var initial_reach: float = pivot.distance_to(endpoint)
	var swept_fraction: float = initial_reach / nominal_reach
	collision_fraction = _arm_fraction(swept_fraction, grow_dt)
	_swept_fraction = swept_fraction
	if collision_fraction < swept_fraction:
		# Still growing back: the arm ends short of what the sweep found free, on the line it swept. From
		# here on it is resolved as the source resolves a sweep that got this far (rise, look pitch).
		initial_reach = collision_fraction * nominal_reach
		endpoint = pivot + direction * initial_reach
	if initial_reach < MIN_REACH:
		endpoint = _cast_endpoint(cast, endpoint, Vector3.UP, MIN_REACH - initial_reach)
	desired_position = endpoint
	actual_reach = pivot.distance_to(endpoint)
	var pitch: float = maxf(elevation - VIEW_PITCH_BIAS, 0.0)
	if collision_fraction < 1.0 and pitch >= MIN_CORRECTION_PITCH and pitch_correction_enabled:
		pitch = atan2(collision_fraction * offset.x,
			offset.x * (1.0 / tan(pitch) - (1.0 - collision_fraction) / tan(elevation)))
	desired_pitch_radians = -pitch
	return Transform3D(Basis.from_euler(Vector3(desired_pitch_radians, _forward_yaw(forward), 0.0)), endpoint)


## The arm's fraction of the nominal reach for this frame: the sweep's own, [param swept] — except in
## mouse mode ([param dt] > 0), where no lag on the eye hides a change of it any more. There a wall the
## sweep meets still shortens the arm at once, so the camera is never drawn through it longer than the
## source drew it; but where the sweep lets the arm out again (the view turned off a building, the tank
## driven past one) the arm grows back at POSITION_GAIN, by the eye's own closed form, instead of the eye
## jumping back metres in a frame. It never exceeds the sweep's, and an arm within the sweep's own
## clearance of it has arrived — which also keeps open ground, where the two only differ by rounding,
## exactly the sweep's.
func _arm_fraction(swept: float, dt: float) -> float:
	if dt <= 0.0:
		return swept
	var decay: float = exp(-POSITION_GAIN * dt)
	var grown: float = swept + (collision_fraction - _swept_fraction) * decay \
		- (swept - _swept_fraction) * ((1.0 - decay) / (POSITION_GAIN * dt))
	if (swept - grown) * nominal_reach < COLLISION_CLEARANCE:
		return swept
	return grown


static func _cast_endpoint(cast: Callable, origin: Vector3, direction: Vector3, distance: float) -> Vector3:
	if cast.is_valid():
		var result: Variant = cast.call(origin, direction, distance, COLLIDER_RADIUS)
		if result is Vector3:
			return result
	return origin + direction * distance


static func _forward_yaw(forward: Vector3) -> float:
	return atan2(-forward.x, -forward.z)


static func curve_offset(relative_height: float) -> Vector2:
	var t: float = clampf(relative_height, 0.0, 1.0)
	var u: float = 1.0 - t
	return CURVE_0 * u * u * u + CURVE_1 * 3.0 * u * u * t + CURVE_2 * 3.0 * u * t * t + CURVE_3 * t * t * t


static func pitch_for_relative_height(relative_height: float) -> float:
	var offset: Vector2 = curve_offset(relative_height)
	return -rad_to_deg(maxf(atan2(offset.x, offset.y) - VIEW_PITCH_BIAS, 0.0))


## Inverse of the unobstructed LOOK pitch in Godot degrees (negative=down).
## It is not the steeper angle from pivot to eye, which differs by10degrees.
static func relative_height_for_pitch(pitch_degrees: float) -> float:
	var wanted: float = clampf(pitch_degrees, pitch_for_relative_height(1.0), pitch_for_relative_height(0.0))
	var low: float = 0.0
	var high: float = 1.0
	for _index: int in range(40):
		var middle: float = (low + high) * 0.5
		if pitch_for_relative_height(middle) > wanted:
			low = middle
		else:
			high = middle
	return (low + high) * 0.5


## Tank.as:472: keep the camera heading defined across side rolls and inversion.
## The caller uses a rendered/interpolated turret basis when one is available.
static func target_forward(turret_basis: Basis) -> Vector3:
	var forward: Vector3 = -turret_basis.z.normalized()
	var up: Vector3 = turret_basis.y.normalized()
	var up_dot: float = clampf(up.dot(Vector3.UP), -1.0, 1.0)
	if up_dot < -0.999:
		return -forward
	var tilt_limit: float = PI / 6.0
	if up_dot < sin(tilt_limit):
		var axis: Vector3 = up.cross(Vector3.UP).normalized()
		if not axis.is_zero_approx():
			forward = forward.rotated(axis, tilt_limit - asin(up_dot))
	return forward


## Alternativa's FOV is diagonal; Camera3D's KEEP_HEIGHT FOV is vertical.
## Game CameraFovCalculator preserves a61.9275degree vertical field from4:3
## through16:9, then narrows it on ultrawide viewports using the original rule.
static func vertical_fov_degrees(viewport_size: Vector2) -> float:
	var width: float = maxf(viewport_size.x, 1.0)
	var height: float = maxf(viewport_size.y, 1.0)
	var ratio_units: float = width / (height / 9.0)
	var focal_length: float
	if ratio_units <= 12.0:
		focal_length = Vector2(width, height).length() * 0.5
	else:
		var effective_width: float = maxf(12.0, ratio_units - 4.0) * height / 9.0
		focal_length = Vector2(effective_width, height).length() * 0.5
	return rad_to_deg(2.0 * atan(height * 0.5 / focal_length))
