
class_name TankPreview
extends PanelContainer
## Garage centre column ("YOUR TANK"): the hangar rendered in an own-world SubViewport with the player's tank
## standing in it — the real Tanki Online models (docs/TANK_MODELS.md), the modification the player owns and the
## equipped paint.
##
## THE CAMERA is RSC's (AS/alternativa/tanks/gui/tankpreview/TankPreviewWindow.as; owner decision 2026-10-18, G-24,
## which replaces the TankiVerse TankPreview.as camera of 2026-09-21 / 2026-09-24). A camera container turns about the
## orbit centre; the camera sits in it, and the tank stands beside the centre and never moves or rotates:
##
##   * distance 9.5 m        `camera.z = CAMERA_DISTANCE` = -950 (:55, :119), units are centimetres
##   * 18 deg above          `cameraContainer.rotationX = CAMERA_ANGLE` = -108 deg (:53, :118) = -90 deg (level) - 18 deg
##   * start azimuth -150    `cameraContainer.rotationZ = INITIAL_CAMERA_DIRECTION` (:49, :120)
##   * a plain camera        Alternativa's Camera3D defaults (AS/alternativa/engine3d/core/Camera3D.as:61-65): fov pi / 2
##                           along the view's diagonal, near 1 cm, far 1 000 000 cm; it looks at the orbit centre
##   * the tank              `tank.matrix.appendTranslation(-17, 0, 0)` (:139): 17 cm off the centre
##
## THE ROTATION is RSC's state machine (TankPreviewWindow.as:192-207), updated once per rendered frame (onEnterFrame,
## :186-190) by [method advance]:
##   * IDLE, the start state (:206): after 10 000 ms -> AUTO (IdleState.as:10, :25-37)
##   * AUTO: dt = the frame's seconds (0.1 when 0); speed += 5 deg/s^2 * dt up to 5 deg/s, then azimuth += speed * dt
##     (AutoRotationState.as:11-13, :40-69). It starts from speed 0 (enter, :33-38); the azimuth GROWS (`+=`, :44)
##   * MANUAL, a left press in any other state (:200-202): every frame azimuth = held azimuth + (held x - x) * 360 deg /
##     view width, and the last two frames are remembered (ManualRotationState.as:40-58, :77-81)
##   * the release -> DECELERATION with speed = (azimuth - azimuth of the frame before the last) / the time since that
##     frame (0.1 s when 0, :65-75); every frame azimuth += speed * dt, then speed *= exp(-1.5 dt) while |speed| >
##     0.02 rad/s, else speed = 0 -> IDLE (RotationDecelerationState.as:11, :38-53)
## The press is followed wherever the mouse goes (the view keeps Godot's mouse focus until the release; RSC listens to the
## stage, ManualRotationState.as:42). Other buttons do nothing; a wheel notch over the view is taken and does nothing, so
## it reaches nothing else (DECISIONS U4; RSC has no wheel handler). ASSUMPTION (no RSC path): leaving the tree, being
## hidden, the window losing focus, or a move that arrives with the button already up ends a press without speed (IDLE).
##
## The hangar and the sky are GarageHangar's (scenes/garage/garage_hangar.gd), read from the owner's resource server at
## runtime and placed around the orbit centre as the TankiVerse hangar was (`garageMeshContainer.z = -130`, `mesh.x =
## 70`); on a machine without it the synthetic olive room in tank_preview.tscn (FallbackRoom) stays and one warning
## says why.
##
## The hull and turret are rebuilt in code by [method show_tank] through TankModel
## (scenes/garage/tank_model.gd, shared with the battle's PlayerTank). Everything survives {} paint,
## unknown or empty ids, missing model files and a 0x0 viewport. Never calls NetClient / AppState:
## garage.gd drives it. The preview is self-contained (garage.gd only calls show_tank()), so a garage without it — the
## in-battle garage of GarageWindow.as:83-92 — can hide or drop it.

