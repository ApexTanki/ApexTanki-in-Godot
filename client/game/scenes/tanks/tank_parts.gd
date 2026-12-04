class_name TankParts
extends RefCounted
## Loader and cache for the owner's real Tanki Online 2017 hulls and turrets (docs/TANK_MODELS.md).
##
## The legacy data stays in the owner's folders; [game] tanks/data_folder points at it and holds
##     <root>/hulls/<hull>/m0..m3/{object.3ds, object.a3d, details.png, lightmap.jpg}
##     <root>/turrets/<turret>/m0..m3/{object.3ds, object.a3d, details.png, lightmap.jpg}
##     <root>/colormaps/*.jpg + <root>/colormaps.json   (the paints)
## The garage catalog's turret id `firebird` is the `flamethrower` folder; every other id is its own
## folder name.
##
## The model file is chosen by [game] tanks/model_format: "gltf" reads self-contained object.glb
## packages below [game] tanks/gltf_folder. Their original texture layers and gameplay metadata
## preserve these shaders and attachment points. Missing/broken GLB files fall back to A3D then 3DS.
## "a3d" reads object.a3d (A3D version 3, the
## form Tanki's own tank models ship in; ModelA3D, docs/TANK_MODELS.md §6), written next to each
## object.3ds by tools/a3d_convert.tscn from that 3DS through the rules below, and a part whose
## object.a3d is missing, broken, older than its object.3ds or short of what every object.3ds holds
## ([method _a3d_contract_problem]) falls back to its object.3ds with a warning; "3ds" reads object.3ds.
## Both build the same meshes bit for bit and the same markers (tools/a3d_check.tscn proves it).
##
## What a file holds (measured over all 72 of them with this project's own Model3DS, 0 warnings):
## - a hull file has the object `hull` (`Hull` on viking) plus one `mount*` marker cube; a turret
##   file has `turret` plus `muzzle01` (and `muzzle02`/`muzzle04` on twins), `fmnt`, `Box01`-`Box04`
##   and, on shaft, `laser`. Only `hull` / `turret` are drawn, which is the original's own rule
##   (Tank3D.EXCLUDED = /(box.*|fmnt.*|muzzle.*|laser|rocket)/i, and its hull mesh is objects[0]). The `Box*`
##   helpers are the turret's weapon-hit boxes (RSC `Jybupow`, `AS/obfuscation/jebucahu/Dego.as:66-87`), handed on as
##   [member Part.hit_box_transforms] / [member Part.hit_box_sizes].
## - the tracks are NOT a separate object: they are the faces of the hull mesh whose material is
##   named `tracks` (12-40 per hull). get_part() splits them off into track_meshes[left, right] by
##   the sign of the first vertex's x, so each track can scroll on its own.
## - the material names inside the 3DS point at files that do not exist and are ignored; the original
##   hardcodes details.png + lightmap.jpg, and so does this loader.
## - the keyframer pivot rule applies here as it does to props (MAP_LOADER.md §1): a part's own space
##   is `translate(-pivot) x inverse(own 0x4160 frame)`. smoky m0/m1 carry pivot (-330.4, 0, 0) and
##   railgun (0, 17.24, 8.13); without the rule smoky's turret sits 3.3 m to the side of the tank and
##   railgun floats 8 cm above its mount. tools/tank_check.gd guards both.
## - one UV channel per object, V flipped on load, shared by details, lightmap and colormap.
## - 1 unit = 1 cm (TankiSpace), a hull's origin is at ground level, centred in X, facing Tanki +Y =
##   Godot -Z.
##
## SKINS (docs/GARAGE_2017_2019_SPEC.md §4.4; TASK 5). A skin is a part of its own: the mesh of the modification the
## skin's UV layout fits, with the skin's details.png (art and paint mask) and lightmap.jpg in place of that
## modification's pair — one look for all four modifications ([NEWS-XT]; rule S9). It exists as a glTF package only,
##     <gltf_folder>/skins/{hulls|turrets}/<folder>/<skin id>/object.glb
## written by tools/tank_gltf_convert.tscn ++ --skins=<skins.json>, whose metadata names the skin
## (`extras.arena_tank.skin`) and the modification its geometry came from. [method get_part] takes the skin id as its
## fourth argument; the part is cached per kind|id|mod|skin and read whatever [method model_format] says. A skin whose
## package is missing, broken or belongs to another item gives null, and the caller draws the standard part
## (TankModel does, with one warning). It takes paints like the standard part: the materials below are the same.
##
## ANIMATED PAINTS. A colormaps.json entry with a `frame` object, { "frameWidth", "frameHeight", "fps", "numFrames" } (the
## key names of TL's own frame.json), is a sprite sheet: frames laid out row-major, left to right then top to bottom,
## `numFrames` of them (the grid may hold more cells, and may not fill the sheet). The paint shader is not told: the
## cached paint and barrel material of every part wearing the paint get the current frame's texture as `colormap_texture`
## ([method advance_animations]), driven by one connection to the tree's process_frame that exists only while such a
## material does ([method _start_ticker]). The frame is [method frame_index_at] of the monotonic clock, so every tank of
## the paint runs in lockstep whatever the frame rate. [method get_colormap] still returns one texture — frame 0, at the
## FRAME size, which is what makes `colormap_uv_scale` tile the frame and not the sheet. The sheet is decoded and cut on the
## same worker as a static colour map ([method prepare_colormap]); a `frame` object that is malformed, does not fit its sheet
## or would hold more than [constant MAX_ANIMATION_PIXELS] pixels (every frame stays uncompressed) leaves the paint the
## static sheet it was, with a warning. A duplicate of a cached material (the wreck's, player_tank.gd) is not registered
## and keeps whatever texture it was given.
##
## Caches, all static and shared by every tank on the screen (MapLoader.clear_asset_cache() releases
## them together with the prop libraries and the skyboxes):
##     meshes + textures      per kind|id|mod, and per kind|id|mod|skin for a skin
##     paint materials        per kind|id|mod|paint (kind|id|mod|skin|paint)
##     track materials        per kind|id|mod (kind|id|mod|skin)
##     barrel materials       per kind|id|mod|paint (the vulcan's turret only)
##     colormaps             per paint id, plus its colour for a paint with no colormap file
##     animations            per colour map file: the frames and the materials they drive
## Nothing here duplicates a material per tank: drive each tank's two track surfaces with
## MeshInstance3D.set_instance_shader_parameter(&"track_scroll", ...).
##
## Typical use:
##     var hull: TankParts.Part = TankParts.get_part(TankParts.Kind.HULL, "hunter", 0)
##     var turret: TankParts.Part = TankParts.get_part(TankParts.Kind.TURRET, "smoky", 0)
##     var colormap: Texture2D = TankParts.get_colormap("green", paint_dictionary)
##     body.mesh = hull.body_mesh
##     body.material_override = TankParts.make_paint_material(hull, colormap)
##     left.mesh = hull.track_meshes[0]
##     left.material_override = TankParts.make_track_material(hull)   # right shares it
##     turret_pivot.position = hull.mount

enum Kind { HULL, TURRET }

## Project setting holding the owner's tank data folder.
const DATA_FOLDER_SETTING: String = "game/tanks/data_folder"
const HULLS_FOLDER: String = "hulls"
const TURRETS_FOLDER: String = "turrets"
const COLORMAPS_FOLDER: String = "colormaps"
const COLORMAP_INDEX_FILE: String = "colormaps.json"
const MODEL_FILE: String = "object.3ds"
## TanksA3DResource.getModelFile() of the owner's TLVK Reload client.
const A3D_MODEL_FILE: String = "object.a3d"
const GLTF_MODEL_FILE: String = "object.glb"
## Skins (docs/GARAGE_2017_2019_SPEC.md §4.4 item 3): the folder of the skin packages below the glTF folder,
## `skins/{hulls|turrets}/<folder>/<skin id>/object.glb`.
const SKINS_FOLDER: String = "skins"
const GLTF_FOLDER_SETTING: String = "game/tanks/gltf_folder"
const GLTF_MODEL_SCRIPT: Script = preload("res://scenes/tanks/model_tank_gltf.gd")
## The pictures' decoder, shared with every reader of game data (decoded by content: PNG, JPEG, WebP, BMP, DDS).
const GAME_DATA_IMAGE: GDScript = preload("res://scenes/battle/map/game_data_image.gd")
const GAME_DATA_FILE: GDScript = preload("res://scenes/battle/map/game_data_file.gd")
## Project setting choosing the model file: gltf, a3d or 3ds.
const MODEL_FORMAT_SETTING: String = "game/tanks/model_format"
const MODEL_FORMAT_3DS: String = "3ds"
const MODEL_FORMAT_A3D: String = "a3d"
const MODEL_FORMAT_GLTF: String = "gltf"
## An A3D triangle is stored counter-clockwise (the 3DS face's own corner order); Godot's front faces
## are clockwise, so its corners are handed to SurfaceTool in this order, as the 3DS path does.
const A3D_CORNER_ORDER: PackedInt32Array = [0, 2, 1]
const DETAILS_FILE: String = "details.png"
const LIGHTMAP_FILE: String = "lightmap.jpg"
## Animated paints. The most frames one paint may have: the owner's sheets run up to 256 (32 fps, 1024x1024 sheets of 64x64
## frames and 2048x2048 sheets of 128x128), and cutting a loop short would show a jump.
const MAX_ANIMATION_FRAMES: int = 256
const MIN_ANIMATION_FPS: float = 1.0
const MAX_ANIMATION_FPS: float = 60.0
## The memory budget of one paint: all its frames stay in memory uncompressed (RGB, plus the mipmaps), so a paint whose
## frames add up to more pixels than this is drawn as its static sheet. 256 frames of 128x128 (4.2 M) are inside it.
const MAX_ANIMATION_PIXELS: int = 8_000_000
## The largest frame side a `frame` object may declare (Image.MAX_WIDTH).
const MAX_FRAME_SIDE: int = 16384
const PAINT_SHADER_PATH: String = "res://scenes/tanks/tank_paint.gdshader"
const TRACK_SHADER_PATH: String = "res://scenes/tanks/tank_track.gdshader"
const BARREL_SHADER_PATH: String = "res://scenes/tanks/tank_barrel.gdshader"
## Each living tank shader's path -> its `_phantom` variant: the same body compiled with TANK_PHANTOM, which blends it at
## `phantom_alpha` (the spawn phantom, [method phantom_material_for]).
const PHANTOM_SHADER_PATHS: Dictionary = {
	PAINT_SHADER_PATH: "res://scenes/tanks/tank_paint_phantom.gdshader",
	TRACK_SHADER_PATH: "res://scenes/tanks/tank_track_phantom.gdshader",
	BARREL_SHADER_PATH: "res://scenes/tanks/tank_barrel_phantom.gdshader",
}
## How much of itself a plain (non-shader) tank material keeps while it is a phantom: the fallback tank, built when the
## owner's data folder is missing. The shader variants carry the same number as `phantom_alpha`.
const PHANTOM_ALPHA: float = 0.5
## Modification levels a hull or turret has (m0 .. m3).
const MODIFICATION_COUNT: int = 4
const UNITS_TO_METERS: float = 0.01
## Face-material name of the track faces inside a hull mesh.
const TRACK_MATERIAL_NAME: String = "tracks"
## Face-material name of a turret's spinning barrel (TankTurretDynamicSkin.as:13); only the vulcan's
## 3DS has one (checked: the other ten turrets carry no `barrel` material).
const BARREL_MATERIAL_NAME: String = "barrel"
## `new CylinderDynamicSkin(17 / 256)` (TankTurretDynamicSkin.as:78): the strip of details.png under the
## barrel repeats every 17 texels of a 256-texel atlas — one hexagon facet — so a U shift wraps there.
const BARREL_UV_PERIOD: float = 17.0 / 256.0
## How hot a turret gets in the vulcan's burn (0..1) and where: (model z where the heat starts, z where it is
## complete, weight, noise cells per metre) — the muzzle end, -Z, of a turret whose barrel points that way.
const TURRET_BURN_BIAS: float = 0.55
const TURRET_BURN_ZONE: Vector4 = Vector4(-0.2, -1.9, 0.75, 3.2)
## A hull's hot zone, as shares of its own length from the rear edge (+Z): the heat starts this far in and is
## complete this far in — the engine deck, whatever the hull's size.
const HULL_BURN_ZONE_START: float = 0.30
const HULL_BURN_ZONE_FULL: float = 0.08
## Where a hull's deck is measured ([member Part.deck_top_y]), as shares of its box: this far in from the rear edge (+Z)
## along its length — where the burn's deck fire stands (TankBurnEffect.DECK_FROM_REAR is this number) — and across it at
## the centre and this far either side of the centre.
const HULL_DECK_FROM_REAR: float = 0.18
const HULL_DECK_SAMPLE_SPREAD: float = 0.25
## The grid Mesh.get_faces() snaps a mesh's vertices to, metres (the engine's TriangleMesh welds them on it): the deck is
## measured on triangles snapped the same way.
const MESH_FACES_SNAP: Vector3 = Vector3(0.0001, 0.0001, 0.0001)
const HULL_OBJECT_NAME: String = "hull"
const TURRET_OBJECT_NAME: String = "turret"
const MOUNT_PREFIX: String = "mount"
const MUZZLE_PREFIX: String = "muzzle"
const FLAG_MOUNT_NAME: String = "fmnt"
## A turret object whose lower-cased name holds this is a weapon-hit box helper ([method _is_hit_box_name]).
const HIT_BOX_NAME: String = "box"
## Tank3D.EXCLUDED: the marker objects the original never draws.
const EXCLUDED_OBJECT_PATTERN: String = "^(box.*|fmnt.*|muzzle.*|laser|rocket)$"
## Catalog item id -> data folder name. The catalog calls the flamethrower `firebird`.
const ITEM_FOLDER_ALIASES: Dictionary = { "firebird": "flamethrower" }
## The 1x1 colour of a paint nobody can describe: no colour map file and no catalog colour (a paint the catalog does not
## list yet or any more). The original's Tank3D.getDefaultColorMap() is a grey; the garage shows the default green instead
## (owner request of 2026-10-06: a removed paint falls back to green), so the tank, TankModel.DEFAULT_PAINT_COLOR and the
## server's default paint agree, and a missing paint is not a grey tank.
const DEFAULT_PAINT_COLOR: Color = Color(0.298039, 0.478431, 0.235294)
## A 0x4160 frame whose basis determinant is smaller than this cannot be inverted.
const DEGENERATE_FRAME_EPSILON: float = 1e-8
## Below these a keyframer rotation key is treated as no rotation (PropLibrary uses the same).
const MIN_ROTATION_AXIS: float = 1e-6
const MIN_ROTATION_ANGLE: float = 1e-9
## Guard against a malformed keyframer whose parent links form a cycle.
const PARENT_CHAIN_LIMIT: int = 32
## 3DS smoothing masks are 32 bits.
const SMOOTH_GROUP_BITS: int = 32
## Vertices closer than this (Tanki units) share a normal, like the original's
## Mesh.calculateVerticesNormalsBySmoothingGroups(0.01).
const NORMAL_WELD_UNITS: float = 0.01

