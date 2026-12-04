class_name GarageConfirmAlert
extends Control
## The garage's purchase confirmation (docs/GARAGE_SPEC.md "ConfirmAlert"; supplies rebuild, owner request of 2026-09-24:
## TankiVerse parity, design D11) — client-main `alternativa/tanks/gui/ConfirmAlert.as:49-141`, opened by
## `GarageModel.showConfirmAlert` (GarageModel.as:552-606). Since 2026-10-18 (owner decision r12) it asks before EVERY
## purchase, as RSC does (RSCD alternativa/tanks/model/garage/GarageModel.as:689-730, :438-447): a turret, hull or paint
## bought, the next modification bought ("Buy M{n}"), a supply, a kit, a skin.
##
## RSC's ConfirmAlert (RSCD alternativa/tanks/gui/ConfirmAlert.as:55-120) on top of the geometry below:
##   - the question is BUY for a new item, UPGRADE for the next modification ([method open]'s `question_key`:
##     `GARAGE_CONFIRM_ALERT_BUY_QEUSTION_TEXT` / `..._UPGRADE_QEUSTION_TEXT`, D/lang/EN.json:1035-1036, :1099-1100 — the
##     upgrade's "??" verbatim);
##   - a turret or hull is named with its modification, `itemService.getName` = name + " M" + index
##     (RSCD alternativa/tanks/service/item/Vihew.as:191-199), and shows the `IconGarageMod` indicator, frame index + 1, at
##     (W − 11 − 7 − w + 2, 11 + 7 − 1) (:71-78);
##   - "(n) " only for a count above 1 and never with a modification above 0 (:87-94); the quotes are ASCII in every
##     language (:89, :93).
##
## Geometry (window coordinates, ConfirmAlert.as):
##   - a TankWindow max(104·2 + 11·2 + 7, 164 + 11·4) = 237 px wide (:54);
##   - the green TankWindowInner at (11, 11), 215 × (106 + 22) (:57-62);
##   - the preview at y 22, centred in the inner (P3: the constructor's path puts it 11 px left of centre, :76; the
##     `setPreview` path centres it, :150 — this port always centres);
##   - the question at y = 11 + 106 + 22 + 7 = 146, centred ("Do you confirm the purchase?", :95-100);
##   - the name line `"<name>" (<n>) for` — the "(n) " only for more than one (:103-110) — then the Diamond 2 px after it
##     and 5 px lower, then the cost, its thousands grouped with a space (`Money.numToString`, :99: "17 600"); the three
##     centred as a block (:111-128), 11 px under the question;
##   - height = name bottom + 22 + 33 (:129); "Yes" at x 11 and "No" at x 237 − 104 − 3 = 130, y = height − 11 − 33 + 2
##     (:130-139), each a 96-px DefaultButton ([method ClassicSkin.style_default_button]).
## Around it: GarageModel.showConfirmAlert's `panelModel.blur()` — a full-stage black overlay at alpha 0.5
## (PanelModel.as:1936-1956) — which takes every click and does not close the alert; the window re-centres on resize
## (GarageModel.as:577-581). Keys: the reference has none; Esc answers No here (ASSUMPTION).
##
## The cost is the one [GarageScreen] computes with the server's rounding rule (unit sale price × quantity; ASSUMPTION:
## the reference's alert and button can round a fractional sale price differently, this port has one rule).
##
## SKINS (docs/GARAGE_2017_2019_SPEC.md §5.8; TASK 5): [method open_device] is the original client's
## `DeviceConfirmAlert` (ORIG alternativa/tanks/gui/confirm/DeviceConfirmAlert.as:19-26) — the same alert with the
## 85 × 85 device plate (the slot frame, `DeviceButtonSkin` normal; spec §5.10) centred in the green inner behind the
## icon, and the icon centred on it (`ConfirmAlert.addPreview`, ORIG alternativa/tanks/gui/confirm/ConfirmAlert.as
## :146-152: centred in the inner on both axes, which for the 164 × 106 item previews is the y 22 above). The name line
## carries the skin's own name (spec §5.8; the original writes the word `TEXT_DEVICE` there, :28-31).

signal purchase_confirmed(item_id: String, quantity: int)
signal purchase_cancelled