## `camera.z = CAMERA_DISTANCE` = -950 (TankPreviewWindow.as:55, :119), Tanki centimetres -> metres.
const ORBIT_DISTANCE: float = 9.5
## `cameraContainer.rotationX = CAMERA_ANGLE * PI / 180` with CAMERA_ANGLE -108 (:53, :118): -90 deg is the camera
## looking level along +Y, the extra -18 deg tips it down. The camera is that far ABOVE the horizon of the orbit centre.
const ORBIT_PITCH_DEGREES: float = 18.0
## `cameraContainer.rotationZ = INITIAL_CAMERA_DIRECTION * PI / 180` (:49, :120). Tanki azimuth: rotation of the camera
## about the vertical axis; -150 puts it in front of the tank, to its left.
const INITIAL_AZIMUTH_DEGREES: float = -150.0
## `tank.matrix.appendTranslation(-17, 0, 0)` (:139): Tanki (x, y, z) cm -> Godot (x, z, -y) m. In RSC the call moves
## nothing — `Object3D`'s `matrix` getter returns a new Matrix3D (AS/alternativa/engine3d/core/Object3D.as:162-166), so
## RSC's tank stands on the orbit centre; this offset stays because the kept TankiVerse hangar is placed around it
## (docs/RSC_PORT_SPEC.md G-T5, G-T8; owner decision of 2026-10-23).
const TANK_OFFSET: Vector3 = Vector3(-0.17, 0.0, 0.0)
## Alternativa's Camera3D `nearClipping = 1`, `farClipping = 1000000` (Camera3D.as:63, :65) in centimetres;
## TankPreviewWindow.as never changes them.
const CAMERA_NEAR: float = 0.01
const CAMERA_FAR: float = 10000.0

## Alternativa's Camera3D.fov default (Camera3D.as:61): pi / 2, measured along the view's diagonal (:426).
## TankPreviewWindow.as never sets it, so the garage runs at the engine default.
const REFERENCE_DIAGONAL_FOV_DEGREES: float = 90.0
## Used only until the viewport has a size (it is 16 x 16 until the container lays it out).
const FALLBACK_VERTICAL_FOV_DEGREES: float = 52.0

## The rotation states (see THE ROTATION above).
## `AUTO_ROTATION_DELAY_MS = 10000` (IdleState.as:10): how long the camera rests before it turns on its own.
const AUTO_ROTATION_DELAY_MSEC: float = 10000.0
## `MAX_ANGULAR_SPEED = Math.PI * 5 / 180` (AutoRotationState.as:11) per second.
const AUTO_MAX_DEGREES_PER_SECOND: float = 5.0
## `ANGULAR_ACCELERATION = Math.PI * 5 / 180` (AutoRotationState.as:13) per second squared.
const AUTO_ACCELERATION_DEGREES_PER_SECOND2: float = 5.0
## `2 * Math.PI / this.camera.view.width` per pixel (ManualRotationState.as:79): a full turn per view width.
const DRAG_DEGREES_PER_VIEW_WIDTH: float = 360.0
## `angularSpeed *= Math.exp(-1.5 * dt)` (RotationDecelerationState.as:46).
const DECELERATION_RATE: float = 1.5
## `MIN_ROTATION_SPEED = 0.02` rad/s (RotationDecelerationState.as:11): below it the camera stops and rests.
const DECELERATION_STOP_DEGREES_PER_SECOND: float = rad_to_deg(0.02)
## A frame of 0 ms counts 0.1 s (AutoRotationState.as:52-55; the release, ManualRotationState.as:69-72).
const ZERO_DT_SECONDS: float = 0.1

## The garage's sun and lamps turn with the camera, so the tank is lit the same from wherever the
## camera stands (the original's tank is lit by baked lightmaps only, the same from every side). The
## rig was authored for a fixed camera at Vector3(3.5, 1.5, 3.9) from the tank, i.e. an azimuth of
## atan2(3.5, 3.9) = 41.9 deg from +Z towards +X, so that is where the rig's rotation is zero.
const LIGHT_RIG_REFERENCE_AZIMUTH_DEGREES: float = 41.9

