class_name MapLoader
extends Node3D
## Loads a map from ONE XML FILE into the scene tree at runtime (docs/MAP_LOADER.md "The map XML", docs/MAP_XML.md).
##
## This is Tanki Online's Flash-era scheme: the client's MapLoader.as read `maps/<id>/map.xml` and looked each prop
## up BY NAME (`library-name` / `group-name` / `name`) in the prop libraries it had loaded; the Java server read the
## spawn points, bonus regions, flags and domination points out of the very same file. Here it is the same:
##   <data_folder>/<map_file>                 the map: props, collision, spawn points, bonus regions, flags, control
##                                            points and an optional <map-settings> / <atmosphere> — nothing else
##   <tara_library_folder>/<LibraryName>.tara the prop libraries (library.xml + 3DS meshes + textures), by the name
##                                            without spaces: "Bridge Parts Winter" is BridgePartsWinter.tara
## The theme, the look (sun, fog, sky, gravity), the death zone, the bonus kinds and the control point ids are not in the
## XML; MapData / MapThemeDefaults derive them. The release's data pack holds the XML compressed (map.xml.zst style), so
## it is read through GameDataFile (game_data_file.gd), which takes the plain file or its .zst.
##
## Result:
##   MapLoader
##   └─ Map_<name>                        Node3D (meta: tanki_map_id, tanki_theme, tanki_skybox)
##      ├─ Geometry/<Library>/<Prop>_<n>  MeshInstance3D (+ StaticBody3D child in PER_PROP mode)
##      ├─ Collision                      StaticBody3D with the map's collision primitives
##      ├─ SpawnPoints/<DM|RED|BLUE|CP_RED…>/Spawn_<n>   Marker3D (meta: mode, team)
##      ├─ Flags/Flag_RED, Flag_BLUE      Marker3D
##      ├─ ControlPoints/Point_<id>       Marker3D (meta: distance, free)
##      └─ Collectibles/Bonus_<n>         Node3D at the region centre (meta: types, modes, parachute,
##                                        free, size — the drop region's extents in metres)
## Every built mesh, material and shape is cached per prop library and shared by all instances, and
## the libraries stay cached across maps (clear_asset_cache() releases them).
##
## HOW A MAP LOADS (plan 0.2.1 WP-D step 2; docs/MAP_LOADER.md "How a map loads"). Both load_map()
## and load_map_async() run the SAME stages through the same functions, in this order:
##   parsing → libraries → models → textures → meshes → geometry → collision → spawn points → flags
##   → control points → collectibles
## The first five are where the time goes and each has a PREPARE half that only reads bytes and
## computes (PropLibrary.open / parse_model / prepare_texture / prepare_mesh /
## prepare_helper_collision) and a FINISH half that creates the RenderingServer and PhysicsServer
## objects and writes the caches. load_map() runs prepare + finish inline on the calling thread, in
## one call, exactly as the loader always built a map. load_map_async() runs every prepare half of a
## stage as ONE WorkerThreadPool group task ([member threaded_build]; libraries with a bounded thread
## count, LIBRARY_OPENS), polls it from the frame loop without ever blocking the main thread, merges
## each task's deferred MapLoadReport, and then runs the finish halves and the node builders under a
## PER-FRAME TIME BUDGET ([member build_budget_msec], read with Time.get_ticks_usec(); [member
## nodes_per_frame] stays as a safety cap), emitting load_progress at every yield. The map root goes
## into the tree at the start of the async build ([member attach_incrementally]), so every node
## enters the tree in the budgeted frame that made it instead of all 1 400+ at once in _finish(); the
## map_loaded signal still fires only from _finish(), so every consumer sees a complete map. When a
## load finishes, the libraries release their source copies ([member release_sources_after_build]).
## Thread rules: a worker never touches a cache, a node or a server object; results come back in a
## BuildBatch under its Mutex; the only main-thread waits on a task are the teardown drains
## (_discard_partial_map, NOTIFICATION_PREDELETE) after the task is already complete or the loader
## is going away.
##
## Prop entries the map data places twice at the same transform (same library, group, prop name and
## texture variant) are built once — see MapData.remove_duplicate_props(); duplicate_props_skipped
## and one de-duplicated warning report how many were dropped.

## Emitted during load_map_async(): ratio in 0..1 and the current stage name.
signal load_progress(ratio: float, stage: String)
signal map_loaded(map_root: Node3D)
signal map_load_failed(errors: PackedStringArray)

enum CollisionMode {
	## The map's collision-geometry when it has any, otherwise PER_PROP.
	AUTO,
	## Only the map's collision-geometry primitives (what the original game used).
	MAP_PRIMITIVES,
	## A StaticBody3D under every mesh prop, built from the prop's own collision helpers (the same
	## boxes, planes and triangles the map editor exported); a trimesh of the visible mesh for props
	## that have no helpers.
	PER_PROP,
	NONE,
}

## A prop library's file extension.
const LIBRARY_EXTENSION: String = "tara"
const GameDataFile: GDScript = preload("res://scenes/battle/map/game_data_file.gd")

## How many prop names the duplicate-placement warning lists before it only counts the rest.
const DUPLICATE_WARNING_PROPS: int = 3

# --- Load stages (docs/MAP_LOADER.md "How a map loads") ------------------------------------------
## Stage names, as load_progress reports them and as load_stats keys them.
const STAGE_PARSING: String = "parsing"
const STAGE_LIBRARIES: String = "libraries"
const STAGE_MODELS: String = "models"
const STAGE_TEXTURES: String = "textures"
const STAGE_MESHES: String = "meshes"
const STAGE_GEOMETRY: String = "geometry"
const STAGE_COLLISION: String = "collision"
const STAGE_SPAWN_POINTS: String = "spawn points"
const STAGE_FLAGS: String = "flags"
const STAGE_CONTROL_POINTS: String = "control points"
const STAGE_COLLECTIBLES: String = "collectibles"
## Suffix of the load_stats key holding a stage's wall-clock time (its main-thread time is under the
## bare stage name); `<stage>_wait` is the wall clock the frame loop spent waiting on the stage's
## worker task.
const STATS_WALL_SUFFIX: String = "_wall"
const STATS_WAIT_SUFFIX: String = "_wait"
## Simultaneous archive opens in the libraries stage. ASSUMPTION (plan 0.2.1 WP-D preamble): a
## library read is the whole .tara in memory plus, in the release build, the decrypt buffer of
## FileAccessEncrypted — about twice the file — so on a 32-bit process two 22 MB archives at once is
## the most that should stack; a 64-bit process takes four. Every other stage uses every worker
## thread (a decode or a mesh build holds one image or one mesh at a time).
const LIBRARY_OPENS_X86_32: int = 2
const LIBRARY_OPENS: int = 4

const GROUP_SPAWN_POINTS: StringName = &"tanki_spawn_points"
const GROUP_FLAGS: StringName = &"tanki_flags"
const GROUP_CONTROL_POINTS: StringName = &"tanki_control_points"
const GROUP_BONUS_REGIONS: StringName = &"tanki_bonus_regions"

const DEBUG_RED: Color = Color(0.94, 0.27, 0.27)
const DEBUG_BLUE: Color = Color(0.23, 0.51, 0.96)
const DEBUG_NEUTRAL: Color = Color(0.98, 0.8, 0.2)
const DEBUG_BONUS: Color = Color(0.2, 0.9, 0.5, 0.18)

@export_group("Source")
## The folder the maps' XML files live in, e.g. ...\server\maps. BattleScreen sets it from the project setting
## [game] maps/data_folder before every load.
@export_global_dir var data_folder: String = ""
## The map this loader builds: its XML file relative to [member data_folder] ("Garadoki/map_garadoki.xml"), or an absolute
## path. BattleScreen overwrites it from the catalog entry before every load; this value is what the dev tools and the
## Inspector start from.
@export var map_file: String = ""
## The folder of the prop libraries, <LibraryName without spaces>.tara ([game] maps/tara_folder, client/gamedata/tara).
@export_global_dir var tara_library_folder: String = ""

