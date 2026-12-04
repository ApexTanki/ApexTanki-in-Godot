class_name GarageHangar
extends RefCounted
## The garage's 3D room: the original game's hangar and the sky around it, built at runtime from the
## owner's own TankiVerse resource server. Nothing is copied into res:// (docs/ARCHITECTURE.md:207,
## "the raw Tanki assets ... are never copied into the repository"); [method resource_folder] is the
## same `[game] weapons/data_folder` setting WeaponAssets and the weapon art already read.
##
## What the original does (client-main/src/alternativa/tanks/gui/TankPreview.as, the game's own
## garage window):
##
##   * `garage_box_model` is `garage/garage.3ds` (resourceserver-main/manifests/resourceModels.json:16-19).
##     Its 16 objects are parsed with the engine's Parser3DS, each gets ONE texture chosen by its name
##     (:189-284, [constant TEXTURE_BY_OBJECT] below), every mesh is shifted `mesh.x = 70` (:285) and the
##     whole room is moved `garageMeshContainer.z = -130` (:141) while the tank stays at (0, 0, 0)
##     (:140). So the tank stands at (-70, 0, +130) in the file's own coordinates.
##   * Nothing is lit: no light and no ambient colour is set anywhere in TankPreview.as, and Camera3D
##     defaults to none. The sun patches, the shadows of the girders and the dirt are BAKED into the
##     textures, so the room here is unshaded and textured, and it never casts a shadow onto the tank
##     (a 12 m tall roof between the garage's sun and the tank would black the tank out).
##   * The background is a SkyBox of `skyboxes/skybox2/04.jpg` on all six faces (:294-297,
##     resourceImages.json:3300 `skybox2_1`) — read from its pre-compressed `04.dds` when the folder
##     carries one (see [method build_sky]).
##
## Units: Tanki centimetres, Z up -> Godot metres, Y up, through [TankiSpace] (1 unit = 0.01 m).
## Winding is reversed exactly as TankParts does it (3DS faces are counter-clockwise from the front,
## Godot's are clockwise), and V is flipped as Parser3DS does (`vertex.v = 1 - v`,
## Parser3DS.as:756 of the decompiled engine).
##
## Every miss degrades instead of failing: an unset or absent folder, a missing garage.3ds or an
## unreadable floor texture leaves [param root] empty, says why once, and answers `built: false`, and
## the caller (TankPreview) keeps its synthetic room. A missing texture of any other object only drops
## that object, as the original draws nothing for a face without a material.
##
## Colour: the frame is tone-mapped (Filmic in the garage's Environment), which would brighten and
## flatten a baked texture that the original put on screen 1:1. The room and the sky therefore run the
## tone mapper backwards on their own texels (MapEnvironment.SKY_TONEMAP_SHADER_CODE, the same code
## the battle's sky uses and measured there), so the JPEG reaches the screen unchanged.

## The resource-server setting, shared with WeaponAssets (client/game/project.godot [game] weapons/data_folder).
const SETTING_DATA_FOLDER: String = "game/weapons/data_folder"
## The pictures' decoder, shared with every reader of game data (decoded by content: PNG, JPEG, WebP, BMP, DDS).
const GAME_DATA_IMAGE: GDScript = preload("res://scenes/battle/map/game_data_image.gd")

## resourceModels.json:16-19 `garage_box_model`; the `?v1` there is a cache-busting query.
const MODEL_FILE: String = "garage/garage.3ds"
## resourceImages.json:3300 `skybox2_1`, the one picture TankPreview.as:296-297 puts on all six faces.
const SKY_FILE: String = "skyboxes/skybox2/04.jpg"

## 1 Tanki unit = 1 cm.
const UNITS_TO_METERS: float = TankiSpace.DEFAULT_UNITS_TO_METERS
## TankPreview.as:285 `mesh.x = 70`, applied to every garage mesh. That ASSIGNS the mesh's x rather
## than adding to it, which is a plain +70 shift only because the keyframer position of all 16 objects
## is zero with a zero pivot and an identity object frame (its origin is 0.001 units off; verified by
## garage_check.gd), so Parser3DS leaves each mesh at the origin with scene-space vertices.
const MESH_OFFSET_X: float = 70.0
## TankPreview.as:141 `garageMeshContainer.z = -130`: the room sits 130 units lower than the tank.
const CONTAINER_OFFSET_Z: float = -130.0

