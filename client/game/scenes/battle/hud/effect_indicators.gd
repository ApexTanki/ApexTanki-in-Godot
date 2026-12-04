class_name BattleEffectIndicators
extends Control
## The effects row of a user title (docs/BATTLE_HUD_SPEC.md §6.2; supplies rebuild, owner request of 2026-09-24: TankiVerse
## parity) — client-main `alternativa/tanks/display/usertitle/UserTitle.as` (the row) and `EffectIndicator.as` (each
## icon), shared by the local tank's bars ([BattleHealthBars]) and the other tanks' titles ([BattleUserTitles]).
##
## Four indicators in the reference order FIRST_AID, ARMOR, POWER, SPEED (`inventoryItemTypes`, UserTitle.as:44 — the
## ULTIMATE one has no counterpart in the target) with the 18×18 `EffectIndicator_icon{Health,Armor,Power,Nitro}Cls`
## art (EffectIndicator.as:21-67); none for the mine. The visible ones are packed on a 16 px grid 4 px apart and centred
## by the reference formula `x = ((textureW + 6) − n·16 − (n − 1)·4) >> 1` (UserTitle.as:300-332) — this node's origin
## is the title texture's top-left, [member texture_width] its width, [member row_y] the row's top
## (`effectIndicatorsY`, :434-439).
##
## Each indicator's life (EffectIndicator.as:45-189): `show(duration)` restarts its clock and blinks it from 3000 ms
## before the end (the repair kit for its whole life, interval decrement 0); `hide()` blinks it down to alpha 0, then it
## is removed and the row re-packs; an indicator shown but not drawn yet is removed at once.

## `EFFECTS_ICON_SIZE` / `EFFECTS_SPACING_X` / `TEXTURE_MARGIN` (UserTitle.as:33-42).
const ICON_SIZE: int = 16
const SPACING_X: int = 4
const TEXTURE_MARGIN_2: int = 6
## `EFFECT_WARNING_TIME` (UserTitle.as:28) and the repair kit's 100000 (:509).
const EFFECT_WARNING_TIME: int = 3000
const FIRST_AID_BLINKING_TIME: int = 100000
## `new EffectIndicator(type, time, this, 300, 30 | 0)` (UserTitle.as:505-515) → `Blinker(300, 20, decrement, 0.2, 1, 10)`
## (EffectIndicator.as:26, :55).
const BLINK_INITIAL_INTERVAL: int = 300
const BLINK_MIN_INTERVAL: int = 20
const BLINK_DECREMENT: int = 30
const FIRST_AID_BLINK_DECREMENT: int = 0
const MIN_ALPHA: float = 0.2
const BLINK_SPEED_COEFF: float = 10.0
## Effect ids (the wire's `battle.effect.*` ids) in the reference order, and their icon art.
const ORDER: Array[String] = ["repair_kit", "double_armor", "double_damage", "nitro"]
const ICON_SYMBOLS: Dictionary[String, String] = {
	"repair_kit": "alternativa.tanks.display.usertitle.EffectIndicator_iconHealthCls",
	"double_armor": "alternativa.tanks.display.usertitle.EffectIndicator_iconArmorCls",
	"double_damage": "alternativa.tanks.display.usertitle.EffectIndicator_iconPowerCls",
	"nitro": "alternativa.tanks.display.usertitle.EffectIndicator_iconNitroCls",
}

## `STATE_HIDDEN` / `STATE_PREPARED` / `STATE_VISIBLE` / `STATE_HIDING` (EffectIndicator.as:17-20).
const STATE_HIDDEN: int = 1
const STATE_PREPARED: int = 2
const STATE_VISIBLE: int = 4
const STATE_HIDING: int = 8


## One `EffectIndicator`.
class Indicator:
	extends RefCounted
	var effect_id: String = ""
	var texture: Texture2D = null
	var blinking_time: int = 0
	var blinker: Blinker = null
	var state: int = STATE_HIDDEN
	var alpha: float = 1.0
	var blinking_start_time: int = 0
	var blinking: bool = false
	var x: int = 0
	var y: int = 0
	## Drawn at least once since it was shown (the reference draws a PREPARED indicator on its first update).
	var drawn: bool = false

	func is_visible_state() -> bool:
		return (state & STATE_VISIBLE) != 0

	func is_hidden() -> bool:
		return state == STATE_HIDDEN


## Title texture width the row is centred in (`textureRect.width`), and the row's top inside the texture.
var texture_width: int = 106:
	set(value):
		texture_width = value
		_numbers_changed = true
		_wake()
var row_y: int = 22:
	set(value):
		row_y = value
		_numbers_changed = true
		_wake()

var _indicators: Array[Indicator] = []
var _num_visible: int = 0
var _numbers_changed: bool = false
var _time_source: Callable = Callable(Time, "get_ticks_msec")
var _last_time: int = -1


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for effect_id: String in ORDER:
		var indicator: Indicator = Indicator.new()
		indicator.effect_id = effect_id
		indicator.texture = ClassicSkin.texture(ICON_SYMBOLS[effect_id])
		var first_aid: bool = effect_id == EffectBlinkerUtil.FIRST_AID_ID
		indicator.blinking_time = FIRST_AID_BLINKING_TIME if first_aid else EFFECT_WARNING_TIME
		indicator.blinker = Blinker.new(BLINK_INITIAL_INTERVAL, BLINK_MIN_INTERVAL,
			FIRST_AID_BLINK_DECREMENT if first_aid else BLINK_DECREMENT, MIN_ALPHA, 1.0, BLINK_SPEED_COEFF)
		_indicators.append(indicator)


func _ready() -> void:
	set_process(_num_visible > 0 or _numbers_changed)


func _process(_delta: float) -> void:
	update_row(_now())


