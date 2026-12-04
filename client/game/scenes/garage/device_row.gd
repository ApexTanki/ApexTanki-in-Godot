class_name GarageDeviceRow
extends Control
## One row of the skins window (docs/GARAGE_2017_2019_SPEC.md §5.6; TASK 5) — the original client's `SkinDescription`
## (ORIG alternativa/tanks/gui/skins/SkinDescription.as:54-107; ORIG = the decompiled original Tanki Online client, spec
## §0.2; RSC's `SkinDescription` has the same constants).
##
## Geometry (row coordinates), all from `SkinDescription`:
##   - the icon at (30, 20) — a skin's 64 × 64 type icon, or the row's default icon for "Standard settings" (`ICON_SIZE` 64; :54-56);
##   - the name, 18 px green, a 200-px word-wrapped field at (30 + 64 + 10, 20) = (104, 20) (:80-88);
##   - the text, green, a 200-px word-wrapped field at the name's bottom + 8 (:89-97);
##   - the border, 474 wide at x 10: `DeviceBorder(text bottom + 20, single)` — a 474 × 5 top strip, the 474 × 1 centre
##     tiled, a 474 × 5 bottom strip — at least 104 high (ORIG alternativa/tanks/gui/device/list/DeviceBorder.as:17-18,
##     :35-58; :98-100);
##   - the button, a 120 × 50 `ThreeLineBigButton`, at x = 10 + 474 − 120 − 20 = 344, centred in the border (:101-102).
## The row is as high as its border; the window stacks the rows `max(height, 110) + 12` apart.
##
## The button (`SkinDescription.update` :124-132):
##   - EQUIPPED: "Equipped", disabled — what is mounted now;
##   - EQUIP: "Equip" — an owned skin, or "Standard settings" while a skin is mounted;
##   - BUY: "Buy" over the price with the crystal (`CrystalButton`, RSCD alternativa/tanks/gui/buttons/CrystalButton.as
##     :60-74: the price 0xFF4E00 when the player cannot afford it, 0xAAFF00 when it is 0) — not owned.
## In the original the skin row's Buy button exists in code only and opens the Shop (:105-116); the priced Buy of a
## skin is Arena's own default (spec §4.3, ASSUMPTION A-SK-1, owner decision OD-9). ASSUMPTION A-UI-7: a Buy the player cannot
## afford still opens the confirmation and the server answers `not_enough_crystals`, the rule of the information
## panel's Buy button — the original opens its crystal shop instead.
##
## Purely presentational: [GarageDevicesWindow] builds it from a row dictionary ([method setup]) and listens to
## [signal mount_pressed] / [signal buy_pressed].

signal mount_pressed(entry_id: String)
signal buy_pressed(entry_id: String)

enum Face { EQUIPPED, EQUIP, BUY, CONTAINER }