@export_group("Import")
## Start load_map_async() from _ready().
@export var load_on_ready: bool = true
## Tanki distances are centimetres.
@export_range(0.0001, 1.0, 0.0001) var units_to_meters: float = TankiSpace.DEFAULT_UNITS_TO_METERS
@export var collision_mode: CollisionMode = CollisionMode.AUTO
@export_flags_3d_physics var collision_layer: int = 1
## Thickness (Tanki units) given to the one-sided collision planes, extruded behind the plane.
@export_range(1.0, 200.0, 1.0) var collision_plane_thickness: float = 20.0
## Keep the 3DS files' own triangle order instead of converting it to Godot's (leave off for Tanki
## data; turn on only if a custom export renders inside-out).
@export var flip_winding: bool = false
## The theme the battle was created with (MapEnvironment.THEMES), set by BattleScreen before the map
## is loaded. The loader itself does nothing with it: it is passed to VegetationModels, which is the
## only thing that cares, so an autumn battle gets the autumn tree. Empty — the default, and what
## every dev tool leaves it at — is the summer one.
@export var battle_theme: String = ""
## Small coloured markers for spawns, flags and control points, and translucent bonus regions.
@export var create_debug_markers: bool = true
## Main-thread time load_map_async() spends building in one frame before it yields. ASSUMPTION
## (plan 0.2.1 WP-D step 2): 8 ms leaves NetClient's 4 ms packet budget and the loading overlay's own
## draw inside a 16.7 ms frame; the overlay is up while this runs, so nothing visible competes for
## the rest. Measured with Time.get_ticks_usec() from the frame's resume.
@export_range(1.0, 1000.0, 0.1) var build_budget_msec: float = 8.0
## Safety cap: how many items (nodes, meshes, textures) one frame may build even when each is
## instant, so a machine that finishes every item in microseconds still does not build 200 000 markers
## in one frame. The time budget above is the rule; this only bounds it.
@export_range(1, 4096) var nodes_per_frame: int = 256
## load_map_async() adds the map root to the tree before it builds, so every node enters the tree in
## the budgeted frame that made it. Off = the old detached build, added whole in _finish().
@export var attach_incrementally: bool = true
## load_map_async() runs each stage's prepare halves on WorkerThreadPool. Off = the same halves run
## inline on the main thread under the time budget (slower wall clock, still no long frame): the
## fallback if a worker-side fault is ever suspected.
@export var threaded_build: bool = true
## _finish() releases the libraries' source copies (archive bytes, parsed models — PropLibrary.release_source)
## once the map is built. A tool that builds many maps in one process may switch it off to avoid the
## lazy reopen; the game keeps it on (WP-D step 3).
@export var release_sources_after_build: bool = true
## Load the map's gameplay data (spawns, flags, points, bonus regions) and its collision only: no props are built
## and no prop library is opened, which is all the bot worker (server_sim/bot_world.gd) senses. Off for the game client.
@export var collision_only: bool = false

## Root of the loaded map (child of this node), or null.
var map_root: Node3D = null
var map_data: MapData = null
## Problems found by the last load.
var report: MapLoadReport = null
## How many exact-duplicate prop placements the last load dropped before building geometry
## (MapData.remove_duplicate_props()). They are gone from map_data.props too, so map_data.props.size()
## is still the number of props the loader builds.
var duplicate_props_skipped: int = 0
## Per-stage figures of the last load (tools/perf_map_load.gd prints them): `<stage>` = main-thread
## milliseconds spent in that stage, `<stage>_wall` = its wall clock, `<stage>_wait` = the wall clock
## spent waiting on its worker task, plus the counts `libraries_opened`, `models_parsed`,
## `textures_decoded`, `meshes_built`, `frames` (frames the async build yielded) and `threaded`.
var load_stats: Dictionary = {}

## Absolute library path -> PropLibrary (null when the file failed). Shared by every MapLoader.
static var _library_cache: Dictionary = {}
## Debug marker colour -> Mesh.
static var _debug_meshes: Dictionary = {}

var _is_loading: bool = false
## Library name (lower case) -> PropLibrary or null.
var _libraries: Dictionary = {}
## Library name (lower case) -> PackedStringArray of candidate .tara paths, best first (_library_candidates).
var _library_candidate_paths: Dictionary = {}
## Lower-cased "<name without spaces>" -> absolute path of its .tara inside tara_library_folder.
var _tara_files_by_name: Dictionary = {}
var _map_xml_path: String = ""
var _geometry_root: Node3D = null
var _spawn_root: Node3D = null
var _flag_root: Node3D = null
var _point_root: Node3D = null
var _bonus_root: Node3D = null
## The map's collision body, created by the first index of the collision stage.
var _collision_body: StaticBody3D = null
## Parent node -> { child name -> Node3D } for lazily created sub-groups.
var _sub_groups: Dictionary = {}
var _box_shapes: Dictionary = {}
var _skipped_props: int = 0
## The worker batch in flight, drained by _discard_partial_map() / NOTIFICATION_PREDELETE.
var _pending_batch: BuildBatch = null
## Per prop, what _build_prop will ask for (see _collect_build_targets), listed after the libraries stage.
var _build_targets: Array[Dictionary] = []
## The frame the budgeted build is in: when it resumed and how many items it built since.
var _frame_started_usec: int = 0
var _frame_items: int = 0


## One stage's prepare work handed to WorkerThreadPool: the items, their results and one deferred
## MapLoadReport per item (MapLoadReport is not thread-safe). Workers write results[index] under the
## mutex and nothing else; every other member is the main thread's. The callable a task runs is this
## object's, never the MapLoader's, so a loader freed mid-load cannot be called by a late worker —
## and the loader drains the task before it goes anyway.
class BuildBatch extends RefCounted:
	var kind: String = ""
	var items: Array[Dictionary] = []
	var results: Array = []
	var reports: Array[MapLoadReport] = []
	var task_id: int = -1
	var mutex: Mutex = Mutex.new()

	func _init(stage_kind: String, stage_items: Array[Dictionary]) -> void:
		kind = stage_kind
		items = stage_items
		results.resize(items.size())
		for _index: int in items.size():
			reports.append(MapLoadReport.deferred())

	## The prepare half of one item, on whatever thread calls it: pure PropLibrary reads.
	static func prepare_item(stage_kind: String, item: Dictionary, report: MapLoadReport) -> Variant:
		match stage_kind:
			STAGE_PARSING:
				return MapXmlReader.read_file(String(item["path"]), report, bool(item["skip_props"]))
			STAGE_LIBRARIES:
				return PropLibrary.open(String(item["path"]), report)
			STAGE_MODELS:
				return (item["library"] as PropLibrary).parse_model(String(item["file"]), report)
			STAGE_TEXTURES:
				return (item["library"] as PropLibrary).prepare_texture(String(item["file"]), report)
			STAGE_MESHES:
				var library: PropLibrary = item["library"]
				var prepared: Dictionary = {}
				if bool(item["mesh"]):
					prepared["mesh"] = library.prepare_mesh(item["definition"], item["model"], String(item["texture_file"]),
						float(item["units"]), bool(item["flip"]), report)
				if bool(item["collision"]):
					prepared["collision"] = library.prepare_helper_collision(item["definition"], item["model"],
						float(item["units"]), float(item["thickness"]))
				return prepared
			_:
				return null

	## The WorkerThreadPool group task body: one item, its result handed over under the mutex.
	func run(index: int) -> void:
		var result: Variant = prepare_item(kind, items[index], reports[index])
		mutex.lock()
		results[index] = result
		mutex.unlock()

	func dispatch(threads: int) -> void:
		task_id = WorkerThreadPool.add_group_task(run, items.size(), threads, false, "MapLoader " + kind)

	func is_completed() -> bool:
		return task_id < 0 or WorkerThreadPool.is_group_task_completed(task_id)

	## Claims the finished task (a wait that returns at once once is_completed(); a real wait only in
	## teardown, where the loader is going away and may block).
	func claim() -> void:
		if task_id >= 0:
			WorkerThreadPool.wait_for_group_task_completion(task_id)
			task_id = -1

	func result_of(index: int) -> Variant:
		mutex.lock()
		var result: Variant = results[index]
		mutex.unlock()
		return result


