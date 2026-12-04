class_name TaraArchive
extends RefCounted
## Read-only TARA archive, the container Alternativa uses for prop libraries (library.tara) — and,
## through from_directory(), a folder of loose files presented as one, which is how the owner's
## reload-resources model packs are read.
##
## Layout, big-endian:
##   int32 file_count
##   file_count × { uint16 name_length; UTF-8 name (name_length bytes); int32 size }
##   the bytes of every file, concatenated in table order
## File names are matched case-insensitively (3DS files often reference textures in upper case).

## Sanity limit that rejects random data before a huge allocation is attempted.
const MAX_FILE_COUNT: int = 65536
## The release's pack may hold an archive ZSTD-wrapped as <name>.tara.zst (its 3DS models and XML compress, its pictures
## do not): every read goes through GameDataFile, which finds either form and hands out the plain bytes.
const GameDataFile: GDScript = preload("res://scenes/battle/map/game_data_file.gd")

## Absolute path the archive was read from.
var path: String = ""

## The archive's bytes. Empty after [method release_data] until a read needs them again — the index
## ([member _entries], [member _file_names]) is kept, so a released archive answers has_file() and
## get_file_names() without touching the disk and [method get_file_bytes] reopens it lazily.
var _data: PackedByteArray = PackedByteArray()
## Lower-cased file name -> Vector2i(offset, size).
var _entries: Dictionary = {}
var _file_names: PackedStringArray = PackedStringArray()
## True for [method from_directory]: [member path] is a folder and a reopen re-reads its files in
## [member _file_names] order, which reproduces the offsets of [member _entries].
var _is_directory: bool = false
## Whether the index was ever filled: distinguishes "released" from "never loaded" in [method ensure_loaded].
var _indexed: bool = false
## A reopen that failed is reported once, not on every read.
var _reopen_failed: bool = false
## Size of the bytes the index was built from (the .tara file, or the folder's files concatenated),
## so a reopen can be checked against it.
var _source_size: int = 0


## Indexes a DIRECTORY of loose files as if it were an archive, so everything that reads a library —
## PropLibrary, Model3DS, the texture cache — works on an unpacked model folder without knowing the
## difference. Returns null (after a warning) when the directory cannot be listed or is empty.
##
## The owner's reload-resources packs ship their models this way: one folder per prop, holding
## `object.3ds`, its texture and an `images.xml`. Reading them through this instead of teaching
## PropLibrary a second source is what keeps the prop pipeline — prop space, the keyframer, smoothing
## groups, the alpha-weighted mip chain, the material cache — identical for a packed and an unpacked
## prop, which is the whole point: a bush from a folder is built by the same code as a bush from a
## .tara and cannot drift from it.
##
## Sub-directories are not walked: these folders are flat, and _key() ignores directory parts anyway,
## so two files of the same name in different sub-folders would silently collide.
static func from_directory(directory_path: String, report: MapLoadReport) -> TaraArchive:
	var names: PackedStringArray = DirAccess.get_files_at(directory_path)
	if names.is_empty():
		report.add_warning("Model folder %s is empty or cannot be listed" % directory_path)
		return null
	var archive: TaraArchive = TaraArchive.new()
	archive.path = directory_path
	var data: PackedByteArray = PackedByteArray()
	var kept: PackedStringArray = PackedStringArray()
	for file_name: String in names:
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(directory_path.path_join(file_name))
		if bytes.is_empty():
			# An unreadable file is skipped rather than fatal: a folder is still usable without, say,
			# its images.xml, and the caller's own warning for a missing texture is the clearer one.
			continue
		archive._entries[_key(file_name)] = Vector2i(data.size(), bytes.size())
		data.append_array(bytes)
		kept.append(file_name)
	if kept.is_empty():
		report.add_warning("Model folder %s has no readable files" % directory_path)
		return null
	archive._data = data
	archive._file_names = kept
	archive._is_directory = true
	archive._source_size = data.size()
	archive._indexed = true
	return archive


## Reads and indexes a TARA file. Returns null (after adding a warning) when it cannot be used.
static func open(file_path: String, report: MapLoadReport) -> TaraArchive:
	if not GameDataFile.exists(file_path):
		report.add_warning("TARA archive not found: %s" % file_path)
		return null
	var data: PackedByteArray = GameDataFile.read_bytes(file_path)
	if data.is_empty():
		report.add_warning("Cannot read TARA archive %s (%s)" % [file_path, GameDataFile.read_problem(file_path)])
		return null
	var archive: TaraArchive = TaraArchive.new()
	archive.path = file_path
	if not archive._index(data, report):
		return null
	return archive


