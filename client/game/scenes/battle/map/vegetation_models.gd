class_name VegetationModels
extends RefCounted
## The maps' vegetation, as real 3D props instead of painted billboards (owner request, 2026-09-18).
##
## WHAT THIS REPLACES. Every prop of the `Bush`, `Bush Winter` and `Plants` libraries is a `<sprite>`:
## a single camera-facing quad with a painted PNG on it. All **10 770** of them across 143 maps —
## `Bush 1`, `Bush 2` and `Tree 1` — now have a modelled replacement in the owner's reload-resources
## pack, each a folder holding `object.3ds`, its texture and an `images.xml`, and this hands MapLoader
## the right one so the sprite path is never reached for any of them.
##
## THE MODEL IS BUILT BY THE ORDINARY PROP PIPELINE. The folder is opened as a one-prop library
## (PropLibrary.open_model_folder over TaraArchive.from_directory), so the mesh comes out of the same
## `_build_mesh()` as every .3ds prop in the game: the same prop space and keyframer handling, the
## same smoothing groups, the same alpha-weighted mip chain for its cut-out leaves, the same material
## and texture caches. Nothing about how a bush is drawn is written twice, and the models keep the
## size and the origin they were authored with, in Tanki units, so `units_to_meters` converts them
## exactly like any other prop.
##
## POSITIONS ARE UNTOUCHED: no map data is read or written here, and MapLoader keeps the transform it
## already built from the map's own `<position>` and `<rotation>`.
##
## SIZE, HONESTLY. Each model is used at its AUTHORED size, never stretched to the sprite it replaces,
## because these are drop-in replacements for these exact props. Measured from the 3DS against the
## `Bush` library's own sprites (width × height above the origin, metres):
##
##     prop      model        verts   sprite was      model is      root below origin
##     Bush 1    bush1A_L0      506   4.22 × 3.40     4.52 × 3.57          0.22
##     Bush 2    bush2B_L0      390   3.30 × 2.42     4.65 × 2.17          0.82
##     Tree 1    Tree1B_L0      824   5.80 × 6.38     4.70 × 5.19          0.14
##
## The two bushes land close to their sprites; the tree is the one that is noticeably smaller, about a
## fifth shorter than the billboard was. That is the asset's own size and it is kept, but it is the
## number to revisit first if the maps look wrong.
##
## SEASONS. Each prop ships as three folders — `<model>`, `<model>_autumn`, `<model>_winter` — that
## share one mesh and differ only in the texture (the three `object.3ds` of a family are byte
## identical). Which one a battle gets is decided in two steps:
##   * the LIBRARY the map placed decides winter — `Bush Winter` is what winter maps place, and its
##     snow-laden texture belongs with their snow-covered ground;
##   * on every other map the BATTLE'S OWN THEME decides, so an autumn battle gets the autumn tree and
##     anything else gets the green one. That is the only reason MapLoader has a `season` at all.
##
## COLLISION IS UNCHANGED: a tank still drives through. The sprite had none, the model gets none —
## MapLoader's prop-collision branch is for solid props and this is not one. The model DOES cast a
## shadow, which a camera-facing quad could not do convincingly.
##
## WHAT IT COSTS, measured with tools/gfx_bench.gd on forest_summer — the heaviest vegetation map in
## the catalogue, 508 vegetation props — at 1920×1080 with every effect on. The A/B is the same build
## twice over, switched by pointing SETTING_MODEL_FOLDER at a folder that does not exist, and each
## configuration was run TWICE because the first single pair of readings suggested the models were
## *faster*, which two more runs showed to be noise:
##     sprites (the fallback)    4.08 / 4.10 ms    245.1 / 243.7 fps    325 draws
##     all three modelled        4.31 / 4.24 ms    231.8 / 235.8 fps    363 draws
## So +0.19 ms, shadows included, for all 10 770 billboards in the game becoming real geometry. The
## spread inside one configuration is under 0.07 ms and the gap between them is 0.2 ms, which is what
## says the gap is real. It stays this cheap because the models are small — 390 to 824 vertices — and
## because a cut-out leaf card costs much less than the large alpha-BLENDED quad it replaces, which is
## the one thing a sprite bush is genuinely expensive at.

