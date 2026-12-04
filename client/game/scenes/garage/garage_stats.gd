class_name GarageStats
extends RefCounted
## Static description of the information panel's modification table (docs/GARAGE_SPEC.md §3 "Helpers"): the RSC client's
## ModTable (RSCD alternativa/tanks/gui/ModTable.as, ModInfoRow.as, ItemPropertyIcon.as), drawn by [GarageModTable].
## Everything is pure and tolerant of {} / missing keys / JSON floats.
##
## THE 16 RSC ITEMS (the nine RSC turrets and the seven hulls) draw the server's `properties` of every modification
## (`modifications[n].properties`: [{property, value, to?}], the RSC garage table of W/ and H/<file>.json). Which properties,
## their order (the Nijazote sort index, ties in RSC JSON order) and their factors (HULL_POWER = HULL_ACCELERATION × 100) are
## the server's; the client prints each value as AS3 `String(Number)` (RSCD alternativa/tanks/model/item/upgradable/
## calculators/GaragePropertyCalculator.as:95-98), a DAMAGE range as "from-to" (RangePropertyCalculator.as:26-29), pads a
## column as ModTable.correctNonintegralValues (ModTable.as:81-122) and shows the property's RSC glyph
## ([constant PROPERTY_GLYPHS], assets/rsc/garage).
##
## HAMMER, VULCAN AND THE STRIKER (not in RSC, owner decision 1) keep their columns ([constant TURRET_COLUMNS]), read from
## the modification's `stats` (the vulcan's dps and overheat from GarageCatalog.Display.g.cs). A column is a Dictionary:
##   key       String  stable id ("damage", "dps", "reload", …)
##   icon      String  icon key: its glyph is [constant COLUMN_GLYPHS] ([method glyph_texture])
##   kind      String  "range" | "float2" | "float1" | "int"
##   fields    Array   stat keys read from GarageItem.modifications[n].stats

const CATEGORY_TURRET: String = "turret"
const CATEGORY_HULL: String = "hull"
const CATEGORY_PAINT: String = "paint"
const CATEGORY_SUPPLY: String = "supply"
## Protection modules (owner request of 2026-10-25): M0..M4 like a turret, one RSC-style property each (`<WEAPON>_RESISTANCE`).
const CATEGORY_RESISTANCE: String = "resistance"

const KIND_RANGE: String = "range"
const KIND_FLOAT2: String = "float2"
const KIND_FLOAT1: String = "float1"
const KIND_INT: String = "int"

## Shown when a stat is missing or not numeric.
const MISSING_VALUE: String = "—"
## Separator of the "min-max" range: the original's plain hyphen (RangePropertyCalculator.getValue).
const RANGE_SEPARATOR: String = "-"

