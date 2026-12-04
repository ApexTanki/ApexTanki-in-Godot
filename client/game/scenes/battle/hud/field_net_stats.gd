class_name BattleFieldNetStats
extends Control
## The bottom-right FPS / Ping frame (owner request of 2026-09-26, RailArena 0.2.1: "add FPS and PING indicators" to the
## bottom-right HUD cluster; docs/BATTLE_HUD_SPEC.md §2 "Bottom right").
##
## ASSUMPTION A-NETSTATS: the reference HUD has no FPS / ping indicator of its own (client-main gui/statistics has none;
## its ping lives only in the Tab table), so this control is this project's. What IS taken from the reference is the
## look, so the frame reads as one more field of the cluster: the WhiteFrame strip (items_mini, 40 px), the label font
## (MyriadPro 12 px white, controls/Label.as:15-29) and FieldStatistics' spacings — fields at (14, 11) inside the frame,
## the frame 12 px wider than its fields, a 10 px gap between fields, 10 px from the frame it lines up with and from the
## bottom (`adjustFields` / `onResize`, FieldStatistics.as:210-278) — exactly as `hud/field_limits.gd` draws them.
##
## - Text: "FPS: 144" and "Ping: 32 ms"; "Ping: —" (the scoreboard's em dash) until the first heartbeat measured one.
##   The ping VALUE is drawn in the scoreboard's ping colours (BattleScoreboardRow.ping_color: green ≤ 80, yellow ≤ 160,
##   red above — ASSUMPTION A-PINGCOLOUR: the Tab table's thresholds reused), white when unknown; everything else white.
## - Refreshed every [constant REFRESH_INTERVAL_MS] (500 ms — ASSUMPTION: this project's; Engine.get_frames_per_second()
##   is itself a one-second average) and redrawn only when a text or the placement changed.
## - Always shown (every mode, with or without limits); it hides with %Hud like everything else there.
## - Placement: right edge 10 px left of the fields frame when the battle has one (BattleFieldLimits.has_frame()), else
##   10 px left of the score field, else 10 px from the right edge; 10 px above the bottom. ASSUMPTION (the key-point
##   panel's own deviation, BattleKeyPointsPanel's class comment): where that place would come within [constant MARGIN]
##   of the visible supply bar — at 1280 × 720 a CTF fund frame pushes this frame over the bar's fifth slot — the frame
##   goes up instead, 10 px above the frame it lines up with and right-aligned with it ([method is_raised]). In CP the
##   key-point panel lines up with THIS frame wherever it stands (BattleKeyPointsPanel.bind), so the cluster reads
##   score | fund / time | FPS / Ping | points.
##
## The numbers are read through two Callables so the tools can feed them: the frame rate from
## Engine.get_frames_per_second (headless: the fixed step rate) and the ping from AppState.ping_ms(own id), the value the
## server's `heartbeat` writes (docs/PROTOCOL.md "Ping"; -1 = none yet). Nothing is measured here.

## Flash's controls.Label: MyriadPro 12 px, white (controls/Label.as:15-29); a TextField has a 2 px gutter on every side.
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: float = 2.0
## adjustFields / onResize spacings (FieldStatistics.as:215-246, :274-278), as BattleFieldLimits.
const FRAME_HEIGHT: float = 40.0
const FIELDS_X: float = 14.0
const FIELDS_Y: float = 11.0
const FRAME_PADDING: float = 12.0
## The gap between the two fields: the time field's (TIME_GAP).
const GAP: float = 10.0
const SCREEN_MARGIN: float = 10.0
## The clearance kept from the frame this one lines up with and from the supply bar (the reference's 10 px).
const MARGIN: float = 10.0
## How often the two numbers are re-read (ASSUMPTION, see the class comment).
const REFRESH_INTERVAL_MS: int = 500
## The ping text before any measurement: the scoreboard's em dash.
const MISSING: String = BattleScoreboardRow.MISSING_VALUE

