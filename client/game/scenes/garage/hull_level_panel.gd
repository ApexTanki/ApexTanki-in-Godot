class_name GarageHullLevelPanel
extends Control
## The hull's level-up tab in the information panel (owner rebalance of 2026-11-05: "in the garage remove m0-m4 information
## panel for hulls instead make one level up progression modern tab and all informations whats included in upgrade options
## mass, speed, etc"). A hull has levels 0..30 (the server's GarageCatalog.HullLevels.cs: level n is `modifications[n]`,
## gated at rank n of the ladder, Recruit .. Legend); this replaces the RSC M0..M4 table ([GarageModTable]) for hulls only.
##
##   ┌──────────────────────────────────────────────────────────┐
##   │ LEVEL 12 / 30                       Next: Level 13 [rank] │   <- header band
##   └──────────────────────────────────────────────────────────┘
##   ▮▮▮▮▮▮▮▮▮▮▮▮▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯▯                               <- 30 segments, owned ones green
##                              Level 12   Level 13
##   [glyph] Protection           1 640      1 668    +28        <- one row per RSC property of the level
##   [glyph] Top speed             8.92       8.97  +0.05
##   ...
##   To Level 30                                    812 300 ◆    <- what the remaining levels cost at list price
##
## Not owned: the columns are Level 0 and Level 30 (what the hull grows into); at Level 30 there is one column.
## Everything is drawn in [method _draw]; [method layout_state] tells the tools what is shown.

const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const HEADER_FONT_SIZE: int = 22
const SMALL_FONT_SIZE: int = 11
## The panel spans the Box's 364 px like the table it replaces.
const PANEL_WIDTH: float = 364.0
const HEADER_HEIGHT: float = 40.0
const BAR_Y: float = 48.0
const BAR_HEIGHT: float = 8.0
const SEGMENT_GAP: float = 2.0
const COLUMNS_Y: float = 66.0
const ROWS_Y: float = 84.0
const ROW_HEIGHT: float = 34.0
## The RSC back square (32 px) the glyph sits on.
const GLYPH_SIZE: float = 32.0
const NAME_X: float = 42.0
const CURRENT_RIGHT: float = 214.0
const NEXT_RIGHT: float = 290.0
const DELTA_RIGHT: float = 358.0
const FOOTER_GAP: float = 8.0
const FOOTER_HEIGHT: float = 22.0
const CORNER: int = 6
## The garage's green (the 18-px captions), the header band and the bar's empty segments.
const COLOR_ACCENT: Color = Color(0.0196078, 0.819608, 0.0941176, 1.0)
const COLOR_BAND_TOP: Color = Color(0.10, 0.16, 0.24, 1.0)
const COLOR_BAND_BOTTOM: Color = Color(0.06, 0.09, 0.15, 1.0)
const COLOR_BAND_BORDER: Color = Color(0.20, 0.30, 0.42, 1.0)
const COLOR_SEGMENT_EMPTY: Color = Color(0.16, 0.20, 0.27, 1.0)
const COLOR_SEGMENT_NEXT: Color = Color(0.0196078, 0.819608, 0.0941176, 0.35)
const COLOR_ROW_STRIPE: Color = Color(1.0, 1.0, 1.0, 0.04)
const COLOR_TEXT: Color = Color.WHITE
const COLOR_MUTED: Color = Color(0.70, 0.74, 0.80, 1.0)
const COLOR_GAIN: Color = Color(0.35, 0.95, 0.40, 1.0)
const COLOR_LOSS: Color = Color(1.0, 0.45, 0.35, 1.0)
## The refused price / rank colour of the Buy button (GarageButton.as:47, :53).
const COLOR_REFUSED: Color = Color(1.0, 78.0 / 255.0, 0.0, 1.0)
const SMALL_RANK_ICON_SYMBOL: String = "forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d"

## The shown state (see [method set_data]).
var _levels: Array[Dictionary] = []
var _owned_level: int = -1
var _player_rank_id: String = "recruit"
var _property_ids: PackedStringArray = PackedStringArray()
## What the player pays for one level (Dictionary -> int): the information panel's sale price, the price the Buy button
## shows and the server charges; unset, the list price.
var _price_of: Callable = Callable()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The RSC pixel art has no mipmaps: drawn at its own size and sampled nearest, as GarageModTable does.
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


