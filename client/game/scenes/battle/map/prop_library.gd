class_name PropLibrary
extends RefCounted
## One Alternativa prop library (library.tara): the prop definitions from its library.xml plus
## lazily built, cached Godot resources.
##
## Caches (all shared by every map and every prop instance that uses the library):
##   one ArrayMesh per (mesh file, texture variant)   — 121 identical land tiles share one mesh
##   one StandardMaterial3D per texture file
##   one ImageTexture per texture file (the decoded Image is dropped once it is uploaded)
##   one set of collision shapes per mesh file
## library.xml elements: <library name> <prop-group name> <prop name> with either
##   <mesh file="x.3ds"> [<texture name="variant" diffuse-map="x.jpg"/>…] </mesh>
##   <sprite file="x.png" origin-y="0.99" scale="2.5"/>
##
## TWO HALVES PER RESOURCE (plan 0.2.1 WP-D step 2; docs/MAP_LOADER.md "How a map loads"). Every
## expensive step is split the way TankParts splits a tank part: a PREPARE half that only reads the
## archive and the parsed definitions and computes bytes — [method parse_model], [method prepare_texture],
## [method prepare_mesh], [method prepare_helper_collision] — and may run on a WorkerThreadPool thread,
## and a FINISH half — [method store_model], [method finish_texture], [method finish_mesh],
## [method finish_helper_collision] — that creates the RenderingServer / PhysicsServer objects and
## writes the caches, main thread only. The prepare half writes nothing on this object: its result is
## one RefCounted (PreparedTexture / PreparedMesh / PreparedCollision) plus warnings into the
## MapLoadReport it was handed (a deferred one on a worker). The public getters (get_prop_mesh,
## get_sprite_mesh, get_helper_collision, …) run prepare + finish inline when the cache has nothing, so
## a caller that never heard of the split — map_check, map_preview, VegetationModels, BillboardPoster —
## gets exactly what it always got. MapLoader is the one caller that separates them, per stage.
##
## THE CPU COPIES GO AFTER THE UPLOAD (WP-D step 3). A texture is kept as its ImageTexture and its
## alpha kind, never as the decoded Image: nothing reads the pixels once the GPU has them
## (materials need the alpha kind, sprites the size). [method release_source] then drops the archive
## bytes (TaraArchive.release_data, reopened lazily by a later read) and the parsed 3DS models, which
## only exist to build meshes and collision that are cached by then. MapLoader calls it when a load
## finishes; [method source_bytes] / [method texture_bytes] are what the perf tools print.
##
## How a prop's 3DS file is read (verified against the collision the maps were exported with):
## - Vertices are stored in the modelling scene's space; every object also stores its frame (0x4160)
##   and, in the keyframer, a pivot and a parent link. Each object has its own prop space:
##       prop_vertex = W(parent chain) * translate(-own pivot) * inverse(own frame) * vertex
##   with W = identity at ONE root — the root of the first drawn object's chain, whose own track the
##   map's prop transform replaces. Every other root keeps its offset to that one, or two objects
##   that are both roots would each collapse onto their own frame origin. See _part_transform();
##   dropping the pivot stacks the two halves of every tunnel and leaves 1 390 prop instances on 119
##   maps 2.4-12.8 m away from their collision.
## - Objects named plane / box / tri followed by nothing, a separator or a digit (Plane02, Box41,
##   tri_12, tri02_4, tri_Detach) are collision helpers and occl* objects are occluders; neither is
##   rendered. A file whose objects are ALL helper-named (tunnels, containers) is real geometry, but
##   only its textured objects are drawn — the rest are that prop's collision boxes.
## - The helpers are the prop's own collision: boxes, one-sided planes and single triangles.

enum Kind { MESH, SPRITE }
enum ObjectRole { VISUAL, BOX, PLANE, TRIANGLE, OCCLUDER }

const LIBRARY_XML_FILE: String = "library.xml"
## The pictures' decoder, shared with every reader of game data (decoded by content: PNG, JPEG, WebP, BMP, DDS).
const GameDataImage: GDScript = preload("res://scenes/battle/map/game_data_image.gd")
## Group and texture-variant name the synthesised definition of open_model_folder() uses. They are
## internal: no map data ever names them, and a caller reaches the prop through find_definition() or
## get_definitions() rather than by spelling them out.
const MODEL_FOLDER_GROUP: String = "default"
const MODEL_FOLDER_TEXTURE: String = "default"
const ALPHA_SCISSOR_THRESHOLD: float = 0.5
## A texture's glow map is the texture's own name with this suffix (_glow_texture()), drawn at this emission energy.
const GLOW_SUFFIX: String = "_glow"
const GLOW_ENERGY: float = 2.5
const UNTEXTURED_COLOR: Color = Color(0.6, 0.6, 0.6)
## Smoothing groups of different 3DS objects must never merge, so each object gets its own range.
const SMOOTH_GROUPS_PER_PART: int = 32
## An object that carries NO smoothing groups at all (its file has no 0x4150 chunk: the Small Bridge pieces, walls and
## houses of the Halloween 2016 maps) is smoothed only across edges whose faces differ by less than this angle — 3ds
## Max's own Auto Smooth default — so a box stays a box and a cylinder stays round ([method _auto_smooth_groups]).
## Until 2026-10-14 every face of such an object went into one group, which averaged the deck of a bridge with its
## sides: the top of each piece leaned to its edges, and every 10 m piece of a deck lit differently under the
## Halloween map's low moon (owner report: bands across the bridge ramps, Halloween map only).
## Since the same day only a model folder (smooth_by_file_groups) reaches this: a library prop is flat unless it is one of
## [constant SMOOTHED_OBJECT_NAMES], which is what the original did and which makes those bridge pieces flat as well.
const AUTO_SMOOTH_ANGLE_DEGREES: float = 45.0
## Group ids of the angle-limited groups start here, per object, so they never meet [constant SMOOTH_GROUPS_PER_PART]'s.
const AUTO_SMOOTH_GROUP_STRIDE: int = 65536
## THE ORIGINAL'S NORMALS RULE FOR A LIBRARY PROP (client-main `alternativa.tanks.config.loaders.NormalsCalculator`, which
## `MapLoader.onLoadingComplete` runs over every placed mesh): the 3DS smoothing groups are CLEARED on every object except
## the ones whose object name is in this list — cliffs, rocks, land tiles, tubes, hangars, a few trees and roofs, the
## shapes that are round on purpose — and an object without groups is shaded face by face. These are its `propNames`,
## matched exactly (an AS3 Object key: case counts) against the 3DS object name. Everything else in a library — bridges,
## walls, houses, boxes — is flat, whatever its file's 0x4150 chunk says.
##
## Why it matters (owner screenshot of 2026-10-14, STORM: the ramp decks black): Industrial Bridge/Bridge 1 puts all
## twelve faces in smoothing group 1 AND models each of its six surfaces twice, back to back (one copy per texture
## variant). Averaging those over their welded corners summed every deck corner to a zero normal, which the renderer
## reads as (0, 0, -1): the whole ramp lit like a wall, whatever its slope or its place on the map. Flat is what the
## original drew. See [member smooth_by_file_groups] for the one place the file still decides.
const SMOOTHED_OBJECT_NAMES: PackedStringArray = [
	"hang_1", "hang_2", "hang_3", "SmHouse008", "wall_broke_1", "wall_broke_2", "Bk_roof1", "Bk_roof2", "Tree01", "Tree02",
	"tube_1", "tube_2", "tube_3", "tube_cor", "cliff_3", "cliff_1", "cliff_2", "cliff_4", "cliff_inco", "cliff_cor",
	"cliff_r2", "cliff_ri", "Big_Rock04", "Big_Rock", "Change01", "Change02", "Corn1", "Corn2", "Corn3", "Corn4", "Corn_B",
	"crater", "Land02", "Land03", "Land04", "Land05", "Land06", "Land07", "Land08", "Land09", "Land22", "Land33", "Line",
	"Med_Rock", "rise_g1", "rise_g2", "rise_g3", "rise_g4", "rise_g5", "rise_g6", "Rise_gr1", "Rise_gr2", "rise_r1",
	"sm_rock1", "sm_rock2", "up_Brock", "Up_Rock", "Up_Rock1", "Up_Rock2", "Up_Rock14"]
## A 3DS object whose name starts with this keeps its file's smoothing groups too: the project's own libraries (the
## Tbilisi map's lamp globes, column and statue) mark their round parts this way. No object of the original data has it.
const SMOOTHED_OBJECT_PREFIX: String = "smooth_"
## ATLASES THAT HOLD THEIR SHEET TWICE, THE RIGHT HALF A DARKER COPY. brid_1.png (Industrial Bridge / Bridge 1, its Winter
## twin and h25Death) is a 512 px sheet whose left half is the lit steel and whose right half is the same layout at
## 0.35-0.55 x the brightness: the artist modelled each surface of the ramp twice, back to back, the outside on the lit half
## and the INSIDE (the faces you look at across the cage from above, the underside, the end wall) on the dark half, as a
## baked shade. Here the sun and its shadow cascades darken the same faces again, and the far truss of every ramp came
## out black — the owner's screenshot of 2026-10-15 circles exactly those panels (the near ones, outside faces on the lit
## half, were fine). A face whose texture coordinates sit wholly in the right half is therefore sampled from the left half
## instead: the lattice and the deck rails keep their rust and the engine's own shading does the darkening. This departs
## from the file on purpose, at the owner's request. Matched on the resolved image file, which only these three libraries
## ship under that name (Fogtown / Passage have another brid_1.3ds with a .jpg). Not general: bridge sheets such as
## brid_7.jpg carry the same two-tone idea top and bottom and are left as the file has them.
const SHADE_TWIN_ATLASES: PackedStringArray = ["brid_1.png"]
## SIDE VARIANTS THE MAP DATA NAMES AND NO LIBRARY SHIPS. 30 map files place "Bridge 1 left" / "Bridge 1 right" /
## "Bridge 1 both" (Industrial Bridge and its Winter twin), 73 pieces in the summer files, next to 74 plain "Bridge 1" — and the
## libraries only have "Bridge 1". The map's own collision geometry is in its XML whatever the props are, so those ramps
## were solid and invisible: a tank drove up a slope that was not drawn (owner screenshot of 2026-10-15). The original
## client skipped such a prop silently (MapLoader.getPropObject returns null). These suffixes resolve to the prop
## without them. Which truss side each variant dropped is not in any file we have, so every variant is the complete
## ramp: in the map data's pairs of side-by-side ramps exactly one piece of each pair carries the wall between them, and
## two complete pieces put their walls back to back on the same plane, which reads as one.
const SIDE_VARIANT_SUFFIXES: PackedStringArray = [" left", " right", " both"]
## Texture coordinates at or above this u (minus [constant SHADE_TWIN_TOLERANCE]) belong to the dark copy.
const SHADE_TWIN_SPLIT: float = 0.5
const SHADE_TWIN_TOLERANCE: float = 0.01
const HELPER_PREFIXES: Dictionary = { "plane": ObjectRole.PLANE, "box": ObjectRole.BOX, "tri": ObjectRole.TRIANGLE }
## Characters that may separate a helper prefix from its suffix (tri_Detach, box-2, "plane 3").
const HELPER_SEPARATORS: Array = ["_", "-", " "]
const OCCLUDER_PREFIX: String = "occl"
## Extent (Tanki units) below which a helper's axis counts as flat.
const FLAT_EPSILON: float = 0.01
## A 0x4160 frame whose basis determinant is smaller than this cannot be inverted.
const DEGENERATE_FRAME_EPSILON: float = 1e-8
## Below these a keyframer rotation key is treated as no rotation.
const MIN_ROTATION_AXIS: float = 1e-6
const MIN_ROTATION_ANGLE: float = 1e-9
## Guard against a malformed keyframer whose parent links form a cycle.
const PARENT_CHAIN_LIMIT: int = 32
## Collision spec kinds a PreparedCollision carries (see [method prepare_helper_collision]).
const COLLISION_BOX: String = "box"
const COLLISION_CONCAVE: String = "concave"

