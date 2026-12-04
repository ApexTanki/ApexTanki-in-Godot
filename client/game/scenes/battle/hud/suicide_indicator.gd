class_name BattleSuicideIndicator
extends Control
## The panel that counts down a self-destruction (docs/BATTLE_SPEC.md §4.8).
##
## `controls/SuicideIndicator.as`, 140 lines, ported drawing call by drawing call. It is the only
## thing on screen while a self-destruct runs, and the original's is deliberately plain: a black
## rounded panel, a skull-and-crossbones, and one line of text that changes once a second.
##
## [b]There is no progress bar of any kind.[/b] No radial fill, no linear fill, no fade, no scale,
## no pulse, no colour change. The entire animation is the number ticking and the label re-centring
## itself in the fixed-width panel (`:73-85`). A port that adds a sweeping ring would look better and
## be wrong.
##
## The geometry is the original's arithmetic, not a redesign (`SuicideIndicator.init`, `:44-71`):
##
##     topPadding 33, sidePadding 33, gap 5, font 16 pt
##     icon.y      = topPadding − 5                     = 28
##     label.y     = icon.y + icon.height + 2 × gap     = 28 + 95 + 10 = 133
##     width       = max(width, labelWidth) + 2 × side  = labelWidth + 66
##     height      = label.y + labelHeight + topPadding − 5
##     icon.x      = (width − icon.width) >> 1          — horizontally centred
##
## The label is measured once, at construction, against the widest string the counter can produce
## (`this._throughText.replace(TIME_REPLACE_PATTERN," 99:99")`, `:61`), so the panel never resizes as
## the numbers tick down.
##
## The background is `BlackRoundRect.draw()` (`BlackRoundRect.as:16-47`): four 8×8 rounded corner
## bitmaps and three fills of a 1×1 `0x99000000` pixel — black at alpha 153/255 = 60%. No border
## (`StatLineBase.draw()` only frames when `frameColor != 0`, and it is 0 here), no gradient, no drop
## shadow. A [StyleBoxFlat] with a corner radius of 8 is the same picture.
##
## [b]The counter reads 3, 2, 1[/b] — not 4, 3, 2, 1. `set seconds` takes an `int` (`:73`), so the
## `Math.max((end − now) / 1000, 0)` it is fed (`:110-111`) is TRUNCATED, and the `+ 1` in the
## formatter (`:79`) compensates that truncation rather than introducing an off-by-one. The original
## does flash "50:01" for exactly one frame because `show()` passes the raw 3000 to a setter that
## expects seconds (`:95`); that is a bug in the fork and is not reproduced here.
##
## Three more fork bugs the port does not carry: `showSuicideIndicator` builds a NEW instance every
## time and merely hides the old one (`BattlefieldModel.as:962-977`) — this reuses one node;
## `hideSuicideIndicator` sets `visible = false` without calling `hide()`, so the ENTER_FRAME
## listener leaks (`:978-981`) — this stops processing; and the `time` argument is ignored in favour
## of a hardcoded 3000 (`:100`) — [method show_countdown] honours what it is given.

## `SuicideIndicator.init`'s `_loc1_` (`:50`) — the inset above the icon and below the text.
const TOP_PADDING: float = 33.0
## ...its `_loc2_` (`:51`), the inset either side of the text.
const SIDE_PADDING: float = 33.0
## ...its `_loc3_` (`:52`), doubled between the icon and the label.
const GAP: float = 5.0
## ...and its `_loc4_` (`:53`), the label's point size.
const FONT_SIZE: int = 16
## `_loc5_.y = _loc1_ - 5` (`:56`).
const ICON_Y: float = TOP_PADDING - 5.0
## The icon is `controls/1051.png` in the reference, measured at 106 × 95.
const ICON_SIZE: Vector2 = Vector2(106.0, 95.0)
const ICON_PATH: String = "res://assets/legacy/controls.SuicideIndicator_reArmorIconClass.png"
## `_loc6_ = _loc5_.y + _loc5_.height + 2 * _loc3_` (`:57`) — where the label's top edge sits.
const LABEL_Y: float = ICON_Y + ICON_SIZE.y + 2.0 * GAP
## `BlackRoundRect`'s 8 × 8 corner bitmaps (`BlackRoundRect.as:22-44`).
const CORNER_RADIUS: int = 8
## Its fill pixel, `new BitmapData(1, 1, true, 0x99000000)` (`BlackRoundRect.as:14`) — black at
## 153/255.
const PANEL_COLOR: Color = Color(0.0, 0.0, 0.0, 153.0 / 255.0)
## `Label.as:18`: the text is plain white.
const TEXT_COLOR: Color = Color(1.0, 1.0, 1.0)
## The widest string the counter can produce, which is what the panel is measured against (`:61`).
## The double space is the original's: the template already ends in a space and the replacement
## begins with one.
const WIDEST_TIME: String = " 99:99"

## The translation key of the whole line. `_throughText` is
## "You will self-destruct in: {time}" (`:49`); the {time} slot is the only substitution.
const TEXT_KEY: String = "BATTLE_SELF_DESTRUCT_IN"
const TIME_SLOT: String = "{time}"

var _icon: TextureRect = null
var _label: Label = null
## When the countdown ends, in milliseconds on [method Time.get_ticks_msec]'s clock.
var _end_ms: int = 0
## The last whole second written to the label, so the [Label] is touched once a second and not once
## a frame — `set seconds` early-outs on an unchanged value (`:75`).
var _shown_seconds: int = -1


func _ready() -> void:
	# The panel draws itself and the two children sit on it; nothing here is laid out by a container,
	# because the original's geometry is absolute arithmetic and a container would fight it.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	visible = false
	set_process(false)


