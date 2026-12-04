class_name ModelA3D
extends RefCounted
## Reader and writer of Alternativa A3D version 3, the form Tanki's own tank models ship in
## (docs/TANK_MODELS.md §6). Pure data: no nodes, no RenderingServer, safe on a WorkerThreadPool thread.
##
## The loader this mirrors is ParserA3D of the owner's TLVK Reload client (libs/Game.swf, decompiled;
## the reference TankiVerse sources have no A3D reader), and every rule below was checked against the
## 59 version-3 files of tlvk-reload-resources-main/models_a3d:
## - header: "A3D\0", u16 version (3), u16 0, then the root block id 1 and its length, which is the
##   file size - 16 (ParserA3D.parse :120-171, readRootBlock3ByChunks :301-353);
## - then blocks of u32 id + u32 length + content, dispatched by id in any order: 2 meshes, 3 nodes,
##   4 materials, 5 mesh objects; 6 animation, 7 skin, 8 pose and 9 are skipped here (the skinned
##   files); the content must end exactly at the declared length ("A3D block overflow");
## - a string is u32 length + bytes + zero padding to a multiple of 4 (readStringInt :1270-1282);
## - a mesh (readMeshesBlock3 :547-616): name, f32[3] min, f32[3] max, f32 radius (the largest
##   |position|), u32 vertex count, u32 buffer count, per buffer a u32 type and vertex count x its
##   components of f32 (1 position 3, 2 uv 2, 3 normal 3, 4 uv2 2, 5 colour 4, 6 normal2 3), then u32
##   submesh count and per submesh u32 index count + u16 indices + a u16 pad when the count is odd
##   (readSubmesh3 :1083-1099);
## - a node (readNodesBlock3Content :392-443): name, f32[3] translation, f32[4] rotation x, y, z, w,
##   f32[3] scale; after all nodes one i32 parent per node, -1 for a root. Its transform is
##   translation x rotation x scale (matrixFromTransform :80-97);
## - a mesh object (readMeshObjectsBlock3Content :445-500): u32 mesh, u32 node, u32 n, i32 material
##   ids[n], one per submesh; a missing id takes ids[0], -1 or none is no material
##   (applySubmeshMaterials :508-545).
## Everything is little-endian, in Tanki space (right-handed, Z up, centimetres), triangles
## counter-clockwise seen from the front. UVs are stored ready to sample (ParserA3D does not flip V).

const SIGNATURE: PackedByteArray = [0x41, 0x33, 0x44, 0x00]
## The version tank models use (all 59 hull_*/turret_* files); version 2 is the older prop form.
const VERSION: int = 3
## "A3D\0" + u16 version + u16 + u32 root id + u32 root length.
const HEADER_SIZE: int = 16
## u32 id + u32 length.
const BLOCK_HEADER_SIZE: int = 8
const BLOCK_ROOT: int = 1
const BLOCK_MESHES: int = 2
const BLOCK_NODES: int = 3
const BLOCK_MATERIALS: int = 4
const BLOCK_OBJECTS: int = 5
## The order every static tank file of Tanki's own pipeline writes its blocks in (53 of 53).
const WRITE_BLOCK_ORDER: PackedInt32Array = [BLOCK_MATERIALS, BLOCK_MESHES, BLOCK_NODES, BLOCK_OBJECTS]
const BUFFER_POSITION: int = 1
const BUFFER_UV1: int = 2
const BUFFER_NORMAL: int = 3
const BUFFER_UV2: int = 4
const BUFFER_COLOR: int = 5
const BUFFER_NORMAL2: int = 6
## Floats per vertex of each buffer type (AttributeType; io_scene_a3d A3DObjects.py agrees).
const BUFFER_COMPONENTS: Dictionary = {
	BUFFER_POSITION: 3, BUFFER_UV1: 2, BUFFER_NORMAL: 3, BUFFER_UV2: 2, BUFFER_COLOR: 4, BUFFER_NORMAL2: 3,
}
## The buffers of every tank mesh Tanki ships, in this order.
const TANK_BUFFER_ORDER: PackedInt32Array = [BUFFER_POSITION, BUFFER_NORMAL, BUFFER_UV1, BUFFER_NORMAL2]
const NO_PARENT: int = -1
const NO_MATERIAL: int = -1
## Indices are u16.
const MAX_VERTICES: int = 65535