## "hull|hunter|0" -> Part, or null when the part cannot be built.
static var _parts: Dictionary = {}
## Colormap key -> Texture2D. The key is the paint id for a paint that has a colour map file and
## "<id>#rrggbb" for one that falls back to the 1x1 catalog colour, because that texture IS the
## colour (see get_colormap()).
static var _colormaps: Dictionary = {}
## The _flat_colormap() fallbacks of _colormaps, under the same keys. They are the only cached
## textures that are not also in _textures, which is what cached_texture_bytes() needs to know.
static var _flat_colormaps: Dictionary = {}
## "hull|hunter|0|green" -> ShaderMaterial.
static var _paint_materials: Dictionary = {}
## "turret|vulcan|0|green" -> ShaderMaterial, the paint material with the barrel's U slide.
static var _barrel_materials: Dictionary = {}
## "hull|hunter|0" -> ShaderMaterial.
static var _track_materials: Dictionary = {}
## Absolute file path -> ImageTexture (details and lightmap of every part, and every colormap file).
static var _textures: Dictionary = {}
## Paint id -> file name below <root>/colormaps, from colormaps.json.
static var _colormap_index: Dictionary = {}
## Data folder the loaded _colormap_index belongs to ("" = not read yet).
static var _colormap_index_root: String = ""
## Paint id -> the paint's usable `frame` object ([method parse_frame_spec]), from colormaps.json; only animated paints.
static var _colormap_frames: Dictionary = {}
## Colour map file path -> [PaintAnimation], for every animated sheet that was decoded (the paints that wear it share it).
static var _animations: Dictionary = {}
## The animations that drive at least one material: all the ticker has to look at.
static var _driven: Array[PaintAnimation] = []
## True while [method _tick] is connected to the tree's process_frame.
static var _ticker_connected: bool = false
static var _paint_shader: Shader = null
static var _track_shader: Shader = null
static var _barrel_shader: Shader = null
## Living tank shader path -> its phantom variant, loaded the first time a phantom needs it.
static var _phantom_shaders: Dictionary = {}
## Cached material -> its phantom twin ([method phantom_material_for]); one per cached material, shared by every tank.
static var _phantom_twins: Dictionary = {}
## Set by the dev tools to read another data folder than the project setting's.
static var _data_folder_override: String = ""
static var _gltf_folder_override: String = ""
## Set by the dev tools to read another model format than the project setting's.
static var _model_format_override: String = ""

## Off-thread preparation (perf pass, research perf.md C1). A part's CPU half — the 3DS parse, the normal smoothing,
## the mesh arrays and the texture decodes with their mipmaps, [method _prepare_part] — can run on a WorkerThreadPool
## thread ([method prepare_part], [method prepare_colormap]); the RenderingServer objects (meshes, textures) are
## always made on the main thread, by [method collect_prepared] or by the [method get_part] / [method get_colormap] that
## needs the result first (which waits for a task still running). A cold part cost 6 ms on the main thread, 4 of them
## decoding its two textures (scratchpad parts_probe), and a joining tank's hull, turret and colour map were built one
## after the other in the frame of the join.
## Part cache key -> WorkerThreadPool task id, from the start of the task until its result is collected.
static var _part_tasks: Dictionary = {}
## Absolute image path -> task id, the same for one texture file (a colour map).
static var _image_tasks: Dictionary = {}
## Part cache key -> [PreparedPart] (null when the part cannot be built), written by the task.
static var _prepared_parts: Dictionary = {}
## Absolute image path -> [DecodedColormap] (its image is null when the file is missing or undecodable), written by the task.
static var _prepared_images: Dictionary = {}
## Guards [member _prepared_parts] and [member _prepared_images], the only state a task writes.
static var _prepared_mutex: Mutex = Mutex.new()


## One hull or turret modification: its meshes, its two textures and the points other systems need.
class Part extends RefCounted:
	var kind: Kind = Kind.HULL
	## Catalog id (`firebird`, not `flamethrower`).
	var item_id: String = ""
	## Data folder name (`flamethrower`).
	var folder_name: String = ""
	var modification: int = 0
	## The skin this part is ("" = the standard part), e.g. "railgun_xt" (docs/GARAGE_2017_2019_SPEC.md §4.2).
	var skin_id: String = ""
	## The modification whose mesh the part is built from: [member modification] for a standard part; for a skin the
	## one its package names (§4.4: 3 for every skin now), whatever modification the tank owns.
	var geometry_modification: int = 0
	## Absolute folder the three files were read from.
	var source_folder: String = ""
	## Cache key, "hull|hunter|0" ("turret|railgun|1|railgun_xt" for a skin).
	var cache_key: String = ""
	## The drawn surface: a hull without its track faces, or the whole turret.
	var body_mesh: ArrayMesh = null
	## A hull's track surfaces, [left, right] (left = the -x side). Empty for a turret.
	var track_meshes: Array[ArrayMesh] = []
	## UV units the track texture advances per metre travelled (TrackSkin's ratio, per metre).
	var track_uv_per_metre: float = 0.0
	## A turret's spinning-barrel surface (the `barrel` face group, split out so it can scroll on its own
	## instance); null for every hull and for every turret but the vulcan.
	var barrel_mesh: ArrayMesh = null
	## UV units the barrel strip slides along U per radian the barrel turns: CylinderDynamicSkin's
	## `radius × real2UVratio` (0.0628 on the vulcan).
	var barrel_uv_per_radian: float = 0.0
	## Local extents in Godot metres: x width, y height, z length. Named size_meters because
	## CONVENTIONS.md §2 forbids `size` (it shadows an engine member).
	var size_meters: Vector3 = Vector3.ZERO
	## Local bounding box of the part's own object, Godot metres.
	var bounds: AABB = AABB()
	## Hull only: where the turret sits, hull-local metres (x is 0, y the hull top).
	var mount: Vector3 = Vector3.ZERO
	## Hull only: the height of the drawn surface (the hull without its tracks) at the deck, hull-local metres — the
	## highest triangle straight below three points across the deck, [constant HULL_DECK_FROM_REAR] of the length in from
	## the rear, where the burn's deck fire stands (TankBurnEffect). Measured from the body arrays when the part is
	## prepared ([method _measure_deck]), so nothing reads the mesh back from the GPU; -INF for a turret and when no
	## triangle lies below those points.
	var deck_top_y: float = -INF
	## Turret only: shot origins in turret-local metres, in object-name order (muzzle01, 02, 04).
	var muzzles: Array[Vector3] = []
	## Turret only: the `fmnt` flag mount, turret-local metres.
	var flag_mount: Vector3 = Vector3.ZERO
	## Turret only: RSC's weapon-hit boxes (`Jybupow`, `AS/obfuscation/jebucahu/Jybupow.as:14-23`, from the `box*` helpers,
	## `O/jebucahu/Dego.as:66-87`; one box of the whole turret mesh when a file has none, `:79-85`), turret-local Godot
	## metres: each transform's basis is the box's rotation, its origin the box centre; the matching full sizes below.
	var hit_box_transforms: Array[Transform3D] = []
	var hit_box_sizes: PackedVector3Array = PackedVector3Array()
	## Turret only: the `laser` marker, turret-local metres — where the Striker's sight beam starts. Only a glTF package
	## that names it carries it ([member has_laser]); the 72 standard parts do not (shaft's marker is read by no weapon).
	var laser: Vector3 = Vector3.ZERO
	var has_laser: bool = false
	## details.png of this modification (RGBA, its alpha is the paint mask).
	var details: Texture2D = null
	## lightmap.jpg of this modification (baked AO).
	var lightmap: Texture2D = null
	## Every object name the model file holds, in file order (an A3D file's nodes, markers included).
	var object_names: PackedStringArray = PackedStringArray()
	## Warnings Model3DS reported for this file; empty for all 72 of the owner's files (an A3D file with
	## a warning is not used: the part falls back to its object.3ds).
	var load_warnings: PackedStringArray = PackedStringArray()
	## The file the part was built from: object.glb, object.a3d or object.3ds.
	var model_file: String = ""

	## True when the part has track surfaces (every hull does; no turret has).
	func has_tracks() -> bool:
		return track_meshes.size() == 2

	## True when the part has a spinning barrel surface (the vulcan's turret).
	func has_barrel() -> bool:
		return barrel_mesh != null


## What [method _prepare_part] hands [method _finish_part]: the [Part] with its numbers, and the data its meshes and
## textures are made from on the main thread.
class PreparedPart extends RefCounted:
	var part: Part = null
	## SurfaceTool.commit_to_arrays() of each surface; empty = no such surface.
	var body_arrays: Array = []
	var body_name: String = ""
	var barrel_arrays: Array = []
	var barrel_name: String = ""
	## [left, right] when the part has tracks, else empty.
	var track_arrays: Array[Array] = []
	var track_names: PackedStringArray = PackedStringArray()
	var details_path: String = ""
	var details_image: Image = null
	var lightmap_path: String = ""
	var lightmap_image: Image = null


## What decoding a colour map file gives, made on any thread: the static image with its mipmaps, or, for an animated paint,
## its frames with theirs ([method slice_frames]). Both empty when the file is missing or undecodable.
class DecodedColormap extends RefCounted:
	var image: Image = null
	var frames: Array[Image] = []
	var fps: float = 0.0


## One animated paint (see "ANIMATED PAINTS" in the header): the frame textures, the clock and the materials it drives.
class PaintAnimation extends RefCounted:
	## The colour map file the frames were cut from.
	var file_path: String = ""
	## Frame k is cell k of the sheet, row-major. One mipmapped texture each, all of the frame size; frames[0] is what
	## [method TankParts.get_colormap] returns.
	var frames: Array[ImageTexture] = []
	var fps: float = 0.0
	## The frame the registered materials show; -1 until the first step.
	var current_frame: int = -1
	## The cached paint and barrel materials wearing this paint — those and no copy of them.
	var materials: Array[ShaderMaterial] = []
	## Their spawn-phantom twins ([method TankParts.phantom_material_for]), shown the same frame: a phantom of an animated
	## paint keeps moving. Not counted as driven materials ([method TankParts.animated_material_count]).
	var twins: Array[ShaderMaterial] = []

	func frame_count() -> int:
		return frames.size()


## The owner's tank data folder: the [game] tanks/data_folder setting, or the tools' override.
static func data_folder() -> String:
	if not _data_folder_override.is_empty():
		return _data_folder_override
	return String(ProjectSettings.get_setting(DATA_FOLDER_SETTING, ""))


## Points the loader at another data folder (dev tools only). Clears the cache, which is keyed by
## kind|id|mod and would otherwise hand out parts built from the previous folder.
static func set_data_folder(folder_path: String) -> void:
	if _data_folder_override == folder_path:
		return
	_data_folder_override = folder_path
	clear_cache()


## The model file format parts are built from: the [game] tanks/model_format setting, or the tools'
## override. Unknown values retain the legacy object.3ds behavior.
static func model_format() -> String:
	if not _model_format_override.is_empty():
		return _model_format_override
	return String(ProjectSettings.get_setting(MODEL_FORMAT_SETTING, MODEL_FORMAT_3DS))


## Makes the loader read another model format (dev tools only). Clears the cache, like
## [method set_data_folder]: it holds parts built from the other format's files.
static func set_model_format(format: String) -> void:
	if _model_format_override == format:
		return
	_model_format_override = format
	clear_cache()


## Converted, self-contained tank GLBs; independent of the original paint/source data root.
static func gltf_folder() -> String:
	if not _gltf_folder_override.is_empty():
		return _gltf_folder_override
	var folder: String = String(ProjectSettings.get_setting(GLTF_FOLDER_SETTING, "res://../gamedata/tanks_gltf"))
	# Development assets live beside the client; packaged paths must stay res:// for PCK lookup.
	return ProjectSettings.globalize_path(folder) if folder.begins_with("res://../") else folder


static func set_gltf_folder(folder_path: String) -> void:
	if _gltf_folder_override == folder_path:
		return
	_gltf_folder_override = folder_path
	clear_cache()


## Hull levels per model band (owner, 2026-11-05: "level 10 the m1 model, level 20 m2, level 30 m3").
const HULL_LEVELS_PER_MODEL: int = 10

## The model folder (m0..m3) a part of [param modification] is drawn from (owner rebalance of 2026-11-05). A turret: always
## M3, whatever its modification ("make the weapon models all m3"; its shots keep their own modification's art,
## WeaponStats.art_modification). A hull, whose [param modification] is its level 0..30: M0 for levels 0..9, M1 for 10..19,
## M2 for 20..29 and M3 at level 30.
static func art_modification(kind: Kind, modification: int) -> int:
	if kind == Kind.HULL:
		return clampi(floori(float(modification) / float(HULL_LEVELS_PER_MODEL)), 0, MODIFICATION_COUNT - 1)
	return MODIFICATION_COUNT - 1


## Cache key of one part, "hull|hunter|0"; with a skin, "hull|hunter|0|hunter_xt" (docs/GARAGE_2017_2019_SPEC.md
## §4.4 item 4: `kind|id|mod|skin`). A skin id that [method is_skin_id] refuses counts as no skin.
static func part_key(kind: Kind, item_id: String, modification: int, skin_id: String = "") -> String:
	var key: String = "%s|%s|%d" % [_kind_name(kind), item_id.to_lower(), art_modification(kind, modification)]
	return "%s|%s" % [key, skin_id] if is_skin_id(skin_id) else key


