class_name ClassicRankRange
extends Control
## The reference create form's rank-range slider: `controls.slider.SelectRank` with its `SelectRankThumb`
## (TankiVerse-main/client-main/src/controls/slider/SelectRank.as, SelectRankThumb.as, SliderThumb.as, SliderTrack.as;
## docs/BATTLE_SPEC.md §8.8). One thumb spans the chosen range [min_rank, max_rank] over the bounds
## [min_value, max_value]; its left 10 px move the minimum, its right 10 px the maximum and the middle moves both.
##
## Rules (SelectRank.as:38-95, :146-209), all ported:
##   - the range never spreads over more than [constant MAX_SPREAD] ranks (`_maxRangRange = 28`);
##   - the player's own rank ([member current_rank]) always stays inside it — the minimum cannot pass it going right,
##     the maximum cannot pass it going left, and a centre drag stops where the range would leave it;
##   - the range never leaves [min_value, max_value] (the map's range capped to 1..31, CreateBattleForm.as:677-689).
## Drawing (SliderTrack(false) — no tick marks — and SelectRankThumb.draw):
##   - track: left cap 5 px, tiled centre, right cap 6 px, 30 px high (`assets.slider.slider_TRACK_*`);
##   - thumb: x = int(tick * (min_rank - min_value)), width = 36 + tick * (max_rank - min_rank), with
##     tick = (width + 2 - 36) / (max_value - min_value) (SelectRank.as:121-127); left cap 10, tiled centre, right cap 10
##     (`assets.slider.slider_THUMB_*`);
##   - the small rank icons of the two ends at y 9, 11 px in from each end — or one, centred, when both ends are the same
##     rank — and, when the range spans more than one rank, the arrow bitmap (4 x 7) at (5, 12) and mirrored at (w - 9, 12).

signal range_changed(min_rank: int, max_rank: int)

const HEIGHT: float = 30.0
## `_maxRangRange = 28` (SelectRank.as:13).
const MAX_SPREAD: int = 28
## `_thumb_width = 36` (SelectRank.as:24).
const THUMB_MIN_WIDTH: float = 36.0
## SelectRankThumb's drag zones: 10 px at each end (SelectRankThumb.as:30-47).
const ZONE_WIDTH: float = 10.0
const ICON_Y: float = 9.0
const ICON_INSET: float = 11.0
const ARROW_POSITION: Vector2 = Vector2(5.0, 12.0)
const ARROW_RIGHT_INSET: float = 9.0
const ZONE_NONE: int = 0
const ZONE_LEFT: int = 1
const ZONE_CENTER: int = 2
const ZONE_RIGHT: int = 3

var current_rank: int = 1
var min_value: int = 1
var max_value: int = 31
var min_rank: int = 1
var max_rank: int = 1

