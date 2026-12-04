extends Node
## GlRenderer — what the game does, on OpenGL 3.3 Core alone, so the Compatibility renderer draws the picture the
## Mobile renderer draws on Vulkan (owner request of 2026-10-22; rendering/gl/README.md has the whole list and the
## measurements). On Vulkan — and under --headless — _ready() returns before anything is connected, so this autoload
## changes nothing there.
##
## What it owns while the process draws with OpenGL:
##   * the lit surfaces' sun pass: the arena_gl_sun_* global uniforms (rendering/gl/gl_lit.gdshaderinc) written every
##     frame from the Environment in view — the ambient and fog the engine's first pass used, and whether the sun is
##     drawn in a pass of its own (its shadow is on);
##   * the BaseMaterial3Ds of every geometry node that enters the tree (meshes, multimeshes, particles), drawn through
##     GlLitMaterials' shader when it can take them — the lit ones for the sun pass, the unshaded additive and
##     alpha-blended ones for Vulkan's blending — looked at one frame after the node enters (once the code that built it
##     has given it its materials), again on a node whose mesh an option swapped (the bushes), and re-checked a few per
##     frame for a change of features that put the engine's own shader back;
##   * arena_anisotropy_enabled (rendering/world_texture_sampling.gdshaderinc), from GraphicsSettings.texture_filtering():
##     OpenGL fixes its anisotropy at start-up, so the switch's Off is sampled isotropically instead;
##   * the Anti-aliasing option's FXAA: a GlFxaa pass on the root window and on every SubViewport (the viewports
##     ViewportRules gives Vulkan's FXAA to), which the Compatibility renderer does not have;
##   * the Decal nodes, which it does not draw either: GlDecals hands them to the lit surfaces' shaders every frame.
##
## Must come after GraphicsSettings in project.godot: its node_added handler runs after GraphicsSettings' own, so a
## material it takes over already carries the options' texture filter.

## The four globals, as project.godot [shader_globals] declares them.
const GLOBAL_SUN_AMBIENT: StringName = &"arena_gl_sun_ambient"
const GLOBAL_SUN_FOG: StringName = &"arena_gl_sun_fog"
const GLOBAL_SUN_FOG_COLOUR: StringName = &"arena_gl_sun_fog_colour"
const GLOBAL_TONEMAP: StringName = &"arena_gl_tonemap"
const GLOBAL_ANISOTROPY: StringName = &"arena_anisotropy_enabled"
## Every SubViewport in the tree, so the frame's camera can be found when the root window draws no 3D.
const VIEWPORTS_GROUP: StringName = &"_gl_renderer_viewports"
## The nodes whose mesh an option swaps (the bushes, MapLoader's legacy_bush_mesh): adapted again when options change.
const SWAPPED_MESH_GROUP: StringName = &"_gl_renderer_swapped_meshes"
## How many of the materials looked at are re-checked each frame (GlLitMaterials.adapt(), cheap when nothing changed).
const RECHECKS_PER_FRAME: int = 16
## The parts of _process() last_parts_usec times, in order.
const PARTS: PackedStringArray = ["pending", "recheck", "sun", "decals"]

## The last values written, so a frame that changed nothing touches no global.
var _sun_ambient: Vector4 = Vector4.ZERO
var _sun_fog: Vector4 = Vector4(0.0, 1.0, 0.0, 1.0)
var _sun_fog_colour: Vector4 = Vector4.ZERO
var _sun_tonemap: Vector4 = Vector4(0.0, 1.0, 1.0, 0.0)
## The camera _camera_in_view() last answered, for its verbose log.
var _logged_camera: Camera3D = null
var _anisotropy: bool = true
## True once _ready() found OpenGL: everything else here runs only then.
var _active: bool = false
## Geometry nodes that entered the tree since the last frame, adapted in _process().
var _pending: Array[GeometryInstance3D] = []
## Every BaseMaterial3D looked at, weakly (a material that is freed drops out), its instance id beside it, and where
## the re-check stands.
var _materials: Array[WeakRef] = []
var _material_ids: Array[int] = []
var _materials_seen: Dictionary[int, bool] = {}
var _recheck_at: int = 0
## The Decal nodes, drawn through the lit surfaces' shaders.
var _decals: GlDecals = null
## What the last _process() took, µs (tools/perf_battle.gd reports it as gl_renderer_ms), and its parts in PARTS' order.
var last_process_usec: int = 0
var last_parts_usec: Vector4i = Vector4i.ZERO
## debug_set("sun", false): a benchmark's switch, never set by the game.
var _debug_sun_off: bool = false


