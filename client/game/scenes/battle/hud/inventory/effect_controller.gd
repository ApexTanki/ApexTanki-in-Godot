class_name EffectController
extends RefCounted
## Port of client-main `alternativa/tanks/models/battle/gui/inventory/cooldown/EffectController.as` (docs/BATTLE_HUD_SPEC.md
## §3; owner request of 2026-09-24: TankiVerse parity): the coloured effect disc of one supply slot and its icon blink.
##
## * `changeTime(now, ms)` on an idle slot starts the effect: a slot-colour splash, `start = now + FILL`,
##   `duration = ms − FILL` — only when `ms − FILL > TOLERANCE` (:226-265; the controller still counts as active
##   otherwise and finishes on the next update, as the reference does with its zero duration). On a running effect a new
##   time that exceeds the remaining one by more than TOLERANCE restarts the clock with the ADDING tween and a splash
##   (:143-180, :284-311); a smaller difference is absorbed.
## * `update(now)`: progress `(now − start) / duration`; the disc shows the wedge [progress, 1) (`setProgress(progress,
##   1)`, :100-106); past 1 the effect finishes (:209-218). While the fill or adding tween runs nothing new is drawn
##   (:96-99). In the last [method EffectBlinkerUtil.get_blinking_period] ms the icon alpha blinks (:84-95, :190-207).
##
## Flash's TweenLite (`utils/tweener/TweenLite.as`, default ease `easeOut` = 1 − (1 − t)², :219-222) is replaced by a
## tween evaluated on the same clock at each update (ASSUMPTION: the reference ticks its tweens on the same frame
## event; the order inside one frame is not observable).

## `InventoryCooldownItem.FILL_EFFECT_TIME_IN_SEC` / `ADDING_EFFECT_TIME_IN_SEC` / `TOLERANCE_EFFECT_TIME` (:10-14), ms.
const FILL_MS: int = 100
const ADDING_MS: int = 100
const TOLERANCE_MS: int = 300

var _supply_id: String = ""
var _view: CooldownIndicator = null
var _icons: InventoryIcons = null
var _splash: SplashController = null
var _finish_callback: Callable = Callable()
var _finish_fill_callback: Callable = Callable()
var _clock: Callable = Callable()
var _start_time: int = 0
var _duration_time: int = 0
var _is_fill_effect: bool = false
var _is_adding_effect: bool = false
var _is_active: bool = false
## CooldownProgressData (`reset` → 1, CooldownProgressData.as:21-26).
var _progress: float = 1.0
var _fill_progress: float = 1.0
var _adding_progress: float = 1.0
## The running tweens: start time (−1 = none) and start value; both run to 0.
var _fill_tween_start: int = -1
var _fill_tween_from: float = 1.0
var _adding_tween_start: int = -1
var _adding_tween_from: float = 1.0
var _blinker: Blinker = null
var _blinking_period: int = 0
var _last_update_time: int = -1
var _blinker_inited: bool = false
var _effect_stopped: bool = false


func _init(supply_id: String, icons: InventoryIcons, view: CooldownIndicator, splash: SplashController,
		finish_callback: Callable, finish_fill_callback: Callable, clock: Callable) -> void:
	_supply_id = supply_id
	_icons = icons
	_view = view
	_splash = splash
	_finish_callback = finish_callback
	_finish_fill_callback = finish_fill_callback
	_clock = clock
	_blinking_period = EffectBlinkerUtil.get_blinking_period(supply_id)
	_blinker = EffectBlinkerUtil.create_blinker(supply_id)


## TweenLite's default `easeOut` (TweenLite.as:219-222).
static func ease_out(t: float) -> float:
	var inverse: float = 1.0 - clampf(t, 0.0, 1.0)
	return 1.0 - inverse * inverse


## `update(now)` (:69-107).
func update(now: int) -> void:
	_advance_tweens(now)
	if not _is_active:
		return
	if _last_update_time < 0:
		_last_update_time = now
	else:
		var delta: int = now - _last_update_time
		_last_update_time = now
		if now - _start_time > _duration_time - _blinking_period:
			if not _effect_stopped:
				_blink_icon(now, delta)
		elif _blinker_inited:
			_reset_vars_for_blink()
	if _is_fill_effect or _is_adding_effect:
		return
	_progress = _calculate_progress(now, _start_time, _duration_time)
	if _progress > 1.0:
		_progress = 1.0
		_finish()
		return
	_view.set_progress(_progress, 1.0)


var is_active: bool:
	get:
		return _is_active


## `destroy()` (:114-128).
func destroy() -> void:
	if _is_active:
		_is_active = false
		_is_fill_effect = false
		_is_adding_effect = false
		_start_time = -1
		_duration_time = 0
		_progress = 1.0
		_fill_progress = 1.0
		_adding_progress = 1.0
		_view.set_progress(0.0, 0.0)
		_fill_tween_start = -1
		_adding_tween_start = -1
		_reset_vars_for_blink()


## `getProgress()` (:130-141): what the cooldown disc uses as its upper bound.
func get_progress() -> float:
	if _is_adding_effect:
		return _adding_progress
	if _is_fill_effect:
		return _fill_progress
	return _progress


