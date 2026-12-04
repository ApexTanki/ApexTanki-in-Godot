class_name BattleSettingsTable
extends RefCounted
## The create form's per-mode settings, in one table (owner request of 2026-09-24: "rewrite the settings section …
## use dropdowns to select settings", docs/BATTLE_SPEC.md §8.1 / §8.8; restyled on 2026-10-10 as the screenshot's panel of
## check boxes with two tree groups, Bonus boxes and Features — [BattleSettingsPanel] builds it). The panel builds one
## switch per row from this table, shows the rows the selected mode offers and fills `battle.create` from it; the details
## panel prints the same captions and values from a battle record ([method summary]). Nothing else holds the list of settings.
## The rows below are still On / Off; the `items` of each are what [method item_text] and the summary print.
##
## 2026-10-10: Features became a group of its own (Flashbang — NOT FUNCTIONAL yet, the game has no flashbang — and
## Overdrive); Bonus boxes gained its four crate kinds (see GROUP_BONUS_BOXES below). 2026-10-15: the smoke grenade, and
## with it the Smoke row (wire `smoke`), was removed from the game; a Features group of two is what is left.
##
## The owner's table, in its order (DM | TDM | CTF | CP):
##   Rearm            On / Off                       every mode      wire equipmentChange
##   Bonus boxes      On / Off                       every mode      wire bonuses
##   Supplies         On / Off                       every mode      wire proBattle, INVERTED (Supplies Off = PRO)
##   Goldboxes        On / Off                       every mode      wire goldDropZones
##   Protection       On / Off                       every mode      wire protection      (protection modules, 2026-10-25)
##   Autobalance      On / Off                       TDM, CTF, CP    wire autoBalance
##   Friendly fire    On / Off                       TDM, CTF, CP    wire friendlyFire
##   Domination mode  On / Off                       CTF only        wire dominationMode  — NOT FUNCTIONAL yet
## TDM and CP carry the same rows; CTF carries TDM's plus Domination mode. The wire names are the ones the server already
## read before the drop-downs (equipmentChange, proBattle, bonuses, autoBalance, friendlyFire), so every older tool keeps
## working; the four new ones are PROTOCOL.md → battle.create's. Two rows changed with the 0.2.3 hotfix (docs/HOTFIX_0_2_3.md,
## 2026-09-30): Goldboxes was a "Dropzones Off / Dropzones On" row and is a plain On / Off now, Off meaning no gold box at all.
## DROP_ZONES below, the first one's old two-item list, is no longer used by any row.
##
## Per row: `default` is what the drop-down starts on in a mode that offers it — the form's defaults before this rewrite
## (Rearm and Autobalance on, Friendly fire off: CreateBattleForm.as:389-390, :453-454; no PRO, so Supplies On and Bonus
## boxes On: :534-545) and, for the new rows, the behaviour the game had before them (a gold box dropping);
## Protection starts On (the server's default since the protection modules of 2026-10-25: Off leaves every module out of
## the battle); Domination mode starts Off (ASSUMPTION). `outside` is the value SENT when the selected mode does
## not offer the row — never the hidden drop-down's selection, so a choice made under another mode cannot leak into this
## one (the server normalises the same way again, BattleSettings.Resolve). `functional: false` marks the rows that
## are stored with the battle but change nothing in the game yet (Flashbang, Domination mode).

const MODE_DM: String = "DM"
const ALL_MODES: Array[String] = ["DM", "TDM", "CTF", "CP"]
const TEAM_MODES: Array[String] = ["TDM", "CTF", "CP"]

## The two items of an On / Off drop-down, in the owner's order: the text is a translation key, the value what it means.
const ON_OFF: Array[Dictionary] = [
	{"text": "CREATE_SETTING_ON", "value": true},
	{"text": "CREATE_SETTING_OFF", "value": false},
]
## Goldboxes lists its two items the other way round, as the owner's table does.
const DROP_ZONES: Array[Dictionary] = [
	{"text": "CREATE_GOLD_DROPZONES_OFF", "value": false},
	{"text": "CREATE_GOLD_DROPZONES_ON", "value": true},
]

