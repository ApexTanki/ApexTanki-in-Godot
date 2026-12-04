class_name GarageDevicesWindow
extends Control
## The skins window of the garage (docs/GARAGE_2017_2019_SPEC.md §5.6; TASK 5) — the original client's `ItemSkinsWindow`
## with its `SkinDescription` rows (ORIG alternativa/tanks/gui/skins/ItemSkinsWindow.as, SkinDescription.as; ORIG = the
## decompiled original Tanki Online client, spec §0.2; RSC's two classes have the same design and constants). Slot 0 of
## the information panel's "Skins" block opens it ([method open_skins]) ([GarageScreen]).
## Purely presentational: the garage feeds it ([method open_skins] / [method refresh] / [method set_busy]) and reacts to
## the two *_requested signals; this script never touches NetClient or AppState.
##
## Geometry (window coordinates), all from `ItemSkinsWindow` and `BaseFormWithInner`:
##   - `BaseFormWithInner(509, 450, 24)` (:38): the window is 509 + 2·12 = 533 wide and inner + 24 + 3·12 high, the
##     green inner at (12, 12) (RSCD forms/base/BaseFormWithInner.as:13-29);
##   - the scroll pane at inner (0, 10), 509 × 430, horizontal policy OFF, vertical AUTO, the green bar (:66-76);
##   - the rows from y 6, each `max(row height, 110) + 12` below the one before (`MIN_DEVICE_PANEL_HEIGHT`, :87-100);
##     under the last one a 15-px transparent padding (`fixScrollPaneBottomPadding`, :109-119);
##   - the inner is `min(content + 12, 450)` high, so the window is that + 60 (`fitToContent`, :102-107);
##   - Close, a DefaultButton, at (W − 96 − 12, H − 5 − 30 − 8) (`alignCloseButton`, :143-147);
##   - the header "SKINS" on the header plate (`setHeaderId(TEXT_HEADER_DEVICES)`, :64; the plate and the label
##     are TankiVerse's `TankWindowWithHeader`, TV client-main/src/forms/TankWindowWithHeader.as:51-81, :118-140).
## The pane's picture is cut at the inner's bottom edge when the inner is shorter than 440 (the original's 430-px pane
## then reaches past its inner; nothing of a row is lost, the rows end 27 px above the content's end).
## Around it: the garage's modal overlay, black at alpha 0.5, as the purchase confirmation has ([GarageConfirmAlert]).
##
## Rows of the skins window (`addSkinsPanel`, :87-100; `SkinDescription`):
##   - first the item itself, "Standard settings", with the 66 × 66 default skin icon — "Equipped" (disabled) while no
##     skin is mounted, else "Equip", which takes the skin off (`SkinDescription.as:54-59`, :118-122, :124-132);
##   - then the item's skins in catalog order, each with its 64 × 64 type icon: "Equipped" (disabled) when mounted,
##     "Equip" when owned, "Buy" with the price when not owned (the default of §4.3: Arena sells every skin for
##     crystals, ASSUMPTION A-SK-1). A skin the player does not own and the catalog does not price is not listed, as in
##     RSC, whose window lists only owned skins (RSCD alternativa/tanks/gui/skins/SkinDescription.as:136-143).
## There is no try-on of a skin that is not owned (ASSUMPTION A-UI-4: the reference previews paints only).
##
## The wheel over the pane scrolls `delta × 4` px while the rows are taller than the pane, as the information panel's
## fl ScrollPane does (fl BaseScrollPane.handleWheel). Keys: Esc closes the window (`cancelKeyPressed` → `close`,
## :153-156).

## A row's "Equip": mount [param entry_id] on the item — "" is the "Standard settings" row, the standard look.
signal mount_requested(item_id: String, entry_id: String)
## A row's "Buy".
signal buy_requested(item_id: String, entry_id: String)
signal closed