## The object every other one stands on: the hangar shell with the floor plan on it
## (TankPreview.as:217 `Object06` -> obj6). Without it there is no floor, so the room is not built.
const FLOOR_OBJECT: String = "Object06"

## Texture key -> file below the resource server. The keys are TankPreview.as's own variable names and
## the files are the manifest's `garage_box_img*` entries (resourceImages.json:766-810). `obj3` is
## loaded by the original (:171, :180) but no rule below ever applies it, so it is not listed.
const TEXTURE_FILES: Dictionary = {
	"tree": "garage/tree.png",    # garage_box_img1  -> :168, :177
	"obj1": "garage/obj1.jpg",    # garage_box_img3  -> :169, :178
	"obj2": "garage/obj2.png",    # garage_box_img4a -> :170, :179
	"obj4": "garage/obj4.jpg",    # garage_box_img8  -> :172, :181
	"obj5": "garage/obj5.jpg",    # garage_box_img9  -> :173, :182
	"obj6": "garage/obj6.jpg",    # garage_box_img10 -> :174, :183
	"obj7": "garage/obj7.jpg",    # garage_box_img11 -> :175, :184
	"tower": "garage/tower.jpg",  # garage_box_img12 -> :176, :185
}

## Texture key -> the object names TankPreview.as gives that texture, with the line of the rule. Names
## the loaded file does not contain (the original's list is written for a bigger garage than
## garage.3ds) are simply never met. `stuff01`..`stuff04` are in no rule: the original draws nothing
## for them, and their own textures (STUFF01.JPG, STUFF02.PNG in the file's materials) are on no
## server, so they are not drawn here either.
const TEXTURE_BY_OBJECT: Dictionary = {
	"tower": ["Tower"],                                                    # :193
	"obj7": ["bg2", "bg"],                                                 # :197, :201
	"obj2": ["wall_10", "Object20", "girders",                             # :209, :213, :225
		"Object92", "Object95", "Object89", "Object84", "Object85", "Object88", "Object91",
		"Object141", "Object142", "Object94", "Object93", "Object90", "Object96", "Object02"],  # :277
	"obj6": ["Object06"],                                                  # :217
	"obj1": ["pandus_2", "Object105", "Object10", "Object11", "Object12", "Object13"],  # :221, :233, :245
	"obj5": ["pandus_1", "Object104", "Object79", "Object05", "Object25", "Object26",  # :229, :237, :241, :249, :257
		"wall_8", "wall_6", "Object23", "Object24", "Object22"],           # :261, :265, :269
	"obj4": ["Object40", "Object41", "Object42", "Object43", "Object36", "Object37", "Object38",  # :253
		"Object81", "Object80", "Object04",                                # :253, :273
		"Object56", "Object57", "Object54", "Object136", "Object146", "Object45", "Object58",  # :281
		"Object49", "Object82", "Object69", "Object70", "Object68", "Object67", "Object77",
		"Object78", "Object59", "Object60"],
}
## `obj.name.indexOf(...) >= 0` rules (substring, not equality): TankPreview.as:189 `tree`, :205 `wall_`.
## They run BEFORE the exact-name rules above, which is why `wall_10` (:209), `wall_8` (:261) and
## `wall_6` (:265) can override the `wall_` -> obj1 rule.
const TEXTURE_BY_SUBSTRING: Array[Array] = [["tree", "tree"], ["wall_", "obj1"]]

## Alpha below this is not drawn (a cut-out, not a blend: a 254-face girder mesh cannot be sorted
## face by face, and a blend would show it). Only textures that really carry an alpha channel use it
## (tree.png, obj2.png; the JPEGs have none).
const CUTOUT_ALPHA: float = 0.5

## Visual layers of the room's meshes: layer 1 (what every camera draws) and layer 2, which only the
## tank's shadow decal (TankPreview's TankShadow, cull_mask 2) reaches, so the decal darkens the floor
## and never the tank standing in it.
const ROOM_VISUAL_LAYERS: int = 3

