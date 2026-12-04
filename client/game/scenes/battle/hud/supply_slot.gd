class_name BattleSupplySlot
extends Control
## One 40×40 supply slot of the battle HUD — a port of client-main `alternativa/tanks/models/battlefield/inventory/
## InventoryPanelSlot.as` (docs/BATTLE_HUD_SPEC.md §6.1; supplies rebuild, owner request of 2026-09-24: TankiVerse parity).
##
## Layers (`init`, :71-106): inside `%Composite` — the reference's layer group, a CanvasGroup whose
## supply_slot_composite.gdshader composites the flattened group OVER the frame (the reference's `BlendMode.ADD` on it is
## Stage3D-only, client-to-original InventoryPanelSlot.as:68-71, and met an empty display-list backdrop there; see the
## shader) — background, border, the dark cooldown disc, the coloured effect disc, the icon (White / Color / Gray), the
## key label (size 10, bottom-right) and the lock overlay; the count label (size 12, white, black glow, centred, 2 px
## above the slot) sits outside the group. The splash is the reference ColorTransform on that group.
##
## State: the reference's lock bits (`InventoryLock`: PLAYER_INACTIVE 1, FORCED 2, GUI 4), the count, and an
## [InventoryCooldownItem] with the effect and cooldown clocks. Every visibility / colour rule is the reference's:
## key label (`updateVisibleSlotNumberLabel`, :161-179), count (`updateVisibleQuantityLabel`, :181-199), lock
## (`updateVisibleLockIcon`, :201-221), the end of an effect / cooldown (`finishEffectAndCooldown`, :237-254) and the start
## of a cooldown (`onStartCooldown`, :262-267).
##
## The slot is display-only (D29): the reference activates supplies from the keyboard only, so there is no click, no
## hover and no tooltip (mouse_filter IGNORE everywhere). The corner shows the KEY bound to the slot's action
## (docs/CONTROLS_SPEC.md §2) rather than the slot number — the same text with the shipped bindings.

## The `HudInventoryIcon_<symbol>*Class` art (client/game/assets/legacy, extracted from the reference client).
const PREFIX: String = "res://assets/legacy/alternativa.tanks.models.battlefield.inventory.hud.HudInventoryIcon_%sClass.png"
## supply id → the art symbol of its reference slot (client-main HudInventoryIcon.as; slot order = inventory.json order).
const SYMBOLS: Dictionary = {"repair_kit": "firstAid", "double_armor": "armor", "double_damage": "damage", "nitro": "nitro",
	"mine": "mine", "gold": "gold"}
## `InventoryLock.as:6-8`.
const LOCK_PLAYER_INACTIVE: int = 1
const LOCK_FORCED: int = 2
const LOCK_GUI: int = 4
## `QUANTITY_COLOR_WHITE` / `QUANTITY_COLOR_GRAY` 11711154 = 0xB2B2B2 (InventoryPanelSlot.as:30-32).
const COUNT_COLOR: Color = Color(1.0, 1.0, 1.0, 1.0)
const COUNT_COLOR_GRAY: Color = Color8(0xB2, 0xB2, 0xB2)
## `tryIndicateActivationWithSplash` (:144-153): releasing FORCED flashes these slots.
const FORCED_RELEASE_SPLASH_IDS: Array[String] = ["repair_kit", "mine", "gold"]
const COMPOSITE_SHADER: Shader = preload("res://scenes/battle/hud/supply_slot_composite.gdshader")

## The slot's effect and cooldown are both over and a unit is left: it is ready to use again (the "ready" sound follows it).
signal became_ready(item_id: String)

@onready var _composite: CanvasGroup = %Composite
@onready var _icon: TextureRect = %Icon
@onready var _key_label: Label = %KeyLabel
@onready var _count_label: Label = %CountLabel
@onready var _effect_disc: TextureProgressBar = %EffectDisc
@onready var _cooldown_disc: TextureProgressBar = %CooldownDisc
@onready var _lock: TextureRect = %Lock

