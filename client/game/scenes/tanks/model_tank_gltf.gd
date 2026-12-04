class_name ModelTankGLTF
extends RefCounted
## CPU-only reader for the glTF 2.0 profile written by tools/tank_gltf_convert.gd.
## Standard geometry and preview materials remain usable in any glTF viewer. Arena reads
## the original embedded texture layers and gameplay extras to retain paint and animation.
## No ResourceLoader, GLTFDocument or RenderingServer calls: safe on a preparation worker.

const MAX_FILE_BYTES: int = 128 * 1024 * 1024
## The pictures' decoder, shared with every reader of game data (decoded by content: PNG, JPEG, WebP, BMP, DDS).
const GAME_DATA_IMAGE: GDScript = preload("res://scenes/battle/map/game_data_image.gd")
const MAX_ELEMENTS: int = 1000000
const ROLES: PackedStringArray = ["body", "track_left", "track_right", "barrel"]
## The turrets whose package carries a `barrel` surface.
const BARREL_ITEMS: PackedStringArray = ["vulcan"]

var _document: Dictionary = {}
var _binary: PackedByteArray = PackedByteArray()
var _problem: String = ""


static func parse(bytes: PackedByteArray, label: String = "tank.glb") -> Dictionary:
	var reader: ModelTankGLTF = ModelTankGLTF.new()
	var result: Dictionary = reader._read(bytes)
	if result.is_empty():
		push_warning("ModelTankGLTF: %s: %s" % [label, reader._problem])
	return result


func _fail(message: String) -> Dictionary:
	if _problem.is_empty():
		_problem = message
	return {}


