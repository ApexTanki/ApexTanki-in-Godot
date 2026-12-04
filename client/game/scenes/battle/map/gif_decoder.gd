class_name GifDecoder
extends RefCounted
## Decodes the first frame of a GIF (87a/89a) into an L8 image of palette luminance.
##
## Some prop libraries (e.g. Fogtown) ship a transparent texture as name.jpg (colour) plus name.gif
## (a greyscale opacity mask). Godot has no GIF loader, so this reads just enough of the format:
## header, colour tables, extensions (skipped), the first image descriptor and its LZW data.

const MAX_CODE_SIZE: int = 12
const MAX_CODES: int = 4096


## L8 image, or null when the data is not a GIF this decoder understands.
static func decode_luminance(bytes: PackedByteArray) -> Image:
	if bytes.size() < 13:
		return null
	var signature: String = bytes.slice(0, 6).get_string_from_ascii()
	if signature != "GIF87a" and signature != "GIF89a":
		return null
	var screen_flags: int = bytes[10]
	var cursor: int = 13
	var global_palette: PackedByteArray = PackedByteArray()
	if screen_flags & 0x80:
		var global_size: int = 3 * (1 << ((screen_flags & 0x07) + 1))
		if cursor + global_size > bytes.size():
			return null
		global_palette = _luminance_palette(bytes.slice(cursor, cursor + global_size))
		cursor += global_size

	while cursor < bytes.size():
		var block: int = bytes[cursor]
		cursor += 1
		if block == 0x21:
			# Extension: label byte, then data sub-blocks until a zero-length block.
			cursor += 1
			cursor = _skip_sub_blocks(bytes, cursor)
			if cursor < 0:
				return null
		elif block == 0x2C:
			return _decode_image(bytes, cursor, global_palette)
		else:
			return null
	return null


static func _decode_image(bytes: PackedByteArray, start: int, global_palette: PackedByteArray) -> Image:
	if start + 9 > bytes.size():
		return null
	var width: int = bytes.decode_u16(start + 4)
	var height: int = bytes.decode_u16(start + 6)
	var flags: int = bytes[start + 8]
	var cursor: int = start + 9
	var palette: PackedByteArray = global_palette
	if flags & 0x80:
		var local_size: int = 3 * (1 << ((flags & 0x07) + 1))
		if cursor + local_size > bytes.size():
			return null
		palette = _luminance_palette(bytes.slice(cursor, cursor + local_size))
		cursor += local_size
	if width <= 0 or height <= 0 or palette.is_empty() or cursor >= bytes.size():
		return null
	var minimum_code_size: int = bytes[cursor]
	cursor += 1
	if minimum_code_size < 2 or minimum_code_size > 8:
		return null

	var data: PackedByteArray = PackedByteArray()
	while cursor < bytes.size():
		var length: int = bytes[cursor]
		cursor += 1
		if length == 0:
			break
		if cursor + length > bytes.size():
			return null
		data.append_array(bytes.slice(cursor, cursor + length))
		cursor += length

	var indices: PackedByteArray = _lzw_decode(data, minimum_code_size, width * height)
	if flags & 0x40:
		indices = _deinterlace(indices, width, height)
	var pixels: PackedByteArray = PackedByteArray()
	pixels.resize(width * height)
	var palette_entries: int = palette.size()
	for index: int in pixels.size():
		var entry: int = indices[index]
		pixels[index] = palette[entry] if entry < palette_entries else 0
	return Image.create_from_data(width, height, false, Image.FORMAT_L8, pixels)


## Variable-width LZW as used by GIF; missing trailing pixels stay 0.
static func _lzw_decode(data: PackedByteArray, minimum_code_size: int, pixel_count: int) -> PackedByteArray:
	var output: PackedByteArray = PackedByteArray()
	output.resize(pixel_count)
	var clear_code: int = 1 << minimum_code_size
	var end_code: int = clear_code + 1
	var prefixes: PackedInt32Array = PackedInt32Array()
	var suffixes: PackedByteArray = PackedByteArray()
	var firsts: PackedByteArray = PackedByteArray()
	prefixes.resize(MAX_CODES)
	suffixes.resize(MAX_CODES)
	firsts.resize(MAX_CODES)
	for code: int in clear_code:
		prefixes[code] = -1
		suffixes[code] = code
		firsts[code] = code
	var stack: PackedByteArray = PackedByteArray()
	stack.resize(MAX_CODES)

	var code_size: int = minimum_code_size + 1
	var next_code: int = end_code + 1
	var previous: int = -1
	var bit_buffer: int = 0
	var bit_count: int = 0
	var written: int = 0
	var data_index: int = 0
	var data_size: int = data.size()
	while written < pixel_count:
		while bit_count < code_size and data_index < data_size:
			bit_buffer |= data[data_index] << bit_count
			data_index += 1
			bit_count += 8
		if bit_count < code_size:
			break
		var code: int = bit_buffer & ((1 << code_size) - 1)
		bit_buffer >>= code_size
		bit_count -= code_size

		if code == clear_code:
			code_size = minimum_code_size + 1
			next_code = end_code + 1
			previous = -1
			continue
		if code == end_code:
			break

		var in_code: int = code
		var depth: int = 0
		if code >= next_code:
			# KwKwK case: the code being defined right now.
			if previous < 0:
				break
			stack[depth] = firsts[previous]
			depth += 1
			code = previous
		while code >= clear_code:
			if depth >= MAX_CODES:
				break
			stack[depth] = suffixes[code]
			depth += 1
			code = prefixes[code]
		stack[depth] = code
		depth += 1
		var first_byte: int = code

		while depth > 0 and written < pixel_count:
			depth -= 1
			output[written] = stack[depth]
			written += 1

		if previous >= 0 and next_code < MAX_CODES:
			prefixes[next_code] = previous
			suffixes[next_code] = first_byte
			firsts[next_code] = firsts[previous]
			next_code += 1
			if next_code == (1 << code_size) and code_size < MAX_CODE_SIZE:
				code_size += 1
		previous = in_code
	return output


static func _deinterlace(indices: PackedByteArray, width: int, height: int) -> PackedByteArray:
	var result: PackedByteArray = PackedByteArray()
	result.resize(indices.size())
	var source_row: int = 0
	for pass_config: Vector2i in [Vector2i(0, 8), Vector2i(4, 8), Vector2i(2, 4), Vector2i(1, 2)]:
		var row: int = pass_config.x
		while row < height:
			var source: int = source_row * width
			var target: int = row * width
			for column: int in width:
				result[target + column] = indices[source + column]
			source_row += 1
			row += pass_config.y
	return result


static func _skip_sub_blocks(bytes: PackedByteArray, start: int) -> int:
	var cursor: int = start
	while cursor < bytes.size():
		var length: int = bytes[cursor]
		cursor += 1
		if length == 0:
			return cursor
		cursor += length
	return -1


## RGB palette -> one luminance byte per entry.
static func _luminance_palette(rgb: PackedByteArray) -> PackedByteArray:
	@warning_ignore("integer_division")
	var count: int = rgb.size() / 3
	var palette: PackedByteArray = PackedByteArray()
	palette.resize(count)
	for entry: int in count:
		var base: int = entry * 3
		palette[entry] = int(round(0.299 * rgb[base] + 0.587 * rgb[base + 1] + 0.114 * rgb[base + 2]))
	return palette
