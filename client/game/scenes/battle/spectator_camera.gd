class_name SpectatorCamera
extends Node3D
## The admin spectator's camera (spectator mode, 0.2.1; docs/BATTLE_SPEC.md §8.9, docs/CONTROLS_SPEC.md §5): a Node3D that
## carries a Camera3D child and moves itself — the free "flight" / "walk" camera of the reference's spectator, its follow
## of one tank, ten bookmarks and the spectator's toggle keys. Ported from, with these abbreviations:
## - TV = TankiVerse-main/client-main/src/logic/test/spectator/: SpectatorCameraController.as (the smoothing, the mouse
##   drag, the arrows, Space and H), UserInputImpl.as (the key table), FlightMovement.as and WalkMovement.as (the two
##   displacements), PlayerCamera.as (F / R / B / U and the Left / Right cycle), BookmarksHandler.as (0-9 and Ctrl),
##   with alternativa/tanks/camera/CameraBookmark.as and CameraBookmarks.as;
## - ORIG = TankiVerse-main/client-to-original/AS3 Scripts (game-2e133057ccf50e6661089d4554d4a476.swf)/alternativa/tanks/:
##   camera/controllers/spectator/SpectatorCameraController.as (adds cam_smooth_dec and cam_dec with the I key, and the
##   pitch clamp), camera/controllers/spectator/PlayerCamera.as (the true-nearest rule), SpectatorSupport.as (the input
##   lock, a bookmark unfocuses), models/battle/battlefield/BattlefieldModel.as:151, :655-663 (the start pose),
##   SpectatorFogToggleSupport.as:21-29 (F8), models/statistics/SpectatorScreenLayouts.as:39 (Backslash);
## - the name plates' key is TV logic/test/usertitles/SpectatorUserTitlesRender.as:35-41 (keyCode 220 = Backslash).
##
## Units: Godot metres and radians, Y up (TankiSpace: a Tanki (x, y, z) is Godot (x, z, −y); a rotation about Tanki Z is
## the same angle about Godot Y). The reference camera's `rotationX` is an Alternativa pitch — 0 looks up, −π/2 level,
## −π down — so Godot's pitch is `rotationX + π/2` and the ORIG clamp `[−π, 0]` (SCC.as:100, :110) is `[−π/2, π/2]`.
##
## Every frame ([method advance], from _process): the held keys move the TARGET position (flight: along the camera's own
## axes; walk: flat along the yaw, Q / E straight up and down) at 13 m/s, ×4 with Shift (×0.33 once I inverted it); the
## left-button drag or the arrows move the target rotation; then the CAMERA closes a tenth of the gap to the target each
## reference frame (`cam_smooth` 0.1; 0.025 while inverted, `cam_smooth_dec`), the rotation through an accumulated delta
## that is consumed the same way (TV SCC.as:104-167; ORIG :81-145). DEVIATION D-SMOOTH: the reference multiplies by 0.1
## every Flash frame at the display's rate or 60 (TV Game.as:232); here the per-frame factor is
## `1 − pow(1 − 0.1, delta × 60)`, the same curve at every frame rate (the reasoning of respawn_camera_flight.gd).
##
## Following (F / R / B, Left / Right, U): the reference hands the camera to its follow controller on an ACTIVE tank
## (TankSpawnState.ACTIVE — alive and not a spawn phantom, TV PlayerCamera.as:139-141; ORIG :149-151) and back to the
## free camera from wherever the follow left it (`setPositionFromCamera`, TV :154-164). Here that is [ClassicFollowCamera]
## on the tank's DRAWN turret mount (`RemoteTank.get_turret_transform_interpolated()`, the pivot and forward of
## `player_tank.gd _apply_camera_arm`), at the player's saved camera height (`SettingsStore.KEY_CAMERA_PITCH`) and with the
## tank camera's own sphere sweep (`PlayerTank.RAY_COLLISION_MASK`, the followed body excluded). ASSUMPTION A-FOLLOWEASE: the
## follow EASES from the free pose (`resume_from`, the respawn hand-over's rule) where the reference's controller switch
## is a cut. ASSUMPTION A-NEAREST: F / R / B take the TRUE nearest ACTIVE tank by distance from the camera among all tanks
## (ORIG PlayerCamera.as:118-141); TV's :102-132 `break`s on the first match and F searches team NONE only — not ported.
## The keys are TV's plain F / R / B / U (PlayerCamera.as:70-85); ORIG wants Ctrl with them (:80-95) — not ported.
##
## CAMERA MODES (owner request of 2026-10-06): three modes, FREE by default, cycled by C (Free → Focus → Cinematic → Free).
## - FREE is everything above: the flight / walk camera, Space toggles flight / walk.
## - FOCUS is the follow above made the real player's camera: [ClassicFollowCamera] on the chosen player's turret mount at the
##   player's saved camera pitch, with the player's own camera-height keys (`camera_up` / `camera_down`, InputBindings) and the
##   mouse wheel, as `player_tank._advance_camera_pitch` reads them (not saved: a spectator's change is for this view only).
##   ASSUMPTION A-HOLD: it does NOT drop to Free when its target dies (the reference's PlayerCamera does, TV :52-58): it holds the
##   wreck, as the player's own camera does, and goes on after the respawn; a target that LEFT the battle is replaced by the
##   nearest ACTIVE tank, or the camera goes Free when there is none.
## - CINEMATIC is automatic and takes no manual control: a spring-damped rig for montages (a parkour run, a chase) that keeps
##   the watched tank framed from 15-17 m away, slowly and smoothly — position through a critically damped smooth_damp (1.4 s,
##   at most [constant CINEMATIC_MAX_SPEED] m/s), the look-at point through another (0.6 s) led by the tank's velocity, a new shot
##   (far chase, orbit, side track, high crane) every [constant CINEMATIC_SHOT_SECONDS] s blended over 5 s, a field of view that
##   widens a few degrees with speed, and the tank camera's sphere sweep so a wall never sits between the camera and its tank.
## - The watched player changes with Space (the next ACTIVE tank of either team in roster order, in Focus and Cinematic) or by
##   clicking any player's name plate (any mode; from Free it starts Focus on that player) — the plates' hit test is
##   [method set_plate_hit_test]'s Callable.
## C does nothing when there is no ACTIVE tank to watch.
##
## The keys are the fixed `spectator_*` actions of project.godot [input] (DECISION S-KEYS, docs/CONTROLS_SPEC.md §5): the
## reference hard-codes them (UserInputImpl.as:34-44) and they cannot join InputBindings.ACTIONS because W / S / A / D,
## the arrows, Space and the digits already belong to the driving, fire and supply actions, which the CONTROLS page forbids
## sharing. [method ensure_actions] adds any missing one at runtime. Held keys are polled from Input; the discrete keys
## and the mouse arrive in _unhandled_input, so a HUD control that took the click keeps it.
##
## Input lock: while the battle screen's `controls_allowed` callable says no (the chat, a dialog, the results — the
## reference's BattleInputService lock, ORIG SpectatorSupport.as:41-58, TV SCC.as:184-188 `userInput.reset()`) the held
## keys read as released, the drag is dropped, the discrete keys do nothing and the camera only finishes its glide.
##
## Owned by BattleScreen's spectator branch: `setup(...)`, `activate_at_start()` once the map bounds are known, then
## `make_current()` in place of the tank camera. It never touches the network.

## The HUD was hidden ([param hidden] true) or shown again with H (TV SCC.as:215-218 `Main.contentUILayer.visible`):
## BattleScreen hides %Hud. While hidden the Tab scoreboard is unavailable too (it lives on the HUD).
signal hud_toggle_requested(hidden: bool)
## The name plates were switched off ([param shown] false) or on with Backslash (SpectatorUserTitlesRender.as:35-41):
## BattleScreen calls `BattleUserTitles.set_titles_shown(shown)`.
signal titles_toggle_requested(shown: bool)
## The followed player changed: a player id, or "" when the camera is free again.
signal follow_changed(player_id: String)
## The camera mode changed (a [enum CameraMode] value): C, a plate click from Free, F / R / B, U, or a target lost.
signal camera_mode_changed(mode: int)

