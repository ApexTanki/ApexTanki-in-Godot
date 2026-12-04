extends RefCounted
## A game-data file the release's data pack may hold compressed (docs/MAP_LOADER.md "Map data").
##
## arena_data.pck is AES-encrypted file by file, and encrypted bytes do not compress in the installer or on the way to a
## player. So the packer (client/deploy/windows/packer/pack_gamedata.gd, the root key "compress") stores the files that
## are mostly text - the map data root's map.xml and proplibs.xml, 118.6 MB of the pack as they are and 7.6 MB so -
## ZSTD-compressed BEFORE it encrypts them, under <path>.zst. A development run reads the loose files of
## server/mapdata, which stay plain, so every function here takes the plain path and looks for <path>.zst only when the
## plain file is not there.
##
## A packed file is not a bare ZSTD stream (PackedByteArray.decompress() must be told the plain size, and
## decompress_dynamic() does not do ZSTD):
##   4 bytes   PACKED_MAGIC, ASCII
##   int64     the plain size, little-endian
##   the rest  the ZSTD bytes
## The packer writes it (packed_blob()) and carries the same suffix, magic and size limit; tools/map_check.gd --packed
## holds the two scripts to each other.
##
## Loaded with preload() where it is used (no class_name). Static and pure: FileAccess and byte arrays, no engine object,
## no cache and no print - MapXmlReader calls it from the loader's worker task, which may write nothing but its own
## deferred report, so a failure is an empty result and [method read_problem] words it for the caller's report.

const PACKED_SUFFIX: String = ".zst"
const PACKED_MAGIC: String = "AZS1"
const PACKED_HEADER_BYTES: int = 12
## The largest plain file a packed one may declare: a damaged header must not become an allocation of whatever its eight
## size bytes happen to say. The largest file packed today is a 2.3 MB map.xml; the packer refuses a larger one than this.
const PACKED_MAX_BYTES: int = 64 * 1024 * 1024


## Whether [param path] can be read: it is there as itself, or packed.
static func exists(path: String) -> bool:
	return FileAccess.file_exists(path) or FileAccess.file_exists(path + PACKED_SUFFIX)


## The file a read of [param path] opens: itself when it is there (the loose files of a development run, and every file
## the pack stores as it is), else its packed twin - and itself again when neither is, so that a failed read leaves
## FileAccess's own open error for the file the caller asked for.
static func stored_path(path: String) -> String:
	var packed_path: String = path + PACKED_SUFFIX
	return packed_path if not FileAccess.file_exists(path) and FileAccess.file_exists(packed_path) else path


## The plain bytes of [param path]. Empty when it cannot be read or its packed form is damaged ([method read_problem]).
static func read_bytes(path: String) -> PackedByteArray:
	var stored: String = stored_path(path)
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(stored)
	return bytes if stored == path else unpack(bytes)


## Why read_bytes() gave nothing for [param path], for the caller's error or warning: the open error of the file it
## tried, or what is wrong with that file as a packed one.
static func read_problem(path: String) -> String:
	var stored: String = stored_path(path)
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(stored)
	if stored == path or bytes.is_empty():
		return error_string(FileAccess.get_open_error())
	var problem: String = header_problem(bytes)
	return "%s %s" % [stored.get_file(), problem if not problem.is_empty() else "is damaged: it does not unpack to the size it declares"]


## The plain bytes of the packed file [param blob]; empty when it is not one, or its stream is cut short, damaged or not
## of the declared size - a part of a file is never handed out as the file.
static func unpack(blob: PackedByteArray) -> PackedByteArray:
	if not header_problem(blob).is_empty():
		return PackedByteArray()
	var plain_size: int = blob.decode_s64(PACKED_MAGIC.length())
	var plain: PackedByteArray = blob.slice(PACKED_HEADER_BYTES).decompress(plain_size, FileAccess.COMPRESSION_ZSTD)
	return plain if plain.size() == plain_size else PackedByteArray()


## What makes [param blob] no packed file, "" when its header is sound: too short to hold a stream, another magic, or a
## plain size no file has (none, or more than PACKED_MAX_BYTES).
static func header_problem(blob: PackedByteArray) -> String:
	if blob.size() <= PACKED_HEADER_BYTES:
		return "is cut short (%d bytes)" % blob.size()
	if blob.slice(0, PACKED_MAGIC.length()) != PACKED_MAGIC.to_ascii_buffer():
		return "does not start with %s" % PACKED_MAGIC
	var plain_size: int = blob.decode_s64(PACKED_MAGIC.length())
	if plain_size <= 0 or plain_size > PACKED_MAX_BYTES:
		return "declares a plain size of %d bytes" % plain_size
	return ""
