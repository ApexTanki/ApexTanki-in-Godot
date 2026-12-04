class_name EffectBlinkerUtil
extends RefCounted
## Port of client-main `alternativa/tanks/display/EffectBlinkerUtil.as:9-58`: the icon blink a supply slot runs in the
## last part of its effect (docs/BATTLE_HUD_SPEC.md §6.1). The reference keys it on the slot number
## (`InventoryItemType.FIRST_AID` = 1); the port keys it on the supply id of that slot.

## `EFFECT_WARNING_PERIOD` (:9): the blink covers the last 3 s of an effect.
const EFFECT_WARNING_PERIOD: int = 3000
## `FIRST_AID_WARNING_PERIOD` (:11): the repair kit blinks for its whole (2 s) effect.
const FIRST_AID_WARNING_PERIOD: int = 100000
## `INITIAL_BLINK_INTERVAL` / `MIN_INTERVAL` / `BLINK_INTERVAL_DECREMENT` / `FIRST_AID_BLINK_INTERVAL_DECREMENT` (:13-19).
const INITIAL_BLINK_INTERVAL: int = 300
const MIN_INTERVAL: int = 20
const BLINK_INTERVAL_DECREMENT: int = 30
const FIRST_AID_BLINK_INTERVAL_DECREMENT: int = 0
## `MIN_VALUE` / `MAX_VALUE` / `SPEED_COEFF` (:21-25).
const MIN_VALUE: float = 0.2
const MAX_VALUE: float = 1.0
const SPEED_COEFF: float = 10.0
## The target id of the reference's FIRST_AID slot (server-main/inventory.json:4-15 `health` = slot 1).
const FIRST_AID_ID: String = "repair_kit"


## `createBlinker(slot)` (:32-49).
static func create_blinker(supply_id: String) -> Blinker:
	var decrement: int = FIRST_AID_BLINK_INTERVAL_DECREMENT if supply_id == FIRST_AID_ID else BLINK_INTERVAL_DECREMENT
	return Blinker.new(INITIAL_BLINK_INTERVAL, MIN_INTERVAL, decrement, MIN_VALUE, MAX_VALUE, SPEED_COEFF)


## `getBlinkingPeriod(slot)` (:51-58).
static func get_blinking_period(supply_id: String) -> int:
	return FIRST_AID_WARNING_PERIOD if supply_id == FIRST_AID_ID else EFFECT_WARNING_PERIOD
