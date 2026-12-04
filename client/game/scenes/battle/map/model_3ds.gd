class_name Model3DS
extends RefCounted
## Minimal Autodesk 3DS reader for Alternativa prop meshes.
##
## Reads the parts Tanki props use: triangle meshes (vertices, UVs, faces, smoothing groups, per-face
## materials), materials (name, diffuse colour, texture and opacity map file names) and the keyframer
## (chunk 0xB000) — the node pivots and parent links that place a file's objects relative to each
## other. Lights and cameras are skipped. 3DS is a little-endian chunk tree: every chunk is
## uint16 id + uint32 length (length includes the 6-byte header) followed by data and sub-chunks.
## Coordinates stay in 3DS/Tanki space; PropLibrary converts them.

const CHUNK_MAIN: int = 0x4D4D
const CHUNK_EDITOR: int = 0x3D3D
const CHUNK_OBJECT: int = 0x4000
const CHUNK_TRIANGLE_MESH: int = 0x4100
const CHUNK_VERTICES: int = 0x4110
const CHUNK_FACES: int = 0x4120
const CHUNK_FACE_MATERIAL: int = 0x4130
const CHUNK_UVS: int = 0x4140
const CHUNK_SMOOTHING: int = 0x4150
const CHUNK_OBJECT_MATRIX: int = 0x4160
const CHUNK_MATERIAL: int = 0xAFFF
const CHUNK_MATERIAL_NAME: int = 0xA000
const CHUNK_DIFFUSE: int = 0xA020
const CHUNK_TEXTURE_MAP: int = 0xA200
const CHUNK_OPACITY_MAP: int = 0xA210
const CHUNK_MAP_FILE: int = 0xA300
const CHUNK_COLOR_FLOAT: int = 0x0010
const CHUNK_COLOR_BYTE: int = 0x0011
const CHUNK_LINEAR_COLOR_BYTE: int = 0x0012
const CHUNK_LINEAR_COLOR_FLOAT: int = 0x0013
const CHUNK_KEYFRAMER: int = 0xB000
## Node chunks: 0xB001 ambient, 0xB002 mesh, 0xB003 camera … 0xB007 spot target.
const CHUNK_KF_NODE_FIRST: int = 0xB001
const CHUNK_KF_NODE_LAST: int = 0xB007
const CHUNK_KF_MESH_NODE: int = 0xB002
const CHUNK_KF_NODE_HEADER: int = 0xB010
const CHUNK_KF_PIVOT: int = 0xB013
const CHUNK_KF_POSITION_TRACK: int = 0xB020
const CHUNK_KF_ROTATION_TRACK: int = 0xB021
const CHUNK_KF_SCALE_TRACK: int = 0xB022
const CHUNK_KF_NODE_ID: int = 0xB030

const HEADER_SIZE: int = 6
## Bytes per face record: three uint16 vertex indices + uint16 flags.
const FACE_RECORD_SIZE: int = 8
## Node header: NUL-terminated name, uint16 flags1, uint16 flags2, uint16 parent id.
const NODE_HEADER_TAIL_SIZE: int = 6
## Offset of the parent id inside the node header tail.
const NODE_PARENT_OFFSET: int = 4
## "no parent" marker of chunk 0xB010.
const NODE_NO_PARENT: int = 0xFFFF
## Track header: uint16 flags, two unused uint32, uint32 key count.
const TRACK_HEADER_SIZE: int = 14
## Offset of the key count inside the track header.
const TRACK_KEY_COUNT_OFFSET: int = 10
## Key header: uint32 frame number + uint16 spline flags; each of the low 5 flag bits adds a float.
const KEY_HEADER_SIZE: int = 6
const KEY_SPLINE_BITS: int = 5


## One named triangle mesh object.
class Part:
	## 3DS object name (decides the object's role, see PropLibrary.object_role()).
	var object_name: String = ""
	## Object frame from chunk 0x4160 (axes + origin, in the modelling scene's space). Vertices are
	## stored in scene space too, so object-local coordinates are object_transform.affine_inverse() * v.
	var object_transform: Transform3D = Transform3D.IDENTITY
	var vertices: PackedVector3Array = PackedVector3Array()
	## Same length as vertices when present; empty when the object has no mapping.
	var uvs: PackedVector2Array = PackedVector2Array()
	## Three vertex indices per face.
	var indices: PackedInt32Array = PackedInt32Array()
	## One smoothing-group bit mask per face (0 = flat); empty when the file has none.
	var smoothing: PackedInt64Array = PackedInt64Array()
	## Material name -> PackedInt32Array of face indices using it.
	var face_materials: Dictionary = {}
	## Keyframer node of the same name (exact, case-sensitive), or null when the file has none.
	var keyframe_node: KeyframeNode = null
	## Copy of keyframe_node.pivot; Vector3.ZERO without a node.
	var pivot: Vector3 = Vector3.ZERO

	func face_count() -> int:
		@warning_ignore("integer_division")
		return indices.size() / 3


