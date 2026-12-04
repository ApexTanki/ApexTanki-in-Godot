class_name BattleKeyPointsPanel
extends Control
## The CP key-point panel at the bottom right (objectives port, owner request of 2026-09-24: TankiVerse parity, decision
## O1): a port of client-main dom/hud/panel/KeyPointsHUDPanel.as and KeyPointHUDIndicator.as.
##
## - One 36 × 36 indicator per point, sorted by id, at x = 2, 39, 76 … (SPACING 1), y = 2, inside a WhiteFrame of
##   `n × 37 − 1 + 4` px; a white hairline between two indicators at x + 36 from y 2 to 38.
## - Each indicator is a `SquareSectorIndicator(36, 0, …)`: a square filled BG_RED 0x8D2100 below 0 and BG_BLUE 0x003F80
##   above, masked to a sector of |score| / 100 that ends at 12 o'clock and grows counter-clockwise (utils/SectorMask.as:
##   `drawArc(… 360 × p, 360 × (1 − p) − 90)`), nothing at 0.
## - The letter is 18 px bold, centred, at y 8: 0x48A2FF at 100, 0xFF774D at −100, white otherwise.
## - Placement: `x = fieldsFrame.x − panel.width − 10`, `y = fieldsFrame.y` (StatisticsModel.onResize :662-666). ASSUMPTION:
##   a CP battle with neither a score nor a time limit has no fields frame (the reference would throw there); the panel
##   then lines up with the score field instead. Since 0.2.1 the FPS / Ping frame (`hud/field_net_stats.gd`, owner
##   request of 2026-09-26) stands between the fields frame and this panel, so the panel lines up with THAT frame when
##   one is bound — the same 10 px rule, one frame further left, and wherever that frame stands: when it is raised
##   above the fields frame (its own supply-bar deviation) the panel follows it onto that row (ASSUMPTION A-NETSTATS:
##   the reference has no such frame).
## - ASSUMPTION (deviation under DECISIONS P3, final review of 2026-09-24): where that place would come within [constant
##   MARGIN] of the supply bar — the inventory panel is centred 50 px above the stage bottom (InventoryModel.as:33-35,
##   :472-485), so at 1280 × 720 with the Gold Box slot on screen the two reference rules collide and the panel, a later
##   HUD sibling, covered the bar's gold and mine slots — the panel goes up instead: its right edge on the fields frame's,
##   its bottom [constant MARGIN] above the frame. The reference places it only by the fields frame; it has no rule for
##   this.
## - The score drawn is the point's fill as drawn this frame, from [method set_progress_source] (ObjectiveField's
##   predictor, the sprite's own value — KeyPointHUDIndicator reads `clientProgress` too, :54, :82-113), so the panel moves
##   with the sprite every frame instead of in 10 Hz steps; the snapshot's score when no source is set (CP visuals, owner
##   request of 2026-09-24).

const SIZE: float = 36.0
const SPACING: float = 1.0
const FRAME_HEIGHT: float = 40.0
const BG_RED: Color = Color8(0x8D, 0x21, 0x00)
const BG_BLUE: Color = Color8(0x00, 0x3F, 0x80)
const FONT_COLOR_RED: Color = Color8(0xFF, 0x77, 0x4D)
const FONT_COLOR_BLUE: Color = Color8(0x48, 0xA2, 0xFF)
const LETTER_SIZE: int = 18
const MARGIN: float = 10.0