## The soft shadow under the tank. The original projects the tank's silhouette straight down with an
## Alternativa Shadow (Tank3D.as:70-72: `new Shadow(128, 8, 100, 5000000, 10000000, 516, 0.95)`, offset
## 100, backFadeRange 100; direction (0, 0, -1) by default): a 128 px map, blurred by 8, colour 0x000204,
## alpha 0.95. This port does not rasterise the silhouette: it darkens the floor under the HULL'S
## footprint (the tracks and the body, measured from the built meshes) with a rounded rectangle whose
## edge is blurred over SHADOW_BLUR_METERS, through a Decal that only reaches the room's meshes. The gun
## is left out on purpose — a barrel a few decimetres wide blurred over half a metre is invisible in
## the original too. That is an approximation of the original's shape, not a port of its shadow map. It
## lies under the hull wherever the tank stands (RSC's preview shadow is a child of the tank,
## AS/alternativa/tanks/gui/tankpreview/TankPreviewWindow.as:269-270).
const SHADOW_COLOR: Color = Color(0.0, 0.0078431, 0.0156863, 0.95)
## 8 px of a 128 px map over the hull's footprint plus margin, i.e. about half a metre.
const SHADOW_BLUR_METERS: float = 0.5
## Radius of the footprint's corners (hull and track corners are rounded, not square).
const SHADOW_CORNER_METERS: float = 0.4
const SHADOW_MAP_PIXELS: int = 64
## The decal's box reaches from 0.35 m above the tank's base to 0.65 m below it: the lift platform (its
## rails are 1.6 cm above the base, their lip 12 cm) is inside, the hangar floor 1.12 m lower is not.
const SHADOW_BOX_TOP: float = 0.35
const SHADOW_BOX_BOTTOM: float = -0.65

@onready var _viewport_container: SubViewportContainer = %ViewportContainer
@onready var _viewport: SubViewport = %Viewport
@onready var _environment_node: WorldEnvironment = %Env
@onready var _light_rig: Node3D = %LightRig
@onready var _hangar: Node3D = %Hangar
@onready var _fallback_room: Node3D = %FallbackRoom
@onready var _rig: Node3D = %TankRig
@onready var _hull: Node3D = %Hull
@onready var _turret: Node3D = %Turret
@onready var _camera: Camera3D = %Camera
@onready var _shadow: Decal = %TankShadow

## What the camera is doing: RSC's four states (TankPreviewWindow.as:192-207, see THE ROTATION above). The preview starts
## in IDLE (setCurrentState, :206).
enum OrbitState { IDLE, AUTO, MANUAL, DECELERATION }

