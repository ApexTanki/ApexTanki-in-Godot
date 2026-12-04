class_name BattleResults
extends Control
## The end-of-battle results table (objectives port, owner request of 2026-09-24: TankiVerse parity, decision O5;
## docs/OBJECTIVE_MODES.md "Round end"): a port of client-main gui/statistics/table/TableStatistics.as `show(…, true,
## timeToRestart)`, ViewStatistics.as, StatisticsListRenderer.as, TableConst.as, BattleNamePlate.as and the exit panel.
##
## - It opens on `battle.finished` and closes when the next round starts (StatisticsModel.finish / restart :285-315).
## - Team battles: the red view on top and the blue view 5 px under it, centred as a pair; deathmatch: one green view,
##   centred (TableStatistics.onResize :162-196). The battle's name plate sits 5 px above the first view, as wide as it.
## - A view is a ResultWindow of `2 + 14 + 15 + 135 + 80 + 80 + 70 (+ 50 Score in a team view) (+ 70 Reward) + 20` px, its
##   header at (7, 7) in the team's header colour, and 20 px rows: the small rank icon, the name, then Score (team views),
##   Kills, Deaths, K/D and Reward, right-aligned in their columns; the local player's row uses the "selected" skin. Rows are
##   sorted by score, kills, then deaths (team views) or kills, then deaths (deathmatch) (ViewStatistics.updatePlayer).
##   The height is `(rows + 1) × 20 + 12`, at least 52, and the views share the screen height minus 200.
## - Under the last view, 10 px down and centred: a gray panel as wide as the views with "Battle restarts in: " and the
##   seconds left (22 px) at the left and the red Exit button at the right (TableStatistics.createExitPanel :264-294).
##   Exit leaves the battle for the battle list at once, as `onExit` does (StatisticsModel.as:530-536).
##
## The owner's Tab scoreboard (side by side) is a different overlay for use DURING the battle (decision O5); during the
## finish window Tab does nothing, as in the reference (StatisticsModel.onKeyDown checks battleFinished).

signal exit_requested

const CALLSIGN_WIDTH: float = 135.0
const SCORE_WIDTH: float = 50.0
const KILLS_WIDTH: float = 80.0
const DEATHS_WIDTH: float = 80.0
const RATIO_WIDTH: float = 70.0
const REWARD_WIDTH: float = 70.0
const ROW_HEIGHT: float = 20.0
const LABELS_OFFSET: float = 15.0
const TABLE_MARGIN: float = 7.0
const LAST_COLUMN_EXTRA_WIDTH: float = 2.0
const MIN_HEIGHT: float = 52.0
const EXTRA_HEIGHT: float = 12.0
const EXTRA_WIDTH: float = 20.0
const VIEW_GAP: float = 5.0
const SCREEN_RESERVE: float = 200.0
const PLATE_PADDING: float = 3.0
const PLATE_FONT_SIZE: int = 18
const COUNTDOWN_FONT_SIZE: int = 22
## ColorButton: 96 × 30 (the label is 92 px wide at x 2; the skin is 30 px tall).
const EXIT_BUTTON_SIZE: Vector2 = Vector2(96, 30)
const FONT: FontFile = preload("res://assets/legacy/fonts/MyriadPro.ttf")
const FONT_SIZE: int = 12
const TEXT_GUTTER: float = 2.0
## ViewStatistics.getHeader: the header captions' colours.
const HEADER_BLUE: Color = Color8(0x00, 0x2D, 0x46)
const HEADER_GREEN: Color = Color8(0x01, 0x46, 0x01)
const HEADER_RED: Color = Color8(0x47, 0x08, 0x00)
## BlackRoundRect: 8 px bres_BG_BLACKCORNER corners and a 0x99000000 fill.
const PLATE_FILL: Color = Color(0, 0, 0, 0x99 / 255.0)
## The premium bonus beside the reward (premium account, owner request of 2026-10-25): the shop's premium gold.
const PREMIUM_BONUS_COLOR: Color = Color(0.984, 0.749, 0.141, 1.0)