## Which curve of MapEnvironment the room and the sky pre-invert, by Environment.tonemap_mode.
const TONEMAP_MODE_FILMIC: int = 2
const TONEMAP_MODE_ACES: int = 3

## Shared head of the room's spatial shader; the tone-map code and the fragment follow.
const ROOM_SHADER_HEAD: String = """
shader_type spatial;
render_mode unshaded, %s;
#include "res://rendering/world_texture_sampling.gdshaderinc"
#include "res://rendering/gl/gl_encoding.gdshaderinc"
#include "res://rendering/gl/gl_tonemap.gdshaderinc"
#include "res://rendering/gl/gl_decals.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
"""
## On OpenGL 3.3 Core (rendering/gl/README.md "Pictures") the texel arrives encoded and the engine decodes ALBEDO,
## tone-maps it and encodes it again, so the room works out Vulkan's albedo — the picture's radiance, with the tank's shadow
## decal mixed in as Vulkan mixes it (the OpenGL renderer does not draw decals) — and hands over what those steps turn
## into the picture Vulkan shows.
const ROOM_FRAGMENT_OPAQUE: String = """
void fragment() {
	vec3 picture = sample_world_texture(albedo_texture, UV).rgb;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 surface = gl_decals_over(tonemap_inverse(gl_exact_decode(picture)), VERTEX, NORMAL, INV_VIEW_MATRIX);
	ALBEDO = gl_from_linear(gl_tonemap_inverse(gl_engine_encode_inverse(gl_exact_encode(gl_tonemap(surface)))));
#else
	ALBEDO = tonemap_inverse(picture);
#endif
}
"""
const ROOM_FRAGMENT_CUTOUT: String = """
uniform float alpha_cutoff = 0.5;

void fragment() {
	vec4 texel = sample_world_texture(albedo_texture, UV);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 surface = gl_decals_over(tonemap_inverse(gl_exact_decode(texel.rgb)), VERTEX, NORMAL, INV_VIEW_MATRIX);
	ALBEDO = gl_from_linear(gl_tonemap_inverse(gl_engine_encode_inverse(gl_exact_encode(gl_tonemap(surface)))));
#else
	ALBEDO = tonemap_inverse(texel.rgb);
#endif
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
}
"""

## The six faces of the original's SkyBox all carry the same picture, so the six samplers of
## MapEnvironment.SKYBOX_SHADER_CODE collapse into one. The face layout is that shader's (Godot
## (x, y up, -z forward) -> Tanki t = (x, -z, y); top +Z, bottom -Z, front +Y, right +X, back -Y,
## left -X, each face upright as seen from inside) — measured there, reused here.
const SKY_SHADER_FRAGMENT: String = """
shader_type sky;
#include "res://rendering/gl/gl_encoding.gdshaderinc"

uniform sampler2D sky_face : source_color, filter_linear, repeat_disable;
"""
const SKY_SHADER_BODY: String = """
void sky() {
	vec3 t = vec3(EYEDIR.x, -EYEDIR.z, EYEDIR.y);
	vec3 a = abs(t);
	vec3 c;
	if (a.z >= a.x && a.z >= a.y) {
		if (t.z > 0.0) {
			c = texture(sky_face, vec2(0.5 + 0.5 * t.x / a.z, 0.5 + 0.5 * t.y / a.z)).rgb;
		} else {
			c = texture(sky_face, vec2(0.5 + 0.5 * t.x / a.z, 0.5 - 0.5 * t.y / a.z)).rgb;
		}
	} else if (a.y >= a.x) {
		if (t.y > 0.0) {
			c = texture(sky_face, vec2(0.5 + 0.5 * t.x / a.y, 0.5 - 0.5 * t.z / a.y)).rgb;
		} else {
			c = texture(sky_face, vec2(0.5 - 0.5 * t.x / a.y, 0.5 - 0.5 * t.z / a.y)).rgb;
		}
	} else {
		if (t.x > 0.0) {
			c = texture(sky_face, vec2(0.5 - 0.5 * t.y / a.x, 0.5 - 0.5 * t.z / a.x)).rgb;
		} else {
			c = texture(sky_face, vec2(0.5 + 0.5 * t.y / a.x, 0.5 - 0.5 * t.z / a.x)).rgb;
		}
	}
	// Never in the radiance-cubemap pass: that one feeds ambient light and reflections (which the
	// garage's Environment takes from a colour, not from this sky), see MapEnvironment.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// OpenGL hands the face over encoded and takes COLOR as encoded (rendering/gl/README.md "Sky"): the picture is
	// handed back as what the engine's decode, tone mapper and encode turn into it.
	if (!AT_CUBEMAP_PASS) {
		c = gl_from_linear(tonemap_inverse(gl_engine_encode_inverse(c)));
	}
#else
	if (!AT_CUBEMAP_PASS) {
		c = tonemap_inverse(c);
	}
#endif
	COLOR = c;
}
"""


