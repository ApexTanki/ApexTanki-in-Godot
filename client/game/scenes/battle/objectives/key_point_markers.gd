class_name BattleKeyPointMarkers
extends Control
## The CP points' screen markers (objectives port, owner request of 2026-09-24: TankiVerse parity, decision O2): a port of
## client-main dom/hud/KeyPointMarkers.as, KeyPointMarker.as and MarkerBitmaps.as.
##
## - One 26 × 26 marker per point: the gray marker, over it the red (score < 0) or blue (> 0) marker masked to a sector of
##   |score| / 100 (SectorMask.setProgress(1 − p, 1): it ends at 12 o'clock and grows counter-clockwise), and the point's
##   letter cut from the strip (index = letter − "A").
##
## OWNER-DIRECTED (2026-09-24): the LETTER is the owner's own strip, the one the world sprite wears
## ([constant ObjectiveField.POINT_LETTERS]), drawn down to the original's own rendered size from a 64 px cell. That is
## what makes it smooth — the strip is anti-aliased where MarkerBitmaps_letters was already, but at 26 px it had nothing
## to spare — and it gives the marker an eighth letter: MarkerBitmaps_letters held 7 cells of 26 px, so a point H had no
## marker letter at all.
##
## The three DISCS stay the original's `MarkerBitmaps_*`, and deliberately, although the owner's new art covers the same
## three states: this badge is 26 px, and the original's art is drawn for that size — it reduces to a solid disc that
## reads at a glance. Rendered at 26 px the new art does not: measured, its ball is 0.44 of its image against the
## original's 0.92, so the rest goes to arrows and a glow that become noise, and the letter no longer sits inside the
## ball. The new art is what the WORLD sprite wears, where it is drawn 5.12 m wide and all of that detail is visible.
## - It sits at the projection of the point (3 m above its keypoint, DOMModel.as:102) minus (12, 12), in whole pixels.
## - It is shown only while the point is in front of the camera and at least 15 px inside the viewport on every side
##   (`isPointInsideViewport` with margin x 15 and `getMarginY()` 15 for the default screen size).
## - Within 50 m of the camera it fades: alpha = d⁴ / 50⁴ (`distance / (5000 × (5000 / d)³)`, KeyPointMarkers.as:137-140).
## - The score drawn is the point's fill as drawn this frame, from [method set_progress_source] (ObjectiveField's
##   predictor — KeyPointMarker reads `clientProgress` too, :45-47), so the marker moves with the sprite every frame; the
##   snapshot's score when no source is set (CP visuals, owner request of 2026-09-24).

const MARKER_SIZE: int = 26
const HALF: int = 12
const MARGIN_X: float = 15.0
const MARGIN_Y: float = 15.0
const FADE_DISTANCE: float = 50.0
const POINT_HEIGHT: float = 3.0
const SYMBOL_PREFIX: String = "alternativa.tanks.models.dom.hud.MarkerBitmaps_"
## How many cells the letter strip holds (A..H), so a cell is its width / this.
const LETTER_CELLS: int = 8
## The glyph's height as a fraction of the marker, measured on the original's own MarkerBitmaps_letters: its ink runs
## rows 6..18 of each 26 px cell, exactly half the marker. A marker is small on screen, so the original drew its letter
## proportionally about twice as large as the same letter on the world sprite (64 of that sprite's 256 px).
const LETTER_HEIGHT_RATIO: float = 0.5
## The new strip's own glyph height within its cell: rows 7..56 of 64 (measured; the original sprite strip's was 0.766,
## which is why the world sprite needed no change). The letter is drawn into a box of MARKER_SIZE x this ratio's quotient
## so that the GLYPH, not the cell, lands at the original's size — a cell drawn over the whole marker is 1.6x too big.
const STRIP_INK_RATIO: float = 50.0 / 64.0
## The side of the centred box the letter cell is drawn into, px.
const LETTER_BOX: float = float(MARKER_SIZE) * LETTER_HEIGHT_RATIO / STRIP_INK_RATIO

var _gray: Texture2D
var _red: Texture2D
var _blue: Texture2D
var _letters: Texture2D
## `{ id: String, position: Vector3 (keypoint), progress: float }` per point.
var _points: Array[Dictionary] = []
## The markers as last drawn (tools): `{ id, visible, position: Vector2, alpha, progress }`.
var _drawn: Array[Dictionary] = []
## Point id -> `{ p: float, polygon, uvs }`: the marker's clipped sector in marker-local pixels with its UVs, rebuilt only
## when that point's fill changes by 1 / 2048 of a turn or more (perf pass): the markers redraw every frame to follow the
## camera, and the sector was rebuilt and clipped for every point every frame; drawn at the marker's pixel with
## draw_set_transform.
var _sectors: Dictionary = {}
## Point id → the fill to draw now (ObjectiveField.display_progress); unset = the snapshot's score.
var _progress_source: Callable = Callable()


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_gray = ClassicSkin.texture(SYMBOL_PREFIX + "grayMarkerClass")
	_red = ClassicSkin.texture(SYMBOL_PREFIX + "redMarkerClass")
	_blue = ClassicSkin.texture(SYMBOL_PREFIX + "blueMarkerClass")
	_letters = ObjectiveField.cp_art(ObjectiveField.POINT_LETTERS)