## ItemSkinsWindow.as:32-36; BaseFormWithInner.as:9 (`BORDER`).
const INNER_WIDTH: int = 509
const MAX_INNER_HEIGHT: int = 450
const DOWN_HEIGHT: int = 24
const BORDER: int = 12
const VERTICAL_MARGIN: int = 8
const HORIZONTAL_MARGIN: int = 12
const MIN_DEVICE_PANEL_HEIGHT: int = 110
## ItemSkinsWindow.as:68, :75, :89, :95, :104, :117.
const PANE_Y: int = 10
const PANE_HEIGHT: int = MAX_INNER_HEIGHT - 20
const FIRST_ROW_Y: int = 6
const ROW_GAP: int = 12
const INNER_EXTRA_HEIGHT: int = 12
const BOTTOM_PADDING: int = 15
## A DefaultButton: 96 × 30 (controls/DefaultButton.as via ColorButton; container_window.gd has the same).
const CLOSE_SIZE: Vector2 = Vector2(96.0, 30.0)
const CLOSE_BOTTOM_GAP: int = 5
## TankWindowWithHeader.as:14-16, :22, :53-56: the plate sits 25 px above the window, its inner band is 22 px high; the
## label is 16 px, 0xC0C0C0 (12632256), with a black glow (DropShadowFilter(0, 0, 0, 1, 2, 2, 3)).
const HEADER_BACKGROUND_HEIGHT: int = 25
const HEADER_BACKGROUND_INNER_HEIGHT: int = 22
const HEADER_GAP: int = 11
const HEADER_FONT_SIZE: int = 16
const HEADER_COLOR: Color = Color8(0xC0, 0xC0, 0xC0)
const HEADER_OUTLINE_SIZE: int = 3
const HEADER_SHORT_PLATE: String = "utils.windowheaders.background.BackgroundHeader_shortBackgroundHeaderClass"
const HEADER_LONG_PLATE: String = "utils.windowheaders.background.BackgroundHeader_longBackgroundHeaderClass"
## The default icon of the skins window's first row (`DevicesIcons.iconDefaultSkinBitmap`, 66 × 66; spec §5.10).
const DEFAULT_SKIN_ICON: String = "alternativa.tanks.gui.device.DevicesIcons_iconDefaultSkinClass"
## PanelModel.blur(): black at alpha 0.5 (the garage's modal overlay, GarageConfirmAlert).
const BLOCKER_COLOR: Color = Color(0.0, 0.0, 0.0, 0.5)
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const TEXT_GUTTER: int = 2
const ROW_SCENE: PackedScene = preload("res://scenes/garage/device_row.tscn")

@onready var _blocker: ColorRect = %Blocker
@onready var _window: Panel = %Window
@onready var _header_plate: TextureRect = %HeaderPlate
@onready var _header_label: Label = %HeaderLabel
@onready var _inner: Panel = %Inner
@onready var _pane: Control = %Pane
@onready var _rows: Control = %Rows
@onready var _scroll_bar: ClassicScrollBar = %ScrollBar
@onready var _close_button: Button = %CloseButton

## The catalog item shown and the last inputs of [method open_skins] / [method refresh].
var _item: Dictionary = {}
var _state: Dictionary = {}
var _profile: Dictionary = {}
var _busy: bool = false
## The rows on screen, top to bottom.
var _row_nodes: Array[GarageDeviceRow] = []
## `_local_2` of `addSkinsPanel`: where the next row would start — the rows' height.
var _content_height: int = 0
## The pane's scroll position, pixels.
var _scroll: float = 0.0


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blocker.color = BLOCKER_COLOR
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_window.add_theme_stylebox_override("panel", ClassicSkin.window())
	_inner.add_theme_stylebox_override("panel", ClassicSkin.inner_window("green"))
	_pane.clip_contents = true
	_header_label.add_theme_font_override("font", FONT)
	_header_label.add_theme_font_size_override("font_size", HEADER_FONT_SIZE)
	_header_label.add_theme_color_override("font_color", HEADER_COLOR)
	_header_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_header_label.add_theme_constant_override("outline_size", HEADER_OUTLINE_SIZE)
	_header_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	ClassicSkin.style_default_button(_close_button)
	_close_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_close_button.pressed.connect(close)
	_pane.gui_input.connect(_on_pane_gui_input)
	_scroll_bar.gui_input.connect(_on_pane_gui_input)
	_scroll_bar.scroll_requested.connect(_on_scroll_bar_scroll_requested)
	resized.connect(_center_window)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready() and visible:
		_render()


# --- Public API ------------------------------------------------------------------------------------------------------


## Opens the skins window for [param item] (a turret or hull of the catalog the player owns). [param state] is the
## GarageState — its `skins { owned, mounted }` decides every row's button — and [param profile] the PlayerProfile,
## whose crystals colour the prices.
var _shot_effect_mode: bool = false


func is_shot_effects() -> bool:
	return _shot_effect_mode


