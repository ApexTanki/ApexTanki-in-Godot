class_name ClassicScrollBar
extends Control
## The original game's scroll bar: a port of Adobe's fl.controls.ScrollBar wearing the TankGUI "green"
## skins, as the garage item strip (client-main/src/forms/garage/PartsList.as:512-530, confScroll) and
## the information panel (client-main/src/alternativa/tanks/gui/ItemInfoPanel.as:635-653) configure it.
## It is a custom Control, not a skinned Godot ScrollBar, because the fl bar behaves differently: its
## arrows are drawn over the thumb's overhanging art, an arrow or the track repeats while held, and a
## track press pages TOWARD the mouse without ever overshooting it.
##
## The fl sources are compiled into client-main/lib/TankGUI4.swc; the numbers below were read from an
## FFDec export of that library (fl/controls/ScrollBar.as, fl/controls/BaseButton.as,
## fl/containers/BaseScrollPane.as, assets/scroller/ScrollThumbSkin.as), cited as "FL <file>:<line>".
##
## Geometry, along the bar ("axis") and across it; a vertical bar is drawn as is, a horizontal one is
## the same bar transposed ((x, y) -> (y, x)), which is exactly what fl's `rotation = -90; scaleX = -1`
## does (FL ScrollBar.as:394-430): the up arrow becomes the left one, the down arrow the right one.
##   * the bar is 15 px thick                       ScrollBar.WIDTH (FL ScrollBar.as:33)
##   * up arrow 0..14, down arrow at len - 14       upArrow / downArrow setSize(WIDTH, 14) (:298-307, :262)
##   * track between them, len - 28 long            track.move(0, 14), setSize (:286, :263)
##   * thumb length page / (range + page) * track, at least 13 px; hidden when the track is 12 px or
##     less or there is nothing to scroll            updateThumb (:163-177)
##   * thumb offset (track - thumb) * pos / range   (:174)
## Art (client/game/assets/legacy, extracted from the same library), drawn in fl's child order, the arrows
## last (configUI, :282-313):
##   * track   assets.scroller.TrackGreen (15 x 1) tiled over the track   (ScrollTrackGreen / ScrollTrackSkin)
##   * thumb   assets.scroller.ThumbMiddleGreen tiled 14 px wide from 11 px before the thumb to 11 px
##             after it, with a 1 px assets.scroller.ThumbTopGreen cap at -12 and at length + 11
##             (ScrollThumbSkinGreen / ScrollThumbSkin.as:36, :71-78); the art therefore runs on under
##             the arrows, whose middle columns are transparent
##   * arrows  ScrollArrowUpGreen@1 / ScrollArrowDownGreen@1 (15 x 14), every state the same skin, so
##             there is no hover or pressed look (PartsList.as:514-521)
##   * fl's default thumbIcon (ScrollBar_thumbIcon, FL ScrollBar.as:52) is not overridden by the green
##     skins, but the extracted sprites/ScrollBar_thumbIcon.1.png is fully transparent (every pixel
##     alpha 0), so drawing it would change nothing and it is left out.
## Behaviour (left button only; Flash's MOUSE_DOWN is the primary button):
##   * arrow press: -/+ lineScrollSize = 4 px (BaseScrollPane.defaultLineScrollSize, FL
##     BaseScrollPane.as:81, :335, :342; ScrollBar.as:361-368)
##   * track press: one page (pageScrollSize 0 -> pageSize = the visible size, :337-340) toward the
##     mouse, never past it: min(target, pos + page) / max(target, pos - page) (:369-381)
##   * held arrow / track: auto-repeat, a step at the press, another after repeatDelay 500 ms, then one
##     every repeatInterval 35 ms (FL ScrollBar.as:53-54, BaseButton.as:78-86, :201-213); the repeat
##     ends when the mouse leaves the pressed part (ROLL_OUT -> endPress, BaseButton.as:131-135) and is
##     not resumed by coming back (ROLL_OVER also ends it, :126-130)
##   * thumb drag: pos = clamp(mouse - track start - grab offset, 0, track - thumb) / (track - thumb)
##     * range, the grab offset taken at the press (:342-346, :384-392)
##   * no hand cursor anywhere on the bar (BaseButton.as:58-60, ScrollBar.as:287)
## The mouse wheel is NOT handled here: in fl the wheel belongs to the pane / list that owns the bar,
## so wheel events bubble to the parent (Control.force_pass_scroll_events).
##
## The owner feeds the range with [method configure] and applies [signal scroll_requested]; the bar
## hides itself when there is nothing to scroll (scroll policy AUTO: TileList.as:716-731,
## BaseScrollPane.as:152-175).

