@tool
extends StyleBox
## Flash button art is drawn at its native pixel dimensions in every state.
## In particular the 30px hover frames are not rescaled into a 29px hit target.

var art: Texture2D
var hit_size: Vector2 = Vector2(28, 29)
var overlay: Texture2D
var overlay_position: Vector2 = Vector2.ZERO


func _draw(canvas: RID, rect: Rect2) -> void:
	if art != null:
		art.draw(canvas, rect.position.round())
	if overlay != null:
		overlay.draw(canvas, rect.position.round() + overlay_position)


func _get_minimum_size() -> Vector2:
	# Button adds its font height to the style minimum. The hit area belongs to
	# custom_minimum_size; reporting the image height here would count it twice.
	return Vector2.ZERO


func _get_draw_rect(rect: Rect2) -> Rect2:
	return Rect2(rect.position, rect.size.max(art.get_size())) if art != null else rect
