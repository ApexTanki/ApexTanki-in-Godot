class_name BattleFieldScore
extends Control
## PlayerScoreField/TDMScoreField: native WhiteFrame, 10px from lower-right corner.
## Scores are rendered only from the battle roster/score fields, never simulated.
##
## Objectives port (owner request of 2026-09-24: TankiVerse parity; docs/OBJECTIVE_MODES.md "HUD"): in CTF each flag icon
## runs the reference's `FlagIndicator` states (client-main gui/statistics/field/FlagIndicator.as) on one shared
## `CTFScoreIndicatorBlinker(0, 1, [200, 600], [10, 1.1])` (CTFScoreIndicator.as:44): AT_BASE (the normal icon), CARRIED
## (normal/lost icons square-blinking every 200 ms), DROPPED (a slow 600 ms ramp between them), FLASHING (the normal icon
## fades out at 0.01/ms, waits 300 ms, fades back at 0.001/ms under the flash icon, then AT_BASE). A team's score rising
## flashes the OTHER team's flag — the flag that was just delivered — and tints the scoring team's number toward white by
## the flash's alpha (CTFScoreIndicator.as:58-83, :179-205). [method get_frame_rect] is `getPositionX()`: the bottom-right
## fields frame and the CP key-point panel line up left of it (FieldStatistics.onResize, StatisticsModel.onResize).

const STATE_AT_BASE: int = 1
const STATE_CARRIED: int = 2
const STATE_DROPPED: int = 3
const STATE_FLASHING: int = 4
## FlagIndicator.as:37: `StateFlash(…, 10 / 1000, 1 / 1000, 300)`.
const FLASH_FADE_IN_PER_MS: float = 10.0 / 1000.0
const FLASH_FADE_OUT_PER_MS: float = 1.0 / 1000.0
const FLASH_WAIT_MS: int = 300
## CTFScoreIndicator.as:44: the blinker's two value channels — CARRIED reads channel 0, DROPPED channel 1 (FlagIndicator.as:38-39).
const BLINK_INTERVALS_MS: Array[int] = [200, 600]
const BLINK_SPEED_COEFFS: Array[float] = [10.0, 1.1]
## CTFScoreIndicator.as:26-27: FONT_COLOR_RED 16742221, FONT_COLOR_BLUE 4760319.
const FONT_COLOR_RED: Color = Color8(0xFF, 0x77, 0x4D)
const FONT_COLOR_BLUE: Color = Color8(0x48, 0xA2, 0xFF)

var _mode: String = "DM"
var _red_text: String = "0"
var _blue_text: String = "0"
var _frame: ClassicStyleBox
var _icon: Texture2D
var _dom_icon: Texture2D
var _red_flag: Texture2D
var _blue_flag: Texture2D
var _red_flag_lost: Texture2D
var _blue_flag_lost: Texture2D
var _flag_flash: Texture2D
var _font: Font
var _frame_width: float = 64
## Per team ("red" / "blue"): { state, normal, lost, flash, lost_visible, flash_visible, flash_phase, flash_wait }.
var _flags: Dictionary = {}
## CTFScoreIndicatorBlinker: the current values, speeds and switch times of its two channels, and its run count.
var _blink_values: Array[float] = [1.0, 1.0]
var _blink_speeds: Array[float] = [0.0, 0.0]
var _blink_switch_ms: Array[int] = [0, 0]
var _blink_runs: int = 0
var _last_tick_ms: int = -1
## The scores this indicator has shown; a change is what flashes a flag. -1 = not rendered yet (the join).
var _shown_red: int = -1
var _shown_blue: int = -1

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	for team: String in ["red", "blue"]:
		_flags[team] = {"state": STATE_AT_BASE, "normal": 1.0, "lost": 0.0, "flash": 0.0,
			"lost_visible": false, "flash_visible": false, "flash_phase": 0, "flash_wait": 0}
	_frame = ClassicStyleBox.new()
	_frame.horizontal_strip = true
	_frame.edge_size = Vector2(20, 0)
	_frame.left_texture = ClassicSkin.texture("assets.resultwindow.items_mini_LEFT")
	_frame.center_texture = ClassicSkin.texture("assets.resultwindow.items_mini_CENTER")
	_frame.right_texture = ClassicSkin.texture("assets.resultwindow.items_mini_RIGHT")
	_icon = ClassicSkin.texture("assets.icons.BattleInfoIcons@2")
	var symbol_prefix: String = "alternativa.tanks.models.battlefield.gui.statistics.field."
	_dom_icon = ClassicSkin.texture(symbol_prefix + "DOMScoreIndicator_icon_")
	_red_flag = ClassicSkin.texture(symbol_prefix + "CTFScoreIndicator_flagRedClass")
	_blue_flag = ClassicSkin.texture(symbol_prefix + "CTFScoreIndicator_flagBlueClass")
	_red_flag_lost = ClassicSkin.texture(symbol_prefix + "CTFScoreIndicator_flagRedLostClass")
	_blue_flag_lost = ClassicSkin.texture(symbol_prefix + "CTFScoreIndicator_flagBlueLostClass")
	_flag_flash = ClassicSkin.texture(symbol_prefix + "CTFScoreIndicator_flagFlashClass")
	_font = get_theme_font("font", "HeaderLabel")
	set_process(false)
	queue_redraw()