## Tanki azimuth of the camera (`cameraContainer.rotationZ`) in degrees, wrapped to [-180, 180). Grows in AUTO.
var _azimuth_degrees: float = INITIAL_AZIMUTH_DEGREES
var _orbit_state: OrbitState = OrbitState.IDLE
## Stand-in for Flash's getTimer(), in ms, advanced by [method advance].
var _clock_msec: float = 0.0
## Time left of IDLE's 10 s (`exitTime - getTimer()`, IdleState.as:28, :33).
var _idle_left_msec: float = AUTO_ROTATION_DELAY_MSEC
## AUTO's `angularSpeed` (AutoRotationState.as:19) and the release's `context.angularSpeed` (TankPreviewContext.as:6) that
## DECELERATION spends, in degrees per second; 0 while the button holds the camera.
var _angular_speed_degrees: float = 0.0
## MANUAL (ManualRotationState.as:20-26): the azimuth and the mouse x of the press, the mouse x now (the stage's mouseX,
## x in the view's pixels; only differences are used), and the clock and azimuth of the last two frames. The remembered
## azimuths are not wrapped, so a turn past +-180 keeps its speed.
var _manual_start_azimuth_degrees: float = 0.0
var _manual_start_x: float = 0.0
var _manual_x: float = 0.0
var _manual_times_msec: PackedFloat64Array = PackedFloat64Array([0.0, 0.0])
var _manual_rotations_degrees: PackedFloat64Array = PackedFloat64Array([0.0, 0.0])
## What GarageHangar.build() answered for the room currently on stage (see [method apply_room]).
var _room_report: Dictionary = {}
## True when the hangar's sky is the background (false with the synthetic room).
var _has_sky: bool = false
## TankModel.signature() of the tank currently built; identical requests skip the rebuild.
var _signature: String = ""
## show_tank() called before _ready(): remembered and applied once the nodes exist.
var _has_pending: bool = false
var _pending_hull_id: String = ""
var _pending_turret_id: String = ""
var _pending_paint_id: String = ""
var _pending_paint: Dictionary = {}
var _pending_hull_modification: int = 0
var _pending_turret_modification: int = 0
var _pending_hull_skin: String = ""
var _pending_turret_skin: String = ""


func _ready() -> void:
	ClassicSkin.apply_window(self, "GARAGE_YOUR_TANK")
	_viewport_container.gui_input.connect(_on_viewport_container_gui_input)
	_viewport.size_changed.connect(_apply_fov)
	_camera.near = CAMERA_NEAR
	_camera.far = CAMERA_FAR
	# The orbit moves the camera on rendered frames (_process), never on a physics tick, so it is not blended between
	# ticks — the pattern of PlayerTank's camera arm. Interpolated, it also printed "[Physics interpolation] Interpolated
	# Camera3D triggered from outside physics process" on every garage visit, a warning that nothing drains without a
	# debugger (perf pass, research perf.md C4: soak_check windowed, logger +1 per cycle).
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rig.position = TANK_OFFSET
	apply_room(GarageHangar.resource_folder())
	_apply_fov()
	_apply_camera()
	set_process(is_visible_in_tree())
	if _has_pending:
		_has_pending = false
		show_tank(_pending_hull_id, _pending_turret_id, _pending_paint_id, _pending_paint,
			_pending_hull_modification, _pending_turret_modification, _pending_hull_skin, _pending_turret_skin)
		_pending_paint = {}


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		ClassicSkin.apply_window(self, "GARAGE_YOUR_TANK")
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		# No per-frame camera orbit while the panel (or an ancestor) is hidden.
		set_process(is_visible_in_tree())
		if not is_visible_in_tree():
			_cancel_drag()
	if what == NOTIFICATION_EXIT_TREE or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_cancel_drag()


func _process(delta: float) -> void:
	advance(delta)


# --- Public API -------------------------------------------------------------------------------


## Rebuilds the tank. [param hull_id] / [param turret_id] are catalog ids (unknown or empty ids fall
## back to hunter / smoky), [param paint_id] and [param paint] are the catalog id and paint object
## {color, accent} of the paint to wear, and the two modification levels are the ones the player owns
## (M0..M3; -1 "not owned" is shown as M0). [param hull_skin] / [param turret_skin] are the skins mounted on the two
## items ("" = the standard look; docs/GARAGE_2017_2019_SPEC.md §4.4 item 5): after Equip in the skins window the
## preview shows the skin (§5.6). The camera does not move: the tank always stands TANK_OFFSET off the orbit centre and
## the camera keeps its azimuth and its rotation state.
func show_tank(hull_id: String, turret_id: String, paint_id: String, paint: Dictionary,
		hull_modification: int = 0, turret_modification: int = 0, hull_skin: String = "",
		turret_skin: String = "") -> void:
	if not is_node_ready():
		_has_pending = true
		_pending_hull_id = hull_id
		_pending_turret_id = turret_id
		_pending_paint_id = paint_id
		_pending_paint = paint
		_pending_hull_modification = hull_modification
		_pending_turret_modification = turret_modification
		_pending_hull_skin = hull_skin
		_pending_turret_skin = turret_skin
		return
	var tank_signature: String = TankModel.signature(hull_id, turret_id, paint, hull_modification,
		turret_modification, paint_id, hull_skin, turret_skin)
	if tank_signature == _signature:
		return
	_signature = tank_signature
	TankModel.build(_hull, _turret, hull_id, turret_id, paint, hull_modification,
		turret_modification, paint_id, hull_skin, turret_skin)
	_update_shadow()


