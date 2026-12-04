class_name StaticWorld
extends Node3D
## Batches a loaded map's props so the draw calls and the scene tree stop growing with the prop count.
##
## MapLoader builds one MeshInstance3D per prop (166 to 3737 of them on a map). Neither the Mobile nor the
## Compatibility renderer merges identical meshes on its own (only Forward+ did: 302 draws on skyscrapers against 2122
## and 3507), and every prop is submitted again for the depth prepass and each shadow cascade (the Compatibility
## renderer lights the shadowed sun in the same pass as the rest - drivers/gles3/rasterizer_scene_gles3.cpp, Godot 4.7.2 -
## not in a second one, as this comment said until 2026-10-23), so the CPU time of a frame went into submitting props.
## [method build] runs once, when the map has loaded, and replaces the props by
##   * one MeshInstance3D per map cell and shadow setting, holding the cell's opaque and alpha-scissor
##     props as one ArrayMesh with a surface per material (the vertices are moved into map space on the CPU);
##   * one MultiMeshInstance3D per cell and mesh for the camera-facing sprites, which have to stay instances because
##     their billboard turns around each sprite's own origin, and for the bushes, which exist as two meshes (the
##     modelled one and the legacy sprite) of which the Legacy bushes option shows one.
## What stays a node of its own: a prop with a surface override (the billboards' poster), a prop whose material blends
## (the renderer sorts blended instances back to front, and the instances of a MultiMesh are drawn in one fixed
## order: overlapping bushes merged that way came out visibly denser), a prop with a custom shader, a script or
## children other than its collision body. A bush that stays a node has its mesh swapped by the option here.
##
## The picture is the same: same vertices, same materials, same shadows. The engine's own frustum test works per batch.
## There is no occlusion culling and no distance culling of props: every prop is drawn whenever it is in the camera's view.
##
## SHADOW BATCHES (Compatibility renderer only, 2026-11-12). The OpenGL renderer issues one draw per surface in the sun's
## shadow pass (it counts them too; the Mobile renderer counts instances), and a cell holds a surface per material. With
## shadow batches the cells - and the props that stay nodes only because a surface blends - keep drawing the picture but
## cast no shadow, and their shadow comes from one shadow-only mesh per SHADOW_REGION_CELLS x SHADOW_REGION_CELLS cells
## (cast_shadow SHADOWS_ONLY): the same triangles in the same map space. The engine draws the shadow of a material that
## neither moves a vertex, nor discards a pixel, nor tests alpha with its shared depth material and back-face culling,
## whatever the material's own cull mode (FLAG_USES_SHARED_SHADOW_MATERIAL, drivers/gles3/rasterizer_scene_gles3.cpp,
## Godot 4.7.2): every such surface of a region (_shares_shadow_material()) becomes one surface of positions with a plain
## material, which the engine draws with that same depth material. Any other material keeps its own surface and is drawn
## with itself, so the engine picks the same depth shader and culling for it as before. The sun's shadow camera and its
## depth range come from the camera's view alone, not from the casters (renderer_scene_cull.cpp,
## _light_instance_setup_directional_shadow), so a bigger caster changes no depth in the shadow map: a region drawn
## partly outside the shadow volume is clipped by the GPU, and a caster farther from the sun than every surface in view
## shadows nothing in it. Only what casts the plain way (SHADOW_CASTING_SETTING_ON) is batched; bushes keep their own
## shadows (the Legacy bushes option swaps their meshes). Vulkan keeps the cells as its shadow casters.
## Measured 2026-11-12 (RTX 3070, i5-14400F, 1920x1080, tools/gfx_bench.gd frozen view, tools/shadow_caster_probe.gd):
## the casting surfaces of a whole map 617 -> 110 on Garadoki, 586 -> 10 on Christmas, 1 339 -> 71 on Tbilisi; the frame
## 2.78 -> 2.65 ms on Garadoki (2.81 -> 2.65 held to two cores), 6.51 -> 6.09 ms on Tbilisi (GPU 3.61 -> 3.46 ms); the
## populated 10-tank battle unchanged within its noise; video memory +0 on Garadoki, +25 MiB on Tbilisi (its blended trees
## keep every vertex attribute); fixed-timestep pictures of ten scenes identical but for the HUD's FPS digits and the
## weather's own randomness.
##
## [member enabled] is for dev tools that need the per-prop nodes or an A/B (tools/map_preview.gd --static-world=off):
## false leaves the map's props exactly as MapLoader built them. [member shadow_batches] is the shadow batches' A/B
## (tools/ui_shot.gd, tools/gfx_bench.gd and tools/perf_battle.gd --shadow-batches=on|off).