## Redraws only when the mode or a number changed: it is called on every 10 Hz objectives snapshot, round state, roster
## update and scoreboard refresh, and most of them change nothing (perf pass, research perf.md C3). A flag state change
## redraws by itself ([method _set_flag_state]); a resize and becoming visible redraw by themselves (measured on 4.7.2).
func render_battle(battle: Dictionary, mode: String, own_player_id: String) -> void:
	var drawn_mode: String = _mode
	var drawn_red: String = _red_text
	var drawn_blue: String = _blue_text
	_mode = mode
	set_process(mode == "CTF")
	if mode == "DM":
		_red_text = "0"
		for team: String in ["red", "blue"]:
			for value: Variant in battle.get(team, []):
				if value is Dictionary and str(value.get("id", "")) == own_player_id:
					_red_text = str(int(value.get("kills", 0)))
	else:
		_red_text = _team_score(battle, "red", mode)
		_blue_text = _team_score(battle, "blue", mode)
		if mode == "CTF":
			_follow_scores()
	if _mode != drawn_mode or _red_text != drawn_red or _blue_text != drawn_blue:
		queue_redraw()


# --- Objectives port: the CTF flag indicators ----------------------------------------------------------------------


## The flag of [param team] ("red" / "blue") as the snapshot has it: "base", "carried" or "dropped" — the reference's
## ctfShowFlagAtBase / Carried / Dropped (FieldStatistics.as:47-67). A flag that is flashing after a capture finishes its
## flash before it is shown at base again (FlagIndicator.StateFlash ends in STATE_AT_BASE by itself).
func show_flag(team: String, flag_state: String) -> void:
	if not _flags.has(team):
		return
	match flag_state:
		"carried":
			_set_flag_state(team, STATE_CARRIED)
		"dropped":
			_set_flag_state(team, STATE_DROPPED)
		_:
			if int(_flags[team]["state"]) != STATE_FLASHING:
				_set_flag_state(team, STATE_AT_BASE)


## `initScore(0, 0)` (CTFScoreIndicator.as:52-58): both flags at base, and the next scores are not a capture — a restart
## (FieldStatistics.resetFields) or a join.
func reset_flags() -> void:
	for team: String in ["red", "blue"]:
		_set_flag_state(team, STATE_AT_BASE)
	_shown_red = -1
	_shown_blue = -1


## The state of [param team]'s indicator (tools): one of the STATE_* constants.
func get_flag_state(team: String) -> int:
	return int(_flags.get(team, {}).get("state", STATE_AT_BASE))


## The normal / lost / flash icon alphas of [param team]'s indicator (tools).
func get_flag_alphas(team: String) -> Dictionary:
	var flag: Dictionary = _flags.get(team, {})
	return {"normal": float(flag.get("normal", 1.0)), "lost": float(flag.get("lost", 0.0)) if flag.get("lost_visible", false) else 0.0,
		"flash": float(flag.get("flash", 0.0)) if flag.get("flash_visible", false) else 0.0}


## The score frame in this control's coordinates — the reference's score field, whose `x` the fields frame is placed
## left of (FieldStatistics.onResize :247-278).
func get_frame_rect() -> Rect2:
	return Rect2(Vector2(size.x - _frame_width - 10.0, size.y - 50.0), Vector2(_frame_width, 40.0))


## `redScore` / `blueScore` setters (CTFScoreIndicator.as:59-83): a changed red score flashes the BLUE flag and vice
## versa. The first scores after a join or a restart only set the numbers — the late joiner sees the true state, not a
## flash (reference defect D2's fix: the reference's initFields runs the same setters and flashes on a join).
func _follow_scores() -> void:
	var red: int = int(_red_text) if _red_text.is_valid_int() else 0
	var blue: int = int(_blue_text) if _blue_text.is_valid_int() else 0
	if _shown_red >= 0 and red != _shown_red:
		_set_flag_state("blue", STATE_FLASHING)
	if _shown_blue >= 0 and blue != _shown_blue:
		_set_flag_state("red", STATE_FLASHING)
	_shown_red = red
	_shown_blue = blue