func _ready() -> void:
	if load_on_ready and not Engine.is_editor_hint():
		load_map_async()


func _notification(what: int) -> void:
	# A loader freed in the middle of load_map_async() never resumes its coroutine, so the
	# guard after the await (and _discard_partial_map() there) does not run: a worker task still
	# running must be claimed here (teardown is the one place the main thread may wait on one), and
	# a map built detached (attach_incrementally off, or the sync path) would leak — a map already
	# in the tree under this node goes with it.
	if what == NOTIFICATION_PREDELETE:
		_drain_tasks()
		if map_root != null and is_instance_valid(map_root) and not map_root.is_inside_tree():
			map_root.free()
		map_root = null


## Loads the configured map in one go (blocks until done). Returns the map root or null on failure.
## The same stages as load_map_async(), every prepare and finish half inline on this thread.
func load_map() -> Node3D:
	if not _begin_load():
		return null
	var started: int = Time.get_ticks_usec()
	if not _resolve_map_xml() or not _finish_parsing(MapXmlReader.read_file(_map_xml_path, report, collision_only)):
		return _fail()
	_record_stage_time(STAGE_PARSING, started, started)
	load_stats["threaded"] = false
	for stage: Dictionary in _build_stages():
		var stage_started: int = Time.get_ticks_usec()
		var stage_name: String = String(stage["name"])
		if stage.has("collect"):
			var items: Array[Dictionary] = (stage["collect"] as Callable).call()
			var finish: Callable = stage["finish"]
			for item: Dictionary in items:
				finish.call(item, BuildBatch.prepare_item(String(stage["kind"]), item, report))
			if stage.has("after"):
				(stage["after"] as Callable).call()
		else:
			var build: Callable = stage["build"]
			for index: int in int(stage["count"]):
				build.call(index)
		_record_stage_time(stage_name, stage_started, stage_started)
	return _finish()


## Same as load_map(), but parses first and then runs the stages over several frames — the prepare
## halves on WorkerThreadPool ([member threaded_build]), the finish halves and the node builders under
## [member build_budget_msec] per frame — emitting load_progress. Returns the map root (await it) or
## null on failure.
func load_map_async() -> Node3D:
	if not _begin_load():
		return null
	load_progress.emit(0.0, STAGE_PARSING)
	await get_tree().process_frame
	if not is_instance_valid(self) or not is_inside_tree():
		_discard_partial_map()
		return null
	_frame_started_usec = Time.get_ticks_usec()
	_frame_items = 0
	var parse_started: int = Time.get_ticks_usec()
	# The map's XML (1 MB and more of XMLParser work) is parsed by a worker (MapXmlReader is pure), so that read is not one
	# main-thread frame; only its path is resolved here.
	var parse_main_usec: int = 0
	if not _resolve_map_xml():
		return _fail()
	var sections: Dictionary = {}
	if threaded_build:
		var parse_batch: BuildBatch = BuildBatch.new(STAGE_PARSING, [{ "path": _map_xml_path, "skip_props": collision_only }])
		parse_batch.dispatch(1)
		_pending_batch = parse_batch
		parse_main_usec = Time.get_ticks_usec() - parse_started
		var wait_started: int = Time.get_ticks_usec()
		while not parse_batch.is_completed():
			load_progress.emit(0.0, STAGE_PARSING)
			await get_tree().process_frame
			if not is_instance_valid(self) or not is_inside_tree():
				_discard_partial_map()
				return null
			_frame_started_usec = Time.get_ticks_usec()
			_frame_items = 0
		var resumed: int = Time.get_ticks_usec()
		load_stats[STAGE_PARSING + STATS_WAIT_SUFFIX] = snappedf(float(resumed - wait_started) / 1000.0, 0.01)
		parse_batch.claim()
		_pending_batch = null
		report.merge(parse_batch.reports[0])
		var read: Variant = parse_batch.result_of(0)
		sections = read if read is Dictionary else {}
		parse_main_usec += Time.get_ticks_usec() - resumed
		parse_started = Time.get_ticks_usec()
	else:
		sections = MapXmlReader.read_file(_map_xml_path, report, collision_only)
	if not _finish_parsing(sections):
		return _fail()
	parse_main_usec += Time.get_ticks_usec() - parse_started
	load_stats[STAGE_PARSING] = snappedf(float(parse_main_usec) / 1000.0, 0.01)
	load_stats["threaded"] = threaded_build
	if attach_incrementally:
		add_child(map_root)
	var stages: Array[Dictionary] = _build_stages()
	for stage_index: int in stages.size():
		var stage: Dictionary = stages[stage_index]
		var stage_name: String = String(stage["name"])
		var stage_started: int = Time.get_ticks_usec()
		var main_usec: int = 0
		var segment_started: int = Time.get_ticks_usec()
		var items: Array[Dictionary] = []
		var batch: BuildBatch = null
		var count: int = 0
		if stage.has("collect"):
			items = (stage["collect"] as Callable).call()
			count = items.size()
			if threaded_build and count > 0:
				batch = BuildBatch.new(String(stage["kind"]), items)
				batch.dispatch(int(stage.get("threads", -1)))
				_pending_batch = batch
				main_usec += Time.get_ticks_usec() - segment_started
				var wait_started: int = Time.get_ticks_usec()
				while not batch.is_completed():
					load_progress.emit(_stage_ratio(stage_index, stages.size(), 0.0), stage_name)
					await get_tree().process_frame
					if not is_instance_valid(self) or not is_inside_tree():
						_discard_partial_map()
						return null
					_frame_started_usec = Time.get_ticks_usec()
					_frame_items = 0
				segment_started = Time.get_ticks_usec()
				load_stats[stage_name + STATS_WAIT_SUFFIX] = snappedf(float(segment_started - wait_started) / 1000.0, 0.01)
				batch.claim()
				_pending_batch = null
				for item_report: MapLoadReport in batch.reports:
					report.merge(item_report)
		else:
			count = int(stage["count"])
		for index: int in count:
			var item_started: int = Time.get_ticks_usec()
			if stage.has("collect"):
				var result: Variant = batch.result_of(index) if batch != null \
					else BuildBatch.prepare_item(String(stage["kind"]), items[index], report)
				(stage["finish"] as Callable).call(items[index], result)
			else:
				(stage["build"] as Callable).call(index)
			_frame_items += 1
			_note_item_time(stage_name, index, item_started)
			if _budget_spent():
				main_usec += Time.get_ticks_usec() - segment_started
				var alive: bool = await _yield_frame(_stage_ratio(stage_index, stages.size(), float(index + 1) / float(count)), stage_name)
				if not alive or not is_instance_valid(self) or not is_inside_tree():
					_discard_partial_map()
					return null
				segment_started = Time.get_ticks_usec()
		if stage.has("after"):
			(stage["after"] as Callable).call()
		main_usec += Time.get_ticks_usec() - segment_started
		load_stats[stage_name] = snappedf(float(main_usec) / 1000.0, 0.01)
		load_stats[stage_name + STATS_WALL_SUFFIX] = snappedf(float(Time.get_ticks_usec() - stage_started) / 1000.0, 0.01)
	# The last frame's share, before _finish() adds the release and the map_loaded handlers to it.
	_note_frame_time()
	return _finish()


## Frees the loaded map (if any).
func unload_map() -> void:
	if map_root != null and is_instance_valid(map_root):
		map_root.queue_free()
	map_root = null


## Releases what the built map no longer needs on every library it used — the archive bytes and the
## parsed models (PropLibrary.release_source) — and on the vegetation model libraries. _finish() calls
## it when [member release_sources_after_build] is on; tools/perf_map_load.gd calls it to measure.
## Idempotent; a later read of a released archive reopens it.
func release_sources() -> void:
	for key: String in _libraries:
		var library: PropLibrary = _libraries[key]
		if library != null:
			library.release_source()
	VegetationModels.release_sources()