## The cell edge, metres.
const CELL_M: float = 32.0
## The edge of a shadow batch's region, in cells.
const SHADOW_REGION_CELLS: int = 4
const NODE_NAME: String = "StaticWorld"
const BODY_NODE_NAME: String = "Body"

## Which of a bush's two meshes a MultiMesh holds (the Legacy bushes option shows one of them), or neither.
enum Bush { NONE, MODERN, LEGACY }
## Whether build() adds shadow batches: AUTO under the Compatibility renderer only.
enum ShadowBatches { AUTO, ON, OFF }

## False leaves the map's props as individual nodes. Read when a map finishes loading.
static var enabled: bool = true
## Read when a map finishes loading.
static var shadow_batches: ShadowBatches = ShadowBatches.AUTO
## The material of a shadow batch's shared surface: plain, so the engine draws its shadow with the shared depth material.
static var _shared_shadow_material: StandardMaterial3D = null

var _modern_bushes: Array[MultiMeshInstance3D] = []
var _legacy_bushes: Array[MultiMeshInstance3D] = []
## The bushes that stayed nodes: each carries both of its meshes as metas (MapLoader._build_prop).
var _bush_nodes: Array[MeshInstance3D] = []


## One surface of a source mesh as a plain triangle list (the indices resolved), read from the mesh once however many
## props share it, and one surface of a batch being filled: the same arrays, in map space.
class TriangleList:
	var material: Material = null
	## The Mesh.ARRAY_FORMAT_* bits of the arrays below that are in use.
	var format: int = 0
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	var uv2s: PackedVector2Array = PackedVector2Array()
	var colors: PackedColorArray = PackedColorArray()


## What the members of one batch share, and where each of them stands.
class Group:
	var shadow: int = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var layers: int = 1
	var centers: PackedVector3Array = PackedVector3Array()
	## Merged batch: surface key -> TriangleList.
	var surfaces: Dictionary = {}
	## MultiMesh batch: the shared mesh, every instance's transform and which bush mesh it is.
	var mesh: Mesh = null
	var transforms: Array[Transform3D] = []
	var bush: Bush = Bush.NONE
	## The node built for a merged batch.
	var instance: MeshInstance3D = null


## When [member enabled], batches the props of the map under [param geometry_root]. [param map_root] must be in the
## tree. Returns MapLoader's load_stats entries: when batching ran, "batches", "batch_surfaces", "multimeshes",
## "batched_props", "individual_props", "shadow_batches", "shadow_batch_surfaces" and "static_world_ms".
static func build(_map_root: Node3D, geometry_root: Node3D) -> Dictionary:
	var stats: Dictionary = {}
	var started_usec: int = Time.get_ticks_usec()
	var world: StaticWorld = StaticWorld.new()
	world.name = NODE_NAME
	world.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var records: Array[Dictionary] = MapGeometry.instances(geometry_root)
	geometry_root.add_child(world)
	if enabled:
		stats.merge(world._batch(records), true)
		stats["static_world_ms"] = snappedf((Time.get_ticks_usec() - started_usec) / 1000.0, 0.01)
	else:
		for record: Dictionary in records:
			var node: MeshInstance3D = record["node"]
			if _is_bush(node):
				world._bush_nodes.append(node)
	world._sync_bushes()
	return stats


func _ready() -> void:
	GraphicsSettings.changed.connect(_sync_bushes)


## Shows the bushes the Legacy bushes option asks for.
func _sync_bushes() -> void:
	var legacy: bool = GraphicsSettings.legacy_bushes_enabled()
	for batch: MultiMeshInstance3D in _legacy_bushes:
		batch.visible = legacy
	for batch: MultiMeshInstance3D in _modern_bushes:
		batch.visible = not legacy
	var mesh_meta: StringName = &"legacy_bush_mesh" if legacy else &"modern_bush_mesh"
	for node: MeshInstance3D in _bush_nodes:
		if is_instance_valid(node):
			node.mesh = node.get_meta(mesh_meta)