func has_file(file_name: String) -> bool:
	return _entries.has(_key(file_name))


## Bytes of `file_name`, or an empty array when the archive has no such file (or a released archive
## whose file has gone — see [method ensure_loaded]).
func get_file_bytes(file_name: String) -> PackedByteArray:
	var key: String = _key(file_name)
	if not _entries.has(key):
		return PackedByteArray()
	if not ensure_loaded():
		return PackedByteArray()
	var entry: Vector2i = _entries[key]
	return _data.slice(entry.x, entry.x + entry.y)


func get_file_names() -> PackedStringArray:
	return _file_names


## Drops the archive's bytes and keeps the index (WP-D step 3, docs/MAP_LOADER.md "Releasing the CPU
## copies"). Once a map is built, PropLibrary holds every mesh, material and texture the map needs and
## nothing reads the archive again; a late read — a prop the map never placed, a dev tool building
## every definition — goes through [method ensure_loaded], which reads the file again, so correctness
## never depends on when this is called. [method data_bytes] answers 0 afterwards.
func release_data() -> void:
	_data = PackedByteArray()


## Bytes currently held for the archive's contents: the file's size while loaded, 0 once released.
func data_bytes() -> int:
	return _data.size()


## Makes sure the bytes are in memory, re-reading the file (or the folder's files, for
## [method from_directory]) after a [method release_data]. True when the bytes are there.
##
## MAIN THREAD ONLY while a load's worker tasks may read this archive: the loader calls it for every
## library before it dispatches a task (PropLibrary.ensure_source_loaded), so the tasks only ever read
## [member _data] and never race to refill it.
func ensure_loaded() -> bool:
	if not _data.is_empty() or not _indexed:
		return not _data.is_empty()
	if _reopen_failed:
		return false
	var data: PackedByteArray = PackedByteArray()
	if _is_directory:
		for file_name: String in _file_names:
			data.append_array(FileAccess.get_file_as_bytes(path.path_join(file_name)))
	else:
		data = GameDataFile.read_bytes(path)
	# The index was built from these bytes; a file that changed size underneath the game would make
	# every offset wrong, so it is refused rather than sliced at random.
	if data.size() != _source_size:
		_reopen_failed = true
		push_warning("TaraArchive: %s could not be re-read after release (%d bytes, expected %d); its files are unavailable" % [
			path, data.size(), _source_size])
		return false
	_data = data
	return true


func _index(data: PackedByteArray, report: MapLoadReport) -> bool:
	var data_size: int = data.size()
	if data_size < 4:
		report.add_warning("TARA archive %s is too small (%d bytes)" % [path, data_size])
		return false
	var file_count: int = _read_u32_be(data, 0)
	if file_count > MAX_FILE_COUNT:
		report.add_warning("TARA archive %s declares %d files; not a TARA file?" % [path, file_count])
		return false

	var names: PackedStringArray = PackedStringArray()
	var sizes: PackedInt64Array = PackedInt64Array()
	var cursor: int = 4
	for _file_index: int in file_count:
		if cursor + 2 > data_size:
			report.add_warning("TARA archive %s: file table is truncated" % path)
			return false
		var name_length: int = _read_u16_be(data, cursor)
		cursor += 2
		if cursor + name_length + 4 > data_size:
			report.add_warning("TARA archive %s: file table is truncated" % path)
			return false
		names.append(data.slice(cursor, cursor + name_length).get_string_from_utf8())
		cursor += name_length
		sizes.append(_read_u32_be(data, cursor))
		cursor += 4

	var offset: int = cursor
	for file_index: int in file_count:
		var file_size: int = sizes[file_index]
		if offset + file_size > data_size:
			report.add_warning("TARA archive %s: '%s' is truncated" % [path, names[file_index]])
			return false
		_entries[_key(names[file_index])] = Vector2i(offset, file_size)
		offset += file_size
	if offset != data_size:
		report.add_warning("TARA archive %s has %d unexpected trailing bytes" % [path, data_size - offset])

	_data = data
	_file_names = names
	_source_size = data_size
	_indexed = true
	return true


## Case-insensitive lookup key; directory parts and backslashes are ignored.
static func _key(file_name: String) -> String:
	return file_name.replace("\\", "/").get_file().to_lower()


static func _read_u16_be(data: PackedByteArray, offset: int) -> int:
	return (data[offset] << 8) | data[offset + 1]


static func _read_u32_be(data: PackedByteArray, offset: int) -> int:
	return (data[offset] << 24) | (data[offset + 1] << 16) | (data[offset + 2] << 8) | data[offset + 3]
