class_name GlDecals
extends RefCounted
## The game's Decal nodes on OpenGL 3.3 Core (rendering/gl/README.md "Decals"): the shot marks (WeaponDecal), the drop
## zones' markings (BonusDropZone) and the garage's tank shadow (TankPreview). Godot 4.7.2's Compatibility renderer does not
## draw Decal nodes at all — RasterizerSceneGLES3::render_scene() never reads the decals it is handed — so on OpenGL they
## are drawn the way Vulkan's Mobile renderer draws them, by the surfaces they fall on: every GlLitMaterials shader mixes
## them into its albedo before it is lit (rendering/gl/gl_adapted_material.gdshaderinc gl_apply_decals(), a copy of
## scene_forward_mobile.glsl's decal loop), so a decal is lit and shadowed with the ground it lies on.
##
## What the shader reads, written every frame by sync() from the decals of the World3D in view:
##   arena_gl_decal_data      a float texture, DATA_TEXELS texels a decal: the world → decal-UV transform's three rows,
##                            the decal's up axis and normal fade, its modulate (linear, the alpha times the distance
##                            fade), and albedo mix, upper fade, lower fade and texture layer
##   arena_gl_decal_textures  every decal texture, one layer each, TEXTURE_SIZE a side with mipmaps
##   arena_gl_decal_count     how many decals the data holds, at most MAX_DECALS
## The decal data is computed as TextureStorage::update_decal_buffer() computes it (servers/rendering/renderer_rd/
## storage_rd/texture_storage.cpp, Godot 4.7.2): the UV box (x and z 0 … 1, y −1 … 1) of the decal's extents, the distance
## fade a smoothstep from the camera's distance to the decal's origin, the nearest decal first. Two things differ, both
## in the decals' favour: no surface is limited to the Mobile renderer's 8 decals, and the textures are resampled to one
## size for the array instead of being packed into an atlas.
##
## Only lit BaseMaterial3Ds adapted by GlLitMaterials receive decals — the map's props and the garage's room, which is
## what every decal of the game falls on (their cull masks leave the tanks, the bonuses and the weapon effects out, and
## those draw with shaders of their own here). The cull mask itself is not tested: see gl_adapted_material.gdshaderinc.

## Decals drawn at once. The game holds at most 11 shot marks (WeaponDecal.MAX_TEMPORARY_DECALS + the one fading) and a
## marking per drop zone in view.
const MAX_DECALS: int = 64
## Texels one decal takes in the data texture (see the class comment).
const DATA_TEXELS: int = 6
## The data texture's width (row 0 holds the decals) and its rows; gl_decals.gdshaderinc carries the same numbers.
const DATA_WIDTH: int = MAX_DECALS * DATA_TEXELS
## The cell grid (2026-10-23, CLIENT_OPTIMIZATION_REPORT.md): GRID x GRID cells over the decals' ground footprint, each
## listing the decals whose box reaches into it, so a pixel mixes only those (gl_decals.gdshaderinc). Row 1 texel 0 is
## its header, CELL_ROW.. its cell table (one texel a cell: first index, count), INDEX_ROW.. the index lists (four a
## texel, INDEX_ROWS rows); lists that do not fit fall back to the full loop for that frame.
const GRID: int = 32
const CELL_ROW: int = 2
const INDEX_ROW: int = 5
const INDEX_ROWS: int = 4
const DATA_ROWS: int = INDEX_ROW + INDEX_ROWS
## How far a decal's footprint is widened before it is cut into cells (metres): the GPU finds a pixel's cell in 32-bit
## floats, and a pixel inside a box must never land in a cell the box was not listed in.
const CELL_MARGIN_M: float = 0.05
## The side every decal texture is resampled to for the array: the largest any of the game's decal textures has.
const TEXTURE_SIZE: int = 512
## Layers the array may hold before it is rebuilt from the textures in use (the garage makes a new shadow texture for
## every tank it shows).
const MAX_LAYERS: int = 16
## The layers an array is first made with; it doubles, up to MAX_LAYERS, when they are used up (_layer_of()).
const FIRST_CAPACITY: int = 4

const GLOBAL_DATA: StringName = &"arena_gl_decal_data"
const GLOBAL_TEXTURES: StringName = &"arena_gl_decal_textures"
const GLOBAL_COUNT: StringName = &"arena_gl_decal_count"