## SkinDescription.as:32-33, :54-55, :83-84.
const ICON_POSITION: Vector2 = Vector2(30.0, 20.0)
const ICON_SIZE: int = 64
const DESCRIPTION_WIDTH: int = 200
const NAME_X: int = 104
const NAME_Y: int = 20
const NAME_FONT_SIZE: int = 18
const NAME_BOTTOM_GAP: int = 8
const BORDER_BOTTOM_GAP: int = 20
## DeviceBorder.as:17-19, :35-58.
const BORDER_X: int = 10
const BORDER_WIDTH: int = 474
const BORDER_CAP_HEIGHT: int = 5
const MIN_SINGLE_BUTTON_HEIGHT: int = 104
const BORDER_TOP_SYMBOL: String = "alternativa.tanks.gui.device.list.DeviceBorder_topClass"
const BORDER_CENTER_SYMBOL: String = "alternativa.tanks.gui.device.list.DeviceBorder_centerClass"
const BORDER_BOTTOM_SYMBOL: String = "alternativa.tanks.gui.device.list.DeviceBorder_bottomClass"
## ThreeLineBigButton: 120 × 50, 20 px in from the border's right edge (SkinDescription.as:101).
const BUTTON_SIZE: Vector2 = Vector2(120.0, 50.0)
const BUTTON_RIGHT_GAP: int = 20
const GREY_SKIN_PREFIX: String = "assets.button.bigbutton_"
## ThreeLineBigButton.showInTwoRows (RSCD controls/base/ThreeLineBigButton.as:44-48) and CrystalLabel
## (RSCD alternativa/tanks/gui/CrystalLabel.as:34, :41): the caption at y 8, the cost at y 25, the crystal 5 px after
## the cost and 4 px down; the block's 0.7 black drop shadow (ThreeLineBigButton.as:24).
const BUTTON_CAPTION_Y: float = 8.0
const BUTTON_COST_Y: float = 25.0
const CRYSTAL_GAP: float = 5.0
const CRYSTAL_Y: float = 4.0
const BUTTON_SHADOW: Color = Color(0.0, 0.0, 0.0, 0.7)
const CRYSTAL_SYMBOL: String = "alternativa.tanks.gui.icons.CrystalIcon_smallCrystal"
## CrystalButton.updateCrystalColor: 16731648 = 0xFF4E00 (not enough crystals), 11206400 = 0xAAFF00 (a cost of 0).
const COLOR_COST_REFUSED: Color = Color8(0xFF, 0x4E, 0x00)
const COLOR_COST_FREE: Color = Color8(0xAA, 0xFF, 0x00)
## ColorConstants.GREEN_TEXT = 381208 = 0x05D118: the name and the text (SkinDescription.as:82, :90).
const COLOR_GREEN_TEXT: Color = Color8(0x05, 0xD1, 0x18)
## controls/Label.as: MyriadPro 12 px with Flash's 2 px TextField gutter.
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: int = 2

## The row's data, as [method setup] took it.
var _entry_id: String = ""
var _icon: Texture2D = null
var _face: Face = Face.EQUIP
var _price: int = 0
var _affordable: bool = true
var _busy: bool = false
var _border_height: int = MIN_SINGLE_BUTTON_HEIGHT
## The two word-wrapped texts, shaped once per [method setup].
var _name_text: TextParagraph = TextParagraph.new()
var _description_text: TextParagraph = TextParagraph.new()
var _name_string: String = ""
var _description_string: String = ""
var _description_y: int = 0
## The button with its two faces: the plain caption (Button.text) or the caption over the cost row.
var _button: Button = null
var _caption: Label = null
var _cost_row: Control = null
var _cost_label: Label = null
var _crystal: TextureRect = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_button = Button.new()
	_button.name = "Button"
	_button.focus_mode = Control.FOCUS_NONE
	_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_button.clip_text = true
	add_child(_button)
	var states: Dictionary = {"normal": "UP", "hover": "OVER", "pressed": "DOWN", "hover_pressed": "DOWN", "disabled": "OFF"}
	for state: String in states:
		_button.add_theme_stylebox_override(state, ClassicSkin.strip(GREY_SKIN_PREFIX, String(states[state]), 7))
	_button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_caption = Label.new()
	_caption.name = "Caption"
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cost_row = Control.new()
	_cost_row.name = "CostRow"
	_cost_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cost_label = Label.new()
	_cost_label.name = "CostLabel"
	_crystal = TextureRect.new()
	_crystal.name = "Crystal"
	_crystal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_button.add_child(_caption)
	_button.add_child(_cost_row)
	_cost_row.add_child(_cost_label)
	_cost_row.add_child(_crystal)
	for label: Label in [_caption, _cost_label]:
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		label.add_theme_color_override("font_shadow_color", BUTTON_SHADOW)
		label.add_theme_constant_override("shadow_offset_x", 1)
		label.add_theme_constant_override("shadow_offset_y", 1)
	_button.pressed.connect(_on_button_pressed)


