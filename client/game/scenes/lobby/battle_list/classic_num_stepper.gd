class_name ClassicNumStepper
extends Control
## The reference create form's number stepper: `controls.NumStepper`
## (TankiVerse-main/client-main/src/controls/NumStepper.as; docs/BATTLE_SPEC.md §8.8).
##
## What it is, from NumStepper.as, with this control's own origin moved 18 px up so its caption is INSIDE its rect (the
## reference draws the caption at y = -18, above its own origin; keeping it inside lets the form lay the stepper out and a
## check measure it as one box):
##   - the caption at (18, 0) (`_labell.x = 18; _labell.y = -18`, :88-96);
##   - the icon at (0, 26): a `BattleInfoIcons` frame (`_icon.y = 8`, :80-84), or the points icon
##     `NumStepper_pointIcon` at (-2, 23) for [member icon_frame] 100 (`bitmap.y = 5; bitmap.x = -2`, :73-78);
##   - a text field 55 px wide at x 19 (`tf.width = 55; tf.x = 19`, :42-45), digits only, at most 5 characters,
##     centred (:48-50);
##   - the `StepperButton` art (20 x 31, frames 1 idle / 2 up held / 3 down held) at x 75 (`button.x = 75`, :47): a press
##     on its upper half (mouse y < 15) steps up, on its lower half steps down, and never past the bounds (:153-160);
##   - a value of 0 shows "—" unless the field has focus (`draw()`, :168-181); focusing a "—" empties the field
##     (`clearTF`, :138-144); the typed value is clamped to [min, max] when the field loses focus or changes (:146-151).
## So the whole control is 95 x 49 (the reference's 95 x 31 plus the 18 px caption row).
##
## Supplies rebuild (owner request of 2026-09-24: TankiVerse parity; SUPPLIES_DESIGN §5.4) — generalised in place for the
## garage's supply quantity (ItemInfoPanel.as:501-507, 1618-1637):
##   - [member show_caption] false drops the caption row: the control is the reference's own 95 x 31 box, its origin the
##     reference origin (the garage stepper has no caption);
##   - [member enabled] false is NumStepper's `enabled = false` (NumStepper.as:112-131): the arrow listeners go and the
##     field becomes read-only (`TextFieldType.DYNAMIC`, not selectable); the caller's `alpha = 0.7` of ItemInfoPanel
##     (:1628-1636) is applied here with it ([constant DISABLED_ALPHA]).

signal number_changed(new_value: int)

const WIDTH: float = 95.0
const HEIGHT: float = 49.0
## Where the reference's origin sits inside this control: everything below is the reference's y + 18.
const TOP: float = 18.0
const FIELD_X: float = 19.0
const FIELD_WIDTH: float = 55.0
const FIELD_HEIGHT: float = 30.0
const BUTTON_X: float = 75.0
const BUTTON_SIZE: Vector2 = Vector2(20.0, 31.0)
## The button's upper half steps up: `button.mouseY < 15` (NumStepper.as:155).
const BUTTON_SPLIT_Y: float = 15.0
const ICON_Y: float = 8.0
const POINT_ICON_OFFSET: Vector2 = Vector2(-2.0, 5.0)
## `icon = 100` selects the points icon instead of a BattleInfoIcons frame (NumStepper.as:73).
const POINT_ICON: int = 100
const EMPTY_TEXT: String = "—"
const MAX_CHARS: int = 5
## ItemInfoPanel.as:1630, :1636: `inventoryNumStepper.alpha = 0.7` while it is disabled.
const DISABLED_ALPHA: float = 0.7

## The caption, a translation key (drawn with tr()).
@export var caption: String = "":
	set(value):
		caption = value
		if is_node_ready():
			_caption_label.text = value
## A `BattleInfoIcons` frame (1..9) or [constant POINT_ICON]; 0 draws no icon.
@export var icon_frame: int = 0:
	set(value):
		icon_frame = value
		queue_redraw()
@export var min_value: int = 0:
	set(new_min):
		min_value = new_min
		_set_value_internal(maxi(value, min_value), false)
@export var max_value: int = 10:
	set(new_max):
		max_value = new_max
		_set_value_internal(mini(value, max_value), false)
## The amount one press changes the value by (`NumStepper(step)`, 10 for the points limit).
@export var step: int = 1
## False: no caption row (see the header); the control is 95 x 31 and everything sits 18 px higher.
@export var show_caption: bool = true:
	set(new_show):
		show_caption = new_show
		_top = TOP if new_show else 0.0
		custom_minimum_size = Vector2(WIDTH, HEIGHT - TOP + _top)
		if is_node_ready():
			_layout_children()
## NumStepper.enabled (see the header): false ignores the arrows and makes the field read-only, at alpha 0.7.
@export var enabled: bool = true:
	set(new_enabled):
		enabled = new_enabled
		modulate.a = 1.0 if new_enabled else DISABLED_ALPHA
		if is_node_ready():
			_apply_enabled()
@export var value: int = 0:
	get:
		return _value
	set(new_value):
		_set_value_internal(new_value, false)

## The stored value; [member value] reads and writes it through its accessors.
var _value: int = 0
## Where the reference origin sits: TOP with the caption row, 0 without it ([member show_caption]).
var _top: float = TOP

## 1 idle, 2 held on the upper half, 3 held on the lower half (the StepperButton frames).
var _button_frame: int = 1
var _field: LineEdit
var _caption_label: Label


func _init() -> void:
	custom_minimum_size = Vector2(WIDTH, HEIGHT)
	mouse_filter = Control.MOUSE_FILTER_PASS