var _limits: BattleFieldLimits = null
var _score_field: BattleFieldScore = null
## The supply bar the frame keeps clear of (see the class comment); null leaves the reference place alone.
var _supply_bar: Control = null
var _frame: ClassicStyleBox
var _fps_source: Callable = Callable()
var _ping_source: Callable = Callable()
var _fps: int = 0
var _ping: int = -1
var _fps_text: String = ""
var _ping_label: String = ""
var _ping_value: String = ""
## Layout of the current texts (adjustFields): the ping field's x, its label's text width, the whole frame's width.
var _ping_x: float = 0.0
var _ping_label_width: float = 0.0
var _frame_width: float = 0.0
var _elapsed_ms: float = 0.0
var _raised: bool = false
var _frame_rect: Rect2 = Rect2()


func _init() -> void:
	_fps_source = Callable(Engine, "get_frames_per_second")
	_ping_source = _own_ping


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_frame = ClassicStyleBox.new()
	_frame.horizontal_strip = true
	_frame.edge_size = Vector2(20, 0)
	_frame.left_texture = ClassicSkin.texture("assets.resultwindow.items_mini_LEFT")
	_frame.center_texture = ClassicSkin.texture("assets.resultwindow.items_mini_CENTER")
	_frame.right_texture = ClassicSkin.texture("assets.resultwindow.items_mini_RIGHT")
	_refresh_values()
	# The GRAPHICS page's "Show FPS and ping" box hides the frame; where it stands is still worked out, so
	# whatever lines up with it stays where it was.
	GraphicsSettings.changed.connect(_sync_shown)
	_sync_shown()


func _sync_shown() -> void:
	visible = GraphicsSettings.show_fps_enabled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()
		queue_redraw()


## The frames this one lines up with — the fields frame (when the battle has one), else the score field — and the supply
## bar it keeps clear of (null: never raised).
func bind(limits: BattleFieldLimits, score_field: BattleFieldScore, supply_bar: Control = null) -> void:
	_limits = limits
	_score_field = score_field
	_supply_bar = supply_bar
	queue_redraw()


## The frame in this control's coordinates ({} size before the first draw): the CP key-point panel sits left of it.
func get_frame_rect() -> Rect2:
	return _frame_rect


## True while the frame stands 10 px above the frame it lines up with instead of left of it (the supply-bar deviation).
func is_raised() -> bool:
	return _raised


## What the two fields show (tools): `{ fps, fpsText, ping, pingText, pingColor }`.
func get_state() -> Dictionary:
	return {"fps": _fps, "fpsText": _fps_text, "ping": _ping, "pingText": _ping_label + _ping_value,
		"pingColor": ping_color(_ping)}


## Where the ping comes from (tools): a Callable returning an int, -1 for "not measured".
func set_ping_source(source: Callable) -> void:
	_ping_source = source
	_refresh_values()
	queue_redraw()


## Where the frame rate comes from (tools): a Callable returning a number.
func set_fps_source(source: Callable) -> void:
	_fps_source = source
	_refresh_values()
	queue_redraw()


## The colour the ping value is drawn in: the scoreboard's thresholds, white while unknown.
static func ping_color(ping_ms: int) -> Color:
	return Color.WHITE if ping_ms < 0 else BattleScoreboardRow.ping_color(ping_ms)


func _process(delta: float) -> void:
	_elapsed_ms += delta * 1000.0
	if _elapsed_ms >= float(REFRESH_INTERVAL_MS):
		_elapsed_ms = fmod(_elapsed_ms, float(REFRESH_INTERVAL_MS))
		if _refresh_values():
			queue_redraw()
	# The fields frame appears with the first round state, the score field grows with the scores and the supply bar's
	# gold slot comes and goes: follow them, redrawing only when the place moved.
	if _compute_rect() != _frame_rect:
		queue_redraw()


## The local player's ping as the heartbeat measured it (-1 before the first).
static func _own_ping() -> int:
	return AppState.ping_ms(AppState.own_player_id())


## Re-reads both numbers; true when a text changed.
func _refresh_values() -> bool:
	var fps_value: Variant = _fps_source.call() if _fps_source.is_valid() else 0
	var ping_value: Variant = _ping_source.call() if _ping_source.is_valid() else -1
	_fps = maxi(0, int(fps_value)) if (fps_value is int or fps_value is float) else 0
	_ping = maxi(-1, int(ping_value)) if (ping_value is int or ping_value is float) else -1
	var before: String = _fps_text + "|" + _ping_label + _ping_value
	_refresh_texts()
	return before != _fps_text + "|" + _ping_label + _ping_value