## Gamma-space albedo (texture audit RC6). OFF, and the lighting calibration decided it stays off —
## it is kept only so the experiment can be repeated. Do not turn it on without redoing that whole
## measurement.
##
## With it on, every decoded albedo image is re-encoded through a linear-to-sRGB LUT, so the
## renderer's own sRGB decode hands the shader the stored byte as the linear albedo. The idea was to
## imitate Alternativa, which multiplied the stored 8-bit texel by the light value. It does not:
## Godot still encodes the frame to sRGB at the end, so the surface renders t^(1/2.2) × E^(1/2.2)
## instead of the reference's t × L — every texture's own contrast is flattened. Decoding the albedo
## from sRGB (this flag off) is what reproduces t × L, with L = E^(1/2.2).
##
## Measured over nine dark, mid and bright materials against four of the maps' own reference
## screenshots (deck9 627697/1, polygon 891846/2, combe 664481/1, silence 335175/1): off, seven of
## the nine land inside the band the reference's own fog allows and the ideal exposure correction is
## 1.00–1.05; on, only one does — mid-tone surfaces come out 65 % over the reference (polygon
## cobbles 177 against 106, silence road 175 against 106) while the darkest ones are already over
## too, and no exposure fixes both (the required scale is [0.75, 0.60], i.e. empty). Dimmed to the
## best compromise (tonemap_exposure 0.43) it reaches five of nine, still below the plain path.
## See the CALIBRATION note in scenes/battle/map/map_environment.gd.
##
## To turn it on:  PropLibrary.gamma_space_albedo = true  before the first map load — or set it and
## then call MapLoader.clear_asset_cache(), because the encoding is baked into the uploaded texture.
static var gamma_space_albedo: bool = false


## The prepare half of one texture: decoded, masked, alpha-scanned and mipped, not yet uploaded.
class PreparedTexture extends RefCounted:
	## Cache key: the file that was found (lower case), or the requested name when nothing resolves.
	var key: String = ""
	var requested_file: String = ""
	## "" when the library has no such file.
	var resolved_file: String = ""
	## Decoded image with its mip chain; null when missing or undecodable.
	var image: Image = null
	var alpha_kind: int = Image.ALPHA_NONE
	## Bytes of the decoded image (its data size), remembered after the image itself is dropped.
	var byte_count: int = 0


## The prepare half of one mesh: its committed surface arrays and what material each needs.
class PreparedMesh extends RefCounted:
	var cache_key: String = ""
	var resource_name: String = ""
	## One entry per surface: { "arrays": Array, "texture_file": String, "color": Color, "name": String }
	## in the order the surfaces are added. Empty = the prop cannot be built (finish caches null).
	var surfaces: Array[Dictionary] = []


## The prepare half of a prop's helper collision: shape specs in Godot prop space, no Shape3D yet.
class PreparedCollision extends RefCounted:
	var cache_key: String = ""
	## { "kind": COLLISION_BOX, "size": Vector3, "transform": Transform3D } or
	## { "kind": COLLISION_CONCAVE, "faces": PackedVector3Array }.
	var specs: Array[Dictionary] = []


## Name declared in library.xml.
var library_name: String = ""
var source_path: String = ""
## False for a library of the original's data (every .tara): its objects are flat except [constant SMOOTHED_OBJECT_NAMES].
## True for a model folder (open_model_folder: the owner's reload-resources models, which the original never loaded and
## whose names no list knows): the file decides — its smoothing groups, or the angle-limited groups when it has none.
var smooth_by_file_groups: bool = false

var _archive: TaraArchive = null
## "group/prop" (lower case) -> definition Dictionary.
var _definitions: Dictionary = {}
## "prop" (lower case) -> first definition with that name, for props whose group is unknown.
var _definitions_by_prop: Dictionary = {}
## Mesh file (lower case) -> Model3DS, or null when the file failed to parse. Cleared by release_source().
var _models: Dictionary = {}
## Texture key (see PreparedTexture.key) -> ImageTexture, or null when missing/undecodable.
var _textures: Dictionary = {}
## Texture key -> Image.AlphaMode of the decoded image (detect_alpha() is not free).
var _image_alpha: Dictionary = {}
## Texture key -> bytes the decoded image had, for texture_bytes().
var _texture_bytes: Dictionary = {}
## Material cache key -> Material.
var _materials: Dictionary = {}
## Mesh cache key -> Mesh, or null when the prop cannot be built.
var _meshes: Dictionary = {}
## Collision cache key -> Array of { shape, transform }.
var _collision_sets: Dictionary = {}
## Mesh instance id -> trimesh Shape3D.
var _trimesh_shapes: Dictionary = {}


## Reads the archive and its library.xml. Pure — it writes nothing shared — so MapLoader runs it on a
## worker thread; the report it is handed must then be a deferred one (MapLoadReport.deferred()).
static func open(tara_path: String, report: MapLoadReport) -> PropLibrary:
	var archive: TaraArchive = TaraArchive.open(tara_path, report)
	if archive == null:
		return null
	var xml_bytes: PackedByteArray = archive.get_file_bytes(LIBRARY_XML_FILE)
	if xml_bytes.is_empty():
		report.add_warning("%s has no %s" % [tara_path, LIBRARY_XML_FILE])
		return null
	var library: PropLibrary = PropLibrary.new()
	library.source_path = tara_path
	library._archive = archive
	if not library._parse_library_xml(xml_bytes, report):
		return null
	return library


## One unpacked model folder as a single-prop library: `object.3ds` plus its texture, the shape the
## owner's reload-resources packs ship (models/<prop>/{object.3ds, <texture>.png, images.xml}). Null
## when the folder cannot be read or holds no `.3ds`.
##
## Everything downstream is the ordinary prop path — get_prop_mesh(), prop space, the keyframer, the
## material and mip caches — because the folder is presented as a TaraArchive
## (TaraArchive.from_directory). The only thing synthesised is the definition a library.xml would
## normally carry, and the one thing that cannot be taken from the files is the prop's NAME, so the
## caller passes it.
##
## THE TEXTURE IS DECLARED AS A VARIANT, not left to the 3DS. These models name a map the folder does
## not ship — tree_1's material points at `BUSHB.PNG` while the file beside it is `bush.png`, which is
## what the pack's own images.xml is for — so the first image in the folder is registered as the
## prop's texture variant and callers ask for it by name. prepare_mesh() then uses it for every face
## group and never consults the 3DS's own map name.
static func open_model_folder(folder_path: String, prop_name: String, report: MapLoadReport) -> PropLibrary:
	var archive: TaraArchive = TaraArchive.from_directory(folder_path, report)
	if archive == null:
		return null
	var mesh_file: String = ""
	var texture_file: String = ""
	for file_name: String in archive.get_file_names():
		var extension: String = file_name.get_extension().to_lower()
		if mesh_file.is_empty() and extension == "3ds":
			mesh_file = file_name
		elif texture_file.is_empty() and extension in ["png", "jpg", "jpeg", "tga"]:
			texture_file = file_name
	if mesh_file.is_empty():
		report.add_warning("Model folder %s has no .3ds" % folder_path)
		return null

	var library: PropLibrary = PropLibrary.new()
	library.source_path = folder_path
	library.library_name = folder_path.trim_suffix("/").get_file()
	library.smooth_by_file_groups = true
	library._archive = archive
	var definition: Dictionary = {
		"name": prop_name,
		"group": MODEL_FOLDER_GROUP,
		"kind": Kind.MESH,
		"file": mesh_file,
		"textures": {},
		"texture_order": PackedStringArray(),
		"origin_y": 0.5,
		"scale": 1.0,
	}
	if not texture_file.is_empty():
		definition["textures"] = { MODEL_FOLDER_TEXTURE: texture_file }
		definition["texture_order"] = PackedStringArray([MODEL_FOLDER_TEXTURE])
	library._register_definition(definition)
	return library


## Role of a 3DS object, decided by its name: a collision helper when the name starts with
## plane / box / tri and the next character is missing, a separator or a digit. The suffix itself is
## free-form — tri02_4, tri01_2 and tri_Detach are single collision triangles of Bridge 4 / BA6 /
## Elka, while Trigger or Boxing stay geometry.
static func object_role(object_name: String) -> ObjectRole:
	var lowered: String = object_name.to_lower()
	if lowered.begins_with(OCCLUDER_PREFIX):
		return ObjectRole.OCCLUDER
	for prefix: String in HELPER_PREFIXES:
		if lowered.begins_with(prefix):
			var tail: String = lowered.substr(prefix.length())
			if tail.is_empty() or HELPER_SEPARATORS.has(tail[0]) or tail[0].is_valid_int():
				return HELPER_PREFIXES[prefix]
	return ObjectRole.VISUAL