func open_shot_effects(item: Dictionary, state: Dictionary, profile: Dictionary) -> void:
	open_skins(item, state, profile)
	_shot_effect_mode = true
	_render()


func open_skins(item: Dictionary, state: Dictionary, profile: Dictionary) -> void:
	_shot_effect_mode = false
	_item = item
	_state = state
	_profile = profile
	_scroll = 0.0
	visible = true
	_render()


## The same item with a newer state or profile: the garage calls it after every garage / profile update, which is
## what turns "Equip" into "Equipped" and "Buy" into "Equip" (`updateAll`, ItemSkinsWindow.as:131-141).
## An item the player no longer owns closes the window.
func refresh(state: Dictionary, profile: Dictionary) -> void:
	if not visible:
		return
	_state = state
	_profile = profile
	if GarageFormat.owned_level(_state, item_id()) < 0:
		close()
		return
	_render()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


## The id of the item shown ("" before the first open).
func item_id() -> String:
	var value: Variant = _item.get("id")
	return String(value) if value is String or value is StringName else ""


## While a garage request is in flight the rows' buttons are disabled, like the information panel's.
func set_busy(is_busy: bool) -> void:
	_busy = is_busy
	for row: GarageDeviceRow in _row_nodes:
		row.set_busy(_busy)


## The row of [param entry_id] ("" = "Standard settings"), null when the window lists no such row (tools).
func row_of(entry_id: String) -> GarageDeviceRow:
	for row: GarageDeviceRow in _row_nodes:
		if row.entry_id() == entry_id:
			return row
	return null


## Moves the pane to [param new_position] pixels, clamped (the bar, the wheel and tools).
func set_scroll_position(new_position: float) -> void:
	_scroll = clampf(roundf(new_position), 0.0, max_scroll_position())
	_rows.position = Vector2(0.0, -_scroll)
	_scroll_bar.configure(_scroll, float(PANE_HEIGHT), max_scroll_position())


## `contentHeight − availableHeight`, at least 0 (fl BaseScrollPane.as:163): the rows, the 15-px padding under them,
## and the 430-px pane.
func max_scroll_position() -> float:
	return maxf(0.0, float(_content_height + BOTTOM_PADDING - PANE_HEIGHT))


## What the window shows (tools), window coordinates except `window` (viewport): the rectangles, the header, and one
## entry per row — [method GarageDeviceRow.layout_state] plus `y`, the row's top in the scrolled content.
func layout_state() -> Dictionary:
	var rows: Array = []
	for row: GarageDeviceRow in _row_nodes:
		var entry: Dictionary = row.layout_state()
		entry["y"] = row.position.y
		rows.append(entry)
	return {
		"item_id": item_id(),
		"window": Rect2(_window.position, _window.size),
		"inner": Rect2(_inner.position, _inner.size),
		"pane": Rect2(_inner.position + _pane.position, _pane.size),
		"close": Rect2(_close_button.position, _close_button.size),
		"close_text": _close_button.text,
		"header": _header_label.text,
		"rows": rows,
		"content_height": _content_height,
		"scroll": _scroll,
		"max_scroll": max_scroll_position(),
		"scroll_bar_visible": _scroll_bar.visible,
	}


## Esc closes the window (`cancelKeyPressed`, ItemSkinsWindow.as:153-156). Taken here so nothing behind it — the
## in-battle garage's own Esc, the battle — sees it.
func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed(&"ui_cancel") or event.is_echo():
		return
	get_viewport().set_input_as_handled()
	close()


# --- Rendering -------------------------------------------------------------------------------------------------------