func _ready() -> void:
	if not RenderBackend.is_compatibility():
		set_process(false)
		return
	_active = true
	# Last in the frame, after whatever moved the Environment this frame (WinterBlizzard writes its fog density every
	# frame), and on while the tree is paused (tools/ui_shot.gd pauses it for a capture).
	process_priority = 1000
	process_mode = Node.PROCESS_MODE_ALWAYS
	_decals = GlDecals.new()
	GraphicsSettings.changed.connect(_on_graphics_settings_changed)
	get_tree().node_added.connect(_on_node_added)
	_on_graphics_settings_changed()
	_sync_sun_globals()
	get_tree().root.add_child.call_deferred(GlFxaa.new())


## True when this process draws with OpenGL and this node does its work (RenderBackend.is_compatibility()).
func is_active() -> bool:
	return _active


func _process(_delta: float) -> void:
	var started_usec: int = Time.get_ticks_usec()
	if not _pending.is_empty():
		var nodes: Array[GeometryInstance3D] = _pending
		_pending = []
		for node: GeometryInstance3D in nodes:
			if is_instance_valid(node) and node.is_inside_tree():
				adapt_node(node)
	var pending_usec: int = Time.get_ticks_usec()
	_recheck_materials()
	var recheck_usec: int = Time.get_ticks_usec()
	_sync_sun_globals()
	var sun_usec: int = Time.get_ticks_usec()
	_decals.sync(_camera_in_view())
	var ended_usec: int = Time.get_ticks_usec()
	last_process_usec = ended_usec - started_usec
	last_parts_usec = Vector4i(pending_usec - started_usec, recheck_usec - pending_usec, sun_usec - recheck_usec,
		ended_usec - sun_usec)


## A benchmark's cost-attribution switch (tools/gfx_bench.gd --gl-debug=decals:off,sun:off). `decals` off hands the lit
## shaders no decal; `sun` off tells them the sun has no pass of its own, which skips the sun-pass correction and draws a
## sunlit face too bright. Both are wrong pictures on purpose, for measuring what a part costs: the game never calls this.
func debug_set(key: String, enabled: bool) -> void:
	if not _active:
		return
	match key:
		"decals":
			_decals.debug_disabled = not enabled
		"sun":
			_debug_sun_off = not enabled
			_sync_sun_globals()
		_:
			push_warning("GlRenderer.debug_set: unknown switch '%s'" % key)


## Every node that enters the tree: a SubViewport is remembered as a place a 3D picture may be drawn
## (_camera_in_view()) and gets its FXAA pass; a geometry node waits for the next frame's adapt_node().
func _on_node_added(node: Node) -> void:
	if node is SubViewport:
		node.add_to_group(VIEWPORTS_GROUP)
		if not node.has_node(^"GlFxaa"):
			node.add_child.call_deferred(GlFxaa.new())
	elif node is MeshInstance3D or node is MultiMeshInstance3D or node is GPUParticles3D or node is CPUParticles3D:
		_pending.append(node as GeometryInstance3D)
	elif node is Decal:
		_decals.register(node as Decal)


func _on_graphics_settings_changed() -> void:
	var anisotropy: bool = GraphicsSettings.texture_filtering() > 0
	if anisotropy != _anisotropy:
		_anisotropy = anisotropy
		RenderingServer.global_shader_parameter_set(GLOBAL_ANISOTROPY, anisotropy)
	# The Legacy bushes option swaps meshes after this handler (StaticWorld's runs later): look once it has.
	_readapt_swapped_meshes.call_deferred()


func _readapt_swapped_meshes() -> void:
	for node: Node in get_tree().get_nodes_in_group(SWAPPED_MESH_GROUP):
		adapt_node(node as GeometryInstance3D)


# --- Lit materials ---------------------------------------------------------------------------------------------------


