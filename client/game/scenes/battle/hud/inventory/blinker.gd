class_name Blinker
extends RefCounted
## Port of client-main `alternativa/tanks/sfx/Blinker.as:18-89` (supplies rebuild, docs/BATTLE_HUD_SPEC.md §6.1; owner
## request of 2026-09-24: TankiVerse parity). A triangle wave between [member min_value] and [member max_value]: the value
## moves at `±speed_coeff · (max − min) / interval` per millisecond, clamped, and turns round every `interval` ms; each
## turn shortens the interval by `interval_decrement` down to `min_interval`.
##
## Used by the supply slot's icon blink (EffectController, through [EffectBlinkerUtil]) and by the effect indicators of
## the user titles (EffectIndicator.as:55). Times are integer milliseconds on whatever clock the caller runs.

var initial_interval: int = 0
var min_interval: int = 0
var interval_decrement: int = 0
var max_value: float = 1.0
var min_value: float = 0.0
var speed_coeff: float = 1.0
var value: float = 1.0
var _speed: float = 0.0
var _value_delta: float = 1.0
var _switch_time: int = 0
var _curr_interval: int = 0


func _init(p_initial_interval: int, p_min_interval: int, p_interval_decrement: int, p_min_value: float,
		p_max_value: float, p_speed_coeff: float) -> void:
	initial_interval = p_initial_interval
	min_interval = p_min_interval
	interval_decrement = p_interval_decrement
	min_value = p_min_value
	max_value = p_max_value
	speed_coeff = p_speed_coeff
	_value_delta = max_value - min_value


## `init(now)` (Blinker.as:28-34): start at the maximum, heading down.
func init(now: int) -> void:
	value = max_value
	_curr_interval = initial_interval
	_speed = _get_speed(-1.0)
	_switch_time = now + _curr_interval


## `setMaxValue` (:35-43): ignored below the minimum.
func set_max_value(p_value: float) -> void:
	if p_value < min_value:
		return
	max_value = p_value
	_value_delta = max_value - min_value


## `setMinValue` (:44-52): ignored above the maximum.
func set_min_value(p_value: float) -> void:
	if p_value > max_value:
		return
	min_value = p_value
	_value_delta = max_value - min_value


## `updateValue(now, delta)` (:53-85).
func update_value(now: int, delta: int) -> float:
	value = value + _speed * float(delta)
	if value > max_value:
		value = max_value
	if value < min_value:
		value = min_value
	if now >= _switch_time:
		if _curr_interval > min_interval:
			_curr_interval -= interval_decrement
			if _curr_interval < min_interval:
				_curr_interval = min_interval
		_switch_time = now + _curr_interval
		_speed = _get_speed(1.0) if _speed < 0.0 else _get_speed(-1.0)
	return value


## `getSpeed` (:86-89).
func _get_speed(direction: float) -> float:
	return direction * speed_coeff * _value_delta / float(maxi(_curr_interval, 1))
