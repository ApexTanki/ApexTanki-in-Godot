class_name BattleFieldLimits
extends Control
## The bottom-right fields frame of every mode (objectives port, owner request of 2026-09-24: TankiVerse parity, decision O1;
## docs/OBJECTIVE_MODES.md "HUD"): a port of client-main gui/statistics/field/FieldStatistics.as `fieldsFrame` with its
## FundField, WinkingField and TimeLimitField (FundField.as, WinkingField.as, TimeLimitField.as, IconField.as,
## WinkManager.as).
##
## - Shown only when the battle has a score limit or a time limit (`initFields`, :84-109).
## - A WhiteFrame (the items_mini strip, 40 px) holding, at y 11: "Battle fund: N" + a crystal at x 14; the limit (the
##   CTF icon in CTF, the DOM point icon in CP, the kill icon otherwise) 6 px further; the time left "MM : SS" 10 px
##   further. The frame is 12 px wider than its fields (`adjustFields`, :210-235) and sits 10 px left of the score field,
##   10 px above the bottom (`onResize`, :247-278).
## - Wink (WinkManager, 500 ms — StatisticsModel.as:91): the limit's number blinks once a team's score is within 1 of the
##   limit in CTF or 3 in the other modes, or — outside CTF — once any player's kills are (setTeamScore, updateUserKills,
##   :123-165); it also blinks from the start when the limit itself is that small (WinkingField.value). The time blinks at
##   30 s and under. The icon never blinks, only the number.
## - `finish()` stops both winks and shows 00 : 00; `resetFields()` (a restart) puts the limit and the full time back.
##
## Numbers come only from the server's `battle.round.state` (AppState.round_state) and the roster; nothing is simulated.
## The time counts down on this client's clock from the last `remainingMs`, like the reference's per-second timer.

## Flash's controls.Label: MyriadPro 12 px, white (controls/Label.as:15-29); a TextField has a 2 px gutter on every side.
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: float = 2.0
## BattleInfoIcons frames (docs/BATTLE_SPEC.md "BattleInfoIcons 1 time, 2 kills, … 5 money, … 7 CTF").
const ICON_TIME_LIMIT: int = 1
const ICON_KILL_LIMIT: int = 2
const ICON_MONEY: int = 5
const ICON_CTF: int = 7
## FieldStatistics.as:17-19.
const CTF_SCORE_WINK_LIMIT: int = 1
const SCORE_WINK_LIMIT: int = 3
const TIME_WINK_LIMIT: int = 30
## WinkManager.init(500) (StatisticsModel.as:91).
const WINK_INTERVAL_MS: int = 500
## adjustFields / onResize spacings (FieldStatistics.as:215-246, :274-278).
const FRAME_HEIGHT: float = 40.0
const FIELDS_X: float = 14.0
const FIELDS_Y: float = 11.0
const LIMIT_GAP: float = 6.0
const TIME_GAP: float = 10.0
const FRAME_PADDING: float = 12.0
const SCREEN_MARGIN: float = 10.0

var _score_field: BattleFieldScore = null
var _frame: ClassicStyleBox
var _money_icon: Texture2D
var _time_icon: Texture2D
var _limit_icon: Texture2D
var _dom_icon: Texture2D
var _diamond: Texture2D
var _mode: String = ""
var _fund: int = 0
var _score_limit: int = 0
var _time_limit: int = 0
var _time_value: int = 0
var _finished: bool = false
var _limit_winks: bool = false
var _time_winks: bool = false
var _wink_visible: bool = true
var _wink_next_ms: int = 0
var _frame_rect: Rect2 = Rect2()


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_frame = ClassicStyleBox.new()
	_frame.horizontal_strip = true
	_frame.edge_size = Vector2(20, 0)
	_frame.left_texture = ClassicSkin.texture("assets.resultwindow.items_mini_LEFT")
	_frame.center_texture = ClassicSkin.texture("assets.resultwindow.items_mini_CENTER")
	_frame.right_texture = ClassicSkin.texture("assets.resultwindow.items_mini_RIGHT")
	_money_icon = ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_MONEY)
	_time_icon = ClassicSkin.texture("assets.icons.BattleInfoIcons@%d" % ICON_TIME_LIMIT)
	_dom_icon = ClassicSkin.texture("alternativa.tanks.models.battlefield.gui.statistics.field.IconField_dom")
	_diamond = ClassicSkin.texture("assets.Diamond@1")


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		queue_redraw()


## The score field this frame lines up with (its `x` is the frame's right edge − 10).
func bind_score_field(score_field: BattleFieldScore) -> void:
	_score_field = score_field