## Hands every material [param node] draws with to GlLitMaterials.adapt(): its override and overlay, its surfaces'
## overrides and its meshes' own materials (a MeshInstance3D's mesh, a MultiMeshInstance3D's, a particle node's draw
## passes), and their next passes. The materials are changed in place, so the node itself is left as it is, and calling
## this again is cheap.
func adapt_node(node: GeometryInstance3D) -> void:
	if node == null:
		return
	if node.has_meta(&"legacy_bush_mesh"):
		node.add_to_group(SWAPPED_MESH_GROUP)
	var meshes: Array[Mesh] = []
	if node is MeshInstance3D:
		var instance: MeshInstance3D = node as MeshInstance3D
		meshes.append(instance.mesh)
		for surface: int in instance.get_surface_override_material_count():
			_adapt_material(instance.get_surface_override_material(surface))
	elif node is MultiMeshInstance3D:
		var multi: MultiMeshInstance3D = node as MultiMeshInstance3D
		meshes.append(multi.multimesh.mesh if multi.multimesh != null else null)
	elif node is GPUParticles3D:
		var particles: GPUParticles3D = node as GPUParticles3D
		for draw_pass: int in particles.draw_passes:
			meshes.append(particles.get_draw_pass_mesh(draw_pass))
	elif node is CPUParticles3D:
		meshes.append((node as CPUParticles3D).mesh)
	_adapt_material(node.material_override)
	_adapt_material(node.material_overlay)
	for mesh: Mesh in meshes:
		if mesh != null:
			for surface: int in mesh.get_surface_count():
				_adapt_material(mesh.surface_get_material(surface))


## [param material] and its next passes, remembered for the re-check.
func _adapt_material(material: Material) -> void:
	var guard: int = 0
	while material != null and guard < 8:
		if material is BaseMaterial3D:
			GlLitMaterials.adapt(material)
			var id: int = material.get_instance_id()
			if not _materials_seen.has(id):
				_materials_seen[id] = true
				_materials.append(weakref(material))
				_material_ids.append(id)
		material = material.next_pass
		guard += 1


## A few of the materials looked at, each frame, in turn: one whose features changed since (the engine has put a shader
## of its own back on it) is adapted again; one that was freed is forgotten.
func _recheck_materials() -> void:
	var checks: int = mini(RECHECKS_PER_FRAME, _materials.size())
	for i: int in checks:
		if _recheck_at >= _materials.size():
			_recheck_at = 0
		var material: BaseMaterial3D = _materials[_recheck_at].get_ref() as BaseMaterial3D
		if material == null:
			_materials_seen.erase(_material_ids[_recheck_at])
			_materials.remove_at(_recheck_at)
			_material_ids.remove_at(_recheck_at)
			continue
		GlLitMaterials.adapt(material)
		_recheck_at += 1


# --- The sun pass ----------------------------------------------------------------------------------------------------


## Writes the arena_gl_sun_* globals for the Environment the frame is drawn with (sun_globals_for()).
func _sync_sun_globals() -> void:
	var camera: Camera3D = _camera_in_view()
	var values: Array[Vector4] = sun_globals_for(_environment_of(camera), camera, GraphicsSettings.dynamic_shadows_enabled())
	if _debug_sun_off:
		values[0] = Vector4(values[0].x, values[0].y, values[0].z, 0.0)
	if values[0] != _sun_ambient:
		_sun_ambient = values[0]
		RenderingServer.global_shader_parameter_set(GLOBAL_SUN_AMBIENT, _sun_ambient)
	if values[1] != _sun_fog:
		_sun_fog = values[1]
		RenderingServer.global_shader_parameter_set(GLOBAL_SUN_FOG, _sun_fog)
	if values[2] != _sun_fog_colour:
		_sun_fog_colour = values[2]
		RenderingServer.global_shader_parameter_set(GLOBAL_SUN_FOG_COLOUR, _sun_fog_colour)
	if values[3] != _sun_tonemap:
		_sun_tonemap = values[3]
		RenderingServer.global_shader_parameter_set(GLOBAL_TONEMAP, _sun_tonemap)


