class_name BonusCords
extends MeshInstance3D
## The twelve ropes between a falling crate and its canopy (docs/DROP_ZONES_SPEC.md §3).
##
## A faithful rebuild of `alternativa.tanks.bonuses.Cords`, which is not twelve ribbons but a cone of
## twelve triangles, each one spanning from the crate's top face to two neighbouring points on the
## canopy's rim, with the whole `cords.png` stretched over it:
##
##   * the crate's anchor gets UV (0, 1) — the texture's bottom-left corner;
##   * rim point i gets UV (0, 0) — its top-left corner;
##   * rim point i+1 gets UV (1, 1) — its bottom-right corner.
##
## `cords.png` is a 100 x 100 atlas that is transparent everywhere except its left column and its top
## and bottom rows, which are rope. So a triangle's left edge (u = 0) draws the rope to rim point i,
## its bottom edge (v = 1) draws the rope to rim point i+1, and its interior is the empty air between
## them. Twelve triangles therefore draw twelve ropes and nothing else, which is why the original
## never needed ribbon geometry — and why the cut-out-one-strand reading of that file, which this
## replaces, could only ever produce four.
##
## Both ends move under different rotations, so the geometry is rebuilt from the two transforms every
## frame, in world space, exactly as the original's `updateVertices` does. The node is [member
## Node3D.top_level] with an identity transform for that reason: its vertices ARE world positions.
##
## The original draws each triangle twice, with both windings, because an Alternativa material is
## one-sided; the material here is [constant BaseMaterial3D.CULL_DISABLED], which is the same picture
## from half the triangles.

## Ropes from the crate to the rim — `Parachute.NUM_STRAPS`.
const STRAP_COUNT: int = BonusParachute.STRAP_COUNT

var _alpha: float = 1.0
var _material: StandardMaterial3D = null
var _immediate: ImmediateMesh = null
## The rim points in the canopy's own space, built once.
var _rim_points: PackedVector3Array = PackedVector3Array()


## The cords, or null when `cords.png` is missing — the parachute then simply has no visible ropes,
## which is what the original does with a missing resource.
static func create() -> BonusCords:
	var source: StandardMaterial3D = BonusAssets.cords_material()
	if source == null:
		return null
	var cords: BonusCords = BonusCords.new()
	cords.name = "Cords"
	cords._material = source.duplicate() as StandardMaterial3D
	cords._immediate = ImmediateMesh.new()
	cords.mesh = cords._immediate
	cords.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The crate's own visual layer, so no drop-zone icon is ever projected onto the ropes.
	cords.layers = GraphicsSettings.BONUS_VISUAL_LAYER
	# World-space vertices: the node must not be moved by whatever it is parented to.
	cords.top_level = true
	cords.transform = Transform3D.IDENTITY
	for strap: int in STRAP_COUNT:
		var angle: float = TAU * float(strap) / float(STRAP_COUNT)
		# Tanki's (R cos, R sin, 0) on the rim plane, in Godot axes.
		cords._rim_points.append(Vector3(BonusParachute.RIM_RADIUS * cos(angle), 0.0,
			-BonusParachute.RIM_RADIUS * sin(angle)))
	return cords


func set_alpha(value: float) -> void:
	_alpha = clampf(value, 0.0, 1.0)
	_material.albedo_color = Color(1.0, 1.0, 1.0, _alpha)


## Rebuilds the cone between [param crate_transform] (the crate's pose, scale excluded) and
## [param canopy_transform] (the canopy's). Both are world transforms. [param apex_height] is where the cords meet over
## the crate's centre ([method BonusCrate.cord_apex_height]).
func rebuild(crate_transform: Transform3D, canopy_transform: Transform3D,
		apex_height: float = BonusCrate.HALF_SIZE) -> void:
	var apex: Vector3 = crate_transform * Vector3(0.0, apex_height, 0.0)
	var rim: PackedVector3Array = PackedVector3Array()
	for point: Vector3 in _rim_points:
		rim.append(canopy_transform * point)
	_immediate.clear_surfaces()
	_immediate.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _material)
	for strap: int in STRAP_COUNT:
		var near_point: Vector3 = rim[strap]
		var far_point: Vector3 = rim[(strap + 1) % STRAP_COUNT]
		var normal: Vector3 = (near_point - apex).cross(far_point - apex)
		normal = normal.normalized() if normal.length_squared() > 0.0 else Vector3.UP
		_add_vertex(normal, Vector2(0.0, 1.0), apex)
		_add_vertex(normal, Vector2(0.0, 0.0), near_point)
		_add_vertex(normal, Vector2(1.0, 1.0), far_point)
	_immediate.surface_end()


func _add_vertex(normal: Vector3, uv: Vector2, point: Vector3) -> void:
	_immediate.surface_set_normal(normal)
	_immediate.surface_set_uv(uv)
	_immediate.surface_add_vertex(point)