func _ready() -> void:
	_caption_label = Label.new()
	_caption_label.name = "Caption"
	_caption_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption_label.position = Vector2(18.0, 0.0)
	_caption_label.size = Vector2(WIDTH + 40.0, TOP)
	_caption_label.add_theme_font_size_override("font_size", 12)
	_caption_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_caption_label.text = caption
	_caption_label.visible = show_caption
	add_child(_caption_label)
	_field = LineEdit.new()
	_field.name = "Field"
	_field.position = Vector2(FIELD_X, _top)
	_field.size = Vector2(FIELD_WIDTH, FIELD_HEIGHT)
	_field.custom_minimum_size = Vector2(FIELD_WIDTH, FIELD_HEIGHT)
	_field.max_length = MAX_CHARS
	_field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_field.context_menu_enabled = false
	_field.select_all_on_focus = true
	add_child(_field)
	_field.text_changed.connect(_on_field_text_changed)
	_field.text_submitted.connect(_on_field_text_submitted)
	_field.focus_entered.connect(_on_field_focus_entered)
	_field.focus_exited.connect(_on_field_focus_exited)
	size = Vector2(WIDTH, HEIGHT - TOP + _top)
	_apply_enabled()
	_show_value()


## Re-places the caption and the field after [member show_caption] changed.
func _layout_children() -> void:
	_caption_label.visible = show_caption
	_field.position = Vector2(FIELD_X, _top)
	size = Vector2(WIDTH, HEIGHT - TOP + _top)
	queue_redraw()


## NumStepper.enabled (:112-131): the field is an input only while enabled.
func _apply_enabled() -> void:
	if _field == null:
		return
	_field.editable = enabled
	_field.selecting_enabled = enabled
	_field.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
	if not enabled and _field.has_focus():
		_field.release_focus()
	if not enabled and _button_frame != 1:
		_button_frame = 1
		queue_redraw()


## Sets the value (clamped) without emitting [signal number_changed]: what the form uses when a map or a mode change
## resets the stepper, as the reference's `value` setter does.
func set_value_no_signal(new_value: int) -> void:
	_set_value_internal(new_value, false)


## The rectangle of the arrow button, in this control's coordinates (tools press it through this).
func button_rect() -> Rect2:
	return Rect2(Vector2(BUTTON_X, _top), BUTTON_SIZE)


## One press on the arrow button: [param up] steps up, otherwise down (NumStepper.as:153-160) — what a click on the
## button's upper or lower half does, and what the checks call.
func press_step(up: bool) -> void:
	if not enabled:
		return
	_commit_field_text()
	var next: int = mini(value, max_value)
	if up:
		next += step if next < max_value else 0
	else:
		next -= step if next > min_value else 0
	_set_value_internal(next, true)


func _gui_input(event: InputEvent) -> void:
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	if button_event == null or button_event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not enabled:
		return
	if not button_rect().has_point(button_event.position):
		if not button_event.pressed and _button_frame != 1:
			_button_frame = 1
			queue_redraw()
		return
	if button_event.pressed:
		var up: bool = button_event.position.y - _top < BUTTON_SPLIT_Y
		_button_frame = 2 if up else 3
		press_step(up)
	else:
		_button_frame = 1
	queue_redraw()
	accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and _button_frame != 1:
		_button_frame = 1
		queue_redraw()


func _draw() -> void:
	var icon: Texture2D = null
	var icon_position: Vector2 = Vector2(0.0, _top + ICON_Y)
	if icon_frame == POINT_ICON:
		icon = ClassicSkin.texture("controls.NumStepper_pointIcon")
		icon_position = Vector2(POINT_ICON_OFFSET.x, _top + POINT_ICON_OFFSET.y)
	elif icon_frame > 0:
		icon = ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % icon_frame)
	if icon != null:
		draw_texture(icon, icon_position)
	var button: Texture2D = ClassicSkin.texture("controls.StepperButton@%d" % _button_frame)
	if button != null:
		draw_texture(button, Vector2(BUTTON_X, _top))


func _set_value_internal(new_value: int, emit: bool) -> void:
	var clamped: int = clampi(new_value, min_value, maxi(min_value, max_value))
	var changed: bool = clamped != _value
	_value = clamped
	_show_value()
	if changed and emit:
		number_changed.emit(clamped)


func _show_value() -> void:
	if _field == null:
		return
	# 0 reads "—" unless the field is being edited (NumStepper.as:168-181).
	_field.text = str(value) if value > 0 or _field.has_focus() else EMPTY_TEXT


func _commit_field_text() -> void:
	if _field == null or not _field.has_focus():
		return
	_on_field_text_changed(_field.text)


func _on_field_text_changed(new_text: String) -> void:
	# `restrict = "0-9"` (NumStepper.as:48): anything that is not a digit is dropped as it is typed.
	var digits: String = ""
	for character: String in new_text:
		if character >= "0" and character <= "9":
			digits += character
	if digits != new_text:
		var caret: int = _field.caret_column
		_field.text = digits
		_field.caret_column = mini(caret, digits.length())
	var typed: int = int(digits) if not digits.is_empty() else 0
	var clamped: int = clampi(typed, min_value, maxi(min_value, max_value))
	var changed: bool = clamped != _value
	_value = clamped
	if changed:
		number_changed.emit(clamped)


func _on_field_text_submitted(_submitted: String) -> void:
	_field.release_focus()


func _on_field_focus_entered() -> void:
	if _field.text == EMPTY_TEXT:
		_field.clear()


func _on_field_focus_exited() -> void:
	_show_value()