func _batch(records: Array[Dictionary]) -> Dictionary:
	var started_usec: int = Time.get_ticks_usec()
	var merges: Dictionary = {}
	var multis: Dictionary = {}
	var sources: Dictionary = {}
	var batched: Array[MeshInstance3D] = []
	var individual: int = 0
	var shadows_batched: bool = _shadow_batches_on()
	# The shadows of props that stay nodes (_shadow_batchable()), by cell like the merged batches, and those props.
	var node_shadows: Dictionary = {}
	var shadow_nodes: Array[MeshInstance3D] = []
	for record: Dictionary in records:
		var node: MeshInstance3D = record["node"]
		var xform: Transform3D = record["xform"]
		if _is_bush(node):
			var modern: Mesh = node.get_meta(&"modern_bush_mesh")
			var legacy: Mesh = node.get_meta(&"legacy_bush_mesh")
			if _stays_individual(node) or _blends(modern) or _blends(legacy):
				_bush_nodes.append(node)
				individual += 1
			else:
				_add_instance(multis, modern, xform, node, Bush.MODERN)
				_add_instance(multis, legacy, xform, node, Bush.LEGACY)
				batched.append(node)
		elif _stays_individual(node):
			individual += 1
			if shadows_batched and _shadow_batchable(node) and _add_merged(node_shadows, sources, node, xform):
				shadow_nodes.append(node)
		elif _is_billboard(node.mesh):
			_add_instance(multis, node.mesh, xform, node, Bush.NONE)
			batched.append(node)
		elif _add_merged(merges, sources, node, xform):
			batched.append(node)
		else:
			individual += 1

	var merged_usec: int = Time.get_ticks_usec()
	var surfaces: int = 0
	for group: Group in merges.values():
		surfaces += _build_merged(group)
	var shadow: Vector2i = Vector2i.ZERO
	if shadows_batched:
		shadow = _build_shadow_batches(merges, node_shadows)
		for node: MeshInstance3D in shadow_nodes:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var built_usec: int = Time.get_ticks_usec()
	for group: Group in multis.values():
		_build_multimesh(group)
	# Last child first: taking the last child out of a parent moves no sibling, and a library's group holds hundreds.
	for index: int in range(batched.size() - 1, -1, -1):
		_release(batched[index])
	print_verbose("StaticWorld: classify+merge %.1f ms, upload %.1f ms, release %.1f ms" % [
			(merged_usec - started_usec) / 1000.0, (built_usec - merged_usec) / 1000.0,
			(Time.get_ticks_usec() - built_usec) / 1000.0])
	return {
		"batches": merges.size(),
		"batch_surfaces": surfaces,
		"multimeshes": multis.size(),
		"batched_props": batched.size(),
		"individual_props": individual,
		"shadow_batches": shadow.x,
		"shadow_batch_surfaces": shadow.y,
	}


## True when the engine draws the shadow of [param material] with its shared depth material: a BaseMaterial3D whose
## shader writes no VERTEX, MODELVIEW or PROJECTION, discards nothing, tests no alpha, uses no world vertex coordinates
## and draws in the opaque pass - the engine's generated code and GlLitMaterials' shader alike for the features left
## here. Anything uncertain answers false, which keeps the material on a surface of its own.
static func _shares_shadow_material(material: Material) -> bool:
	var base: BaseMaterial3D = material as BaseMaterial3D
	if base == null or base.next_pass != null:
		return false
	if base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or base.no_depth_test \
			or base.depth_test != BaseMaterial3D.DEPTH_TEST_DEFAULT or base.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED \
			or base.stencil_mode != BaseMaterial3D.STENCIL_MODE_DISABLED:
		return false
	if base.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED or base.grow or base.use_point_size or base.fixed_size \
			or base.use_particle_trails or base.use_z_clip_scale or base.use_fov_override:
		return false
	if base.distance_fade_mode != BaseMaterial3D.DISTANCE_FADE_DISABLED or base.proximity_fade_enabled \
			or base.refraction_enabled or base.heightmap_enabled or base.albedo_texture_msdf:
		return false
	return not (base.uv1_triplanar or base.uv2_triplanar or base.uv1_world_triplanar or base.uv2_world_triplanar)


static func _shared_material() -> StandardMaterial3D:
	if _shared_shadow_material == null:
		_shared_shadow_material = StandardMaterial3D.new()
		_shared_shadow_material.resource_name = "StaticWorld shadow batch"
	return _shared_shadow_material


static func _shadow_batches_on() -> bool:
	match shadow_batches:
		ShadowBatches.ON: return true
		ShadowBatches.OFF: return false
	return RenderBackend.is_compatibility()