var _item_id: String = ""
var _key_text: String = ""
var _count: int = 0
## `_lockBits` (:52). PLAYER_INACTIVE is on from creation (`setLockMask(PLAYER_INACTIVE, true)`, :105).
var _lock_bits: int = LOCK_PLAYER_INACTIVE
var _clock: Callable = Callable()
var _icons: InventoryIcons = null
var _splash: SplashController = null
var _effect_indicator: CooldownIndicator = null
var _cooldown_indicator: CooldownIndicator = null
var _cooldown_item: InventoryCooldownItem = null
## What the reference labels show (the fields the `updateVisible…` functions write).
var _key_visible: bool = false
var _count_visible: bool = false
var _count_color: Color = COUNT_COLOR
var _lock_visible: bool = true
## The icon art of the bound supply, per InventoryIcons state.
var _icon_textures: Array[Texture2D] = [null, null, null]
var _splash_material: ShaderMaterial = null


func _ready() -> void:
	_splash_material = ShaderMaterial.new()
	_splash_material.shader = COMPOSITE_SHADER
	_composite.material = _splash_material
	if not _clock.is_valid():
		_clock = Callable(Time, "get_ticks_msec")
	_build_controllers()
	_update_visible_slot_number_and_quantity_labels()
	_update_visible_lock_icon()
	_render()


## The clock every controller of this slot reads, in ms (BattleSupplyBar.set_time_source).
func set_clock(clock: Callable) -> void:
	_clock = clock
	if is_node_ready():
		_build_controllers()
		_update_visible_slot_number_and_quantity_labels()
		_update_visible_lock_icon()
		_render()


## Binds the slot to a supply of the catalog. [param key_text] is the NAME OF THE KEY this slot is on, as InputBindings
## reads it out of the player's own table (CONTROLS_SPEC §2); "" hides the corner. A different id rebuilds the slot's
## clocks (nothing of the old supply carries over); the same id keeps them.
func bind(supply_id: String, key_text: String, _icon_texture: Texture2D = null, _display_name: String = "") -> void:
	var id_changed: bool = supply_id != _item_id
	_item_id = supply_id
	_key_text = key_text
	if not is_node_ready():
		return
	_key_label.text = key_text
	if id_changed:
		_build_controllers()
	_update_visible_slot_number_and_quantity_labels()
	_update_visible_lock_icon()
	_render()


func get_item_id() -> String:
	return _item_id


func get_count() -> int:
	return _count


## `updateCounter` (:328-334) on a count change: labels, lock and the count text.
func set_count(count: int) -> void:
	var clamped: int = maxi(count, 0)
	if clamped == _count:
		return
	_count = clamped
	if not is_node_ready():
		return
	_update_counter()


## `getInventoryCount()` (:319-326).
func get_inventory_count() -> int:
	return _count if not _item_id.is_empty() else 0


# --- Lock bits -----------------------------------------------------------------------------------------------------


## `setLockMask(mask, on)` (:108-142).
func set_lock_mask(mask: int, locked: bool) -> void:
	if not is_node_ready():
		_lock_bits = (_lock_bits | mask) if locked else (_lock_bits & ~mask)
		return
	if locked:
		_lock_bits |= mask
	else:
		_try_indicate_activation_with_splash(mask)
		_lock_bits &= ~mask
	if mask == LOCK_PLAYER_INACTIVE:
		if locked:
			_icons.state = InventoryIcons.NEUTRAL_STATE
			_splash.stop_flash()
			_cooldown_item.destroy()
		else:
			_start_flash(_finish_show_state_splash)
	if locked:
		_splash.stop_flash()
	_update_visible_slot_number_and_quantity_labels()
	_update_visible_lock_icon()
	_render()


func get_lock_bits() -> int:
	return _lock_bits


## `isLocked()` (:274-277).
func is_locked() -> bool:
	return _lock_bits != 0


func is_player_inactive() -> bool:
	return (_lock_bits & LOCK_PLAYER_INACTIVE) != 0


## Kept for callers of the previous slot: the PLAYER_INACTIVE bit alone.
func set_player_inactive(inactive: bool) -> void:
	if is_player_inactive() == inactive:
		return
	set_lock_mask(LOCK_PLAYER_INACTIVE, inactive)


## True while a press on this slot is ignored for its own reasons (a lock bit or no stock) — what the previous Button's
## `disabled` said; read by tools written against it.
var disabled: bool:
	get:
		return is_locked() or get_inventory_count() <= 0


# --- Effect / cooldown ---------------------------------------------------------------------------------------------


## `canActivate()` (:315-318).
func can_activate() -> bool:
	return _cooldown_item == null or _cooldown_item.can_activate()


