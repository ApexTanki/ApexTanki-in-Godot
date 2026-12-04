class_name MuzzleFlash
extends MeshInstance3D
## The flame standing in the barrel for a tenth of a second: a quad anchored to the turret at the
## muzzle marker, extending forward down the gun axis, re-rolled about that axis every frame so it
## faces the camera without ever leaving it (docs/WEAPONS_SPEC.md §2.8, §6.1 step 4).
##
## The port of `sfx/PlaneMuzzleFlashEffect` (`:29-68`), and it is **not** a billboard. A billboard
## would swing the flame off the barrel as the camera moved round; the original instead rebuilds the
## plane's frame every tick from the turret's own matrix —
## `turretMatrix.getAxis(1, gunDirection)` (`:65`), the turret's forward — and then rolls the plane
## about that one locked axis until its face points at the camera
## (`SFXUtils.alignObjectPlaneToView`, `sfx/SFXUtils.as:30-75`). The length axis is therefore always
## the gun; only the roll changes.
##
## The geometry is `SimplePlane(1, 1, 0.5, 0)` (`PlaneMuzzleFlashEffect.as:32`) resized by
## `init(…, width, length)` (`:49-50`). Reading `SimplePlane`'s own constructor
## (`sfx/SimplePlane.as:18-34`, `:54-67`) with `originX = 0.5, originY = 0`:
## `x ∈ [−width/2, +width/2]` — centred across the width — and `y ∈ [0, length]` — flush at the
## muzzle, extending forward, never behind it. The UVs are rotated a quarter turn,
## `setUVs(0,0, 0,1, 1,1, 1,0)` (`:33`), so the texture's **U** runs along the plane's length and its
## V across the width: a 128 × 32 strip drawn down a 2.10 m barrel.
##
## Lifecycle copies [BonusPickupEffect]: a static factory, physics interpolation off because the
## motion is per rendered frame, everything in [method _process], `queue_free()` on itself. No object
## pool — the original's leaks (recon 04 §3.3) and one quad per shot does not need one.
##
## Smoky's caller is `init(localMuzzlePosition, turret, shotMaterial, 100, 60, 210)`
## (SmokySFXModel.as:104): 100 milliseconds, 0.60 m wide, 2.10 m long.

## Below this squared length the gun axis and the direction to the camera are parallel, the roll has
## no solution, and the plane keeps the roll it had — the camera is looking straight down the barrel.
## `SFXUtils.alignObjectPlaneToView` takes the same way out at its own ±0.99999 (`:35`); the size of
## this threshold is an **assumption**, small enough that only a genuinely degenerate frame trips it.
const PARALLEL_EPSILON: float = 0.000001

## Milliseconds left — `PlaneMuzzleFlashEffect.timetoLive` (:22). Fractional here because Godot
## counts a frame in seconds and the original counted it in whole milliseconds.
var _remaining_ms: float = 0.0
## The turret the flash is welded to. Its basis is the gun frame and its matrix places the muzzle.
var _turret: Node3D = null
## The muzzle marker in turret-local metres — `localMuzzlePosition` (:24).
var _local_muzzle: Vector3 = Vector3.ZERO


## Lights the flash on [param turret] at [param local_muzzle] (turret-local metres) and returns the
## node, or null when there is nothing to draw it on. [param width_metres] is the span across the
## barrel, [param length_metres] how far down it the quad reaches, [param life_ms] how long it lives
## and [param texture] the whole `shot.png` — not a frame of it. The original builds
## `data.shotMaterial` from the entire bitmap (SmokySFXModel.as:64); the four-frame grid it also cuts
## (`:83`, `animShot.fps = 1`) is never handed to this effect.
static func play(turret: Node3D, local_muzzle: Vector3, width_metres: float, length_metres: float,
		life_ms: int, texture: Texture2D) -> MuzzleFlash:
	if turret == null or texture == null:
		return null
	var flash: MuzzleFlash = MuzzleFlash.new()
	flash.name = "MuzzleFlash"
	flash._turret = turret
	flash._local_muzzle = local_muzzle
	flash._remaining_ms = float(life_ms)
	flash.mesh = _build_plane(width_metres, length_metres)
	flash.material_override = _build_material(texture)
	# `useShadowMap = false` and `useLight = false` on the plane itself
	# (PlaneMuzzleFlashEffect.as:36-37); a quad that lives 100 ms is no part of a GI bake either.
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	flash.layers = GraphicsSettings.WEAPON_VISUAL_LAYER
	# Driven per rendered frame, so it must not also be interpolated between physics ticks.
	flash.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# Under the turret and not under the WeaponField: a flash that outlives its turret by even one
	# frame would be left hanging in the air where the tank used to be.
	turret.add_child(flash)
	flash._align()
	return flash


## How much of the flash is left, milliseconds. Reaches 0 on the frame after the last one drawn.
func remaining_ms() -> int:
	return maxi(int(roundf(_remaining_ms)), 0)


func _process(delta: float) -> void:
	if not is_instance_valid(_turret):
		queue_free()
		return
	# The original tests the counter BEFORE subtracting (PlaneMuzzleFlashEffect.as:54-58), so a flash
	# is still drawn on the frame its time runs out and only dies on the next one. Kept literally:
	# at 60 fps it is the difference between six frames of flash and seven.
	if _remaining_ms < 0.0:
		queue_free()
		return
	_remaining_ms -= delta * 1000.0
	_align()


