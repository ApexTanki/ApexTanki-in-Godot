class_name MapThemeDefaults
extends RefCounted
## What a map XML does not say, and the words it says things in (docs/MAP_XML.md; server/docs/MAP_XML.md is the same rules
## on the server, Arena.Server/Maps/MapRegistry.cs). A map is ONE xml file — props, collision, spawn points, flags, control
## points, bonus regions, an optional <map-settings> — exactly as it was for Tanki Online's Flash client and its Java server
## (client-main MapLoader.as, server-main MapsLoaderService.java). Four things are not in it and are derived here:
##   * the THEME — <map-settings theme>, else WINTER when more than half of the props belong to a library whose name ends in
##     " Winter", else SUMMER;
##   * the LOOK — sun, shadow, fog, gravity, dust of that theme (FlashTanki's most common block for it) and the skybox name;
##   * the bonus kinds — the original spellings (medkit, armorup, damageup, nitro, crystal_100 / crystal_500) in this game's;
##   * the control point ids and the height below which a tank is dead.
## Pure data and pure functions: no node, no file, so a worker thread may call them.

const SUMMER_DAY: String = "summer_day"
const WINTER_DAY: String = "winter_day"
const SUMMER_NIGHT: String = "summer_night"
const SPACE: String = "space"
const HALLOWEEN: String = "halloween"

## The catalog's theme words and the file words → the map-data theme word MapEnvironment reads.
const THEME_WORDS: Dictionary = {
	"summer": SUMMER_DAY, "summer_day": SUMMER_DAY,
	"winter": WINTER_DAY, "winter_day": WINTER_DAY,
	"summer_night": SUMMER_NIGHT, "night": SUMMER_NIGHT,
	"space": SPACE,
	"halloween": HALLOWEEN,
}

## A library whose name ends like this is a winter library (case-insensitive).
const WINTER_LIBRARY_SUFFIX: String = " winter"

## The skybox each theme stands under when the map names none (legacy skybox folders, MapEnvironment.legacy_skybox_folder).
const SKYBOXES: Dictionary = {
	SUMMER_DAY: "Mountains",
	WINTER_DAY: "Winter",
	SUMMER_NIGHT: "Mountains Night",
	SPACE: "Space",
	HALLOWEEN: "Halloween",
}

## FlashTanki's own `visual` block of a theme — the most common one over the 163 variants of its data (40 of 71 summer
## days, 61 of 75 winter days). Colours are the 0xRRGGBB integers MapEnvironment reads; distances are Tanki units.
const VISUALS: Dictionary = {
	SUMMER_DAY: {
		"angleX": -1.0, "angleZ": -0.5, "lightColor": 13090219, "shadowColor": 5530735,
		"fogAlpha": 0.25, "fogColor": 14545407, "farLimit": 10000.0, "nearLimit": 5000.0,
		"gravity": 1000.0, "skyboxRevolutionSpeed": 0.0, "ssaoColor": 3025184,
		"dustAlpha": 0.75, "dustDensity": 0.15, "dustFarDistance": 7000.0, "dustNearDistance": 5000.0,
		"dustParticle": "summer", "dustSize": 200.0,
	},
	WINTER_DAY: {
		"angleX": -1.0, "angleZ": -0.5, "lightColor": 8419955, "shadowColor": 6184542,
		"fogAlpha": 0.25, "fogColor": 15333375, "farLimit": 10000.0, "nearLimit": 5000.0,
		"gravity": 1000.0, "skyboxRevolutionSpeed": 0.0, "ssaoColor": 2374217,
		"dustAlpha": 0.9, "dustDensity": 0.15, "dustFarDistance": 7000.0, "dustNearDistance": 5000.0,
		"dustParticle": "winter", "dustSize": 200.0,
	},
	SUMMER_NIGHT: {
		"angleX": -0.6, "angleZ": -0.8, "lightColor": 4216936, "shadowColor": 1382169,
		"fogAlpha": 0.25, "fogColor": 68116, "farLimit": 10000.0, "nearLimit": 5000.0,
		"gravity": 1000.0, "skyboxRevolutionSpeed": 0.0, "ssaoColor": 2045258,
		"dustAlpha": 0.75, "dustDensity": 0.15, "dustFarDistance": 7000.0, "dustNearDistance": 5000.0,
		"dustParticle": "summer", "dustSize": 200.0,
	},
	SPACE: {
		"angleX": -1.0, "angleZ": -0.5, "lightColor": 13090219, "shadowColor": 5530735,
		"fogAlpha": 0.0, "fogColor": 10543615, "farLimit": 10000.0, "nearLimit": 5000.0,
		"gravity": 500.0, "skyboxRevolutionSpeed": 0.015, "ssaoColor": 2045258,
		"dustAlpha": 0.75, "dustDensity": 0.15, "dustFarDistance": 7000.0, "dustNearDistance": 5000.0,
		"dustParticle": "summer", "dustSize": 200.0,
	},
}

## The original XML's bonus-type spellings → this game's (FlashTanki's) kind names. `crystal_100` is the original server's
## GOLD region (MapsLoaderService: CRYSTALL_100 → goldsRegions). A spelling already in this game's names passes through.
const BONUS_TYPES: Dictionary = {
	"medkit": "health",
	"armorup": "double_armor",
	"damageup": "double_damage",
	"nitro": "nitro",
	"crystal_100": "gold",
	"crystal_500": "gold",
	"crystal": "crystal",
}