## The points of a `battle.objectives` snapshot.
func apply_points(points: Array) -> void:
	_points.clear()
	for value: Variant in points:
		if not (value is Dictionary):
			continue
		var point: Dictionary = value
		var at: Dictionary = point.get("position", {}) if point.get("position") is Dictionary else {}
		_points.append({"id": str(point.get("id", "")), "progress": float(point.get("progress", 0.0)),
			"position": Vector3(float(at.get("x", 0.0)), float(at.get("y", 0.0)), float(at.get("z", 0.0)))})


func get_markers() -> Array[Dictionary]:
	return _drawn


## [param source] (point id → −100..100) gives the fill to draw each frame.
func set_progress_source(source: Callable) -> void:
	_progress_source = source


## The fill of [param point] to draw now: the source's, else the snapshot's score.
func _progress_of(point: Dictionary) -> float:
	return float(_progress_source.call(point["id"])) if _progress_source.is_valid() else float(point["progress"])


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	_drawn.clear()
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	var view: Vector2 = get_viewport_rect().size
	for point: Dictionary in _points:
		var world: Vector3 = (point["position"] as Vector3) + Vector3.UP * POINT_HEIGHT
		var progress: float = _progress_of(point)
		var entry: Dictionary = {"id": point["id"], "visible": false, "position": Vector2.ZERO, "alpha": 1.0,
			"progress": progress}
		_drawn.append(entry)
		if camera.is_position_behind(world):
			continue
		var screen: Vector2 = camera.unproject_position(world)
		if screen.x < MARGIN_X or screen.x > view.x - MARGIN_X or screen.y < MARGIN_Y or screen.y > view.y - MARGIN_Y:
			continue
		var distance: float = camera.global_position.distance_to(world)
		var alpha: float = 1.0
		if distance < FADE_DISTANCE:
			alpha = pow(distance / FADE_DISTANCE, 4.0)
		var at: Vector2 = Vector2(int(screen.x) - HALF, int(screen.y) - HALF)
		entry["visible"] = true
		entry["position"] = at
		entry["alpha"] = alpha
		_draw_marker(at, str(point["id"]), progress, alpha)


## [member _sectors]' entry of point [param id] at sector fraction [param p] (0..1), rebuilt when p changed.
func _local_sector(id: String, p: float) -> Dictionary:
	var cached: Dictionary = _sectors.get(id, {})
	if not cached.is_empty() and float(cached["p"]) == p:
		return cached
	var polygon: PackedVector2Array = BattleKeyPointsPanel.sector_polygon(
		Rect2(Vector2.ZERO, Vector2(MARKER_SIZE, MARKER_SIZE)), p)
	var uvs: PackedVector2Array = PackedVector2Array()
	for vertex: Vector2 in polygon:
		uvs.append(vertex / float(MARKER_SIZE))
	cached = {"p": p, "polygon": polygon, "uvs": uvs}
	_sectors[id] = cached
	return cached


func _draw_marker(at: Vector2, id: String, progress: float, alpha: float) -> void:
	var tint: Color = Color(1, 1, 1, alpha)
	var box: Rect2 = Rect2(at, Vector2(MARKER_SIZE, MARKER_SIZE))
	if _gray != null:
		draw_texture(_gray, at, tint)
	var p: float = snappedf(clampf(absf(progress) / 100.0, 0.0, 1.0), 1.0 / 2048.0)
	var coloured: Texture2D = _red if progress < 0.0 else _blue
	if progress != 0.0 and coloured != null:
		var sector: Dictionary = _local_sector(id, p)
		var polygon: PackedVector2Array = sector["polygon"]
		if polygon.size() >= 3:
			draw_set_transform(at)
			draw_colored_polygon(polygon, tint, sector["uvs"], coloured)
			draw_set_transform(Vector2.ZERO)
	if _letters != null and not id.is_empty():
		var index: int = id.unicode_at(0) - "A".unicode_at(0)
		var cell: float = float(_letters.get_width()) / float(LETTER_CELLS)
		if index >= 0 and index < LETTER_CELLS:
			var inset: float = (float(MARKER_SIZE) - LETTER_BOX) * 0.5
			var letter_box: Rect2 = Rect2(at + Vector2(inset, inset), Vector2(LETTER_BOX, LETTER_BOX))
			draw_texture_rect_region(_letters, letter_box,
				Rect2(float(index) * cell, 0.0, cell, float(_letters.get_height())), tint)