## The texts and, from them, the field layout (adjustFields): the FPS label, a gap, then "Ping: " and its coloured value
## drawn as one text run (the two share the label's two gutters).
func _refresh_texts() -> void:
	_fps_text = "%s: %d" % [tr("BATTLE_FPS"), _fps]
	_ping_label = "%s: " % tr("BATTLE_SCORE_PING")
	_ping_value = tr("BATTLE_PING_MS").format({"ping": str(_ping)}) if _ping >= 0 else MISSING
	_ping_x = FIELDS_X + _label_width(_fps_text) + GAP
	_ping_label_width = ceilf(FONT.get_string_size(_ping_label, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x)
	_frame_width = FRAME_PADDING + _ping_x + _ping_label_width + _label_width(_ping_value)


## The frame this one lines up with: the fields frame, else the score field, else the bottom-right corner (a 0-wide
## rect at the screen margin, so the reference place is 10 px from the edge).
func _anchor_rect() -> Rect2:
	var anchor: Rect2 = Rect2()
	if _limits != null and is_instance_valid(_limits) and _limits.has_frame():
		anchor = _limits.get_frame_rect()
	elif _score_field != null and is_instance_valid(_score_field):
		anchor = _score_field.get_frame_rect()
	if anchor.size == Vector2.ZERO:
		anchor = Rect2(Vector2(size.x - SCREEN_MARGIN, size.y - SCREEN_MARGIN - FRAME_HEIGHT), Vector2(0, FRAME_HEIGHT))
	return anchor


## True when [param rect] (this control's coordinates) would come within [constant MARGIN] of the visible supply bar.
func _crowds_supply_bar(rect: Rect2) -> bool:
	if _supply_bar == null or not is_instance_valid(_supply_bar) or not _supply_bar.is_visible_in_tree():
		return false
	var bar: Rect2 = get_global_transform().affine_inverse() * _supply_bar.get_global_rect()
	return rect.intersects(bar.grow(MARGIN))


## Where the frame goes now (and sets [member _raised]): the reference place, or above the anchor when that crowds the bar.
func _compute_rect() -> Rect2:
	var anchor: Rect2 = _anchor_rect()
	var origin: Vector2 = Vector2(roundf(anchor.position.x - MARGIN - _frame_width), size.y - FRAME_HEIGHT - SCREEN_MARGIN)
	var rect: Rect2 = Rect2(origin, Vector2(_frame_width, FRAME_HEIGHT))
	_raised = _crowds_supply_bar(rect)
	if _raised:
		# ASSUMPTION (class comment): up, right-aligned with the anchor, instead of over the supply slots.
		rect.position = Vector2(roundf(anchor.end.x - _frame_width), anchor.position.y - FRAME_HEIGHT - MARGIN)
	return rect


## Flash label width: the text plus both gutters.
static func _label_width(text: String) -> float:
	return ceilf(FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x) + 2.0 * TEXT_GUTTER


func _draw() -> void:
	if _frame == null:
		_frame_rect = Rect2()
		return
	_frame_rect = _compute_rect()
	_frame.draw(get_canvas_item(), _frame_rect)
	var origin: Vector2 = _frame_rect.position
	_draw_label(origin + Vector2(FIELDS_X, FIELDS_Y), _fps_text, Color.WHITE)
	var at: Vector2 = origin + Vector2(_ping_x, FIELDS_Y)
	_draw_label(at, _ping_label, Color.WHITE)
	_draw_label(at + Vector2(_ping_label_width, 0.0), _ping_value, ping_color(_ping))


func _draw_label(at: Vector2, text: String, color: Color) -> void:
	var baseline: float = at.y + TEXT_GUTTER + FONT.get_ascent(FONT_SIZE)
	draw_string(FONT, Vector2(at.x + TEXT_GUTTER, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, color)
