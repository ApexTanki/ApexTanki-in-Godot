class_name ResistanceModules
extends RefCounted
## Protection modules (Tanki Online 2018, owner request of 2026-10-25: "use 2018 system in my game"): the ONE place that
## knows which module protects against which weapon and which icon stands for that weapon. The garage (the Protection tab,
## its cards and information panel, [GarageResistanceSlots]) and the battle's user titles ([BattleUserTitles], 2018
## `UserTitle.setResistance`) all read it.
##
## Server contract (docs/GARAGE_SPEC.md "Protection modules"): catalog items of category [constant CATEGORY], M0..M4 with
## `properties: [{property: "<WEAPON>_RESISTANCE", value: percent}]`; GarageState `resistances: [id | null] × 3`; a battle
## loadout's `resistances: "module_fox:2,module_dolphin:4"` (omitted when none or when the battle's Protection is off).
## Everything here is pure and tolerant of {} / missing keys / nulls.

## Off for release 1.1.4b (owner request of 2026-10-28: "the VDS without protection modules"): the Protection tab is hidden
## and the create form's Protection row is "not functional yet". The server's switch is GarageCatalog.ProtectionModulesEnabled;
## turn both on together.
const ENABLED: bool = false

const CATEGORY: String = "resistance"
## The three slots of GarageState.resistances.
const SLOT_COUNT: int = 3
## Highest module modification (protection 10 / 15 / 25 / 35 / 50 %).
const MAX_LEVEL: int = 4
## A module's own card picture, one per modification (M4 has its own, unlike turrets and hulls: no TankModel.art_level).
const CARD_PATH: String = "res://assets/classic_garage/%s_m%d.png"
## The 2018 resistance icons (32 x 32, `ItemInfoPanel` bitmaps) live with the other legacy art.
const ICON_PATH: String = "res://assets/legacy/%s.png"

## Module id -> the weapon it protects against (a turret id, "mine" for the mine supply).
const MODULE_WEAPONS: Dictionary[String, String] = {
	"module_fox": "firebird",
	"module_badger": "freeze",
	"module_ocelot": "isida",
	"module_wolf": "hammer",
	"module_panther": "twins",
	"module_lion": "ricochet",
	"module_dolphin": "smoky",
	"module_orka": "striker",
	"module_shark": "vulcan",
	"module_grizzly": "thunder",
	"module_falcon": "railgun",
	"module_eagle": "shaft",
	"module_spider": "mine",
}
## Weapon -> its 2018 resistance icon (a file of assets/legacy, without ".png"). Hammer and striker are drawn by another
## session and may be missing: [method weapon_icon] then answers null.
const WEAPON_ICONS: Dictionary[String, String] = {
	"firebird": "alternativa.tanks.gui.ItemInfoPanel_bitmapFireResistance",
	"freeze": "alternativa.tanks.gui.ItemInfoPanel_bitmapFreezeResistance",
	"isida": "alternativa.tanks.gui.ItemInfoPanel_bitmapVampireResistance",
	"twins": "alternativa.tanks.gui.ItemInfoPanel_bitmapPlasmaResistance",
	"ricochet": "alternativa.tanks.gui.ItemInfoPanel_bitmapRicochetResistance",
	"smoky": "alternativa.tanks.gui.ItemInfoPanel_bitmapMechResistance",
	"vulcan": "alternativa.tanks.gui.ItemInfoPanel_bitmapVulcanResistance",
	"thunder": "alternativa.tanks.gui.ItemInfoPanel_bitmapThunderResistance",
	"railgun": "alternativa.tanks.gui.ItemInfoPanel_bitmapRailResistance",
	"mine": "alternativa.tanks.gui.ItemInfoPanel_bitmapMineResistance",
	"shaft": "alternativa.tanks.gui.ItemInfoPanel_shaftResistance",
	"hammer": "alternativa.tanks.gui.ItemInfoPanel_bitmapHammerResistance",
	"striker": "alternativa.tanks.gui.ItemInfoPanel_bitmapStrikerResistance",
}
## The server's property key (`modifications[n].properties[].property`) -> the weapon.
const PROPERTY_WEAPONS: Dictionary[String, String] = {
	"FIREBIRD_RESISTANCE": "firebird",
	"FREEZE_RESISTANCE": "freeze",
	"ISIS_RESISTANCE": "isida",
	"SHOTGUN_RESISTANCE": "hammer",
	"TWINS_RESISTANCE": "twins",
	"RICOCHET_RESISTANCE": "ricochet",
	"SMOKY_RESISTANCE": "smoky",
	"ROCKET_LAUNCHER_RESISTANCE": "striker",
	"MACHINE_GUN_RESISTANCE": "vulcan",
	"THUNDER_RESISTANCE": "thunder",
	"RAILGUN_RESISTANCE": "railgun",
	"SHAFT_RESISTANCE": "shaft",
	"MINE_RESISTANCE": "mine",
}
## The suffix every resistance property key carries.
const PROPERTY_SUFFIX: String = "_RESISTANCE"