class MaterialEntry extends RefCounted:
	var material_name: String = ""
	## Stored as three floats and read back past by ParserA3D.
	var color: Color = Color(0.0, 0.0, 0.0)
	## The texture file name the modelling tool knew; the tank loader never opens it.
	var diffuse_map: String = ""


class MeshEntry extends RefCounted:
	var mesh_name: String = ""
	var bounds_min: Vector3 = Vector3.ZERO
	var bounds_max: Vector3 = Vector3.ZERO
	## Largest |position| about the mesh origin.
	var bounding_radius: float = 0.0
	var positions: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	## Buffer 6: per position, the normalised sum of the unit normals of the triangles sharing it.
	var normals2: PackedVector3Array = PackedVector3Array()
	## Buffers of the other types (uv2, colour) as read, type -> PackedFloat32Array.
	var extra_buffers: Dictionary = {}
	## Buffer types in file order.
	var buffer_order: PackedInt32Array = PackedInt32Array()
	## One index list per submesh, three per triangle.
	var submeshes: Array[PackedInt32Array] = []

	func vertex_count() -> int:
		return positions.size()


class NodeEntry extends RefCounted:
	var node_name: String = ""
	var translation: Vector3 = Vector3.ZERO
	var rotation: Quaternion = Quaternion.IDENTITY
	## Named node_scale because CONVENTIONS.md §2 keeps engine member names off our own fields.
	var node_scale: Vector3 = Vector3.ONE
	var parent: int = NO_PARENT

	## translation x rotation x scale, in the parent's space.
	func local_transform() -> Transform3D:
		return Transform3D(Basis(rotation).scaled_local(node_scale), translation)


class ObjectEntry extends RefCounted:
	var mesh_index: int = 0
	var node_index: int = 0
	## One per submesh of the mesh; empty = no material.
	var material_ids: PackedInt32Array = PackedInt32Array()


## Bounds-checked little-endian reads over one block; [member failed] once a read would pass [member end].
class ByteCursor extends RefCounted:
	var data: PackedByteArray = PackedByteArray()
	var at: int = 0
	var end: int = 0
	var failed: bool = false

	func _init(bytes: PackedByteArray, start: int, stop: int) -> void:
		data = bytes
		at = start
		end = stop

	func has(byte_count: int) -> bool:
		if failed or byte_count < 0 or at + byte_count > end:
			failed = true
			return false
		return true

	func read_u32() -> int:
		if not has(4):
			return 0
		at += 4
		return data.decode_u32(at - 4)

	func read_s32() -> int:
		if not has(4):
			return 0
		at += 4
		return data.decode_s32(at - 4)

	func read_u16() -> int:
		if not has(2):
			return 0
		at += 2
		return data.decode_u16(at - 2)

	func read_f32() -> float:
		if not has(4):
			return 0.0
		at += 4
		return data.decode_float(at - 4)

	func read_vector3() -> Vector3:
		return Vector3(read_f32(), read_f32(), read_f32())

	func read_floats(count: int) -> PackedFloat32Array:
		if not has(count * 4):
			return PackedFloat32Array()
		at += count * 4
		return data.slice(at - count * 4, at).to_float32_array()

	## u32 length, the bytes, zero padding to a multiple of 4.
	func read_string() -> String:
		var length: int = read_u32()
		if not has(length):
			return ""
		var text: String = data.slice(at, at + length).get_string_from_ascii()
		at += length
		var padding: int = (4 - length % 4) % 4
		if has(padding):
			at += padding
		return text


var version: int = VERSION
## The root block's declared length (the file size - 16 in every real file).
var root_length: int = 0
var materials: Array[MaterialEntry] = []
var meshes: Array[MeshEntry] = []
var nodes: Array[NodeEntry] = []
var objects: Array[ObjectEntry] = []
## Block ids in file order, the skipped ones included.
var block_order: PackedInt32Array = PackedInt32Array()
## Ids of the blocks this reader skips (6 animation, 7 skin, 8 pose, 9), in file order.
var skipped_block_ids: PackedInt32Array = PackedInt32Array()