## The user moved the bar to [param new_position] (already clamped to 0 .. max). The owner applies it
## and normally calls [method configure] back.
signal scroll_requested(new_position: float)

enum Part { NONE, UP_ARROW, DOWN_ARROW, TRACK, THUMB }

## ScrollBar.WIDTH (FL ScrollBar.as:33).
const THICKNESS: float = 15.0
## upArrow / downArrow setSize(WIDTH, 14) (FL ScrollBar.as:298, :303).
const ARROW_LENGTH: float = 14.0
## `thumb.height = Math.max(13, ...)` (FL ScrollBar.as:173).
const THUMB_MIN_LENGTH: float = 13.0
## `if (track.height <= 12 || ...) thumb.visible = false` (FL ScrollBar.as:166).
const THUMB_HIDE_TRACK: float = 12.0
## ScrollThumbSkin._width = 14 (assets/scroller/ScrollThumbSkin.as:12; CM controls/scroller/ScrollThumbSkin.as:10).
const THUMB_ART_WIDTH: float = 14.0
## The middle pattern runs from -11 to length + 11 (ScrollThumbSkin.as:76 `drawRect(0, -11, w, h + 22)`).
const THUMB_ART_OVERHANG: float = 11.0
## The 1 px caps sit at -12 and length + 11 (ScrollThumbSkin.as:36, :73).
const THUMB_CAP_OFFSET: float = 12.0
## BaseScrollPane.defaultLineScrollSize (FL BaseScrollPane.as:81), given to both bars (:335, :342).
const LINE_SCROLL_SIZE: float = 4.0
## "repeatDelay": 500, "repeatInterval": 35 (FL ScrollBar.as:53-54, BaseButton.as:37-38).
const REPEAT_DELAY_MSEC: float = 500.0
const REPEAT_INTERVAL_MSEC: float = 35.0

## ASSUMPTION (the sources only multiply MouseEvent.delta): the delta Flash reports for one wheel notch,
## 3 on Windows with the default system setting, 1 elsewhere. Shared by every fl-style wheel handler
## here (the item strip's `delta * 10`, the information pane's `delta * 4`).
const WINDOWS_WHEEL_DELTA_PER_NOTCH: float = 3.0
const OTHER_WHEEL_DELTA_PER_NOTCH: float = 1.0

const TRACK_SYMBOL: String = "assets.scroller.TrackGreen"
const THUMB_MIDDLE_SYMBOL: String = "assets.scroller.ThumbMiddleGreen"
const THUMB_CAP_SYMBOL: String = "assets.scroller.ThumbTopGreen"
const UP_ARROW_SYMBOL: String = "ScrollArrowUpGreen@1"
const DOWN_ARROW_SYMBOL: String = "ScrollArrowDownGreen@1"

## True: a vertical bar (up arrow on top). False: the horizontal bar (fl's transposed vertical one).
@export var vertical: bool = true

var _scroll_position: float = 0.0
var _page_size: float = 0.0
var _max_position: float = 0.0
## The part the left button went down on (NONE when the button is up).
var _pressed_part: Part = Part.NONE
## True while an arrow / track press keeps repeating (false once the mouse has left the part).
var _repeating: bool = false
## Milliseconds until the next repeat step; the first wait is REPEAT_DELAY_MSEC.
var _repeat_left_msec: float = 0.0
## Mouse position along the axis minus the thumb's offset at the press (thumbScrollOffset).
var _grab_offset: float = 0.0
## Last mouse position seen during a press, in bar space (x across, y along the axis). The repeat of
## a held track press re-reads it on every step, as fl re-reads track.mouseY (FL ScrollBar.as:371).
var _mouse_bar: Vector2 = Vector2.ZERO