## Moves the shadow of every merged batch that casts the plain way, and the shadows gathered in [param node_shadows]
## (cell groups of props that stay nodes, which the caller stops casting), into the shadow batches of their region (see
## the class comment). Returns (shadow batches, their surfaces).
func _build_shadow_batches(merges: Dictionary, node_shadows: Dictionary) -> Vector2i:
	var regions: Dictionary = {}
	for groups: Dictionary in [merges, node_shadows]:
		for key: Array in groups:
			var group: Group = groups[key]
			if group.shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
				continue
			var region_key: Array = [floori(float(key[0]) / SHADOW_REGION_CELLS),
				floori(float(key[1]) / SHADOW_REGION_CELLS), group.layers]
			var region: Dictionary = regions.get(region_key, {})
			regions[region_key] = region
			for surface_key: Array in group.surfaces:
				var source: TriangleList = group.surfaces[surface_key]
				var shared: bool = _shares_shadow_material(source.material)
				var target_key: Array = [] if shared else surface_key
				var target: TriangleList = region.get(target_key)
				if target == null:
					target = TriangleList.new()
					target.material = _shared_material() if shared else source.material
					target.format = 0 if shared else source.format
					region[target_key] = target
				target.vertices.append_array(source.vertices)
				if not shared:
					target.normals.append_array(source.normals)
					target.uvs.append_array(source.uvs)
					target.uv2s.append_array(source.uv2s)
					target.colors.append_array(source.colors)
			if group.instance != null:
				group.instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var surfaces: int = 0
	for region_key: Array in regions:
		var shadow_group: Group = Group.new()
		shadow_group.shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		shadow_group.layers = region_key[2]
		shadow_group.surfaces = regions[region_key]
		surfaces += _build_merged(shadow_group)
	return Vector2i(regions.size(), surfaces)


## A prop that keeps its own node: see the class comment.
static func _stays_individual(node: MeshInstance3D) -> bool:
	return _has_own_settings(node) or _blends(node.mesh)


## A script, a material override or overlay, a surface override, or children other than its collision body.
static func _has_own_settings(node: MeshInstance3D) -> bool:
	if node.get_script() != null or node.material_override != null or node.material_overlay != null:
		return true
	for child: Node in node.get_children():
		if not (child is StaticBody3D and child.name == BODY_NODE_NAME):
			return true
	for surface: int in node.mesh.get_surface_count():
		if node.get_surface_override_material(surface) != null:
			return true
	return false


## A prop that stays a node only because a surface blends, casts the plain way and is drawn with BaseMaterial3Ds: its
## shadow can join the shadow batches while the node keeps drawing the picture.
static func _shadow_batchable(node: MeshInstance3D) -> bool:
	if node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON or _has_own_settings(node):
		return false
	for surface: int in node.mesh.get_surface_count():
		if not (node.mesh.surface_get_material(surface) is BaseMaterial3D):
			return false
	return true


## A bush: a prop MapLoader gave both of its meshes, the modelled one and the legacy sprite.
static func _is_bush(node: MeshInstance3D) -> bool:
	return node.has_meta(&"legacy_bush_mesh") and node.has_meta(&"modern_bush_mesh")


## True when a surface of [param mesh] is blended, or drawn by anything other than a BaseMaterial3D: such a mesh is
## never batched.
static func _blends(mesh: Mesh) -> bool:
	if mesh == null:
		return true
	for surface: int in mesh.get_surface_count():
		var material: BaseMaterial3D = mesh.surface_get_material(surface) as BaseMaterial3D
		if material == null:
			return true
		if material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA \
				or material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS:
			return true
	return false


static func _is_billboard(mesh: Mesh) -> bool:
	for surface: int in mesh.get_surface_count():
		var material: BaseMaterial3D = mesh.surface_get_material(surface) as BaseMaterial3D
		if material != null and material.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
			return true
	return false


## The batch [param node] belongs to, by where its mesh's centre [param center] is: the cell, and everything a batch
## has one value of (shadow setting, render layers).
static func _group_key(center: Vector3, node: MeshInstance3D) -> Array:
	return [floori(center.x / CELL_M), floori(center.z / CELL_M), int(node.cast_shadow), node.layers]


static func _group_for(groups: Dictionary, key: Array, node: MeshInstance3D) -> Group:
	var group: Group = groups.get(key)
	if group == null:
		group = Group.new()
		group.shadow = int(node.cast_shadow)
		group.layers = node.layers
		groups[key] = group
	return group


