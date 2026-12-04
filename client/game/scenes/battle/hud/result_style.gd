class_name BattleResultStyle
extends StyleBox
## ResultWindowBase.as: four rotated 4px SWF corner tiles and repeated pixel tile.
var _corners: Array[Texture2D] = []
var _pixel: Texture2D
## One shared style per kind / team / margin (perf pass, research perf.md C9): building one decodes the corner tile and
## uploads four rotated ImageTextures, and the Tab scoreboard asked for ~40 of them per 1 Hz refresh (28.8 ms a refresh
## with 16 players, scratchpad pcb_probe). Nothing writes to a style after [method make], so sharing it is safe. Bounded
## by the SWF's kinds x teams (a handful of entries).
static var _made: Dictionary[String, BattleResultStyle] = {}

static func make(kind: String, team: String, margin: int = 0) -> BattleResultStyle:
	var key: String = "%s|%s|%d" % [kind, team, margin]
	var cached: BattleResultStyle = _made.get(key, null)
	if cached != null:
		return cached
	var style: BattleResultStyle = BattleResultStyle.new()
	style.set_content_margin_all(margin)
	style._pixel = ClassicSkin.texture("assets.resultwindow.bres_%s_%s_PIXEL" % [kind, team])
	var corner: Texture2D = ClassicSkin.texture("assets.resultwindow.bres_%s_%s_TL" % [kind, team])
	if corner != null:
		var pixels: Image = corner.get_image()
		for index: int in range(4):
			style._corners.append(ImageTexture.create_from_image(pixels))
			pixels.rotate_90(CLOCKWISE)
	# A style whose art did not load is not kept, so the next call tries again as it always did.
	if style._pixel != null and style._corners.size() == 4:
		_made[key] = style
	return style

func _draw(canvas: RID, rect: Rect2) -> void:
	if _pixel == null or _corners.size() != 4:
		return
	_pixel.draw_rect(canvas, Rect2(rect.position + Vector2(4, 0), Vector2(rect.size.x - 8, rect.size.y)), true)
	_pixel.draw_rect(canvas, Rect2(rect.position + Vector2(0, 4), Vector2(4, rect.size.y - 8)), true)
	_pixel.draw_rect(canvas, Rect2(rect.position + Vector2(rect.size.x - 4, 4), Vector2(4, rect.size.y - 8)), true)
	_corners[0].draw(canvas, rect.position)
	_corners[1].draw(canvas, rect.position + Vector2(rect.size.x - 4, 0))
	_corners[2].draw(canvas, rect.end - Vector2(4, 4))
	_corners[3].draw(canvas, rect.position + Vector2(0, rect.size.y - 4))