## The battle's mode and its own limits (`initFields`): [param score_limit] and [param time_limit_sec] 0 = none.
func configure(mode: String, score_limit: int, time_limit_sec: int) -> void:
	# `initFields` runs once per battle: the same mode and limits again change nothing (a running wink stays).
	if mode == _mode and maxi(0, score_limit) == _score_limit and maxi(0, time_limit_sec) == _time_limit and _limit_icon != null:
		return
	_mode = mode
	_score_limit = maxi(0, score_limit)
	_time_limit = maxi(0, time_limit_sec)
	_limit_icon = _dom_icon if mode == "CP" else ClassicSkin.texture("assets.icons.BattleInfoIcons@%d"
		% (ICON_CTF if mode == "CTF" else ICON_KILL_LIMIT))
	# WinkingField.value = scoreLimit: the number blinks from the start when the limit itself is within the wink limit.
	_limit_winks = _score_limit > 0 and _score_limit <= _wink_limit()
	queue_redraw()


## One `battle.round.state`: the fund, the team scores (a team near the limit starts the wink) and the time left.
func apply_round(state: Dictionary, remaining_ms: int) -> void:
	_fund = int(state.get("fund", 0))
	_finished = str(state.get("phase", "running")) == "finished"
	if _score_limit > 0 and _mode != "DM":
		for key: String in ["redScore", "blueScore"]:
			if int(state.get(key, 0)) >= _score_limit - _wink_limit():
				_limit_winks = true
	if _finished:
		_time_value = 0
		_time_winks = false
	else:
		_set_time(int(remaining_ms / 1000.0)) # currTime is whole seconds, rounded down (JSONUtils.java:271, BattlefieldModel.java:236-238)
	queue_redraw()


## `updateUserKills` (FieldStatistics.as:123-133): outside CTF, a player whose kills are within 3 of the limit starts the wink.
func apply_roster(battle: Dictionary) -> void:
	if _score_limit <= 0 or _mode == "CTF":
		return
	for team: String in ["red", "blue"]:
		var members: Variant = battle.get(team, [])
		if not (members is Array):
			continue
		for member: Variant in members:
			if member is Dictionary and int((member as Dictionary).get("kills", 0)) >= _score_limit - SCORE_WINK_LIMIT:
				_limit_winks = true


## `finish()` (FieldStatistics.as:190-201): both winks stop and the time shows 00 : 00.
func finish() -> void:
	_finished = true
	_limit_winks = false
	_time_value = 0
	_time_winks = false
	queue_redraw()


## `resetFields()` (FieldStatistics.as:167-189), at a restart: fund 0, the limit's own wink rule, the full time again.
func reset_fields() -> void:
	_fund = 0
	_finished = false
	_limit_winks = _score_limit > 0 and _score_limit <= _wink_limit()
	_set_time(_time_limit)
	queue_redraw()


## Whether the frame is shown at all (`scoreLimit > 0 || timeLimit > 0`).
func has_frame() -> bool:
	return _score_limit > 0 or _time_limit > 0


## The frame in this control's coordinates ({} size when there is none): the CP key-point panel sits left of it.
func get_frame_rect() -> Rect2:
	return _frame_rect


## What the three fields show (tools): `{ fund, fundText, limit, time, timeText, limitWinks, timeWinks, textVisible }`.
func get_state() -> Dictionary:
	return {"fund": _fund, "fundText": _fund_text(), "limit": _score_limit, "time": _time_value,
		"timeText": time_text(_time_value), "limitWinks": _limit_winks, "timeWinks": _time_winks,
		"textVisible": _wink_visible}


## TimeLimitField.updateLabel: "MM : SS", minutes at least two digits.
static func time_text(seconds: int) -> String:
	var minutes: int = int(seconds / 60.0)
	var rest: int = seconds % 60
	return "%s : %s" % [str(minutes) if minutes > 9 else "0" + str(minutes), str(rest) if rest > 9 else "0" + str(rest)]


## controls.Money.numToString(value, false): the rounded number in groups of three separated by spaces.
static func money_text(value: int) -> String:
	var digits: String = str(absi(value))
	var groups: PackedStringArray = PackedStringArray()
	while digits.length() > 3:
		groups.insert(0, digits.substr(digits.length() - 3))
		digits = digits.substr(0, digits.length() - 3)
	groups.insert(0, digits)
	return ("-" if value < 0 else "") + " ".join(groups)