var _results: Dictionary = {}
var _own_id: String = ""
var _mode: String = ""
var _battle_name: String = ""
var _exit_button: Button = null
var _plate_corners: Array[Texture2D] = []
var _styles: Dictionary = {}
## Layout of the last draw (tools): `{ views: [Rect2…], plate: Rect2, panel: Rect2 }`.
var _layout: Dictionary = {}


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	visible = false
	_exit_button = Button.new()
	_exit_button.name = "ExitButton"
	_exit_button.theme_type_variation = &"RedButton"
	_exit_button.focus_mode = Control.FOCUS_NONE
	_exit_button.custom_minimum_size = EXIT_BUTTON_SIZE
	_exit_button.size = EXIT_BUTTON_SIZE
	_exit_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_exit_button.pressed.connect(_on_exit_button_pressed)
	add_child(_exit_button)
	var corner: Texture2D = ClassicSkin.texture("assets.resultwindow.bres_BG_BLACKCORNER")
	if corner != null:
		var pixels: Image = corner.get_image()
		for index: int in range(4):
			_plate_corners.append(ImageTexture.create_from_image(pixels))
			pixels.rotate_90(CLOCKWISE)
	_refresh_texts()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_refresh_texts()
		queue_redraw()


## Opens the table for [param results] (a `battle.finished` payload). [param mode] "DM" gives one view.
func show_results(results: Dictionary, own_id: String, mode: String, battle_name: String) -> void:
	_results = results
	_own_id = own_id
	_mode = mode
	_battle_name = battle_name
	visible = true
	queue_redraw()


func hide_results() -> void:
	visible = false
	_results = {}


func is_open() -> bool:
	return visible and not _results.is_empty()


## The rows of each view as shown (tools): `{ red: [...], blue: [...] }` or `{ all: [...] }`, sorted.
func get_views() -> Dictionary:
	if _mode == "DM":
		return {"all": _rows_of("")}
	return {"red": _rows_of("red"), "blue": _rows_of("blue")}


## The layout of the last draw (tools).
func get_layout() -> Dictionary:
	return _layout


func get_exit_button() -> Button:
	return _exit_button


## The countdown the panel shows, whole seconds (TimeLimitField with onlySeconds: two digits).
func countdown_text() -> String:
	var seconds: int = int(ceilf(AppState.results_restart_in_ms() / 1000.0))
	return ("0" + str(seconds)) if seconds < 10 else str(seconds)


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


func _refresh_texts() -> void:
	if _exit_button != null:
		_exit_button.text = tr("BATTLE_EXIT")


func _on_exit_button_pressed() -> void:
	exit_requested.emit()


func _rows_of(team: String) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for value: Variant in _results.get("players", []):
		if not (value is Dictionary):
			continue
		var row: Dictionary = value
		if not team.is_empty() and str(row.get("team", "")) != team:
			continue
		rows.append(row)
	if team.is_empty():
		rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if int(a.get("kills", 0)) != int(b.get("kills", 0)):
				return int(a.get("kills", 0)) > int(b.get("kills", 0))
			return int(a.get("deaths", 0)) < int(b.get("deaths", 0)))
	else:
		rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if int(a.get("score", 0)) != int(b.get("score", 0)):
				return int(a.get("score", 0)) > int(b.get("score", 0))
			if int(a.get("kills", 0)) != int(b.get("kills", 0)):
				return int(a.get("kills", 0)) > int(b.get("kills", 0))
			return int(a.get("deaths", 0)) < int(b.get("deaths", 0)))
	return rows


func _view_width(team_view: bool) -> float:
	return LAST_COLUMN_EXTRA_WIDTH + 2.0 * TABLE_MARGIN + LABELS_OFFSET + CALLSIGN_WIDTH + KILLS_WIDTH + DEATHS_WIDTH \
		+ RATIO_WIDTH + (SCORE_WIDTH if team_view else 0.0) + REWARD_WIDTH + EXTRA_WIDTH


## ViewStatistics.resize: `(rows + 1) × 20 + 12`, cut to whole rows of [param max_height], never under 52.
static func _view_height(rows: int, max_height: float) -> float:
	var height: float = (rows + 1) * ROW_HEIGHT + EXTRA_HEIGHT
	if height > max_height:
		height = floorf(max_height / ROW_HEIGHT) * ROW_HEIGHT + EXTRA_HEIGHT
	return maxf(height, MIN_HEIGHT)