# --- Public API ------------------------------------------------------------------------------------------------------


## Fills the row from [param row]: `{ id: String ("" = "Standard settings"), icon: Texture2D, name: String,
## description: String, face: Face, price: int, affordable: bool, min_height: int }`. `min_height` is the border's least
## height, 104.
func setup(row: Dictionary) -> void:
	_entry_id = String(row.get("id", ""))
	_icon = row.get("icon") as Texture2D
	_face = int(row.get("face", Face.EQUIP)) as Face
	_price = maxi(int(row.get("price", 0)), 0)
	_affordable = bool(row.get("affordable", true))
	_name_string = String(row.get("name", ""))
	_description_string = String(row.get("description", ""))
	# A word-wrapped 200-px TextField: the text wraps inside its 2 px gutter.
	var text_width: float = float(DESCRIPTION_WIDTH - 2 * TEXT_GUTTER)
	_name_text.clear()
	_name_text.width = text_width
	_name_text.add_string(_name_string, FONT, NAME_FONT_SIZE)
	_description_text.clear()
	_description_text.width = text_width
	_description_text.add_string(_description_string, FONT, FONT_SIZE)
	# `_local_4.y = _local_3.y + _local_3.height + 8`; `new DeviceBorder(_local_4.y + _local_4.height + 20, …)`.
	_description_y = NAME_Y + _field_height(_name_text, NAME_FONT_SIZE) + NAME_BOTTOM_GAP
	var content_bottom: int = _description_y + _field_height(_description_text, FONT_SIZE) + BORDER_BOTTOM_GAP
	_border_height = maxi(content_bottom, maxi(int(row.get("min_height", MIN_SINGLE_BUTTON_HEIGHT)), 0))
	custom_minimum_size = Vector2(BORDER_X + BORDER_WIDTH, _border_height)
	size = custom_minimum_size
	_button.size = BUTTON_SIZE
	_button.position = Vector2(BORDER_X + BORDER_WIDTH - int(BUTTON_SIZE.x) - BUTTON_RIGHT_GAP,
		float((_border_height - int(BUTTON_SIZE.y)) >> 1))
	_render_button()
	queue_redraw()


func set_busy(is_busy: bool) -> void:
	_busy = is_busy
	_apply_button_state()


func entry_id() -> String:
	return _entry_id


## The border's height: the row's height (`DeviceBorder.height`).
func border_height() -> int:
	return _border_height


## The button (tools and the click).
func press() -> void:
	_on_button_pressed()


## What the row shows (tools), row coordinates: `{ id, name, description, face, button_text, button_disabled,
## price_text, price_color, icon, icon_rect, name_rect, description_rect, border_rect, button_rect }`.
func layout_state() -> Dictionary:
	var icon_size: Vector2 = _icon.get_size() if _icon != null else Vector2.ZERO
	return {
		"id": _entry_id,
		"name": _name_string,
		"description": _description_string,
		"face": _face,
		"button_text": _caption.text if _face == Face.BUY else _button.text,
		"button_disabled": _button.disabled,
		"price_text": _cost_label.text if _face == Face.BUY else "",
		"price_color": _cost_label.get_theme_color("font_color"),
		"icon": _icon,
		"icon_rect": Rect2(ICON_POSITION, icon_size),
		"name_rect": Rect2(NAME_X, NAME_Y, DESCRIPTION_WIDTH, _field_height(_name_text, NAME_FONT_SIZE)),
		"description_rect": Rect2(NAME_X, _description_y, DESCRIPTION_WIDTH, _field_height(_description_text, FONT_SIZE)),
		"border_rect": Rect2(BORDER_X, 0, BORDER_WIDTH, _border_height),
		"button_rect": Rect2(_button.position, _button.size),
	}


# --- Drawing ---------------------------------------------------------------------------------------------------------