## Definition Dictionary { name, group, kind, file, textures {variant→file}, texture_order, origin_y,
## scale }, or {} when the library has no such prop. Group match first, then any group. A name the library does not
## have but that is one of its props plus a side suffix ([constant SIDE_VARIANT_SUFFIXES]) is that prop.
func find_definition(group_name: String, prop_name: String) -> Dictionary:
	var key: String = (group_name + "/" + prop_name).to_lower()
	if _definitions.has(key):
		return _definitions[key]
	var by_name: Dictionary = _definitions_by_prop.get(prop_name.to_lower(), {})
	if not by_name.is_empty():
		return by_name
	return _find_side_variant_base(group_name, prop_name)


## The prop [param prop_name] is a side variant of ("Bridge 1 right" -> "Bridge 1"), {} when it is none or the base is
## missing too. Only reached after the exact name failed, so a library that does ship such a name always wins.
func _find_side_variant_base(group_name: String, prop_name: String) -> Dictionary:
	var lowered: String = prop_name.to_lower()
	for suffix: String in SIDE_VARIANT_SUFFIXES:
		if lowered.length() <= suffix.length() or not lowered.ends_with(suffix):
			continue
		var base: String = prop_name.substr(0, prop_name.length() - suffix.length())
		var base_key: String = (group_name + "/" + base).to_lower()
		if _definitions.has(base_key):
			return _definitions[base_key]
		return _definitions_by_prop.get(base.to_lower(), {})
	return {}


func get_definition_count() -> int:
	return _definitions.size()


func get_definitions() -> Array:
	return _definitions.values()


## Parsed 3DS model of a mesh prop (cached), or null.
func get_model(definition: Dictionary, report: MapLoadReport) -> Model3DS:
	return _get_model(definition.get("file", ""), report)


## Mesh for a MESH prop with the given texture variant ("" = the texture the 3DS file names).
func get_prop_mesh(definition: Dictionary, texture_name: String, units_to_meters: float, flip_winding: bool, report: MapLoadReport) -> Mesh:
	var mesh_file: String = definition.get("file", "")
	var texture_file: String = resolve_texture_file(definition, texture_name, report)
	var cache_key: String = _mesh_cache_key(mesh_file, texture_file, units_to_meters, flip_winding)
	if _meshes.has(cache_key):
		return _meshes[cache_key]
	var model: Model3DS = _get_model(mesh_file, report)
	return finish_mesh(prepare_mesh(definition, model, texture_file, units_to_meters, flip_winding, report), report)


## Upright billboard quad for a SPRITE prop, pivoted at (0.5, origin_y) of the image.
func get_sprite_mesh(definition: Dictionary, units_to_meters: float, report: MapLoadReport) -> Mesh:
	var file_name: String = definition.get("file", "")
	var scale_factor: float = float(definition.get("scale", 1.0))
	var origin_y: float = float(definition.get("origin_y", 0.5))
	var cache_key: String = "sprite|%s|%s|%s|%s" % [file_name.to_lower(), scale_factor, origin_y, units_to_meters]
	if _meshes.has(cache_key):
		return _meshes[cache_key]
	var mesh: Mesh = null
	var texture: ImageTexture = _get_texture(file_name, report)
	if texture != null:
		# Sprite size in Tanki units is the image size in pixels times the prop scale.
		var size_meters: Vector2 = Vector2(texture.get_width(), texture.get_height()) * scale_factor * units_to_meters
		var quad: QuadMesh = QuadMesh.new()
		quad.size = size_meters
		quad.center_offset = Vector3(0.0, size_meters.y * (origin_y - 0.5), 0.0)
		mesh = quad
		var material: StandardMaterial3D = _get_material(file_name, UNTEXTURED_COLOR, report) as StandardMaterial3D
		if material != null:
			var sprite_material: StandardMaterial3D = material.duplicate() as StandardMaterial3D
			sprite_material.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
			sprite_material.billboard_keep_scale = true
			sprite_material.cull_mode = BaseMaterial3D.CULL_DISABLED
			mesh = _upright_normal_mesh(quad, sprite_material)
	_meshes[cache_key] = mesh
	return mesh


## The same quad with every normal pointing up.
##
## The reference engine gives a whole Sprite3D ONE light value (Sprite3D.calculateLight; there is no
## per-pixel facing term). A billboarded QuadMesh instead carries a normal that is rotated towards
## the camera, so N·L collapses whenever the camera looks towards the sun and foliage turns into a
## dark smudge from the high survey cameras. An upward normal restores view-independent shading
## while BILLBOARD_FIXED_Y keeps the quad facing the camera.
static func _upright_normal_mesh(quad: QuadMesh, material: Material) -> ArrayMesh:
	var arrays: Array = quad.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	# A tangent frame built for the old normals would no longer match; sprites do not use one.
	arrays[Mesh.ARRAY_TANGENT] = null
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh


## The prop's own collision, built from its helper objects, in Godot prop space:
## [{ "shape": Shape3D, "transform": Transform3D }]. Empty when the file has no helpers.
##
## Helper-only files (tunnels, containers) also build their collision here: their drawn object is
## helper-named too, so requiring a visual object would leave them with no per-prop collision at all.
func get_helper_collision(definition: Dictionary, units_to_meters: float, plane_thickness: float, report: MapLoadReport) -> Array:
	var mesh_file: String = definition.get("file", "")
	var cache_key: String = _collision_cache_key(mesh_file, units_to_meters, plane_thickness)
	if _collision_sets.has(cache_key):
		return _collision_sets[cache_key]
	var model: Model3DS = _get_model(mesh_file, report)
	return finish_helper_collision(prepare_helper_collision(definition, model, units_to_meters, plane_thickness))


## Trimesh collision shape of a mesh built by this library (cached per mesh); the fallback for props
## without helper objects.
func get_trimesh_collision(mesh: Mesh) -> Shape3D:
	var key: int = mesh.get_instance_id()
	if not _trimesh_shapes.has(key):
		_trimesh_shapes[key] = mesh.create_trimesh_shape()
	return _trimesh_shapes[key]


# --- The loader's staged interface (docs/MAP_LOADER.md "How a map loads") ------------------------
#
# Prepare halves are pure: they read _archive (its index and bytes), _definitions and the Model3DS they
# are handed, and write only into their result and the report they were given. Finish halves write the
# caches and create engine objects. A has_*() answers whether the finish half already ran.


## Texture file for a prop instance: the named variant, else "" (use the 3DS material's own map).
## An unknown variant falls back to the first variant so the prop is never untextured.
func resolve_texture_file(definition: Dictionary, texture_name: String, report: MapLoadReport) -> String:
	var textures: Dictionary = definition.get("textures", {})
	var order: PackedStringArray = definition.get("texture_order", PackedStringArray())
	if texture_name.is_empty():
		return ""
	var key: String = texture_name.to_lower()
	if textures.has(key):
		return textures[key]
	if not order.is_empty():
		report.add_warning("%s: prop '%s' has no texture '%s'; using '%s'" % [library_name, definition.get("name", ""), texture_name, order[0]])
		return textures[order[0]]
	return ""


## Whether [method store_model] (or a getter) already cached the model of [param mesh_file] — null included.
func has_model(mesh_file: String) -> bool:
	return _models.has(mesh_file.to_lower())


## PREPARE: the parsed 3DS of [param mesh_file], or null (after a warning) when it is missing or not a
## model. Pure: nothing is cached — that is [method store_model].
func parse_model(mesh_file: String, report: MapLoadReport) -> Model3DS:
	var bytes: PackedByteArray = _archive.get_file_bytes(mesh_file)
	if bytes.is_empty():
		report.add_warning("%s: mesh file '%s' is missing from %s" % [library_name, mesh_file, source_path.get_file()])
		return null
	return Model3DS.parse(bytes, "%s/%s" % [library_name, mesh_file], report)


## FINISH: caches [param model] (null allowed) for [param mesh_file]. The first stored model wins.
func store_model(mesh_file: String, model: Model3DS) -> void:
	var key: String = mesh_file.to_lower()
	if not _models.has(key):
		_models[key] = model


## The cached model of [param mesh_file], or null when none is stored (or it failed to parse).
func stored_model(mesh_file: String) -> Model3DS:
	return _models.get(mesh_file.to_lower(), null)


## Whether the texture [param file_name] names is already uploaded (or known missing).
func has_texture(file_name: String) -> bool:
	return _textures.has(_texture_key_for(file_name))


## The cache key [param file_name] decodes under: the file the archive really holds (lower case), or
## the requested name when nothing resolves — two spellings of one image share it (the loader dedupes
## its textures stage by it).
func texture_key(file_name: String) -> String:
	return _texture_key_for(file_name)


## PREPARE: the decoded image of [param file_name] with its alpha kind and mip chain, ready to upload;
## the result's image is null (after a warning) when no usable file exists.
##
## When the named file is missing, the same base name is tried as .png, .jpg and .jpeg (libraries
## often reference their source .png/.psd while shipping a .jpg). A <base>.gif next to the chosen
## file is a greyscale opacity mask and becomes the image's alpha channel. Textures that have alpha
## get an alpha-weighted mip chain (see _alpha_weighted_mips), the rest the plain box filter.
##
## The key is the file that was found, not the name that was asked for, so a library that names a
## source file it does not ship (Cosmic brid_2.tif) decodes, scans and mips its image once instead of
## once per spelling.
func prepare_texture(file_name: String, report: MapLoadReport) -> PreparedTexture:
	var prepared: PreparedTexture = PreparedTexture.new()
	prepared.requested_file = file_name
	prepared.resolved_file = _resolve_image_file(file_name)
	prepared.key = _texture_key_for(file_name)
	if prepared.resolved_file.is_empty():
		report.add_warning("%s: texture '%s' is missing from %s" % [library_name, file_name, source_path.get_file()])
		return prepared
	var image: Image = _decode_image(_archive.get_file_bytes(prepared.resolved_file))
	if image == null:
		report.add_warning("%s: texture '%s' could not be decoded" % [library_name, prepared.resolved_file])
		return prepared
	var mask_file: String = prepared.resolved_file.get_basename() + ".gif"
	if _archive.has_file(mask_file):
		var mask: Image = GifDecoder.decode_luminance(_archive.get_file_bytes(mask_file))
		if mask == null:
			report.add_warning("%s: opacity mask '%s' could not be decoded" % [library_name, mask_file])
		else:
			image = _apply_opacity_mask(image, mask)
	var alpha_kind: int = image.detect_alpha()
	if gamma_space_albedo:
		image = _encode_gamma_albedo(image)
	if alpha_kind == Image.ALPHA_NONE:
		image.generate_mipmaps()
	else:
		image = _alpha_weighted_mips(image)
	prepared.image = image
	prepared.alpha_kind = alpha_kind
	prepared.byte_count = image.get_data_size()
	return prepared