## Path -> Texture2D (or null for a file that is not in the project), so a missing icon is looked up once.
static var _textures: Dictionary = {}


## True for a catalog item of the Protection tab.
static func is_module(item: Dictionary) -> bool:
	var category: Variant = item.get("category")
	return (category is String or category is StringName) and String(category).strip_edges().to_lower() == CATEGORY


## The weapon [param module_id] protects against, "" for an unknown id.
static func weapon_of(module_id: String) -> String:
	return MODULE_WEAPONS.get(module_id, "")


## True for a server property key of a module ("SMOKY_RESISTANCE", …).
static func is_resistance_property(property: String) -> bool:
	return property.ends_with(PROPERTY_SUFFIX)


## The 32 x 32 icon of [param weapon], null when unknown or not in the project (no warning: two are still being drawn).
static func weapon_icon(weapon: String) -> Texture2D:
	var symbol: String = WEAPON_ICONS.get(weapon, "")
	return _texture(ICON_PATH % symbol) if not symbol.is_empty() else null


## The icon of the weapon [param module_id] protects against (null when there is none).
static func module_icon(module_id: String) -> Texture2D:
	return weapon_icon(weapon_of(module_id))


## The icon of a server property key (the modification table's column glyph), null when unknown.
static func property_icon(property: String) -> Texture2D:
	return weapon_icon(PROPERTY_WEAPONS.get(property, ""))


## The card picture of [param module_id] at [param level] (classic_garage, generated per modification), else the weapon's
## icon, else null. [param level] is clamped to M0..M4; M4 is NOT mapped to M3 (modules have their own M4 card).
static func card_texture(module_id: String, level: int) -> Texture2D:
	if module_id.is_empty() or not module_id.is_valid_filename():
		return null
	var card: Texture2D = _texture(CARD_PATH % [module_id, clampi(level, 0, MAX_LEVEL)])
	return card if card != null else module_icon(module_id)


## The weapon's name in [param locale]: the catalog entry of the same id (the turret, or the mine supply), else the id
## capitalised.
static func weapon_name(weapon: String, catalog: Array, locale: String) -> String:
	for entry: Variant in catalog:
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == weapon:
			var localized: String = GarageFormat.localized((entry as Dictionary).get("name"), locale).strip_edges()
			if not localized.is_empty():
				return localized
	return weapon.capitalize()


## GarageState.resistances as exactly [constant SLOT_COUNT] ids, "" for an empty slot (or anything that is not an id).
static func slots(state: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	result.resize(SLOT_COUNT)
	var listed: Variant = state.get("resistances")
	if listed is Array:
		for index: int in mini((listed as Array).size(), SLOT_COUNT):
			var value: Variant = (listed as Array)[index]
			if value is String or value is StringName:
				result[index] = String(value)
	return result


## The slot [param module_id] sits in, -1 when it is in none.
static func slot_of(state: Dictionary, module_id: String) -> int:
	if module_id.is_empty():
		return -1
	return slots(state).find(module_id)


## The leftmost empty slot, -1 when all are filled.
static func first_free_slot(state: Dictionary) -> int:
	return slots(state).find("")


## The module ids of a battle loadout's `resistances` text ("module_fox:2,module_dolphin:4"), in order, unknown or
## malformed entries left out; [] for "" or a value that is not text.
static func parse_loadout(value: Variant) -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	if not (value is String or value is StringName):
		return ids
	for entry: String in String(value).split(",", false):
		var module_id: String = entry.get_slice(":", 0).strip_edges()
		if MODULE_WEAPONS.has(module_id) and not ids.has(module_id):
			ids.append(module_id)
	return ids


## The protection percent [param modification] gives (its first resistance property's value), -1 without one.
static func protection_percent(modification: Dictionary) -> int:
	var properties: Variant = modification.get("properties")
	if properties is Array:
		for entry: Variant in properties:
			if entry is Dictionary and is_resistance_property(str((entry as Dictionary).get("property", ""))):
				var value: Variant = (entry as Dictionary).get("value")
				if value is int or value is float:
					return int(value)
	var stats: Variant = modification.get("stats")
	if stats is Dictionary:
		var percent: Variant = (stats as Dictionary).get("resistance")
		if percent is int or percent is float:
			return int(percent)
	return -1


static func _texture(path: String) -> Texture2D:
	if _textures.has(path):
		return _textures[path]
	var texture: Texture2D = load(path) as Texture2D if ResourceLoader.exists(path) else null
	_textures[path] = texture
	return texture