## Saves the loaded map as a Godot scene (.tscn or .scn) with every mesh, material, texture and
## shape embedded, so a game can load the result with load() and skip the raw data. Use .scn for
## anything but the smallest maps.
func save_loaded_map(scene_path: String) -> Error:
	if map_root == null or not is_instance_valid(map_root):
		return ERR_UNCONFIGURED
	_set_owner_recursive(map_root, map_root)
	var packed: PackedScene = PackedScene.new()
	var pack_error: Error = packed.pack(map_root)
	if pack_error != OK:
		return pack_error
	return ResourceSaver.save(packed, scene_path, ResourceSaver.FLAG_COMPRESS)


## Drops every cached prop library (meshes, textures, shapes) held by all MapLoaders, the skyboxes
## MapEnvironment caches (six 1024×1024 JPEG faces each) and the hull/turret meshes, textures and
## materials TankParts caches (docs/TANK_MODELS.md §4).
static func clear_asset_cache() -> void:
	_library_cache.clear()
	_debug_meshes.clear()
	# MapEnvironment and TankParts are separate modules with their own owners: only call their cache
	# hooks when the class really has them (Script.has_method() finds static functions, verified on
	# Godot 4.7.2), so the loader also works while a hook does not exist yet.
	var environment_script: Script = MapEnvironment as Script
	if environment_script != null and environment_script.has_method(&"clear_sky_cache"):
		environment_script.call(&"clear_sky_cache")
	var tank_parts_script: Script = TankParts as Script
	if tank_parts_script != null and tank_parts_script.has_method(&"clear_cache"):
		tank_parts_script.call(&"clear_cache")
	var bonus_assets_script: Script = BonusAssets as Script
	if bonus_assets_script != null and bonus_assets_script.has_method(&"clear_cache"):
		bonus_assets_script.call(&"clear_cache")
	# The garage's hangar (its parsed meshes and about 110 MB of decoded textures) is one more cache of the same kind.
	var hangar_script: Script = GarageHangar as Script
	if hangar_script != null and hangar_script.has_method(&"clear_cache"):
		hangar_script.call(&"clear_cache")
	var vegetation_script: Script = VegetationModels as Script
	if vegetation_script != null and vegetation_script.has_method(&"clear_cache"):
		vegetation_script.call(&"clear_cache")
	var billboard_script: Script = BillboardPoster as Script
	if billboard_script != null and billboard_script.has_method(&"clear_cache"):
		billboard_script.call(&"clear_cache")
	HalloweenBushDecor.clear_cache()


## Source bytes every cached prop library holds — archive bytes plus parsed models
## (PropLibrary.source_bytes) — over MapLoader's library cache and the vegetation model libraries.
## 0 once every library of a finished load has released them. For the perf tools (perf_map_load,
## soak_check).
static func cached_source_bytes() -> int:
	var total: int = 0
	for path: String in _library_cache:
		var library: PropLibrary = _library_cache[path]
		if library != null:
			total += library.source_bytes()
	return total + VegetationModels.cached_source_bytes()


## Decoded texture bytes the cached prop libraries have uploaded (PropLibrary.texture_bytes); they
## live on the GPU. Same scope as [method cached_source_bytes].
static func cached_texture_bytes() -> int:
	var total: int = 0
	for path: String in _library_cache:
		var library: PropLibrary = _library_cache[path]
		if library != null:
			total += library.texture_bytes()
	return total + VegetationModels.cached_texture_bytes()


# --- Load pipeline ------------------------------------------------------------------------------


func _begin_load() -> bool:
	if _is_loading:
		push_warning("MapLoader: a load is already running; request ignored")
		return false
	_is_loading = true
	unload_map()
	report = MapLoadReport.new()
	map_data = null
	load_stats = {}
	_libraries.clear()
	_library_candidate_paths.clear()
	_tara_files_by_name.clear()
	_sub_groups.clear()
	_box_shapes.clear()
	_collision_body = null
	_map_xml_path = ""
	_skipped_props = 0
	duplicate_props_skipped = 0
	return true


## Finds the map's XML file ([member map_file], relative to [member data_folder] or absolute) and starts an empty
## [member map_data] for it. False after an error: no such file (a map without geometry cannot be played).
func _resolve_map_xml() -> bool:
	_map_xml_path = _resolve_map_xml_path()
	if _map_xml_path.is_empty():
		report.add_error("Map not found: data_folder='%s', map_file='%s'" % [data_folder, map_file])
		return false
	map_data = MapData.new()
	return true


## The second half of parsing, on the main thread: the XML's sections become the map ([member map_data]), repeated
## placements are dropped, the files the prop libraries are in are indexed, and the (detached) group nodes are created.
## [param sections] is [MapXmlReader]'s output; empty means that read failed and its error is in the report.
## A collision-only load keeps no props, so it opens no library.
func _finish_parsing(sections: Dictionary) -> bool:
	if sections.is_empty():
		return false
	var apply_started: int = Time.get_ticks_usec()
	map_data.apply_xml(sections, _map_xml_path.get_file())
	if collision_only:
		map_data.props.clear()
		load_stats["collision_only"] = true
	else:
		_record_stage_time("parsing_data", apply_started, apply_started)
		if map_data.props.is_empty():
			report.add_warning("%s has no props; only gameplay markers will be created" % _map_xml_path)
		var dupes_started: int = Time.get_ticks_usec()
		_skip_duplicate_props()
		_record_stage_time("parsing_dupes", dupes_started, dupes_started)
		var index_started: int = Time.get_ticks_usec()
		_index_library_sources()
		_record_stage_time("parsing_index", index_started, index_started)
	_build_roots(_map_xml_path)
	return true


## Where each prop library the map uses can be found: the tara folder's files, and from those the candidate
## path per library, computed once per load so the libraries stage and its fallback see the same list.
func _index_library_sources() -> void:
	_index_tara_library_folder()
	for library_name: String in map_data.get_library_names():
		_library_candidate_paths[library_name.to_lower()] = _library_candidates(library_name)


## Creates the (detached) map root and its group nodes. [param source_path] only names the map root
## when the data carries no name of its own.
func _build_roots(source_path: String) -> void:
	map_root = Node3D.new()
	map_root.name = ("Map_" + (map_data.map_name if not map_data.map_name.is_empty() else source_path.get_basename().get_file())).validate_node_name()
	map_root.set_meta(&"tanki_map_id", map_data.map_id)
	map_root.set_meta(&"tanki_theme", map_data.map_theme)
	map_root.set_meta(&"tanki_skybox", map_data.skybox)
	_geometry_root = _add_group(map_root, "Geometry")
	_spawn_root = _add_group(map_root, "SpawnPoints")
	_flag_root = _add_group(map_root, "Flags")
	_point_root = _add_group(map_root, "ControlPoints")
	_bonus_root = _add_group(map_root, "Collectibles")


## The stages after parsing, in build order. A stage with "collect" is a prepare/finish stage:
## "collect" lists its items (computed when the stage starts, because it depends on the stages
## before), "kind" names the prepare half (BuildBatch.prepare_item), "finish" takes (item, result) on
## the main thread, "after" runs once the items are done and "threads" bounds the worker count. A
## stage with "count" / "build" builds nodes by index.
func _build_stages() -> Array[Dictionary]:
	var stages: Array[Dictionary] = [
		{ "name": STAGE_LIBRARIES, "kind": STAGE_LIBRARIES, "collect": _collect_library_items, "finish": _finish_library_item,
			"after": _resolve_libraries, "threads": LIBRARY_OPENS_X86_32 if OS.has_feature("x86_32") else LIBRARY_OPENS },
		{ "name": STAGE_MODELS, "kind": STAGE_MODELS, "collect": _collect_model_items, "finish": _finish_model_item },
		{ "name": STAGE_TEXTURES, "kind": STAGE_TEXTURES, "collect": _collect_texture_items, "finish": _finish_texture_item },
		{ "name": STAGE_MESHES, "kind": STAGE_MESHES, "collect": _collect_mesh_items, "finish": _finish_mesh_item },
		{ "name": STAGE_GEOMETRY, "count": map_data.props.size(), "build": _build_prop },
		{ "name": STAGE_COLLISION, "count": _collision_stage_count(), "build": _build_collision },
		{ "name": STAGE_SPAWN_POINTS, "count": map_data.spawn_points.size(), "build": _build_spawn_point },
		{ "name": STAGE_FLAGS, "count": map_data.flags.size(), "build": _build_flag },
		{ "name": STAGE_CONTROL_POINTS, "count": map_data.control_points.size(), "build": _build_control_point },
		{ "name": STAGE_COLLECTIBLES, "count": map_data.bonus_regions.size(), "build": _build_bonus_region },
	]
	return stages