## FINISH: uploads [param prepared] and caches the ImageTexture (null when the image is null) and the
## alpha kind under its key. The decoded Image is not kept. Returns the cached texture.
func finish_texture(prepared: PreparedTexture) -> ImageTexture:
	if _textures.has(prepared.key):
		return _textures[prepared.key]
	var texture: ImageTexture = null
	if prepared.image != null:
		texture = ImageTexture.create_from_image(prepared.image)
		_image_alpha[prepared.key] = prepared.alpha_kind
		_texture_bytes[prepared.key] = prepared.byte_count
	_textures[prepared.key] = texture
	return texture


## The texture files the mesh of [param definition] with [param texture_file] (a resolved variant, or
## "") will ask its materials for and that this library can resolve — what the loader decodes ahead of
## [method prepare_mesh]. It follows prepare_mesh's own rule: with a variant, that file (and the first
## variant, the fallback when the override does not resolve); without one, every texture the model's
## rendered objects name, then the first variant. Needs the model stored ([method store_model]).
func texture_files_for_mesh(definition: Dictionary, texture_file: String) -> PackedStringArray:
	var files: PackedStringArray = PackedStringArray()
	var first_variant_file: String = _first_variant_file(definition)
	if not texture_file.is_empty():
		_append_resolvable(files, texture_file)
		_append_resolvable(files, first_variant_file)
		return files
	var model: Model3DS = stored_model(String(definition.get("file", "")))
	if model == null:
		return files
	for part: Model3DS.Part in _rendered_parts(model):
		for material_name: String in part.face_materials:
			var info: Model3DS.MaterialInfo = model.materials.get(material_name, null)
			if info != null:
				_append_resolvable(files, info.texture_file)
	_append_resolvable(files, first_variant_file)
	return files


## Whether the mesh of [param definition] with the resolved [param texture_file] is cached (null included).
func has_prop_mesh(definition: Dictionary, texture_file: String, units_to_meters: float, flip_winding: bool) -> bool:
	return _meshes.has(_mesh_cache_key(String(definition.get("file", "")), texture_file, units_to_meters, flip_winding))


## PREPARE: the surfaces of a mesh prop as committed arrays — the whole 3DS-to-mesh conversion (prop
## space, winding, smoothing groups, texture resolution per face group) short of the ArrayMesh and its
## materials, which [method finish_mesh] adds. [param model] is the prop's parsed file (null = the
## result has no surfaces). [param override_texture] is the resolved variant file, or "".
func prepare_mesh(definition: Dictionary, model: Model3DS, override_texture: String, units_to_meters: float, flip_winding: bool, report: MapLoadReport) -> PreparedMesh:
	var prepared: PreparedMesh = PreparedMesh.new()
	prepared.cache_key = _mesh_cache_key(String(definition.get("file", "")), override_texture, units_to_meters, flip_winding)
	prepared.resource_name = "%s/%s" % [library_name, definition.get("name", "")]
	if model == null:
		return prepared
	var first_variant_file: String = _first_variant_file(definition)

	# One SurfaceTool per distinct texture, shared across the file's objects.
	var tools: Dictionary = {}
	## tool_key -> the 3DS material name that opened it, used as the committed surface's name.
	var tool_materials: Dictionary = {}
	## tool_key -> { texture_file, color } the surface's material is built from (finish_mesh).
	var tool_inputs: Dictionary = {}
	var skipped_faces: int = 0
	var rendered: Array[Model3DS.Part] = _rendered_parts(model)
	# Faces with no material of their own are collision geometry modelled inside a drawn object:
	# giving them the prop's texture variant smears the whole atlas over them and giving them the
	# grey fallback paints flat panels over the real surface, so they are skipped. A file that has no
	# material anywhere would lose all its faces that way, so there they are kept.
	var skip_materialless: bool = false
	for part: Model3DS.Part in rendered:
		if _has_material_group(model, part):
			skip_materialless = true
			break
	# THE SAME REASONING, for a material that names a texture the library does not ship. Falling back to
	# the prop's first texture variant is right when the model is simply spelling that one image
	# differently (Bush's 3DS asks for BUSHB.PNG and the library ships bush.png) — but only then. When
	# some of the file's materials DO resolve and one does not, the odd one out is a genuinely different
	# map the library never had, and handing it the prop's atlas stretches all 512 px of it over
	# whatever it covers. That is what the maps' hoardings looked like: Promotion/bilboard.3ds has
	# `Standard_2` -> SHIT_0.JPG, which resolves and draws the frame from a few border strips, and
	# `display` -> PLANE_B.JPG, which is not in the archive and was being given the whole atlas across
	# its 7.65 x 3.65 m advert plane. Left untextured it takes its material's diffuse colour, which is
	# what the original does with a map it has not been handed — and BillboardPoster then puts the
	# owner's poster on exactly that surface.
	var any_material_resolves: bool = false
	if override_texture.is_empty():
		for part: Model3DS.Part in rendered:
			for material_name: String in part.face_materials:
				var candidate: Model3DS.MaterialInfo = model.materials.get(material_name, null)
				if candidate != null and not candidate.texture_file.is_empty() \
						and not _resolve_image_file(candidate.texture_file).is_empty():
					any_material_resolves = true
					break
			if any_material_resolves:
				break
	# The object whose space the prop's is (see _part_transform), resolved once for the whole file.
	var reference_part: Model3DS.Part = rendered[0] if not rendered.is_empty() else null
	var reference_root: Model3DS.KeyframeNode = _reference_root(model, reference_part)

	for part_index: int in rendered.size():
		var part: Model3DS.Part = rendered[part_index]
		var part_transform: Transform3D = _part_transform(model, part, reference_part, reference_root)
		# 3DS faces are counter-clockwise seen from the front; Godot's front faces are clockwise, so
		# the native order is reversed. A mirroring frame flips it once more — decided per object,
		# because each object has its own frame. flip_winding flips it on request.
		var reverse: bool = not flip_winding
		if part_transform.basis.determinant() < 0.0:
			reverse = not reverse
		var corner_order: PackedInt32Array = PackedInt32Array([0, 2, 1]) if reverse else PackedInt32Array([0, 1, 2])
		# Which faces share normals. A library prop follows the original (SMOOTHED_OBJECT_NAMES): the file's smoothing
		# groups for the listed objects, flat face normals for the rest. A model folder follows its file: its groups, and
		# with no smoothing data the faces are smoothed across their gentle edges only.
		var flat_shaded: bool = false
		var auto_groups: PackedInt32Array = PackedInt32Array()
		if smooth_by_file_groups:
			if part.smoothing.is_empty():
				auto_groups = _auto_smooth_groups(part, part_index)
		else:
			flat_shaded = part.smoothing.is_empty() or not (SMOOTHED_OBJECT_NAMES.has(part.object_name)
				or part.object_name.begins_with(SMOOTHED_OBJECT_PREFIX))
		var vertex_count: int = part.vertices.size()
		var has_uvs: bool = part.uvs.size() == vertex_count and vertex_count > 0
		var face_count: int = part.face_count()
		for group: Array in _face_groups(part):
			var material_name: String = group[0]
			var faces: PackedInt32Array = group[1]
			var info: Model3DS.MaterialInfo = model.materials.get(material_name, null)
			if info == null and skip_materialless:
				continue
			var texture_file: String = override_texture
			if texture_file.is_empty() and info != null:
				texture_file = info.texture_file
			var resolved_file: String = _resolve_image_file(texture_file) if not texture_file.is_empty() else ""
			if resolved_file.is_empty() and not first_variant_file.is_empty() and not any_material_resolves:
				texture_file = first_variant_file
				resolved_file = _resolve_image_file(texture_file)
			elif resolved_file.is_empty() and any_material_resolves and not texture_file.is_empty():
				report.add_warning("%s/%s: material '%s' asks for '%s', which the library does not ship; its faces are left untextured" % [
					library_name, definition.get("file", ""), material_name, texture_file])
				texture_file = ""
			var color: Color = info.diffuse if info != null else UNTEXTURED_COLOR
			# Keyed on the file that was actually found, so two names for one image (x.png / x.tif
			# next to the shipped x.jpg) share one surface and one material instead of two.
			var tool_key: String = _texture_key(texture_file, resolved_file, color)
			if not tools.has(tool_key):
				var new_tool: SurfaceTool = SurfaceTool.new()
				new_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
				tools[tool_key] = new_tool
				tool_inputs[tool_key] = { "texture_file": texture_file, "color": color }
				# The 3DS material the surface came from, kept as the surface's NAME. Nothing in the
				# rendering path reads it; it is how something that has to treat one surface of a prop
				# differently can find it without guessing at surface indices — BillboardPoster asks for
				# the hoarding's `display` plane this way. First material wins, which is the one that
				# opened the surface, and it is only a label: surfaces are still merged by texture.
				tool_materials[tool_key] = material_name
			var surface_tool: SurfaceTool = tools[tool_key]
			var shade_twin: bool = has_uvs and not resolved_file.is_empty() \
					and SHADE_TWIN_ATLASES.has(resolved_file.get_file().to_lower())
			for face: int in faces:
				if face < 0 or face >= face_count:
					skipped_faces += 1
					continue
				var base: int = face * 3
				if part.indices[base] >= vertex_count or part.indices[base + 1] >= vertex_count or part.indices[base + 2] >= vertex_count:
					skipped_faces += 1
					continue
				if flat_shaded:
					surface_tool.set_smooth_group(-1)
				else:
					surface_tool.set_smooth_group(auto_groups[face] if face < auto_groups.size() else _smooth_group(part, part_index, face))
				var u_shift: float = _shade_twin_shift(part, base) if shade_twin else 0.0
				for corner: int in corner_order:
					var vertex_index: int = part.indices[base + corner]
					if has_uvs:
						var uv: Vector2 = part.uvs[vertex_index]
						surface_tool.set_uv(Vector2(uv.x + u_shift, 1.0 - uv.y))
					surface_tool.add_vertex(TankiSpace.to_godot_vector(part_transform * part.vertices[vertex_index]) * units_to_meters)
	if skipped_faces > 0:
		report.add_warning("%s/%s: %d invalid face(s) skipped" % [library_name, definition.get("file", ""), skipped_faces])

	for tool_key: String in tools:
		var surface_tool: SurfaceTool = tools[tool_key]
		surface_tool.generate_normals()
		surface_tool.index()
		var arrays: Array = surface_tool.commit_to_arrays()
		# SurfaceTool.commit() adds no surface for a tool that never got a vertex; neither does this.
		if arrays.size() <= Mesh.ARRAY_VERTEX or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array) \
				or (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
			continue
		var inputs: Dictionary = tool_inputs[tool_key]
		prepared.surfaces.append({
			"arrays": arrays,
			"texture_file": String(inputs["texture_file"]),
			"color": inputs["color"],
			"name": String(tool_materials.get(tool_key, "")),
		})
	if prepared.surfaces.is_empty():
		report.add_warning("%s/%s has no drawable faces" % [library_name, definition.get("file", "")])
	return prepared


## FINISH: the ArrayMesh of [param prepared] with its surfaces named and their materials
## ([method _get_material], which uploads a texture inline when the textures stage did not), cached
## under the prepared key. Null (cached as null) when there are no surfaces. Returns the cached mesh.
func finish_mesh(prepared: PreparedMesh, report: MapLoadReport) -> Mesh:
	if _meshes.has(prepared.cache_key):
		return _meshes[prepared.cache_key]
	var mesh: Mesh = null
	if not prepared.surfaces.is_empty():
		var array_mesh: ArrayMesh = ArrayMesh.new()
		for surface: Dictionary in prepared.surfaces:
			var index: int = array_mesh.get_surface_count()
			array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface["arrays"])
			if array_mesh.get_surface_count() > index:
				array_mesh.surface_set_name(index, String(surface["name"]))
				array_mesh.surface_set_material(index, _get_material(String(surface["texture_file"]), surface["color"], report))
		if array_mesh.get_surface_count() > 0:
			array_mesh.resource_name = prepared.resource_name
			mesh = array_mesh
	_meshes[prepared.cache_key] = mesh
	return mesh


