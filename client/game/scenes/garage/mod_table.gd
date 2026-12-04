class_name GarageModTable
extends Control
## The information panel's modification table: the RSC client's ModTable (RSCD alternativa/tanks/gui/ModTable.as),
## its ModInfoRows (ModInfoRow.as; RSC's four, plus M4 since 2026-10-25), the ItemPropertyIcons over the columns (ItemPropertyIcon.as) and the frame
## ItemInfoPanel puts under them (ItemInfoPanel.as:381-388, :775-836, :1205-1243). The art is RSC's
## (assets/rsc/garage/README.md); the rank insignia and the crystal are the pixel-identical legacy files.
##
##   [icon] [icon] [icon] [icon] [icon]                    <- 32 x 32 back square + 29 x 29 glyph, y 6, over each column
##   420-810  369  5.85  56.2  35.36   [M0] [r]    500 <>  <- rows of 17 px from y 40: the values in equal columns from
##   569-1089 479  5.38  70.0  56.9    [M1] [r] 17 600 <>     x 10 to the badge, the M badge, the small rank of the
##   ...                                                      modification, the list price right-aligned, the crystal
##
## The selected row (the modification shown: the owned one, M0 for an item not owned) has the lighter bar under it and
## bolder text; every value is white (RSC mutes nothing, ModInfoRow.as:90-106). The table is RSC's width: the panel's Box
## is 364 px wide for a 412 px panel (ItemInfoPanel.as:292-293) and the table starts 3 px right of it
## (`modTable.x = HORIZONTAL_MARGIN` 12 in the pane at x 12 → panel x 24 = Box x 21 + [constant TABLE_X]), so it ends 3 px
## past the Box, inside the pane.
## Everything is drawn in [method _draw]; tools read what is shown through the accessors and [method layout_state].