func _finish() -> Node3D:
	if not map_root.is_inside_tree():
		add_child(map_root)
	_is_loading = false
	if release_sources_after_build:
		release_sources()
	# StaticWorld (rendering/world/static_world.gd) merges the props into a few batches per map cell, so the draw
	# calls stop growing with the prop count. Not for the bot worker's collision-only map: it draws nothing.
	if _geometry_root != null and not collision_only:
		load_stats.merge(StaticWorld.build(map_root, _geometry_root), true)
	if _skipped_props > 0:
		report.add_warning("%d of %d props were not created (see the warnings above)" % [_skipped_props, map_data.props.size()])
	print_verbose("MapLoader: loaded %s — %s" % [map_root.name, report.summary()])
	map_loaded.emit(map_root)
	return map_root


func _fail() -> Node3D:
	_discard_partial_map()
	map_load_failed.emit(report.errors)
	return null


## Ends a load that will not finish: claims the worker task in flight (teardown — the one wait the
## main thread may make) and frees the partial map, wherever it is.
func _discard_partial_map() -> void:
	_is_loading = false
	_drain_tasks()
	if map_root != null and is_instance_valid(map_root):
		if map_root.is_inside_tree():
			map_root.queue_free()
		else:
			map_root.free()
	map_root = null


func _drain_tasks() -> void:
	if _pending_batch != null:
		_pending_batch.claim()
		_pending_batch = null


## True once this frame has used its time budget or built its cap of items (Time.get_ticks_usec()).
func _budget_spent() -> bool:
	if _frame_items >= nodes_per_frame:
		return true
	return Time.get_ticks_usec() - _frame_started_usec >= int(build_budget_msec * 1000.0)


## Emits progress and gives the frame back. False when the loader was freed or left the tree
## meanwhile (the caller discards the partial map); true with the frame clock reset.
func _yield_frame(ratio: float, stage_name: String) -> bool:
	_note_frame_time()
	load_progress.emit(ratio, stage_name)
	await get_tree().process_frame
	if not is_instance_valid(self) or not is_inside_tree():
		return false
	_frame_started_usec = Time.get_ticks_usec()
	_frame_items = 0
	load_stats["frames"] = int(load_stats.get("frames", 0)) + 1
	return true


## Records the slowest single item of the async build as `worst_item` ("<stage>:<index>") and
## `worst_item_ms` — the one cost the per-frame budget cannot split.
func _note_item_time(stage_name: String, index: int, started_usec: int) -> void:
	var used_ms: float = float(Time.get_ticks_usec() - started_usec) / 1000.0
	if used_ms > float(load_stats.get("worst_item_ms", 0.0)):
		load_stats["worst_item_ms"] = snappedf(used_ms, 0.01)
		load_stats["worst_item"] = "%s:%d" % [stage_name, index]


## Records the main-thread time this frame of the async build has used so far as `worst_frame` when it
## is the longest yet — the loader's own share of a frame, what the budget bounds.
func _note_frame_time() -> void:
	var used_ms: float = float(Time.get_ticks_usec() - _frame_started_usec) / 1000.0
	if used_ms > float(load_stats.get("worst_frame", 0.0)):
		load_stats["worst_frame"] = snappedf(used_ms, 0.01)


## Overall progress: the stages weigh equally (their item counts are only known as they start).
static func _stage_ratio(stage_index: int, stage_count: int, within: float) -> float:
	return clampf((float(stage_index) + clampf(within, 0.0, 1.0)) / float(maxi(stage_count, 1)), 0.0, 1.0)


## load_stats entry of a stage run in one piece: main-thread and wall time are the same span.
func _record_stage_time(stage_name: String, started_usec: int, wall_started_usec: int) -> void:
	var now: int = Time.get_ticks_usec()
	load_stats[stage_name] = snappedf(float(now - started_usec) / 1000.0, 0.01)
	load_stats[stage_name + STATS_WALL_SUFFIX] = snappedf(float(now - wall_started_usec) / 1000.0, 0.01)


func _count_stat(key: String) -> void:
	load_stats[key] = int(load_stats.get(key, 0)) + 1


# --- Stage items (collect on main, prepare anywhere, finish on main) -----------------------------


## The libraries stage: the best candidate file of every library the map names that the shared cache
## does not hold yet, each opened once (PropLibrary.open).
func _collect_library_items() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var seen: Dictionary = {}
	for library_name: String in map_data.get_library_names():
		var candidates: PackedStringArray = _library_candidate_paths.get(library_name.to_lower(), PackedStringArray())
		if candidates.is_empty():
			continue
		var path: String = candidates[0]
		if _library_cache.has(path) or seen.has(path):
			continue
		seen[path] = true
		items.append({ "path": path })
	return items


func _finish_library_item(item: Dictionary, result: Variant) -> void:
	_library_cache[String(item["path"])] = result as PropLibrary
	if result != null:
		_count_stat("libraries_opened")


## After the libraries stage: every library name resolves through the cache (a first candidate that
## failed falls through to the next ones, opened inline — rare), the vegetation model libraries the
## map's sprites need are opened (VegetationModels.replacement_target, a folder listing each), the
## per-prop build targets are listed once for the three stages after this one, and every library those
## stages will read has its archive bytes in memory before a worker touches it.
func _resolve_libraries() -> void:
	for library_name: String in map_data.get_library_names():
		_libraries[library_name.to_lower()] = _open_library(library_name)
	_build_targets = _collect_build_targets()
	var touched: Dictionary = {}
	for target: Dictionary in _build_targets:
		var library: PropLibrary = target["library"]
		if not touched.has(library.get_instance_id()):
			touched[library.get_instance_id()] = true
			library.ensure_source_loaded()
	# The hoardings' banner is read on a loader thread meanwhile, so the first billboard of the geometry
	# stage finds it ready instead of loading a 1570 × 887 texture in its frame.
	for prop: Dictionary in map_data.props:
		if BillboardPoster.handles(String(prop.get("library", "")), String(prop.get("name", ""))):
			BillboardPoster.prefetch()
			break


## What _build_prop will ask a library for, per prop of the map, decided exactly as _build_prop does:
## `{ "sprite": bool, "library": PropLibrary, "definition": Dictionary, "texture_file": String,
## "collision": bool }` — a mesh prop's library, definition and resolved texture variant (none for a
## hoarding); a sprite replaced by a vegetation model its one-prop library, model definition and the
## model's own variant (no collision, as the sprite had none); a plain sprite its library and
## definition (texture_file = the image). Props whose library or definition is missing are left out
## (_build_prop reports them). The variant resolution runs against a scratch report so its warning is
## counted once, by _build_prop.
func _collect_build_targets() -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	var scratch: MapLoadReport = MapLoadReport.deferred()
	var wants_collision: bool = _uses_prop_collision()
	for prop: Dictionary in map_data.props:
		var library_name: String = String(prop.get("library", ""))
		var library: PropLibrary = _libraries.get(library_name.to_lower(), null)
		if library == null:
			continue
		var prop_name: String = String(prop.get("name", ""))
		var definition: Dictionary = library.find_definition(String(prop.get("group", "")), prop_name)
		if definition.is_empty():
			continue
		if int(definition["kind"]) == PropLibrary.Kind.SPRITE:
			var replacement: Dictionary = VegetationModels.replacement_target(library_name, definition, battle_theme, report)
			if replacement.is_empty():
				targets.append({ "sprite": true, "library": library, "definition": definition,
					"texture_file": String(definition.get("file", "")), "collision": false })
			else:
				var model_library: PropLibrary = replacement["library"]
				var model_definition: Dictionary = replacement["definition"]
				targets.append({ "sprite": false, "library": model_library, "definition": model_definition,
					"texture_file": model_library.resolve_texture_file(model_definition, PropLibrary.MODEL_FOLDER_TEXTURE, scratch),
					"collision": false })
			continue
		var texture_variant: String = String(prop.get("texture", ""))
		if BillboardPoster.handles(library_name, prop_name):
			texture_variant = ""
		targets.append({ "sprite": false, "library": library, "definition": definition,
			"texture_file": library.resolve_texture_file(definition, texture_variant, scratch), "collision": wants_collision })
	return targets