## FlagIndicator.setState: nothing for the same state; otherwise stop the old state and start the new one.
func _set_flag_state(team: String, new_state: int) -> void:
	var flag: Dictionary = _flags[team]
	var old_state: int = int(flag["state"])
	if old_state == new_state:
		return
	if old_state == STATE_CARRIED or old_state == STATE_DROPPED:
		_blink_runs -= 1 # StateLost.stop → blinker.stop()
	flag["state"] = new_state
	flag["normal"] = 1.0
	match new_state:
		STATE_AT_BASE:
			flag["flash_visible"] = false
			flag["lost_visible"] = false
		STATE_FLASHING:
			flag["lost_visible"] = false
			flag["flash_visible"] = true
			flag["flash"] = 0.0
			flag["flash_phase"] = 1
		_:
			# StateLost.start: blinker.start(now) — the first runner initialises both channels at 1, falling.
			if _blink_runs <= 0:
				_blink_init(Time.get_ticks_msec())
			_blink_runs += 1
			flag["flash_visible"] = false
			flag["lost_visible"] = true
			flag["lost"] = 0.0
	queue_redraw()


func _process(_delta: float) -> void:
	var now: int = Time.get_ticks_msec()
	if _last_tick_ms < 0:
		_last_tick_ms = now
	var delta_ms: int = now - _last_tick_ms
	_last_tick_ms = now
	_blink_update(now, delta_ms)
	var animating: bool = false
	for team: String in ["red", "blue"]:
		_update_flag(team, delta_ms)
		animating = animating or int(_flags[team]["state"]) != STATE_AT_BASE
	# Only a carried, dropped or flashing flag changes from frame to frame; with both at base every frame draws the same
	# (perf pass, research perf.md C3: the frame's one-pixel gradient columns, about 130 draw_rect calls in CTF, were
	# redrawn every CTF frame).
	if animating:
		queue_redraw()


func _update_flag(team: String, delta_ms: int) -> void:
	var flag: Dictionary = _flags[team]
	match int(flag["state"]):
		STATE_CARRIED, STATE_DROPPED:
			var value: float = _blink_values[0 if int(flag["state"]) == STATE_CARRIED else 1]
			flag["normal"] = value
			flag["lost"] = 1.0 - value
		STATE_FLASHING:
			var alpha: float = float(flag["normal"])
			match int(flag["flash_phase"]):
				1:
					alpha -= FLASH_FADE_IN_PER_MS * delta_ms
					if alpha <= 0.0:
						alpha = 0.0
						flag["flash_phase"] = 2
						flag["flash_wait"] = FLASH_WAIT_MS
				2:
					flag["flash_wait"] = int(flag["flash_wait"]) - delta_ms
					if int(flag["flash_wait"]) <= 0:
						flag["flash_phase"] = 3
				_:
					alpha += FLASH_FADE_OUT_PER_MS * delta_ms
					if alpha >= 1.0:
						_set_flag_state(team, STATE_AT_BASE)
						return
			flag["normal"] = alpha
			flag["flash"] = 1.0 - alpha


func _blink_init(now: int) -> void:
	for i: int in range(2):
		_blink_speeds[i] = -BLINK_SPEED_COEFFS[i] / BLINK_INTERVALS_MS[i]
		_blink_values[i] = 1.0
		_blink_switch_ms[i] = now + BLINK_INTERVALS_MS[i]


## CTFScoreIndicatorBlinker.update: each channel moves by its speed, clamped to 0..1, and turns at its interval.
func _blink_update(now: int, delta_ms: int) -> void:
	if _blink_runs <= 0:
		return
	for i: int in range(2):
		_blink_values[i] = clampf(_blink_values[i] + _blink_speeds[i] * delta_ms, 0.0, 1.0)
		if now >= _blink_switch_ms[i]:
			_blink_switch_ms[i] += BLINK_INTERVALS_MS[i]
			var direction: float = 1.0 if _blink_speeds[i] < 0.0 else -1.0
			_blink_speeds[i] = direction * BLINK_SPEED_COEFFS[i] / BLINK_INTERVALS_MS[i]


## ColorInterpolator (CTFScoreIndicator.as:239-262): the team colour toward white by the flash's alpha, per channel.
static func _flash_tint(start: Color, t: float) -> Color:
	return Color8(int(start.r8 + t * (255 - start.r8)), int(start.g8 + t * (255 - start.g8)), int(start.b8 + t * (255 - start.b8)))