static func _add_instance(multis: Dictionary, mesh: Mesh, xform: Transform3D, node: MeshInstance3D, bush: Bush) -> void:
	if mesh == null:
		return
	var center: Vector3 = xform * mesh.get_aabb().get_center()
	var key: Array = _group_key(center, node)
	key.append(mesh.get_rid())
	key.append(bush)
	var group: Group = _group_for(multis, key, node)
	group.mesh = mesh
	group.bush = bush
	group.transforms.append(xform)
	group.centers.append(center)


## Adds [param node]'s triangles, moved by [param xform] into map space, to its cell's batch. False when the mesh
## cannot be merged (not a triangle list, or a surface with no vertices), which leaves the prop a node of its own.
static func _add_merged(merges: Dictionary, sources: Dictionary, node: MeshInstance3D, xform: Transform3D) -> bool:
	var mesh: Mesh = node.mesh
	var lists: Array[TriangleList] = _triangle_lists(sources, mesh)
	if lists.is_empty():
		return false
	var center: Vector3 = xform * mesh.get_aabb().get_center()
	var group: Group = _group_for(merges, _group_key(center, node), node)
	group.centers.append(center)
	var mirrored: bool = xform.basis.determinant() < 0.0
	var normal_xform: Transform3D = Transform3D(xform.basis.inverse().transposed(), Vector3.ZERO)
	var renormalize: bool = not xform.basis.get_scale().is_equal_approx(Vector3.ONE)
	for source: TriangleList in lists:
		var surface_key: Array = [source.material.get_rid(), source.format]
		var target: TriangleList = group.surfaces.get(surface_key)
		if target == null:
			target = TriangleList.new()
			target.material = source.material
			target.format = source.format
			group.surfaces[surface_key] = target
		var vertices: PackedVector3Array = xform * source.vertices
		var normals: PackedVector3Array = normal_xform * source.normals
		if renormalize:
			for index: int in normals.size():
				normals[index] = normals[index].normalized()
		if mirrored:
			# A mirrored transform turns every triangle inside out: swapping two corners keeps it facing out.
			target.vertices.append_array(_swap_corners_3(vertices))
			target.normals.append_array(_swap_corners_3(normals))
			target.uvs.append_array(_swap_corners_2(source.uvs))
			target.uv2s.append_array(_swap_corners_2(source.uv2s))
			target.colors.append_array(_swap_corners_color(source.colors))
		else:
			target.vertices.append_array(vertices)
			target.normals.append_array(normals)
			target.uvs.append_array(source.uvs)
			target.uv2s.append_array(source.uv2s)
			target.colors.append_array(source.colors)
	return true


## [param mesh]'s surfaces as triangle lists, cached in [param sources]. Empty when a surface is not a triangle list
## with a BaseMaterial3D.
static func _triangle_lists(sources: Dictionary, mesh: Mesh) -> Array[TriangleList]:
	var cache_key: RID = mesh.get_rid()
	if sources.has(cache_key):
		return sources[cache_key]
	var lists: Array[TriangleList] = []
	var array_mesh: ArrayMesh = mesh as ArrayMesh
	for surface: int in mesh.get_surface_count():
		var list: TriangleList = null
		if array_mesh == null or array_mesh.surface_get_primitive_type(surface) == Mesh.PRIMITIVE_TRIANGLES:
			list = _triangle_list(mesh, surface)
		if list == null:
			lists = []
			break
		lists.append(list)
	sources[cache_key] = lists
	return lists