## Every Decal in the tree, registered by GlRenderer as it enters.
var _decals: Array[Decal] = []
## Texture instance id -> its layer in the array, and the layers' images in order.
var _layers: Dictionary[int, int] = {}
var _layer_images: Array[Image] = []
var _array: Texture2DArray = null
var _blank: Image = null
## Texture instance id -> [WorkerThreadPool task id, the picture it is resampling] (_layer_of()).
var _preparing: Dictionary[int, Array] = {}
var _data_image: Image = null
var _data_texture: ImageTexture = null
var _count: int = -1
## Rows 1.. of the data texture (the grid, rebuilt only when the decals in view, their order or a box changes) as floats
## and as the bytes uploaded with row 0; the row 0 last uploaded, and the key the grid was built for.
var _grid_floats: PackedFloat32Array = PackedFloat32Array()
var _grid_bytes: PackedByteArray = PackedByteArray()
var _uploaded_row: PackedFloat32Array = PackedFloat32Array()
var _grid_key: int = 0
var _grid_dirty: bool = true
## Decal instance id -> its DecalData: everything about a decal but its alpha and distance fade, made again only when one
## of the values it was made from changes - which a placed decal never does (a crater fades through its alpha alone).
## Counted in _data_version, so a moved or resized box is cut into cells again.
var _data: Dictionary[int, DecalData] = {}
var _data_version: int = 0
## A benchmark's switch (GlRenderer.debug_set("decals", false)): no decal is handed to the shaders. Never set by the game.
var debug_disabled: bool = false


## One decal's slot of row 0 as it stands but for the alpha (the frame's alpha and distance fade go in per frame), its box's
## footprint for the grid, and what they were made from.
class DecalData:
	var xform: Transform3D
	var size: Vector3
	var texture_id: int
	var modulate: Color
	var normal_fade: float
	var albedo_mix: float
	var upper_fade: float
	var lower_fade: float
	## DATA_TEXELS texels, the tint's alpha (index ALPHA_FLOAT) left at 1.
	var floats: PackedFloat32Array
	var footprint: Rect2


## Where the frame's alpha goes in a slot of row 0: texel 4's alpha.
const ALPHA_FLOAT: int = 19


func _init() -> void:
	_grid_floats.resize(DATA_WIDTH * (DATA_ROWS - 1) * 4)
	_grid_bytes = _grid_floats.to_byte_array()
	_data_image = Image.create_empty(DATA_WIDTH, DATA_ROWS, false, Image.FORMAT_RGBAF)
	_data_texture = ImageTexture.create_from_image(_data_image)
	RenderingServer.global_shader_parameter_set(GLOBAL_DATA, _data_texture)


## Starts drawing [param decal] while it is in the tree.
func register(decal: Decal) -> void:
	if not _decals.has(decal):
		_decals.append(decal)
		decal.tree_exited.connect(_on_decal_tree_exited.bind(decal), CONNECT_ONE_SHOT)


func _on_decal_tree_exited(decal: Decal) -> void:
	_decals.erase(decal)
	_data.erase(decal.get_instance_id())


