class_name ProximityMine
extends Node3D
## One mine on the field — the port of client-main `ProximityMine.as` (alternativa/tanks/models/battlefield/mine;
## docs/MINES_SPEC.md; owner request of 2026-09-24: TankiVerse parity). Presentation and the local trigger's bookkeeping
## only: the server placed it, arms it, and decides who set it off ([MineField]).
##
## Its life on screen, as the reference draws it:
## - unarmed: visible to everybody, its alpha blinking ever faster (the `Blinker` below, :27-31, :50, :124-127);
## - arming (`arm`, :84-91): alpha 1, and the flash — the colour offset rises 0 → 204 over 100 ms and falls back over
##   300 ms (`updateFlash` :231-259), shown to everyone whatever the distance;
## - armed, flash over (`update` :128-151): hidden while the local tank is dead or absent; for a mine that can go off
##   under the local tank (an enemy's) the 15 / 5 m fade from the local body centre (`updateVisibility` :184-230, with
##   the scoped shaft's angular pseudo-distance); any other mine (own, a teammate's) simply visible.

const FLASH_GROW: int = 1
const FLASH_FADE: int = 2
const FLASH_DONE: int = 3
## `INITIAL_BLINK_INTERVAL 320`, `MIN_BLINK_INTERVAL 22`, `BLINK_INTERVAL_DECREMENT 12`, `ALPHA_MIN 0.2`, max 1,
## `BLINK_SPEED_COEFF 10` (ProximityMine.as:27-31, :50).
const INITIAL_BLINK_INTERVAL_MS: int = 320
const MIN_BLINK_INTERVAL_MS: int = 22
const BLINK_INTERVAL_DECREMENT_MS: int = 12
const ALPHA_MIN: float = 0.2
const ALPHA_MAX: float = 1.0
const BLINK_SPEED_COEFF: float = 10.0
## `armedFlashDuration 100`, `armedFlashFadeDuration 300`, `flashChannelOffset 204` (BattleMinesModel.as:119-121).
const ARMED_FLASH_MS: int = 100
const ARMED_FLASH_FADE_MS: int = 300
const FLASH_CHANNEL_OFFSET: float = 204.0
## mine.cfg `farVisibilityRadius 15`, `nearVisibilityRadius 5` (metres; BattleMinesModel.as:122-123 × 100 cm).
const FAR_VISIBILITY_METRES: float = 15.0
const NEAR_VISIBILITY_METRES: float = 5.0
## The scoped shaft: a mine within 15° of the scope is seen at the pseudo-distance `angle° × (near + far) / 20` —
## (5 + 15) / 20 = 1 m per degree (ProximityMine.as:194-210).
const SHAFT_SCOPE_ANGLE_DEGREES: float = 15.0
const SHAFT_METRES_PER_DEGREE: float = (NEAR_VISIBILITY_METRES + FAR_VISIBILITY_METRES) / 20.0
const SHADER: Shader = preload("res://scenes/battle/mines/mine_flash.gdshader")

var mine_id: String = ""
var owner_id: String = ""
## "red" | "blue" | "" (DM or an owner the roster does not know).
var owner_team: String = ""
## "red" | "blue" | "green" | "yellow" — the texture it was built with.
var colour: String = "yellow"
## The server's anchor (the owner's body centre when it was put down).
var anchor: Vector3 = Vector3.ZERO
## Where it lies: the map under the anchor, and that surface's normal.
var ground_point: Vector3 = Vector3.ZERO
var normal: Vector3 = Vector3.UP
var armed: bool = false
## The local trigger (MineField): a touch was reported, when, and whether the server said "not yours to touch"
## (`unknown_target`), after which this client never reports it again.
var touch_sent: bool = false
var touch_ms: int = 0
var touch_blocked: bool = false

var _mesh_instance: MeshInstance3D = null
var _material: ShaderMaterial = null
var _alpha: float = 1.0
var _flash_offset: float = 0.0
var _flash_state: int = FLASH_DONE
var _flash_base_ms: int = 0
# The reference Blinker (alternativa/tanks/sfx/Blinker.as), for the unarmed blink.
var _blink_value: float = ALPHA_MAX
var _blink_speed: float = 0.0
var _blink_interval: int = INITIAL_BLINK_INTERVAL_MS
var _blink_switch_ms: int = 0


## Builds the mine of [param id] for [param owner] with [param mesh] (null when the model is not on this machine) and
## [param texture], at [param point] on a surface of [param surface_normal] — its up is the surface normal, as
## `setPosition` turns the reference's (:92-109).
func setup(id: String, owner: String, team: String, mine_colour: String, server_anchor: Vector3, point: Vector3,
		surface_normal: Vector3, mesh: Mesh, texture: Texture2D, now_ms: int) -> void:
	mine_id = id
	owner_id = owner
	owner_team = team
	colour = mine_colour
	anchor = server_anchor
	ground_point = point
	normal = surface_normal.normalized() if surface_normal.length_squared() > 0.000001 else Vector3.UP
	name = "Mine_" + id.validate_node_name()
	_material = ShaderMaterial.new()
	_material.shader = SHADER
	_material.set_shader_parameter(&"albedo_texture", texture)
	_material.set_shader_parameter(&"has_texture", texture != null)
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.name = "Mesh"
	_mesh_instance.mesh = mesh
	_mesh_instance.material_override = _material
	_mesh_instance.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	add_child(_mesh_instance)
	# `init` (:157-177): alpha 1, visible, unarmed, no flash, the blinker started now.
	_blink_init(now_ms)
	_set_alpha(1.0)
	_set_flash(0.0)
	visible = true


