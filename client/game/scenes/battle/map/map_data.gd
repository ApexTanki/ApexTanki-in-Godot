class_name MapData
extends RefCounted
## A Tanki map in one normalised shape: everything MapXmlReader read out of the map's ONE xml file
## (apply_xml()), plus what MapThemeDefaults derives for what the file does not say. Positions, rotations and
## sizes are kept in Tanki space (Z up, centimetres); MapLoader converts them when it builds nodes.
##
##   props, collision_planes / _boxes / _triangles, kill_boxes     <static-geometry>, <collision-geometry>, <special-geometry>
##   spawn_points  [{ mode: "DM"|"", team: "RED"|"BLUE"|"", position, rotation }]      <spawn-points> (dm / red / blue)
##   flags         { "RED": Vector3, "BLUE": Vector3 }                                   <ctf-flags>
##   control_points [{ id, distance, free, position }]                                   <dom-keypoints>
##   bonus_regions [{ name, types, modes, parachute, free, min, max, rotation }]         <bonus-regions>
##   map_theme, skybox, visual, gravity, lower_death_zone                                <map-settings> or the theme's defaults

const TEAM_RED: String = "RED"
const TEAM_BLUE: String = "BLUE"

## The one bonus kind of a region that has no art or drop in this game (see apply_xml).
const BONUS_TYPE_CRYSTAL: String = "crystal"

## remove_duplicate_props(): two entries are the same placement when their positions differ by at
## most this many Tanki units (5 mm — far below the smallest deliberate offset in the data, which is
## tens of centimetres) …
const DUPLICATE_POSITION_EPSILON: float = 0.5
## … and each rotation component by at most this many radians (0.057°, about 1 cm at the end of a
## 10 m prop).
const DUPLICATE_ROTATION_EPSILON: float = 0.001

## <map-settings name>, else the file's name ("Garadoki").
var map_name: String = ""
## A MapThemeDefaults word: "summer_day", "winter_day", "summer_night", "space" or "halloween".
var map_theme: String = ""
var map_id: int = 0
## The legacy skybox's name (MapThemeDefaults.SKYBOXES for the theme).
var skybox: String = ""
## Tanki units; <map-settings lower-death-zone>, else MapThemeDefaults.derived_lower_death_zone().
var lower_death_zone: float = -INF
var high_death_zone: float = INF
## The theme's lighting / fog block (MapThemeDefaults.VISUALS) with the <atmosphere>'s colours over it.
var visual: Dictionary = {}
## `visual.gravity` in Tanki units per second squared (1000 = 10 m/s², PHYSICS_SPEC §1); the space theme asks for 500.
var gravity: float = NAN

var props: Array[Dictionary] = []
var collision_planes: Array[Dictionary] = []
var collision_boxes: Array[Dictionary] = []
var collision_triangles: Array[Dictionary] = []
var spawn_points: Array[Dictionary] = []
var bonus_regions: Array[Dictionary] = []
## Native XML special-box/action=kill regions, in Tanki centimetres.
var kill_boxes: Array[Dictionary] = []
## The map.xml's optional <atmosphere> block as MapXmlReader captured it ({} when absent); AtmosphereConfig reads it.
var atmosphere: Dictionary = {}
## The map.xml's <map-settings> attributes ({} when absent).
var xml_settings: Dictionary = {}
var control_points: Array[Dictionary] = []
## "RED" / "BLUE" -> Vector3.
var flags: Dictionary = {}