## The four arena_gl_sun_* values for [param environment] seen from [param camera] (either may be null), with the
## sun's shadow on when [param sun_shadowed]: the ambient the engine's first pass adds (its rule in
## drivers/gles3/rasterizer_scene_gles3.cpp: the background colour for a colour background with the background source,
## else the ambient colour × energy, a sky source mixed with the sky by the sky contribution — the sky's own radiance
## is not known here, so only the colour's share is passed), the fog it mixes in (fog_process(): the depth range
## with end 0 meaning the camera's far plane and begin kept under end, or exponential, colour × energy), and the tone
## mapping both passes run (the curve, the exposure, the white point).
static func sun_globals_for(environment: Environment, camera: Camera3D, sun_shadowed: bool) -> Array[Vector4]:
	var ambient: Vector4 = Vector4(0.0, 0.0, 0.0, 1.0 if sun_shadowed else 0.0)
	var fog: Vector4 = Vector4(0.0, 1.0, 0.0, 1.0)
	var fog_colour: Vector4 = Vector4.ZERO
	var tonemap: Vector4 = Vector4(0.0, 1.0, 1.0, 0.0)
	if environment == null:
		return [ambient, fog, fog_colour, tonemap]
	tonemap = Vector4(float(environment.tonemap_mode), environment.tonemap_exposure, environment.tonemap_white, 0.0)
	var source: int = environment.ambient_light_source
	var background: int = environment.background_mode
	var light: Color
	if source == Environment.AMBIENT_SOURCE_BG and (background == Environment.BG_COLOR or background == Environment.BG_CLEAR_COLOR):
		var colour: Color = environment.background_color if background == Environment.BG_COLOR \
			else RenderingServer.get_default_clear_color()
		light = colour.srgb_to_linear() * environment.background_energy_multiplier
	else:
		light = environment.ambient_light_color.srgb_to_linear() * environment.ambient_light_energy
		var uses_sky: bool = source == Environment.AMBIENT_SOURCE_SKY \
			or (source == Environment.AMBIENT_SOURCE_BG and background == Environment.BG_SKY)
		if uses_sky and environment.sky != null:
			light *= 1.0 - clampf(environment.ambient_light_sky_contribution, 0.0, 1.0)
		elif source != Environment.AMBIENT_SOURCE_COLOR and not uses_sky:
			light = Color.BLACK
	ambient = Vector4(light.r, light.g, light.b, ambient.w)
	if environment.fog_enabled:
		var colour: Color = environment.fog_light_color.srgb_to_linear() * environment.fog_light_energy
		fog_colour = Vector4(colour.r, colour.g, colour.b, 0.0)
		if environment.fog_mode == Environment.FOG_MODE_DEPTH:
			var far: float = camera.far if camera != null else 4000.0
			var end: float = environment.fog_depth_end if environment.fog_depth_end > 0.0 else far
			fog = Vector4(minf(environment.fog_depth_begin, end - 0.001), end, environment.fog_density, environment.fog_depth_curve)
		else:
			fog = Vector4(0.0, 1.0, environment.fog_density, -1.0)
	return [ambient, fog, fog_colour, tonemap]


## The camera the frame is drawn from: the root window's, else the first visible SubViewport's that has one (the
## garage's tank preview, when the root draws no 3D).
func _camera_in_view() -> Camera3D:
	var root: Window = get_tree().root
	var camera: Camera3D = root.get_camera_3d()
	if camera == null:
		# The largest SubViewport shown on screen (in a visible SubViewportContainer) that draws 3D: the garage's tank
		# preview, never a bake or readback viewport nobody looks at.
		var best_area: int = 0
		for viewport: Node in get_tree().get_nodes_in_group(VIEWPORTS_GROUP):
			var sub: SubViewport = viewport as SubViewport
			var container: SubViewportContainer = sub.get_parent() as SubViewportContainer if sub != null else null
			if container == null or not container.is_visible_in_tree() or sub.get_camera_3d() == null:
				continue
			var area: int = sub.size.x * sub.size.y
			if area > best_area:
				best_area = area
				camera = sub.get_camera_3d()
	if camera != _logged_camera:
		_logged_camera = camera
		print_verbose("GlRenderer: the sun pass follows %s" % (str(camera.get_path()) if camera != null else "no camera"))
	return camera


## The Environment [param camera] draws with: its own, else its world's, else its world's fallback; null without one.
static func _environment_of(camera: Camera3D) -> Environment:
	if camera == null:
		return null
	if camera.environment != null:
		return camera.environment
	var world: World3D = camera.get_world_3d()
	if world == null:
		return null
	return world.environment if world.environment != null else world.fallback_environment