## Placed once it is in the tree (global transform).
func _enter_tree() -> void:
	var up: Vector3 = normal
	global_transform = Transform3D(Basis(Quaternion(Vector3.UP, up)), ground_point)


## `arm` (:84-91): armed, the flash starts, alpha 1.
func arm(now_ms: int) -> void:
	armed = true
	_flash_base_ms = now_ms
	_flash_state = FLASH_GROW
	_set_alpha(1.0)
	visible = true


## `canExplode` (:114-121): a mine the LOCAL tank can set off — armed, not its own, and (in a team battle) not its own
## team's. [param local_alive] is the reference's `enabled`, a living tank (the phantom included — only the trigger,
## MineField, also needs an active tank).
func can_explode(local_id: String, local_team: String, team_mode: bool, local_alive: bool) -> bool:
	if not armed or not local_alive or owner_id == local_id:
		return false
	return not team_mode or owner_team.is_empty() or owner_team != local_team


## `update` (:122-151), once per rendered frame. [param local_alive] false = the reference's "local tank null or health
## 0"; [param enemy] = [method can_explode] for the local tank; [param distance] its body centre's distance to the mine
## (already the shaft's pseudo-distance when scoped).
func update(now_ms: int, delta_ms: int, local_alive: bool, enemy: bool, distance: float) -> void:
	if not armed:
		_set_alpha(_blink_update(now_ms, delta_ms))
		return
	if _flash_state != FLASH_DONE:
		_update_flash(now_ms)
		return
	if not local_alive:
		visible = false
		return
	if not enemy:
		visible = true
		return
	# `updateVisibility` (:184-230).
	if distance > FAR_VISIBILITY_METRES:
		visible = false
		return
	visible = true
	if distance < NEAR_VISIBILITY_METRES:
		_set_alpha(1.0)
	else:
		_set_alpha((FAR_VISIBILITY_METRES - distance) / (FAR_VISIBILITY_METRES - NEAR_VISIBILITY_METRES))


## The mine's display state (tools): `{ id, owner, colour, armed, visible, alpha, flash, point, normal }`.
func state() -> Dictionary:
	return {"id": mine_id, "owner": owner_id, "colour": colour, "armed": armed, "visible": visible, "alpha": _alpha,
		"flash": _flash_offset, "flashing": _flash_state != FLASH_DONE, "point": ground_point, "normal": normal,
		"touchSent": touch_sent, "touchBlocked": touch_blocked, "hasMesh": _mesh_instance != null and _mesh_instance.mesh != null}


# --- The arming flash ----------------------------------------------------------------------------------------------


## `updateFlash` (:231-259): grow for 100 ms, then fade over 300 ms (the base moved to the fade's end), then done.
func _update_flash(now_ms: int) -> void:
	match _flash_state:
		FLASH_GROW:
			if now_ms < _flash_base_ms + ARMED_FLASH_MS:
				_set_flash(FLASH_CHANNEL_OFFSET * float(now_ms - _flash_base_ms) / float(ARMED_FLASH_MS))
			else:
				_set_flash(FLASH_CHANNEL_OFFSET)
				_flash_base_ms += ARMED_FLASH_MS + ARMED_FLASH_FADE_MS
				_flash_state = FLASH_FADE
		FLASH_FADE:
			if now_ms < _flash_base_ms:
				_set_flash(FLASH_CHANNEL_OFFSET * float(_flash_base_ms - now_ms) / float(ARMED_FLASH_FADE_MS))
			else:
				_set_flash(0.0)
				_flash_state = FLASH_DONE


## [param offset] in the reference's 0..255 channel units.
func _set_flash(offset: float) -> void:
	# `setColorOffset(uint)`: the ColorTransform offsets are whole channel values.
	_flash_offset = floorf(maxf(offset, 0.0)) / 255.0
	if _material != null:
		_material.set_shader_parameter(&"flash_offset", _flash_offset)


func _set_alpha(alpha: float) -> void:
	_alpha = clampf(alpha, 0.0, 1.0)
	if _material != null:
		_material.set_shader_parameter(&"mine_alpha", _alpha)


# --- Blinker (client-main alternativa/tanks/sfx/Blinker.as:18-89) ------------------------------------------------


func _blink_init(now_ms: int) -> void:
	_blink_value = ALPHA_MAX
	_blink_interval = INITIAL_BLINK_INTERVAL_MS
	_blink_speed = _blink_speed_for(-1.0)
	_blink_switch_ms = now_ms + _blink_interval


func _blink_update(now_ms: int, delta_ms: int) -> float:
	_blink_value = clampf(_blink_value + _blink_speed * float(delta_ms), ALPHA_MIN, ALPHA_MAX)
	if now_ms >= _blink_switch_ms:
		if _blink_interval > MIN_BLINK_INTERVAL_MS:
			_blink_interval = maxi(_blink_interval - BLINK_INTERVAL_DECREMENT_MS, MIN_BLINK_INTERVAL_MS)
		_blink_switch_ms = now_ms + _blink_interval
		_blink_speed = _blink_speed_for(1.0 if _blink_speed < 0.0 else -1.0)
	return _blink_value


func _blink_speed_for(direction: float) -> float:
	return direction * BLINK_SPEED_COEFF * (ALPHA_MAX - ALPHA_MIN) / float(_blink_interval)