var _track_texture: Texture2D
var _thumb_middle_texture: Texture2D
var _thumb_cap_texture: Texture2D
var _up_arrow_texture: Texture2D
var _down_arrow_texture: Texture2D


func _ready() -> void:
	_track_texture = ClassicSkin.texture(TRACK_SYMBOL)
	_thumb_middle_texture = ClassicSkin.texture(THUMB_MIDDLE_SYMBOL)
	_thumb_cap_texture = ClassicSkin.texture(THUMB_CAP_SYMBOL)
	_up_arrow_texture = ClassicSkin.texture(UP_ARROW_SYMBOL)
	_down_arrow_texture = ClassicSkin.texture(DOWN_ARROW_SYMBOL)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	focus_mode = Control.FOCUS_NONE
	set_process(false)
	visible = _max_position > 0.0


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_EXIT_TREE:
			_end_press()
		NOTIFICATION_VISIBILITY_CHANGED:
			if not is_visible_in_tree():
				_end_press()
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			# ASSUMPTION (Flash has no equivalent): a press cannot outlive the window losing focus.
			_end_press()
		NOTIFICATION_RESIZED:
			queue_redraw()


func _process(delta: float) -> void:
	advance(delta)


# --- Public API ----------------------------------------------------------------------------------


## Sets the scroll range: [param new_position] (clamped to 0 .. [param max_position]), the visible
## size [param page] (the thumb's share and the track step) and the largest position. The bar shows
## only while there is something to scroll.
func configure(new_position: float, page: float, max_position: float) -> void:
	_max_position = maxf(max_position, 0.0)
	_page_size = maxf(page, 0.0)
	_scroll_position = clampf(new_position, 0.0, _max_position)
	visible = _max_position > 0.0
	queue_redraw()


func scroll_position() -> float:
	return _scroll_position


func max_scroll_position() -> float:
	return _max_position


func page_size() -> float:
	return _page_size


## The bar's length along its axis, in pixels.
func bar_length() -> float:
	return size.y if vertical else size.x


func track_length() -> float:
	return maxf(0.0, bar_length() - 2.0 * ARROW_LENGTH)


## True when the thumb is drawn (and can be dragged).
func thumb_visible() -> bool:
	return track_length() > THUMB_HIDE_TRACK and _max_position > 0.0


## The logical thumb length (without the art's overhang).
func thumb_length() -> float:
	if not thumb_visible():
		return 0.0
	return maxf(THUMB_MIN_LENGTH, _page_size / (_max_position + _page_size) * track_length())


## Where the logical thumb starts along the axis (the up arrow's end at position 0).
func thumb_offset() -> float:
	if not thumb_visible():
		return ARROW_LENGTH
	return ARROW_LENGTH + (track_length() - thumb_length()) * (_scroll_position / _max_position)


## The rectangle of [param part] in this control's local coordinates (a horizontal bar's are the
## transposed vertical ones). The thumb's is its drawn art, overhang included, which is also its hit
## area in Flash.
func part_rect(part: Part) -> Rect2:
	return _to_local_rect(_bar_rect(part))


## The part under [param local_point] (this control's local coordinates), topmost first: arrows,
## thumb, track (fl's child order, FL ScrollBar.as:282-313).
func part_at(local_point: Vector2) -> Part:
	return _part_at_bar(_to_bar(local_point))


## True while the left button is down on the bar.
func is_pressed() -> bool:
	return _pressed_part != Part.NONE


## Runs the auto-repeat clock by [param seconds]. _process() calls it while an arrow or the track is
## held; a tool can call it to step time exactly.
func advance(seconds: float) -> void:
	if not _repeating:
		set_process(false)
		return
	_repeat_left_msec -= seconds * 1000.0
	while _repeating and _repeat_left_msec <= 0.0:
		# BaseButton.buttonDown: after the first (500 ms) wait the timer runs every 35 ms (:208-212).
		_repeat_left_msec += REPEAT_INTERVAL_MSEC
		_repeat_step()