static func _team_score(battle: Dictionary, team: String, mode: String) -> String:
	var key: String = team + "Score"
	if battle.has(key):
		return str(int(battle[key]))
	if mode == "TDM":
		var kills: int = 0
		for value: Variant in battle.get(team, []):
			if value is Dictionary:
				kills += int(value.get("kills", 0))
		return str(kills)
	return "—"

func _draw() -> void:
	if _frame == null or _font == null:
		return
	var red_width: float = _font.get_string_size(_red_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x + 4
	var blue_width: float = _font.get_string_size(_blue_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x + 4
	var max_width: float = maxf(red_width, blue_width)
	var red_x: float = 10 + floorf((max_width - red_width) * 0.5)
	var icon_x: float = red_x + max_width + 5
	var is_dom: bool = _mode == "CP" or _mode == "DOM"
	var icon_width: float = 21 if is_dom else 17
	var blue_x: float = icon_x + icon_width + 5 + floorf((max_width - blue_width) * 0.5)
	_frame_width = blue_x + max_width + 10
	if _mode == "DM":
		_frame_width = 45 + red_width
	elif _mode == "CTF":
		# CTFScoreIndicator.update: red flag, red score, blue score, blue flag.
		red_x = 45 + floorf((max_width - red_width) * 0.5)
		blue_x = 55 + max_width + floorf((max_width - blue_width) * 0.5)
		_frame_width = 100 + max_width * 2
	var origin: Vector2 = Vector2(size.x - _frame_width - 10, size.y - 50)
	if _mode != "DM":
		# TeamScoreFieldBase has a sixteen-pixel colour transition at the centre.
		for x: int in range(2, int(_frame_width) - 2):
			var blend: float = clampf((x - _frame_width * 0.5 + 8) / 16.0, 0.0, 1.0)
			draw_rect(Rect2(origin + Vector2(x, 2), Vector2(1, 37)), Color.hex(0x8d2100ff).lerp(Color.hex(0x003f80ff), blend))
	_frame.draw(get_canvas_item(), Rect2(origin, Vector2(_frame_width, 40)))
	if _mode == "DM":
		draw_texture(_icon, origin + Vector2(7, 7))
		draw_string(_font, origin + Vector2(35, 25), _red_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color.WHITE)
	else:
		var red_color: Color = FONT_COLOR_RED
		var blue_color: Color = FONT_COLOR_BLUE
		if _mode == "CTF":
			# updateScoreColor: the red number follows the BLUE flag's flash and the blue number the red flag's.
			var blue_flag: Dictionary = _flags.get("blue", {})
			var red_flag: Dictionary = _flags.get("red", {})
			if blue_flag.get("flash_visible", false):
				red_color = _flash_tint(FONT_COLOR_RED, float(blue_flag.get("flash", 0.0)))
			if red_flag.get("flash_visible", false):
				blue_color = _flash_tint(FONT_COLOR_BLUE, float(red_flag.get("flash", 0.0)))
		draw_string(_font, origin + Vector2(red_x, 25), _red_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, red_color)
		if _mode == "CTF":
			_draw_flag("red", _red_flag, _red_flag_lost, origin + Vector2(10, 5))
			_draw_flag("blue", _blue_flag, _blue_flag_lost, origin + Vector2(60 + max_width * 2, 5))
		elif is_dom:
			draw_texture(_dom_icon, origin + Vector2(icon_x, 9))
		else:
			# BattleInfoIcons has an exported registration origin of (-2,-3).
			draw_texture(_icon, origin + Vector2(icon_x - 2, 7))
		draw_string(_font, origin + Vector2(blue_x, 25), _blue_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, blue_color)


## One FlagIndicator: the normal icon, the "lost" icon over it and the flash icon on top, each at its own alpha
## (FlagIndicator.as:24-32 adds them in that order).
func _draw_flag(team: String, normal: Texture2D, lost: Texture2D, at: Vector2) -> void:
	var flag: Dictionary = _flags.get(team, {})
	if normal != null:
		draw_texture(normal, at, Color(1, 1, 1, clampf(float(flag.get("normal", 1.0)), 0.0, 1.0)))
	if lost != null and flag.get("lost_visible", false):
		draw_texture(lost, at, Color(1, 1, 1, clampf(float(flag.get("lost", 0.0)), 0.0, 1.0)))
	if _flag_flash != null and flag.get("flash_visible", false):
		draw_texture(_flag_flash, at, Color(1, 1, 1, clampf(float(flag.get("flash", 0.0)), 0.0, 1.0)))