## The models stage: every distinct 3DS file the targets' meshes use whose library has not parsed it.
func _collect_model_items() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var seen: Dictionary = {}
	for target: Dictionary in _build_targets:
		if bool(target["sprite"]):
			continue
		var library: PropLibrary = target["library"]
		var mesh_file: String = String((target["definition"] as Dictionary).get("file", ""))
		var key: String = "%d|%s" % [library.get_instance_id(), mesh_file.to_lower()]
		if seen.has(key) or library.has_model(mesh_file):
			continue
		seen[key] = true
		items.append({ "library": library, "file": mesh_file })
	return items


func _finish_model_item(item: Dictionary, result: Variant) -> void:
	(item["library"] as PropLibrary).store_model(String(item["file"]), result as Model3DS)
	if result != null:
		_count_stat("models_parsed")


## The textures stage: every distinct texture file the targets will ask their libraries for — a
## sprite's image, and for a mesh what PropLibrary.texture_files_for_mesh() lists for its variant —
## that is not uploaded yet.
func _collect_texture_items() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var seen: Dictionary = {}
	for target: Dictionary in _build_targets:
		var library: PropLibrary = target["library"]
		var files: PackedStringArray = PackedStringArray()
		if bool(target["sprite"]):
			files.append(String(target["texture_file"]))
		else:
			files = library.texture_files_for_mesh(target["definition"], String(target["texture_file"]))
		for file_name: String in files:
			var key: String = "%d|%s" % [library.get_instance_id(), library.texture_key(file_name)]
			if seen.has(key) or library.has_texture(file_name):
				continue
			seen[key] = true
			items.append({ "library": library, "file": file_name })
	return items


func _finish_texture_item(item: Dictionary, result: Variant) -> void:
	var prepared: PropLibrary.PreparedTexture = result as PropLibrary.PreparedTexture
	if prepared == null:
		return
	if prepared.image != null:
		_count_stat("textures_decoded")
	(item["library"] as PropLibrary).finish_texture(prepared)


## The meshes stage: every distinct (library, 3DS file, texture variant) the targets need that is not
## cached, plus — in PER_PROP collision — each map prop file's helper collision, once per file.
func _collect_mesh_items() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var seen_meshes: Dictionary = {}
	var seen_collision: Dictionary = {}
	for target: Dictionary in _build_targets:
		if bool(target["sprite"]):
			continue
		var library: PropLibrary = target["library"]
		var definition: Dictionary = target["definition"]
		var mesh_file: String = String(definition.get("file", ""))
		var texture_file: String = String(target["texture_file"])
		var mesh_key: String = "%d|%s|%s" % [library.get_instance_id(), mesh_file.to_lower(), texture_file.to_lower()]
		var file_key: String = "%d|%s" % [library.get_instance_id(), mesh_file.to_lower()]
		var needs_mesh: bool = not seen_meshes.has(mesh_key) and not library.has_prop_mesh(definition, texture_file, units_to_meters, flip_winding)
		var needs_collision: bool = bool(target["collision"]) and not seen_collision.has(file_key) \
			and not library.has_helper_collision(definition, units_to_meters, collision_plane_thickness)
		if not needs_mesh and not needs_collision:
			continue
		seen_meshes[mesh_key] = true
		if needs_collision:
			seen_collision[file_key] = true
		items.append({
			"library": library, "definition": definition, "texture_file": texture_file, "model": library.stored_model(mesh_file),
			"units": units_to_meters, "flip": flip_winding, "thickness": collision_plane_thickness,
			"mesh": needs_mesh, "collision": needs_collision,
		})
	return items


func _finish_mesh_item(item: Dictionary, result: Variant) -> void:
	var prepared: Dictionary = result if result is Dictionary else {}
	var library: PropLibrary = item["library"]
	if prepared.has("mesh"):
		if library.finish_mesh(prepared["mesh"], report) != null:
			_count_stat("meshes_built")
	if prepared.has("collision"):
		library.finish_helper_collision(prepared["collision"])


## Items of the collision stage: one per plane, one per box, one for all the triangles — each a
## CollisionShape3D under the one body the first index creates. 0 when the map's collision is not used.
func _collision_stage_count() -> int:
	if not _uses_map_collision():
		return 0
	var count: int = map_data.collision_planes.size() + map_data.collision_boxes.size()
	if not map_data.collision_triangles.is_empty():
		count += 1
	return maxi(count, 1)


# --- Source resolution --------------------------------------------------------------------------


## The map's XML: [member map_file] as an absolute path, or relative to [member data_folder]. "" when it is not there
## (a data pack holds it as `<file>.zst`, which GameDataFile.exists() accepts).
func _resolve_map_xml_path() -> String:
	var file: String = _normalize_path(map_file)
	if file.is_empty():
		return ""
	if not file.is_absolute_path():
		if data_folder.is_empty():
			return ""
		file = _normalize_path(data_folder).path_join(file)
	return file if GameDataFile.exists(file) else ""


## Drops prop entries that repeat an earlier one at the same transform (they would z-fight for ever)
## and reports them in a single warning, worst prop first. Collision is untouched: map collision does
## not come from props at all, and in PER_PROP mode the dropped body would have been an exact copy of
## the kept one, at the same transform.
func _skip_duplicate_props() -> void:
	var result: Dictionary = map_data.remove_duplicate_props()
	duplicate_props_skipped = int(result.get("removed", 0))
	if duplicate_props_skipped <= 0:
		return
	var listed: PackedStringArray = _ranked_duplicate_labels(result.get("by_prop", {}), DUPLICATE_WARNING_PROPS)
	report.add_warning("%d duplicate prop placement(s) skipped — the map data repeats them at the same transform (within %.2f units and %.4f rad): %s" % [
		duplicate_props_skipped, MapData.DUPLICATE_POSITION_EPSILON, MapData.DUPLICATE_ROTATION_EPSILON, ", ".join(listed)])


## "<library>/<prop> xN" for the [param limit] most frequent props, then "and N more prop type(s)".
static func _ranked_duplicate_labels(by_prop: Dictionary, limit: int) -> PackedStringArray:
	var labels: Array = by_prop.keys()
	var listed: PackedStringArray = PackedStringArray()
	while not labels.is_empty() and listed.size() < limit:
		var best_index: int = 0
		for index: int in labels.size():
			var current: String = String(labels[index])
			var best: String = String(labels[best_index])
			var current_count: int = int(by_prop[current])
			var best_count: int = int(by_prop[best])
			if current_count > best_count or (current_count == best_count and current < best):
				best_index = index
		var chosen: String = String(labels[best_index])
		listed.append("%s x%d" % [chosen, int(by_prop[chosen])])
		labels.remove_at(best_index)
	if not labels.is_empty():
		listed.append("and %d more prop type(s)" % labels.size())
	return listed


## Every <LibraryName>.tara of the tara folder, by the library's name without spaces. A map names its libraries
## ("Bridge Parts Winter") and nothing else says where they are. The release's pack may hold one ZSTD-wrapped as
## <LibraryName>.tara.zst: it is indexed under its plain path, which TaraArchive reads through GameDataFile.
func _index_tara_library_folder() -> void:
	if tara_library_folder.is_empty():
		return
	var folder: String = _normalize_path(tara_library_folder)
	if not DirAccess.dir_exists_absolute(folder):
		report.add_warning("tara_library_folder does not exist: %s" % folder)
		return
	for file_name: String in DirAccess.get_files_at(folder):
		var plain_name: String = file_name.trim_suffix(GameDataFile.PACKED_SUFFIX) if file_name.to_lower().ends_with(GameDataFile.PACKED_SUFFIX) else file_name
		if plain_name.get_extension().to_lower() == LIBRARY_EXTENSION:
			_tara_files_by_name[_library_file_key(plain_name.get_basename())] = folder.path_join(plain_name)