static func _triangle_list(mesh: Mesh, surface: int) -> TriangleList:
	var arrays: Array = mesh.surface_get_arrays(surface)
	if arrays.size() <= Mesh.ARRAY_INDEX or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array):
		return null
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if vertices.is_empty():
		return null
	var indices: PackedInt32Array = PackedInt32Array()
	if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array:
		indices = arrays[Mesh.ARRAY_INDEX]
	var list: TriangleList = TriangleList.new()
	list.material = mesh.surface_get_material(surface)
	list.vertices = _expand_3(vertices, indices)
	if arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array and not (arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array).is_empty():
		list.normals = _expand_3(arrays[Mesh.ARRAY_NORMAL], indices)
		list.format |= Mesh.ARRAY_FORMAT_NORMAL
	if arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array and not (arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array).is_empty():
		list.uvs = _expand_2(arrays[Mesh.ARRAY_TEX_UV], indices)
		list.format |= Mesh.ARRAY_FORMAT_TEX_UV
	if arrays[Mesh.ARRAY_TEX_UV2] is PackedVector2Array and not (arrays[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).is_empty():
		list.uv2s = _expand_2(arrays[Mesh.ARRAY_TEX_UV2], indices)
		list.format |= Mesh.ARRAY_FORMAT_TEX_UV2
	if arrays[Mesh.ARRAY_COLOR] is PackedColorArray and not (arrays[Mesh.ARRAY_COLOR] as PackedColorArray).is_empty():
		list.colors = _expand_color(arrays[Mesh.ARRAY_COLOR], indices)
		list.format |= Mesh.ARRAY_FORMAT_COLOR
	return list


static func _expand_3(values: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	if indices.is_empty():
		return values
	var expanded: PackedVector3Array = PackedVector3Array()
	expanded.resize(indices.size())
	for index: int in indices.size():
		expanded[index] = values[indices[index]]
	return expanded


static func _expand_2(values: PackedVector2Array, indices: PackedInt32Array) -> PackedVector2Array:
	if indices.is_empty():
		return values
	var expanded: PackedVector2Array = PackedVector2Array()
	expanded.resize(indices.size())
	for index: int in indices.size():
		expanded[index] = values[indices[index]]
	return expanded


static func _expand_color(values: PackedColorArray, indices: PackedInt32Array) -> PackedColorArray:
	if indices.is_empty():
		return values
	var expanded: PackedColorArray = PackedColorArray()
	expanded.resize(indices.size())
	for index: int in indices.size():
		expanded[index] = values[indices[index]]
	return expanded


static func _swap_corners_3(values: PackedVector3Array) -> PackedVector3Array:
	var swapped: PackedVector3Array = values.duplicate()
	for index: int in range(1, swapped.size() - 1, 3):
		swapped[index] = values[index + 1]
		swapped[index + 1] = values[index]
	return swapped


static func _swap_corners_2(values: PackedVector2Array) -> PackedVector2Array:
	var swapped: PackedVector2Array = values.duplicate()
	for index: int in range(1, swapped.size() - 1, 3):
		swapped[index] = values[index + 1]
		swapped[index + 1] = values[index]
	return swapped


static func _swap_corners_color(values: PackedColorArray) -> PackedColorArray:
	var swapped: PackedColorArray = values.duplicate()
	for index: int in range(1, swapped.size() - 1, 3):
		swapped[index] = values[index + 1]
		swapped[index + 1] = values[index]
	return swapped


## One MeshInstance3D for [param group], a surface per material. Returns how many surfaces it has.
func _build_merged(group: Group) -> int:
	var mesh: ArrayMesh = ArrayMesh.new()
	for list: TriangleList in group.surfaces.values():
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = list.vertices
		if list.format & Mesh.ARRAY_FORMAT_NORMAL:
			arrays[Mesh.ARRAY_NORMAL] = list.normals
		if list.format & Mesh.ARRAY_FORMAT_TEX_UV:
			arrays[Mesh.ARRAY_TEX_UV] = list.uvs
		if list.format & Mesh.ARRAY_FORMAT_TEX_UV2:
			arrays[Mesh.ARRAY_TEX_UV2] = list.uv2s
		if list.format & Mesh.ARRAY_FORMAT_COLOR:
			arrays[Mesh.ARRAY_COLOR] = list.colors
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, list.material)
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.mesh = mesh
	_place(instance, group, mesh.get_aabb().get_center())
	add_child(instance)
	group.instance = instance
	return mesh.get_surface_count()


func _build_multimesh(group: Group) -> void:
	var multimesh: MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = group.mesh
	multimesh.instance_count = group.transforms.size()
	for index: int in group.transforms.size():
		multimesh.set_instance_transform(index, group.transforms[index])
	var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	_place(instance, group, multimesh.get_aabb().get_center())
	add_child(instance)
	match group.bush:
		Bush.MODERN: _modern_bushes.append(instance)
		Bush.LEGACY: _legacy_bushes.append(instance)


## The settings every member of [param group] had.
static func _place(instance: GeometryInstance3D, group: Group, _batch_center: Vector3) -> void:
	instance.cast_shadow = group.shadow as GeometryInstance3D.ShadowCastingSetting
	instance.layers = group.layers
	instance.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


## Frees a batched prop. Its collision body, when the map gives every prop its own, is kept where it was.
static func _release(node: MeshInstance3D) -> void:
	var holder: Node = node.get_parent()
	for child: Node in node.get_children():
		var body: StaticBody3D = child as StaticBody3D
		if body == null:
			continue
		var placed: Transform3D = node.transform * body.transform
		node.remove_child(body)
		holder.add_child(body)
		body.transform = placed
	holder.remove_child(node)
	node.free()