## The RSC table art (assets/rsc/garage/README.md).
const RSC_ART_PATH: String = "res://assets/rsc/garage/%s.png"
## ItemGarageProperty -> its RSC glyph (29 x 29, drawn on the backIconClass square at (1, 1), ItemPropertyIcon.as:21-28):
## the third argument of each `gep` / `wymedar` call of Nijazote.zamacora (RSCD alternativa/tanks/service/itempropertyparams/
## Nijazote.as:49-82), the ItemInfoPanelBitmaps member it names (ItemInfoPanelBitmaps.as:13-171).
const PROPERTY_GLYPHS: Dictionary = {
	"HULL_ARMOR": "ItemInfoPanelBitmaps_bitmapArmor",
	"HULL_SPEED": "ItemInfoPanelBitmaps_bitmapSpeed",
	"HULL_TURN_SPEED": "ItemInfoPanelBitmaps_bitmapTurnSpeed",
	"HULL_MASS": "ItemInfoPanelBitmaps_bitmapHullMass",
	"HULL_POWER": "ItemInfoPanelBitmaps_bitmapHullPower",
	"DAMAGE": "ItemInfoPanelBitmaps_bitmapArmorWear",
	"DAMAGE_PER_SECOND": "ItemInfoPanelBitmaps_bitmapArmorWear",
	"ISIS_HEALING_PER_SECOND": "ItemInfoPanelBitmaps_bitmapHealRate",
	"ISIS_DAMAGE": "ItemInfoPanelBitmaps_bitmapVampireRate",
	"ISIS_SELF_HEALING_PERCENT": "ItemInfoPanelBitmaps_selfMedicationPercentClass",
	"WEAPON_CHARGE_RATE": "ItemInfoPanelBitmaps_bitmapRateOfFire",
	"AIMING_MODE_DAMAGE": "ItemInfoPanelBitmaps_shaftDamageClass",
	"TURRET_TURN_SPEED": "ItemInfoPanelBitmaps_bitmapTurretRotationRate",
	"SHOT_RANGE": "ItemInfoPanelBitmaps_bitmapRange",
	"WEAPON_MIN_DAMAGE_PERCENT": "ItemInfoPanelBitmaps_minDamagePercentClass",
	"WEAPON_IMPACT_FORCE": "ItemInfoPanelBitmaps_impactForceClass",
	"WEAPON_WEAKENING_COEFF": "ItemInfoPanelBitmaps_piercingCoeffClass",
	"CRITICAL_HIT_CHANCE": "ItemInfoPanelBitmaps_percentClass",
	"CRITICAL_HIT_DAMAGE": "ItemInfoPanelBitmaps_smokyCritClass",
	"FIRE_DAMAGE": "ItemInfoPanelBitmaps_firebirdClass",
}
## A column's icon key -> its glyph: the RSC picture of the same property, and for the striker's shell speed (RSC has no such
## property) DEST's legacy glyph (decision 2: keep DEST where RSC has no asset).
const COLUMN_GLYPHS: Dictionary = {
	"damage": "res://assets/rsc/garage/ItemInfoPanelBitmaps_bitmapArmorWear.png",
	"impact": "res://assets/rsc/garage/ItemInfoPanelBitmaps_impactForceClass.png",
	"reload": "res://assets/rsc/garage/ItemInfoPanelBitmaps_bitmapRateOfFire.png",
	"rotation": "res://assets/rsc/garage/ItemInfoPanelBitmaps_bitmapTurretRotationRate.png",
	"range": "res://assets/rsc/garage/ItemInfoPanelBitmaps_bitmapRange.png",
	"shell_speed": "res://assets/legacy/alternativa.tanks.gui.ItemInfoPanelBitmaps_shellSpeedClass.png",
}

## Highest modification level per category: 4 for turret/hull (M4 since the owner's 2026-10-25 progression), 0 for
## everything else.
const MAX_UPGRADE_LEVEL: int = 4

## Column id -> its description (hammer, vulcan and the striker). `kind` fixes the decimals (range / int: whole numbers,
## float1: 1, float2: 2); a float is printed without trailing zeros, and a whole number of a column that has fractions
## elsewhere gets ".0" in pad_columns(), as the original's ModTable.correctNonintegralValues does.
const COLUMN_DEFS: Dictionary = {
	"damage": {"icon": "damage", "kind": KIND_RANGE, "fields": ["damageMin", "damageMax"]},
	# The vulcan's damage per SECOND: the catalog's `damageMin` is per report, `dps` is what the garage lists
	# (GarageCatalog.Display.g.cs).
	"dps": {"icon": "damage", "kind": KIND_INT, "fields": ["dps"]},
	"impact": {"icon": "impact", "kind": KIND_INT, "fields": ["impact"]},
	"reload": {"icon": "reload", "kind": KIND_FLOAT2, "fields": ["reloadSeconds"]},
	# The vulcan's overheat time, which the original lists in the reload's place with the reload's icon.
	"overheat": {"icon": "reload", "kind": KIND_FLOAT2, "fields": ["reloadDisplay"]},
	"rotation": {"icon": "rotation", "kind": KIND_FLOAT1, "fields": ["turnSpeed"]},
	"range": {"icon": "range", "kind": KIND_FLOAT1, "fields": ["range"]},
	"shell_speed": {"icon": "shell_speed", "kind": KIND_INT, "fields": ["shellSpeed"]},
}

## Turret id -> the columns its 2018 garage page lists, in the original's sort order: the three turrets that are not in RSC.
## The 16 RSC items list their `properties` instead, and an item in neither shows no table.
const TURRET_COLUMNS: Dictionary = {
	"hammer": ["damage", "impact", "reload", "rotation", "range"],
	"vulcan": ["dps", "impact", "overheat", "rotation", "range"],
	"striker": ["damage", "impact", "reload", "rotation", "range", "shell_speed"],
}