## The clock the row reads, in ms (tools; default Time.get_ticks_msec).
func set_time_source(source: Callable) -> void:
	if source.is_valid():
		_time_source = source
		_last_time = -1


## `UserTitle.showIndicator(id, duration)` (:212-227): an unknown id (the mine) shows nothing.
func show_effect(effect_id: String, duration_ms: int) -> void:
	var indicator: Indicator = _indicator_of(effect_id)
	if indicator == null:
		return
	if indicator.is_hidden():
		_change_visible_number(1)
	# EffectIndicator.show (:81-95): the redraw it asks for is the queue_redraw below.
	indicator.state &= ~STATE_HIDING
	indicator.blinking_start_time = _now() + duration_ms - indicator.blinking_time
	indicator.blinking = false
	indicator.alpha = 1.0
	if indicator.state == STATE_HIDDEN:
		indicator.state = STATE_PREPARED
		indicator.drawn = false
	queue_redraw()
	_wake()


## `UserTitle.hideIndicator(id)` (:228-239) → `EffectIndicator.hide()` (:96-116).
func hide_effect(effect_id: String) -> void:
	var indicator: Indicator = _indicator_of(effect_id)
	if indicator == null:
		return
	if indicator.state == STATE_PREPARED:
		_do_hide(indicator)
		return
	if (indicator.state & (STATE_HIDDEN | STATE_HIDING)) != 0:
		return
	indicator.state |= STATE_HIDING
	indicator.blinker.set_min_value(0.0)
	if not indicator.blinking:
		indicator.blinking_start_time = 0
		indicator.blinker.init(_now())
		indicator.blinking = true
	_wake()


## `UserTitle.hideIndicators()` (:240-251): every indicator blinks out.
func hide_all() -> void:
	for effect_id: String in ORDER:
		hide_effect(effect_id)


## Drops every indicator at once, without the blink (the title is freed / the battle screen is cleared).
func clear_now() -> void:
	for indicator: Indicator in _indicators:
		indicator.state = STATE_HIDDEN
		indicator.drawn = false
		indicator.blinking = false
		indicator.alpha = 1.0
	_num_visible = 0
	_numbers_changed = true
	queue_redraw()


## One frame of the row (`UserTitle.updateEffectIndicators`, :300-333, and `EffectIndicator.update`, :137-156).
func update_row(now: int) -> void:
	var delta: int = 0 if _last_time < 0 else now - _last_time
	_last_time = now
	var redraw: bool = false
	if _numbers_changed:
		_numbers_changed = false
		redraw = true
		var x: int = ((texture_width + TEXTURE_MARGIN_2) - _num_visible * ICON_SIZE - (_num_visible - 1) * SPACING_X) >> 1
		for indicator: Indicator in _indicators:
			if not indicator.is_hidden():
				indicator.x = x
				indicator.y = row_y
				x += ICON_SIZE + SPACING_X
	for indicator: Indicator in _indicators:
		if indicator.state == STATE_HIDDEN:
			continue
		if not indicator.drawn:
			indicator.drawn = true
			redraw = true
		if now > indicator.blinking_start_time:
			redraw = _update_blinking(indicator, now, delta) or redraw
		if indicator.state == STATE_PREPARED:
			indicator.state = STATE_VISIBLE
	if redraw:
		queue_redraw()
	if _num_visible <= 0 and not _numbers_changed:
		set_process(false)


## Whether any indicator is shown or still blinking out.
func has_indicators() -> bool:
	return _num_visible > 0


## The row as drawn (tools): one entry per indicator not hidden, in row order — `{ effect, x, y, alpha, hiding,
## blinking, state }`, x / y in title-texture pixels.
func row_state() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for indicator: Indicator in _indicators:
		if indicator.is_hidden():
			continue
		result.append({
			"effect": indicator.effect_id,
			"x": indicator.x,
			"y": indicator.y,
			"alpha": indicator.alpha,
			"hiding": (indicator.state & STATE_HIDING) != 0,
			"blinking": indicator.blinking,
			"state": indicator.state,
		})
	return result


func _draw() -> void:
	for indicator: Indicator in _indicators:
		if indicator.is_hidden() or not indicator.drawn or indicator.texture == null:
			continue
		draw_texture(indicator.texture, Vector2(indicator.x, indicator.y), Color(1.0, 1.0, 1.0, clampf(indicator.alpha,
			0.0, 1.0)))


## `EffectIndicator.updateBlinking` (:157-180). True when the alpha changed.
func _update_blinking(indicator: Indicator, now: int, delta: int) -> bool:
	if indicator.blinking:
		var new_alpha: float = indicator.blinker.update_value(now, delta)
		var changed: bool = not is_equal_approx(new_alpha, indicator.alpha)
		indicator.alpha = new_alpha
		if (indicator.state & STATE_HIDING) != 0 and indicator.alpha <= 0.0:
			_do_hide(indicator)
			return true
		return changed
	indicator.blinker.set_min_value(MIN_ALPHA)
	indicator.blinker.init(now)
	indicator.blinking = true
	return false


## `UserTitle.doHideIndicator` (:252-256) + the state reset of the callers.
func _do_hide(indicator: Indicator) -> void:
	indicator.state = STATE_HIDDEN
	indicator.drawn = false
	_change_visible_number(-1)
	queue_redraw()


## `changeVisibleIndicatorsNumber` (:334-338).
func _change_visible_number(increment: int) -> void:
	_num_visible = maxi(_num_visible + increment, 0)
	_numbers_changed = true


func _indicator_of(effect_id: String) -> Indicator:
	for indicator: Indicator in _indicators:
		if indicator.effect_id == effect_id:
			return indicator
	return null


func _now() -> int:
	return int(_time_source.call())


func _wake() -> void:
	if is_inside_tree():
		set_process(true)