## One parsed object of garage.3ds, ready to be given a material.
class Piece extends RefCounted:
	var object_name: String = ""
	## "" when TankPreview.as gives the object no texture (it is then not drawn).
	var texture_key: String = ""
	var mesh: ArrayMesh = null
	var vertex_count: int = 0
	var triangle_count: int = 0


## Folder -> Array[Piece] parsed from its garage.3ds, or null when that folder cannot give one (cached
## so a machine without the room says so once and does not re-read the disk on every garage visit).
static var _pieces_by_folder: Dictionary = {}
## Absolute file path -> { "texture": Texture2D, "cutout": bool }, or null when unreadable.
static var _textures: Dictionary = {}
## Warning key -> true: one line per distinct problem, per process.
static var _warned: Dictionary = {}
static var _room_shaders: Dictionary = {}
static var _sky_shader: Shader = null


# --- Public API ---------------------------------------------------------------------------------


## The resource-server root, "" when the setting is unset.
static func resource_folder() -> String:
	return str(ProjectSettings.get_setting(SETTING_DATA_FOLDER, "")).strip_edges()


## True when [param folder] is a folder holding the hangar model. Silent.
static func has_hangar(folder: String) -> bool:
	return not folder.is_empty() and FileAccess.file_exists(folder.path_join(MODEL_FILE))


## Adds one MeshInstance3D per drawn object of garage.3ds under [param root], named after the object.
## [param environment] (may be null) tells which tone-mapping curve to pre-invert.
##
## Returns
## [codeblock]
## {
##     "built": bool,            # false = nothing was added, see "reason"
##     "reason": String,         # why not, "" when built
##     "objects": Array,         # names of the objects drawn
##     "skipped": Array,         # names TankPreview.as gives no texture (not drawn)
##     "missing": Array,         # names whose texture could not be read (not drawn)
##     "vertices": int, "triangles": int,   # of the objects drawn
##     "bounds": AABB,           # of the objects drawn, in root space, metres
## }
## [/codeblock]
static func build(root: Node3D, folder: String, environment: Environment = null) -> Dictionary:
	var result: Dictionary = {
		"built": false, "reason": "", "objects": [], "skipped": [], "missing": [],
		"vertices": 0, "triangles": 0, "bounds": AABB(),
	}
	if root == null:
		result["reason"] = "no root node"
		return result
	var pieces: Array = _load_pieces(folder, result)
	if pieces.is_empty():
		return result

	var tonemap: Dictionary = _tonemap_uniforms(environment)
	var materials: Dictionary = {}
	var bounds: AABB = AABB()
	var has_bounds: bool = false
	var added: Array[MeshInstance3D] = []
	for entry: Variant in pieces:
		var piece: Piece = entry as Piece
		if piece == null:
			continue
		if piece.texture_key.is_empty():
			(result["skipped"] as Array).append(piece.object_name)
			continue
		var material: ShaderMaterial = materials.get(piece.texture_key, null)
		if material == null:
			material = _room_material(folder, piece.texture_key, tonemap)
			materials[piece.texture_key] = material
		if material == null:
			(result["missing"] as Array).append(piece.object_name)
			continue
		var instance: MeshInstance3D = MeshInstance3D.new()
		instance.name = piece.object_name
		instance.mesh = piece.mesh
		instance.material_override = material
		# The room is baked light; a roof that casts a shadow would black the tank out.
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.layers = ROOM_VISUAL_LAYERS
		added.append(instance)
		(result["objects"] as Array).append(piece.object_name)
		result["vertices"] = int(result["vertices"]) + piece.vertex_count
		result["triangles"] = int(result["triangles"]) + piece.triangle_count
		var piece_bounds: AABB = piece.mesh.get_aabb()
		bounds = piece_bounds if not has_bounds else bounds.merge(piece_bounds)
		has_bounds = true

	if not (result["objects"] as Array).has(FLOOR_OBJECT):
		for instance: MeshInstance3D in added:
			instance.free()
		result["objects"] = []
		result["vertices"] = 0
		result["triangles"] = 0
		result["reason"] = "the floor object %s could not be drawn" % FLOOR_OBJECT
		_warn_once("floor|" + folder, "GarageHangar: %s of %s has no readable texture; the garage keeps its synthetic room" % [FLOOR_OBJECT, folder])
		return result
	for instance: MeshInstance3D in added:
		root.add_child(instance)
	result["built"] = true
	result["bounds"] = bounds
	return result