## The three camera modes (see CAMERA MODES above).
enum CameraMode { FREE, FOCUS, CINEMATIC }

## `cam_smooth` (TV SCC.as:29; ORIG :28): the share of the remaining gap closed per reference frame.
const SMOOTH: float = 0.1
## `cam_smooth_dec` (ORIG SCC.as:29): the share while the acceleration is inverted (I).
const SMOOTH_DECELERATED: float = 0.025
## The Flash frame the smoothing was tuned at (TV Game.as:232: the display's refresh rate or 60) — DEVIATION D-SMOOTH.
const REFERENCE_FRAME_RATE: float = 60.0
## `m_pitch` / `m_yaw` (TV SCC.as:30-31; ORIG :30-31), radians per pixel of drag.
const MOUSE_PITCH: float = -0.006
const MOUSE_YAW: float = -0.006
## `cam_spd` 1300 units/s (TV SCC.as:32) = 13 m/s.
const SPEED: float = 13.0
## `cam_acc` (TV SCC.as:33): Shift multiplies the speed by it.
const ACCELERATION: float = 4.0
## `cam_dec` (ORIG SCC.as:34): Shift multiplies by it instead once I inverted the acceleration.
const DECELERATION: float = 0.33
## `yaw_speed` / `pitch_speed` (TV SCC.as:34-35), rad/s on the arrows.
const YAW_SPEED: float = 1.0
const PITCH_SPEED: float = 1.0
## ORIG SCC.as:100, :110 clamp the Alternativa pitch to [−π, 0]: straight down .. straight up.
const PITCH_MIN: float = -PI / 2.0
const PITCH_MAX: float = PI / 2.0
## `SPECTATOR_ADDITIONAL_HEIGHT` 5000 (ORIG BattlefieldModel.as:151) = 50 m over the map's top.
const START_HEIGHT: float = 50.0
## `new CameraBookmarks(10)` (TV BookmarksHandler.as:17).
const BOOKMARK_COUNT: int = 10
## [method get_mode] values: the two MovementMethods (TV SCC.as:62).
const MODE_FLIGHT: String = "flight"
const MODE_WALK: String = "walk"
## The tank camera's lens (player_tank.tscn Camera3D: near 0.4, far 2500; the vertical FOV of ClassicFollowCamera).
const CAMERA_NEAR: float = 0.4
const CAMERA_FAR: float = 2500.0
## project.godot [input]: every spectator action ships with this deadzone (the table's, InputBindings.ACTION_DEADZONE).
const ACTION_DEADZONE: float = 0.5

## The actions (project.godot [input]; docs/CONTROLS_SPEC.md §5).
const ACTION_FORWARD: StringName = &"spectator_forward"
const ACTION_BACK: StringName = &"spectator_back"
const ACTION_LEFT: StringName = &"spectator_left"
const ACTION_RIGHT: StringName = &"spectator_right"
const ACTION_DOWN: StringName = &"spectator_down"
const ACTION_UP: StringName = &"spectator_up"
const ACTION_ACCELERATE: StringName = &"spectator_accelerate"
const ACTION_YAW_LEFT: StringName = &"spectator_yaw_left"
const ACTION_YAW_RIGHT: StringName = &"spectator_yaw_right"
const ACTION_PITCH_UP: StringName = &"spectator_pitch_up"
const ACTION_PITCH_DOWN: StringName = &"spectator_pitch_down"
const ACTION_TOGGLE_WALK: StringName = &"spectator_toggle_walk"
const ACTION_INVERT_ACCELERATION: StringName = &"spectator_invert_acceleration"
const ACTION_TOGGLE_HUD: StringName = &"spectator_toggle_hud"
const ACTION_FOLLOW_ANY: StringName = &"spectator_follow_any"
const ACTION_FOLLOW_RED: StringName = &"spectator_follow_red"
const ACTION_FOLLOW_BLUE: StringName = &"spectator_follow_blue"
const ACTION_UNFOLLOW: StringName = &"spectator_unfollow"
const ACTION_TOGGLE_TITLES: StringName = &"spectator_toggle_titles"
const ACTION_TOGGLE_FOG: StringName = &"spectator_toggle_fog"
const ACTION_CYCLE_MODE: StringName = &"spectator_cycle_mode"
## `spectator_bookmark_0` .. `_9`, by bookmark number.
const ACTION_BOOKMARKS: Array[StringName] = [&"spectator_bookmark_0", &"spectator_bookmark_1", &"spectator_bookmark_2",
	&"spectator_bookmark_3", &"spectator_bookmark_4", &"spectator_bookmark_5", &"spectator_bookmark_6",
	&"spectator_bookmark_7", &"spectator_bookmark_8", &"spectator_bookmark_9"]
## Action → physical key: the reference's table. W / S / A / D / Q / E / Shift / the arrows: TV UserInputImpl.as:34-44;
## Space: TV SCC.as:211-214; I: ORIG SCC.as:187-190; H: TV SCC.as:215-218; F / R / B / U: TV PlayerCamera.as:70-85;
## 0-9 (Ctrl saves): TV BookmarksHandler.as:26-39, :44-55; Backslash (keyCode 220): SpectatorUserTitlesRender.as:37 and
## ORIG SpectatorScreenLayouts.as:39; F8: ORIG SpectatorFogToggleSupport.as:21.
const KEYS: Dictionary[StringName, int] = {
	ACTION_FORWARD: KEY_W,
	ACTION_BACK: KEY_S,
	ACTION_LEFT: KEY_A,
	ACTION_RIGHT: KEY_D,
	ACTION_DOWN: KEY_Q,
	ACTION_UP: KEY_E,
	ACTION_ACCELERATE: KEY_SHIFT,
	ACTION_YAW_LEFT: KEY_LEFT,
	ACTION_YAW_RIGHT: KEY_RIGHT,
	ACTION_PITCH_UP: KEY_UP,
	ACTION_PITCH_DOWN: KEY_DOWN,
	ACTION_TOGGLE_WALK: KEY_SPACE,
	ACTION_INVERT_ACCELERATION: KEY_I,
	ACTION_TOGGLE_HUD: KEY_H,
	ACTION_FOLLOW_ANY: KEY_F,
	ACTION_FOLLOW_RED: KEY_R,
	ACTION_FOLLOW_BLUE: KEY_B,
	ACTION_UNFOLLOW: KEY_U,
	&"spectator_bookmark_0": KEY_0,
	&"spectator_bookmark_1": KEY_1,
	&"spectator_bookmark_2": KEY_2,
	&"spectator_bookmark_3": KEY_3,
	&"spectator_bookmark_4": KEY_4,
	&"spectator_bookmark_5": KEY_5,
	&"spectator_bookmark_6": KEY_6,
	&"spectator_bookmark_7": KEY_7,
	&"spectator_bookmark_8": KEY_8,
	&"spectator_bookmark_9": KEY_9,
	ACTION_TOGGLE_TITLES: KEY_BACKSLASH,
	ACTION_TOGGLE_FOG: KEY_F8,
	ACTION_CYCLE_MODE: KEY_C,
}