## True for a usable skin id: lower-case letters, digits and "_" only (`<item>_<type>`). The id
## comes off the wire — another player's loadout — and becomes a folder name, so nothing else is let through.
static func is_skin_id(skin_id: String) -> bool:
	if skin_id.is_empty() or skin_id.length() > 64:
		return false
	for index: int in skin_id.length():
		var code: int = skin_id.unicode_at(index)
		if not ((code >= 0x61 and code <= 0x7A) or (code >= 0x30 and code <= 0x39) or code == 0x5F):
			return false
	return true


## The hull or turret modification, built once and shared. Null when the data folder has no such
## part (the result is cached too, so a missing folder is reported once). With [param skin_id] it is that skin of the
## item (see "SKINS" in the header) and null when the skin has no usable package — the caller then asks again without
## the skin.
static func get_part(kind: Kind, item_id: String, modification: int, skin_id: String = "") -> Part:
	var skin: String = skin_id if is_skin_id(skin_id) else ""
	var key: String = part_key(kind, item_id, modification, skin)
	if _parts.has(key):
		return _parts[key]
	if _part_tasks.has(key):
		# Being prepared ([method prepare_part]): take the worker's result, waiting for it if it is still running.
		_collect_part(key)
		return _parts.get(key, null)
	var part: Part = _build_part(kind, item_id, modification, key, skin)
	_parts[key] = part
	return part


## Starts building the part on a WorkerThreadPool thread when it is neither built nor being built (see
## [member _part_tasks]); true when it is built already. [method get_part] stays the one way to read a part: it takes
## the prepared result, and waits for it when it is not finished yet.
static func prepare_part(kind: Kind, item_id: String, modification: int, skin_id: String = "") -> bool:
	var skin: String = skin_id if is_skin_id(skin_id) else ""
	var key: String = part_key(kind, item_id, modification, skin)
	if _parts.has(key):
		return true
	if _part_tasks.has(key):
		return false
	var task: Callable = Callable(TankParts as Script, &"_prepare_part_task").bind(kind, item_id, modification, key,
		data_folder(), model_format(), gltf_folder(), skin)
	_part_tasks[key] = WorkerThreadPool.add_task(task, false, "TankParts " + key)
	return false


## Starts decoding the paint's colour map file on a WorkerThreadPool thread when it is not cached or being decoded;
## true when [method get_colormap] would find everything cached (a paint without a file is a 1x1 colour, built at once).
static func prepare_colormap(paint_id: String, paint: Dictionary) -> bool:
	var key: String = paint_id.to_lower()
	if _colormaps.has(key):
		return true
	var file_name: String = colormap_file_name(key)
	if file_name.is_empty():
		return true
	var file_path: String = data_folder().path_join(COLORMAPS_FOLDER).path_join(file_name)
	if _textures.has(file_path):
		return true
	if _image_tasks.has(file_path):
		return false
	# An animated paint's sheet is cut into its frames on the worker too; the spec is read here, on the main thread.
	var task: Callable = Callable(TankParts as Script, &"_prepare_image_task").bind(file_path, colormap_frame_spec(key))
	_image_tasks[file_path] = WorkerThreadPool.add_task(task, false, "TankParts " + file_name)
	return false


## True while a part or a texture is being prepared, or is prepared and not collected yet.
static func has_pending_preparation() -> bool:
	return not _part_tasks.is_empty() or not _image_tasks.is_empty()


## Makes the meshes and textures of every preparation a worker has finished (main thread only), so the build that
## needs them later finds them cached. Tasks still running are left alone.
static func collect_prepared() -> void:
	for key: String in _part_tasks.keys():
		if WorkerThreadPool.is_task_completed(int(_part_tasks[key])):
			_collect_part(key)
	for file_path: String in _image_tasks.keys():
		if WorkerThreadPool.is_task_completed(int(_image_tasks[file_path])):
			_collect_image(file_path)


## The paint's colour map, cached per paint id. Resolution order: the id's entry in colormaps.json
## (which is where `sandstone` -> Sandstone.jpg and `cobalt` -> special/Cobalt.jpg come from), then
## <Capitalised id>.jpg in the colormaps folder, then a 1x1 texture built from the catalog's
## paint.color -- which is exactly what Green.jpg and Blue.jpg already are.
##
## The file is resolved BEFORE the cache is read, because the two catalog paints that have no file
## (`purple` and `nordic`, TANK_MODELS.md §5) are built from [param paint], and the same id can be
## asked for with different colours in one session: garage.gd reads the paint object out of the
## catalog and gets {} whenever the catalog does not list the equipped id, which GARAGE_SPEC §3
## requires the preview to survive. Caching those under the id alone would pin the first colour --
## including the DEFAULT_PAINT_COLOR of a {} paint -- for the rest of the session, and the
## rebuild TankModel.signature() triggers on a colour change would silently produce the same wrong
## tank. So a fallback paint is keyed (and stamped) "<id>#rrggbb", which also carries the colour
## into _colormap_key() and through it into the per-paint material cache. A paint that resolves to
## a file is unaffected and keeps the plain id.
##
## An animated paint (see "ANIMATED PAINTS" in the header) gives its frame 0, at the frame's size, and every other frame
## carries the same resource name — the material cache and mp_client's colour-map key read it, whichever frame is shown.
static func get_colormap(paint_id: String, paint: Dictionary) -> Texture2D:
	var key: String = paint_id.to_lower()
	var file_name: String = colormap_file_name(key)
	if file_name.is_empty():
		key = "%s#%s" % [key, _paint_color(paint).to_html(false)]
	if _colormaps.has(key):
		return _colormaps[key]
	var texture: Texture2D = null
	if not file_name.is_empty():
		texture = _get_texture(data_folder().path_join(COLORMAPS_FOLDER).path_join(file_name), colormap_frame_spec(key))
	if texture == null:
		texture = _flat_colormap(_paint_color(paint))
		_flat_colormaps[key] = texture
	texture.resource_name = key
	var animation: PaintAnimation = get_paint_animation(texture)
	if animation != null:
		for frame: ImageTexture in animation.frames:
			frame.resource_name = key
	_colormaps[key] = texture
	return texture


## The animation [param colormap] is a frame of — frame 0 from [method get_colormap], or any other, such as the one a material
## shows now — or null for a static colour map.
static func get_paint_animation(colormap: Texture2D) -> PaintAnimation:
	if colormap == null:
		return null
	for animation: PaintAnimation in _animations.values():
		if animation.frames.has(colormap):
			return animation
	return null


## The part's paint material for this colormap, cached per kind|id|mod|paint. Of an animated paint ([param colormap] is
## any of its frames) it is the one material every tank of the part shares, and it shows the paint's current frame.
static func make_paint_material(part: Part, colormap: Texture2D) -> ShaderMaterial:
	if part == null:
		return null
	var key: String = "%s|%s" % [part.cache_key, _colormap_key(colormap)]
	if _paint_materials.has(key):
		return _paint_materials[key]
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _get_paint_shader()
	material.set_shader_parameter(&"details_texture", part.details)
	material.set_shader_parameter(&"lightmap_texture", part.lightmap)
	material.set_shader_parameter(&"colormap_texture", colormap)
	material.set_shader_parameter(&"colormap_uv_scale", _colormap_uv_scale(part.details, colormap))
	# The burn's heat zone (tank_burn.gdshaderinc): a hull heats at its rear deck, a turret at the muzzle end,
	# which is the model's -Z, and a little less than a hull's deck. Owner-directed look, not from the
	# reference (docs/WEAPONS_SPEC.md §6.4).
	if part.kind == Kind.TURRET:
		material.set_shader_parameter(&"burn_bias", TURRET_BURN_BIAS)
		material.set_shader_parameter(&"burn_zone", TURRET_BURN_ZONE)
	else:
		material.set_shader_parameter(&"burn_zone", hull_burn_zone(part, 1.0))
	material.resource_name = key
	_paint_materials[key] = material
	_register_animated_material(material, colormap)
	return material


## The hull's track material, cached per kind|id|mod and shared by both of its tracks: the scroll is
## a per-instance uniform, so a MeshInstance3D sets its own with
## set_instance_shader_parameter(&"track_scroll", metres_travelled * part.track_uv_per_metre).
static func make_track_material(part: Part) -> ShaderMaterial:
	if part == null:
		return null
	if _track_materials.has(part.cache_key):
		return _track_materials[part.cache_key]
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _get_track_shader()
	# RSC's `new TrackMaterial(hull.details)` (AS/obfuscation/zosehicat/Now.as `hidysyv`): the details alone, no lightmap.
	material.set_shader_parameter(&"details_texture", part.details)
	material.set_shader_parameter(&"burn_zone", hull_burn_zone(part, 0.5))
	material.resource_name = part.cache_key
	_track_materials[part.cache_key] = material
	return material


## The barrel's paint material for this colormap, cached per kind|id|mod|paint: the paint material
## plus [b]barrel_scroll[/b], a per-instance uniform in UV units (write it with
## MeshInstance3D.set_instance_shader_parameter(&"barrel_scroll", …), wrapped into
## [constant BARREL_UV_PERIOD]). At a scroll of 0 it draws exactly what [method make_paint_material]
## does.
static func make_barrel_material(part: Part, colormap: Texture2D) -> ShaderMaterial:
	if part == null:
		return null
	var key: String = "%s|%s" % [part.cache_key, _colormap_key(colormap)]
	if _barrel_materials.has(key):
		return _barrel_materials[key]
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _get_barrel_shader()
	material.set_shader_parameter(&"details_texture", part.details)
	material.set_shader_parameter(&"lightmap_texture", part.lightmap)
	material.set_shader_parameter(&"colormap_texture", colormap)
	material.set_shader_parameter(&"colormap_uv_scale", _colormap_uv_scale(part.details, colormap))
	material.resource_name = key
	_barrel_materials[key] = material
	_register_animated_material(material, colormap)
	return material


## The burn zone (tank_burn.gdshaderinc `burn_zone`) of a hull: model z where the heat starts and where it is
## complete, measured from [param part]'s own box, [param weight], and the patch field's cells per metre.
static func hull_burn_zone(part: Part, weight: float) -> Vector4:
	var rear: float = part.bounds.end.z
	var length: float = part.bounds.size.z
	return Vector4(rear - HULL_BURN_ZONE_START * length, rear - HULL_BURN_ZONE_FULL * length, weight, 3.2)


## Drops every cached part, texture, colormap and material, the animated paints' frames with them and the ticker that
## drives them. A preparation still running is waited for first and its result dropped with the rest, so no worker writes
## into the emptied caches afterwards.
static func clear_cache() -> void:
	for task: Variant in _part_tasks.values():
		WorkerThreadPool.wait_for_task_completion(int(task))
	for task: Variant in _image_tasks.values():
		WorkerThreadPool.wait_for_task_completion(int(task))
	_part_tasks.clear()
	_image_tasks.clear()
	_prepared_mutex.lock()
	_prepared_parts.clear()
	_prepared_images.clear()
	_prepared_mutex.unlock()
	_stop_ticker()
	_driven.clear()
	_animations.clear()
	_parts.clear()
	_colormaps.clear()
	_flat_colormaps.clear()
	_paint_materials.clear()
	_barrel_materials.clear()
	_track_materials.clear()
	_phantom_twins.clear()
	_textures.clear()
	_colormap_index.clear()
	_colormap_frames.clear()
	_colormap_index_root = ""


## The spawn phantom's look of a living tank [param material] (owner request of 2026-10-14, "fix player spawns without
## phantom"): the same material on its `_phantom` shader, alpha blended at `phantom_alpha`. The Mobile renderer ignores
## GeometryInstance3D.transparency, so the half transparency has to be the material's own. One twin per cached material,
## shared by every tank that wears it (all per-tank state is per instance, on the mesh); a paint, barrel or track material
## of the three tank shaders gets a ShaderMaterial copy that keeps every parameter, an animated paint's copy is driven with
## the paint's own materials, any other [BaseMaterial3D] a plain alpha-blended copy and anything else itself.
static func phantom_material_for(material: Material) -> Material:
	if material == null:
		return null
	if _phantom_twins.has(material):
		return _phantom_twins[material] as Material
	var twin: Material = material
	var source: ShaderMaterial = material as ShaderMaterial
	if source != null:
		var variant: Shader = alpha_shader_for(source.shader)
		if variant != null:
			var copy: ShaderMaterial = source.duplicate() as ShaderMaterial
			copy.shader = variant
			twin = copy
			for animation: PaintAnimation in _driven:
				if animation.materials.has(source):
					animation.twins.append(copy)
					break
	elif material is BaseMaterial3D:
		var plain: BaseMaterial3D = material.duplicate() as BaseMaterial3D
		plain.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var tint: Color = plain.albedo_color
		tint.a *= PHANTOM_ALPHA
		plain.albedo_color = tint
		twin = plain
	_phantom_twins[material] = twin
	return twin


## The alpha-blended (`_phantom`) variant of the living tank shader [param life_shader] (matched by resource path), or null
## for any other shader: the same body drawn at `phantom_alpha`. Worn by the spawn phantom ([method phantom_material_for])
## and by the corpse's fade (PlayerTank._corpse_fade_material_for, RSC Nava.as:54-63).
static func alpha_shader_for(life_shader: Shader) -> Shader:
	if life_shader == null:
		return null
	var path: String = life_shader.resource_path
	if not PHANTOM_SHADER_PATHS.has(path):
		return null
	if not _phantom_shaders.has(path):
		_phantom_shaders[path] = load(String(PHANTOM_SHADER_PATHS[path])) as Shader
	return _phantom_shaders[path] as Shader