## `changeTime(now, ms)` (:143-180).
func change_time(now: int, ms: int) -> void:
	_effect_stopped = false
	if _is_active:
		var remaining: int = _get_remaining_time()
		var difference: int = ms - remaining
		if difference > TOLERANCE_MS:
			if _is_fill_effect or _is_adding_effect:
				var extra: int = 0
				if _is_fill_effect:
					extra = ms - (remaining + FILL_MS)
				if _is_adding_effect:
					extra = ms - (remaining + ADDING_MS)
				if extra > TOLERANCE_MS:
					_duration_time += extra
			else:
				_activate_adding_effect(now, ms)
	else:
		_activate(now, ms)


## `stopEffect()` (:182-188).
func stop_effect() -> void:
	_reset_vars_for_blink()
	_effect_stopped = true
	_start_time = -1
	_duration_time = 0


func is_fill_or_adding() -> bool:
	return _is_fill_effect or _is_adding_effect


## Milliseconds of effect left on this slot's clock (tools).
func remaining_ms() -> int:
	return maxi(_get_remaining_time(), 0) if _is_active else 0


func _blink_icon(now: int, delta: int) -> void:
	if _blinker_inited:
		var alpha: float = _blinker.update_value(now, delta)
		if not is_equal_approx(alpha, _icons.alpha):
			_icons.alpha = alpha
	else:
		_blinker.set_min_value(EffectBlinkerUtil.MIN_VALUE)
		_blinker.init(now)
		_blinker_inited = true


## `finish()` (:209-218).
func _finish() -> void:
	_is_active = false
	_start_time = -1
	_duration_time = 0
	_reset_vars_for_blink()
	_progress = 1.0
	_fill_progress = 1.0
	_adding_progress = 1.0
	_view.set_progress(_progress, 1.0)
	if _finish_callback.is_valid():
		_finish_callback.call()


## `calculateProgress` (:220-224). A zero duration divides to Infinity in Flash, which finishes the effect at once.
static func _calculate_progress(now: int, start: int, duration: int) -> float:
	if duration <= 0:
		return 2.0
	return float(now - start) / float(duration)


## `activate` (:226-234).
func _activate(now: int, ms: int) -> void:
	if _is_active or ms <= 0:
		return
	_is_active = true
	_activate_fill_effect(now, ms)


## `activateFillEffect` (:244-265).
func _activate_fill_effect(now: int, ms: int) -> void:
	if _is_fill_effect:
		change_time(now, ms)
		return
	var duration: int = ms - FILL_MS
	if duration > TOLERANCE_MS:
		_is_fill_effect = true
		_splash.start_flash(SplashController.color_of(_supply_id))
		_start_time = now + FILL_MS
		_duration_time = duration
		_progress = 0.0
		_fill_progress = 1.0
		_fill_tween_from = _fill_progress
		_fill_tween_start = now


## `onCompleteFill` (:267-273).
func _on_complete_fill() -> void:
	_fill_progress = 0.0
	_view.set_progress(0.0, 1.0)
	if _finish_fill_callback.is_valid():
		_finish_fill_callback.call()
	_is_fill_effect = false


## `getRemainingTime` (:275-282), on the injected clock (the reference reads getTimer()).
func _get_remaining_time() -> int:
	if _duration_time == 0 or _start_time == -1:
		return 0
	return _duration_time - (int(_clock.call()) - _start_time)


## `activateAddingEffect` (:284-304).
func _activate_adding_effect(now: int, ms: int) -> void:
	if _is_adding_effect:
		change_time(now, ms)
		return
	var duration: int = ms - ADDING_MS
	if duration > 0:
		_is_adding_effect = true
		_splash.start_flash(SplashController.color_of(_supply_id))
		_start_time = now + ADDING_MS
		_duration_time = duration
		_adding_progress = _progress
		_adding_tween_from = _adding_progress
		_adding_tween_start = now


## `onCompleteAdding` (:306-311).
func _on_complete_adding() -> void:
	_adding_progress = 0.0
	_view.set_progress(0.0, 1.0)
	_is_adding_effect = false


## `resetVarsForBlink` (:313-317).
func _reset_vars_for_blink() -> void:
	_icons.alpha = 1.0
	_blinker_inited = false


## The two TweenLite tweens of this controller (fillProgress / addingProgress → 0 in 0.1 s, easeOut).
func _advance_tweens(now: int) -> void:
	if _fill_tween_start >= 0:
		var t: float = float(now - _fill_tween_start) / float(FILL_MS)
		if t >= 1.0:
			_fill_tween_start = -1
			_on_complete_fill()
		else:
			_fill_progress = _fill_tween_from * (1.0 - ease_out(t))
	if _adding_tween_start >= 0:
		var t: float = float(now - _adding_tween_start) / float(ADDING_MS)
		if t >= 1.0:
			_adding_tween_start = -1
			_on_complete_adding()
		else:
			_adding_progress = _adding_tween_from * (1.0 - ease_out(t))
