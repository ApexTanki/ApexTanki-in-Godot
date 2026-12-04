class_name InventoryCooldownItem
extends RefCounted
## Port of client-main `alternativa/tanks/models/battle/gui/inventory/cooldown/InventoryCooldownItem.as` (docs/
## BATTLE_HUD_SPEC.md §6.1; owner request of 2026-09-24: TankiVerse parity): one slot's effect ([EffectController]) and
## cooldown ([CooldownController]) with the callbacks that drive its icon state.
##
## `canActivate` = neither an effect nor a cooldown runs (:89-92); `update(now)` feeds the effect's progress to the
## cooldown so the dark wedge stops where the effect's colour starts (:109-117).

## `FILL_EFFECT_TIME_IN_SEC` / `ADDING_EFFECT_TIME_IN_SEC` (0.1 s) and `TOLERANCE_EFFECT_TIME` (300 ms) (:10-14).
const FILL_EFFECT_TIME_MS: int = 100
const ADDING_EFFECT_TIME_MS: int = 100
const TOLERANCE_EFFECT_TIME_MS: int = 300

var _effect_controller: EffectController = null
var _cooldown_controller: CooldownController = null
var _icons: InventoryIcons = null
var _finish_callback: Callable = Callable()
var _start_cooldown_callback: Callable = Callable()
var _clock: Callable = Callable()


## [param effect_view] is the coloured `<kind>Bgd` disc, [param cooldown_view] the dark disc (InventoryPanelSlot.as:89-104
## hands them in that order).
func _init(supply_id: String, effect_view: CooldownIndicator, cooldown_view: CooldownIndicator, splash: SplashController,
		icons: InventoryIcons, finish_callback: Callable, start_cooldown_callback: Callable, clock: Callable) -> void:
	_icons = icons
	_finish_callback = finish_callback
	_start_cooldown_callback = start_cooldown_callback
	_clock = clock
	# init (:35-39): the effect finishes straight into the slot's finishEffectAndCooldown.
	_effect_controller = EffectController.new(supply_id, icons, effect_view, splash, finish_callback, _finish_fill_effect,
		clock)
	_cooldown_controller = CooldownController.new(supply_id, cooldown_view, splash, _finish_cooldown,
		_finish_fill_cooldown, clock)


## `finishCooldown` (:41-47).
func _finish_cooldown() -> void:
	if not _effect_controller.is_active and _finish_callback.is_valid():
		_finish_callback.call()


## `finishFillEffect` (:49-52).
func _finish_fill_effect() -> void:
	_icons.state = InventoryIcons.EFFECT_STATE


## `finishFillCoolDown` (:54-60).
func _finish_fill_cooldown() -> void:
	if not _effect_controller.is_active and _start_cooldown_callback.is_valid():
		_start_cooldown_callback.call()


## `activateCooldown(ms)` (:62-65).
func activate_cooldown(ms: int) -> void:
	_cooldown_controller.activate(_now(), ms, _effect_controller.is_active, false)


## `changeEffectTime(ms)` (:67-70).
func change_effect_time(ms: int) -> void:
	_effect_controller.change_time(_now(), ms)


## `activateDependedCooldown(ms)` (:78-81).
func activate_depended_cooldown(ms: int) -> void:
	_cooldown_controller.change_time(_now(), ms, _effect_controller.is_active, true)


## `destroy()` (:83-87).
func destroy() -> void:
	_effect_controller.destroy()
	_cooldown_controller.destroy()


## `canActivate()` (:89-92).
func can_activate() -> bool:
	return not _effect_controller.is_active and not _cooldown_controller.is_active


## `isActive()` (:94-97).
func is_active() -> bool:
	return not can_activate()


func is_effect_active() -> bool:
	return _effect_controller.is_active


func is_cooldown_active() -> bool:
	return _cooldown_controller.is_active


## `update(now)` (:109-117).
func update(now: int) -> void:
	if not _effect_controller.is_active and not _cooldown_controller.is_active:
		return
	_effect_controller.update(now)
	_cooldown_controller.update(now, _effect_controller.get_progress())


## `stopEffect()` (:119-122).
func stop_effect() -> void:
	_effect_controller.stop_effect()


func get_effect_controller() -> EffectController:
	return _effect_controller


func get_cooldown_controller() -> CooldownController:
	return _cooldown_controller


func _now() -> int:
	return int(_clock.call())