## The plane of `SimplePlane(1, 1, 0.5, 0)` at [param width_metres] × [param length_metres], with the
## quarter-turned UVs of `setUVs(0,0, 0,1, 1,1, 1,0)`.
##
## Axes are this project's, not Alternativa's: the quad is built in its own local XY plane with the
## face normal along local +Z, which is exactly how the original's plane is built — and
## [method _align] then hands that frame the world axes it needs, so the swap happens once, in the
## basis, rather than being smeared through the vertex table.
static func _build_plane(width_metres: float, length_metres: float) -> ArrayMesh:
	var half_width: float = width_metres * 0.5
	var vertices: PackedVector3Array = PackedVector3Array([
		Vector3(-half_width, 0.0, 0.0),           # a — left, at the muzzle
		Vector3(half_width, 0.0, 0.0),            # b — right, at the muzzle
		Vector3(half_width, length_metres, 0.0),  # c — right, down the barrel
		Vector3(-half_width, length_metres, 0.0), # d — left, down the barrel
	])
	# U along the length, V across the width — the quarter turn of PlaneMuzzleFlashEffect.as:33.
	var uvs: PackedVector2Array = PackedVector2Array([
		Vector2(0.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0),
	])
	# The original's single quad face `[4, 0, 1, 2, 3]` (SimplePlane.as:30) as two triangles. Which
	# way they wind does not matter: the material culls nothing, because the plane is rolled to face
	# the camera and both sides are seen over a turret's travel.
	var indices: PackedInt32Array = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var surface: Array = []
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = vertices
	surface[Mesh.ARRAY_TEX_UV] = uvs
	surface[Mesh.ARRAY_INDEX] = indices
	var plane: ArrayMesh = ArrayMesh.new()
	plane.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	return plane


## The flash's material: [BillboardSheet]'s effect shader over the whole texture (frame rect 0..1, no recolour) —
## unshaded and unlit because the plane is (`useLight = false`, PlaneMuzzleFlashEffect.as:37), depth write off
## and cull disabled because every effect plane is, linear filtering with no mipmaps and no repeat (they would
## bleed the transparent margin into the flame), and blendMode "normal": PlaneMuzzleFlashEffect sets none
## (:29-44), so the reference drew it straight-alpha over the frame (docs/WEAPONS_SPEC.md §4.3). No proximity
## fade: the plane sets no `softAttenuation` either.
static func _build_material(texture: Texture2D) -> ShaderMaterial:
	var material: ShaderMaterial = BillboardSheet._build_material(texture, false, Color(0.0, 0.0, 0.0, 0.0))
	material.set_shader_parameter(&"fade_distance", 0.0)
	return material


## Warm-up behind the loading overlay (WeaponWarmup, docs/WEAPONS_SPEC.md §4.3): one flash through [method play] on a
## turret stand-in ([method EffectMaterial.warm_anchor]) — its own ArrayMesh vertex format under BillboardSheet's
## shader — [constant EffectMaterial.WARM_SIZE_M] across and long, alive [constant EffectMaterial.WARM_LIFE_MS] so the
## caller's countdown frees it (with the anchor, which is what is returned). Nothing when [param field] is not in the tree.
static func warm(field: WeaponField, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var anchor: Node3D = EffectMaterial.warm_anchor(field, camera)
	var flash: MuzzleFlash = play(anchor, Vector3.ZERO, EffectMaterial.WARM_SIZE_M, EffectMaterial.WARM_SIZE_M,
		EffectMaterial.WARM_LIFE_MS, EffectMaterial.blank_texture())
	if flash == null:
		anchor.free()
		return nodes
	nodes.append(anchor)
	return nodes


## The whole of `PlaneMuzzleFlashEffect.play` (`:63-66`), rebuilt every frame from the turret:
## place the plane at the muzzle, lock its length axis to the gun, roll it about that axis until its
## face points at the camera.
func _align() -> void:
	if not is_inside_tree() or not is_instance_valid(_turret) or not _turret.is_inside_tree():
		return
	var turret_transform: Transform3D = _turret.global_transform
	var muzzle_world: Vector3 = turret_transform * _local_muzzle
	# The gun axis: Alternativa reads the turret matrix's axis 1 (its +Y), which after the axis swap
	# is this project's −Z (tanki_space.gd:16-17) — the same vector [method Weapon.gun_direction]
	# returns.
	var gun: Vector3 = -turret_transform.basis.z.normalized()
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		global_position = muzzle_world
		return
	# `targetAxisZ = camera − position`, with its component along the gun removed, is the direction
	# the plane's face must end up pointing (SFXUtils.as:51-58).
	var to_camera: Vector3 = camera.global_position - muzzle_world
	to_camera -= gun * to_camera.dot(gun)
	if to_camera.length_squared() <= PARALLEL_EPSILON:
		global_position = muzzle_world
		return
	var face: Vector3 = to_camera.normalized()
	# Local +Y is the length (the gun), local +Z the face; local +X follows from the two so the basis
	# stays right-handed, which is the same frame docs/WEAPONS_SPEC.md §2.8 writes for TrailQuad.
	global_transform = Transform3D(Basis(gun.cross(face).normalized(), gun, face), muzzle_world)