## Puts the hangar and sky of the resource-server folder [param folder] on stage, or the synthetic
## room when that folder cannot give them (one warning says why). Returns GarageHangar.build()'s
## report. Called once from _ready() with the project setting's folder; a dev tool (tools/ui_shot.gd,
## tools/garage_check.gd) calls it again to point the room somewhere else.
func apply_room(folder: String) -> Dictionary:
	var environment: Environment = _environment_node.environment
	for child: Node in _hangar.get_children():
		_hangar.remove_child(child)
		child.queue_free()
	_room_report = GarageHangar.build(_hangar, folder, environment)
	var built: bool = bool(_room_report.get("built", false))
	_has_sky = built and GarageHangar.build_sky(folder, environment)
	if built:
		# New Year's night over the hangar (GarageNewYear, owner request of 2026-11-03): night and snow outside, lights,
		# baubles and two dressed firs inside. Its sky is the night one, so it goes on after the hangar's own.
		GarageNewYear.decorate(_hangar, environment, _light_rig)
	else:
		GarageNewYear.restore(_light_rig, environment)
	if not _has_sky:
		# Back to the synthetic room's own flat background.
		environment.background_mode = Environment.BG_COLOR
		environment.sky = null
	_fallback_room.visible = not built
	_update_shadow()
	return _room_report


## What the last [method apply_room] built: GarageHangar.build()'s dictionary.
func room_report() -> Dictionary:
	return _room_report


## True when the sky picture is the background (the hangar is on stage).
func has_sky() -> bool:
	return _has_sky


## Turns the camera along its orbit by [param seconds] of AUTO at its full speed (5 deg/s, AutoRotationState.as:11), the
## azimuth growing (`+=`, :44). The tank does not move. What a tool calls to photograph a later azimuth; it does not touch
## the rotation state (see [method advance] for that).
func advance_orbit(seconds: float) -> void:
	_azimuth_degrees = wrapf(_azimuth_degrees + AUTO_MAX_DEGREES_PER_SECOND * seconds, -180.0, 180.0)
	_apply_camera()


## One frame of [param seconds]: the current state's update (onEnterFrame -> updateCurrentState,
## TankPreviewWindow.as:186-190), see THE ROTATION in the header. _process() calls it every frame while the preview is
## visible; a tool calls it to step time exactly.
func advance(seconds: float) -> void:
	var step_seconds: float = maxf(seconds, 0.0)
	_clock_msec += step_seconds * 1000.0
	match _orbit_state:
		OrbitState.IDLE:
			# IdleState.update (:31-37): at exitTime the state machine enters AUTO; nothing turns in this frame.
			_idle_left_msec -= step_seconds * 1000.0
			if _idle_left_msec <= 0.0:
				_enter_auto()
		OrbitState.AUTO:
			# AutoRotationState.update (:40-69).
			var dt: float = step_seconds if step_seconds != 0.0 else ZERO_DT_SECONDS
			if _angular_speed_degrees < AUTO_MAX_DEGREES_PER_SECOND:
				_angular_speed_degrees = minf(_angular_speed_degrees + AUTO_ACCELERATION_DEGREES_PER_SECOND2 * dt,
					AUTO_MAX_DEGREES_PER_SECOND)
			_set_azimuth(_azimuth_degrees + _angular_speed_degrees * dt)
		OrbitState.MANUAL:
			# ManualRotationState.update (:51-58).
			var rotation: float = _manual_rotation()
			_set_azimuth(rotation)
			_manual_times_msec[1] = _manual_times_msec[0]
			_manual_times_msec[0] = _clock_msec
			_manual_rotations_degrees[1] = _manual_rotations_degrees[0]
			_manual_rotations_degrees[0] = rotation
		OrbitState.DECELERATION:
			# RotationDecelerationState.update (:38-53).
			_set_azimuth(_azimuth_degrees + _angular_speed_degrees * step_seconds)
			if absf(_angular_speed_degrees) > DECELERATION_STOP_DEGREES_PER_SECOND:
				_angular_speed_degrees *= exp(-DECELERATION_RATE * step_seconds)
			else:
				_angular_speed_degrees = 0.0
				_enter_idle()