## Parses A3D version 3 bytes. Null (after a warning) when the bytes are no A3D v3 file; every other
## problem is a warning on [param report] and whatever was read before it is kept.
static func parse(data: PackedByteArray, source_name: String, report: MapLoadReport) -> ModelA3D:
	if data.size() < HEADER_SIZE or data.slice(0, SIGNATURE.size()) != SIGNATURE:
		report.add_warning("%s is not an A3D file" % source_name)
		return null
	var file_version: int = data.decode_u16(4)
	if file_version != VERSION:
		report.add_warning("%s is A3D version %d; only version %d is read" % [source_name, file_version, VERSION])
		return null
	if data.decode_u32(8) != BLOCK_ROOT:
		report.add_warning("%s has no root block" % source_name)
		return null
	var model: ModelA3D = ModelA3D.new()
	model.version = file_version
	model.root_length = data.decode_u32(12)
	if model.root_length != data.size() - HEADER_SIZE:
		report.add_warning("%s: the root block declares %d bytes, the file holds %d after the header" % [
			source_name, model.root_length, data.size() - HEADER_SIZE])
	var cursor: int = HEADER_SIZE
	while cursor + BLOCK_HEADER_SIZE <= data.size():
		var block_id: int = data.decode_u32(cursor)
		var declared: int = data.decode_u32(cursor + 4)
		var start: int = cursor + BLOCK_HEADER_SIZE
		var stop: int = start + declared
		model.block_order.append(block_id)
		if stop > data.size():
			report.add_warning("%s: block %d at byte %d runs past the end of the file" % [source_name, block_id, cursor])
			return model
		var reader: ByteCursor = ByteCursor.new(data, start, stop)
		match block_id:
			BLOCK_MESHES:
				model._read_meshes(reader)
			BLOCK_NODES:
				model._read_nodes(reader)
			BLOCK_MATERIALS:
				model._read_materials(reader)
			BLOCK_OBJECTS:
				model._read_objects(reader)
			_:
				model.skipped_block_ids.append(block_id)
				reader.at = stop
		if reader.failed:
			report.add_warning("%s: block %d at byte %d overflows its declared %d bytes" % [source_name, block_id, cursor, declared])
			return model
		if reader.at != stop:
			report.add_warning("%s: block %d at byte %d declares %d bytes, %d were read" % [
				source_name, block_id, cursor, declared, reader.at - start])
		cursor = stop
	if cursor != data.size():
		report.add_warning("%s: %d stray byte(s) after the last block" % [source_name, data.size() - cursor])
	model._validate(source_name, report)
	return model


## The file's bytes: blocks 4, 2, 3, 5 in Tanki's static order, every length patched in after its
## content. Writes only what [method parse] keeps, so the skipped blocks 6-9 are not written.
func to_bytes() -> PackedByteArray:
	var out: StreamPeerBuffer = StreamPeerBuffer.new()
	out.big_endian = false
	out.put_data(SIGNATURE)
	out.put_u16(version)
	out.put_u16(0)
	out.put_u32(BLOCK_ROOT)
	out.put_u32(0)
	for block_id: int in WRITE_BLOCK_ORDER:
		out.put_u32(block_id)
		var length_at: int = out.get_position()
		out.put_u32(0)
		match block_id:
			BLOCK_MATERIALS:
				_write_materials(out)
			BLOCK_MESHES:
				_write_meshes(out)
			BLOCK_NODES:
				_write_nodes(out)
			BLOCK_OBJECTS:
				_write_objects(out)
		_patch_u32(out, length_at, out.get_position() - length_at - 4)
	_patch_u32(out, 12, out.get_size() - HEADER_SIZE)
	return out.data_array


## The first mesh object placed at [param node_index], or null for a node-only marker.
func object_of_node(node_index: int) -> ObjectEntry:
	for entry: ObjectEntry in objects:
		if entry.node_index == node_index:
			return entry
	return null


