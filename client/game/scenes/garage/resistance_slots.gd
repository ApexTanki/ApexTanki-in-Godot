class_name GarageResistanceSlots
extends PanelContainer
## The three protection slots of the garage's Protection tab (owner request of 2026-10-25, the 2018 garage; the data is
## GarageState `resistances`, [ResistanceModules]). Shown by [GarageScreen] only while that tab is pressed, over the
## bottom-right corner of the tank preview (left of the information panel, above the parts window); in the in-battle garage
## the same place is the dimmed battle.
##
##   [Protection]
##   [slot 0] [slot 1] [slot 2]     each an 85 x 85 `DeviceButtonSkin` frame (the "Skins" block's art, [GarageDeviceButton])
##
## A slot shows the equipped module's card of its modification (or the weapon's resistance icon while the card pictures
## are missing) with the M badge in its lower-right corner, or an empty frame with the faded Protection tab icon. A click
## emits [signal slot_pressed]; the garage decides what it means (the 2018 wiki's rules: equip the selected module there,
## or empty the slot). Purely presentational: it never touches NetClient or AppState.

## A click on slot [param slot] (0..2).
signal slot_pressed(slot: int)

const SLOT_SIZE: Vector2 = Vector2(85.0, 85.0)
const SLOT_GAP: int = 6
const NORMAL_SYMBOL: String = "alternativa.tanks.gui.device.DeviceButtonSkin_normalStateClass"
const OVER_SYMBOL: String = "alternativa.tanks.gui.device.DeviceButtonSkin_overStateClass"
## The empty slot's faded picture: the Protection tab's own 20 x 20 icon.
const EMPTY_SYMBOL: String = "alternativa.tanks.gui.category.ItemCategoryButton_resistanceIconClass"
const EMPTY_ALPHA: float = 0.35
## The card picture is fitted into this box, centred in the frame (164 x 106 → 77 x 50).
const IMAGE_BOX: Vector2 = Vector2(77.0, 60.0)
## The M badge (UpgradeIndicator, 17 x 13) 5 px in from the frame's lower-right corner.
const BADGE_INSET: Vector2 = Vector2(5.0, 5.0)
const CAPTION_KEY: String = "GARAGE_TAB_RESISTANCE"
const CAPTION_COLOR: Color = Color(0.0196078, 0.819608, 0.0941176, 1.0)
const CAPTION_FONT_SIZE: int = 14
const PANEL_MARGIN: int = 12

var _slots: Array[Slot] = []
var _caption: Label = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var margin: MarginContainer = MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, PANEL_MARGIN)
	add_child(margin)
	var column: VBoxContainer = VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 4)
	margin.add_child(column)
	_caption = Label.new()
	_caption.text = CAPTION_KEY
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption.add_theme_font_size_override("font_size", CAPTION_FONT_SIZE)
	_caption.add_theme_color_override("font_color", CAPTION_COLOR)
	column.add_child(_caption)
	var row: HBoxContainer = HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", SLOT_GAP)
	column.add_child(row)
	for index: int in ResistanceModules.SLOT_COUNT:
		var slot: Slot = Slot.new()
		slot.name = "Slot%d" % index
		slot.pressed.connect(_on_slot_pressed.bind(index))
		row.add_child(slot)
		_slots.append(slot)


func _ready() -> void:
	ClassicSkin.apply_window(self)


## Shows GarageState [param state]'s three slots: each module's card at the modification the player owns, its name
## (from [param catalog], in [param locale]) and level as the tooltip.
func refresh(state: Dictionary, catalog: Array, locale: String) -> void:
	var ids: PackedStringArray = ResistanceModules.slots(state)
	for index: int in _slots.size():
		var module_id: String = ids[index]
		var level: int = maxi(GarageFormat.owned_level(state, module_id), 0)
		var tooltip: String = ""
		if not module_id.is_empty():
			tooltip = "%s M%d" % [_module_name(module_id, catalog, locale), level]
		_slots[index].show_module(module_id, level, tooltip)