## The camera's Tanki azimuth in degrees, [-180, 180).
func orbit_azimuth_degrees() -> float:
	return _azimuth_degrees


## What the camera is doing: an [enum OrbitState] value.
func orbit_state() -> OrbitState:
	return _orbit_state


## The camera's turning speed in degrees per second: AUTO's own speed, or what the release left for DECELERATION;
## 0 while the camera rests or the button holds it.
func angular_speed_degrees() -> float:
	return _angular_speed_degrees


## The 3D view's width in pixels (`camera.view.width`, the width MANUAL turns a full circle over).
func view_width() -> float:
	return _viewport_container.size.x


func orbit_camera() -> Camera3D:
	return _camera


## The node the hull and turret are built under. It stands TANK_OFFSET off the orbit centre and is never rotated.
func tank_rig() -> Node3D:
	return _rig


## The vertical field of view (degrees) of a Godot camera that shows what the original's camera shows
## in a [param view_width] x [param view_height] view.
##
## Alternativa measures its field of view along the DIAGONAL of the view, not vertically: with
## viewSizeX = width / 2 and viewSizeY = height / 2, AS/alternativa/engine3d/core/Camera3D.as:424-426 defines
##     focalLength = sqrt(viewSizeX^2 + viewSizeY^2) / tan(fov / 2)
## and a point at height y projects to y * focalLength / z. The top edge of the view is viewSizeY, so
##     tan(vertical_fov / 2) = viewSizeY / focalLength
##                           = viewSizeY * tan(fov / 2) / sqrt(viewSizeX^2 + viewSizeY^2)
##                           = height * tan(fov / 2) / sqrt(width^2 + height^2)
## and for the default fov of 90 deg (tan = 1) vertical_fov = 2 * atan(height / sqrt(width^2 + height^2)):
## 51.3 deg at the 1176 x 644 view of the owner's screenshot, 52.2 deg at 16:9, 70.5 deg at 1:1. The
## view is re-measured on every resize (the original does not re-touch the fov either, so its
## vertical field of view follows the window's aspect the same way).
static func vertical_fov_degrees(view_width: float, view_height: float) -> float:
	if view_width <= 0.0 or view_height <= 0.0:
		return FALLBACK_VERTICAL_FOV_DEGREES
	var half_tangent: float = view_height * tan(deg_to_rad(REFERENCE_DIAGONAL_FOV_DEGREES) * 0.5) \
		/ sqrt(view_width * view_width + view_height * view_height)
	return rad_to_deg(2.0 * atan(half_tangent))


## Where the camera stands relative to the orbit centre (Godot axes, metres), for [param azimuth_degrees].
## Tanki's camera is R_z(azimuth) applied to (0, -d cos p, d sin p); Godot's axes are Tanki's
## (x, z, -y), which gives (d cos p sin a, d sin p, d cos p cos a). The distance is always the
## original's 9.5 m (there is no zoom).
static func orbit_position(azimuth_degrees: float) -> Vector3:
	var azimuth: float = deg_to_rad(azimuth_degrees)
	var pitch: float = deg_to_rad(ORBIT_PITCH_DEGREES)
	var radius: float = ORBIT_DISTANCE
	var horizontal: float = radius * cos(pitch)
	return Vector3(horizontal * sin(azimuth), radius * sin(pitch), horizontal * cos(azimuth))