## Writes the decal globals for [param camera]'s world (no decals without a camera). Per frame it reads only what can
## change - which decals are in view, their distance and their alpha - through direct getter calls (a property read by
## name looks the property up every time), orders them with one sort of packed keys, and uploads the texture only when it
## changed; the rest of a decal's slot and its footprint come from its DecalData. (The first version of the grid wrote
## every slot every frame and cost 0.9 ms a frame on the RTX 3070 test PC, CLIENT_OPTIMIZATION_REPORT.md.)
func sync(camera: Camera3D) -> void:
	if _layer_images.size() >= MAX_LAYERS:
		# Start the array again; the textures still in use come back below, in this frame, and so does every decal's data
		# (its layer index is in it).
		_layers.clear()
		_layer_images.clear()
		_data.clear()
	# Nearest first: one key a decal in view - its distance in 1/65536 m, then its index here - sorted as integers.
	var keys: PackedInt64Array = PackedInt64Array()
	var alphas: PackedFloat32Array = PackedFloat32Array()
	# Every frame, the texture of one registered decal that has no layer yet - drawn or not, visible or not - is handed to
	# _layer_of(), which resamples it on a worker thread. The drop zones exist while the map loads, so theirs are ready
	# behind the loading overlay; until 2026-10-23 they were resampled on the main thread when first drawn, all at once in
	# the first frames after the spawn - the one 100-150 ms frame of a battle's start on OpenGL (CLIENT_OPTIMIZATION_REPORT.md).
	var ahead: Texture2D = null
	if camera != null and not debug_disabled:
		alphas.resize(_decals.size())
		var world: World3D = camera.get_world_3d()
		var eye: Vector3 = camera.get_global_position()
		var mask: int = camera.get_cull_mask()
		for index: int in _decals.size():
			var decal: Decal = _decals[index]
			if not is_instance_valid(decal):
				continue
			var texture: Texture2D = decal.get_texture(Decal.TEXTURE_ALBEDO)
			if texture == null:
				continue
			if ahead == null and not _layers.has(texture.get_instance_id()):
				ahead = texture
			if not decal.is_visible_in_tree():
				continue
			if decal.get_world_3d() != world or (mask & decal.get_layer_mask()) == 0:
				continue
			var distance: float = eye.distance_to(decal.get_global_position())
			var fade: float = 1.0
			if decal.is_distance_fade_enabled():
				var begin: float = decal.get_distance_fade_begin()
				if distance > begin:
					var length: float = decal.get_distance_fade_length()
					if distance > begin + length:
						continue
					fade = smoothstep(0.0, 1.0, 1.0 - (distance - begin) / length)
			alphas[index] = decal.get_modulate().a * fade
			keys.append((int(distance * 65536.0) << 16) | index)
		keys.sort()
	if ahead != null:
		_layer_of(ahead)
	# Row 0 from the decals' data, the nearest MAX_DECALS; a decal whose texture is still being resampled is left out until
	# it is ready (a frame or two). The grid's key: the decals drawn in their order, and every box (_data_version).
	var row: PackedFloat32Array = PackedFloat32Array()
	var footprints: Array[Rect2] = []
	var ids: PackedInt64Array = PackedInt64Array()
	for key: int in keys:
		if footprints.size() >= MAX_DECALS:
			break
		var index: int = key & 0xFFFF
		var decal: Decal = _decals[index]
		var data: DecalData = _data_of(decal)
		if data == null:
			continue
		row.append_array(data.floats)
		row[footprints.size() * DATA_TEXELS * 4 + ALPHA_FLOAT] = alphas[index]
		footprints.append(data.footprint)
		ids.append(decal.get_instance_id())
	var drawn: int = footprints.size()
	row.resize(DATA_WIDTH * 4)
	ids.append(_data_version)
	var grid_key: int = hash(ids)
	if grid_key != _grid_key:
		_grid_key = grid_key
		_build_grid(footprints)
		_grid_bytes = _grid_floats.to_byte_array()
		_grid_dirty = true
	# One upload when row 0 or the grid changed (row 0 does while the camera passes a decal's fade distance, and while a
	# crater fades).
	if _grid_dirty or row != _uploaded_row:
		_grid_dirty = false
		_uploaded_row = row
		var bytes: PackedByteArray = row.to_byte_array()
		bytes.append_array(_grid_bytes)
		_data_image.set_data(DATA_WIDTH, DATA_ROWS, false, Image.FORMAT_RGBAF, bytes)
		_data_texture.update(_data_image)
	if drawn != _count:
		_count = drawn
		RenderingServer.global_shader_parameter_set(GLOBAL_COUNT, _count)


