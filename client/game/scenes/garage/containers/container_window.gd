class_name ContainerWindow
extends Control
## The container selection window — the select state of the RSC client's LootBoxOpenDialog (the FlashTanki "RSC" client,
## `<local>/RSC\Client\library.swf`; decompile RSCD alternativa/tanks/model/lootboxes/
## LootBoxOpenDialog.as, OpenBoxButton.as; owner request of 2026-10-06), which replaces the TankiVerse GiftView port of
## 2026-09-24 (docs/GARAGE_SPEC.md §10). Purely presentational: ContainerFlow opens it and reacts to open_requested /
## dismiss_requested; this script never touches NetClient or AppState.
##
## Layout (LootBoxOpenDialog.as:217-296), all in window coordinates:
## - TankWindow 625 x 591 (WINDOW_WIDTH x WINDOW_HEIGHT), the green inner 603 x 510 at (11, 11)
##   (H − 2·MARGIN − BUTTON_PANEL_HEIGHT − 5 high) holding the closed box, a 637 x 556 picture stretched over the inner:
##   BgOne for the Open 1 button, BgThree for Open 5, BgFive for Open 15 — hovering an enabled button shows its picture
##   and it stays until another is hovered (ROLL_OVER only, select(mode));
## - the three OpenBoxButtons (GreyBigButton, width 130, 50 high) at x = (625 − 405) / 2 + 135 · i = 110 / 245 / 380,
##   y = H − 2·MARGIN − 54 + 15 = 530: "Открыть 1" / "Открыть 5" / "Открыть 15" in the reference, the project's
##   `CONTAINER_OPEN_FORMAT` here (EN "Open {count}"), a 14 px label in the BigButton label box (2 px inset);
## - a DefaultButton 96 x 30 "Close" at the bottom right corner (x = W − w − 11, y = H − h − 11) = (518, 550).
## Enable rule: Open N needs at least N containers (`_local_9.enabled = count <= boxesCount`). A click disables all four
## buttons until ContainerFlow answers (the reference removes them: LootBoxOpenDialog.as:343-349).
##
## ASSUMPTION (no reference counterpart, GARAGE_SPEC.md §10 "Idempotency"): while an opening whose answer never arrived is
## pending, only the button of that count stays usable, so a retry resends the same request instead of starting a
## different one.
##
## Transition (the port's own, deliberately mild): open(…, true) fades the window in and scales it up from 0.92 over 0.28 s
## (finish_transitions() lands it at once); nothing else moves — no sway, no glow, no sparks. Every position and size
## above stays exactly as it is.

signal open_requested(count: int)
signal dismiss_requested()

const WINDOW_SIZE: Vector2 = Vector2(625, 591)
## OpenBoxButton's counts (LootBoxOpenDialog.as:236-238).
const OPEN_COUNTS: Array[int] = [1, 5, 15]
const BIG_BUTTON_FONT_SIZE: int = 14
const DEFAULT_BUTTON_FONT_SIZE: int = 12
## OpenBoxButton.width = 130 (OpenBoxButton.as:18) and its label box: x = 2, width = width - 4 (BigButton.as:50, :92), so
## the caption is laid out in the button less 2 px each side, not inside the 7 px ends of the strip.
const BIG_BUTTON_WIDTH: int = 130
const BIG_BUTTON_LABEL_INSET: int = 2
## A Flash TextField draws its text 2 px inside its own bounds (the TextField gutter), so the reference label shows
## width - 4 - 4 = 122 px of caption before it clips.
const FLASH_TEXT_GUTTER: int = 2
## Smallest size the caption fit may choose (ASSUMPTION, see _fit_open_captions).
const MIN_CAPTION_FONT_SIZE: int = 8
## BigButton / ColorButton label filter: DropShadowFilter(1, 45°, black, 0.7) (BigButton.as:99, ColorButton.as:57).
const LABEL_SHADOW_COLOR: Color = Color(0, 0, 0, 0.7)
## The entrance: alpha fades in over 60 % of it, the scale starts at 0.92.
const ENTRANCE_SECONDS: float = 0.28
const ENTRANCE_START_SCALE: float = 0.92

var _container_id: String = ""
var _held: int = 0
var _busy: bool = false
var _pending_count: int = 0
## Which closed-box picture is up: 1, 5 or 15.
var _picture: int = 1
var _is_initialized: bool = false
var _entrance: Tween = null

@onready var _frame: Panel = %Frame
@onready var _inner: Panel = %Inner
@onready var _closed1: TextureRect = %Closed1
@onready var _closed5: TextureRect = %Closed5
@onready var _closed15: TextureRect = %Closed15
@onready var _open1_button: Button = %Open1Button
@onready var _open5_button: Button = %Open5Button
@onready var _open15_button: Button = %Open15Button
@onready var _close_button: Button = %CloseButton