# --- Shadow ------------------------------------------------------------------------------------


## Sizes, places and paints the shadow decal for the hull that is built; hidden without a hangar (the
## synthetic room's lit floor already takes the sun's shadow) or without a hull.
func _update_shadow() -> void:
	var footprint: Rect2 = _hull_footprint()
	var built: bool = bool(_room_report.get("built", false))
	_shadow.visible = built and footprint.size.x > 0.0 and footprint.size.y > 0.0
	if not _shadow.visible:
		return
	var box: Vector2 = footprint.size + Vector2.ONE * SHADOW_BLUR_METERS * 2.0
	var center: Vector2 = footprint.position + footprint.size * 0.5
	_shadow.size = Vector3(box.x, SHADOW_BOX_TOP - SHADOW_BOX_BOTTOM, box.y)
	_shadow.position = _rig.position + Vector3(center.x, (SHADOW_BOX_TOP + SHADOW_BOX_BOTTOM) * 0.5, center.y)
	_shadow.modulate = SHADOW_COLOR
	_shadow.texture_albedo = ImageTexture.create_from_image(shadow_image(footprint.size))


## The hull's footprint on the ground (x, z in metres, tank frame): the union of the meshes built under
## the hull root, the tracks included. An empty Rect2 when there is none (no model files).
func _hull_footprint() -> Rect2:
	var has_box: bool = false
	var box: AABB = AABB()
	for child: Node in _hull.get_children():
		var instance: MeshInstance3D = child as MeshInstance3D
		if instance == null or instance.mesh == null:
			continue
		var mesh_box: AABB = instance.mesh.get_aabb()
		box = mesh_box if not has_box else box.merge(mesh_box)
		has_box = true
	if not has_box:
		return Rect2()
	return Rect2(box.position.x, box.position.z, box.size.x, box.size.z)


## The decal's picture: white with an alpha mask that is 1 inside a rounded rectangle of
## [param footprint] metres and falls to 0 over SHADOW_BLUR_METERS outside it. The picture covers the
## footprint plus that blur on every side, which is the decal's size (see [method _update_shadow]).
static func shadow_image(footprint: Vector2) -> Image:
	var box: Vector2 = footprint + Vector2.ONE * SHADOW_BLUR_METERS * 2.0
	var half: Vector2 = footprint * 0.5 - Vector2.ONE * SHADOW_CORNER_METERS
	half = half.max(Vector2.ZERO)
	var image: Image = Image.create(SHADOW_MAP_PIXELS, SHADOW_MAP_PIXELS, false, Image.FORMAT_RGBA8)
	var pixels: float = float(SHADOW_MAP_PIXELS)
	for row: int in SHADOW_MAP_PIXELS:
		for column: int in SHADOW_MAP_PIXELS:
			var point: Vector2 = Vector2(((float(column) + 0.5) / pixels - 0.5) * box.x,
				((float(row) + 0.5) / pixels - 0.5) * box.y)
			var outside: Vector2 = point.abs() - half
			var distance: float = outside.max(Vector2.ZERO).length() + minf(maxf(outside.x, outside.y), 0.0) 				- SHADOW_CORNER_METERS
			image.set_pixel(column, row, Color(1.0, 1.0, 1.0, 1.0 - smoothstep(0.0, SHADOW_BLUR_METERS, distance)))
	return image


# --- Input ------------------------------------------------------------------------------------


