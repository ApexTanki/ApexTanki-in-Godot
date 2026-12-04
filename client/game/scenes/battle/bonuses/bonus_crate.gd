class_name BonusCrate
extends MeshInstance3D
## The 1.5 m crate itself — one kind's `object.3ds` with its own `box.jpg`, and the two knobs every
## one of the original's bonus animations turns on it (docs/DROP_ZONES_SPEC.md §3).
##
## In the Flash client this is `alternativa.tanks.bonuses.BonusMesh`: an Object3D whose `alpha` and
## `colorTransform` are driven by whichever renderer currently owns it — the spawn fade, the spawn
## flash, the blink before the lifetime runs out, and the pickup animation each write one of them.
## The same two knobs live here as [method set_alpha] and [method set_flash], over a material that is
## built per crate so one crate's flash never leaks into the next one's.
##
## The blink is the one stage this project does NOT take from the original. In its place the crate is
## eaten away by [b]bonus_dissolve.gdshader[/b], the `VOiD1 Gaming - Free Dissolve Shader for Unity
## URP` graph the owner supplied, driven through [method set_dissolve]; see that file's header for
## what was ported and what was adapted, and [BonusBox] for when it runs. That is why the material is
## a [ShaderMaterial] and not the [StandardMaterial3D] the mesh cache hands out: one material has to
## carry the albedo, the alpha, the flash and the dissolve together, because all four can be running
## on the same crate at once (a bonus taken mid-dissolve keeps its holes while the pickup fades it).
##
## The node's origin is the crate's own centre, exactly as the model's is (measured: the AABB runs
## from -0.75 to +0.75 on every axis). Everything the original does — the pendulum's 4.5 m hang, the
## 12 cords leaving the top face, the scale that grows a crate out of the ground and shrinks it away
## again — is written against that centre, so nothing here re-centres the model.
##
## It is a node of its own, and not a mesh inside [BonusBox], because the original hands the mesh to
## an animation that OUTLIVES the bonus: `pickup()` gives the BonusMesh to a BonusPickupAnimation and
## then destroys the bonus. [BonusPickupEffect] does the same by reparenting this node.

## Half the crate's side, in metres — `BonusConst.BONUS_HALF_SIZE` (75 Tanki units). The pickup box,
## the cords' anchor and the landing height are all this number.
const HALF_SIZE: float = 0.75

## The dissolve that replaced the original's removal blink. One Shader resource for every crate in
## the battle, with a ShaderMaterial of its own per crate — the pattern Godot wants, and the reason
## one bonus's dissolve never drags the next one's with it.
const DISSOLVE_SHADER: Shader = preload("res://scenes/battle/bonuses/bonus_dissolve.gdshader")

## Own alpha, 0..1.
var _alpha: float = 1.0
## Additive white, 0..1 — the original's `ColorTransform.redOffset/greenOffset/blueOffset` over 255.
var _flash: float = 0.0
## How far the removal dissolve has run, 0..1.
var _dissolve: float = 0.0
var _material: ShaderMaterial = null


## The crate of [param bonus_type], or null when that kind has no model.
static func create(bonus_type: String) -> BonusCrate:
	var mesh: ArrayMesh = BonusAssets.box_mesh(bonus_type)
	if mesh == null:
		return null
	var crate: BonusCrate = BonusCrate.new()
	crate.name = "Crate"
	crate.mesh = mesh
	# Its own visual layer, so a drop zone's ground icon is never projected onto the crate standing in
	# the middle of it (GraphicsSettings.DROP_ZONE_DECAL_CULL_MASK).
	crate.layers = GraphicsSettings.BONUS_VISUAL_LAYER
	crate._material = BonusCrate._own_material(mesh)
	# The dissolve sweeps the model's own extent, so it is read off the mesh rather than assumed to be
	# the 1.5 m cube every shipped crate happens to be.
	var bounds: AABB = mesh.get_aabb()
	crate._material.set_shader_parameter(&"model_bottom", bounds.position.y)
	crate._material.set_shader_parameter(&"model_top", bounds.end.y)
	# Each kind crumbles in the colour of its own glow: `BonusAssets.light_color` is the same value
	# the OmniLight3D over the crate is built from, so a medkit goes out green and a gold box gold.
	crate._material.set_shader_parameter(&"edge_color", BonusAssets.light_color(bonus_type))
	crate.set_surface_override_material(0, crate._material)
	return crate