func _build() -> void:
	_icon = TextureRect.new()
	_icon.name = "Skull"
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(ICON_PATH):
		_icon.texture = load(ICON_PATH) as Texture2D
	_icon.size = ICON_SIZE
	add_child(_icon)

	_label = Label.new()
	_label.name = "TimeLabel"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override(&"font_size", FONT_SIZE)
	_label.add_theme_color_override(&"font_color", TEXT_COLOR)
	add_child(_label)
	_layout()


## The original measures the label against its widest possible string ONCE and never resizes
## (`:61-70`), which is why the panel does not twitch as the counter ticks. A language switch measures it
## again ([method _notification]): the original listens only for RESIZE and ENTER_FRAME (`:98-99`), so it never
## sees one, and a longer translation would otherwise run out of the panel.
func _layout() -> void:
	_label.text = _line_for(WIDEST_TIME)
	var label_size: Vector2 = _label.get_minimum_size()
	var panel_width: float = label_size.x + 2.0 * SIDE_PADDING
	var panel_height: float = LABEL_Y + label_size.y + TOP_PADDING - 5.0
	custom_minimum_size = Vector2(panel_width, panel_height)
	size = custom_minimum_size
	# `_loc5_.x = width - _loc5_.width >> 1` (`:69`).
	_icon.position = Vector2(floorf((panel_width - ICON_SIZE.x) * 0.5), ICON_Y)
	_label.position = Vector2(0.0, LABEL_Y)
	_label.size = Vector2(panel_width, label_size.y)
	# `this._timeLabel.x = width - this._timeLabel.width >> 1` on every text change (`:83`) — with the
	# label spanning the panel, centring the text in it is the same thing and cannot jitter.
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_centre_on_parent()


## `onResize` (`:102-106`): dead centre of the screen, integer-floored. The original floors with
## `>> 1` and lands off-centre when the viewport-scale setting is reduced, because it is a child of
## the scaled viewport rather than of the stage; this centres on the HUD, which is what the fork was
## trying to do.
func _centre_on_parent() -> void:
	var parent: Control = get_parent() as Control
	var area: Vector2 = parent.size if parent != null else Vector2.ZERO
	# A parent that has not been laid out yet reports nothing, and centring against nothing would put
	# the panel off the top-left corner. The viewport is the right fallback and the same answer once
	# the HUD has its size, because the HUD is a full-rect Control.
	if area.x <= 0.0 or area.y <= 0.0:
		area = get_viewport_rect().size
	position = ((area - size) * 0.5).floor()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _label != null:
		_centre_on_parent()
	elif what == NOTIFICATION_TRANSLATION_CHANGED and _label != null:
		# The widest line is another width in another language, so the panel is measured again and the line shown now
		# is written in the new language at once instead of at the next tick.
		_layout()
		if is_counting():
			_shown_seconds = -1
			_refresh()


func _draw() -> void:
	# `BlackRoundRect.draw()` in one call: black at 60%, 8 px corners, no frame.
	var panel: StyleBoxFlat = StyleBoxFlat.new()
	panel.bg_color = PANEL_COLOR
	panel.corner_radius_top_left = CORNER_RADIUS
	panel.corner_radius_top_right = CORNER_RADIUS
	panel.corner_radius_bottom_left = CORNER_RADIUS
	panel.corner_radius_bottom_right = CORNER_RADIUS
	draw_style_box(panel, Rect2(Vector2.ZERO, size))


# --- What the battle screen drives ------------------------------------------------------------


## Shows the panel and starts the countdown over [param seconds]. `show()` (`:87-100`), minus the
## one-frame "50:01" the fork flashes.
func show_countdown(seconds: float) -> void:
	_end_ms = Time.get_ticks_msec() + int(roundf(maxf(seconds, 0.0) * 1000.0))
	_shown_seconds = -1
	_centre_on_parent()
	visible = true
	set_process(true)
	_refresh()


## `hide()` (`:114-124`), which the fork never actually calls.
func hide_countdown() -> void:
	visible = false
	set_process(false)
	_shown_seconds = -1


func is_counting() -> bool:
	return visible and is_processing()


## Seconds left on the panel's own clock, for the battle screen and the checks to read.
func get_seconds_left() -> float:
	return maxf(float(_end_ms - Time.get_ticks_msec()) * 0.001, 0.0)


func _process(_delta: float) -> void:
	# `updateTimer` runs on ENTER_FRAME (`:108-112`) and the setter early-outs when the whole second
	# has not changed, so the TextField is touched about once a second.
	_refresh()


func _refresh() -> void:
	var remaining_ms: int = maxi(_end_ms - Time.get_ticks_msec(), 0)
	# `seconds = Math.max((end − now) / 1000, 0)` into an `int` parameter, i.e. truncation (`:73`,
	# `:110-111`), and the formatter then prints `seconds + 1`. Subtracting one millisecond first is
	# what removes the fork's one-frame "50:01" without changing any other frame: at 3000 ms left the
	# original shows 3 + 1 for one frame and 2 + 1 ever after, and this shows 2 + 1 throughout.
	var whole: int = maxi(remaining_ms - 1, 0) / 1000
	if whole == _shown_seconds:
		return
	_shown_seconds = whole
	var minutes: int = whole / 60
	var secs: int = whole - minutes * 60
	# `_seconds < 9 ? "0" + (s + 1) : (s + 1).toString()` (`:79`) — the pad is on the DISPLAYED value,
	# so it covers 1..9 and prints "10" unpadded at s = 9. That is correct, not an off-by-one.
	var shown: int = secs + 1
	var padded: String = ("0" + str(shown)) if secs < 9 else str(shown)
	_label.text = _line_for("%d:%s" % [minutes, padded])


func _line_for(time_text: String) -> String:
	return tr(TEXT_KEY).replace(TIME_SLOT, time_text)
