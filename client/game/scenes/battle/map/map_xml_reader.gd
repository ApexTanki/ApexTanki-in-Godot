class_name MapXmlReader
extends RefCounted
## Streaming reader for a map's ONE xml file (<map version="1.0">, docs/MAP_LOADER.md "The map XML"): the props
## (<static-geometry>), the collision primitives (<collision-geometry>), the gameplay data — <spawn-points>,
## <bonus-regions>, <ctf-flags>, <dom-keypoints> — and an optional <map-settings> and <atmosphere>. This is the file
## Tanki Online's Flash client (MapLoader.as) and its Java server (MapsLoaderService.java) both read; nothing else
## describes a map. MapData turns the sections into the map.
## Native XML special-box/action=kill bounds are retained for authored map death zones.
## The optional <atmosphere> block (docs/HALLOWEEN_ATMOSPHERE.md) is captured generically — each direct child becomes a
## group of attributes, each grandchild an item of that group — and read by AtmosphereConfig.
##
## A single pass with XMLParser (no DOM), so multi-megabyte maps stay cheap, and pure (no engine object is made), so a worker
## thread can run it. Output, in Tanki space:
##   props:               [{ library, group, name, texture, position, rotation }]
##   collision_planes:    [{ width, length, position, rotation }]
##   collision_boxes:     [{ size, position, rotation }]
##   collision_triangles: [{ v0, v1, v2, position, rotation }]
##   kill_boxes:          [{ min, max }]
##   spawn_points:        [{ type, position, rotation }]
##   bonus_regions:       [{ name, parachute, free, types, modes, min, max, position, rotation }]
##   flags:               [{ team: "RED"|"BLUE", position }] (<ctf-flags>: x / y / z are direct children of <flag-red>)
##   dom_keypoints:       [{ name, free, position }]
##   settings:            { name, theme, lower-death-zone, … } (the <map-settings> attributes)
##   atmosphere:          { attrs, groups: { <child>: { …attributes, items: { <grandchild>: [{…}] } } } }, {} when absent

## Elements that open a record, mapped to the output list they are stored in.
const RECORD_TAGS: Dictionary = {
	"prop": "props",
	"collision-plane": "collision_planes",
	"collision-box": "collision_boxes",
	"collision-triangle": "collision_triangles",
	"special-box": "kill_boxes",
	"spawn-point": "spawn_points",
	"bonus-region": "bonus_regions",
	"flag-red": "flags",
	"flag-blue": "flags",
	"dom-keypoint": "dom_keypoints",
}
## Elements whose x / y / z children form a Vector3 on the current record.
const VECTOR_TAGS: PackedStringArray = ["position", "rotation", "size", "v0", "v1", "v2", "min", "max"]
const ATMOSPHERE_TAG: String = "atmosphere"
const SETTINGS_TAG: String = "map-settings"
## Elements whose text is stored on the current record.
const SCALAR_TAGS: PackedStringArray = ["width", "length", "texture-name"]
const AXIS_INDEX: Dictionary = { "x": 0, "y": 1, "z": 2 }
## The release's data pack stores a map.xml compressed, as map.xml.zst; this reads either.
const GameDataFile: GDScript = preload("res://scenes/battle/map/game_data_file.gd")


## [param skip_props] leaves the props out (a collision-only load, the bot worker, has no use for them).
static func read_file(path: String, report: MapLoadReport, skip_props: bool = false) -> Dictionary:
	var bytes: PackedByteArray = GameDataFile.read_bytes(path)
	if bytes.is_empty():
		report.add_error("Cannot read map XML %s (%s)" % [path, GameDataFile.read_problem(path)])
		return {}
	return read_bytes(bytes, path, report, skip_props)


