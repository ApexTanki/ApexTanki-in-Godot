class_name GarageDeviceButton
extends Control
## One 85 × 85 slot button of the information panel's "Skins" block (docs/GARAGE_2017_2019_SPEC.md §5.2; TASK 5)
## — the original client's `DeviceButton` (ORIG alternativa/tanks/gui/device/DeviceButton.as; ORIG = the decompiled
## original Tanki Online client, spec §0.2), a `ShopButton` on the `DeviceButtonSkin` art
## (RSCD alternativa/tanks/gui/shop/components/item/base/ShopButton.as; the art is pixel-identical in RSC's library.swf
## and in the original client, spec §5.10).
##
##   - the frame: `DeviceButtonSkin` normal, 85 × 85; the "over" art while the pointer is on a clickable slot
##     (ShopButton.onMouseEvent :51-69); a press moves the button down 1 px (`DOWN_PIXELS`, :11) until it is released or
##     the pointer leaves;
##   - the image, centred `(85 − w) >> 1`, `(85 − h) >> 1` (DeviceButton.setDeviceImage :47-57);
##   - a slot that cannot be clicked shows the 85 × 85 padlock in place of an image and takes no click and no hover
##     (`setUnclickable` :34-39, `DevicesIcons.lockedIcon`).
## The upgrade sale badge of the original (`_discountIcon`, :22-29) is not built (spec §5.10).
##
## Purely presentational: [GarageInfoPanel] feeds it ([method show_image] / [method show_locked] / [method set_busy])
## and listens to [signal slot_pressed].

## A click on a clickable slot.
signal slot_pressed

## `DeviceButtonSkin` normal / over: both 85 × 85.
const BUTTON_SIZE: Vector2 = Vector2(85.0, 85.0)
## ShopButton.as:11.
const DOWN_PIXELS: float = 1.0
const NORMAL_SYMBOL: String = "alternativa.tanks.gui.device.DeviceButtonSkin_normalStateClass"
const OVER_SYMBOL: String = "alternativa.tanks.gui.device.DeviceButtonSkin_overStateClass"
const LOCKED_SYMBOL: String = "alternativa.tanks.gui.device.DeviceButton_lockedIconClass"

## The image shown in the frame (null with the padlock).
var _image: Texture2D = null
var _locked: bool = true
## While a garage request is in flight the slot takes no click, like the footer buttons.
var _busy: bool = false
var _hovered: bool = false
var _down: bool = false


func _init() -> void:
	custom_minimum_size = BUTTON_SIZE
	size = BUTTON_SIZE
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE


func _ready() -> void:
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	_apply_cursor()


# --- Public API ------------------------------------------------------------------------------------------------------


## A clickable slot showing [param image] centred in the frame (the mounted skin's icon, or the slot's
## default icon when nothing is mounted): `setClickable` + `setDeviceImage` / `setDevicesAvailableIcon`.
func show_image(image: Texture2D) -> void:
	_image = image
	_locked = false
	_apply_cursor()
	queue_redraw()


## A slot that cannot be clicked: the padlock (`setUnclickable`).
func show_locked() -> void:
	_image = null
	_locked = true
	_hovered = false
	_down = false
	_apply_cursor()
	queue_redraw()


func is_locked() -> bool:
	return _locked


## The image shown (null with the padlock).
func image() -> Texture2D:
	return _image


func set_busy(is_busy: bool) -> void:
	_busy = is_busy
	if _busy:
		_down = false
	_apply_cursor()
	queue_redraw()


## What a click on the slot does (tools and the click): nothing on a locked slot or while the garage is busy.
func press() -> void:
	if _locked or _busy:
		return
	slot_pressed.emit()


## What the slot draws (tools): `{ locked, over, down, image, image_rect }`, the rectangle in the button's own
## coordinates.
func draw_state() -> Dictionary:
	return {
		"locked": _locked,
		"over": _is_over(),
		"down": _down,
		"image": _image,
		"image_rect": _image_rect(),
	}


# --- Drawing ---------------------------------------------------------------------------------------------------------


func _draw() -> void:
	var offset: Vector2 = Vector2(0.0, DOWN_PIXELS) if _down else Vector2.ZERO
	var frame: Texture2D = ClassicSkin.texture(OVER_SYMBOL if _is_over() else NORMAL_SYMBOL)
	if frame != null:
		draw_texture(frame, offset)
	if _locked:
		var padlock: Texture2D = ClassicSkin.texture(LOCKED_SYMBOL)
		if padlock != null:
			draw_texture(padlock, offset + Vector2(float(int(BUTTON_SIZE.x - padlock.get_width()) >> 1),
				float(int(BUTTON_SIZE.y - padlock.get_height()) >> 1)))
	elif _image != null:
		draw_texture(_image, offset + _image_rect().position)


func _image_rect() -> Rect2:
	if _image == null:
		return Rect2()
	var image_size: Vector2 = _image.get_size()
	return Rect2(Vector2(float(int(BUTTON_SIZE.x - image_size.x) >> 1), float(int(BUTTON_SIZE.y - image_size.y) >> 1)), image_size)


func _is_over() -> bool:
	return _hovered and not _locked and not _busy


func _apply_cursor() -> void:
	# `buttonMode = true` on a clickable slot (ShopButton.init); the plain arrow on a locked one.
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not _locked and not _busy else Control.CURSOR_ARROW


# --- Input -----------------------------------------------------------------------------------------------------------


func _gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button == null or button.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	if _locked or _busy:
		return
	if button.pressed:
		_down = true
		queue_redraw()
	elif _down:
		_down = false
		queue_redraw()
		# A click is a release over the button (Flash's CLICK); one that left the button is not.
		if Rect2(Vector2.ZERO, size).has_point(button.position):
			slot_pressed.emit()


func _on_mouse_entered() -> void:
	_hovered = true
	queue_redraw()


func _on_mouse_exited() -> void:
	# MOUSE_OUT puts the button back up (ShopButton.as:59-61).
	_hovered = false
	_down = false
	queue_redraw()