func _read(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 28 or bytes.size() > MAX_FILE_BYTES:
		return _fail("invalid GLB size")
	if bytes.decode_u32(0) != 0x46546c67 or bytes.decode_u32(4) != 2 or bytes.decode_u32(8) != bytes.size():
		return _fail("invalid GLB 2.0 header")
	var offset: int = 12
	var json_bytes: PackedByteArray = PackedByteArray()
	while offset < bytes.size():
		if bytes.size() - offset < 8:
			return _fail("truncated GLB chunk header")
		var length: int = bytes.decode_u32(offset)
		var chunk_type: int = bytes.decode_u32(offset + 4)
		offset += 8
		if length <= 0 or length % 4 != 0 or length > bytes.size() - offset:
			return _fail("invalid GLB chunk range")
		if chunk_type == 0x4e4f534a and json_bytes.is_empty() and offset == 20:
			json_bytes = bytes.slice(offset, offset + length)
		elif chunk_type == 0x004e4942 and not json_bytes.is_empty() and _binary.is_empty():
			_binary = bytes.slice(offset, offset + length)
		else:
			return _fail("unsupported or duplicate GLB chunk")
		offset += length
	var json: JSON = JSON.new()
	if json_bytes.is_empty() or _binary.is_empty() or json.parse(json_bytes.get_string_from_utf8()) != OK \
			or not json.data is Dictionary:
		return _fail("missing binary data or invalid glTF JSON")
	_document = json.data
	var asset: Dictionary = _dictionary(_document.get("asset"))
	if asset.get("version", "") != "2.0" or not _document.get("extensionsRequired", []) is Array \
			or not _document.get("extensionsRequired", []).is_empty():
		return _fail("unsupported glTF version or required extensions")
	var buffers: Array = _array(_document.get("buffers"))
	if buffers.size() != 1 or not buffers[0] is Dictionary:
		return _fail("expected one embedded buffer")
	var binary_length: int = _integer(buffers[0], "byteLength")
	if buffers[0].has("uri") or binary_length < 1 or binary_length > _binary.size() \
			or _binary.size() - binary_length > 3:
		return _fail("invalid embedded buffer length")
	_binary.resize(binary_length)
	for collection: String in ["accessors", "bufferViews", "meshes", "nodes", "images", "scenes"]:
		if not _document.get(collection) is Array:
			return _fail("missing %s array" % collection)
		for entry: Variant in _document[collection]:
			if not entry is Dictionary:
				return _fail("invalid %s entry" % collection)
	var extras: Dictionary = _dictionary(_document.get("extras"))
	var metadata: Dictionary = _dictionary(extras.get("arena_tank"))
	if not _valid_metadata(metadata):
		return _fail("invalid arena_tank metadata")
	var nodes: Array = _document["nodes"]
	var scenes: Array = _document["scenes"]
	var scene_index: int = _integer(_document, "scene")
	if scene_index < 0 or scene_index >= scenes.size():
		return _fail("invalid default scene")
	var scene_roots_json: Array = _array(scenes[scene_index].get("nodes"))
	if scene_roots_json.is_empty():
		return _fail("empty default scene")
	var scene_roots: PackedInt32Array = PackedInt32Array()
	for node_index: Variant in scene_roots_json:
		if not _valid_integer(node_index) or int(node_index) >= nodes.size():
			return _fail("invalid scene root")
		scene_roots.append(int(node_index))
	var meshes: Dictionary = {}
	var markers: Dictionary = {}
	for node_index: int in nodes.size():
		var node: Dictionary = nodes[node_index]
		var node_extras: Dictionary = _dictionary(node.get("extras"))
		var role: String = String(node_extras.get("arena_role", ""))
		if node.has("mesh"):
			if not ROLES.has(role) or meshes.has(role) or not scene_roots.has(node_index) \
					or not _identity_node(node):
				return _fail("invalid drawable role node")
			var mesh: Dictionary = _read_mesh(_integer(node, "mesh"))
			if mesh.is_empty():
				return {}
			meshes[role] = mesh
		else:
			var node_name: String = String(node.get("name", ""))
			if node_name.to_lower().begins_with("mount") or node_name.to_lower().begins_with("muzzle") \
					or node_name.to_lower() == "fmnt" or node_name.to_lower() == "laser":
				if markers.has(node_name) or not scene_roots.has(node_index) or node.has("children"):
					return _fail("invalid marker hierarchy")
				var marker_point: Variant = _marker_position(node)
				if not marker_point is Vector3:
					return _fail("invalid marker transform")
				markers[node_name] = marker_point
	if not _valid_roles_and_markers(metadata, meshes, markers):
		return _fail("missing or inconsistent gameplay geometry/markers")
	var details: Image = _read_image(_integer(metadata, "details_image"))
	var lightmap: Image = _read_image(_integer(metadata, "lightmap_image"))
	if details == null or lightmap == null:
		return _fail("missing or undecodable original texture layers")
	return {"metadata": metadata, "meshes": meshes, "details_image": details, "lightmap_image": lightmap}


func _valid_metadata(metadata: Dictionary) -> bool:
	if _integer(metadata, "version") != 1 or not metadata.get("kind", "") in ["hull", "turret"] \
			or not metadata.get("folder_name") is String or String(metadata["folder_name"]).is_empty() \
			or _integer(metadata, "modification") < 0 or _integer(metadata, "modification") > 3:
		return false
	# A skin's package (docs/GARAGE_2017_2019_SPEC.md §4.4 item 3) names its skin; `modification` is then the
	# modification its geometry came from. TankParts compares the name with the skin it was asked for.
	if metadata.has("skin") and (not metadata["skin"] is String or String(metadata["skin"]).is_empty()):
		return false
	if not _numbers(metadata.get("bounds"), 6) or not _numbers(metadata.get("mount"), 3) \
			or not _numbers(metadata.get("flag_mount"), 3) or not metadata.get("muzzles") is Array \
			or not metadata.get("object_names") is Array:
		return false
	for extent: Variant in metadata["bounds"].slice(3):
		if float(extent) <= 0.0:
			return false
	for muzzle: Variant in metadata["muzzles"]:
		if not _numbers(muzzle, 3):
			return false
	# The Striker's `laser` marker (optional: only its packages name one; the 72 standard parts' bytes are unchanged).
	if metadata.has("laser") and not _numbers(metadata["laser"], 3):
		return false
	# The turret's weapon-hit boxes (optional: TankParts.Part.hit_box_transforms / hit_box_sizes; without them the turret is
	# hit on its bounds, `Dego.as:79-85`): 15 numbers per box — origin, basis columns x, y, z, a positive size.
	if metadata.has("hit_boxes"):
		if not metadata["hit_boxes"] is Array:
			return false
		for box: Variant in metadata["hit_boxes"]:
			if not _numbers(box, 15):
				return false
			for extent: Variant in (box as Array).slice(12):
				if float(extent) <= 0.0:
					return false
	for object_name: Variant in metadata["object_names"]:
		if not object_name is String or String(object_name).is_empty():
			return false
	for ratio: String in ["track_uv_per_metre", "barrel_uv_per_radian"]:
		if not _number(metadata.get(ratio)) or float(metadata[ratio]) < 0.0:
			return false
	return true


func _valid_roles_and_markers(metadata: Dictionary, meshes: Dictionary, markers: Dictionary) -> bool:
	if not meshes.has("body"):
		return false
	var bounds_data: Array = metadata["bounds"]
	var bounds: AABB = AABB(_vector(bounds_data), Vector3(bounds_data[3], bounds_data[4], bounds_data[5])).grow(0.0001)
	for mesh: Dictionary in meshes.values():
		for vertex: Vector3 in mesh["arrays"][Mesh.ARRAY_VERTEX]:
			if not bounds.has_point(vertex):
				return false
	var names: Array = metadata["object_names"]
	var muzzle_names: Array[String] = []
	var mount_names: Array[String] = []
	var flag_name: String = ""
	for object_name: String in names:
		var lower: String = object_name.to_lower()
		if lower.begins_with("muzzle"):
			muzzle_names.append(object_name)
		elif lower.begins_with("mount"):
			mount_names.append(object_name)
		elif lower == "fmnt":
			flag_name = object_name
	if metadata["kind"] == "hull":
		if not meshes.has("track_left") or not meshes.has("track_right") or meshes.has("barrel") \
				or mount_names.is_empty() or float(metadata["track_uv_per_metre"]) <= 0.0:
			return false
		return _marker_matches(markers, mount_names[0], metadata["mount"])
	if meshes.has("track_left") or meshes.has("track_right") or muzzle_names.is_empty() \
			or muzzle_names.size() != metadata["muzzles"].size() or flag_name.is_empty():
		return false
	# The `barrel` surface: the Vulcan's spinning barrel (the other eleven turrets have none).
	if (metadata["folder_name"] in BARREL_ITEMS) != meshes.has("barrel"):
		return false
	if meshes.has("barrel") and float(metadata["barrel_uv_per_radian"]) <= 0.0:
		return false
	muzzle_names.sort()
	for index: int in muzzle_names.size():
		if not _marker_matches(markers, muzzle_names[index], metadata["muzzles"][index]):
			return false
	if metadata.has("laser") and not _marker_matches(markers, "laser", metadata["laser"]):
		return false
	return _marker_matches(markers, flag_name, metadata["flag_mount"])


func _marker_matches(markers: Dictionary, marker_name: String, values: Array) -> bool:
	return markers.has(marker_name) and Vector3(markers[marker_name]).distance_to(_vector(values)) < 0.00001


func _read_mesh(mesh_index: int) -> Dictionary:
	var meshes: Array = _document["meshes"]
	if mesh_index < 0 or mesh_index >= meshes.size():
		return _fail("invalid mesh index")
	var mesh: Dictionary = meshes[mesh_index]
	var primitives: Array = _array(mesh.get("primitives"))
	if primitives.size() != 1 or not primitives[0] is Dictionary:
		return _fail("expected one primitive per role")
	var primitive: Dictionary = primitives[0]
	if _integer(primitive, "mode", 4) != 4 or primitive.has("targets") or primitive.has("extensions"):
		return _fail("unsupported mesh primitive")
	var attributes: Dictionary = _dictionary(primitive.get("attributes"))
	var positions: PackedByteArray = _accessor(_integer(attributes, "POSITION"), "VEC3", 5126, 12)
	var normals: PackedByteArray = _accessor(_integer(attributes, "NORMAL"), "VEC3", 5126, 12)
	var uvs: PackedByteArray = _accessor(_integer(attributes, "TEXCOORD_0"), "VEC2", 5126, 8)
	var index_bytes: PackedByteArray = _accessor(_integer(primitive, "indices"), "SCALAR", 5125, 4)
	if positions.is_empty() or normals.size() != positions.size() or uvs.size() * 3 != positions.size() * 2 \
			or index_bytes.is_empty() or index_bytes.size() % 12 != 0:
		return _fail("invalid vertex or index arrays")
	var vertices: PackedVector3Array = positions.to_vector3_array()
	var normal_vectors: PackedVector3Array = normals.to_vector3_array()
	var uv_vectors: PackedVector2Array = uvs.to_vector2_array()
	for index: int in vertices.size():
		if not vertices[index].is_finite() or not normal_vectors[index].is_finite() or not uv_vectors[index].is_finite():
			return _fail("non-finite vertex attribute")
	var indices: PackedInt32Array = index_bytes.to_int32_array()
	for index: int in indices:
		if index < 0 or index >= vertices.size():
			return _fail("index outside vertex array")
	# glTF front faces are CCW; Godot front faces are CW. The exporter did the inverse.
	for base: int in range(0, indices.size(), 3):
		var second: int = indices[base + 1]
		indices[base + 1] = indices[base + 2]
		indices[base + 2] = second
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normal_vectors
	arrays[Mesh.ARRAY_TEX_UV] = uv_vectors
	arrays[Mesh.ARRAY_INDEX] = indices
	return {"arrays": arrays, "name": String(mesh.get("name", ""))}


func _accessor(index: int, shape: String, component: int, element_bytes: int) -> PackedByteArray:
	var accessors: Array = _document["accessors"]
	if index < 0 or index >= accessors.size():
		_fail("invalid accessor index")
		return PackedByteArray()
	var accessor: Dictionary = accessors[index]
	var count: int = _integer(accessor, "count")
	var offset: int = _integer(accessor, "byteOffset", 0)
	if accessor.get("type", "") != shape or _integer(accessor, "componentType") != component \
			or accessor.has("sparse") or accessor.get("normalized", false) != false \
			or count <= 0 or count > MAX_ELEMENTS or offset < 0 or offset % 4 != 0:
		_fail("unsupported or invalid accessor")
		return PackedByteArray()
	var view_index: int = _integer(accessor, "bufferView")
	var views: Array = _document["bufferViews"]
	if view_index < 0 or view_index >= views.size():
		_fail("invalid accessor buffer view")
		return PackedByteArray()
	var stride: int = _integer(views[view_index], "byteStride", element_bytes)
	var data: PackedByteArray = _view(view_index)
	if stride != element_bytes or offset > data.size() or count * element_bytes > data.size() - offset:
		_fail("accessor outside buffer view or unsupported interleaving")
		return PackedByteArray()
	return data.slice(offset, offset + count * element_bytes)


func _view(index: int) -> PackedByteArray:
	var views: Array = _document["bufferViews"]
	if index < 0 or index >= views.size():
		_fail("invalid buffer view index")
		return PackedByteArray()
	var view: Dictionary = views[index]
	var offset: int = _integer(view, "byteOffset", 0)
	var length: int = _integer(view, "byteLength")
	if _integer(view, "buffer") != 0 or offset < 0 or offset % 4 != 0 or length <= 0 \
			or offset > _binary.size() or length > _binary.size() - offset:
		_fail("buffer view outside binary chunk")
		return PackedByteArray()
	return _binary.slice(offset, offset + length)


func _read_image(index: int) -> Image:
	var images: Array = _document["images"]
	if index < 0 or index >= images.size():
		return null
	var entry: Dictionary = images[index]
	# image/webp: the release's packages carry their pictures re-encoded (client/deploy/windows/packer/content_converter.gd,
	# EXT_texture_webp); the bytes decide the decoder (GameDataImage), as for every other picture of the game data.
	if entry.has("uri") or not entry.get("mimeType", "") in ["image/png", "image/jpeg", "image/webp"]:
		return null
	var bytes: PackedByteArray = _view(_integer(entry, "bufferView"))
	if bytes.is_empty():
		return null
	var image: Image = GAME_DATA_IMAGE.decode(bytes)
	if image == null or image.generate_mipmaps() != OK:
		return null
	return image


func _identity_node(node: Dictionary) -> bool:
	if node.has("children") or node.has("skin") or node.has("weights"):
		return false
	if node.has("matrix"):
		return _numbers(node["matrix"], 16) and node["matrix"] == [1.0, 0.0, 0.0, 0.0,
			0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]
	return node.get("translation", [0.0, 0.0, 0.0]) == [0.0, 0.0, 0.0] \
		and node.get("rotation", [0.0, 0.0, 0.0, 1.0]) == [0.0, 0.0, 0.0, 1.0] \
		and node.get("scale", [1.0, 1.0, 1.0]) == [1.0, 1.0, 1.0]


func _marker_position(node: Dictionary) -> Variant:
	if node.has("matrix"):
		if not _numbers(node["matrix"], 16):
			return null
		var matrix: Array = node["matrix"]
		return Vector3(matrix[12], matrix[13], matrix[14])
	var translation: Variant = node.get("translation", [0.0, 0.0, 0.0])
	if not _numbers(translation, 3):
		return null
	return _vector(translation)


static func _dictionary(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


static func _array(value: Variant) -> Array:
	return value if value is Array else []


static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


static func _numbers(value: Variant, count: int) -> bool:
	if not value is Array or value.size() != count:
		return false
	for number: Variant in value:
		if not _number(number):
			return false
	return true


static func _valid_integer(value: Variant) -> bool:
	return _number(value) and float(value) >= 0.0 and float(value) <= 2147483647.0 and float(value) == floorf(float(value))


static func _integer(entry: Dictionary, key: String, fallback: int = -1) -> int:
	var value: Variant = entry.get(key, fallback)
	return int(value) if _valid_integer(value) else -1


static func _vector(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2])
