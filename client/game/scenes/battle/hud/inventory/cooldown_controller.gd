class_name CooldownController
extends RefCounted
## Port of client-main `alternativa/tanks/models/battle/gui/inventory/cooldown/CooldownController.as` (docs/BATTLE_HUD_SPEC.md
## §3; owner request of 2026-09-24: TankiVerse parity): the dark cooldown disc (`HudInventoryIcon_darkClass`) of one
## supply slot.
##
## * `activate(now, ms, effect_active, depended)`: `start = now`, `duration = ms`, then the 100 ms fill mode — a splash in
##   the slot colour for the MINE / GOLD own cooldown, otherwise SplashColor.COOLDOWN, none while an effect runs
##   (:141-185). Nothing is drawn during the fill; its end draws [0, e) (:187-193).
## * `changeTime(now, ms, …)` (dependent cooldowns, :195-235): on a running cooldown only a time that exceeds the remaining
##   one by more than TOLERANCE extends it (ADDING tween + COOLDOWN splash when no effect runs, :259-289); on an idle slot
##   it starts at `now + FILL` with `ms − FILL`.
## * `update(now, e)`: progress `(now − start) / duration`; the disc shows [progress, e) only while progress < e — the
##   effect disc covers [e, 1) above it (:56-95).
##
## Not ported (overdrive only, not in the target): `activateInfinite`, `setCooldownDuration`, `startCooldownNow`, and the
## `_fixProgress*` bookkeeping they feed (always 0 on the supply path).

const FILL_MS: int = 100
const ADDING_MS: int = 100
const TOLERANCE_MS: int = 300
## `needActivateWithSplash` (:182-185): the own cooldown of these slots flashes in the slot colour.
const SPLASH_OWN_COOLDOWN_IDS: Array[String] = ["mine", "gold"]

var _supply_id: String = ""
var _view: CooldownIndicator = null
var _splash: SplashController = null
var _finish_callback: Callable = Callable()
var _finish_fill_callback: Callable = Callable()
var _clock: Callable = Callable()
var _start_time: int = 0
var _duration_time: int = 0
var _is_active: bool = false
var _is_fill_effect: bool = false
var _is_adding_effect: bool = false
var _progress: float = 1.0
var _fill_progress: float = 1.0
var _adding_progress: float = 1.0
var _effect_progress: float = 1.0
var _fill_tween_start: int = -1
var _fill_tween_from: float = 1.0
var _adding_tween_start: int = -1
var _adding_tween_from: float = 1.0


func _init(supply_id: String, view: CooldownIndicator, splash: SplashController, finish_callback: Callable,
		finish_fill_callback: Callable, clock: Callable) -> void:
	_supply_id = supply_id
	_view = view
	_splash = splash
	_finish_callback = finish_callback
	_finish_fill_callback = finish_fill_callback
	_clock = clock


var is_active: bool:
	get:
		return _is_active


## `update(now, effectProgress)` (:56-83).
func update(now: int, effect_progress: float) -> void:
	_effect_progress = effect_progress
	_advance_tweens(now)
	if not _is_active:
		return
	if _is_fill_effect or _is_adding_effect:
		return
	if now >= _start_time:
		_progress = _calculate_progress(now)
		if _progress > 1.0:
			_progress = 1.0
			finish()
	_set_progress(_progress, effect_progress)


## `finish()` (:97-105).
func finish() -> void:
	_is_active = false
	_start_time = -1
	_view.set_progress(0.0, 0.0)
	if _finish_callback.is_valid():
		_finish_callback.call()


## `destroy()` (:126-139).
func destroy() -> void:
	if _is_active:
		_is_active = false
		_is_fill_effect = false
		_is_adding_effect = false
		_start_time = -1
		_view.set_progress(0.0, 0.0)
		_fill_tween_start = -1
		_adding_tween_start = -1


## `activate(now, ms, effectActive, depended)` (:141-153).
func activate(now: int, ms: int, effect_active: bool, depended: bool) -> void:
	if ms <= 0:
		return
	_is_active = true
	_start_time = now
	_duration_time = ms
	_activate_fill_mode(now, effect_active, depended)