## ConfirmAlert.as:27-30.
const WINDOW_MARGIN: int = 11
const SPACE_MODULE: int = 7
const PREVIEW_SIZE: Vector2i = Vector2i(164, 106)
const BUTTON_SIZE: Vector2i = Vector2i(104, 33)
## The DefaultButton's own size (controls/DefaultButton.as via ColorButton, 96 px wide).
const DEFAULT_BUTTON_SIZE: Vector2 = Vector2(96, 30)
const WINDOW_WIDTH: int = 237
## PanelModel.blur(): black at alpha 0.5.
const BLOCKER_COLOR: Color = Color(0.0, 0.0, 0.0, 0.5)
## controls/Label.as: MyriadPro 12 px, white, with Flash's 2 px TextField gutter.
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: int = 2
## The device plate of [method open_device]: `DeviceConfirmAlert_devicePlateBitmapClass`, pixel-identical to the slot
## frame (spec §5.10; GR\client_ui.md §5).
const DEVICE_PLATE_SYMBOL: String = "alternativa.tanks.gui.device.DeviceButtonSkin_normalStateClass"
## The question of a new item and of the next modification (GarageModel.as:441).
const QUESTION_BUY_KEY: String = "GARAGE_CONFIRM_BUY_QUESTION"
const QUESTION_UPGRADE_KEY: String = "GARAGE_CONFIRM_UPGRADE_QUESTION"
## `IconGarageMod` (RSCD assets/icons/IconGarageMod.as: `gotoAndStop(mod + 1)`), one frame per modification
## (assets/rsc/garage/README.md: the legacy frames are RSC's, pixel for pixel).
const MOD_INDICATOR_SYMBOL: String = "assets.icons.IconGarageMod@%d"

@onready var _blocker: ColorRect = %Blocker
@onready var _window: Panel = %Window
@onready var _inner: Panel = %Inner
@onready var _preview: TextureRect = %Preview
@onready var _question: Label = %Question
@onready var _name_label: Label = %NameLabel
@onready var _diamond: TextureRect = %Diamond
@onready var _cost_label: Label = %CostLabel
@onready var _mod_indicator: TextureRect = %ModIndicator
@onready var _yes_button: Button = %YesButton
@onready var _no_button: Button = %NoButton

var _item_id: String = ""
## The item's name as the catalog gives it ({locale: text} or a String): localised again by every [method _layout], so a
## language change while the alert is open renames the item too (supplies_review_ui finding 4).
var _item_name: Variant = ""
var _quantity: int = 1
var _cost: int = 0
var _window_height: int = 0
## The device plate behind the icon ([method open_device]); created in _ready(), shown only by that variant.
var _device_plate: TextureRect = null
var _is_device: bool = false
## The modification bought (a turret or hull: the indicator and " M<n>" in the name) or -1 (a paint, a supply, a kit, a
## skin), and the translation key of the question.
var _mod_index: int = -1
var _question_key: String = QUESTION_BUY_KEY
## A hull's level bought ("Level <n>" in the name, no M indicator; owner rebalance of 2026-11-05), -1 for anything else.
var _hull_level: int = -1


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blocker.color = BLOCKER_COLOR
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_window.add_theme_stylebox_override("panel", ClassicSkin.window())
	_inner.add_theme_stylebox_override("panel", ClassicSkin.inner_window("green"))
	for label: Label in [_question, _name_label, _cost_label]:
		label.add_theme_font_override("font", FONT)
		label.add_theme_font_size_override("font_size", FONT_SIZE)
		label.add_theme_color_override("font_color", Color.WHITE)
		label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_diamond.texture = ClassicSkin.texture("assets.Diamond@1")
	_mod_indicator.visible = false
	_mod_indicator.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	# `addChildAt(plate, 2)`: above the window and the inner, under the preview.
	_device_plate = TextureRect.new()
	_device_plate.name = "DevicePlate"
	_device_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_device_plate.visible = false
	_window.add_child(_device_plate)
	_window.move_child(_device_plate, _preview.get_index())
	for button: Button in [_yes_button, _no_button]:
		ClassicSkin.style_default_button(button)
		button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_yes_button.pressed.connect(_on_yes_button_pressed)
	_no_button.pressed.connect(_on_no_button_pressed)
	resized.connect(_center_window)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready() and visible:
		_layout()


## Shows the question for [param quantity] units of [param item_id] for [param cost] crystals, with [param preview] as
## the picture (null: the inner stays empty). [param item_name] is the catalog's name — a {locale: text} dictionary,
## shown in the current language and again after every language change, or a plain String shown as is; empty → the id.
## [param mod_index]: the modification of a turret or hull bought (" M<n>" and the indicator), -1 for anything else;
## [param question_key]: [constant QUESTION_BUY_KEY] or [constant QUESTION_UPGRADE_KEY] (the next modification).
func open(item_id: String, item_name: Variant, quantity: int, cost: int, preview: Texture2D, mod_index: int = -1,
		question_key: String = QUESTION_BUY_KEY, hull_level: int = -1) -> void:
	_item_id = item_id
	_item_name = item_name
	_quantity = maxi(quantity, 1)
	_cost = maxi(cost, 0)
	_preview.texture = preview
	_is_device = false
	_mod_index = maxi(mod_index, -1)
	_hull_level = maxi(hull_level, -1)
	_question_key = question_key
	visible = true
	_layout()