func _draw() -> void:
	var top: Texture2D = ClassicSkin.texture(BORDER_TOP_SYMBOL)
	var center: Texture2D = ClassicSkin.texture(BORDER_CENTER_SYMBOL)
	var bottom: Texture2D = ClassicSkin.texture(BORDER_BOTTOM_SYMBOL)
	if top != null and center != null and bottom != null:
		draw_texture(top, Vector2(BORDER_X, 0.0))
		draw_texture_rect(center, Rect2(BORDER_X, BORDER_CAP_HEIGHT, BORDER_WIDTH, _border_height - 2 * BORDER_CAP_HEIGHT), true)
		draw_texture(bottom, Vector2(BORDER_X, _border_height - BORDER_CAP_HEIGHT))
	if _icon != null:
		draw_texture(_icon, ICON_POSITION)
	_name_text.draw(get_canvas_item(), Vector2(NAME_X + TEXT_GUTTER, NAME_Y + TEXT_GUTTER), COLOR_GREEN_TEXT)
	_description_text.draw(get_canvas_item(), Vector2(NAME_X + TEXT_GUTTER, _description_y + TEXT_GUTTER), COLOR_GREEN_TEXT)


## An autosized, word-wrapped Flash TextField: the lines' height plus the 2 px gutter above and below; an empty field
## is one line high.
static func _field_height(paragraph: TextParagraph, font_size: int) -> int:
	var lines_height: float = paragraph.get_size().y if paragraph.get_line_count() > 0 else FONT.get_height(font_size)
	return int(ceilf(lines_height)) + 2 * TEXT_GUTTER


# --- The button ------------------------------------------------------------------------------------------------------


func _render_button() -> void:
	var buy: bool = _face == Face.BUY
	_caption.visible = buy
	_cost_row.visible = buy
	if not buy:
		# One row: the caption centred on the button, as the footer's Equip button has it.
		_button.text = tr("GARAGE_SHOT_EFFECTS_CONTAINER") if _face == Face.CONTAINER else (tr("GARAGE_DEVICE_EQUIPPED") if _face == Face.EQUIPPED else tr("GARAGE_DEVICE_EQUIP"))
		_apply_button_state()
		return
	_button.text = ""
	_caption.text = tr("GARAGE_BUY")
	_caption.position = Vector2(2.0, BUTTON_CAPTION_Y)
	_caption.size = Vector2(BUTTON_SIZE.x - 4.0, _caption.get_minimum_size().y)
	_cost_label.text = GarageFormat.price(_price)
	var color: Color = Color.WHITE
	if not _affordable:
		color = COLOR_COST_REFUSED
	elif _price == 0:
		color = COLOR_COST_FREE
	_cost_label.add_theme_color_override("font_color", color)
	_cost_label.position = Vector2.ZERO
	_cost_label.reset_size()
	var text_width: float = ceilf(_cost_label.get_theme_font("font").get_string_size(_cost_label.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, _cost_label.get_theme_font_size("font_size")).x)
	_crystal.texture = ClassicSkin.texture(CRYSTAL_SYMBOL)
	var crystal_size: Vector2 = _crystal.texture.get_size() if _crystal.texture != null else Vector2(9.0, 11.0)
	_crystal.size = crystal_size
	_crystal.position = Vector2(text_width + CRYSTAL_GAP, CRYSTAL_Y)
	var row_width: float = _crystal.position.x + crystal_size.x
	_cost_row.size = Vector2(row_width, 20.0)
	_cost_row.position = Vector2(float(int(BUTTON_SIZE.x - row_width) >> 1), BUTTON_COST_Y)
	_apply_button_state()


func _apply_button_state() -> void:
	_button.disabled = _busy or _face == Face.EQUIPPED or _face == Face.CONTAINER


func _on_button_pressed() -> void:
	if _button.disabled:
		return
	match _face:
		Face.EQUIP:
			mount_pressed.emit(_entry_id)
		Face.BUY:
			buy_pressed.emit(_entry_id)
		_:
			pass