func _style(kind: String, team: String) -> BattleResultStyle:
	var key: String = kind + "_" + team
	if not _styles.has(key):
		_styles[key] = BattleResultStyle.make(kind, team)
	return _styles[key]


func _draw() -> void:
	if _results.is_empty():
		return
	var half: Vector2 = (size * 0.5).floor()
	var available: float = size.y - SCREEN_RESERVE
	var views: Array[Rect2] = []
	var teams: Array[String] = []
	if _mode == "DM":
		var rows: int = _rows_of("").size()
		var width: float = _view_width(false)
		var height: float = _view_height(rows, available)
		views.append(Rect2(Vector2(half.x - floorf(width * 0.5), half.y - floorf(height * 0.5)), Vector2(width, height)))
		teams.append("")
	else:
		var width: float = _view_width(true)
		var red_height: float = _view_height(_rows_of("red").size(), available)
		var blue_height: float = _view_height(_rows_of("blue").size(), available)
		# TableStatistics.setTeamViewHeight: two views taller than the screen allows share it.
		if red_height + blue_height > available:
			var share: float = 0.5 * available
			if red_height > share and blue_height > share:
				red_height = _view_height(_rows_of("red").size(), share)
				blue_height = _view_height(_rows_of("blue").size(), share)
			elif blue_height < share:
				red_height = _view_height(_rows_of("red").size(), available - blue_height)
			else:
				blue_height = _view_height(_rows_of("blue").size(), available - red_height)
		var x: float = half.x - floorf(width * 0.5)
		var red_y: float = half.y - floorf((red_height + blue_height + VIEW_GAP) * 0.5)
		views.append(Rect2(Vector2(x, red_y), Vector2(width, red_height)))
		views.append(Rect2(Vector2(x, red_y + red_height + VIEW_GAP), Vector2(width, blue_height)))
		teams.append("red")
		teams.append("blue")
	for index: int in range(views.size()):
		_draw_view(views[index], teams[index])
	var plate: Rect2 = _draw_plate(views[0])
	var panel: Rect2 = _draw_exit_panel(views[views.size() - 1])
	_layout = {"views": views, "plate": plate, "panel": panel}