## The material name submesh [param submesh] of [param entry] wears: ids[submesh], ids[0] when the list
## is shorter, "" for none (applySubmeshMaterials :508-545).
func submesh_material_name(entry: ObjectEntry, submesh: int) -> String:
	if entry.material_ids.is_empty():
		return ""
	var material_id: int = entry.material_ids[submesh] if submesh < entry.material_ids.size() else entry.material_ids[0]
	if material_id < 0 or material_id >= materials.size():
		return ""
	return materials[material_id].material_name


## The transform of node [param node_index] in the space of its ancestor [param ancestor_index]: its node
## transforms composed up to that ancestor (to the file root when it is not one) — the converter parents the
## markers and the Boxes to the body node (docs/TANK_MODELS.md §6).
func node_transform(node_index: int, ancestor_index: int) -> Transform3D:
	var world: Transform3D = Transform3D.IDENTITY
	var current: int = node_index
	var steps: int = 0
	while current >= 0 and current < nodes.size() and current != ancestor_index and steps < nodes.size():
		world = nodes[current].local_transform() * world
		current = nodes[current].parent
		steps += 1
	return world


## Where [param node_index]'s origin sits in [param ancestor_index]'s space ([method node_transform]'s origin). A
## direct child gives back its translation bit for bit.
func node_offset(node_index: int, ancestor_index: int) -> Vector3:
	return node_transform(node_index, ancestor_index).origin


## Fills [param mesh]'s min, max and radius from its positions, the way Tanki's files carry them.
static func compute_bounds(mesh: MeshEntry) -> void:
	if mesh.positions.is_empty():
		mesh.bounds_min = Vector3.ZERO
		mesh.bounds_max = Vector3.ZERO
		mesh.bounding_radius = 0.0
		return
	var low: Vector3 = mesh.positions[0]
	var high: Vector3 = low
	var radius: float = 0.0
	for point: Vector3 in mesh.positions:
		low = low.min(point)
		high = high.max(point)
		radius = maxf(radius, point.length())
	mesh.bounds_min = low
	mesh.bounds_max = high
	mesh.bounding_radius = radius


# --- Reading ---------------------------------------------------------------------------------------


func _read_materials(reader: ByteCursor) -> void:
	var count: int = reader.read_u32()
	for _index: int in count:
		if reader.failed:
			return
		var entry: MaterialEntry = MaterialEntry.new()
		entry.material_name = reader.read_string()
		entry.color = Color(reader.read_f32(), reader.read_f32(), reader.read_f32())
		entry.diffuse_map = reader.read_string()
		materials.append(entry)


func _read_meshes(reader: ByteCursor) -> void:
	var count: int = reader.read_u32()
	for _index: int in count:
		if reader.failed:
			return
		var mesh: MeshEntry = MeshEntry.new()
		mesh.mesh_name = reader.read_string()
		mesh.bounds_min = reader.read_vector3()
		mesh.bounds_max = reader.read_vector3()
		mesh.bounding_radius = reader.read_f32()
		var vertex_count: int = reader.read_u32()
		var buffer_count: int = reader.read_u32()
		for _buffer: int in buffer_count:
			var buffer_type: int = reader.read_u32()
			if not BUFFER_COMPONENTS.has(buffer_type):
				# The size of an unknown buffer is unknown too: nothing after it can be found.
				reader.failed = true
				return
			var floats: PackedFloat32Array = reader.read_floats(vertex_count * int(BUFFER_COMPONENTS[buffer_type]))
			if reader.failed:
				return
			mesh.buffer_order.append(buffer_type)
			match buffer_type:
				BUFFER_POSITION:
					mesh.positions = _vectors3(floats)
				BUFFER_NORMAL:
					mesh.normals = _vectors3(floats)
				BUFFER_NORMAL2:
					mesh.normals2 = _vectors3(floats)
				BUFFER_UV1:
					mesh.uvs = _vectors2(floats)
				_:
					mesh.extra_buffers[buffer_type] = floats
		var submesh_count: int = reader.read_u32()
		for _submesh: int in submesh_count:
			var index_count: int = reader.read_u32()
			if not reader.has(index_count * 2):
				return
			var indices: PackedInt32Array = PackedInt32Array()
			indices.resize(index_count)
			for item: int in index_count:
				indices[item] = reader.data.decode_u16(reader.at + item * 2)
			reader.at += index_count * 2
			if index_count % 2 == 1:
				reader.read_u16()
			mesh.submeshes.append(indices)
		meshes.append(mesh)