## Loads the three `_phantom` shader variants and draws each once on a box of EffectMaterial.WARM_SIZE_M in front of
## [param camera], for WeaponWarmup behind the loading overlay (perf fix of 2026-10-17, OPTIMIZATION_RESULTS.md: loaded on first use, the
## barrel variant's load and compile landed on the first respawn of a vulcan in the battle, a 28 ms frame in
## tools/perf_battle, and the paint and track variants on the local tank's first spawn). Returns the nodes it made.
static func warm_phantom(field: Node3D, camera: Camera3D) -> Array[Node]:
	var nodes: Array[Node] = []
	if field == null or camera == null or not field.is_inside_tree():
		return nodes
	var spot: Vector3 = EffectMaterial.warm_spot(camera)
	for life_path: String in PHANTOM_SHADER_PATHS:
		if not _phantom_shaders.has(life_path):
			_phantom_shaders[life_path] = load(String(PHANTOM_SHADER_PATHS[life_path])) as Shader
		var variant: Shader = _phantom_shaders[life_path] as Shader
		if variant == null:
			continue
		var box: MeshInstance3D = MeshInstance3D.new()
		box.name = "PhantomWarmBox"
		var mesh: BoxMesh = BoxMesh.new()
		mesh.size = Vector3.ONE * EffectMaterial.WARM_SIZE_M
		box.mesh = mesh
		box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		box.layers = GraphicsSettings.PLAYER_TANK_VISUAL_LAYER
		box.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		var material: ShaderMaterial = ShaderMaterial.new()
		material.shader = variant
		box.material_override = material
		field.add_child(box)
		box.global_position = spot
		nodes.append(box)
	return nodes


# --- Animated paints -----------------------------------------------------------------------------


## The frame an animation of [param num_frames] frames at [param fps] shows at [param msec] on the monotonic clock
## (Time.get_ticks_msec()): the frames follow one another from time 0 and the sequence repeats. A pure function of the
## clock, so every tank of a paint shows the same frame and the speed does not depend on the frame rate.
static func frame_index_at(msec: int, fps: float, num_frames: int) -> int:
	if num_frames <= 1 or fps <= 0.0:
		return 0
	return posmod(floori(float(msec) * fps / 1000.0), num_frames)


## The usable `frame` object of the paint's colormaps.json entry, as [method parse_frame_spec] reads it; empty for a static
## paint and for one whose `frame` object is malformed. Not yet held against the sheet: that happens where the sheet is
## decoded ([method animation_problem]).
static func colormap_frame_spec(paint_id: String) -> Dictionary:
	_read_colormap_index()
	return _colormap_frames.get(paint_id, {})