## The vegetation libraries, lower-cased, whose props are replaced: the three plain ones, and the Halloween library whose
## "Bush" group (Bush 1, Bush 2) the Halloween 2016 maps place (owner request of 2026-10-14). Its other sprites (the
## TreeS1..4 trees, the ghost) are not named in [constant PROP_MODELS] and stay sprites. A Halloween bush is therefore a bush
## with two meshes like any other: the 3-D model, and its own sprite - the one with the jack-o'-lantern - for the Legacy
## bushes option only. HalloweenBushDecor puts the Halloween decorations on the 3-D one.
const LIBRARY_KEYS: PackedStringArray = ["bush", "bush winter", "plants", "halloween"]

## Prop name (lower-cased) → the model family's folder under the models root. A prop that is not in
## here keeps its sprite, which is what makes adding one a single line: drop the pack's folders in and
## name them here.
const PROP_MODELS: Dictionary = {
	"bush 1": "bush_1",
	"bush 2": "bush_2",
	"tree 1": "tree_1",
}

## [game] setting pointing at the reload-resources `models` folder (client/gamedata/reload_models). The default is
## empty: project.godot is the one source, exactly like the map, TARA and tank folders next to it there.
const SETTING_MODEL_FOLDER: String = "game/models/reload_folder"
const DEFAULT_MODEL_FOLDER: String = ""

## Season id → the suffix appended to a PROP_MODELS folder. SEASON_SUMMER is the pack's unsuffixed
## folder and is also the fallback for a battle whose theme names no season of its own (STORM, and
## anything added later).
const SEASON_SUMMER: String = "summer"
const SEASON_AUTUMN: String = "autumn"
const SEASON_WINTER: String = "winter"
const SEASON_SUFFIXES: Dictionary = {
	SEASON_SUMMER: "",
	SEASON_AUTUMN: "_autumn",
	SEASON_WINTER: "_winter",
}

## Battle theme (MapEnvironment.THEMES) → season, for a map that is not itself a winter map. Only
## AUTUMN and WINTER name one; SUMMER and STORM fall through to the green tree.
const THEME_SEASONS: Dictionary = {
	"AUTUMN": SEASON_AUTUMN,
	"WINTER": SEASON_WINTER,
}

## "<prop>|<season>" → the opened one-prop PropLibrary, or null when its folder could not be read.
## Nine at most, shared by every map in the process; each holds one small mesh and one 512×512
## texture, and only the combinations a battle actually places are ever opened. Released by
## clear_cache().
static var _libraries: Dictionary = {}
## Warning keys already pushed, so a missing folder is reported once per process and not once per
## instance — a single map places up to 508 of these.
static var _warned: Dictionary = {}


## Whether [param library_name] is one of the three vegetation libraries. Cheap enough to call for
## every prop of every map, which is what MapLoader does.
static func handles_library(library_name: String) -> bool:
	return LIBRARY_KEYS.has(library_name.strip_edges().to_lower())


## Whether [param prop_name] of [param library_name] is one of the props that have a model (Bush 1, Bush 2, Tree 1): the
## ones MapLoader builds from the XML for a glTF map whose descriptor says "vegetation": "xml".
static func has_model(library_name: String, prop_name: String) -> bool:
	return handles_library(library_name) and PROP_MODELS.has(prop_name.strip_edges().to_lower())


## The season a battle on [param library_name] with theme [param battle_theme] gets. A winter map's
## own library wins over the battle's theme: its ground is under snow whatever season was picked, and
## a green tree standing in it would be the odd thing out.
static func season_for(library_name: String, battle_theme: String) -> String:
	if library_name.strip_edges().to_lower().contains("winter"):
		return SEASON_WINTER
	return String(THEME_SEASONS.get(battle_theme.strip_edges().to_upper(), SEASON_SUMMER))