## The 3D view's mouse (see THE ROTATION above). Only the left button turns the camera; the wheel is taken and does
## nothing; other buttons pass.
func _on_viewport_container_gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null:
		match button.button_index:
			MOUSE_BUTTON_LEFT:
				if button.pressed:
					_enter_manual(button.position.x)
				elif _orbit_state == OrbitState.MANUAL:
					_release(button.position.x)
				_viewport_container.accept_event()
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
				_viewport_container.accept_event()
			_:
				pass
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null and _orbit_state == OrbitState.MANUAL:
		if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			# The release never reached the view (ASSUMPTION: end the press without speed).
			_cancel_drag()
			return
		# The stage's mouseX moves; the camera follows it at once, the frame history only on the next frame (update).
		_manual_x = motion.position.x
		_set_azimuth(_manual_rotation())
		_viewport_container.accept_event()


# --- Rotation states (AS/alternativa/tanks/gui/tankpreview/*.as) ------------------------------


## ManualRotationState.enter (:40-49): the azimuth and the mouse x are held, both frame slots get now.
func _enter_manual(x: float) -> void:
	_orbit_state = OrbitState.MANUAL
	_angular_speed_degrees = 0.0
	_manual_start_azimuth_degrees = _azimuth_degrees
	_manual_start_x = x
	_manual_x = x
	_manual_times_msec[0] = _clock_msec
	_manual_times_msec[1] = _clock_msec
	_manual_rotations_degrees[0] = _azimuth_degrees
	_manual_rotations_degrees[1] = _azimuth_degrees


## getRotationZ (:77-81), unwrapped: the held azimuth plus a full turn per view width the mouse went LEFT.
func _manual_rotation() -> float:
	var width: float = view_width()
	if width <= 0.0:
		return _manual_start_azimuth_degrees
	return _manual_start_azimuth_degrees + (_manual_start_x - _manual_x) * DRAG_DEGREES_PER_VIEW_WIDTH / width


## onStageMouseUp (:65-75): the camera goes to the release's x, and DECELERATION gets the speed since the frame before
## the last (0.1 s when no time passed).
func _release(x: float) -> void:
	_manual_x = x
	var rotation: float = _manual_rotation()
	_set_azimuth(rotation)
	var dt: float = (_clock_msec - _manual_times_msec[1]) / 1000.0
	if dt == 0.0:
		dt = ZERO_DT_SECONDS
	_angular_speed_degrees = (rotation - _manual_rotations_degrees[1]) / dt
	# RotationDecelerationState.enter (:32-36): its first update spends the next frame's time.
	_orbit_state = OrbitState.DECELERATION


## A press that cannot finish normally (tree exit, hidden, focus lost, the release lost): no speed, the camera rests.
func _cancel_drag() -> void:
	if _orbit_state != OrbitState.MANUAL:
		return
	_angular_speed_degrees = 0.0
	_enter_idle()


## IdleState.enter (:25-29): the 10 s start now.
func _enter_idle() -> void:
	_orbit_state = OrbitState.IDLE
	_idle_left_msec = AUTO_ROTATION_DELAY_MSEC


## AutoRotationState.enter (:33-38): from speed 0; the first update spends the next frame's time.
func _enter_auto() -> void:
	_orbit_state = OrbitState.AUTO
	_angular_speed_degrees = 0.0


# --- Camera -----------------------------------------------------------------------------------


func _apply_fov() -> void:
	var view: Vector2i = _viewport.size
	_camera.fov = vertical_fov_degrees(float(view.x), float(view.y))


## The azimuth, wrapped, and the camera there.
func _set_azimuth(azimuth_degrees: float) -> void:
	_azimuth_degrees = wrapf(azimuth_degrees, -180.0, 180.0)
	_apply_camera()


## The camera on its orbit, looking at the orbit centre: RSC's plain Camera3D in the turned container (no extra pitch).
func _apply_camera() -> void:
	_camera.position = orbit_position(_azimuth_degrees)
	_camera.look_at(Vector3.ZERO)
	_light_rig.rotation_degrees = Vector3(0.0, _azimuth_degrees - LIGHT_RIG_REFERENCE_AZIMUTH_DEGREES, 0.0)