## The Cinematic rig (all of it the port's own, tuned by tools/spectator_camera_check.gd's 40 s run): the camera's speed cap, the
## smoothing times of its position and of its look-at point, how far ahead of a moving tank it looks, the seconds a shot lasts and
## the seconds a change of shot is blended over, the field of view it may add at CINEMATIC_FOV_SPEED m/s, and the look-at height
## above the tank's turret mount.
const CINEMATIC_MAX_SPEED: float = 22.0
const CINEMATIC_POSITION_TIME: float = 1.4
const CINEMATIC_LOOK_TIME: float = 0.6
const CINEMATIC_LEAD_SECONDS: float = 0.6
const CINEMATIC_LEAD_MAX: float = 5.0
const CINEMATIC_SHOT_SECONDS: float = 12.0
const CINEMATIC_BLEND_SECONDS: float = 5.0
const CINEMATIC_FOV_EXTRA_MAX: float = 4.0
const CINEMATIC_FOV_SPEED: float = 20.0
const CINEMATIC_LOOK_HEIGHT: float = 1.3
const CINEMATIC_MIN_REACH: float = 4.0
## The tank's velocity is the way it moved over this many seconds.
const CINEMATIC_VELOCITY_WINDOW: float = 0.3
## Shot offsets in the tank's heading frame (x right, y up, z back), metres: 0 far chase, 1 orbit (turns at CINEMATIC_ORBIT_RATE
## rad/s), 2 side track (alternating sides), 3 high crane.
const CINEMATIC_SHOTS: Array[Vector3] = [Vector3(0.0, 6.5, 17.0), Vector3(0.0, 5.5, 16.0), Vector3(15.0, 4.2, 3.0), Vector3(0.0, 14.0, 11.0)]
const CINEMATIC_ORBIT_RATE: float = 0.09
## Mouse wheel while Focus: the player's own wheel handling (`add_camera_wheel`: a notch is 3 × 2 units of 1/60 s of camera key).
const WHEEL_NOTCH_SECONDS: float = 6.0 / 60.0


## `UserInputImpl` (TV UserInputImpl.as:46-91): the held keys as directions, read once per frame.
class InputState:
	extends RefCounted
	## `getForwardDirection` = forward − back.
	var forward: int = 0
	## `getSideDirection` = right − left.
	var side: int = 0
	## `getVerticalDirection` = up − down.
	var vertical: int = 0
	## `isAccelerated`.
	var accelerated: bool = false
	## `getYawDirection` = left − right; `getPitchDirection` = up − down.
	var yaw: int = 0
	var pitch: int = 0
	## `isRotating`: any of the four arrow bits.
	var rotating: bool = false

	## `reset` (:92-95).
	func reset() -> void:
		forward = 0
		side = 0
		vertical = 0
		accelerated = false
		yaw = 0
		pitch = 0
		rotating = false

	func to_dictionary() -> Dictionary:
		return {"forward": forward, "side": side, "vertical": vertical, "accelerated": accelerated, "yaw": yaw,
			"pitch": pitch, "rotating": rotating}


var _camera: Camera3D
## BattleScreen's lock predicate (`_controls_allowed`); an invalid Callable means "always allowed".
var _controls_allowed: Callable = Callable()
## `(player_id: String) -> Node3D`: the RemoteTank of a player, null when it left or is not built.
var _tank_lookup: Callable = Callable()
## `() -> Array`: every remote tank built now (any life state), in roster order.
var _roster_lookup: Callable = Callable()
var _hud: Control = null
var _environment: Environment = null
var _map_bounds: AABB = AABB()
## The camera's pose — the reference's GameCamera, smoothed toward the targets below.
var _view_position: Vector3 = Vector3.ZERO
var _view_pitch: float = 0.0
var _view_yaw: float = 0.0
## The controller's `position` / `rotation` targets and `rotationDelta` (x pitch, y yaw).
var _target_position: Vector3 = Vector3.ZERO
var _target_pitch: float = 0.0
var _target_yaw: float = 0.0
var _rotation_delta: Vector2 = Vector2.ZERO
var _input_state: InputState = InputState.new()
var _walk: bool = false
var _inverted: bool = false
## The mouse drag: `mouseDown`, `mouseDownX/Y`, `startCameraRotationX/Z` and the live mouse position.
var _mouse_down: bool = false
var _mouse_down_position: Vector2 = Vector2.ZERO
var _mouse_position: Vector2 = Vector2.ZERO
var _start_pitch: float = 0.0
var _start_yaw: float = 0.0
## Ten `{ position: Vector3, pitch: float, yaw: float }`, {} while unsaved (per battle screen, like the reference's).
var _bookmarks: Array[Dictionary] = []
var _followed_id: String = ""
var _followed_node: Node3D = null
var _follow: ClassicFollowCamera = ClassicFollowCamera.new()
var _sweep_query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
var _sweep_sphere: SphereShape3D = SphereShape3D.new()
var _hud_hidden: bool = false
var _titles_shown: bool = true
var _camera_mode: int = CameraMode.FREE
## BattleScreen's name plate hit test: `(position: Vector2) -> String` (a player id, "" for none).
var _plate_hit: Callable = Callable()
## The queued mouse wheel of a Focus camera, seconds of camera-height key (negative raises).
var _wheel_seconds: float = 0.0
## The Cinematic rig: the camera's smoothed position and velocity, the smoothed look-at point and its velocity, the shot on show,
## the seconds it has run, the offset blended away from, the seconds of blend left, the orbit angle, the side of the side track, and the
## tank's last place (for its velocity).
var _cine_position: Vector3 = Vector3.ZERO
var _cine_velocity: Vector3 = Vector3.ZERO
var _cine_look: Vector3 = Vector3.ZERO
var _cine_look_velocity: Vector3 = Vector3.ZERO
var _cine_shot: int = 0
var _cine_shot_time: float = 0.0
var _cine_from_offset: Vector3 = Vector3.ZERO
var _cine_blend_left: float = 0.0
var _cine_orbit: float = 0.0
var _cine_side: float = 1.0
var _cine_last_tank_position: Vector3 = Vector3.ZERO
var _cine_tank_velocity: Vector3 = Vector3.ZERO
var _cine_fov_extra: float = 0.0
var _cine_blended_offset: Vector3 = Vector3.ZERO
var _cine_clock: float = 0.0
var _cine_history: Array[Vector4] = []


func _init() -> void:
	name = "SpectatorCamera"
	_camera = Camera3D.new()
	_camera.name = "Camera"
	_camera.near = CAMERA_NEAR
	_camera.far = CAMERA_FAR
	add_child(_camera)
	for _index: int in range(BOOKMARK_COUNT):
		_bookmarks.append({})
	_sweep_query.shape = _sweep_sphere
	_sweep_query.collision_mask = PlayerTank.RAY_COLLISION_MASK
	_sweep_query.collide_with_areas = false
	_sweep_query.collide_with_bodies = true


func _ready() -> void:
	ensure_actions()
	_apply_view()


func _process(delta: float) -> void:
	advance(delta)


func _notification(what: int) -> void:
	# The reference releases the drag with its listeners; a window that loses the focus loses the button's release.
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_release_mouse_look()


## Adds every `spectator_*` action project.godot lacks, with its physical key (the runtime twin of
## InputBindings.apply_to_input_map for the table it does not own).
static func ensure_actions() -> void:
	for action: StringName in KEYS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, ACTION_DEADZONE)
		var event: InputEventKey = InputEventKey.new()
		event.physical_keycode = KEYS[action] as Key
		InputMap.action_add_event(action, event)


# --- Setup (BattleScreen) ----------------------------------------------------------------------------------------------


## Wires the camera into the battle screen. [param controls_allowed] `() -> bool` is the input lock; [param tank_lookup]
## `(player_id: String) -> Node3D` finds a player's RemoteTank (null = gone); [param roster_lookup] `() -> Array` lists
## every remote tank built now; [param map_bounds] is the map's AABB in Godot metres for [method activate_at_start]
## (`MapData.ground_bounds(units_to_meters)` — ASSUMPTION A-BOUNDS: it stands in for the reference's
## `MapBuilder.getMapBounds`; an empty AABB starts 50 m over the origin looking down); [param hud], when given, is the
## Control H hides directly (else only [signal hud_toggle_requested] tells BattleScreen); [param environment] is what F8
## flips `fog_enabled` on (ASSUMPTION A-FOG: Godot's depth fog stands for `toggleFog`).
func setup(controls_allowed: Callable, tank_lookup: Callable, roster_lookup: Callable, map_bounds: AABB,
		hud: Control = null, environment: Environment = null) -> void:
	_controls_allowed = controls_allowed
	_tank_lookup = tank_lookup
	_roster_lookup = roster_lookup
	_map_bounds = map_bounds
	_hud = hud
	_environment = environment