## A colormaps.json `frame` object, { "frameWidth", "frameHeight", "fps", "numFrames" } (TL's frame.json may carry
## `imageWidth` / `imageHeight` beside them, which are not needed), as { "frame_width", "frame_height", "fps": float,
## "num_frames" }. The sizes and the count must be positive whole numbers (JSON reads them as floats; 8.0 is whole), the
## fps a number: it is clamped to [constant MIN_ANIMATION_FPS] .. [constant MAX_ANIMATION_FPS], the count to
## [constant MAX_ANIMATION_FRAMES]. Anything else is not an animation and gives {}.
static func parse_frame_spec(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var source: Dictionary = raw
	var frame_width: int = _whole_number(source.get("frameWidth"))
	var frame_height: int = _whole_number(source.get("frameHeight"))
	var count: int = _whole_number(source.get("numFrames"))
	var fps: Variant = source.get("fps")
	if frame_width < 1 or frame_height < 1 or count < 1 or frame_width > MAX_FRAME_SIDE or frame_height > MAX_FRAME_SIDE:
		return {}
	if not (fps is int or fps is float) or not is_finite(float(fps)):
		return {}
	return {
		"frame_width": frame_width,
		"frame_height": frame_height,
		"fps": clampf(float(fps), MIN_ANIMATION_FPS, MAX_ANIMATION_FPS),
		"num_frames": mini(count, MAX_ANIMATION_FRAMES),
	}


## How many frames a sheet of [param sheet_size] holds for the [param spec] ([method parse_frame_spec]): its `numFrames`,
## capped to the whole frames the sheet's grid has (a margin right of or below the grid is no frame, and the grid may have
## more cells than `numFrames`) and to [constant MAX_ANIMATION_FRAMES]. 0 when not even one frame fits.
static func animation_frame_count(sheet_size: Vector2i, spec: Dictionary) -> int:
	var frame_width: int = int(spec.get("frame_width", 0))
	var frame_height: int = int(spec.get("frame_height", 0))
	if frame_width < 1 or frame_height < 1 or frame_width > sheet_size.x or frame_height > sheet_size.y:
		return 0
	@warning_ignore("integer_division")
	var cells: int = (sheet_size.x / frame_width) * (sheet_size.y / frame_height)
	return mini(mini(int(spec.get("num_frames", 0)), cells), MAX_ANIMATION_FRAMES)


## Why the [param spec] cannot animate a sheet of [param sheet_size] — the frame does not fit, or its frames would hold
## more than [constant MAX_ANIMATION_PIXELS] pixels — or "" when it can.
static func animation_problem(sheet_size: Vector2i, spec: Dictionary) -> String:
	if spec.is_empty():
		return "has no usable frame object"
	var count: int = animation_frame_count(sheet_size, spec)
	var frame_width: int = int(spec.get("frame_width", 0))
	var frame_height: int = int(spec.get("frame_height", 0))
	if count < 1:
		return "its %dx%d frame does not fit the %dx%d sheet" % [frame_width, frame_height, sheet_size.x, sheet_size.y]
	if count * frame_width * frame_height > MAX_ANIMATION_PIXELS:
		return "its %d frames of %dx%d hold %d pixels, over the budget of %d" % [
			count, frame_width, frame_height, count * frame_width * frame_height, MAX_ANIMATION_PIXELS]
	return ""


## The frames of [param sheet], one [Image] each ([method Image.get_region], no mipmaps): frame k is cell k of the grid
## the [param spec] describes, counted row-major — left to right, then top to bottom. Empty when the spec cannot animate
## the sheet ([method animation_problem]). Safe on any thread.
static func slice_frames(sheet: Image, spec: Dictionary) -> Array[Image]:
	var frames: Array[Image] = []
	if sheet == null or not animation_problem(sheet.get_size(), spec).is_empty():
		return frames
	var frame_width: int = int(spec["frame_width"])
	var frame_height: int = int(spec["frame_height"])
	@warning_ignore("integer_division")
	var columns: int = sheet.get_width() / frame_width
	for index: int in animation_frame_count(sheet.get_size(), spec):
		@warning_ignore("integer_division")
		var row: int = index / columns
		frames.append(sheet.get_region(Rect2i((index % columns) * frame_width, row * frame_height, frame_width, frame_height)))
	return frames


## Shows every driven paint's frame for [param msec] on its materials, and returns how many materials were written (0
## when no paint changed frame since the last call). The ticker calls it every frame with the clock; tools call it with a
## time of their own.
static func advance_animations(msec: int) -> int:
	var written: int = 0
	for animation: PaintAnimation in _driven:
		written += _step_animation(animation, msec)
	return written


## True while the ticker is connected to the tree's process_frame, which it is only while a paint and barrel material of an
## animated paint exists: an animated paint nobody wears, and every static paint, cost nothing per frame.
static func is_animating() -> bool:
	return _ticker_connected


## How many cached materials the ticker drives.
static func animated_material_count() -> int:
	var total: int = 0
	for animation: PaintAnimation in _driven:
		total += animation.materials.size()
	return total


## Gives a material just built for [param colormap] to the paint's animation, when it is one: the material is set to the
## frame the paint's other materials show, and the ticker is started. Only the cached originals pass through here, which is
## why a duplicate — the wreck's — is never driven.
static func _register_animated_material(material: ShaderMaterial, colormap: Texture2D) -> void:
	var animation: PaintAnimation = get_paint_animation(colormap)
	if animation == null or animation.frame_count() < 2:
		return
	# The others first, to the clock's frame: then the new one joins them on the same frame whatever the order.
	_step_animation(animation, Time.get_ticks_msec())
	if animation.materials.is_empty():
		_driven.append(animation)
	animation.materials.append(material)
	material.set_shader_parameter(&"colormap_texture", animation.frames[animation.current_frame])
	_start_ticker()


## One animation to the frame of [param msec]; the number of materials written, 0 when the frame did not change.
static func _step_animation(animation: PaintAnimation, msec: int) -> int:
	var index: int = frame_index_at(msec, animation.fps, animation.frame_count())
	if index == animation.current_frame:
		return 0
	animation.current_frame = index
	var frame: ImageTexture = animation.frames[index]
	for material: ShaderMaterial in animation.materials:
		material.set_shader_parameter(&"colormap_texture", frame)
	for twin: ShaderMaterial in animation.twins:
		twin.set_shader_parameter(&"colormap_texture", frame)
	return animation.materials.size()


## The ticker: [method _tick] on the tree's process_frame, which runs while the tree is paused too. No Node of its own, so
## there is nothing to add to a scene or to free; without a SceneTree (a tool run some other way) the materials keep the
## frame they were built with. [method clear_cache] disconnects it.
static func _start_ticker() -> void:
	if _ticker_connected:
		return
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	tree.process_frame.connect(Callable(TankParts as Script, &"_tick"))
	_ticker_connected = true


static func _stop_ticker() -> void:
	if not _ticker_connected:
		return
	_ticker_connected = false
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var tick: Callable = Callable(TankParts as Script, &"_tick")
	if tree.process_frame.is_connected(tick):
		tree.process_frame.disconnect(tick)


static func _tick() -> void:
	advance_animations(Time.get_ticks_msec())


## [param value] as an int when it is a whole number (JSON hands numbers over as floats), else -1.
static func _whole_number(value: Variant) -> int:
	if value is int:
		return value
	if value is float:
		var number: float = value
		if is_finite(number) and number == floorf(number) and absf(number) < 1.0e9:
			return int(number)
	return -1


## Decoded bytes of every texture the cache holds, mip chains included (dev tools report it).
##
## Colormaps loaded from a file are already counted under their path in _textures, so only the
## _flat_colormap() fallbacks are added on top. They are identified by the dictionary they were
## recorded in and never by their size: Green.jpg, Blue.jpg, Red.jpg and Orange.jpg are genuine 1x1
## files in the owner's data (TANK_MODELS.md §1), so a 1x1 test would count those a second time and
## would miss a fallback that was not 1x1.
static func cached_texture_bytes() -> int:
	var total: int = 0
	for path: String in _textures:
		var texture: Texture2D = _textures[path]
		if texture != null:
			total += texture.get_image().get_data().size()
	for key: String in _flat_colormaps:
		var colormap: Texture2D = _flat_colormaps[key]
		if colormap != null:
			total += colormap.get_image().get_data().size()
	# An animated paint's frame 0 is its entry in _textures; the other frames are held on top of it.
	for animation: PaintAnimation in _animations.values():
		for index: int in range(1, animation.frame_count()):
			total += animation.frames[index].get_image().get_data().size()
	return total


# --- Building a part -----------------------------------------------------------------------------


## The part, built on the calling thread: [method _prepare_part], then [method _finish_part].
static func _build_part(kind: Kind, item_id: String, modification: int, key: String, skin_id: String = "") -> Part:
	return _finish_part(_prepare_part(kind, item_id, modification, key, data_folder(), model_format(), gltf_folder(),
		skin_id))


## The WorkerThreadPool task of [method prepare_part]: the CPU half, handed over under [member _prepared_mutex].
static func _prepare_part_task(kind: Kind, item_id: String, modification: int, key: String, root: String,
		format: String, gltf_root: String, skin_id: String = "") -> void:
	var prepared: PreparedPart = _prepare_part(kind, item_id, modification, key, root, format, gltf_root, skin_id)
	_prepared_mutex.lock()
	_prepared_parts[key] = prepared
	_prepared_mutex.unlock()


## The WorkerThreadPool task of [method prepare_colormap]: one texture file decoded, with its mipmaps, or, for an animated
## paint ([param frame_spec], see [method parse_frame_spec]), cut into its frames, each with its mipmaps.
static func _prepare_image_task(file_path: String, frame_spec: Dictionary = {}) -> void:
	var decoded: DecodedColormap = _decode_colormap(file_path, frame_spec)
	_prepared_mutex.lock()
	_prepared_images[file_path] = decoded
	_prepared_mutex.unlock()


## The result of the part task for [param key] into [member _parts] (main thread), waiting for the task if it is
## still running.
static func _collect_part(key: String) -> void:
	var task: int = int(_part_tasks[key])
	_part_tasks.erase(key)
	WorkerThreadPool.wait_for_task_completion(task)
	_prepared_mutex.lock()
	var prepared: PreparedPart = _prepared_parts.get(key, null) as PreparedPart
	_prepared_parts.erase(key)
	_prepared_mutex.unlock()
	_parts[key] = _finish_part(prepared)


## The result of the image task for [param file_path] into [member _textures] (main thread), waiting for the task if
## it is still running.
static func _collect_image(file_path: String) -> void:
	var task: int = int(_image_tasks[file_path])
	_image_tasks.erase(file_path)
	WorkerThreadPool.wait_for_task_completion(task)
	_prepared_mutex.lock()
	var decoded: DecodedColormap = _prepared_images.get(file_path, null) as DecodedColormap
	_prepared_images.erase(file_path)
	_prepared_mutex.unlock()
	if not _textures.has(file_path):
		_texture_from_decoded(file_path, decoded)


## The main-thread half of a part: its meshes and textures, from what [method _prepare_part] made. Null in, null out.
static func _finish_part(prepared: PreparedPart) -> Part:
	if prepared == null:
		return null
	var part: Part = prepared.part
	part.body_mesh = _commit_mesh(prepared.body_arrays, prepared.body_name)
	if not prepared.barrel_arrays.is_empty():
		part.barrel_mesh = _commit_mesh(prepared.barrel_arrays, prepared.barrel_name)
	if prepared.track_arrays.size() == 2:
		part.track_meshes = [
			_commit_mesh(prepared.track_arrays[0], prepared.track_names[0]),
			_commit_mesh(prepared.track_arrays[1], prepared.track_names[1]),
		]
	part.details = _texture_for(prepared.details_path, prepared.details_image)
	part.lightmap = _texture_for(prepared.lightmap_path, prepared.lightmap_image)
	return part


## The CPU half of a part — everything but its RenderingServer objects — safe on any thread: it reads files and
## constants only and writes nothing shared. The caller captures the data root, format and glTF root before
## dispatching a worker, so a preparation never reads changing configuration.
static func _prepare_part(kind: Kind, item_id: String, modification: int, key: String, root: String,
		format: String, gltf_root: String = "", skin_id: String = "") -> PreparedPart:
	var folder_name: String = String(ITEM_FOLDER_ALIASES.get(item_id.to_lower(), item_id.to_lower()))
	var level: int = art_modification(kind, modification)
	var kind_folder: String = HULLS_FOLDER if kind == Kind.HULL else TURRETS_FOLDER
	if not skin_id.is_empty():
		# A skin is its glTF package and nothing else (see "SKINS" in the header): no A3D or 3DS of it exists, so the
		# model format is not asked and nothing is tried after it. Null sends the caller to the standard part.
		var skin_root: String = gltf_root if not gltf_root.is_empty() else gltf_folder()
		var skin_folder: String = skin_root.path_join(SKINS_FOLDER).path_join(kind_folder).path_join(folder_name).path_join(skin_id)
		return _prepare_part_gltf(kind, item_id, level, key, skin_folder, folder_name, skin_id)
	if format == MODEL_FORMAT_GLTF:
		# Main-thread callers and workers pass a captured root; the optional default keeps dev tools compatible.
		var converted_root: String = gltf_root if not gltf_root.is_empty() else gltf_folder()
		var converted_folder: String = converted_root.path_join(kind_folder).path_join(folder_name).path_join("m%d" % level)
		var from_gltf: PreparedPart = _prepare_part_gltf(kind, item_id, level, key, converted_folder, folder_name)
		if from_gltf != null:
			return from_gltf
		push_warning("TankParts: %s has no usable %s; trying original %s/%s" % [
			converted_folder, GLTF_MODEL_FILE, A3D_MODEL_FILE, MODEL_FILE])
	if root.is_empty():
		push_warning("TankParts: %s is not set" % DATA_FOLDER_SETTING)
		return null
	var folder: String = root.path_join(kind_folder).path_join(folder_name).path_join("m%d" % level)
	if not DirAccess.dir_exists_absolute(folder):
		push_warning("TankParts: %s has no folder %s" % [key, folder])
		return null
	if format == MODEL_FORMAT_A3D or format == MODEL_FORMAT_GLTF:
		var from_a3d: PreparedPart = _prepare_part_a3d(kind, item_id, level, key, folder, folder_name)
		if from_a3d != null:
			return from_a3d
		push_warning("TankParts: %s has no usable %s; reading %s" % [folder, A3D_MODEL_FILE, MODEL_FILE])
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(folder.path_join(MODEL_FILE))
	if bytes.is_empty():
		push_warning("TankParts: %s has no %s" % [folder, MODEL_FILE])
		return null
	var report: MapLoadReport = MapLoadReport.deferred()
	var model: Model3DS = Model3DS.parse(bytes, "%s/%s" % [folder_name, "m%d" % level], report)
	_report_warnings(report)
	if model == null:
		push_warning("TankParts: %s could not be parsed" % folder.path_join(MODEL_FILE))
		return null

	var prepared: PreparedPart = _new_prepared(kind, item_id, level, key, folder, folder_name, MODEL_FILE)
	var part: Part = prepared.part
	part.load_warnings = report.warnings
	for object_part: Model3DS.Part in model.parts:
		part.object_names.append(object_part.object_name)

	var body: Model3DS.Part = _find_body(model, kind)
	if body == null:
		push_warning("TankParts: %s has no %s object" % [key, _kind_name(kind)])
		return null
	# Every object's own space, exactly as props are placed: the pivot is subtracted AFTER the
	# inverse, in object-local axes (MAP_LOADER.md §1). This is what centres smoky m0/m1 on the
	# mount and drops railgun the 8 cm its pivot holds.
	var local: Transform3D = _object_space(body)
	part.bounds = _local_bounds(body, local)
	part.size_meters = part.bounds.size

	var groups: Array[PackedInt32Array] = _split_faces(body)
	var body_faces: PackedInt32Array = groups[0]
	var track_faces: PackedInt32Array = groups[1]
	var barrel_faces: PackedInt32Array = groups[2]
	var normals: Dictionary = _vertex_normals(body, local)
	prepared.body_arrays = _mesh_arrays(body, body_faces, local, normals)
	prepared.body_name = "%s/m%d/%s" % [folder_name, level, _kind_name(kind)]
	if prepared.body_arrays.is_empty():
		push_warning("TankParts: %s has no drawable faces" % key)

	if not barrel_faces.is_empty():
		# The normals above were averaged over the WHOLE object, so cutting the barrel out of the body
		# leaves no hard shading edge where the barrel meets the shoulder and the funnel around it.
		prepared.barrel_arrays = _mesh_arrays(body, barrel_faces, local, normals)
		prepared.barrel_name = "%s/m%d/barrel" % [folder_name, level]
		part.barrel_uv_per_radian = _cylinder_uv_per_radian(body, barrel_faces)

	if not track_faces.is_empty():
		var left: PackedInt32Array = PackedInt32Array()
		var right: PackedInt32Array = PackedInt32Array()
		for face: int in track_faces:
			# The two tracks never share a face: measured, every track face of every hull has all
			# three corners on one side (left |x| 0.60 m .. 1.85 m, right the mirror).
			if (local * body.vertices[body.indices[face * 3]]).x < 0.0:
				left.append(face)
			else:
				right.append(face)
		prepared.track_arrays = [_mesh_arrays(body, left, local, normals), _mesh_arrays(body, right, local, normals)]
		prepared.track_names = PackedStringArray([
			"%s/m%d/track_left" % [folder_name, level], "%s/m%d/track_right" % [folder_name, level]])
		part.track_uv_per_metre = _track_ratio(body, track_faces)

	if kind == Kind.HULL:
		var mount: Model3DS.Part = _find_prefixed(model, MOUNT_PREFIX)
		if mount == null:
			push_warning("TankParts: %s has no %s* object" % [key, MOUNT_PREFIX])
		else:
			part.mount = _marker_position(model, mount, body)
	else:
		var muzzle_names: PackedStringArray = PackedStringArray()
		for marker: Model3DS.Part in model.parts:
			if marker.object_name.to_lower().begins_with(MUZZLE_PREFIX):
				muzzle_names.append(marker.object_name)
		# File order differs between modifications (twins m0 lists muzzle01, muzzle04; m2 lists
		# muzzle01, muzzle02), so the muzzles are ordered by name instead.
		muzzle_names.sort()
		for muzzle_name: String in muzzle_names:
			var muzzle: Model3DS.Part = _find_named(model, muzzle_name.to_lower())
			if muzzle != null:
				part.muzzles.append(_marker_position(model, muzzle, body))
		var flag_mount: Model3DS.Part = _find_named(model, FLAG_MOUNT_NAME)
		if flag_mount != null:
			part.flag_mount = _marker_position(model, flag_mount, body)
		_hit_boxes_3ds(model, body, part)
		_hit_box_fallback(part)

	_measure_deck(prepared)
	_attach_textures(prepared, folder)
	return prepared


## Read only CPU data from the portable GLB. The same _finish_part and custom shaders build it.
##
## With [param skin_id] the file is a skin's package (docs/GARAGE_2017_2019_SPEC.md §4.4 item 4): its metadata must name
## that skin, and its `modification` — the modification the skin's geometry came from — is not compared with
## [param level], because one skin dresses all four modifications (rule S9). Without a skin a package that names one is
## refused like any other wrong part.
static func _prepare_part_gltf(kind: Kind, item_id: String, level: int, key: String, folder: String,
		folder_name: String, skin_id: String = "") -> PreparedPart:
	var file_path: String = folder.path_join(GLTF_MODEL_FILE)
	# The release's pack may hold the package ZSTD-wrapped (object.glb.zst): GameDataFile reads either form.
	if not GAME_DATA_FILE.exists(file_path):
		return null
	var package: PackedByteArray = GAME_DATA_FILE.read_bytes(file_path)
	if package.is_empty():
		push_warning("TankParts: %s could not be read: %s" % [file_path, GAME_DATA_FILE.read_problem(file_path)])
		return null
	var decoded: Dictionary = GLTF_MODEL_SCRIPT.parse(package, file_path)
	if decoded.is_empty():
		return null
	var metadata: Dictionary = decoded["metadata"]
	var package_skin: String = String(metadata.get("skin", ""))
	if metadata["kind"] != _kind_name(kind) or metadata["folder_name"] != folder_name or package_skin != skin_id \
			or (skin_id.is_empty() and int(metadata["modification"]) != level):
		push_warning("TankParts: %s belongs to a different part/modification" % file_path)
		return null
	var prepared: PreparedPart = _new_prepared(kind, item_id, level, key, folder, folder_name, GLTF_MODEL_FILE)
	var part: Part = prepared.part
	part.skin_id = skin_id
	part.geometry_modification = int(metadata["modification"])
	var bounds_data: Array = metadata["bounds"]
	part.bounds = AABB(Vector3(bounds_data[0], bounds_data[1], bounds_data[2]),
		Vector3(bounds_data[3], bounds_data[4], bounds_data[5]))
	part.size_meters = part.bounds.size
	part.mount = Vector3(metadata["mount"][0], metadata["mount"][1], metadata["mount"][2])
	part.flag_mount = Vector3(metadata["flag_mount"][0], metadata["flag_mount"][1], metadata["flag_mount"][2])
	if metadata.has("laser"):
		part.laser = Vector3(metadata["laser"][0], metadata["laser"][1], metadata["laser"][2])
		part.has_laser = true
	for muzzle: Array in metadata["muzzles"]:
		part.muzzles.append(Vector3(muzzle[0], muzzle[1], muzzle[2]))
	if metadata.has("hit_boxes"):
		_hit_boxes_from_metadata(metadata["hit_boxes"], part)
	_hit_box_fallback(part)
	part.track_uv_per_metre = float(metadata["track_uv_per_metre"])
	part.barrel_uv_per_radian = float(metadata["barrel_uv_per_radian"])
	part.object_names = PackedStringArray(metadata["object_names"])
	var meshes: Dictionary = decoded["meshes"]
	prepared.body_arrays = meshes["body"]["arrays"]
	prepared.body_name = meshes["body"]["name"]
	if meshes.has("track_left"):
		prepared.track_arrays = [meshes["track_left"]["arrays"], meshes["track_right"]["arrays"]]
		prepared.track_names = PackedStringArray([meshes["track_left"]["name"], meshes["track_right"]["name"]])
	if meshes.has("barrel"):
		prepared.barrel_arrays = meshes["barrel"]["arrays"]
		prepared.barrel_name = meshes["barrel"]["name"]
	prepared.details_path = file_path + "#" + DETAILS_FILE
	prepared.details_image = decoded["details_image"]
	prepared.lightmap_path = file_path + "#" + LIGHTMAP_FILE
	prepared.lightmap_image = decoded["lightmap_image"]
	_measure_deck(prepared)
	return prepared


## A [PreparedPart] holding a [Part] with its identity filled in, before its model is read.
static func _new_prepared(kind: Kind, item_id: String, level: int, key: String, folder: String, folder_name: String,
		model_file: String) -> PreparedPart:
	var prepared: PreparedPart = PreparedPart.new()
	var part: Part = Part.new()
	prepared.part = part
	part.kind = kind
	part.item_id = item_id.to_lower()
	part.folder_name = folder_name
	part.modification = level
	part.geometry_modification = level
	part.source_folder = folder
	part.cache_key = key
	part.model_file = model_file
	return prepared


## The part's details.png and lightmap.jpg, whichever model file it was built from.
static func _attach_textures(prepared: PreparedPart, folder: String) -> void:
	# The two textures are this part's own files (no other part reads them), so they are decoded here and not looked
	# up in the texture cache, which only the main thread touches ([method _finish_part] does).
	prepared.details_path = folder.path_join(DETAILS_FILE)
	prepared.details_image = _decode_texture_image(prepared.details_path)
	prepared.lightmap_path = folder.path_join(LIGHTMAP_FILE)
	prepared.lightmap_image = _decode_texture_image(prepared.lightmap_path)


## Prints what a model reader put on [param report], a [method MapLoadReport.deferred] one: it only records and touches no
## static, which is what lets a preparation thread fill it (MapLoadReport, "THREADS"). The main thread folds it into a plain
## report (call_deferred), which prints and de-duplicates as add_warning() does. Done here and not in [method _finish_part]
## because a part that fails to build never gets there, and its warnings are the reason it failed.
static func _report_warnings(report: MapLoadReport) -> void:
	if not report.warnings.is_empty():
		Callable(TankParts as Script, &"_print_warnings").call_deferred(report)


## Main thread only: [method _report_warnings] defers to it.
static func _print_warnings(report: MapLoadReport) -> void:
	MapLoadReport.new().merge(report)


## Sets [member Part.deck_top_y] of a hull from the body arrays its mesh is committed from, safe on any thread — reading the
## committed mesh back (Mesh.get_faces()) stalls on the GPU. The triangles are those arrays' vertices through the index
## array, snapped to [constant MESH_FACES_SNAP]: what get_faces() returned when the burn effect measured the deck from it,
## so the number is the same.
static func _measure_deck(prepared: PreparedPart) -> void:
	var part: Part = prepared.part
	if part.kind != Kind.HULL or prepared.body_arrays.is_empty():
		return
	var vertex_data: Variant = prepared.body_arrays[Mesh.ARRAY_VERTEX]
	var index_data: Variant = prepared.body_arrays[Mesh.ARRAY_INDEX]
	if not (vertex_data is PackedVector3Array and index_data is PackedInt32Array):
		return
	var vertices: PackedVector3Array = vertex_data
	var faces: PackedVector3Array = PackedVector3Array()
	for index: int in (index_data as PackedInt32Array):
		faces.append(vertices[index].snapped(MESH_FACES_SNAP))
	var box: AABB = part.bounds
	var z: float = box.end.z - HULL_DECK_FROM_REAR * box.size.z
	var spread: float = HULL_DECK_SAMPLE_SPREAD * box.size.x
	var best: float = -INF
	for x: float in [box.get_center().x - spread, box.get_center().x, box.get_center().x + spread]:
		best = maxf(best, _top_at(faces, x, z))
	part.deck_top_y = best


## The highest point of any triangle of [param faces] straight below (x, z), or -INF.
static func _top_at(faces: PackedVector3Array, x: float, z: float) -> float:
	var best: float = -INF
	var count: int = faces.size() - faces.size() % 3
	for i: int in range(0, count, 3):
		var a: Vector3 = faces[i]
		var b: Vector3 = faces[i + 1]
		var c: Vector3 = faces[i + 2]
		var d: float = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(d) < 1e-9:
			continue
		var wa: float = ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / d
		var wb: float = ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / d
		var wc: float = 1.0 - wa - wb
		if wa < 0.0 or wb < 0.0 or wc < 0.0:
			continue
		var y: float = wa * a.y + wb * b.y + wc * c.y
		if y > best:
			best = y
	return best


## The CPU half of a part built from its object.a3d (A3D version 3, ModelA3D); null when the file is
## missing, carries any reader warning, is older than the object.3ds beside it (that 3DS was edited
## after the conversion, and the file still holds the old model) or builds a part short of the contract
## ([method _a3d_contract_problem]), and the caller then reads the object.3ds instead. It makes exactly
## what the 3DS path above makes from the object.3ds the file was converted from
## (tools/a3d_convert.gd): the file holds the body's vertices already in its own space
## (translate(-pivot) x inverse(frame), [method _object_space]), its UVs already V-flipped, the
## smoothing-group normals [method _vertex_normals] computes, and one submesh per 3DS face-material
## group in 0x4130 order with its material name; the markers are nodes placed by
## [method _marker_transform]. So each surface below feeds SurfaceTool the same corners with the same
## float values in the same order, and gets back the same arrays (tools/a3d_check.gd compares them bit
## for bit). The track and barrel ratios are the exception: the 3DS path measures them on the raw scene
## coordinates, this one on the stored own-space ones, so they agree to float rounding (~1e-6 relative),
## not bit for bit.
static func _prepare_part_a3d(kind: Kind, item_id: String, level: int, key: String, folder: String,
		folder_name: String) -> PreparedPart:
	var file_path: String = folder.path_join(A3D_MODEL_FILE)
	if not FileAccess.file_exists(file_path):
		return null
	var source_path: String = folder.path_join(MODEL_FILE)
	if FileAccess.file_exists(source_path) \
			and FileAccess.get_modified_time(source_path) > FileAccess.get_modified_time(file_path):
		push_warning("TankParts: %s is older than its %s (convert it again: tools/a3d_convert.tscn ++ --force)" % [
			file_path, MODEL_FILE])
		return null
	var report: MapLoadReport = MapLoadReport.deferred()
	var model: ModelA3D = ModelA3D.parse(FileAccess.get_file_as_bytes(file_path),
		"%s/m%d/%s" % [folder_name, level, A3D_MODEL_FILE], report)
	_report_warnings(report)
	if model == null or not report.warnings.is_empty():
		return null
	var body_node: int = _find_body_node(model, kind)
	if body_node < 0:
		push_warning("TankParts: %s has no %s node with a mesh" % [file_path, _kind_name(kind)])
		return null
	var body_object: ModelA3D.ObjectEntry = model.object_of_node(body_node)
	var mesh: ModelA3D.MeshEntry = model.meshes[body_object.mesh_index]
	if mesh.normals.size() != mesh.vertex_count() or mesh.uvs.size() != mesh.vertex_count():
		push_warning("TankParts: %s: the %s mesh has no normal or UV buffer" % [file_path, _kind_name(kind)])
		return null

	var prepared: PreparedPart = _new_prepared(kind, item_id, level, key, folder, folder_name, A3D_MODEL_FILE)
	var part: Part = prepared.part
	for node: ModelA3D.NodeEntry in model.nodes:
		part.object_names.append(node.node_name)
	part.bounds = _local_bounds_a3d(mesh)
	part.size_meters = part.bounds.size

	# The 3DS path's _split_faces(): submeshes are the 3DS face-material groups in their order, so the
	# body keeps its faces in the same order when the `tracks` / `barrel` groups are taken out.
	var body_corners: PackedInt32Array = PackedInt32Array()
	var track_corners: PackedInt32Array = PackedInt32Array()
	var barrel_corners: PackedInt32Array = PackedInt32Array()
	for submesh: int in mesh.submeshes.size():
		var lowered: String = model.submesh_material_name(body_object, submesh).to_lower()
		if lowered == TRACK_MATERIAL_NAME:
			track_corners.append_array(mesh.submeshes[submesh])
		elif lowered == BARREL_MATERIAL_NAME:
			barrel_corners.append_array(mesh.submeshes[submesh])
		else:
			body_corners.append_array(mesh.submeshes[submesh])
	prepared.body_arrays = _mesh_arrays_a3d(mesh, body_corners)
	prepared.body_name = "%s/m%d/%s" % [folder_name, level, _kind_name(kind)]

	if not barrel_corners.is_empty():
		prepared.barrel_arrays = _mesh_arrays_a3d(mesh, barrel_corners)
		prepared.barrel_name = "%s/m%d/barrel" % [folder_name, level]
		part.barrel_uv_per_radian = _cylinder_uv_per_radian_a3d(mesh, barrel_corners)

	if not track_corners.is_empty():
		var left: PackedInt32Array = PackedInt32Array()
		var right: PackedInt32Array = PackedInt32Array()
		for base: int in range(0, track_corners.size() - 2, 3):
			var triangle: PackedInt32Array = track_corners.slice(base, base + 3)
			if mesh.positions[triangle[0]].x < 0.0:
				left.append_array(triangle)
			else:
				right.append_array(triangle)
		prepared.track_arrays = [_mesh_arrays_a3d(mesh, left), _mesh_arrays_a3d(mesh, right)]
		prepared.track_names = PackedStringArray([
			"%s/m%d/track_left" % [folder_name, level], "%s/m%d/track_right" % [folder_name, level]])
		part.track_uv_per_metre = _uv_per_unit_a3d(mesh, track_corners) / UNITS_TO_METERS

	if kind == Kind.HULL:
		var mount: int = _find_node_prefixed(model, MOUNT_PREFIX)
		if mount >= 0:
			part.mount = _node_position(model, mount, body_node)
	else:
		var muzzle_names: PackedStringArray = PackedStringArray()
		for node: ModelA3D.NodeEntry in model.nodes:
			if node.node_name.to_lower().begins_with(MUZZLE_PREFIX):
				muzzle_names.append(node.node_name)
		muzzle_names.sort()
		for muzzle_name: String in muzzle_names:
			var muzzle: int = _find_node_named(model, muzzle_name.to_lower())
			if muzzle >= 0:
				part.muzzles.append(_node_position(model, muzzle, body_node))
		var flag_mount: int = _find_node_named(model, FLAG_MOUNT_NAME)
		if flag_mount >= 0:
			part.flag_mount = _node_position(model, flag_mount, body_node)
		_hit_boxes_a3d(model, body_node, part)
		_hit_box_fallback(part)

	var problem: String = _a3d_contract_problem(prepared, model)
	if not problem.is_empty():
		push_warning("TankParts: %s %s" % [file_path, problem])
		return null
	_measure_deck(prepared)
	_attach_textures(prepared, folder)
	return prepared


## What a part built from an A3D file lacks of the contract every object.3ds meets — the one
## tools/tank_check.gd holds all 72 parts to (docs/TANK_MODELS.md §1, §5): a drawable body, finite
## bounds and markers, a hull's `mount*` node and both track surfaces (the `tracks` faces on each side), a
## turret's `muzzle*` node(s) and `fmnt`; "" when it lacks nothing. A structurally valid file that
## a3d_convert did not write can fail it: Tanki's own hull_wasp_gt/object.a3d reads with no warning, but
## put at wasp/m0 it builds a hull with no track surface. The caller then reads the object.3ds.
static func _a3d_contract_problem(prepared: PreparedPart, model: ModelA3D) -> String:
	var part: Part = prepared.part
	if prepared.body_arrays.is_empty():
		return "has no drawable %s faces" % _kind_name(part.kind)
	if not part.bounds.is_finite():
		return "gives the %s non-finite bounds %s" % [_kind_name(part.kind), part.bounds]
	var markers: Array[Vector3] = [part.mount, part.flag_mount]
	markers.append_array(part.muzzles)
	for marker: Vector3 in markers:
		if not marker.is_finite():
			return "places a marker at the non-finite point %s" % marker
	if part.kind == Kind.HULL:
		if _find_node_prefixed(model, MOUNT_PREFIX) < 0:
			return "has no %s* node" % MOUNT_PREFIX
		if prepared.track_arrays.size() != 2 or prepared.track_arrays[0].is_empty() or prepared.track_arrays[1].is_empty():
			return "has no left and right track surfaces (material '%s')" % TRACK_MATERIAL_NAME
	else:
		if part.muzzles.is_empty():
			return "has no %s* node" % MUZZLE_PREFIX
		if _find_node_named(model, FLAG_MOUNT_NAME) < 0:
			return "has no %s node" % FLAG_MOUNT_NAME
	return ""


## Scene space -> the object's own space: translate(-pivot) x inverse(own frame).
static func _object_space(object_part: Model3DS.Part) -> Transform3D:
	var frame: Transform3D = object_part.object_transform
	var frame_inverse: Transform3D = frame.affine_inverse()
	if absf(frame.basis.determinant()) < DEGENERATE_FRAME_EPSILON:
		frame_inverse = Transform3D(Basis.IDENTITY, -frame.origin)
	return Transform3D(Basis.IDENTITY, -object_part.pivot) * frame_inverse


## A marker cube's position in the drawn object's space, Godot metres.
##
## This is the keyframer rule of MAP_LOADER.md §1 applied to a marker: its place is W (the chain of
## track transforms up to the drawn object's node), because its own pivot is zero. The drawn object's
## OWN pivot is deliberately not part of it -- the pivot moves that object's geometry, not the
## objects around it. smoky m0/m1 is the case that proves it: the turret mesh is modelled 3.30 m to
## the -x side of the file's origin and its pivot (-330.4, 0, 0) is what brings it back onto the
## centreline, where `muzzle01` (x = 0) and `fmnt` (x = 0.56 m, on the turret's own flank, half-width
## 0.66 m) already sit. Subtracting the pivot from the markers as well would push the muzzle 3.3 m
## off the barrel. tools/tank_check.gd guards it: every muzzle and flag mount must lie inside the
## turret's own bounding box.
##
## The original reads the same number: Tank3D.updateMountPoint() takes the `mount` object's own
## position, which Parser3DS sets from that node's keyframer track, relative to the hull.
static func _marker_position(model: Model3DS, marker: Model3DS.Part, body: Model3DS.Part) -> Vector3:
	return TankiSpace.to_godot_vector(_marker_transform(model, marker, body).origin) * UNITS_TO_METERS


## An object's placement in the drawn object's space, Tanki units: W, the chain of its keyframer
## track transforms up to the drawn object's node ([method _marker_position] explains why the drawn
## object's own pivot is not part of it). The A3D converter writes it as the object's node transform.
static func _marker_transform(model: Model3DS, marker: Model3DS.Part, body: Model3DS.Part) -> Transform3D:
	var body_node: Model3DS.KeyframeNode = body.keyframe_node
	var world: Transform3D = Transform3D.IDENTITY
	var node: Model3DS.KeyframeNode = marker.keyframe_node
	var steps: int = 0
	while node != null and node != body_node and steps < PARENT_CHAIN_LIMIT:
		world = _track_transform(node) * world
		node = model.keyframe_by_id.get(node.parent_id, null) if node.parent_id >= 0 else null
		steps += 1
	if node != body_node or body_node == null:
		# No keyframer, or a chain that does not reach the drawn object: fall back to the frame
		# delta, which is what the track holds anyway in all 72 of the owner's files.
		return Transform3D(Basis.IDENTITY, marker.object_transform.origin - body.object_transform.origin)
	return world


## One keyframer node's resting transform in its parent's space: the first key of its position,
## rotation and scale tracks.
static func _track_transform(node: Model3DS.KeyframeNode) -> Transform3D:
	var node_basis: Basis = Basis.IDENTITY
	if node.rotation_axis.length() > MIN_ROTATION_AXIS and absf(node.rotation_angle) > MIN_ROTATION_ANGLE:
		# 3DS stores the rotation the node applies to its parent's space, i.e. the inverse turn.
		node_basis = Basis(node.rotation_axis.normalized(), -node.rotation_angle)
	node_basis = node_basis.scaled_local(node.track_scale)
	return Transform3D(node_basis, node.track_position)


## The object's own vertices in Godot metres, as an AABB.
static func _local_bounds(object_part: Model3DS.Part, local: Transform3D) -> AABB:
	var low: Vector3 = Vector3(INF, INF, INF)
	var high: Vector3 = -low
	for vertex: Vector3 in object_part.vertices:
		var point: Vector3 = TankiSpace.to_godot_vector(local * vertex) * UNITS_TO_METERS
		low = low.min(point)
		high = high.max(point)
	if low.x > high.x:
		return AABB()
	return AABB(low, high - low)


## Splits the drawn object's faces into [body faces, `tracks` material group, `barrel` material group].
static func _split_faces(object_part: Model3DS.Part) -> Array[PackedInt32Array]:
	var body_faces: PackedInt32Array = PackedInt32Array()
	var track_faces: PackedInt32Array = PackedInt32Array()
	var barrel_faces: PackedInt32Array = PackedInt32Array()
	var assigned: PackedByteArray = PackedByteArray()
	assigned.resize(object_part.face_count())
	for material_name: String in object_part.face_materials:
		var faces: PackedInt32Array = object_part.face_materials[material_name]
		var lowered: String = material_name.to_lower()
		var is_track: bool = lowered == TRACK_MATERIAL_NAME
		var is_barrel: bool = lowered == BARREL_MATERIAL_NAME
		for face: int in faces:
			if face < 0 or face >= assigned.size() or assigned[face] == 1:
				continue
			assigned[face] = 1
			if is_track:
				track_faces.append(face)
			elif is_barrel:
				barrel_faces.append(face)
			else:
				body_faces.append(face)
	# Faces without a material group of their own are body faces (none of the 72 files has any).
	for face: int in assigned.size():
		if assigned[face] == 0:
			body_faces.append(face)
	return [body_faces, track_faces, barrel_faces]


## CylinderDynamicSkin's `radius × real2UVratio` (CylinderDynamicSkin.as:46-82): the UV a turn of one
## radian slides a cylinder's texture by. `radius` is `(x extent + z extent) / 4` of the group's
## vertices — the barrel's axis is the model's Y, so x and z are its cross-section — and
## `real2UVratio` is [method _uv_per_unit] of the group. Both are in model units (centimetres), which
## cancel, so the result is a plain UV number.
static func _cylinder_uv_per_radian(object_part: Model3DS.Part, faces: PackedInt32Array) -> float:
	var low_x: float = INF
	var high_x: float = -INF
	var low_z: float = INF
	var high_z: float = -INF
	var vertex_count: int = object_part.vertices.size()
	for face: int in faces:
		for corner: int in 3:
			var index: int = object_part.indices[face * 3 + corner]
			if index >= vertex_count:
				continue
			var vertex: Vector3 = object_part.vertices[index]
			low_x = minf(low_x, vertex.x)
			high_x = maxf(high_x, vertex.x)
			low_z = minf(low_z, vertex.z)
			high_z = maxf(high_z, vertex.z)
	if low_x > high_x:
		return 0.0
	var radius: float = (high_x - low_x + high_z - low_z) / 4.0
	return radius * _uv_per_unit(object_part, faces)


## TrackSkin's ratio, converted to UV units per metre: the mean of |uv1 - uv0| / |v1 - v0| over the
## first edge of every track face, times 100 because the vertices are centimetres.
static func _track_ratio(object_part: Model3DS.Part, faces: PackedInt32Array) -> float:
	return _uv_per_unit(object_part, faces) / UNITS_TO_METERS


## The mean over [param faces] of |uv1 − uv0| / |v1 − v0| across each face's first edge, UV per model
## unit (`get2UVRatio`, CylinderDynamicSkin.as:20-34 — TrackSkin's `ratio` is the same quantity).
static func _uv_per_unit(object_part: Model3DS.Part, faces: PackedInt32Array) -> float:
	if faces.is_empty():
		return 0.0
	var total: float = 0.0
	var counted: int = 0
	for face: int in faces:
		var first: int = object_part.indices[face * 3]
		var second: int = object_part.indices[face * 3 + 1]
		# Both arrays, not just the UVs: Model3DS reads 0x4110 (vertices) and 0x4140 (UVs)
		# independently and reports no warning when the UV list is the longer of the two, and the
		# vertices are indexed on the next line. _build_mesh() and _vertex_normals() guard the same
		# way; none of the owner's 72 files trips it.
		if first >= object_part.uvs.size() or second >= object_part.uvs.size():
			continue
		if first >= object_part.vertices.size() or second >= object_part.vertices.size():
			continue
		var distance: float = (object_part.vertices[first] - object_part.vertices[second]).length()
		if distance <= 0.0:
			continue
		total += (object_part.uvs[first] - object_part.uvs[second]).length() / distance
		counted += 1
	if counted == 0:
		return 0.0
	return total / float(counted)


## Vertex normals of the whole object, averaged per smoothing group over welded positions -- the
## original's Mesh.calculateVerticesNormalsBySmoothingGroups(0.01). They are computed once for the
## object and shared by the body and the two track meshes, so splitting the hull by material does not
## put a hard shading edge along the top of the tracks.
## Key: "<welded position>|<smoothing bit>" -> accumulated normal.
static func _vertex_normals(object_part: Model3DS.Part, local: Transform3D) -> Dictionary:
	var accumulated: Dictionary = {}
	var reverse: bool = local.basis.determinant() >= 0.0
	var corner_order: PackedInt32Array = PackedInt32Array([0, 2, 1]) if reverse else PackedInt32Array([0, 1, 2])
	var vertex_count: int = object_part.vertices.size()
	for face: int in object_part.face_count():
		var base: int = face * 3
		if object_part.indices[base] >= vertex_count or object_part.indices[base + 1] >= vertex_count or object_part.indices[base + 2] >= vertex_count:
			continue
		var points: PackedVector3Array = PackedVector3Array()
		for corner: int in corner_order:
			points.append(TankiSpace.to_godot_vector(local * object_part.vertices[object_part.indices[base + corner]]) * UNITS_TO_METERS)
		# The same face normal SurfaceTool.generate_normals() computes for this winding.
		var normal: Vector3 = (points[0] - points[2]).cross(points[0] - points[1])
		if normal.length_squared() <= 0.0:
			continue
		normal = normal.normalized()
		var group: int = _smooth_group(object_part, face)
		for corner: int in 3:
			var key: String = _normal_key(object_part.vertices[object_part.indices[base + corner]], group)
			var current: Vector3 = accumulated.get(key, Vector3.ZERO)
			accumulated[key] = current + normal
	var normals: Dictionary = {}
	for key: String in accumulated:
		var total: Vector3 = accumulated[key]
		normals[key] = total.normalized() if total.length_squared() > 0.0 else Vector3.UP
	return normals


## A flat face (smoothing mask 0) gets its own bucket per face, so it is never averaged with a
## neighbour; otherwise the lowest set smoothing bit decides the group, as PropLibrary does.
static func _smooth_group(object_part: Model3DS.Part, face: int) -> int:
	if face >= object_part.smoothing.size():
		return -1 - face
	var mask: int = object_part.smoothing[face] & 0xFFFFFFFF
	if mask == 0:
		return -1 - face
	for bit: int in SMOOTH_GROUP_BITS:
		if mask & (1 << bit):
			return bit
	return -1 - face


static func _normal_key(vertex: Vector3, group: int) -> String:
	var weld: float = 1.0 / NORMAL_WELD_UNITS
	return "%d_%d_%d|%d" % [roundi(vertex.x * weld), roundi(vertex.y * weld), roundi(vertex.z * weld), group]


## One surface from a face list of the object, in Godot metres, V flipped, winding reversed (3DS
## faces are counter-clockwise from the front, Godot's front faces are clockwise) and flipped once
## more by a mirroring frame.
static func _build_mesh(object_part: Model3DS.Part, faces: PackedInt32Array, local: Transform3D, normals: Dictionary, mesh_name: String) -> ArrayMesh:
	return _commit_mesh(_mesh_arrays(object_part, faces, local, normals), mesh_name)


## The ArrayMesh of [param arrays] ([method _mesh_arrays]), main thread only; null for no arrays. It is what
## `SurfaceTool.commit()` makes of them: one triangle surface, or no surface at all when no vertex was added.
static func _commit_mesh(arrays: Array, mesh_name: String) -> ArrayMesh:
	if arrays.is_empty():
		return null
	var mesh: ArrayMesh = ArrayMesh.new()
	var vertices: Variant = arrays[Mesh.ARRAY_VERTEX]
	if vertices is PackedVector3Array and not (vertices as PackedVector3Array).is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.resource_name = mesh_name
	return mesh


## The surface arrays [method _build_mesh] commits (SurfaceTool.commit_to_arrays()), safe on any thread; empty for no
## faces.
static func _mesh_arrays(object_part: Model3DS.Part, faces: PackedInt32Array, local: Transform3D, normals: Dictionary) -> Array:
	if faces.is_empty():
		return []
	var surface: SurfaceTool = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var reverse: bool = local.basis.determinant() >= 0.0
	var corner_order: PackedInt32Array = PackedInt32Array([0, 2, 1]) if reverse else PackedInt32Array([0, 1, 2])
	var vertex_count: int = object_part.vertices.size()
	var has_uvs: bool = object_part.uvs.size() == vertex_count and vertex_count > 0
	for face: int in faces:
		var base: int = face * 3
		if object_part.indices[base] >= vertex_count or object_part.indices[base + 1] >= vertex_count or object_part.indices[base + 2] >= vertex_count:
			continue
		var group: int = _smooth_group(object_part, face)
		for corner: int in corner_order:
			var index: int = object_part.indices[base + corner]
			var vertex: Vector3 = object_part.vertices[index]
			var normal: Vector3 = normals.get(_normal_key(vertex, group), Vector3.UP)
			surface.set_normal(normal)
			if has_uvs:
				surface.set_uv(Vector2(object_part.uvs[index].x, 1.0 - object_part.uvs[index].y))
			surface.add_vertex(TankiSpace.to_godot_vector(local * vertex) * UNITS_TO_METERS)
	surface.index()
	return surface.commit_to_arrays()


# --- Building a part from an A3D file ------------------------------------------------------------


## [method _mesh_arrays] for a list of an A3D mesh's triangles (three vertex indices each): the stored
## positions and normals turned into Godot axes, the stored UVs as they are, corners in
## [constant A3D_CORNER_ORDER]. Empty for no triangles.
static func _mesh_arrays_a3d(mesh: ModelA3D.MeshEntry, corners: PackedInt32Array) -> Array:
	if corners.is_empty():
		return []
	var surface: SurfaceTool = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for base: int in range(0, corners.size() - 2, 3):
		for corner: int in A3D_CORNER_ORDER:
			var index: int = corners[base + corner]
			surface.set_normal(TankiSpace.to_godot_vector(mesh.normals[index]))
			surface.set_uv(mesh.uvs[index])
			surface.add_vertex(TankiSpace.to_godot_vector(mesh.positions[index]) * UNITS_TO_METERS)
	surface.index()
	return surface.commit_to_arrays()


## [method _local_bounds] of an A3D mesh: its stored positions are already in the object's own space.
static func _local_bounds_a3d(mesh: ModelA3D.MeshEntry) -> AABB:
	var low: Vector3 = Vector3(INF, INF, INF)
	var high: Vector3 = -low
	for position_value: Vector3 in mesh.positions:
		var point: Vector3 = TankiSpace.to_godot_vector(position_value) * UNITS_TO_METERS
		low = low.min(point)
		high = high.max(point)
	if low.x > high.x:
		return AABB()
	return AABB(low, high - low)


## [method _uv_per_unit] over A3D triangles: each triangle's first edge, stored corners 0 -> 1, which are
## the 3DS face's corners 0 -> 1 (the converter keeps a face's corner order when its frame does not mirror,
## which is all 72 files).
static func _uv_per_unit_a3d(mesh: ModelA3D.MeshEntry, corners: PackedInt32Array) -> float:
	var total: float = 0.0
	var counted: int = 0
	for base: int in range(0, corners.size() - 2, 3):
		var first: int = corners[base]
		var second: int = corners[base + 1]
		var distance: float = (mesh.positions[first] - mesh.positions[second]).length()
		if distance <= 0.0:
			continue
		total += (mesh.uvs[first] - mesh.uvs[second]).length() / distance
		counted += 1
	if counted == 0:
		return 0.0
	return total / float(counted)


## [method _cylinder_uv_per_radian] over A3D triangles: (x extent + z extent) / 4 of their vertices times
## [method _uv_per_unit_a3d].
static func _cylinder_uv_per_radian_a3d(mesh: ModelA3D.MeshEntry, corners: PackedInt32Array) -> float:
	var low_x: float = INF
	var high_x: float = -INF
	var low_z: float = INF
	var high_z: float = -INF
	for index: int in corners:
		var vertex: Vector3 = mesh.positions[index]
		low_x = minf(low_x, vertex.x)
		high_x = maxf(high_x, vertex.x)
		low_z = minf(low_z, vertex.z)
		high_z = maxf(high_z, vertex.z)
	if low_x > high_x:
		return 0.0
	var radius: float = (high_x - low_x + high_z - low_z) / 4.0
	return radius * _uv_per_unit_a3d(mesh, corners)


## A marker node's position in the body node's space, Godot metres ([method _marker_position]'s number:
## the converter stored [method _marker_transform] as the node's transform, parented to the body).
static func _node_position(model: ModelA3D, node_index: int, body_node: int) -> Vector3:
	return TankiSpace.to_godot_vector(model.node_offset(node_index, body_node)) * UNITS_TO_METERS


# --- Weapon-hit boxes ----------------------------------------------------------------------------


## Whether an object of a turret file is one of its weapon-hit box helpers: RSC takes every object whose name matches
## `/box.*/i` — anywhere in the name (`AS/obfuscation/jebucahu/Dego.as:15`, `:70`; `Tanks3DSResource.getObjectsByName`).
static func _is_hit_box_name(object_name: String) -> bool:
	return object_name.to_lower().contains(HIT_BOX_NAME)


## The 3DS path's hit boxes: every `box*` object of the file, placed by its keyframer chain ([method _marker_transform],
## RSC's `x/y/z` and `rotationX/Y/Z` from the keyframer, `alternativa/engine3d/loaders/Parser3DS.as:605-617`), its
## vertices in the space of that placement: its scene vertices in the body's frame taken back through it — exactly the
## own-space vertices tools/a3d_convert.gd stores for a Box (`convert_part`), so the A3D path reads the same numbers.
static func _hit_boxes_3ds(model: Model3DS, body: Model3DS.Part, part: Part) -> void:
	var body_frame: Transform3D = body.object_transform.affine_inverse()
	for object_part: Model3DS.Part in model.parts:
		if object_part == body or not _is_hit_box_name(object_part.object_name):
			continue
		var node: Transform3D = _marker_transform(model, object_part, body)
		var local: Transform3D = node.affine_inverse() * body_frame
		var points: PackedVector3Array = PackedVector3Array()
		for vertex: Vector3 in object_part.vertices:
			points.append(local * vertex)
		_hit_box_from_local(node, points, part)


## The A3D path's hit boxes: every `box*` node with a mesh, placed by its node chain in the body node's space, its
## stored own-space vertices.
static func _hit_boxes_a3d(model: ModelA3D, body_node: int, part: Part) -> void:
	for node_index: int in model.nodes.size():
		if node_index == body_node or not _is_hit_box_name(model.nodes[node_index].node_name):
			continue
		var entry: ModelA3D.ObjectEntry = model.object_of_node(node_index)
		if entry == null or entry.mesh_index < 0 or entry.mesh_index >= model.meshes.size():
			continue
		_hit_box_from_local(model.node_transform(node_index, body_node), model.meshes[entry.mesh_index].positions, part)


## The glTF path's hit boxes: `extras.arena_tank.hit_boxes`, 15 numbers per box — origin, basis columns x, y, z, size
## (tools/tank_gltf_writer.gd; validated by ModelTankGltf).
static func _hit_boxes_from_metadata(entries: Array, part: Part) -> void:
	for entry: Array in entries:
		part.hit_box_transforms.append(Transform3D(Basis(Vector3(entry[3], entry[4], entry[5]),
			Vector3(entry[6], entry[7], entry[8]), Vector3(entry[9], entry[10], entry[11])),
			Vector3(entry[0], entry[1], entry[2])))
		part.hit_box_sizes.append(Vector3(entry[12], entry[13], entry[14]))


## One weapon-hit box from a `box*` helper, RSC's `Jybupow` (`AS/obfuscation/jebucahu/Jybupow.as:14-23`): [param node] is
## the helper's placement in the turret's frame (Tanki units — the marker chain of the 3DS, the node chain of the A3D),
## [param local_points] its vertices in its own space. The size is their bounds (`calculateBounds`, `Parser3DS.as:827`;
## the helper's scale is not applied), the centre the helper's position plus their bounds centre, NOT turned by the
## helper's rotation (`:20-22`), and the axes that rotation (`rotationX/Y/Z`, `:22`). On a turned helper whose own centre
## is off its pivot (smoky m2/m3 Box03, firebird Box02, isida, shaft Box04) the box is therefore not where the helper's
## vertices are — as in RSC. ASSUMPTION A-P1: RSC's own space is the 3DS one (the 0x4160 frame inverted, the pivot
## subtracted, `Parser3DS.as:690-745`); it is the placement's own space for every helper but isida's four, whose 0x4160
## frames are S × R where the placement is R × S (tools/a3d_convert.gd `convert_part`): theirs is taken from the placement,
## measured 0.97 cm from RSC's centre and 2.5 / 1.6 cm off two of its sizes.
static func _hit_box_from_local(node: Transform3D, local_points: PackedVector3Array, part: Part) -> void:
	var low: Vector3 = Vector3(INF, INF, INF)
	var high: Vector3 = -low
	for point: Vector3 in local_points:
		low = low.min(point)
		high = high.max(point)
	if low.x > high.x:
		return
	var tanki: Transform3D = Transform3D(node.basis.orthonormalized(), node.origin + (low + high) * 0.5)
	part.hit_box_transforms.append(TankiSpace.transform_to_godot(tanki, UNITS_TO_METERS))
	part.hit_box_sizes.append(TankiSpace.to_godot_size(high - low) * UNITS_TO_METERS)


## `Dego.as:79-85`: a turret with no `box*` helper is hit on its mesh's bounds.
static func _hit_box_fallback(part: Part) -> void:
	if part.kind != Kind.TURRET or not part.hit_box_transforms.is_empty() or part.bounds.size == Vector3.ZERO:
		return
	part.hit_box_transforms.append(Transform3D(Basis.IDENTITY, part.bounds.get_center()))
	part.hit_box_sizes.append(part.bounds.size)


# --- Objects -------------------------------------------------------------------------------------


## "hull" / "turret": the cache key's first field and, as it happens, the name of the object the
## file draws.
static func _kind_name(kind: Kind) -> String:
	return HULL_OBJECT_NAME if kind == Kind.HULL else TURRET_OBJECT_NAME


## The drawn object: `hull` / `turret` (matched case-insensitively -- viking spells it `Hull`), or,
## if a file ever spells it differently, its first object that is not one of the original's excluded
## markers.
static func _find_body(model: Model3DS, kind: Kind) -> Model3DS.Part:
	var named: Model3DS.Part = _find_named(model, _kind_name(kind))
	if named != null:
		return named
	var excluded: RegEx = RegEx.create_from_string(EXCLUDED_OBJECT_PATTERN)
	for object_part: Model3DS.Part in model.parts:
		if excluded.search(object_part.object_name.to_lower()) == null:
			return object_part
	return null


static func _find_named(model: Model3DS, object_name: String) -> Model3DS.Part:
	for object_part: Model3DS.Part in model.parts:
		if object_part.object_name.to_lower() == object_name:
			return object_part
	return null


static func _find_prefixed(model: Model3DS, prefix: String) -> Model3DS.Part:
	for object_part: Model3DS.Part in model.parts:
		if object_part.object_name.to_lower().begins_with(prefix):
			return object_part
	return null


## [method _find_body] over an A3D file's nodes that carry a mesh (its markers are nodes without one):
## the node index, or -1.
static func _find_body_node(model: ModelA3D, kind: Kind) -> int:
	var excluded: RegEx = RegEx.create_from_string(EXCLUDED_OBJECT_PATTERN)
	var fallback: int = -1
	for node_index: int in model.nodes.size():
		if model.object_of_node(node_index) == null:
			continue
		var lowered: String = model.nodes[node_index].node_name.to_lower()
		if lowered == _kind_name(kind):
			return node_index
		if fallback < 0 and excluded.search(lowered) == null:
			fallback = node_index
	return fallback


static func _find_node_named(model: ModelA3D, node_name: String) -> int:
	for node_index: int in model.nodes.size():
		if model.nodes[node_index].node_name.to_lower() == node_name:
			return node_index
	return -1


static func _find_node_prefixed(model: ModelA3D, prefix: String) -> int:
	for node_index: int in model.nodes.size():
		if model.nodes[node_index].node_name.to_lower().begins_with(prefix):
			return node_index
	return -1


# --- Textures, colormaps and materials ------------------------------------------------------------


## Decoded texture with mipmaps, cached by absolute path. Null when the file is missing or unreadable. For an animated
## paint ([param frame_spec], see [method colormap_frame_spec]) it is the sheet's frame 0 and the rest of the frames are
## made along with it ([member _animations]).
static func _get_texture(file_path: String, frame_spec: Dictionary = {}) -> ImageTexture:
	if _textures.has(file_path):
		return _textures[file_path]
	if _image_tasks.has(file_path):
		# Being decoded ([method prepare_colormap]): take it, waiting for the worker if it is still running.
		_collect_image(file_path)
		return _textures.get(file_path, null)
	return _texture_from_decoded(file_path, _decode_colormap(file_path, frame_spec))


## [param file_path]'s cached texture, or the one made from [param image] (the part task's decode) and cached.
static func _texture_for(file_path: String, image: Image) -> ImageTexture:
	if _textures.has(file_path):
		return _textures[file_path]
	return _texture_from_image(file_path, image)


## The texture of a decoded [param image] (null stays null), cached under [param file_path]; main thread only.
static func _texture_from_image(file_path: String, image: Image) -> ImageTexture:
	var texture: ImageTexture = null
	if image != null:
		texture = ImageTexture.create_from_image(image)
		texture.resource_name = file_path.get_file()
	_textures[file_path] = texture
	return texture


## The textures of a [DecodedColormap] (main thread only), cached under [param file_path]: the single texture of a static
## colour map, or an animated paint's frames, whose frame 0 is cached as the file's texture and which are registered in
## [member _animations]. Null decoded stays a missing texture.
static func _texture_from_decoded(file_path: String, decoded: DecodedColormap) -> ImageTexture:
	if decoded == null or decoded.frames.is_empty():
		return _texture_from_image(file_path, decoded.image if decoded != null else null)
	var animation: PaintAnimation = PaintAnimation.new()
	animation.file_path = file_path
	animation.fps = decoded.fps
	for index: int in decoded.frames.size():
		var frame: ImageTexture = ImageTexture.create_from_image(decoded.frames[index])
		frame.resource_name = "%s#%d" % [file_path.get_file(), index]
		animation.frames.append(frame)
	_animations[file_path] = animation
	_textures[file_path] = animation.frames[0]
	return animation.frames[0]


## The colour map file decoded, and, when [param frame_spec] ([method parse_frame_spec]) is not empty and fits the sheet
## ([method animation_problem]), cut into frames; each image has its mipmaps. A spec that does not fit leaves the paint its
## static sheet, with one warning. Safe on any thread.
static func _decode_colormap(file_path: String, frame_spec: Dictionary) -> DecodedColormap:
	var decoded: DecodedColormap = DecodedColormap.new()
	var sheet: Image = _read_texture_image(file_path)
	if sheet == null:
		return decoded
	if not frame_spec.is_empty():
		var problem: String = animation_problem(sheet.get_size(), frame_spec)
		if problem.is_empty():
			decoded.frames = slice_frames(sheet, frame_spec)
			for frame: Image in decoded.frames:
				frame.generate_mipmaps()
			decoded.fps = float(frame_spec["fps"])
			return decoded
		push_warning("TankParts: %s: %s; it is drawn as one static picture" % [file_path.get_file(), problem])
	sheet.generate_mipmaps()
	decoded.image = sheet
	return decoded


## The file decoded, with its mipmaps, or null (with the warning) when it is missing or undecodable. Safe on any
## thread.
static func _decode_texture_image(file_path: String) -> Image:
	var image: Image = _read_texture_image(file_path)
	if image != null:
		image.generate_mipmaps()
	return image


## The file decoded, without mipmaps, or null (with the warning) when it is missing or undecodable. Safe on any thread.
static func _read_texture_image(file_path: String) -> Image:
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
	if bytes.is_empty():
		push_warning("TankParts: %s is missing" % file_path)
		return null
	var image: Image = _decode_image(bytes)
	if image == null:
		push_warning("TankParts: %s could not be decoded" % file_path)
		return null
	return image


## Decodes by content (GameDataImage: PNG / JPEG / WebP signature), not by extension, like PropLibrary does: the
## release's colour maps are re-encoded under their original names.
static func _decode_image(bytes: PackedByteArray) -> Image:
	return GAME_DATA_IMAGE.decode(bytes)


## File name of a paint's colour map below <root>/colormaps, or "" when the data has none -- which is
## exactly when get_colormap() falls back to the 1x1 texture built from the catalog colour. Of the
## catalog's 8 paints, only `purple` and `nordic` have no file (docs/TANK_MODELS.md §2 also lists
## `cobalt`, but colormaps.json maps it to colormaps/special/Cobalt.jpg, which the owner's data has).
static func colormap_file_name(paint_id: String) -> String:
	_read_colormap_index()
	# The Holiday paint wears the colour map of the occasion in force (HolidayOccasion); every other id is untouched.
	var occasion_id: String = HolidayOccasion.colormap_id(paint_id)
	if occasion_id != paint_id and _colormap_index.has(occasion_id):
		return String(_colormap_index[occasion_id])
	if _colormap_index.has(paint_id):
		return String(_colormap_index[paint_id])
	var candidate: String = paint_id.substr(0, 1).to_upper() + paint_id.substr(1) + ".jpg"
	if FileAccess.file_exists(data_folder().path_join(COLORMAPS_FOLDER).path_join(candidate)):
		return candidate
	return ""


## colormaps.json: { "data": [ { "id": "green", "file": "Green.jpg" }, ... ] }, an animated paint's entry with its
## `frame` object ([method parse_frame_spec]). Read once per folder.
static func _read_colormap_index() -> void:
	var root: String = data_folder()
	if _colormap_index_root == root:
		return
	_colormap_index_root = root
	_colormap_index.clear()
	_colormap_frames.clear()
	var text: String = FileAccess.get_file_as_string(root.path_join(COLORMAP_INDEX_FILE))
	if text.is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if parsed == null or not (parsed is Dictionary):
		push_warning("TankParts: %s could not be parsed" % COLORMAP_INDEX_FILE)
		return
	var entries: Array = Dictionary(parsed).get("data", [])
	for entry: Variant in entries:
		if not (entry is Dictionary):
			continue
		var identifier: String = String(Dictionary(entry).get("id", "")).to_lower()
		var file_name: String = String(Dictionary(entry).get("file", ""))
		if identifier.is_empty() or file_name.is_empty() or _colormap_index.has(identifier):
			continue
		if FileAccess.file_exists(root.path_join(COLORMAPS_FOLDER).path_join(file_name)):
			_colormap_index[identifier] = file_name
			var raw_frame: Variant = Dictionary(entry).get("frame", null)
			if raw_frame == null:
				continue
			var frame_spec: Dictionary = parse_frame_spec(raw_frame)
			if frame_spec.is_empty():
				push_warning("TankParts: the `frame` of paint '%s' in %s is not usable (whole frameWidth, frameHeight and numFrames above 0, a numeric fps); %s is drawn as one static picture" % [
					identifier, COLORMAP_INDEX_FILE, file_name])
			else:
				_colormap_frames[identifier] = frame_spec


## The catalog's paint.color as a Color; DEFAULT_PAINT_COLOR when the entry has none.
static func _paint_color(paint: Dictionary) -> Color:
	var text: String = String(paint.get("color", "")).strip_edges()
	if text.is_empty():
		return DEFAULT_PAINT_COLOR
	return Color.from_string(text, DEFAULT_PAINT_COLOR)


## The 1x1 colormap a paint without a colour map falls back to -- the same thing Green.jpg and
## Blue.jpg already are.
static func _flat_colormap(color: Color) -> ImageTexture:
	var pixel: PackedByteArray = PackedByteArray([
		clampi(roundi(color.r * 255.0), 0, 255),
		clampi(roundi(color.g * 255.0), 0, 255),
		clampi(roundi(color.b * 255.0), 0, 255)])
	return ImageTexture.create_from_image(Image.create_from_data(1, 1, false, Image.FORMAT_RGB8, pixel))


## Cache key of a colormap: the paint id get_colormap() stamped on it, or its instance id.
static func _colormap_key(colormap: Texture2D) -> String:
	if colormap == null:
		return "none"
	if not colormap.resource_name.is_empty():
		return colormap.resource_name
	return str(colormap.get_instance_id())


## colormapUV = uv * (details size / colormap size) -- the original's PaintMaterial uvTransform. An animated paint's
## colormap is one frame (get_colormap() returns frame 0, whatever frame a material shows), so the tile is the frame's.
static func _colormap_uv_scale(details: Texture2D, colormap: Texture2D) -> Vector2:
	if details == null or colormap == null or colormap.get_width() <= 0 or colormap.get_height() <= 0:
		return Vector2.ONE
	return Vector2(float(details.get_width()) / float(colormap.get_width()),
		float(details.get_height()) / float(colormap.get_height()))


static func _get_paint_shader() -> Shader:
	if _paint_shader == null:
		_paint_shader = load(PAINT_SHADER_PATH) as Shader
	return _paint_shader


static func _get_track_shader() -> Shader:
	if _track_shader == null:
		_track_shader = load(TRACK_SHADER_PATH) as Shader
	return _track_shader


static func _get_barrel_shader() -> Shader:
	if _barrel_shader == null:
		_barrel_shader = load(BARREL_SHADER_PATH) as Shader
	return _barrel_shader