static func read_bytes(bytes: PackedByteArray, source: String, report: MapLoadReport, skip_props: bool = false) -> Dictionary:
	var result: Dictionary = {
		"props": [], "collision_planes": [], "collision_boxes": [], "collision_triangles": [], "kill_boxes": [],
		"spawn_points": [], "bonus_regions": [], "flags": [], "dom_keypoints": [], "settings": {}, "atmosphere": {},
		"prop_libraries": {},
	}
	# Library name -> how many props the map places of it, counted even when the props are skipped: the theme of a map
	# comes from it (MapThemeDefaults.detect_theme).
	var libraries: Dictionary = result["prop_libraries"]
	var parser: XMLParser = XMLParser.new()
	var open_error: Error = parser.open_buffer(bytes)
	if open_error != OK:
		report.add_error("Cannot parse map XML %s (%s)" % [source, error_string(open_error)])
		return {}

	var element_stack: PackedStringArray = PackedStringArray()
	var record: Dictionary = {}
	var record_tag: String = ""
	var vector_tag: String = ""
	var saw_map_root: bool = false
	# <atmosphere>: the element-stack depth just inside it (0 outside), and the group child being read.
	var atmosphere_base: int = 0
	var atmosphere_group: String = ""
	var read_result: Error = parser.read()
	while read_result == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				var tag: String = parser.get_node_name()
				if tag == "map":
					saw_map_root = true
				elif tag == "prop" and record.is_empty():
					var library_name: String = parser.get_named_attribute_value_safe("library-name")
					libraries[library_name] = int(libraries.get(library_name, 0)) + 1
				if tag == SETTINGS_TAG and record.is_empty():
					result["settings"] = _attributes(parser)
				elif tag == ATMOSPHERE_TAG and atmosphere_base == 0:
					result["atmosphere"] = { "attrs": _attributes(parser), "groups": {} }
					if not parser.is_empty():
						atmosphere_base = element_stack.size() + 1
				elif atmosphere_base > 0:
					_read_atmosphere_element(parser, result["atmosphere"], tag,
						element_stack.size() - atmosphere_base, atmosphere_group)
					if element_stack.size() == atmosphere_base:
						atmosphere_group = tag
				if RECORD_TAGS.has(tag) and record.is_empty() and not (skip_props and tag == "prop"):
					record = _open_record(parser, tag)
					record_tag = tag
					if parser.is_empty():
						_close_record(result, record_tag, record)
						record = {}
						record_tag = ""
				elif not record.is_empty() and VECTOR_TAGS.has(tag) and not parser.is_empty():
					vector_tag = tag
					record[tag] = Vector3.ZERO
				if not parser.is_empty():
					element_stack.append(tag)
			XMLParser.NODE_TEXT:
				if not record.is_empty() and not element_stack.is_empty():
					var text: String = parser.get_node_data().strip_edges()
					if not text.is_empty():
						_apply_text(record, element_stack[element_stack.size() - 1], vector_tag, text)
			XMLParser.NODE_ELEMENT_END:
				var closing: String = parser.get_node_name()
				if not element_stack.is_empty():
					element_stack.resize(element_stack.size() - 1)
				if atmosphere_base > 0 and closing == ATMOSPHERE_TAG and element_stack.size() < atmosphere_base:
					atmosphere_base = 0
					atmosphere_group = ""
				if closing == vector_tag:
					vector_tag = ""
				elif closing == record_tag and not record.is_empty():
					_close_record(result, record_tag, record)
					record = {}
					record_tag = ""
			_:
				pass
		read_result = parser.read()

	if read_result != ERR_FILE_EOF:
		report.add_warning("Map XML %s ended with a parse error (%s); the data before it is used" % [source, error_string(read_result)])
	if not saw_map_root:
		report.add_error("%s is not a Tanki map XML (no <map> element)" % source)
		return {}
	return result


