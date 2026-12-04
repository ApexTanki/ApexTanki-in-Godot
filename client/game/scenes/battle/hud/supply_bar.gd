class_name BattleSupplyBar
extends HBoxContainer
## The six supply slots at the bottom centre (docs/BATTLE_HUD_SPEC.md §6.1) — the reference's inventory panel
## (client-main `alternativa/tanks/models/battlefield/inventory/InventoryModel.as`), rebuilt on its slot model for the
## supplies rebuild (owner request of 2026-09-24: TankiVerse parity; design SUPPLIES_DESIGN §5.1).
##
## Slot 1..6 are the six supply actions of [InputBindings] (docs/CONTROLS_SPEC.md §2): keys 1..6 and NUMPAD 1..6 as the
## game ships (InventoryModel.as:441-455, KeysBindingServiceImpl.as:151-156), rebindable. **The ids are not hard-coded**:
## they are the catalog's `supply` category in catalog order (`AppState.garage_catalog`, GARAGE_SPEC §1), which is the
## reference's slot order (inventory.json read in order, GarageItemsLoader.java:38, :169). [constant DEFAULT_SUPPLY_IDS]
## is only the order used before the catalog has been fetched. Layout: 40×40 slots 10 px apart, centred on the VISIBLE
## slots, bottom edge 50 px above the stage bottom (InventoryModel.as:33-35, :472-485 — the scene's anchors); slot 6, the
## Gold Box, shows only while its count is above zero (`updateSlotCounter`, :457-470).
##
## [b]Nothing is predicted.[/b] The counts are the player's inventory (`AppState.garage.supplies`, patched by
## `battle.supply.used` and by every garage answer) and only move when the server says so — the reference drops a count
## only on the server's `activate_item` (InventoryItemModel.as:45-57). A press emits [signal supply_use_requested] only
## when the slot is unlocked, holds at least one unit, has no effect or cooldown running (`canActivate`,
## InventoryCooldownItem.as:89-92) and has no request of its own in flight; the in-flight mark clears on the server's
## answer ([method apply_used] / [method apply_refused]) or after [constant IN_FLIGHT_TIMEOUT_MS] (ASSUMPTION A5).
## [method apply_used] starts the cooldowns the server sent (own first, then the dependents — skipped on an empty slot,
## InventoryPanelSlot.as:377-385) and the slot's effect time; [method begin_effect] is the reference's
## `changeEffectTime` for the local player's `battle.effect.started` (supplies and crates alike).
##
## Locks (`InventoryLock`): PLAYER_INACTIVE (on from creation, on at death / finish, off at the activation — which runs
## every slot's splash), FORCED per slot (repair kit at full health, mine near a base), GUI (dialogs, chat, the garage
## overlay). A locked slot shows its lock, a grey count and no key, and ignores presses. What a supply does is decided by
## the server; [BattleScreen] sends the request and feeds the answers in.
##
## The slots are display-only (D29): no click, no tooltip. The bar ticks the slots' clocks each frame only while one of
## them runs something (an effect, a cooldown, a splash) or a request is in flight.

## A slot asks for its supply (key press on an unlocked, stocked, ready slot).
signal supply_use_requested(supply_id: String)
## A supply's wait is over and a unit is left: its slot is ready again (the "ready" sound).
signal supply_became_ready(supply_id: String)
## The key of a stocked, unlocked slot was pressed while its effect or cooldown still runs (the "not ready" sound).
signal supply_not_ready(supply_id: String)

const SLOT_COUNT: int = 6
## Order used until the garage catalog arrives; the catalog then replaces it (see the class comment).
## These are the six supply ids of GARAGE_SPEC.md §1 "Catalog contents", in its order.
const DEFAULT_SUPPLY_IDS: Array[String] = ["repair_kit", "double_armor", "double_damage", "nitro", "mine", "gold"]
## The Gold Box supply's id (server-main/inventory.json:69-81).
const GOLD_SUPPLY_ID: String = "gold"
## The slot that is hidden while its count is 0: the reference's slot number 6 (InventoryModel.as:457-470).
const GOLD_SLOT_INDEX: int = 5
const CATEGORY_SUPPLY: String = "supply"
## ASSUMPTION A5 (SUPPLIES_DESIGN D22): a press waits this long for the server's used / refused before the slot may ask
## again. The reference has no guard at all (a double press sends twice and the server drops the second).
const IN_FLIGHT_TIMEOUT_MS: int = 1000