## The 3D mesh that replaces [param definition]'s sprite, or null when this is not the replaced prop
## or its model folder cannot be read — in which case MapLoader falls back to the sprite and the map
## still loads exactly as it did before any of this existed.
static func replacement_mesh(library_name: String, definition: Dictionary, battle_theme: String,
		units_to_meters: float, flip_winding: bool, report: MapLoadReport) -> Mesh:
	var target: Dictionary = replacement_target(library_name, definition, battle_theme, report)
	if target.is_empty():
		return null
	# PropLibrary caches the built mesh per (file, texture, scale, winding), so this is a dictionary
	# lookup after the first instance of each prop and season — and a lookup from the start when
	# MapLoader's staged build prepared the model, texture and mesh ahead (docs/MAP_LOADER.md "How a
	# map loads": the model libraries take part in the models / textures / meshes stages).
	return (target["library"] as PropLibrary).get_prop_mesh(target["definition"], PropLibrary.MODEL_FOLDER_TEXTURE,
		units_to_meters, flip_winding, report)


## The one-prop library and the definition that replace [param definition]'s sprite —
## `{ "library": PropLibrary, "definition": Dictionary }` — or {} when this is not a replaced prop or
## its folder cannot be read. What [method replacement_mesh] builds from; MapLoader asks for it after
## its libraries stage so the model's 3DS, texture and mesh go through its worker stages like any
## other library's (the texture variant is PropLibrary.MODEL_FOLDER_TEXTURE). Opens the folder on the
## calling thread when it is not cached — a directory listing and about 300 KB, main thread only.
static func replacement_target(library_name: String, definition: Dictionary, battle_theme: String,
		report: MapLoadReport) -> Dictionary:
	if not handles_library(library_name):
		return {}
	var prop_key: String = String(definition.get("name", "")).strip_edges().to_lower()
	if not PROP_MODELS.has(prop_key):
		return {}
	var library: PropLibrary = _library_for(prop_key, season_for(library_name, battle_theme), report)
	if library == null:
		return {}
	var model_definition: Dictionary = library.find_definition(PropLibrary.MODEL_FOLDER_GROUP, prop_key)
	if model_definition.is_empty():
		return {}
	return { "library": library, "definition": model_definition }


## Drops the opened model libraries with their meshes and textures.
## MapLoader.clear_asset_cache() calls it, next to PropLibrary's own caches.
static func clear_cache() -> void:
	_libraries.clear()


## PropLibrary.release_source() on every opened model library: the folder's bytes and the parsed
## `object.3ds` go, the mesh, material and texture stay (WP-D step 3). MapLoader calls it when a load
## finishes, together with the map's own libraries; a later map that needs a model this library has
## not built yet re-reads the folder (TaraArchive.ensure_loaded).
static func release_sources() -> void:
	for key: String in _libraries:
		var library: PropLibrary = _libraries[key] as PropLibrary
		if library != null:
			library.release_source()


## Source bytes (folder bytes + parsed models) the opened model libraries hold; 0 once released.
static func cached_source_bytes() -> int:
	var total: int = 0
	for key: String in _libraries:
		var library: PropLibrary = _libraries[key] as PropLibrary
		if library != null:
			total += library.source_bytes()
	return total


## Decoded texture bytes the opened model libraries have uploaded (PropLibrary.texture_bytes()).
static func cached_texture_bytes() -> int:
	var total: int = 0
	for key: String in _libraries:
		var library: PropLibrary = _libraries[key] as PropLibrary
		if library != null:
			total += library.texture_bytes()
	return total


static func _library_for(prop_key: String, season: String, report: MapLoadReport) -> PropLibrary:
	var cache_key: String = prop_key + "|" + season
	if _libraries.has(cache_key):
		return _libraries[cache_key] as PropLibrary
	var root: String = str(ProjectSettings.get_setting(SETTING_MODEL_FOLDER, DEFAULT_MODEL_FOLDER))
	var folder_name: String = String(PROP_MODELS[prop_key]) + String(SEASON_SUFFIXES.get(season, ""))
	var folder: String = root.path_join(folder_name)
	var library: PropLibrary = PropLibrary.open_model_folder(folder, prop_key, report)
	if library == null:
		_warn_once("VegetationModels: cannot read %s; '%s' keeps its sprite" % [folder, prop_key],
			"folder:" + folder)
	_libraries[cache_key] = library
	return library


static func _warn_once(message: String, key: String) -> void:
	if _warned.has(key):
		return
	_warned[key] = true
	push_warning(message)