## Takes what MapXmlReader read, which is the whole map: props, collision, spawn points, flags, control points, bonus
## regions and the optional <map-settings> / <atmosphere>. Everything the XML does not say is derived by MapThemeDefaults
## (theme, look, skybox, death zone, bonus kinds, control point ids). [param source_name] is the file's name; it names a map
## whose <map-settings> does not.
func apply_xml(sections: Dictionary, source_name: String = "") -> void:
	props.assign(sections.get("props", []))
	collision_planes.assign(sections.get("collision_planes", []))
	collision_boxes.assign(sections.get("collision_boxes", []))
	collision_triangles.assign(sections.get("collision_triangles", []))
	kill_boxes.assign(sections.get("kill_boxes", []))
	var settings_value: Variant = sections.get("settings", {})
	xml_settings = settings_value if settings_value is Dictionary else {}
	if map_name.is_empty():
		map_name = String(xml_settings.get("name", ""))
		if map_name.is_empty() and not source_name.is_empty():
			map_name = MapThemeDefaults.name_from_file(source_name)
	var library_counts: Variant = sections.get("prop_libraries", {})
	if not (library_counts is Dictionary) or (library_counts as Dictionary).is_empty():
		library_counts = MapThemeDefaults.count_libraries(props)
	map_theme = MapThemeDefaults.detect_theme(library_counts as Dictionary, xml_settings)
	# <map-settings skybox> names the map's own legacy skybox folder; the theme's otherwise.
	skybox = String(xml_settings.get("skybox", "")).strip_edges()
	if skybox.is_empty():
		skybox = MapThemeDefaults.skybox_for(map_theme)
	visual = MapThemeDefaults.visual_for(map_theme)
	var atmosphere_value: Variant = sections.get("atmosphere", {})
	atmosphere = atmosphere_value if atmosphere_value is Dictionary else {}
	# An atmosphere carries the map's look (light colours, fog): it goes over the theme's block, key by key, so
	# MapEnvironment.apply() lights the map from it and everything the block does not say stays the theme's.
	if not atmosphere.is_empty():
		var look: Dictionary = AtmosphereConfig.visual_block_of(atmosphere)
		for key: Variant in look:
			visual[key] = look[key]
	# Pulled out of `visual` because it is physics, not lighting: the battle screen hands it to the tank the way it
	# hands over lowerDeathZone (PHYSICS_SPEC §1).
	gravity = _number(visual.get("gravity"), NAN)
	var lower_text: String = String(xml_settings.get("lower-death-zone", ""))
	if lower_text.is_valid_float():
		lower_death_zone = lower_text.to_float()
	else:
		lower_death_zone = MapThemeDefaults.derived_lower_death_zone(collision_planes, collision_boxes, collision_triangles)

	spawn_points.clear()
	for spawn: Dictionary in sections.get("spawn_points", []):
		var kind: String = String(spawn.get("type", ""))
		var is_team: bool = kind == "red" or kind == "blue"
		# Anything that is not red or blue is a deathmatch point, as in the original server.
		spawn_points.append({
			"mode": "" if is_team else "DM",
			"team": kind.to_upper() if is_team else "",
			"position": spawn.get("position", Vector3.ZERO),
			"rotation": spawn.get("rotation", Vector3.ZERO),
		})

	flags.clear()
	for flag: Dictionary in sections.get("flags", []):
		flags[String(flag.get("team", ""))] = flag.get("position", Vector3.ZERO)

	control_points.clear()
	var keypoints: Array = sections.get("dom_keypoints", [])
	var keypoint_names: Array = []
	for keypoint: Dictionary in keypoints:
		keypoint_names.append(String(keypoint.get("name", "")))
	var point_ids: PackedStringArray = MapThemeDefaults.control_point_ids(keypoint_names)
	for index: int in keypoints.size():
		var keypoint: Dictionary = keypoints[index]
		control_points.append({
			"id": point_ids[index],
			"distance": MapThemeDefaults.CONTROL_POINT_DISTANCE,
			"free": bool(keypoint.get("free", false)),
			"position": keypoint.get("position", Vector3.ZERO),
		})

	bonus_regions.clear()
	for region: Dictionary in sections.get("bonus_regions", []):
		# There is no crystal box (owner request of 2026-09-24, TankiVerse parity): a region's `crystal` kind is left out,
		# so it neither draws a zone nor warns about a kind the art does not have. The region keeps its place in the list
		# (its index is the server's `regionIndex`). `crystal_100` is the original server's gold region.
		var types: PackedStringArray = PackedStringArray()
		for bonus_type: String in region.get("types", PackedStringArray()):
			var kind: String = MapThemeDefaults.bonus_kind(bonus_type)
			if kind != BONUS_TYPE_CRYSTAL and not types.has(kind):
				types.append(kind)
		var modes: PackedStringArray = PackedStringArray()
		for mode: String in region.get("modes", PackedStringArray()):
			modes.append(normalize_mode(mode))
		bonus_regions.append({
			"name": String(region.get("name", "")),
			"types": types,
			"modes": modes,
			"parachute": bool(region.get("parachute", false)),
			"free": bool(region.get("free", false)),
			"min": region.get("min", Vector3.ZERO),
			"max": region.get("max", Vector3.ZERO),
			"rotation": region.get("rotation", Vector3.ZERO),
		})
	# A file that names no gold region at all (the corrected wiki maps hold only the four supply kinds) lets every one of its
	# regions drop gold too, as the server does (MapRegistry rule 12): the gold box and the container fall need a place to land.
	var has_gold: bool = false
	for region: Dictionary in bonus_regions:
		has_gold = has_gold or (region["types"] as PackedStringArray).has("gold")
	if not has_gold:
		for region: Dictionary in bonus_regions:
			var kinds: PackedStringArray = region["types"]
			kinds.append("gold")
			region["types"] = kinds


