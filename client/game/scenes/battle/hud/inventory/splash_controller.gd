class_name SplashController
extends RefCounted
## Port of client-main `alternativa/tanks/models/battle/gui/inventory/splash/SplashController.as:10-103` and its colours
## `SplashColor.as:8-61` (docs/BATTLE_HUD_SPEC.md §6.1; owner request of 2026-09-24: TankiVerse parity).
##
## A splash runs linearly from 0 to 1 in SPLASH_SHOW_DURATION ms, then back to 0 in SPLASH_FADE_DURATION ms, and at every
## step applies the reference ColorTransform to the slot's composited layers: multipliers `1 − w`, offsets `colour · w`
## (`interpolate`, :92-103). The port hands (colour, weight) to [member _applier]; the slot's composite shader does the
## maths (scenes/battle/hud/supply_slot_composite.gdshader). The finish-show callback runs once when the show phase ends
## (:71-79).

## `SPLASH_SHOW_DURATION` / `SPLASH_FADE_DURATION` (:10-12), ms.
const SPLASH_SHOW_DURATION: int = 100
const SPLASH_FADE_DURATION: int = 250
## `SplashColor.as:8-24`, 0xRRGGBBAA (`interpolate` reads red from the top byte and alpha from the lowest).
const WHITE: int = 0xFFFFFFFF
const COOLDOWN: int = 0x0000007E
const FIRST_AID: int = 0xBADF1DBF
const ARMOR: int = 0xE3A463BF
const DAMAGE: int = 0xFF6937BF
const NITRO: int = 0xFFE713BF
const MINE: int = 0x00DDADBF
const GOLD: int = 0xFFA913BF
## `SplashColor.getColor(slot)` (:31-61) keyed on the target supply id of each reference slot
## (server-main/inventory.json order: health, armor, double_damage, n2o, mine, gold); anything else is WHITE.
const COLORS_BY_SUPPLY: Dictionary[String, int] = {
	"repair_kit": FIRST_AID,
	"double_armor": ARMOR,
	"double_damage": DAMAGE,
	"nitro": NITRO,
	"mine": MINE,
	"gold": GOLD,
}

## `SplashState` (SHOW / FADE / DONE).
enum State { SHOW, FADE, DONE }

var _state: State = State.DONE
var _start_time: int = 0
var _color: int = WHITE
var _weight: float = 0.0
var _finish_show_callback: Callable = Callable()
## (colour: int 0xRRGGBBAA, weight: float) → the slot's composite.
var _applier: Callable = Callable()
var _clock: Callable = Callable()


## [param applier] receives every `interpolate(colour, weight)`; [param clock] returns the current time in ms (the
## reference reads `getTimer()` in `startFlash`, :44).
func _init(applier: Callable, clock: Callable) -> void:
	_applier = applier
	_clock = clock


## `SplashColor.getColor` for a supply id.
static func color_of(supply_id: String) -> int:
	return int(COLORS_BY_SUPPLY.get(supply_id, WHITE))


## The supply's splash colour without its alpha byte, as an opaque sRGB Color — what the tank highlight glows in (the
## owner request of 2026-10-14: the highlight follows the supplies' colours). WHITE for an unknown id.
static func rgb_of(supply_id: String) -> Color:
	var packed: int = color_of(supply_id)
	return Color8((packed >> 24) & 0xFF, (packed >> 16) & 0xFF, (packed >> 8) & 0xFF)


## `startFlash(colour, callback)` (:39-46).
func start_flash(color: int, finish_show_callback: Callable = Callable()) -> void:
	stop_flash()
	_finish_show_callback = finish_show_callback
	_color = color
	_start_time = int(_clock.call())
	_state = State.SHOW


## `stopFlash()` (:48-55): back to the plain slot at once (weight 0).
func stop_flash() -> void:
	if _state != State.DONE:
		_state = State.DONE
		_interpolate(_color, 0.0)


## `update(now)` (:57-90).
func update(now: int) -> void:
	match _state:
		State.DONE:
			return
		State.SHOW:
			if now < _start_time + SPLASH_SHOW_DURATION:
				_interpolate(_color, float(now - _start_time) / float(SPLASH_SHOW_DURATION))
				return
			_interpolate(_color, 1.0)
			_start_time += SPLASH_SHOW_DURATION + SPLASH_FADE_DURATION
			_state = State.FADE
			if _finish_show_callback.is_valid():
				var callback: Callable = _finish_show_callback
				_finish_show_callback = Callable()
				callback.call()
		State.FADE:
			if now < _start_time:
				_interpolate(_color, float(_start_time - now) / float(SPLASH_FADE_DURATION))
				return
			stop_flash()


func is_active() -> bool:
	return _state != State.DONE


func get_weight() -> float:
	return _weight


func get_color() -> int:
	return _color


func _interpolate(color: int, weight: float) -> void:
	_weight = weight
	if _applier.is_valid():
		_applier.call(color, weight)