func _ready() -> void:
	_frame.add_theme_stylebox_override("panel", ClassicSkin.window())
	_inner.add_theme_stylebox_override("panel", ClassicSkin.inner_window("green"))
	for button: Button in _open_buttons():
		style_big_button(button)
	style_default_button(_close_button)
	_open1_button.pressed.connect(_on_open1_button_pressed)
	_open5_button.pressed.connect(_on_open5_button_pressed)
	_open15_button.pressed.connect(_on_open15_button_pressed)
	_open1_button.mouse_entered.connect(_on_open1_button_mouse_entered)
	_open5_button.mouse_entered.connect(_on_open5_button_mouse_entered)
	_open15_button.mouse_entered.connect(_on_open15_button_mouse_entered)
	_close_button.pressed.connect(_on_close_button_pressed)
	_is_initialized = true
	_refresh_texts()
	_show_picture(_picture)
	_apply_states()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and _is_initialized:
		_refresh_texts()


# --- Public API --------------------------------------------------------------------------------

## Shows the window for [param container_id] holding [param held] containers (LootBoxOpenDialog(params, boxesCount)):
## the default picture, buttons enabled by the count; [param animate] fades it in.
func open(container_id: String, held: int, animate: bool = false) -> void:
	_container_id = container_id
	_held = maxi(held, 0)
	_busy = false
	_picture = 1
	if _is_initialized:
		_show_picture(_picture)
		_apply_states()
	if animate and is_inside_tree():
		_play_entrance()
	else:
		finish_transitions()


## A new count after an opening (the reference's `boxesCount -= count`).
func set_held(held: int) -> void:
	_held = maxi(held, 0)
	if _is_initialized:
		_apply_states()


## While a request is in flight every button is disabled (LootBoxOpenDialog.onBoxSelected).
func set_busy(is_busy: bool) -> void:
	_busy = is_busy
	if _is_initialized:
		_apply_states()


## The count of an opening whose answer never arrived (0 = none); see the class ASSUMPTION.
func set_pending_count(count: int) -> void:
	_pending_count = count if OPEN_COUNTS.has(count) else 0
	if _is_initialized:
		_apply_states()


## True while the entrance (fade and scale in) is running (tools).
func is_transitioning() -> bool:
	return _entrance != null and _entrance.is_valid() and _entrance.is_running()


## Lands the entrance at once: alpha 1, scale 1 (tools, and every open() without animation).
func finish_transitions() -> void:
	if _entrance != null and _entrance.is_valid():
		_entrance.kill()
	_entrance = null
	modulate.a = 1.0
	scale = Vector2.ONE


func container_id() -> String:
	return _container_id


func held_count() -> int:
	return _held


## 1, 5 or 15: the closed-box picture on show (tools).
func shown_picture() -> int:
	return _picture


## The Open button of [param count] (tools), null for another count.
func open_button(count: int) -> Button:
	match count:
		1:
			return _open1_button
		5:
			return _open5_button
		15:
			return _open15_button
		_:
			return null


func close_button() -> Button:
	return _close_button


## The font size the three Open captions share (tools; 14 px unless a caption had to be fitted).
func caption_font_size() -> int:
	return _open1_button.get_theme_font_size(&"font_size")


## Width a caption may take without clipping: the reference label box less the Flash text gutters (122 px).
static func caption_room() -> float:
	return float(BIG_BUTTON_WIDTH - 2 * (BIG_BUTTON_LABEL_INSET + FLASH_TEXT_GUTTER))


## The BigButton look (controls/BigButton.as): the bigbutton_UP / OVER / DOWN / OFF strips, a white
## 14 px label with the 0.7 black drop shadow; the label drops 1 px while pressed (:131-160).
static func style_big_button(button: Button) -> void:
	_style_button(button, "assets.button.bigbutton_", {"normal": "UP", "hover": "OVER", "pressed": "DOWN",
		"hover_pressed": "DOWN", "disabled": "OFF"}, BIG_BUTTON_FONT_SIZE, BIG_BUTTON_LABEL_INSET)


## The DefaultButton look (controls/DefaultButton.as → ColorButton.setStyle("def")): the button_def_ UP /
## OVER / DOWN strips and the shared button_OFF strip while disabled (ColorButton.as:215-236), a white
## 12 px label with the same shadow.
static func style_default_button(button: Button) -> void:
	button.begin_bulk_theme_override()
	_apply_button_style(button, "assets.button.button_def_", {"normal": "UP", "hover": "OVER", "pressed": "DOWN",
		"hover_pressed": "DOWN"}, DEFAULT_BUTTON_FONT_SIZE)
	var off: ClassicStyleBox = ClassicSkin.strip("assets.button.button_", "OFF", 7)
	button.add_theme_stylebox_override("disabled", off)
	button.end_bulk_theme_override()


## [param label_inset] >= 0 replaces the strip's 7 px side content margins with the reference label box inset.
## The overrides go in as one bulk (perf pass): each one set alone made the button re-read its whole theme — some
## sixteen per button, most of the 4 ms this window's _ready took on every garage opening (scratchpad pcb_probe
## garage_parts); the result is the same set of overrides.
static func _style_button(button: Button, prefix: String, states: Dictionary, font_size: int, label_inset: int = -1) -> void:
	button.begin_bulk_theme_override()
	_apply_button_style(button, prefix, states, font_size, label_inset)
	button.end_bulk_theme_override()