func _render() -> void:
	for row: GarageDeviceRow in _row_nodes:
		_rows.remove_child(row)
		row.queue_free()
	_row_nodes.clear()
	# `addSkinsPanel`: rows from y 6, each max(height, 110) + 12 below the one before.
	var y: int = FIRST_ROW_Y
	for row_data: Dictionary in _skin_rows():
		var row: GarageDeviceRow = ROW_SCENE.instantiate() as GarageDeviceRow
		row.name = "Row%d" % _row_nodes.size()
		_rows.add_child(row)
		row.setup(row_data)
		row.position = Vector2(0.0, y)
		row.set_busy(_busy)
		row.mount_pressed.connect(_on_row_mount_pressed)
		row.buy_pressed.connect(_on_row_buy_pressed)
		_row_nodes.append(row)
		y += maxi(row.border_height(), MIN_DEVICE_PANEL_HEIGHT) + ROW_GAP
	_content_height = y

	# `fitToContent`: the inner min(content + 12, 450) high; BaseFormWithInner.setHeight adds 24 + 3·12.
	var inner_height: int = mini(_content_height + INNER_EXTRA_HEIGHT, MAX_INNER_HEIGHT)
	var width: int = INNER_WIDTH + BORDER * 2
	var height: int = inner_height + DOWN_HEIGHT + BORDER * 3
	_inner.position = Vector2(BORDER, BORDER)
	_inner.size = Vector2(INNER_WIDTH, inner_height)
	_pane.position = Vector2(0.0, PANE_Y)
	_pane.size = Vector2(INNER_WIDTH, mini(PANE_HEIGHT, inner_height - PANE_Y))
	_rows.size = Vector2(INNER_WIDTH, _content_height + BOTTOM_PADDING)
	# The fl pane's own bar: at its right edge, as long as the pane, shown only while there is something to scroll.
	_scroll_bar.position = Vector2(INNER_WIDTH - ClassicScrollBar.THICKNESS, PANE_Y)
	_scroll_bar.size = Vector2(ClassicScrollBar.THICKNESS, _pane.size.y)
	set_scroll_position(_scroll)
	_close_button.text = tr("CONTAINER_CLOSE")
	_close_button.size = CLOSE_SIZE
	_close_button.position = Vector2(width - CLOSE_SIZE.x - HORIZONTAL_MARGIN,
		height - CLOSE_BOTTOM_GAP - CLOSE_SIZE.y - VERTICAL_MARGIN)
	_window.size = Vector2(width, height)
	_render_header(width)
	_center_window()


## `dialogService.centerDialog(this)` (ItemSkinsWindow.as:106), again on every resize.
func _center_window() -> void:
	if _window == null:
		return
	_window.position = Vector2(int(size.x - _window.size.x) >> 1, int(size.y - _window.size.y) >> 1)


## TankWindowWithHeader.setHeader / resize: the short plate when the label and 2 × 11 px fit it, else the long one; the
## plate centred, 25 px above the window; the label centred at y = 5 − ((22 + label height) >> 1).
func _render_header(width: int) -> void:
	_header_label.text = tr("GARAGE_SHOT_EFFECTS_HEADER" if _shot_effect_mode else "GARAGE_DEVICES_HEADER")
	var text_size: Vector2 = FONT.get_string_size(_header_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, HEADER_FONT_SIZE)
	var label_size: Vector2 = Vector2(ceilf(text_size.x) + 2.0 * TEXT_GUTTER, ceilf(FONT.get_height(HEADER_FONT_SIZE)) + 2.0 * TEXT_GUTTER)
	var short_plate: Texture2D = ClassicSkin.texture(HEADER_SHORT_PLATE)
	var plate: Texture2D = short_plate
	if short_plate != null and label_size.x + 2.0 * HEADER_GAP >= short_plate.get_width():
		plate = ClassicSkin.texture(HEADER_LONG_PLATE)
	_header_plate.texture = plate
	if plate != null:
		_header_plate.size = plate.get_size()
		_header_plate.position = Vector2(float((width - plate.get_width()) >> 1), -HEADER_BACKGROUND_HEIGHT)
	_header_label.position = Vector2(float((width - int(label_size.x)) >> 1) + TEXT_GUTTER,
		float(5 - ((HEADER_BACKGROUND_INNER_HEIGHT + int(label_size.y)) >> 1)) + TEXT_GUTTER)
	_header_label.reset_size()


# --- Rows of the skins window ----------------------------------------------------------------------------------------