## Columns of the table for [param category] and, for a turret, [param item_id]: hammer, vulcan and the striker
## ([constant TURRET_COLUMNS]); [] for every other item (an RSC item draws its `properties`, see [method has_rsc_properties]).
static func columns_for(category: String, item_id: String = "") -> Array[Dictionary]:
	var columns: Array[Dictionary] = []
	if category.strip_edges().to_lower() != CATEGORY_TURRET:
		return columns
	var listed: Variant = TURRET_COLUMNS.get(item_id.strip_edges().to_lower())
	if listed is Array:
		for column_id: Variant in listed:
			columns.append(_column(String(column_id)))
	return columns


## True when [param item] carries the RSC table: its first modification has a non-empty `properties` Array.
static func has_rsc_properties(item: Dictionary) -> bool:
	return not _rsc_properties(_first_modification(item)).is_empty()


## The property ids of [param item]'s table, in the server's order (the columns of every row).
static func rsc_property_ids(item: Dictionary) -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for property: Dictionary in _rsc_properties(_first_modification(item)):
		ids.append(str(property.get("property", "")))
	return ids


## The cells of one modification's RSC row, in column order ([method rsc_cell_text] of each property).
static func rsc_row_texts(modification: Dictionary) -> PackedStringArray:
	var texts: PackedStringArray = PackedStringArray()
	for property: Dictionary in _rsc_properties(modification):
		texts.append(rsc_cell_text(property))
	return texts


## One RSC cell: the number of `value`, and "-" + the number of `to` for a range (RangePropertyCalculator.as:26-29:
## `minValue.getValue() + "-" + maxValue.getValue()`), with "%" after a protection module's value. MISSING_VALUE when `value`
## is not a number.
static func rsc_cell_text(property: Dictionary) -> String:
	var value: Variant = _read_number(property, "value")
	if value == null:
		return MISSING_VALUE
	var text: String = rsc_number_text(float(value))
	if property.has("to"):
		var to: Variant = _read_number(property, "to")
		if to != null:
			text += RANGE_SEPARATOR + rsc_number_text(float(to))
	# A protection module's percent (ResistanceModules): "25%", as the 2018 garage printed it.
	if ResistanceModules.is_resistance_property(str(property.get("property", ""))):
		text += "%"
	return text


## AS3 `String(Number)` of a published double (GaragePropertyCalculator.as:95-98): a whole number without decimals ("1500"),
## any other in its shortest decimal form ("7.3", "35.36", "0.56").
static func rsc_number_text(value: float) -> String:
	if value == floorf(value) and absf(value) < 1e15:
		return "%d" % int(value)
	return String.num(value)


## Formats one cell: "50-81", "6.23", "45.3", "18"; MISSING_VALUE when a field is absent. A range whose ends are the same
## number prints once ("540"). Floats are printed without trailing zeros ("1.8", "70"), see pad_columns().
static func format_value(column: Dictionary, stats: Dictionary) -> String:
	var kind: String = str(column.get("kind", ""))
	var fields: Array = []
	var fields_value: Variant = column.get("fields", [])
	if typeof(fields_value) == TYPE_ARRAY:
		fields = fields_value
	if fields.is_empty():
		return MISSING_VALUE

	match kind:
		KIND_RANGE:
			if fields.size() < 2:
				return MISSING_VALUE
			var low: Variant = _read_number(stats, str(fields[0]))
			var high: Variant = _read_number(stats, str(fields[1]))
			if low == null or high == null:
				return MISSING_VALUE
			var low_whole: int = int(round(float(low)))
			var high_whole: int = int(round(float(high)))
			if low_whole == high_whole:
				return "%d" % low_whole
			return "%d%s%d" % [low_whole, RANGE_SEPARATOR, high_whole]
		KIND_FLOAT2:
			var value2: Variant = _read_number(stats, str(fields[0]))
			if value2 == null:
				return MISSING_VALUE
			return _trimmed(float(value2), 2)
		KIND_FLOAT1:
			var value1: Variant = _read_number(stats, str(fields[0]))
			if value1 == null:
				return MISSING_VALUE
			return _trimmed(float(value1), 1)
		KIND_INT:
			var value_int: Variant = _read_number(stats, str(fields[0]))
			if value_int == null:
				return MISSING_VALUE
			return "%d" % int(round(float(value_int)))
		_:
			var value_any: Variant = _read_number(stats, str(fields[0]))
			if value_any == null:
				return MISSING_VALUE
			return str(value_any)