var _limits: BattleFieldLimits = null
var _score_field: BattleFieldScore = null
## The supply bar the panel keeps clear of (see the class comment); null leaves the reference place alone.
var _supply_bar: Control = null
## The FPS / Ping frame the panel lines up with first (see the class comment); null = the fields frame, as the reference.
var _net_stats: BattleFieldNetStats = null
var _frame: ClassicStyleBox
var _font: Font
## Sorted `{ id: String, progress: float }` per point (`progress`: the snapshot's score).
var _points: Array[Dictionary] = []
## Point id → the fill to draw now (ObjectiveField.display_progress); unset = the snapshot's score.
var _progress_source: Callable = Callable()
var _panel_rect: Rect2 = Rect2()
## Each indicator's clipped sector as last drawn, `{ cell: Rect2, progress: float, polygon: PackedVector2Array }` per
## index (perf pass): the panel redraws every frame to follow the frames it lines up with; a sector is rebuilt only when
## its cell or its fill (to 1 / 2048 of a turn, far below a pixel) changed.
var _sectors: Array[Dictionary] = []


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_frame = ClassicStyleBox.new()
	_frame.horizontal_strip = true
	_frame.edge_size = Vector2(20, 0)
	_frame.left_texture = ClassicSkin.texture("assets.resultwindow.items_mini_LEFT")
	_frame.center_texture = ClassicSkin.texture("assets.resultwindow.items_mini_CENTER")
	_frame.right_texture = ClassicSkin.texture("assets.resultwindow.items_mini_RIGHT")
	_font = get_theme_font("font", "HeaderLabel")


func bind(limits: BattleFieldLimits, score_field: BattleFieldScore, supply_bar: Control = null,
		net_stats: BattleFieldNetStats = null) -> void:
	_limits = limits
	_score_field = score_field
	_supply_bar = supply_bar
	_net_stats = net_stats


## [param source] (point id → −100..100) gives the fill to draw each frame.
func set_progress_source(source: Callable) -> void:
	_progress_source = source


## The points of a `battle.objectives` snapshot: id and score (−100..100, blue positive).
func apply_points(points: Array) -> void:
	_points.clear()
	for value: Variant in points:
		if value is Dictionary:
			_points.append({"id": str((value as Dictionary).get("id", "")), "progress": float((value as Dictionary).get("progress", 0.0))})
	_points.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["id"]) < str(b["id"]))
	queue_redraw()


## The panel on screen (tools).
func get_panel_rect() -> Rect2:
	return _panel_rect


## The indicators as drawn (tools): `[{ id, progress (the fill drawn now), color }]`.
func get_indicators() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for point: Dictionary in _points:
		var progress: float = _progress_of(point)
		result.append({"id": point["id"], "progress": progress, "color": letter_color(progress)})
	return result


## The fill of [param point] to draw now: the source's, else the snapshot's score.
func _progress_of(point: Dictionary) -> float:
	return float(_progress_source.call(point["id"])) if _progress_source.is_valid() else float(point["progress"])


## KeyPointHUDIndicator.getColor: blue at 100 and over, red at −100 and under, white otherwise.
static func letter_color(progress: float) -> Color:
	if progress >= 100.0:
		return FONT_COLOR_BLUE
	if progress <= -100.0:
		return FONT_COLOR_RED
	return Color.WHITE


## The polygon of a SectorMask sector of [param progress] (0..1) inside [param rect]: from 12 o'clock back
## counter-clockwise by progress × 360°, clipped to the square.
static func sector_polygon(rect: Rect2, progress: float) -> PackedVector2Array:
	var p: float = clampf(progress, 0.0, 1.0)
	if p <= 0.0:
		return PackedVector2Array()
	if p >= 1.0:
		return PackedVector2Array([rect.position, rect.position + Vector2(rect.size.x, 0), rect.end,
			rect.position + Vector2(0, rect.size.y)])
	var centre: Vector2 = rect.get_center()
	var radius: float = ceilf(rect.size.length() * 0.5)
	var pie: PackedVector2Array = PackedVector2Array([centre])
	var steps: int = maxi(2, int(ceilf(p * 64.0)))
	for i: int in range(steps + 1):
		# Clockwise from the start angle 2π(1 − p) to 2π, measured from 12 o'clock (screen y down).
		var angle: float = TAU * (1.0 - p) + TAU * p * float(i) / float(steps)
		pie.append(centre + Vector2(sin(angle), -cos(angle)) * radius)
	var square: PackedVector2Array = PackedVector2Array([rect.position, rect.position + Vector2(rect.size.x, 0), rect.end,
		rect.position + Vector2(0, rect.size.y)])
	var clipped: Array[PackedVector2Array] = Geometry2D.intersect_polygons(pie, square)
	return clipped[0] if not clipped.is_empty() else PackedVector2Array()


func _process(_delta: float) -> void:
	queue_redraw()