func _process(_delta: float) -> void:
	if not has_frame():
		return
	if not _finished and _time_limit > 0:
		_set_time(int(AppState.round_remaining_ms() / 1000.0) if not AppState.round_state.is_empty() else _time_value)
	var winking: bool = _limit_winks or _time_winks
	var now: int = Time.get_ticks_msec()
	if winking:
		if now >= _wink_next_ms:
			_wink_next_ms = now + WINK_INTERVAL_MS
			_wink_visible = not _wink_visible
	else:
		_wink_visible = true
		_wink_next_ms = now + WINK_INTERVAL_MS
	queue_redraw()


func _set_time(seconds: int) -> void:
	_time_value = maxi(0, seconds)
	# WinkingField.value: at or under the wink limit it blinks, above it stops.
	_time_winks = _time_limit > 0 and _time_value <= TIME_WINK_LIMIT


func _wink_limit() -> int:
	return CTF_SCORE_WINK_LIMIT if _mode == "CTF" else SCORE_WINK_LIMIT


func _fund_text() -> String:
	return "%s: %s" % [tr("BATTLE_FUND"), money_text(_fund)]


## Flash label width: the text plus both gutters.
static func _label_width(text: String) -> float:
	return ceilf(FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x) + 2.0 * TEXT_GUTTER


func _draw() -> void:
	if not has_frame() or _frame == null:
		_frame_rect = Rect2()
		return
	# Field widths first (adjustFields): fund = icon + 3 + label + 2 + diamond; limit / time = icon + 3 + label.
	var money_width: float = _money_icon.get_width() if _money_icon != null else 0.0
	var fund_text: String = _fund_text()
	var fund_label_x: float = money_width + 3.0
	var diamond_x: float = fund_label_x + _label_width(fund_text) + 2.0
	var fund_width: float = diamond_x + (_diamond.get_width() if _diamond != null else 0.0)
	var width: float = FIELDS_X + fund_width
	var limit_x: float = 0.0
	var limit_label_x: float = 0.0
	var limit_text: String = str(_score_limit)
	if _score_limit > 0:
		limit_x = width + LIMIT_GAP
		limit_label_x = (_limit_icon.get_width() if _limit_icon != null else 0.0) + 3.0
		width = limit_x + limit_label_x + _label_width(limit_text)
	var time_x: float = 0.0
	var time_label_x: float = 0.0
	var time_string: String = time_text(_time_value)
	if _time_limit > 0:
		time_x = width + TIME_GAP
		time_label_x = (_time_icon.get_width() if _time_icon != null else 0.0) + 3.0
		width = time_x + time_label_x + _label_width(time_string)
	var frame_width: float = FRAME_PADDING + width
	var right: float = size.x - SCREEN_MARGIN
	if _score_field != null:
		right = _score_field.get_frame_rect().position.x - SCREEN_MARGIN
	var origin: Vector2 = Vector2(roundf(right - frame_width), size.y - FRAME_HEIGHT - SCREEN_MARGIN)
	_frame_rect = Rect2(origin, Vector2(frame_width, FRAME_HEIGHT))
	_frame.draw(get_canvas_item(), _frame_rect)

	var fields: Vector2 = origin + Vector2(FIELDS_X, FIELDS_Y)
	if _money_icon != null:
		draw_texture(_money_icon, fields)
	_draw_label(fields + Vector2(fund_label_x, 0.0), fund_text, true)
	if _diamond != null:
		draw_texture(_diamond, fields + Vector2(diamond_x, 4.0)) # FundField: diamond.y = 4
	if _score_limit > 0:
		var at: Vector2 = origin + Vector2(limit_x, FIELDS_Y)
		if _limit_icon != null:
			# IconField: the DOM bitmap sits at y 2, a BattleInfoIcons frame at 0 (IconField.as:24-43).
			draw_texture(_limit_icon, at + Vector2(0.0, 2.0 if _mode == "CP" else 0.0))
		_draw_label(at + Vector2(limit_label_x, 0.0), limit_text, not _limit_winks or _wink_visible)
	if _time_limit > 0:
		var at: Vector2 = origin + Vector2(time_x, FIELDS_Y)
		if _time_icon != null:
			draw_texture(_time_icon, at)
		_draw_label(at + Vector2(time_label_x, 0.0), time_string, not _time_winks or _wink_visible)


func _draw_label(at: Vector2, text: String, shown: bool) -> void:
	if not shown:
		return
	var baseline: float = at.y + TEXT_GUTTER + FONT.get_ascent(FONT_SIZE)
	draw_string(FONT, Vector2(at.x + TEXT_GUTTER, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color.WHITE)