## `changeEffectTime(ms)` (:358-363).
func change_effect_time(ms: int) -> void:
	_cooldown_item.change_effect_time(ms)
	_update_visible_slot_number_and_quantity_labels()
	_update_visible_lock_icon()
	_render()


## `activateCooldown(ms)` (:370-375).
func activate_cooldown(ms: int) -> void:
	_cooldown_item.activate_cooldown(ms)
	_update_visible_slot_number_and_quantity_labels()
	_update_visible_lock_icon()
	_render()


## `activateDependedCooldown(ms)` (:377-385): only a slot holding at least one unit.
func activate_depended_cooldown(ms: int) -> void:
	if get_inventory_count() > 0:
		_cooldown_item.activate_depended_cooldown(ms)
		_update_visible_slot_number_and_quantity_labels()
		_update_visible_lock_icon()
		_render()


## `update(now)` (:304-314): the clocks and the splash, every frame while something runs.
func update(now: int) -> void:
	_cooldown_item.update(now)
	_splash.update(now)
	_render_dynamic()


## Whether anything of this slot still moves (an effect, a cooldown or a splash), so the bar keeps ticking.
func is_busy() -> bool:
	return _cooldown_item != null and (_cooldown_item.is_active() or _splash.is_active())


func get_cooldown_item() -> InventoryCooldownItem:
	return _cooldown_item


## The slot as the reference would draw it now (tools, BattleSupplyBar.slot_state).
func state() -> Dictionary:
	var effect: EffectController = _cooldown_item.get_effect_controller()
	var cooldown: CooldownController = _cooldown_item.get_cooldown_controller()
	var effect_arc: Vector2 = _effect_indicator.get_arc()
	var cooldown_arc: Vector2 = _cooldown_indicator.get_arc()
	return {
		"item_id": _item_id,
		"count": _count,
		"lock_bits": _lock_bits,
		"effect_active": effect.is_active,
		"effect_progress": effect.get_progress(),
		"effect_remaining_ms": effect.remaining_ms(),
		"effect_disc_visible": _effect_disc.visible,
		"effect_arc": [effect_arc.x, effect_arc.y],
		"cooldown_active": cooldown.is_active,
		"cooldown_progress": cooldown.get_progress(),
		"cooldown_remaining_ms": cooldown.remaining_ms(),
		"cooldown_disc_visible": _cooldown_disc.visible,
		"cooldown_arc": [cooldown_arc.x, cooldown_arc.y],
		"can_activate": can_activate(),
		"icon_state": _icons.state_name(),
		"icon_alpha": _icons.alpha,
		"count_visible": _count_visible,
		"count_color": _count_color,
		"key_visible": _key_label.visible,
		"key_text": _key_text,
		"lock_visible": _lock_visible,
		"splash_weight": _splash.get_weight(),
		"splash_color": _splash.get_color(),
		"visible": visible,
	}


# --- The reference's view rules ------------------------------------------------------------------------------------


## (Re)creates the slot's clocks for the bound supply (`init`, :71-106): both discs empty, icon NEUTRAL, no splash.
func _build_controllers() -> void:
	if _cooldown_item != null:
		_cooldown_item.destroy()
	var symbol: String = str(SYMBOLS.get(_item_id, ""))
	_effect_disc.texture_progress = _load_art(symbol + "Bgd") if not symbol.is_empty() else null
	for state_index: int in range(InventoryIcons.STATE_SUFFIXES.size()):
		_icon_textures[state_index] = _load_art(symbol + InventoryIcons.STATE_SUFFIXES[state_index]) \
			if not symbol.is_empty() else null
	_effect_indicator = CooldownIndicator.new(_effect_disc)
	_cooldown_indicator = CooldownIndicator.new(_cooldown_disc)
	_icons = InventoryIcons.new(_render_icon)
	_splash = SplashController.new(_apply_splash, _clock)
	_cooldown_item = InventoryCooldownItem.new(_item_id, _effect_indicator, _cooldown_indicator, _splash, _icons,
		_finish_effect_and_cooldown, _on_start_cooldown, _clock)
	_apply_splash(SplashController.WHITE, 0.0)
	_render_icon()


## `tryIndicateActivationWithSplash(mask)` (:144-153).
func _try_indicate_activation_with_splash(mask: int) -> void:
	if not FORCED_RELEASE_SPLASH_IDS.has(_item_id):
		return
	if is_locked() and not _cooldown_item.is_active() and get_inventory_count() > 0 and mask == LOCK_FORCED:
		_splash.start_flash(SplashController.color_of(_item_id))