func _read_nodes(reader: ByteCursor) -> void:
	var count: int = reader.read_u32()
	var entries: Array[NodeEntry] = []
	for _index: int in count:
		if reader.failed:
			return
		var entry: NodeEntry = NodeEntry.new()
		entry.node_name = reader.read_string()
		entry.translation = reader.read_vector3()
		var x: float = reader.read_f32()
		var y: float = reader.read_f32()
		var z: float = reader.read_f32()
		entry.rotation = Quaternion(x, y, z, reader.read_f32())
		entry.node_scale = reader.read_vector3()
		entries.append(entry)
	for entry: NodeEntry in entries:
		entry.parent = reader.read_s32()
	nodes.append_array(entries)


func _read_objects(reader: ByteCursor) -> void:
	var count: int = reader.read_u32()
	for _index: int in count:
		if reader.failed:
			return
		var entry: ObjectEntry = ObjectEntry.new()
		entry.mesh_index = reader.read_u32()
		entry.node_index = reader.read_u32()
		var id_count: int = reader.read_u32()
		if not reader.has(id_count * 4):
			return
		for _id: int in id_count:
			entry.material_ids.append(reader.read_s32())
		objects.append(entry)


## Cross-references the reader cannot check block by block.
func _validate(source_name: String, report: MapLoadReport) -> void:
	for mesh_index: int in meshes.size():
		var mesh: MeshEntry = meshes[mesh_index]
		var vertex_count: int = mesh.vertex_count()
		for submesh: PackedInt32Array in mesh.submeshes:
			if submesh.size() % 3 != 0:
				report.add_warning("%s: a submesh of mesh %d holds %d indices, not whole triangles" % [source_name, mesh_index, submesh.size()])
			for index: int in submesh:
				if index >= vertex_count:
					report.add_warning("%s: mesh %d indexes vertex %d of %d" % [source_name, mesh_index, index, vertex_count])
					break
	for node_index: int in nodes.size():
		var parent: int = nodes[node_index].parent
		if parent != NO_PARENT and (parent < 0 or parent >= nodes.size() or parent == node_index):
			report.add_warning("%s: node '%s' has parent %d" % [source_name, nodes[node_index].node_name, parent])
	for entry: ObjectEntry in objects:
		if entry.mesh_index >= meshes.size() or entry.node_index >= nodes.size():
			report.add_warning("%s: an object places mesh %d at node %d (%d meshes, %d nodes)" % [
				source_name, entry.mesh_index, entry.node_index, meshes.size(), nodes.size()])


static func _vectors3(floats: PackedFloat32Array) -> PackedVector3Array:
	var vectors: PackedVector3Array = PackedVector3Array()
	@warning_ignore("integer_division")
	vectors.resize(floats.size() / 3)
	for index: int in vectors.size():
		vectors[index] = Vector3(floats[index * 3], floats[index * 3 + 1], floats[index * 3 + 2])
	return vectors


static func _vectors2(floats: PackedFloat32Array) -> PackedVector2Array:
	var vectors: PackedVector2Array = PackedVector2Array()
	@warning_ignore("integer_division")
	vectors.resize(floats.size() / 2)
	for index: int in vectors.size():
		vectors[index] = Vector2(floats[index * 2], floats[index * 2 + 1])
	return vectors


# --- Writing ---------------------------------------------------------------------------------------


func _write_materials(out: StreamPeerBuffer) -> void:
	out.put_u32(materials.size())
	for entry: MaterialEntry in materials:
		_put_string(out, entry.material_name)
		out.put_float(entry.color.r)
		out.put_float(entry.color.g)
		out.put_float(entry.color.b)
		_put_string(out, entry.diffuse_map)