## Sets the sky of TankPreview.as:294-297 as [param environment]'s background and switches the
## Environment's ambient and reflected light to plain colours, so the sky lights nothing (the tank's
## light stays exactly what the garage has always used). False, environment untouched, when the sky
## picture is unreadable.
##
## The picture is the pre-compressed `skyboxes/skybox2/04.dds` when the folder carries one (S3TC/DXT1
## with mips, 0.7 MB instead of the 5.6 MB the JPEG costs uploaded; written at release build time by
## client/deploy/windows/packer/make_dds.gd, docs/GARAGE_SPEC.md "The sky"), else the JPEG as before.
static func build_sky(folder: String, environment: Environment) -> bool:
	if environment == null or folder.is_empty():
		return false
	var loaded: Dictionary = _texture(folder.path_join(SKY_FILE), true)
	if loaded.is_empty():
		return false
	if _sky_shader == null:
		_sky_shader = Shader.new()
		_sky_shader.code = SKY_SHADER_FRAGMENT + MapEnvironment.SKY_TONEMAP_SHADER_CODE + SKY_SHADER_BODY
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _sky_shader
	material.set_shader_parameter(&"sky_face", loaded["texture"])
	_set_tonemap_parameters(material, _tonemap_uniforms(environment))
	var sky: Sky = Sky.new()
	sky.sky_material = material
	# One static picture: the smallest radiance map is plenty for a sky nothing samples for light.
	sky.radiance_size = Sky.RADIANCE_SIZE_32
	environment.sky = sky
	# A Sky, but not a map world: GraphicsSettings must go on leaving this Environment alone, or the first
	# setting changed from the garage would re-tone-map and re-light the hangar.
	environment.set_meta(GraphicsSettings.LEAVE_ALONE_META, true)
	environment.background_mode = Environment.BG_SKY
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	return true


## Releases every parsed mesh and decoded texture, and lets every warning be said again.
static func clear_cache() -> void:
	_pieces_by_folder.clear()
	_textures.clear()
	_warned.clear()


## The texture key TankPreview.as gives [param object_name], "" when it gives none. The exact-name rules
## win over the substring ones, as in the original where they run after them (wall_10 is obj2, not obj1).
static func texture_key_for(object_name: String) -> String:
	var exact: String = _exact_texture_key(object_name)
	if not exact.is_empty():
		return exact
	for rule: Array in TEXTURE_BY_SUBSTRING:
		if object_name.contains(str(rule[0])):
			return str(rule[1])
	return ""


# --- Model ----------------------------------------------------------------------------------------


static func _exact_texture_key(object_name: String) -> String:
	for key: String in TEXTURE_BY_OBJECT:
		if (TEXTURE_BY_OBJECT[key] as Array).has(object_name):
			return key
	return ""