## The original's ModTable.correctNonintegralValues (ModTable.as:81-122): where any cell of a column contains ".", every
## cell of that column without one gets ".0" ("89" next to "103.3" is "89.0"; a range too, as `text += ".0"` does); the
## missing-value dash is never padded. [param rows] is one Array of cell strings per modification row, in column order;
## returns the same shape.
static func pad_columns(rows: Array) -> Array:
	var padded: Array = []
	if rows.is_empty():
		return padded
	var column_count: int = 0
	for row: Variant in rows:
		column_count = maxi(column_count, (row as Array).size())
	var has_fraction: Array[bool] = []
	for column: int in column_count:
		var found: bool = false
		for row: Variant in rows:
			if column < (row as Array).size() and String((row as Array)[column]).contains("."):
				found = true
				break
		has_fraction.append(found)
	for row: Variant in rows:
		var cells: Array = []
		for column: int in (row as Array).size():
			var text: String = String((row as Array)[column])
			var needs_padding: bool = has_fraction[column] and not text.contains(".") and text != MISSING_VALUE
			cells.append(text + ".0" if needs_padding else text)
		padded.append(cells)
	return padded


## The glyph of [param key]: an RSC property id ([constant PROPERTY_GLYPHS]), a module's `<WEAPON>_RESISTANCE` or a column's icon
## key ([constant COLUMN_GLYPHS]); null for a key none of them knows.
static func glyph_texture(key: String) -> Texture2D:
	# A protection module's column: the 2018 resistance icon of its weapon (ResistanceModules, 32 x 32).
	if ResistanceModules.is_resistance_property(key):
		return ResistanceModules.property_icon(key)
	var path: String = ""
	if PROPERTY_GLYPHS.has(key):
		path = RSC_ART_PATH % str(PROPERTY_GLYPHS[key])
	elif COLUMN_GLYPHS.has(key):
		path = str(COLUMN_GLYPHS[key])
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


## 4 for turret / hull / protection module, 0 for paint / supply / anything else.
static func max_level(category: String) -> int:
	match category.strip_edges().to_lower():
		CATEGORY_TURRET, CATEGORY_HULL, CATEGORY_RESISTANCE:
			return MAX_UPGRADE_LEVEL
		_:
			return 0


static func _column(column_id: String) -> Dictionary:
	var def: Dictionary = COLUMN_DEFS[column_id]
	return {
		"key": column_id,
		"icon": str(def["icon"]),
		"kind": str(def["kind"]),
		"fields": Array(def["fields"]),
	}


## The first entry of [param item]'s `modifications` ({} without one).
static func _first_modification(item: Dictionary) -> Dictionary:
	var mods: Variant = item.get("modifications", [])
	if mods is Array and not (mods as Array).is_empty() and (mods as Array)[0] is Dictionary:
		return (mods as Array)[0]
	return {}


## The `properties` entries of [param modification] that are Dictionaries, in order ([] without any).
static func _rsc_properties(modification: Dictionary) -> Array[Dictionary]:
	var properties: Array[Dictionary] = []
	var listed: Variant = modification.get("properties", null)
	if listed is Array:
		for entry: Variant in listed:
			if entry is Dictionary:
				properties.append(entry)
	return properties


## [param value] with at most [param decimals] decimals and no trailing zeros ("1.8", "70", "5.18").
static func _trimmed(value: float, decimals: int) -> String:
	var text: String = "%.*f" % [decimals, value]
	if text.contains("."):
		text = text.rstrip("0").rstrip(".")
	return "0" if text == "-0" or text.is_empty() else text


## A numeric stat as float, or null when missing / non-numeric (JSON null, text, bool…).
static func _read_number(stats: Dictionary, key: String) -> Variant:
	var value: Variant = stats.get(key, null)
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return float(value)
		TYPE_STRING:
			var text_value: String = value
			if text_value.is_valid_float():
				return text_value.to_float()
			return null
		_:
			return null