## One keyframer node: where the object sits in the file's node hierarchy. Only the first key of each
## track is kept — Tanki props are static, so that key is the node's resting transform.
class KeyframeNode:
	var node_id: int = -1
	var object_name: String = ""
	## -1 when the node is a root (chunk 0xB010 parent 0xFFFF).
	var parent_id: int = -1
	## True for 0xB002 (mesh) nodes; only those bind to a Part.
	var is_mesh_node: bool = false
	## Chunk 0xB013: the object's own pivot, in object-local axes.
	var pivot: Vector3 = Vector3.ZERO
	var track_position: Vector3 = Vector3.ZERO
	var rotation_angle: float = 0.0
	var rotation_axis: Vector3 = Vector3.ZERO
	var track_scale: Vector3 = Vector3.ONE


class MaterialInfo:
	var material_name: String = ""
	var diffuse: Color = Color(0.8, 0.8, 0.8)
	var texture_file: String = ""
	var opacity_file: String = ""


var parts: Array[Part] = []
## Material name -> MaterialInfo.
var materials: Dictionary = {}
## Keyframer nodes in file order (mesh nodes and the other node kinds alike).
var keyframe_nodes: Array[KeyframeNode] = []
## Node id -> KeyframeNode, for walking parent chains.
var keyframe_by_id: Dictionary = {}


## Rough size in bytes of the parsed geometry (vertices, UVs, indices, smoothing masks): what a cached
## model costs in RAM, for PropLibrary.source_bytes() and the perf tools. An estimate, not an
## allocation count — the Dictionary and String overhead per part is not in it.
func estimated_bytes() -> int:
	var total: int = 0
	for part: Part in parts:
		total += part.vertices.size() * 12 + part.uvs.size() * 8 + part.indices.size() * 4 + part.smoothing.size() * 8
	return total


## Parses 3DS bytes. Returns null (after adding a warning) when nothing usable is found.
static func parse(data: PackedByteArray, source_name: String, report: MapLoadReport) -> Model3DS:
	if data.size() < HEADER_SIZE or data.decode_u16(0) != CHUNK_MAIN:
		report.add_warning("%s is not a 3DS file" % source_name)
		return null
	var model: Model3DS = Model3DS.new()
	model._read_chunks(data, 0, data.size(), null, source_name, report)
	if model.parts.is_empty():
		report.add_warning("%s contains no triangle mesh" % source_name)
		return null
	model._bind_keyframe_nodes()
	return model


## Binds every object to the first mesh node with the EXACT same name. The match must stay
## case-sensitive: a case-insensitive one binds the wrong node in spring2 and Fort Wall Corner Out.
func _bind_keyframe_nodes() -> void:
	if keyframe_nodes.is_empty():
		return
	var by_object_name: Dictionary = {}
	for node: KeyframeNode in keyframe_nodes:
		if node.is_mesh_node and not by_object_name.has(node.object_name):
			by_object_name[node.object_name] = node
	for part: Part in parts:
		var node: KeyframeNode = by_object_name.get(part.object_name, null)
		if node != null:
			part.keyframe_node = node
			part.pivot = node.pivot