## While a garage request is in flight, or Equip is locked by the battle, the slots take no click.
func set_busy(is_busy: bool) -> void:
	for slot: Slot in _slots:
		slot.set_busy(is_busy)


## The module id in [param slot] as drawn ("" for an empty slot; tools).
func slot_module(slot: int) -> String:
	return _slots[slot].module_id if slot >= 0 and slot < _slots.size() else ""


## What a click on [param slot] does (tools and the click): nothing while busy.
func press(slot: int) -> void:
	if slot >= 0 and slot < _slots.size() and not _slots[slot].busy:
		slot_pressed.emit(slot)


func _on_slot_pressed(slot: int) -> void:
	slot_pressed.emit(slot)


static func _module_name(module_id: String, catalog: Array, locale: String) -> String:
	for entry: Variant in catalog:
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == module_id:
			var localized: String = GarageFormat.localized((entry as Dictionary).get("name"), locale).strip_edges()
			if not localized.is_empty():
				return localized
	return module_id.trim_prefix("module_").capitalize()


## One 85 x 85 slot: the DeviceButtonSkin frame ("over" while hovered), the module's picture and its M badge, or the faded
## empty picture. A press moves it 1 px down until the release, like [GarageDeviceButton].
class Slot:
	extends Control
	signal pressed

	var module_id: String = ""
	var level: int = 0
	var busy: bool = false
	var _image: Texture2D = null
	var _hovered: bool = false
	var _down: bool = false

	func _init() -> void:
		custom_minimum_size = SLOT_SIZE
		mouse_filter = Control.MOUSE_FILTER_STOP
		focus_mode = Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		mouse_entered.connect(func() -> void:
			_hovered = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			_hovered = false
			_down = false
			queue_redraw())

	func show_module(p_module_id: String, p_level: int, tooltip: String) -> void:
		module_id = p_module_id
		level = clampi(p_level, 0, ResistanceModules.MAX_LEVEL)
		_image = ResistanceModules.card_texture(module_id, level) if not module_id.is_empty() else null
		tooltip_text = tooltip
		queue_redraw()

	func set_busy(is_busy: bool) -> void:
		busy = is_busy
		if busy:
			_down = false
		mouse_default_cursor_shape = Control.CURSOR_ARROW if busy else Control.CURSOR_POINTING_HAND
		queue_redraw()

	func _draw() -> void:
		var offset: Vector2 = Vector2(0.0, 1.0) if _down else Vector2.ZERO
		var frame: Texture2D = ClassicSkin.texture(OVER_SYMBOL if _hovered and not busy else NORMAL_SYMBOL)
		if frame != null:
			draw_texture(frame, offset)
		if module_id.is_empty():
			var empty: Texture2D = ClassicSkin.texture(EMPTY_SYMBOL)
			if empty != null:
				draw_texture(empty, offset + ((SLOT_SIZE - empty.get_size()) * 0.5).floor(), Color(1.0, 1.0, 1.0, EMPTY_ALPHA))
			return
		if _image != null:
			var image_size: Vector2 = _image.get_size()
			# A card is shrunk into IMAGE_BOX; the 32 x 32 fallback icon keeps its own size.
			var fit: float = minf(1.0, minf(IMAGE_BOX.x / image_size.x, IMAGE_BOX.y / image_size.y))
			var drawn: Vector2 = (image_size * fit).round()
			draw_texture_rect(_image, Rect2(offset + ((SLOT_SIZE - drawn) * 0.5).floor(), drawn), false)
		var badge: Texture2D = GarageModTable.BADGES[level] if level < GarageModTable.BADGES.size() else null
		if badge != null:
			draw_texture(badge, offset + SLOT_SIZE - badge.get_size() - BADGE_INSET)

	func _gui_input(event: InputEvent) -> void:
		var button: InputEventMouseButton = event as InputEventMouseButton
		if button == null or button.button_index != MOUSE_BUTTON_LEFT:
			return
		accept_event()
		if busy:
			return
		if button.pressed:
			_down = true
			queue_redraw()
		elif _down:
			_down = false
			queue_redraw()
			if Rect2(Vector2.ZERO, size).has_point(button.position):
				pressed.emit()
