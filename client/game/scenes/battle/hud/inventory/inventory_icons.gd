class_name InventoryIcons
extends RefCounted
## Port of client-main `alternativa/tanks/models/battle/gui/inventory/InventoryIcons.as:10-54`: the slot's three icon
## bitmaps, one visible at a time — White (NEUTRAL), Color (EFFECT), Gray (COOLDOWN) — plus the icon alpha the effect
## blink writes (EffectController.as:190-207, :313-317). The slot's view reads [member state] / [member alpha] through
## [member _on_changed].

## `NEUTRAL_STATE` / `EFFECT_STATE` / `COOLDOWN_STATE` (:10-14).
const NEUTRAL_STATE: int = 0
const EFFECT_STATE: int = 1
const COOLDOWN_STATE: int = 2
## The `HudInventoryIcon_<kind><suffix>Class` art of each state (HudInventoryIcon.getNeutral/Effect/CooldownInventoryIcon).
const STATE_SUFFIXES: Array[String] = ["WhiteIcon", "ColorIcon", "GrayIcon"]
const STATE_NAMES: Array[String] = ["neutral", "effect", "cooldown"]

var state: int = NEUTRAL_STATE:
	set(value):
		if state == value:
			return
		state = value
		_notify()
var alpha: float = 1.0:
	set(value):
		if is_equal_approx(alpha, value):
			return
		alpha = value
		_notify()
var _on_changed: Callable = Callable()


func _init(on_changed: Callable = Callable()) -> void:
	_on_changed = on_changed


func state_name() -> String:
	return STATE_NAMES[clampi(state, 0, STATE_NAMES.size() - 1)]


func _notify() -> void:
	if _on_changed.is_valid():
		_on_changed.call()
