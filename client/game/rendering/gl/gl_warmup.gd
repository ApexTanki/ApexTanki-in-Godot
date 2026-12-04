class_name GlWarmup
extends Node3D
## OpenGL 3.3 Core only (CLIENT_OPTIMIZATION_REPORT.md, 2026-10-23): every material of the battle world drawn once behind
## the loading overlay, so the first look around the map is not the moment the driver compiles its programs.
##
## Godot 4.7.2's Compatibility renderer compiles a shader's program for each specialization the first time a draw needs
## it (drivers/gles3/shader_gles3.cpp) - and the specialization depends on the draw: the depth prepass, the shadow
## cascades, the colour pass with or without an omni light on the object, a MultiMesh or a single mesh. The ubershaders and
## pipeline precompilation of the Vulkan renderers do not exist there; the program-binary cache (user://shader_cache) only
## helps the second time. Measured on the RTX 3070 (rendering/gl/README.md): the FPS counter read 1-11 in the first seconds
## of a battle on OpenGL. WeaponWarmup already draws every weapon effect behind the overlay; this does the same for the
## materials the world is made of - the map's props and batches, the tanks, the objectives, the crates.
##
## How: [method collect] gathers one key per distinct (material, MultiMesh or not, its colour / custom-data layout, casts a
## shadow); [method run] draws each key as two tiny quads EffectMaterial.WARM_DISTANCE_M in front of the camera, one of
## them inside a temporary unshadowed OmniLight3D (the omni specialization, which a crate's or a shot's light triggers in a
## battle), keeps them for one drawn frame and frees them. Keys go in batches sized to keep a frame well under the time
## Windows allows before it calls the window "Not Responding" (a cold driver compiles every program it meets). Particles
## (their own draw path) and the HUD are left to their own warm-ups. A no-op on Vulkan, under --headless and with the
## project setting [constant SETTING_ENABLED] false.

const SETTING_ENABLED: String = "game/gl/warmup"
const NODE_NAME: StringName = &"GlWarmup"
## A warm quad's side and the distance between two (metres): a few pixels each, at EffectMaterial.WARM_DISTANCE_M.
const QUAD_SIZE_M: float = 0.02
const SPACING_M: float = 0.03
## Quads per row of a block; the unlit block and the lit block stand this far apart (centre to centre), and the light's
## range keeps the unlit one out of reach (GLES3 pairs an omni light with an object whose AABB its range touches).
const ROW_LENGTH: int = 16
const BLOCK_GAP_M: float = 1.2
const LIGHT_RANGE_M: float = 0.55
## Keys a frame: the first batch, the most, the fewest; a frame slower than SLOW_FRAME_MSEC halves the next batch, one
## faster than FAST_FRAME_MSEC doubles it. The first batch is small because it is the one a cold driver cache makes
## slowest: 32 keys took one 954 ms frame on the RTX 3070 test PC with nothing cached (CLIENT_OPTIMIZATION_REPORT.md),
## and a slower GPU's driver compiles several times slower.
const START_BATCH: int = 8
const MAX_BATCH: int = 128
const MIN_BATCH: int = 4
const SLOW_FRAME_MSEC: float = 400.0
const FAST_FRAME_MSEC: float = 100.0
## The warm-up gives up after MAX_TOTAL_MSEC in all (a very slow driver: the battle compiles the rest as it meets it),
## and when a batch has not been drawn after DRAW_WAIT_MSEC - nothing is drawn while the window is minimized, and the
## battle must not wait for the window to come back.
const MAX_TOTAL_MSEC: int = 20000
const DRAW_WAIT_MSEC: int = 2000

## Dev tools only: run under --headless too (nothing is drawn there; the collection still runs). Never set by the game.
static var force_for_tools: bool = false
## What the last run did: {keys, frames, msec, slowest_frame_msec}, for the tools and the log.
static var last_report: Dictionary = {}

static var _quad: QuadMesh = null


## True when [method run] would draw anything: OpenGL (GlRenderer active) and the setting on.
static func is_enabled() -> bool:
	if force_for_tools:
		return true
	if not GlRenderer.is_active():
		return false
	return bool(ProjectSettings.get_setting(SETTING_ENABLED, true))