## Flash's MouseEvent.delta for one notch of the wheel on this OS (see WINDOWS_WHEEL_DELTA_PER_NOTCH).
static func wheel_delta_per_notch() -> float:
	return WINDOWS_WHEEL_DELTA_PER_NOTCH if OS.get_name() == "Windows" else OTHER_WHEEL_DELTA_PER_NOTCH


## The canvas transform that turns bar space (x across, y along) into local space: identity for a
## vertical bar, the transpose (x, y) -> (y, x) for a horizontal one (FL ScrollBar.as:413-421).
func bar_to_local_transform() -> Transform2D:
	if vertical:
		return Transform2D.IDENTITY
	return Transform2D(Vector2(0.0, 1.0), Vector2(1.0, 0.0), Vector2.ZERO)


# --- Input ---------------------------------------------------------------------------------------


func _gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null:
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		if button.pressed:
			_begin_press(_to_bar(button.position))
		else:
			_end_press()
		accept_event()
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null and _pressed_part != Part.NONE:
		if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			# The release never arrived (ASSUMPTION: Flash would keep the press; the port ends it).
			_end_press()
			return
		_mouse_bar = _to_bar(motion.position)
		if _pressed_part == Part.THUMB:
			_drag_thumb()
		elif _repeating and _part_at_bar(_mouse_bar) != _pressed_part:
			# ROLL_OUT ends the press (BaseButton.as:131-135); coming back does not restart it.
			_stop_repeat()
		accept_event()


func _begin_press(bar_point: Vector2) -> void:
	_end_press()
	var part: Part = _part_at_bar(bar_point)
	if part == Part.NONE or _max_position <= 0.0:
		return
	_pressed_part = part
	_mouse_bar = bar_point
	if part == Part.THUMB:
		# thumbPressHandler: thumbScrollOffset = mouseY - thumb.y (FL ScrollBar.as:384-392).
		_grab_offset = bar_point.y - thumb_offset()
		return
	# BaseButton.startPress: one step now, the repeat timer armed with repeatDelay (:78-86).
	_repeating = true
	_repeat_left_msec = REPEAT_DELAY_MSEC
	set_process(true)
	_repeat_step()


func _end_press() -> void:
	_pressed_part = Part.NONE
	_stop_repeat()


func _stop_repeat() -> void:
	_repeating = false
	set_process(false)


## One BUTTON_DOWN of the pressed arrow or the track (scrollPressHandler, FL ScrollBar.as:356-382).
## A held track press stops once the thumb has reached the mouse (the mouse is then over the thumb,
## no longer over the track: the ROLL_OUT of BaseButton.as:131-135).
func _repeat_step() -> void:
	match _pressed_part:
		Part.UP_ARROW:
			_request(_scroll_position - LINE_SCROLL_SIZE)
		Part.DOWN_ARROW:
			_request(_scroll_position + LINE_SCROLL_SIZE)
		Part.TRACK:
			if _part_at_bar(_mouse_bar) != Part.TRACK:
				_stop_repeat()
				return
			var track: float = track_length()
			if track <= 0.0:
				return
			var target: float = (_mouse_bar.y - ARROW_LENGTH) / track * _max_position
			var page: float = _page_size
			if _scroll_position < target:
				_request(minf(target, _scroll_position + page))
			elif _scroll_position > target:
				_request(maxf(target, _scroll_position - page))
		_:
			_stop_repeat()


## handleThumbDrag (FL ScrollBar.as:342-346).
func _drag_thumb() -> void:
	var free_length: float = track_length() - thumb_length()
	if free_length <= 0.0:
		return
	var offset: float = clampf(_mouse_bar.y - ARROW_LENGTH - _grab_offset, 0.0, free_length)
	_request(offset / free_length * _max_position)


## setScrollPosition: clamp, and tell the owner only when the position really changes (:189-202).
func _request(new_position: float) -> void:
	var clamped: float = clampf(new_position, 0.0, _max_position)
	if is_equal_approx(clamped, _scroll_position):
		return
	_scroll_position = clamped
	queue_redraw()
	scroll_requested.emit(clamped)


# --- Geometry ------------------------------------------------------------------------------------