## The question for a skin (see "SKINS" in the header): [param entry_id] is its id,
## [param entry_name] its catalog name ({locale: text} or a String), [param icon] its icon, drawn on the device plate.
func open_device(entry_id: String, entry_name: Variant, cost: int, icon: Texture2D) -> void:
	_item_id = entry_id
	_item_name = entry_name
	_quantity = 1
	_cost = maxi(cost, 0)
	_preview.texture = icon
	_is_device = true
	_mod_index = -1
	_hull_level = -1
	_question_key = QUESTION_BUY_KEY
	visible = true
	_layout()


## Closes without an answer (the garage is left, the session ended).
func close() -> void:
	visible = false


func is_open() -> bool:
	return visible


## "Yes" (tools and the button).
func press_yes() -> void:
	_on_yes_button_pressed()


## "No" (tools, Esc and the button).
func press_no() -> void:
	_on_no_button_pressed()


## The layout as drawn (tools), window coordinates except `window` (viewport): `{ window: Rect2, inner: Rect2,
## preview: Rect2, preview_texture, question: Rect2, question_text, question_key, name: Rect2, name_text, diamond: Rect2,
## cost: Rect2, cost_text, yes: Rect2, no: Rect2, yes_text, no_text, mod_indicator: Rect2 (Rect2() when hidden),
## mod_indicator_texture }`.
func layout_state() -> Dictionary:
	return {
		"window": Rect2(_window.position, _window.size),
		"inner": Rect2(_inner.position, _inner.size),
		"preview": Rect2(_preview.position, _preview.size),
		"preview_texture": _preview.texture,
		"question": Rect2(_question.position - Vector2(TEXT_GUTTER, TEXT_GUTTER), _field_size(_question.text)),
		"question_text": _question.text,
		"question_key": _question_key,
		"mod_indicator": Rect2(_mod_indicator.position, _mod_indicator.size) if _mod_indicator.visible else Rect2(),
		"mod_indicator_texture": _mod_indicator.texture if _mod_indicator.visible else null,
		"name": Rect2(_name_label.position - Vector2(TEXT_GUTTER, TEXT_GUTTER), _field_size(_name_label.text)),
		"name_text": _name_label.text,
		"diamond": Rect2(_diamond.position, _diamond.size),
		"cost": Rect2(_cost_label.position - Vector2(TEXT_GUTTER, TEXT_GUTTER), _field_size(_cost_label.text)),
		"cost_text": _cost_label.text,
		"yes": Rect2(_yes_button.position, _yes_button.size),
		"no": Rect2(_no_button.position, _no_button.size),
		"yes_text": _yes_button.text,
		"no_text": _no_button.text,
		"item_id": _item_id,
		"quantity": _quantity,
		"device_plate": Rect2(_device_plate.position, _device_plate.size) if _device_plate.visible else Rect2(),
	}


## Esc answers No (ASSUMPTION: the reference alert has no keys). Taken here so nothing behind the alert — the in-battle
## garage's own Esc, the battle — sees it.
func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed(&"ui_cancel") or event.is_echo():
		return
	get_viewport().set_input_as_handled()
	press_no()


# --- Layout (ConfirmAlert.as:49-141) -------------------------------------------------------------------------------