## The parsed objects of [param folder]'s garage.3ds, cached; an empty array (with the reason in
## [param result]) when the folder or the file cannot give any.
static func _load_pieces(folder: String, result: Dictionary) -> Array:
	if _pieces_by_folder.has(folder):
		var cached: Variant = _pieces_by_folder[folder]
		if cached == null:
			result["reason"] = "the model of %s was already found unusable" % folder
			return []
		return cached as Array
	var reason: String = ""
	if folder.is_empty():
		reason = "%s is not set" % SETTING_DATA_FOLDER
	elif not DirAccess.dir_exists_absolute(folder):
		reason = "%s points at %s, which is not a folder on this machine" % [SETTING_DATA_FOLDER, folder]
	elif not FileAccess.file_exists(folder.path_join(MODEL_FILE)):
		reason = "%s has no %s" % [folder, MODEL_FILE]
	var pieces: Array = []
	if reason.is_empty():
		var report: MapLoadReport = MapLoadReport.new()
		var model: Model3DS = Model3DS.parse(FileAccess.get_file_as_bytes(folder.path_join(MODEL_FILE)),
			MODEL_FILE, report)
		if model == null:
			reason = "%s could not be parsed (%s)" % [MODEL_FILE, "; ".join(report.warnings)]
		else:
			for part: Model3DS.Part in model.parts:
				var piece: Piece = _make_piece(part)
				if piece != null:
					pieces.append(piece)
			if pieces.is_empty():
				reason = "%s holds no drawable object" % MODEL_FILE
	if not reason.is_empty():
		_pieces_by_folder[folder] = null
		result["reason"] = reason
		_warn_once("model|" + folder, "GarageHangar: %s; the garage keeps its synthetic room" % reason)
		return []
	_pieces_by_folder[folder] = pieces
	return pieces


static func _make_piece(part: Model3DS.Part) -> Piece:
	var vertex_count: int = part.vertices.size()
	if vertex_count == 0 or part.indices.size() < 3:
		return null
	var piece: Piece = Piece.new()
	piece.object_name = part.object_name
	piece.texture_key = texture_key_for(part.object_name)
	piece.vertex_count = vertex_count

	# Scene space -> the room as the original places it (mesh.x = 70, container z = -130) -> Godot.
	var shift: Vector3 = Vector3(MESH_OFFSET_X, 0.0, CONTAINER_OFFSET_Z)
	var vertices: PackedVector3Array = PackedVector3Array()
	vertices.resize(vertex_count)
	for index: int in vertex_count:
		vertices[index] = TankiSpace.to_godot_position(part.vertices[index] + shift, UNITS_TO_METERS)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	if part.uvs.size() == vertex_count:
		var uvs: PackedVector2Array = PackedVector2Array()
		uvs.resize(vertex_count)
		for index: int in vertex_count:
			uvs[index] = Vector2(part.uvs[index].x, 1.0 - part.uvs[index].y)
		arrays[Mesh.ARRAY_TEX_UV] = uvs

	var indices: PackedInt32Array = PackedInt32Array()
	@warning_ignore("integer_division")
	var face_count: int = part.indices.size() / 3
	for face: int in face_count:
		var base: int = face * 3
		var first: int = part.indices[base]
		var second: int = part.indices[base + 1]
		var third: int = part.indices[base + 2]
		if first >= vertex_count or second >= vertex_count or third >= vertex_count:
			continue
		# 3DS faces are counter-clockwise from the front, Godot's clockwise (TankParts._build_mesh).
		indices.append(first)
		indices.append(third)
		indices.append(second)
	if indices.is_empty():
		return null
	arrays[Mesh.ARRAY_INDEX] = indices
	@warning_ignore("integer_division")
	var triangles: int = indices.size() / 3
	piece.triangle_count = triangles
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.resource_name = part.object_name
	piece.mesh = mesh
	return piece


# --- Materials and textures -----------------------------------------------------------------------


## The unshaded material of texture [param texture_key]; null (after one warning) when its file cannot
## be read.
static func _room_material(folder: String, texture_key: String, tonemap: Dictionary) -> ShaderMaterial:
	var relative: String = str(TEXTURE_FILES.get(texture_key, ""))
	if relative.is_empty():
		return null
	var loaded: Dictionary = _texture(folder.path_join(relative))
	if loaded.is_empty():
		return null
	var cutout: bool = bool(loaded["cutout"])
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = _room_shader(cutout)
	material.set_shader_parameter(&"albedo_texture", loaded["texture"])
	if cutout:
		material.set_shader_parameter(&"alpha_cutoff", CUTOUT_ALPHA)
	_set_tonemap_parameters(material, tonemap)
	return material