## The Environment F8 toggles the fog on (the map's, once the battle screen has built it).
func set_environment(environment: Environment) -> void:
	_environment = environment


func set_map_bounds(map_bounds: AABB) -> void:
	_map_bounds = map_bounds


## `fillInInitialSpectatorState` (ORIG BattlefieldModel.as:655-663): the camera at (minX, minY, maxZ + 5000) looking at
## ((minX + maxX) / 2, (minY + maxY) / 2, minZ) in Tanki axes — in Godot (minX, maxY + 50 m, maxZ) looking at the centre of
## the bounds on their floor — and the Camera3D made current.
func activate_at_start() -> void:
	var start: Vector3 = Vector3(_map_bounds.position.x, _map_bounds.end.y + START_HEIGHT, _map_bounds.end.z)
	var centre: Vector3 = _map_bounds.get_center()
	var look_at: Vector3 = Vector3(centre.x, _map_bounds.position.y, centre.z)
	var to: Vector3 = look_at - start
	var yaw: float = 0.0
	if absf(to.x) > 0.0 or absf(to.z) > 0.0:
		yaw = atan2(-to.x, -to.z)
	var pitch: float = atan2(to.y, Vector2(to.x, to.z).length())
	place_view(start, pitch, yaw)
	make_current()


## Makes the Camera3D child the viewport's camera (in place of the tank camera; `set_camera_enabled(false)` on the tank).
func make_current() -> void:
	_camera.current = true


func get_camera() -> Camera3D:
	return _camera


## Puts the camera AND its targets at [param at] with [param pitch] / [param yaw] (radians), no glide, nothing followed:
## the start pose, and the tools' known starting point.
func place_view(at: Vector3, pitch: float, yaw: float) -> void:
	unfocus()
	_release_mouse_look()
	_view_position = at
	_view_pitch = pitch
	_view_yaw = yaw
	_target_position = at
	_target_pitch = pitch
	_target_yaw = yaw
	_rotation_delta = Vector2.ZERO
	_apply_view()


# --- The frame (TV SCC.as:104-112 update) --------------------------------------------------------------------------------


## One rendered frame of [param delta] seconds: _process calls it; tools call it by hand with `set_process(false)`.
func advance(delta: float) -> void:
	var dt: float = maxf(delta, 0.0)
	if _controls_allowed_now() and _followed_id.is_empty():
		_read_input()
	else:
		# A following camera reads no movement keys (the player's camera has none), and a locked one reads nothing.
		_input_state.reset()
		if not _controls_allowed_now():
			_release_mouse_look()
	if not _followed_id.is_empty():
		var tank: Node3D = _followed_tank()
		if tank == null:
			# The followed player LEFT the battle (the lookup no longer knows it): the nearest ACTIVE tank takes over, else the
			# free camera goes on from here (ASSUMPTION A-HOLD in the class doc; the reference unfocuses, TV PlayerCamera.as:52-58).
			tank = find_nearest("")
			if tank == null:
				unfocus()
			else:
				_switch_target(tank)
		if not _followed_id.is_empty() and tank != null:
			# A DEAD or protected target is held, not dropped: the wreck, then the respawn.
			if _camera_mode == CameraMode.CINEMATIC:
				_cinematic_step(tank, dt)
			else:
				_follow_step(tank, dt)
			_apply_view()
			return
	_calculate_position(dt)
	_calculate_rotation(dt)
	_apply_transformation(dt)
	_apply_view()


func _read_input() -> void:
	_input_state.forward = _direction(ACTION_FORWARD, ACTION_BACK)
	_input_state.side = _direction(ACTION_RIGHT, ACTION_LEFT)
	_input_state.vertical = _direction(ACTION_UP, ACTION_DOWN)
	_input_state.accelerated = Input.is_action_pressed(ACTION_ACCELERATE)
	_input_state.yaw = _direction(ACTION_YAW_LEFT, ACTION_YAW_RIGHT)
	_input_state.pitch = _direction(ACTION_PITCH_UP, ACTION_PITCH_DOWN)
	_input_state.rotating = Input.is_action_pressed(ACTION_YAW_LEFT) or Input.is_action_pressed(ACTION_YAW_RIGHT) \
		or Input.is_action_pressed(ACTION_PITCH_UP) or Input.is_action_pressed(ACTION_PITCH_DOWN)


## `getDirection(positive, negative)` (TV UserInputImpl.as:88-91).
static func _direction(positive: StringName, negative: StringName) -> int:
	return int(Input.is_action_pressed(positive)) - int(Input.is_action_pressed(negative))


## `calculatePosition` (TV SCC.as:113-120): the target moves by this frame's displacement.
func _calculate_position(dt: float) -> void:
	_target_position += _displacement(dt)


## `FlightMovement.getDisplacement` (TV FlightMovement.as:26-45) or `WalkMovement.getDisplacement` (TV WalkMovement.as:
## 26-48), with ORIG's inverted acceleration (ORIG FlightMovement.as:42-56, WalkMovement.as:45-59): the direction from
## the held keys, normalised, times speed × (4 | 0.33 | 1) × dt.
func _displacement(dt: float) -> Vector3:
	var direction: Vector3
	if _walk:
		# (side, forward) rotated by the CAMERA's yaw on the ground plane, the vertical straight up: in Godot the flat
		# right of yaw θ is (cos θ, 0, −sin θ) and the flat forward (−sin θ, 0, −cos θ).
		var cos_yaw: float = cos(_view_yaw)
		var sin_yaw: float = sin(_view_yaw)
		direction = Vector3(cos_yaw, 0.0, -sin_yaw) * float(_input_state.side) \
			+ Vector3(-sin_yaw, 0.0, -cos_yaw) * float(_input_state.forward) + Vector3.UP * float(_input_state.vertical)
	else:
		# `localDirection = (side, −vertical, forward)` in Alternativa's camera axes (+Z forward, +Y down), taken to
		# world by the camera's matrix: in Godot's camera axes (−Z forward, +Y up) that is right × side + up × vertical
		# + forward × forward.
		var camera_basis: Basis = Basis.from_euler(Vector3(_view_pitch, _view_yaw, 0.0))
		direction = camera_basis.x * float(_input_state.side) + camera_basis.y * float(_input_state.vertical) \
			- camera_basis.z * float(_input_state.forward)
	if direction.length_squared() > 0.0:
		direction = direction.normalized()
	var factor: float = 1.0
	if _input_state.accelerated:
		factor = DECELERATION if _inverted else ACCELERATION
	return direction * (SPEED * factor * dt)


## `calculateRotation` (TV SCC.as:121-141; ORIG :95-115 with the pitch clamp). The drag sets the targets from the press
## pose plus the live mouse offset; the arrows step the pitch target and add straight to the yaw delta.
func _calculate_rotation(dt: float) -> void:
	if _mouse_down:
		var offset: Vector2 = _mouse_position - _mouse_down_position
		_target_pitch = clampf(_start_pitch + offset.y * MOUSE_PITCH, PITCH_MIN, PITCH_MAX)
		_rotation_delta.x = _target_pitch - _view_pitch
		_target_yaw = _start_yaw + offset.x * MOUSE_YAW
		_rotation_delta.y = _target_yaw - _view_yaw
	elif _input_state.rotating:
		_target_pitch = clampf(_target_pitch + float(_input_state.pitch) * PITCH_SPEED * dt, PITCH_MIN, PITCH_MAX)
		_rotation_delta.x = _target_pitch - _view_pitch
		_rotation_delta.y += float(_input_state.yaw) * YAW_SPEED * dt