## Draws every material of the tree [param scene_root] holds, in batches, in front of [param camera], under
## [param parent] (a Node3D of the battle's world); returns once the last batch has been drawn and freed. The caller awaits
## it with the loading overlay still up.
##
## The batch loop is here, in a static function that waits on the SceneTree and the RenderingServer, never on the node:
## when the battle frees the node mid-way (the player left, the connection dropped), the loop sees it at the next frame
## and returns - a wait on a freed node's signal would never end, and would keep every material of the map in memory.
static func run(scene_root: Node, parent: Node3D, camera: Camera3D) -> void:
	if not is_enabled() or scene_root == null or parent == null or camera == null:
		return
	if not parent.is_inside_tree() or not camera.is_inside_tree():
		return
	var keys: Array[Dictionary] = collect(scene_root)
	if keys.is_empty():
		return
	var tree: SceneTree = parent.get_tree()
	var warmup: GlWarmup = GlWarmup.new()
	warmup.name = NODE_NAME
	parent.add_child(warmup)
	var batch: int = START_BATCH
	var next: int = 0
	var frames: int = 0
	var slowest: float = 0.0
	var stopped: String = ""
	var started: int = Time.get_ticks_msec()
	while next < keys.size():
		if not is_instance_valid(warmup) or not warmup.is_inside_tree() or not is_instance_valid(camera) or not camera.is_inside_tree():
			stopped = "the battle left"
			break
		if Time.get_ticks_msec() - started > MAX_TOTAL_MSEC:
			stopped = "out of time"
			break
		var count: int = mini(batch, keys.size() - next)
		var made: Array[Node] = warmup._add_batch(keys, next, count, camera)
		var frame_started: int = Time.get_ticks_usec()
		var drawn: bool = await _frame_drawn(tree)
		var took: float = float(Time.get_ticks_usec() - frame_started) / 1000.0
		for node: Node in made:
			if is_instance_valid(node):
				node.queue_free()
		if not drawn:
			stopped = "no frame drawn (window minimized)"
			break
		slowest = maxf(slowest, took)
		next += count
		frames += 1
		if took > SLOW_FRAME_MSEC:
			batch = maxi(batch / 2, MIN_BATCH)
		elif took < FAST_FRAME_MSEC:
			batch = mini(batch * 2, MAX_BATCH)
	if is_instance_valid(warmup):
		warmup.queue_free()
	last_report = {"keys": keys.size(), "warmed": next, "frames": frames, "msec": Time.get_ticks_msec() - started,
		"slowest_frame_msec": snappedf(slowest, 0.1), "stopped": stopped}
	print("GlWarmup: %d of %d materials in %d frames, %d ms (slowest frame %.1f ms)%s" % [next, keys.size(), frames,
		int(last_report["msec"]), slowest, "" if stopped.is_empty() else "; stopped: " + stopped])


## Waits until the RenderingServer has drawn a frame: true then, false when none was drawn within DRAW_WAIT_MSEC. Paced
## by the tree's process_frame, which goes on while the window is minimized (frame_post_draw does not).
static func _frame_drawn(tree: SceneTree) -> bool:
	var drawn: Array[bool] = [false]
	var mark: Callable = func() -> void: drawn[0] = true
	RenderingServer.frame_post_draw.connect(mark, CONNECT_ONE_SHOT)
	var waiting_since: int = Time.get_ticks_msec()
	while not drawn[0] and Time.get_ticks_msec() - waiting_since < DRAW_WAIT_MSEC:
		await tree.process_frame
	if RenderingServer.frame_post_draw.is_connected(mark):
		RenderingServer.frame_post_draw.disconnect(mark)
	return drawn[0]


## One key per distinct (material, MultiMesh or not, its colour / custom-data layout, casts a shadow) of every
## GeometryInstance3D below [param root] but particles: {material, multimesh, colors, custom, shadows}.
static func collect(root: Node) -> Array[Dictionary]:
	var keys: Array[Dictionary] = []
	var seen: Dictionary = {}
	for found: Node in root.find_children("*", "GeometryInstance3D", true, false):
		if found is GPUParticles3D or found is CPUParticles3D:
			continue
		var node: GeometryInstance3D = found as GeometryInstance3D
		var multimesh: bool = node is MultiMeshInstance3D
		var colors: bool = false
		var custom: bool = false
		if multimesh:
			var holder: MultiMesh = (node as MultiMeshInstance3D).multimesh
			if holder == null:
				continue
			colors = holder.use_colors
			custom = holder.use_custom_data
		var shadows: bool = node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for material: Material in _materials_of(node):
			if not _is_spatial(material):
				continue
			var key: String = "%d|%s|%s|%s|%s" % [material.get_instance_id(), multimesh, colors, custom, shadows]
			if seen.has(key):
				continue
			seen[key] = true
			keys.append({"material": material, "multimesh": multimesh, "colors": colors, "custom": custom, "shadows": shadows})
	return keys