func _draw_view(view: Rect2, team: String) -> void:
	var skin: String = "GREEN" if team.is_empty() else team.to_upper()
	var team_view: bool = not team.is_empty()
	_style("BG", skin).draw(get_canvas_item(), view)
	var header_at: Vector2 = view.position + Vector2(TABLE_MARGIN, TABLE_MARGIN)
	var inner_width: float = view.size.x - 2.0 * TABLE_MARGIN
	_style("HEADER", skin).draw(get_canvas_item(), Rect2(header_at, Vector2(inner_width, ROW_HEIGHT - 2.0)))
	var header_color: Color = HEADER_GREEN if not team_view else (HEADER_RED if team == "red" else HEADER_BLUE)
	var cells: Array[Dictionary] = [{"text": tr("BATTLE_STAT_CALLSIGN"), "width": CALLSIGN_WIDTH, "left": true}]
	if team_view:
		cells.append({"text": tr("BATTLE_STAT_SCORE"), "width": SCORE_WIDTH})
	cells.append_array([{"text": tr("BATTLE_STAT_KILLS"), "width": KILLS_WIDTH},
		{"text": tr("BATTLE_STAT_DEATHS"), "width": DEATHS_WIDTH},
		{"text": tr("BATTLE_STAT_KDRATIO"), "width": RATIO_WIDTH},
		{"text": tr("BATTLE_STAT_REWARD"), "width": REWARD_WIDTH}])
	_draw_cells(header_at + Vector2(LABELS_OFFSET, 0.0), cells, header_color)
	var list_at: Vector2 = header_at + Vector2(0.0, ROW_HEIGHT)
	var visible_rows: int = int((view.size.y - TABLE_MARGIN - ROW_HEIGHT - 5.0) / ROW_HEIGHT)
	var index: int = 0
	for row: Dictionary in _rows_of(team):
		if index >= visible_rows:
			break
		var at: Vector2 = list_at + Vector2(0.0, index * ROW_HEIGHT)
		var own: bool = str(row.get("id", "")) == _own_id and not _own_id.is_empty()
		_style("SELECTED" if own else "NORMAL", skin).draw(get_canvas_item(), Rect2(at, Vector2(inner_width, ROW_HEIGHT - 2.0)))
		var rank: int = int(row.get("rank", 0))
		# Premium account (owner request of 2026-10-25): `SmallRankIcon(rank, isPremium)`; RANK_ICON_X 2 (+3 for a
		# non-premium icon), RANK_ICON_Y 3 (−2 for a premium one) (StatisticsListRenderer.as:121-126).
		var premium: bool = ClassicSkin.is_premium(row)
		if rank > 0:
			var icon: Texture2D = ClassicSkin.small_rank_texture(clampi(rank, 1, BattleActionFeed.RANK_COUNT), premium)
			if icon != null:
				draw_texture(icon, at + (Vector2(2.0, 1.0) if premium else Vector2(2.0 + 3.0, 3.0)))
		var kills: int = int(row.get("kills", 0))
		var deaths: int = int(row.get("deaths", 0))
		var player_name: String = str(row.get("username", ""))
		var row_cells: Array[Dictionary] = [{"text": player_name if not player_name.is_empty() else "None", "width": CALLSIGN_WIDTH,
			"left": true, "indent": 4.0}]
		if team_view:
			row_cells.append({"text": str(int(row.get("score", 0))), "width": SCORE_WIDTH})
		row_cells.append_array([{"text": str(kills), "width": KILLS_WIDTH}, {"text": str(deaths), "width": DEATHS_WIDTH},
			{"text": ratio_text(kills, deaths), "width": RATIO_WIDTH},
			{"text": str(int(row.get("reward", 0))), "width": REWARD_WIDTH}])
		_draw_cells(at + Vector2(LABELS_OFFSET, 0.0), row_cells, Color.WHITE)
		# Premium account (owner request of 2026-10-25; RSC never showed it): `reward` is the total, the premium share
		# `premiumBonus` is written "+N" in gold inside the Reward cell, just left of the total.
		var bonus: int = premium_bonus(row)
		if bonus > 0:
			var reward_x: float = at.x + LABELS_OFFSET + CALLSIGN_WIDTH + (SCORE_WIDTH if team_view else 0.0) \
					+ KILLS_WIDTH + DEATHS_WIDTH + RATIO_WIDTH
			var total_width: float = FONT.get_string_size(str(int(row.get("reward", 0))), HORIZONTAL_ALIGNMENT_LEFT, -1,
					FONT_SIZE).x
			draw_string(FONT, Vector2(reward_x + TEXT_GUTTER, at.y + TEXT_GUTTER + FONT.get_ascent(FONT_SIZE)),
				premium_bonus_text(bonus), HORIZONTAL_ALIGNMENT_RIGHT, REWARD_WIDTH - 2.0 * TEXT_GUTTER - total_width - 4.0,
				FONT_SIZE, PREMIUM_BONUS_COLOR)
		index += 1


## A result row's `premiumBonus` (the extra crystals premium gave; 0 when absent).
static func premium_bonus(row: Dictionary) -> int:
	var value: Variant = row.get("premiumBonus", 0)
	return maxi(int(value), 0) if (value is int or value is float) else 0


## "+N" (RESULTS_PREMIUM_BONUS).
func premium_bonus_text(bonus: int) -> String:
	return tr("RESULTS_PREMIUM_BONUS").format({"bonus": str(bonus)})


## StatisticsListRenderer: "—" when either number is 0, else kills / deaths to two decimals.
static func ratio_text(kills: int, deaths: int) -> String:
	if kills == 0 or deaths == 0:
		return "—"
	return "%.2f" % (float(kills) / float(deaths))