## Drops prop entries the map data places a second time on top of an identical one: same library,
## group, prop name and texture variant, position within DUPLICATE_POSITION_EPSILON and every
## rotation component within DUPLICATE_ROTATION_EPSILON of an entry that was already kept. These are
## authoring leftovers in map.xml (Outer Walls/WTile 1 on garder, subway and polygon, Land Tiles/
## Tile 1x1 on silence and stadium, Industrial Bridge/Bridge 2 on abyss and madness_old …): the two
## copies share every triangle, so the second one only costs a draw call and doubles the overdraw —
## and the shadow and alpha contribution of a blended prop — while sitting exactly on the surface the
## first one draws. The first entry always wins, so the map keeps exactly the same surfaces.
##
## Overlaps that are not exact duplicates are never touched: a different prop at the same place
## (Broken Roof/roof2x2 under Industrial Elements/Container on subway), the same prop with another
## texture variant, or one shifted by more than the epsilon stay as the data has them.
##
## Call it once, after props are final (apply_xml()). Returns
## { "removed": int, "by_prop": { "<library>/<prop>": how many of that prop were dropped } }.
func remove_duplicate_props() -> Dictionary:
	var kept: Array[Dictionary] = []
	# Prop identity -> position cell -> the entries already kept there. Comparing only inside one
	# cell of one identity keeps the pass linear (measured: ~15 ms on the largest map).
	var cells: Dictionary = {}
	var removed_by_prop: Dictionary = {}
	var removed: int = 0
	for prop: Dictionary in props:
		var identity: String = _prop_identity(prop)
		var cell_key: Vector3i = _position_cell(prop.get("position", Vector3.ZERO))
		var by_cell: Dictionary = cells.get(identity, {})
		var cell: Array = by_cell.get(cell_key, [])
		var is_duplicate: bool = false
		for other: Dictionary in cell:
			if _is_same_placement(prop, other):
				is_duplicate = true
				break
		if is_duplicate:
			removed += 1
			var label: String = "%s/%s" % [prop.get("library", ""), prop.get("name", "")]
			removed_by_prop[label] = int(removed_by_prop.get(label, 0)) + 1
			continue
		cell.append(prop)
		by_cell[cell_key] = cell
		cells[identity] = by_cell
		kept.append(prop)
	if removed > 0:
		props = kept
	return { "removed": removed, "by_prop": removed_by_prop }


## What makes two entries the same prop: library, group, prop name and texture variant, compared
## exactly (map.xml spells a repeated entry the same way it spelled the first one).
static func _prop_identity(prop: Dictionary) -> String:
	return "%s|%s|%s|%s" % [prop.get("library", ""), prop.get("group", ""), prop.get("name", ""), prop.get("texture", "")]


## Position snapped to the epsilon grid. Entries in different cells are never compared, so two
## entries whose coordinates straddle a cell boundary by less than the epsilon are both kept — a
## deliberate miss: every duplicate in this data repeats the coordinates bit for bit, and keeping one
## prop too many is harmless.
static func _position_cell(prop_position: Vector3) -> Vector3i:
	return Vector3i(roundi(prop_position.x / DUPLICATE_POSITION_EPSILON),
		roundi(prop_position.y / DUPLICATE_POSITION_EPSILON),
		roundi(prop_position.z / DUPLICATE_POSITION_EPSILON))


## Same prop (identity already guaranteed by the caller) at the same transform within the epsilons.
static func _is_same_placement(prop: Dictionary, other: Dictionary) -> bool:
	var offset: Vector3 = Vector3(prop.get("position", Vector3.ZERO)) - Vector3(other.get("position", Vector3.ZERO))
	if offset.length() > DUPLICATE_POSITION_EPSILON:
		return false
	var turn: Vector3 = (Vector3(prop.get("rotation", Vector3.ZERO)) - Vector3(other.get("rotation", Vector3.ZERO))).abs()
	return maxf(turn.x, maxf(turn.y, turn.z)) <= DUPLICATE_ROTATION_EPSILON


func has_collision_geometry() -> bool:
	return not (collision_planes.is_empty() and collision_boxes.is_empty() and collision_triangles.is_empty())