## The table's x in the Box (panel x 24 = Box x 21 + 3).
const TABLE_X: float = 3.0
## bitmapUpgradeTableLeft / Center are 116 px tall (ItemInfoPanel.as:777-779): RSC's four rows.
const FRAME_HEIGHT: float = 116.0
## The rows RSC's frame is drawn for; every row past them (M4) grows the frame by [constant ROW_HEIGHT], the frame's plain
## middle line ([constant FRAME_STRETCH_Y], inside the rows) repeated so its top and bottom edges stay RSC's pixels.
const FRAME_ROWS: int = 4
const FRAME_STRETCH_Y: int = 74
## The icons' y in the frame (ItemInfoPanel.as:1209: `_local_4 = 6`).
const ICON_Y: float = 6.0
const ICON_SIZE: Vector2 = Vector2(32.0, 32.0)
## The glyph on the back square (`new Matrix(1, 0, 0, 1, 1, 1)`, ItemPropertyIcon.as:27).
const GLYPH_OFFSET: Vector2 = Vector2(1.0, 1.0)
## The rows start under the icons: `modTable.y = propertiesPanel.y + icon.height + 2` (ItemInfoPanel.as:1243), and an
## ItemPropertyIcon is 38 px tall — the 32 px square, 2 px, then its value label, emptied for a turret or a hull
## (`removeValue`: text "", an empty autosized field of 4 px; ItemPropertyIcon.as:30-38, :69-71). firebird.png has its
## M0 badge 43 px under the frame's top: 40 + 3.
const ROWS_Y: float = 40.0
## ModInfoRow.h (ModInfoRow.as:16); ModTable.vSpace is 0 (ModTable.as:16).
const ROW_HEIGHT: float = 17.0
## ModInfoRow.hSpace (:18) and RANK_WIDTH (:14).
const H_SPACE: float = 10.0
const RANK_WIDTH: float = 13.0
## The price ends 3 px before the crystal (ModInfoRow.as:149-150).
const COST_GAP: float = 3.0
## ModTable.selection.x (ModTable.as:39); the bar is the table's width − 6 (:67).
const SELECTION_X: float = 3.0
## controls/Label.as: MyriadPro 12, white, a 2 px TextField gutter on every side.
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: float = 2.0
## MyriadPro.ttf's vertical metrics (hhea: ascender 910, descender −256, 1 024 units per em). A TextField's line is
## ascent + descent, unrounded: 13.66 px at 12 px, so a field is 17.66 tall, `(17 − 17.66) >> 1` puts it at the row's
## top and the baseline at 2 + 10.66 (Godot's Font metrics are whole pixels: 11 + 3).
const FONT_ASCENT_EM: float = 910.0 / 1024.0
const FONT_DESCENT_EM: float = 256.0 / 1024.0
const VALUE_COLOR: Color = Color.WHITE
## The stroke of the values: a row keeps LabelBase's sharpness 40 / thickness 70 (controls/base/LabelBase.as:20-21,
## utils/FontParamsUtil.as:6-8) and the selected one gets −100 / 100 (ModInfoRow.select, :73-88) — both heavier than
## the plain cut, as every reference PNG shows. ModInfoRow.unselect's 50 / −50 (:90-106) only reaches a row that was
## selected before in the same panel; the port draws every row that is not selected at the LabelBase weight. FontVariation
## embolden values matched to the reference PNGs' strokes.
const ROW_EMBOLDEN: float = 1.0
const SELECTED_EMBOLDEN: float = 1.1
const FRAME_LEFT: Texture2D = preload("res://assets/rsc/garage/ItemInfoPanelBitmaps_bitmapUpgradeTableLeft.png")
const FRAME_CENTER: Texture2D = preload("res://assets/rsc/garage/ItemInfoPanelBitmaps_bitmapUpgradeTableCenter.png")
const BACK_ICON: Texture2D = preload("res://assets/rsc/garage/ItemInfoPanelBitmaps_backIconClass.png")
const SELECTION_LEFT: Texture2D = preload("res://assets/rsc/garage/ModTable_upgradeSelectionLeftClass.png")
const SELECTION_CENTER: Texture2D = preload("res://assets/rsc/garage/ModTable_upgradeSelectionCenterClass.png")
## UpgradeIndicator.as:10-23: the M0..M3 badges, 17 x 13, by row; M4's is the M3 badge with a 4 (tools/make_m4_badge.gd).
const BADGES: Array[Texture2D] = [
	preload("res://assets/rsc/garage/UpgradeIndicator_m0Class.png"),
	preload("res://assets/rsc/garage/UpgradeIndicator_m1Class.png"),
	preload("res://assets/rsc/garage/UpgradeIndicator_m2Class.png"),
	preload("res://assets/rsc/garage/UpgradeIndicator_m3Class.png"),
	preload("res://assets/rsc/garage/UpgradeIndicator_m4Class.png"),
]
const BADGE_SIZE: Vector2 = Vector2(17.0, 13.0)
## assets.Diamond (9 x 11) and SmallRankIcon's DefaultRanksBitmaps.smallRanks[rank − 1] (forms/ranks/SmallRankIcon.as).
const CRYSTAL_SYMBOL: String = "assets.Diamond@1"
const RANK_SYMBOL: String = "forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d"
const RANK_COUNT: int = 31
## The rank icon's y comes from the default rank-1 icon (12 px) the row is built with and is never recomputed
## (ModInfoRow.as:65-67).
const DEFAULT_RANK_HEIGHT: int = 12

## The table's text: MyriadPro unhinted, at quarter-pixel glyph positions — a Flash TextField with AntiAliasType.ADVANCED
## and GridFitType.SUBPIXEL (controls/Label.as:22-23) adds the glyphs' unrounded advances — at the two stroke weights.
static var _text_font: FontFile = null
static var _row_font: FontVariation = null
static var _selected_font: FontVariation = null

var _icons: Array[Texture2D] = []
var _rows: Array[Dictionary] = []
var _selected: int = -1
var _layout_state: Dictionary = {}


func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(0.0, FRAME_HEIGHT)


## [param icons] are the column glyphs (29 x 29, null = the back square alone), in column order; [param rows] one
## Dictionary per modification: `level`, `texts` (one string per column, already padded), `rank_number` (1..31) and
## `price_text`; [param selected] the row of the modification shown.
func set_data(icons: Array[Texture2D], rows: Array[Dictionary], selected: int) -> void:
	_icons.assign(icons)
	_rows.assign(rows)
	_selected = selected if selected >= 0 and selected < rows.size() else -1
	custom_minimum_size = Vector2(0.0, frame_height())
	_layout()
	queue_redraw()


func row_count() -> int:
	return _rows.size()