## Whether the helper collision of [param definition] is cached.
func has_helper_collision(definition: Dictionary, units_to_meters: float, plane_thickness: float) -> bool:
	return _collision_sets.has(_collision_cache_key(String(definition.get("file", "")), units_to_meters, plane_thickness))


## PREPARE: the shape specs of a prop's helper objects in Godot prop space — the box sizes and
## transforms and the triangle faces, computed from [param model] (null = no specs). The Shape3Ds are
## [method finish_helper_collision]'s.
func prepare_helper_collision(definition: Dictionary, model: Model3DS, units_to_meters: float, plane_thickness: float) -> PreparedCollision:
	var prepared: PreparedCollision = PreparedCollision.new()
	prepared.cache_key = _collision_cache_key(String(definition.get("file", "")), units_to_meters, plane_thickness)
	if model == null:
		return prepared
	# The object whose space the prop's is, resolved once for the whole file: _part_transform()
	# places every other object relative to it, and finding it per part would be quadratic.
	var reference_part: Model3DS.Part = _reference_part(model)
	var reference_root: Model3DS.KeyframeNode = _reference_root(model, reference_part)
	var triangle_faces: PackedVector3Array = PackedVector3Array()
	for part: Model3DS.Part in model.parts:
		# Every object has its own prop space, helpers included, or per-prop collision drifts
		# away from the geometry on the files whose keyframer moves an object.
		var part_transform: Transform3D = _part_transform(model, part, reference_part, reference_root)
		match object_role(part.object_name):
			ObjectRole.BOX:
				var box_spec: Dictionary = _box_spec(part, part_transform, units_to_meters, 0.0)
				if not box_spec.is_empty():
					prepared.specs.append(box_spec)
			ObjectRole.PLANE:
				var plane_spec: Dictionary = _box_spec(part, part_transform, units_to_meters, plane_thickness)
				if not plane_spec.is_empty():
					prepared.specs.append(plane_spec)
			ObjectRole.TRIANGLE:
				for face: int in part.face_count():
					for corner: int in 3:
						var vertex_index: int = part.indices[face * 3 + corner]
						if vertex_index < part.vertices.size():
							triangle_faces.append(TankiSpace.to_godot_vector(part_transform * part.vertices[vertex_index]) * units_to_meters)
			_:
				pass
	if not triangle_faces.is_empty():
		prepared.specs.append({ "kind": COLLISION_CONCAVE, "faces": triangle_faces })
	return prepared


## FINISH: the [{ "shape": Shape3D, "transform": Transform3D }] entries of [param prepared], cached.
func finish_helper_collision(prepared: PreparedCollision) -> Array:
	if _collision_sets.has(prepared.cache_key):
		return _collision_sets[prepared.cache_key]
	var entries: Array = []
	for spec: Dictionary in prepared.specs:
		if String(spec["kind"]) == COLLISION_CONCAVE:
			var concave: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
			concave.backface_collision = true
			concave.set_faces(spec["faces"])
			entries.append({ "shape": concave, "transform": Transform3D.IDENTITY })
		else:
			var shape: BoxShape3D = BoxShape3D.new()
			shape.size = spec["size"]
			entries.append({ "shape": shape, "transform": spec["transform"] })
	_collision_sets[prepared.cache_key] = entries
	return entries


# --- Source release (WP-D step 3) -----------------------------------------------------------------


## Makes sure the archive's bytes are in memory (after a [method release_source], they are read again).
## MapLoader calls it on the main thread for every library before a load's worker tasks start, so a
## task only ever reads the bytes and never refills them.
func ensure_source_loaded() -> void:
	if _archive != null:
		_archive.ensure_loaded()


## Drops what a built map no longer needs: the archive's bytes (TaraArchive.release_data — a later
## read reopens the file) and the parsed 3DS models (only needed to build meshes and collision, both
## cached by now). The meshes, materials, textures, collision sets and definitions stay. Idempotent.
func release_source() -> void:
	if _archive != null:
		_archive.release_data()
	_models.clear()


## Bytes this library holds as SOURCE data: the archive's bytes plus the parsed models' geometry
## (Model3DS.estimated_bytes). 0 after [method release_source] until something reads the archive again.
func source_bytes() -> int:
	var total: int = _archive.data_bytes() if _archive != null else 0
	for key: String in _models:
		var model: Model3DS = _models[key]
		if model != null:
			total += model.estimated_bytes()
	return total


## Bytes of decoded texture data this library has uploaded (the images' data sizes, mip chains
## included). They live on the GPU; nothing of them is kept on the CPU side.
func texture_bytes() -> int:
	var total: int = 0
	for key: String in _texture_bytes:
		total += int(_texture_bytes[key])
	return total


# --- Internals ----------------------------------------------------------------------------------


func _parse_library_xml(xml_bytes: PackedByteArray, report: MapLoadReport) -> bool:
	var parser: XMLParser = XMLParser.new()
	var open_error: Error = parser.open_buffer(xml_bytes)
	if open_error != OK:
		report.add_warning("%s: cannot read %s (%s)" % [source_path, LIBRARY_XML_FILE, error_string(open_error)])
		return false
	var group_name: String = ""
	var current: Dictionary = {}
	while parser.read() == OK:
		var node_type: XMLParser.NodeType = parser.get_node_type()
		if node_type == XMLParser.NODE_ELEMENT:
			match parser.get_node_name():
				"library":
					library_name = parser.get_named_attribute_value_safe("name")
				"prop-group":
					group_name = parser.get_named_attribute_value_safe("name")
				"prop":
					current = {
						"name": parser.get_named_attribute_value_safe("name"),
						"group": group_name,
						"kind": Kind.MESH,
						"file": "",
						"textures": {},
						"texture_order": PackedStringArray(),
						"origin_y": 0.5,
						"scale": 1.0,
					}
					_register_definition(current)
				"mesh":
					if not current.is_empty():
						current["kind"] = Kind.MESH
						current["file"] = parser.get_named_attribute_value_safe("file")
				"sprite":
					if not current.is_empty():
						current["kind"] = Kind.SPRITE
						current["file"] = parser.get_named_attribute_value_safe("file")
						current["origin_y"] = _attribute_float(parser, "origin-y", 0.5)
						current["scale"] = _attribute_float(parser, "scale", 1.0)
				"texture":
					if not current.is_empty():
						var variant: String = parser.get_named_attribute_value_safe("name")
						var textures: Dictionary = current["textures"]
						textures[variant.to_lower()] = parser.get_named_attribute_value_safe("diffuse-map")
						var order: PackedStringArray = current["texture_order"]
						order.append(variant.to_lower())
						current["texture_order"] = order
				_:
					pass
		elif node_type == XMLParser.NODE_ELEMENT_END:
			match parser.get_node_name():
				"prop":
					current = {}
				"prop-group":
					group_name = ""
				_:
					pass
	if _definitions.is_empty():
		report.add_warning("%s: %s declares no props" % [source_path, LIBRARY_XML_FILE])
	return true


func _register_definition(definition: Dictionary) -> void:
	var prop_key: String = String(definition["name"]).to_lower()
	_definitions[(String(definition["group"]) + "/" + String(definition["name"])).to_lower()] = definition
	if not _definitions_by_prop.has(prop_key):
		_definitions_by_prop[prop_key] = definition


## The first texture variant's file, or "" for a definition without variants.
static func _first_variant_file(definition: Dictionary) -> String:
	var order: PackedStringArray = definition.get("texture_order", PackedStringArray())
	if order.is_empty():
		return ""
	return String(Dictionary(definition["textures"])[order[0]])