func _draw_cells(at: Vector2, cells: Array[Dictionary], color: Color) -> void:
	var x: float = at.x
	var baseline: float = at.y + TEXT_GUTTER + FONT.get_ascent(FONT_SIZE)
	for cell: Dictionary in cells:
		var width: float = float(cell["width"])
		if bool(cell.get("left", false)):
			draw_string(FONT, Vector2(x + TEXT_GUTTER + float(cell.get("indent", 0.0)), baseline), str(cell["text"]),
				HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, color)
		else:
			draw_string(FONT, Vector2(x + TEXT_GUTTER, baseline), str(cell["text"]), HORIZONTAL_ALIGNMENT_RIGHT,
				width - 2.0 * TEXT_GUTTER, FONT_SIZE, color)
		x += width


## BattleNamePlate: a BlackRoundRect as wide as the first view, 5 px above it, the name centred at 18 px.
func _draw_plate(first: Rect2) -> Rect2:
	var text_height: float = ceilf(FONT.get_height(PLATE_FONT_SIZE)) + 2.0 * TEXT_GUTTER
	var height: float = 2.0 * PLATE_PADDING + text_height
	var plate: Rect2 = Rect2(Vector2(first.position.x, first.position.y - height - VIEW_GAP), Vector2(first.size.x, height))
	_draw_black_round_rect(plate)
	var text_width: float = FONT.get_string_size(_battle_name, HORIZONTAL_ALIGNMENT_LEFT, -1, PLATE_FONT_SIZE).x + 2.0 * TEXT_GUTTER
	var x: float = plate.position.x + floorf((plate.size.x - text_width) * 0.5)
	draw_string(FONT, Vector2(x + TEXT_GUTTER, plate.position.y + PLATE_PADDING + TEXT_GUTTER + FONT.get_ascent(PLATE_FONT_SIZE)),
		_battle_name, HORIZONTAL_ALIGNMENT_LEFT, -1, PLATE_FONT_SIZE, Color.WHITE)
	return plate


func _draw_black_round_rect(rect: Rect2) -> void:
	var r: Rect2 = Rect2(rect.position.floor(), rect.size.floor())
	draw_rect(Rect2(r.position + Vector2(8, 0), Vector2(r.size.x - 16, r.size.y)), PLATE_FILL)
	draw_rect(Rect2(r.position + Vector2(0, 8), Vector2(8, r.size.y - 16)), PLATE_FILL)
	draw_rect(Rect2(r.position + Vector2(r.size.x - 8, 8), Vector2(8, r.size.y - 16)), PLATE_FILL)
	if _plate_corners.size() == 4:
		draw_texture(_plate_corners[0], r.position)
		draw_texture(_plate_corners[1], r.position + Vector2(r.size.x - 8, 0))
		draw_texture(_plate_corners[2], r.end - Vector2(8, 8))
		draw_texture(_plate_corners[3], r.position + Vector2(0, r.size.y - 8))


## The exit panel: ResultWindowGray as wide as the views, 38 px tall, 10 px under the last view.
func _draw_exit_panel(last: Rect2) -> Rect2:
	var width: float = last.size.x
	var panel: Rect2 = Rect2(Vector2(floorf(size.x * 0.5) - floorf(width * 0.5), last.end.y + 10.0),
		Vector2(width, EXIT_BUTTON_SIZE.y + 8.0))
	_style("BG", "GRAY").draw(get_canvas_item(), panel)
	_exit_button.position = panel.position + Vector2(width - EXIT_BUTTON_SIZE.x - 4.0, 4.0)
	_exit_button.size = EXIT_BUTTON_SIZE
	var caption: String = tr("BATTLE_RESTART") + ": "
	var caption_at: Vector2 = panel.position + Vector2(4.0, 10.0)
	draw_string(FONT, caption_at + Vector2(TEXT_GUTTER, TEXT_GUTTER + FONT.get_ascent(FONT_SIZE)), caption,
		HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color.WHITE)
	var caption_width: float = FONT.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x + 2.0 * TEXT_GUTTER
	var countdown_at: Vector2 = panel.position + Vector2(4.0 + caption_width, 4.0)
	draw_string(FONT, countdown_at + Vector2(TEXT_GUTTER, TEXT_GUTTER + FONT.get_ascent(COUNTDOWN_FONT_SIZE)), countdown_text(),
		HORIZONTAL_ALIGNMENT_LEFT, -1, COUNTDOWN_FONT_SIZE, Color.WHITE)
	return panel