func _update_visible_slot_number_and_quantity_labels() -> void:
	_update_visible_slot_number_label()
	_update_visible_quantity_label()


## `updateVisibleSlotNumberLabel` (:161-179).
func _update_visible_slot_number_label() -> void:
	if is_locked():
		_key_visible = false
	elif _cooldown_item.is_active():
		_key_visible = false
	else:
		_key_visible = get_inventory_count() > 0


## `updateVisibleQuantityLabel` (:181-199).
func _update_visible_quantity_label() -> void:
	if _cooldown_item.is_active():
		if not _cooldown_item.is_effect_active() and _cooldown_item.is_cooldown_active():
			_count_color = COUNT_COLOR_GRAY
	elif is_locked() or _need_lock():
		_count_color = COUNT_COLOR_GRAY
	else:
		_count_color = COUNT_COLOR
	_count_visible = not _need_lock()


## `updateVisibleLockIcon` (:201-216).
func _update_visible_lock_icon() -> void:
	if is_locked():
		_splash.stop_flash()
		_lock_visible = true
	else:
		_lock_visible = _need_lock()
		if not _cooldown_item.is_active():
			_icons.state = InventoryIcons.NEUTRAL_STATE


## `needLock()` (:218-221).
func _need_lock() -> bool:
	return get_inventory_count() <= 0


## `updateCounter()` (:328-334).
func _update_counter() -> void:
	_update_visible_slot_number_and_quantity_labels()
	_update_visible_lock_icon()
	_count_label.text = str(get_inventory_count())
	_render()


## `finishEffectAndCooldown()` (:237-254).
func _finish_effect_and_cooldown() -> void:
	if _cooldown_item.is_cooldown_active():
		_icons.state = InventoryIcons.COOLDOWN_STATE
	else:
		_icons.state = InventoryIcons.NEUTRAL_STATE
		_start_flash(_finish_show_state_splash)
		_count_color = COUNT_COLOR
		if get_inventory_count() > 0:
			became_ready.emit(_item_id)
	_render()


## `startFlash(callback)` (:256-260): the slot colour.
func _start_flash(callback: Callable = Callable()) -> void:
	_splash.start_flash(SplashController.color_of(_item_id), callback)


## `onStartCooldown()` (:262-267).
func _on_start_cooldown() -> void:
	_count_visible = true
	_count_color = COUNT_COLOR_GRAY
	_icons.state = InventoryIcons.COOLDOWN_STATE
	_render()


## `finishShowStateSplash()` (:269-272).
func _finish_show_state_splash() -> void:
	_update_visible_slot_number_and_quantity_labels()
	_render()


# --- Drawing -------------------------------------------------------------------------------------------------------


func _render() -> void:
	if not is_node_ready():
		return
	_count_label.text = str(get_inventory_count())
	_count_label.visible = _count_visible
	_count_label.add_theme_color_override("font_color", _count_color)
	_key_label.text = _key_text
	_key_label.visible = _key_visible and not _key_text.is_empty()
	_lock.visible = _lock_visible
	_render_icon()


## Per frame while the slot is busy: only what the clocks move (the discs draw themselves through CooldownIndicator).
func _render_dynamic() -> void:
	_render_icon()


func _render_icon() -> void:
	if not is_node_ready() or _icons == null:
		return
	var texture: Texture2D = _icon_textures[clampi(_icons.state, 0, _icon_textures.size() - 1)]
	if _icon.texture != texture:
		_icon.texture = texture
	var alpha: float = clampf(_icons.alpha, 0.0, 1.0)
	if not is_equal_approx(_icon.modulate.a, alpha):
		_icon.modulate = Color(1.0, 1.0, 1.0, alpha)


## SplashController's `interpolate(colour, w)` → the composite shader.
func _apply_splash(color: int, weight: float) -> void:
	if _splash_material == null:
		return
	_splash_material.set_shader_parameter("splash_color", Color8((color >> 24) & 0xFF, (color >> 16) & 0xFF,
		(color >> 8) & 0xFF, color & 0xFF))
	_splash_material.set_shader_parameter("splash_weight", weight)


static func _load_art(symbol: String) -> Texture2D:
	var path: String = PREFIX % symbol
	return load(path) as Texture2D if ResourceLoader.exists(path) else null