## `applyDisplacement` + `applyRotation` (TV SCC.as:147-167; ORIG :123-145): the camera closes a share of the gap to the
## target position and consumes the same share of the rotation delta.
func _apply_transformation(dt: float) -> void:
	var share: float = _smooth_factor(dt)
	_view_position += (_target_position - _view_position) * share
	var applied: Vector2 = _rotation_delta * share
	_view_pitch += applied.x
	_view_yaw += applied.y
	_rotation_delta -= applied


## The share of the gap closed in [param dt] seconds: 0.1 (0.025 inverted, ORIG :126, :135) per 60 Hz frame — D-SMOOTH.
func _smooth_factor(dt: float) -> float:
	var per_frame: float = SMOOTH_DECELERATED if _inverted else SMOOTH
	return 1.0 - pow(1.0 - per_frame, dt * REFERENCE_FRAME_RATE)


## Writes the pose to the node (the Camera3D child stays at its identity) and keeps the tank camera's FOV rule.
func _apply_view() -> void:
	var view: Transform3D = get_view_transform()
	if is_inside_tree():
		global_transform = view
		var viewport: Viewport = get_viewport()
		if viewport != null:
			var fov_extra: float = _cine_fov_extra if _camera_mode == CameraMode.CINEMATIC else 0.0
			# The "Field of view" row widens a spectator's view by the same degrees as a player's (PlayerTank._camera_field_of_view).
			_camera.fov = ClassicFollowCamera.vertical_fov_degrees(viewport.get_visible_rect().size) + fov_extra \
				+ GraphicsSettings.fov_bonus_degrees()
	else:
		transform = view


# --- Input (TV SCC.as:190-235 mouse, :208-223 keys; the discrete keys of the handlers) -----------------------------------


func _unhandled_input(event: InputEvent) -> void:
	if not _controls_allowed_now():
		return
	if event is InputEventMouseButton:
		var button: InputEventMouseButton = event
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
			# A click on a player's name plate watches that player in any mode (from Free, in Focus).
			var clicked: String = _plate_at(button.position)
			if not clicked.is_empty():
				select_player(clicked)
				get_viewport().set_input_as_handled()
				return
		# `onMouseDown` (:190-198): the left button starts the look drag; not while the follow camera runs (the free
		# controller's listeners are off then).
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed and not _mouse_down and _followed_id.is_empty():
			_begin_mouse_look(button.position)
			get_viewport().set_input_as_handled()
		elif button.pressed and _camera_mode == CameraMode.FOCUS \
				and (button.button_index == MOUSE_BUTTON_WHEEL_UP or button.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			# The player's wheel (`add_camera_wheel`): rolled away lowers the camera, towards raises it; a notch replaces the queue.
			var notch: float = button.factor if button.factor > 0.0 else 1.0
			_wheel_seconds = WHEEL_NOTCH_SECONDS * notch * (1.0 if button.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0)
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey) or not event.is_pressed() or event.is_echo():
		return
	if _handle_key(event):
		get_viewport().set_input_as_handled()


## The drag's motion and release, before the GUI: a HUD control under the cursor may not swallow the release
## (the reference listens on the stage, TV SCC.as:198, :232-235).
func _input(event: InputEvent) -> void:
	if not _mouse_down:
		return
	if event is InputEventMouseMotion:
		_mouse_position = (event as InputEventMouseMotion).position
	elif event is InputEventMouseButton:
		var button: InputEventMouseButton = event
		if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
			_release_mouse_look()


## One discrete key press; true when it was a spectator key (the event is then consumed).
func _handle_key(event: InputEvent) -> bool:
	if event.is_action_pressed(ACTION_CYCLE_MODE):
		cycle_camera_mode() # C: Free → Focus → Cinematic → Free (owner request of 2026-10-06)
		return true
	if event.is_action_pressed(ACTION_TOGGLE_WALK):
		if _camera_mode != CameraMode.FREE:
			# Space while watching a player: the next player, of either team (owner request of 2026-10-06).
			next_player(1)
			return true
		# Space: the next MovementMethod (TV SCC.as:211-214); the inverted flag travels with it (ORIG :181-186).
		_walk = not _walk
		return true
	if event.is_action_pressed(ACTION_INVERT_ACCELERATION):
		_inverted = not _inverted # I (ORIG SCC.as:187-190)
		return true
	if event.is_action_pressed(ACTION_TOGGLE_HUD):
		_toggle_hud() # H (TV SCC.as:215-218)
		return true
	if event.is_action_pressed(ACTION_FOLLOW_ANY):
		focus(find_nearest("")) # F (TV PlayerCamera.as:70-73)
		return true
	if event.is_action_pressed(ACTION_FOLLOW_RED):
		focus(find_nearest("red")) # R (:74-77)
		return true
	if event.is_action_pressed(ACTION_FOLLOW_BLUE):
		focus(find_nearest("blue")) # B (:78-81)
		return true
	if event.is_action_pressed(ACTION_UNFOLLOW):
		unfocus() # U (:82-85)
		return true
	if not _followed_id.is_empty():
		# Left / Right while following: the previous / next tank (:90-100); the arrows never turn a following camera.
		if event.is_action_pressed(ACTION_YAW_RIGHT):
			cycle(1)
			return true
		if event.is_action_pressed(ACTION_YAW_LEFT):
			cycle(-1)
			return true
	for index: int in range(BOOKMARK_COUNT):
		if event.is_action_pressed(ACTION_BOOKMARKS[index]):
			# `BookmarksHandler.handleKeyDown` (TV BookmarksHandler.as:26-39): Ctrl saves, the bare digit goes.
			if (event as InputEventWithModifiers).ctrl_pressed:
				save_bookmark(index)
			else:
				go_to_bookmark(index)
			return true
	if event.is_action_pressed(ACTION_TOGGLE_TITLES):
		_toggle_titles() # Backslash (SpectatorUserTitlesRender.as:35-41)
		return true
	if event.is_action_pressed(ACTION_TOGGLE_FOG):
		# F8 (ORIG SpectatorFogToggleSupport.as:24-30 `toggleFog`).
		if _environment != null:
			_environment.fog_enabled = not _environment.fog_enabled
		return true
	return false


## `onMouseDown` (TV SCC.as:190-198): remembers the press point and the camera's rotation of that moment.
func _begin_mouse_look(at: Vector2) -> void:
	_mouse_down = true
	_mouse_down_position = at
	_mouse_position = at
	_start_pitch = _view_pitch
	_start_yaw = _view_yaw


## `releaseMouse` (TV SCC.as:224-231).
func _release_mouse_look() -> void:
	_mouse_down = false


func _controls_allowed_now() -> bool:
	if not _controls_allowed.is_valid():
		return true
	return bool(_controls_allowed.call())


func _toggle_hud() -> void:
	_hud_hidden = not _hud_hidden
	if is_instance_valid(_hud):
		_hud.visible = not _hud_hidden
	hud_toggle_requested.emit(_hud_hidden)


func _toggle_titles() -> void:
	_titles_shown = not _titles_shown
	titles_toggle_requested.emit(_titles_shown)


# --- Follow (TV PlayerCamera.as; ORIG PlayerCamera.as) ---------------------------------------------------------------


## `focusOnTank` (TV PlayerCamera.as:133-153; ORIG :143-160): follows [param tank] if it is ACTIVE, easing from the
## current view (A-FOLLOWEASE). A null or non-ACTIVE tank changes nothing.
func focus(tank: Node3D) -> void:
	if tank == null or not _is_active(tank):
		return
	var player_id: String = _tank_id(tank)
	if player_id.is_empty():
		return
	_release_mouse_look()
	_start_follow(tank, player_id)
	if _camera_mode == CameraMode.FREE:
		_set_camera_mode(CameraMode.FOCUS)
	elif _camera_mode == CameraMode.CINEMATIC:
		_cinematic_begin(tank)
	follow_changed.emit(player_id)