## [param levels]: the hull's `modifications` (level n at index n); [param owned_level]: the owned level, -1 when not owned;
## [param player_rank_id]: the player's rank, for the next level's lock.
func set_data(levels: Array[Dictionary], owned_level: int, player_rank_id: String, price_of: Callable = Callable()) -> void:
	_price_of = price_of
	_levels = levels
	_owned_level = owned_level
	_player_rank_id = player_rank_id
	_property_ids = PackedStringArray()
	if not _levels.is_empty():
		for property: Variant in _properties(_levels[0]):
			_property_ids.append(str((property as Dictionary).get("property", "")))
	custom_minimum_size = Vector2(PANEL_WIDTH, _panel_height())
	_rebuild_icons()
	queue_redraw()


## One RSC glyph on its dark back square per row, at their own sizes (ItemPropertyIcon.as:21-28), as TextureRect children:
## drawn from this control's own _draw() the RSC art came out as flat white squares.
func _rebuild_icons() -> void:
	for child: Node in get_children():
		child.queue_free()
	for row: int in _property_ids.size():
		var back: TextureRect = TextureRect.new()
		back.texture = GarageModTable.BACK_ICON
		back.mouse_filter = Control.MOUSE_FILTER_IGNORE
		back.position = Vector2(2.0, ROWS_Y + float(row) * ROW_HEIGHT + roundf((ROW_HEIGHT - GLYPH_SIZE) * 0.5))
		back.size = GarageModTable.BACK_ICON.get_size()
		add_child(back)
		var glyph_texture: Texture2D = GarageStats.glyph_texture(_property_ids[row])
		if glyph_texture == null:
			continue
		var glyph: TextureRect = TextureRect.new()
		glyph.texture = glyph_texture
		glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		glyph.position = GarageModTable.GLYPH_OFFSET
		glyph.size = glyph_texture.get_size()
		back.add_child(glyph)


func max_level() -> int:
	return maxi(_levels.size() - 1, 0)


## What is drawn, for the tools: `{ owned_level, max_level, from_level, to_level, rows: [{property, name, from, to, delta}],
## next_rank_id, next_locked, to_max_price }` (`to_level` -1 when only one column is shown).
func layout_state() -> Dictionary:
	var columns: Vector2i = _columns()
	var rows: Array[Dictionary] = []
	for property_id: String in _property_ids:
		var from_text: String = _cell(columns.x, property_id)
		var to_text: String = _cell(columns.y, property_id) if columns.y >= 0 else ""
		rows.append({
			"property": property_id,
			"name": _stat_name(property_id),
			"from": from_text,
			"to": to_text,
			"delta": _delta_text(columns.x, columns.y, property_id),
		})
	var next: int = _owned_level + 1
	return {
		"owned_level": _owned_level,
		"max_level": max_level(),
		"from_level": columns.x,
		"to_level": columns.y,
		"rows": rows,
		"next_rank_id": _rank_of(next) if _owned_level >= 0 and next <= max_level() else "",
		"next_locked": _next_locked(),
		"to_max_price": _price_to_max(),
		"height": _panel_height(),
	}


# --- drawing -----------------------------------------------------------------------------------


func _draw() -> void:
	if _levels.is_empty():
		return
	# The property icons are child TextureRects ([method _rebuild_icons]); the stripes go under the text.
	for row: int in _property_ids.size():
		if row % 2 == 0:
			draw_rect(Rect2(0.0, ROWS_Y + float(row) * ROW_HEIGHT, PANEL_WIDTH, ROW_HEIGHT), COLOR_ROW_STRIPE)
	_draw_header()
	_draw_bar()
	_draw_columns()
	_draw_footer()


