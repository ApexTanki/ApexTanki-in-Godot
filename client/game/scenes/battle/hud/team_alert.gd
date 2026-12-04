class_name BattleTeamAlert
extends Control
## "You are now playing for the red team" — the port of `forms/ChangeTeamAlert.as` (client-main), which
## `TankModel.spawn` shows on the local tank's first spawn of a team battle and whenever it spawns for another team
## (client-main alternativa/tanks/models/tank/TankModel.as:754-760). Decision R4 (owner request of 2026-09-24:
## TankiVerse parity; docs/BATTLE_LIFECYCLE.md "Respawn"): the one thing the reference shows around a spawn.
##
## The original, line by line (ChangeTeamAlert.as:28-70):
## - a `BlackRoundRect` — black at 0x99 alpha with 8 px rounded corners (controls/statassets/BlackRoundRect.as:13-47),
##   the same panel [BattleSuicideIndicator] draws — sized to the label plus `PADDING = 15` on every side (:21, :38-41);
## - a `controls.Label` — MyriadPro (controls/Label.as:15), `size = 14`, `bold = true`, centred (:32-34), its text
##   `BATTLE_TEAM_ALERT` with `%1` = `BATTLE_TEAM_RED` / `BATTLE_TEAM_BLUE` (:31, :35) in `#ff9999` for red and
##   `#99ccff` for blue (:35);
## - centred on the stage with `>> 1` (TankModel.as:757-758);
## - a countdown of `CHANGE_TEAM_ALERT_DELAY` = 5 whole seconds, ticking once a second, after which it removes
##   itself (:42-43, :54-70); a click anywhere on it removes it at once (:44-53).
##
## The bold cut: the reference's `bold = true` on "MyriadPro" is the embedded `TanksFonts_MyriadProB` face, which is
## `res://assets/legacy/fonts/MyriadPro.ttf` (assets/legacy/fonts/manifest.json) — the theme's default font.

## `PADDING` (ChangeTeamAlert.as:21).
const PADDING: float = 15.0
## `this.label.size = 14` (:33).
const FONT_SIZE: int = 14
const FONT_PATH: String = "res://assets/legacy/fonts/MyriadPro.ttf"
## `'"#ff9999">'` / `'"#99ccff">'` (:35).
const RED_TEXT_COLOR: Color = Color8(0xff, 0x99, 0x99)
const BLUE_TEXT_COLOR: Color = Color8(0x99, 0xcc, 0xff)
## `BlackRoundRect`: `new BitmapData(1, 1, true, 0x99000000)` and 8 × 8 corners (BlackRoundRect.as:14, :22-44).
const PANEL_COLOR: Color = Color(0.0, 0.0, 0.0, 153.0 / 255.0)
const CORNER_RADIUS: int = 8
const TEXT_KEY: String = "BATTLE_TEAM_ALERT"
const TEAM_SLOT: String = "%1"
const RED_KEY: String = "BATTLE_TEAM_RED"
const BLUE_KEY: String = "BATTLE_TEAM_BLUE"

var _panel: Control = null
var _label: Label = null
## "red" / "blue" of the alert on screen ("" when none).
var _team: String = ""
## When the alert removes itself, on [method Time.get_ticks_msec]'s clock.
var _end_ms: int = 0


## The panel and its label are built here, not in _ready(), so [method show_alert] works on an alert that has not
## entered the tree yet.
func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel = Control.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.gui_input.connect(_on_panel_gui_input)
	_panel.draw.connect(_on_panel_draw)
	add_child(_panel)
	_label = Label.new()
	_label.name = "Text"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override(&"font_size", FONT_SIZE)
	if ResourceLoader.exists(FONT_PATH):
		_label.add_theme_font_override(&"font", load(FONT_PATH) as Font)
	_panel.add_child(_label)
	visible = false
	set_process(false)


func _ready() -> void:
	# Full-rect and transparent to the mouse; only the panel itself takes the click that closes it.
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_centre()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready() and not _team.is_empty():
		_render()
	elif what == NOTIFICATION_RESIZED and is_node_ready():
		_centre()


## Shows the alert for [param team] ("red" / "blue") for [param seconds] whole seconds (the reference's `time`).
func show_alert(team: String, seconds: int) -> void:
	_team = team.strip_edges().to_lower()
	if _team != "red" and _team != "blue":
		_team = ""
		return
	_end_ms = Time.get_ticks_msec() + maxi(seconds, 0) * 1000
	_render()
	visible = true
	set_process(true)


## `hide()` (:46-53).
func hide_alert() -> void:
	visible = false
	set_process(false)
	_team = ""


func is_showing() -> bool:
	return visible and not _team.is_empty()


## The line on screen (tools).
func get_text() -> String:
	return _label.text if _label != null else ""


## The text colour on screen (tools).
func get_text_color() -> Color:
	return RED_TEXT_COLOR if _team == "red" else BLUE_TEXT_COLOR


func _process(_delta: float) -> void:
	# The reference's Timer(1000) counts `countDown` 5 → −1 and hides at −1, i.e. `time` seconds after it was shown.
	if Time.get_ticks_msec() >= _end_ms:
		hide_alert()


func _render() -> void:
	var team_name: String = tr(RED_KEY) if _team == "red" else tr(BLUE_KEY)
	_label.text = tr(TEXT_KEY).replace(TEAM_SLOT, team_name)
	_label.add_theme_color_override(&"font_color", get_text_color())
	# Measured with the label's own font rather than get_minimum_size(), which lags a text change by a frame (the text
	# is shaped lazily) and would size the panel for the previous line — `this.bg.width = label.width + 2 × PADDING`
	# (ChangeTeamAlert.as:40-41) needs the new one.
	var font: Font = _label.get_theme_font(&"font")
	var font_size: int = _label.get_theme_font_size(&"font_size")
	var label_size: Vector2 = _label.get_minimum_size()
	if font != null:
		var measured: Vector2 = font.get_string_size(_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
		label_size = Vector2(ceilf(measured.x), ceilf(maxf(measured.y, font.get_height(font_size))))
	_label.position = Vector2(PADDING, PADDING)
	_label.size = label_size
	_panel.size = label_size + Vector2(PADDING, PADDING) * 2.0
	_centre()
	_panel.queue_redraw()


func _centre() -> void:
	# Outside the tree there is no viewport to centre on; _ready() centres it on arrival.
	if _panel == null or not is_inside_tree():
		return
	var area: Vector2 = size
	if area.x <= 0.0 or area.y <= 0.0:
		area = get_viewport_rect().size
	_panel.position = ((area - _panel.size) * 0.5).floor()


func _on_panel_draw() -> void:
	var box: StyleBoxFlat = StyleBoxFlat.new()
	box.bg_color = PANEL_COLOR
	box.corner_radius_top_left = CORNER_RADIUS
	box.corner_radius_top_right = CORNER_RADIUS
	box.corner_radius_bottom_left = CORNER_RADIUS
	box.corner_radius_bottom_right = CORNER_RADIUS
	_panel.draw_style_box(box, Rect2(Vector2.ZERO, _panel.size))


func _on_panel_gui_input(event: InputEvent) -> void:
	var click: InputEventMouseButton = event as InputEventMouseButton
	if click != null and click.pressed:
		accept_event()
		hide_alert()