@onready var _slot1: BattleSupplySlot = %Slot1
@onready var _slot2: BattleSupplySlot = %Slot2
@onready var _slot3: BattleSupplySlot = %Slot3
@onready var _slot4: BattleSupplySlot = %Slot4
@onready var _slot5: BattleSupplySlot = %Slot5
@onready var _slot6: BattleSupplySlot = %Slot6

## The six slots in key order (1..6); filled in _ready() from the six references above.
var _slots: Array[BattleSupplySlot] = []
## Catalog id per slot, in slot order; SLOT_COUNT entries, "" for a slot with no supply.
var _supply_ids: PackedStringArray = PackedStringArray()
## supply id → the count the last GarageState (or `battle.supply.used`) published.
var _counts: Dictionary = {}
## supply id → the clock time (ms) its in-flight request gives up at.
var _in_flight: Dictionary = {}
## battle_create (docs/BATTLE_SPEC.md §8.5): a "No-supplies" (PRO) battle. The reference hands the HUD an EMPTY inventory
## (`parseDisabledInventory`, server-main/.../json/JSONUtils.java:127-132), so every slot reads as empty and no press
## reaches the server; a crate's effect still draws on its (empty) slot (`changeEffectTime` needs no item). Set by
## [BattleScreen].
var _supplies_disabled: bool = false
## The PLAYER_INACTIVE lock as last set (every slot starts with it on, InventoryPanelSlot.as:105).
var _player_inactive: bool = true
var _gui_locked: bool = false
## supply id → FORCED lock on.
var _forced: Dictionary = {}
var _time_source: Callable = Callable(Time, "get_ticks_msec")


func _ready() -> void:
	_slots = [_slot1, _slot2, _slot3, _slot4, _slot5, _slot6]
	for slot: BattleSupplySlot in _slots:
		slot.set_clock(_time_source)
		slot.became_ready.connect(supply_became_ready.emit)
	EventBus.garage_catalog_updated.connect(_on_event_bus_garage_catalog_updated)
	EventBus.garage_updated.connect(_on_event_bus_garage_updated)
	# The key in each slot's corner is a binding, not a slot number (CONTROLS_SPEC §2): a rebind redraws the corners
	# without leaving the battle.
	InputBindings.changed.connect(_on_input_bindings_changed)
	set_process(false)
	_read_counts(AppState.garage)
	_rebuild_slots()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_rebuild_slots()


## `InventoryModel.onEnterFrame` (:420-428): every slot's clocks and splash; on only while something moves.
func _process(_delta: float) -> void:
	tick()


# --- Public API (BattleScreen, SUPPLIES_DESIGN §6.4) ----------------------------------------------------------------


## One pass of the slots' clocks at the time source's now (the frame loop calls it; a tool on a manual clock may too).
func tick() -> void:
	var now: int = _now()
	var busy: bool = false
	for slot: BattleSupplySlot in _slots:
		slot.update(now)
		busy = busy or slot.is_busy()
	var expired: Array = []
	for supply_id: Variant in _in_flight:
		if now >= int(_in_flight[supply_id]):
			expired.append(supply_id)
	for supply_id: Variant in expired:
		_in_flight.erase(supply_id)
	if not busy and _in_flight.is_empty():
		set_process(false)