func _read_chunks(data: PackedByteArray, start: int, end: int, part: Part, source_name: String, report: MapLoadReport) -> void:
	var cursor: int = start
	while cursor + HEADER_SIZE <= end:
		var chunk_id: int = data.decode_u16(cursor)
		var chunk_length: int = data.decode_u32(cursor + 2)
		if chunk_length < HEADER_SIZE or cursor + chunk_length > end:
			report.add_warning("%s: malformed chunk 0x%04X at byte %d; rest of the block skipped" % [source_name, chunk_id, cursor])
			return
		var body: int = cursor + HEADER_SIZE
		var chunk_end: int = cursor + chunk_length
		match chunk_id:
			CHUNK_MAIN, CHUNK_EDITOR, CHUNK_TRIANGLE_MESH:
				_read_chunks(data, body, chunk_end, part, source_name, report)
			CHUNK_OBJECT:
				var name_end: int = _string_end(data, body, chunk_end)
				var object_part: Part = Part.new()
				object_part.object_name = data.slice(body, name_end).get_string_from_ascii()
				_read_chunks(data, mini(name_end + 1, chunk_end), chunk_end, object_part, source_name, report)
				if not object_part.indices.is_empty():
					parts.append(object_part)
			CHUNK_VERTICES:
				if part != null:
					_read_vertices(data, body, chunk_end, part, source_name, report)
			CHUNK_UVS:
				if part != null:
					_read_uvs(data, body, chunk_end, part, source_name, report)
			CHUNK_FACES:
				if part != null:
					_read_faces(data, body, chunk_end, part, source_name, report)
			CHUNK_OBJECT_MATRIX:
				if part != null and body + 48 <= chunk_end:
					var m: PackedFloat32Array = data.slice(body, body + 48).to_float32_array()
					part.object_transform = Transform3D(
						Basis(Vector3(m[0], m[1], m[2]), Vector3(m[3], m[4], m[5]), Vector3(m[6], m[7], m[8])),
						Vector3(m[9], m[10], m[11]))
			CHUNK_MATERIAL:
				_read_material(data, body, chunk_end)
			CHUNK_KEYFRAMER:
				_read_keyframer(data, body, chunk_end, source_name, report)
			_:
				pass
		cursor = chunk_end


## Keyframer block: a flat list of node chunks in hierarchy order.
##
## Damage here is reported, not swallowed: the keyframer places a file's objects (PropLibrary
## ._part_transform()), so a truncated block would silently leave every node after it a pivot-less
## root and move the props it belongs to, with nothing in the MapLoadReport to show for it.
func _read_keyframer(data: PackedByteArray, start: int, end: int, source_name: String, report: MapLoadReport) -> void:
	var cursor: int = start
	var sequence: int = 0
	while cursor + HEADER_SIZE <= end:
		var chunk_id: int = data.decode_u16(cursor)
		var chunk_length: int = data.decode_u32(cursor + 2)
		if chunk_length < HEADER_SIZE or cursor + chunk_length > end:
			report.add_warning("%s: malformed keyframer chunk 0x%04X at byte %d; %d node(s) read, the rest of the keyframer skipped" % [
				source_name, chunk_id, cursor, keyframe_nodes.size()])
			return
		if chunk_id >= CHUNK_KF_NODE_FIRST and chunk_id <= CHUNK_KF_NODE_LAST:
			var node: KeyframeNode = _read_keyframe_node(data, cursor + HEADER_SIZE, cursor + chunk_length, source_name, report)
			node.is_mesh_node = chunk_id == CHUNK_KF_MESH_NODE
			# Files without a 0xB030 chunk number their nodes by position in this list.
			if node.node_id < 0:
				node.node_id = sequence
			keyframe_nodes.append(node)
			if not keyframe_by_id.has(node.node_id):
				keyframe_by_id[node.node_id] = node
			sequence += 1
		cursor += chunk_length


func _read_keyframe_node(data: PackedByteArray, start: int, end: int, source_name: String, report: MapLoadReport) -> KeyframeNode:
	var node: KeyframeNode = KeyframeNode.new()
	var cursor: int = start
	while cursor + HEADER_SIZE <= end:
		var chunk_id: int = data.decode_u16(cursor)
		var chunk_length: int = data.decode_u32(cursor + 2)
		if chunk_length < HEADER_SIZE or cursor + chunk_length > end:
			report.add_warning("%s: malformed chunk in keyframer node '%s'; the rest of the node skipped" % [source_name, node.object_name])
			break
		var body: int = cursor + HEADER_SIZE
		var chunk_end: int = cursor + chunk_length
		match chunk_id:
			CHUNK_KF_NODE_ID:
				if body + 2 <= chunk_end:
					node.node_id = data.decode_u16(body)
			CHUNK_KF_NODE_HEADER:
				var name_end: int = _string_end(data, body, chunk_end)
				node.object_name = data.slice(body, name_end).get_string_from_ascii()
				var tail: int = name_end + 1
				if tail + NODE_HEADER_TAIL_SIZE <= chunk_end:
					var parent: int = data.decode_u16(tail + NODE_PARENT_OFFSET)
					node.parent_id = -1 if parent == NODE_NO_PARENT else parent
				else:
					report.add_warning("%s: keyframer node '%s' has a truncated header; treated as a root" % [source_name, node.object_name])
			CHUNK_KF_PIVOT:
				if body + 12 <= chunk_end:
					node.pivot = Vector3(data.decode_float(body), data.decode_float(body + 4), data.decode_float(body + 8))
			CHUNK_KF_POSITION_TRACK, CHUNK_KF_ROTATION_TRACK, CHUNK_KF_SCALE_TRACK:
				_read_first_key(data, body, chunk_end, chunk_id, node, source_name, report)
			_:
				pass
		cursor = chunk_end
	return node


