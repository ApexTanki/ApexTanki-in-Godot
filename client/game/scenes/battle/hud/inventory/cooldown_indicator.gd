class_name CooldownIndicator
extends RefCounted
## Port of client-main `alternativa/tanks/models/battle/gui/inventory/cooldown/CooldownIndicator.as` with its
## `utils/graphics/SectorMask.as:40-56` (docs/BATTLE_HUD_SPEC.md §6.1): one 40×40 disc bitmap masked to a wedge.
##
## `setProgress(a, b)` shows the wedge from angle a·360° to b·360°, measured from 12 o'clock clockwise (SectorMask starts
## its arc at `a·360 − 90` degrees in Flash's y-down space, i.e. straight up, and sweeps clockwise by `(b − a)·360`), with
## a radius of half the diagonal rounded up, so the corners are covered (SectorMask.as:37). A mask with nothing drawn
## hides the bitmap, which is also the state before the first call.
##
## The view is a radial [TextureProgressBar] (fill mode clockwise) held at its maximum value: Godot's radial fill starts at
## 12 o'clock and runs clockwise, so `radial_initial_angle = a·360` and `radial_fill_degrees = (b − a)·360` draw exactly
## that wedge, clipped to the texture's rect. tools/supply_hud_check.gd pins the direction with a pixel test.

var _view: TextureProgressBar = null
var _start: float = 0.0
var _end: float = 0.0
## Whether set_progress was ever called (SectorMask's `_startProgress` / `_endProgress` start undefined).
var _drawn: bool = false


func _init(view: TextureProgressBar) -> void:
	_view = view
	if _view != null:
		_view.fill_mode = TextureProgressBar.FILL_CLOCKWISE
		_view.min_value = 0.0
		_view.max_value = 1.0
		_view.step = 0.0
		_view.value = 1.0
		_view.visible = false


## `setProgress(start, end)` (SectorMask.as:40-56): unchanged values draw nothing new (:42-45).
func set_progress(start: float, end: float) -> void:
	if _drawn and is_equal_approx(start, _start) and is_equal_approx(end, _end):
		return
	_drawn = true
	_start = start
	_end = end
	if _view == null:
		return
	var from_degrees: float = 360.0 * clampf(start, 0.0, 1.0)
	var sweep: float = 360.0 * clampf(end, 0.0, 1.0) - from_degrees
	if sweep <= 0.0:
		_view.visible = false
		return
	_view.radial_initial_angle = from_degrees
	_view.radial_fill_degrees = sweep
	_view.value = _view.max_value
	_view.visible = true


## The wedge last drawn, `[start, end]` as fractions of a turn (tools).
func get_arc() -> Vector2:
	return Vector2(clampf(_start, 0.0, 1.0), clampf(_end, 0.0, 1.0)) if _drawn else Vector2.ZERO


## Whether any part of the disc is on screen.
func is_showing() -> bool:
	return _drawn and clampf(_end, 0.0, 1.0) > clampf(_start, 0.0, 1.0)