## [method sector_polygon] of indicator [param index], taken from [member _sectors] while its cell and its fill (to
## 1 / 2048 of a turn) are unchanged.
func _sector_for(index: int, cell: Rect2, progress: float) -> PackedVector2Array:
	while _sectors.size() <= index:
		_sectors.append({})
	var fraction: float = snappedf(absf(progress) / 100.0, 1.0 / 2048.0)
	var cached: Dictionary = _sectors[index]
	if not cached.is_empty() and cached["cell"] == cell and float(cached["progress"]) == fraction:
		return cached["polygon"]
	var polygon: PackedVector2Array = sector_polygon(cell, fraction)
	_sectors[index] = {"cell": cell, "progress": fraction, "polygon": polygon}
	return polygon


## The frame the panel lines up with: the FPS / Ping frame when bound (it is always shown), else the fields frame, else the
## score field, else this control's bottom-right corner.
func _anchor_rect() -> Rect2:
	var anchor: Rect2 = Rect2()
	if _net_stats != null and is_instance_valid(_net_stats):
		anchor = _net_stats.get_frame_rect()
	if anchor.size == Vector2.ZERO:
		if _limits != null and _limits.has_frame():
			anchor = _limits.get_frame_rect()
		elif _score_field != null:
			anchor = _score_field.get_frame_rect()
	if anchor.size == Vector2.ZERO:
		anchor = Rect2(Vector2(size.x - MARGIN, size.y - MARGIN - FRAME_HEIGHT), Vector2(0, FRAME_HEIGHT))
	return anchor


## True when [param panel] (this control's coordinates) would come within [constant MARGIN] of the visible supply bar.
func _crowds_supply_bar(panel: Rect2) -> bool:
	if _supply_bar == null or not is_instance_valid(_supply_bar) or not _supply_bar.is_visible_in_tree():
		return false
	var bar: Rect2 = get_global_transform().affine_inverse() * _supply_bar.get_global_rect()
	return panel.intersects(bar.grow(MARGIN))


func _draw() -> void:
	if _points.is_empty() or _frame == null:
		_panel_rect = Rect2()
		return
	var count: int = _points.size()
	var width: float = count * (SIZE + SPACING) - SPACING + 4.0
	var anchor: Rect2 = _anchor_rect()
	var origin: Vector2 = Vector2(roundf(anchor.position.x - width - MARGIN), anchor.position.y)
	if _crowds_supply_bar(Rect2(origin, Vector2(width, FRAME_HEIGHT))):
		# ASSUMPTION (class comment): up, right-aligned with the frame, instead of over the supply slots.
		origin = Vector2(roundf(anchor.end.x - width), anchor.position.y - FRAME_HEIGHT - MARGIN)
	_panel_rect = Rect2(origin, Vector2(width, FRAME_HEIGHT))
	# createIndicators adds the indicators first, the WhiteFrame over them, then the separators and the letters on top.
	var x: float = 2.0
	for i: int in range(count):
		var progress: float = _progress_of(_points[i])
		var cell: Rect2 = Rect2(origin + Vector2(x, 2.0), Vector2(SIZE, SIZE))
		if progress != 0.0:
			var polygon: PackedVector2Array = _sector_for(i, cell, progress)
			if polygon.size() >= 3:
				draw_colored_polygon(polygon, BG_RED if progress < 0.0 else BG_BLUE)
		x += SIZE + SPACING
	_frame.draw(get_canvas_item(), _panel_rect)
	x = 2.0
	for i: int in range(count):
		if i < count - 1:
			draw_line(origin + Vector2(x + SIZE, 2.0), origin + Vector2(x + SIZE, 38.0), Color.WHITE, 1.0)
		var letter: String = str(_points[i]["id"])
		if _font != null:
			var text_width: float = _font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, LETTER_SIZE).x + 4.0
			var label_x: float = floorf(x + (SIZE - text_width) * 0.5)
			var baseline: float = 8.0 + 2.0 + _font.get_ascent(LETTER_SIZE)
			draw_string(_font, origin + Vector2(label_x + 2.0, baseline), letter, HORIZONTAL_ALIGNMENT_LEFT, -1,
				LETTER_SIZE, letter_color(_progress_of(_points[i])))
		x += SIZE + SPACING
