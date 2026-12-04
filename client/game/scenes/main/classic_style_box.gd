@tool
class_name ClassicStyleBox
extends StyleBox
## Draws the original SWF skin pieces independently. Edges keep their own repeat period;
## a single stretched screenshot/nine-patch would distort those textures.

@export var center_texture: Texture2D
@export var top_texture: Texture2D
@export var bottom_texture: Texture2D
@export var left_texture: Texture2D
@export var right_texture: Texture2D
@export var top_left_texture: Texture2D
@export var top_right_texture: Texture2D
@export var bottom_left_texture: Texture2D
@export var bottom_right_texture: Texture2D
@export var edge_size: Vector2 = Vector2.ZERO
@export var horizontal_strip: bool = false
@export var tile_center: bool = true
@export var center_color: Color = Color.WHITE
@export var background_inset: float = -1.0
@export var fill_color: Color = Color.TRANSPARENT
@export var glow_texture: Texture2D
@export var header_texture: Texture2D
@export var header_background: Texture2D


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	var area: Rect2 = Rect2(rect.position.round(), rect.size.round())
	var border: Vector2 = edge_size.min(area.size * 0.5)
	if horizontal_strip:
		# Button minimum height comes from the Control. The SWF strip itself is never
		# scaled or repeated vertically when a container leaves extra hit-area space.
		if center_texture != null:
			area.size.y = center_texture.get_height()
		_paint(center_texture, to_canvas_item, Rect2(area.position + Vector2(border.x, 0), Vector2(maxf(area.size.x - border.x * 2, 0), area.size.y)), tile_center, center_color)
		_paint(left_texture, to_canvas_item, Rect2(area.position, Vector2(border.x, area.size.y)))
		_paint(right_texture, to_canvas_item, Rect2(Vector2(area.end.x - border.x, area.position.y), Vector2(border.x, area.size.y)))
		return
	var inner: Rect2 = Rect2(area.position + border, (area.size - border * 2).max(Vector2.ZERO))
	var fill_area: Rect2 = inner if background_inset < 0 else area.grow(-background_inset)
	if fill_color.a > 0:
		RenderingServer.canvas_item_add_rect(to_canvas_item, fill_area, fill_color)
	if center_texture != null and tile_center and background_inset >= 0:
		_paint_aligned_tiles(center_texture, to_canvas_item, fill_area, area.position)
	else:
		_paint(center_texture, to_canvas_item, fill_area, tile_center, center_color)
	if glow_texture != null:
		var glow_scale: float = fill_area.size.x / glow_texture.get_width()
		var glow_height: float = minf(fill_area.size.y, glow_texture.get_height() * glow_scale)
		glow_texture.draw_rect_region(to_canvas_item, Rect2(fill_area.position, Vector2(fill_area.size.x, glow_height)), Rect2(Vector2.ZERO, Vector2(glow_texture.get_width(), glow_height / glow_scale)))
	_paint(top_texture, to_canvas_item, Rect2(area.position + Vector2(border.x, 0), Vector2(inner.size.x, border.y)), true)
	_paint(bottom_texture, to_canvas_item, Rect2(Vector2(inner.position.x, area.end.y - border.y), Vector2(inner.size.x, border.y)), true)
	_paint(left_texture, to_canvas_item, Rect2(area.position + Vector2(0, border.y), Vector2(border.x, inner.size.y)), true)
	_paint(right_texture, to_canvas_item, Rect2(Vector2(area.end.x - border.x, inner.position.y), Vector2(border.x, inner.size.y)), true)
	_paint(top_left_texture, to_canvas_item, Rect2(area.position, border))
	_paint(top_right_texture, to_canvas_item, Rect2(Vector2(area.end.x - border.x, area.position.y), border))
	_paint(bottom_left_texture, to_canvas_item, Rect2(Vector2(area.position.x, area.end.y - border.y), border))
	_paint(bottom_right_texture, to_canvas_item, Rect2(area.end - border, border))
	if header_background != null and header_texture != null:
		_paint(header_background, to_canvas_item, Rect2(area.position + Vector2(floorf((area.size.x - header_background.get_width()) * 0.5), -25), header_background.get_size()))
		_paint(header_texture, to_canvas_item, Rect2(area.position + Vector2(floorf((area.size.x - header_texture.get_width()) * 0.5), -13), header_texture.get_size()))


func _get_draw_rect(rect: Rect2) -> Rect2:
	return rect.grow_individual(0, 25, 0, 0) if header_texture != null else rect


func _get_minimum_size() -> Vector2:
	if horizontal_strip and center_texture != null:
		return Vector2(edge_size.x * 2, 0)
	return edge_size * 2


func _paint(art: Texture2D, canvas: RID, area: Rect2, tiled: bool = false, tint: Color = Color.WHITE) -> void:
	if art != null and area.size.x > 0.0 and area.size.y > 0.0:
		art.draw_rect(canvas, area, tiled, tint)


func _paint_aligned_tiles(art: Texture2D, canvas: RID, area: Rect2, origin: Vector2) -> void:
	# Flash beginBitmapFill uses the panel origin even when drawRect starts at(7,7).
	var tile: Vector2 = art.get_size()
	var first: Vector2 = origin + ((area.position - origin) / tile).floor() * tile
	var y: float = first.y
	while y < area.end.y:
		var x: float = first.x
		while x < area.end.x:
			var visible_tile: Rect2 = Rect2(Vector2(x, y), tile).intersection(area)
			art.draw_rect_region(canvas, visible_tile, Rect2(visible_tile.position - Vector2(x, y), visible_tile.size), center_color)
			x += tile.x
		y += tile.y