## Every material [param node] draws with: its override and overlay, its surfaces' overrides and its mesh's own.
static func _materials_of(node: GeometryInstance3D) -> Array[Material]:
	var materials: Array[Material] = []
	if node.material_override != null:
		materials.append(node.material_override)
	if node.material_overlay != null:
		materials.append(node.material_overlay)
	var mesh: Mesh = null
	if node is MeshInstance3D:
		var instance: MeshInstance3D = node as MeshInstance3D
		mesh = instance.mesh
		for surface: int in instance.get_surface_override_material_count():
			if instance.get_surface_override_material(surface) != null:
				materials.append(instance.get_surface_override_material(surface))
	elif node is MultiMeshInstance3D:
		var holder: MultiMesh = (node as MultiMeshInstance3D).multimesh
		mesh = holder.mesh if holder != null else null
	if mesh != null and node.material_override == null:
		for surface: int in mesh.get_surface_count():
			if mesh.surface_get_material(surface) != null:
				materials.append(mesh.surface_get_material(surface))
	return materials


static func _is_spatial(material: Material) -> bool:
	if material is BaseMaterial3D:
		return true
	if material is ShaderMaterial:
		var shader: Shader = (material as ShaderMaterial).shader
		return shader != null and shader.get_mode() == Shader.MODE_SPATIAL
	return false


## The quads of keys [param first] .. [param first] + [param count] - 1 and the batch's light, under this node in front of
## [param camera]: everything the caller frees once the batch has been drawn.
func _add_batch(keys: Array[Dictionary], first: int, count: int, camera: Camera3D) -> Array[Node]:
	var view: Transform3D = camera.global_transform
	var centre: Vector3 = view.origin - view.basis.z * EffectMaterial.WARM_DISTANCE_M
	var right: Vector3 = view.basis.x
	var up: Vector3 = view.basis.y
	var made: Array[Node] = []
	var lit_centre: Vector3 = centre + right * (BLOCK_GAP_M * 0.5)
	var light: OmniLight3D = OmniLight3D.new()
	light.name = "WarmLight"
	light.omni_range = LIGHT_RANGE_M
	light.shadow_enabled = false
	light.top_level = true
	add_child(light)
	light.global_position = lit_centre + view.basis.z * 0.1
	made.append(light)
	for index: int in count:
		var key: Dictionary = keys[first + index]
		var offset: Vector3 = right * (float(index % ROW_LENGTH) - float(ROW_LENGTH) * 0.5) * SPACING_M \
			+ up * (float(index / ROW_LENGTH) - 2.0) * SPACING_M
		made.append(_copy(key, view.basis, centre - right * (BLOCK_GAP_M * 0.5) + offset))
		made.append(_copy(key, view.basis, lit_centre + offset))
	return made


## One warm quad of [param key] at [param at], facing the camera ([param basis] its view basis).
func _copy(key: Dictionary, basis: Basis, at: Vector3) -> GeometryInstance3D:
	var node: GeometryInstance3D = null
	if bool(key["multimesh"]):
		var holder: MultiMesh = MultiMesh.new()
		holder.transform_format = MultiMesh.TRANSFORM_3D
		holder.use_colors = bool(key["colors"])
		holder.use_custom_data = bool(key["custom"])
		holder.mesh = _quad_mesh()
		holder.instance_count = 1
		holder.set_instance_transform(0, Transform3D.IDENTITY)
		if holder.use_colors:
			holder.set_instance_color(0, Color.WHITE)
		var instance: MultiMeshInstance3D = MultiMeshInstance3D.new()
		instance.multimesh = holder
		node = instance
	else:
		var mesh_instance: MeshInstance3D = MeshInstance3D.new()
		mesh_instance.mesh = _quad_mesh()
		node = mesh_instance
	node.name = "WarmMaterial"
	node.material_override = key["material"]
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(key["shadows"]) \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = true
	node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(node)
	node.global_transform = Transform3D(basis, at)
	return node


static func _quad_mesh() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2(QUAD_SIZE_M, QUAD_SIZE_M)
	return _quad