## Appends [param file_name] to [param files] when the archive resolves it and it is not listed yet.
func _append_resolvable(files: PackedStringArray, file_name: String) -> void:
	if file_name.is_empty() or _resolve_image_file(file_name).is_empty():
		return
	if not files.has(file_name):
		files.append(file_name)


static func _mesh_cache_key(mesh_file: String, texture_file: String, units_to_meters: float, flip_winding: bool) -> String:
	return "%s|%s|%s|%s" % [mesh_file.to_lower(), texture_file.to_lower(), units_to_meters, flip_winding]


static func _collision_cache_key(mesh_file: String, units_to_meters: float, plane_thickness: float) -> String:
	return "%s|%s|%s" % [mesh_file.to_lower(), units_to_meters, plane_thickness]


## Objects that are drawn: the visual ones.
##
## A file whose objects are all helper-named (tunnel_1, contain, …) is real geometry, but only the
## textured objects of it are: tunnel_1.3ds pairs its one textured shell (Box01, TUNNEL1.JPG) with
## eight material-less collision boxes and planes, and contain.3ds pairs Box04 with a Box34 that
## occupies the same 4 x 9 x 3 m volume. Drawing those made grey/see-through faces on top of the real
## surface and smeared the container atlas over them. Files with no textured object at all keep every
## non-occluder, so nothing can disappear.
static func _rendered_parts(model: Model3DS) -> Array[Model3DS.Part]:
	var visual: Array[Model3DS.Part] = []
	var helpers: Array[Model3DS.Part] = []
	var textured_helpers: Array[Model3DS.Part] = []
	for part: Model3DS.Part in model.parts:
		var role: ObjectRole = object_role(part.object_name)
		if role == ObjectRole.VISUAL:
			visual.append(part)
		elif role != ObjectRole.OCCLUDER:
			helpers.append(part)
			if _has_textured_face(model, part):
				textured_helpers.append(part)
	if not visual.is_empty():
		return visual
	if not textured_helpers.is_empty():
		return textured_helpers
	return helpers


## The u shift that moves one face of a [constant SHADE_TWIN_ATLASES] sheet from its dark copy to the lit one: minus the
## split when all three corners lie in the right half, otherwise nothing (a face straddling the halves is left alone).
## [param base] is the face's first index in part.indices.
static func _shade_twin_shift(part: Model3DS.Part, base: int) -> float:
	var lowest: float = INF
	for corner: int in range(3):
		lowest = minf(lowest, part.uvs[part.indices[base + corner]].x)
	return -SHADE_TWIN_SPLIT if lowest >= SHADE_TWIN_SPLIT - SHADE_TWIN_TOLERANCE else 0.0


## True when at least one of the object's face-material groups names a texture map.
static func _has_textured_face(model: Model3DS, part: Model3DS.Part) -> bool:
	for material_name: String in part.face_materials:
		var info: Model3DS.MaterialInfo = model.materials.get(material_name, null)
		if info != null and not info.texture_file.is_empty():
			return true
	return false


## True when at least one of the object's face-material groups resolves to a material of the file.
static func _has_material_group(model: Model3DS, part: Model3DS.Part) -> bool:
	for material_name: String in part.face_materials:
		if model.materials.get(material_name, null) != null:
			return true
	return false


## The object whose space becomes the prop's: the first drawn one. Null for a file that draws nothing.
static func _reference_part(model: Model3DS) -> Model3DS.Part:
	var rendered: Array[Model3DS.Part] = _rendered_parts(model)
	return rendered[0] if not rendered.is_empty() else null


## Keyframer root of [param reference_part]'s chain — the node whose own track the map's prop
## transform replaces. Null when the file has no keyframer (or draws nothing).
static func _reference_root(model: Model3DS, reference_part: Model3DS.Part) -> Model3DS.KeyframeNode:
	if reference_part == null:
		return null
	var node: Model3DS.KeyframeNode = reference_part.keyframe_node
	var steps: int = 0
	while node != null and node.parent_id >= 0 and steps < PARENT_CHAIN_LIMIT:
		node = model.keyframe_by_id.get(node.parent_id, null)
		steps += 1
	return node


## Scene space -> prop space for ONE object:
##     W(parent chain) * translate(-own pivot) * inverse(own frame)
##
## The 3DS keyframer is what places a file's objects relative to each other: each node carries a
## pivot (0xB013) expressed in object-local axes and a parent link (0xB010) whose own track
## (0xB020/21/22) offsets the whole subtree. W is the identity at [param reference_root], because
## that is the node whose place the map's prop transform takes; an object whose chain ends at a
## DIFFERENT root keeps the offset between the two roots, or both would collapse onto their own frame
## origin and the scene offset between them would be lost (measured over every .3ds in the data:
## cond1.3ds is the only file with two roots, and only with the offset does its collision box wrap
## its geometry instead of standing 2.70 m away; no root or chain node in this data carries a
## rotation or scale track, so the offset is a translation). The pivot must be subtracted AFTER the
## inverse — it lives in object-local axes, and subtracting it from the scene-space vertex is wrong
## for any rotated frame. An object with no keyframer node (a file with no keyframer at all) keeps
## inverse([param reference_part]'s frame), which is what the loader did for every object before.
static func _part_transform(model: Model3DS, part: Model3DS.Part, reference_part: Model3DS.Part, reference_root: Model3DS.KeyframeNode) -> Transform3D:
	var frame: Transform3D = part.object_transform
	if part.keyframe_node == null and reference_part != null:
		frame = reference_part.object_transform
	var frame_inverse: Transform3D = frame.affine_inverse()
	if absf(frame.basis.determinant()) < DEGENERATE_FRAME_EPSILON:
		frame_inverse = Transform3D(Basis.IDENTITY, -frame.origin)
	var local: Transform3D = Transform3D(Basis.IDENTITY, -part.pivot) * frame_inverse
	var world: Transform3D = Transform3D.IDENTITY
	var node: Model3DS.KeyframeNode = part.keyframe_node
	var steps: int = 0
	while node != null and node.parent_id >= 0 and steps < PARENT_CHAIN_LIMIT:
		var node_basis: Basis = Basis.IDENTITY
		if node.rotation_axis.length() > MIN_ROTATION_AXIS and absf(node.rotation_angle) > MIN_ROTATION_ANGLE:
			# 3DS stores the rotation the node applies to its parent's space, i.e. the inverse turn.
			node_basis = Basis(node.rotation_axis.normalized(), -node.rotation_angle)
		node_basis = node_basis.scaled_local(node.track_scale)
		world = Transform3D(node_basis, node.track_position) * world
		node = model.keyframe_by_id.get(node.parent_id, null)
		steps += 1
	# The loop leaves `node` at this object's own root, because it stops on parent_id < 0; a chain
	# broken by a missing parent or cut by PARENT_CHAIN_LIMIT ends somewhere else, and then nothing is
	# offset — the same transform the loader produced before roots were told apart.
	var at_own_root: bool = node != null and node.parent_id < 0
	var reference_is_root: bool = reference_root != null and reference_root.parent_id < 0
	if at_own_root and reference_is_root and node != reference_root:
		world = Transform3D(Basis.IDENTITY, node.track_position - reference_root.track_position) * world
	return world * local


## Box (plane_thickness == 0) or one-sided plane helper as a box spec in Godot prop space:
## { "kind": COLLISION_BOX, "size": Vector3, "transform": Transform3D } ({} for a degenerate helper).
##
## Helpers are almost always axis-aligned in their own object frame; then the shape is the frame-space
## bounding box (a plane is flat along one frame axis and is extruded by plane_thickness behind its
## front face). A helper that is not (a sloped ramp plane or a rotated box modelled with an unrotated
## frame) is oriented from its own faces instead — see _oriented_box_spec().
static func _box_spec(part: Model3DS.Part, part_transform: Transform3D, units_to_meters: float, plane_thickness: float) -> Dictionary:
	if part.vertices.is_empty():
		return {}
	var frame: Transform3D = part.object_transform
	if absf(frame.basis.determinant()) < DEGENERATE_FRAME_EPSILON:
		# The frame _part_transform() falls back to for a frame it cannot invert: the same pure
		# translation, so the box is measured in the axes its points were mapped with.
		frame = Transform3D(Basis.IDENTITY, frame.origin)
	var frame_inverse: Transform3D = frame.affine_inverse()
	var low: Vector3 = Vector3(INF, INF, INF)
	var high: Vector3 = -low
	var local_points: PackedVector3Array = PackedVector3Array()
	for vertex: Vector3 in part.vertices:
		var local: Vector3 = frame_inverse * vertex
		local_points.append(local)
		low = low.min(local)
		high = high.max(local)
	var extent: Vector3 = high - low
	var is_plane: bool = plane_thickness > 0.0
	var aligned: bool = extent[extent.min_axis_index()] <= FLAT_EPSILON * 10.0 if is_plane else _is_axis_aligned_box(local_points, low, high)
	if not aligned:
		return _oriented_box_spec(part, part_transform, units_to_meters, plane_thickness)

	var centre: Vector3 = (low + high) * 0.5
	if is_plane:
		var flat_axis: int = extent.min_axis_index()
		var direction: float = 1.0
		if part.face_count() > 0:
			var a: Vector3 = local_points[part.indices[0]]
			var b: Vector3 = local_points[part.indices[1]]
			var c: Vector3 = local_points[part.indices[2]]
			direction = signf((b - a).cross(c - a)[flat_axis])
			if direction == 0.0:
				direction = 1.0
		extent[flat_axis] = plane_thickness
		centre[flat_axis] = high[flat_axis] - direction * plane_thickness * 0.5 if direction > 0.0 else low[flat_axis] + plane_thickness * 0.5
	if extent.x <= FLAT_EPSILON or extent.y <= FLAT_EPSILON or extent.z <= FLAT_EPSILON:
		return {}
	# helper frame -> prop space; a scaled frame scales the box while the shape transform stays rigid.
	var to_prop: Transform3D = part_transform * frame
	var box_size: Vector3 = TankiSpace.to_godot_size(extent * to_prop.basis.get_scale()) * units_to_meters
	var tanki_transform: Transform3D = Transform3D(to_prop.basis.orthonormalized(), to_prop * centre)
	return { "kind": COLLISION_BOX, "size": box_size, "transform": TankiSpace.transform_to_godot(tanki_transform, units_to_meters) }