## Two shaders: the opaque one, and the cut-out one (ALPHA_SCISSOR_THRESHOLD is a compile-time
## property of a Godot shader, so it cannot be a uniform switch). Cut-outs are drawn two-sided: a tree
## is a single quad and a girder grating is seen from both sides.
static func _room_shader(cutout: bool) -> Shader:
	if _room_shaders.has(cutout):
		return _room_shaders[cutout]
	var shader: Shader = Shader.new()
	shader.code = (ROOM_SHADER_HEAD % ["cull_disabled" if cutout else "cull_back"]) \
		+ MapEnvironment.SKY_TONEMAP_SHADER_CODE \
		+ (ROOM_FRAGMENT_CUTOUT if cutout else ROOM_FRAGMENT_OPAQUE)
	_room_shaders[cutout] = shader
	return shader


## The uniforms of MapEnvironment.SKY_TONEMAP_SHADER_CODE for [param environment]'s tone mapper: the
## curve to undo, and the white point and exposure it was run with.
static func _tonemap_uniforms(environment: Environment) -> Dictionary:
	var curve: int = MapEnvironment.TONEMAP_CURVE_NONE
	var white: float = 1.0
	var exposure: float = 1.0
	if environment != null:
		match environment.tonemap_mode:
			TONEMAP_MODE_FILMIC:
				curve = MapEnvironment.TONEMAP_CURVE_FILMIC
			TONEMAP_MODE_ACES:
				curve = MapEnvironment.TONEMAP_CURVE_ACES
			_:
				pass
		white = environment.tonemap_white
		exposure = environment.tonemap_exposure
	return {"curve": curve, "white": white, "exposure": exposure}


static func _set_tonemap_parameters(material: ShaderMaterial, tonemap: Dictionary) -> void:
	material.set_shader_parameter(MapEnvironment.SKYBOX_TONEMAP_CURVE_UNIFORM, tonemap["curve"])
	material.set_shader_parameter(MapEnvironment.SKYBOX_TONEMAP_WHITE_UNIFORM, tonemap["white"])
	material.set_shader_parameter(MapEnvironment.SKYBOX_TONEMAP_EXPOSURE_UNIFORM, tonemap["exposure"])


## The decoded texture at [param file_path] with mipmaps (a rotating camera would shimmer a 2048 px
## baked plan without them) and whether it carries an alpha channel; an empty Dictionary when the file
## is missing or unreadable. Cached by absolute path.
##
## With [param compressed_beside] the file's pre-compressed `.dds` twin is taken first when there is one
## (BonusAssets.load_dds_beside, the one place that rule lives), with the mip chain it was saved with;
## the file itself is the fallback. Only the sky face asks for it — the room's textures stay as they are.
static func _texture(file_path: String, compressed_beside: bool = false) -> Dictionary:
	if _textures.has(file_path):
		var cached: Variant = _textures[file_path]
		return {} if cached == null else cached as Dictionary
	var record: Dictionary = {}
	var image: Image = BonusAssets.load_dds_beside(file_path) if compressed_beside else null
	var precompressed: bool = image != null
	if image == null:
		image = _load_image(file_path)
	if image == null:
		_warn_once("texture|" + file_path, "GarageHangar: %s is missing or could not be decoded" % file_path)
	else:
		var cutout: bool = image.detect_alpha() != Image.ALPHA_NONE
		if not precompressed:
			image.generate_mipmaps()
		var texture: ImageTexture = ImageTexture.create_from_image(image)
		texture.resource_name = file_path.get_file()
		record = {"texture": texture, "cutout": cutout}
	_textures[file_path] = record if not record.is_empty() else null
	return record


## One image off disk, decoded by its content first (a `.jpg` that holds a PNG is not unheard of in
## these folders, see WeaponAssets._load_image, and the release's pack holds the hangar's pictures
## re-encoded as WebP under their old names: GameDataImage) and by its name second.
static func _load_image(file_path: String) -> Image:
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
	if bytes.is_empty():
		return null
	if not GAME_DATA_IMAGE.sniff(bytes).is_empty():
		var image: Image = GAME_DATA_IMAGE.decode(bytes)
		if image != null:
			return image
	var loaded: Image = Image.load_from_file(file_path)
	if loaded == null or loaded.is_empty():
		return null
	return loaded


static func _warn_once(key: String, message: String) -> void:
	if _warned.has(key):
		return
	_warned[key] = true
	push_warning(message)
