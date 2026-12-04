class_name SupplyRules
extends RefCounted
## The supply rules the OFFLINE preview needs, as constants (docs/SUPPLIES_SPEC.md §1.2-§1.3; owner request of
## 2026-09-24: TankiVerse parity). Online the server owns every one of them — it enforces the cooldown table and sends
## the result in `battle.supply.used` ([method BattleScreen._on_event_bus_supply_used]) — so nothing here decides
## anything in a real battle. The offline preview (tools/battle_check.gd, tools/ui_shot.gd) has no server, and builds
## the same `battle.supply.used`-shaped Dictionary from these numbers ([method used_payload]) so the HUD is driven through
## the one path it has. tools/supplies_check.gd asserts this table equals the reference's.
##
## Every number is the reference's; the port's P3 fixes are marked where they apply.

## The six slot ids in slot order (1-based slot = reference `index` = InventoryItemType; GARAGE_SPEC §1 catalog order).
const SLOT_IDS: PackedStringArray = ["repair_kit", "double_armor", "double_damage", "nitro", "mine", "gold"]

## The four supplies that are effects (the server's `battle.effect.*`, reference `getID` 1-4; server-main
## battles/effects/impl/{HealthEffect,ArmorEffect,DamageEffect,NitroEffect}.java).
const EFFECT_IDS: PackedStringArray = ["repair_kit", "double_armor", "double_damage", "nitro"]

## `battle.effect.started.durationMs` per effect, milliseconds — the same for a supply and a crate. The owner's numbers of
## 2026-11-05: the repair kit heals for 2500, double armour / double damage / nitro run 45000 (the reference: 2000 and 60000,
## HealthEffect.java:11-14, ArmorEffect / DamageEffect / NitroEffect). The reference's crate broadcast says 10000 for the
## repair kit (BonusTakeModel.java:85) while the effect itself ends at ≤ 2000 — a defect not copied (P3, SUPPLIES_SPEC D25).
const EFFECT_DURATION_MS: Dictionary = {
	"repair_kit": 2500,
	"double_armor": 45000,
	"double_damage": 45000,
	"nitro": 45000,
}
## How long a timed supply stays locked after its effect ran out (owner request of 2026-11-05): its own cooldown is the
## effect's time plus this, so it opens 60 s after the use.
const TIMED_COOLDOWN_AFTER_EFFECT_MS: int = 15000

## The effect time the LOCAL slot shows after a use (`battle.supply.used.effectMs`): the `enable_effect` duration, except
## the repair kit and the mine, which the reference slot draws for 2000 ms (the mine 100 ms in PARKOUR) —
## `ServerInventoryModel.enableEffect`, client-main logic/server/models/inventory/ServerInventoryModel.as:128-148. The
## gold box has no effect (0).
const SLOT_EFFECT_MS: Dictionary = {
	"repair_kit": 2500,
	"double_armor": 45000,
	"double_damage": 45000,
	"nitro": 45000,
	"mine": 2000,
	"gold": 0,
}
## The mine's slot effect in a PARKOUR battle (ServerInventoryModel.as:139-141).
const PARKOUR_MINE_EFFECT_MS: int = 100

## The cooldown table, `ServerInventoryModel.activateItem` (ServerInventoryModel.as:85-118): used id →
## `[[own id, ms], [dependent id, ms], …]`, the own cooldown first. The mine's missing `break` (:110-117) also started
## the gold slot's 1000 ms — a defect not copied (P3, MINES_SPEC D6). No cooldowns at all in PARKOUR (:82-84). The three timed
## supplies' own cooldown is 45000 + 15000 = 60000 (owner request of 2026-11-05; the reference's was 15000).
const COOLDOWNS: Dictionary = {
	"repair_kit": [["repair_kit", 30000], ["mine", 15000], ["double_armor", 15000], ["double_damage", 15000]],
	"double_armor": [["double_armor", 60000], ["double_damage", 30000], ["nitro", 15000]],
	"double_damage": [["double_damage", 60000], ["double_armor", 30000], ["nitro", 15000]],
	"nitro": [["nitro", 60000], ["double_armor", 15000], ["double_damage", 15000]],
	"mine": [["mine", 30000], ["double_armor", 15000], ["double_damage", 15000], ["repair_kit", 15000]],
	"gold": [["gold", 1000]],
}

## Repair kit heal: 200 hull-HP per second (owner request of 2026-11-05), as 20 every 100 ms, at most 25 ticks (= 500 restored,
## the 2.5 s of the effect) per effect life — HealthEffect.java:24-46. Offline only; online the server's `battle.healed` ticks
## carry it.
const REPAIR_TICK_MS: int = 100
const REPAIR_HP_PER_TICK: float = 20.0
const REPAIR_MAX_TICKS: int = 25

## Crate kind (the wire's `battle.bonus.*.kind` and the map regions' types) → the effect / slot id it grants
## (BonusTakeModel.java:78-86: health → repair, armor → armour, damage → double damage, nitro → nitro).
const CRATE_EFFECTS: Dictionary = {
	"health": "repair_kit",
	"double_armor": "double_armor",
	"double_damage": "double_damage",
	"nitro": "nitro",
}


## The effect a used supply starts (repair / armour / damage / nitro), or "" for the mine and the gold box, which are
## not effects.
static func effect_of(item_id: String) -> String:
	return item_id if EFFECT_IDS.has(item_id) else ""


## The effect a crate of [param kind] grants, or "" (the gold box, an unknown kind).
static func crate_effect(kind: String) -> String:
	return str(CRATE_EFFECTS.get(kind, ""))


## `battle.effect.started.durationMs` of [param effect_id] (0 for an id that is not an effect).
static func effect_duration_ms(effect_id: String) -> int:
	return int(EFFECT_DURATION_MS.get(effect_id, 0))


## The local slot's effect time after a use of [param item_id].
static func slot_effect_ms(item_id: String, parkour: bool = false) -> int:
	if item_id == "mine" and parkour:
		return PARKOUR_MINE_EFFECT_MS
	return int(SLOT_EFFECT_MS.get(item_id, 0))


## The cooldowns a use of [param item_id] starts, in the wire's shape: `[{ itemId, durationMs, depended }]`, the own one
## first; a dependent only for an id [param counts] holds at least one unit of after the spend (the reference skips an
## empty slot, InventoryPanelSlot.as:377-385 — ASSUMPTION A1 on the server); none in PARKOUR.
static func cooldowns_for(item_id: String, counts: Dictionary, parkour: bool = false) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if parkour:
		return result
	var rows: Variant = COOLDOWNS.get(item_id, [])
	if not (rows is Array):
		return result
	for index: int in range((rows as Array).size()):
		var row: Array = (rows as Array)[index]
		var cooldown_id: String = str(row[0])
		var depended: bool = index > 0
		if depended and int(counts.get(cooldown_id, 0)) <= 0:
			continue
		result.append({"itemId": cooldown_id, "durationMs": int(row[1]), "depended": depended})
	return result


## A `battle.supply.used`-shaped Dictionary for a use of [param item_id] that leaves [param count_after] units (the
## offline preview's stand-in for the server's answer; see the class doc).
static func used_payload(item_id: String, seq: int, count_after: int, counts_after: Dictionary,
		parkour: bool = false) -> Dictionary:
	return {
		"itemId": item_id,
		"seq": seq,
		"count": count_after,
		"effectMs": slot_effect_ms(item_id, parkour),
		"cooldowns": cooldowns_for(item_id, counts_after, parkour),
	}