## [param decal]'s DecalData, made again when a value it was made from has changed; null while its texture is still being
## resampled (_layer_of()).
func _data_of(decal: Decal) -> DecalData:
	var id: int = decal.get_instance_id()
	var xform: Transform3D = decal.get_global_transform()
	var size: Vector3 = decal.get_size()
	var texture: Texture2D = decal.get_texture(Decal.TEXTURE_ALBEDO)
	var modulate: Color = decal.get_modulate()
	var data: DecalData = _data.get(id)
	if data != null and data.xform == xform and data.size == size and data.texture_id == texture.get_instance_id() \
			and data.modulate.r == modulate.r and data.modulate.g == modulate.g and data.modulate.b == modulate.b \
			and data.normal_fade == decal.get_normal_fade() and data.albedo_mix == decal.get_albedo_mix() \
			and data.upper_fade == decal.get_upper_fade() and data.lower_fade == decal.get_lower_fade():
		return data
	var layer: int = _layer_of(texture)
	if layer < 0:
		return null
	data = DecalData.new()
	data.xform = xform
	data.size = size
	data.texture_id = texture.get_instance_id()
	data.modulate = modulate
	data.normal_fade = decal.get_normal_fade()
	data.albedo_mix = decal.get_albedo_mix()
	data.upper_fade = decal.get_upper_fade()
	data.lower_fade = decal.get_lower_fade()
	# Computed as TextureStorage::update_decal_buffer() computes it (see the class comment): the world -> decal-UV transform's
	# three rows, the up axis and normal fade, the tint (linear; the alpha goes in per frame), mix, fades and layer.
	var uv_xform: Transform3D = Transform3D(Basis.from_scale(Vector3(2.0, 1.0, 2.0)), Vector3(-1.0, 0.0, -1.0))
	var half: Transform3D = Transform3D(Basis.from_scale(size * 0.5), Vector3.ZERO)
	var to_uv: Transform3D = (xform * half * uv_xform).affine_inverse()
	var normal: Vector3 = xform.basis.y.normalized()
	var tint: Color = modulate.srgb_to_linear()
	data.floats = PackedFloat32Array([
		to_uv.basis.x[0], to_uv.basis.y[0], to_uv.basis.z[0], to_uv.origin[0],
		to_uv.basis.x[1], to_uv.basis.y[1], to_uv.basis.z[1], to_uv.origin[1],
		to_uv.basis.x[2], to_uv.basis.y[2], to_uv.basis.z[2], to_uv.origin[2],
		normal.x, normal.y, normal.z, data.normal_fade,
		tint.r, tint.g, tint.b, 1.0,
		data.albedo_mix, data.upper_fade, data.lower_fade, float(layer)])
	# The box (decal space -1..1 on every axis after `half`) on the ground: the x/z extent of its eight corners in the world,
	# widened by CELL_MARGIN_M.
	var corners: Transform3D = xform * half
	var low: Vector2 = Vector2(INF, INF)
	var high: Vector2 = Vector2(-INF, -INF)
	for corner: int in 8:
		var local: Vector3 = Vector3(1.0 if corner & 1 else -1.0, 1.0 if corner & 2 else -1.0, 1.0 if corner & 4 else -1.0)
		var world: Vector3 = corners * local
		low = Vector2(minf(low.x, world.x), minf(low.y, world.z))
		high = Vector2(maxf(high.x, world.x), maxf(high.y, world.z))
	data.footprint = Rect2(low - Vector2(CELL_MARGIN_M, CELL_MARGIN_M), high - low + Vector2(CELL_MARGIN_M, CELL_MARGIN_M) * 2.0)
	_data[id] = data
	_data_version += 1
	return data


## Rows 1.. of the data: the grid over [param footprints] (one per decal, in decal order), or a header that says "no
## grid" (the full loop) when there is no decal or the lists do not fit. Only the cells a box reaches are visited: the
## rest of the table stays zero (no decal), so a rebuild costs the decals' cells, not the grid's 1024.
func _build_grid(footprints: Array[Rect2]) -> void:
	# Rows 1.. from zero: a header of zeros is "no grid", a cell of zeros an empty list.
	_grid_floats.fill(0.0)
	if footprints.is_empty():
		return
	var area: Rect2 = footprints[0]
	for footprint: Rect2 in footprints:
		area = area.merge(footprint)
	var per_metre: Vector2 = Vector2(float(GRID) / maxf(area.size.x, 0.001), float(GRID) / maxf(area.size.y, 0.001))
	# Every decal's cells, then the reached cells in order with their first index and count, then the lists filled in
	# decal order - so each cell lists its decals nearest first, as the full loop mixes them.
	var cells_of: Array[PackedInt32Array] = []
	var counts: Dictionary[int, int] = {}
	var total: int = 0
	for footprint: Rect2 in footprints:
		var first: Vector2i = Vector2i(((footprint.position - area.position) * per_metre).floor())
		var last: Vector2i = Vector2i(((footprint.end - area.position) * per_metre).floor())
		first = Vector2i(clampi(first.x, 0, GRID - 1), clampi(first.y, 0, GRID - 1))
		last = Vector2i(clampi(last.x, 0, GRID - 1), clampi(last.y, 0, GRID - 1))
		var cells: PackedInt32Array = PackedInt32Array()
		for z: int in range(first.y, last.y + 1):
			for x: int in range(first.x, last.x + 1):
				var cell: int = z * GRID + x
				cells.append(cell)
				counts[cell] = counts.get(cell, 0) + 1
				total += 1
		cells_of.append(cells)
	if total > INDEX_ROWS * DATA_WIDTH * 4:
		# Header left at zero: the full loop this frame.
		return
	# The grid rows start at data row 1: a data row r is at (r - 1) * DATA_WIDTH texels here.
	_set_grid4(0, area.position.x, area.position.y, per_metre.x, per_metre.y)
	var reached: PackedInt32Array = PackedInt32Array(counts.keys())
	reached.sort()
	var cursor: Dictionary[int, int] = {}
	var next: int = 0
	for cell: int in reached:
		cursor[cell] = next
		_set_grid4(((CELL_ROW - 1) * DATA_WIDTH + cell) * 4, float(next), float(counts[cell]), 0.0, 0.0)
		next += counts[cell]
	var index_base: int = (INDEX_ROW - 1) * DATA_WIDTH * 4
	for index: int in cells_of.size():
		for cell: int in cells_of[index]:
			_grid_floats[index_base + cursor[cell]] = float(index)
			cursor[cell] += 1