var _drag_zone: int = ZONE_NONE
## Where the pointer grabbed the zone, relative to the zone's own left edge (the reference's `curThumbX`).
var _grab_offset: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(THUMB_MIN_WIDTH, HEIGHT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func _ready() -> void:
	resized.connect(queue_redraw)


## What the form does when it opens (CreateBattleForm.as:219-229 `set currentRang`): the player's rank (capped at 31),
## the range [rank - 2, rank + 2], then the map's bounds clamp it. Emits nothing.
func reset_for_rank(rank: int, bounds_min: int, bounds_max: int) -> void:
	current_rank = mini(rank, 31)
	min_rank = current_rank - 2
	max_rank = current_rank + 2
	set_bounds(bounds_min, bounds_max)


## The map's range, capped to 1..31 (CreateBattleForm.as:677-689): the ends of the range are pulled inside it. Emits
## nothing; the caller reads [member min_rank] / [member max_rank].
func set_bounds(bounds_min: int, bounds_max: int) -> void:
	min_value = maxi(bounds_min, 1)
	max_value = maxi(mini(bounds_max, 31), min_value)
	if min_rank < min_value:
		min_rank = min_value
	if max_rank > max_value:
		max_rank = max_value
	if max_rank < min_rank:
		max_rank = min_rank
	queue_redraw()


## The slider's tick: pixels per rank (SelectRank.as:121-127). 0 when the bounds hold a single rank.
func thumb_tick() -> float:
	var span: int = max_value - min_value
	if span <= 0:
		return 0.0
	return (size.x + 2.0 - THUMB_MIN_WIDTH) / float(span)


## The thumb's rectangle in this control's coordinates.
func thumb_rect() -> Rect2:
	var tick: float = thumb_tick()
	var x: float = floorf(tick * float(min_rank - min_value))
	var width: float = THUMB_MIN_WIDTH + tick * float(max_rank - min_rank)
	return Rect2(x, 0.0, width, HEIGHT)


## Moves one drag zone by [param pixels], exactly as a mouse drag of that distance does (tools and checks call it).
func drag_by(zone: int, pixels: float) -> void:
	_drag_zone = zone
	_grab_offset = 0.0
	_drag_to(_zone_left(zone) + pixels)
	_drag_zone = ZONE_NONE


func _gui_input(event: InputEvent) -> void:
	var button_event: InputEventMouseButton = event as InputEventMouseButton
	if button_event != null and button_event.button_index == MOUSE_BUTTON_LEFT:
		if button_event.pressed:
			_drag_zone = _zone_at(button_event.position)
			if _drag_zone != ZONE_NONE:
				_grab_offset = button_event.position.x - _zone_left(_drag_zone)
		else:
			_drag_zone = ZONE_NONE
		accept_event()
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null and _drag_zone != ZONE_NONE:
		_drag_to(motion.position.x)
		accept_event()


func _notification(what: int) -> void:
	# A drag never outlives the control's visibility (the form hiding mid-drag).
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_drag_zone = ZONE_NONE


## The zone under [param point]: the thumb's left 10 px, its right 10 px, or the middle.
func _zone_at(point: Vector2) -> int:
	var thumb: Rect2 = thumb_rect()
	if not thumb.has_point(point):
		return ZONE_NONE
	if point.x < thumb.position.x + ZONE_WIDTH:
		return ZONE_LEFT
	if point.x >= thumb.end.x - ZONE_WIDTH:
		return ZONE_RIGHT
	return ZONE_CENTER


## The left edge of a zone, where the reference measures `mouseX` from (leftDrag at the thumb's x, centreDrag 10 px in,
## rightDrag at width - 10).
func _zone_left(zone: int) -> float:
	var thumb: Rect2 = thumb_rect()
	match zone:
		ZONE_CENTER:
			return thumb.position.x + ZONE_WIDTH
		ZONE_RIGHT:
			return thumb.end.x - ZONE_WIDTH
		_:
			return thumb.position.x


## SelectRank.dragThumb (SelectRank.as:146-209) for a pointer at [param pointer_x].
func _drag_to(pointer_x: float) -> void:
	var tick: float = thumb_tick()
	if tick <= 0.0:
		return
	var local_x: float = pointer_x - _zone_left(_drag_zone)
	var moving_left: bool = local_x < _grab_offset
	var moving_right: bool = local_x > _grab_offset
	var min_below_current: bool = min_rank < current_rank
	var max_above_current: bool = max_rank > current_rank
	# `int(...)` in AS3 truncates towards zero.
	var steps: int = int((local_x - _grab_offset) / tick)
	var before_min: int = min_rank
	var before_max: int = max_rank
	if _drag_zone == ZONE_LEFT and (moving_left or min_below_current):
		min_rank += steps
		_check_min_rank()
		_check_max_rank()
	elif _drag_zone == ZONE_RIGHT and (moving_right or max_above_current):
		max_rank += steps
		_check_min_rank()
		_check_max_rank()
	elif _drag_zone == ZONE_CENTER and (moving_left or min_below_current) and (moving_right or max_above_current):
		min_rank += steps
		max_rank += steps
		var spread: int = max_rank - min_rank
		if min_rank < min_value:
			min_rank = min_value
			max_rank = min_value + spread
		if max_rank > max_value:
			max_rank = max_value
			min_rank = max_rank - spread
		spread = max_rank - min_rank
		if min_rank > current_rank:
			min_rank = current_rank
			max_rank = min_rank + spread
		if max_rank < current_rank:
			max_rank = current_rank
			min_rank = max_rank - spread
	if min_rank != before_min or max_rank != before_max:
		queue_redraw()
		range_changed.emit(min_rank, max_rank)


## SelectRank.checkMinRang (SelectRank.as:38-66).
func _check_min_rank() -> void:
	if min_rank < min_value:
		min_rank = min_value
	elif min_rank < current_rank - MAX_SPREAD:
		min_rank = current_rank - MAX_SPREAD
		max_rank = current_rank
	elif min_rank < max_rank - MAX_SPREAD:
		max_rank = min_rank + MAX_SPREAD
	elif min_rank > current_rank:
		min_rank = current_rank


## SelectRank.checkMaxRang (SelectRank.as:67-95).
func _check_max_rank() -> void:
	if max_rank > max_value:
		max_rank = max_value
	elif max_rank > current_rank + MAX_SPREAD:
		max_rank = current_rank + MAX_SPREAD
		min_rank = current_rank
	elif max_rank > min_rank + MAX_SPREAD:
		min_rank = max_rank - MAX_SPREAD
	elif max_rank < current_rank:
		max_rank = current_rank


func _draw() -> void:
	var width: float = size.x
	_draw_strip("assets.slider.slider_TRACK_", 0.0, width, 5.0, 6.0)
	var thumb: Rect2 = thumb_rect()
	_draw_strip("assets.slider.slider_THUMB_", thumb.position.x, thumb.size.x, 10.0, 10.0)
	var min_icon: Texture2D = _small_rank_icon(min_rank)
	if max_rank == min_rank:
		if min_icon != null:
			draw_texture(min_icon, Vector2(thumb.position.x + floorf((thumb.size.x - min_icon.get_width()) * 0.5), ICON_Y))
		return
	if min_icon != null:
		draw_texture(min_icon, Vector2(thumb.position.x + ICON_INSET, ICON_Y))
	var max_icon: Texture2D = _small_rank_icon(max_rank)
	if max_icon != null:
		draw_texture(max_icon, Vector2(thumb.end.x - max_icon.get_width() - ICON_INSET, ICON_Y))
	var arrow: Texture2D = ClassicSkin.texture("controls.slider.SelectRankThumb_bitmapArrow")
	if arrow != null:
		draw_texture(arrow, thumb.position + ARROW_POSITION)
		# The same bitmap rotated by pi (SelectRankThumb.as:72-77): a flipped rect drawn at the right end.
		var right_arrow: Rect2 = Rect2(Vector2(thumb.end.x - ARROW_RIGHT_INSET + arrow.get_width(), ARROW_POSITION.y),
				Vector2(-arrow.get_width(), arrow.get_height()))
		draw_texture_rect(arrow, right_arrow, false)


## A three-part strip: caps of [param left_width] / [param right_width], centre tiled between them.
func _draw_strip(prefix: String, x: float, width: float, left_width: float, right_width: float) -> void:
	var left: Texture2D = ClassicSkin.texture(prefix + "LEFT")
	var center: Texture2D = ClassicSkin.texture(prefix + "CENTER")
	var right: Texture2D = ClassicSkin.texture(prefix + "RIGHT")
	if left != null:
		draw_texture_rect(left, Rect2(x, 0.0, left_width, HEIGHT), false)
	var middle: float = width - left_width - right_width
	if center != null and middle > 0.0:
		draw_texture_rect(center, Rect2(x + left_width, 0.0, middle, HEIGHT), true)
	if right != null:
		draw_texture_rect(right, Rect2(x + width - right_width, 0.0, right_width, HEIGHT), false)


## The reference's SmallRankIcon art: DefaultRanksBitmaps.smallRanks (client-main forms/ranks/SmallRankIcon.as), 12 x 12.
static func _small_rank_icon(rank: int) -> Texture2D:
	return ClassicSkin.texture("forms.ranks.DefaultRanksBitmaps_bitmapSmallRank%02d" % clampi(rank, 1, 31))