## The rows in the form's order (see the class doc). `id` is the name tools and checks use, `label` the caption's
## translation key, `key` the battle.create field and the Battle record's, `icon` the pictogram the check box shows while it
## is on (a [ClassicTankCheckBox] `check_type`: 1 crosshair, 2 lock, 3 balance, 4 check mark, 5 flag, 7 parachute).
## `group` names the group a row is a check box of ([constant GROUP_FEATURES]); the Bonus boxes row is the parent of the crate
## kinds ([constant BONUS_KINDS]) and is that group itself.
const ROWS: Array[Dictionary] = [
	{"id": "rearm", "label": "CREATE_REARM", "key": "equipmentChange", "modes": ALL_MODES, "default": true,
		"icon": 4, "items": ON_OFF},
	{"id": "bonus_boxes", "label": "CREATE_BONUS_BOXES", "key": "bonuses", "modes": ALL_MODES, "default": true,
		"icon": 7, "items": ON_OFF},
	{"id": "supplies", "label": "CREATE_SUPPLIES", "key": "proBattle", "invert": true, "modes": ALL_MODES,
		"default": true, "icon": 4, "items": ON_OFF},
	{"id": "gold_boxes", "label": "CREATE_GOLDBOXES", "key": "goldDropZones", "modes": ALL_MODES, "default": true,
		"icon": 7, "items": ON_OFF},
	# On and working while the protection modules are switched on; Off and "not functional yet" while they are off (1.1.4b).
	{"id": "protection", "label": "CREATE_PROTECTION", "key": "protection", "modes": ALL_MODES,
		"default": ResistanceModules.ENABLED, "functional": ResistanceModules.ENABLED, "icon": 2, "items": ON_OFF},
	{"id": "flashbang", "label": "CREATE_FLASHBANG", "key": "flashbang", "modes": ALL_MODES, "default": true,
		"outside": false, "functional": false, "group": "features", "icon": 4, "items": ON_OFF},
	{"id": "overdrive", "label": "CREATE_OVERDRIVE", "key": "overdrive", "modes": ALL_MODES, "default": true,
		"outside": false, "group": "features", "icon": 4, "items": ON_OFF},
	{"id": "autobalance", "label": "CREATE_AUTOBALANCE", "key": "autoBalance", "modes": TEAM_MODES, "default": true,
		"outside": false, "icon": 3, "items": ON_OFF},
	{"id": "friendly_fire", "label": "CREATE_FRIENDLY_FIRE", "key": "friendlyFire", "modes": TEAM_MODES,
		"default": false, "outside": false, "icon": 1, "items": ON_OFF},
	{"id": "domination", "label": "CREATE_DOMINATION", "key": "dominationMode", "modes": ["CTF"], "default": false,
		"outside": false, "functional": false, "icon": 5, "items": ON_OFF},
]

## THE TWO GROUPS (owner request of 2026-10-10): a parent switch over check boxes of its own, drawn as the screenshot's tree
## (the children hang off a line under the parent and show while it is on). Both follow one rule — the player may untick any
## child, and when the last one goes the parent switches itself Off; switching the parent On again with every child unticked
## ticks them all. Bonus boxes' children are the supply crates the server rolls (BonusKinds in BattleSettings); its parent is the
## `bonuses` row. Features' children are two ordinary rows (`group` "features"); its parent has no wire field — on the wire it
## is the two flags, and "Features Off" is both false.
const GROUP_BONUS_BOXES: String = "bonus_boxes"
const GROUP_FEATURES: String = "features"
const FEATURES_LABEL_KEY: String = "CREATE_FEATURES"
const FEATURES_ICON: int = 4
## The wire field that carries the ticked crate kinds, a list of BONUS_KINDS' `kind`s.
const BONUS_KINDS_KEY: String = "bonusKinds"
## The four crates of the Bonus boxes group, in the form's order: `kind` is the server's name for it (BonusKinds), `id` what tools
## and checks call it. Repair kit, double armor, double damage and double speed (the server's nitro crate); the gold box is the
## Goldboxes row's, not one of them.
const BONUS_KINDS: Array[Dictionary] = [
	{"id": "bonus_repair_kit", "kind": "health", "label": "CREATE_BONUS_REPAIR_KIT", "icon": 4},
	{"id": "bonus_double_armor", "kind": "double_armor", "label": "CREATE_BONUS_DOUBLE_ARMOR", "icon": 4},
	{"id": "bonus_double_damage", "kind": "double_damage", "label": "CREATE_BONUS_DOUBLE_DAMAGE", "icon": 4},
	{"id": "bonus_double_speed", "kind": "nitro", "label": "CREATE_BONUS_DOUBLE_SPEED", "icon": 4},
]