## The box the map's collision geometry stands in, in GODOT metres, or an empty AABB when the map
## carries none. [param units_to_meters] is the loader's own scale
## ([member MapLoader.units_to_meters]), because everything on this class is still in raw Tanki
## units and in Tanki's Z-up space — the conversion happens when the loader builds the nodes, so a
## caller that reads these arrays directly, as this does, has to do it itself.
##
## What it is for: a caller that has to cover the WHOLE map rather than the part of it a player
## happens to be standing on — [AutumnLeaves] sizes its leaf fall from this.
##
## Deliberately generous rather than exact. A plane's rotation is not applied: each one is taken as
## a square of its longer side, so a plane turned 45° is counted at the size its corners reach
## instead of at the size its edges do. Getting that wrong the other way would leave a strip of the
## map with no leaves falling on it; getting it wrong this way costs a few metres of margin.
func ground_bounds(units_to_meters: float) -> AABB:
	var bounds: AABB = AABB()
	var seeded: bool = false
	for plane: Dictionary in collision_planes:
		# width is the plane's local X and length its local Y, both horizontal once converted.
		var reach: float = maxf(float(plane.get("width", 0.0)), float(plane.get("length", 0.0))) * 0.5 * units_to_meters
		var centre: Vector3 = TankiSpace.to_godot_vector(plane.get("position", Vector3.ZERO)) * units_to_meters
		var span: AABB = AABB(centre - Vector3(reach, 0.0, reach), Vector3(reach * 2.0, 0.0, reach * 2.0))
		bounds = span if not seeded else bounds.merge(span)
		seeded = true
	for box: Dictionary in collision_boxes:
		var centre: Vector3 = TankiSpace.to_godot_vector(box.get("position", Vector3.ZERO)) * units_to_meters
		var half: Vector3 = TankiSpace.to_godot_size(box.get("size", Vector3.ZERO)) * 0.5 * units_to_meters
		var reach: float = maxf(half.x, half.z)
		var span: AABB = AABB(centre - Vector3(reach, half.y, reach),
			Vector3(reach * 2.0, half.y * 2.0, reach * 2.0))
		bounds = span if not seeded else bounds.merge(span)
		seeded = true
	return bounds if seeded else AABB()


## Library names used by props, in first-use order.
func get_library_names() -> PackedStringArray:
	var names: PackedStringArray = PackedStringArray()
	var seen: Dictionary = {}
	for prop: Dictionary in props:
		var library: String = prop.get("library", "")
		if not library.is_empty() and not seen.has(library.to_lower()):
			seen[library.to_lower()] = true
			names.append(library)
	return names


func is_winter() -> bool:
	return map_theme.to_lower().begins_with("winter")


## What this map's ground is: [constant SnowSurface.SURFACE_SNOW] or [constant SnowSurface.SURFACE_NONE]. The map's own
## data decides, so the headless bot worker (which loads the map but never learns the battle's look) resolves it too:
## `<map-settings surface="snow|none">` (trimmed, lower-cased) when present, else snow on a winter map (day and night alike).
## Anything else the attribute says falls back to the theme rule.
func surface() -> StringName:
	var word: String = String(xml_settings.get("surface", "")).strip_edges().to_lower()
	if word == String(SnowSurface.SURFACE_SNOW):
		return SnowSurface.SURFACE_SNOW
	if word == String(SnowSurface.SURFACE_NONE):
		return SnowSurface.SURFACE_NONE
	return SnowSurface.SURFACE_SNOW if is_winter() else SnowSurface.SURFACE_NONE


## Game-mode spellings → DM, TDM, CTF, CP ("dom" is an older name for control points).
static func normalize_mode(mode: String) -> String:
	var upper: String = mode.strip_edges().to_upper()
	return "CP" if upper == "DOM" else upper


## {x, y, z} object, [x, y, z] array or a single number (taken as Z).
static func read_vector(value: Variant, fallback: Vector3) -> Vector3:
	if value is Dictionary:
		var vector: Dictionary = value
		return Vector3(_number(vector.get("x"), 0.0), _number(vector.get("y"), 0.0), _number(vector.get("z"), 0.0))
	if value is Array and (value as Array).size() >= 3:
		var items: Array = value
		return Vector3(_number(items[0], 0.0), _number(items[1], 0.0), _number(items[2], 0.0))
	if value is float or value is int:
		return Vector3(0.0, 0.0, float(value))
	return fallback


static func read_rotation(value: Variant) -> Vector3:
	return read_vector(value, Vector3.ZERO)


static func _number(value: Variant, fallback: float) -> float:
	if value is float or value is int:
		return float(value)
	if value is String and (value as String).is_valid_float():
		return (value as String).to_float()
	return fallback