## First key of a position / rotation / scale track. Layout: the track header, then per key a uint32
## frame number, uint16 spline flags and one float per set bit of the low five flag bits (tension,
## continuity, bias, ease to, ease from), then the key's own values (3 floats, rotation 4: angle
## then axis). Tanki props are static, so the first key is the node's resting transform.
func _read_first_key(data: PackedByteArray, body: int, end: int, chunk_id: int, node: KeyframeNode, source_name: String, report: MapLoadReport) -> void:
	if body + TRACK_HEADER_SIZE + KEY_HEADER_SIZE > end:
		report.add_warning("%s: truncated keyframer track 0x%04X of node '%s'; its value was not read" % [source_name, chunk_id, node.object_name])
		return
	if data.decode_u32(body + TRACK_KEY_COUNT_OFFSET) < 1:
		return
	var spline_flags: int = data.decode_u16(body + TRACK_HEADER_SIZE + 4)
	var value: int = body + TRACK_HEADER_SIZE + KEY_HEADER_SIZE
	for bit: int in KEY_SPLINE_BITS:
		if spline_flags & (1 << bit):
			value += 4
	var float_count: int = 4 if chunk_id == CHUNK_KF_ROTATION_TRACK else 3
	if value + float_count * 4 > end:
		report.add_warning("%s: truncated keyframer track 0x%04X of node '%s'; its value was not read" % [source_name, chunk_id, node.object_name])
		return
	match chunk_id:
		CHUNK_KF_POSITION_TRACK:
			node.track_position = Vector3(data.decode_float(value), data.decode_float(value + 4), data.decode_float(value + 8))
		CHUNK_KF_ROTATION_TRACK:
			node.rotation_angle = data.decode_float(value)
			node.rotation_axis = Vector3(data.decode_float(value + 4), data.decode_float(value + 8), data.decode_float(value + 12))
		_:
			node.track_scale = Vector3(data.decode_float(value), data.decode_float(value + 4), data.decode_float(value + 8))


func _read_vertices(data: PackedByteArray, body: int, end: int, part: Part, source_name: String, report: MapLoadReport) -> void:
	if body + 2 > end:
		return
	var count: int = data.decode_u16(body)
	var start: int = body + 2
	if start + count * 12 > end:
		report.add_warning("%s: vertex list of '%s' is truncated" % [source_name, part.object_name])
		return
	var floats: PackedFloat32Array = data.slice(start, start + count * 12).to_float32_array()
	var vertices: PackedVector3Array = PackedVector3Array()
	vertices.resize(count)
	for index: int in count:
		var base: int = index * 3
		vertices[index] = Vector3(floats[base], floats[base + 1], floats[base + 2])
	part.vertices = vertices


func _read_uvs(data: PackedByteArray, body: int, end: int, part: Part, source_name: String, report: MapLoadReport) -> void:
	if body + 2 > end:
		return
	var count: int = data.decode_u16(body)
	var start: int = body + 2
	if start + count * 8 > end:
		report.add_warning("%s: UV list of '%s' is truncated" % [source_name, part.object_name])
		return
	var floats: PackedFloat32Array = data.slice(start, start + count * 8).to_float32_array()
	var uvs: PackedVector2Array = PackedVector2Array()
	uvs.resize(count)
	for index: int in count:
		uvs[index] = Vector2(floats[index * 2], floats[index * 2 + 1])
	part.uvs = uvs