static func _apply_button_style(button: Button, prefix: String, states: Dictionary, font_size: int,
		label_inset: int = -1) -> void:
	for state: String in states:
		var style: ClassicStyleBox = ClassicSkin.strip(prefix, String(states[state]), 7)
		# The label moves 1 px down while the button is held (BigButton.as:143-147, ColorButton.as:95-98);
		# a 2 px top margin moves the centred caption by exactly that.
		style.content_margin_top = 2 if state == "pressed" or state == "hover_pressed" else 0
		if label_inset >= 0:
			style.content_margin_left = label_inset
			style.content_margin_right = label_inset
		button.add_theme_stylebox_override(state, style)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_font_size_override("font_size", font_size)
	# The Flash label stays white in every state, the disabled one included.
	for color_name: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"font_focus_color", "font_disabled_color"]:
		button.add_theme_color_override(color_name, Color.WHITE)
	button.add_theme_color_override("font_shadow_color", LABEL_SHADOW_COLOR)
	button.add_theme_constant_override("shadow_offset_x", 1)
	button.add_theme_constant_override("shadow_offset_y", 1)
	button.focus_mode = Control.FOCUS_NONE
	button.clip_text = true


# --- Rendering -----------------------------------------------------------------------------------

func _refresh_texts() -> void:
	var template: String = tr("CONTAINER_OPEN_FORMAT")
	_open1_button.text = template.format({"count": 1})
	_open5_button.text = template.format({"count": 5})
	_open15_button.text = template.format({"count": 15})
	_close_button.text = tr("CONTAINER_CLOSE")
	_fit_open_captions()


## Kept from the TankiVerse port (DECISIONS P3): the three captions share the largest size <= 14 px at which each one fits
## the label box, never below MIN_CAPTION_FONT_SIZE. With the RSC buttons (130 px; "Открыть 15" is about 80 px at 14 px)
## every caption of both languages fits at the reference 14 px, so this only guards a longer translation.
func _fit_open_captions() -> void:
	var font: Font = _open1_button.get_theme_font(&"font")
	var fitted: int = BIG_BUTTON_FONT_SIZE
	while fitted > MIN_CAPTION_FONT_SIZE and not _captions_fit(font, fitted):
		fitted -= 1
	for button: Button in _open_buttons():
		button.add_theme_font_size_override("font_size", fitted)


func _captions_fit(font: Font, font_size: int) -> bool:
	for button: Button in _open_buttons():
		if font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > caption_room():
			return false
	return true


func _apply_states() -> void:
	for count: int in OPEN_COUNTS:
		var button: Button = open_button(count)
		var blocked_by_pending: bool = _pending_count > 0 and count != _pending_count
		button.disabled = _busy or _held < count or blocked_by_pending
		# A disabled Flash button has no listeners (BigButton.removeListeners): no hand cursor.
		button.mouse_default_cursor_shape = Control.CURSOR_ARROW if button.disabled else Control.CURSOR_POINTING_HAND
	_close_button.disabled = _busy
	_close_button.mouse_default_cursor_shape = Control.CURSOR_ARROW if _busy else Control.CURSOR_POINTING_HAND


func _show_picture(count: int) -> void:
	_picture = count
	_closed1.visible = count == 1
	_closed5.visible = count == 5
	_closed15.visible = count == 15


func _open_buttons() -> Array[Button]:
	return [_open1_button, _open5_button, _open15_button]


func _play_entrance() -> void:
	finish_transitions()
	pivot_offset = size / 2.0
	modulate.a = 0.0
	scale = Vector2.ONE * ENTRANCE_START_SCALE
	_entrance = create_tween().set_parallel(true)
	_entrance.tween_property(self, "modulate:a", 1.0, ENTRANCE_SECONDS * 0.6)
	_entrance.tween_property(self, "scale", Vector2.ONE, ENTRANCE_SECONDS).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# --- Signal handlers -----------------------------------------------------------------------------

func _on_open1_button_pressed() -> void:
	_request(1)


func _on_open5_button_pressed() -> void:
	_request(5)


func _on_open15_button_pressed() -> void:
	_request(15)


func _request(count: int) -> void:
	var button: Button = open_button(count)
	if _busy or button == null or button.disabled:
		return
	open_requested.emit(count)


# ROLL_OVER of an enabled button (a disabled Flash button has no listeners, BigButton.removeListeners).
func _on_open1_button_mouse_entered() -> void:
	if not _open1_button.disabled:
		_show_picture(1)


func _on_open5_button_mouse_entered() -> void:
	if not _open5_button.disabled:
		_show_picture(5)


func _on_open15_button_mouse_entered() -> void:
	if not _open15_button.disabled:
		_show_picture(15)


func _on_close_button_pressed() -> void:
	if _busy:
		return
	dismiss_requested.emit()