## Follows [param tank] (already known to be ACTIVE or being held): the follow camera takes over from the current view.
func _start_follow(tank: Node3D, player_id: String) -> void:
	_followed_id = player_id
	_followed_node = tank
	var turret: Transform3D = _turret_transform(tank)
	_follow.set_relative_height(ClassicFollowCamera.relative_height_for_pitch(SettingsStore.get_camera_pitch_degrees()))
	_follow.resume_from(get_view_transform(), turret.origin + Vector3.UP * ClassicFollowCamera.TARGET_HEIGHT,
		ClassicFollowCamera.target_forward(turret.basis), _cast_camera_sphere)
	_wheel_seconds = 0.0


## Another tank becomes the watched one without leaving the mode: a replacement for a player who left, Space, a plate click.
func _switch_target(tank: Node3D) -> void:
	var player_id: String = _tank_id(tank)
	if player_id.is_empty():
		return
	_start_follow(tank, player_id)
	if _camera_mode == CameraMode.CINEMATIC:
		_cinematic_begin(tank)
	follow_changed.emit(player_id)


## Follows the player with [param player_id] through the tank lookup (a no-op when unknown or not ACTIVE).
func focus_player(player_id: String) -> void:
	if player_id.is_empty() or not _tank_lookup.is_valid():
		return
	var found: Variant = _tank_lookup.call(player_id)
	if found is Node3D:
		focus(found as Node3D)


## `unfocus` (TV PlayerCamera.as:154-164): the free camera takes over from the follow's pose — `activate()` resets the
## rotation delta (TV SCC.as:168-172) and `setPositionFromCamera` copies the camera into the targets (:173-183).
func unfocus() -> void:
	if _followed_id.is_empty():
		return
	_followed_id = ""
	_followed_node = null
	_rotation_delta = Vector2.ZERO
	_target_position = _view_position
	_target_pitch = _view_pitch
	_target_yaw = _view_yaw
	_cine_fov_extra = 0.0
	_set_camera_mode(CameraMode.FREE)
	follow_changed.emit("")


## Unfocuses when [param player_id] is the followed player: BattleScreen calls it on a kill and when the roster drops the
## player (TV BattlefieldModel.as:814-819 → `PlayerCamera.handleBattleEvent`, :52-58).
func unfocus_if_target(player_id: String) -> void:
	if not _followed_id.is_empty() and _followed_id == player_id:
		unfocus()


## `findNearestUser` (ORIG PlayerCamera.as:118-141, A-NEAREST): the ACTIVE tank nearest to the camera, of [param team]
## ("red" / "blue"; "" = any team), or null.
func find_nearest(team: String) -> Node3D:
	var nearest: Node3D = null
	var best: float = INF
	for tank: Node3D in _roster():
		if not _is_active(tank):
			continue
		if not team.is_empty() and _tank_team(tank) != team:
			continue
		var distance: float = tank.global_position.distance_to(_view_position)
		if distance < best:
			best = distance
			nearest = tank
	return nearest


## `nextPlayerInDirection` (TV PlayerCamera.as:176-211; ORIG :193-224): from the followed tank's place in the roster, the
## next ([param direction] +1) or previous (−1) ACTIVE tank of the SAME team, wrapping round; nothing changes when there
## is none, or when nobody is followed.
func cycle(direction: int) -> void:
	if _followed_id.is_empty() or direction == 0:
		return
	var roster: Array[Node3D] = _roster()
	var start: int = -1
	for index: int in range(roster.size()):
		if _tank_id(roster[index]) == _followed_id:
			start = index
			break
	if start < 0:
		return
	var team: String = _tank_team(roster[start])
	var index: int = start
	while true:
		index += signi(direction)
		if index < 0:
			index = roster.size() - 1
		elif index >= roster.size():
			index = 0
		var candidate: Node3D = roster[index]
		if _tank_team(candidate) == team and _is_active(candidate):
			focus(candidate)
			return
		if index == start:
			return


# --- Camera modes (owner request of 2026-10-06) ---------------------------------------------------------------------------


## C: Free → Focus (on the nearest ACTIVE tank) → Cinematic (on the same one) → Free (where the camera is). With no ACTIVE tank to
## watch, Free stays Free.
func cycle_camera_mode() -> void:
	match _camera_mode:
		CameraMode.FREE:
			var nearest: Node3D = find_nearest("")
			if nearest != null:
				focus(nearest)
		CameraMode.FOCUS:
			var tank: Node3D = _followed_tank()
			if tank == null:
				tank = find_nearest("")
			if tank == null:
				unfocus()
				return
			if _tank_id(tank) != _followed_id:
				_start_follow(tank, _tank_id(tank))
				follow_changed.emit(_followed_id)
			_cinematic_begin(tank)
			_set_camera_mode(CameraMode.CINEMATIC)
		_:
			unfocus()


## Space while watching: the next (+1) or previous (−1) ACTIVE tank of EITHER team in roster order, wrapping; nothing when there is
## no other one.
func next_player(direction: int = 1) -> void:
	var roster: Array[Node3D] = _roster()
	if direction == 0 or roster.is_empty():
		return
	var index: int = -1
	for position_index: int in range(roster.size()):
		if _tank_id(roster[position_index]) == _followed_id:
			index = position_index
			break
	for _step: int in range(roster.size()):
		index = posmod(index + signi(direction), roster.size())
		var candidate: Node3D = roster[index]
		if _is_active(candidate) and _tank_id(candidate) != _followed_id:
			if _followed_id.is_empty():
				focus(candidate)
			else:
				_switch_target(candidate)
			return


## A click on a name plate: watches [param player_id] — in Focus from Free, in the mode it is in otherwise. An unknown or not ACTIVE
## player, or the one already watched, changes nothing.
func select_player(player_id: String) -> void:
	if player_id.is_empty() or not _tank_lookup.is_valid():
		return
	var found: Variant = _tank_lookup.call(player_id)
	if not (found is Node3D):
		return
	var tank: Node3D = found
	if not _is_active(tank) or (player_id == _followed_id and _camera_mode != CameraMode.FREE):
		return
	if _camera_mode == CameraMode.FREE:
		focus(tank)
	else:
		_switch_target(tank)


## BattleScreen's name plate hit test: `(position: Vector2) -> String` — the id of the player whose plate is under that point, or "".
func set_plate_hit_test(hit_test: Callable) -> void:
	_plate_hit = hit_test


func _plate_at(position_on_screen: Vector2) -> String:
	if not _plate_hit.is_valid():
		return ""
	return str(_plate_hit.call(position_on_screen))


func _set_camera_mode(mode: int) -> void:
	if _camera_mode == mode:
		return
	_camera_mode = mode
	camera_mode_changed.emit(mode)


func get_camera_mode() -> int:
	return _camera_mode


## "free", "focus" or "cinematic".
func get_camera_mode_name() -> String:
	match _camera_mode:
		CameraMode.FOCUS:
			return "focus"
		CameraMode.CINEMATIC:
			return "cinematic"
		_:
			return "free"


## The Focus camera's height (ClassicFollowCamera.get_relative_height, 0..1).
func get_follow_relative_height() -> float:
	return _follow.get_relative_height()


## The Cinematic shot on show: 0 far chase, 1 orbit, 2 side track, 3 high crane.
func get_cinematic_shot() -> int:
	return _cine_shot


## A critically damped spring (Unity's SmoothDamp): [param current] moves toward [param target] with [param velocity], taking about
## [param smooth_time] seconds, never faster than [param max_speed] and never past the target. Returns `[position, velocity]`.
static func smooth_damp(current: Vector3, target: Vector3, velocity: Vector3, smooth_time: float, max_speed: float, dt: float) -> Array:
	var time: float = maxf(smooth_time, 0.0001)
	var omega: float = 2.0 / time
	var x: float = omega * dt
	var damping: float = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var change: Vector3 = (current - target).limit_length(max_speed * time)
	var adjusted_target: Vector3 = current - change
	var temp: Vector3 = (velocity + change * omega) * dt
	var new_velocity: Vector3 = (velocity - temp * omega) * damping
	var output: Vector3 = adjusted_target + (change + temp) * damping
	if (target - current).dot(output - target) > 0.0:
		output = target
		new_velocity = (output - target) / maxf(dt, 0.0001)
	return [output, new_velocity]