## The panel's two columns, top to bottom (the screenshot's left column of switches and right column with the format combo on
## top). Row ids, plus [constant GROUP_FEATURES] and [constant FORMAT_ID]; a row the selected mode does not offer is skipped.
const LEFT_COLUMN: Array[String] = ["rearm", "bonus_boxes", "supplies", "autobalance", "friendly_fire"]
const RIGHT_COLUMN: Array[String] = ["format", "gold_boxes", "features", "protection", "domination"]
const FORMAT_ID: String = "format"

## The format combo's five items in the reference's order, type 0..4 (CreateBattleForm.as:478-503), each with the wire code the
## server reads (PROTOCOL.md → battle.create `format`). The reference labels are English literals in every language (no locale
## key; neither locale/ru/Text.as nor the decompiled original names a format), so the Russian "Без формата" and "Паркур" in
## strings.csv are ASSUMPTIONS; XP/BP, XP and BP stay as they are.
const FORMAT_ITEMS: Array[Dictionary] = [
	{"code": "NONE", "label": "CREATE_FORMAT_NONE"},
	{"code": "XP_BP", "label": "CREATE_FORMAT_XP_BP"},
	{"code": "XP", "label": "CREATE_FORMAT_XP"},
	{"code": "BP", "label": "CREATE_FORMAT_BP"},
	{"code": "PARKOUR", "label": "CREATE_FORMAT_PARKOUR"},
]

## The caption mark of a row that is not functional yet, and the note that explains it under the section.
const INACTIVE_MARK: String = " *"
const INACTIVE_NOTE_KEY: String = "CREATE_SETTING_INACTIVE_NOTE"
const INACTIVE_HINT_KEY: String = "CREATE_SETTING_INACTIVE_HINT"
## What the details panel prints after the value of such a row.
const INACTIVE_SUFFIX_KEY: String = "CREATE_SETTING_INACTIVE_MARK"
## The details panel's "Caption: Value" line.
const SUMMARY_LINE_FORMAT: String = "%s: %s"
const FORMAT_LABEL_KEY: String = "CREATE_FORMAT"


## The row whose id is [param id], or {} for an unknown id.
static func row(id: String) -> Dictionary:
	for entry: Dictionary in ROWS:
		if str(entry["id"]) == id:
			return entry
	return {}


## Every row id, in the form's order.
static func ids() -> Array[String]:
	var result: Array[String] = []
	for entry: Dictionary in ROWS:
		result.append(str(entry["id"]))
	return result


## Whether [param mode] ("DM", "TDM", "CTF", "CP") offers [param entry].
static func applies(entry: Dictionary, mode: String) -> bool:
	return (entry.get("modes", []) as Array).has(mode)


## The ids of the rows [param mode] offers, in the form's order — the owner's table read down one column.
static func ids_for_mode(mode: String) -> Array[String]:
	var result: Array[String] = []
	for entry: Dictionary in ROWS:
		if applies(entry, mode):
			result.append(str(entry["id"]))
	return result


## Whether [param entry] does something in the game (false for Flashbang and Domination mode, stored only).
static func is_functional(entry: Dictionary) -> bool:
	return bool(entry.get("functional", true))