## The supply action of slot [param index] (zero-based) was pressed, whatever key carries it (`onKey`,
## InventoryModel.as:375-393): ignored on a locked slot, an empty one, one whose effect or cooldown runs, or one whose
## last request is still in flight.
func use_slot(index: int) -> void:
	if index < 0 or index >= _slots.size():
		return
	var slot: BattleSupplySlot = _slots[index]
	var supply_id: String = slot.get_item_id()
	if supply_id.is_empty() or not slot.visible:
		return
	if slot.is_locked() or count_of(supply_id) <= 0:
		return
	if not slot.can_activate():
		supply_not_ready.emit(supply_id)
		return
	if _in_flight.has(supply_id) and _now() < int(_in_flight[supply_id]):
		return
	_in_flight[supply_id] = _now() + IN_FLIGHT_TIMEOUT_MS
	_wake()
	supply_use_requested.emit(supply_id)


## `battle.supply.used` (decoded, SUPPLIES_DESIGN §2.3): `{ itemId, seq, count, effectMs, cooldowns: [{ itemId,
## durationMs, depended }] }`. The count first (the reference's `activated` → `updateSlotCounter`), then each cooldown
## in the server's order — `activateCooldown` for the own one, `activateDependedCooldown` for the others
## (ServerInventoryModel.as:85-118) — then `changeEffectTime(effectMs)` on the used slot (:128-148).
func apply_used(payload: Dictionary) -> void:
	var item_id: String = str(payload.get("itemId", ""))
	_in_flight.erase(item_id)
	# (Not while the battle is PRO: the bar shows 0 there, and a replay that echoes count_of() must not overwrite the stock.)
	if payload.has("count") and not item_id.is_empty() and not _supplies_disabled:
		_counts[item_id] = maxi(int(payload.get("count", 0)), 0)
		_render_counts()
	var cooldowns_value: Variant = payload.get("cooldowns", [])
	if cooldowns_value is Array:
		for entry: Variant in cooldowns_value:
			if not (entry is Dictionary):
				continue
			var cooldown: Dictionary = entry
			var slot: BattleSupplySlot = _slot_for(str(cooldown.get("itemId", "")))
			var duration_ms: int = int(cooldown.get("durationMs", 0))
			if slot == null or duration_ms <= 0:
				continue
			if bool(cooldown.get("depended", false)):
				slot.activate_depended_cooldown(duration_ms)
			else:
				slot.activate_cooldown(duration_ms)
	var effect_ms: int = int(payload.get("effectMs", 0))
	var used_slot: BattleSupplySlot = _slot_for(item_id)
	if effect_ms > 0 and used_slot != null:
		used_slot.change_effect_time(effect_ms)
	_wake()


## `battle.supply.refused` for [param item_id]: the slot may ask again. Nothing else — the reference is silent.
func apply_refused(item_id: String) -> void:
	_in_flight.erase(item_id)


## The local player's own effect started or was replaced (`battle.effect.started`, supply or crate): the reference's
## `changeEffectTime(slot, ms)` (ServerInventoryModel.as:128-148). A time the slot already shows (the same activation's
## `effectMs`) is absorbed by the 300 ms tolerance (EffectController.as:143-180).
func begin_effect(supply_id: String, duration_ms: int) -> void:
	var slot: BattleSupplySlot = _slot_for(supply_id)
	if slot == null:
		return
	slot.change_effect_time(duration_ms)
	_wake()


## The PLAYER_INACTIVE lock on every slot (`lockItems(PLAYER_INACTIVE, …)`, InventoryModel.as:64-84, :274-295): on while
## the local tank is dead, off the field, a phantom or the round is over; the activation clears it, which runs every
## slot's splash (InventoryPanelSlot.as:131-134). Turning it on destroys every slot's effect and cooldown (:119-130).
func set_player_inactive(inactive: bool) -> void:
	if _player_inactive == inactive:
		return
	_player_inactive = inactive
	for slot: BattleSupplySlot in _slots:
		slot.set_lock_mask(BattleSupplySlot.LOCK_PLAYER_INACTIVE, inactive)
	_wake()


func is_player_inactive() -> bool:
	return _player_inactive