## The frame's height: RSC's 116 px for up to [constant FRAME_ROWS] rows, one [constant ROW_HEIGHT] more per extra row.
func frame_height() -> float:
	return FRAME_HEIGHT + ROW_HEIGHT * maxi(_rows.size() - FRAME_ROWS, 0)


func column_count() -> int:
	return _icons.size()


func selected_index() -> int:
	return _selected


func value_text(row: int, column: int) -> String:
	var texts: PackedStringArray = _texts_of(row)
	return texts[column] if column >= 0 and column < texts.size() else ""


func icon_texture(column: int) -> Texture2D:
	return _icons[column] if column >= 0 and column < _icons.size() else null


func rank_texture(row: int) -> Texture2D:
	if row < 0 or row >= _rows.size():
		return null
	return ClassicSkin.texture(RANK_SYMBOL % clampi(int(_rows[row].get("rank_number", 1)), 1, RANK_COUNT))


func badge_texture(row: int) -> Texture2D:
	return BADGES[row] if row >= 0 and row < mini(_rows.size(), BADGES.size()) else null


func price_text(row: int) -> String:
	return str(_rows[row].get("price_text", "")) if row >= 0 and row < _rows.size() else ""


## The rects [method _layout] computed, control-local: `frame`, `icons` [col], `cells` [row][col] (the text fields),
## `prices`, `crystals`, `ranks`, `badges` [row], `selection` (Rect2() without a selected row), `max_cost_width`.
func layout_state() -> Dictionary:
	return _layout_state.duplicate(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout()
		queue_redraw()


## A Flash TextField's autosized box for one line of 12 px MyriadPro: the text plus the 2 px gutter on each side. The
## width is fractional, as a TextField's is: the sum of the glyphs' unrounded advances (no kerning: TextFormat.kerning is
## off by default) — "210 000" is 39.48 px, so its field is 43.48 and the int cost width 43, which is where firebird.png
## has the rank column. The callers truncate where the original stores the width in an int.
static func field_size(text: String) -> Vector2:
	var advance: float = 0.0
	for index: int in text.length():
		advance += FONT.get_char_size(text.unicode_at(index), FONT_SIZE).x
	return Vector2(advance + 2.0 * TEXT_GUTTER, (FONT_ASCENT_EM + FONT_DESCENT_EM) * FONT_SIZE + 2.0 * TEXT_GUTTER)


## ModInfoRow.updatePositions (:143-160) for every row, the icons over the last row's columns (ItemInfoPanel.as:1229-1240),
## ModTable.maxCostWidth (:124-136) and resizeSelection (:65-79); everything then moves [constant TABLE_X] right.
func _layout() -> void:
	var width: float = size.x
	var columns: int = _icons.size()
	var crystal: Texture2D = ClassicSkin.texture(CRYSTAL_SYMBOL)
	var crystal_size: Vector2 = crystal.get_size() if crystal != null else Vector2(9.0, 11.0)
	var field_height: float = field_size("").y
	# ModTable.maxCostWidth and ModInfoRow.costWidth are ints (ModTable.as:124-136, ModInfoRow.as:32).
	var max_cost: float = 0.0
	for row: int in _rows.size():
		max_cost = maxf(max_cost, floorf(field_size(price_text(row)).x))
	var crystal_x: float = width - crystal_size.x - H_SPACE
	var rank_x: float = crystal_x - COST_GAP - max_cost - H_SPACE - RANK_WIDTH
	var badge_x: float = rank_x - BADGE_SIZE.x - H_SPACE
	var column_width: float = (badge_x - 2.0 * H_SPACE) / maxf(float(columns), 1.0)
	var offset: Vector2 = Vector2(TABLE_X, 0.0)
	var cells: Array = []
	var prices: Array[Rect2] = []
	var crystals: Array[Rect2] = []
	var ranks: Array[Rect2] = []
	var badges: Array[Rect2] = []
	for row: int in _rows.size():
		var y0: float = ROWS_Y + ROW_HEIGHT * row
		# `this.h - label.height >> 1`: the difference goes through ToInt32 (truncation) before the shift.
		var text_y: float = y0 + float(int(ROW_HEIGHT - field_height) >> 1)
		var row_cells: Array[Rect2] = []
		for column: int in columns:
			var field: Vector2 = field_size(value_text(row, column))
			var x: float = roundf(H_SPACE + column_width * column + (column_width - field.x) / 2.0)
			row_cells.append(Rect2(Vector2(x, text_y) + offset, field))
		cells.append(row_cells)
		var price_field: Vector2 = field_size(price_text(row))
		# Label.x is truncated to an int (controls/Label.as:67-70).
		prices.append(Rect2(Vector2(floorf(crystal_x - COST_GAP - price_field.x), text_y) + offset, price_field))
		crystals.append(Rect2(Vector2(crystal_x, y0 + float((int(ROW_HEIGHT) - int(crystal_size.y)) >> 1)) + offset, crystal_size))
		var rank: Texture2D = rank_texture(row)
		var rank_y: float = y0 + float((int(ROW_HEIGHT) - DEFAULT_RANK_HEIGHT) >> 1) + 1.0
		ranks.append(Rect2(Vector2(rank_x, rank_y) + offset, rank.get_size() if rank != null else Vector2.ZERO))
		var badge_y: float = y0 + float((int(ROW_HEIGHT) - int(BADGE_SIZE.y)) >> 1) + 1.0
		badges.append(Rect2(Vector2(badge_x, badge_y) + offset, BADGE_SIZE))
	var icons: Array[Rect2] = []
	var last: Array = cells[cells.size() - 1] if not cells.is_empty() else []
	for column: int in columns:
		var centre: float = (last[column] as Rect2).get_center().x if column < last.size() \
			else TABLE_X + H_SPACE + column_width * (column + 0.5)
		# `icon.x = position − width / 2` is a Number that Flash keeps in twips (1/20 px); the icon's bitmap is then snapped
		# to the nearest pixel, half up (62.477 → 62.5 → 63; all 79 icons of the 16 reference PNGs sit so).
		var twips: float = roundf((centre - ICON_SIZE.x / 2.0) * 20.0) / 20.0
		icons.append(Rect2(Vector2(floorf(twips + 0.5), ICON_Y), ICON_SIZE))
	var selection: Rect2 = Rect2()
	if _selected >= 0:
		selection = Rect2(Vector2(SELECTION_X, ROWS_Y + ROW_HEIGHT * _selected) + offset,
			Vector2(width - 2.0 * SELECTION_X, ROW_HEIGHT))
	_layout_state = {
		"frame": Rect2(offset, Vector2(width, frame_height())),
		"icons": icons,
		"cells": cells,
		"prices": prices,
		"crystals": crystals,
		"ranks": ranks,
		"badges": badges,
		"selection": selection,
		"max_cost_width": max_cost,
	}


func _draw() -> void:
	if _layout_state.is_empty():
		return
	var frame: Rect2 = _layout_state.frame
	_draw_frame(frame)
	var icons: Array = _layout_state.icons
	for column: int in icons.size():
		var icon_rect: Rect2 = icons[column]
		draw_texture(BACK_ICON, icon_rect.position)
		var glyph: Texture2D = _icons[column]
		if glyph == null:
			continue
		# A protection module's 2018 resistance icon is 32 x 32: fitted inside the back square's border instead of over it.
		var glyph_box: Vector2 = ICON_SIZE - 2.0 * GLYPH_OFFSET
		if glyph.get_width() > glyph_box.x or glyph.get_height() > glyph_box.y:
			draw_texture_rect(glyph, Rect2(icon_rect.position + GLYPH_OFFSET, glyph_box), false)
		else:
			draw_texture(glyph, icon_rect.position + GLYPH_OFFSET)
	var selection: Rect2 = _layout_state.selection
	if _selected >= 0:
		_draw_three_slice(SELECTION_LEFT, SELECTION_CENTER, selection)
	var crystal: Texture2D = ClassicSkin.texture(CRYSTAL_SYMBOL)
	var baseline: float = roundf(TEXT_GUTTER + FONT_ASCENT_EM * FONT_SIZE)
	var cells: Array = _layout_state.cells
	for row: int in _rows.size():
		var font: Font = _font(row == _selected)
		var row_cells: Array = cells[row]
		for column: int in row_cells.size():
			var field: Rect2 = row_cells[column]
			draw_string(font, field.position + Vector2(TEXT_GUTTER, baseline), value_text(row, column),
				HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, VALUE_COLOR)
		var price: Rect2 = (_layout_state.prices as Array)[row]
		draw_string(font, price.position + Vector2(TEXT_GUTTER, baseline), price_text(row),
			HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, VALUE_COLOR)
		if crystal != null:
			draw_texture(crystal, ((_layout_state.crystals as Array)[row] as Rect2).position)
		var rank: Texture2D = rank_texture(row)
		if rank != null:
			draw_texture(rank, ((_layout_state.ranks as Array)[row] as Rect2).position)
		# UpgradeIndicator is hidden when the item has one modification only (ItemInfoPanel.as:812).
		var badge: Texture2D = badge_texture(row)
		if badge != null and _rows.size() != 1:
			draw_texture(badge, ((_layout_state.badges as Array)[row] as Rect2).position)


## The table frame: RSC's three slices at their own 116 px, or — with more rows than RSC's four — each slice cut at
## [constant FRAME_STRETCH_Y], its line there repeated over the extra height, and its lower part drawn that much lower.
func _draw_frame(rect: Rect2) -> void:
	var extra: float = rect.size.y - FRAME_HEIGHT
	if extra <= 0.0:
		_draw_three_slice(FRAME_LEFT, FRAME_CENTER, rect)
		return
	var cut: float = float(FRAME_STRETCH_Y)
	var bands: Array = [
		[Rect2(0.0, 0.0, 0.0, cut), 0.0, cut],                                      # source y, height; destination y, height
		[Rect2(0.0, cut, 0.0, 1.0), cut, extra],
		[Rect2(0.0, cut, 0.0, FRAME_HEIGHT - cut), cut + extra, FRAME_HEIGHT - cut],
	]
	var edge: float = FRAME_LEFT.get_width()
	for band: Array in bands:
		var source: Rect2 = band[0]
		var y: float = rect.position.y + float(band[1])
		var height: float = float(band[2])
		draw_texture_rect_region(FRAME_LEFT, Rect2(rect.position.x, y, edge, height), Rect2(0.0, source.position.y, edge, source.size.y))
		draw_texture_rect_region(FRAME_CENTER, Rect2(rect.position.x + edge, y, rect.size.x - 2.0 * edge, height),
			Rect2(0.0, source.position.y, FRAME_CENTER.get_width(), source.size.y))
		draw_set_transform(Vector2(rect.end.x, 0.0), 0.0, Vector2(-1.0, 1.0))
		draw_texture_rect_region(FRAME_LEFT, Rect2(0.0, y, edge, height), Rect2(0.0, source.position.y, edge, source.size.y))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## A left piece, the 1 px centre stretched between, and the left piece mirrored at the right end (ItemInfoPanel.as:777-779,
## :1207-1208 `FlipBitmapDataUtils.flipH`; ModTable.as:65-79 `new Matrix(-1, 0, 0, 1, w, 0)`).
func _draw_three_slice(left: Texture2D, centre: Texture2D, rect: Rect2) -> void:
	var edge: float = left.get_width()
	var height: float = left.get_height()
	draw_texture(left, rect.position)
	draw_texture_rect(centre, Rect2(rect.position + Vector2(edge, 0.0), Vector2(rect.size.x - 2.0 * edge, height)), false)
	# x' = right edge − x: the left piece's column 0 lands on the table's last pixel column.
	draw_set_transform(Vector2(rect.end.x, rect.position.y), 0.0, Vector2(-1.0, 1.0))
	draw_texture(left, Vector2.ZERO)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _texts_of(row: int) -> PackedStringArray:
	if row < 0 or row >= _rows.size():
		return PackedStringArray()
	var texts: Variant = _rows[row].get("texts", PackedStringArray())
	if texts is PackedStringArray:
		return texts
	if texts is Array:
		return PackedStringArray(texts as Array)
	return PackedStringArray()


static func _font(selected: bool) -> FontVariation:
	if _text_font == null:
		_text_font = FONT.duplicate() as FontFile
		_text_font.hinting = TextServer.HINTING_NONE
		_text_font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_ONE_QUARTER
		_row_font = FontVariation.new()
		_row_font.base_font = _text_font
		_row_font.variation_embolden = ROW_EMBOLDEN
		_selected_font = FontVariation.new()
		_selected_font.base_font = _text_font
		_selected_font.variation_embolden = SELECTED_EMBOLDEN
	return _selected_font if selected else _row_font