## The crate's own material, carrying the albedo of the cached mesh material the kind's `box.jpg` was
## built into. The cache hands out one StandardMaterial3D per kind and every crate of that kind would
## otherwise flash and dissolve together.
##
## A classic HD crate's material also brings a normal map and its own roughness
## ([method BonusAssets._make_classic_material]); both are copied across. The 3DS crates bring
## neither, and their roughness of 1.0 is the value the shader always drew them with.
static func _own_material(mesh: ArrayMesh) -> ShaderMaterial:
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = DISSOLVE_SHADER
	var source: Material = mesh.surface_get_material(0)
	if source is StandardMaterial3D:
		var standard: StandardMaterial3D = source as StandardMaterial3D
		material.set_shader_parameter(&"albedo_texture", standard.albedo_texture)
		# BonusAssets falls back to a flat grey when the texture is missing; the shader multiplies the
		# two, so an absent texture has to read as white rather than as nothing.
		if standard.albedo_texture == null:
			material.set_shader_parameter(&"albedo_color", standard.albedo_color)
		if standard.normal_enabled and standard.normal_texture != null:
			material.set_shader_parameter(&"normal_texture", standard.normal_texture)
			material.set_shader_parameter(&"use_normal_map", true)
			material.set_shader_parameter(&"normal_depth", standard.normal_scale)
		material.set_shader_parameter(&"roughness", standard.roughness)
		material.set_shader_parameter(&"metallic", standard.metallic)
		# The container glows with its own picture (or, with no picture, in a colour): the shader multiplies its
		# albedo texture, white when there is none, by the tint.
		if standard.emission_enabled:
			material.set_shader_parameter(&"emission_energy", standard.emission_energy_multiplier)
			material.set_shader_parameter(&"emission_tint", Color(standard.emission.r, standard.emission.g, standard.emission.b))
	material.resource_name = source.resource_name if source != null else "bonus_crate"
	return material


func get_alpha() -> float:
	return _alpha


func set_alpha(value: float) -> void:
	_alpha = clampf(value, 0.0, 1.0)
	_material.set_shader_parameter(&"albedo_color", Color(1.0, 1.0, 1.0, _alpha))


## Additive white over the crate's own colour, 0..1. The spawn flash and the pickup flash are this
## and nothing else.
func set_flash(value: float) -> void:
	_flash = clampf(value, 0.0, 1.0)
	_material.set_shader_parameter(&"flash", _flash)


func get_dissolve() -> float:
	return _dissolve


## How far the removal dissolve has run: 0 is a whole crate, 1 is nothing left. [BonusBox] drives it
## off the lifetime clock over the crate's last seconds, in place of the original's blink.
func set_dissolve(value: float) -> void:
	_dissolve = clampf(value, 0.0, 1.0)
	_material.set_shader_parameter(&"dissolve", _dissolve)


func get_uniform_scale() -> float:
	return scale.x


## Scales the crate about its own centre — the original's `BonusMesh.setScale`, which is what grows a
## crate out of the ground under a ceiling and shrinks it away when its lifetime ends.
func set_uniform_scale(value: float) -> void:
	# Not `size`: CONVENTIONS.md:8 forbids shadowing an engine member, and validate_client.ps1 check F
	# flags it.
	var uniform: float = maxf(value, 0.0)
	scale = Vector3(uniform, uniform, uniform)


## Position and orientation without the scale, which is what the original's `readTransform` gives the
## cords: a crate shrinking away must not drag the ropes' anchor in with it.
func rigid_transform() -> Transform3D:
	return Transform3D(global_basis.orthonormalized(), global_position)


## Where the parachute cords meet, in the crate's own space: the top of the model, never above [constant HALF_SIZE].
## The 1.5 m crates keep their apex at exactly 0.75 m; a lower model (the 1 m container of 2026-11-06) gets its cords
## on its lid instead of meeting in the air half a metre above it.
func cord_apex_height() -> float:
	if mesh == null:
		return HALF_SIZE
	return minf(HALF_SIZE, mesh.get_aabb().end.y)