func _read_faces(data: PackedByteArray, body: int, end: int, part: Part, source_name: String, report: MapLoadReport) -> void:
	if body + 2 > end:
		return
	var count: int = data.decode_u16(body)
	var start: int = body + 2
	var records_end: int = start + count * FACE_RECORD_SIZE
	if records_end > end:
		report.add_warning("%s: face list of '%s' is truncated" % [source_name, part.object_name])
		return
	var indices: PackedInt32Array = PackedInt32Array()
	indices.resize(count * 3)
	for face: int in count:
		var record: int = start + face * FACE_RECORD_SIZE
		indices[face * 3] = data.decode_u16(record)
		indices[face * 3 + 1] = data.decode_u16(record + 2)
		indices[face * 3 + 2] = data.decode_u16(record + 4)
	part.indices = indices

	# Face sub-chunks follow the records.
	var cursor: int = records_end
	while cursor + HEADER_SIZE <= end:
		var chunk_id: int = data.decode_u16(cursor)
		var chunk_length: int = data.decode_u32(cursor + 2)
		if chunk_length < HEADER_SIZE or cursor + chunk_length > end:
			report.add_warning("%s: malformed face sub-chunk in '%s'" % [source_name, part.object_name])
			return
		var sub_body: int = cursor + HEADER_SIZE
		var sub_end: int = cursor + chunk_length
		if chunk_id == CHUNK_FACE_MATERIAL:
			var name_end: int = _string_end(data, sub_body, sub_end)
			var material_name: String = data.slice(sub_body, name_end).get_string_from_ascii()
			var list_start: int = name_end + 1
			if list_start + 2 <= sub_end:
				var face_total: int = data.decode_u16(list_start)
				var faces: PackedInt32Array = PackedInt32Array()
				var available: int = mini(face_total, (sub_end - list_start - 2) >> 1)
				faces.resize(available)
				for item: int in available:
					faces[item] = data.decode_u16(list_start + 2 + item * 2)
				if part.face_materials.has(material_name):
					var existing: PackedInt32Array = part.face_materials[material_name]
					existing.append_array(faces)
					part.face_materials[material_name] = existing
				else:
					part.face_materials[material_name] = faces
		elif chunk_id == CHUNK_SMOOTHING:
			var mask_count: int = mini(count, (sub_end - sub_body) >> 2)
			var masks: PackedInt64Array = PackedInt64Array()
			masks.resize(mask_count)
			for item: int in mask_count:
				masks[item] = data.decode_u32(sub_body + item * 4)
			part.smoothing = masks
		cursor = sub_end


func _read_material(data: PackedByteArray, body: int, end: int) -> void:
	var info: MaterialInfo = MaterialInfo.new()
	var cursor: int = body
	while cursor + HEADER_SIZE <= end:
		var chunk_id: int = data.decode_u16(cursor)
		var chunk_length: int = data.decode_u32(cursor + 2)
		if chunk_length < HEADER_SIZE or cursor + chunk_length > end:
			break
		var sub_body: int = cursor + HEADER_SIZE
		var sub_end: int = cursor + chunk_length
		match chunk_id:
			CHUNK_MATERIAL_NAME:
				info.material_name = data.slice(sub_body, _string_end(data, sub_body, sub_end)).get_string_from_ascii()
			CHUNK_DIFFUSE:
				info.diffuse = _read_color(data, sub_body, sub_end, info.diffuse)
			CHUNK_TEXTURE_MAP:
				info.texture_file = _read_map_file(data, sub_body, sub_end)
			CHUNK_OPACITY_MAP:
				info.opacity_file = _read_map_file(data, sub_body, sub_end)
			_:
				pass
		cursor = sub_end
	materials[info.material_name] = info


func _read_map_file(data: PackedByteArray, body: int, end: int) -> String:
	var cursor: int = body
	while cursor + HEADER_SIZE <= end:
		var chunk_id: int = data.decode_u16(cursor)
		var chunk_length: int = data.decode_u32(cursor + 2)
		if chunk_length < HEADER_SIZE or cursor + chunk_length > end:
			break
		if chunk_id == CHUNK_MAP_FILE:
			var text_start: int = cursor + HEADER_SIZE
			return data.slice(text_start, _string_end(data, text_start, cursor + chunk_length)).get_string_from_ascii()
		cursor += chunk_length
	return ""


func _read_color(data: PackedByteArray, body: int, end: int, fallback: Color) -> Color:
	var cursor: int = body
	while cursor + HEADER_SIZE <= end:
		var chunk_id: int = data.decode_u16(cursor)
		var chunk_length: int = data.decode_u32(cursor + 2)
		if chunk_length < HEADER_SIZE or cursor + chunk_length > end:
			break
		var value: int = cursor + HEADER_SIZE
		if (chunk_id == CHUNK_COLOR_BYTE or chunk_id == CHUNK_LINEAR_COLOR_BYTE) and value + 3 <= end:
			return Color8(data[value], data[value + 1], data[value + 2])
		if (chunk_id == CHUNK_COLOR_FLOAT or chunk_id == CHUNK_LINEAR_COLOR_FLOAT) and value + 12 <= end:
			return Color(data.decode_float(value), data.decode_float(value + 4), data.decode_float(value + 8))
		cursor += chunk_length
	return fallback


## Index of the NUL terminator of the string starting at `start` (or `end` when there is none).
static func _string_end(data: PackedByteArray, start: int, end: int) -> int:
	var terminator: int = data.find(0, start)
	if terminator < 0 or terminator > end:
		return end
	return terminator