func _set_grid4(at: int, a: float, b: float, c: float, d: float) -> void:
	_grid_floats[at] = a
	_grid_floats[at + 1] = b
	_grid_floats[at + 2] = c
	_grid_floats[at + 3] = d


## The array layer of [param texture], or -1 while it is being made. The first call reads the texture back (under a
## millisecond) and hands it to a WorkerThreadPool task for the resample to TEXTURE_SIZE and the mipmaps (_resample(): the
## 18 ms of a new decal texture, measured on the RTX 3070 test PC); a later call that finds the task done adds the layer.
## The array has room for more layers than it uses (FIRST_CAPACITY, doubled up to MAX_LAYERS; the room is blank layers no
## decal samples), so a new layer is one update_layer() - until 2026-10-23 every new texture was resampled on the main
## thread and made the whole array again, 20-60 ms frames when the first craters appeared (CLIENT_OPTIMIZATION_REPORT.md).
func _layer_of(texture: Texture2D) -> int:
	var id: int = texture.get_instance_id()
	if _layers.has(id):
		return _layers[id]
	if not _preparing.has(id):
		var source: Image = texture.get_image()
		var copy: Image = source.duplicate() as Image if source != null and not source.is_empty() else null
		_preparing[id] = [WorkerThreadPool.add_task(_resample.bind(copy), false, "GlDecals"), copy]
		return -1
	var job: Array = _preparing[id]
	if not WorkerThreadPool.is_task_completed(int(job[0])):
		return -1
	WorkerThreadPool.wait_for_task_completion(int(job[0]))
	_preparing.erase(id)
	# A texture with no picture to read is a blank layer, as before.
	var image: Image = job[1] if job[1] != null else _blank_layer()
	var layer: int = _layer_images.size()
	_layers[id] = layer
	_layer_images.append(image)
	if _array != null and layer < _array.get_layers():
		_array.update_layer(image, layer)
		return layer
	var images: Array[Image] = _layer_images.duplicate()
	var capacity: int = FIRST_CAPACITY if _array == null else _array.get_layers() * 2
	capacity = clampi(maxi(capacity, images.size()), 1, maxi(MAX_LAYERS, images.size()))
	while images.size() < capacity:
		images.append(_blank_layer())
	_array = Texture2DArray.new()
	_array.create_from_images(images)
	RenderingServer.global_shader_parameter_set(GLOBAL_TEXTURES, _array)
	return layer


## A decal texture's picture as the array takes it, in place: RGBA8, TEXTURE_SIZE a side (cubic), with mipmaps. Runs on a
## WorkerThreadPool thread and touches nothing but [param image], a copy of its own.
static func _resample(image: Image) -> void:
	if image == null:
		return
	if image.is_compressed():
		image.decompress()
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	image.resize(TEXTURE_SIZE, TEXTURE_SIZE, Image.INTERPOLATE_CUBIC)
	image.generate_mipmaps()


## A layer no decal samples, the size and format of the others: the room an array keeps for textures to come.
func _blank_layer() -> Image:
	if _blank == null:
		_blank = Image.create_empty(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_RGBA8)
		_blank.generate_mipmaps()
	return _blank