func _draw_header() -> void:
	var band: StyleBoxFlat = StyleBoxFlat.new()
	band.bg_color = COLOR_BAND_BOTTOM
	band.border_color = COLOR_BAND_BORDER
	band.set_border_width_all(1)
	band.set_corner_radius_all(CORNER)
	draw_style_box(band, Rect2(0.0, 0.0, PANEL_WIDTH, HEADER_HEIGHT))
	# A soft top highlight: the band's upper half a shade lighter.
	var top: StyleBoxFlat = StyleBoxFlat.new()
	top.bg_color = COLOR_BAND_TOP
	top.corner_radius_top_left = CORNER
	top.corner_radius_top_right = CORNER
	draw_style_box(top, Rect2(1.0, 1.0, PANEL_WIDTH - 2.0, HEADER_HEIGHT * 0.5 - 1.0))

	var shown: int = maxi(_owned_level, 0)
	var caption: String = tr("GARAGE_HULL_LEVEL_CAPTION")
	var x: float = 12.0
	var baseline: float = 28.0
	_text(caption, Vector2(x, baseline - 1.0), SMALL_FONT_SIZE, COLOR_MUTED)
	x += _width(caption, SMALL_FONT_SIZE) + 6.0
	var number: String = str(shown)
	_text(number, Vector2(x, baseline + 1.0), HEADER_FONT_SIZE, COLOR_ACCENT)
	x += _width(number, HEADER_FONT_SIZE) + 4.0
	_text(tr("GARAGE_HULL_LEVEL_OF").format({"max": max_level()}), Vector2(x, baseline - 1.0), FONT_SIZE, COLOR_MUTED)

	# The right side: what comes next.
	var right: float = PANEL_WIDTH - 12.0
	if _owned_level < 0:
		_text_right(tr("GARAGE_HULL_LEVEL_NOT_OWNED"), Vector2(right, baseline - 1.0), SMALL_FONT_SIZE, COLOR_MUTED)
	elif _owned_level >= max_level():
		_text_right(tr("GARAGE_HULL_LEVEL_MAX"), Vector2(right, baseline - 1.0), FONT_SIZE, COLOR_ACCENT)
	else:
		var next: int = _owned_level + 1
		var rank_texture: Texture2D = _rank_texture(_rank_of(next))
		if rank_texture != null:
			var icon_size: Vector2 = rank_texture.get_size()
			draw_texture(rank_texture, Vector2(right - icon_size.x, roundf((HEADER_HEIGHT - icon_size.y) * 0.5)))
			right -= icon_size.x + 6.0
		var locked: bool = _next_locked()
		var text: String = tr("GARAGE_HULL_LEVEL_REQUIRES") if locked else tr("GARAGE_HULL_LEVEL_NEXT").format({"n": next})
		_text_right(text, Vector2(right, baseline - 1.0), FONT_SIZE, COLOR_REFUSED if locked else COLOR_TEXT)


func _draw_bar() -> void:
	var count: int = max_level()
	if count <= 0:
		return
	var segment: float = (PANEL_WIDTH - SEGMENT_GAP * float(count - 1)) / float(count)
	for index: int in count:
		var level: int = index + 1
		var color: Color = COLOR_SEGMENT_EMPTY
		if level <= _owned_level:
			color = COLOR_ACCENT
		elif level == _owned_level + 1:
			color = COLOR_SEGMENT_NEXT
		var rect: Rect2 = Rect2(float(index) * (segment + SEGMENT_GAP), BAR_Y, segment, BAR_HEIGHT)
		draw_rect(rect, color)


func _draw_columns() -> void:
	var columns: Vector2i = _columns()
	var header_baseline: float = COLUMNS_Y + 12.0
	_text_right(tr("GARAGE_LEVEL_FORMAT").format({"n": columns.x}), Vector2(CURRENT_RIGHT, header_baseline), SMALL_FONT_SIZE, COLOR_MUTED)
	if columns.y >= 0:
		_text_right(tr("GARAGE_LEVEL_FORMAT").format({"n": columns.y}), Vector2(NEXT_RIGHT, header_baseline), SMALL_FONT_SIZE, COLOR_ACCENT)
	for row: int in _property_ids.size():
		var property_id: String = _property_ids[row]
		var top: float = ROWS_Y + float(row) * ROW_HEIGHT
		var baseline: float = top + roundf(ROW_HEIGHT * 0.5) + 5.0
		_text(_stat_name(property_id), Vector2(NAME_X, baseline), FONT_SIZE, COLOR_TEXT)
		_text_right(_cell(columns.x, property_id), Vector2(CURRENT_RIGHT, baseline), FONT_SIZE, COLOR_TEXT)
		if columns.y >= 0:
			_text_right(_cell(columns.y, property_id), Vector2(NEXT_RIGHT, baseline), FONT_SIZE, COLOR_ACCENT)
			var delta: String = _delta_text(columns.x, columns.y, property_id)
			if not delta.is_empty():
				_text_right(delta, Vector2(DELTA_RIGHT, baseline), SMALL_FONT_SIZE, COLOR_LOSS if delta.begins_with("-") else COLOR_GAIN)


func _draw_footer() -> void:
	var price: int = _price_to_max()
	if price <= 0:
		return
	var top: float = ROWS_Y + float(_property_ids.size()) * ROW_HEIGHT + FOOTER_GAP
	draw_line(Vector2(0.0, top), Vector2(PANEL_WIDTH, top), COLOR_BAND_BORDER, 1.0)
	var baseline: float = top + 16.0
	_text(tr("GARAGE_HULL_LEVEL_TO_MAX").format({"max": max_level()}), Vector2(NAME_X, baseline), FONT_SIZE, COLOR_MUTED)
	var diamond: Texture2D = ClassicSkin.texture("assets.Diamond@1")
	var right: float = DELTA_RIGHT
	if diamond != null:
		draw_texture(diamond, Vector2(right - diamond.get_width(), baseline - diamond.get_height() + 1.0))
		right -= diamond.get_width() + 5.0
	_text_right(GarageFormat.price(price), Vector2(right, baseline), FONT_SIZE, COLOR_TEXT)


