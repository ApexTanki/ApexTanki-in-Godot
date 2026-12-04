extends RefCounted
## The picture decoder every reader of loose game data shares (CLIENT_OPTIMIZATION_REPORT.md, 2026-10-23): a picture is
## decoded by what its bytes are, never by its file name. The release's data pack holds pictures re-encoded at build time
## (client/deploy/windows/packer/content_converter.gd: WebP that keeps its old `.png` / `.jpg` name, so no map, model or
## path builder changes), and the game data has always had pictures whose name lies about them (the four
## `turret/snowman/m*/details.jpg` are PNG files, eight prop textures are PNG data under a `.jpg` name). Image.load_from_file
## picks its decoder from the extension and logs an engine error before it fails, so no reader of game data may use it.
##
## For an original PNG or JPEG the result is exactly what the readers decoded before (the same decoder, and the same
## second try of the other one when the signature lies), so switching a reader to this changes no pixel.
##
## Loaded with preload() where it is used (no class_name), like GameDataFile. Static and pure: byte arrays and Image, no
## engine object, no cache and no print, so the map loader's and the tank parts' worker tasks may call it.

const GameDataFile: GDScript = preload("res://scenes/battle/map/game_data_file.gd")

const FORMAT_PNG: String = "png"
const FORMAT_JPEG: String = "jpeg"
const FORMAT_WEBP: String = "webp"
const FORMAT_BMP: String = "bmp"
const FORMAT_DDS: String = "dds"

const PNG_SIGNATURE: PackedByteArray = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
const JPEG_SIGNATURE: PackedByteArray = [0xFF, 0xD8, 0xFF]
## "RIFF" <size> "WEBP".
const RIFF_SIGNATURE: PackedByteArray = [0x52, 0x49, 0x46, 0x46]
const WEBP_FOURCC: PackedByteArray = [0x57, 0x45, 0x42, 0x50]
const BMP_SIGNATURE: PackedByteArray = [0x42, 0x4D]
const DDS_SIGNATURE: PackedByteArray = [0x44, 0x44, 0x53, 0x20]


## What [param bytes] are: one of the FORMAT_ names, or "" when no signature matches.
static func sniff(bytes: PackedByteArray) -> String:
	if _starts_with(bytes, PNG_SIGNATURE, 0):
		return FORMAT_PNG
	if _starts_with(bytes, JPEG_SIGNATURE, 0):
		return FORMAT_JPEG
	if _starts_with(bytes, RIFF_SIGNATURE, 0) and _starts_with(bytes, WEBP_FOURCC, 8):
		return FORMAT_WEBP
	if _starts_with(bytes, DDS_SIGNATURE, 0):
		return FORMAT_DDS
	if _starts_with(bytes, BMP_SIGNATURE, 0):
		return FORMAT_BMP
	return ""


## The picture [param bytes] hold, or null when they are none this decodes (or an empty one). A PNG or JPEG signature
## that lies about the body gets the other of the two decoders, and bytes with no known signature get the JPEG and then
## the PNG decoder - what the readers did before.
static func decode(bytes: PackedByteArray) -> Image:
	if bytes.is_empty():
		return null
	var image: Image = Image.new()
	var result: Error = FAILED
	match sniff(bytes):
		FORMAT_PNG:
			result = image.load_png_from_buffer(bytes)
			if result != OK:
				result = image.load_jpg_from_buffer(bytes)
		FORMAT_WEBP:
			result = image.load_webp_from_buffer(bytes)
		FORMAT_DDS:
			result = image.load_dds_from_buffer(bytes)
		FORMAT_BMP:
			result = image.load_bmp_from_buffer(bytes)
		_:
			result = image.load_jpg_from_buffer(bytes)
			if result != OK:
				result = image.load_png_from_buffer(bytes)
	if result != OK or image.is_empty():
		return null
	return image


## The picture at [param path] (a res:// or an absolute path), read through GameDataFile, so the pack's ZSTD-wrapped
## `<path>.zst` is found too; null when it cannot be read or decoded.
static func load_file(path: String) -> Image:
	return decode(GameDataFile.read_bytes(path))


static func _starts_with(bytes: PackedByteArray, signature: PackedByteArray, offset: int) -> bool:
	if bytes.size() < offset + signature.size():
		return false
	for index: int in signature.size():
		if bytes[offset + index] != signature[index]:
			return false
	return true