## The FORCED lock of one slot (`lockItem(type, FORCED, …)`): the repair kit at full health (TankModel.as:1650-1659) and
## the mine within 6 m of a flag base / control point (BattleMinesModel.as:331-343). Releasing it on the repair kit, the
## mine or the Gold Box with a stock and no cooldown runs the slot's splash (InventoryPanelSlot.as:144-153).
func set_forced_lock(supply_id: String, locked: bool) -> void:
	if bool(_forced.get(supply_id, false)) == locked:
		return
	_forced[supply_id] = locked
	var slot: BattleSupplySlot = _slot_for(supply_id)
	if slot != null:
		slot.set_lock_mask(BattleSupplySlot.LOCK_FORCED, locked)
		_wake()


## The GUI lock on every slot (`updateUILock`, InventoryModel.as:229-316): on while a dialog, the chat or the in-battle
## garage is open.
func set_gui_lock(locked: bool) -> void:
	if _gui_locked == locked:
		return
	_gui_locked = locked
	for slot: BattleSupplySlot in _slots:
		slot.set_lock_mask(BattleSupplySlot.LOCK_GUI, locked)
	_wake()


func is_gui_locked() -> bool:
	return _gui_locked


## A "No-supplies" (PRO) battle shows every slot empty and ignores every press, so no use request is ever sent; the
## server refuses one anyway (`supplies_disabled`). The owned counts are kept and come back if [param disabled] clears.
func set_supplies_disabled(disabled: bool) -> void:
	if _supplies_disabled == disabled:
		return
	_supplies_disabled = disabled
	_render_counts()


func are_supplies_disabled() -> bool:
	return _supplies_disabled


## The clock every slot reads, a Callable returning milliseconds (default Time.get_ticks_msec). Set it before anything
## runs: the slots rebuild their clocks on it (tools/supply_hud_check.gd drives the bar on a manual clock).
func set_time_source(source: Callable) -> void:
	if not source.is_valid():
		return
	_time_source = source
	_in_flight.clear()
	for slot: BattleSupplySlot in _slots:
		slot.set_clock(source)
	_rebuild_slots()


## The count this bar draws for [param supply_id]: the server's number, 0 for every supply in a PRO battle.
func count_of(supply_id: String) -> int:
	if _supplies_disabled:
		return 0
	return maxi(int(_counts.get(supply_id, 0)), 0)


## The zero-based slot of [param supply_id], −1 when no slot carries it.
func slot_index_of(supply_id: String) -> int:
	if supply_id.is_empty():
		return -1
	for index: int in range(_slots.size()):
		if _slots[index].get_item_id() == supply_id:
			return index
	return -1


## What slot [param index] shows right now (tools; SUPPLIES_DESIGN §6.4): `{ item_id, count, lock_bits, in_flight,
## effect_active, effect_progress, cooldown_active, cooldown_progress, icon_state "neutral"|"effect"|"cooldown",
## icon_alpha, count_visible, count_color, key_visible, lock_visible, splash_weight, … }`.
func slot_state(index: int) -> Dictionary:
	if index < 0 or index >= _slots.size():
		return {}
	var result: Dictionary = _slots[index].state()
	var supply_id: String = str(result.get("item_id", ""))
	result["index"] = index
	result["in_flight"] = _in_flight.has(supply_id) and _now() < int(_in_flight[supply_id])
	return result


## Whether the Gold Box slot (slot 6) is on screen: only while the player holds at least one (InventoryModel.as:457-470).
func is_gold_slot_visible() -> bool:
	return _slots.size() > GOLD_SLOT_INDEX and _slots[GOLD_SLOT_INDEX].visible


func get_slot(index: int) -> BattleSupplySlot:
	return _slots[index] if index >= 0 and index < _slots.size() else null


## Read-only view kept for tools/battle_chat_check.gd (the owner's chat workstream reads `get("_effects")`): supply id →
## seconds of effect left, for the slots whose effect runs. Equivalent to [method slot_state]'s effect fields; new code
## should read those.
var _effects: Dictionary:
	get:
		var result: Dictionary = {}
		for slot: BattleSupplySlot in _slots:
			if slot.get_item_id().is_empty() or slot.get_cooldown_item() == null:
				continue
			var effect: EffectController = slot.get_cooldown_item().get_effect_controller()
			if effect.is_active:
				result[slot.get_item_id()] = float(effect.remaining_ms()) / 1000.0
		return result