# --- Cinematic -------------------------------------------------------------------------------------------------------------


## Starts the rig from the camera's present view, so the first frames glide instead of cutting: the position, a look-at point on the
## line the camera looks along, shot 0 blended in from where the camera is.
func _cinematic_begin(tank: Node3D) -> void:
	var tank_transform: Transform3D = _tank_transform(tank)
	var heading: Basis = _heading_basis(tank_transform)
	var pivot: Vector3 = tank_transform.origin + Vector3.UP * CINEMATIC_LOOK_HEIGHT
	var view: Transform3D = get_view_transform()
	_cine_position = view.origin
	_cine_velocity = Vector3.ZERO
	_cine_look = view.origin + (-view.basis.z) * maxf(view.origin.distance_to(pivot), CINEMATIC_MIN_REACH)
	_cine_look_velocity = Vector3.ZERO
	_cine_shot = 0
	_cine_shot_time = 0.0
	_cine_side = 1.0
	_cine_orbit = 0.0
	_cine_from_offset = heading.inverse() * (view.origin - pivot)
	_cine_blended_offset = _cine_from_offset
	_cine_blend_left = CINEMATIC_BLEND_SECONDS
	_cine_last_tank_position = tank_transform.origin
	_cine_tank_velocity = Vector3.ZERO
	_cine_history.clear()


## One frame of the rig (see CAMERA MODES in the class doc).
func _cinematic_step(tank: Node3D, dt: float) -> void:
	_followed_node = tank
	if dt <= 0.0:
		return
	var tank_transform: Transform3D = _tank_transform(tank)
	var heading: Basis = _heading_basis(tank_transform)
	var pivot: Vector3 = tank_transform.origin + Vector3.UP * CINEMATIC_LOOK_HEIGHT
	# The tank's velocity from where it was a quarter of a second ago (a remote tank's pose changes in steps, so two frames
	# apart would be noise), smoothed; a jump (a respawn) is not a velocity.
	_cine_clock += dt
	_cine_history.append(Vector4(tank_transform.origin.x, tank_transform.origin.y, tank_transform.origin.z, _cine_clock))
	while _cine_history.size() > 2 and _cine_clock - _cine_history[1].w >= CINEMATIC_VELOCITY_WINDOW:
		_cine_history.pop_front()
	var oldest: Vector4 = _cine_history[0]
	var span: float = _cine_clock - oldest.w
	var measured: Vector3 = _cine_tank_velocity
	if span >= CINEMATIC_VELOCITY_WINDOW * 0.5:
		measured = (tank_transform.origin - Vector3(oldest.x, oldest.y, oldest.z)) / span
		if measured.length() > 40.0:
			measured = Vector3.ZERO
	_cine_last_tank_position = tank_transform.origin
	_cine_tank_velocity = _cine_tank_velocity.lerp(measured, 1.0 - exp(-dt * 4.0))
	# The shot: a new one every CINEMATIC_SHOT_SECONDS, blended from where the last one stood over CINEMATIC_BLEND_SECONDS.
	_cine_shot_time += dt
	_cine_orbit += CINEMATIC_ORBIT_RATE * dt
	if _cine_shot_time >= CINEMATIC_SHOT_SECONDS:
		_cine_shot_time -= CINEMATIC_SHOT_SECONDS
		_cine_from_offset = _cine_current_offset()
		_cine_shot = (_cine_shot + 1) % CINEMATIC_SHOTS.size()
		if _cine_shot == 2:
			_cine_side = -_cine_side
		_cine_blend_left = CINEMATIC_BLEND_SECONDS
	var wanted_offset: Vector3 = _cine_shot_offset()
	var blend: float = 1.0
	if _cine_blend_left > 0.0:
		blend = smoothstep(0.0, 1.0, 1.0 - _cine_blend_left / CINEMATIC_BLEND_SECONDS)
		_cine_blend_left = maxf(_cine_blend_left - dt, 0.0)
	var offset: Vector3 = _cine_from_offset.lerp(wanted_offset, blend)
	_cine_blended_offset = offset
	# The spring lags a moving tank by about its velocity × the smoothing time; aiming that far ahead keeps the shot at its distance.
	var desired: Vector3 = pivot + heading * offset + (_cine_tank_velocity * (CINEMATIC_POSITION_TIME * 0.9)).limit_length(14.0)
	# A wall between the tank and where the camera wants to be pulls the WANTED place in (the tank camera's own sweep, the watched body
	# left out) — before the smoothing, so an edge of geometry moves the target and the spring glides to it, never a cut.
	var wanted_reach: Vector3 = desired - pivot
	if wanted_reach.length() > 0.001:
		desired = _cast_camera_sphere(pivot, wanted_reach.normalized(), wanted_reach.length(), ClassicFollowCamera.COLLIDER_RADIUS)
	var moved_position: Array = smooth_damp(_cine_position, desired, _cine_velocity, CINEMATIC_POSITION_TIME, CINEMATIC_MAX_SPEED, dt)
	_cine_position = moved_position[0]
	_cine_velocity = moved_position[1]
	var lead: Vector3 = (_cine_tank_velocity * CINEMATIC_LEAD_SECONDS).limit_length(CINEMATIC_LEAD_MAX)
	var moved_look: Array = smooth_damp(_cine_look, pivot + lead, _cine_look_velocity, CINEMATIC_LOOK_TIME, CINEMATIC_MAX_SPEED * 2.0, dt)
	_cine_look = moved_look[0]
	_cine_look_velocity = moved_look[1]
	var eye: Vector3 = _cine_position
	var to_look: Vector3 = _cine_look - eye
	if to_look.length() > 0.001:
		_view_yaw = atan2(-to_look.x, -to_look.z)
		_view_pitch = atan2(to_look.y, Vector2(to_look.x, to_look.z).length())
	_view_position = eye
	var extra_wanted: float = CINEMATIC_FOV_EXTRA_MAX * clampf(_cine_tank_velocity.length() / CINEMATIC_FOV_SPEED, 0.0, 1.0)
	_cine_fov_extra = lerpf(_cine_fov_extra, extra_wanted, 1.0 - exp(-dt * 2.0))


## The offset of the shot on show in the tank's heading frame (x right, y up, z back).
func _cine_shot_offset() -> Vector3:
	if _cine_shot == 1:
		return Vector3(sin(_cine_orbit) * 16.0, 5.5, cos(_cine_orbit) * 16.0)
	if _cine_shot == 2:
		return Vector3(15.0 * _cine_side, 4.2, 3.0)
	return CINEMATIC_SHOTS[_cine_shot]


## Where the blend stands now (so a new shot blends from it, not from the shot before it).
func _cine_current_offset() -> Vector3:
	return _cine_blended_offset


## The tank's DRAWN transform (interpolated between physics ticks when it has one).
static func _tank_transform(tank: Node3D) -> Transform3D:
	if tank.has_method("get_global_transform_interpolated"):
		var interpolated: Variant = tank.call("get_global_transform_interpolated")
		if interpolated is Transform3D:
			return interpolated
	return tank.global_transform


## Yaw only: where the tank's hull points, on the ground plane.
static func _heading_basis(tank_transform: Transform3D) -> Basis:
	var forward: Vector3 = -tank_transform.basis.z
	forward.y = 0.0
	if forward.length() < 0.001:
		return Basis.IDENTITY
	return Basis(Vector3.UP, atan2(-forward.x, -forward.z))