## The .tara file that holds [param library_name]: one candidate, or none. Computed once per load by
## _index_library_sources().
func _library_candidates(library_name: String) -> PackedStringArray:
	var candidates: PackedStringArray = PackedStringArray()
	var own: String = _tara_files_by_name.get(_library_file_key(library_name), "")
	if not own.is_empty():
		candidates.append(own)
	return candidates


## The first candidate of [param library_name] that opens, through the shared cache. The libraries
## stage has already opened (or failed) the best candidate; any other is opened inline here.
func _open_library(library_name: String) -> PropLibrary:
	var candidates: PackedStringArray = _library_candidate_paths.get(library_name.to_lower(), PackedStringArray())
	for path: String in candidates:
		if not _library_cache.has(path):
			_library_cache[path] = PropLibrary.open(path, report)
		var library: PropLibrary = _library_cache[path]
		if library != null:
			return library
	report.add_warning("Prop library '%s' not found in tara_library_folder; its props are skipped" % library_name)
	return null


static func _library_file_key(library_name: String) -> String:
	return library_name.replace(" ", "").replace("_", "").to_lower()


static func _normalize_path(path: String) -> String:
	return path.strip_edges().replace("\\", "/").trim_suffix("/")



# --- Node builders ------------------------------------------------------------------------------


func _build_prop(index: int) -> void:
	var prop: Dictionary = map_data.props[index]
	var library_name: String = prop.get("library", "")
	var library: PropLibrary = _libraries.get(library_name.to_lower(), null)
	if library == null:
		_skipped_props += 1
		return
	var prop_name: String = prop.get("name", "")
	var definition: Dictionary = library.find_definition(prop.get("group", ""), prop_name)
	if definition.is_empty():
		report.add_warning("Prop '%s' is not in library '%s'" % [prop_name, library_name])
		_skipped_props += 1
		return
	var is_sprite: bool = int(definition["kind"]) == PropLibrary.Kind.SPRITE
	var mesh: Mesh = null
	# The vegetation sprites the owner has modelled replacements for (scenes/battle/map/vegetation_models.gd).
	# Asked for before the sprite is built, and null for every other prop, so nothing else is affected.
	var model_mesh: Mesh = null
	if is_sprite:
		model_mesh = VegetationModels.replacement_mesh(library_name, definition, battle_theme,
			units_to_meters, flip_winding, report)
		# A Halloween bush's 3-D model wears its Halloween decorations (scenes/battle/map/halloween_bush_decor.gd); its
		# sprite, the legacy mesh below, is the one with its own jack-o'-lantern.
		if model_mesh != null and HalloweenBushDecor.handles(library_name):
			var position_value: Variant = prop.get("position", Vector3.ZERO)
			var tanki_position: Vector3 = position_value if position_value is Vector3 else Vector3.ZERO
			model_mesh = HalloweenBushDecor.decorate(model_mesh, library, tanki_position, units_to_meters, flip_winding, report)
		mesh = model_mesh if model_mesh != null else library.get_sprite_mesh(definition, units_to_meters, report)
	else:
		# The map's <texture-name> is a texture VARIANT, and PropLibrary applies it to EVERY material of
		# the file — right for a prop with one material, wrong for a hoarding. The Billboard's 3DS has
		# two: `Standard_2`, whose own texture IS this variant's file (shit_0.jpg), and `display`, the
		# advert plane, whose own texture (PLANE_B.JPG) the library does not ship. Overriding both with
		# the variant merges them into one surface wearing the atlas, which is how the advert plane came
		# to have all 512 px of the sheet smeared across it — and it leaves BillboardPoster no `display`
		# surface to put the owner's poster on. Asking for no override lets each material resolve on its
		# own; nothing is lost, because the variant names the very file `Standard_2` already asks for.
		var texture_variant: String = String(prop.get("texture", ""))
		if BillboardPoster.handles(library_name, prop_name):
			texture_variant = ""
		mesh = library.get_prop_mesh(definition, texture_variant, units_to_meters, flip_winding, report)
	if mesh == null:
		_skipped_props += 1
		return

	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = ("%s_%04d" % [prop_name, index]).validate_node_name()
	instance.mesh = mesh
	if model_mesh != null:
		var legacy: Mesh = library.get_sprite_mesh(definition, units_to_meters, report)
		instance.set_meta(&"legacy_bush_mesh", legacy)
		instance.set_meta(&"modern_bush_mesh", model_mesh)
		if GraphicsSettings.legacy_bushes_enabled(): instance.mesh = legacy
	instance.transform = TankiSpace.to_godot_transform(prop["position"], prop["rotation"], units_to_meters)
	instance.set_meta(&"tanki_prop", { "library": library_name, "group": prop.get("group", ""), "name": prop_name, "texture": prop.get("texture", "") })
	# The maps' hoardings show the owner's banner (scenes/battle/map/billboard_poster.gd, owner request of
	# 2026-09-26), summer and winter alike.
	# A surface override on this instance, so the shared mesh, its UVs and its collision are untouched
	# and every prop that is not a billboard is unaffected.
	if BillboardPoster.handles(library_name, prop_name):
		BillboardPoster.apply(instance)
	if model_mesh != null:
		# A modelled bush keeps the sprite's place and gains a shadow, which a camera-facing quad could
		# never cast convincingly. It gets NO collision, exactly as the sprite had none: a tank drives
		# through a bush.
		pass
	elif is_sprite:
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	elif _uses_prop_collision():
		var entries: Array = library.get_helper_collision(definition, units_to_meters, collision_plane_thickness, report)
		if entries.is_empty():
			entries = [{ "shape": library.get_trimesh_collision(mesh), "transform": Transform3D.IDENTITY }]
		var body: StaticBody3D = StaticBody3D.new()
		body.name = "Body"
		body.collision_layer = collision_layer
		body.collision_mask = 0
		for entry_index: int in entries.size():
			var entry: Dictionary = entries[entry_index]
			var shape_node: CollisionShape3D = CollisionShape3D.new()
			shape_node.name = "Shape_%02d" % entry_index
			shape_node.shape = entry["shape"]
			shape_node.transform = entry["transform"]
			body.add_child(shape_node)
		instance.add_child(body)
	_sub_group(_geometry_root, library_name).add_child(instance)


## One item of the collision stage (see _collision_stage_count): index 0 creates the map's one
## StaticBody3D under the map root; every index adds one CollisionShape3D to it — the planes first,
## then the boxes, then the one concave shape holding every triangle. Chunked so the async build can
## yield between shapes; the body and its children come out in the order the one-piece builder made.
func _build_collision(index: int) -> void:
	if index == 0 or _collision_body == null:
		_collision_body = StaticBody3D.new()
		_collision_body.name = "Collision"
		_collision_body.collision_layer = collision_layer
		_collision_body.collision_mask = 0
		map_root.add_child(_collision_body)
	var scale_factor: float = units_to_meters
	var plane_count: int = map_data.collision_planes.size()
	var box_count: int = map_data.collision_boxes.size()

	if index < plane_count:
		var plane: Dictionary = map_data.collision_planes[index]
		# A plane lies in its local XY (width along X, length along Y) facing +Z; the box is
		# extruded behind it so the surface stays exactly where the plane is.
		var size_units: Vector3 = Vector3(float(plane.get("width", 0.0)), float(plane.get("length", 0.0)), collision_plane_thickness)
		var node: CollisionShape3D = _box_shape_node("Plane_%04d" % index, size_units)
		var plane_transform: Transform3D = TankiSpace.to_godot_transform(plane["position"], plane["rotation"], scale_factor)
		node.transform = plane_transform.translated_local(Vector3(0.0, -0.5 * collision_plane_thickness * scale_factor, 0.0))
		_collision_body.add_child(node)
		return

	if index < plane_count + box_count:
		var box_index: int = index - plane_count
		var box: Dictionary = map_data.collision_boxes[box_index]
		var node: CollisionShape3D = _box_shape_node("Box_%04d" % box_index, box.get("size", Vector3.ZERO))
		node.transform = TankiSpace.to_godot_transform(box["position"], box["rotation"], scale_factor)
		_collision_body.add_child(node)
		return

	if not map_data.collision_triangles.is_empty():
		var faces: PackedVector3Array = PackedVector3Array()
		faces.resize(map_data.collision_triangles.size() * 3)
		var cursor: int = 0
		for triangle: Dictionary in map_data.collision_triangles:
			var triangle_transform: Transform3D = TankiSpace.to_godot_transform(triangle["position"], triangle["rotation"], scale_factor)
			for corner: String in ["v0", "v1", "v2"]:
				faces[cursor] = triangle_transform * (TankiSpace.to_godot_vector(triangle.get(corner, Vector3.ZERO)) * scale_factor)
				cursor += 1
		var concave: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
		concave.backface_collision = true
		concave.set_faces(faces)
		var node: CollisionShape3D = CollisionShape3D.new()
		node.name = "Triangles"
		node.shape = concave
		_collision_body.add_child(node)