## The row dictionaries [method GarageDeviceRow.setup] takes: "Standard settings", then the item's skins.
func _skin_rows() -> Array[Dictionary]:
	if _shot_effect_mode:
		var effects: Array[Dictionary] = ShotEffects.garage_rows(item_id(), _state)
		for effect: Dictionary in effects:
			effect["icon"] = ShotEffects.icon(item_id(), str(effect["id"]))
			effect["name"] = GarageFormat.localized(effect["name"], TranslationServer.get_locale())
			effect["description"] = GarageFormat.localized(effect["description"], TranslationServer.get_locale())
			effect["face"] = GarageDeviceRow.Face.EQUIPPED if effect["mounted"] else (GarageDeviceRow.Face.EQUIP if effect["owned"] else GarageDeviceRow.Face.CONTAINER)
			if not effect["owned"]:
				effect["description"] += "\n" + tr("GARAGE_SHOT_EFFECTS_CONTAINER_DESCRIPTION")
			effect["min_height"] = GarageDeviceRow.MIN_SINGLE_BUTTON_HEIGHT
		return effects
	var rows: Array[Dictionary] = []
	var id: String = item_id()
	var locale: String = TranslationServer.get_locale()
	var mounted: String = GarageFormat.mounted_id(_state, "skins", id)
	# A mounted id the catalog does not list for this item (a skin the game no longer has, 2026-10-15) is drawn as the
	# standard look (TankModel), so that is the row that reads "Equipped".
	if not mounted.is_empty() and GarageFormat.find_skin(_item, mounted).is_empty():
		mounted = ""
	var crystals: int = _crystals()
	rows.append({
		"id": "",
		"icon": ClassicSkin.texture(DEFAULT_SKIN_ICON),
		"name": tr("GARAGE_DEVICES_STANDARD"),
		"description": tr("GARAGE_DEVICES_STANDARD_DESCRIPTION"),
		"face": GarageDeviceRow.Face.EQUIPPED if mounted.is_empty() else GarageDeviceRow.Face.EQUIP,
		"min_height": GarageDeviceRow.MIN_SINGLE_BUTTON_HEIGHT,
	})
	for skin: Dictionary in GarageFormat.skins_of(_item):
		var skin_id: String = String(skin.get("id", ""))
		var owned: bool = GarageFormat.is_owned_in(_state, "skins", skin_id)
		var price_value: Variant = skin.get("price")
		var priced: bool = typeof(price_value) == TYPE_INT or typeof(price_value) == TYPE_FLOAT
		var face: GarageDeviceRow.Face = GarageDeviceRow.Face.BUY
		if mounted == skin_id:
			face = GarageDeviceRow.Face.EQUIPPED
		elif owned:
			face = GarageDeviceRow.Face.EQUIP
		elif not priced:
			# Not owned and not sold: not listed, as in RSC (spec §5.6).
			continue
		var price: int = maxi(int(price_value), 0) if priced else 0
		var symbol: String = GarageFormat.skin_icon_symbol(skin)
		var skin_name: String = GarageFormat.localized(skin.get("name"), locale).strip_edges()
		rows.append({
			"id": skin_id,
			"icon": ClassicSkin.texture(symbol) if not symbol.is_empty() else null,
			"name": skin_name if not skin_name.is_empty() else skin_id,
			"description": GarageFormat.localized(skin.get("description"), locale).strip_edges(),
			"face": face,
			"price": price,
			"affordable": crystals >= price,
			"min_height": GarageDeviceRow.MIN_SINGLE_BUTTON_HEIGHT,
		})
	return rows


func _crystals() -> int:
	var value: Variant = _profile.get("crystals", 0)
	return int(value) if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT else 0


func _on_row_mount_pressed(entry_id: String) -> void:
	if not visible or _busy:
		return
	var id: String = item_id()
	if not id.is_empty():
		mount_requested.emit(id, entry_id)


func _on_row_buy_pressed(entry_id: String) -> void:
	if not visible or _busy or entry_id.is_empty():
		return
	var id: String = item_id()
	if not id.is_empty():
		buy_requested.emit(id, entry_id)


# --- Scrolling (fl ScrollPane) ---------------------------------------------------------------------------------------


func _on_scroll_bar_scroll_requested(new_position: float) -> void:
	set_scroll_position(new_position)


## BaseScrollPane.handleWheel (FL BaseScrollPane.as:181-190): pos -= delta * 4 (verticalLineScrollSize), only while the
## rows are taller than the pane. Every wheel event over the pane or its bar is taken, so none reaches what is behind
## the window.
func _on_pane_gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button == null:
		return
	var notches: float = 0.0
	match button.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			notches = 1.0
		MOUSE_BUTTON_WHEEL_DOWN:
			notches = -1.0
		MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
			notches = 0.0
		_:
			return
	get_viewport().set_input_as_handled()
	if not button.pressed or notches == 0.0 or max_scroll_position() <= 0.0:
		return
	# ASSUMPTION A-UI-8: a precision device's fractional factor scales the step (Flash had whole notches only).
	var factor: float = button.factor if button.factor > 0.0 else 1.0
	set_scroll_position(_scroll - notches * factor * ClassicScrollBar.wheel_delta_per_notch() * ClassicScrollBar.LINE_SCROLL_SIZE)