## What goes on the wire for [param entry] when its drop-down says [param selected] and the mode is [param mode]: the
## row's `outside` value when the mode does not offer it (never the hidden selection), inverted for Supplies (its wire
## field is proBattle, "No-supplies").
static func wire_value(entry: Dictionary, selected: bool, mode: String) -> bool:
	var value: bool = selected if applies(entry, mode) else bool(entry.get("outside", entry.get("default", false)))
	return not value if bool(entry.get("invert", false)) else value


## What the drop-down of [param entry] would say for the Battle record [param battle] — Supplies read back from
## proBattle — with the row's default for a record that predates the field.
static func record_value(entry: Dictionary, battle: Dictionary) -> bool:
	var fallback: bool = bool(entry.get("default", false))
	if bool(entry.get("invert", false)):
		fallback = not fallback
	var raw: Variant = battle.get(str(entry["key"]), fallback)
	var value: bool = raw if raw is bool else fallback
	return not value if bool(entry.get("invert", false)) else value


## The translated text of the item of [param entry] whose value is [param value].
static func item_text(entry: Dictionary, value: bool) -> String:
	for item: Dictionary in entry.get("items", []):
		if bool(item["value"]) == value:
			return str(TranslationServer.translate(str(item["text"])))
	return ""


## The ids of the rows that are check boxes of the group [param group] (GROUP_FEATURES), in table order.
static func ids_in_group(group: String) -> Array[String]:
	var result: Array[String] = []
	for entry: Dictionary in ROWS:
		if str(entry.get("group", "")) == group:
			result.append(str(entry["id"]))
	return result


## The crate kinds a Battle record lets drop, in BONUS_KINDS' order — all four for a record without the field (an older
## server), none for one whose Bonus boxes are Off.
static func record_bonus_kinds(battle: Dictionary) -> Array[String]:
	var result: Array[String] = []
	var raw: Variant = battle.get(BONUS_KINDS_KEY)
	var bonuses_raw: Variant = battle.get("bonuses", true)
	if bonuses_raw is bool and not bonuses_raw:
		return result
	for entry: Dictionary in BONUS_KINDS:
		if not (raw is Array) or (raw as Array).has(str(entry["kind"])):
			result.append(str(entry["kind"]))
	return result


## "Repair kit, Double armor" for the kinds [param kinds] (BONUS_KINDS' `kind`s), in the form's order.
static func bonus_kinds_text(kinds: Array[String]) -> String:
	var names: PackedStringArray = PackedStringArray()
	for entry: Dictionary in BONUS_KINDS:
		if kinds.has(str(entry["kind"])):
			names.append(str(TranslationServer.translate(str(entry["label"]))))
	return ", ".join(names)


## The battle's settings as the create form showed them, one "Caption: Value" line per row its mode offers, then the
## format — what the details panel adds to its tooltip, so the lobby and the form speak the same words. A row that is not
## functional yet says so after its value. Bonus boxes names its crates when it lets only some of them drop. Empty for a record
## without a mode.
static func summary(battle: Dictionary, format_text: String = "") -> String:
	var mode: Variant = battle.get("mode", "")
	if not (mode is String) or str(mode).is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	for entry: Dictionary in ROWS:
		if not applies(entry, str(mode).to_upper()):
			continue
		var value: String = item_text(entry, record_value(entry, battle))
		if str(entry["id"]) == GROUP_BONUS_BOXES and record_value(entry, battle):
			var kinds: Array[String] = record_bonus_kinds(battle)
			if kinds.size() < BONUS_KINDS.size():
				value += ": " + bonus_kinds_text(kinds)
		if not is_functional(entry):
			value += " " + str(TranslationServer.translate(INACTIVE_SUFFIX_KEY))
		lines.append(SUMMARY_LINE_FORMAT % [str(TranslationServer.translate(str(entry["label"]))), value])
	if not format_text.is_empty():
		lines.append(SUMMARY_LINE_FORMAT % [str(TranslationServer.translate(FORMAT_LABEL_KEY)), format_text])
	return "\n".join(lines)