func _layout() -> void:
	var width: int = WINDOW_WIDTH
	var inner_size: Vector2i = Vector2i(width - WINDOW_MARGIN * 2, PREVIEW_SIZE.y + WINDOW_MARGIN * 2)
	_inner.position = Vector2(WINDOW_MARGIN, WINDOW_MARGIN)
	_inner.size = Vector2(inner_size)
	var preview_size: Vector2 = _preview.texture.get_size() if _preview.texture != null else Vector2(PREVIEW_SIZE)
	_preview.size = preview_size
	_preview.position = Vector2(WINDOW_MARGIN + ((inner_size.x - int(preview_size.x)) >> 1), WINDOW_MARGIN * 2)
	_device_plate.visible = _is_device
	if _is_device:
		# DeviceConfirmAlert (:22-25) and ConfirmAlert.addPreview (:146-152): the plate and the icon centred in the inner.
		_device_plate.texture = ClassicSkin.texture(DEVICE_PLATE_SYMBOL)
		var plate_size: Vector2 = _device_plate.texture.get_size() if _device_plate.texture != null else Vector2.ZERO
		_device_plate.size = plate_size
		_device_plate.position = Vector2(WINDOW_MARGIN + ((inner_size.x - int(plate_size.x)) >> 1),
			WINDOW_MARGIN + ((inner_size.y - int(plate_size.y)) >> 1))
		_preview.position.y = WINDOW_MARGIN + ((inner_size.y - int(preview_size.y)) >> 1)
	# The modification indicator (:71-78): `IconGarageMod`, frame index + 1, at (W − 11 − 7 − w + 2, 11 + 7 − 1).
	_mod_indicator.visible = _mod_index >= 0
	if _mod_index >= 0:
		# Four frames, M0..M3; M4 shows the full one (TankModel.art_level).
		_mod_indicator.texture = ClassicSkin.texture(MOD_INDICATOR_SYMBOL % (TankModel.art_level(_mod_index) + 1))
		var indicator_size: Vector2 = _mod_indicator.texture.get_size() if _mod_indicator.texture != null else Vector2.ZERO
		_mod_indicator.size = indicator_size
		_mod_indicator.position = Vector2(width - WINDOW_MARGIN - SPACE_MODULE - int(indicator_size.x) + 2,
			WINDOW_MARGIN + SPACE_MODULE - 1)
	_question.text = tr(_question_key)
	var question_field: Vector2 = _field_size(_question.text)
	var question_y: int = WINDOW_MARGIN + PREVIEW_SIZE.y + WINDOW_MARGIN * 2 + SPACE_MODULE
	_place_label(_question, Vector2((width - int(question_field.x)) >> 1, question_y))
	# "(n) " for a count above 1, never with a modification above 0 (:87-94); `itemService.getName` appends " M<n>" to a
	# turret or hull (Vihew.as:191-199).
	var quantity_text: String = "(%d) " % _quantity if _quantity > 1 and _mod_index <= 0 else ""
	var display_name: String = GarageFormat.localized(_item_name, TranslationServer.get_locale())
	if display_name.strip_edges().is_empty():
		display_name = _item_id
	var mod_text: String = " M%d" % _mod_index if _mod_index >= 0 else ""
	if _hull_level >= 0:
		mod_text = " " + tr("GARAGE_LEVEL_FORMAT").format({"n": _hull_level})
	_name_label.text = "\"%s%s\" %s%s" % [display_name, mod_text, quantity_text, tr("GARAGE_CONFIRM_COST_PREFIX")]
	# `Money.numToString(cost, false)` (:99; RSCD controls/Money.as:37-59): "17 600", the modification table's price format.
	_cost_label.text = GarageFormat.price(_cost, GarageFormat.RSC_MONEY_SEPARATOR)
	var name_field: Vector2 = _field_size(_name_label.text)
	var cost_field: Vector2 = _field_size(_cost_label.text)
	var diamond_size: Vector2 = _diamond.texture.get_size() if _diamond.texture != null else Vector2.ZERO
	_diamond.size = diamond_size
	var block_width: int = int(name_field.x + cost_field.x + diamond_size.x) + 2
	var block_x: int = (width - block_width) >> 1
	var name_y: int = question_y + int(question_field.y) + WINDOW_MARGIN
	_place_label(_name_label, Vector2(block_x, name_y))
	_diamond.position = Vector2(block_x + int(name_field.x) + 2, name_y + 5)
	_place_label(_cost_label, Vector2(_diamond.position.x + diamond_size.x, name_y))
	_window_height = name_y + int(name_field.y) + WINDOW_MARGIN * 2 + BUTTON_SIZE.y
	var buttons_y: int = _window_height - WINDOW_MARGIN - BUTTON_SIZE.y + 2
	_yes_button.text = tr("COMMON_YES")
	_no_button.text = tr("COMMON_NO")
	_yes_button.position = Vector2(WINDOW_MARGIN, buttons_y)
	_no_button.position = Vector2(width - BUTTON_SIZE.x - 3, buttons_y)
	for button: Button in [_yes_button, _no_button]:
		button.size = DEFAULT_BUTTON_SIZE
	_window.size = Vector2(width, _window_height)
	_center_window()


## GarageModel.as:577-581: `alert.x = int(stageWidth − width) / 2`, likewise y, again on every resize.
func _center_window() -> void:
	if _window == null:
		return
	var viewport_size: Vector2 = size
	_window.position = Vector2(int(viewport_size.x - _window.size.x) >> 1, int(viewport_size.y - _window.size.y) >> 1)


## A Flash TextField at [param at] (its top-left): the text sits inside the 2 px gutter.
func _place_label(label: Label, at: Vector2) -> void:
	label.position = at + Vector2(TEXT_GUTTER, TEXT_GUTTER)
	label.reset_size()


## An autosized Flash TextField of one line of 12 px MyriadPro: text width and height plus the 2 px gutter on each side.
static func _field_size(text: String) -> Vector2:
	var text_size: Vector2 = FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE)
	return Vector2(ceilf(text_size.x) + 2.0 * TEXT_GUTTER, ceilf(FONT.get_height(FONT_SIZE)) + 2.0 * TEXT_GUTTER)


func _on_yes_button_pressed() -> void:
	if not visible:
		return
	visible = false
	purchase_confirmed.emit(_item_id, _quantity)


func _on_no_button_pressed() -> void:
	if not visible:
		return
	visible = false
	purchase_cancelled.emit()