## True when every vertex sits on a corner of the bounding box (an unrotated box in this frame).
static func _is_axis_aligned_box(points: PackedVector3Array, low: Vector3, high: Vector3) -> bool:
	var tolerance: float = maxf((high - low).length() * 0.001, FLAT_EPSILON)
	for point: Vector3 in points:
		for axis: int in 3:
			if absf(point[axis] - low[axis]) > tolerance and absf(point[axis] - high[axis]) > tolerance:
				return false
	return true


## Box or plane helper oriented from its faces (prop space):
##   plane: local Z = face normal (front = counter-clockwise), local X = a rectangle side, extruded by
##          plane_thickness behind the face;
##   box:   local X = first face normal, local Y = the first face normal not parallel to it.
## Extents are the vertices projected onto those axes.
static func _oriented_box_spec(part: Model3DS.Part, part_transform: Transform3D, units_to_meters: float, plane_thickness: float) -> Dictionary:
	var points: PackedVector3Array = PackedVector3Array()
	for vertex: Vector3 in part.vertices:
		points.append(part_transform * vertex)
	var normals: PackedVector3Array = PackedVector3Array()
	var sides: PackedVector3Array = PackedVector3Array()
	for face: int in part.face_count():
		var ia: int = part.indices[face * 3]
		var ib: int = part.indices[face * 3 + 1]
		var ic: int = part.indices[face * 3 + 2]
		if ia >= points.size() or ib >= points.size() or ic >= points.size():
			continue
		var a: Vector3 = points[ia]
		var b: Vector3 = points[ib]
		var c: Vector3 = points[ic]
		var normal: Vector3 = (b - a).cross(c - a)
		if normal.length_squared() <= FLAT_EPSILON:
			continue
		normals.append(normal.normalized())
		if sides.is_empty():
			# The shortest edge of a rectangle's triangle is one of its sides (never the diagonal).
			var edges: Array[Vector3] = [b - a, c - b, a - c]
			edges.sort_custom(func(first: Vector3, second: Vector3) -> bool: return first.length_squared() < second.length_squared())
			sides.append(edges[0].normalized())
	if normals.is_empty():
		return {}

	var axis_x: Vector3
	var axis_y: Vector3
	var axis_z: Vector3
	var is_plane: bool = plane_thickness > 0.0
	if is_plane:
		axis_z = normals[0]
		axis_x = (sides[0] - axis_z * sides[0].dot(axis_z)).normalized()
		axis_y = axis_z.cross(axis_x)
	else:
		axis_x = normals[0]
		axis_y = Vector3.ZERO
		for normal: Vector3 in normals:
			if absf(normal.dot(axis_x)) < 0.5:
				axis_y = (normal - axis_x * normal.dot(axis_x)).normalized()
				break
		if axis_y == Vector3.ZERO:
			return {}
		axis_z = axis_x.cross(axis_y)

	var low: Vector3 = Vector3(INF, INF, INF)
	var high: Vector3 = -low
	for point: Vector3 in points:
		var projected: Vector3 = Vector3(point.dot(axis_x), point.dot(axis_y), point.dot(axis_z))
		low = low.min(projected)
		high = high.max(projected)
	var extent: Vector3 = high - low
	var centre_local: Vector3 = (low + high) * 0.5
	if is_plane:
		extent.z = plane_thickness
		centre_local.z = high.z - plane_thickness * 0.5
	if extent.x <= FLAT_EPSILON or extent.y <= FLAT_EPSILON or extent.z <= FLAT_EPSILON:
		return {}
	var basis: Basis = Basis(axis_x, axis_y, axis_z)
	var tanki_transform: Transform3D = Transform3D(basis, basis * centre_local)
	var box_size: Vector3 = TankiSpace.to_godot_size(extent) * units_to_meters
	return { "kind": COLLISION_BOX, "size": box_size, "transform": TankiSpace.transform_to_godot(tanki_transform, units_to_meters) }


## [[material name, faces], …]: the file's material groups plus one "" group for faces without one.
static func _face_groups(part: Model3DS.Part) -> Array:
	var groups: Array = []
	var face_count: int = part.face_count()
	var assigned: PackedByteArray = PackedByteArray()
	assigned.resize(face_count)
	for material_name: String in part.face_materials:
		var faces: PackedInt32Array = part.face_materials[material_name]
		groups.append([material_name, faces])
		for face: int in faces:
			if face >= 0 and face < face_count:
				assigned[face] = 1
	var unassigned: PackedInt32Array = PackedInt32Array()
	for face: int in face_count:
		if assigned[face] == 0:
			unassigned.append(face)
	if not unassigned.is_empty():
		groups.append(["", unassigned])
	return groups


## SurfaceTool smooth group for a face: -1 = flat, otherwise the lowest set 3DS smoothing bit,
## offset per object so different objects never share normals.
static func _smooth_group(part: Model3DS.Part, part_index: int, face: int) -> int:
	if face >= part.smoothing.size():
		return part_index * SMOOTH_GROUPS_PER_PART
	var mask: int = part.smoothing[face] & 0xFFFFFFFF
	if mask == 0:
		return -1
	for bit: int in SMOOTH_GROUPS_PER_PART:
		if mask & (1 << bit):
			return part_index * SMOOTH_GROUPS_PER_PART + bit
	return -1


## The smooth group of every face of an object whose file carries no smoothing groups: faces that share a vertex position
## and whose normals differ by less than [constant AUTO_SMOOTH_ANGLE_DEGREES] are one group (transitively, as 3ds Max's
## Auto Smooth chains them), every other pair keeps its own normals. A box is six flat faces, a bevelled or curved
## surface stays smooth. Ids are unique across objects ([constant AUTO_SMOOTH_GROUP_STRIDE] per [param part_index]).
static func _auto_smooth_groups(part: Model3DS.Part, part_index: int) -> PackedInt32Array:
	var face_count: int = part.face_count()
	var groups: PackedInt32Array = PackedInt32Array()
	groups.resize(face_count)
	var vertex_count: int = part.vertices.size()
	var normals: PackedVector3Array = PackedVector3Array()
	normals.resize(face_count)
	var parent: PackedInt32Array = PackedInt32Array()
	parent.resize(face_count)
	# Welded position -> the faces that touch it (the file duplicates a position for every UV seam).
	var touching: Dictionary = {}
	for face: int in face_count:
		parent[face] = face
		var base: int = face * 3
		var first: int = part.indices[base]
		var second: int = part.indices[base + 1]
		var third: int = part.indices[base + 2]
		if first >= vertex_count or second >= vertex_count or third >= vertex_count:
			continue
		var a: Vector3 = part.vertices[first]
		var b: Vector3 = part.vertices[second]
		var c: Vector3 = part.vertices[third]
		normals[face] = (b - a).cross(c - a).normalized()
		for corner: Vector3 in [a, b, c]:
			var key: Vector3i = Vector3i(roundi(corner.x * 100.0), roundi(corner.y * 100.0), roundi(corner.z * 100.0))
			if not touching.has(key):
				touching[key] = PackedInt32Array()
			var list: PackedInt32Array = touching[key]
			if not list.has(face):
				list.append(face)
				touching[key] = list
	var limit: float = cos(deg_to_rad(AUTO_SMOOTH_ANGLE_DEGREES))
	for list: PackedInt32Array in touching.values():
		for first_index: int in list.size():
			var first_face: int = list[first_index]
			if normals[first_face] == Vector3.ZERO:
				continue
			for second_index: int in range(first_index + 1, list.size()):
				var second_face: int = list[second_index]
				if normals[second_face] != Vector3.ZERO and normals[first_face].dot(normals[second_face]) > limit:
					var root_a: int = _find_root(parent, first_face)
					var root_b: int = _find_root(parent, second_face)
					if root_a != root_b:
						parent[maxi(root_a, root_b)] = mini(root_a, root_b)
	var offset: int = (part_index + 1) * AUTO_SMOOTH_GROUP_STRIDE
	for face: int in face_count:
		groups[face] = offset + _find_root(parent, face)
	return groups


## The representative of [param face]'s set in [method _auto_smooth_groups]' union-find (path halving).
static func _find_root(parent: PackedInt32Array, face: int) -> int:
	var node: int = face
	while parent[node] != node:
		parent[node] = parent[parent[node]]
		node = parent[node]
	return node


## The cached model of [param mesh_file], parsed and stored on first use (main thread).
func _get_model(mesh_file: String, report: MapLoadReport) -> Model3DS:
	var key: String = mesh_file.to_lower()
	if _models.has(key):
		return _models[key]
	var model: Model3DS = parse_model(mesh_file, report)
	_models[key] = model
	return model


## Cache key of one texture: the file that was actually found (so two names for the same image share
## the entry), the requested name when nothing resolves, and the fallback colour without a texture.
static func _texture_key(texture_file: String, resolved_file: String, fallback_color: Color) -> String:
	if not resolved_file.is_empty():
		return resolved_file.to_lower()
	if not texture_file.is_empty():
		return texture_file.to_lower()
	return "color:" + fallback_color.to_html()


## The texture cache key of [param file_name]: the resolved file, else the requested name (lower case).
func _texture_key_for(file_name: String) -> String:
	var resolved: String = _resolve_image_file(file_name)
	return resolved.to_lower() if not resolved.is_empty() else file_name.to_lower()