func _write_meshes(out: StreamPeerBuffer) -> void:
	out.put_u32(meshes.size())
	for mesh: MeshEntry in meshes:
		_put_string(out, mesh.mesh_name)
		for value: float in [mesh.bounds_min.x, mesh.bounds_min.y, mesh.bounds_min.z,
				mesh.bounds_max.x, mesh.bounds_max.y, mesh.bounds_max.z, mesh.bounding_radius]:
			out.put_float(value)
		out.put_u32(mesh.vertex_count())
		out.put_u32(mesh.buffer_order.size())
		for buffer_type: int in mesh.buffer_order:
			out.put_u32(buffer_type)
			out.put_data(_buffer_floats(mesh, buffer_type).to_byte_array())
		out.put_u32(mesh.submeshes.size())
		for submesh: PackedInt32Array in mesh.submeshes:
			out.put_u32(submesh.size())
			for index: int in submesh:
				out.put_u16(index)
			if submesh.size() % 2 == 1:
				out.put_u16(0)


func _write_nodes(out: StreamPeerBuffer) -> void:
	out.put_u32(nodes.size())
	for entry: NodeEntry in nodes:
		_put_string(out, entry.node_name)
		for value: float in [entry.translation.x, entry.translation.y, entry.translation.z,
				entry.rotation.x, entry.rotation.y, entry.rotation.z, entry.rotation.w,
				entry.node_scale.x, entry.node_scale.y, entry.node_scale.z]:
			out.put_float(value)
	for entry: NodeEntry in nodes:
		out.put_32(entry.parent)


func _write_objects(out: StreamPeerBuffer) -> void:
	out.put_u32(objects.size())
	for entry: ObjectEntry in objects:
		out.put_u32(entry.mesh_index)
		out.put_u32(entry.node_index)
		out.put_u32(entry.material_ids.size())
		for material_id: int in entry.material_ids:
			out.put_32(material_id)


## One buffer of [param mesh] as the flat float list the file stores.
static func _buffer_floats(mesh: MeshEntry, buffer_type: int) -> PackedFloat32Array:
	var floats: PackedFloat32Array = PackedFloat32Array()
	match buffer_type:
		BUFFER_POSITION, BUFFER_NORMAL, BUFFER_NORMAL2:
			var vectors: PackedVector3Array = mesh.positions
			if buffer_type == BUFFER_NORMAL:
				vectors = mesh.normals
			elif buffer_type == BUFFER_NORMAL2:
				vectors = mesh.normals2
			floats.resize(vectors.size() * 3)
			for index: int in vectors.size():
				floats[index * 3] = vectors[index].x
				floats[index * 3 + 1] = vectors[index].y
				floats[index * 3 + 2] = vectors[index].z
		BUFFER_UV1:
			floats.resize(mesh.uvs.size() * 2)
			for index: int in mesh.uvs.size():
				floats[index * 2] = mesh.uvs[index].x
				floats[index * 2 + 1] = mesh.uvs[index].y
		_:
			floats = mesh.extra_buffers.get(buffer_type, PackedFloat32Array())
	return floats


## [param text] as the bytes it was read from: get_string_from_ascii() (here and in Model3DS) maps each
## byte to the character of the same code, so each character goes back as that byte. to_ascii_buffer()
## would not do: it blanks the bytes above 0x7F, and a material of freeze's 3DS is named in cp1251.
static func _put_string(out: StreamPeerBuffer, text: String) -> void:
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(text.length())
	for index: int in text.length():
		var code: int = text.unicode_at(index)
		bytes[index] = code if code <= 0xFF else 0x3F
	out.put_u32(bytes.size())
	out.put_data(bytes)
	for _pad: int in _padding(bytes.size()):
		out.put_u8(0)


static func _patch_u32(out: StreamPeerBuffer, at: int, value: int) -> void:
	var end: int = out.get_position()
	out.seek(at)
	out.put_u32(value)
	out.seek(end)


## Zero bytes that bring [param length] up to a multiple of 4.
static func _padding(length: int) -> int:
	return (4 - length % 4) % 4