## Below the lowest collision point of the map by this much (Tanki units: 6 m) a tank is dead when the map says nothing else.
const DEATH_ZONE_MARGIN: float = 600.0
## … and when the map has no collision geometry at all.
const DEATH_ZONE_FALLBACK: float = -1000.0
## The capture radius of a control point (Tanki units, 10 m): the XML has none.
const CONTROL_POINT_DISTANCE: float = 1000.0


## "SUMMER", "winter_day", "Summer Night" … → a THEME_WORDS value, "" for a word it does not know.
static func theme_word(word: String) -> String:
	var key: String = word.strip_edges().to_lower().replace(" ", "_")
	return String(THEME_WORDS.get(key, ""))


## The theme of a map: <map-settings theme> when it names one, else winter when more than half of the props are of a
## " Winter" library, else summer day. [param library_counts] is library name -> how many props the map places of it
## (MapXmlReader counts them even when it skips the props, so a collision-only load finds the same theme).
static func detect_theme(library_counts: Dictionary, settings: Dictionary) -> String:
	var declared: String = theme_word(String(settings.get("theme", "")))
	if not declared.is_empty():
		return declared
	var winter: int = 0
	var total: int = 0
	for library: Variant in library_counts:
		var count: int = int(library_counts[library])
		total += count
		if String(library).to_lower().ends_with(WINTER_LIBRARY_SUFFIX):
			winter += count
	return WINTER_DAY if winter * 2 > total else SUMMER_DAY


## Library name -> prop count of a list of prop records (what MapXmlReader reports as "prop_libraries").
static func count_libraries(props: Array) -> Dictionary:
	var counts: Dictionary = {}
	for prop: Variant in props:
		if prop is Dictionary:
			var library: String = String((prop as Dictionary).get("library", ""))
			counts[library] = int(counts.get(library, 0)) + 1
	return counts


## A copy of the theme's look block ({} for a theme with none; HALLOWEEN stands on the night block, its atmosphere
## writes the rest).
static func visual_for(theme: String) -> Dictionary:
	var key: String = SUMMER_NIGHT if theme == HALLOWEEN else theme
	var block: Variant = VISUALS.get(key, VISUALS[SUMMER_DAY])
	return (block as Dictionary).duplicate(true)


static func skybox_for(theme: String) -> String:
	return String(SKYBOXES.get(theme, ""))


## One bonus type of the XML in this game's spelling.
static func bonus_kind(original: String) -> String:
	var key: String = original.strip_edges().to_lower()
	return String(BONUS_TYPES.get(key, key))


## The ids of the control points, in document order: the XML's own names when every one is there and no two are the
## same, otherwise A, B, C … by position (the sample maps name all three points "A").
static func control_point_ids(names: Array) -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	var seen: Dictionary = {}
	var usable: bool = true
	for entry: Variant in names:
		var point_name: String = String(entry).strip_edges()
		if point_name.is_empty() or seen.has(point_name):
			usable = false
			break
		seen[point_name] = true
		ids.append(point_name)
	if usable:
		return ids
	ids.clear()
	for index: int in names.size():
		ids.append(_letters(index))
	return ids


## "A" … "Z", "AA", "AB" …
static func _letters(index: int) -> String:
	var result: String = ""
	var rest: int = index
	while true:
		result = String.chr(65 + rest % 26) + result
		rest = floori(float(rest) / 26.0) - 1
		if rest < 0:
			break
	return result


## A map's display name from its file's stem: "map_garadoki_winter" → "Garadoki". A trailing theme word and a leading
## "map_" go, underscores become spaces, every word is capitalised.
static func name_from_file(file_name: String) -> String:
	var stem: String = file_name.get_file().get_basename()
	stem = map_key_of(stem).trim_prefix("map_")
	var words: PackedStringArray = PackedStringArray()
	for word: String in stem.split("_", false):
		words.append(word.capitalize())
	return " ".join(words)


## "map_garadoki_winter" → "map_garadoki"; a stem with no "map_" in front gets one.
static func map_key_of(stem: String) -> String:
	var key: String = stem
	for suffix: String in ["_winter", "_summer", "_night", "_space", "_halloween"]:
		if key.ends_with(suffix):
			key = key.trim_suffix(suffix)
			break
	return key if key.begins_with("map_") else "map_" + key


## The height (Tanki units) below which a tank is dead when the XML has no lower-death-zone: the lowest point of the
## collision geometry less DEATH_ZONE_MARGIN, rotations ignored — a plane's own z, a box's centre less half its longest
## side, a triangle's lowest corner on its position.
static func derived_lower_death_zone(planes: Array, boxes: Array, triangles: Array) -> float:
	var lowest: float = INF
	for plane: Dictionary in planes:
		lowest = minf(lowest, Vector3(plane.get("position", Vector3.ZERO)).z)
	for box: Dictionary in boxes:
		var size: Vector3 = box.get("size", Vector3.ZERO)
		lowest = minf(lowest, Vector3(box.get("position", Vector3.ZERO)).z - 0.5 * maxf(size.x, maxf(size.y, size.z)))
	for triangle: Dictionary in triangles:
		var corner: float = minf(Vector3(triangle.get("v0", Vector3.ZERO)).z,
			minf(Vector3(triangle.get("v1", Vector3.ZERO)).z, Vector3(triangle.get("v2", Vector3.ZERO)).z))
		lowest = minf(lowest, Vector3(triangle.get("position", Vector3.ZERO)).z + corner)
	if is_inf(lowest):
		return DEATH_ZONE_FALLBACK
	return lowest - DEATH_ZONE_MARGIN
