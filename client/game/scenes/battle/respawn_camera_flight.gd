extends RefCounted
## The respawn fly camera: TankiVerse's `FlyCameraController` (client-main
## alternativa/tanks/camera/FlyCameraController.as), in metres and Y-up (docs/BATTLE_LIFECYCLE.md "Respawn";
## owner request of 2026-09-24: TankiVerse parity, decision R1).
##
## Two phases, both driven by the SERVER's messages rather than by a timer of its own:
## - [method begin] holds the view the camera has — the reference locks the follow camera on the kill
##   (`followCameraController.setLocked(true)`, BattlefieldModel.as:1176-1179) and nothing moves it until
##   `prepare_to_spawn` arrives;
## - [method start_flight] is `prepare_to_spawn` → `BattlefieldModel.initFlyCamera` (:884-894) →
##   `FlyCameraController.init(pos, angles, CAMERA_FLY_TIME)`: a 3.0 s flight from the current view to the follow
##   view of the next spawn, after which it waits there until the tank is placed.
##
## The path is the reference's cubic Bézier whose two inner control points are the endpoints raised to
## `max(p1.y, p4.y) + FLY_HEIGHT` (FlyCameraController.as:33-37), walked with a bang-bang profile: constant
## acceleration `totalDistance × 4 / T²` (:38, :42) to the half-way point, then the same deceleration to rest at T
## (:53-66). Pitch and yaw each turn by their own shortest delta with the same profile — `AngleValues` (:94-149)
## shares the reversal instant with the distance (:53-58) — and roll is never touched (`rotateBy(x, 0, z)`, :69).
##
## Deliberate differences, both labelled:
## - DEVIATION (frame-rate independence): the reference integrates the profile frame by frame
##   (`distance += (speed + ½dv)·dt`), so its arrival and its reversal instant move with the frame rate. This uses
##   the profile's exact closed form on absolute elapsed time — `s(τ) = 2τ²` for τ ≤ ½, `1 − 2(1−τ)²` after, τ = t / T —
##   which is the limit the reference's integration converges to, and lands on the destination at exactly T.
## - DEVIATION (no NaN): with the start and the destination at the same point the reference divides 0 by 0
##   (`distance / totalDistance`, :67) and its camera becomes NaN. Here the position simply stays put while the
##   angles still turn.

## `BattlefieldModel.CAMERA_FLY_TIME` = 3000 ms (client-main alternativa/tanks/models/battlefield/BattlefieldModel.as:149).
const TRAVEL_SECONDS: float = 3.0
## `FlyCameraController.FLY_HEIGHT` = 3000 source units × 0.01 (FlyCameraController.as:13).
const FLY_HEIGHT: float = 30.0
## Below this many metres the start and the destination are the same point (see the NaN deviation above).
const SAME_POINT_EPSILON: float = 0.0001

var _active: bool = false
var _flying: bool = false
var _elapsed: float = 0.0
var _start: Transform3D = Transform3D.IDENTITY
var _destination: Transform3D = Transform3D.IDENTITY
var _view: Transform3D = Transform3D.IDENTITY
var _start_angles: Vector3 = Vector3.ZERO
var _angle_delta: Vector2 = Vector2.ZERO


## Holds [param view] — the camera is locked where it is (the kill, a round restart, the first frame of a
## battle). A running flight is dropped: a second death starts a fresh hold.
func begin(view: Transform3D) -> void:
	_start = view
	_destination = view
	_view = view
	_elapsed = 0.0
	_flying = false
	_active = true


## `prepare_to_spawn`: fly from the view the camera has NOW to [param destination] in [constant TRAVEL_SECONDS].
## Starts a hold first when none is running, so the flight always has a start.
func start_flight(destination: Transform3D) -> void:
	if not _active:
		begin(_view)
	_start = _view
	_destination = destination
	_elapsed = 0.0
	_flying = true
	var start_euler: Vector3 = _start.basis.get_euler()
	var end_euler: Vector3 = _destination.basis.get_euler()
	_start_angles = start_euler
	# AngleValues.init (:103-123): the signed delta, flipped to the other way round when it is longer than π.
	_angle_delta = Vector2(_shortest(end_euler.x - start_euler.x), _shortest(end_euler.y - start_euler.y))


## Advances the flight by [param delta] seconds and returns the camera's view. A hold, a finished flight and a
## non-positive or non-finite delta return the view unchanged.
func advance(delta: float) -> Transform3D:
	if not _active or not _flying:
		return _view
	if is_finite(delta) and delta > 0.0:
		_elapsed = minf(_elapsed + delta, TRAVEL_SECONDS)
	var tau: float = clampf(_elapsed / TRAVEL_SECONDS, 0.0, 1.0)
	if tau >= 1.0:
		_view = _destination
		return _view
	var s: float = profile(tau)
	var p1: Vector3 = _start.origin
	var p4: Vector3 = _destination.origin
	var point: Vector3 = p1
	if p1.distance_to(p4) > SAME_POINT_EPSILON:
		var p2: Vector3 = p1
		var p3: Vector3 = p4
		p2.y = maxf(p1.y, p4.y) + FLY_HEIGHT
		p3.y = p2.y
		point = bezier(s, p1, p2, p3, p4)
	# Pitch (x) and yaw (y) turn on the same profile; roll (z) stays what it was (`rotateBy(x, 0, z)`, :69).
	var angles: Vector3 = Vector3(_start_angles.x + _angle_delta.x * s, _start_angles.y + _angle_delta.y * s, _start_angles.z)
	_view = Transform3D(Basis.from_euler(angles), point)
	return _view


## The reference's bang-bang distance profile in closed form: the fraction of the path covered at [param tau]
## (0..1) of the travel time — `2τ²` accelerating, `1 − 2(1 − τ)²` decelerating (FlyCameraController.as:53-66).
static func profile(tau: float) -> float:
	var t: float = clampf(tau, 0.0, 1.0)
	if t <= 0.5:
		return 2.0 * t * t
	var rest: float = 1.0 - t
	return 1.0 - 2.0 * rest * rest


## `FlyCameraController.bezier` (:71-89): the cubic Bézier at [param t].
static func bezier(t: float, p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3) -> Vector3:
	var u: float = 1.0 - t
	return p1 * (u * u * u) + p2 * (3.0 * t * u * u) + p3 * (3.0 * t * t * u) + p4 * (t * t * t)


func get_transform() -> Transform3D:
	return _view


## True from [method begin] until [method cancel]: the camera is not following the tank.
func is_active() -> bool:
	return _active


## True while [method start_flight] has been called for the current hold.
func is_flying() -> bool:
	return _active and _flying


## True once a started flight has reached its destination (it then waits there).
func is_complete() -> bool:
	return _active and _flying and _elapsed >= TRAVEL_SECONDS


## Seconds of flight so far (0 during a hold).
func get_elapsed() -> float:
	return _elapsed


## The follow camera takes over again (`setTransparentState` → `followCameraController.activate`,
## TankModel.as:1479-1488).
func cancel() -> void:
	_active = false
	_flying = false


static func _shortest(angle: float) -> float:
	return wrapf(angle, -PI, PI)