func _get_material(texture_file: String, fallback_color: Color, report: MapLoadReport) -> Material:
	var resolved_file: String = _resolve_image_file(texture_file) if not texture_file.is_empty() else ""
	var key: String = _texture_key(texture_file, resolved_file, fallback_color)
	if _materials.has(key):
		return _materials[key]
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.roughness = 1.0
	material.metallic_specular = 0.0
	material.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var texture: ImageTexture = null
	if not texture_file.is_empty():
		texture = _get_texture(texture_file, report)
	if texture == null:
		material.albedo_color = fallback_color
	else:
		material.albedo_texture = texture
		# The reference drew every texture that has alpha in the blended pass and only ever used a
		# hard alpha test on the Christmas tree. A one-bit mask is exactly a scissor and stays cheap;
		# a real gradient (foliage, water, the zamin fades) has to blend, and the depth pre-pass
		# variant keeps dense foliage sorting correctly without a per-instance sort. Two-sidedness is
		# not part of it: the reference's TextureMaterial culls back faces whatever the texture holds,
		# and only Sprite3D is two-sided — get_sprite_mesh() sets CULL_DISABLED on its own copy.
		var glow: ImageTexture = _glow_texture(resolved_file, report)
		if glow != null:
			material.emission_enabled = true
			material.emission = Color.WHITE
			# MULTIPLY: the map alone decides what shines. The default ADD would put the white on every texel.
			material.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
			material.emission_texture = glow
			material.emission_energy_multiplier = GLOW_ENERGY
		var alpha_kind: int = int(_image_alpha.get(_texture_key_for(texture_file), Image.ALPHA_NONE))
		if alpha_kind == Image.ALPHA_BLEND:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
		elif alpha_kind == Image.ALPHA_BIT:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			material.alpha_scissor_threshold = ALPHA_SCISSOR_THRESHOLD
	material.resource_name = resolved_file if not resolved_file.is_empty() else texture_file
	_materials[key] = material
	return material


## The uploaded texture of [param file_name] (cached), prepared and finished inline when the textures
## stage did not get to it; null when no usable file exists.
func _get_texture(file_name: String, report: MapLoadReport) -> ImageTexture:
	var key: String = _texture_key_for(file_name)
	if _textures.has(key):
		return _textures[key]
	return finish_texture(prepare_texture(file_name, report))


## RGBA8 copy whose mip chain averages colour weighted by alpha, with the fully transparent texels
## of every level filled from the coarser level (a push-pull fill).
##
## A plain box filter averages the RGB of transparent texels into the kept ones, so a scissored
## texture darkens with distance — bush1.png loses a fifth of its brightness by mip 6 (kept-texel
## luminance 163 -> 121) and foliage turns into a grey smudge from a high camera. Weighting by alpha
## keeps the kept texels' own colour, and filling the transparent ones from the level above stops
## bilinear filtering from pulling that colour back in at the edges. Runs once per texture with
## alpha (111 of 2 205 in the owner's libraries) and is cached with the image.
static func _alpha_weighted_mips(source: Image) -> Image:
	var picture: Image = source.duplicate() as Image
	picture.clear_mipmaps()
	picture.convert(Image.FORMAT_RGBA8)
	var base_width: int = picture.get_width()
	var base_height: int = picture.get_height()
	var levels: Array[PackedByteArray] = [picture.get_data()]
	var extents: Array[Vector2i] = [Vector2i(base_width, base_height)]
	while extents[-1].x > 1 or extents[-1].y > 1:
		var source_width: int = extents[-1].x
		var source_height: int = extents[-1].y
		var level_width: int = maxi(1, source_width >> 1)
		var level_height: int = maxi(1, source_height >> 1)
		var fine: PackedByteArray = levels[-1]
		var coarse: PackedByteArray = PackedByteArray()
		coarse.resize(level_width * level_height * 4)
		# The 2 x 2 gather is unrolled and its row offsets are hoisted: this loop runs over a third of
		# every alpha texture's texels and GDScript charges for each call and each index.
		var last_x: int = source_width - 1
		var last_y: int = source_height - 1
		for y: int in level_height:
			var row_top: int = mini(y * 2, last_y) * source_width
			var row_bottom: int = mini(y * 2 + 1, last_y) * source_width
			for x: int in level_width:
				var left: int = mini(x * 2, last_x)
				var right: int = mini(x * 2 + 1, last_x)
				var at_a: int = (row_top + left) * 4
				var at_b: int = (row_top + right) * 4
				var at_c: int = (row_bottom + left) * 4
				var at_d: int = (row_bottom + right) * 4
				var alpha_a: int = fine[at_a + 3]
				var alpha_b: int = fine[at_b + 3]
				var alpha_c: int = fine[at_c + 3]
				var alpha_d: int = fine[at_d + 3]
				var alpha_sum: int = alpha_a + alpha_b + alpha_c + alpha_d
				var target: int = (y * level_width + x) * 4
				if alpha_sum > 0:
					var half: int = alpha_sum >> 1
					@warning_ignore("integer_division")
					coarse[target] = (fine[at_a] * alpha_a + fine[at_b] * alpha_b + fine[at_c] * alpha_c + fine[at_d] * alpha_d + half) / alpha_sum
					@warning_ignore("integer_division")
					coarse[target + 1] = (fine[at_a + 1] * alpha_a + fine[at_b + 1] * alpha_b + fine[at_c + 1] * alpha_c + fine[at_d + 1] * alpha_d + half) / alpha_sum
					@warning_ignore("integer_division")
					coarse[target + 2] = (fine[at_a + 2] * alpha_a + fine[at_b + 2] * alpha_b + fine[at_c + 2] * alpha_c + fine[at_d + 2] * alpha_d + half) / alpha_sum
				else:
					coarse[target] = (fine[at_a] + fine[at_b] + fine[at_c] + fine[at_d]) >> 2
					coarse[target + 1] = (fine[at_a + 1] + fine[at_b + 1] + fine[at_c + 1] + fine[at_d + 1]) >> 2
					coarse[target + 2] = (fine[at_a + 2] + fine[at_b + 2] + fine[at_c + 2] + fine[at_d + 2]) >> 2
				coarse[target + 3] = (alpha_sum + 2) >> 2
		levels.append(coarse)
		extents.append(Vector2i(level_width, level_height))
	# Pull, coarse to fine: a texel nothing covers takes the colour of the level above it.
	for level: int in range(levels.size() - 2, -1, -1):
		var level_width: int = extents[level].x
		var level_height: int = extents[level].y
		var coarse_width: int = extents[level + 1].x
		var coarse_height: int = extents[level + 1].y
		var fine: PackedByteArray = levels[level]
		var coarse: PackedByteArray = levels[level + 1]
		for y: int in level_height:
			var row: int = y * level_width
			var coarse_row: int = mini(y >> 1, coarse_height - 1) * coarse_width
			for x: int in level_width:
				var at: int = (row + x) * 4
				if fine[at + 3] != 0:
					continue
				var from: int = (coarse_row + mini(x >> 1, coarse_width - 1)) * 4
				fine[at] = coarse[from]
				fine[at + 1] = coarse[from + 1]
				fine[at + 2] = coarse[from + 2]
		levels[level] = fine
	var combined: PackedByteArray = PackedByteArray()
	for level_data: PackedByteArray in levels:
		combined.append_array(level_data)
	return Image.create_from_data(base_width, base_height, true, Image.FORMAT_RGBA8, combined)


## Copy of the image re-encoded through a linear-to-sRGB LUT — see gamma_space_albedo.
static func _encode_gamma_albedo(source: Image) -> Image:
	var picture: Image = source.duplicate() as Image
	picture.clear_mipmaps()
	var had_alpha: bool = picture.detect_alpha() != Image.ALPHA_NONE
	picture.convert(Image.FORMAT_RGBA8)
	var lookup: PackedByteArray = PackedByteArray()
	lookup.resize(256)
	for value: int in 256:
		var linear: float = float(value) / 255.0
		var encoded: float = linear * 12.92 if linear <= 0.0031308 else 1.055 * pow(linear, 1.0 / 2.4) - 0.055
		lookup[value] = clampi(roundi(encoded * 255.0), 0, 255)
	var pixels: PackedByteArray = picture.get_data()
	for at: int in range(0, pixels.size(), 4):
		pixels[at] = lookup[pixels[at]]
		pixels[at + 1] = lookup[pixels[at + 1]]
		pixels[at + 2] = lookup[pixels[at + 2]]
	var encoded_image: Image = Image.create_from_data(picture.get_width(), picture.get_height(), false, Image.FORMAT_RGBA8, pixels)
	if not had_alpha:
		encoded_image.convert(Image.FORMAT_RGB8)
	return encoded_image


## The glow map of [param resolved_file] — `<name>_glow.png` / `.jpg` beside it in the same library — or null. Its colour
## is drawn as emission, so what it paints (the Christmas fir's and the New Year bushes' string lights) still shines at
## night, when the lit texture has gone dark (owner request of 2026-11-02). A texture without one is unchanged.
func _glow_texture(resolved_file: String, report: MapLoadReport) -> ImageTexture:
	if resolved_file.is_empty():
		return null
	var glow_file: String = _resolve_image_file(resolved_file.get_basename() + GLOW_SUFFIX + ".png")
	return _get_texture(glow_file, report) if not glow_file.is_empty() else null


func _resolve_image_file(file_name: String) -> String:
	if _archive.has_file(file_name):
		return file_name
	var base_name: String = file_name.get_basename()
	for extension: String in ["png", "jpg", "jpeg"]:
		var candidate: String = base_name + "." + extension
		if _archive.has_file(candidate):
			return candidate
	return ""


## RGBA8 copy of `image` whose alpha is the mask's luminance (the mask is resized when needed).
static func _apply_opacity_mask(image: Image, mask: Image) -> Image:
	var colour: Image = image.duplicate() as Image
	colour.convert(Image.FORMAT_RGBA8)
	var alpha: Image = mask.duplicate() as Image
	if alpha.get_width() != colour.get_width() or alpha.get_height() != colour.get_height():
		alpha.resize(colour.get_width(), colour.get_height(), Image.INTERPOLATE_BILINEAR)
	alpha.convert(Image.FORMAT_L8)
	var pixels: PackedByteArray = colour.get_data()
	var alpha_values: PackedByteArray = alpha.get_data()
	for index: int in alpha_values.size():
		pixels[index * 4 + 3] = alpha_values[index]
	return Image.create_from_data(colour.get_width(), colour.get_height(), false, Image.FORMAT_RGBA8, pixels)


## Decodes by content (GameDataImage: PNG / JPEG / WebP signature), not by extension: the release's libraries hold their
## pictures re-encoded under the original entry names.
static func _decode_image(bytes: PackedByteArray) -> Image:
	return GameDataImage.decode(bytes)


static func _attribute_float(parser: XMLParser, attribute: String, fallback: float) -> float:
	var text: String = parser.get_named_attribute_value_safe(attribute).strip_edges()
	return text.to_float() if text.is_valid_float() else fallback
