class_name BonusParachute
extends Node3D
## The canopy over a falling crate: the original's two models, `para` (the outside) and `para_in`
## (the face seen from below), drawn as one object (docs/DROP_ZONES_SPEC.md §3).
##
## This is `alternativa.tanks.bonuses.Parachute`. Both models are used exactly as they come out of
## the 3DS: their own origin is the RIM of the canopy — measured, the AABB runs from y = 0 to
## y = 2.12 m and from -2.66 m to +2.66 m across — so the node's origin is the ring the cords reach
## up to and the dome sits above it. Nothing here re-centres them; the rig hangs this node
## [constant BonusBox.PARACHUTE_OFFSET] below the swing's pivot and the geometry lands where the
## original puts it.
##
## [constant RIM_RADIUS] is the original's `Parachute.RADIUS`, and the model agrees with it to four
## digits, which is the check that the two halves and the cords were exported from the same source.
##
## [b]The two halves are one surface drawn from its two sides.[/b] `para` and `para_in` are the same
## 60 triangles with identical positions and UVs, wound opposite ways: `para` faces out and up,
## `para_in` in and down. The original's materials are one-sided, so it shows the light outer canopy
## from outside and the dark lining from below and never both on one pixel (ORIG `Parachute.as:18-24`
## puts both in one container). Both halves are therefore drawn CULL_BACK here; drawn double-sided
## they z-fought over every pixel of the canopy, which is the flicker fixed on 2026-09-24
## (docs/DROP_ZONES_SPEC.md §3, DECISIONS X5).

## Where the cords meet the canopy, in metres — `Parachute.RADIUS` (266 Tanki units).
const RIM_RADIUS: float = 2.66
## Cords running from the crate up to the rim — `Parachute.NUM_STRAPS`.
const STRAP_COUNT: int = 12
## [b]ASSUMPTION — an engineering tie-break, not a Tanki value.[/b] The two halves share one AABB, so
## while they are alpha-blended (the 1 s fade-in, and the 1 s release) their sort depth ties and
## Godot's transparent sort could swap them from frame to frame. This nudges the outer half later
## in the back-to-front order: the lining is drawn first and the canopy over it, which is right from
## every side — the canopy is a convex cap, so a ray that meets both meets the outside first, and a
## ray from below meets only the lining (the outside is culled). Any small positive number works as
## long as it stays below the gap to other transparent effects; [code]render_priority[/code] is
## not used because it is global and would lift the canopy over every transparent effect in the
## battle.
const OUTER_SORTING_OFFSET: float = 0.01
## Index of the outer half in [method BonusAssets.parachute_meshes] (`para`, then `para_in`).
const OUTER_HALF_INDEX: int = 0

var _alpha: float = 1.0
var _materials: Array[StandardMaterial3D] = []


## The canopy, or null when neither model loaded (the crate then simply falls bare, which is what the
## original does when its resources are missing).
static func create() -> BonusParachute:
	var meshes: Array[ArrayMesh] = BonusAssets.parachute_meshes()
	var canopy: BonusParachute = BonusParachute.new()
	canopy.name = "Parachute"
	var added: bool = false
	for index: int in meshes.size():
		if meshes[index] == null:
			continue
		var half: MeshInstance3D = MeshInstance3D.new()
		half.name = "Canopy_%d" % index
		half.mesh = meshes[index]
		if index == OUTER_HALF_INDEX:
			half.sorting_offset = OUTER_SORTING_OFFSET
		half.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# The crate's own visual layer, so no drop-zone icon is ever projected onto the canopy.
		half.layers = GraphicsSettings.BONUS_VISUAL_LAYER
		var material: StandardMaterial3D = BonusParachute._own_material(meshes[index])
		half.set_surface_override_material(0, material)
		canopy._materials.append(material)
		canopy.add_child(half)
		added = true
	if not added:
		canopy.free()
		return null
	return canopy


## A copy of the cached material per canopy, so one parachute's fade-out is its own. One-sided is set
## on the copy as well, so the no-z-fight invariant (see the class doc) does not hang on whatever the
## mesh cache happens to hold.
static func _own_material(mesh: ArrayMesh) -> StandardMaterial3D:
	var source: Material = mesh.surface_get_material(0)
	var material: StandardMaterial3D = null
	if source is StandardMaterial3D:
		material = (source as StandardMaterial3D).duplicate() as StandardMaterial3D
	else:
		material = StandardMaterial3D.new()
	material.cull_mode = BaseMaterial3D.CULL_BACK
	return material


func get_alpha() -> float:
	return _alpha


func set_alpha(value: float) -> void:
	_alpha = clampf(value, 0.0, 1.0)
	for material: StandardMaterial3D in _materials:
		material.albedo_color = Color(1.0, 1.0, 1.0, _alpha)
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if _alpha < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED


## Spreads the canopy — the original's `addScaleXY`, Tanki's X and Y being the ground plane.
func add_scale_xy(delta: float) -> void:
	scale = Vector3(maxf(scale.x + delta, 0.0), scale.y, maxf(scale.z + delta, 0.0))


## Flattens the canopy — the original's `addScaleZ`, Tanki's Z being up.
func add_scale_z(delta: float) -> void:
	scale = Vector3(scale.x, maxf(scale.y + delta, 0.0), scale.z)


## Position and orientation without the scale. The original's cords read the canopy's transform the
## same way, so a canopy spreading out as it is released does not drag the ropes' tops with it.
func rigid_transform() -> Transform3D:
	return Transform3D(global_basis.orthonormalized(), global_position)