func _to_bar(local_point: Vector2) -> Vector2:
	return local_point if vertical else Vector2(local_point.y, local_point.x)


func _to_local_rect(bar_rect: Rect2) -> Rect2:
	if vertical:
		return bar_rect
	return Rect2(Vector2(bar_rect.position.y, bar_rect.position.x), Vector2(bar_rect.size.y, bar_rect.size.x))


func _down_arrow_offset() -> float:
	# downArrow.move(0, Math.max(upArrow.height, height - downArrow.height)) (FL ScrollBar.as:262).
	return maxf(ARROW_LENGTH, bar_length() - ARROW_LENGTH)


## Rectangles in bar space (x across 0 .. 15, y along the axis).
func _bar_rect(part: Part) -> Rect2:
	match part:
		Part.UP_ARROW:
			return Rect2(0.0, 0.0, THICKNESS, ARROW_LENGTH)
		Part.DOWN_ARROW:
			return Rect2(0.0, _down_arrow_offset(), THICKNESS, ARROW_LENGTH)
		Part.TRACK:
			return Rect2(0.0, ARROW_LENGTH, THICKNESS, track_length())
		Part.THUMB:
			if not thumb_visible():
				return Rect2()
			return Rect2(0.0, _thumb_draw_offset() - THUMB_CAP_OFFSET, THUMB_ART_WIDTH,
				_thumb_draw_length() + 2.0 * THUMB_CAP_OFFSET)
		_:
			return Rect2()


func _part_at_bar(bar_point: Vector2) -> Part:
	if _hits(Part.UP_ARROW, bar_point):
		return Part.UP_ARROW
	if _hits(Part.DOWN_ARROW, bar_point):
		return Part.DOWN_ARROW
	if _hits(Part.THUMB, bar_point):
		return Part.THUMB
	if _hits(Part.TRACK, bar_point):
		return Part.TRACK
	return Part.NONE


func _hits(part: Part, bar_point: Vector2) -> bool:
	var rect: Rect2 = _bar_rect(part)
	return rect.has_area() and rect.has_point(bar_point)


## The thumb skin keeps whole pixels: `set height` stores int(height) and `set y` int(y)
## (ScrollThumbSkin.as:45-54). The port draws and hit-tests the thumb on the same whole pixels.
func _thumb_draw_offset() -> float:
	return floorf(thumb_offset())


func _thumb_draw_length() -> float:
	return floorf(thumb_length())


# --- Drawing -------------------------------------------------------------------------------------


func _draw() -> void:
	draw_set_transform_matrix(bar_to_local_transform())
	var track: float = track_length()
	if _track_texture != null and track > 0.0:
		# ScrollTrackSkin.draw: a 15-wide bitmap fill over the whole track.
		draw_texture_rect(_track_texture, Rect2(0.0, ARROW_LENGTH, THICKNESS, track), true)
	if thumb_visible():
		var start: float = _thumb_draw_offset()
		var length: float = _thumb_draw_length()
		if _thumb_middle_texture != null:
			draw_texture_rect(_thumb_middle_texture,
				Rect2(0.0, start - THUMB_ART_OVERHANG, THUMB_ART_WIDTH, length + 2.0 * THUMB_ART_OVERHANG), true)
		if _thumb_cap_texture != null:
			var cap_source: Rect2 = Rect2(0.0, 0.0, THUMB_ART_WIDTH, 1.0)
			draw_texture_rect_region(_thumb_cap_texture, Rect2(0.0, start - THUMB_CAP_OFFSET, THUMB_ART_WIDTH, 1.0), cap_source)
			draw_texture_rect_region(_thumb_cap_texture, Rect2(0.0, start + length + THUMB_ART_OVERHANG, THUMB_ART_WIDTH, 1.0), cap_source)
	if _up_arrow_texture != null:
		draw_texture_rect(_up_arrow_texture, Rect2(0.0, 0.0, THICKNESS, ARROW_LENGTH), false)
	if _down_arrow_texture != null:
		draw_texture_rect(_down_arrow_texture, Rect2(0.0, _down_arrow_offset(), THICKNESS, ARROW_LENGTH), false)
	draw_set_transform_matrix(Transform2D.IDENTITY)
