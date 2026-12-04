class_name DominationBeam
extends MeshInstance3D
## One capture beam from a tank on a CP point to the point (objectives port, owner request of 2026-09-24: TankiVerse parity,
## decision O2): a port of client-main dom/sfx/DominationBeamEffect.as, AnimatedBeam.as and AllBeamProperties.as.
##
## - From the turret's origin 1 m up (`conZOffset` 100, DominationBeamEffect.as:18, :57-66) to the point 3 m above its
##   keypoint, in the plane that contains the beam and faces the camera (SFXUtils.alignObjectPlaneToView).
## - Three quads (AnimatedBeam): a tip, the scrolling middle and a tip, all `beam_width` wide; each tip as long as the width
##   (setBeamWidth → setTipLength). The effective properties are the console defaults createProperties reads
##   (AllBeamProperties.as:12-16): width 100 (1 m), unit length 500 (5 m), animation speed −0.6 per second, u range 0.6,
##   alpha 1. The middle's v runs `segment length / unit length` and slides by the speed (wrapped to 0..1); u spans
##   0.5 ∓ 0.3. A beam shorter than `1 + 2 × tip` is hidden (setLength).
## - Team textures AllBeamProperties_{blue,red}Ray (repeating) and …RayTip, unlit.

const WIDTH: float = 1.0
const UNIT_LENGTH: float = 5.0
const ANIMATION_SPEED: float = -0.6
const U_RANGE: float = 0.6
const Z_OFFSET: float = 1.0
const MIN_LENGTH: float = 0.01 + 2.0 * WIDTH
const SYMBOL_PREFIX: String = "alternativa.tanks.models.dom.sfx.AllBeamProperties_"

var _tank: Node3D = null
var _end: Vector3 = Vector3.ZERO
var _v_offset: float = 0.0
var _mesh: ImmediateMesh = ImmediateMesh.new()
var _tip_material: StandardMaterial3D = null
var _ray_material: StandardMaterial3D = null
## "blue" / "red" -> [tip, ray]: the two materials of that team's beams, shared by every beam of the team (perf pass:
## nothing in them is per beam, and each beam built its own pair). Made on first use and never written again — the
## pattern of SplashWeapon's static ray material.
static var _team_materials: Dictionary = {}


## [param tank] is the occupant's tank (PlayerTank or RemoteTank), [param point_top] the point 3 m above its keypoint.
func setup(tank: Node3D, point_top: Vector3, team: String) -> void:
	_tank = tank
	_end = point_top
	var pair: Array = _materials_of("blue" if team == "blue" else "red")
	_tip_material = pair[0]
	_ray_material = pair[1]
	mesh = _mesh
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	top_level = true
	global_transform = Transform3D.IDENTITY


## The occupant's tank this beam starts at (tools).
func get_tank() -> Node3D:
	return _tank


## [tip, ray] of [param team_name] ("blue" / "red"): unshaded, alpha-blended, both sides, the team's AllBeamProperties
## textures; the middle repeats.
static func _materials_of(team_name: String) -> Array:
	if _team_materials.has(team_name):
		return _team_materials[team_name]
	var prefix: String = SYMBOL_PREFIX + team_name
	var tip: StandardMaterial3D = StandardMaterial3D.new()
	var ray: StandardMaterial3D = StandardMaterial3D.new()
	for material: StandardMaterial3D in [tip, ray]:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.vertex_color_use_as_albedo = false
	tip.albedo_texture = ClassicSkin.texture(prefix + "RayTip")
	ray.albedo_texture = ClassicSkin.texture(prefix + "Ray")
	ray.texture_repeat = true
	tip.texture_repeat = false
	var pair: Array = [tip, ray]
	_team_materials[team_name] = pair
	return pair


func _process(delta: float) -> void:
	_v_offset += ANIMATION_SPEED * delta
	if _v_offset < 0.0:
		_v_offset += 1.0
	elif _v_offset > 1.0:
		_v_offset -= 1.0
	_rebuild()


func _rebuild() -> void:
	_mesh.clear_surfaces()
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or _tank == null or not is_instance_valid(_tank) or not _tank.is_visible_in_tree():
		return
	var start: Vector3 = _turret_origin() + Vector3.UP * Z_OFFSET
	var axis: Vector3 = _end - start
	var length: float = axis.length()
	if length < MIN_LENGTH:
		return
	axis /= length
	var side: Vector3 = axis.cross(camera.global_position - start)
	if side.length_squared() < 1e-8:
		return
	side = side.normalized() * (WIDTH * 0.5)
	var u0: float = 0.5 * (1.0 - U_RANGE)
	var u1: float = 0.5 * (1.0 + U_RANGE)
	var tip_end: Vector3 = start + axis * WIDTH
	var tail_start: Vector3 = start + axis * (length - WIDTH)
	var middle_v: float = (length - 2.0 * WIDTH) / UNIT_LENGTH + _v_offset
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _tip_material)
	# First tip: v 1 at the tank, 0 where the middle starts; last tip: v 0 → 1 at the point.
	_quad(start, tip_end, side, Vector2(u0, 1.0), Vector2(u1, 1.0), Vector2(u1, 0.0), Vector2(u0, 0.0))
	_quad(tail_start, _end, side, Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, 1.0), Vector2(u0, 1.0))
	_mesh.surface_end()
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _ray_material)
	_quad(tip_end, tail_start, side, Vector2(u0, _v_offset), Vector2(u1, _v_offset), Vector2(u1, middle_v), Vector2(u0, middle_v))
	_mesh.surface_end()


## One quad from [param from] to [param to], ±[param side] wide; the UVs of its corners in AnimatedBeam's a, b, c, d order
## (−x at the near end, +x at the near end, +x at the far end, −x at the far end).
func _quad(from: Vector3, to: Vector3, side: Vector3, a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> void:
	var va: Vector3 = from - side
	var vb: Vector3 = from + side
	var vc: Vector3 = to + side
	var vd: Vector3 = to - side
	# The two triangles a b c, a c d, vertex by vertex (no per-frame arrays: every beam rebuilds every frame).
	_vertex(a, va)
	_vertex(b, vb)
	_vertex(c, vc)
	_vertex(a, va)
	_vertex(c, vc)
	_vertex(d, vd)


func _vertex(uv: Vector2, position_value: Vector3) -> void:
	_mesh.surface_set_uv(uv)
	_mesh.surface_add_vertex(position_value)


func _turret_origin() -> Vector3:
	if _tank is PlayerTank:
		return (_tank as PlayerTank).get_turret_transform_interpolated().origin
	return _tank.get_global_transform_interpolated().origin