func _follow_step(tank: Node3D, dt: float) -> void:
	_followed_node = tank
	_advance_height_keys(dt)
	var turret: Transform3D = _turret_transform(tank)
	_follow.step(dt, turret.origin + Vector3.UP * ClassicFollowCamera.TARGET_HEIGHT,
		ClassicFollowCamera.target_forward(turret.basis), _cast_camera_sphere)
	_view_position = _follow.eye_position
	_view_pitch = _follow.look_pitch_radians
	_view_yaw = _follow.yaw_radians


## The player's camera-height keys and wheel on a Focus camera (`player_tank._advance_camera_pitch`, FollowCameraController.as:
## 355-390): +1 raises, −1 lowers; a queued wheel drives it like a held key until it is spent. Not written to the settings.
func _advance_height_keys(dt: float) -> void:
	if not _controls_allowed_now():
		return
	var direction: float = 0.0
	if InputMap.has_action(InputBindings.ACTION_CAMERA_UP) and Input.is_action_pressed(InputBindings.ACTION_CAMERA_UP):
		direction += 1.0
	if InputMap.has_action(InputBindings.ACTION_CAMERA_DOWN) and Input.is_action_pressed(InputBindings.ACTION_CAMERA_DOWN):
		direction -= 1.0
	var step: float = dt
	if not is_zero_approx(_wheel_seconds) and dt > 0.0:
		direction = -signf(_wheel_seconds)
		step = minf(dt, absf(_wheel_seconds))
		_wheel_seconds = move_toward(_wheel_seconds, 0.0, dt)
	if not is_zero_approx(direction) and step > 0.0:
		_follow.advance_height(direction, step)


## The followed tank now: re-resolved by id through the lookup (a rebuilt tank is a new node), else the cached node.
func _followed_tank() -> Node3D:
	if _tank_lookup.is_valid():
		var found: Variant = _tank_lookup.call(_followed_id)
		return found as Node3D if found is Node3D else null
	return _followed_node if is_instance_valid(_followed_node) else null


func _roster() -> Array[Node3D]:
	var tanks: Array[Node3D] = []
	if not _roster_lookup.is_valid():
		return tanks
	var listed: Variant = _roster_lookup.call()
	if listed is Array:
		for entry: Variant in listed as Array:
			if entry is Node3D and is_instance_valid(entry):
				tanks.append(entry as Node3D)
	return tanks


## TankSpawnState.ACTIVE: on the field, alive and past its spawn protection (PlayerTank.is_alive / is_spawn_protected).
static func _is_active(tank: Node3D) -> bool:
	if not is_instance_valid(tank) or not tank.is_inside_tree():
		return false
	if tank.has_method("is_alive") and not bool(tank.call("is_alive")):
		return false
	if tank.has_method("is_spawn_protected") and bool(tank.call("is_spawn_protected")):
		return false
	return true


static func _tank_id(tank: Node3D) -> String:
	if tank.has_method("get_player_id"):
		return str(tank.call("get_player_id"))
	return ""


static func _tank_team(tank: Node3D) -> String:
	if tank.has_method("get_team"):
		return str(tank.call("get_team"))
	return ""


## The tank's DRAWN turret mount (`RemoteTank.get_turret_transform_interpolated`), or its body transform.
static func _turret_transform(tank: Node3D) -> Transform3D:
	if tank.has_method("get_turret_transform_interpolated"):
		var turret: Variant = tank.call("get_turret_transform_interpolated")
		if turret is Transform3D:
			return turret
	return tank.global_transform


## The tank camera's sphere sweep (`PlayerTank._cast_camera_sphere`) with the followed body left out: a safe sphere
## CENTRE endpoint; unobstructed without a world.
func _cast_camera_sphere(origin: Vector3, direction: Vector3, distance: float, radius: float) -> Vector3:
	var clear: Vector3 = origin + direction * distance
	if distance <= 0.0 or not is_inside_tree():
		return clear
	var world: World3D = get_world_3d()
	if world == null:
		return clear
	_sweep_sphere.radius = radius
	_sweep_query.transform = Transform3D(Basis.IDENTITY, origin)
	_sweep_query.motion = direction * distance
	var excluded: Array[RID] = []
	if _followed_node is CollisionObject3D:
		excluded.append((_followed_node as CollisionObject3D).get_rid())
	_sweep_query.exclude = excluded
	var fractions: PackedFloat32Array = world.direct_space_state.cast_motion(_sweep_query)
	if fractions.size() < 2 or fractions[0] >= 1.0:
		return clear
	return origin + direction * maxf(0.0, distance * fractions[0] - ClassicFollowCamera.COLLISION_CLEARANCE)


# --- Bookmarks (TV BookmarksHandler.as, CameraBookmark.as:21-30, CameraBookmarks.as:21-45) ------------------------------


## `saveCurrentPossitionCamera` (CameraBookmark.as:21-30): the CAMERA's pose (not the target) into bookmark [param index].
func save_bookmark(index: int) -> void:
	if index < 0 or index >= BOOKMARK_COUNT:
		return
	_bookmarks[index] = {"position": _view_position, "pitch": _view_pitch, "yaw": _view_yaw}


## `goToBookmark` → `setCameraState` (TV BookmarksHandler.as:61-68, SCC.as:92-103; ORIG SpectatorSupport.as:78-82): an
## unsaved bookmark does nothing; a saved one unfocuses, becomes the target and turns the short way round.
func go_to_bookmark(index: int) -> void:
	var bookmark: Dictionary = get_bookmark(index)
	if bookmark.is_empty():
		return
	unfocus()
	_release_mouse_look()
	_target_position = bookmark["position"]
	_target_pitch = float(bookmark["pitch"])
	_target_yaw = float(bookmark["yaw"])
	# `calculateAngleDelta` (TV SCC.as:78-90): the delta wrapped into (−π, π].
	_rotation_delta = Vector2(angle_difference(_view_pitch, _target_pitch), angle_difference(_view_yaw, _target_yaw))


## Bookmark [param index]: `{ position: Vector3, pitch: float, yaw: float }`, {} while unsaved or out of 0..9.
func get_bookmark(index: int) -> Dictionary:
	if index < 0 or index >= BOOKMARK_COUNT:
		return {}
	return _bookmarks[index].duplicate()


# --- State the battle screen and the tools read -----------------------------------------------------------------------


## Sets the H flag without announcing it (BattleScreen's own reset); the key path emits [signal hud_toggle_requested].
func set_hud_hidden(hidden: bool) -> void:
	_hud_hidden = hidden
	if is_instance_valid(_hud):
		_hud.visible = not hidden


func is_hud_hidden() -> bool:
	return _hud_hidden


## Sets the Backslash flag without announcing it; the key path emits [signal titles_toggle_requested].
func set_titles_shown(shown: bool) -> void:
	_titles_shown = shown


func are_titles_shown() -> bool:
	return _titles_shown


## "flight" or "walk".
func get_mode() -> String:
	return MODE_WALK if _walk else MODE_FLIGHT


func is_acceleration_inverted() -> bool:
	return _inverted


func is_following() -> bool:
	return not _followed_id.is_empty()


func get_followed_id() -> String:
	return _followed_id


func get_followed_tank() -> Node3D:
	return _followed_node if is_instance_valid(_followed_node) else null


func is_dragging() -> bool:
	return _mouse_down


## The controller's position target (the camera glides toward it).
func get_target_position() -> Vector3:
	return _target_position


func get_target_pitch() -> float:
	return _target_pitch


func get_target_yaw() -> float:
	return _target_yaw


## The camera's own pose now.
func get_view_transform() -> Transform3D:
	return Transform3D(Basis.from_euler(Vector3(_view_pitch, _view_yaw, 0.0)), _view_position)


func get_view_pitch() -> float:
	return _view_pitch


func get_view_yaw() -> float:
	return _view_yaw


## What the last [method advance] read from the held keys: `{ forward, side, vertical, accelerated, yaw, pitch,
## rotating }` — all zero / false while the controls are locked.
func get_input_state() -> Dictionary:
	return _input_state.to_dictionary()