func _build_spawn_point(index: int) -> void:
	var spawn: Dictionary = map_data.spawn_points[index]
	var mode: String = spawn.get("mode", "")
	var team: String = spawn.get("team", "")
	var marker: Marker3D = Marker3D.new()
	marker.name = "Spawn_%03d" % index
	marker.transform = TankiSpace.to_godot_transform(spawn["position"], spawn["rotation"], units_to_meters)
	marker.set_meta(&"mode", mode)
	marker.set_meta(&"team", team)
	marker.add_to_group(GROUP_SPAWN_POINTS, true)
	if create_debug_markers:
		marker.add_child(_debug_marker(_team_color(team), Vector3(0.6, 1.2, 0.6), true))
	var group_name: String = "ANY"
	if not mode.is_empty() and not team.is_empty():
		group_name = mode + "_" + team
	elif not team.is_empty():
		group_name = team
	elif not mode.is_empty():
		group_name = mode
	_sub_group(_spawn_root, group_name).add_child(marker)


func _build_flag(index: int) -> void:
	var team: String = String(map_data.flags.keys()[index])
	var marker: Marker3D = Marker3D.new()
	marker.name = "Flag_" + team.validate_node_name()
	marker.position = TankiSpace.to_godot_position(map_data.flags[team], units_to_meters)
	marker.set_meta(&"team", team)
	marker.add_to_group(GROUP_FLAGS, true)
	if create_debug_markers:
		marker.add_child(_debug_marker(_team_color(team), Vector3(0.3, 3.0, 0.3), false))
	_flag_root.add_child(marker)


func _build_control_point(index: int) -> void:
	var point: Dictionary = map_data.control_points[index]
	var marker: Marker3D = Marker3D.new()
	marker.name = ("Point_" + String(point.get("id", str(index)))).validate_node_name()
	marker.position = TankiSpace.to_godot_position(point["position"], units_to_meters)
	marker.set_meta(&"id", point.get("id", ""))
	marker.set_meta(&"distance", float(point.get("distance", 0.0)) * units_to_meters)
	marker.set_meta(&"free", point.get("free", false))
	marker.add_to_group(GROUP_CONTROL_POINTS, true)
	if create_debug_markers:
		marker.add_child(_debug_marker(DEBUG_NEUTRAL, Vector3(1.0, 2.0, 1.0), false))
	_point_root.add_child(marker)


func _build_bonus_region(index: int) -> void:
	var bonus: Dictionary = map_data.bonus_regions[index]
	var low: Vector3 = bonus.get("min", Vector3.ZERO)
	var high: Vector3 = bonus.get("max", Vector3.ZERO)
	var size_meters: Vector3 = TankiSpace.to_godot_size(high - low) * units_to_meters
	var region: Node3D = Node3D.new()
	region.name = "Bonus_%03d" % index
	region.transform = TankiSpace.to_godot_transform((low + high) * 0.5, bonus.get("rotation", Vector3.ZERO), units_to_meters)
	region.set_meta(&"name", bonus.get("name", ""))
	region.set_meta(&"types", bonus.get("types", PackedStringArray()))
	region.set_meta(&"modes", bonus.get("modes", PackedStringArray()))
	region.set_meta(&"parachute", bonus.get("parachute", false))
	region.set_meta(&"free", bonus.get("free", false))
	region.set_meta(&"size", size_meters)
	region.add_to_group(GROUP_BONUS_REGIONS, true)
	if create_debug_markers and size_meters.length_squared() > 0.0:
		var box: MeshInstance3D = MeshInstance3D.new()
		box.name = "Debug"
		var box_mesh: BoxMesh = BoxMesh.new()
		box_mesh.size = size_meters
		box_mesh.material = _debug_material(DEBUG_BONUS)
		box.mesh = box_mesh
		box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		region.add_child(box)
	_bonus_root.add_child(region)


# --- Helpers ------------------------------------------------------------------------------------


func _uses_map_collision() -> bool:
	match collision_mode:
		CollisionMode.MAP_PRIMITIVES:
			return map_data.has_collision_geometry()
		CollisionMode.AUTO:
			return map_data.has_collision_geometry()
		_:
			return false


func _uses_prop_collision() -> bool:
	return collision_mode == CollisionMode.PER_PROP or (collision_mode == CollisionMode.AUTO and not map_data.has_collision_geometry())


func _box_shape_node(node_name: String, size_units: Vector3) -> CollisionShape3D:
	var size_meters: Vector3 = TankiSpace.to_godot_size(size_units) * units_to_meters
	var key: String = str(size_meters.snapped(Vector3(0.0001, 0.0001, 0.0001)))
	if not _box_shapes.has(key):
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = size_meters
		_box_shapes[key] = shape
	var node: CollisionShape3D = CollisionShape3D.new()
	node.name = node_name
	node.shape = _box_shapes[key]
	return node


func _add_group(parent: Node, group_name: String) -> Node3D:
	var node: Node3D = Node3D.new()
	node.name = group_name
	parent.add_child(node)
	return node


func _sub_group(parent: Node3D, group_name: String) -> Node3D:
	var children: Dictionary = _sub_groups.get(parent, {})
	if not children.has(group_name):
		children[group_name] = _add_group(parent, group_name.validate_node_name())
		_sub_groups[parent] = children
	return children[group_name]


func _team_color(team: String) -> Color:
	match team:
		MapData.TEAM_RED:
			return DEBUG_RED
		MapData.TEAM_BLUE:
			return DEBUG_BLUE
		_:
			return DEBUG_NEUTRAL


func _debug_marker(color: Color, marker_size: Vector3, pointed: bool) -> MeshInstance3D:
	var key: String = "%s|%s|%s" % [color.to_html(), marker_size, pointed]
	if not _debug_meshes.has(key):
		var mesh: PrimitiveMesh = null
		if pointed:
			var cone: CylinderMesh = CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = marker_size.x * 0.5
			cone.height = marker_size.y
			mesh = cone
		else:
			var pillar: CylinderMesh = CylinderMesh.new()
			pillar.top_radius = marker_size.x * 0.5
			pillar.bottom_radius = marker_size.x * 0.5
			pillar.height = marker_size.y
			mesh = pillar
		mesh.material = _debug_material(color)
		_debug_meshes[key] = mesh
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = "Debug"
	instance.mesh = _debug_meshes[key]
	instance.position = Vector3(0.0, marker_size.y * 0.5, 0.0)
	if pointed:
		# Tip the cone towards the marker's forward axis (-Z) so spawn facing is visible.
		instance.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance


static func _debug_material(color: Color) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	if color.a < 1.0:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material


static func _set_owner_recursive(node: Node, scene_owner: Node) -> void:
	for child: Node in node.get_children():
		child.owner = scene_owner
		_set_owner_recursive(child, scene_owner)