## `changeTime(now, ms, effectActive, depended)` (:195-235).
func change_time(now: int, ms: int, effect_active: bool, depended: bool) -> void:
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
				_activate_adding_effect(now, ms, effect_active, depended)
	else:
		activate(now + FILL_MS, ms - FILL_MS, effect_active, depended)


## Fraction of the cooldown elapsed (tools).
func get_progress() -> float:
	return _progress


## Milliseconds of cooldown left on this slot's clock (tools).
func remaining_ms() -> int:
	return maxi(_get_remaining_time(), 0) if _is_active else 0


## `setProgress(c, e)` (:85-95): the dark wedge only while it is not covered by the effect.
func _set_progress(cooldown_progress: float, effect_progress: float) -> void:
	if cooldown_progress < effect_progress:
		_view.set_progress(cooldown_progress, effect_progress)
	else:
		_view.set_progress(0.0, 0.0)


## `calculateProgress` (:107-114) without the overdrive-only fix point.
func _calculate_progress(now: int) -> float:
	if _duration_time <= 0:
		return 2.0
	return float(now - _start_time) / float(_duration_time)


## `activateFillMode(effectActive, depended)` (:155-180).
func _activate_fill_mode(_now: int, effect_active: bool, depended: bool) -> void:
	if _is_fill_effect:
		return
	_is_fill_effect = true
	if not effect_active:
		if SPLASH_OWN_COOLDOWN_IDS.has(_supply_id) and not depended:
			_splash.start_flash(SplashController.color_of(_supply_id))
		else:
			_splash.start_flash(SplashController.COOLDOWN)
	_progress = 0.0
	_fill_progress = 1.0
	_view.set_progress(_fill_progress, 1.0)
	_fill_tween_from = _fill_progress
	# The tween starts when it is created (TweenLite reads the real clock), also for a dependent cooldown whose `now`
	# argument is already `now + FILL`.
	_fill_tween_start = int(_clock.call())


## `onCompleteFill` (:187-193).
func _on_complete_fill() -> void:
	_fill_progress = 0.0
	_set_progress(0.0, _effect_progress)
	if _finish_fill_callback.is_valid():
		_finish_fill_callback.call()
	_is_fill_effect = false


## `activateAddingEffect` (:259-282).
func _activate_adding_effect(now: int, ms: int, effect_active: bool, depended: bool) -> void:
	if _is_adding_effect:
		change_time(now, ms, effect_active, depended)
		return
	var duration: int = ms - ADDING_MS
	if duration > TOLERANCE_MS:
		_is_adding_effect = true
		if not effect_active:
			_splash.start_flash(SplashController.COOLDOWN)
		_start_time = now + ADDING_MS
		_duration_time = duration
		_adding_progress = _progress
		_adding_tween_from = _adding_progress
		_adding_tween_start = now


## `onCompleteAdding` (:284-289).
func _on_complete_adding() -> void:
	_adding_progress = 0.0
	_set_progress(0.0, _effect_progress)
	_is_adding_effect = false


## `getRemainingTime` (:291-298) on the injected clock.
func _get_remaining_time() -> int:
	if _duration_time == 0 or _start_time == -1:
		return 0
	return _duration_time - (int(_clock.call()) - _start_time)


## The two TweenLite tweens (fillProgress / addingProgress → 0 in 0.1 s, easeOut), started when the call was made.
func _advance_tweens(now: int) -> void:
	if _fill_tween_start >= 0:
		var t: float = float(now - _fill_tween_start) / float(FILL_MS)
		if t >= 1.0:
			_fill_tween_start = -1
			_on_complete_fill()
		else:
			_fill_progress = _fill_tween_from * (1.0 - EffectController.ease_out(t))
	if _adding_tween_start >= 0:
		var t: float = float(now - _adding_tween_start) / float(ADDING_MS)
		if t >= 1.0:
			_adding_tween_start = -1
			_on_complete_adding()
		else:
			_adding_progress = _adding_tween_from * (1.0 - EffectController.ease_out(t))