# --- Slots ---------------------------------------------------------------------------------------------------------


## Fills the six slots from the catalog's supply category, in catalog order.
func _rebuild_slots() -> void:
	_supply_ids = _catalog_supply_ids()
	for index: int in range(_slots.size()):
		var supply_id: String = _supply_ids[index] if index < _supply_ids.size() else ""
		_slots[index].bind(supply_id, _slot_key_text(index))
		# A FORCED lock belongs to the supply, not the slot: carry it over when the catalog moves an id.
		var forced: bool = bool(_forced.get(supply_id, false))
		if ((_slots[index].get_lock_bits() & BattleSupplySlot.LOCK_FORCED) != 0) != forced:
			_slots[index].set_lock_mask(BattleSupplySlot.LOCK_FORCED, forced)
	_render_counts()


## The key printed in slot [param index]'s corner: the first key bound to that slot's action in InputBindings
## (docs/CONTROLS_SPEC.md §2) — 1..6 as the game ships, whatever the player rebound it to afterwards. "" when unbound.
static func _slot_key_text(index: int) -> String:
	if index < 0 or index >= InputBindings.SUPPLY_ACTIONS.size():
		return ""
	var events: Array[InputEvent] = InputBindings.get_events(InputBindings.SUPPLY_ACTIONS[index])
	if events.is_empty():
		return ""
	return InputBindings.event_text(events[0])


## Slot ids: the catalog's `supply` items in catalog order, padded / trimmed to SLOT_COUNT.
## Falls back to DEFAULT_SUPPLY_IDS while the catalog is empty.
func _catalog_supply_ids() -> PackedStringArray:
	var ids: PackedStringArray = PackedStringArray()
	for entry: Variant in AppState.garage_catalog:
		if not (entry is Dictionary):
			continue
		var item: Dictionary = entry
		if str(item.get("category", "")).strip_edges().to_lower() != CATEGORY_SUPPLY:
			continue
		var item_id: String = str(item.get("id", ""))
		if not item_id.is_empty() and ids.size() < SLOT_COUNT:
			ids.append(item_id)
	if ids.is_empty():
		for default_id: String in DEFAULT_SUPPLY_IDS:
			ids.append(default_id)
	while ids.size() < SLOT_COUNT:
		ids.append("")
	return ids


## Counts into the slots (`updateSlotCounter`, InventoryModel.as:457-470): slot 6 shows only while its count is above 0.
func _render_counts() -> void:
	for index: int in range(_slots.size()):
		var slot: BattleSupplySlot = _slots[index]
		var supply_id: String = slot.get_item_id()
		slot.set_count(count_of(supply_id))
		if index == GOLD_SLOT_INDEX:
			slot.visible = not supply_id.is_empty() and count_of(supply_id) > 0


## Takes the server's counts out of a GarageState (GARAGE_SPEC §1).
func _read_counts(state: Dictionary) -> void:
	_counts = {}
	var supplies_value: Variant = state.get("supplies")
	if supplies_value is Dictionary:
		for key: Variant in (supplies_value as Dictionary).keys():
			var supply_id: String = str(key)
			_counts[supply_id] = GarageFormat.supply_count(state, supply_id)
	_render_counts()


func _slot_for(supply_id: String) -> BattleSupplySlot:
	var index: int = slot_index_of(supply_id)
	return _slots[index] if index >= 0 else null


func _now() -> int:
	return int(_time_source.call())


## Something may run now: tick from the next frame on (and once right away, so a splash's first frame is drawn).
func _wake() -> void:
	set_process(true)


# --- Signal handlers -----------------------------------------------------------------------------------------------


func _on_event_bus_garage_catalog_updated(_items: Array) -> void:
	_rebuild_slots()


## A supply slot was moved onto another key (Settings → CONTROLS, or a dev tool): redraw the corners.
func _on_input_bindings_changed() -> void:
	if is_node_ready():
		_rebuild_slots()


func _on_event_bus_garage_updated(state: Dictionary) -> void:
	_read_counts(state)