static func _open_record(parser: XMLParser, tag: String) -> Dictionary:
	var record: Dictionary = { "position": Vector3.ZERO, "rotation": Vector3.ZERO }
	if tag == "prop":
		record["library"] = parser.get_named_attribute_value_safe("library-name")
		record["group"] = parser.get_named_attribute_value_safe("group-name")
		record["name"] = parser.get_named_attribute_value_safe("name")
		record["texture"] = ""
	elif tag == "spawn-point":
		record["type"] = parser.get_named_attribute_value_safe("type").to_lower()
	elif tag == "flag-red" or tag == "flag-blue":
		record["team"] = "RED" if tag == "flag-red" else "BLUE"
	elif tag == "dom-keypoint":
		record["name"] = parser.get_named_attribute_value_safe("name")
		record["free"] = parser.get_named_attribute_value_safe("free").to_lower() == "true"
	elif tag == "bonus-region":
		record["name"] = parser.get_named_attribute_value_safe("name")
		record["parachute"] = parser.get_named_attribute_value_safe("parachute").to_lower() == "true"
		record["free"] = parser.get_named_attribute_value_safe("free").to_lower() == "true"
		record["types"] = PackedStringArray()
		record["modes"] = PackedStringArray()
		record["min"] = Vector3.ZERO
		record["max"] = Vector3.ZERO
	return record


## Every attribute of the element the parser is on, name -> value (strings).
static func _attributes(parser: XMLParser) -> Dictionary:
	var attributes: Dictionary = {}
	for index: int in parser.get_attribute_count():
		attributes[parser.get_attribute_name(index)] = parser.get_attribute_value(index)
	return attributes


## One element inside <atmosphere>. [param depth] is how many elements are open inside the block: 0 for a group
## (<wind/>, <fire>…), 1 for an item of the current group (<source/> in <fire>); deeper elements are not part of the
## format and are ignored.
static func _read_atmosphere_element(parser: XMLParser, atmosphere: Dictionary, tag: String, depth: int,
		group: String) -> void:
	var groups: Dictionary = atmosphere["groups"]
	if depth == 0:
		var entry: Dictionary = _attributes(parser)
		entry["items"] = {}
		groups[tag] = entry
	elif depth == 1 and groups.has(group):
		var items: Dictionary = (groups[group] as Dictionary)["items"]
		var list: Array = items.get(tag, [])
		list.append(_attributes(parser))
		items[tag] = list


static func _apply_text(record: Dictionary, element: String, vector_tag: String, text: String) -> void:
	if element in ["minX", "minY", "minZ", "maxX", "maxY", "maxZ"]:
		record[element] = text.to_float() if text.is_valid_float() else NAN
	elif element == "action":
		record["action"] = text.to_lower()
	elif element == "bonus-type" and record.has("types"):
		# Read, appended to and stored back: a packed array fetched from a Dictionary is a copy.
		var types: PackedStringArray = record["types"]
		types.append(text.to_lower())
		record["types"] = types
	elif element == "game-mode" and record.has("modes"):
		var modes: PackedStringArray = record["modes"]
		modes.append(text.to_lower())
		record["modes"] = modes
	elif AXIS_INDEX.has(element):
		var target: String = vector_tag if not vector_tag.is_empty() else "position"
		var value: Vector3 = record.get(target, Vector3.ZERO)
		value[int(AXIS_INDEX[element])] = text.to_float()
		record[target] = value
	elif SCALAR_TAGS.has(element):
		if element == "texture-name":
			record["texture"] = text
		else:
			record[element] = text.to_float()


static func _close_record(result: Dictionary, tag: String, record: Dictionary) -> void:
	if tag == "special-box":
		if record.get("action", "") != "kill":
			return
		for field: String in ["minX", "minY", "minZ", "maxX", "maxY", "maxZ"]:
			if not record.has(field) or not is_finite(float(record[field])):
				return
		var low := Vector3(record.minX, record.minY, record.minZ)
		var high := Vector3(record.maxX, record.maxY, record.maxZ)
		if high.x <= low.x or high.y <= low.y or high.z <= low.z:
			return
		record = {"min": low, "max": high}
	(result[RECORD_TAGS[tag]] as Array).append(record)