# --- model -------------------------------------------------------------------------------------


## The two levels compared: (owned, owned + 1); not owned (0, max); at the top (max, -1).
func _columns() -> Vector2i:
	if _owned_level < 0:
		return Vector2i(0, max_level())
	if _owned_level >= max_level():
		return Vector2i(max_level(), -1)
	return Vector2i(_owned_level, _owned_level + 1)


func _panel_height() -> float:
	var height: float = ROWS_Y + float(_property_ids.size()) * ROW_HEIGHT
	if _price_to_max() > 0:
		height += FOOTER_GAP + FOOTER_HEIGHT
	return height


## What every level still to buy costs now (from the next one up to the top; the purchase too when not owned), each level
## at the price its own Buy button would show (a running sale included), so the sum is what the player would pay.
func _price_to_max() -> int:
	var total: int = 0
	for level: int in range(_owned_level + 1, _levels.size()):
		var listed: int = maxi(int(_levels[level].get("price", 0)), 0)
		total += maxi(int(_price_of.call(_levels[level])), 0) if _price_of.is_valid() else listed
	return total


func _next_locked() -> bool:
	var next: int = _owned_level + 1
	if _owned_level < 0 or next > max_level():
		return false
	return GarageFormat.rank_index(_player_rank_id) < GarageFormat.rank_index(_rank_of(next))


func _rank_of(level: int) -> String:
	if level < 0 or level >= _levels.size():
		return ""
	return str(_levels[level].get("minRankId", "recruit")).strip_edges().to_lower()


func _rank_texture(rank_id: String) -> Texture2D:
	if rank_id.is_empty():
		return null
	var number: int = clampi(GarageFormat.rank_index(rank_id) + 1, 1, GarageFormat.RANK_IDS.size())
	return ClassicSkin.texture(SMALL_RANK_ICON_SYMBOL % number)


func _stat_name(property_id: String) -> String:
	var key: String = "GARAGE_HULL_STAT_" + property_id
	var text: String = tr(key)
	return property_id.capitalize() if text == key else text


func _value(level: int, property_id: String) -> Variant:
	if level < 0 or level >= _levels.size():
		return null
	for property: Variant in _properties(_levels[level]):
		if str((property as Dictionary).get("property", "")) == property_id:
			var value: Variant = (property as Dictionary).get("value")
			return float(value) if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT else null
	return null


func _cell(level: int, property_id: String) -> String:
	var value: Variant = _value(level, property_id)
	if value == null:
		return GarageStats.MISSING_VALUE
	return _number_text(float(value), _decimals(property_id))


func _delta_text(from_level: int, to_level: int, property_id: String) -> String:
	if to_level < 0:
		return ""
	var from: Variant = _value(from_level, property_id)
	var to: Variant = _value(to_level, property_id)
	if from == null or to == null:
		return ""
	var delta: float = float(to) - float(from)
	var decimals: int = _decimals(property_id)
	if absf(delta) < pow(10.0, -decimals) * 0.5:
		return ""
	return ("+" if delta > 0.0 else "-") + _number_text(absf(delta), decimals)


## The most decimals the property shows on any level (at most 2), so a column reads evenly ("8.90" next to "8.97").
func _decimals(property_id: String) -> int:
	var digits: int = 0
	for level: int in _levels.size():
		var value: Variant = _value(level, property_id)
		if value == null:
			continue
		var needed: int = 2
		for d: int in 3:
			if absf(float(value) - snappedf(float(value), pow(10.0, -d))) < 1e-6:
				needed = d
				break
		digits = maxi(digits, needed)
	return digits


static func _number_text(value: float, decimals: int) -> String:
	if decimals <= 0:
		return GarageFormat.price(int(roundf(value)))
	return String.num(value, decimals).pad_decimals(decimals)


static func _properties(level: Dictionary) -> Array:
	var value: Variant = level.get("properties")
	return value if value is Array else []


func _text(text: String, position: Vector2, font_size: int, color: Color) -> void:
	draw_string(FONT, position, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _text_right(text: String, right_baseline: Vector2, font_size: int, color: Color) -> void:
	_text(text, Vector2(right_baseline.x - _width(text, font_size), right_baseline.y), font_size, color)


static func _width(text: String, font_size: int) -> float:
	return FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
